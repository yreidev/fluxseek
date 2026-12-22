import 'package:app_icons/app_icons.dart';
import 'package:common_ui/common_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../l10n/s.dart';
import '../../providers/topic_list/filter_provider.dart';
import '../../providers/topic_list/sort_provider.dart';
import 'sort_and_tags_bar.dart';

/// 忽略动作的菜单值哨兵（与筛选/排序枚举值区分）
const _dismissAllValue = #topicFilterMenuDismissAll;

/// 「添加标签」动作哨兵
const _selectTagsValue = #topicFilterMenuSelectTags;

/// 下拉样式
enum DropdownStyle {
  /// 带背景框完整版（用于排序栏）
  normal,

  /// 紧凑版图标 + 文字（用于折叠状态）
  compact,
}

/// 聚合筛选菜单（纯 NodeSeek 参数集）：
/// 收编筛选模式 + 排序级联子菜单 + 标签筛选入口 + 忽略上下文动作。
///
/// `titleStyle: true` 形态呈现为首页常驻工具栏的 Reddit 式聚合标题
/// 「最新 ▾」，配合 M3 Expressive 活指示器（20px 色调圆底 + 弹性翻转
/// chevron）与可选 [titlePrefix]（折叠时承接当前分类名）。
class TopicFilterMenuButton extends StatefulWidget {
  final TopicListFilter currentFilter;
  final bool isLoggedIn;
  final ValueChanged<TopicListFilter> onFilterChanged;
  final TopicSortOrder currentOrder;
  final bool ascending;
  final ValueChanged<TopicSortOrder> onOrderChanged;
  final VoidCallback onToggleAscending;

  /// 非 null 时菜单尾部出现「忽略」动作项
  final VoidCallback? onDismissAll;

  /// 非 null 时菜单出现「按标签筛选」入口；已选标签数量 > 0 时带计数
  final VoidCallback? onSelectTags;
  final int selectedTagCount;

  /// 标题样式：页面标题形态（17pt w700、无底色）；false = 灰底 chip
  final bool titleStyle;

  /// 标题前缀槽（仅 titleStyle）：首页折叠态把当前 tab 名迁入标题
  final Widget? titlePrefix;

  const TopicFilterMenuButton({
    super.key,
    required this.currentFilter,
    required this.isLoggedIn,
    required this.onFilterChanged,
    required this.currentOrder,
    required this.ascending,
    required this.onOrderChanged,
    required this.onToggleAscending,
    this.onDismissAll,
    this.onSelectTags,
    this.selectedTagCount = 0,
    this.titleStyle = false,
    this.titlePrefix,
  });

  @override
  State<TopicFilterMenuButton> createState() => _TopicFilterMenuButtonState();
}

class _TopicFilterMenuButtonState extends State<TopicFilterMenuButton> {
  bool _menuOpen = false;

  void _setMenuOpen(bool open) {
    if (_menuOpen == open || !mounted) return;
    setState(() => _menuOpen = open);
  }

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final label = filterLabel(widget.currentFilter);
    final orderActive = widget.currentOrder != TopicSortOrder.defaultOrder;

