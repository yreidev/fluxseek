import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:common_ui/common_ui.dart';
import 'package:flutter/physics.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:m3e_ui/m3e_ui.dart';
import 'package:material_ui/material_ui.dart';

import '../../navigation/nav_action_bus.dart';
import '../../providers/preferences_provider.dart';
import '../../services/window_state_service.dart';
import '../../utils/platform_utils.dart';

/// 导航目标项配置
class AdaptiveDestination {
  const AdaptiveDestination({
    required this.id,
    required this.icon,
    required this.selectedIcon,
    required this.label,
  });

  /// 稳定 id（home / profile / notifications / ...），用于 NavActionBus 定向派发
  /// 以及页面发布滚动进度到 [navScrollProgressProvider]。
  final String id;
  final Widget icon;
  final Widget selectedIcon;
  final String label;
}

/// 侧边导航栏组件 (平板/桌面)
/// 支持将最后 N 个导航项固定在底部
class AdaptiveNavigationRail extends StatelessWidget {
  const AdaptiveNavigationRail({
    super.key,
    required this.selectedIndex,
    required this.onDestinationSelected,
    required this.destinations,
    this.categoryShortcuts,
    this.extended = false,
    this.leading,
    this.bottomLeading,
    this.bottomDestinationCount = 1,
  });

  final int selectedIndex;
  final ValueChanged<int> onDestinationSelected;
  final List<AdaptiveDestination> destinations;
  final Widget? categoryShortcuts;
  final bool extended;
  final Widget? leading;

  /// 底部导航项上方的自定义组件
  final Widget? bottomLeading;

  /// 固定在底部的导航项数量（从末尾算起）
  final int bottomDestinationCount;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final isDesktop = PlatformUtils.isDesktop;

    final safeBottomCount = bottomDestinationCount.clamp(
      0,
      destinations.length,
    );
    final splitIndex = destinations.length - safeBottomCount;
    final topDestinations = destinations.sublist(0, splitIndex);
    final bottomDestinations = destinations.sublist(splitIndex);

    final Widget rail = SafeArea(
      child: SizedBox(
        width: extended ? 180 : 72,
        child: Column(
          children: [
            if (leading != null) ...[leading!, const SizedBox(height: 8)],
            const SizedBox(height: 16),
            ...topDestinations.asMap().entries.map((entry) {
              final index = entry.key;
              final dest = entry.value;
              final selected = index == selectedIndex;

              return _NavigationRailItem(
                icon: selected
                    ? _ActiveDestinationIcon(
                        dest: dest,
                        defaultIcon: dest.selectedIcon,
                      )
                    : dest.icon,
                label: dest.label,
                selected: selected,
                extended: extended,
                colorScheme: colorScheme,
                onTap: () => onDestinationSelected(index),
              );
            }),
            if (categoryShortcuts != null)
              Expanded(
                child: SingleChildScrollView(
                  padding: const EdgeInsets.only(top: 4),
                  child: categoryShortcuts!,
                ),
              )
            else
              const Spacer(),
            if (bottomLeading != null) ...[
              bottomLeading!,
              const SizedBox(height: 8),
            ],
            ...bottomDestinations.asMap().entries.map((entry) {
              final index = entry.key + splitIndex;
              final dest = entry.value;
              final selected = index == selectedIndex;

              return _NavigationRailItem(
                icon: selected
                    ? _ActiveDestinationIcon(
                        dest: dest,
                        defaultIcon: dest.selectedIcon,
                      )
                    : dest.icon,
                label: dest.label,
                selected: selected,
                extended: extended,
                colorScheme: colorScheme,
                onTap: () => onDestinationSelected(index),
              );
            }),
            const SizedBox(height: 16),
          ],
        ),
      ),
    );

    if (isDesktop) {
      return GestureDetector(
        behavior: HitTestBehavior.translucent,
        onPanStart: (_) =>
            WindowStateService.instance.currentWindow?.startDragging(),
        child: rail,
      );
    }

