import 'dart:async';
import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../constants.dart';
import '../l10n/s.dart';
import '../pages/about_page.dart';
import '../pages/network_settings_page/network_settings_page.dart';
import '../providers/app_icon_provider.dart';
import '../services/cf_challenge_service.dart';
import '../services/connectivity_service.dart';
import '../services/emoji_handler.dart';
import '../services/log/log_writer.dart';
import '../services/migration_service.dart';
import '../services/nodeseek/node_seek_client.dart';
import '../services/preloaded_data_service.dart';
import '../utils/dialog_utils.dart';
import '../widgets/common/cf_verification_dialog.dart';
import '../widgets/common/error_view.dart';

/// 预热状态角标 6 态。
enum _PreheatStatus {
  /// 静默阶段（1200ms 内不出字，保持启动页干净）。
  idle,

  /// 正在连接/预加载。
  connecting,

  /// 启动超过 8 秒提示慢速。
  slow,

  /// 检测到网络断开。
  offline,

  /// 正在通过 Cloudflare 安全验证。
  verifyingCf,

  /// 启动失败。
  failed,
}

class PreheatGate extends StatefulWidget {
  final Widget child;

  const PreheatGate({super.key, required this.child});

  @override
  State<PreheatGate> createState() => _PreheatGateState();
}

