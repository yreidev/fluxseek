import 'package:material_ui/material_ui.dart';

import '../../../models/topic.dart';
import 'inline_quick_reply_sheet.dart';
import 'topic_bottom_bar.dart';
import 'topic_jump_history.dart';
import 'topic_return_button.dart';
import 'topic_timeline.dart';
import 'topic_toc_panel.dart';

/// 话题详情页浮层（适配 NodeSeek 1-based 楼层与分页模型）
///
/// 包含：
/// - 宽屏右侧常驻时间线（兼容未启用阅读栏的独立挂载场景）
/// - 柔光玻璃超椭圆悬浮底栏（带顶肩弯曲进度线与横向拖动定位）
/// - 隐藏态底边细进度线（纯绘制层 AnimatedSlide）
/// - 目录悬浮入口（首帖含多级标题时展示）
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
  final bool isLoading;
  final VoidCallback? onShowTopReplies;
  final VoidCallback? onShowAuthorOnly;
  final VoidCallback? onShowTopLevelReplies;
  final VoidCallback? onCancelFilter;
  final TopicJumpHistory? jumpHistory;
  final VoidCallback? onReturnFromJump;
  final VoidCallback? onClearJumpHistory;
  final TopicTocController? tocController;
  final ValueChanged<TopicTocEntry>? onTocEntryTap;
  final bool showSideTimeline;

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
    this.isLoading = false,
    this.onShowTopReplies,
    this.onShowAuthorOnly,
    this.onShowTopLevelReplies,
    this.onCancelFilter,
    this.jumpHistory,
    this.onReturnFromJump,
    this.onClearJumpHistory,
    this.tocController,
    this.onTocEntryTap,
    this.showSideTimeline = true,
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
    final shouldShowSideTimeline =
        showSideTimeline &&
        screenWidth >= sideTimelineBreakpoint &&
        totalCount > 1;
    final occupiedHeight = TopicBottomBarMetrics.occupiedHeight(context);
    final returnVisibleBottom = occupiedHeight + 10;
    final returnHiddenBottom =
        TopicBottomBarMetrics.collapsedBase(context) + 14;
    final returnSlideDownPx =
        (returnVisibleBottom - returnHiddenBottom).clamp(0.0, double.infinity);

    final hasToc =
        tocController != null &&
        tocController!.hasToc &&
        onTocEntryTap != null;

    void openTocSheet() {
      if (!hasToc) return;
      showTopicTocBottomSheet(
        context: context,
        controller: tocController!,
        onEntryTap: onTocEntryTap!,
        onOpenPureReading: onOpenPureReading,
      );
    }

    return Stack(
      children: [
        // 宽屏右侧常驻时间线（独立使用 overlay 时保留），独立 RepaintBoundary 隔离重绘
        if (shouldShowSideTimeline)
          Positioned(
            right: 16,
            top: 0,
            bottom: occupiedHeight + 16,
            child: Center(
              child: RepaintBoundary(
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
          ),

        // 窄屏/无侧栏悬浮跳回胶囊（纯合成位移 Transform.translate，零逐帧 Layout）
        if (!shouldShowSideTimeline &&
            jumpHistory != null &&
            onReturnFromJump != null)
          Positioned(
            key: const ValueKey('floating_return_button'),
            left: 0,
            right: 0,
            bottom: returnVisibleBottom,
            child: TweenAnimationBuilder<double>(
              tween: Tween<double>(
                begin: effectiveShowBar ? 0.0 : returnSlideDownPx,
                end: effectiveShowBar ? 0.0 : returnSlideDownPx,
              ),
              duration: TopicBottomBarMetrics.motionDuration,
              curve: TopicBottomBarMetrics.motionCurve,
              builder: (context, dy, child) =>
                  Transform.translate(offset: Offset(0, dy), child: child),
              child: Center(
                child: RepaintBoundary(
                  child: TopicReturnButton(
                    history: jumpHistory!,
                    style: TopicReturnButtonStyle.floating,
                    onReturn: onReturnFromJump!,
                    onClear: onClearJumpHistory,
                  ),
                ),
              ),
            ),
          ),

        // 窄屏首帖目录悬浮入口（仅在首帖阅读且含多级标题时展示，纯位移零 AnimatedPositioned）
        if (hasToc && currentStreamIndex == 1)
          Positioned(
            key: const ValueKey('floating_toc_button'),
            right: floating ? TopicBottomBarMetrics.floatingMargin : 14,
            bottom: returnVisibleBottom,
            child: TweenAnimationBuilder<double>(
              tween: Tween<double>(
                begin: effectiveShowBar ? 0.0 : returnSlideDownPx,
                end: effectiveShowBar ? 0.0 : returnSlideDownPx,
              ),
              duration: TopicBottomBarMetrics.motionDuration,
              curve: TopicBottomBarMetrics.motionCurve,
              builder: (context, dy, child) =>
                  Transform.translate(offset: Offset(0, dy), child: child),
              child: RepaintBoundary(
                child: TopicTocFab(
                  controller: tocController!,
                  onEntryTap: onTocEntryTap!,
                  onOpenPureReading: onOpenPureReading,
                ),
              ),
            ),
          ),

        // 隐藏态贴底极细进度线（纯绘制层 AnimatedSlide，零逐帧 Layout）
        Positioned(
          key: const ValueKey('collapsed_progress_line'),
          left: 0,
          right: 0,
          bottom: bottomPadding,
          child: AnimatedSlide(
            duration: TopicBottomBarMetrics.motionDuration,
            curve: TopicBottomBarMetrics.motionCurve,
            offset: effectiveShowBar
                ? Offset(
                    0,
                    (bottomPadding / TopicBottomBarMetrics.progressLineHeight) +
                        2.0,
                  )
                : Offset.zero,
            child: IgnorePointer(
              child: RepaintBoundary(
                child: TopicProgressHairline(
                  progress: progress,
                  lastReadProgress: lastReadProgress,
                  activeColor: theme.colorScheme.primary,
                  trackColor: theme.colorScheme.surfaceContainerHighest,
                  markerColor: theme.colorScheme.tertiary,
                ),
              ),
            ),
          ),
        ),

        // 底部玻璃悬浮操作栏（纯绘制层 AnimatedSlide + RepaintBoundary，零逐帧 Layout）
        Positioned(
          key: const ValueKey('bottom_bar'),
          left: 0,
          right: 0,
          bottom: 0,
          child: AnimatedSlide(
            duration: TopicBottomBarMetrics.motionDuration,
            curve: TopicBottomBarMetrics.motionCurve,
            offset: effectiveShowBar ? Offset.zero : const Offset(0, 1.35),
            child: IgnorePointer(
              ignoring: !effectiveShowBar,
              child: RepaintBoundary(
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
                    isLoading: isLoading,
                    isPrivateMessage: detail.isPrivateMessage,
                    onShowTopReplies: onShowTopReplies,
                    onShowAuthorOnly: onShowAuthorOnly,
                    onShowTopLevelReplies: onShowTopLevelReplies,
                    onCancelFilter: onCancelFilter,
                    hasToc: hasToc,
                    onOpenToc: hasToc ? openTocSheet : null,
                  ),
                ),
              ),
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
