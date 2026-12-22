import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:ua_client_hints/ua_client_hints.dart';
import 'config/site_customization.dart';
import 'config/sites/nodeseek.dart';
import 'services/windows_webview_environment_service.dart';

/// 站点能力开关
class SiteFeatures {
  const SiteFeatures({
    required this.nodeSeekRewards,
    required this.connectStats,
  });

  final bool nodeSeekRewards;
  final bool connectStats;
}

/// 应用常量
class AppConstants {
  /// 当前站点自定义配置
  static final SiteCustomization siteCustomization = nodeseekCustomization;

  /// 当前站点能力
  static const SiteFeatures siteFeatures = SiteFeatures(
    nodeSeekRewards: false,
    connectStats: false,
  );

  static const String appName = 'FluxSeek';
  static const String siteName = 'NodeSeek';
  static const String primaryScheme = 'fluxseek';

  /// 是否启用 WebView Cookie 同步（启动时预热 WebView）
  /// 设为 false 时，不使用 WebView 同步，Cookie 由 Dio Set-Cookie 与本地存储维护
  static const bool enableWebViewCookieSync = false;

  @visibleForTesting
  static const String uaCacheKey = 'app_cached_user_agent';
  @visibleForTesting
  static const String uaCachePlatformKey = 'app_cached_user_agent_platform';
  @visibleForTesting
  static const String uaCacheOsVersionKey = 'app_cached_user_agent_os_version';
  @visibleForTesting
  static const String uaCacheUpdatedAtKey = 'app_cached_user_agent_updated_at';
  @visibleForTesting
  static const String clientHintsCacheKey = 'app_cached_client_hints';

  static const Duration _uaRefreshInterval = Duration(hours: 24);

  /// 缓存的 User-Agent
  static String? _cachedUserAgent;
  static Completer<String> _uaCompleter = Completer<String>();
  static bool _uaInitialized = false;
  static Future<void>? _uaRefreshFuture;
  static SharedPreferences? _cachedPrefs;

  /// 缓存的 Client Hints 请求头（仅移动端可用）
  static Map<String, String>? _cachedClientHints;

  /// 快速初始化 User-Agent（冷启动阶段调用，不阻塞 `runApp()`）。
  ///
  /// 优先从 [SharedPreferences] 读取上次缓存的真实 WebView UA 与 Client Hints，
  /// 无缓存时立即回退内置默认 UA。真实 WebView UA 与 Client Hints 的探测由
  /// [refreshUserAgentInBackground] 在首帧渲染后异步执行，绝不在启动路径上拉起
  /// Windows `HeadlessInAppWebView` 或 Android Chromium WebView 进程。
  static Future<void> initUserAgent({SharedPreferences? prefs}) async {
    if (prefs != null) {
      _cachedPrefs = prefs;
    }
    if (_uaInitialized) return;
    _uaInitialized = true;

    SharedPreferences? resolvedPrefs = prefs ?? _cachedPrefs;
    if (resolvedPrefs == null) {
      try {
        resolvedPrefs = await SharedPreferences.getInstance();
        _cachedPrefs = resolvedPrefs;
      } catch (_) {
        // 测试环境或绑定未初始化时静默回退默认 UA
      }
    }

    if (resolvedPrefs != null) {
      final cachedPlatform = resolvedPrefs.getString(uaCachePlatformKey);
      final cachedUa = resolvedPrefs.getString(uaCacheKey)?.trim();
      if (cachedUa != null &&
          cachedUa.isNotEmpty &&
          (cachedPlatform == null ||
              cachedPlatform == Platform.operatingSystem)) {
        _cachedUserAgent = cachedUa;
        debugPrint('[AppConstants] Loaded cached UA: $_cachedUserAgent');
      }

      if (Platform.isAndroid || Platform.isIOS) {
        final rawHints = resolvedPrefs.getString(clientHintsCacheKey);
        if (rawHints != null && rawHints.isNotEmpty) {
          try {
            final decoded = jsonDecode(rawHints);
            if (decoded is Map) {
              final hints = <String, String>{};
              for (final entry in decoded.entries) {
                if (entry.key is String && entry.value is String) {
                  hints[entry.key as String] = entry.value as String;
                }
              }
              if (hints.isNotEmpty) {
                _cachedClientHints = hints;
              }
            }
          } catch (_) {}
        }
      }
    }

    _cachedUserAgent ??= _buildDefaultUserAgent();
    if (!_uaCompleter.isCompleted) {
      _uaCompleter.complete(_cachedUserAgent!);
    }
  }

