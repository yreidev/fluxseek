import 'dart:ui' show lerpDouble;

import 'package:m3e_ui/m3e_ui.dart' show UiShapesContext;
import 'package:material_ui/material_ui.dart';

/// 默认搜索胶囊 Hero tag。
const String kSearchCapsuleHeroTag = 'fluxseek-search-capsule';

/// 零闪烁搜索胶囊 Hero 飞行组件。
Widget searchCapsuleFlightShuttle(
  BuildContext flightContext,
  Animation<double> animation,
  HeroFlightDirection flightDirection,
  BuildContext fromHeroContext,
  BuildContext toHeroContext,
) {
  final theme = Theme.of(flightContext);
  final colorScheme = theme.colorScheme;
  final toHero = toHeroContext.widget;
  final fromHero = fromHeroContext.widget;

  return AnimatedBuilder(
    animation: animation,
    builder: (context, _) {
      final t = animation.value;
      final isPush = flightDirection == HeroFlightDirection.push;
      final radius = lerpDouble(20, 24, isPush ? t : 1 - t) ?? 20;
      return Material(
        color: Color.lerp(
          colorScheme.surfaceContainerHighest.withValues(alpha: 0.72),
          colorScheme.surfaceContainerHigh,
          t,
        ),
        shape: RoundedSuperellipseBorder(
          borderRadius: BorderRadius.circular(radius),
        ),
        clipBehavior: Clip.antiAlias,
        child: Stack(
          alignment: Alignment.center,
          children: [
            Opacity(
              opacity: (1 - t * 1.4).clamp(0.0, 1.0),
              child: (fromHero as Hero).child,
            ),
            Opacity(
              opacity: ((t - 0.25) * 1.4).clamp(0.0, 1.0),
              child: (toHero as Hero).child,
            ),
          ],
        ),
      );
    },
  );
}

/// 可折叠搜索胶囊，滚动时从整行胶囊弹簧收拢为 `40×40` 圆形搜索按钮，
/// 并支持跨页面 [Hero] morph 无闪烁飞行。
class SearchCapsule extends StatelessWidget {
  const SearchCapsule({
    super.key,
    required this.hintText,
    required this.onTap,
    this.collapseProgress = 0.0,
    this.heroTag = kSearchCapsuleHeroTag,
    this.height = 40.0,
    this.collapsedSize = 40.0,
    this.leadingIcon = Icons.search_rounded,
    this.trailing,
    this.backgroundColor,
    this.enableHero = true,
  });

  final String hintText;
  final VoidCallback onTap;

  /// 收拢进度：`0.0` 为完整胶囊，`1.0` 为 `40×40` 图标按钮。
  final double collapseProgress;

  final Object heroTag;
  final double height;
  final double collapsedSize;
  final IconData leadingIcon;
  final Widget? trailing;
  final Color? backgroundColor;
  final bool enableHero;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final t = collapseProgress.clamp(0.0, 1.0);
    final contentOpacity = (1.0 - t * 1.8).clamp(0.0, 1.0);
    final fill =
        backgroundColor ??
        colorScheme.surfaceContainerHighest.withValues(alpha: 0.72);
    final radius = context.shapes.borderRadius(999);

    return LayoutBuilder(
      builder: (context, constraints) {
        final maxW = constraints.hasBoundedWidth
            ? constraints.maxWidth
            : 280.0;
        final width = lerpDouble(maxW, collapsedSize, t) ?? maxW;

        final capsule = Material(
          color: fill,
          shape: RoundedSuperellipseBorder(borderRadius: radius),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: onTap,
            child: SizedBox(
              width: width.clamp(collapsedSize, maxW),
              height: height,
              child: Padding(
                padding: EdgeInsets.symmetric(
                  horizontal: lerpDouble(14, 0, t) ?? 14,
                ),
                child: Row(
                  mainAxisAlignment: t > 0.65
                      ? MainAxisAlignment.center
                      : MainAxisAlignment.start,
                  children: [
                    Icon(
                      leadingIcon,
                      size: 20,
                      color: colorScheme.onSurfaceVariant,
                    ),
                    if (contentOpacity > 0.01) ...[
                      SizedBox(width: lerpDouble(10, 0, t) ?? 10),
                      Flexible(
                        child: Opacity(
                          opacity: contentOpacity,
                          child: Text(
                            hintText,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: theme.textTheme.bodyMedium?.copyWith(
                              color: colorScheme.onSurfaceVariant,
                            ),
                          ),
                        ),
                      ),
                      if (trailing != null)
                        Opacity(opacity: contentOpacity, child: trailing!),
                    ],
                  ],
                ),
              ),
            ),
          ),
        );

        if (!enableHero) return capsule;

        return Hero(
          tag: heroTag,
          flightShuttleBuilder: searchCapsuleFlightShuttle,
          child: capsule,
        );
      },
    );
  }
}
