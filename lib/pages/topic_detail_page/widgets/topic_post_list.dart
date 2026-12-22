import 'dart:async';

import 'package:app_icons/app_icons.dart';
import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:flutter/gestures.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/rendering.dart' show SelectedContent;
import 'package:scroll_to_index/scroll_to_index.dart';
import '../../../l10n/s.dart';
import '../../../models/topic.dart';
import '../../../services/toast_service.dart';
import '../../../utils/code_selection_context.dart';
import '../../../utils/responsive.dart';
import '../../../utils/time_utils.dart';
import '../../../widgets/content/html_content/chunked/html_chunk.dart';
import '../../../widgets/post/post_item/post_item.dart';
import '../../../widgets/post/post_item/quote_selection_helper.dart';
import '../../../widgets/post/post_item/segmented_long_post.dart';
import '../../../widgets/post/post_item_skeleton.dart';
import 'topic_detail_header.dart';

/// 话题帖子列表
/// 负责构建 CustomScrollView 及其 Slivers
///
/// Before-center 和 after-center 帖子使用 SliverList.builder 实现虚拟化：
/// Flutter 会在 item 离开 viewport + cacheExtent 范围时自动 dispose 对应 widget，
/// 释放视频播放器、WebView 等资源。
/// 长帖子内部的 HTML 分块由 ChunkedHtmlContent 的 Column + SelectionArea 处理，
/// 保留跨块文本选择能力。
class TopicPostList extends StatefulWidget {
  final TopicDetail detail;
  final AutoScrollController scrollController;
  final GlobalKey centerKey;
  final GlobalKey headerKey;
  final int? selectedPostNumber;
  final int? highlightPostNumber;

  /// 可选的局部监听源（下沉到单帖段，避免高亮/J-K 选中触发整列表 rebuild）
  final ValueListenable<int?>? selectedPostNumberListenable;
  final ValueListenable<int?>? highlightPostNumberListenable;

  /// 首帧采用 0px scrollCacheExtent 仅渲染可视区（OP 优先），首帧上屏后再扩至 500px
  final bool deferCacheExtent;
  final bool isLoggedIn;
  final bool hasMoreBefore;
  final bool hasMoreAfter;
  final bool isLoadingPrevious;
  final bool isLoadingMore;
  final bool isLoadMoreFailed;
  final bool isLoadPreviousFailed;
  final VoidCallback? onRetryLoadMore;
  final VoidCallback? onRetryLoadPrevious;
  final int centerPostIndex;
  final int? dividerPostIndex;
  final void Function(int postNumber) onFirstVisiblePostChanged;
  final void Function(Set<int> visiblePostNumbers)? onVisiblePostsChanged;
  final void Function(Map<int, int>)? onScrollIndexMappingChanged;
  final void Function(Map<int, int>)? onScrollIndexToPostNumberChanged;
  final void Function(Map<int, ({int firstScrollIndex, int lastScrollIndex})>)?
  onPostSegmentRangesChanged;
  final void Function(int postNumber) onJumpToPost;
  final void Function(Post? replyToPost) onReply;
  final void Function(Post post) onEdit;
  final void Function(Post post)? onShareAsImage;
  final void Function(int postId) onRefreshPost;
  final void Function(int postId, bool accepted)? onSolutionChanged;
  final void Function(String selectedText, Post post)? onQuoteSelection;

  /// 图片引用回调（长按图片 → 引用）
  final void Function(String quote, Post post)? onQuoteImage;
  final bool Function(ScrollNotification) onScrollNotification;
  final ValueChanged<double>? onPointerScroll;

  /// Gap 回调（拉黑用户帖子加载）
  final void Function(int postId)? onFillGapBefore;
  final void Function(int postId)? onFillGapAfter;

  /// 展开隐藏帖子回调
  final void Function(int postId)? onExpandHiddenPost;

  /// 是否使用弹框展示回复（过滤模式下）
  final bool useReplyDialog;

  /// 查看帖子详情回调
  final void Function(Post post)? onShowPostDetail;

  /// 打开纯净阅读模式回调（透传给 TopicDetailHeader）
  final VoidCallback? onOpenPureReading;

  /// 宽屏停靠编辑器占用的底部高度（动态补齐列表末尾留白）
  final ValueListenable<double>? extraBottomPaddingListenable;

  /// 宽屏右侧阅读栏避让内边距（避免中等宽屏 900–1120dp 帖子列与阅读栏重叠）
  final EdgeInsetsGeometry? contentHorizontalPadding;

  const TopicPostList({
    super.key,
    required this.detail,
    required this.scrollController,
    required this.centerKey,
    required this.headerKey,
    this.selectedPostNumber,
    this.highlightPostNumber,
    this.selectedPostNumberListenable,
    this.highlightPostNumberListenable,
    this.deferCacheExtent = false,
    required this.isLoggedIn,
    required this.hasMoreBefore,
    required this.hasMoreAfter,
    required this.isLoadingPrevious,
    required this.isLoadingMore,
    this.isLoadMoreFailed = false,
    this.isLoadPreviousFailed = false,
    this.onRetryLoadMore,
    this.onRetryLoadPrevious,
    required this.centerPostIndex,
    required this.dividerPostIndex,
    required this.onFirstVisiblePostChanged,
    this.onVisiblePostsChanged,
    this.onScrollIndexMappingChanged,
    this.onScrollIndexToPostNumberChanged,
    this.onPostSegmentRangesChanged,
    required this.onJumpToPost,
    required this.onReply,
    required this.onEdit,
    this.onShareAsImage,
    required this.onRefreshPost,
    this.onSolutionChanged,
    this.onQuoteSelection,
    this.onQuoteImage,
    required this.onScrollNotification,
    this.onPointerScroll,
    this.onFillGapBefore,
    this.onFillGapAfter,
    this.onExpandHiddenPost,
    this.useReplyDialog = false,
    this.onShowPostDetail,
    this.onOpenPureReading,
    this.extraBottomPaddingListenable,
    this.contentHorizontalPadding,
  });