  /// 首帧之后异步刷新真实 WebView UA 与 Client Hints，并写回缓存供下次冷启动秒读。
  ///
  /// 当本地已有同平台/同系统版本且在 24 小时有效期内的缓存时，默认跳过昂贵的
  /// WebView 初始化（尤其是 Windows `HeadlessInAppWebView` 与 Android Chromium 进程）。
  static Future<void> refreshUserAgentInBackground({
    SharedPreferences? prefs,
    bool force = false,
  }) {
    if (prefs != null) {
      _cachedPrefs = prefs;
    }
    if (_uaRefreshFuture != null && !force) {
      return _uaRefreshFuture!;
    }
    final future = _doRefreshUserAgentInBackground(
      prefs: prefs ?? _cachedPrefs,
      force: force,
    );
    _uaRefreshFuture = future.whenComplete(() {
      if (identical(_uaRefreshFuture, future)) {
        _uaRefreshFuture = null;
      }
    });
    return _uaRefreshFuture!;
  }

  static Future<void> _doRefreshUserAgentInBackground({
    SharedPreferences? prefs,
    required bool force,
  }) async {
    if (!_uaInitialized) {
      await initUserAgent(prefs: prefs);
    }

    SharedPreferences? resolvedPrefs = prefs ?? _cachedPrefs;
    if (resolvedPrefs == null) {
      try {
        resolvedPrefs = await SharedPreferences.getInstance();
        _cachedPrefs = resolvedPrefs;
      } catch (_) {}
    }

    if (!force && resolvedPrefs != null && _isUaCacheFresh(resolvedPrefs)) {
      return;
    }

    String? resolvedUa;
    if (Platform.isLinux) {
      resolvedUa = _buildDefaultUserAgent();
      debugPrint('[AppConstants] Linux default UA: $resolvedUa');
    } else if (Platform.isWindows) {
      try {
        final runtimeUa = await _getDesktopWebViewUserAgent();
        if (runtimeUa != null && runtimeUa.isNotEmpty) {
          resolvedUa = runtimeUa;
          debugPrint('[AppConstants] Desktop WebView runtime UA: $resolvedUa');
        } else {
          resolvedUa = _cachedUserAgent ?? _buildDefaultUserAgent();
          debugPrint(
            '[AppConstants] Desktop WebView runtime UA 为空，保留 UA: $resolvedUa',
          );
        }
      } catch (e) {
        debugPrint('[AppConstants] 获取 Desktop WebView UA 失败: $e');
        resolvedUa = _cachedUserAgent ?? _buildDefaultUserAgent();
      }
    } else {
      try {
        // 移动端 / macOS 尝试获取 WebView 的真实 UA，确保 UA 与 WebView 能力匹配
        final webViewUA = await InAppWebViewController.getDefaultUserAgent();
        resolvedUa = _sanitizeUserAgent(webViewUA);
        debugPrint('[AppConstants] WebView UA: $webViewUA');
        debugPrint('[AppConstants] Sanitized UA: $resolvedUa');
      } catch (e) {
        debugPrint('[AppConstants] 获取 WebView UA 失败: $e');
        resolvedUa = _cachedUserAgent ?? _buildDefaultUserAgent();
      }
    }

    _cachedUserAgent = resolvedUa;
    if (!_uaCompleter.isCompleted) {
      _uaCompleter.complete(_cachedUserAgent!);
    }

    if (resolvedPrefs != null) {
      await _persistUserAgent(resolvedPrefs, _cachedUserAgent!);
    }

    // 异步刷新 Client Hints（仅 Android/iOS）
    await _initClientHints(prefs: resolvedPrefs);
  }

  static bool _isUaCacheFresh(SharedPreferences prefs) {
    final cachedUa = prefs.getString(uaCacheKey)?.trim();
    if (cachedUa == null || cachedUa.isEmpty) return false;
    if (prefs.getString(uaCachePlatformKey) != Platform.operatingSystem) {
      return false;
    }
    if (prefs.getString(uaCacheOsVersionKey) !=
        Platform.operatingSystemVersion) {
      return false;
    }
    final updatedAtMs = prefs.getInt(uaCacheUpdatedAtKey);
    if (updatedAtMs == null) return false;
    final ageMs = DateTime.now().millisecondsSinceEpoch - updatedAtMs;
    if (ageMs < 0 || ageMs >= _uaRefreshInterval.inMilliseconds) {
      return false;
    }
    if ((Platform.isAndroid || Platform.isIOS) &&
        (_cachedClientHints == null || _cachedClientHints!.isEmpty)) {
      return false;
    }
    return true;
  }

