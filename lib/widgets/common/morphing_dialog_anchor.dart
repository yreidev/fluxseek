import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:m3e_ui/m3e_ui.dart';
import 'package:material_ui/material_ui.dart';

import '../../l10n/s.dart';
import '../../utils/dialog_utils.dart';

/// 预览的真实来源。只在打开时截取一帧，飞行期间保留列表占位。
class MorphingDialogAnchor extends StatefulWidget {
  const MorphingDialogAnchor({
    super.key,
    required this.builder,
    this.enabled = true,
    this.bottomGap = 8,
  });

  final WidgetBuilder builder;
  final bool enabled;
  final double bottomGap;

  static MorphingDialogSnapshot? capture(BuildContext context) =>
      context.findAncestorStateOfType<_MorphingDialogAnchorState>()?._capture();

  static Rect? rectOf(BuildContext context) => context
      .findAncestorStateOfType<_MorphingDialogAnchorState>()
      ?._visibleRect();

  @override
  State<MorphingDialogAnchor> createState() => _MorphingDialogAnchorState();
}

class _MorphingDialogAnchorState extends State<MorphingDialogAnchor> {
  final _boundaryKey = GlobalKey();
  final _visible = ValueNotifier(true);
  MorphingDialogSnapshot? _snapshot;

  RenderRepaintBoundary? get _boundary =>
      _boundaryKey.currentContext?.findRenderObject() as RenderRepaintBoundary?;

  Rect? _visibleRect() {
    final boundary = _boundary;
    if (!mounted || boundary == null || !boundary.hasSize) return null;
    final bounds = Rect.fromLTWH(
      0,
      0,
      boundary.size.width,
      math.max(0, boundary.size.height - widget.bottomGap),
    );
    var rect = MatrixUtils.transformRect(boundary.getTransformTo(null), bounds);
    // 部分滚出列表的卡片，从实际可见区域起飞，不能盖到列表上方的工具栏。
    RenderObject descendant = boundary;
    for (
      var ancestor = boundary.parent;
      ancestor != null;
      ancestor = ancestor.parent
    ) {
      final clip = ancestor.describeApproximatePaintClip(descendant);
      if (clip != null) {
        rect = rect.intersect(
          MatrixUtils.transformRect(ancestor.getTransformTo(null), clip),
        );
      }
      descendant = ancestor;
    }
    return rect.isEmpty || !rect.isFinite ? null : rect;
  }

  MorphingDialogSnapshot? _capture() {
    if (!widget.enabled || _snapshot != null) return null;
    final boundary = _boundary;
    final rect = _visibleRect();
    if (boundary == null || rect == null) return null;
    // 复用上一帧的图层，按压反馈此时可能已标记重绘，无需等待下一帧。
    // ignore: invalid_use_of_protected_member
    final layer = boundary.layer;
    if (layer is! OffsetLayer) return null;
    final transform = boundary.getTransformTo(null)..invert();
    final bounds = MatrixUtils.transformRect(transform, rect);
    ui.Image image;
    try {
      image = layer.toImageSync(
        bounds,
        pixelRatio: math.min(MediaQuery.devicePixelRatioOf(context), 2),
      );
    } catch (_) {
      // 图层尚未提交等情况下，仍可正常打开预览。
      return null;
    }
    final snapshot = MorphingDialogSnapshot._(
      rect: rect,
      image: image,
      currentRect: _visibleRect,
      onRestore: () {
        if (!mounted) return;
        _snapshot = null;
        _visible.value = true;
      },
    );
    _snapshot = snapshot;
    _visible.value = false;
    return snapshot;
  }

  @override
  void dispose() {
    _visible.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (!widget.enabled) return Builder(builder: widget.builder);
    return ValueListenableBuilder<bool>(
      valueListenable: _visible,
      builder: (context, visible, child) => ExcludeSemantics(
        excluding: !visible,
        child: Opacity(opacity: visible ? 1 : 0, child: child),
      ),
      child: RepaintBoundary(
        key: _boundaryKey,
        child: Builder(builder: widget.builder),
      ),
    );
  }
}

