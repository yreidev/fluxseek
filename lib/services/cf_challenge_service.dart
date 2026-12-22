import 'dart:async';
import 'dart:io' as io;

import 'package:flutter_inappwebview/flutter_inappwebview.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../constants.dart';
import '../l10n/s.dart';
import '../widgets/common/cf_verification_dialog.dart';
import '../widgets/draggable_floating_pill.dart';
import 'cf_challenge_logger.dart';
import 'cf_clearance_authority.dart';
import 'cf_clearance_refresh_service.dart';
import 'cf_verification_page_palette.dart';
import 'local_notification_service.dart'; // 用于获取全局 navigatorKey
import 'network/cookie/boundary_sync_service.dart';
import 'network/cookie/cookie_jar_service.dart';
import 'toast_service.dart';
import 'webview_settings.dart';
import 'windows_webview_environment_service.dart';

export '../widgets/common/cf_verification_dialog.dart'
    show CfVerificationState, CfVerifyPresentation;

CookieManager get _cfCookieManager =>
    WindowsWebViewEnvironmentService.instance.cookieManager;

/// Cloudflare 验证详细结果（供设置页与拦截器做差异化提示）。
enum CfVerifyOutcome {
  /// 验证通过且已同步新 `cf_clearance`。
  verified,

  /// 手动入口未观察到验证盾（当前无需过盾）。
  noChallengeObserved,

  /// 验证失败（错误、同步失败或超时）。
  failed,

  /// 用户主动取消/关闭验证。
  cancelled,

  /// 冷却期内暂不可用。
  cooldown,

  /// 当前无可用 BuildContext / Overlay。
  noContext,
}

/// CF 验证服务
///
/// 管理 Cloudflare Turnstile / 挑战页面验证流程、状态机、打扰分级、
/// 验证期业务请求冻结通知及自动验证开关。
class CfChallengeService {
  static final CfChallengeService _instance = CfChallengeService._internal();
  factory CfChallengeService() => _instance;
  CfChallengeService._internal();

  static const String prefKeyAutoVerifyEnabled = 'pref_cf_auto_verify_enabled';

  bool _isVerifying = false;

  /// CF 验证是否正在进行中（用于外部判断是否应忽略路由变化）。
  bool get isVerifying => _isVerifying;

  /// CF 验证进行中状态通知器（供 `RequestSchedulerInterceptor` 与 `PreheatGate` 监听）。
  final ValueNotifier<bool> inProgressNotifier = ValueNotifier<bool>(false);

  /// 11 态验证状态通知器。
  final ValueNotifier<CfVerificationState> stateNotifier =
      ValueNotifier<CfVerificationState>(CfVerificationState.idle);

  /// 4 档打扰分级通知器（单次验证期间只升不降）。
  final ValueNotifier<CfVerifyPresentation> presentationNotifier =
      ValueNotifier<CfVerifyPresentation>(CfVerifyPresentation.hidden);

  final _verifyCompleters = <Completer<CfVerifyOutcome>>[];
  final _idleCompleters = <Completer<void>>[];

  BuildContext? _context;
  static DateTime? _lastToastAt;
  Completer<BuildContext>? _contextReadyCompleter;
  GlobalKey<_CfChallengePageState>? _activePageKey;

  CfVerifyOutcome _lastOutcome = CfVerifyOutcome.failed;
  String? _lastErrorMessage;
  String? _lastErrorCode;

  CfVerifyOutcome get lastOutcome => _lastOutcome;
  String? get lastErrorMessage => _lastErrorMessage;
  String? get lastErrorCode => _lastErrorCode;

  /// 自动弹出安全验证开关（默认开启）。
  bool _autoVerifyEnabled = true;
  SharedPreferences? _prefs;

  bool get isAutoVerifyEnabled =>
      _prefs?.getBool(prefKeyAutoVerifyEnabled) ?? _autoVerifyEnabled;

  Future<void> ensurePrefsLoaded() async {
    if (_prefs != null) return;
    _prefs = await SharedPreferences.getInstance();
    _autoVerifyEnabled = _prefs!.getBool(prefKeyAutoVerifyEnabled) ?? true;
  }

  Future<void> setAutoVerifyEnabled(bool enabled) async {
    _autoVerifyEnabled = enabled;
    _prefs ??= await SharedPreferences.getInstance();
    await _prefs!.setBool(prefKeyAutoVerifyEnabled, enabled);
  }

  /// 冷却机制：连续失败 N 次后进入冷却期
  DateTime? _cooldownUntil;
  int _consecutiveFailures = 0;
  static const _cooldownDuration = Duration(seconds: 30);
  static const _maxFailuresBeforeCooldown = 3;
  static const _toastCooldown = Duration(seconds: 2);

  /// 等待当前 CF 验证结束（空闲时立即返回）。
  Future<void> waitForIdle() {
    if (!_isVerifying) return Future.value();
    final completer = Completer<void>();
    _idleCompleters.add(completer);
    return completer.future;
  }