  static Future<void> _persistUserAgent(
    SharedPreferences prefs,
    String ua,
  ) async {
    try {
      await Future.wait([
        prefs.setString(uaCacheKey, ua),
        prefs.setString(uaCachePlatformKey, Platform.operatingSystem),
        prefs.setString(uaCacheOsVersionKey, Platform.operatingSystemVersion),
        prefs.setInt(
          uaCacheUpdatedAtKey,
          DateTime.now().millisecondsSinceEpoch,
        ),
      ]);
    } catch (_) {}
  }

  @visibleForTesting
  static void resetUserAgentCacheForTest() {
    _cachedUserAgent = null;
    _uaCompleter = Completer<String>();
    _uaInitialized = false;
    _uaRefreshFuture = null;
    _cachedClientHints = null;
    _cachedPrefs = null;
  }

  static Future<String?> _getDesktopWebViewUserAgent() async {
    if (Platform.isWindows) {
      await WindowsWebViewEnvironmentService.instance.initialize();
    }

    HeadlessInAppWebView? headlessWebView;
    final completer = Completer<String?>();

    try {
      headlessWebView = HeadlessInAppWebView(
        webViewEnvironment:
            WindowsWebViewEnvironmentService.instance.environment,
        initialData: InAppWebViewInitialData(
          data: '<!DOCTYPE html><html><head></head><body></body></html>',
          mimeType: 'text/html',
          encoding: 'utf-8',
        ),
        initialSettings: InAppWebViewSettings(
          javaScriptEnabled: true,
          isInspectable: false,
        ),
        onLoadStop: (controller, url) async {
          if (completer.isCompleted) return;
          try {
            final result = await controller.evaluateJavascript(
              source: 'navigator.userAgent',
            );
            completer.complete(result?.toString());
          } catch (e) {
            debugPrint('[AppConstants] 读取 WebView navigator.userAgent 失败: $e');
            completer.complete(null);
          }
        },
        onReceivedError: (controller, request, error) {
          if (!completer.isCompleted) {
            debugPrint(
              '[AppConstants] WebView UA 页面加载失败: ${error.description}',
            );
            completer.complete(null);
          }
        },
      );

      await headlessWebView.run();
      return await completer.future.timeout(
        const Duration(seconds: 10),
        onTimeout: () {
          debugPrint('[AppConstants] 获取 Desktop WebView UA 超时');
          return null;
        },
      );
    } finally {
      await headlessWebView?.dispose();
    }
  }

  /// 初始化 User-Agent Client Hints 请求头
  /// ua_client_hints 仅支持 Android/iOS，桌面端跳过
  static Future<void> _initClientHints({SharedPreferences? prefs}) async {
    if (!Platform.isAndroid && !Platform.isIOS) return;
    try {
      final hints = await userAgentClientHintsHeader();
      // 移除包自带的 User-Agent（我们用自己清理过的）
      hints.remove('User-Agent');
      _cachedClientHints = hints;
      if (prefs != null && hints.isNotEmpty) {
        try {
          await prefs.setString(clientHintsCacheKey, jsonEncode(hints));
        } catch (_) {}
      }
      debugPrint('[AppConstants] Client Hints: $_cachedClientHints');
    } catch (e) {
      debugPrint('[AppConstants] 获取 Client Hints 失败: $e');
    }
  }

  /// 获取缓存的 Client Hints 请求头（可能为 null）
  static Map<String, String>? get clientHints => _cachedClientHints;