    return rail;
  }
}

class _NavigationRailItem extends StatelessWidget {
  const _NavigationRailItem({
    required this.icon,
    required this.label,
    required this.selected,
    required this.extended,
    required this.colorScheme,
    required this.onTap,
  });

  final Widget icon;
  final String label;
  final bool selected;
  final bool extended;
  final ColorScheme colorScheme;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final backgroundColor = selected
        ? colorScheme.secondaryContainer
        : Colors.transparent;
    final iconColor = selected
        ? colorScheme.onSecondaryContainer
        : colorScheme.onSurfaceVariant;
    final itemShape = RoundedSuperellipseBorder(
      borderRadius: context.shapes.borderRadius(16),
    );

    return Tooltip(
      message: extended ? '' : label,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
        child: Material(
          color: backgroundColor,
          shape: itemShape,
          child: InkWell(
            customBorder: itemShape,
            onTap: onTap,
            child: SizedBox(
              height: 56,
              child: extended
                  ? Row(
                      children: [
                        const SizedBox(width: 16),
                        IconTheme.merge(
                          data: IconThemeData(color: iconColor, size: 24),
                          child: icon,
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Text(
                            label,
                            style: TextStyle(
                              color: iconColor,
                              fontWeight: selected
                                  ? FontWeight.w500
                                  : FontWeight.normal,
                            ),
                          ),
                        ),
                      ],
                    )
                  : Center(
                      child: IconTheme.merge(
                        data: IconThemeData(color: iconColor, size: 24),
                        child: icon,
                      ),
                    ),
            ),
          ),
        ),
      ),
    );
  }
}

/// 底部导航栏组件 (手机)
///
/// 升级特性：
/// - 接入 `common_ui` 的 [GlassSurface] (`GlassRecipe.navigation`)，在开启柔光玻璃时
///   使用液态玻璃着色器与光学边缘光，关闭时自动降级为实色表面；
/// - 悬浮胶囊形态与全宽底栏形态统一遵循柔光玻璃策略；
/// - 支持无文字紧凑模式（56dp 全宽 / 40dp 胶囊条目）；
/// - 保留单击 / 双击已选中项的手势派发总线。
class AdaptiveBottomNavigation extends ConsumerStatefulWidget {
  const AdaptiveBottomNavigation({
    super.key,
    required this.selectedIndex,
    required this.onDestinationSelected,
    required this.destinations,
    this.labelless,
    this.floating,
    this.blurEnabled,
  });

  static const double standardHeight = 80.0;
  static const double labellessHeight = 56.0;
  static const double floatingLabeledHeight =
      _CapsuleMetrics.itemHeightLabeled + _CapsuleMetrics.innerInset * 2;
  static const double floatingLabellessHeight =
      _CapsuleMetrics.itemHeightLabelless + _CapsuleMetrics.innerInset * 2;
  static const double floatingHorizontalMargin = _CapsuleMetrics.outerMargin;
  static const double floatingBottomMargin = _CapsuleMetrics.bottomMargin;

  final int selectedIndex;
  final ValueChanged<int> onDestinationSelected;
  final List<AdaptiveDestination> destinations;

  /// 可选显式覆盖；为 `null` 时读取 `preferencesProvider.bottomNavLabelless`。
  final bool? labelless;

  /// 可选显式覆盖；为 `null` 时读取 `preferencesProvider.bottomNavFloating`。
  final bool? floating;

  /// 可选局部玻璃开关覆盖；为 `null` 时由根部 [GlassSettingsScope] 控制。
  final bool? blurEnabled;

  @override
  ConsumerState<AdaptiveBottomNavigation> createState() =>
      _AdaptiveBottomNavigationState();
}

