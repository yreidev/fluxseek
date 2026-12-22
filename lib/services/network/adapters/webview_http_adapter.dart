import 'dart:async';
import 'dart:collection' show UnmodifiableListView;
import 'dart:convert';
import 'dart:io' show Platform;
import 'dart:typed_data';
import 'package:dio/dio.dart';
import 'package:enhanced_cookie_jar/enhanced_cookie_jar.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart';
import '../../../constants.dart';
import '../../auth_session.dart';
import '../../auth_issue_notice_service.dart';
import '../../log/log_writer.dart';
import '../cookie/boundary_sync_service.dart';
import '../cookie/cookie_jar_service.dart';
import '../cookie/raw_set_cookie_queue.dart';
import '../cookie/strategy/platform_cookie_strategy.dart';
import '../../webview_settings.dart';
import '../../windows_webview_environment_service.dart';
import 'adapter_log_metadata.dart';

/// WebView HTTP 适配器
///
/// 使用 InAppWebView 的 JS fetch() 发起 HTTP 请求。
/// 请求经过真正的 Chrome/WebKit 内核，TLS 指纹与浏览器完全一致，
/// 可绕过 Cloudflare Bot Management 等基于指纹的检测。
///
/// 全平台支持：Android (Chrome WebView)、iOS/macOS (WKWebView)、
/// Windows (WebView2)、Linux (WebKitGTK)。
class WebViewHttpAdapter implements HttpClientAdapter {
  WebViewHttpAdapter({this.idleTimeout = defaultIdleTimeout});

  /// 空闲超时释放 WebView 内存（5 分钟无请求自动释放，下次请求透明重建）。
  static const Duration defaultIdleTimeout = Duration(minutes: 5);
  static const Duration _initialPageReuseTtl = Duration(seconds: 15);
  static const Duration _backgroundCookieSyncThrottle = Duration(seconds: 15);
  static const Duration _duplicateRepairThrottle = Duration(seconds: 30);

  final Duration idleTimeout;

  static const Set<String> _forbiddenBrowserHeaders = {
    'accept-charset',
    'accept-encoding',
    'access-control-request-headers',
    'access-control-request-method',
    'connection',
    'content-length',
    'cookie',
    'cookie2',
    'date',
    'dnt',
    'expect',
    'host',
    'keep-alive',
    'origin',
    'referer',
    'te',
    'trailer',
    'transfer-encoding',
    'upgrade',
    'user-agent',
    'via',
  };
  @visibleForTesting
  static const String fetchCacheModeExtraKey = 'webViewFetchCacheMode';
  static const Set<String> _supportedFetchCacheModes = {
    'default',
    'no-store',
    'reload',
    'no-cache',
    'force-cache',
    'only-if-cached',
  };
  @visibleForTesting
  static const String defaultApiFetchCacheMode = 'no-store';
  static Future<void>? _startupSessionCookieSelfCheckFuture;
  static bool _startupSessionCookieSelfCheckDone = false;

  HeadlessInAppWebView? _headlessWebView;
  InAppWebViewController? _controller;
  bool _isInitialized = false;
  Completer<void>? _initCompleter;
  Future<void>? _activeCriticalCookieSync;
  DateTime? _lastCriticalCookieSyncAt;
  String? _pendingCriticalCookieSyncUrl;
  int? _pendingCriticalCookieSyncGeneration;
  bool _pendingCriticalCookieSyncForce = false;
  Future<bool>? _activeSessionCookieRepair;
  DateTime? _lastSessionCookieRepairAt;

  // 冷启动首屏首页 HTML 复用状态（消除 initialize 加载首页后立即二次 fetch('/')）
  bool _initialPageAvailable = false;
  Uri? _initialPageUri;
  DateTime? _initialPageLoadedAt;

  // Cookie 同步代际/指纹追踪（空队列且 Cookie 未变化时跳过冗余 MethodChannel 推送）
  int? _lastSyncedCookieHash;
  int _lastSyncedQueueGeneration = -1;
  int _lastSyncedAuthGeneration = -1;
  bool _hasCompletedInitialCookieSync = false;

  // 空闲释放定时器
  Timer? _idleTimer;
  int _inFlightRequests = 0;

  final Map<String, Completer<String>> _pendingRequests = {};
  int _requestId = 0;

  @visibleForTesting
  static bool canReuseInitialPageUri(Uri requestUri, Uri loadedUri) {
    if (requestUri.scheme.toLowerCase() != loadedUri.scheme.toLowerCase()) {
      return false;
    }
    if (requestUri.host.toLowerCase() != loadedUri.host.toLowerCase()) {
      return false;
    }
    if (requestUri.port != loadedUri.port) {
      return false;
    }
    final reqPath = requestUri.path.isEmpty ? '/' : requestUri.path;
    final loadedPath = loadedUri.path.isEmpty ? '/' : loadedUri.path;
    if (reqPath != loadedPath) {
      return false;
    }
    return requestUri.query == loadedUri.query;
  }

  static const Set<String> _blockedSubresourceExtensions = {
    '.css',
    '.woff',
    '.woff2',
    '.ttf',
    '.otf',
    '.eot',
    '.png',
    '.jpg',
    '.jpeg',
    '.gif',
    '.webp',
    '.avif',
    '.ico',
    '.svg',
    '.mp4',
    '.webm',
    '.mp3',
    '.wav',
    '.map',
  };

  static const Set<String> _blockedAnalyticsHosts = {
    'www.google-analytics.com',
    'ssl.google-analytics.com',
    'www.googletagmanager.com',
    'hm.baidu.com',
    'static.cloudflareinsights.com',
    'pagead2.googlesyndication.com',
    'googleads.g.doubleclick.net',
  };

  static final UserScript _initialDomReadyScript = UserScript(
    source: '''
(function() {
  if (window.__fluxseekDomReadySent) return;
  var hasSsr = !!(document.getElementById('temp-script') || document.querySelector('.post-list'));
  if (!hasSsr) return;
  window.__fluxseekDomReadySent = true;
  if (window.flutter_inappwebview && window.flutter_inappwebview.callHandler) {
    window.flutter_inappwebview.callHandler('initialDomReady', {
      url: location.href,
      ready: true
    });
  }
})();
''',
    injectionTime: UserScriptInjectionTime.AT_DOCUMENT_END,
    forMainFrameOnly: true,
  );

  /// 判断无头 WebView 是否应拦截跳过指定子资源，以加速初始化与首页复用。
  ///
  /// 严格保护：
  /// - 永不拦截主文档（`isMainFrame == true`）；
  /// - 永不拦截 Cloudflare 挑战路径（`/cdn-cgi/`、`challenges.cloudflare.com`）与 `/api/`；
  /// - 仅拦截样式表、字体、图片、音视频及常见统计脚本。
  @visibleForTesting
  static bool shouldBlockHeadlessSubresource(
    Uri uri, {
    required bool isMainFrame,
  }) {
    if (isMainFrame) return false;
    final host = uri.host.toLowerCase();
    final path = uri.path.toLowerCase();
    if (host == 'challenges.cloudflare.com' ||
        host.endsWith('.challenges.cloudflare.com') ||
        path.startsWith('/cdn-cgi/') ||
        path.startsWith('/api/')) {
      return false;
    }
    if (_blockedAnalyticsHosts.contains(host)) {
      return true;
    }
    for (final ext in _blockedSubresourceExtensions) {
      if (path.endsWith(ext)) {
        return true;
      }
    }
    return false;
  }

