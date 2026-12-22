import 'dart:async';

import 'package:common_ui/common_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:m3e_ui/m3e_ui.dart' show SegmentedCardItem;
import 'package:material_ui/material_ui.dart';

import '../../models/category.dart';
import '../../models/topic.dart';
import '../../providers/nodeseek_providers.dart';
import '../../providers/theme_provider.dart';
import '../../utils/responsive.dart';
import '../common/morphing_dialog_anchor.dart';
import 'pinned_topics_header.dart';
import 'topic_card.dart';
import 'topic_preview_dialog.dart';

/// 展示形态由列表选择，不由话题的站点置顶状态决定。
enum TopicItemStyle { standard, compact }

/// 话题在分组（如置顶分组）中的位置：[index] 从 0 起，[count] 含分组标题行。
typedef TopicGroupSlot = ({int index, int count});

/// 话题卡片渲染公共函数
///
/// 处理普通/紧凑/融合置顶分组卡片选择、长按一镜到底预览与 250ms 意图预加载、
/// 响应式宽度包装。
Widget buildTopicItem({
  required BuildContext context,
  required Topic topic,
  required bool isSelected,
  required VoidCallback onTap,
  VoidCallback? onMiddleClick,
  required bool enableLongPress,
  TopicItemStyle? style,
  TopicGroupSlot? group,
  Color? highlightColor,
  Widget? topWidget,
  Widget? middleWidget,
  Widget? bottomWidget,
  bool showAvatar = true,
  TopicCardDisplayConfig? displayConfig,
  Map<int, Category>? categoryMap,
  double? statsAvailableWidth,
  List<PreviewAction>? previewActions,
  WidgetBuilder? previewCustomActionPanelBuilder,
}) {
  final isMobile = Responsive.isMobile(context);
  final grouped = group != null;
  final effectiveStyle =
      style ?? (topic.pinned ? TopicItemStyle.compact : TopicItemStyle.standard);
  final compact = effectiveStyle != TopicItemStyle.standard || grouped;
  final lastInGroup = grouped && group.index == group.count - 1;

  final theme = Theme.of(context);
  final anchorColor =
      highlightColor ??
      PageBackgroundScope.contentColor(
        context,
        grouped
            ? theme.cardTheme.color ?? theme.colorScheme.surfaceContainerLow
            : compact
            ? theme.colorScheme.surfaceContainerLow.withValues(alpha: 0.5)
            : theme.cardTheme.color ?? theme.colorScheme.surfaceContainerLow,
      );

  VoidCallback? longPressFor(BuildContext cardContext) => enableLongPress
      ? () => TopicPreviewDialog.show(
          context,
          topic: topic,
          onOpen: onTap,
          actions: previewActions,
          customActionPanelBuilder: previewCustomActionPanelBuilder,
          sourceContext: cardContext,
          anchorColor: anchorColor,
        )
      : null;

  final previewIntent = enableLongPress
      ? () {
          final client = ProviderScope.containerOf(
            context,
            listen: false,
          ).read(nodeSeekClientProvider);
          unawaited(TopicPreviewDialog.preloadWithClient(client, topic.id));
        }
      : null;

  final Widget child = MorphingDialogAnchor(
    enabled: enableLongPress,
    bottomGap: grouped
        ? (lastInGroup
              ? PinnedTopicsGroup.trailingGap
              : SegmentedCardItem.gapOf(context, PinnedTopicsGroup.gap))
        : (compact ? 6 : 8),
    builder: (cardContext) {
      if (compact) {
        return CompactTopicCard(
          topic: topic,
          onTap: onTap,
          onMiddleClick: onMiddleClick,
          onLongPress: longPressFor(cardContext),
          onPreviewIntent: previewIntent,
          isSelected: isSelected,
          highlightColor: highlightColor,
          categoryMap: categoryMap,
          group: group,
        );
      }
      return TopicCard(
        topic: topic,
        onTap: onTap,
        onMiddleClick: onMiddleClick,
        onLongPress: longPressFor(cardContext),
        onPreviewIntent: previewIntent,
        isSelected: isSelected,
        highlightColor: highlightColor,
        topWidget: topWidget,
        middleWidget: middleWidget,
        bottomWidget: bottomWidget,
        showAvatar: showAvatar,
        displayConfig: displayConfig,
        categoryMap: categoryMap,
        statsAvailableWidth: statsAvailableWidth,
      );
    },
  );

  if (!isMobile) {
    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(
          maxWidth: Breakpoints.maxContentWidth,
        ),
        child: child,
      ),
    );
  }
  return child;
}