class _PreheatGateState extends State<PreheatGate>
    with SingleTickerProviderStateMixin {
  late Future<bool> _loadFuture;
  Object? _error;
  AppIconStyle _iconStyle = AppIconStyle.classic;
  String? _versionLabel;

  /// 480ms 退场编排：首页先垫在启动页下完成首帧构建，再执行 Logo 缩放冲出与底色淡出。
  /// 官方 NodeSeek 域名快路径跳过预热闪屏时为 null，避免分配无用 Ticker。
  AnimationController? _exitController;
  bool _isReady = false;
  bool _showFailed = false;
  bool _exitDone = false;
  bool _monitorsBound = false;

  _PreheatStatus _status = _PreheatStatus.idle;
  Timer? _connectingTimer;
  Timer? _slowTimer;
  StreamSubscription<bool>? _connectivitySub;

  bool get _shouldBypassSplash =>
      _isOfficialNodeSeekHost && !MigrationService.requiresRelogin;

  @override
  void initState() {
    super.initState();
    // NodeSeek 官方域名且无需重新登录弹窗时直接短路，跳过 480ms 退场动画与冗余预热 I/O，
    // 让首页在第 1 帧零延迟渲染。
    if (_shouldBypassSplash) {
      _isReady = true;
      _exitDone = true;
      return;
    }

    _exitController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 480),
    );
    _exitController!.addStatusListener((status) {
      if (status == AnimationStatus.completed && mounted) {
        setState(() => _exitDone = true);
      }
    });

    _readIconStyle();
    _loadVersion();
    _bindStatusMonitors();
    _startLoad();
  }

  void _startLoad() {
    _showFailed = false;
    _status = _PreheatStatus.idle;
    _connectingTimer?.cancel();
    _slowTimer?.cancel();

    _connectingTimer = Timer(const Duration(milliseconds: 1200), () {
      if (mounted && !_isReady && !_showFailed && _status == _PreheatStatus.idle) {
        setState(() => _status = _PreheatStatus.connecting);
      }
    });
    _slowTimer = Timer(const Duration(seconds: 8), () {
      if (mounted &&
          !_isReady &&
          !_showFailed &&
          (_status == _PreheatStatus.idle ||
              _status == _PreheatStatus.connecting)) {
        setState(() => _status = _PreheatStatus.slow);
      }
    });

    _loadFuture = Future.microtask(_preload);
    _loadFuture.then((ok) {
      if (!mounted) return;
      _connectingTimer?.cancel();
      _slowTimer?.cancel();
      if (ok) {
        // NodeSeek 官方域名完成重登提示后同样直接进首页，跳过 480ms 退场遮罩动画。
        if (_isOfficialNodeSeekHost) {
          setState(() {
            _isReady = true;
            _exitDone = true;
          });
          return;
        }
        setState(() => _isReady = true);
        // 下一帧再启动退场动画，确保首页首帧已挂载不会吞帧。
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (!mounted) return;
          final controller = _exitController;
          if (controller == null) {
            setState(() => _exitDone = true);
            return;
          }
          final reduceMotion =
              MediaQuery.disableAnimationsOf(context) ||
              MediaQuery.reduceMotionOf(context);
          if (reduceMotion) {
            controller.value = 1.0;
            setState(() => _exitDone = true);
          } else {
            controller.forward();
          }
        });
      } else {
        setState(() {
          _showFailed = true;
          _status = _PreheatStatus.failed;
        });
      }
    });
  }

  void _bindStatusMonitors() {
    _monitorsBound = true;
    _connectivitySub = ConnectivityService().connectionStream.listen((connected) {
      if (!mounted || _isReady) return;
      if (!connected) {
        setState(() => _status = _PreheatStatus.offline);
      } else if (_status == _PreheatStatus.offline) {
        setState(() => _status = _PreheatStatus.connecting);
      }
    });
    CfChallengeService().inProgressNotifier.addListener(_onCfProgressChanged);
  }

  void _onCfProgressChanged() {
    if (!mounted || _isReady) return;
    final verifying = CfChallengeService().inProgressNotifier.value;
    if (verifying) {
      setState(() => _status = _PreheatStatus.verifyingCf);
    } else if (_status == _PreheatStatus.verifyingCf) {
      setState(() => _status = _PreheatStatus.connecting);
    }
  }

  Future<void> _loadVersion() async {
    try {
      final info = await PackageInfo.fromPlatform();
      if (mounted && info.version.isNotEmpty) {
        setState(() => _versionLabel = 'v${info.version}');
      }
    } catch (_) {
      // 测试环境或平台插件不可用时静默忽略版本号。
    }
  }

  void _readIconStyle() {
    SharedPreferences.getInstance().then((prefs) {
      final saved = prefs.getString('pref_app_icon');
      final style = saved == 'modern'
          ? AppIconStyle.modern
          : AppIconStyle.classic;
      if (mounted && style != _iconStyle) {
        setState(() => _iconStyle = style);
      }
    });
  }

  Future<bool> _preload() async {
    try {
      if (MigrationService.requiresRelogin && mounted) {
        await _showReloginDialog();
      }

      // 保持 NodeSeek 官方域名直通快路径不变。
      if (_isOfficialNodeSeekHost) {
        _error = null;
        return true;
      } else {
        await PreloadedDataService().ensureLoaded();
        EmojiHandler().init();
      }

      _error = null;
      return true;
    } catch (e) {
      debugPrint('[PreheatGate] Preload failed: $e');
      _error = e;
      return false;
    }
  }

  bool get _isOfficialNodeSeekHost {
    final host = Uri.tryParse(AppConstants.baseUrl)?.host;
    return host == 'www.nodeseek.com';
  }

  Future<void> _showReloginDialog() async {
    MigrationService.requiresRelogin = false;
    await showAppDialog(
      // ignore: use_build_context_synchronously
      context: context,
      barrierDismissible: false,
      builder: (ctx) => AlertDialog(
        title: Text(S.current.migration_title),
        content: Text(S.current.migration_reloginRequired),
        actions: [
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: Text(S.current.common_confirm),
          ),
        ],
      ),
    );
  }

  void _retry() {
    setState(_startLoad);
  }

  void _skip() {
    _connectingTimer?.cancel();
    _slowTimer?.cancel();
    setState(() {
      _error ??= TimeoutException(S.current.preheat_userSkipped);
      _showFailed = true;
      _status = _PreheatStatus.failed;
    });
  }

  @override
  void dispose() {
    _connectingTimer?.cancel();
    _slowTimer?.cancel();
    _connectivitySub?.cancel();
    if (_monitorsBound) {
      CfChallengeService().inProgressNotifier.removeListener(
        _onCfProgressChanged,
      );
    }
    _exitController?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    // 无论加载状态如何，都设置 context，避免 CF 验证等待 context 造成死锁。
    PreloadedDataService().setNavigatorContext(context);

    if (_exitDone) {
      return widget.child;
    }

    if (_showFailed) {
      return _PreheatFailed(
        error: _error,
        versionLabel: _versionLabel,
        onRetry: _retry,
      );
    }

    final controller = _exitController;
    if (controller == null) {
      return widget.child;
    }

    final hasAcrylic = Platform.isMacOS || Platform.isWindows;

    return _ExitTimeline(
      controller: controller,
      isReady: _isReady,
      hasAcrylic: hasAcrylic,
      homeChild: widget.child,
      splashChild: _PreheatLoading(
        onSkip: _skip,
        iconStyle: _iconStyle,
        status: _status,
        versionLabel: _versionLabel,
        exitController: controller,
      ),
    );
  }
}