/// 图片归预览路由所有，路由完全退出后释放；源卡片可以先于路由卸载。
class MorphingDialogSnapshot {
  MorphingDialogSnapshot._({
    required this.rect,
    required this.image,
    required this.currentRect,
    required this._onRestore,
  });

  final Rect rect;
  final ui.Image image;
  final Rect? Function() currentRect;
  VoidCallback? _onRestore;
  bool _disposed = false;

  void restore() {
    _onRestore?.call();
    _onRestore = null;
  }

  void dispose() {
    if (_disposed) return;
    _disposed = true;
    restore();
    image.dispose();
  }
}

/// 所有卡片预览共用转场、快照生命周期和无动画降级。
Future<void> showMorphingPreviewDialog(
  BuildContext context, {
  required WidgetBuilder builder,
  BuildContext? sourceContext,
  Rect? anchorRect,
  Color? anchorColor,
  double anchorRadius = 10,
}) {
  final reducedMotion =
      MediaQuery.disableAnimationsOf(context) ||
      MediaQuery.reduceMotionOf(context);
  final source = sourceContext == null || reducedMotion
      ? null
      : MorphingDialogAnchor.capture(sourceContext);
  final anchor =
      source?.rect ??
      anchorRect ??
      (sourceContext == null
          ? null
          : MorphingDialogAnchor.rectOf(sourceContext));
  try {
    return showAppGeneralDialog<void>(
      context: context,
      barrierDismissible: true,
      barrierLabel: S.current.common_closePreview,
      transitionDuration: reducedMotion
          ? Duration.zero
          : anchor == null
          ? const Duration(milliseconds: 200)
          : MorphingDialogShell.enterDuration,
      transitionBuilder: (context, animation, secondaryAnimation, child) =>
          child,
      pageBuilder: (context, animation, secondaryAnimation) =>
          MorphingDialogShell(
            animation: animation,
            anchorRect: anchor,
            source: source,
            anchorColor: anchorColor,
            anchorRadius: anchorRadius,
            child: builder(context),
          ),
    );
  } catch (_) {
    source?.dispose();
    rethrow;
  }
}

/// 卡片与预览共享同一个运动表面，展开途中再交接正文。
///
/// 在路由完全卸载（`State.dispose`）时释放 [source] 快照纹理，
/// 确保退场动画最后一帧依然可见且零泄漏。
class MorphingDialogShell extends StatefulWidget {
  const MorphingDialogShell({
    super.key,
    required this.animation,
    required this.child,
    this.anchorRect,
    this.source,
    this.anchorColor,
    this.anchorRadius = 10,
    this.targetRadius = 20,
    this.dialogWidth,
  });

  static const enterDuration = Duration(milliseconds: 360);
  static const exitDuration = Duration(milliseconds: 260);
  static const resizeDuration = Duration(milliseconds: 200);

  final Animation<double> animation;
  final Rect? anchorRect;
  final MorphingDialogSnapshot? source;
  final Widget child;
  final Color? anchorColor;
  final double anchorRadius;
  final double targetRadius;
  final double? dialogWidth;

  @override
  State<MorphingDialogShell> createState() => _MorphingDialogShellState();
}

