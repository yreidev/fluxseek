import 'package:app_icons/app_icons.dart';
import 'package:material_ui/material_ui.dart';

import '../../../l10n/s.dart';
import '../../../models/topic.dart';
import '../../../utils/responsive.dart';
import 'inline_quick_reply_sheet.dart';
import 'topic_bottom_bar.dart';
import 'topic_bottom_menu_layer.dart';
import 'topic_jump_history.dart';
import 'topic_return_button.dart';
import 'topic_timeline.dart';
import 'topic_toc_panel.dart';

/// 话题详情页浮层（1:1 对齐 FluxDO 底栏与悬浮按钮布局，纯绘制层 AnimatedSlide 零逐帧 Layout）。
///
/// 包含：
/// - 移动全宽贴底 / 平板桌面超椭圆悬浮底栏（[TopicBottomBar]）
/// - 隐藏态底边极细进度线（[TopicProgressHairline] + [AnimatedSlide]）
/// - 右下悬浮按钮列（目录 FAB + 回顶小号 FAB）与左下跳回胶囊
/// - 内联快捷回复展开面板（[InlineQuickReplySheet]）
class TopicDetailOverlay extends StatelessWidget {
  static const double sideTimelineBreakpoint = 1024.0;
  static const double smallFabSize = 40.0;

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
  final bool bookmarked;
  final VoidCallback? onBookmark;
  final TopicBottomMenuSession? menuSession;
  final GlobalKey? menuSourceKey;
  final bool? progressGesturesEnabled;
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
    this.bookmarked = false,
    this.onBookmark,
    this.menuSession,
    this.menuSourceKey,
    this.progressGesturesEnabled,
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

  /// 悬浮于栏上方的元素与栏同宽对齐（贴底形态即屏幕两侧 16dp 留白）
  static Widget alignWithBar(BuildContext context, Widget child) {
    final floating = TopicBottomBarMetrics.isFloating(context);
    final inset = floating ? TopicBottomBarMetrics.floatingMargin : 16.0;
    return Padding(
      padding: EdgeInsets.symmetric(horizontal: inset),
      child: Center(
        child: ConstrainedBox(
          constraints: BoxConstraints(
            maxWidth: floating ? Breakpoints.maxContentWidth : double.infinity,
          ),
          child: child,
        ),
      ),
    );
  }

  TopicReplyEntryState get _replyEntryState {
    if (!isLoggedIn) return TopicReplyEntryState.login;
    if (detail.closed) return TopicReplyEntryState.closed;
    return TopicReplyEntryState.reply;
  }