  /// 单调提升当前验证展示等级（只升不降）。
  void escalatePresentation(CfVerifyPresentation requested) {
    final next = CfVerifyPresentation.escalate(
      presentationNotifier.value,
      requested,
    );
    if (next == presentationNotifier.value) return;
    presentationNotifier.value = next;
    if (next.showsDialog) {
      _activePageKey?.currentState?._promoteToForeground(
        showTimeoutToast: false,
      );
    }
  }

  void _releaseIdleWaiters() {
    for (final c in _idleCompleters) {
      if (!c.isCompleted) c.complete();
    }
    _idleCompleters.clear();
  }

  /// 检查是否在冷却期
  bool get isInCooldown {
    if (_cooldownUntil == null) return false;
    if (DateTime.now().isAfter(_cooldownUntil!)) {
      _cooldownUntil = null;
      return false;
    }
    return true;
  }

  /// 重置冷却期和失败计数（验证成功后调用）
  void resetCooldown() {
    _cooldownUntil = null;
    _consecutiveFailures = 0;
    CfChallengeLogger.logCooldown(entering: false);
  }

  /// 记录一次验证失败，连续达到上限后进入冷却期
  void startCooldown() {
    _consecutiveFailures++;
    if (_consecutiveFailures >= _maxFailuresBeforeCooldown) {
      _cooldownUntil = DateTime.now().add(_cooldownDuration);
      debugPrint(
        '[CfChallenge] 连续失败 $_consecutiveFailures 次，进入 ${_cooldownDuration.inSeconds}s 冷却期',
      );
      CfChallengeLogger.logCooldown(entering: true, until: _cooldownUntil);
    } else {
      debugPrint(
        '[CfChallenge] 验证失败 $_consecutiveFailures/$_maxFailuresBeforeCooldown，允许重试',
      );
    }
  }

  static void showGlobalMessage(String message, {bool isError = true}) {
    final now = DateTime.now();
    if (_lastToastAt != null &&
        now.difference(_lastToastAt!) < _toastCooldown) {
      return;
    }
    _lastToastAt = now;
    if (isError) {
      ToastService.showError(message);
    } else {
      ToastService.showInfo(message);
    }
  }

  void setContext(BuildContext context) {
    _context = context;
    if (context.mounted) {
      _contextReadyCompleter ??= Completer<BuildContext>();
      if (!_contextReadyCompleter!.isCompleted) {
        _contextReadyCompleter!.complete(context);
      }
    }
  }

  /// 检测是否是 CF 验证页面（用于 403/429 响应体判断）
  static bool isCfChallenge(dynamic responseData) {
    if (responseData == null) return false;
    final str = responseData.toString();
    if (str.contains('cf_chl_opt')) return true;
    if (str.contains('challenge-platform') && str.contains('cloudflare')) {
      return true;
    }
    if (str.contains('Just a moment') &&
        (str.contains('cloudflare') || str.contains('cf-challenge'))) {
      return true;
    }
    return false;
  }

  /// 检测页面 HTML 中是否有活跃的 CF 验证盾
  static bool hasActiveCfChallenge(String html) {
    return html.contains('cf-turnstile') ||
        html.contains('challenge-running') ||
        html.contains('challenge-stage') ||
        html.contains('cf_chl_opt') ||
        html.contains('__cf_chl_') ||
        html.contains('challenges.cloudflare.com') ||
        html.contains('/cdn-cgi/challenge-platform/') ||
        html.contains('Just a moment');
  }

  /// 兼容旧签名的手动验证入口。
  /// 返回值：true=验证成功, false=验证失败/取消, null=冷却期或无 context。
  Future<bool?> showManualVerify(
    BuildContext? context, {
    bool forceForeground = true,
    String? verifyUrl,
    bool knownChallenge = false,
  }) async {
    final outcome = await showManualVerifyDetailed(
      context,
      forceForeground: forceForeground,
      verifyUrl: verifyUrl,
      knownChallenge: knownChallenge,
    );
    return switch (outcome) {
      CfVerifyOutcome.verified => true,
      CfVerifyOutcome.noChallengeObserved => null,
      CfVerifyOutcome.cooldown => null,
      CfVerifyOutcome.noContext => null,
      CfVerifyOutcome.failed => false,
      CfVerifyOutcome.cancelled => false,
    };
  }

