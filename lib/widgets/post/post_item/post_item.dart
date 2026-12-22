import 'package:app_icons/app_icons.dart';
import 'package:common_ui/common_ui.dart';
import 'package:flutter/rendering.dart' show SelectedContent;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import '../../../l10n/s.dart';
import '../../../models/topic.dart';
import '../../../pages/topic_detail_page/topic_detail_page.dart';
import '../../../providers/preferences_provider.dart';
import '../../../utils/code_selection_context.dart';
import '../../content/collapsed_html_content.dart';
import '../../content/html_content/chunked/chunked_html_content.dart';
import 'post_typography_scope.dart';
import 'quote_selection_helper.dart';
import 'widgets/post_footer_section/post_footer_section.dart';
import 'widgets/post_header_section.dart';
import 'widgets/post_notice_widget.dart';
import 'widgets/post_segment_frame.dart';

class PostItem extends ConsumerStatefulWidget {
  final Post post;
  final int topicId;
  final VoidCallback? onReply;
  final VoidCallback? onLike;
  final VoidCallback? onEdit;
  final VoidCallback? onShareAsImage;
  final void Function(int postId)? onRefreshPost;
  final void Function(int postNumber)? onJumpToPost;
  final void Function(int postId, bool accepted)? onSolutionChanged;
  final bool selected;
  final bool highlight;
  final bool isTopicOwner;
  final bool topicHasAcceptedAnswer;
  final int? acceptedAnswerPostNumber;
  final String? dateSeparatorLabel;
  final String? bottomDateSeparatorLabel;
  final void Function(String selectedText, Post post)? onQuoteSelection;
  final void Function(String quote, Post post)? onQuoteImage;
  final void Function(int postId)? onExpandHiddenPost;
  final bool useReplyDialog;
  final VoidCallback? onShowPostDetail;
  final bool hideRepliesButton;
  final void Function(String username)? onMentionUser;

  const PostItem({
    super.key,
    required this.post,
    required this.topicId,
    this.onReply,
    this.onLike,
    this.onEdit,
    this.onShareAsImage,
    this.onRefreshPost,
    this.onJumpToPost,
    this.onSolutionChanged,
    this.selected = false,
    this.highlight = false,
    this.isTopicOwner = false,
    this.topicHasAcceptedAnswer = false,
    this.acceptedAnswerPostNumber,
    this.dateSeparatorLabel,
    this.bottomDateSeparatorLabel,
    this.onQuoteSelection,
    this.onQuoteImage,
    this.onExpandHiddenPost,
    this.useReplyDialog = false,
    this.onShowPostDetail,
    this.hideRepliesButton = false,
    this.onMentionUser,
  });

  @override
  ConsumerState<PostItem> createState() => _PostItemState();
}

class _PostItemState extends ConsumerState<PostItem> {
  SelectedContent? _lastSelectedContent;
  CodeSelectionContext? _lastCodeSelectionContext;
  late bool _acceptedAnswer;

  @override
  void initState() {
    super.initState();
    _acceptedAnswer = widget.post.acceptedAnswer;
  }