class _MorphingDialogShellState extends State<MorphingDialogShell> {
  @override
  void dispose() {
    widget.source?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final media = MediaQuery.of(context);
    final reducedMotion = media.disableAnimations || media.reduceMotion;
    final insets = EdgeInsets.fromLTRB(
      media.padding.left + 16,
      media.padding.top + 16,
      media.padding.right + 16,
      math.max(media.viewInsets.bottom, media.viewPadding.bottom) + 16,
    );
    return TweenAnimationBuilder<EdgeInsets>(
      tween: EdgeInsetsTween(begin: insets, end: insets),
      duration: reducedMotion ? Duration.zero : MorphingDialogShell.resizeDuration,
      curve: Curves.easeOutCubic,
      builder: (context, padding, child) => _DialogViewport(
        child: _DialogSurface(
          key: const ValueKey('morphing-shell'),
          animation: widget.animation,
          anchorRect: widget.source?.rect ?? widget.anchorRect,
          source: widget.source,
          padding: padding,
          anchorColor:
              widget.anchorColor ??
              theme.cardTheme.color ??
              theme.colorScheme.surfaceContainerLow,
          color: theme.colorScheme.surface,
          sourceBackground: theme.colorScheme.surface,
          anchorRadius: context.shapes.resolve(widget.anchorRadius),
          targetRadius: context.shapes.resolve(widget.targetRadius),
          dialogWidth: widget.dialogWidth,
          spatialCurve: M3eFlags.of(context).enabled
              ? Curves.easeInOutCubicEmphasized
              : Curves.easeInOutCubic,
          reducedMotion: reducedMotion,
          child: child!,
        ),
      ),
      child: reducedMotion
          ? RepaintBoundary(child: widget.child)
          : AnimatedSize(
              duration: MorphingDialogShell.resizeDuration,
              curve: Curves.easeOutCubic,
              alignment: Alignment.topCenter,
              clipBehavior: Clip.none,
              child: RepaintBoundary(child: widget.child),
            ),
    );
  }
}

class _DialogViewport extends SingleChildRenderObjectWidget {
  const _DialogViewport({required super.child});

  @override
  RenderObject createRenderObject(BuildContext context) =>
      _RenderDialogViewport();
}

class _RenderDialogViewport extends RenderShiftedBox {
  _RenderDialogViewport() : super(null);

  @override
  void performLayout() {
    size = constraints.biggest;
    final surface = child! as _RenderDialogSurface;
    surface.layout(BoxConstraints.loose(size), parentUsesSize: true);
    (surface.parentData! as BoxParentData).offset = surface.rect.topLeft;
  }
}

class _DialogSurface extends SingleChildRenderObjectWidget {
  const _DialogSurface({
    super.key,
    required this.animation,
    required this.anchorRect,
    required this.source,
    required this.padding,
    required this.anchorColor,
    required this.color,
    required this.sourceBackground,
    required this.anchorRadius,
    required this.targetRadius,
    required this.dialogWidth,
    required this.spatialCurve,
    required this.reducedMotion,
    required super.child,
  });

  final Animation<double> animation;
  final Rect? anchorRect;
  final MorphingDialogSnapshot? source;
  final EdgeInsets padding;
  final Color anchorColor;
  final Color color;
  final Color sourceBackground;
  final double anchorRadius;
  final double targetRadius;
  final double? dialogWidth;
  final Curve spatialCurve;
  final bool reducedMotion;

  @override
  RenderObject createRenderObject(BuildContext context) =>
      _RenderDialogSurface(this);

  @override
  void updateRenderObject(
    BuildContext context,
    _RenderDialogSurface renderObject,
  ) {
    renderObject.configuration = this;
  }
}

class _RenderDialogSurface extends RenderShiftedBox {
  _RenderDialogSurface(this._configuration) : super(null);

  _DialogSurface _configuration;
  Rect rect = Rect.zero;
  Rect? _closingRect;
  Rect? _returnRect;
  double _reverseStart = 1;
  double _contentScale = 1;
  double _openness = 0;
  bool _orphaned = false;
  final _clipLayer = LayerHandle<ClipRSuperellipseLayer>();
  final _opacityLayer = LayerHandle<OpacityLayer>();
  final _transformLayer = LayerHandle<TransformLayer>();

  Animation<double> get _animation => _configuration.animation;

  set configuration(_DialogSurface value) {
    final animationChanged = _animation != value.animation;
    if (animationChanged && attached) _unlisten();
    _configuration = value;
    if (animationChanged && attached) _listen();
    markNeedsLayout();
  }

