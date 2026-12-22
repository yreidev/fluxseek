import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../l10n/s.dart';
import '../../models/nested_topic.dart';
import '../../models/topic.dart';
import '../../providers/nested_topic_provider.dart';
import '../../providers/preferences_provider.dart';
import '../../providers/topic_session_provider.dart';
import '../../pages/user_profile_page.dart';
import '../../utils/responsive.dart';
import '../../utils/time_utils.dart';
import '../content/collapsed_html_content.dart';
import '../content/html_content/chunked/chunked_html_content.dart';
import '../post/post_item/widgets/post_footer_section/post_footer_section.dart';
import 'nested_collapsed_bar.dart';
import 'nested_post_gutter.dart';
import 'nested_thread_sheet.dart';

// 时间轴细线布局常量（timeline 形态：根 32px / 子 22px，1.25px 细线）
const double _timelineRootGutter = 32.0;
const double _timelineChildGutter = 22.0;
const double _timelineLineWidth = 1.25;
const double _timelineColumnGap = 8.0;
const double _timelineVerticalGap = 6.0;
const double _timelineLineAvatarGap = 4.0;
const double _avatarSize = NestedPostAvatar.size;
const double _columnGap = 8.0;
const double _verticalGap = 6.0;
const double _lineWidth = _timelineLineWidth;
const double _lineCenterX = _avatarSize / 2;
const double _lineAvatarGap = _timelineLineAvatarGap;

// 移动端简化竖线布局常量
const double _mobileGutterWidth = 12.0;
const double _mobileColumnGap = 6.0;
const double _mobileVerticalGap = 4.0;
const double _mobileInlineAvatarSize = _avatarSize;

/// 嵌套连接线布局指标抽象（timeline 细线 / lLine / straight 三态）
class _NestedLayoutMetrics {
  final double gutterWidth;
  final double lineCenterX;
  final double parentRailOffset;
  final double columnGap;
  final double verticalGap;
  final double lineWidth;
  final double lineAvatarGap;
  final double avatarSize;
  final bool drawConnectors;

  const _NestedLayoutMetrics({
    required this.gutterWidth,
    required this.lineCenterX,
    required this.parentRailOffset,
    required this.columnGap,
    required this.verticalGap,
    required this.lineWidth,
    required this.lineAvatarGap,
    required this.avatarSize,
    required this.drawConnectors,
  });

  double get childIndent => gutterWidth + columnGap;

  factory _NestedLayoutMetrics.resolve({
    required bool isRoot,
    required bool isMobile,
    required NestedLineStyle style,
  }) {
    final useStraight = switch (style) {
      NestedLineStyle.straight => true,
      NestedLineStyle.lLine => false,
      NestedLineStyle.auto => isMobile,
    };

    if (useStraight) {
      return const _NestedLayoutMetrics(
        gutterWidth: _mobileGutterWidth,
        lineCenterX: _mobileGutterWidth / 2,
        parentRailOffset: _mobileGutterWidth / 2 + _mobileColumnGap,
        columnGap: _mobileColumnGap,
        verticalGap: _mobileVerticalGap,
        lineWidth: _timelineLineWidth,
        lineAvatarGap: 0.0,
        avatarSize: _mobileInlineAvatarSize,
        drawConnectors: false,
      );
    }

    final gutter = isRoot ? _timelineRootGutter : _timelineChildGutter;
    return _NestedLayoutMetrics(
      gutterWidth: gutter,
      lineCenterX: gutter / 2,
      parentRailOffset: _timelineColumnGap + _timelineRootGutter / 2,
      columnGap: _timelineColumnGap,
      verticalGap: _timelineVerticalGap,
      lineWidth: _timelineLineWidth,
      lineAvatarGap: _timelineLineAvatarGap,
      avatarSize: isRoot ? 26.0 : 20.0,
      drawConnectors: true,
    );
  }
}