  Widget _wrapFloatingBar(BuildContext context, Widget bar) {
    return Padding(
      padding: EdgeInsets.only(
        left: TopicBottomBarMetrics.floatingMargin,
        right: TopicBottomBarMetrics.floatingMargin,
        bottom:
            MediaQuery.paddingOf(context).bottom +
            TopicBottomBarMetrics.floatingMargin,
      ),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(
            maxWidth: Breakpoints.maxContentWidth,
          ),
          child: bar,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final screenWidth = MediaQuery.sizeOf(context).width;
    final bottomPadding = MediaQuery.paddingOf(context).bottom;
    final floating = TopicBottomBarMetrics.isFloating(context);
    final panelActive =
        (menuSession?.active ?? false) || (quickReplySession?.isOpen ?? false);
    final effectiveShowBar = !autoHideEnabled || showBottomBar || panelActive;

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
    final floatingBaseVisible = occupiedHeight + TopicBottomBarMetrics.gap;
    final floatingBaseHidden = TopicBottomBarMetrics.collapsedBase(context);
    final slideDownPx = (floatingBaseVisible - floatingBaseHidden).clamp(
      0.0,
      double.infinity,
    );

    final hasToc =
        tocController != null &&
        tocController!.hasToc &&
        onTocEntryTap != null;

    final filterControls = TopicFilterControls(
      hasSummary: detail.hasSummary,
      isSummaryMode: isSummaryMode,
      isAuthorOnlyMode: isAuthorOnlyMode,
      isTopLevelMode: isTopLevelMode,
      isLoading: isLoading,
      onShowTopReplies: onShowTopReplies,
      onShowAuthorOnly: onShowAuthorOnly,
      onShowTopLevelReplies: onShowTopLevelReplies,
      onCancelFilter: onCancelFilter,
    );

    final barWidget = TopicBottomBar(
      currentFloor: currentStreamIndex,
      totalFloors: totalCount,
      lastReadFloor: detail.lastReadPostNumber,
      topicCreatedAt: detail.createdAt,
      loadedPosts: detail.postStream.posts,
      onScrubCommitFloor: onJumpToFloor,
      onProgressTap: onProgressTap,
      onQuickReplyTap: onQuickReplyTap ?? onReply,
      replyEntryState: _replyEntryState,
      draftTextListenable: quickReplySession?.draftNotifier,
      replyEntryKey: replyEntryKey,
      replyEntryHiddenListenable: quickReplySession?.openNotifier,
      bookmarked: bookmarked,
      onBookmark: onBookmark,
      filter: filterControls,
      menuSourceKey: menuSourceKey,
      onOpenBottomMenu: menuSession?.open,
      menuPresentedListenable: menuSession?.presentedNotifier,
      progressGesturesEnabled: progressGesturesEnabled,
    );

    final panelListenables = <Listenable>[
      ?menuSession?.activeNotifier,
      ?quickReplySession?.openNotifier,
    ];

    Widget wrapPanelFade(Widget child) {
      if (panelListenables.isEmpty) return child;
      return ListenableBuilder(
        listenable: Listenable.merge(panelListenables),
        child: child,
        builder: (context, inner) {
          final active =
              (menuSession?.active ?? false) ||
              (quickReplySession?.isOpen ?? false);
          return IgnorePointer(
            ignoring: active,
            child: AnimatedOpacity(
              duration: TopicBottomBarMetrics.motionDuration,
              curve: TopicBottomBarMetrics.motionCurve,
              opacity: active ? 0 : 1,
              child: inner,
            ),
          );
        },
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

        // 左下跳回胶囊（纯合成位移 Transform.translate，零逐帧 Layout）
        if (!shouldShowSideTimeline &&
            jumpHistory != null &&
            onReturnFromJump != null)
          Positioned(
            key: const ValueKey('floating_return_button'),
            left: 0,
            right: 0,
            bottom: floatingBaseVisible,
            child: wrapPanelFade(
              TweenAnimationBuilder<double>(
                tween: Tween<double>(
                  end: effectiveShowBar ? 0.0 : slideDownPx,
                ),
                duration: TopicBottomBarMetrics.motionDuration,
                curve: TopicBottomBarMetrics.motionCurve,
                builder: (context, dy, child) =>
                    Transform.translate(offset: Offset(0, dy), child: child),
                child: alignWithBar(
                  context,
                  Align(
                    alignment: Alignment.bottomLeft,
                    child: Padding(
                      padding: const EdgeInsets.only(
                        right: smallFabSize + TopicBottomBarMetrics.gap,
                      ),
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
              ),
            ),
          ),

        // 右下悬浮按钮列（目录 + 回顶，1:1 对齐 FluxDO，纯位移零 AnimatedPositioned）
        Positioned(
          key: const ValueKey('floating_buttons'),
          left: 0,
          right: 0,
          bottom: floatingBaseVisible - TopicBottomBarMetrics.gap,
          child: wrapPanelFade(
            TweenAnimationBuilder<double>(
              tween: Tween<double>(
                end: effectiveShowBar ? 0.0 : slideDownPx,
              ),
              duration: TopicBottomBarMetrics.motionDuration,
              curve: TopicBottomBarMetrics.motionCurve,
              builder: (context, dy, child) =>
                  Transform.translate(offset: Offset(0, dy), child: child),
              child: alignWithBar(
                context,
                Align(
                  alignment: Alignment.bottomRight,
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.end,
                    children: [
                      if (hasToc)
                        _FloatingButtonSlot(
                          visible: currentStreamIndex == 1,
                          child: RepaintBoundary(
                            child: TopicTocFab(
                              controller: tocController!,
                              onEntryTap: onTocEntryTap!,
                              onOpenPureReading: onOpenPureReading,
                            ),
                          ),
                        ),
                      _FloatingButtonSlot(
                        visible: effectiveShowBar && showScrollToTop,
                        child: FloatingActionButton.small(
                          heroTag: null,
                          onPressed: onScrollToTop,
                          tooltip: context.l10n.topicDetail_scrollToTop,
                          child: const Icon(Symbols.vertical_align_top_rounded),
                        ),
                      ),
                    ],
                  ),
                ),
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

        // 底部操作栏（移动端全宽贴底 PageBackdrop / 平板桌面超椭圆悬浮胶囊，纯绘制层 AnimatedSlide）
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
                child: floating
                    ? _wrapFloatingBar(context, barWidget)
                    : barWidget,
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

/// 悬浮按钮列槽位：显隐时缩放淡入淡出并折叠高度，避免同列按钮跳位（1:1 对齐 FluxDO）。
class _FloatingButtonSlot extends StatelessWidget {
  const _FloatingButtonSlot({required this.visible, required this.child});

  final bool visible;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return TweenAnimationBuilder<double>(
      tween: Tween(end: visible ? 1 : 0),
      duration: TopicBottomBarMetrics.motionDuration,
      curve: TopicBottomBarMetrics.motionCurve,
      child: Padding(
        padding: const EdgeInsets.only(bottom: TopicBottomBarMetrics.gap),
        child: child,
      ),
      builder: (context, v, child) => IgnorePointer(
        ignoring: !visible,
        child: Align(
          widthFactor: 1,
          heightFactor: v,
          child: Opacity(
            opacity: v,
            child: Transform.scale(scale: 0.6 + 0.4 * v, child: child),
          ),
        ),
      ),
    );
  }
}
