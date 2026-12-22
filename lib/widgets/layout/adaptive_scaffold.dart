import 'dart:io';

import 'package:app_icons/app_icons.dart';
import 'package:common_ui/common_ui.dart';
import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../l10n/s.dart';
import '../../models/category.dart';
import '../../pages/category_topics_page.dart';
import '../../pages/topics_page.dart';
import '../../providers/category_provider.dart';
import '../../providers/pinned_categories_provider.dart';
import '../../providers/preferences_provider.dart';
import '../../providers/topic_list/tab_state_provider.dart';
import '../../utils/responsive.dart';
import '../notification/notification_quick_panel.dart';
import '../topic/category_drawer.dart';
import '../topic/category_tab_manager_sheet.dart';
import 'adaptive_navigation.dart';
import 'category_shortcuts.dart';

/// 导航外框尺寸记账（供浮层、通知面板与列表底部安全区查询）。
@immutable
class NavChromeMetrics {
  const NavChromeMetrics({
    this.railWidth = 0.0,
    this.bottomBarHeight = 0.0,
    this.floatingBottomInset = 0.0,
    this.isFloating = false,
    this.isLabelless = false,
  });

  /// 当前侧边导航栏占位宽度（手机模式为 `0`）。
  final double railWidth;

  /// 底栏本体高度（平板/桌面为 `0`）。
  final double bottomBarHeight;

  /// 悬浮底栏额外的底部留白（非悬浮模式为 `0`）。
  final double floatingBottomInset;

  final bool isFloating;
  final bool isLabelless;

  /// 页面底部滚动内容需要预留的总避让高度。
  double get totalBottomClearance => bottomBarHeight + floatingBottomInset;

  @override
  bool operator ==(Object other) =>
      other is NavChromeMetrics &&
      other.railWidth == railWidth &&
      other.bottomBarHeight == bottomBarHeight &&
      other.floatingBottomInset == floatingBottomInset &&
      other.isFloating == isFloating &&
      other.isLabelless == isLabelless;

  @override
  int get hashCode => Object.hash(
    railWidth,
    bottomBarHeight,
    floatingBottomInset,
    isFloating,
    isLabelless,
  );
}

/// 向下传递 [NavChromeMetrics]，配合 `extendBody: true` 供列表/FAB 计算底部留白。
class BottomNavClearance extends InheritedWidget {
  const BottomNavClearance({
    super.key,
    required this.metrics,
    required super.child,
  });

  final NavChromeMetrics metrics;

  static NavChromeMetrics of(BuildContext context) {
    return context
            .dependOnInheritedWidgetOfExactType<BottomNavClearance>()
            ?.metrics ??
        const NavChromeMetrics();
  }

  /// 直接获取列表底部需要预留的像素高度。
  static double bottomInsetOf(BuildContext context) {
    return of(context).totalBottomClearance;
  }

  @override
  bool updateShouldNotify(covariant BottomNavClearance oldWidget) {
    return oldWidget.metrics != metrics;
  }
}

/// 自适应 Scaffold
///
/// 升级特性：
/// - `extendBody: true` + `FractionalTranslation` paint-only 藏底栏，消除滚动逐帧 relayout 抖动；
/// - 恒驻 `Material` 包裹 body，避免桌面/窗口缩放切换 Acrylic Rail 时销毁子树丢失动画；
/// - 向下注入 [BottomNavClearance] / [NavChromeMetrics]（含 `railWidth` 记账）。
class AdaptiveScaffold extends ConsumerWidget {
  const AdaptiveScaffold({
    super.key,
    required this.selectedIndex,
    required this.onDestinationSelected,
    required this.destinations,
    required this.body,
    this.floatingActionButton,
    this.railLeading,
    this.railBottomLeading,
    this.extendedRail = false,
  });

