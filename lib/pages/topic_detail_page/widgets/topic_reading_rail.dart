import 'dart:math' as math;

import 'package:app_icons/app_icons.dart';
import 'package:common_ui/common_ui.dart';
import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';

import '../../../l10n/s.dart';
import '../../../models/topic.dart';
import 'topic_bottom_bar.dart';
import 'topic_jump_history.dart';
import 'topic_return_button.dart';
import 'topic_timeline.dart';

/// 宽屏阅读侧栏：位于帖子列右侧留白的常驻垂直时间线与阅读工具，
/// 宽屏下取代底栏（含楼层进度、跳回胶囊、快捷回复入口、目录、筛选与常用操作）。
class TopicReadingRail extends StatefulWidget {
  const TopicReadingRail({
    super.key,
    required this.currentFloorListenable,
    required this.totalFloors,
    required this.loadedPosts,
    required this.onJumpToFloor,
    required this.replyEntryState,
    required this.onReplyEntryTap,
    required this.onOpenTimeline,
    required this.onShowFilter,
    required this.bookmarked,
    required this.onBookmark,
    required this.onShare,
    required this.onOpenInBrowser,
    this.lastReadFloor,
    this.startDate,
    this.endDate,
    this.draftTextListenable,
    this.jumpHistory,
    this.onReturnFromJump,
    this.onClearJumpHistory,
    this.hasToc = false,
    this.tocCount = 0,
    this.onOpenToc,
    this.onOpenPureReading,
    this.onScrollToTop,
    this.hasActiveFilter = false,
    this.activeFilterLabel,
    this.onCancelFilter,
    this.isPrivateMessage = false,
    this.railWidth = defaultWidth,
  });

  /// 默认宽屏侧栏宽度（不含与帖子列的间距）
  static const double defaultWidth = 220;

  /// 中等宽屏（900–1120dp）紧凑侧栏宽度
  static const double compactWidth = 192;

  /// 与帖子列之间的间距
  static const double gap = 20;

  final ValueListenable<int> currentFloorListenable;
  final int totalFloors;
  final List<Post> loadedPosts;
  final ValueChanged<int> onJumpToFloor;
  final TopicReplyEntryState replyEntryState;
  final VoidCallback onReplyEntryTap;
  final VoidCallback onOpenTimeline;
  final VoidCallback onShowFilter;
  final bool bookmarked;
  final VoidCallback onBookmark;
  final VoidCallback onShare;
  final VoidCallback onOpenInBrowser;
  final int? lastReadFloor;
  final DateTime? startDate;
  final DateTime? endDate;
  final ValueListenable<String>? draftTextListenable;
  final TopicJumpHistory? jumpHistory;
  final VoidCallback? onReturnFromJump;
  final VoidCallback? onClearJumpHistory;
  final bool hasToc;
  final int tocCount;
  final VoidCallback? onOpenToc;
  final VoidCallback? onOpenPureReading;
  final VoidCallback? onScrollToTop;
  final bool hasActiveFilter;
  final String? activeFilterLabel;
  final VoidCallback? onCancelFilter;
  final bool isPrivateMessage;
  final double railWidth;

  @override
  State<TopicReadingRail> createState() => _TopicReadingRailState();
}

class _TopicReadingRailState extends State<TopicReadingRail> {
  final ValueNotifier<int?> _previewFloor = ValueNotifier<int?>(null);
  final ValueNotifier<TopicTimelineSpeed?> _dragSpeed =
      ValueNotifier<TopicTimelineSpeed?>(null);

  @override
  void dispose() {
    _previewFloor.dispose();
    _dragSpeed.dispose();
    super.dispose();
  }

  int get _safeTotal => math.max(1, widget.totalFloors);