/// 480ms 退场时间线编排：
/// - logo `1.0 → 0.9`（蓄力）→ `4.0`（冲出）
/// - 启动页底色淡出
/// - 手机端首页 `1.04 → 1.0` 落位；桌面亚克力改透明度淡入
class _ExitTimeline extends StatelessWidget {
  const _ExitTimeline({
    required this.controller,
    required this.isReady,
    required this.hasAcrylic,
    required this.homeChild,
    required this.splashChild,
  });

  final AnimationController controller;
  final bool isReady;
  final bool hasAcrylic;
  final Widget homeChild;
  final Widget splashChild;

  @override
  Widget build(BuildContext context) {
    final splashFade = Tween<double>(begin: 1.0, end: 0.0).animate(
      CurvedAnimation(
        parent: controller,
        curve: const Interval(0.35, 1.0, curve: Curves.easeOutCubic),
      ),
    );
    final homeScale = Tween<double>(begin: 1.04, end: 1.0).animate(
      CurvedAnimation(
        parent: controller,
        curve: const Interval(0.20, 1.0, curve: Curves.easeOutCubic),
      ),
    );
    final homeOpacity = Tween<double>(begin: 0.0, end: 1.0).animate(
      CurvedAnimation(
        parent: controller,
        curve: const Interval(0.15, 0.90, curve: Curves.easeOut),
      ),
    );

    return Stack(
      fit: StackFit.expand,
      children: [
        if (isReady)
          AnimatedBuilder(
            animation: controller,
            builder: (context, child) {
              if (hasAcrylic) {
                return Opacity(opacity: homeOpacity.value, child: child);
              }
              return Transform.scale(scale: homeScale.value, child: child);
            },
            child: homeChild,
          ),
        IgnorePointer(
          ignoring: isReady,
          child: FadeTransition(opacity: splashFade, child: splashChild),
        ),
      ],
    );
  }
}

class _PreheatLoading extends StatefulWidget {
  final VoidCallback? onSkip;
  final AppIconStyle iconStyle;
  final _PreheatStatus status;
  final String? versionLabel;
  final AnimationController exitController;

  const _PreheatLoading({
    this.onSkip,
    required this.iconStyle,
    required this.status,
    required this.versionLabel,
    required this.exitController,
  });

  @override
  State<_PreheatLoading> createState() => _PreheatLoadingState();
}

