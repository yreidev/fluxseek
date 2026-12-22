import 'package:material_ui/material_ui.dart';

import '../../../models/topic.dart';
import 'inline_quick_reply_sheet.dart';
import 'topic_bottom_bar.dart';
import 'topic_jump_history.dart';
import 'topic_return_button.dart';
import 'topic_timeline.dart';

/// 话题详情页浮层（适配 NodeSeek 1-based 楼层与分页模型）
///
/// 包含：
/// - 宽屏右侧常驻时间线（>= 1024px）
/// - 可收起的底部操作栏（移动端贴底 / 宽屏悬浮胶囊）
/// - 隐藏态底边细进度线
/// - 内联快捷回复展开面板
class TopicDetailOverlay extends StatelessWidget {
  static const double sideTimelineBreakpoint = 1024.0;

  final bool showBottomBar;
  final bool showScrollToTop;
  final bool autoHideEnabled;
  final ValueChanged<bool>? onAutoHideChanged;
  final bool isLoggedIn;
  final int currentStreamIndex;
  final int totalCount;
  final TopicDetail detail;
  final VoidCallback onScrollToTop;
  final VoidCallback onShare;
  final VoidCallback? onShareAsImage;
  final VoidCallback? onShareMultiPostImage;
  final VoidCallback? onExport;
  final VoidCallback onOpenInBrowser;
  final VoidCallback? onOpenPureReading;
  final VoidCallback onReply;
  final VoidCallback? onQuickReplyTap;
  final VoidCallback onProgressTap;
  final ValueChanged<int>? onJumpToFloor;
  final QuickReplySessionController? quickReplySession;
  final Future<Post?> Function(String content, Post? replyToPost)?
  onQuickReplySubmit;
  final ValueChanged<QuickReplyExpansionPayload>? onQuickReplyExpand;
  final int quickReplyMinLength;
  final GlobalKey? replyEntryKey;
  final bool isSummaryMode;
  final bool isAuthorOnlyMode;
  final bool isTopLevelMode;
  final bool isNestedMode;
  final bool isLoading;
  final VoidCallback? onShowTopReplies;
  final VoidCallback? onShowAuthorOnly;
  final VoidCallback? onShowTopLevelReplies;
  final VoidCallback? onCancelFilter;
  final VoidCallback? onShowNestedView;
  final TopicJumpHistory? jumpHistory;
  final VoidCallback? onReturnFromJump;
  final VoidCallback? onClearJumpHistory;

  const TopicDetailOverlay({
    super.key,
    required this.showBottomBar,
    this.showScrollToTop = true,
    this.autoHideEnabled = true,
    this.onAutoHideChanged,
    required this.isLoggedIn,
    required this.currentStreamIndex,
    required this.totalCount,
    required this.detail,
    required this.onScrollToTop,
    required this.onShare,
    this.onShareAsImage,
    this.onShareMultiPostImage,
    this.onExport,
    required this.onOpenInBrowser,
    this.onOpenPureReading,
    required this.onReply,
    this.onQuickReplyTap,
    required this.onProgressTap,
    this.onJumpToFloor,
    this.quickReplySession,
    this.onQuickReplySubmit,
    this.onQuickReplyExpand,
    this.quickReplyMinLength = 2,
    this.replyEntryKey,
    this.isSummaryMode = false,
    this.isAuthorOnlyMode = false,
    this.isTopLevelMode = false,
    this.isNestedMode = false,
    this.isLoading = false,
    this.onShowTopReplies,
    this.onShowAuthorOnly,
    this.onShowTopLevelReplies,
    this.onCancelFilter,
    this.onShowNestedView,
    this.jumpHistory,
    this.onReturnFromJump,
    this.onClearJumpHistory,
  });