  /// 显示验证弹框并返回详细结果 [CfVerifyOutcome]。
  Future<CfVerifyOutcome> showManualVerifyDetailed(
    BuildContext? context, {
    bool forceForeground = true,
    String? verifyUrl,
    bool knownChallenge = false,
  }) async {
    if (isInCooldown) {
      debugPrint('[CfChallenge] In cooldown, skipping manual verify');
      CfChallengeLogger.log('[VERIFY] Skipped: in cooldown');
      _lastOutcome = CfVerifyOutcome.cooldown;
      return CfVerifyOutcome.cooldown;
    }

    final effectiveVerifyUrl = verifyUrl ?? AppConstants.baseUrl;
    CfChallengeLogger.logVerifyStart(effectiveVerifyUrl);
    unawaited(
      CfChallengeLogger.logAccessIps(
        url: effectiveVerifyUrl,
        context: 'verify_start',
      ),
    );

    BuildContext? ctx = context ?? _context;
    if (ctx == null || !ctx.mounted) {
      final navState = navigatorKey.currentState;
      if (navState != null && navState.context.mounted) {
        ctx = navState.context;
        debugPrint('[CfChallenge] Using global navigatorKey context');
      }
    }

    if (ctx == null || !ctx.mounted) {
      _contextReadyCompleter ??= Completer<BuildContext>();
      debugPrint('[CfChallenge] Waiting for context to be ready...');
      ctx = await _contextReadyCompleter!.future;
    }
    if (!ctx.mounted) {
      debugPrint('[CfChallenge] Context no longer mounted');
      _lastOutcome = CfVerifyOutcome.noContext;
      return CfVerifyOutcome.noContext;
    }

    // 如果已经在验证中，复用当前验证并在需要时单调提升展示等级。
    if (_isVerifying) {
      if (forceForeground) {
        escalatePresentation(CfVerifyPresentation.foreground);
      }
      final completer = Completer<CfVerifyOutcome>();
      _verifyCompleters.add(completer);
      return completer.future;
    }

    _isVerifying = true;
    inProgressNotifier.value = true;
    _lastErrorMessage = null;
    _lastErrorCode = null;
    stateNotifier.value = CfVerificationState.loading;
    presentationNotifier.value = forceForeground
        ? CfVerifyPresentation.foreground
        : CfVerifyPresentation.pill;

    // ignore: use_build_context_synchronously
    final overlayState =
        Overlay.maybeOf(ctx, rootOverlay: true) ??
        navigatorKey.currentState?.overlay;
    if (overlayState == null) {
      debugPrint('[CfChallenge] No overlay available for manual verify');
      CfChallengeLogger.log('[VERIFY] No overlay available');
      _isVerifying = false;
      inProgressNotifier.value = false;
      presentationNotifier.value = CfVerifyPresentation.hidden;
      _releaseIdleWaiters();
      _lastOutcome = CfVerifyOutcome.noContext;
      return CfVerifyOutcome.noContext;
    }

    CfClearanceRefreshService().stop();

    final cookieJarService = CookieJarService();
    final backupCfClearance = await cookieJarService.getCfClearanceCookie();
    if (knownChallenge) {
      CfClearanceAuthority.instance.markChallengeHit(
        challengedValue: backupCfClearance != null
            ? CookieValueCodec.decode(backupCfClearance.value)
            : null,
      );
    }

    await cookieJarService.deleteCookie('cf_clearance');
    await cookieJarService.deleteWebViewCookie('cf_clearance');
    if (!overlayState.mounted) {
      debugPrint('[CfChallenge] Overlay no longer mounted');
      CfChallengeLogger.log('[VERIFY] Overlay not mounted');
      _isVerifying = false;
      inProgressNotifier.value = false;
      presentationNotifier.value = CfVerifyPresentation.hidden;
      _releaseIdleWaiters();
      _lastOutcome = CfVerifyOutcome.noContext;
      return CfVerifyOutcome.noContext;
    }

    final resultCompleter = Completer<CfVerifyOutcome>();
    late final OverlayEntry entry;
    ModalRoute? interceptorRoute;

    final pageKey = GlobalKey<_CfChallengePageState>();
    _activePageKey = pageKey;

    void cleanup() {
      if (entry.mounted) {
        entry.remove();
      }
      if (interceptorRoute?.isActive ?? false) {
        interceptorRoute?.navigator?.removeRoute(interceptorRoute!);
      }
      _activePageKey = null;
      _isVerifying = false;
      inProgressNotifier.value = false;
      presentationNotifier.value = CfVerifyPresentation.hidden;
      _releaseIdleWaiters();
    }

    void finish(
      CfVerifyOutcome outcome, {
      String? errorMessage,
      String? errorCode,
    }) {
      _lastOutcome = outcome;
      _lastErrorMessage = errorMessage;
      _lastErrorCode = errorCode;
      if (!resultCompleter.isCompleted) {
        resultCompleter.complete(outcome);
      }
      cleanup();
    }

    void onPromoteToForeground(BuildContext pageContext) {
      if (interceptorRoute != null && interceptorRoute!.isActive) {
        return;
      }

      interceptorRoute = PageRouteBuilder(
        opaque: false,
        barrierColor: Colors.transparent,
        pageBuilder: (context, _, _) {
          return PopScope(
            canPop: false,
            onPopInvokedWithResult: (didPop, result) async {
              if (didPop) return;
              if (!_isVerifying) return;
              pageKey.currentState?.showExitConfirmation();
            },
            child: const IgnorePointer(child: SizedBox.expand()),
          );
        },
      );

      Navigator.of(pageContext).push(interceptorRoute!);
    }

    entry = OverlayEntry(
      builder: (context) => CfChallengePage(
        key: pageKey,
        verifyUrl: effectiveVerifyUrl,
        knownChallenge: knownChallenge,
        startInBackground: !forceForeground,
        onOutcome: finish,
        onPromoteRequest: () => onPromoteToForeground(context),
        onStateChanged: (nextState, {errorMessage, errorCode}) {
          stateNotifier.value = nextState;
          _lastErrorMessage = errorMessage;
          _lastErrorCode = errorCode;
        },
        oldCfClearanceValue: backupCfClearance != null
            ? CookieValueCodec.decode(backupCfClearance.value)
            : null,
      ),
    );
    overlayState.insert(entry);

    if (forceForeground) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (ctx != null && ctx.mounted) {
          onPromoteToForeground(ctx);
        }
      });
    }

    final outcome = await resultCompleter.future;

    for (final c in _verifyCompleters) {
      if (!c.isCompleted) c.complete(outcome);
    }
    _verifyCompleters.clear();

    if (outcome == CfVerifyOutcome.verified) {
      resetCooldown();
      final newToken = await cookieJarService.getCfClearance();
      if (newToken != null && newToken.isNotEmpty) {
        CfClearanceAuthority.instance.record(
          newToken,
          source: CfClearanceSource.verified,
        );
      }
      CfChallengeLogger.logVerifyResult(
        success: true,
        reason: 'user completed',
      );
      CfClearanceRefreshService().start();
    } else if (outcome == CfVerifyOutcome.noChallengeObserved) {
      // 未观察到盾：恢复原值且不记为失败冷却。
      if (backupCfClearance != null) {
        await cookieJarService.restoreCfClearance(backupCfClearance);
      }
      CfChallengeLogger.logVerifyResult(
        success: true,
        reason: 'no challenge observed',
      );
    } else {
      if (backupCfClearance != null) {
        await cookieJarService.restoreCfClearance(backupCfClearance);
        debugPrint('[CfChallenge] 验证失败，已恢复备份 cf_clearance');
      }
      startCooldown();
      debugPrint(
        '[CfChallenge] Verification failed ($outcome), cooldown until $_cooldownUntil',
      );
      CfChallengeLogger.logVerifyResult(
        success: false,
        reason: outcome == CfVerifyOutcome.cancelled
            ? 'user cancelled'
            : (_lastErrorMessage ?? 'timeout or failed'),
      );
    }

    return outcome;
  }
}