class _PreheatLoadingState extends State<_PreheatLoading>
    with SingleTickerProviderStateMixin {
  late final AnimationController _breathController;
  late final Animation<double> _breathScale;
  late final Animation<double> _breathFade;
  late final Animation<double> _logoExitScale;
  bool _showSkip = false;
  Timer? _skipTimer;

  @override
  void initState() {
    super.initState();
    _breathController = AnimationController(
      duration: const Duration(milliseconds: 2000),
      vsync: this,
    )..repeat(reverse: true);

    _breathScale = Tween<double>(begin: 1.0, end: 1.05).animate(
      CurvedAnimation(parent: _breathController, curve: Curves.easeInOutSine),
    );
    _breathFade = Tween<double>(begin: 0.72, end: 1.0).animate(
      CurvedAnimation(parent: _breathController, curve: Curves.easeInOutSine),
    );

    _logoExitScale = TweenSequence<double>([
      TweenSequenceItem(
        tween: Tween(begin: 1.0, end: 0.90)
            .chain(CurveTween(curve: Curves.easeOut)),
        weight: 28,
      ),
      TweenSequenceItem(
        tween: Tween(begin: 0.90, end: 4.0)
            .chain(CurveTween(curve: Curves.easeInCubic)),
        weight: 72,
      ),
    ]).animate(widget.exitController);

    if (widget.onSkip != null) {
      _skipTimer = Timer(const Duration(seconds: 10), () {
        if (mounted) setState(() => _showSkip = true);
      });
    }
  }

  @override
  void dispose() {
    _skipTimer?.cancel();
    _breathController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final hasAcrylic = Platform.isMacOS || Platform.isWindows;

    return Scaffold(
      backgroundColor: hasAcrylic ? Colors.transparent : colorScheme.surface,
      body: SafeArea(
        child: Stack(
          children: [
            Center(
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  AnimatedBuilder(
                    animation: Listenable.merge([
                      _breathController,
                      widget.exitController,
                    ]),
                    builder: (context, child) {
                      final scale = widget.exitController.value > 0
                          ? _logoExitScale.value
                          : _breathScale.value;
                      final opacity = widget.exitController.value > 0
                          ? 1.0
                          : _breathFade.value;
                      return Transform.scale(
                        scale: scale,
                        child: Opacity(opacity: opacity, child: child),
                      );
                    },
                    child: Container(
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        boxShadow: [
                          BoxShadow(
                            color: colorScheme.primary.withValues(alpha: 0.16),
                            blurRadius: 44,
                            spreadRadius: 0,
                          ),
                        ],
                      ),
                      child: SizedBox(
                        width: 100,
                        height: 100,
                        child: Image.asset(
                          'assets/images/nodeseek_logo.png',
                          fit: BoxFit.contain,
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(height: 28),
                  Text(
                    AppConstants.appName,
                    style: theme.textTheme.headlineMedium?.copyWith(
                      color: colorScheme.onSurface,
                      fontWeight: FontWeight.w700,
                      letterSpacing: 1.0,
                    ),
                  ),
                  if (_showSkip) ...[
                    const SizedBox(height: 24),
                    TextButton(
                      onPressed: widget.onSkip,
                      child: Text(
                        context.l10n.common_skip,
                        style: TextStyle(color: colorScheme.onSurfaceVariant),
                      ),
                    ),
                  ],
                ],
              ),
            ),
            // 页脚版本号
            if (widget.versionLabel != null)
              Positioned(
                bottom: 18,
                left: 20,
                child: Text(
                  widget.versionLabel!,
                  style: theme.textTheme.labelSmall?.copyWith(
                    color: colorScheme.onSurfaceVariant.withValues(alpha: 0.55),
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
              ),
            // 右下角 6 态角标（快路径 1200ms 内不出字保持干净）
            Positioned(
              bottom: 14,
              right: 20,
              child: _StatusCornerBadge(status: widget.status),
            ),
          ],
        ),
      ),
    );
  }
}

class _StatusCornerBadge extends StatelessWidget {
  const _StatusCornerBadge({required this.status});

  final _PreheatStatus status;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final l10n = context.l10n;

    final Widget? content = switch (status) {
      _PreheatStatus.idle => null,
      _PreheatStatus.connecting => _badgeRow(
        icon: SizedBox.square(
          dimension: 12,
          child: CircularProgressIndicator(
            strokeWidth: 1.8,
            color: scheme.onSurfaceVariant,
          ),
        ),
        label: l10n.preheatUx_connecting,
        color: scheme.onSurfaceVariant,
        theme: theme,
      ),
      _PreheatStatus.slow => _badgeRow(
        icon: Icon(
          Icons.schedule_rounded,
          size: 14,
          color: scheme.onSurfaceVariant,
        ),
        label: l10n.preheatUx_slow,
        color: scheme.onSurfaceVariant,
        theme: theme,
      ),
      _PreheatStatus.offline => _badgeRow(
        icon: Icon(Icons.wifi_off_rounded, size: 14, color: scheme.error),
        label: l10n.preheatUx_offline,
        color: scheme.error,
        theme: theme,
      ),
      _PreheatStatus.verifyingCf => _badgeRow(
        icon: const CloudflareMark(size: 14),
        label: l10n.preheatUx_verifyingCf,
        color: const Color(0xFFF38020),
        theme: theme,
      ),
      _PreheatStatus.failed => _badgeRow(
        icon: Icon(Icons.error_outline_rounded, size: 14, color: scheme.error),
        label: l10n.preheatUx_failed,
        color: scheme.error,
        theme: theme,
      ),
    };

    return AnimatedSwitcher(
      duration: const Duration(milliseconds: 220),
      child: content == null
          ? const SizedBox.shrink(key: ValueKey('idle'))
          : Container(
              key: ValueKey(status),
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
              decoration: BoxDecoration(
                color: scheme.surfaceContainerHighest.withValues(alpha: 0.7),
                borderRadius: BorderRadius.circular(14),
              ),
              child: content,
            ),
    );
  }

  Widget _badgeRow({
    required Widget icon,
    required String label,
    required Color color,
    required ThemeData theme,
  }) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        icon,
        const SizedBox(width: 6),
        Text(
          label,
          style: theme.textTheme.labelSmall?.copyWith(
            color: color,
            fontWeight: FontWeight.w500,
          ),
        ),
      ],
    );
  }
}