  TopicReplyEntryState get _replyEntryState {
    if (!isLoggedIn) return TopicReplyEntryState.login;
    if (detail.closed) return TopicReplyEntryState.closed;
    return TopicReplyEntryState.reply;
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final screenWidth = MediaQuery.sizeOf(context).width;
    final bottomPadding = MediaQuery.paddingOf(context).bottom;
    final floating = TopicBottomBarMetrics.isFloating(context);
    final effectiveShowBar = !autoHideEnabled || showBottomBar;
    final progress = totalCount > 1
        ? TopicTimelineMath.floorToFraction(currentStreamIndex, totalCount)
        : 1.0;
    final lastReadProgress =
        detail.lastReadPostNumber != null &&
            detail.lastReadPostNumber! >= 1 &&
            detail.lastReadPostNumber! <= totalCount &&
            totalCount > 1
        ? TopicTimelineMath.floorToFraction(
            detail.lastReadPostNumber!,
            totalCount,
          )
        : null;
    final showSideTimeline =
        !isNestedMode && screenWidth >= sideTimelineBreakpoint && totalCount > 1;
    final hiddenOffset = -(TopicBottomBarMetrics.occupiedHeight(context) + 16);

    return Stack(
      children: [
        // 宽屏右侧常驻时间线（含 32dp 行内跳回胶囊）
        if (showSideTimeline)
          Positioned(
            right: 16,
            top: 0,
            bottom: TopicBottomBarMetrics.occupiedHeight(context) + 16,
            child: Center(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (jumpHistory != null && onReturnFromJump != null) ...[
                    TopicReturnButton(
                      history: jumpHistory!,
                      style: TopicReturnButtonStyle.rail,
                      onReturn: onReturnFromJump!,
                      onClear: onClearJumpHistory,
                    ),
                    const SizedBox(height: 10),
                  ],
                  TopicSideTimeline(
                    currentFloor: currentStreamIndex,
                    totalFloors: totalCount,
                    lastReadFloor: detail.lastReadPostNumber,
                    startDate: detail.createdAt,
                    endDate: detail.postStream.posts.lastOrNull?.createdAt,
                    loadedPosts: detail.postStream.posts,
                    onJumpToFloor: (floor) {
                      if (onJumpToFloor != null) {
                        onJumpToFloor!(floor);
                      } else {
                        onProgressTap();
                      }
                    },
                    onOpenFullTimeline: onProgressTap,
                  ),
                ],
              ),
            ),
          ),

        // 窄屏/无侧栏悬浮跳回胶囊（40dp，贴底栏上方）
        if (!showSideTimeline &&
            jumpHistory != null &&
            onReturnFromJump != null)
          AnimatedPositioned(
            key: const ValueKey('floating_return_button'),
            duration: TopicBottomBarMetrics.motionDuration,
            curve: TopicBottomBarMetrics.motionCurve,
            left: 0,
            right: 0,
            bottom: effectiveShowBar
                ? TopicBottomBarMetrics.occupiedHeight(context) + 10
                : TopicBottomBarMetrics.collapsedBase(context) + 14,
            child: Center(
              child: TopicReturnButton(
                history: jumpHistory!,
                style: TopicReturnButtonStyle.floating,
                onReturn: onReturnFromJump!,
                onClear: onClearJumpHistory,
              ),
            ),
          ),

        // 隐藏态贴底极细进度线
        if (!isNestedMode)
          AnimatedPositioned(
            key: const ValueKey('collapsed_progress_line'),
            duration: TopicBottomBarMetrics.motionDuration,
            curve: TopicBottomBarMetrics.motionCurve,
            left: 0,
            right: 0,
            bottom: effectiveShowBar
                ? -(TopicBottomBarMetrics.progressLineHeight + bottomPadding)
                : bottomPadding,
            child: IgnorePointer(
              child: TopicProgressHairline(
                progress: progress,
                lastReadProgress: lastReadProgress,
                activeColor: theme.colorScheme.primary,
                trackColor: theme.colorScheme.surfaceContainerHighest,
                markerColor: theme.colorScheme.tertiary,
              ),
            ),
          ),

        // 底部操作栏（手机贴底 / 宽屏悬浮胶囊）
        AnimatedPositioned(
          key: const ValueKey('bottom_bar'),
          duration: TopicBottomBarMetrics.motionDuration,
          curve: TopicBottomBarMetrics.motionCurve,
          left: 0,
          right: 0,
          bottom: effectiveShowBar ? 0 : hiddenOffset,
          child: Align(
            alignment: Alignment.bottomCenter,
            child: TopicBottomBar(
              currentFloor: currentStreamIndex,
              totalFloors: totalCount,
              lastReadFloor: detail.lastReadPostNumber,
              loadedPosts: detail.postStream.posts,
              showScrollToTop: showScrollToTop,
              autoHideEnabled: autoHideEnabled,
              onAutoHideChanged: onAutoHideChanged,
              onScrubCommitFloor: onJumpToFloor,
              onProgressTap: onProgressTap,
              onScrollToTop: onScrollToTop,
              onShare: onShare,
              onShareAsImage: onShareAsImage,
              onShareMultiPostImage: onShareMultiPostImage,
              onExport: onExport,
              onOpenInBrowser: onOpenInBrowser,
              onOpenPureReading: onOpenPureReading,
              onQuickReplyTap: onQuickReplyTap ?? onReply,
              replyEntryState: _replyEntryState,
              draftTextListenable: quickReplySession?.draftNotifier,
              replyEntryKey: replyEntryKey,
              hasSummary: detail.hasSummary,
              isSummaryMode: isSummaryMode,
              isAuthorOnlyMode: isAuthorOnlyMode,
              isTopLevelMode: isTopLevelMode,
              isNestedMode: isNestedMode,
              isLoading: isLoading,
              isPrivateMessage: detail.isPrivateMessage,
              onShowTopReplies: onShowTopReplies,
              onShowAuthorOnly: onShowAuthorOnly,
              onShowTopLevelReplies: onShowTopLevelReplies,
              onCancelFilter: onCancelFilter,
              onShowNestedView: onShowNestedView,
            ),
          ),
        ),

        // 内联快捷回复展开面板
        if (quickReplySession != null &&
            onQuickReplySubmit != null &&
            onQuickReplyExpand != null)
          Positioned.fill(
            child: InlineQuickReplySheet(
              session: quickReplySession!,
              minLength: quickReplyMinLength,
              onSubmit: onQuickReplySubmit!,
              onExpandToFullEditor: onQuickReplyExpand!,
              floating: floating,
            ),
          ),
      ],
    );
  }
}