  /// 清理 WebView UA，使其看起来像普通浏览器，以通过 Google OAuth 检测
  ///
  /// Android: 移除 "; wv" 标识及变体
  /// iOS: 补充缺失的 Version/x.x 和 Safari/xxx 字段
  /// macOS: 移除可能的嵌入式 WebView 标记
  static String _sanitizeUserAgent(String ua) {
    var sanitized = ua;

    if (Platform.isAndroid) {
      // Android WebView UA 有两个暴露身份的特征，需要同时移除：
      // 1. "; wv" — 括号内的 WebView 标识
      // 2. "Version/4.0" — WebView 遗留的静态标识符（值永远是 4.0，
      //    真实 Chrome 不包含此 token，引擎版本在 Chrome/xxx 中）
      // 参考 DuckDuckGo Android 浏览器的做法（UserAgentProvider.kt）

      // 移除 wv 标识的各种变体
      // 常见格式: "; wv)"  ";wv)"  "; wv;"  "wv; " 等
      sanitized = sanitized.replaceAll(RegExp(r'[;\s]*\bwv\b[;\s]*(?=\))'), '');
      // 移除 "Version/x.x"（尾随空格可选，避免产生双空格）
      sanitized = sanitized.replaceAll(RegExp(r'Version/[^ ]+ *'), '');
    }

    if (Platform.isIOS && !sanitized.contains('Safari/')) {
      // iOS WKWebView UA 缺少 Version/x.x 和 Safari/xxx
      // Google 通过此特征检测 WebView 并拒绝 OAuth 登录
      //
      // WKWebView: "... (KHTML, like Gecko) Mobile/15E148"
      // Safari:    "... (KHTML, like Gecko) Version/18.3 Mobile/15E148 Safari/604.1"
      //
      // 真实 Safari 的 Version/ 只有 major.minor 两段，
      // 不跟 iOS 的补丁号（iOS 18_3_2 → Version/18.3）

      // 提取 iOS 主版本号和次版本号（仅取前两段）
      final versionMatch = RegExp(
        r'CPU (?:iPhone )?OS (\d+)[_\.](\d+)',
      ).firstMatch(sanitized);
      final version = versionMatch != null
          ? '${versionMatch.group(1)}.${versionMatch.group(2)}'
          : '18.0';

      // iOS Safari/ 固定为 604.1（自 iOS 11 起冻结，不随系统版本变化）
      const safariBuild = '604.1';

      // 在 Mobile/ 前插入 Version/x.x
      sanitized = sanitized.replaceFirstMapped(
        RegExp(r'Mobile/'),
        (m) => 'Version/$version ${m.group(0)}',
      );
      sanitized = '$sanitized Safari/$safariBuild';
    }

    if (Platform.isMacOS) {
      // macOS WKWebView 可能包含 "Safari" 但缺少版本号，
      // 或包含非标准标记，这里做基本清理
      // 移除可能的 Electron/Chromium 嵌入标记
      sanitized = sanitized.replaceAll(RegExp(r'\s*Electron/[\d.]+'), '');
    }

    return sanitized;
  }

  /// 异步获取 User-Agent
  static Future<String> getUserAgent() async {
    if (_cachedUserAgent != null) return _cachedUserAgent!;
    if (!_uaInitialized) await initUserAgent();
    return _uaCompleter.future;
  }

  /// 同步获取 User-Agent（需确保已初始化，否则返回默认值）
  static String get userAgent => _cachedUserAgent ?? _buildDefaultUserAgent();

  /// WebView 内核层面的 UA 覆写。
  ///
  /// Windows 不再强行覆写 WebView UA，让底层 WebView2
  /// 使用自己的原生默认值，避免验证页基于 UA/能力特征出现不一致。
  static String? get webViewUserAgentOverride {
    // Windows/Linux 桌面端不覆写 WebView UA，让底层引擎使用原生默认值，
    // 避免 UA 与引擎能力指纹不一致被 CF 等检测到
    if (Platform.isWindows || Platform.isLinux) {
      return null;
    }
    return userAgent;
  }

  /// 构建默认 User-Agent（降级方案）
  /// 版本号对齐 Chrome 159 (2026.12)，避免过旧被 Cloudflare 等拦截
  static String _buildDefaultUserAgent() {
    if (Platform.isAndroid) {
      return 'Mozilla/5.0 (Linux; Android 10; K) AppleWebKit/537.36 '
          '(KHTML, like Gecko) Chrome/159.0.0.0 Mobile Safari/537.36';
    }
    if (Platform.isIOS) {
      return 'Mozilla/5.0 (iPhone; CPU iPhone OS 18_0 like Mac OS X) '
          'AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.0 '
          'Mobile/15E148 Safari/604.1';
    }
    if (Platform.isWindows) {
      return 'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 '
          '(KHTML, like Gecko) Chrome/159.0.0.0 Safari/537.36';
    }
    if (Platform.isMacOS) {
      // macOS 底层是 WKWebView (WebKit)，使用 Safari 风格的 UA 与引擎匹配
      return 'Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) '
          'AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.0 '
          'Safari/605.1.15';
    }
    return 'Mozilla/5.0 (X11; Linux x86_64) AppleWebKit/605.1.15 '
        '(KHTML, like Gecko) Version/60.5 Safari/605.1.15';
  }

  /// NodeSeek 域名
  static const String baseUrl = 'https://www.nodeseek.com';

  /// 请求首页时是否跳过 X-CSRF-Token（用于预热）
  static const bool skipCsrfForHomeRequest = true;
}