class _AdaptiveBottomNavigationState
    extends ConsumerState<AdaptiveBottomNavigation> {
  int? _lastActiveTapIndex;
  DateTime? _lastActiveTapTime;
  Timer? _pendingSingleTap;

  static const _doubleTapWindow = Duration(milliseconds: 300);

  @override
  void dispose() {
    _cancelPendingSingleTap();
    super.dispose();
  }

  void _cancelPendingSingleTap() {
    _pendingSingleTap?.cancel();
    _pendingSingleTap = null;
  }

  void _handleTap(int index) {
    if (index != widget.selectedIndex) {
      _cancelPendingSingleTap();
      widget.onDestinationSelected(index);
      _lastActiveTapIndex = null;
      _lastActiveTapTime = null;
      return;
    }

    final prefs = ref.read(preferencesProvider);
    final single = prefs.bottomSingleTapAction;
    final doubleAction = prefs.bottomDoubleTapAction;

    final hasSingle = single != NavTapAction.none;
    final hasDouble = doubleAction != NavTapAction.none;
    if (!hasSingle && !hasDouble) return;

    final now = DateTime.now();
    final id = widget.destinations[index].id;

    final isDouble =
        hasDouble &&
        _lastActiveTapIndex == index &&
        _lastActiveTapTime != null &&
        now.difference(_lastActiveTapTime!) < _doubleTapWindow;

    if (isDouble) {
      _cancelPendingSingleTap();
      final navAction = doubleAction.toNavAction();
      if (navAction != null) {
        ref.dispatchNavAction(id, navAction);
      }
      _lastActiveTapIndex = null;
      _lastActiveTapTime = null;
      return;
    }

    _lastActiveTapIndex = index;
    _lastActiveTapTime = now;

    if (!hasSingle) return;

    final navAction = single.toNavAction();
    if (navAction == null) return;

    if (hasDouble) {
      _cancelPendingSingleTap();
      _pendingSingleTap = Timer(_doubleTapWindow, () {
        _pendingSingleTap = null;
        if (!mounted) return;
        ref.dispatchNavAction(id, navAction);
        if (_lastActiveTapIndex == index) {
          _lastActiveTapIndex = null;
          _lastActiveTapTime = null;
        }
      });
    } else {
      ref.dispatchNavAction(id, navAction);
    }
  }

  @override
  Widget build(BuildContext context) {
    final bool labelless =
        widget.labelless ??
        ref.watch<bool>(
          preferencesProvider.select((p) => p.bottomNavLabelless),
        );
    final bool floating =
        widget.floating ??
        ref.watch<bool>(preferencesProvider.select((p) => p.bottomNavFloating));
    final localGlassEnabled = widget.blurEnabled ?? true;

    // 悬浮胶囊：自绘条目布局 + GlassSurfaceFrame(radius: 32, GlassRecipe.navigation)
    if (floating) {
      final itemHeight = _CapsuleMetrics.itemHeight(
        context,
        labelless: labelless,
      );
      return _FloatingBottomBarShell(
        itemHeight: itemHeight,
        itemCount: widget.destinations.length,
        glassEnabled: localGlassEnabled,
        child: _CapsuleNavBar(
          selectedIndex: widget.selectedIndex,
          onDestinationSelected: _handleTap,
          destinations: widget.destinations,
          labelless: labelless,
          itemHeight: itemHeight,
        ),
      );
    }

    // 全宽底栏：GlassSurface(GlassRecipe.navigation) + M3eNavigationBar
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final isDark = theme.brightness == Brightness.dark;
    final baseBarTheme = NavigationBarTheme.of(context);
    final barHeight = labelless
        ? AdaptiveBottomNavigation.labellessHeight
        : (baseBarTheme.height ?? AdaptiveBottomNavigation.standardHeight);

    final destinations = widget.destinations.map((d) {
      return NavigationDestination(
        icon: d.icon,
        selectedIcon: _ActiveDestinationIcon(
          dest: d,
          defaultIcon: d.selectedIcon,
        ),
        label: d.label,
      );
    }).toList();

    final barThemeData = baseBarTheme.copyWith(
      height: barHeight,
      labelBehavior: labelless
          ? NavigationDestinationLabelBehavior.alwaysHide
          : baseBarTheme.labelBehavior,
      backgroundColor: Colors.transparent,
    );

    return GlassSurface(
      recipe: GlassRecipe.navigation,
      shape: const RoundedSuperellipseBorder(),
      enabled: localGlassEnabled,
      drawOpticalBorder: false,
      drawFallbackBorder: false,
      child: DecoratedBox(
        position: DecorationPosition.foreground,
        decoration: BoxDecoration(
          border: Border(
            top: BorderSide(
              color: colorScheme.outlineVariant.withValues(
                alpha: isDark ? 0.28 : 0.45,
              ),
              width: 0.6,
            ),
          ),
        ),
        child: NavigationBarTheme(
          data: barThemeData,
          child: M3eNavigationBar(
            selectedIndex: widget.selectedIndex,
            onDestinationSelected: _handleTap,
            destinations: destinations,
          ),
        ),
      ),
    );
  }
}