    return SwipeDismissiblePopupMenuButton<Object>(
      onOpened: () => _setMenuOpen(true),
      onCanceled: () => _setMenuOpen(false),
      onSelected: (value) {
        _setMenuOpen(false);
        if (value is TopicListFilter) {
          widget.onFilterChanged(value);
        } else if (value is TopicSortOrder) {
          if (value == widget.currentOrder &&
              value != TopicSortOrder.defaultOrder) {
            widget.onToggleAscending();
          } else {
            widget.onOrderChanged(value);
          }
        } else if (value == _dismissAllValue) {
          widget.onDismissAll?.call();
        } else if (value == _selectTagsValue) {
          widget.onSelectTags?.call();
        }
      },
      offset: const Offset(0, 36),
      shape: RoundedSuperellipseBorder(
        borderRadius: context.shapes.borderRadius(12),
      ),
      tooltip: S.current.topic_filterTooltip(label),
      itemBuilder: (context) {
        final items = <PopupMenuEntry<Object>>[];

        final visibleFilters = filterOptions.where(
          (option) => widget.isLoggedIn || option.$1 == TopicListFilter.latest,
        );
        for (final option in visibleFilters) {
          items.add(
            PopupMenuItem<Object>(
              value: option.$1,
              child: Row(
                children: [
                  if (option.$1 == widget.currentFilter)
                    Icon(
                      Symbols.check_rounded,
                      size: 16,
                      color: context.emphasis.selected,
                    )
                  else
                    const SizedBox(width: 16),
                  const SizedBox(width: 8),
                  Text(option.$2),
                ],
              ),
            ),
          );
        }

        // 排序（级联子菜单；仅展示 NodeSeek 支持的排序选项）
        items.add(const PopupMenuDivider());
        items.add(
          ExpandablePopupMenuEntry<Object>(
            icon: Symbols.sort_rounded,
            label: S.current.topic_sortTooltip(widget.currentOrder.label),
            iconColor: orderActive ? context.emphasis.selected : null,
            labelColor: orderActive ? colorScheme.primary : null,
            children: [
              for (final order in supportedTopicSortOrders)
                ExpandableMenuChild<Object>(
                  value: order,
                  icon: _orderIcon(order),
                  label:
                      order == widget.currentOrder &&
                          order != TopicSortOrder.defaultOrder
                      ? '${order.label} ${widget.ascending ? '↑' : '↓'}'
                      : order.label,
                  selected: order == widget.currentOrder,
                ),
            ],
          ),
        );

        // 按标签筛选
        if (widget.onSelectTags != null) {
          items.add(const PopupMenuDivider());
          items.add(
            PopupMenuItem<Object>(
              value: _selectTagsValue,
              child: Row(
                children: [
                  Icon(
                    Symbols.label_rounded,
                    size: 16,
                    color: widget.selectedTagCount > 0
                        ? colorScheme.primary
                        : colorScheme.onSurfaceVariant,
                  ),
                  const SizedBox(width: 8),
                  Text(
                    widget.selectedTagCount > 0
                        ? '${S.current.topic_addTags} (${widget.selectedTagCount})'
                        : S.current.topic_addTags,
                    style: widget.selectedTagCount > 0
                        ? TextStyle(color: colorScheme.primary)
                        : null,
                  ),
                ],
              ),
            ),
          );
        }

        // 上下文动作：忽略
        if (widget.onDismissAll != null) {
          items.add(const PopupMenuDivider());
          items.add(
            PopupMenuItem<Object>(
              value: _dismissAllValue,
              child: Row(
                children: [
                  Icon(
                    Symbols.done_all_rounded,
                    size: 16,
                    color: colorScheme.onSurfaceVariant,
                  ),
                  const SizedBox(width: 8),
                  Text(S.current.topics_dismiss),
                ],
              ),
            ),
          );
        }

        return items;
      },
      child: widget.titleStyle
          ? Padding(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (widget.titlePrefix != null)
                    Flexible(child: widget.titlePrefix!),
                  Text(
                    label,
                    style: TextStyle(
                      fontSize: 17,
                      fontWeight: FontWeight.w700,
                      color: colorScheme.onSurface,
                    ),
                  ),
                  if (orderActive)
                    Container(
                      width: 5,
                      height: 5,
                      margin: const EdgeInsets.only(left: 5),
                      decoration: BoxDecoration(
                        color: colorScheme.primary,
                        shape: BoxShape.circle,
                      ),
                    ),
                  const SizedBox(width: 6),
                  AnimatedContainer(
                    duration: const Duration(milliseconds: 220),
                    curve: Curves.easeOut,
                    width: 20,
                    height: 20,
                    decoration: ShapeDecoration(
                      color: _menuOpen
                          ? colorScheme.secondaryContainer
                          : colorScheme.surfaceContainerHighest.withValues(
                              alpha: 0.6,
                            ),
                      shape: context.shapes.circle(),
                    ),
                    child: AnimatedRotation(
                      turns: _menuOpen ? 0.5 : 0,
                      duration: const Duration(milliseconds: 340),
                      curve: Curves.easeOutBack,
                      child: Icon(
                        Symbols.keyboard_arrow_down_rounded,
                        size: 15,
                        weight: 600,
                        color: _menuOpen
                            ? colorScheme.onSecondaryContainer
                            : colorScheme.onSurfaceVariant,
                      ),
                    ),
                  ),
                ],
              ),
            )
          : Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
              decoration: ShapeDecoration(
                color: colorScheme.surfaceContainerHighest.withValues(
                  alpha: 0.5,
                ),
                shape: RoundedSuperellipseBorder(
                  borderRadius: context.shapes.borderRadius(8),
                ),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    label,
                    style: TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w500,
                      color: colorScheme.onSurface,
                    ),
                  ),
                  if (orderActive)
                    Container(
                      width: 4,
                      height: 4,
                      margin: const EdgeInsets.only(left: 4),
                      decoration: BoxDecoration(
                        color: colorScheme.primary,
                        shape: BoxShape.circle,
                      ),
                    ),
                  const SizedBox(width: 2),
                  Icon(
                    Symbols.arrow_drop_down_rounded,
                    size: 18,
                    color: colorScheme.onSurfaceVariant,
                  ),
                ],
              ),
            ),
    );
  }

  static IconData _orderIcon(TopicSortOrder order) {
    switch (order) {
      case TopicSortOrder.defaultOrder:
        return Symbols.sort_rounded;
      case TopicSortOrder.activity:
        return Symbols.update_rounded;
      case TopicSortOrder.created:
        return Symbols.calendar_today_rounded;
      case TopicSortOrder.views:
        return Symbols.visibility_rounded;
      case TopicSortOrder.posts:
        return Symbols.chat_bubble_rounded;
      case TopicSortOrder.likes:
        return Symbols.favorite_rounded;
      case TopicSortOrder.posters:
        return Symbols.group_rounded;
    }
  }
}