  @override
  void didUpdateWidget(PostItem oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.post != widget.post) {
      _acceptedAnswer = widget.post.acceptedAnswer;
    }
  }

  @override
  Widget build(BuildContext context) {
    final post = widget.post;
    final theme = Theme.of(context);
    final contentFontScale = ref.watch(
      preferencesProvider.select((p) => p.contentFontScale),
    );
    final typography = PostTypographyScope.of(
      context,
      fontScale: contentFontScale,
    );

    final isModeratorAction = post.postType == 2;
    return PostSegmentFrame(
      post: post,
      selected: widget.selected,
      highlight: widget.highlight,
      constraints: const BoxConstraints(minHeight: 80),
      showTopDateSeparator: widget.dateSeparatorLabel != null,
      topDateSeparatorLabel: widget.dateSeparatorLabel,
      showBottomDateSeparator: widget.bottomDateSeparatorLabel != null,
      bottomDateSeparatorLabel: widget.bottomDateSeparatorLabel,
      showBottomBorder: true,
      child: Padding(
        padding: EdgeInsets.symmetric(
          horizontal: typography.contentHorizontalPadding,
          vertical: 16,
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SelectionContainer.disabled(
              child: PostHeaderSection(
                post: post,
                topicId: widget.topicId,
                isTopicOwner: widget.isTopicOwner,
                showStamp: _acceptedAnswer,
                padding: EdgeInsets.zero,
                onJumpToPost: widget.onJumpToPost,
                onMentionUser: widget.onMentionUser,
              ),
            ),
            const SizedBox(height: 12),
            if (post.notice != null)
              Padding(
                padding: const EdgeInsets.only(bottom: 12),
                child: SelectionContainer.disabled(
                  child: PostNoticeWidget(
                    notice: post.notice!,
                    username: post.username,
                  ),
                ),
              ),
            Container(
              decoration: isModeratorAction
                  ? ShapeDecoration(
                      color: theme.colorScheme.tertiaryContainer.withValues(
                        alpha: 0.2,
                      ),
                      shape: RoundedSuperellipseBorder(
                        borderRadius: context.shapes.borderRadius(8),
                      ),
                    )
                  : null,
              padding: isModeratorAction
                  ? const EdgeInsets.all(12)
                  : EdgeInsets.zero,
              child: Listener(
                behavior: HitTestBehavior.translucent,
                onPointerDown: (_) =>
                    CodeSelectionContextTracker.instance.clear(),
                child: ChunkedHtmlContent(
                  html: post.cooked,
                  textStyle: typography.applyBodyStyle(
                    theme.textTheme.bodyMedium,
                  ),
                  linkCounts: post.linkCounts,
                  mentionedUsers: post.mentionedUsers,
                  post: post,
                  topicId: widget.topicId,
                  onQuoteImage: widget.onQuoteImage,
                  onInternalLinkTap: (topicId, topicSlug, postNumber) {
                    Navigator.of(context).push(
                      InteractionPageRoute(
                        builder: (_) => TopicDetailPage(
                          topicId: topicId,
                          initialTitle: topicSlug,
                          scrollToPostNumber: postNumber,
                        ),
                      ),
                    );
                  },
                  onSelectionChanged: widget.onQuoteSelection != null
                      ? (content) {
                          _lastSelectedContent = content;
                          _lastCodeSelectionContext = content == null
                              ? null
                              : CodeSelectionContextTracker.instance.current;
                        }
                      : null,
                  contextMenuBuilder: widget.onQuoteSelection != null
                      ? (context, state) {
                          final items = QuoteSelectionHelper.buildMenuItems(
                            baseItems: state.contextMenuButtonItems,
                            plainText: _lastSelectedContent?.plainText,
                            post: post,
                            hideToolbar: state.hideToolbar,
                            topicId: widget.topicId,
                            context: context,
                            onQuoteSelection: widget.onQuoteSelection,
                            codeContext: _lastCodeSelectionContext,
                          );
                          return AdaptiveTextSelectionToolbar.buttonItems(
                            anchors: state.contextMenuAnchors,
                            buttonItems: items,
                          );
                        }
                      : null,
                ),
              ),
            ),
            // 用户签名
            if (ref.watch(preferencesProvider).showSignatures &&
                post.signatureCooked != null &&
                post.signatureCooked!.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: SelectionContainer.disabled(
                  child: Container(
                    padding: const EdgeInsets.only(top: 8),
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
                      textStyle: typography.applySignatureStyle(
                        theme.textTheme.bodySmall,
                        color: theme.colorScheme.onSurfaceVariant.withValues(
                          alpha: 0.6,
                        ),
                      ),
                      maxLines: 2,
                    ),
                  ),
                ),
              ),
            // 举报隐藏帖子：显示展开按钮
            if (post.cookedHidden &&
                post.canSeeHiddenPost &&
                widget.onExpandHiddenPost != null)
              SelectionContainer.disabled(
                child: Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: InkWell(
                    onTap: () => widget.onExpandHiddenPost!(post.id),
                    customBorder: RoundedSuperellipseBorder(
                      borderRadius: context.shapes.borderRadius(6),
                    ),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        vertical: 4,
                        horizontal: 8,
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            Symbols.visibility_rounded,
                            size: 15,
                            color: context.emphasis.accent,
                          ),
                          const SizedBox(width: 4),
                          Text(
                            context.l10n.post_viewHiddenInfo,
                            style: theme.textTheme.labelSmall?.copyWith(
                              color: context.emphasis.accent,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            SelectionContainer.disabled(
              child: PostFooterSection(
                post: post,
                topicId: widget.topicId,
                topicHasAcceptedAnswer: widget.topicHasAcceptedAnswer,
                acceptedAnswerPostNumber: widget.acceptedAnswerPostNumber,
                padding: const EdgeInsets.only(top: 12),
                onReply: widget.onReply,
                onEdit: widget.onEdit,
                onShareAsImage: widget.onShareAsImage,
                onRefreshPost: widget.onRefreshPost,
                onJumpToPost: widget.onJumpToPost,
                onSolutionChanged: widget.onSolutionChanged,
                useReplyDialog: widget.useReplyDialog,
                onShowPostDetail: widget.onShowPostDetail,
                hideRepliesButton: widget.hideRepliesButton,
                onAcceptedAnswerChanged: (accepted) {
                  if (!mounted) return;
                  setState(() {
                    _acceptedAnswer = accepted;
                  });
                },
              ),
            ),
          ],
        ),
      ),
    );
  }
}
