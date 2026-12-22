import 'dart:async';

import 'package:app_icons/app_icons.dart';
import 'package:common_ui/common_ui.dart'
    show GlassRecipe, GlassSurfaceFrame, UiShapesContext;
import 'package:m3e_ui/m3e_ui.dart' show M3eCircularProgress;
import 'package:material_ui/material_ui.dart';

import 'local_notification_service.dart';

/// Toast 类型
enum ToastType { success, error, info }

/// 下载进度 Toast 的原位变身阶段。
enum DownloadToastPhase { downloading, success, error }

/// 下载进度 Toast 句柄。
///
/// 独立于普通 Toast 槽位，避免下载期间吞掉操作反馈；
/// 并支持通过 [complete] 原位 morph 为成功/失败状态。
class DownloadToastHandle {
  OverlayEntry? _entry;
  AnimationController? _controller;
  Timer? _completeDismissTimer;
  final progress = ValueNotifier<double>(-1.0); // -1 = 不确定进度
  final fileName = ValueNotifier<String>('');
  final phase = ValueNotifier<DownloadToastPhase>(
    DownloadToastPhase.downloading,
  );
  bool _disposed = false;
  bool _completed = false;

  bool get isActive => !_disposed && _entry != null;
  bool get isCompleted => _completed;

  /// 更新下载进度（0.0~1.0，-1 为不确定进度）
  void updateProgress(double value) {
    if (!_disposed && !_completed) progress.value = value;
  }

  /// 更新显示的文件名（HEAD 请求获取到更好的文件名时调用）
  void updateFileName(String name) {
    if (!_disposed) fileName.value = name;
  }

  /// 原位变身为成功或失败态，并在 [duration] 后自动收起。
  ///
  /// 若未传入 [duration]，成功态默认 2.5s，失败态默认 5s。
  void complete({
    required bool success,
    String? message,
    Duration? duration,
  }) {
    if (_disposed) return;
    _completed = true;
    _completeDismissTimer?.cancel();
    if (message != null && message.isNotEmpty) {
      fileName.value = message;
    }
    progress.value = success ? 1.0 : -1.0;
    phase.value = success
        ? DownloadToastPhase.success
        : DownloadToastPhase.error;

    final autoDismiss =
        duration ??
        (success
            ? ToastService.downloadCompleteSuccessDuration
            : ToastService.defaultErrorDuration);
    _completeDismissTimer = Timer(autoDismiss, dismiss);
  }

  /// 关闭 Toast
  void dismiss() {
    if (_disposed) return;
    _disposed = true;
    _completeDismissTimer?.cancel();
    _completeDismissTimer = null;
    if (identical(ToastService._downloadHandle, this)) {
      ToastService._downloadHandle = null;
      ToastService._downloadSlotActive.value = false;
    }
    final c = _controller;
    final e = _entry;
    _entry = null;
    _controller = null;
    if (c != null && e != null) {
      c.reverse().then((_) {
        e.remove();
        c.dispose();
        progress.dispose();
        fileName.dispose();
        phase.dispose();
      });
    } else {
      e?.remove();
      progress.dispose();
      fileName.dispose();
      phase.dispose();
    }
  }

  void _disposeImmediate() {
    if (_disposed) return;
    _disposed = true;
    _completeDismissTimer?.cancel();
    _completeDismissTimer = null;
    if (identical(ToastService._downloadHandle, this)) {
      ToastService._downloadHandle = null;
      ToastService._downloadSlotActive.value = false;
    }
    _controller?.dispose();
    _controller = null;
    _entry?.remove();
    _entry = null;
    progress.dispose();
    fileName.dispose();
    phase.dispose();
  }
}