/// CF 验证弹窗载体页面（保留原类名以兼容外部引用）。
class CfChallengePage extends StatefulWidget {
  const CfChallengePage({
    super.key,
    required this.verifyUrl,
    this.knownChallenge = false,
    this.startInBackground = false,
    this.onResult,
    this.onOutcome,
    this.onPromoteRequest,
    this.onStateChanged,
    this.oldCfClearanceValue,
  });

  final String verifyUrl;
  final bool knownChallenge;
  final bool startInBackground;
  final ValueChanged<bool>? onResult;
  final void Function(
    CfVerifyOutcome outcome, {
    String? errorMessage,
    String? errorCode,
  })?
  onOutcome;
  final VoidCallback? onPromoteRequest;
  final void Function(
    CfVerificationState state, {
    String? errorMessage,
    String? errorCode,
  })?
  onStateChanged;
  final String? oldCfClearanceValue;

  @override
  State<CfChallengePage> createState() => _CfChallengePageState();
}

class _CfChallengePageState extends State<CfChallengePage> {
  InAppWebViewController? _controller;
  double _progress = 0;
  bool _hasMarkedPageReady = false;
  bool _hasFinished = false;
  late bool _isBackground;
  int _checkCount = 0;
  Timer? _timeoutTimer;
  Timer? _noChallengeCheckTimer;
  Timer? _loadStopFallbackTimer;
  Timer? _pageReadyFallbackTimer;

  CfVerificationState _state = CfVerificationState.loading;
  CfDialogView _view = CfDialogView.verify;
  String? _errorMessage;
  String? _errorCode;

  static const _backgroundMaxCheckCount = 10;
  static const _foregroundMaxCheckCount = 60;
  static const _noChallengeCheckDelay = Duration(seconds: 5);
  static const _loadStopFallbackDelay = Duration(milliseconds: 1200);
  static const _pageReadyFallbackDelay = Duration(seconds: 4);

  String? _initialCfClearance;

  int get _activeMaxCheckCount =>
      _isBackground ? _backgroundMaxCheckCount : _foregroundMaxCheckCount;

  @override
  void initState() {
    super.initState();
    _isBackground = widget.startInBackground;
    _snapshotInitialClearance();
  }

  void _setStateMachine(
    CfVerificationState next, {
    String? errorMessage,
    String? errorCode,
  }) {
    _state = next;
    _errorMessage = errorMessage;
    _errorCode = errorCode;
    widget.onStateChanged?.call(
      next,
      errorMessage: errorMessage,
      errorCode: errorCode,
    );
    if (mounted) setState(() {});
  }