class _PreheatFailed extends StatelessWidget {
  final VoidCallback onRetry;
  final Object? error;
  final String? versionLabel;

  const _PreheatFailed({
    required this.onRetry,
    this.error,
    this.versionLabel,
  });

  void _openAbout(BuildContext context) {
    Navigator.of(
      context,
    ).push(MaterialPageRoute(builder: (_) => const AboutPage()));
  }

  void _openNetworkSettings(BuildContext context) {
    Navigator.of(
      context,
    ).push(MaterialPageRoute(builder: (_) => const NetworkSettingsPage()));
  }

  Future<void> _confirmLogout(BuildContext context) async {
    final confirmed = await showAppDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(context.l10n.common_logout),
        content: Text(context.l10n.preheat_logoutConfirm),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: Text(context.l10n.common_cancel),
          ),
          TextButton(
            onPressed: () => Navigator.pop(context, true),
            child: Text(context.l10n.common_exit),
          ),
        ],
      ),
    );
    if (confirmed == true && context.mounted) {
      LogWriter.instance.write({
        'timestamp': DateTime.now().toIso8601String(),
        'level': 'info',
        'type': 'lifecycle',
        'event': 'logout_active',
        'message': S.current.preheat_logoutMessage,
      });
      await NodeSeekClient().logout(callApi: false, refreshPreload: false);
      onRetry();
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final buttonStyle = IconButton.styleFrom(
      backgroundColor: colorScheme.surfaceContainerHighest.withValues(
        alpha: 0.5,
      ),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
    );
    final hasAcrylic = Platform.isMacOS || Platform.isWindows;

    return Scaffold(
      backgroundColor: hasAcrylic ? Colors.transparent : colorScheme.surface,
      body: SafeArea(
        child: Column(
          children: [
            // 右上角仅保留非破坏性入口：关于 & 网络设置
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  IconButton(
                    icon: const Icon(Icons.info_outline_rounded),
                    tooltip: context.l10n.common_about,
                    style: buttonStyle,
                    onPressed: () => _openAbout(context),
                  ),
                  const SizedBox(width: 8),
                  IconButton(
                    icon: const Icon(Icons.network_check_rounded),
                    tooltip: context.l10n.preheat_networkSettings,
                    style: buttonStyle,
                    onPressed: () => _openNetworkSettings(context),
                  ),
                ],
              ),
            ),
            Expanded(
              child: ErrorView(
                error: error ?? Exception(context.l10n.preheatUx_failed),
                onRetry: onRetry,
              ),
            ),
            // 破坏性「退出登录」降级到页脚低强调区域，降低误触风险。
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 4, 20, 14),
              child: Row(
                children: [
                  if (versionLabel != null)
                    Text(
                      versionLabel!,
                      style: theme.textTheme.labelSmall?.copyWith(
                        color: colorScheme.onSurfaceVariant.withValues(
                          alpha: 0.55,
                        ),
                      ),
                    ),
                  const Spacer(),
                  TextButton.icon(
                    onPressed: () => _confirmLogout(context),
                    icon: Icon(
                      Icons.logout_rounded,
                      size: 16,
                      color: colorScheme.onSurfaceVariant,
                    ),
                    label: Text(
                      context.l10n.common_logout,
                      style: TextStyle(color: colorScheme.onSurfaceVariant),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