  @override
  State<TopicPostList> createState() => _TopicPostListState();
}

class _TopicPostListState extends State<TopicPostList> {
  /// 长帖分段解析 LRU 缓存（容量 300，防止 >100 帖长话题翻页抖动退化为主线程 DOM 重解析）
  static final Map<(int, int, int), LongPostRenderData> _renderDataCache = {};
  static const int _maxRenderDataCacheSize = 300;

  static LongPostRenderData _getOrBuildRenderData(Post post) {
    final key = (post.id, post.cooked.hashCode, post.cooked.length);
    final cached = _renderDataCache[key];
    if (cached != null) {
      _renderDataCache.remove(key);
      _renderDataCache[key] = cached;
      return cached;
    }
    final data = LongPostRenderData.fromHtml(post.cooked);
    while (_renderDataCache.length >= _maxRenderDataCacheSize) {
      _renderDataCache.remove(_renderDataCache.keys.first);
    }
    _renderDataCache[key] = data;
    return data;
  }

  int? _lastReportedPostNumber;
  Timer? _visibilityThrottleTimer;
  bool _cacheExtentExpanded = true;

  List<_PostRenderSegment> _renderSegments = const [];
  Map<int, int> _postIndexToScrollIndex = const {};
  Map<int, int> _scrollIndexToPostNumber = const {};

  /// postNumber → postIndex 反查表（避免 indexWhere 线性查找）
  Map<int, int> _postNumberToIndex = const {};

  /// 分段缓存快照键（避免无变化 rebuild 重复全量遍历）
  List<Post>? _cachedPostsRef;
  PostStreamGaps? _cachedGapsRef;
  int _cachedSegmentsFingerprint = 0;

  SelectedContent? _lastLongPostSelectedContent;
  Post? _activeLongSelectionPost;
  CodeSelectionContext? _lastLongCodeSelectionContext;

