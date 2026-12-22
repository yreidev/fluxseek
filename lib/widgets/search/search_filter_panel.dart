import 'package:app_icons/app_icons.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:m3e_ui/m3e_ui.dart';
import 'package:material_ui/material_ui.dart';

import '../../l10n/s.dart';
import '../../models/category.dart';
import '../../models/search_filter.dart';
import '../../providers/category_provider.dart';
import '../../theme/app_colors.dart';
import '../../utils/font_awesome_helper.dart';
import '../common/category_tags_line.dart' show CategoryColorUtils;
import '../common/topic_badges.dart';

/// 搜索高级过滤器面板
/// 作为 BottomSheet 显示，支持 NodeSeek 版块分类过滤
class SearchFilterPanel extends ConsumerStatefulWidget {
  /// 当前过滤条件
  final SearchFilter filter;

  /// 过滤条件变化回调
  final ValueChanged<SearchFilter> onFilterChanged;

  /// 是否隐藏搜索范围类型（主搜索页面不需要显示）
  final bool hideInType;

  const SearchFilterPanel({
    super.key,
    required this.filter,
    required this.onFilterChanged,
    this.hideInType = false,
  });

  @override
  ConsumerState<SearchFilterPanel> createState() => _SearchFilterPanelState();
}

class _SearchFilterPanelState extends ConsumerState<SearchFilterPanel> {
  late SearchFilter _localFilter;
  final ScrollController _scrollController = ScrollController();

  @override
  void initState() {
    super.initState();
    _localFilter = widget.filter;
  }

  @override
  void dispose() {
    _scrollController.dispose();
    super.dispose();
  }

  void _updateFilter(SearchFilter newFilter) {
    setState(() {
      _localFilter = newFilter;
    });
  }

  void _setCategory(Category? category) {
    if (category == null) {
      _updateFilter(_localFilter.copyWith(clearCategory: true));
    } else {
      String? parentSlug;
      if (category.parentCategoryId != null) {
        final categoryMap = ref.read(categoryMapProvider).value;
        if (categoryMap != null) {
          final parent = categoryMap[category.parentCategoryId];
          parentSlug = parent?.slug;
        }
      }
      _updateFilter(
        _localFilter.copyWith(
          categoryId: category.id,
          categorySlug: category.slug,
          categoryName: category.name,
          parentCategorySlug: parentSlug,
        ),
      );
    }
  }

  void _clearAll() {
    _updateFilter(_localFilter.clear());
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final categoriesAsync = ref.watch(categoriesProvider);

    return Container(
      decoration: ShapeDecoration(
        color: colorScheme.surface,
        shape: RoundedSuperellipseBorder(
          borderRadius: BorderRadius.vertical(top: context.shapes.radius(20)),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // 顶部拖动柄
          Center(
            child: Container(
              margin: const EdgeInsets.only(top: 12),
              width: 32,
              height: 4,
              decoration: ShapeDecoration(
                color: colorScheme.outlineVariant.withValues(alpha: 0.5),
                shape: RoundedSuperellipseBorder(
                  borderRadius: context.shapes.borderRadius(2),
                ),
              ),
            ),
          ),

          // 标题栏
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Text(
                  context.l10n.search_advancedSearch,
                  style: theme.textTheme.titleLarge?.copyWith(
                    fontWeight: FontWeight.w600,
                  ),
                ),
                Visibility(
                  visible: _localFilter.isNotEmpty,
                  maintainSize: true,
                  maintainAnimation: true,
                  maintainState: true,
                  child: TextButton(
                    onPressed: _localFilter.isNotEmpty ? _clearAll : null,
                    style: TextButton.styleFrom(
                      foregroundColor: colorScheme.error,
                      visualDensity: VisualDensity.compact,
                    ),
                    child: Text(context.l10n.common_reset),
                  ),
                ),
              ],
            ),
          ),
          const Divider(height: 1),

          // 内容区域（纯 NodeSeek 分类过滤）
          Expanded(
            child: ListView(
              controller: _scrollController,
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 20),
              children: [
                Text(
                  context.l10n.search_category,
                  style: theme.textTheme.titleMedium?.copyWith(
                    fontWeight: FontWeight.w500,
                  ),
                ),
                const SizedBox(height: 12),
                categoriesAsync.when(
                  data: (categories) => _buildCategoryGrid(
                    context,
                    categories,
                    _localFilter.categoryId,
                  ),
                  loading: () => const Center(
                    child: Padding(
                      padding: EdgeInsets.all(24),
                      child: LoadingSpinner(),
                    ),
                  ),
                  error: (e, _) => Center(
                    child: Text(context.l10n.search_categoryLoadFailed('$e')),
                  ),
                ),
              ],
            ),
          ),