  void _commitFloor(int floor) {
    _previewFloor.value = null;
    _dragSpeed.value = null;
    if (floor != widget.currentFloorListenable.value) {
      widget.onJumpToFloor(floor);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final showsTrack = _safeTotal > 1;

    Widget? buildReturnEntry({double top = 0, double bottom = 0}) {
      if (widget.jumpHistory == null || widget.onReturnFromJump == null) {
        return null;
      }
      return ListenableBuilder(
        listenable: widget.jumpHistory!,
        builder: (context, _) {
          final hasTarget = widget.jumpHistory!.canGoBack;
          return AnimatedSize(
            duration: const Duration(milliseconds: 180),
            curve: Curves.easeOutCubic,
            alignment: Alignment.topLeft,
            child: Padding(
              padding: EdgeInsets.only(
                top: hasTarget ? top : 0,
                bottom: hasTarget ? bottom : 0,
              ),
              child: Align(
                alignment: Alignment.centerLeft,
                child: TopicReturnButton(
                  history: widget.jumpHistory!,
                  style: TopicReturnButtonStyle.rail,
                  onReturn: widget.onReturnFromJump!,
                  onClear: widget.onClearJumpHistory,
                ),
              ),
            ),
          );
        },
      );
    }

    final tools = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (!showsTrack && buildReturnEntry(bottom: 8) != null)
          buildReturnEntry(bottom: 8)!,
        _RailReplyCapsule(
          state: widget.replyEntryState,
          draftTextListenable: widget.draftTextListenable,
          onTap: widget.onReplyEntryTap,
        ),
        const SizedBox(height: 8),
        // 筛选按钮 / 激活状态
        Align(
          alignment: Alignment.centerLeft,
          child: widget.hasActiveFilter
              ? InputChip(
                  avatar: Icon(
                    Symbols.filter_list_rounded,
                    size: 16,
                    color: context.emphasis.selected,
                  ),
                  label: Text(
                    widget.activeFilterLabel ?? context.l10n.topicDetail_filter,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  onPressed: widget.onShowFilter,
                  onDeleted: widget.onCancelFilter,
                  visualDensity: VisualDensity.compact,
                  shape: RoundedSuperellipseBorder(
                    borderRadius: context.shapes.borderRadius(10),
                  ),
                )
              : _RailToolButton(
                  icon: Symbols.filter_list_rounded,
                  label: context.l10n.topicDetail_filter,
                  onTap: widget.onShowFilter,
                ),
        ),
        if (widget.hasToc && widget.onOpenToc != null) ...[
          const SizedBox(height: 2),
          Align(
            alignment: Alignment.centerLeft,
            child: _RailToolButton(
              icon: Symbols.toc_rounded,
              label: widget.tocCount > 0
                  ? '${context.l10n.topicReader_toc} (${widget.tocCount})'
                  : context.l10n.topicReader_toc,
              onTap: widget.onOpenToc!,
            ),
          ),
        ],
        if (widget.onOpenPureReading != null) ...[
          const SizedBox(height: 2),
          Align(
            alignment: Alignment.centerLeft,
            child: _RailToolButton(
              icon: Symbols.auto_stories_rounded,
              label: context.l10n.topicReader_pureMode,
              onTap: widget.onOpenPureReading!,
            ),
          ),
        ],
        const SizedBox(height: 8),
        Wrap(
          spacing: 2,
          runSpacing: 2,
          children: [
            if (widget.replyEntryState != TopicReplyEntryState.login)
              IconButton(
                onPressed: widget.onBookmark,
                tooltip: widget.bookmarked
                    ? context.l10n.topicDetail_editBookmark
                    : context.l10n.common_addBookmark,
                visualDensity: VisualDensity.compact,
                icon: Icon(
                  Symbols.bookmark_rounded,
                  size: 20,
                  fill: widget.bookmarked ? 1 : 0,
                  color: widget.bookmarked
                      ? context.emphasis.selected
                      : theme.colorScheme.onSurfaceVariant,
                ),
              ),
            IconButton(
              onPressed: widget.onOpenTimeline,
              tooltip: context.l10n.topicReader_timeline,
              visualDensity: VisualDensity.compact,
              icon: Icon(
                Symbols.timeline_rounded,
                size: 20,
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
            if (!widget.isPrivateMessage)
              IconButton(
                onPressed: widget.onShare,
                tooltip: context.l10n.topicDetail_shareLink,
                visualDensity: VisualDensity.compact,
                icon: Icon(
                  Symbols.link_rounded,
                  size: 20,
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
            IconButton(
              onPressed: widget.onOpenInBrowser,
              tooltip: context.l10n.topicDetail_openInBrowser,
              visualDensity: VisualDensity.compact,
              icon: Icon(
                Symbols.language_rounded,
                size: 20,
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
            if (widget.onScrollToTop != null)
              IconButton(
                onPressed: widget.onScrollToTop,
                tooltip: context.l10n.topicDetail_scrollToTop,
                visualDensity: VisualDensity.compact,
                icon: Icon(
                  Symbols.vertical_align_top_rounded,
                  size: 20,
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
          ],
        ),
      ],
    );

    if (!showsTrack) return tools;

    return LayoutBuilder(
      builder: (context, constraints) {
        final trackHeight = math
            .min(340.0, constraints.maxHeight * 0.48)
            .clamp(120.0, 340.0);
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            SizedBox(
              height: trackHeight,
              child: ListenableBuilder(
                listenable: Listenable.merge([
                  widget.currentFloorListenable,
                  _previewFloor,
                ]),
                builder: (context, _) {
                  final current = widget.currentFloorListenable.value.clamp(
                    1,
                    _safeTotal,
                  );
                  final active = (_previewFloor.value ?? current).clamp(
                    1,
                    _safeTotal,
                  );
                  return TopicTimelineTrack(
                    currentFloor: active,
                    totalFloors: _safeTotal,
                    lastReadFloor: widget.lastReadFloor,
                    startDate: widget.startDate,
                    endDate: widget.endDate,
                    loadedPosts: widget.loadedPosts,
                    mirrored: true,
                    onChanged: (floor) => _previewFloor.value = floor,
                    onSpeedChanged: (speed) => _dragSpeed.value = speed,
                    onChangeEnd: _commitFloor,
                    onChangeCancel: () {
                      _previewFloor.value = null;
                      _dragSpeed.value = null;
                    },
                    dragPreviewBuilder: (context, preview) =>
                        TopicFloorPreviewCard(preview: preview),
                  );
                },
              ),
            ),
            const SizedBox(height: 10),
            Flexible(
              child: SingleChildScrollView(
                primary: false,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    _RailPositionCard(
                      currentFloorListenable: widget.currentFloorListenable,
                      previewFloorListenable: _previewFloor,
                      speedListenable: _dragSpeed,
                      totalFloors: _safeTotal,
                      onTap: widget.onOpenTimeline,
                    ),
                    if (buildReturnEntry(top: 6) != null)
                      buildReturnEntry(top: 6)!,
                    const SizedBox(height: 14),
                    tools,
                  ],
                ),
              ),
            ),
          ],
        );
      },
    );
  }
}

class _RailPositionCard extends StatelessWidget {
  const _RailPositionCard({
    required this.currentFloorListenable,
    required this.previewFloorListenable,
    required this.speedListenable,
    required this.totalFloors,
    required this.onTap,
  });

  final ValueListenable<int> currentFloorListenable;
  final ValueListenable<int?> previewFloorListenable;
  final ValueListenable<TopicTimelineSpeed?> speedListenable;
  final int totalFloors;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    const tabular = [FontFeature.tabularFigures()];
    final shape = RoundedSuperellipseBorder(
      borderRadius: context.shapes.borderRadius(10),
    );
    return InkWell(
      onTap: onTap,
      customBorder: shape,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
        child: ListenableBuilder(
          listenable: Listenable.merge([
            currentFloorListenable,
            previewFloorListenable,
            speedListenable,
          ]),
          builder: (context, _) {
            final preview = previewFloorListenable.value;
            final floor = (preview ?? currentFloorListenable.value).clamp(
              1,
              totalFloors,
            );
            final page = TopicTimelineMath.pageForFloor(floor);
            final speed = speedListenable.value;
            return Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Flexible(
                      child: Text.rich(
                        TextSpan(
                          children: [
                            TextSpan(
                              text: '$floor',
                              style: theme.textTheme.titleMedium?.copyWith(
                                color: preview != null
                                    ? context.emphasis.selected
                                    : theme.colorScheme.onSurface,
                                fontWeight: FontWeight.w600,
                                fontFeatures: tabular,
                              ),
                            ),
                            TextSpan(
                              text: ' / $totalFloors',
                              style: theme.textTheme.bodySmall?.copyWith(
                                color: theme.colorScheme.onSurfaceVariant,
                                fontFeatures: tabular,
                              ),
                            ),
                          ],
                        ),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                    if (speed != null) ...[
                      const SizedBox(width: 8),
                      DecoratedBox(
                        decoration: ShapeDecoration(
                          color: context.emphasis.selected.withValues(
                            alpha: 0.12,
                          ),
                          shape: RoundedSuperellipseBorder(
                            borderRadius: context.shapes.borderRadius(9999),
                          ),
                        ),
                        child: Padding(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 7,
                            vertical: 2,
                          ),
                          child: Text(
                            speed.label,
                            style: theme.textTheme.labelSmall?.copyWith(
                              color: context.emphasis.selected,
                              fontWeight: FontWeight.w600,
                              fontFeatures: tabular,
                            ),
                          ),
                        ),
                      ),
                    ],
                  ],
                ),
                Text(
                  context.l10n.topicReader_pageLabel(page),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                    fontFeatures: tabular,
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

class _RailReplyCapsule extends StatelessWidget {
  const _RailReplyCapsule({
    required this.state,
    required this.onTap,
    this.draftTextListenable,
  });

  final TopicReplyEntryState state;
  final VoidCallback onTap;
  final ValueListenable<String>? draftTextListenable;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final shape = RoundedSuperellipseBorder(
      borderRadius: BorderRadius.all(context.shapes.radius(9999)),
    );
    final (icon, label) = switch (state) {
      TopicReplyEntryState.reply => (
        Symbols.edit_rounded,
        context.l10n.topicReader_quickReplyHint,
      ),
      TopicReplyEntryState.login => (
        Symbols.login_rounded,
        context.l10n.topicReader_quickReplyLogin,
      ),
      TopicReplyEntryState.closed => (
        Symbols.lock_rounded,
        context.l10n.topicReader_quickReplyClosed,
      ),
      TopicReplyEntryState.noPermission => (
        Symbols.block_rounded,
        context.l10n.topicReader_quickReplyNoPermission,
      ),
    };
    final interactive = state.interactive;
    final foreground = interactive
        ? theme.colorScheme.onSurfaceVariant
        : theme.colorScheme.onSurfaceVariant.withValues(alpha: 0.55);

    Widget buildLabel(String? draft) {
      final trimmed = draft?.trim() ?? '';
      if (trimmed.isEmpty || state != TopicReplyEntryState.reply) {
        return Text(
          label,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: theme.textTheme.bodyMedium?.copyWith(color: foreground),
        );
      }
      return Text.rich(
        TextSpan(
          children: [
            TextSpan(
              text: '${context.l10n.topicReader_quickReplyDraft}  ',
              style: TextStyle(
                color: context.emphasis.accent,
                fontWeight: FontWeight.w600,
              ),
            ),
            TextSpan(
              text: trimmed,
              style: TextStyle(color: theme.colorScheme.onSurface),
            ),
          ],
        ),
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: theme.textTheme.bodyMedium,
      );
    }

    return Material(
      color: theme.colorScheme.surfaceContainerHighest.withValues(alpha: 0.72),
      shape: shape,
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: interactive ? onTap : null,
        customBorder: shape,
        child: SizedBox(
          height: 40,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 14),
            child: Row(
              children: [
                Icon(icon, size: 18, color: foreground),
                const SizedBox(width: 8),
                Expanded(
                  child: draftTextListenable != null
                      ? ValueListenableBuilder<String>(
                          valueListenable: draftTextListenable!,
                          builder: (_, draft, _) => buildLabel(draft),
                        )
                      : buildLabel(null),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _RailToolButton extends StatelessWidget {
  const _RailToolButton({
    required this.icon,
    required this.label,
    required this.onTap,
  });

  final IconData icon;
  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return TextButton.icon(
      onPressed: onTap,
      style: TextButton.styleFrom(
        foregroundColor: theme.colorScheme.onSurfaceVariant,
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
        visualDensity: VisualDensity.compact,
        shape: RoundedSuperellipseBorder(
          borderRadius: context.shapes.borderRadius(10),
        ),
      ),
      icon: Icon(icon, size: 18),
      label: Text(
        label,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
      ),
    );
  }
}