/// 悬浮胶囊底栏的几何规格。
abstract final class _CapsuleMetrics {
  /// 选中 pill 的最大横向拉伸比例（18%）
  static const double maxStretch = 0.18;

  /// 达到最大拉伸所需的速度（槽位/秒）
  static const double fullStretchSlotsPerSecond = 8;

  /// 带字态 item 基准高
  static const double itemHeightLabeled = 48;

  /// 无字态 item 高（图标 24 + 上下各 8）
  static const double itemHeightLabelless = 40;

  /// 图标尺寸
  static const double iconSize = 24;

  /// 图标区距 item 顶部的偏移
  static const double iconTop = 4;

  /// 图标底边到标签顶边的间距
  static const double iconGap = 1;

  /// 标签距 item 底部的留白
  static const double labelBottom = 4;

  /// 标签字号
  static const double labelSize = 11;

  /// 标签行高倍数
  static const double labelHeight = 1.2;

  /// 胶囊内容四周留白
  static const double innerInset = 4;

  /// 槽宽 / item 高的比例
  static const double slotAspect = 1.6;

  /// 槽宽下限
  static const double minSlotWidth = 56;

  /// 胶囊距屏幕左右边缘的最小外边距
  static const double outerMargin = 12;

  /// 胶囊距屏幕底缘的外边距
  static const double bottomMargin = 8;

  /// 胶囊最大宽度（宽屏居中悬浮不铺满）
  static const double maxWidth = 420;

  static double itemHeight(BuildContext context, {required bool labelless}) {
    if (labelless) return itemHeightLabelless;
    final scaled = MediaQuery.textScalerOf(
      context,
    ).scale(labelSize * labelHeight);
    final natural = iconTop + iconSize + iconGap + scaled + labelBottom;
    return math.max(itemHeightLabeled, natural);
  }

  static double slotWidth(double itemHeight) =>
      math.max(itemHeight * slotAspect, minSlotWidth);
}

/// 已选中 tab 的动态图标
///
/// 根据 [navScrollProgressProvider] 和用户配置的 [NavTapAction] 决定显示：
/// - 距顶 < 阈值 或 单击动作为 none 或 动作无对应图标 → 显示默认 selectedIcon
/// - 距顶 ≥ [navScrollIconThreshold] → 显示单击动作对应的反馈图标
class _ActiveDestinationIcon extends ConsumerWidget {
  const _ActiveDestinationIcon({required this.dest, required this.defaultIcon});

  final AdaptiveDestination dest;
  final Widget defaultIcon;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final action = ref.watch(
      preferencesProvider.select((p) => p.bottomSingleTapAction),
    );

    final actionIcon = action.icon;
    final showActionIcon =
        action != NavTapAction.none &&
        actionIcon != null &&
        ref.watch(
          navScrollProgressProvider(
            dest.id,
          ).select((progress) => progress >= navScrollIconThreshold),
        );