  @override
  void initState() {
    super.initState();
    _cacheExtentExpanded = !widget.deferCacheExtent || widget.centerPostIndex > 0;
    _ensureRenderSegments(force: true);
    // 首帧渲染后触发一次可见性检测，并按需展开 scrollCacheExtent
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _updateFirstVisiblePost();
      if (!_cacheExtentExpanded) {
        setState(() => _cacheExtentExpanded = true);
      }
    });
  }

  @override
  void didUpdateWidget(covariant TopicPostList oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.centerPostIndex > 0 && !_cacheExtentExpanded) {
      _cacheExtentExpanded = true;
    }
    _ensureRenderSegments();
  }

  @override
  void dispose() {
    _visibilityThrottleTimer?.cancel();
    _visibilityThrottleTimer = null;
    super.dispose();
  }

  int _computeSegmentsFingerprint(List<Post> posts, PostStreamGaps? gaps) {
    var hash = posts.length;
    for (int i = 0; i < posts.length; i++) {
      final p = posts[i];
      hash = Object.hash(hash, p.id, p.postNumber, p.cooked.length, p.cooked.hashCode);
    }
    if (gaps != null) {
      hash = Object.hash(hash, gaps.before.length, gaps.after.length);
      for (final entry in gaps.before.entries) {
        hash = Object.hash(hash, entry.key, entry.value.length);
      }
      for (final entry in gaps.after.entries) {
        hash = Object.hash(hash, entry.key, entry.value.length);
      }
    }
    return hash;
  }

  void _ensureRenderSegments({bool force = false}) {
    final posts = detail.postStream.posts;
    final gaps = detail.postStream.gaps;
    if (!force &&
        identical(posts, _cachedPostsRef) &&
        identical(gaps, _cachedGapsRef)) {
      return;
    }
    final fingerprint = _computeSegmentsFingerprint(posts, gaps);
    if (!force &&
        fingerprint == _cachedSegmentsFingerprint &&
        posts.length == (_cachedPostsRef?.length ?? -1)) {
      _cachedPostsRef = posts;
      _cachedGapsRef = gaps;
      return;
    }
    _cachedPostsRef = posts;
    _cachedGapsRef = gaps;
    _cachedSegmentsFingerprint = fingerprint;
    _buildRenderSegments(posts);
  }

  // 便捷 getter，简化 widget.xxx 访问
  TopicDetail get detail => widget.detail;
  AutoScrollController get scrollController => widget.scrollController;
  GlobalKey get centerKey => widget.centerKey;
  GlobalKey get headerKey => widget.headerKey;
  int? get selectedPostNumber => widget.selectedPostNumber;
  int? get highlightPostNumber => widget.highlightPostNumber;
  bool get isLoggedIn => widget.isLoggedIn;
  bool get hasMoreBefore => widget.hasMoreBefore;
  bool get hasMoreAfter => widget.hasMoreAfter;
  bool get isLoadingPrevious => widget.isLoadingPrevious;
  bool get isLoadingMore => widget.isLoadingMore;
  bool get isLoadMoreFailed => widget.isLoadMoreFailed;
  bool get isLoadPreviousFailed => widget.isLoadPreviousFailed;
  VoidCallback? get onRetryLoadMore => widget.onRetryLoadMore;
  VoidCallback? get onRetryLoadPrevious => widget.onRetryLoadPrevious;
  int get centerPostIndex => widget.centerPostIndex;
  int? get dividerPostIndex => widget.dividerPostIndex;
  void Function(int postNumber) get onJumpToPost => widget.onJumpToPost;
  void Function(Post? replyToPost) get onReply => widget.onReply;
  void Function(Post post) get onEdit => widget.onEdit;
  void Function(Post post)? get onShareAsImage => widget.onShareAsImage;
  void Function(int postId) get onRefreshPost => widget.onRefreshPost;
  void Function(int postId, bool accepted)? get onSolutionChanged =>
      widget.onSolutionChanged;
  void Function(String selectedText, Post post)? get onQuoteSelection =>
      widget.onQuoteSelection;
  void Function(String quote, Post post)? get onQuoteImage =>
      widget.onQuoteImage;
  bool Function(ScrollNotification) get onScrollNotification =>
      widget.onScrollNotification;
  void Function(Set<int> visiblePostNumbers)? get onVisiblePostsChanged =>
      widget.onVisiblePostsChanged;
  void Function(int postId)? get onFillGapBefore => widget.onFillGapBefore;
  void Function(int postId)? get onFillGapAfter => widget.onFillGapAfter;
  void Function(int postId)? get onExpandHiddenPost =>
      widget.onExpandHiddenPost;
  bool get useReplyDialog => widget.useReplyDialog;

  /// 检测当前可见帖子（Eyeline 机制）
  ///
  /// 参考 网页端实现（post-stream-viewport-tracker.js）的 eyeline 算法：
  /// Eyeline 是一条虚拟水平线，代表用户"正在看"的位置。
  /// - 大部分滚动过程中，eyeline 固定在视口顶部，当前帖子即顶部帖子
  /// - 接近底部的最后一个视口距离内，eyeline 逐渐从顶部移向底部
  /// - 滚到最底时，eyeline 在视口底部，确保能显示最后一个帖子
  /// 这使得进度指示器在整个滚动过程中平滑过渡，无需硬编码特殊情况。
  void _updateFirstVisiblePost() {
    final posts = detail.postStream.posts;
    if (posts.isEmpty) return;

    final tagMap = scrollController.tagMap;
    if (tagMap.isEmpty) return;

    if (!scrollController.hasClients) return;
    final position = scrollController.position;
    final viewportHeight = position.viewportDimension;

    // 视口可见区域的上下边界
    final topBoundary = kToolbarHeight + MediaQuery.paddingOf(context).top;
    final bottomBoundary = viewportHeight;

    // === 计算 eyeline 位置 ===
    double eyeline;
    if (hasMoreAfter) {
      // 还有更多帖子未加载，eyeline 固定在顶部（标准行为）
      eyeline = topBoundary;
    } else {
      // 所有帖子已加载，根据滚动进度动态计算 eyeline
      final remainingScroll = position.maxScrollExtent - position.pixels;
      final totalScrollRange =
          position.maxScrollExtent - position.minScrollExtent;
      // eyeline 在最后一个视口距离内从顶部过渡到底部
      final scrollableArea = viewportHeight.clamp(0.0, totalScrollRange);
      final progress = scrollableArea > 0
          ? (1 - (remainingScroll / scrollableArea).clamp(0.0, 1.0))
          : 1.0;
      eyeline = topBoundary + progress * (bottomBoundary - topBoundary);
    }

    // === 找到 eyeline 所在的帖子并收集可见帖子 ===
    int? eyelinePostIndex;
    final visiblePostNumbers = <int>{};
    double closestDistance = double.infinity;
    int? closestPostIndex;

    for (final entry in tagMap.entries) {
      final postNumber = _scrollIndexToPostNumber[entry.key];
      if (postNumber == null) continue;

      final ctx = entry.value.context;
      if (!ctx.mounted) continue;

      final renderBox = ctx.findRenderObject() as RenderBox?;
      if (renderBox == null || !renderBox.hasSize) continue;

      final topY = renderBox.localToGlobal(Offset.zero).dy;
      final bottomY = topY + renderBox.size.height;

      // 收集可见帖子（帖子与视口有交集）
      if (topY < viewportHeight && bottomY > topBoundary) {
        visiblePostNumbers.add(postNumber);
      }

      // 帖子包含 eyeline → 即为当前帖子
      if (topY <= eyeline && bottomY > eyeline) {
        eyelinePostIndex = _postNumberToIndex[postNumber];
      }

      // 记录距 eyeline 最近的帖子（兜底用）
      final distance = topY > eyeline
          ? topY - eyeline
          : (bottomY < eyeline ? eyeline - bottomY : 0.0);
      if (distance < closestDistance) {
        closestDistance = distance;
        closestPostIndex = _postNumberToIndex[postNumber];
      }
    }

    // 没有帖子包含 eyeline 时（如处于帖子间隙或底部留白），取最近的帖子
    eyelinePostIndex ??= closestPostIndex;

    // 通知可见帖子变化（用于 screenTrack）
    if (visiblePostNumbers.isNotEmpty) {
      onVisiblePostsChanged?.call(visiblePostNumbers);
    }

    if (eyelinePostIndex != null) {
      final reportPostNumber = posts[eyelinePostIndex].postNumber;

      // 防止重复报告相同的帖子
      if (reportPostNumber != _lastReportedPostNumber) {
        _lastReportedPostNumber = reportPostNumber;
        widget.onFirstVisiblePostChanged(reportPostNumber);
      }
    }
  }

  /// 处理滚动通知，同时更新可见帖子
  bool _handleScrollNotification(ScrollNotification notification) {
    // 先调用原有的滚动通知处理
    final result = onScrollNotification(notification);

    // 在滚动更新时检测可见帖子（复用 Timer 节流 50ms，减少每帧 localToGlobal 矩阵扫描）
    if (notification is ScrollUpdateNotification) {
      if (!(_visibilityThrottleTimer?.isActive ?? false)) {
        _visibilityThrottleTimer = Timer(const Duration(milliseconds: 50), () {
          if (mounted) {
            _updateFirstVisiblePost();
          }
        });
      }
    } else if (notification is ScrollEndNotification) {
      _visibilityThrottleTimer?.cancel();
      _visibilityThrottleTimer = null;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) {
          _updateFirstVisiblePost();
        }
      });
    }

    return result;
  }

  String _segmentKey(_PostRenderSegment segment) {
    switch (segment.type) {
      case _PostRenderSegmentType.shortPost:
        return 'post-${segment.post.id}';
      case _PostRenderSegmentType.longHeader:
        return 'long-header-${segment.post.id}';
      case _PostRenderSegmentType.longChunk:
        return 'long-chunk-${segment.post.id}-${segment.chunkIndex}';
      case _PostRenderSegmentType.longFooter:
        return 'long-footer-${segment.post.id}';
      case _PostRenderSegmentType.gapBefore:
        return 'gap-before-${segment.post.id}';
      case _PostRenderSegmentType.gapAfter:
        return 'gap-after-${segment.post.id}';
    }
  }

  /// 在大屏上为内容添加宽度约束
  Widget _wrapContent(BuildContext context, Widget child) {
    if (Responsive.isMobile(context)) return child;
    final constrained = Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(
          maxWidth: Breakpoints.maxContentWidth,
        ),
        child: child,
      ),
    );
    final pad = widget.contentHorizontalPadding;
    if (pad == null) return constrained;
    return Padding(padding: pad, child: constrained);
  }

  void _buildRenderSegments(List<Post> posts) {
    final segments = <_PostRenderSegment>[];
    final postIndexToScrollIndex = <int, int>{};
    final scrollIndexToPostNumber = <int, int>{};
    final postNumberToIndex = <int, int>{};
    final postSegmentRanges =
        <int, ({int firstScrollIndex, int lastScrollIndex})>{};
    final gaps = detail.postStream.gaps;

    for (int postIndex = 0; postIndex < posts.length; postIndex++) {
      final post = posts[postIndex];
      final firstScrollIndex = segments.length;

      // 检查此帖子前面是否有 gap
      if (gaps != null && gaps.before.containsKey(post.id)) {
        final gapIds = gaps.before[post.id]!;
        if (gapIds.isNotEmpty) {
          scrollIndexToPostNumber[segments.length] = post.postNumber;
          segments.add(
            _PostRenderSegment.gapBefore(
              scrollIndex: segments.length,
              postIndex: postIndex,
              post: post,
              gapCount: gapIds.length,
            ),
          );
        }
      }

      final renderData = _getOrBuildRenderData(post);
      final useLongSegments = renderData.chunks.isNotEmpty;

      postIndexToScrollIndex[postIndex] = segments.length;
      postNumberToIndex[post.postNumber] = postIndex;

      if (!useLongSegments) {
        scrollIndexToPostNumber[segments.length] = post.postNumber;
        segments.add(
          _PostRenderSegment.shortPost(
            scrollIndex: segments.length,
            postIndex: postIndex,
            post: post,
          ),
        );
      } else {
        scrollIndexToPostNumber[segments.length] = post.postNumber;
        segments.add(
          _PostRenderSegment.header(
            scrollIndex: segments.length,
            postIndex: postIndex,
            post: post,
          ),
        );

        for (final chunk in renderData.chunks) {
          scrollIndexToPostNumber[segments.length] = post.postNumber;
          segments.add(
            _PostRenderSegment.chunk(
              scrollIndex: segments.length,
              postIndex: postIndex,
              post: post,
              chunkIndex: chunk.index,
              chunkData: chunk,
              renderData: renderData,
            ),
          );
        }

        scrollIndexToPostNumber[segments.length] = post.postNumber;
        segments.add(
          _PostRenderSegment.footer(
            scrollIndex: segments.length,
            postIndex: postIndex,
            post: post,
          ),
        );
      }

      // 检查此帖子后面是否有 gap
      if (gaps != null && gaps.after.containsKey(post.id)) {
        final gapIds = gaps.after[post.id]!;
        if (gapIds.isNotEmpty) {
          scrollIndexToPostNumber[segments.length] = post.postNumber;
          segments.add(
            _PostRenderSegment.gapAfter(
              scrollIndex: segments.length,
              postIndex: postIndex,
              post: post,
              gapCount: gapIds.length,
            ),
          );
        }
      }

      postSegmentRanges[post.postNumber] = (
        firstScrollIndex: firstScrollIndex,
        lastScrollIndex: segments.length - 1,
      );
    }

    _renderSegments = segments;
    _postIndexToScrollIndex = postIndexToScrollIndex;
    _scrollIndexToPostNumber = scrollIndexToPostNumber;
    _postNumberToIndex = postNumberToIndex;
    widget.onScrollIndexMappingChanged?.call(postIndexToScrollIndex);
    widget.onScrollIndexToPostNumberChanged?.call(scrollIndexToPostNumber);
    widget.onPostSegmentRangesChanged?.call(postSegmentRanges);
  }

  void _rememberLongSelectionPost(Post post) {
    _activeLongSelectionPost = post;
    CodeSelectionContextTracker.instance.clear();
  }

  @override
  Widget build(BuildContext context) {
    final posts = detail.postStream.posts;
    final hasFirstPost = posts.isNotEmpty && posts.first.postNumber == 1;
    final centerScrollIndex = _postIndexToScrollIndex[centerPostIndex] ?? 0;

    final loadMoreSkeletonCount = calculateSkeletonCount(
      MediaQuery.sizeOf(context).height * 0.4,
      minCount: 2,
    );

    return SelectionArea(
      onSelectionChanged: (content) {
        _lastLongPostSelectedContent = content;
        _lastLongCodeSelectionContext =
            CodeSelectionContextTracker.instance.current;
        if (content == null) {
          _activeLongSelectionPost = null;
          _lastLongCodeSelectionContext = null;
        }
      },
      contextMenuBuilder: (context, state) {
        final plainText = _lastLongPostSelectedContent?.plainText;
        final canQuote =
            onQuoteSelection != null &&
            _activeLongSelectionPost != null &&
            plainText != null &&
            plainText.isNotEmpty;
        if (!canQuote) {
          return AdaptiveTextSelectionToolbar.buttonItems(
            anchors: state.contextMenuAnchors,
            buttonItems: state.contextMenuButtonItems,
          );
        }
        final items = QuoteSelectionHelper.buildMenuItems(
          baseItems: state.contextMenuButtonItems,
          plainText: _lastLongPostSelectedContent?.plainText,
          post: _activeLongSelectionPost,
          hideToolbar: state.hideToolbar,
          topicId: detail.id,
          context: context,
          onQuoteSelection: onQuoteSelection,
          codeContext: _lastLongCodeSelectionContext,
        );
        return AdaptiveTextSelectionToolbar.buttonItems(
          anchors: state.contextMenuAnchors,
          buttonItems: items,
        );
      },
      child: NotificationListener<ScrollNotification>(
        onNotification: _handleScrollNotification,
        child: Listener(
          behavior: HitTestBehavior.translucent,
          onPointerSignal: (event) {
            if (event is PointerScrollEvent) {
              widget.onPointerScroll?.call(event.scrollDelta.dy);
            }
          },
          child: CustomScrollView(
            controller: scrollController,
            center: centerKey,
            scrollCacheExtent: ScrollCacheExtent.pixels(
              _cacheExtentExpanded ? 500 : 0,
            ),
            physics: const AlwaysScrollableScrollPhysics(
              parent: BouncingScrollPhysics(),
            ),
            slivers: [
              // 向上加载骨架屏 / 失败重试
              if (hasMoreBefore && isLoadPreviousFailed)
                SliverToBoxAdapter(
                  child: _LoadFailedRetry(onRetry: onRetryLoadPrevious),
                )
              else if (hasMoreBefore && isLoadingPrevious)
                LoadingSkeletonSliver(
                  itemCount: loadMoreSkeletonCount,
                  wrapContent: _wrapContent,
                ),

              // 话题 Header（centerPostIndex > 0 时放在 before-center 区域）
              if (hasFirstPost && centerPostIndex > 0)
                SliverToBoxAdapter(
                  child: _wrapContent(
                    context,
                    SelectionContainer.disabled(
                      child: TopicDetailHeader(
                        detail: detail,
                        headerKey: headerKey,
                        onJumpToPost: onJumpToPost,
                        onOpenPureReading: widget.onOpenPureReading,
                      ),
                    ),
                  ),
                ),

              // Before-center 帖子（SliverList.builder 实现虚拟化回收）
              // center 之前的 sliver 向上增长，index 0 离 center 最近，需要反转映射
              if (centerPostIndex > 0)
                SliverList.builder(
                  itemCount: centerScrollIndex,
                  itemBuilder: (context, index) {
                    final segmentIndex = centerScrollIndex - 1 - index;
                    return _buildSegmentItem(
                      context,
                      _renderSegments[segmentIndex],
                    );
                  },
                ),

              // 中心帖子 + after-center 帖子（合并为一个 SliverList.builder）
              // SliverList 不会回收最后一个 child，所以必须合并，确保 center 帖子
              // 是多 item 列表中的一项，滚出视口后能被正常回收。
              // centerPostIndex == 0 且有 header 时，用 SliverMainAxisGroup 将
              // header 和帖子列表组合为 center，保证 header 默认可见。
              if (centerPostIndex == 0 && hasFirstPost)
                SliverMainAxisGroup(
                  key: centerKey,
                  slivers: [
                    SliverToBoxAdapter(
                      child: _wrapContent(
                        context,
                        SelectionContainer.disabled(
                          child: TopicDetailHeader(
                            detail: detail,
                            headerKey: headerKey,
                            onJumpToPost: onJumpToPost,
                            onOpenPureReading: widget.onOpenPureReading,
                          ),
                        ),
                      ),
                    ),
                    SliverList.builder(
                      itemCount: _renderSegments.length,
                      itemBuilder: (context, index) =>
                          _buildSegmentItem(context, _renderSegments[index]),
                    ),
                  ],
                )
              else
                SliverList.builder(
                  key: centerKey,
                  itemCount: _renderSegments.length - centerScrollIndex,
                  itemBuilder: (context, index) {
                    final segmentIndex = centerScrollIndex + index;
                    return _buildSegmentItem(
                      context,
                      _renderSegments[segmentIndex],
                    );
                  },
                ),

              // 底部加载骨架屏 / 失败重试
              if (hasMoreAfter && isLoadMoreFailed)
                SliverToBoxAdapter(
                  child: _LoadFailedRetry(onRetry: onRetryLoadMore),
                )
              else if (hasMoreAfter && isLoadingMore)
                LoadingSkeletonSliver(
                  itemCount: loadMoreSkeletonCount,
                  wrapContent: _wrapContent,
                ),
              if (widget.extraBottomPaddingListenable != null)
                ValueListenableBuilder<double>(
                  valueListenable: widget.extraBottomPaddingListenable!,
                  builder: (context, extra, _) => SliverPadding(
                    padding: EdgeInsets.only(
                      bottom: 88 + MediaQuery.paddingOf(context).bottom + extra,
                    ),
                  ),
                )
              else
                SliverPadding(
                  padding: EdgeInsets.only(
                    bottom: 88 + MediaQuery.paddingOf(context).bottom,
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }

  /// 判断是否需要显示日期分割线
  bool _shouldShowDateSeparator(int postIndex) {
    final posts = detail.postStream.posts;
    if (postIndex <= 0) return false;

    final currentDate = posts[postIndex].createdAt;
    final previousDate = posts[postIndex - 1].createdAt;

    final currentDay = DateTime(
      currentDate.year,
      currentDate.month,
      currentDate.day,
    );
    final previousDay = DateTime(
      previousDate.year,
      previousDate.month,
      previousDate.day,
    );

    return currentDay != previousDay;
  }

  Widget _buildSegmentItem(BuildContext context, _PostRenderSegment segment) {
    final post = segment.post;
    final postIndex = segment.postIndex;
    final showDivider = dividerPostIndex == postIndex;
    final showTopSeparator = _shouldShowDateSeparator(postIndex);
    final dateSeparatorLabel = showTopSeparator
        ? TimeUtils.formatSmartDate(post.createdAt)
        : null;
    final posts_ = detail.postStream.posts;
    final nextPostIndex = postIndex + 1;
    final showBottomSeparator =
        nextPostIndex < posts_.length &&
        _shouldShowDateSeparator(nextPostIndex);
    final bottomDateSeparatorLabel = showBottomSeparator
        ? TimeUtils.formatSmartDate(posts_[nextPostIndex].createdAt)
        : null;
    final fallbackSelected = selectedPostNumber == post.postNumber;
    final fallbackHighlight = highlightPostNumber == post.postNumber;

    Widget buildSegmentContent(
      BuildContext context,
      bool isSelectedPost,
      bool highlight,
    ) {
      switch (segment.type) {
        case _PostRenderSegmentType.shortPost:
          return PostItem(
            post: post,
            topicId: detail.id,
            selected: isSelectedPost,
            highlight: highlight,
            isTopicOwner: detail.createdBy?.username == post.username,
            topicHasAcceptedAnswer: detail.hasAcceptedAnswer,
            acceptedAnswerPostNumber: detail.acceptedAnswerPostNumber,
            dateSeparatorLabel: dateSeparatorLabel,
            bottomDateSeparatorLabel: bottomDateSeparatorLabel,
            onLike: () => ToastService.showInfo(S.current.ai_likeInDev),
            onReply: isLoggedIn
                ? () => onReply(post.postNumber == 1 ? null : post)
                : null,
            onEdit: isLoggedIn && post.canEdit ? () => onEdit(post) : null,
            onShareAsImage: onShareAsImage != null
                ? () => onShareAsImage!(post)
                : null,
            onRefreshPost: onRefreshPost,
            onJumpToPost: onJumpToPost,
            onSolutionChanged: onSolutionChanged,
            onQuoteSelection: onQuoteSelection,
            onQuoteImage: onQuoteImage,
            onExpandHiddenPost: onExpandHiddenPost,
            useReplyDialog: useReplyDialog,
            onShowPostDetail: widget.onShowPostDetail != null
                ? () => widget.onShowPostDetail!(post)
                : null,
          );
        case _PostRenderSegmentType.longHeader:
          return LongPostHeaderSegment(
            post: post,
            topicId: detail.id,
            selected: isSelectedPost,
            highlight: highlight,
            isTopicOwner: detail.createdBy?.username == post.username,
            dateSeparatorLabel: dateSeparatorLabel,
            showDivider: showDivider,
            onJumpToPost: onJumpToPost,
          );
        case _PostRenderSegmentType.longChunk:
          return LongPostChunkSegment(
            post: post,
            topicId: detail.id,
            selected: isSelectedPost,
            highlight: highlight,
            chunk: segment.chunkData!,
            renderData: segment.renderData!,
            onQuoteImage: onQuoteImage,
          );
        case _PostRenderSegmentType.longFooter:
          return LongPostFooterSegment(
            post: post,
            topicId: detail.id,
            selected: isSelectedPost,
            highlight: highlight,
            topicHasAcceptedAnswer: detail.hasAcceptedAnswer,
            acceptedAnswerPostNumber: detail.acceptedAnswerPostNumber,
            bottomDateSeparatorLabel: bottomDateSeparatorLabel,
            onReply: isLoggedIn
                ? () => onReply(post.postNumber == 1 ? null : post)
                : null,
            onEdit: isLoggedIn && post.canEdit ? () => onEdit(post) : null,
            onShareAsImage: onShareAsImage != null
                ? () => onShareAsImage!(post)
                : null,
            onRefreshPost: onRefreshPost,
            onJumpToPost: onJumpToPost,
            onSolutionChanged: onSolutionChanged,
            useReplyDialog: useReplyDialog,
            onShowPostDetail: widget.onShowPostDetail != null
                ? () => widget.onShowPostDetail!(post)
                : null,
          );
        case _PostRenderSegmentType.gapBefore:
          return SelectionContainer.disabled(
            child: _GapIndicator(
              count: segment.gapCount,
              onTap: onFillGapBefore != null
                  ? () => onFillGapBefore!(post.id)
                  : null,
            ),
          );
        case _PostRenderSegmentType.gapAfter:
          return SelectionContainer.disabled(
            child: _GapIndicator(
              count: segment.gapCount,
              onTap: onFillGapAfter != null
                  ? () => onFillGapAfter!(post.id)
                  : null,
            ),
          );
      }
    }

    final bool needsDynamicSelectionOrHighlight =
        (widget.selectedPostNumberListenable != null ||
            widget.highlightPostNumberListenable != null) &&
        segment.type != _PostRenderSegmentType.gapBefore &&
        segment.type != _PostRenderSegmentType.gapAfter;

    final Widget child = needsDynamicSelectionOrHighlight
        ? _PostSelectionHighlightScope(
            postNumber: post.postNumber,
            selectedListenable: widget.selectedPostNumberListenable,
            highlightListenable: widget.highlightPostNumberListenable,
            fallbackSelected: fallbackSelected,
            fallbackHighlight: fallbackHighlight,
            builder: buildSegmentContent,
          )
        : buildSegmentContent(context, fallbackSelected, fallbackHighlight);

    final wrapped = _wrapContent(
      context,
      AutoScrollTag(
        key: ValueKey(_segmentKey(segment)),
        controller: scrollController,
        index: segment.scrollIndex,
        child: segment.type == _PostRenderSegmentType.shortPost
            ? child
            : Listener(
                behavior: HitTestBehavior.translucent,
                onPointerDown: (_) => _rememberLongSelectionPost(post),
                child: child,
              ),
      ),
    );

    return wrapped;
  }
}

enum _PostRenderSegmentType {
  shortPost,
  longHeader,
  longChunk,
  longFooter,
  gapBefore,
  gapAfter,
}

class _PostRenderSegment {
  final _PostRenderSegmentType type;
  final int scrollIndex;
  final int postIndex;
  final Post post;
  final int? chunkIndex;
  final HtmlChunk? chunkData;
  final LongPostRenderData? renderData;
  final int gapCount; // gap 段中隐藏帖子的数量

  const _PostRenderSegment._({
    required this.type,
    required this.scrollIndex,
    required this.postIndex,
    required this.post,
    this.chunkIndex,
    this.chunkData,
    this.renderData,
    this.gapCount = 0,
  });
  factory _PostRenderSegment.shortPost({
    required int scrollIndex,
    required int postIndex,
    required Post post,
  }) {
    return _PostRenderSegment._(
      type: _PostRenderSegmentType.shortPost,
      scrollIndex: scrollIndex,
      postIndex: postIndex,
      post: post,
    );
  }

  factory _PostRenderSegment.header({
    required int scrollIndex,
    required int postIndex,
    required Post post,
  }) {
    return _PostRenderSegment._(
      type: _PostRenderSegmentType.longHeader,
      scrollIndex: scrollIndex,
      postIndex: postIndex,
      post: post,
    );
  }

  factory _PostRenderSegment.chunk({
    required int scrollIndex,
    required int postIndex,
    required Post post,
    required int chunkIndex,
    required HtmlChunk chunkData,
    required LongPostRenderData renderData,
  }) {
    return _PostRenderSegment._(
      type: _PostRenderSegmentType.longChunk,
      scrollIndex: scrollIndex,
      postIndex: postIndex,
      post: post,
      chunkIndex: chunkIndex,
      chunkData: chunkData,
      renderData: renderData,
    );
  }

  factory _PostRenderSegment.footer({
    required int scrollIndex,
    required int postIndex,
    required Post post,
  }) {
    return _PostRenderSegment._(
      type: _PostRenderSegmentType.longFooter,
      scrollIndex: scrollIndex,
      postIndex: postIndex,
      post: post,
    );
  }

  factory _PostRenderSegment.gapBefore({
    required int scrollIndex,
    required int postIndex,
    required Post post,
    required int gapCount,
  }) {
    return _PostRenderSegment._(
      type: _PostRenderSegmentType.gapBefore,
      scrollIndex: scrollIndex,
      postIndex: postIndex,
      post: post,
      gapCount: gapCount,
    );
  }

  factory _PostRenderSegment.gapAfter({
    required int scrollIndex,
    required int postIndex,
    required Post post,
    required int gapCount,
  }) {
    return _PostRenderSegment._(
      type: _PostRenderSegmentType.gapAfter,
      scrollIndex: scrollIndex,
      postIndex: postIndex,
      post: post,
      gapCount: gapCount,
    );
  }
}

/// Gap 指示器 - 显示被隐藏的帖子数量，点击后加载
class _GapIndicator extends StatefulWidget {
  final int count;
  final VoidCallback? onTap;

  const _GapIndicator({required this.count, this.onTap});

  @override
  State<_GapIndicator> createState() => _GapIndicatorState();
}

class _GapIndicatorState extends State<_GapIndicator> {
  bool _loading = false;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return InkWell(
      onTap: _loading
          ? null
          : () {
              setState(() => _loading = true);
              widget.onTap?.call();
            },
      child: Container(
        padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 16),
        decoration: BoxDecoration(
          color: theme.colorScheme.surfaceContainerHighest.withValues(
            alpha: 0.3,
          ),
          border: Border(
            bottom: BorderSide(
              color: theme.colorScheme.outlineVariant.withValues(alpha: 0.5),
              width: 0.5,
            ),
          ),
        ),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            if (_loading)
              Padding(
                padding: const EdgeInsets.only(right: 8),
                child: SizedBox(
                  width: 14,
                  height: 14,
                  child: CircularProgressIndicator(
                    strokeWidth: 2,
                    color: theme.colorScheme.primary,
                  ),
                ),
              )
            else
              Padding(
                padding: const EdgeInsets.only(right: 6),
                child: Icon(
                  Symbols.unfold_more_rounded,
                  size: 16,
                  color: theme.colorScheme.primary,
                ),
              ),
            Text(
              _loading
                  ? S.current.topicDetail_loading
                  : S.current.topicDetail_showHiddenReplies(widget.count),
              style: theme.textTheme.labelMedium?.copyWith(
                color: theme.colorScheme.primary,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// 局部订阅单个帖子的高亮与键盘选中状态，仅在该帖自身状态翻转时重建
class _PostSelectionHighlightScope extends StatefulWidget {
  final int postNumber;
  final ValueListenable<int?>? selectedListenable;
  final ValueListenable<int?>? highlightListenable;
  final bool fallbackSelected;
  final bool fallbackHighlight;
  final Widget Function(BuildContext context, bool selected, bool highlight)
  builder;

  const _PostSelectionHighlightScope({
    required this.postNumber,
    required this.selectedListenable,
    required this.highlightListenable,
    required this.fallbackSelected,
    required this.fallbackHighlight,
    required this.builder,
  });

  @override
  State<_PostSelectionHighlightScope> createState() =>
      _PostSelectionHighlightScopeState();
}

class _PostSelectionHighlightScopeState
    extends State<_PostSelectionHighlightScope> {
  late bool _selected;
  late bool _highlight;

  bool _computeSelected() {
    final listenable = widget.selectedListenable;
    return listenable != null
        ? listenable.value == widget.postNumber
        : widget.fallbackSelected;
  }

  bool _computeHighlight() {
    final listenable = widget.highlightListenable;
    return listenable != null
        ? listenable.value == widget.postNumber
        : widget.fallbackHighlight;
  }

  @override
  void initState() {
    super.initState();
    _selected = _computeSelected();
    _highlight = _computeHighlight();
    widget.selectedListenable?.addListener(_onChanged);
    widget.highlightListenable?.addListener(_onChanged);
  }

  @override
  void didUpdateWidget(covariant _PostSelectionHighlightScope oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.selectedListenable != widget.selectedListenable) {
      oldWidget.selectedListenable?.removeListener(_onChanged);
      widget.selectedListenable?.addListener(_onChanged);
    }
    if (oldWidget.highlightListenable != widget.highlightListenable) {
      oldWidget.highlightListenable?.removeListener(_onChanged);
      widget.highlightListenable?.addListener(_onChanged);
    }
    _selected = _computeSelected();
    _highlight = _computeHighlight();
  }

  void _onChanged() {
    final nextSelected = _computeSelected();
    final nextHighlight = _computeHighlight();
    if (nextSelected != _selected || nextHighlight != _highlight) {
      setState(() {
        _selected = nextSelected;
        _highlight = nextHighlight;
      });
    }
  }

  @override
  void dispose() {
    widget.selectedListenable?.removeListener(_onChanged);
    widget.highlightListenable?.removeListener(_onChanged);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return widget.builder(context, _selected, _highlight);
  }
}

/// 加载失败时的重试提示
class _LoadFailedRetry extends StatelessWidget {
  final VoidCallback? onRetry;

  const _LoadFailedRetry({this.onRetry});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 24),
      child: Center(
        child: GestureDetector(
          onTap: onRetry,
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                Symbols.refresh_rounded,
                size: 16,
                color: theme.colorScheme.primary,
              ),
              const SizedBox(width: 6),
              Text(
                S.current.topicDetail_loadFailedTapRetry,
                style: TextStyle(
                  fontSize: 14,
                  color: theme.colorScheme.primary,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