/// 全局 Toast 服务（基于 Overlay，显示在屏幕顶部）。
///
/// 升级特性：
/// - **双槽并行**：下载进度 Toast 与普通 Toast 各自独立槽位，互不吞掉；
/// - **原位变身**：[DownloadToastHandle.complete] 直接在原胶囊上切换颜色/图标；
/// - **重复防抖脉冲**：短时间内重复弹出相同消息/类型时原地 [pulse] 缩放并刷新计时，避免闪动；
/// - **错误 5s 驻留**：[ToastType.error] 默认停留 5 秒，信息与成功停留 3 秒；
/// - **柔光玻璃材质**：通过 [GlassSurfaceFrame]（[GlassRecipe.menu]）统一跟随玻璃开关与高对比度回退。
class ToastService {
  static const Duration defaultSuccessDuration = Duration(seconds: 3);
  static const Duration defaultInfoDuration = Duration(seconds: 3);
  static const Duration defaultErrorDuration = Duration(seconds: 5);
  static const Duration downloadCompleteSuccessDuration = Duration(
    milliseconds: 2500,
  );
  static const Duration duplicateDebounceWindow = Duration(seconds: 2);
  static const double _stackedNormalOffset = 68.0;

  static OverlayEntry? _normalEntry;
  static Timer? _dismissTimer;
  static AnimationController? _normalController;
  static DownloadToastHandle? _downloadHandle;

  static String? _lastMessage;
  static ToastType? _lastType;
  static DateTime? _lastShownAt;
  static final ValueNotifier<int> _pulseToken = ValueNotifier<int>(0);
  static final ValueNotifier<bool> _downloadSlotActive = ValueNotifier<bool>(
    false,
  );

  /// 仅供测试注入 OverlayState。
  @visibleForTesting
  static OverlayState? Function()? debugOverlayProvider;

  /// 仅供测试替换时间源。
  @visibleForTesting
  static DateTime Function()? debugClock;

  /// 当前普通 Toast 是否存活。
  @visibleForTesting
  static bool get hasActiveNormalToast => _normalEntry != null;

  /// 当前下载 Toast 是否存活。
  @visibleForTesting
  static bool get hasActiveDownloadToast => _downloadHandle?.isActive == true;

  /// 当前脉冲触发次数（供单测断言防抖未重建）。
  @visibleForTesting
  static int get pulseCount => _pulseToken.value;

  static DateTime _now() => (debugClock ?? DateTime.now)();

  static OverlayState? _resolveOverlay() {
    final provider = debugOverlayProvider;
    if (provider != null) return provider();
    return navigatorKey.currentState?.overlay;
  }

  static Duration _defaultDurationFor(ToastType type) => switch (type) {
    ToastType.error => defaultErrorDuration,
    ToastType.success => defaultSuccessDuration,
    ToastType.info => defaultInfoDuration,
  };

  /// 触发当前普通 Toast 的轻柔脉冲缩放反馈（如连点复制时调用）。
  static void pulse() {
    if (_normalEntry == null) return;
    _pulseToken.value = _pulseToken.value + 1;
  }

  /// 显示 Toast。
  ///
  /// - 与当前活跃普通 Toast 的 [message] 和 [type] 相同且位于防抖窗内时，
  ///   仅触发 [pulse] 并重置自动关闭计时器，不销毁重建 OverlayEntry；
  /// - 若下载 Toast 正在显示，普通 Toast 会自动错开至下方槽位，绝不丢弃。
  static void show(
    String message, {
    ToastType type = ToastType.info,
    Duration? duration,
    String? actionLabel,
    VoidCallback? onAction,
  }) {
    final effectiveDuration = duration ?? _defaultDurationFor(type);
    final overlay = _resolveOverlay();
    if (overlay == null) return;

    final now = _now();
    final isDuplicate =
        _normalEntry != null &&
        _lastMessage == message &&
        _lastType == type &&
        actionLabel == null &&
        _lastShownAt != null &&
        now.difference(_lastShownAt!) < duplicateDebounceWindow;

    if (isDuplicate) {
      _lastShownAt = now;
      _dismissTimer?.cancel();
      _dismissTimer = Timer(effectiveDuration, () => _dismiss(animate: true));
      pulse();
      return;
    }

    // 仅替换普通槽位，不动下载槽位
    _dismiss(animate: false);

    final entry = OverlayEntry(
      builder: (context) {
        return _ToastWidget(
          message: message,
          type: type,
          actionLabel: actionLabel,
          onAction: onAction,
          pulseToken: _pulseToken,
          downloadSlotActive: _downloadSlotActive,
          stackedOffset: _stackedNormalOffset,
          onControllerCreated: (c) {
            _normalController = c;
            c.forward();
          },
          onDismiss: () => _dismiss(animate: true),
        );
      },
    );

    _normalEntry = entry;
    _lastMessage = message;
    _lastType = type;
    _lastShownAt = now;
    overlay.insert(entry);

    _dismissTimer = Timer(effectiveDuration, () => _dismiss(animate: true));
  }