          // 底部确认按钮区域
          SafeArea(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: SizedBox(
                width: double.infinity,
                child: FilledButton(
                  onPressed: () {
                    widget.onFilterChanged(_localFilter);
                    Navigator.pop(context);
                  },
                  style: FilledButton.styleFrom(
                    padding: const EdgeInsets.symmetric(vertical: 14),
                    shape: RoundedSuperellipseBorder(
                      borderRadius: context.shapes.borderRadius(12),
                    ),
                  ),
                  child: Text(
                    context.l10n.search_applyFilter,
                    style: const TextStyle(fontSize: 16),
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildCategoryGrid(
    BuildContext context,
    List<Category> categories,
    int? selectedId,
  ) {
    final topCategories = categories
        .where((c) => c.parentCategoryId == null)
        .toList();

    final Map<int, List<Category>> subcategoryMap = {};
    for (final category in categories) {
      if (category.parentCategoryId != null) {
        subcategoryMap.putIfAbsent(category.parentCategoryId!, () => []);
        subcategoryMap[category.parentCategoryId]!.add(category);
      }
    }

    final List<Category> isolatedParents = [];
    final List<Category> groupParents = [];

    for (final parent in topCategories) {
      if (subcategoryMap.containsKey(parent.id) &&
          subcategoryMap[parent.id]!.isNotEmpty) {
        groupParents.add(parent);
      } else {
        isolatedParents.add(parent);
      }
    }

    final theme = Theme.of(context);
    final greyFallback = context.appColors.grey;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            _CategoryFilterItem(
              name: S.current.common_all,
              color: greyFallback,
              isSelected: selectedId == null,
              onTap: () => _setCategory(null),
              isAll: true,
            ),
            ...isolatedParents.map((category) {
              final isSelected = selectedId == category.id;
              final categoryColor = CategoryColorUtils.category(
                category.color,
                theme,
                fallback: greyFallback,
              );
              return _CategoryFilterItem(
                name: category.name,
                color: categoryColor,
                isSelected: isSelected,
                category: category,
                onTap: () => _setCategory(isSelected ? null : category),
              );
            }),
          ],
        ),

        if (groupParents.isNotEmpty) const SizedBox(height: 16),

        ...groupParents.map((parent) {
          final subcategories = subcategoryMap[parent.id]!;
          final isParentSelected = selectedId == parent.id;
          final parentColor = CategoryColorUtils.category(
            parent.color,
            theme,
            fallback: greyFallback,
          );

          return Padding(
            padding: const EdgeInsets.only(bottom: 16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                _CategoryFilterItem(
                  name: parent.name,
                  color: parentColor,
                  isSelected: isParentSelected,
                  category: parent,
                  onTap: () => _setCategory(isParentSelected ? null : parent),
                ),
                const SizedBox(height: 8),
                IntrinsicHeight(
                  child: Row(
                    children: [
                      Container(
                        width: 2,
                        margin: const EdgeInsets.only(
                          left: 12,
                          right: 12,
                          top: 4,
                          bottom: 4,
                        ),
                        decoration: ShapeDecoration(
                          color: parentColor.withValues(alpha: 0.3),
                          shape: RoundedSuperellipseBorder(
                            borderRadius: context.shapes.borderRadius(1),
                          ),
                        ),
                      ),
                      Expanded(
                        child: Wrap(
                          spacing: 8,
                          runSpacing: 8,
                          children: subcategories.map((sub) {
                            final isSubSelected = selectedId == sub.id;
                            final subColor = CategoryColorUtils.category(
                              sub.color,
                              theme,
                              fallback: greyFallback,
                            );
                            return _CategoryFilterItem(
                              name: sub.name,
                              color: subColor,
                              isSelected: isSubSelected,
                              category: sub,
                              isSubcategory: true,
                              onTap: () =>
                                  _setCategory(isSubSelected ? null : sub),
                            );
                          }).toList(),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          );
        }),
      ],
    );
  }
}

/// 分类过滤项
class _CategoryFilterItem extends StatelessWidget {
  final String name;
  final Color color;
  final bool isSelected;
  final VoidCallback onTap;
  final bool isAll;
  final Category? category;
  final bool isSubcategory;

  const _CategoryFilterItem({
    required this.name,
    required this.color,
    required this.isSelected,
    required this.onTap,
    this.isAll = false,
    this.category,
    this.isSubcategory = false,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final IconData? faIcon = category != null
        ? FontAwesomeHelper.getIcon(category!.icon)
        : null;

    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: onTap,
        customBorder: RoundedSuperellipseBorder(
          borderRadius: context.shapes.borderRadius(6),
        ),
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 200),
          padding: EdgeInsets.only(
            left: isSubcategory ? 6 : 10,
            right: 10,
            top: 6,
            bottom: 6,
          ),
          decoration: ShapeDecoration(
            color: isSelected
                ? color.withValues(alpha: 0.15)
                : color.withValues(alpha: 0.08),
            shape: RoundedSuperellipseBorder(
              borderRadius: context.shapes.borderRadius(6),
              side: BorderSide(
                color: isSelected ? color : color.withValues(alpha: 0.2),
                width: 1,
              ),
            ),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (isAll)
                Icon(
                  Symbols.all_inclusive_rounded,
                  size: 12,
                  color: theme.colorScheme.onSurface,
                )
              else if (faIcon != null)
                Padding(
                  padding: const EdgeInsets.only(right: 6),
                  child: Icon(faIcon, size: 12, color: color),
                )
              else if (category?.readRestricted ?? false)
                Padding(
                  padding: const EdgeInsets.only(right: 6),
                  child: Icon(Symbols.lock_rounded, size: 12, color: color),
                )
              else
                _buildDot(),

              if (!isAll &&
                  faIcon == null &&
                  !(category?.readRestricted ?? false))
                const SizedBox(width: 6)
              else if (isAll)
                const SizedBox(width: 6),

              Text(
                name,
                style: theme.textTheme.labelMedium?.copyWith(
                  fontWeight: isSelected ? FontWeight.w600 : FontWeight.w500,
                  color: theme.colorScheme.onSurface,
                  fontSize: isSubcategory ? 12 : null,
                ),
              ),
              if (isSelected) ...[
                const SizedBox(width: 6),
                Icon(Symbols.check_rounded, size: 14, color: color),
              ],
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildDot() {
    return Container(
      width: 8,
      height: 8,
      decoration: BoxDecoration(color: color, shape: BoxShape.circle),
    );
  }
}

/// 已激活过滤条件显示条
class ActiveSearchFiltersBar extends StatelessWidget {
  final SearchFilter filter;
  final VoidCallback? onClearCategory;
  final VoidCallback? onClearAll;

  const ActiveSearchFiltersBar({
    super.key,
    required this.filter,
    this.onClearCategory,
    this.onClearAll,
  });

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;

    return AnimatedSize(
      duration: const Duration(milliseconds: 300),
      curve: Curves.easeInOut,
      child: filter.isEmpty
          ? const SizedBox.shrink()
          : Container(
              width: double.infinity,
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
              decoration: BoxDecoration(
                color: colorScheme.surfaceContainer.withValues(alpha: 0.5),
                border: Border(
                  bottom: BorderSide(
                    color: colorScheme.outlineVariant.withValues(alpha: 0.2),
                  ),
                ),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Icon(
                        Symbols.filter_list_rounded,
                        size: 14,
                        color: context.emphasis.accent,
                      ),
                      const SizedBox(width: 8),
                      Text(
                        context.l10n.search_currentFilter,
                        style: TextStyle(
                          fontSize: 12,
                          color: context.emphasis.accent,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      const Spacer(),
                      if (onClearAll != null)
                        InkWell(
                          onTap: onClearAll,
                          child: Padding(
                            padding: const EdgeInsets.all(4),
                            child: Text(
                              context.l10n.search_clearAll,
                              style: TextStyle(
                                fontSize: 12,
                                color: colorScheme.error,
                              ),
                            ),
                          ),
                        ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  SingleChildScrollView(
                    scrollDirection: Axis.horizontal,
                    child: Row(
                      children: [
                        if (filter.categoryId != null &&
                            onClearCategory != null)
                          Padding(
                            padding: const EdgeInsets.only(right: 8),
                            child: RemovableCategoryBadge(
                              name:
                                  filter.categoryName ??
                                  S.current.search_category,
                              onDeleted: onClearCategory!,
                              size: const BadgeSize(
                                padding: EdgeInsets.symmetric(
                                  horizontal: 10,
                                  vertical: 6,
                                ),
                                radius: 8,
                                iconSize: 12,
                                fontSize: 12,
                              ),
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