  void _listen() {
    _animation.addListener(markNeedsLayout);
    _animation.addStatusListener(_onStatus);
  }

  void _unlisten() {
    _animation.removeListener(markNeedsLayout);
    _animation.removeStatusListener(_onStatus);
  }

  void _onStatus(AnimationStatus status) {
    if (status == AnimationStatus.reverse) {
      _closingRect = rect;
      _reverseStart = _animation.value;
      final currentSource = _configuration.source?.currentRect();
      _returnRect = currentSource ?? _configuration.anchorRect;
      _orphaned = _configuration.source != null && currentSource == null;
    } else if (status == AnimationStatus.forward) {
      _closingRect = null;
      _orphaned = false;
    } else if (status == AnimationStatus.dismissed) {
      _configuration.source?.restore();
    }
    markNeedsLayout();
    markNeedsSemanticsUpdate();
  }

  @override
  void attach(PipelineOwner owner) {
    super.attach(owner);
    _listen();
  }

  @override
  void detach() {
    _unlisten();
    super.detach();
  }

  @override
  void dispose() {
    _clipLayer.layer = null;
    _opacityLayer.layer = null;
    _transformLayer.layer = null;
    super.dispose();
  }

  @override
  void performLayout() {
    final config = _configuration;
    final viewport = Offset.zero & constraints.biggest;
    final available = config.padding.deflateRect(viewport);
    final width = math.min(
      config.dialogWidth ?? (viewport.width * 0.9).clamp(300.0, 500.0),
      math.max(0.0, available.width),
    );
    child!.layout(
      BoxConstraints(
        minWidth: width,
        maxWidth: width,
        maxHeight: math.max(
          0,
          math.min(viewport.height * 0.7, available.height),
        ),
      ),
      parentUsesSize: true,
    );
    final destination = Rect.fromCenter(
      center: available.center,
      width: child!.size.width,
      height: child!.size.height,
    );
    final anchor =
        config.anchorRect ??
        Rect.fromCenter(
          center: destination.center,
          width: destination.width * 0.96,
          height: destination.height * 0.96,
        );
    final raw = _animation.value.clamp(0.0, 1.0);
    _openness = raw;
    if (config.reducedMotion) {
      rect = destination;
      _openness = _animation.status == AnimationStatus.reverse ? 0 : 1;
    } else if (_closingRect != null) {
      final remaining = _reverseStart == 0
          ? 0.0
          : (raw / _reverseStart).clamp(0.0, 1.0);
      final progress = Curves.easeInOutCubic.transform(1 - remaining);
      rect = Rect.lerp(
        _closingRect,
        _orphaned ? _closingRect : (_returnRect ?? anchor),
        progress,
      )!;
    } else {
      rect = Rect.lerp(
        anchor,
        destination,
        config.spatialCurve.transform(raw),
      )!;
    }
    size = rect.size;
    _contentScale = child!.size.width == 0
        ? 1
        : math.min(1, size.width / child!.size.width);
    (child!.parentData! as BoxParentData).offset = Offset(
      (size.width - child!.size.width * _contentScale) / 2,
      0,
    );
  }

  double get _contentOpacity {
    if (_orphaned) return _surfaceOpacity;
    if (_configuration.source == null) {
      return Curves.easeOut.transform(_openness);
    }
    return const Interval(
      0.22,
      0.52,
      curve: Curves.easeOutCubic,
    ).transform(_openness);
  }

  double get _surfaceOpacity => _orphaned
      ? Curves.easeInOut.transform(
          _reverseStart == 0
              ? 0
              : (_animation.value / _reverseStart).clamp(0.0, 1.0),
        )
      : 1;

  double get _sourceOpacity =>
      1 -
      const Interval(
        0.10,
        0.25,
        curve: Curves.easeInOutCubic,
      ).transform(_openness);