  final int selectedIndex;
  final ValueChanged<int> onDestinationSelected;
  final List<AdaptiveDestination> destinations;
  final Widget body;
  final Widget? floatingActionButton;
  final Widget? railLeading;
  final Widget? railBottomLeading;
  final bool extendedRail;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final showRail = Responsive.showNavigationRail(context);
    final sidebarCategoryController = ref.read(
      activeSidebarCategoryIdProvider.notifier,
    );
    final activeSidebarCategoryId = ref.watch(activeSidebarCategoryIdProvider);
    final railSelectedIndex =
        activeSidebarCategoryId != null && selectedIndex == 0
        ? -1
        : selectedIndex;

    final hideBarOnScroll = ref.watch(
      preferencesProvider.select((p) => p.hideBarOnScroll),
    );
    final hideNavOnScroll = selectedIndex == 0 && hideBarOnScroll;
    final visibilityListenable = ref.watch(barVisibilityListenableProvider);

    final labelless = ref.watch(
      preferencesProvider.select((p) => p.bottomNavLabelless),
    );
    final floating = ref.watch(
      preferencesProvider.select((p) => p.bottomNavFloating),
    );

    final hasAcrylic = Platform.isMacOS || Platform.isWindows;
    final useAcrylicRail = showRail && hasAcrylic;
    final railWidth = showRail ? (extendedRail ? 180.0 : 72.0) : 0.0;
    final dividerWidth = (showRail && !useAcrylicRail) ? 1.0 : 0.0;
    final overlayLeftInset = showRail
        ? MediaQuery.paddingOf(context).left + railWidth + dividerWidth
        : 0.0;

    final bottomPadding = MediaQuery.paddingOf(context).bottom;
    final barHeight = showRail
        ? 0.0
        : floating
        ? (labelless
              ? AdaptiveBottomNavigation.floatingLabellessHeight
              : AdaptiveBottomNavigation.floatingLabeledHeight)
        : (labelless
              ? AdaptiveBottomNavigation.labellessHeight
              : AdaptiveBottomNavigation.standardHeight);
    final floatingInset = (!showRail && floating)
        ? bottomPadding + AdaptiveBottomNavigation.floatingBottomMargin
        : 0.0;

    final metrics = NavChromeMetrics(
      railWidth: railWidth + dividerWidth,
      bottomBarHeight: barHeight,
      floatingBottomInset: floatingInset,
      isFloating: !showRail && floating,
      isLabelless: !showRail && labelless,
    );

    final surfaceColor = Theme.of(context).colorScheme.surface;

    return BottomNavClearance(
      metrics: metrics,
      child: Stack(
        children: [
          Scaffold(
            extendBody: !showRail,
            backgroundColor: useAcrylicRail ? Colors.transparent : null,
            body: Row(
              children: [
                if (showRail) ...[
                  AdaptiveNavigationRail(
                    selectedIndex: railSelectedIndex,
                    onDestinationSelected: (index) {
                      sidebarCategoryController.state = null;
                      onDestinationSelected(index);
                    },
                    destinations: destinations,
                    categoryShortcuts: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        CategoryShortcuts(
                          extended: extendedRail,
                          onCategorySelected: (categoryId) {
                            sidebarCategoryController.state = categoryId;
                            if (selectedIndex != 0) {
                              onDestinationSelected(0);
                            }
                            ref
                                    .read(currentTabCategoryIdProvider.notifier)
                                    .state =
                                categoryId;
                          },
                        ),
                        _SidebarCategoryAddButton(
                          extended: extendedRail,
                          onOpenCategoryManager: () async {
                            sidebarCategoryController.state = null;
                            if (selectedIndex != 0) {
                              onDestinationSelected(0);
                            }
                            await Navigator.of(context).push(
                              InteractionPageRoute(
                                builder: (_) => const PinnedCategoryEditPage(),
                              ),
                            );
                          },
                        ),
                      ],
                    ),
                    extended: extendedRail,
                    leading: railLeading,
                    bottomLeading: railBottomLeading,
                  ),
                  if (!useAcrylicRail)
                    const VerticalDivider(thickness: 1, width: 1),
                ],
                Expanded(
                  key: const ValueKey('adaptive-body'),
                  // 恒驻 Material 节点，避免在普通 Rail / Acrylic Rail / 手机间切换时重建子树丢动画。
                  child: Material(
                    type: useAcrylicRail
                        ? MaterialType.canvas
                        : MaterialType.transparency,
                    color: useAcrylicRail ? surfaceColor : Colors.transparent,
                    child: body,
                  ),
                ),
              ],
            ),
            floatingActionButton: floatingActionButton,
            bottomNavigationBar: showRail
                ? null
                : _AnimatedBottomNav(
                    visibilityListenable: visibilityListenable,
                    active: hideNavOnScroll,
                    selectedIndex: selectedIndex,
                    onDestinationSelected: onDestinationSelected,
                    destinations: destinations,
                    labelless: labelless,
                    floating: floating,
                  ),
          ),
          Positioned.fill(
            left: overlayLeftInset,
            child: const SidebarNotificationPanel(),
          ),
          // 分类侧栏：宿主挂在 AdaptiveScaffold 顶层 Stack 末位，完整覆盖底栏与首页 FAB，
          // 同时天然处于后续推入的详情/分类路由之下（1:1 对齐 FluxDO）。
          Positioned.fill(
            child: _AdaptiveCategoryDrawerOverlay(
              selectedIndex: selectedIndex,
              onDestinationSelected: onDestinationSelected,
              enableEdgeSwipe: !showRail && selectedIndex == 0,
            ),
          ),
        ],
      ),
    );
  }
}

