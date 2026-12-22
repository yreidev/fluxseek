import 'package:material_ui/material_ui.dart';

import '../../utils/directional_horizontal_drag.dart';

/// 全屏侧滑返回避让协调器。
///
/// WebView、代码块或横向滚动组件包裹在 [SwipeBackExclusionRegion] 中后，
/// 落在其屏幕矩形内的按下事件不会触发 [FullscreenSwipeBack]。
class SwipeBackExclusionRegistry {
  SwipeBackExclusionRegistry._();

  static final Set<RenderBox> _regions = <RenderBox>{};

  static void register(RenderBox box) {
    _regions.add(box);
  }

  static void unregister(RenderBox box) {
    _regions.remove(box);
  }

  /// 判断全局坐标 [globalPosition] 是否落在任意避让区域内。
  static bool hitsExcludedRegion(Offset globalPosition) {
    for (final box in _regions) {
      if (!box.attached || !box.hasSize) continue;
      final topLeft = box.localToGlobal(Offset.zero);
      final rect = topLeft & box.size;
      if (rect.contains(globalPosition)) return true;
    }
    return false;
  }
}

/// 标记内部子树为全屏侧滑返回避让区（如 WebView、水平代码块、图集）。
class SwipeBackExclusionRegion extends StatefulWidget {
  const SwipeBackExclusionRegion({
    super.key,
    required this.child,
    this.enabled = true,
  });

  final Widget child;
  final bool enabled;

  @override
  State<SwipeBackExclusionRegion> createState() =>
      _SwipeBackExclusionRegionState();
}

class _SwipeBackExclusionRegionState extends State<SwipeBackExclusionRegion> {
  final GlobalKey _key = GlobalKey();
  RenderBox? _registeredBox;

  void _syncRegistration() {
    final currentBox = widget.enabled
        ? _key.currentContext?.findRenderObject() as RenderBox?
        : null;
    if (!identical(_registeredBox, currentBox)) {
      if (_registeredBox != null) {
        SwipeBackExclusionRegistry.unregister(_registeredBox!);
      }
      _registeredBox = currentBox;
      if (_registeredBox != null) {
        SwipeBackExclusionRegistry.register(_registeredBox!);
      }
    }
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _syncRegistration();
    });
  }

  @override
  void didUpdateWidget(covariant SwipeBackExclusionRegion oldWidget) {
    super.didUpdateWidget(oldWidget);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _syncRegistration();
    });
  }

  @override
  void dispose() {
    if (_registeredBox != null) {
      SwipeBackExclusionRegistry.unregister(_registeredBox!);
      _registeredBox = null;
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return KeyedSubtree(key: _key, child: widget.child);
  }
}

/// 全屏右滑返回容器（基于纯 Dart [DirectionalHorizontalDragGestureRecognizer]）。
///
/// 零 Flutter SDK 补丁：
/// - 触控阈值 `20~24dp`、方向比 `2.5x`、仅在向右拖动达标后抢占手势竞技场；
/// - 自动避让 [SwipeBackExclusionRegion]（如代码块/WebView/横向滚动区域）；
/// - 达到 [dismissFraction] 或速度 ≥ [minFlingVelocity] 时执行返回，否则弹性回弹。
class FullscreenSwipeBack extends StatefulWidget {
  const FullscreenSwipeBack({
    super.key,
    required this.child,
    this.enabled = true,
    this.onBack,
    this.canSwipeBack,
    this.edgeOnlyWidth,
    this.dismissFraction = 0.35,
    this.minFlingVelocity =
        DirectionalHorizontalDragGestureRecognizer.defaultMinFlingVelocity,
    this.showEdgeShadow = true,
  });

  final Widget child;
  final bool enabled;
  final VoidCallback? onBack;
  final bool Function()? canSwipeBack;

  /// 若指定，则仅在屏幕左缘 `[0, edgeOnlyWidth]` 内允许起手；`null` 表示全屏可滑。
  final double? edgeOnlyWidth;

  final double dismissFraction;
  final double minFlingVelocity;
  final bool showEdgeShadow;

  @override
  State<FullscreenSwipeBack> createState() => _FullscreenSwipeBackState();
}