  RSuperellipse _shape(Offset offset) {
    final t = Curves.easeOutCubic.transform(_openness);
    return RSuperellipse.fromRectAndRadius(
      offset & size,
      Radius.circular(
        ui.lerpDouble(
          _configuration.anchorRadius,
          _configuration.targetRadius,
          t,
        )!,
      ),
    );
  }

  @override
  bool get alwaysNeedsCompositing => true;

  @override
  void paint(PaintingContext context, Offset offset) {
    if (size.isEmpty) return;
    final config = _configuration;
    final opacity = _contentOpacity;
    final shape = _shape(offset);
    final effects = Curves.easeOutCubic.transform(_openness);
    context.canvas.drawShadow(
      Path()..addRSuperellipse(shape),
      Colors.black.withValues(alpha: 0.22 * _surfaceOpacity),
      12 * effects,
      true,
    );
    final background = config.source != null
        ? Color.lerp(config.sourceBackground, config.color, effects)!
        : config.anchorRect != null
        ? Color.lerp(config.anchorColor, config.color, effects)!
        : config.color.withValues(alpha: opacity);
    context.canvas.drawRSuperellipse(
      shape,
      Paint()
        ..color = background.withValues(alpha: background.a * _surfaceOpacity),
    );
    _clipLayer.layer = context.pushClipRSuperellipse(
      needsCompositing,
      offset,
      Offset.zero & size,
      _shape(Offset.zero),
      (context, offset) {
        if (opacity > 0) {
          _opacityLayer.layer = context.pushOpacity(
            offset,
            (opacity * 255).round(),
            (context, offset) {
              final childOffset = (child!.parentData! as BoxParentData).offset;
              _transformLayer.layer = context.pushTransform(
                needsCompositing,
                offset,
                Matrix4.identity()
                  ..translateByDouble(childOffset.dx, childOffset.dy, 0, 1)
                  ..scaleByDouble(_contentScale, _contentScale, 1, 1),
                (context, offset) => context.paintChild(child!, offset),
                oldLayer: _transformLayer.layer,
              );
            },
            oldLayer: _opacityLayer.layer,
          );
        }
        final source = config.source;
        final sourceOpacity = _sourceOpacity;
        if (source != null && sourceOpacity > 0 && !_orphaned) {
          final scale = math.min(size.width / source.rect.width, 1.04);
          final imageSize = source.rect.size * scale;
          context.canvas.drawImageRect(
            source.image,
            Rect.fromLTWH(
              0,
              0,
              source.image.width.toDouble(),
              source.image.height.toDouble(),
            ),
            Rect.fromLTWH(
              offset.dx + (size.width - imageSize.width) / 2,
              offset.dy,
              imageSize.width,
              imageSize.height,
            ),
            Paint()
              ..color = Colors.white.withValues(alpha: sourceOpacity)
              ..filterQuality = FilterQuality.medium,
          );
        }
      },
      oldLayer: _clipLayer.layer,
    );
  }

  @override
  bool hitTestSelf(Offset position) => _shape(Offset.zero).contains(position);

  @override
  bool hitTestChildren(BoxHitTestResult result, {required Offset position}) {
    if (_animation.status != AnimationStatus.completed ||
        !_shape(Offset.zero).contains(position)) {
      return false;
    }
    return result.addWithPaintOffset(
      offset: (child!.parentData! as BoxParentData).offset,
      position: position,
      hitTest: (result, position) => child!.hitTest(result, position: position),
    );
  }

  @override
  void applyPaintTransform(RenderBox child, Matrix4 transform) {
    super.applyPaintTransform(child, transform);
    transform.scaleByDouble(_contentScale, _contentScale, 1, 1);
  }

  @override
  void visitChildrenForSemantics(RenderObjectVisitor visitor) {
    if (_animation.status == AnimationStatus.completed) {
      super.visitChildrenForSemantics(visitor);
    }
  }
}