  /// 显示下载进度 Toast（独立槽位，持久不自动消失直到 [DownloadToastHandle.complete] 或 `dismiss`）
  static DownloadToastHandle showDownload(String fileName) {
    // 仅替换旧的下载槽位，不影响普通 Toast
    _downloadHandle?._disposeImmediate();

    final overlay = _resolveOverlay();
    if (overlay == null) {
      final h = DownloadToastHandle();
      h._disposed = true;
      return h;
    }

    final handle = DownloadToastHandle();
    handle.fileName.value = fileName;

    final entry = OverlayEntry(
      builder: (context) => _DownloadToastWidget(
        fileName: handle.fileName,
        progress: handle.progress,
        phase: handle.phase,
        onControllerCreated: (c) {
          handle._controller = c;
          c.forward();
        },
        onDismiss: () => handle.dismiss(),
      ),
    );

    handle._entry = entry;
    _downloadHandle = handle;
    _downloadSlotActive.value = true;
    overlay.insert(entry);

    return handle;
  }

  /// 显示成功提示（默认 3s）
  static void showSuccess(
    String message, {
    Duration duration = defaultSuccessDuration,
  }) {
    show(message, type: ToastType.success, duration: duration);
  }

  /// 显示错误提示（默认 5s）
  static void showError(
    String message, {
    Duration duration = defaultErrorDuration,
  }) {
    show(message, type: ToastType.error, duration: duration);
  }

  /// 显示信息提示（默认 3s）
  static void showInfo(
    String message, {
    Duration duration = defaultInfoDuration,
  }) {
    show(message, type: ToastType.info, duration: duration);
  }

  static void _dismiss({required bool animate}) {
    _dismissTimer?.cancel();
    _dismissTimer = null;
    _lastMessage = null;
    _lastType = null;
    _lastShownAt = null;

    if (animate && _normalController != null) {
      final controller = _normalController!;
      final entry = _normalEntry;
      _normalEntry = null;
      _normalController = null;
      controller.reverse().then((_) {
        entry?.remove();
        controller.dispose();
      });
    } else {
      _normalController?.dispose();
      _normalController = null;
      _normalEntry?.remove();
      _normalEntry = null;
    }
  }

  /// 清理所有槽位与测试桩（仅供测试 teardown 使用）。
  @visibleForTesting
  static void resetForTest() {
    _dismiss(animate: false);
    _downloadHandle?._disposeImmediate();
    _downloadSlotActive.value = false;
    _pulseToken.value = 0;
    debugOverlayProvider = null;
    debugClock = null;
  }
}

/// 柔光玻璃 Toast 胶囊外壳（统一菜单级玻璃配方、投影与高对比度实色回退）。
class _GlassToastShell extends StatelessWidget {
  const _GlassToastShell({required this.child});

  static const double _radius = 28.0;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return Semantics(
      container: true,
      liveRegion: true,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 480),
        child: DecoratedBox(
          decoration: ShapeDecoration(
            shape: RoundedSuperellipseBorder(
              borderRadius: context.shapes.borderRadius(_radius),
            ),
            shadows: [
              BoxShadow(
                color: Colors.black.withValues(alpha: isDark ? 0.28 : 0.10),
                blurRadius: 24,
                spreadRadius: -6,
                offset: const Offset(0, 10),
              ),
            ],
          ),
          child: GlassSurfaceFrame(
            radius: _radius,
            recipe: GlassRecipe.menu,
            child: Material(type: MaterialType.transparency, child: child),
          ),
        ),
      ),
    );
  }
}