  @visibleForTesting
  static bool isReusableInitialHtml(String html) {
    if (html.length < 64) return false;
    return html.contains('temp-script') ||
        html.contains('post-list') ||
        html.contains('__config__');
  }

  @visibleForTesting
  static int computeCookieFingerprint(List<CanonicalCookie> cookies) {
    if (cookies.isEmpty) return 0;
    final entries = cookies
        .map(
          (c) => Object.hash(
            c.storageKey,
            c.value,
            c.expiresAt?.millisecondsSinceEpoch,
            c.secure,
            c.httpOnly,
            c.hostOnly,
            c.sameSite,
          ),
        )
        .toList(growable: false)
      ..sort();
    return Object.hashAll(entries);
  }

  Future<void> runStartupSessionCookieSelfCheckOnce({
    String reason = 'startup',
  }) {
    if (_startupSessionCookieSelfCheckDone) {
      return Future.value();
    }

    final active = _startupSessionCookieSelfCheckFuture;
    if (active != null) {
      return active;
    }

    final future = _runStartupSessionCookieSelfCheck(reason: reason)
        .then((_) {
          _startupSessionCookieSelfCheckDone = true;
        })
        .whenComplete(() {
          _startupSessionCookieSelfCheckFuture = null;
        });
    _startupSessionCookieSelfCheckFuture = future;
    return future;
  }

  /// 初始化 WebView
  Future<void> initialize() async {
    _cancelIdleTimer();
    if (_isInitialized && _controller != null) return;
    if (_initCompleter != null && !_initCompleter!.isCompleted) {
      await _initCompleter!.future;
      return;
    }

    final initCompleter = Completer<void>();
    _initCompleter = initCompleter;

    try {
      // 在首次加载首页前先同步应用 Cookie，确保初始文档即携带登录态与 sortBy=postTime，
      // 从而可直接复用给首屏请求，避免冷启动重复加载两次首页。
      try {
        await _syncAppCookiesIfNeeded(
          Uri.parse(AppConstants.baseUrl),
          force: true,
        );
      } catch (e) {
        debugPrint('[WebViewAdapter] Pre-init cookie sync skipped: $e');
      }

      _headlessWebView = HeadlessInAppWebView(
        // 桌面端共享同一个 WebView 环境，确保 cookie/时区等上下文一致。
        webViewEnvironment: (Platform.isWindows || Platform.isLinux)
            ? WindowsWebViewEnvironmentService.instance.environment
            : null,
        // 加载主站页面（而非 about:blank），确保 cookie store 已初始化
        initialUrlRequest: URLRequest(url: WebUri(AppConstants.baseUrl)),
        initialSettings: WebViewSettings.headless,
        initialUserScripts: UnmodifiableListView([_initialDomReadyScript]),
        onReceivedServerTrustAuthRequest: (_, challenge) =>
            WebViewSettings.handleServerTrustAuthRequest(challenge),
        shouldInterceptRequest: Platform.isAndroid
            ? (controller, request) async {
                final uri = Uri.tryParse(request.url.toString());
                if (uri != null &&
                    shouldBlockHeadlessSubresource(
                      uri,
                      isMainFrame: request.isForMainFrame == true,
                    )) {
                  return WebResourceResponse(
                    contentType: 'text/plain',
                    statusCode: 200,
                    reasonPhrase: 'OK',
                    data: Uint8List(0),
                  );
                }
                return null;
              }
            : null,
        onWebViewCreated: (controller) {
          _controller = controller;

          controller.addJavaScriptHandler(
            handlerName: 'initialDomReady',
            callback: (args) {
              if (initCompleter.isCompleted) return;
              if (args.isNotEmpty && args[0] is Map) {
                final data = args[0] as Map;
                if (data['ready'] == true) {
                  final loadedUri =
                      Uri.tryParse(data['url']?.toString() ?? '') ??
                      Uri.tryParse(AppConstants.baseUrl);
                  _initialPageUri = loadedUri;
                  _initialPageLoadedAt = DateTime.now();
                  _initialPageAvailable = loadedUri != null;
                  debugPrint(
                    '[WebViewAdapter] Initial DOM ready (early complete): $loadedUri',
                  );
                  initCompleter.complete();
                }
              }
            },
          );

          controller.addJavaScriptHandler(
            handlerName: 'fetchResult',
            callback: (args) {
              if (args.isNotEmpty && args[0] is Map) {
                final data = args[0] as Map;
                final requestId = data['requestId']?.toString();
                final result = data['result']?.toString() ?? '';

                if (requestId != null &&
                    _pendingRequests.containsKey(requestId)) {
                  _pendingRequests[requestId]!.complete(result);
                  _pendingRequests.remove(requestId);
                }
              }
            },
          );

          debugPrint('[WebViewAdapter] Controller created');
        },
        onLoadStop: (controller, url) {
          debugPrint('[WebViewAdapter] Page loaded: $url');
          final loadedUri = url != null
              ? Uri.tryParse(url.toString())
              : Uri.tryParse(AppConstants.baseUrl);
          if (!initCompleter.isCompleted) {
            _initialPageUri = loadedUri;
            _initialPageLoadedAt = DateTime.now();
            _initialPageAvailable = loadedUri != null;
            initCompleter.complete();
          }
        },
        onReceivedError: (controller, request, error) {
          if (request.isForMainFrame != false && !initCompleter.isCompleted) {
            initCompleter.completeError(
              StateError(
                'WebView init failed: ${error.type} ${error.description}',
              ),
            );
          }
        },
      );

      await _headlessWebView!.run();

      await initCompleter.future.timeout(
        const Duration(seconds: 30),
        onTimeout: () {
          throw TimeoutException('WebView init timeout');
        },
      );

      _isInitialized = true;
      _scheduleIdleReleaseIfUnused();
      debugPrint('[WebViewAdapter] Initialized');
    } catch (e) {
      debugPrint('[WebViewAdapter] Init failed: $e');
      close(force: true);
      rethrow;
    } finally {
      if (identical(_initCompleter, initCompleter) && !_isInitialized) {
        _initCompleter = null;
      }
    }
  }

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    setRequestAdapterLogName(options, 'webview');
    _inFlightRequests++;
    _cancelIdleTimer();