  Future<void> _snapshotInitialClearance() async {
    if (widget.oldCfClearanceValue != null &&
        widget.oldCfClearanceValue!.isNotEmpty) {
      _initialCfClearance = widget.oldCfClearanceValue;
      debugPrint(
        '[CfChallenge] 使用备份的旧 cf_clearance 作为初始快照 '
        '(${_initialCfClearance!.length} chars)',
      );
      return;
    }

    try {
      final cookieValue = await _readCookieValue('cf_clearance');
      _initialCfClearance = cookieValue;
    } catch (e) {
      debugPrint('[CfChallenge] 快照 cf_clearance 失败: $e');
    }
  }

  @override
  void dispose() {
    _timeoutTimer?.cancel();
    _noChallengeCheckTimer?.cancel();
    _loadStopFallbackTimer?.cancel();
    _pageReadyFallbackTimer?.cancel();
    _controller?.dispose();
    super.dispose();
  }

  Future<void> _injectPalette(InAppWebViewController controller) async {
    if (!mounted) return;
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    if (!isDark) return;

    try {
      await controller.evaluateJavascript(
        source: cfVerificationPagePaletteScript(
          background: theme.colorScheme.surfaceContainerLow,
          foreground: theme.colorScheme.onSurface,
          mutedForeground: theme.colorScheme.onSurfaceVariant,
          isDark: true,
        ),
      );
    } catch (e) {
      debugPrint('[CfChallenge] 暗色配色注入失败: $e');
    }
  }

  Future<String?> _readCookieValue(String name) async {
    try {
      final cookie = await _cfCookieManager.getCookie(
        url: WebUri(AppConstants.baseUrl),
        name: name,
      );
      if (cookie != null && cookie.value.isNotEmpty) {
        return cookie.value;
      }
    } catch (e) {
      debugPrint('[CfChallenge] CookieManager 读取 $name 失败: $e');
    }

    if (io.Platform.isWindows && _controller != null) {
      final liveValue = await CookieJarService().readCookieValueFromController(
        _controller!,
        name,
        currentUrl: widget.verifyUrl,
      );
      if (liveValue != null && liveValue.isNotEmpty) {
        return liveValue;
      }
      return CookieJarService().getCookieValue(name);
    }

    if (io.Platform.isWindows) {
      return CookieJarService().getCookieValue(name);
    }

    if (io.Platform.isLinux) {
      try {
        final allCookies = await _cfCookieManager.getAllCookies();
        for (final c in allCookies) {
          if (c.name == name && c.value.isNotEmpty) {
            return c.value;
          }
        }
      } catch (e) {
        debugPrint(
          '[CfChallenge] Linux getAllCookies fallback 读取 $name 失败: $e',
        );
      }
    }

    return null;
  }

  Future<void> _syncLiveCookiesToCookieJar() async {
    await BoundarySyncService.instance.syncFromWebView(
      currentUrl: widget.verifyUrl,
      controller: _controller,
      cookieNames: const {'cf_clearance'},
    );
    await _persistReadableCfClearance();
  }

  Future<void> _persistReadableCfClearance() async {
    final synced = await CookieJarService().getCfClearance();
    if (synced != null && synced.isNotEmpty) return;

    final cookieValue = await _readCookieValue('cf_clearance');
    if (cookieValue == null || cookieValue.isEmpty) return;
    if (_initialCfClearance != null &&
        _initialCfClearance!.isNotEmpty &&
        cookieValue == _initialCfClearance) {
      return;
    }

    final decision = CfClearanceAuthority.instance.evaluateReplacement(
      currentValue: synced,
      candidateValue: cookieValue,
      candidateSource: CfClearanceSource.verified,
    );
    if (!decision.shouldPersist) return;

    await CookieJarService().setCookie(
      'cf_clearance',
      cookieValue,
      url: widget.verifyUrl,
      path: '/',
      secure: true,
      httpOnly: true,
    );
    CfClearanceAuthority.instance.record(
      cookieValue,
      source: CfClearanceSource.verified,
    );
  }

  Future<void> _injectChallengeInterceptor(
    InAppWebViewController controller,
  ) async {
    await controller.evaluateJavascript(
      source: '''
(function() {
  if (window._cfInterceptorInstalled) return;
  window._cfInterceptorInstalled = true;

  var CP = 'cdn-cgi/challenge-platform';

  var origOpen = XMLHttpRequest.prototype.open;
  var origSend = XMLHttpRequest.prototype.send;
  XMLHttpRequest.prototype.open = function(method, url) {
    this._cfUrl = url;
    return origOpen.apply(this, arguments);
  };
  XMLHttpRequest.prototype.send = function() {
    var self = this;
    if (self._cfUrl && self._cfUrl.indexOf(CP) !== -1) {
      self.addEventListener('load', function() {
        try {
          window.flutter_inappwebview.callHandler('onChallengeComplete', self._cfUrl, self.status);
        } catch(e) {}
      });
    }
    return origSend.apply(this, arguments);
  };

  var origFetch = window.fetch;
  window.fetch = function(input, init) {
    var url = typeof input === 'string' ? input : (input && input.url ? input.url : '');
    return origFetch.apply(this, arguments).then(function(resp) {
      if (url.indexOf(CP) !== -1) {
        try {
          window.flutter_inappwebview.callHandler('onChallengeComplete', url, resp.status);
        } catch(e) {}
      }
      return resp;
    });
  };
})();
''',
    );
  }

