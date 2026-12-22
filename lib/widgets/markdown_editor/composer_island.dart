import 'dart:math' as math;

import 'package:common_ui/common_ui.dart';
import 'package:m3e_ui/m3e_ui.dart';
import 'package:material_ui/material_ui.dart';

const double kComposerIslandRadius = 18;
const double kComposerIslandInset = 8;
const double kComposerIslandBottomGap = 10;

/// 只负责玻璃与裁切；材质遵循全局玻璃开关和档位，高对比度实色策略由 GlassSurface 统一处理。
class ComposerIsland extends StatelessWidget {
  const ComposerIsland({
    super.key,
    required this.child,
    this.anchorSurfaceKey,
    this.padding,
    this.radius = kComposerIslandRadius,
    this.expansion = 0,
    this.docked = false,
    this.bottomSafeInset = 0,
    this.surfaceKey = const ValueKey('composer-island-surface'),
  });

  final Widget child;
  final Key? anchorSurfaceKey;
  final EdgeInsetsGeometry? padding;
  final double radius;

  /// 与浮岛几何共用 0–1 进度，保持展开与收起的材质连续。
  final double expansion;

  /// 贴合键盘或底部面板顶边：取消底缝与左右留白，仅保留顶部圆角。
  final bool docked;

  /// 贴底抽屉态下包进玻璃表面内部的底部安全区高度（承接 Home 指示条，消除下方空白条）。
  final double bottomSafeInset;

  /// 玻璃表面的标识 Key；工具栏保持默认，其他复用同款材质的浮岛可自定义避免冲突。
  final Key? surfaceKey;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final effectivePadding =
        padding ??
        (docked
            ? EdgeInsets.zero
            : const EdgeInsets.fromLTRB(
                kComposerIslandInset,
                0,
                kComposerIslandInset,
                kComposerIslandBottomGap,
              ));
    final borderColor = theme.colorScheme.outlineVariant.withValues(
      alpha: isDark ? 0.36 : 0.48,
    );
    final outlineShape = RoundedSuperellipseBorder(
      borderRadius: context.shapes.borderRadius(radius),
      side: BorderSide(color: borderColor, width: 0.6),
    );
    final innerPadding = docked && padding == null
        ? EdgeInsets.fromLTRB(
            kComposerIslandInset,
            0,
            kComposerIslandInset,
            bottomSafeInset,
          )
        : (bottomSafeInset > 0
              ? EdgeInsets.only(bottom: bottomSafeInset)
              : EdgeInsets.zero);
    return Padding(
      padding: effectivePadding,
      child: KeyedSubtree(
        key: anchorSurfaceKey,
        child: CustomPaint(
          foregroundPainter: docked
              ? _TopRoundedBorderPainter(
                  radius: context.shapes.resolve(radius),
                  color: borderColor,
                  strokeWidth: 0.6,
                )
              : null,
          child: DecoratedBox(
            position: DecorationPosition.foreground,
            decoration: docked
                ? const BoxDecoration()
                : ShapeDecoration(shape: outlineShape),
            child: GlassSurfaceFrame(
              key: surfaceKey,
              radius: radius,
              bottomFlat: docked,
              recipe: GlassRecipe.lerp(
                GlassRecipe.toolbar,
                GlassRecipe.sheet,
                expansion,
              ),
              child: Material(
                color: Colors.transparent,
                child: Padding(padding: innerPadding, child: child),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// 贴边抽屉态仅绘制顶边与顶部圆角细线，避免贴屏边缘与底边出现多余接缝线。
class _TopRoundedBorderPainter extends CustomPainter {
  const _TopRoundedBorderPainter({
    required this.radius,
    required this.color,
    required this.strokeWidth,
  });

  final double radius;
  final Color color;
  final double strokeWidth;

  @override
  void paint(Canvas canvas, Size size) {
    final inset = strokeWidth / 2;
    final r = math.min(radius, math.min(size.width / 2, size.height));
    final path = Path()
      ..moveTo(inset, r)
      ..arcToPoint(Offset(r, inset), radius: Radius.circular(r))
      ..lineTo(size.width - r, inset)
      ..arcToPoint(Offset(size.width - inset, r), radius: Radius.circular(r));
    canvas.drawPath(
      path,
      Paint()
        ..color = color
        ..style = PaintingStyle.stroke
        ..strokeWidth = strokeWidth,
    );
  }

  @override
  bool shouldRepaint(_TopRoundedBorderPainter oldDelegate) =>
      radius != oldDelegate.radius ||
      color != oldDelegate.color ||
      strokeWidth != oldDelegate.strokeWidth;
}

/// 编辑器工具栏按钮统一样式：视觉高亮块居中留出上下呼吸空隙，与浮岛外圆角同心贴合。
ButtonStyle composerToolButtonStyle(
  BuildContext context, {
  bool active = false,
  bool compact = false,
}) {
  final colors = Theme.of(context).colorScheme;
  final motion =
      M3eFlags.of(context).enabled &&
      !(MediaQuery.disableAnimationsOf(context) ||
          MediaQuery.reduceMotionOf(context));
  final size = compact ? const Size(36, 36) : const Size(38, 36);
  return IconButton.styleFrom(
    minimumSize: size,
    maximumSize: size,
    padding: EdgeInsets.zero,
    visualDensity: VisualDensity.standard,
    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
    shape: compact
        ? context.shapes.circle() as OutlinedBorder
        : RoundedSuperellipseBorder(
            borderRadius: context.shapes.borderRadius(12),
          ),
    foregroundColor: active
        ? colors.onSecondaryContainer
        : colors.onSurfaceVariant,
    backgroundColor: active ? colors.secondaryContainer : Colors.transparent,
  ).copyWith(
    animationDuration: motion
        ? const Duration(milliseconds: 150)
        : Duration.zero,
  );
}

/// 内容处理与光标滑块共享一个紧凑底色胶囊，与左侧分类/标签胶囊保持同一视觉高度和同心圆角。
class ComposerEditingControls extends StatelessWidget {
  const ComposerEditingControls({super.key, required this.children});

  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final separated = <Widget>[];
    for (var i = 0; i < children.length; i++) {
      if (i > 0) {
        separated.add(
          SizedBox(
            height: 14,
            child: VerticalDivider(
              width: 1,
              thickness: 0.8,
              color: colors.outlineVariant.withValues(alpha: 0.45),
            ),
          ),
        );
      }
      separated.add(children[i]);
    }
    return Padding(
      padding: const EdgeInsets.only(right: 4),
      child: Center(
        widthFactor: 1,
        child: DecoratedBox(
          decoration: ShapeDecoration(
            color: colors.surfaceContainerHighest.withValues(alpha: .46),
            shape: RoundedSuperellipseBorder(
              borderRadius: context.shapes.borderRadius(11),
            ),
          ),
          child: SizedBox(
            height: 30,
            child: Row(mainAxisSize: MainAxisSize.min, children: separated),
          ),
        ),
      ),
    );
  }
}
