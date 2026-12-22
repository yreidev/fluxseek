import 'dart:ui' show lerpDouble;

import 'package:app_icons/app_icons.dart';
import 'package:m3e_ui/m3e_ui.dart';
import 'package:material_ui/material_ui.dart';

import '../../l10n/s.dart';

/// 首页搜索胶囊 ↔ 搜索页搜索框的跨页 Hero tag。
const kSearchCapsuleHeroTag = 'topics-search-capsule';

/// 搜索胶囊静态视觉：首页头部 morph 层与 Hero flight shuttle 共用。
///
/// [iconLeftPadding]/[hintOpacity] 由 morph 进度驱动（整行态 16/1.0，
/// 收拢成 40×40 图标态 8/0.0），几何由外层 Positioned.fromRect 控制，
/// 本组件只负责内容排布，任意宽度下都成立。
class SearchCapsule extends StatelessWidget {
  const SearchCapsule({
    super.key,
    this.onTap,
    this.hintOpacity = 1.0,
    this.iconLeftPadding = 16.0,
    this.iconSize = 20.0,
    this.backgroundOpacity = 1.0,
  });

  final VoidCallback? onTap;
  final double hintOpacity;
  final double iconLeftPadding;

  /// glyph 尺寸：整行胶囊态 20（配 14 号 hint 文字），morph 落位后
  /// 插值到 24 与工具栏其他图标（🔔 等默认 24）同大。
  final double iconSize;

  /// 灰底不透明度：morph 收尾阶段渐隐到 0，落位后是纯图标。
  final double backgroundOpacity;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    return M3eElasticPress(
      enabled: onTap != null && backgroundOpacity > 0,
      child: MediaQuery.withClampedTextScaling(
        maxScaleFactor: 1.2,
        child: Material(
          color: colorScheme.surfaceContainerHighest.withValues(
            alpha: 0.5 * backgroundOpacity,
          ),
          shape: RoundedSuperellipseBorder(
            borderRadius: context.shapes.borderRadius(20),
          ),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: onTap,
            customBorder: RoundedSuperellipseBorder(
              borderRadius: context.shapes.borderRadius(20),
            ),
            child: Row(
              children: [
                SizedBox(width: iconLeftPadding),
                Icon(
                  Symbols.search_rounded,
                  size: iconSize,
                  color: context.emphasis.accent,
                ),
                Expanded(
                  child: hintOpacity <= 0
                      ? const SizedBox.shrink()
                      : Padding(
                          padding: const EdgeInsets.only(left: 8, right: 12),
                          child: Opacity(
                            opacity: hintOpacity,
                            child: Text(
                              S.current.topics_searchHint,
                              maxLines: 1,
                              softWrap: false,
                              overflow: TextOverflow.clip,
                              style: TextStyle(
                                color: colorScheme.onSurfaceVariant,
                                fontSize: 14,
                              ),
                            ),
                          ),
                        ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Hero flight 期间的插值胶囊：从 Hero 两端捕获真实参数插值，
/// 避免首页头部收起态与搜索页输入胶囊两端形态不一致导致的闪烁跳变。
Widget searchCapsuleFlightShuttle(
  BuildContext flightContext,
  Animation<double> animation,
  HeroFlightDirection flightDirection,
  BuildContext fromHeroContext,
  BuildContext toHeroContext,
) {
  SearchCapsule? homeEnd;
  final fromChild = (fromHeroContext.widget as Hero).child;
  final toChild = (toHeroContext.widget as Hero).child;
  if (fromChild is SearchCapsule) {
    homeEnd = fromChild;
  } else if (toChild is SearchCapsule) {
    homeEnd = toChild;
  }
  return _SearchCapsuleFlight(animation: animation, homeEnd: homeEnd);
}

class _SearchCapsuleFlight extends StatelessWidget {
  const _SearchCapsuleFlight({required this.animation, this.homeEnd});

  final Animation<double> animation;
  final SearchCapsule? homeEnd;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final hintStyle = TextStyle(
      color: colorScheme.onSurfaceVariant,
      fontSize: 14,
    );
    return MediaQuery.withClampedTextScaling(
      maxScaleFactor: 1.2,
      child: AnimatedBuilder(
        animation: animation,
        builder: (context, _) {
          final v = animation.value.clamp(0.0, 1.0);
          final double bgOpacity = lerpDouble(
            homeEnd?.backgroundOpacity ?? 1.0,
            1.0,
            v,
          )!;
          final double iconSize = lerpDouble(
            homeEnd?.iconSize ?? 20.0,
            20.0,
            v,
          )!;
          final double iconLeft = lerpDouble(
            homeEnd?.iconLeftPadding ?? 16.0,
            16.0,
            v,
          )!;
          final double homeHintOpacity =
              (homeEnd?.hintOpacity ?? 1.0) * (1.0 - v);

          Widget hintLayer(double left, String text, double opacity) {
            if (opacity <= 0) return const SizedBox.shrink();
            return Positioned.fill(
              left: left,
              right: 12,
              child: Align(
                alignment: Alignment.centerLeft,
                child: Opacity(
                  opacity: opacity,
                  child: Text(
                    text,
                    maxLines: 1,
                    softWrap: false,
                    overflow: TextOverflow.clip,
                    style: hintStyle,
                  ),
                ),
              ),
            );
          }

          return Material(
            color: colorScheme.surfaceContainerHighest.withValues(
              alpha: 0.5 * bgOpacity,
            ),
            shape: RoundedSuperellipseBorder(
              borderRadius: context.shapes.borderRadius(20),
            ),
            clipBehavior: Clip.antiAlias,
            child: Stack(
              children: [
                Positioned.fill(
                  left: iconLeft,
                  child: Align(
                    alignment: Alignment.centerLeft,
                    child: Opacity(
                      opacity: 1.0 - v,
                      child: Icon(
                        Symbols.search_rounded,
                        size: iconSize,
                        color: context.emphasis.accent,
                      ),
                    ),
                  ),
                ),
                hintLayer(
                  iconLeft + iconSize + 8,
                  S.current.topics_searchHint,
                  homeHintOpacity,
                ),
                hintLayer(16, S.current.search_hintText, v),
              ],
            ),
          );
        },
      ),
    );
  }
}