/// 普通 Toast 内容组件
class _ToastWidget extends StatefulWidget {
  final String message;
  final ToastType type;
  final String? actionLabel;
  final VoidCallback? onAction;
  final ValueNotifier<int> pulseToken;
  final ValueNotifier<bool> downloadSlotActive;
  final double stackedOffset;
  final void Function(AnimationController) onControllerCreated;
  final VoidCallback onDismiss;

  const _ToastWidget({
    required this.message,
    required this.type,
    this.actionLabel,
    this.onAction,
    required this.pulseToken,
    required this.downloadSlotActive,
    required this.stackedOffset,
    required this.onControllerCreated,
    required this.onDismiss,
  });

  @override
  State<_ToastWidget> createState() => _ToastWidgetState();
}

class _ToastWidgetState extends State<_ToastWidget>
    with TickerProviderStateMixin {
  late final AnimationController _controller;
  late final AnimationController _pulseController;
  late final Animation<Offset> _slideAnimation;
  late final Animation<double> _fadeAnimation;
  late final Animation<double> _iconAnimation;
  late final Animation<double> _pulseScale;
  double _dragOffset = 0;
  bool _dismissing = false;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 350),
    );
    _pulseController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 220),
    );
    _slideAnimation = Tween<Offset>(
      begin: const Offset(0, -1),
      end: Offset.zero,
    ).animate(CurvedAnimation(parent: _controller, curve: Curves.easeOutCubic));
    _fadeAnimation = Tween<double>(
      begin: 0,
      end: 1,
    ).animate(CurvedAnimation(parent: _controller, curve: Curves.easeOut));
    _iconAnimation = Tween<double>(begin: 0, end: 1).animate(
      CurvedAnimation(
        parent: _controller,
        curve: const Interval(0.2, 1.0, curve: Curves.easeInOutCubic),
      ),
    );
    _pulseScale = TweenSequence<double>([
      TweenSequenceItem(
        tween: Tween<double>(
          begin: 1.0,
          end: 1.05,
        ).chain(CurveTween(curve: Curves.easeOutCubic)),
        weight: 40,
      ),
      TweenSequenceItem(
        tween: Tween<double>(
          begin: 1.05,
          end: 1.0,
        ).chain(CurveTween(curve: Curves.easeOutBack)),
        weight: 60,
      ),
    ]).animate(_pulseController);

    widget.pulseToken.addListener(_onPulse);
    widget.onControllerCreated(_controller);
  }

  void _onPulse() {
    if (!mounted || _dismissing) return;
    _pulseController.forward(from: 0);
  }

  @override
  void dispose() {
    widget.pulseToken.removeListener(_onPulse);
    _pulseController.dispose();
    super.dispose();
  }

  void _onVerticalDragUpdate(DragUpdateDetails details) {
    if (_dismissing) return;
    setState(() {
      _dragOffset = (_dragOffset + details.delta.dy).clamp(-double.infinity, 0);
    });
  }

  void _onVerticalDragEnd(DragEndDetails details) {
    if (_dismissing) return;
    if (_dragOffset < -40 || details.velocity.pixelsPerSecond.dy < -200) {
      _dismissing = true;
      widget.onDismiss();
    } else {
      setState(() => _dragOffset = 0);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final mediaQuery = MediaQuery.of(context);

    final (icon, badgeBg, badgeFg) = switch (widget.type) {
      ToastType.success => (
        Symbols.check_circle_rounded,
        colorScheme.primaryContainer,
        colorScheme.onPrimaryContainer,
      ),
      ToastType.error => (
        Symbols.error_rounded,
        colorScheme.errorContainer,
        colorScheme.onErrorContainer,
      ),
      ToastType.info => (
        Symbols.info_rounded,
        colorScheme.secondaryContainer,
        colorScheme.onSecondaryContainer,
      ),
    };

    return ValueListenableBuilder<bool>(
      valueListenable: widget.downloadSlotActive,
      builder: (context, stacked, child) {
        final top =
            mediaQuery.padding.top +
            12 +
            (stacked ? widget.stackedOffset : 0.0);
        return AnimatedPositioned(
          duration: const Duration(milliseconds: 220),
          curve: Curves.easeOutCubic,
          top: top,
          left: 16,
          right: 16,
          child: child!,
        );
      },
      child: SafeArea(
        top: false,
        bottom: false,
        child: Align(
          alignment: Alignment.topCenter,
          child: SlideTransition(
            position: _slideAnimation,
            child: FadeTransition(
              opacity: _fadeAnimation,
              child: Transform.translate(
                offset: Offset(0, _dragOffset),
                child: Opacity(
                  opacity: (_dragOffset < 0)
                      ? (1.0 + _dragOffset / 120).clamp(0.0, 1.0)
                      : 1.0,
                  child: ScaleTransition(
                    scale: _pulseScale,
                    child: GestureDetector(
                      onVerticalDragUpdate: _onVerticalDragUpdate,
                      onVerticalDragEnd: _onVerticalDragEnd,
                      child: _GlassToastShell(
                        child: Padding(
                          padding: EdgeInsets.fromLTRB(
                            8,
                            8,
                            widget.actionLabel != null ? 8 : 20,
                            8,
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Container(
                                width: 36,
                                height: 36,
                                alignment: Alignment.center,
                                decoration: BoxDecoration(
                                  color: badgeBg,
                                  shape: BoxShape.circle,
                                ),
                                child: widget.type == ToastType.success
                                    ? SizedBox(
                                        width: 22,
                                        height: 22,
                                        child: _AnimatedCheckmark(
                                          progress: _iconAnimation,
                                          color: badgeFg,
                                        ),
                                      )
                                    : Icon(icon, color: badgeFg, size: 22),
                              ),
                              const SizedBox(width: 12),
                              Flexible(
                                child: Text(
                                  widget.message,
                                  style: theme.textTheme.bodyMedium?.copyWith(
                                    color: colorScheme.onSurface,
                                    fontWeight: FontWeight.w500,
                                    letterSpacing: 0.1,
                                  ),
                                  maxLines: 2,
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ),
                              if (widget.actionLabel != null) ...[
                                const SizedBox(width: 12),
                                TextButton(
                                  onPressed: () {
                                    widget.onAction?.call();
                                    widget.onDismiss();
                                  },
                                  style: TextButton.styleFrom(
                                    backgroundColor: badgeBg,
                                    foregroundColor: badgeFg,
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 14,
                                    ),
                                    minimumSize: const Size(0, 36),
                                    tapTargetSize:
                                        MaterialTapTargetSize.shrinkWrap,
                                    shape: RoundedSuperellipseBorder(
                                      borderRadius: BorderRadius.all(
                                        context.shapes.radius(9999),
                                      ),
                                    ),
                                    textStyle: theme.textTheme.labelLarge
                                        ?.copyWith(
                                          fontWeight: FontWeight.w600,
                                        ),
                                  ),
                                  child: Text(widget.actionLabel!),
                                ),
                              ],
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// 下载进度 Toast 组件（支持原位 morph 至完成/失败态）
class _DownloadToastWidget extends StatefulWidget {
  final ValueNotifier<String> fileName;
  final ValueNotifier<double> progress;
  final ValueNotifier<DownloadToastPhase> phase;
  final void Function(AnimationController) onControllerCreated;
  final VoidCallback onDismiss;

  const _DownloadToastWidget({
    required this.fileName,
    required this.progress,
    required this.phase,
    required this.onControllerCreated,
    required this.onDismiss,
  });

  @override
  State<_DownloadToastWidget> createState() => _DownloadToastWidgetState();
}

class _DownloadToastWidgetState extends State<_DownloadToastWidget>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;
  late final Animation<Offset> _slideAnimation;
  late final Animation<double> _fadeAnimation;
  double _dragOffset = 0;
  bool _dismissing = false;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 350),
    );
    _slideAnimation = Tween<Offset>(
      begin: const Offset(0, -1),
      end: Offset.zero,
    ).animate(CurvedAnimation(parent: _controller, curve: Curves.easeOutCubic));
    _fadeAnimation = Tween<double>(
      begin: 0,
      end: 1,
    ).animate(CurvedAnimation(parent: _controller, curve: Curves.easeOut));
    widget.onControllerCreated(_controller);
  }

  void _onVerticalDragUpdate(DragUpdateDetails details) {
    if (_dismissing) return;
    setState(() {
      _dragOffset = (_dragOffset + details.delta.dy).clamp(-double.infinity, 0);
    });
  }

  void _onVerticalDragEnd(DragEndDetails details) {
    if (_dismissing) return;
    if (_dragOffset < -40 || details.velocity.pixelsPerSecond.dy < -200) {
      _dismissing = true;
      widget.onDismiss();
    } else {
      setState(() => _dragOffset = 0);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final mediaQuery = MediaQuery.of(context);

    return Positioned(
      top: mediaQuery.padding.top + 12,
      left: 16,
      right: 16,
      child: SafeArea(
        top: false,
        bottom: false,
        child: Align(
          alignment: Alignment.topCenter,
          child: SlideTransition(
            position: _slideAnimation,
            child: FadeTransition(
              opacity: _fadeAnimation,
              child: Transform.translate(
                offset: Offset(0, _dragOffset),
                child: Opacity(
                  opacity: (_dragOffset < 0)
                      ? (1.0 + _dragOffset / 120).clamp(0.0, 1.0)
                      : 1.0,
                  child: GestureDetector(
                    onVerticalDragUpdate: _onVerticalDragUpdate,
                    onVerticalDragEnd: _onVerticalDragEnd,
                    child: ValueListenableBuilder<DownloadToastPhase>(
                      valueListenable: widget.phase,
                      builder: (context, phase, _) {
                        final (badgeBg, badgeFg) = switch (phase) {
                          DownloadToastPhase.downloading => (
                            colorScheme.tertiaryContainer,
                            colorScheme.onTertiaryContainer,
                          ),
                          DownloadToastPhase.success => (
                            colorScheme.primaryContainer,
                            colorScheme.onPrimaryContainer,
                          ),
                          DownloadToastPhase.error => (
                            colorScheme.errorContainer,
                            colorScheme.onErrorContainer,
                          ),
                        };

                        return _GlassToastShell(
                          child: Padding(
                            padding: const EdgeInsets.fromLTRB(8, 8, 20, 8),
                            child: ValueListenableBuilder<double>(
                              valueListenable: widget.progress,
                              builder: (context, progress, _) {
                                final showPercent =
                                    phase == DownloadToastPhase.downloading &&
                                    progress >= 0;
                                final percentage = showPercent
                                    ? '${(progress * 100).toInt()}%'
                                    : '';

                                final Widget leading = switch (phase) {
                                  DownloadToastPhase.downloading => Stack(
                                    key: const ValueKey('dl-progress'),
                                    alignment: Alignment.center,
                                    children: [
                                      M3eCircularProgress(
                                        value: progress >= 0 ? progress : null,
                                        size: 28,
                                        strokeWidth: 2.5,
                                        color: badgeFg,
                                      ),
                                      Icon(
                                        Symbols.arrow_downward_rounded,
                                        size: 14,
                                        color: badgeFg,
                                      ),
                                    ],
                                  ),
                                  DownloadToastPhase.success => Icon(
                                    Symbols.check_circle_rounded,
                                    key: const ValueKey('dl-success'),
                                    color: badgeFg,
                                    size: 22,
                                  ),
                                  DownloadToastPhase.error => Icon(
                                    Symbols.error_rounded,
                                    key: const ValueKey('dl-error'),
                                    color: badgeFg,
                                    size: 22,
                                  ),
                                };

                                return Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    AnimatedContainer(
                                      duration: const Duration(
                                        milliseconds: 280,
                                      ),
                                      width: 36,
                                      height: 36,
                                      alignment: Alignment.center,
                                      decoration: BoxDecoration(
                                        color: badgeBg,
                                        shape: BoxShape.circle,
                                      ),
                                      child: AnimatedSwitcher(
                                        duration: const Duration(
                                          milliseconds: 220,
                                        ),
                                        transitionBuilder: (child, anim) =>
                                            ScaleTransition(
                                              scale: anim,
                                              child: FadeTransition(
                                                opacity: anim,
                                                child: child,
                                              ),
                                            ),
                                        child: leading,
                                      ),
                                    ),
                                    const SizedBox(width: 12),
                                    Flexible(
                                      child: ValueListenableBuilder<String>(
                                        valueListenable: widget.fileName,
                                        builder: (context, name, _) =>
                                            AnimatedSwitcher(
                                              duration: const Duration(
                                                milliseconds: 200,
                                              ),
                                              child: Text(
                                                name,
                                                key: ValueKey(
                                                  '${phase.name}-$name',
                                                ),
                                                style: theme
                                                    .textTheme
                                                    .bodyMedium
                                                    ?.copyWith(
                                                      color:
                                                          colorScheme.onSurface,
                                                      fontWeight:
                                                          FontWeight.w500,
                                                      letterSpacing: 0.1,
                                                    ),
                                                maxLines: 1,
                                                overflow: TextOverflow.ellipsis,
                                              ),
                                            ),
                                      ),
                                    ),
                                    if (percentage.isNotEmpty) ...[
                                      const SizedBox(width: 10),
                                      Text(
                                        percentage,
                                        style: theme.textTheme.labelMedium
                                            ?.copyWith(
                                              color:
                                                  colorScheme.onSurfaceVariant,
                                              fontFeatures: const [
                                                FontFeature.tabularFigures(),
                                              ],
                                            ),
                                      ),
                                    ],
                                  ],
                                );
                              },
                            ),
                          ),
                        );
                      },
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _AnimatedCheckmark extends StatelessWidget {
  final Animation<double> progress;
  final Color color;

  const _AnimatedCheckmark({required this.progress, required this.color});

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: progress,
      builder: (context, child) {
        return CustomPaint(
          painter: _CheckmarkPainter(progress: progress.value, color: color),
        );
      },
    );
  }
}

class _CheckmarkPainter extends CustomPainter {
  final double progress;
  final Color color;

  _CheckmarkPainter({required this.progress, required this.color});

  @override
  void paint(Canvas canvas, Size size) {
    if (progress == 0) return;

    final paint = Paint()
      ..color = color
      ..strokeWidth = 2.6
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;

    final path = Path();
    final start = Offset(size.width * 0.24, size.height * 0.52);
    final mid = Offset(size.width * 0.43, size.height * 0.71);
    final end = Offset(size.width * 0.77, size.height * 0.33);

    final pathLength1 = (mid - start).distance;
    final pathLength2 = (end - mid).distance;
    final totalLength = pathLength1 + pathLength2;

    final currentLength = totalLength * progress;

    if (currentLength <= pathLength1) {
      final currentMid = Offset.lerp(start, mid, currentLength / pathLength1)!;
      path.moveTo(start.dx, start.dy);
      path.lineTo(currentMid.dx, currentMid.dy);
    } else {
      path.moveTo(start.dx, start.dy);
      path.lineTo(mid.dx, mid.dy);
      final remainingLength = currentLength - pathLength1;
      final currentEnd = Offset.lerp(mid, end, remainingLength / pathLength2)!;
      path.lineTo(currentEnd.dx, currentEnd.dy);
    }

    canvas.drawPath(path, paint);
  }

  @override
  bool shouldRepaint(_CheckmarkPainter oldDelegate) {
    return oldDelegate.progress != progress || oldDelegate.color != color;
  }
}