class _AdaptiveCategoryDrawerOverlay extends ConsumerWidget {
  const _AdaptiveCategoryDrawerOverlay({
    required this.selectedIndex,
    required this.onDestinationSelected,
    required this.enableEdgeSwipe,
  });

  final int selectedIndex;
  final ValueChanged<int> onDestinationSelected;
  final bool enableEdgeSwipe;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final categoryMap = ref.watch(categoryMapProvider).value;
    final drawerCategories =
        categoryMap?.values.toList() ?? const <Category>[];
    final currentCategoryId = ref.watch(currentTabCategoryIdProvider);
    final currentTags = ref.watch(tabTagsProvider(currentCategoryId));
    final quickTags = ref.watch(tagsProvider).value ?? const <String>[];

    return ControlledCategoryDrawer(
      key: CategoryDrawerHost.drawerKey,
      categories: drawerCategories,
      selectedCategoryId: currentCategoryId,
      selectedTags: currentTags,
      quickTags: quickTags,
      enableEdgeSwipe: enableEdgeSwipe,
      onSelectCategory: (selectedId) {
        final sidebarController = ref.read(
          activeSidebarCategoryIdProvider.notifier,
        );
        if (selectedId == null) {
          sidebarController.state = null;
          ref.read(currentTabCategoryIdProvider.notifier).state = null;
          if (selectedIndex != 0) {
            onDestinationSelected(0);
          }
          return;
        }
        final allPinnedIds = ref.read(pinnedCategoriesProvider);
        final visibleIds = ref.read(visibleCategoryIdsProvider);
        final pinnedIds = visibleIds != null
            ? allPinnedIds.where((id) => visibleIds.contains(id)).toList()
            : allPinnedIds;
        if (pinnedIds.contains(selectedId)) {
          sidebarController.state = selectedId;
          ref.read(currentTabCategoryIdProvider.notifier).state = selectedId;
          if (selectedIndex != 0) {
            onDestinationSelected(0);
          }
          return;
        }
        final category = categoryMap?[selectedId];
        if (category != null) {
          Navigator.of(context).push(
            InteractionPageRoute(
              builder: (_) => CategoryTopicsPage(category: category),
            ),
          );
        }
      },
      onToggleTag: (tag) {
        final activeCategoryId = ref.read(currentTabCategoryIdProvider);
        final existing = ref.read(tabTagsProvider(activeCategoryId));
        final next = existing.contains(tag)
            ? existing.where((t) => t != tag).toList()
            : [...existing, tag];
        ref.read(tabTagsProvider(activeCategoryId).notifier).state = next;
        if (selectedIndex != 0) {
          onDestinationSelected(0);
        }
      },
      onClearTags: () {
        final activeCategoryId = ref.read(currentTabCategoryIdProvider);
        ref.read(tabTagsProvider(activeCategoryId).notifier).state = const [];
      },
      onManageCategories: () {
        Navigator.of(context).push(
          InteractionPageRoute(
            builder: (_) => const PinnedCategoryEditPage(),
          ),
        );
      },
    );
  }
}