/// 筛选下拉公共组件
class FilterDropdown extends ConsumerWidget {
  final TopicListFilter currentFilter;
  final bool isLoggedIn;
  final ValueChanged<TopicListFilter> onFilterChanged;
  final DropdownStyle style;

  const FilterDropdown({
    super.key,
    required this.currentFilter,
    required this.isLoggedIn,
    required this.onFilterChanged,
    this.style = DropdownStyle.normal,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final colorScheme = Theme.of(context).colorScheme;
    final label = filterLabel(currentFilter);

    return SwipeDismissiblePopupMenuButton<TopicListFilter>(
      onSelected: onFilterChanged,
      offset: const Offset(0, 36),
      shape: RoundedSuperellipseBorder(
        borderRadius: context.shapes.borderRadius(12),
      ),
      tooltip: S.current.topic_filterTooltip(label),
      itemBuilder: (context) {
        return filterOptions
            .where(
              (option) => isLoggedIn || option.$1 == TopicListFilter.latest,
            )
            .map(
              (option) => PopupMenuItem<TopicListFilter>(
                value: option.$1,
                child: Row(
                  children: [
                    if (option.$1 == currentFilter)
                      Icon(
                        Symbols.check_rounded,
                        size: 16,
                        color: context.emphasis.selected,
                      )
                    else
                      const SizedBox(width: 16),
                    const SizedBox(width: 8),
                    Text(option.$2),
                  ],
                ),
              ),
            )
            .toList();
      },
      child: style == DropdownStyle.compact
          ? _buildCompactChild(colorScheme, label)
          : _buildNormalChild(context, colorScheme, label),
    );
  }

  Widget _buildNormalChild(
    BuildContext context,
    ColorScheme colorScheme,
    String label,
  ) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      decoration: ShapeDecoration(
        color: colorScheme.surfaceContainerHighest.withValues(alpha: 0.5),
        shape: RoundedSuperellipseBorder(
          borderRadius: context.shapes.borderRadius(8),
        ),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            label,
            style: TextStyle(
              fontSize: 13,
              fontWeight: FontWeight.w500,
              color: colorScheme.onSurface,
            ),
          ),
          const SizedBox(width: 2),
          Icon(
            Symbols.arrow_drop_down_rounded,
            size: 18,
            color: colorScheme.onSurfaceVariant,
          ),
        ],
      ),
    );
  }

  Widget _buildCompactChild(ColorScheme colorScheme, String label) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 8),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(
            Symbols.filter_list_rounded,
            size: 18,
            color: colorScheme.onSurfaceVariant,
          ),
          const SizedBox(width: 2),
          Text(
            label,
            style: TextStyle(fontSize: 12, color: colorScheme.onSurfaceVariant),
          ),
        ],
      ),
    );
  }
}