    final child = showActionIcon
        ? Icon(actionIcon, key: ValueKey('nav-action-${action.name}'))
        : KeyedSubtree(key: const ValueKey('nav-default'), child: defaultIcon);

    return AnimatedSwitcher(
      duration: const Duration(milliseconds: 220),
      switchInCurve: Curves.easeOutCubic,
      switchOutCurve: Curves.easeInCubic,
      transitionBuilder: (c, anim) => FadeTransition(
        opacity: anim,
        child: ScaleTransition(
          scale: Tween<double>(begin: 0.7, end: 1.0).animate(anim),
          child: c,
        ),
      ),
      child: child,
    );
  }
}

/// 悬浮底栏外壳：宽度随入口数量自适应的胶囊，悬浮于内容之上。
///
/// 内部使用 [GlassSurfaceFrame]（`RoundedSuperellipseBorder(32)` +
/// `GlassRecipe.navigation` + 光学边缘光），关闭玻璃时自动降级实色。
class _FloatingBottomBarShell extends StatelessWidget {
  const _FloatingBottomBarShell({
    required this.itemHeight,
    required this.itemCount,
    required this.glassEnabled,
    required this.child,
  });

  final double itemHeight;
  final int itemCount;
  final bool glassEnabled;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final content = Padding(
      padding: const EdgeInsets.all(_CapsuleMetrics.innerInset),
      child: child,
    );

    final body = GlassSurfaceFrame(
      radius: 32,
      recipe: GlassRecipe.navigation,
      enabled: glassEnabled,
      child: content,
    );

    return SafeArea(
      top: false,
      child: LayoutBuilder(
        builder: (context, constraints) {
          final maxWidth = math.min(
            constraints.maxWidth - _CapsuleMetrics.outerMargin * 2,
            _CapsuleMetrics.maxWidth,
          );
          final slotWidth = _CapsuleMetrics.slotWidth(itemHeight);
          final width = math.min(
            slotWidth * itemCount + _CapsuleMetrics.innerInset * 2,
            maxWidth,
          );
          return Padding(
            padding: const EdgeInsets.only(
              bottom: _CapsuleMetrics.bottomMargin,
            ),
            child: Align(
              alignment: Alignment.bottomCenter,
              heightFactor: 1.0,
              child: SizedBox(width: width, child: body),
            ),
          );
        },
      ),
    );
  }
}

/// 悬浮胶囊底栏的条目区：图标+标签压实成一组，选中指示 pill 弹簧滑动并随速度拉伸。
class _CapsuleNavBar extends StatefulWidget {
  const _CapsuleNavBar({
    required this.selectedIndex,
    required this.onDestinationSelected,
    required this.destinations,
    required this.labelless,
    required this.itemHeight,
  });

  final int selectedIndex;
  final ValueChanged<int> onDestinationSelected;
  final List<AdaptiveDestination> destinations;
  final bool labelless;
  final double itemHeight;

  @override
  State<_CapsuleNavBar> createState() => _CapsuleNavBarState();
}