  Future<void> _onChallengeComplete(List<dynamic> args) async {
    if (_hasFinished) return;
    final url = args.isNotEmpty ? args[0] : '';
    final status = args.length > 1 ? args[1] : 0;
    debugPrint('[CfChallenge] challenge-platform 响应: url=$url, status=$status');
    CfChallengeLogger.log(
      '[VERIFY] Challenge response: url=$url, status=$status',
    );

    try {
      final cookieValue = await _readCookieValue('cf_clearance');
      if (cookieValue == null || cookieValue.isEmpty) {
        if (_state == CfVerificationState.autoChecking && _checkCount >= 4) {
          _setStateMachine(CfVerificationState.interactionRequired);
        }
        return;
      }

      if (_initialCfClearance != null &&
          _initialCfClearance!.isNotEmpty &&
          cookieValue == _initialCfClearance) {
        return;
      }

      final html = await _controller?.evaluateJavascript(
        source: 'document.body ? document.body.innerHTML : ""',
      );
      if (html != null && CfChallengeService.hasActiveCfChallenge(html)) {
        _setStateMachine(CfVerificationState.interactionRequired);
        return;
      }

      _setStateMachine(CfVerificationState.unconfirmed);
      CfChallengeLogger.logVerifyResult(
        success: true,
        reason: 'new cf_clearance detected and page passed challenge',
      );
      await _syncLiveCookiesToCookieJar();
      await BoundarySyncService.instance.syncFromWebView(
        currentUrl: widget.verifyUrl,
        controller: _controller,
        cookieNames: const {'cf_clearance'},
      );
      CfClearanceAuthority.instance.record(
        cookieValue,
        source: CfClearanceSource.verified,
      );
      _timeoutTimer?.cancel();
      _setStateMachine(CfVerificationState.challengeCleared);
      if (mounted) _finish(CfVerifyOutcome.verified);
    } catch (e) {
      debugPrint('[CfChallenge] cookie 检查异常: $e');
    }
  }

  void _startTimeout() {
    _timeoutTimer?.cancel();
    _checkCount = 0;
    _timeoutTimer = Timer.periodic(const Duration(seconds: 1), (timer) {
      if (!mounted) {
        timer.cancel();
        return;
      }
      _checkCount++;
      if (!_isBackground) {
        if (_state == CfVerificationState.autoChecking && _checkCount >= 4) {
          _setStateMachine(CfVerificationState.interactionRequired);
        } else {
          setState(() {});
        }
      }

      _pollCfClearance();

      if (_checkCount > _activeMaxCheckCount) {
        if (_isBackground) {
          CfChallengeLogger.log(
            '[VERIFY] Background timeout after $_activeMaxCheckCount seconds, prompting manual verify',
          );
          _promoteToForeground(showTimeoutToast: true);
          return;
        }
        timer.cancel();
        final reason = 'timeout after $_activeMaxCheckCount seconds';
        CfChallengeLogger.logVerifyResult(success: false, reason: reason);
        _setStateMachine(
          CfVerificationState.timedOut,
          errorMessage: S.current.cf_verifyTimeout,
        );
        if (mounted) {
          _showError(S.current.cf_verifyTimeout);
          Future.delayed(const Duration(seconds: 2), () {
            if (mounted && !_hasFinished) {
              _finish(
                CfVerifyOutcome.failed,
                errorMessage: S.current.cf_verifyTimeout,
              );
            }
          });
        }
      }
    });
  }

  void _scheduleNoChallengeCheck(InAppWebViewController controller) {
    _noChallengeCheckTimer?.cancel();
    _noChallengeCheckTimer = Timer(_noChallengeCheckDelay, () async {
      if (_hasFinished || !mounted) return;

      try {
        final html = await controller.evaluateJavascript(
          source: 'document.body ? document.body.innerHTML : ""',
        );
        if (_hasFinished || html == null) return;

        final hasChallenge = CfChallengeService.hasActiveCfChallenge(
          html.toString(),
        );
        if (hasChallenge) {
          _setStateMachine(CfVerificationState.interactionRequired);
          return;
        }

        final cookieValue = await _readCookieValue('cf_clearance');
        if (_hasFinished) return;

        if (cookieValue != null &&
            cookieValue.isNotEmpty &&
            (_initialCfClearance == null ||
                _initialCfClearance!.isEmpty ||
                cookieValue != _initialCfClearance)) {
          _setStateMachine(CfVerificationState.unconfirmed);
          await _syncLiveCookiesToCookieJar();
          CfClearanceAuthority.instance.record(
            cookieValue,
            source: CfClearanceSource.verified,
          );
          _timeoutTimer?.cancel();
          _setStateMachine(CfVerificationState.challengeCleared);
          if (mounted) _finish(CfVerifyOutcome.verified);
        } else if (widget.knownChallenge) {
          CfChallengeLogger.log(
            '[VERIFY] No challenge marker yet, keep waiting',
          );
          if (_isBackground) {
            _promoteToForeground(showTimeoutToast: false);
          } else {
            _setStateMachine(CfVerificationState.autoChecking);
          }
        } else {
          CfChallengeLogger.logVerifyResult(
            success: true,
            reason:
                'no challenge detected after ${_noChallengeCheckDelay.inSeconds}s',
          );
          _timeoutTimer?.cancel();
          _setStateMachine(CfVerificationState.noChallengeObserved);
          if (mounted) _finish(CfVerifyOutcome.noChallengeObserved);
        }
      } catch (e) {
        debugPrint('[CfChallenge] 检测 challenge 状态异常: $e');
      }
    });
  }