/// 嵌套帖子卡片
///
/// 布局：无 IntrinsicHeight，用 Stack 叠加竖线
/// ```
/// Stack
/// ├── 竖线（Positioned: top=avatar底 bottom=0，如果有子节点且展开）
/// ├── L 连接线（CustomPaint，如果 depth > 0）
/// ├── 兄弟延续线（Positioned，如果不是最后一个子节点）
/// └── Column（自然高度）
///     ├── Row: [avatar] [gap] [content / collapsed_bar]
///     └── children（缩进）
/// ```
class NestedPostCard extends ConsumerStatefulWidget {
  final NestedNode node;
  final int topicId;
  final TopicDetail detail;
  final NestedTopicParams params;
  final int depth;
  final int maxDepth;
  final bool isLastChild;
  final bool isLoggedIn;
  final void Function(Post? replyToPost) onReply;
  final void Function(Post post) onEdit;
  final void Function(int postId) onRefreshPost;
  final void Function(int postNumber) onJumpToPost;
  final void Function(int postId, bool accepted)? onSolutionChanged;

  /// 父节点竖线是否高亮
  final bool parentLineHighlighted;

  /// 展开/折叠状态存储（跨滚动回收保持状态）
  final Map<int, bool>? expansionState;

  /// 可选：自定义头像点击行为（供 `integrator` 接入浮层 `UserCard`）
  final NestedAvatarTapCallback? onAvatarTap;

  /// 可选：长按头像菜单中的 @提及 回调
  final ValueChanged<String>? onMentionUser;

  /// 连接线样式覆盖（默认启用 timeline 细线）
  final NestedLineStyle? lineStyleOverride;

  const NestedPostCard({
    super.key,
    required this.node,
    required this.topicId,
    required this.detail,
    required this.params,
    required this.depth,
    this.maxDepth = 10,
    this.isLastChild = false,
    required this.isLoggedIn,
    required this.onReply,
    required this.onEdit,
    required this.onRefreshPost,
    required this.onJumpToPost,
    this.onSolutionChanged,
    this.parentLineHighlighted = false,
    this.expansionState,
    this.onAvatarTap,
    this.onMentionUser,
    this.lineStyleOverride,
  });

  @override
  ConsumerState<NestedPostCard> createState() => _NestedPostCardState();
}

class _NestedPostCardState extends ConsumerState<NestedPostCard> {
  late bool _expanded;
  late bool _collapsed;
  late List<NestedNode> _children;
  bool _isLoadingMore = false;
  bool _hasMore = false;
  int _page = 0;
  bool _depthLineHovered = false;

  @override
  void initState() {
    super.initState();
    _children = List.from(widget.node.children);
    _hasMore = widget.node.hasMoreChildren;

    // 从状态存储恢复，否则有预加载子节点就展开
    final cached = widget.expansionState?[widget.node.post.postNumber];
    if (cached != null) {
      _expanded = cached;
      _collapsed = !cached && _hasReplies;
    } else {
      _expanded = _children.isNotEmpty;
      _collapsed = false;
    }

    _listenChildCreated();
  }

  void _listenChildCreated() {
    ref.listenManual(
      nestedTopicProvider(
        widget.params,
      ).select((s) => s.value?.lastChildCreated),
      (previous, next) {
        if (next == null || next == previous) return;
        if (next.parentPostNumber != widget.node.post.postNumber) return;

        // 去重
        if (_children.any((n) => n.post.id == next.post.id)) return;

        setState(() {
          _children.insert(0, NestedNode(post: next.post));
          _expanded = true;
          _collapsed = false;
          widget.expansionState?[widget.node.post.postNumber] = true;
        });
      },
    );
  }

  bool get _hasReplies =>
      widget.node.directReplyCount > 0 || _children.isNotEmpty;
  bool get _atMaxDepth => widget.depth >= widget.maxDepth;
  bool get _showDepthLine => _hasReplies && !_collapsed && !_atMaxDepth;

  int get _replyCount {
    final c = widget.node.totalDescendantCount > 0
        ? widget.node.totalDescendantCount
        : widget.node.directReplyCount;
    return c > 0 ? c : _children.length;
  }

  void _toggleExpanded() {
    setState(() {
      if (_expanded) {
        _expanded = false;
        _collapsed = true;
        _depthLineHovered = false;
      } else {
        _expanded = true;
        _collapsed = false;
        if (_children.isEmpty && widget.node.directReplyCount > 0) {
          _loadChildren();
        }
      }
      // 持久化到状态存储
      widget.expansionState?[widget.node.post.postNumber] = _expanded;
    });
  }