    try {
      if (!_isInitialized || _controller == null) {
        await initialize();
      }

      if (_controller == null) {
        throw DioException(
          requestOptions: options,
          error: 'WebView controller not available',
          type: DioExceptionType.unknown,
        );
      }

      final url = options.uri.toString();
      final method = options.method.toUpperCase();
      final requestUri = Uri.parse(url);
      final baseUri = Uri.parse(AppConstants.baseUrl);
      final shouldSyncAppCookies = _shouldSyncAppCookies(requestUri, baseUri);

      // 冷启动首次请求若与 initialize() 刚加载完成的同源页面一致，直接复用已加载 HTML，
      // 省去一次完整首页网络往返与渲染开销。
      final initialResponse = await _tryConsumeInitialLoadedPage(
        options,
        url: url,
        method: method,
        requestUri: requestUri,
        shouldSyncAppCookies: shouldSyncAppCookies,
      );
      if (initialResponse != null) {
        return initialResponse;
      }

      final requestId = (++_requestId).toString();

      if (shouldSyncAppCookies) {
        await _syncAppCookiesIfNeeded(requestUri);
      }

      // 非应用站点的备选路径：通过 CookieManager 写入 cookie
      final cookieHeader = options.headers['Cookie']?.toString();
      if (!shouldSyncAppCookies &&
          cookieHeader != null &&
          cookieHeader.isNotEmpty) {
        await _syncCookiesViaCookieManager(url, cookieHeader);
      }

      // 构建 headers（移除 Cookie，由 WebView 自动处理）
      final headersMap = _buildBrowserSafeHeaders(options.headers);
      final fetchCacheMode = resolveFetchCacheMode(options);
      if (fetchCacheMode != null) {
        final currentFields = options.extra['_networkLogFields'];
        if (currentFields is Map<String, dynamic>) {
          currentFields['webViewCacheMode'] = fetchCacheMode;
        } else {
          final mergedFields = <String, dynamic>{};
          if (currentFields is Map) {
            currentFields.forEach((key, value) {
              if (key is String) {
                mergedFields[key] = value;
              }
            });
          }
          mergedFields['webViewCacheMode'] = fetchCacheMode;
          options.extra['_networkLogFields'] = mergedFields;
        }
      }

      // 构建 body
      final bodyPlan = await _buildRequestBodyPlan(
        options,
        requestStream,
        method: method,
        requestId: requestId,
        requestUri: requestUri,
      );
      final bodyScript = bodyPlan.script;

      final completer = Completer<String>();
      _pendingRequests[requestId] = completer;

      final isBinary = options.responseType == ResponseType.bytes;

      final script =
          '''
      (async function() {
        try {
          const fetchOptions = {
            method: '$method',
            headers: ${jsonEncode(headersMap)},
            credentials: 'include'${fetchCacheMode != null ? ",\n            cache: ${jsonEncode(fetchCacheMode)}" : ''}
          };
          $bodyScript

          // fetch() 会丢弃手动设置的 User-Agent，若请求携带 x-dynamic-sign，
          // 则使用 WebView 实际发送的 navigator.userAgent 与最终 body 重算签名。
          const dynamicSignKeys = Object.keys(fetchOptions.headers).filter(
            (key) => key.toLowerCase() === 'x-dynamic-sign'
          );
          if (dynamicSignKeys.length > 0 && typeof crypto !== 'undefined' && crypto.subtle) {
            try {
              const bodyText = typeof fetchOptions.body === 'string' ? fetchOptions.body : '';
              const signPayload = [${jsonEncode(method)}, ${jsonEncode(url)}, navigator.userAgent || '', bodyText].join('\\n\\n');
              const digest = await crypto.subtle.digest('SHA-1', new TextEncoder().encode(signPayload));
              const signHex = Array.from(new Uint8Array(digest))
                .map((b) => b.toString(16).padStart(2, '0'))
                .join('');
              for (const key of dynamicSignKeys) {
                delete fetchOptions.headers[key];
              }
              fetchOptions.headers['x-dynamic-sign'] = signHex;
            } catch (_) {}
          }

          const response = await fetch('$url', fetchOptions);

          let bodyData;
          let isBase64 = false;

          if ($isBinary) {
            const buffer = await response.arrayBuffer();
            const bytes = new Uint8Array(buffer);
            const len = bytes.byteLength;
            const chunks = [];
            const chunkSize = 8192;
            for (let i = 0; i < len; i += chunkSize) {
              chunks.push(String.fromCharCode.apply(null, bytes.subarray(i, i + chunkSize)));
            }
            bodyData = window.btoa(chunks.join(''));
            isBase64 = true;
          } else {
            bodyData = await response.text();
          }

          const headersObj = {};
          response.headers.forEach((v, k) => headersObj[k] = v);

          const result = JSON.stringify({
            ok: true,
            status: response.status,
            statusText: response.statusText,
            headers: headersObj,
            body: bodyData,
            isBase64: isBase64
          });

          window.flutter_inappwebview.callHandler('fetchResult', {
            requestId: '$requestId',
            result: result
          });
        } catch (e) {
          window.flutter_inappwebview.callHandler('fetchResult', {
            requestId: '$requestId',
            result: JSON.stringify({ok: false, error: e.toString()})
          });
        }
      })();
    ''';

      debugPrint(
        '[WebViewAdapter] Fetching: $method $url (id: $requestId, binary: $isBinary)',
      );

      await _controller!.evaluateJavascript(source: script);

      // 超时从 RequestOptions 读取，默认 30 秒
      final timeout =
          options.receiveTimeout ??
          options.connectTimeout ??
          const Duration(seconds: 30);

      final resultStr = await completer.future.timeout(
        timeout,
        onTimeout: () {
          _pendingRequests.remove(requestId);
          throw DioException(
            requestOptions: options,
            error: 'WebView request timeout',
            type: DioExceptionType.receiveTimeout,
          );
        },
      );

      final responseData = jsonDecode(resultStr) as Map<String, dynamic>;

      if (responseData['ok'] != true) {
        throw DioException(
          requestOptions: options,
          error: responseData['error']?.toString() ?? 'Unknown error',
          type: DioExceptionType.unknown,
        );
      }

      final statusCode = responseData['status'] as int? ?? 200;
      final bodyContent = responseData['body'] as String? ?? '';
      final isBase64 = responseData['isBase64'] as bool? ?? false;

      final responseHeaders = <String, List<String>>{};

      if (responseData['headers'] is Map) {
        (responseData['headers'] as Map).forEach((key, value) {
          responseHeaders[key.toString()] = [value.toString()];
        });
      }

      _throwIfSessionExpired(options);

      // 响应后 Cookie 回写移出关键返回路径：异步合并执行，不再阻塞首屏渲染。
      if (shouldSyncAppCookies) {
        _scheduleBackgroundCriticalCookieSync(
          url,
          force: method != 'GET' && method != 'HEAD',
          requestGeneration: options.extra['_sessionGeneration'] as int?,
        );
      }

      debugPrint('[WebViewAdapter] Response: $statusCode (binary: $isBase64)');

      if (isBase64) {
        final bytes = base64Decode(bodyContent);
        return ResponseBody.fromBytes(
          bytes,
          statusCode,
          headers: responseHeaders,
        );
      } else {
        return ResponseBody.fromString(
          bodyContent,
          statusCode,
          headers: responseHeaders,
        );
      }
    } finally {
      _inFlightRequests = (_inFlightRequests - 1).clamp(0, 1 << 30);
      _scheduleIdleReleaseIfUnused();
    }
  }

  Future<ResponseBody?> _tryConsumeInitialLoadedPage(
    RequestOptions options, {
    required String url,
    required String method,
    required Uri requestUri,
    required bool shouldSyncAppCookies,
  }) async {
    if (!_initialPageAvailable ||
        _initialPageUri == null ||
        _initialPageLoadedAt == null) {
      return null;
    }
    if (method != 'GET' || options.responseType == ResponseType.bytes) {
      return null;
    }
    if (options.extra['skipInitialPageReuse'] == true) {
      return null;
    }
    final requestedCacheMode = options.extra[fetchCacheModeExtraKey]
        ?.toString()
        .trim()
        .toLowerCase();
    if (requestedCacheMode == 'reload') {
      return null;
    }
    if (DateTime.now().difference(_initialPageLoadedAt!) >
        _initialPageReuseTtl) {
      _initialPageAvailable = false;
      return null;
    }
    if (!canReuseInitialPageUri(requestUri, _initialPageUri!)) {
      return null;
    }

    // 仅允许消费一次，防止并发请求重复读取
    _initialPageAvailable = false;

    final controller = _controller;
    if (controller == null) return null;

    try {
      final rawHtml = await controller.evaluateJavascript(
        source:
            'document.documentElement ? document.documentElement.outerHTML : ""',
      );
      final html = rawHtml is String ? rawHtml : null;
      if (html == null || !isReusableInitialHtml(html)) {
        return null;
      }

      _throwIfSessionExpired(options);

      if (shouldSyncAppCookies) {
        _scheduleBackgroundCriticalCookieSync(
          url,
          force: false,
          requestGeneration: options.extra['_sessionGeneration'] as int?,
        );
      }

      debugPrint('[WebViewAdapter] Reused initial loaded page HTML for $url');
      return ResponseBody.fromString(
        '<!DOCTYPE html>\n$html',
        200,
        headers: const {
          'content-type': ['text/html; charset=utf-8'],
        },
      );
    } catch (e) {
      debugPrint('[WebViewAdapter] Failed to reuse initial page HTML: $e');
      return null;
    }
  }

  Future<void> _syncAppCookiesIfNeeded(
    Uri requestUri, {
    bool force = false,
  }) async {
    final queue = RawSetCookieQueue.instance;
    final jar = CookieJarService();
    if (!jar.isInitialized) {
      await jar.initialize();
    }

    final canonicalCookies = await jar.loadCanonicalCookiesForRequest(
      requestUri,
    );
    final cookieHash = computeCookieFingerprint(canonicalCookies);
    final queueGeneration = queue.mutationGeneration;
    final authGeneration = AuthSession().generation;
    final hasPendingQueue = queue.hasPendingEntries;

    if (!force &&
        _hasCompletedInitialCookieSync &&
        !hasPendingQueue &&
        queueGeneration == _lastSyncedQueueGeneration &&
        authGeneration == _lastSyncedAuthGeneration &&
        cookieHash == _lastSyncedCookieHash) {
      return;
    }

    final written = await queue.flushToWebView(
      allowJarFallback: !hasPendingQueue,
    );
    final repaired = await _repairDuplicatedSessionCookiesIfNeeded(
      requestUri,
      force: force || hasPendingQueue || !_hasCompletedInitialCookieSync,
    );
    if (written == 0 && !repaired) {
      await _syncCookiesFromJar(
        requestUri,
        preloadedCookies: canonicalCookies,
      );
    }

    _lastSyncedCookieHash = cookieHash;
    _lastSyncedQueueGeneration = queue.mutationGeneration;
    _lastSyncedAuthGeneration = authGeneration;
    _hasCompletedInitialCookieSync = true;
  }

  void _cancelIdleTimer() {
    _idleTimer?.cancel();
    _idleTimer = null;
  }

  void _scheduleIdleReleaseIfUnused() {
    if (!_isInitialized ||
        _inFlightRequests > 0 ||
        _pendingRequests.isNotEmpty ||
        idleTimeout <= Duration.zero) {
      return;
    }
    _idleTimer?.cancel();
    _idleTimer = Timer(idleTimeout, _handleIdleTimeout);
  }

  void _handleIdleTimeout() {
    _idleTimer = null;
    if (!_isInitialized ||
        _inFlightRequests > 0 ||
        _pendingRequests.isNotEmpty) {
      return;
    }

    final activeSync = _activeCriticalCookieSync;
    if (activeSync != null) {
      unawaited(
        activeSync.whenComplete(() {
          if (_isInitialized &&
              _inFlightRequests == 0 &&
              _pendingRequests.isEmpty &&
              _activeCriticalCookieSync == null) {
            _releaseIdleWebView();
          }
        }),
      );
      return;
    }

    _releaseIdleWebView();
  }

  void _releaseIdleWebView() {
    debugPrint(
      '[WebViewAdapter] Releasing idle WebView after ${idleTimeout.inSeconds}s',
    );
    _headlessWebView?.dispose();
    _headlessWebView = null;
    _controller = null;
    _isInitialized = false;
    _initCompleter = null;
    _initialPageAvailable = false;
    _initialPageUri = null;
    _initialPageLoadedAt = null;
    _lastSyncedCookieHash = null;
    _lastSyncedQueueGeneration = -1;
    _lastSyncedAuthGeneration = -1;
    _hasCompletedInitialCookieSync = false;
    _lastCriticalCookieSyncAt = null;
    _lastSessionCookieRepairAt = null;
    _pendingCriticalCookieSyncUrl = null;
    _pendingCriticalCookieSyncGeneration = null;
    _pendingCriticalCookieSyncForce = false;
  }

  @override
  void close({bool force = false}) {
    _cancelIdleTimer();
    _headlessWebView?.dispose();
    _headlessWebView = null;
    _controller = null;
    _isInitialized = false;
    _initialPageAvailable = false;
    _initialPageUri = null;
    _initialPageLoadedAt = null;
    _lastSyncedCookieHash = null;
    _lastSyncedQueueGeneration = -1;
    _lastSyncedAuthGeneration = -1;
    _hasCompletedInitialCookieSync = false;
    if (_initCompleter != null && !_initCompleter!.isCompleted) {
      _initCompleter!.completeError(StateError('WebView adapter closed'));
    }
    _initCompleter = null;
    _activeCriticalCookieSync = null;
    _lastCriticalCookieSyncAt = null;
    _pendingCriticalCookieSyncUrl = null;
    _pendingCriticalCookieSyncGeneration = null;
    _pendingCriticalCookieSyncForce = false;
    _activeSessionCookieRepair = null;
    _lastSessionCookieRepairAt = null;
    for (final completer in _pendingRequests.values) {
      if (!completer.isCompleted) {
        completer.completeError('WebView adapter closed');
      }
    }
    _pendingRequests.clear();
  }

  bool _shouldSyncAppCookies(Uri requestUri, Uri baseUri) {
    final requestHost = requestUri.host;
    final baseHost = baseUri.host;
    if (requestHost.isEmpty || baseHost.isEmpty) {
      return false;
    }
    return requestHost == baseHost || requestHost.endsWith('.$baseHost');
  }

  /// 通过全平台 CookieManager API 写入 cookie
  Future<void> _syncCookiesViaCookieManager(
    String url,
    String cookieHeader,
  ) async {
    try {
      final cookieManager = _resolveCookieManager();
      final webUri = WebUri(url);
      final cookies = cookieHeader.split('; ');
      for (final cookie in cookies) {
        final parts = cookie.split('=');
        if (parts.length >= 2) {
          final name = parts[0].trim();
          final value = parts.sublist(1).join('=').trim();
          await cookieManager.setCookie(url: webUri, name: name, value: value);
        }
      }
    } catch (e) {
      debugPrint('[WebViewAdapter] Failed to sync cookies: $e');
    }
  }

  Future<_RequestBodyPlan> _buildRequestBodyPlan(
    RequestOptions options,
    Stream<Uint8List>? requestStream, {
    required String method,
    required String requestId,
    required Uri requestUri,
  }) async {
    if (method == 'GET' || method == 'HEAD') {
      return const _RequestBodyPlan(script: '');
    }

    final directBodyScript = await _buildDirectBodyScript(options);
    if (directBodyScript != null) {
      return _RequestBodyPlan(script: directBodyScript);
    }

    final streamedBodyScript = await _buildStreamedBodyScript(
      requestStream,
      requestId: requestId,
      requestUri: requestUri,
    );
    if (streamedBodyScript != null) {
      return _RequestBodyPlan(script: streamedBodyScript);
    }

    final requestBytes = await _readRequestBytes(requestStream);
    if (requestBytes != null && requestBytes.isNotEmpty) {
      final bodyBase64 = base64Encode(requestBytes);
      return _RequestBodyPlan(
        script:
            '''
          const bodyBytes = Uint8Array.from(
            atob(${jsonEncode(bodyBase64)}),
            (char) => char.charCodeAt(0)
          );
          const contentTypeHeader = Object.entries(fetchOptions.headers).find(
            ([key]) => key.toLowerCase() === 'content-type'
          );
          const contentType = contentTypeHeader ? String(contentTypeHeader[1] ?? '') : '';
          if (
            /application\\/x-www-form-urlencoded/i.test(contentType) ||
            /application\\/json/i.test(contentType) ||
            /^text\\//i.test(contentType)
          ) {
            fetchOptions.body = new TextDecoder().decode(bodyBytes);
          } else {
            fetchOptions.body = contentType
              ? new Blob([bodyBytes], { type: contentType })
              : new Blob([bodyBytes]);
          }
      ''',
      );
    }

    if (options.data == null) {
      return const _RequestBodyPlan(script: '');
    }

    return _RequestBodyPlan(
      script: "fetchOptions.body = ${jsonEncode(options.data.toString())};",
    );
  }

  Future<String?> _buildStreamedBodyScript(
    Stream<Uint8List>? requestStream, {
    required String requestId,
    required Uri requestUri,
  }) async {
    if (requestStream == null) {
      return null;
    }

    final controller = _controller;
    if (controller == null) {
      return null;
    }

    WebMessageChannel? channel;
    var transferStarted = false;

    try {
      await _installRequestBodyBridge(controller);

      channel = await controller.createWebMessageChannel();
      if (channel == null) {
        return null;
      }

      final port = channel.port1;
      final readyCompleter = Completer<void>();
      final completeCompleter = Completer<void>();
      final errorCompleter = Completer<String>();

      await port.setWebMessageCallback((message) async {
        final payload = message?.data;
        if (payload is! String || payload.isEmpty) return;
        try {
          final decoded = jsonDecode(payload);
          if (decoded is! Map) return;
          final kind = decoded['kind']?.toString();
          if (kind == 'ready' && !readyCompleter.isCompleted) {
            readyCompleter.complete();
          } else if (kind == 'complete' && !completeCompleter.isCompleted) {
            completeCompleter.complete();
          } else if (kind == 'error' && !errorCompleter.isCompleted) {
            errorCompleter.complete(decoded['error']?.toString() ?? 'unknown');
          }
        } catch (_) {}
      });

      final origin = requestUri.origin;
      await controller.postWebMessage(
        message: WebMessage(
          data: '__fluxseek:body:$requestId',
          ports: [channel.port2],
        ),
        targetOrigin: WebUri(origin),
      );

      await _awaitRequestBodyPortReady(
        readyCompleter,
        errorCompleter,
        requestId: requestId,
      );

      transferStarted = true;
      await _pipeRequestStreamToPort(requestStream, port);

      await _postRequestBodyControlMessage(port, {
        'kind': 'complete',
        'requestId': requestId,
      });

      await _awaitRequestBodyTransferComplete(
        completeCompleter,
        errorCompleter,
        requestId: requestId,
      );

      return 'fetchOptions.body = window.__fluxseekTakeRequestBody(${jsonEncode(requestId)});';
    } catch (e) {
      if (!transferStarted) {
        debugPrint(
          '[WebViewAdapter] Stream bridge unavailable, fallback to base64: $e',
        );
        return null;
      }
      rethrow;
    } finally {
      channel?.dispose();
    }
  }

  Future<String?> _buildDirectBodyScript(RequestOptions options) async {
    final data = options.data;
    if (data == null || data is FormData) {
      return null;
    }
    if (data is Uint8List || data is List<int>) {
      return null;
    }

    final bodyText = await Transformer.defaultTransformRequest(
      options,
      (object) => jsonEncode(object),
    );
    return "fetchOptions.body = ${jsonEncode(bodyText)};";
  }

  Future<void> _installRequestBodyBridge(
    InAppWebViewController controller,
  ) async {
    await controller.evaluateJavascript(
      source: '''
        (function() {
          if (window.__fluxseekRequestBodyBridgeInstalled) return;
          window.__fluxseekRequestBodyBridgeInstalled = true;
          window.__fluxseekRequestBodyTransfers = new Map();

          function ensureState(requestId) {
            var state = window.__fluxseekRequestBodyTransfers.get(requestId);
            if (!state) {
              state = {
                chunks: [],
                body: null
              };
              window.__fluxseekRequestBodyTransfers.set(requestId, state);
            }
            return state;
          }

          window.__fluxseekTakeRequestBody = function(requestId) {
            var state = window.__fluxseekRequestBodyTransfers.get(requestId);
            if (!state || state.body === null) {
              throw new Error('Request body not ready for request ' + requestId);
            }
            var body = state.body;
            window.__fluxseekRequestBodyTransfers.delete(requestId);
            return body;
          };

          window.addEventListener('message', function(event) {
            if (typeof event.data !== 'string' || !event.data.startsWith('__fluxseek:body:')) {
              return;
            }

            var requestId = event.data.substring('__fluxseek:body:'.length);
            var port = event.ports && event.ports[0];
            if (!port) return;

            var state = ensureState(requestId);
            state.chunks = [];
            state.body = null;

            port.onmessage = function(portEvent) {
              try {
                var payload = portEvent.data;
                if (typeof payload === 'string') {
                  var message = JSON.parse(payload);
                  switch (message.kind) {
                    case 'complete':
                      state.body = new Blob(state.chunks);
                      state.chunks = [];
                      port.postMessage(JSON.stringify({ kind: 'complete', requestId: requestId }));
                      break;
                  }
                  return;
                }

                if (payload instanceof ArrayBuffer) {
                  state.chunks.push(payload);
                  return;
                }

                if (ArrayBuffer.isView(payload)) {
                  state.chunks.push(payload.buffer.slice(
                    payload.byteOffset,
                    payload.byteOffset + payload.byteLength
                  ));
                }
              } catch (error) {
                port.postMessage(JSON.stringify({
                  kind: 'error',
                  requestId: requestId,
                  error: String(error)
                }));
              }
            };

            if (port.start) {
              port.start();
            }
            port.postMessage(JSON.stringify({ kind: 'ready', requestId: requestId }));
          });
        })();
      ''',
    );
  }

  Future<void> _postRequestBodyControlMessage(
    WebMessagePort port,
    Map<String, dynamic> payload,
  ) {
    return port.postMessage(WebMessage(data: jsonEncode(payload)));
  }

  Future<void> _awaitRequestBodyPortReady(
    Completer<void> readyCompleter,
    Completer<String> errorCompleter, {
    required String requestId,
  }) async {
    await Future.any([
      readyCompleter.future,
      errorCompleter.future.then<void>((error) {
        throw StateError(
          'Request body port setup failed for request $requestId: $error',
        );
      }),
    ]).timeout(
      const Duration(seconds: 5),
      onTimeout: () => throw TimeoutException(
        'Request body port setup timeout for request $requestId',
      ),
    );
  }

  Future<void> _awaitRequestBodyTransferComplete(
    Completer<void> completeCompleter,
    Completer<String> errorCompleter, {
    required String requestId,
  }) async {
    await Future.any([
      completeCompleter.future,
      errorCompleter.future.then<void>((error) {
        throw StateError(
          'Request body transfer failed for request $requestId: $error',
        );
      }),
    ]).timeout(
      const Duration(seconds: 30),
      onTimeout: () => throw TimeoutException(
        'Request body transfer timeout for request $requestId',
      ),
    );
  }

  Future<void> _pipeRequestStreamToPort(
    Stream<Uint8List> requestStream,
    WebMessagePort port,
  ) async {
    const targetChunkBytes = 64 * 1024;

    var bufferedLength = 0;
    var builder = BytesBuilder(copy: false);

    Future<void> flush() async {
      if (bufferedLength == 0) {
        return;
      }
      final bytes = builder.takeBytes();
      builder = BytesBuilder(copy: false);
      bufferedLength = 0;
      await port.postMessage(
        WebMessage(data: bytes, type: WebMessageType.ARRAY_BUFFER),
      );
    }

    await for (final chunk in requestStream) {
      if (chunk.isEmpty) {
        continue;
      }
      if (chunk.length >= targetChunkBytes) {
        await flush();
        await port.postMessage(
          WebMessage(data: chunk, type: WebMessageType.ARRAY_BUFFER),
        );
        continue;
      }

      if (bufferedLength + chunk.length > targetChunkBytes &&
          bufferedLength > 0) {
        await flush();
      }

      builder.add(chunk);
      bufferedLength += chunk.length;

      if (bufferedLength >= targetChunkBytes) {
        await flush();
      }
    }

    await flush();
  }

  @visibleForTesting
  static String? resolveFetchCacheMode(RequestOptions options) {
    final requestedMode = options.extra[fetchCacheModeExtraKey]
        ?.toString()
        .trim()
        .toLowerCase();
    if (requestedMode != null && requestedMode.isNotEmpty) {
      if (_supportedFetchCacheModes.contains(requestedMode)) {
        return requestedMode;
      }
      debugPrint(
        '[WebViewAdapter] Ignore unsupported fetch cache mode: $requestedMode',
      );
    }

    final method = options.method.toUpperCase();
    if (method == 'GET' || method == 'HEAD') {
      return defaultApiFetchCacheMode;
    }
    return null;
  }

  Future<Uint8List?> _readRequestBytes(Stream<Uint8List>? requestStream) async {
    if (requestStream == null) return null;

    final builder = BytesBuilder(copy: false);
    await for (final chunk in requestStream) {
      if (chunk.isNotEmpty) {
        builder.add(chunk);
      }
    }
    return builder.isEmpty ? null : builder.takeBytes();
  }

  Map<String, String> _buildBrowserSafeHeaders(Map<String, dynamic> headers) {
    final headersMap = <String, String>{};
    final droppedHeaders = <String>[];

    headers.forEach((key, value) {
      if (value == null) return;
      if (_isForbiddenBrowserHeader(key)) {
        droppedHeaders.add(key);
        return;
      }
      headersMap[key] = value.toString();
    });

    if (droppedHeaders.isNotEmpty) {
      debugPrint(
        '[WebViewAdapter] Dropped browser-managed headers: '
        '${droppedHeaders.join(', ')}',
      );
    }

    return headersMap;
  }

  bool _isForbiddenBrowserHeader(String key) {
    final normalized = key.trim().toLowerCase();
    if (_forbiddenBrowserHeaders.contains(normalized)) {
      return true;
    }
    return normalized.startsWith('sec-') || normalized.startsWith('proxy-');
  }

  CookieManager _resolveCookieManager() {
    return Platform.isWindows
        ? WindowsWebViewEnvironmentService.instance.cookieManager
        : CookieManager.instance();
  }

  Future<void> _syncCookiesFromJar(
    Uri requestUri, {
    List<CanonicalCookie>? preloadedCookies,
  }) async {
    final List<CanonicalCookie> cookies;
    if (preloadedCookies != null) {
      cookies = preloadedCookies;
    } else {
      final jar = CookieJarService();
      if (!jar.isInitialized) {
        await jar.initialize();
      }
      cookies = await jar.loadCanonicalCookiesForRequest(requestUri);
    }
    if (cookies.isEmpty) return;

    final cookieManager = _resolveCookieManager();
    var synced = 0;

    for (final cookie in cookies) {
      try {
        await _writeCanonicalCookieToWebView(cookieManager, requestUri, cookie);
        synced++;
      } catch (e) {
        debugPrint(
          '[WebViewAdapter] Failed to backfill cookie ${cookie.name} to WebView: $e',
        );
      }
    }

    if (synced > 0) {
      debugPrint('[WebViewAdapter] Backfilled $synced cookies from jar');
    }
  }

  HTTPCookieSameSitePolicy? _toWebViewSameSite(CookieSameSite sameSite) {
    switch (sameSite) {
      case CookieSameSite.lax:
        return HTTPCookieSameSitePolicy.LAX;
      case CookieSameSite.strict:
        return HTTPCookieSameSitePolicy.STRICT;
      case CookieSameSite.none:
        return HTTPCookieSameSitePolicy.NONE;
      case CookieSameSite.unspecified:
        return null;
    }
  }

  Future<void> _writeCanonicalCookieToWebView(
    CookieManager cookieManager,
    Uri requestUri,
    CanonicalCookie cookie,
  ) async {
    final cookieUri = Uri(
      scheme: requestUri.scheme,
      host: requestUri.host,
      port: requestUri.hasPort ? requestUri.port : null,
      path: cookie.path.isEmpty ? '/' : cookie.path,
    );

    await cookieManager.setCookie(
      url: WebUri(cookieUri.toString()),
      name: cookie.name,
      value: cookie.value,
      path: cookie.path.isEmpty ? '/' : cookie.path,
      domain: cookie.hostOnly ? null : cookie.domain,
      expiresDate: cookie.expiresAt?.millisecondsSinceEpoch,
      maxAge: cookie.maxAge,
      isSecure: cookie.secure,
      isHttpOnly: cookie.httpOnly,
      sameSite: _toWebViewSameSite(cookie.sameSite),
    );
  }

  Future<void> _runStartupSessionCookieSelfCheck({
    required String reason,
  }) async {
    final requestUri = Uri.parse(AppConstants.baseUrl);
    final duplicates = await _scanDuplicateSessionCookies(requestUri);
    final duplicateNames = duplicates.keys.toList(growable: false)..sort();

    LogWriter.instance.write({
      'timestamp': DateTime.now().toIso8601String(),
      'level': duplicateNames.isEmpty ? 'info' : 'warning',
      'type': 'cookie_trace',
      'event': 'startup_session_cookie_self_check',
      'message': duplicateNames.isEmpty
          ? '启动时未发现重复 session cookie'
          : '启动时发现重复 session cookie，准备修复',
      'reason': reason,
      'url': requestUri.toString(),
      'duplicateNames': duplicateNames,
      'duplicateCount': duplicates.values.fold<int>(
        0,
        (sum, cookies) => sum + cookies.length,
      ),
    });

    if (duplicates.isEmpty) {
      return;
    }

    final repaired = await _repairDuplicatedSessionCookies(
      requestUri,
      preloadedDuplicates: duplicates,
    );
    if (repaired) {
      await AuthIssueNoticeService.instance.recordSessionCookieRepair(
        cookieNames: duplicateNames,
        source: reason,
      );
    }
    LogWriter.instance.write({
      'timestamp': DateTime.now().toIso8601String(),
      'level': repaired ? 'warning' : 'error',
      'type': 'cookie_trace',
      'event': 'startup_session_cookie_self_check_result',
      'message': repaired
          ? '启动时重复 session cookie 已修复'
          : '启动时重复 session cookie 修复失败',
      'reason': reason,
      'url': requestUri.toString(),
      'duplicateNames': duplicateNames,
      'repaired': repaired,
    });
  }

  Future<bool> _repairDuplicatedSessionCookiesIfNeeded(
    Uri requestUri, {
    bool force = false,
  }) async {
    final active = _activeSessionCookieRepair;
    if (active != null) {
      return active;
    }

    final lastRepairAt = _lastSessionCookieRepairAt;
    if (!force &&
        lastRepairAt != null &&
        DateTime.now().difference(lastRepairAt) < _duplicateRepairThrottle) {
      return false;
    }

    final future = _repairDuplicatedSessionCookies(requestUri).onError((
      Object error,
      StackTrace stackTrace,
    ) {
      debugPrint('[WebViewAdapter] Session cookie repair failed: $error');
      return false;
    });
    _activeSessionCookieRepair = future;

    try {
      return await future;
    } finally {
      _lastSessionCookieRepairAt = DateTime.now();
      if (identical(_activeSessionCookieRepair, future)) {
        _activeSessionCookieRepair = null;
      }
    }
  }

  Future<bool> _repairDuplicatedSessionCookies(
    Uri requestUri, {
    Map<String, List<Cookie>>? preloadedDuplicates,
  }) async {
    final cookieManager = _resolveCookieManager();
    final duplicates =
        preloadedDuplicates ?? await _scanDuplicateSessionCookies(requestUri);
    if (duplicates.isEmpty) {
      return false;
    }

    final jar = CookieJarService();
    if (!jar.isInitialized) {
      await jar.initialize();
    }

    final canonicalCookies = await jar.loadCanonicalCookiesForRequest(
      requestUri,
    );
    final canonicalByName = <String, CanonicalCookie>{
      for (final cookie in canonicalCookies)
        if (CookieJarService.sessionCookieNames.contains(cookie.name) &&
            cookie.value.isNotEmpty)
          cookie.name: cookie,
    };

    final affectedNames = duplicates.keys.toSet();
    for (final entry in duplicates.entries) {
      final selected =
          canonicalByName[entry.key] ??
          _selectCanonicalCookieFromWebView(entry.value, requestUri);
      _logDuplicateSessionCookies(
        requestUri: requestUri,
        name: entry.key,
        cookies: entry.value,
        selected: selected,
      );
    }

    await RawSetCookieQueue.instance.clearCookieNames(affectedNames);

    final cookiesToRestore = <CanonicalCookie>[];
    for (final name in affectedNames) {
      await jar.deleteWebViewCookie(name);

      final canonical =
          canonicalByName[name] ??
          _selectCanonicalCookieFromWebView(duplicates[name]!, requestUri);
      if (canonical == null) {
        continue;
      }

      if (!canonicalByName.containsKey(name)) {
        await jar.setCookie(
          canonical.name,
          canonical.value,
          url: canonical.originUrl ?? requestUri.toString(),
          domain: canonical.hostOnly ? null : canonical.domain,
          path: canonical.path,
          expires: canonical.expiresAt,
          secure: canonical.secure,
          httpOnly: canonical.httpOnly,
        );
      }
      cookiesToRestore.add(canonical);
    }

    for (final cookie in cookiesToRestore) {
      await _writeCanonicalCookieToWebView(cookieManager, requestUri, cookie);
    }

    return true;
  }

  Future<Map<String, List<Cookie>>> _scanDuplicateSessionCookies(
    Uri requestUri,
  ) async {
    final cookieManager = _resolveCookieManager();
    final strategy = PlatformCookieStrategy.create();
    final webViewCookies = await strategy.readCookiesFromWebView(
      cookieManager,
      requestUri.toString(),
    );

    final duplicates = <String, List<Cookie>>{};
    for (final cookie in webViewCookies) {
      final name = cookie.name;
      if (!CookieJarService.sessionCookieNames.contains(name)) continue;
      final value = cookie.value?.toString() ?? '';
      if (value.isEmpty) continue;
      duplicates.putIfAbsent(name, () => <Cookie>[]).add(cookie);
    }
    duplicates.removeWhere((_, cookies) => cookies.length < 2);
    return duplicates;
  }

  CanonicalCookie? _selectCanonicalCookieFromWebView(
    List<Cookie> cookies,
    Uri requestUri,
  ) {
    if (cookies.isEmpty) return null;
    final selected = [...cookies]
      ..sort((a, b) {
        final scoreDiff =
            _scoreSessionCookie(b, requestUri.host) -
            _scoreSessionCookie(a, requestUri.host);
        if (scoreDiff != 0) return scoreDiff;

        final pathDiff = (b.path?.length ?? 1).compareTo(a.path?.length ?? 1);
        if (pathDiff != 0) return pathDiff;

        return (b.value?.length ?? 0).compareTo(a.value?.length ?? 0);
      });

    final cookie = selected.first;
    final value = cookie.value?.toString() ?? '';
    if (value.isEmpty) return null;

    final normalizedDomain = CookieJarService.normalizeWebViewCookieDomain(
      cookie.domain,
    );
    final expires = CookieJarService.parseWebViewCookieExpires(
      cookie.expiresDate,
    );

    return CanonicalCookie(
      name: cookie.name,
      value: value,
      domain: normalizedDomain ?? requestUri.host,
      path: cookie.path?.isNotEmpty == true ? cookie.path! : '/',
      expiresAt: expires?.toUtc(),
      secure: cookie.isSecure ?? requestUri.scheme == 'https',
      httpOnly: cookie.isHttpOnly ?? false,
      sameSite: CookieSameSite.unspecified,
      hostOnly: normalizedDomain == null || normalizedDomain.isEmpty,
      persistent: expires != null,
      originUrl: requestUri.toString(),
    );
  }

  int _scoreSessionCookie(Cookie cookie, String requestHost) {
    var score = 0;
    final value = cookie.value?.toString() ?? '';
    if (value.isNotEmpty) score += 100000;

    final expires = CookieJarService.parseWebViewCookieExpires(
      cookie.expiresDate,
    );
    if (expires == null || expires.isAfter(DateTime.now())) {
      score += 50000;
    }

    final normalizedDomain = CookieJarService.normalizeWebViewCookieDomain(
      cookie.domain,
    );
    if (normalizedDomain == null || normalizedDomain.isEmpty) {
      score += 40000;
    } else if (normalizedDomain == requestHost) {
      score += 30000 + normalizedDomain.length;
    } else if (requestHost.endsWith('.$normalizedDomain')) {
      score += 20000 + normalizedDomain.length;
    } else {
      score += normalizedDomain.length;
    }

    if (cookie.isHttpOnly == true) score += 500;
    if (cookie.isSecure == true) score += 250;
    score += cookie.path?.length ?? 1;
    score += value.length;
    return score;
  }

  void _logDuplicateSessionCookies({
    required Uri requestUri,
    required String name,
    required List<Cookie> cookies,
    required CanonicalCookie? selected,
  }) {
    LogWriter.instance.write({
      'timestamp': DateTime.now().toIso8601String(),
      'level': 'warning',
      'type': 'cookie_conflict',
      'event': 'duplicate_session_cookie_in_webview',
      'message': '检测到 WebView 重复会话 Cookie，已尝试清理并重建',
      'url': requestUri.toString(),
      'host': requestUri.host,
      'name': name,
      'duplicateCount': cookies.length,
      if (selected != null)
        'selected': {
          'domain': selected.domain,
          'path': selected.path,
          'valueLength': selected.value.length,
          'hostOnly': selected.hostOnly,
        },
      'cookies': cookies
          .map(
            (cookie) => {
              'domain': cookie.domain,
              'path': cookie.path,
              'valueLength': cookie.value?.length ?? 0,
              'httpOnly': cookie.isHttpOnly,
              'secure': cookie.isSecure,
              'expiresDate': cookie.expiresDate,
            },
          )
          .toList(growable: false),
    });
  }

  void _throwIfSessionExpired(RequestOptions options) {
    final requestGeneration = options.extra['_sessionGeneration'] as int?;
    if (requestGeneration != null &&
        !AuthSession().isValid(requestGeneration)) {
      throw DioException(
        requestOptions: options,
        type: DioExceptionType.cancel,
        error:
            '会话已过期 (gen=$requestGeneration, current=${AuthSession().generation})',
      );
    }
  }

  /// 非阻塞异步合并回写关键 Cookie，避免把 MethodChannel 与磁盘落盘叠加到接口响应延迟。
  void _scheduleBackgroundCriticalCookieSync(
    String currentUrl, {
    bool force = false,
    int? requestGeneration,
  }) {
    final controller = _controller;
    if (controller == null) return;

    if (!force) {
      final lastSyncAt = _lastCriticalCookieSyncAt;
      if (lastSyncAt != null &&
          DateTime.now().difference(lastSyncAt) <
              _backgroundCookieSyncThrottle) {
        return;
      }
    }

    if (_activeCriticalCookieSync != null) {
      if (force) {
        _pendingCriticalCookieSyncUrl = currentUrl;
        _pendingCriticalCookieSyncGeneration = requestGeneration;
        _pendingCriticalCookieSyncForce = true;
      }
      return;
    }

    final future = BoundarySyncService.instance
        .syncFromWebView(
          currentUrl: currentUrl,
          controller: controller,
          cookieNames: CookieJarService.criticalCookieNames,
          requestGeneration: requestGeneration,
        )
        .catchError((Object error) {
          debugPrint('[WebViewAdapter] Background cookie sync failed: $error');
        });

    late final Future<void> tracked;
    tracked = future.whenComplete(() {
      _lastCriticalCookieSyncAt = DateTime.now();
      if (identical(_activeCriticalCookieSync, tracked)) {
        _activeCriticalCookieSync = null;
      }
      final pendingUrl = _pendingCriticalCookieSyncUrl;
      if (pendingUrl != null && _controller != null) {
        final pendingGen = _pendingCriticalCookieSyncGeneration;
        final pendingForce = _pendingCriticalCookieSyncForce;
        _pendingCriticalCookieSyncUrl = null;
        _pendingCriticalCookieSyncGeneration = null;
        _pendingCriticalCookieSyncForce = false;
        _scheduleBackgroundCriticalCookieSync(
          pendingUrl,
          force: pendingForce,
          requestGeneration: pendingGen,
        );
      }
    });
    _activeCriticalCookieSync = tracked;
    unawaited(tracked);
  }
}

class _RequestBodyPlan {
  const _RequestBodyPlan({required this.script});

  final String script;
}