class _CapsuleNavBarState extends State<_CapsuleNavBar>
    with SingleTickerProviderStateMixin {
  late final AnimationController _position;

  static final SpringDescription _spring = M3eMotion.fastSpatial.description;

  @override
  void initState() {
    super.initState();
    _position = AnimationController.unbounded(vsync: this)
      ..value = widget.selectedIndex.toDouble();
  }

  @override
  void didUpdateWidget(_CapsuleNavBar oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.selectedIndex != oldWidget.selectedIndex) {
      if (M3eFlags.of(context).enabled) {
        _position.animateWith(
          SpringSimulation(
            _spring,
            _position.value,
            widget.selectedIndex.toDouble(),
            0,
          ),
        );
      } else {
        _position.animateTo(
          widget.selectedIndex.toDouble(),
          duration: const Duration(milliseconds: 200),
          curve: Curves.easeOutCubic,
        );
      }
    }
  }

  @override
  void dispose() {
    _position.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final count = widget.destinations.length;
    if (count == 0) return const SizedBox.shrink();

    final pillColor = scheme.primary.withValues(alpha: 0.11);

    return Semantics(
      role: ui.SemanticsRole.tabBar,
      explicitChildNodes: true,
      container: true,
      child: SizedBox(
        height: widget.itemHeight,
        child: LayoutBuilder(
          builder: (context, constraints) {
            final slot = constraints.maxWidth / count;
            return Stack(
              children: [
                AnimatedBuilder(
                  animation: _position,
                  builder: (context, _) {
                    final pos = _position.value.clamp(
                      0.0,
                      (count - 1).toDouble(),
                    );
                    final stretch = axisStretch(
                      _position.velocity /
                          _CapsuleMetrics.fullStretchSlotsPerSecond,
                      maxStretch: _CapsuleMetrics.maxStretch,
                    );
                    return Positioned(
                      left: slot * pos,
                      top: 0,
                      width: slot,
                      height: widget.itemHeight,
                      child: IgnorePointer(
                        child: Transform(
                          transform: Matrix4.diagonal3Values(
                            1 + stretch.amount,
                            1,
                            1,
                          ),
                          alignment: Alignment(stretch.origin * 2 - 1, 0),
                          child: DecoratedBox(
                            decoration: ShapeDecoration(
                              color: pillColor,
                              shape: RoundedSuperellipseBorder(
                                borderRadius: BorderRadius.all(
                                  context.shapes.radius(9999),
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                    );
                  },
                ),
                Material(
                  type: MaterialType.transparency,
                  child: Row(
                    children: [
                      for (var i = 0; i < count; i++)
                        Expanded(
                          child: _CapsuleNavItem(
                            dest: widget.destinations[i],
                            selected: i == widget.selectedIndex,
                            labelless: widget.labelless,
                            onTap: () => widget.onDestinationSelected(i),
                          ),
                        ),
                    ],
                  ),
                ),
              ],
            );
          },
        ),
      ),
    );
  }
}

/// 胶囊底栏的单个条目：图标顶对齐 + 标签贴底，压实成一组。
class _CapsuleNavItem extends StatelessWidget {
  const _CapsuleNavItem({
    required this.dest,
    required this.selected,
    required this.labelless,
    required this.onTap,
  });

  final AdaptiveDestination dest;
  final bool selected;
  final bool labelless;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final iconColor = selected ? scheme.primary : scheme.onSurfaceVariant;

    final icon = IconTheme.merge(
      data: IconThemeData(color: iconColor, size: _CapsuleMetrics.iconSize),
      child: selected
          ? _ActiveDestinationIcon(dest: dest, defaultIcon: dest.selectedIcon)
          : dest.icon,
    );

    return Semantics(
      role: ui.SemanticsRole.tab,
      selected: selected,
      child: Tooltip(
        message: dest.label,
        child: InkWell(
          customBorder: RoundedSuperellipseBorder(
            borderRadius: BorderRadius.all(context.shapes.radius(9999)),
          ),
          onTap: onTap,
          child: labelless
              ? Center(child: icon)
              : Padding(
                  padding: const EdgeInsets.only(
                    top: _CapsuleMetrics.iconTop,
                    bottom: _CapsuleMetrics.labelBottom,
                  ),
                  child: Column(
                    children: [
                      SizedBox(height: _CapsuleMetrics.iconSize, child: icon),
                      const SizedBox(height: _CapsuleMetrics.iconGap),
                      Expanded(
                        child: Center(
                          child: Text(
                            dest.label,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: _CapsuleMetrics.labelSize,
                              height: _CapsuleMetrics.labelHeight,
                              color: iconColor,
                              fontWeight: selected
                                  ? FontWeight.w600
                                  : FontWeight.w500,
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