  Future<void> _loadChildren() async {
    if (_isLoadingMore) return;
    setState(() => _isLoadingMore = true);
    try {
      final notifier = ref.read(nestedTopicProvider(widget.params).notifier);
      final response = await notifier.loadChildren(
        widget.node.post.postNumber,
        page: _page,
        depth: widget.depth + 1,
      );
      if (!mounted) return;
      setState(() {
        _children.addAll(response.children);
        _hasMore = response.hasMore;
        _page = response.page + 1;
        _isLoadingMore = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() => _isLoadingMore = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final post = widget.node.post;
    final isRoot = widget.depth == 0;
    final isMobileDevice = Responsive.isMobile(context);
    final lineStyle = widget.lineStyleOverride ?? NestedLineStyle.lLine;
    final metrics = _NestedLayoutMetrics.resolve(
      isRoot: isRoot,
      isMobile: isMobileDevice,
      style: lineStyle,
    );
    final isMobile = !metrics.drawConnectors;
    final parentGutter = widget.depth <= 1
        ? _timelineRootGutter
        : _timelineChildGutter;
    final parentRailOffset = isMobile
        ? metrics.parentRailOffset
        : metrics.columnGap + parentGutter / 2;

    final gutterWidth = metrics.gutterWidth;
    final colGap = metrics.columnGap;
    final vGap = metrics.verticalGap;
    final childIndent = metrics.childIndent;

    // 线条颜色
    final defaultLineColor = theme.colorScheme.outlineVariant.withValues(
      alpha: 0.72,
    );
    final highlightColor = theme.colorScheme.primary;
    final depthLineColor = _depthLineHovered
        ? highlightColor
        : defaultLineColor;
    final connectorColor = widget.parentLineHighlighted
        ? highlightColor
        : defaultLineColor;

    // 已删除帖子
    final bool isDeletedPlaceholder = widget.node.isDeletedPlaceholder;

    // 帖子内容列
    final Widget contentColumn = isDeletedPlaceholder
        ? _buildDeletedLabel(theme)
        : _collapsed
        ? NestedCollapsedBar(
            username: post.username,
            replyCount: _replyCount,
            onTap: _toggleExpanded,
          )
        : _buildArticle(theme, post, isMobile: isMobile, isRoot: isRoot);

    // 主体行
    Widget mainRow;
    if (isMobile) {
      mainRow = Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (isDeletedPlaceholder)
            SizedBox(
              width: gutterWidth,
              child: Icon(
                Icons.delete_outline,
                size: 14,
                color: theme.colorScheme.onSurfaceVariant.withValues(
                  alpha: 0.4,
                ),
              ),
            )
          else
            SizedBox(width: gutterWidth),
          SizedBox(width: colGap),
          Expanded(child: contentColumn),
        ],
      );
    } else {
      mainRow = Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (isDeletedPlaceholder)
            SizedBox(
              width: gutterWidth,
              height: metrics.avatarSize,
              child: Icon(
                Icons.delete_outline,
                size: 18,
                color: theme.colorScheme.onSurfaceVariant.withValues(
                  alpha: 0.4,
                ),
              ),
            )
          else
            NestedStickyGutterBadge(
              gutterWidth: gutterWidth,
              postNumber: post.postNumber,
              showFloorBadge: isRoot,
              highlighted: _depthLineHovered,
              avatar: NestedPostAvatar(
                avatarTemplate: post.avatarTemplate,
                username: post.username,
                userId: post.userId,
                avatarSize: metrics.avatarSize,
                onTap: widget.onAvatarTap,
                onMention: widget.onMentionUser,
              ),
            ),
          SizedBox(width: colGap),
          Expanded(child: contentColumn),
        ],
      );

      if (_showDepthLine) {
        mainRow = Stack(
          children: [
            mainRow,
            Positioned(
              left: metrics.lineCenterX - 8,
              top: metrics.avatarSize + (isRoot ? 22 : 4),
              bottom: 0,
              child: IgnorePointer(
                child: SizedBox(
                  width: 16,
                  child: Stack(
                    alignment: Alignment.center,
                    children: [
                      Center(
                        child: Container(
                          width: metrics.lineWidth,
                          color: depthLineColor,
                        ),
                      ),
                      if (_expanded)
                        Positioned(
                          bottom: 0,
                          child: Container(
                            width: 16,
                            height: 16,
                            decoration: BoxDecoration(
                              shape: BoxShape.circle,
                              color: theme.colorScheme.surface,
                            ),
                            child: Icon(
                              Icons.remove_circle_outline,
                              size: 13,
                              color: depthLineColor,
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
              ),
            ),
          ],
        );
      }
    }

    // 子节点
    final bool showContinueThread = _atMaxDepth && _hasReplies;
    final bool showChildren =
        !_atMaxDepth &&
        _expanded &&
        !_collapsed &&
        (_children.isNotEmpty || _isLoadingMore || _hasMore);
    final bool showExpandBtn =
        !_atMaxDepth && !_expanded && !_collapsed && _hasReplies;

    Widget card = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        mainRow,
        if (showChildren)
          Padding(
            padding: EdgeInsets.only(left: childIndent),
            child: _buildChildren(theme, isMobile: isMobile),
          ),
        if (showExpandBtn)
          Padding(
            padding: EdgeInsets.only(left: childIndent),
            child: isMobile
                ? Padding(
                    padding: EdgeInsets.only(top: vGap),
                    child: _buildExpandButton(theme),
                  )
                : _wrapWithConnector(
                    theme,
                    _buildExpandButton(theme),
                    railCenterX: metrics.lineCenterX,
                    topPadding: vGap,
                  ),
          ),
        if (showContinueThread)
          Padding(
            padding: EdgeInsets.only(left: childIndent),
            child: isMobile
                ? Padding(
                    padding: EdgeInsets.only(top: vGap),
                    child: _buildContinueThread(theme),
                  )
                : _wrapWithConnector(
                    theme,
                    _buildContinueThread(theme),
                    railCenterX: metrics.lineCenterX,
                    topPadding: vGap,
                  ),
          ),
      ],
    );

    if (isMobile) {
      if (_showDepthLine) {
        card = Stack(
          children: [
            card,
            Positioned(
              left: metrics.lineCenterX - metrics.lineWidth / 2,
              top: 0,
              bottom: 0,
              child: IgnorePointer(
                child: SizedBox(
                  width: metrics.lineWidth,
                  child: ColoredBox(color: depthLineColor),
                ),
              ),
            ),
            Positioned(
              left: 0,
              top: 0,
              bottom: 0,
              child: MouseRegion(
                onEnter: (_) => setState(() => _depthLineHovered = true),
                onExit: (_) => setState(() => _depthLineHovered = false),
                cursor: SystemMouseCursors.click,
                child: GestureDetector(
                  onTap: _toggleExpanded,
                  behavior: HitTestBehavior.translucent,
                  child: SizedBox(width: gutterWidth + colGap),
                ),
              ),
            ),
          ],
        );
      }
    } else {
      final bool needsStack = _showDepthLine || !isRoot;
      if (needsStack) {
        card = Stack(
          clipBehavior: Clip.none,
          children: [
            card,
            if (_showDepthLine)
              Positioned(
                left: 0,
                top: metrics.avatarSize + (isRoot ? 22 : 4),
                bottom: 0,
                child: MouseRegion(
                  onEnter: (_) => setState(() => _depthLineHovered = true),
                  onExit: (_) => setState(() => _depthLineHovered = false),
                  cursor: SystemMouseCursors.click,
                  child: GestureDetector(
                    onTap: _toggleExpanded,
                    behavior: HitTestBehavior.translucent,
                    child: SizedBox(width: gutterWidth + colGap),
                  ),
                ),
              ),
            if (!isRoot)
              Positioned(
                left: -parentRailOffset - metrics.lineWidth / 2,
                top: -vGap,
                child: IgnorePointer(
                  child: CustomPaint(
                    size: Size(
                      parentRailOffset +
                          metrics.lineWidth / 2 -
                          metrics.lineAvatarGap,
                      vGap + metrics.avatarSize / 2,
                    ),
                    painter: _LConnectorPainter(
                      color: connectorColor,
                      strokeWidth: metrics.lineWidth,
                    ),
                  ),
                ),
              ),
            if (!isRoot && !widget.isLastChild)
              Positioned(
                left: -parentRailOffset - metrics.lineWidth / 2,
                top: -vGap,
                bottom: 0,
                width: metrics.lineWidth,
                child: IgnorePointer(child: ColoredBox(color: connectorColor)),
              ),
          ],
        );
      }
    }

    // 非根帖子添加顶部间距
    if (!isRoot) {
      card = Padding(
        padding: EdgeInsets.only(top: vGap),
        child: card,
      );
    }

    // 根帖子底部分隔
    if (isRoot) {
      card = Container(
        padding: const EdgeInsets.fromLTRB(16, 16, 16, 16),
        decoration: BoxDecoration(
          border: Border(
            bottom: BorderSide(
              color: theme.colorScheme.outlineVariant.withValues(alpha: 0.5),
              width: 0.5,
            ),
          ),
        ),
        child: card,
      );
    }

    return card;
  }

  /// 帖子文章区
  Widget _buildArticle(
    ThemeData theme,
    Post post, {
    bool isMobile = false,
    bool isRoot = false,
  }) {
    final isOp = widget.detail.createdBy?.username == post.username;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        // Header
        _buildHeader(theme, post, isOp, isMobile: isMobile, isRoot: isRoot),
        const SizedBox(height: 4),
        // Content
        ChunkedHtmlContent(
          html: post.cooked,
          textStyle: theme.textTheme.bodyMedium?.copyWith(
            height: 1.5,
            fontSize:
                (theme.textTheme.bodyMedium?.fontSize ?? 14) *
                ref.watch(preferencesProvider).contentFontScale,
          ),
          post: post,
          topicId: widget.topicId,
        ),
        // 用户签名
        if (ref.watch(preferencesProvider).showSignatures &&
            post.signatureCooked != null &&
            post.signatureCooked!.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: Container(
              padding: const EdgeInsets.only(top: 6),
              decoration: BoxDecoration(
                border: Border(
                  top: BorderSide(
                    color: theme.colorScheme.outlineVariant.withValues(
                      alpha: 0.3,
                    ),
                    width: 0.5,
                  ),
                ),
              ),
              child: CollapsedHtmlContent(
                html: post.signatureCooked!,
                textStyle: theme.textTheme.bodySmall?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant.withValues(
                    alpha: 0.6,
                  ),
                  fontSize: 11,
                  height: 1.4,
                ),
                maxLines: 2,
              ),
            ),
          ),
        // 完整操作栏（复用 PostFooterSection，隐藏回复展开按钮）
        PostFooterSection(
          post: post,
          topicId: widget.topicId,
          topicHasAcceptedAnswer: widget.detail.hasAcceptedAnswer,
          acceptedAnswerPostNumber: widget.detail.acceptedAnswerPostNumber,
          padding: const EdgeInsets.only(top: 4),
          onReply: widget.isLoggedIn ? () => widget.onReply(post) : null,
          onEdit: widget.isLoggedIn && post.canEdit
              ? () => widget.onEdit(post)
              : null,
          onShareAsImage: null,
          onRefreshPost: widget.onRefreshPost,
          onJumpToPost: widget.onJumpToPost,
          onSolutionChanged: widget.onSolutionChanged,
          hideRepliesButton: true,
        ),
      ],
    );
  }