class _FullscreenSwipeBackState extends State<FullscreenSwipeBack>
    with SingleTickerProviderStateMixin {
  late final AnimationController _offsetController;
  double _dragOffset = 0;
  bool _isDragging = false;
  bool _isDismissing = false;

  @override
  void initState() {
    super.initState();
    _offsetController = AnimationController.unbounded(vsync: this)
      ..addListener(() {
        if (mounted) {
          setState(() => _dragOffset = _offsetController.value);
        }
      });
  }

  @override
  void dispose() {
    _offsetController.dispose();
    super.dispose();
  }

  bool _canStartAt(Offset globalPosition) {
    if (!widget.enabled || _isDismissing) return false;
    if (widget.canSwipeBack != null && !widget.canSwipeBack!()) return false;
    if (widget.onBack == null && !Navigator.of(context).canPop()) return false;
    if (SwipeBackExclusionRegistry.hitsExcludedRegion(globalPosition)) {
      return false;
    }
    final edgeWidth = widget.edgeOnlyWidth;
    if (edgeWidth != null) {
      final box = context.findRenderObject() as RenderBox?;
      final localX = box == null
          ? globalPosition.dx
          : box.globalToLocal(globalPosition).dx;
      if (localX > edgeWidth) return false;
    }
    return true;
  }

  void _handleStart(DragStartDetails details) {
    _offsetController.stop();
    setState(() {
      _isDragging = true;
    });
  }

  void _handleUpdate(DragUpdateDetails details) {
    final width = context.size?.width ?? 360.0;
    setState(() {
      _dragOffset = (_dragOffset + details.delta.dx).clamp(0.0, width);
    });
  }

  void _handleEnd(DragEndDetails details) {
    final width = context.size?.width ?? 360.0;
    final velocity = details.velocity.pixelsPerSecond.dx;
    final shouldDismiss =
        _dragOffset >= width * widget.dismissFraction ||
        velocity >= widget.minFlingVelocity;

    setState(() => _isDragging = false);

    if (shouldDismiss) {
      _isDismissing = true;
      _offsetController
          .animateTo(
            width,
            duration: const Duration(milliseconds: 220),
            curve: Curves.easeOutCubic,
          )
          .whenComplete(() {
            if (!mounted) return;
            final onBack = widget.onBack;
            if (onBack != null) {
              onBack();
            } else {
              Navigator.of(context).maybePop();
            }
            if (mounted) {
              setState(() {
                _dragOffset = 0;
                _isDismissing = false;
              });
            }
          });
    } else {
      _offsetController.animateTo(
        0,
        duration: const Duration(milliseconds: 260),
        curve: Curves.easeOutCubic,
      );
    }
  }

  void _handleCancel() {
    setState(() => _isDragging = false);
    _offsetController.animateTo(
      0,
      duration: const Duration(milliseconds: 220),
      curve: Curves.easeOutCubic,
    );
  }

  @override
  Widget build(BuildContext context) {
    if (!widget.enabled) return widget.child;

    return RawGestureDetector(
      behavior: HitTestBehavior.translucent,
      gestures: <Type, GestureRecognizerFactory>{
        DirectionalHorizontalDragGestureRecognizer:
            GestureRecognizerFactoryWithHandlers<
              DirectionalHorizontalDragGestureRecognizer
            >(
              () => DirectionalHorizontalDragGestureRecognizer(
                requirePositiveDx: true,
                minFlingVelocity: widget.minFlingVelocity,
                startAllowedPredicate: _canStartAt,
              ),
              (instance) {
                instance
                  ..onStart = _handleStart
                  ..onUpdate = _handleUpdate
                  ..onEnd = _handleEnd
                  ..onCancel = _handleCancel;
              },
            ),
      },
      child: Stack(
        fit: StackFit.passthrough,
        children: [
          if (_dragOffset > 0)
            Positioned.fill(
              child: IgnorePointer(
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    color: Colors.black.withValues(
                      alpha:
                          (1.0 -
                              (_dragOffset /
                                      ((context.size?.width ?? 360.0).clamp(
                                        1.0,
                                        double.infinity,
                                      ))))
                          .clamp(0.0, 1.0) *
                          0.18,
                    ),
                  ),
                ),
              ),
            ),
          Transform.translate(
            offset: Offset(_dragOffset, 0),
            child: DecoratedBox(
              decoration:
                  (_isDragging || _dragOffset > 0) && widget.showEdgeShadow
                  ? BoxDecoration(
                      boxShadow: [
                        BoxShadow(
                          color: Colors.black.withValues(alpha: 0.14),
                          blurRadius: 16,
                          offset: const Offset(-4, 0),
                        ),
                      ],
                    )
                  : const BoxDecoration(),
              child: widget.child,
            ),
          ),
        ],
      ),
    );
  }
}