  bool _polling = false;
  Future<void> _pollCfClearance() async {
    if (_hasFinished || _polling) return;
    _polling = true;
    try {
      final cookieValue = await _readCookieValue('cf_clearance');
      if (_hasFinished || cookieValue == null || cookieValue.isEmpty) return;

      if (_initialCfClearance != null &&
          _initialCfClearance!.isNotEmpty &&
          cookieValue == _initialCfClearance) {
        return;
      }

      _setStateMachine(CfVerificationState.unconfirmed);
      await _syncLiveCookiesToCookieJar();
      CfClearanceAuthority.instance.record(
        cookieValue,
        source: CfClearanceSource.verified,
      );
      _timeoutTimer?.cancel();
      _setStateMachine(CfVerificationState.challengeCleared);
      if (mounted) _finish(CfVerifyOutcome.verified);
    } catch (e) {
      debugPrint('[CfChallenge] 轮询检查异常: $e');
    } finally {
      _polling = false;
    }
  }

  Future<void> showExitConfirmation() async {
    if (!mounted) return;
    if (_isBackground) {
      _promoteToForeground(showTimeoutToast: false);
    }
    setState(() => _view = CfDialogView.confirmExit);
  }

  void _dismissExitConfirmation() {
    if (!mounted) return;
    setState(() => _view = CfDialogView.verify);
  }

  void _confirmExit() {
    if (!mounted) return;
    _setStateMachine(CfVerificationState.failed);
    _finish(CfVerifyOutcome.cancelled);
  }

  void _refresh() {
    _timeoutTimer?.cancel();
    _noChallengeCheckTimer?.cancel();
    _loadStopFallbackTimer?.cancel();
    _pageReadyFallbackTimer?.cancel();
    _hasMarkedPageReady = false;
    _checkCount = 0;
    _progress = 0;
    _view = CfDialogView.verify;
    _setStateMachine(CfVerificationState.loading);
    _controller?.reload();
  }