class _SidebarCategoryAddButton extends StatelessWidget {
  const _SidebarCategoryAddButton({
    required this.extended,
    required this.onOpenCategoryManager,
  });

  final bool extended;
  final Future<void> Function() onOpenCategoryManager;

  @override
  Widget build(BuildContext context) {
    final shape = RoundedSuperellipseBorder(
      borderRadius: context.shapes.borderRadius(16),
    );
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
      child: Material(
        color: Colors.transparent,
        shape: shape,
        child: InkWell(
          customBorder: shape,
          onTap: onOpenCategoryManager,
          child: SizedBox(
            height: 56,
            child: extended
                ? Row(
                    children: [
                      const SizedBox(width: 16),
                      Icon(
                        Symbols.add_rounded,
                        color: Theme.of(context).colorScheme.onSurfaceVariant,
                        size: 22,
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Text(
                          context.l10n.category_editMyCategories,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            color: Theme.of(
                              context,
                            ).colorScheme.onSurfaceVariant,
                            fontWeight: FontWeight.w500,
                          ),
                        ),
                      ),
                      const SizedBox(width: 12),
                    ],
                  )
                : Center(
                    child: Icon(
                      Symbols.add_rounded,
                      color: Theme.of(context).colorScheme.onSurfaceVariant,
                      size: 22,
                    ),
                  ),
          ),
        ),
      ),
    );
  }
}

/// Paint-only 隐藏动画的底部导航栏（零逐帧 relayout / 零外层 Opacity saveLayer）。
///
/// 由 [visibilityListenable] 直接驱动局部 [FractionalTranslation]，
/// 滚动期间不重建外层 `AdaptiveScaffold` 也不重建内部 `AdaptiveBottomNavigation`；
/// 完全滑出视口后通过 `Visibility` 跳过光栅化采样。
class _AnimatedBottomNav extends StatelessWidget {
  const _AnimatedBottomNav({
    required this.visibilityListenable,
    required this.active,
    required this.selectedIndex,
    required this.onDestinationSelected,
    required this.destinations,
    required this.labelless,
    required this.floating,
  });

  final ValueListenable<double> visibilityListenable;
  final bool active;
  final int selectedIndex;
  final ValueChanged<int> onDestinationSelected;
  final List<AdaptiveDestination> destinations;
  final bool labelless;
  final bool floating;

  @override
  Widget build(BuildContext context) {
    final navChild = RepaintBoundary(
      child: AdaptiveBottomNavigation(
        selectedIndex: selectedIndex,
        onDestinationSelected: onDestinationSelected,
        destinations: destinations,
        labelless: labelless,
        floating: floating,
      ),
    );

    if (!active) {
      return navChild;
    }

    // 悬浮底栏带底部阴影与留白，隐藏时略微多移出一点确保无阴影残留
    final hiddenOffsetY = floating ? 1.35 : 1.0;

    return ValueListenableBuilder<double>(
      valueListenable: visibilityListenable,
      child: navChild,
      builder: (context, visibility, child) {
        final clamped = visibility.clamp(0.0, 1.0);
        return Visibility(
          visible: clamped > 0.001,
          maintainSize: true,
          maintainAnimation: true,
          maintainState: true,
          child: IgnorePointer(
            ignoring: clamped <= 0.05,
            child: FractionalTranslation(
              translation: Offset(0, (1.0 - clamped) * hiddenOffsetY),
              child: child,
            ),
          ),
        );
      },
    );
  }
}