/// 排序下拉组件
class OrderDropdown extends StatelessWidget {
  final TopicSortOrder currentOrder;
  final bool ascending;
  final ValueChanged<TopicSortOrder> onOrderChanged;
  final VoidCallback onToggleAscending;
  final DropdownStyle style;

  const OrderDropdown({
    super.key,
    required this.currentOrder,
    required this.ascending,
    required this.onOrderChanged,
    required this.onToggleAscending,
    this.style = DropdownStyle.normal,
  });

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final isActive = currentOrder != TopicSortOrder.defaultOrder;
    const options = supportedTopicSortOrders;

    return SwipeDismissiblePopupMenuButton<TopicSortOrder>(
      onSelected: (order) {
        if (order == currentOrder && order != TopicSortOrder.defaultOrder) {
          onToggleAscending();
        } else {
          onOrderChanged(order);
        }
      },
      offset: const Offset(0, 36),
      shape: RoundedSuperellipseBorder(
        borderRadius: context.shapes.borderRadius(12),
      ),
      tooltip: S.current.topic_sortTooltip(currentOrder.label),
      itemBuilder: (context) {
        return options.map((order) {
          final isSelected = order == currentOrder;
          return PopupMenuItem<TopicSortOrder>(
            value: order,
            child: Row(
              children: [
                if (isSelected)
                  Icon(
                    Symbols.check_rounded,
                    size: 16,
                    color: context.emphasis.selected,
                  )
                else
                  const SizedBox(width: 16),
                const SizedBox(width: 8),
                Expanded(child: Text(order.label)),
                if (isSelected && order != TopicSortOrder.defaultOrder)
                  Icon(
                    ascending
                        ? Symbols.arrow_upward_rounded
                        : Symbols.arrow_downward_rounded,
                    size: 14,
                    color: context.emphasis.selected,
                  ),
              ],
            ),
          );
        }).toList();
      },
      child: style == DropdownStyle.compact
          ? _buildCompactChild(context, colorScheme, isActive)
          : _buildNormalChild(context, colorScheme, isActive),
    );
  }

  Widget _buildNormalChild(
    BuildContext context,
    ColorScheme colorScheme,
    bool isActive,
  ) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      decoration: ShapeDecoration(
        color: isActive
            ? colorScheme.primaryContainer.withValues(alpha: 0.3)
            : colorScheme.surfaceContainerHighest.withValues(alpha: 0.5),
        shape: RoundedSuperellipseBorder(
          borderRadius: context.shapes.borderRadius(8),
        ),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            currentOrder.label,
            style: TextStyle(
              fontSize: 13,
              fontWeight: FontWeight.w500,
              color: isActive
                  ? context.emphasis.selected
                  : colorScheme.onSurface,
            ),
          ),
          const SizedBox(width: 2),
          if (isActive)
            Icon(
              ascending
                  ? Symbols.arrow_upward_rounded
                  : Symbols.arrow_downward_rounded,
              size: 14,
              color: context.emphasis.selected,
            )
          else
            Icon(
              Symbols.arrow_drop_down_rounded,
              size: 18,
              color: colorScheme.onSurfaceVariant,
            ),
        ],
      ),
    );
  }

  Widget _buildCompactChild(
    BuildContext context,
    ColorScheme colorScheme,
    bool isActive,
  ) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 8),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(
            Symbols.sort_rounded,
            size: 18,
            color: isActive
                ? context.emphasis.selected
                : colorScheme.onSurfaceVariant,
          ),
          if (isActive) ...[
            const SizedBox(width: 2),
            Text(
              currentOrder.label,
              style: TextStyle(fontSize: 12, color: context.emphasis.selected),
            ),
            Icon(
              ascending
                  ? Symbols.arrow_upward_rounded
                  : Symbols.arrow_downward_rounded,
              size: 12,
              color: context.emphasis.selected,
            ),
          ],
        ],
      ),
    );
  }
}