  void _promoteToForeground({bool showTimeoutToast = true}) {
    if (!_isBackground) return;
    _isBackground = false;
    _checkCount = 0;
    CfChallengeService().presentationNotifier.value =
        CfVerifyPresentation.escalate(
          CfChallengeService().presentationNotifier.value,
          CfVerifyPresentation.foreground,
        );
    setState(() {});
    widget.onPromoteRequest?.call();

    if (showTimeoutToast) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        ToastService.showInfo(S.current.cf_autoVerifyTimeout);
      });
    }
  }

  void _finish(
    CfVerifyOutcome outcome, {
    String? errorMessage,
    String? errorCode,
  }) {
    if (_hasFinished) return;
    _hasFinished = true;
    _timeoutTimer?.cancel();
    _noChallengeCheckTimer?.cancel();
    _loadStopFallbackTimer?.cancel();
    _pageReadyFallbackTimer?.cancel();

    final onOutcome = widget.onOutcome;
    if (onOutcome != null) {
      onOutcome(outcome, errorMessage: errorMessage, errorCode: errorCode);
      return;
    }
    final ok = outcome == CfVerifyOutcome.verified;
    final handler = widget.onResult;
    if (handler != null) {
      handler(ok);
    } else if (mounted) {
      Navigator.of(context).pop(ok);
    }
  }

  void _showError(String message) {
    if (!mounted) return;
    ToastService.showError(message);
  }

  void _handlePageReady(InAppWebViewController controller, {String? reason}) {
    if (_hasMarkedPageReady || _hasFinished) return;
    _hasMarkedPageReady = true;
    _loadStopFallbackTimer?.cancel();
    _pageReadyFallbackTimer?.cancel();

    if (reason != null) {
      debugPrint('[CfChallenge] 页面进入可验证状态: $reason');
    }

    _injectPalette(controller);
    _injectChallengeInterceptor(controller);
    _setStateMachine(CfVerificationState.autoChecking);
    _startTimeout();
    _scheduleNoChallengeCheck(controller);
  }

  void _schedulePageReadyFallback(InAppWebViewController controller) {
    if ((!io.Platform.isWindows && !io.Platform.isLinux) ||
        _hasMarkedPageReady) {
      return;
    }
    _pageReadyFallbackTimer?.cancel();
    _pageReadyFallbackTimer = Timer(_pageReadyFallbackDelay, () {
      _pageReadyFallbackTimer = null;
      if (_hasMarkedPageReady || _hasFinished) return;
      _handlePageReady(controller, reason: 'timed fallback');
    });
  }

  void _scheduleLoadStopFallback(
    InAppWebViewController controller,
    int progress,
  ) {
    if ((!io.Platform.isWindows && !io.Platform.isLinux) ||
        _hasMarkedPageReady ||
        progress < 95) {
      return;
    }
    _loadStopFallbackTimer ??= Timer(_loadStopFallbackDelay, () {
      _loadStopFallbackTimer = null;
      if (_hasMarkedPageReady || _hasFinished || _progress < 0.95) return;
      _handlePageReady(controller, reason: 'progress fallback');
    });
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final warningThreshold = _activeMaxCheckCount - 10;
    final remainingWarning =
        !_isBackground &&
            _checkCount > warningThreshold &&
            _checkCount <= _activeMaxCheckCount
        ? _activeMaxCheckCount - _checkCount
        : null;

    final webViewWidget = WebViewSettings.wrapWithScrollFix(
      InAppWebView(
        webViewEnvironment: WindowsWebViewEnvironmentService.instance.environment,
        initialUrlRequest: URLRequest(url: WebUri(widget.verifyUrl)),
        initialSettings: InAppWebViewSettings(
          javaScriptEnabled: true,
          userAgent: AppConstants.webViewUserAgentOverride,
          mediaPlaybackRequiresUserGesture: false,
          transparentBackground: isDark,
        ),
        onReceivedServerTrustAuthRequest: (_, challenge) =>
            WebViewSettings.handleServerTrustAuthRequest(challenge),
        onWebViewCreated: (controller) {
          _controller = controller;
          controller.addJavaScriptHandler(
            handlerName: 'onChallengeComplete',
            callback: _onChallengeComplete,
          );
        },
        onLoadStart: (controller, url) {
          _loadStopFallbackTimer?.cancel();
          _pageReadyFallbackTimer?.cancel();
          _hasMarkedPageReady = false;
          _progress = 0;
          _injectPalette(controller);
          _schedulePageReadyFallback(controller);
          _setStateMachine(CfVerificationState.loading);
        },
        onPageCommitVisible: (controller, url) {
          _handlePageReady(controller, reason: 'onPageCommitVisible');
        },
        onProgressChanged: (controller, progress) {
          _progress = progress / 100;
          _scheduleLoadStopFallback(controller, progress);
          if (!_isBackground && mounted) {
            setState(() {});
          }
        },
        onLoadStop: (controller, url) {
          WebViewSettings.injectScrollFix(controller);
          _injectPalette(controller);
          _handlePageReady(controller, reason: 'onLoadStop');
        },
        onReceivedError: (controller, request, error) {
          _pageReadyFallbackTimer?.cancel();
          if (request.isForMainFrame == false) return;
          final msg = S.current.cf_loadFailed(error.description);
          _setStateMachine(
            CfVerificationState.widgetError,
            errorMessage: msg,
            errorCode: error.type.toString(),
          );
          if (!_isBackground) _showError(msg);
        },
      ),
      getController: () => _controller,
    );

    return Stack(
      children: [
        // 遮罩层（仅在前台验证框显示时拦截点击）。
        if (!_isBackground)
          Positioned.fill(
            child: GestureDetector(
              onTap: _view == CfDialogView.verify ? null : _dismissExitConfirmation,
              child: ColoredBox(
                color: Colors.black.withValues(alpha: isDark ? 0.56 : 0.42),
              ),
            ),
          ),

        // 验证弹框：后台模式下保持挂载以持续运行自动过盾，通过 Offstage 隐身。
        Positioned.fill(
          child: IgnorePointer(
            ignoring: _isBackground,
            child: Opacity(
              opacity: _isBackground ? 0 : 1,
              child: Padding(
                padding: const EdgeInsets.all(12),
                child: SafeArea(
                  child: CfVerificationPanelReveal(
                    visible: !_isBackground,
                    child: CfVerificationDialog(
                      state: _state,
                      view: _view,
                      progress: _progress,
                      elapsedSeconds: _checkCount,
                      remainingWarningSeconds: remainingWarning,
                      errorCode: _errorCode,
                      errorMessage: _errorMessage,
                      webViewChild: webViewWidget,
                      onRefresh: _refresh,
                      onRetry: _refresh,
                      onShowHelp: () => setState(() => _view = CfDialogView.help),
                      onBackToVerify: () =>
                          setState(() => _view = CfDialogView.verify),
                      onRequestExit: showExitConfirmation,
                      onCancelExit: _dismissExitConfirmation,
                      onConfirmExit: _confirmExit,
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),

        // 后台模式悬浮胶囊（可拖拽，点击立刻提升为前台验证框）。
        if (_isBackground)
          DraggableFloatingPill(
            initialTop: 100,
            onTap: () => _promoteToForeground(showTimeoutToast: false),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                const CloudflareMark(size: 16),
                const SizedBox(width: 8),
                Text(
                  _state.requiresUserAttention
                      ? S.current.cfDialog_pillActionRequired
                      : S.current.cfDialog_pillChecking,
                ),
              ],
            ),
          ),
      ],
    );
  }
}
