import 'dart:async';
import 'dart:ui';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:m3e_ui/m3e_ui.dart' show M3eNavigationBar, UiShapesContext;
import 'package:material_ui/material_ui.dart';

import '../../navigation/nav_action_bus.dart';
import '../../providers/preferences_provider.dart';
import '../../services/window_state_service.dart';
import '../../settings/definitions/bottom_nav_defs.dart';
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

    final splitIndex = destinations.length - bottomDestinationCount;
    final topDestinations = destinations.sublist(0, splitIndex);
    final bottomDestinations = destinations.sublist(splitIndex);

    Widget rail = SafeArea(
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

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
      child: Material(
        color: backgroundColor,
        borderRadius: BorderRadius.circular(16),
        child: InkWell(
          borderRadius: BorderRadius.circular(16),
          onTap: onTap,
          child: SizedBox(
            height: 56,
            child: extended
                ? Row(
                    children: [
                      const SizedBox(width: 16),
                      IconTheme(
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
                                ? FontWeight.w600
                                : FontWeight.normal,
                          ),
                        ),
                      ),
                    ],
                  )
                : Center(
                    child: IconTheme(
                      data: IconThemeData(color: iconColor, size: 24),
                      child: icon,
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
/// - 接入 `m3e_ui` 的 [M3eNavigationBar]（弹簧滑动 pill）；
/// - 支持无文字紧凑模式（56dp 高度，与 [M3eNavigationBar] 顶部 12dp + pill 32dp 对称居中）；
/// - 支持悬浮胶囊模式：启用模糊时走 `BackdropFilter` 半透表面，关闭模糊时自动走实色降级。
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
  static const double floatingHorizontalMargin = 16.0;
  static const double floatingBottomMargin = 12.0;

  final int selectedIndex;
  final ValueChanged<int> onDestinationSelected;
  final List<AdaptiveDestination> destinations;

  /// 可选显式覆盖；为 `null` 时读取 [bottomNavLabellessProvider]。
  final bool? labelless;

  /// 可选显式覆盖；为 `null` 时读取 [bottomNavFloatingProvider]。
  final bool? floating;

  /// 可选显式覆盖；为 `null` 时读取 `preferencesProvider.dialogBlur`。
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
  static final ImageFilter _floatingBlurFilter = ImageFilter.blur(
    sigmaX: 18,
    sigmaY: 18,
  );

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
    final labelless =
        widget.labelless ?? ref.watch<bool>(bottomNavLabellessProvider);
    final floating =
        widget.floating ?? ref.watch<bool>(bottomNavFloatingProvider);
    final blurEnabled =
        widget.blurEnabled ??
        ref.watch<bool>(preferencesProvider.select((p) => p.dialogBlur));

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
      backgroundColor: floating
          ? Colors.transparent
          : (baseBarTheme.backgroundColor ?? colorScheme.surfaceContainer),
    );

    Widget bar = NavigationBarTheme(
      data: barThemeData,
      child: M3eNavigationBar(
        selectedIndex: widget.selectedIndex,
        onDestinationSelected: _handleTap,
        destinations: destinations,
      ),
    );

    if (!floating) {
      return bar;
    }

    final bottomPadding = MediaQuery.paddingOf(context).bottom;
    final pillShape = RoundedSuperellipseBorder(
      borderRadius: context.shapes.borderRadius(32),
      side: BorderSide(
        color: colorScheme.outlineVariant.withValues(
          alpha: blurEnabled ? (isDark ? 0.35 : 0.45) : 0.5,
        ),
        width: 0.75,
      ),
    );

    final pillColor = blurEnabled
        ? colorScheme.surfaceContainerHigh.withValues(
            alpha: isDark ? 0.74 : 0.80,
          )
        : colorScheme.surfaceContainerHigh;

    Widget pillBody = ColoredBox(
      color: pillColor,
      child: MediaQuery.removePadding(
        context: context,
        removeBottom: true,
        child: bar,
      ),
    );

    if (blurEnabled) {
      pillBody = BackdropFilter(
        filter: _floatingBlurFilter,
        child: pillBody,
      );
    }

    return Padding(
      padding: EdgeInsets.fromLTRB(
        AdaptiveBottomNavigation.floatingHorizontalMargin,
        0,
        AdaptiveBottomNavigation.floatingHorizontalMargin,
        bottomPadding > 0
            ? bottomPadding
            : AdaptiveBottomNavigation.floatingBottomMargin,
      ),
      child: DecoratedBox(
        decoration: ShapeDecoration(
          shape: pillShape,
          shadows: [
            BoxShadow(
              color: Colors.black.withValues(alpha: isDark ? 0.34 : 0.12),
              blurRadius: 24,
              offset: const Offset(0, 8),
            ),
          ],
        ),
        child: ClipPath(
          clipper: ShapeBorderClipper(shape: pillShape),
          child: pillBody,
        ),
      ),
    );
  }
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
    final passedThreshold = ref.watch(
      navScrollProgressProvider(
        dest.id,
      ).select((v) => v >= navScrollIconThreshold),
    );
    final action = ref.watch(
      preferencesProvider.select((p) => p.bottomSingleTapAction),
    );

    final actionIcon = action.icon;
    final showActionIcon =
        passedThreshold && action != NavTapAction.none && actionIcon != null;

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
