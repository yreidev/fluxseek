import 'package:app_icons/app_icons.dart';
import 'package:common_ui/common_ui.dart';
import 'package:material_ui/material_ui.dart';

import '../../l10n/s.dart';
import '../../providers/topic_list/filter_provider.dart';
import '../../providers/topic_list/sort_provider.dart';
import '../common/topic_badges.dart';
import 'filter_dropdown.dart';

/// 筛选选项定义（仅 NodeSeek 可靠支持的模式）
List<(TopicListFilter, String)> get filterOptions => [
  for (final filter in supportedTopicListFilters)
    if (filter == TopicListFilter.latest)
      (TopicListFilter.latest, S.current.topic_filterLatest),
];

/// 获取筛选模式的显示名称
String filterLabel(TopicListFilter filter) {
  for (final option in filterOptions) {
    if (option.$1 == filter) return option.$2;
  }
  return S.current.topic_filterLatest;
}

/// 筛选下拉 + 排序下拉 + 标签 chips（用于分类话题页 / 标签话题页）
///
/// 纯 callback-based，不再内部读写任何 provider。
class SortAndTagsBar extends StatelessWidget {
  final TopicListFilter currentFilter;
  final bool isLoggedIn;
  final ValueChanged<TopicListFilter> onFilterChanged;
  final TopicSortOrder currentOrder;
  final bool ascending;
  final ValueChanged<TopicSortOrder> onOrderChanged;
  final VoidCallback onToggleAscending;
  final List<String> selectedTags;
  final ValueChanged<String> onTagRemoved;
  final VoidCallback? onAddTag;
  final Widget? trailing;

  const SortAndTagsBar({
    super.key,
    required this.currentFilter,
    required this.isLoggedIn,
    required this.onFilterChanged,
    required this.currentOrder,
    required this.ascending,
    required this.onOrderChanged,
    required this.onToggleAscending,
    required this.selectedTags,
    required this.onTagRemoved,
    this.onAddTag,
    this.trailing,
  });

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;

    return PageBackdrop(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
        child: Row(
          children: [
            FilterDropdown(
              currentFilter: currentFilter,
              isLoggedIn: isLoggedIn,
              onFilterChanged: onFilterChanged,
            ),
            const SizedBox(width: 6),
            OrderDropdown(
              currentOrder: currentOrder,
              ascending: ascending,
              onOrderChanged: onOrderChanged,
              onToggleAscending: onToggleAscending,
            ),
            const SizedBox(width: 8),
            Expanded(
              child: SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: Row(
                  children: [
                    ...selectedTags.map(
                      (tag) => Padding(
                        padding: const EdgeInsets.only(right: 6),
                        child: RemovableTagBadge(
                          name: tag,
                          onDeleted: () => onTagRemoved(tag),
                          size: const BadgeSize(
                            padding: EdgeInsets.symmetric(
                              horizontal: 8,
                              vertical: 4,
                            ),
                            radius: 6,
                            iconSize: 12,
                            fontSize: 12,
                          ),
                        ),
                      ),
                    ),
                    if (onAddTag != null)
                      _AddTagButton(colorScheme: colorScheme, onTap: onAddTag!),
                  ],
                ),
              ),
            ),
            if (trailing != null) ...[const SizedBox(width: 8), trailing!],
          ],
        ),
      ),
    );
  }
}

class _AddTagButton extends StatelessWidget {
  final ColorScheme colorScheme;
  final VoidCallback onTap;

  const _AddTagButton({required this.colorScheme, required this.onTap});

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      customBorder: RoundedSuperellipseBorder(
        borderRadius: context.shapes.borderRadius(6),
      ),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
        decoration: ShapeDecoration(
          shape: RoundedSuperellipseBorder(
            borderRadius: context.shapes.borderRadius(6),
            side: BorderSide(
              color: colorScheme.outlineVariant.withValues(alpha: 0.5),
            ),
          ),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              Symbols.add_rounded,
              size: 14,
              color: colorScheme.onSurfaceVariant,
            ),
            const SizedBox(width: 2),
            Icon(
              Symbols.label_rounded,
              size: 14,
              color: colorScheme.onSurfaceVariant,
            ),
          ],
        ),
      ),
    );
  }
}