  /// 已删除帖子标签（图标已在头像位置，这里只显示文字）
  Widget _buildDeletedLabel(ThemeData theme) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Text(
        context.l10n.common_deleted,
        style: theme.textTheme.labelSmall?.copyWith(
          color: theme.colorScheme.onSurfaceVariant.withValues(alpha: 0.5),
          fontStyle: FontStyle.italic,
        ),
      ),
    );
  }

  Widget _buildHeader(
    ThemeData theme,
    Post post,
    bool isOp, {
    bool isMobile = false,
    bool isRoot = false,
  }) {
    return Row(
      children: [
        // 移动端内联头像（复用 NestedPostAvatar 以支持 UserCard 钩子与长按菜单）
        if (isMobile) ...[
          NestedPostAvatar(
            avatarTemplate: post.avatarTemplate,
            username: post.username,
            userId: post.userId,
            avatarSize: _mobileInlineAvatarSize,
            onTap: widget.onAvatarTap,
            onMention: widget.onMentionUser,
          ),
          const SizedBox(width: 6),
        ],
        // 用户名（可点击）
        GestureDetector(
          onTap: () {
            if (widget.onAvatarTap != null) {
              widget.onAvatarTap!(context, post.username, post.userId);
            } else {
              Navigator.push(
                context,
                MaterialPageRoute(
                  builder: (_) => UserProfilePage(
                    username: post.username,
                    uid: post.userId,
                  ),
                ),
              );
            }
          },
          child: Text(
            post.username,
            style: theme.textTheme.labelMedium?.copyWith(
              fontWeight: FontWeight.bold,
            ),
          ),
        ),
        if (isMobile && isRoot && post.postNumber > 0) ...[
          const SizedBox(width: 4),
          NestedRootFloorBadge(postNumber: post.postNumber),
        ],
        if (isOp) ...[
          const SizedBox(width: 4),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 1),
            decoration: BoxDecoration(
              color: theme.colorScheme.primaryContainer,
              borderRadius: BorderRadius.circular(4),
            ),
            child: Text(
              'OP',
              style: TextStyle(
                fontSize: 10,
                fontWeight: FontWeight.bold,
                color: theme.colorScheme.primary,
              ),
            ),
          ),
        ],
        if (post.replyToPostNumber > 0 && post.replyToUser != null) ...[
          const SizedBox(width: 4),
          Icon(
            Icons.subdirectory_arrow_right,
            size: 12,
            color: theme.colorScheme.onSurfaceVariant.withValues(alpha: 0.6),
          ),
          const SizedBox(width: 2),
          Text(
            post.replyToUser!.username,
            style: theme.textTheme.labelSmall?.copyWith(
              color: theme.colorScheme.onSurfaceVariant.withValues(alpha: 0.7),
            ),
          ),
        ],
        const Spacer(),
        // 时间 + 未读蓝点（蓝点在时间右上角，和 PostItem 一致）
        Consumer(
          builder: (context, ref, _) {
            final sessionState = ref.watch(
              topicSessionProvider(widget.topicId),
            );
            final isNew = !post.read;
            final isReadInSession = sessionState.readPostNumbers.contains(
              post.postNumber,
            );
            final showDot = isNew && !isReadInSession;

            return Stack(
              clipBehavior: Clip.none,
              children: [
                Text(
                  TimeUtils.formatRelativeTime(post.createdAt),
                  style: theme.textTheme.labelSmall?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                    fontSize: 11,
                  ),
                ),
                Positioned(
                  right: -6,
                  top: -2,
                  child: AnimatedOpacity(
                    opacity: showDot ? 1.0 : 0.0,
                    duration: const Duration(milliseconds: 500),
                    curve: Curves.easeOut,
                    child: Container(
                      width: 6,
                      height: 6,
                      decoration: BoxDecoration(
                        color: theme.colorScheme.primary,
                        shape: BoxShape.circle,
                        border: Border.all(
                          color: theme.colorScheme.surface,
                          width: 1,
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            );
          },
        ),
      ],
    );
  }

  Widget _buildExpandButton(ThemeData theme) {
    return GestureDetector(
      onTap: _toggleExpanded,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(
            Icons.add_circle_outline,
            size: 14,
            color: theme.colorScheme.primary,
          ),
          const SizedBox(width: 4),
          Text(
            context.l10n.nested_repliesCount(_replyCount),
            style: theme.textTheme.labelSmall?.copyWith(
              color: theme.colorScheme.primary,
              fontWeight: FontWeight.w500,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildChildren(ThemeData theme, {bool isMobile = false}) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        for (int i = 0; i < _children.length; i++)
          NestedPostCard(
            node: _children[i],
            topicId: widget.topicId,
            detail: widget.detail,
            params: widget.params,
            depth: widget.depth + 1,
            maxDepth: widget.maxDepth,
            isLastChild: i == _children.length - 1 && !_hasMore,
            isLoggedIn: widget.isLoggedIn,
            onReply: widget.onReply,
            onEdit: widget.onEdit,
            onRefreshPost: widget.onRefreshPost,
            onJumpToPost: widget.onJumpToPost,
            onSolutionChanged: widget.onSolutionChanged,
            parentLineHighlighted: _depthLineHovered,
            expansionState: widget.expansionState,
            onAvatarTap: widget.onAvatarTap,
            onMentionUser: widget.onMentionUser,
            lineStyleOverride: widget.lineStyleOverride,
          ),
        if (_hasMore)
          isMobile
              ? _buildLoadMoreSimple(theme)
              : _buildLoadMoreWithConnector(theme),
      ],
    );
  }

  /// 为子树区域内的操作按钮添加 L 形连接线
  Widget _wrapWithConnector(
    ThemeData theme,
    Widget child, {
    double topPadding = _verticalGap,
    double railCenterX = _lineCenterX,
  }) {
    final lineColor = widget.parentLineHighlighted
        ? theme.colorScheme.primary
        : theme.colorScheme.outlineVariant.withValues(alpha: 0.72);
    const btnHalfHeight = 8.0;

    return Padding(
      padding: EdgeInsets.only(top: topPadding),
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          child,
          Positioned(
            left: -(_columnGap + railCenterX) - _lineWidth / 2,
            top: -topPadding,
            child: IgnorePointer(
              child: CustomPaint(
                size: Size(
                  railCenterX + _columnGap + _lineWidth / 2 - _lineAvatarGap,
                  topPadding + btnHalfHeight,
                ),
                painter: _LConnectorPainter(
                  color: lineColor,
                  strokeWidth: _lineWidth,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  /// 移动端简单的"加载更多回复"按钮（无连接线）
  Widget _buildLoadMoreSimple(ThemeData theme) {
    return Padding(
      padding: const EdgeInsets.only(top: _mobileVerticalGap, bottom: 8),
      child: _isLoadingMore
          ? const SizedBox(
              width: 16,
              height: 16,
              child: CircularProgressIndicator(strokeWidth: 2),
            )
          : GestureDetector(
              onTap: _loadChildren,
              child: Text(
                context.l10n.nested_loadMoreReplies,
                style: theme.textTheme.labelSmall?.copyWith(
                  color: theme.colorScheme.primary,
                ),
              ),
            ),
    );
  }

  /// 桌面端带 L 形连接线的"加载更多回复"按钮
  Widget _buildLoadMoreWithConnector(ThemeData theme) {
    Widget btn = Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: _isLoadingMore
          ? const SizedBox(
              width: 16,
              height: 16,
              child: CircularProgressIndicator(strokeWidth: 2),
            )
          : GestureDetector(
              onTap: _loadChildren,
              child: Text(
                context.l10n.nested_loadMoreReplies,
                style: theme.textTheme.labelSmall?.copyWith(
                  color: theme.colorScheme.primary,
                ),
              ),
            ),
    );

    return _wrapWithConnector(theme, btn);
  }

  Widget _buildContinueThread(ThemeData theme) {
    return GestureDetector(
      onTap: () => showNestedThreadSheet(
        context: context,
        node: widget.node,
        topicId: widget.topicId,
        detail: widget.detail,
        params: widget.params,
        maxDepth: widget.maxDepth,
        isLoggedIn: widget.isLoggedIn,
        onReply: widget.onReply,
        onEdit: widget.onEdit,
        onRefreshPost: widget.onRefreshPost,
        onJumpToPost: widget.onJumpToPost,
        onSolutionChanged: widget.onSolutionChanged,
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(
            Icons.subdirectory_arrow_right,
            size: 14,
            color: theme.colorScheme.primary,
          ),
          const SizedBox(width: 4),
          Text(
            context.l10n.nested_continueThread,
            style: theme.textTheme.labelSmall?.copyWith(
              color: theme.colorScheme.primary,
              fontWeight: FontWeight.w500,
            ),
          ),
        ],
      ),
    );
  }
}

/// L 形连接线（从父竖线向右弯到子头像）
class _LConnectorPainter extends CustomPainter {
  final Color color;
  final double strokeWidth;
  _LConnectorPainter({required this.color, this.strokeWidth = _lineWidth});

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = strokeWidth
      ..strokeCap = StrokeCap.round;

    const radius = 8.0;
    final x = strokeWidth / 2;
    final path = Path()
      ..moveTo(x, 0)
      ..lineTo(x, size.height - radius)
      ..arcToPoint(
        Offset(x + radius, size.height),
        radius: const Radius.circular(radius),
        clockwise: false,
      )
      ..lineTo(size.width, size.height);

    canvas.drawPath(path, paint);
  }

  @override
  bool shouldRepaint(_LConnectorPainter old) =>
      color != old.color || strokeWidth != old.strokeWidth;
}
