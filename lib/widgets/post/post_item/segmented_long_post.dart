import 'package:common_ui/common_ui.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../models/topic.dart';
import '../../../pages/topic_detail_page/topic_detail_page.dart';
import '../../../providers/preferences_provider.dart';
import '../../content/collapsed_html_content.dart';
import '../../content/html_content/chunked/chunked_html_content.dart';
import '../../content/html_content/chunked/html_chunk.dart';
import '../../content/html_content/image_utils.dart';
import 'post_typography_scope.dart';
import 'widgets/post_footer_section/post_footer_section.dart';
import 'widgets/post_header_section.dart';
import 'widgets/post_segment_frame.dart';

class LongPostRenderData {
  final List<HtmlChunk> chunks;
  final List<String> galleryImages;
  final Set<String> spoilerImageUrls;
  final Set<String> revealedImageUrls;

  LongPostRenderData({
    required this.chunks,
    required this.galleryImages,
    required this.spoilerImageUrls,
    Set<String>? revealedImageUrls,
  }) : revealedImageUrls = revealedImageUrls ?? <String>{};

  factory LongPostRenderData.fromHtml(String html) {
    final chunks = ChunkedHtmlContent.getChunks(html) ?? const <HtmlChunk>[];
    if (chunks.isEmpty) {
      return LongPostRenderData(
        chunks: chunks,
        galleryImages: const <String>[],
        spoilerImageUrls: <String>{},
      );
    }

    final galleryInfo = GalleryInfo.fromHtml(html);
    return LongPostRenderData(
      chunks: chunks,
      galleryImages: galleryInfo.images,
      spoilerImageUrls: galleryInfo.spoilerImageUrls,
    );
  }
}

class LongPostHeaderSegment extends StatelessWidget {
  final Post post;
  final int topicId;
  final bool selected;
  final bool highlight;
  final bool isTopicOwner;
  final String? dateSeparatorLabel;
  final bool showDivider;
  final void Function(int postNumber)? onJumpToPost;
  final void Function(String username)? onMentionUser;

  const LongPostHeaderSegment({
    super.key,
    required this.post,
    required this.topicId,
    required this.selected,
    required this.highlight,
    required this.isTopicOwner,
    required this.dateSeparatorLabel,
    required this.showDivider,
    required this.onJumpToPost,
    this.onMentionUser,
  });

  @override
  Widget build(BuildContext context) {
    return PostSegmentFrame(
      post: post,
      selected: selected,
      highlight: highlight,
      showTopDateSeparator: dateSeparatorLabel != null,
      topDateSeparatorLabel: dateSeparatorLabel,
      showDivider: showDivider,
      showBottomBorder: false,
      child: SelectionContainer.disabled(
        child: PostHeaderSection(
          post: post,
          topicId: topicId,
          isTopicOwner: isTopicOwner,
          showStamp: post.acceptedAnswer,
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 12),
          onJumpToPost: onJumpToPost,
          onMentionUser: onMentionUser,
        ),
      ),
    );
  }
}

class LongPostChunkSegment extends ConsumerWidget {
  final Post post;
  final int topicId;
  final bool selected;
  final bool highlight;
  final HtmlChunk chunk;
  final LongPostRenderData renderData;
  final void Function(String quote, Post post)? onQuoteImage;

  const LongPostChunkSegment({
    super.key,
    required this.post,
    required this.topicId,
    required this.selected,
    required this.highlight,
    required this.chunk,
    required this.renderData,
    required this.onQuoteImage,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final isModeratorAction = post.postType == 2;
    final typography = PostTypographyScope.of(
      context,
      fontScale: ref.watch(preferencesProvider).contentFontScale,
    );
    final contentTextStyle = typography.applyBodyStyle(
      theme.textTheme.bodyMedium,
    );

    return PostSegmentFrame(
      post: post,
      selected: selected,
      highlight: highlight,
      showBottomBorder: false,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16),
        child: Container(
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
          child: HtmlChunkWidget(
            chunk: chunk,
            textStyle: contentTextStyle,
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
            linkCounts: post.linkCounts,
            galleryImages: renderData.galleryImages,
            spoilerImageUrls: renderData.spoilerImageUrls,
            revealedImageUrls: renderData.revealedImageUrls,
            mentionedUsers: post.mentionedUsers,
            fullHtml: post.cooked,
            post: post,
            topicId: topicId,
            enableSelectionArea: false,
            onQuoteImage: onQuoteImage,
          ),
        ),
      ),
    );
  }
}

class LongPostFooterSegment extends ConsumerWidget {
  final Post post;
  final int topicId;
  final bool selected;
  final bool highlight;
  final bool topicHasAcceptedAnswer;
  final int? acceptedAnswerPostNumber;
  final String? bottomDateSeparatorLabel;
  final VoidCallback? onReply;
  final VoidCallback? onEdit;
  final VoidCallback? onShareAsImage;
  final void Function(int postId)? onRefreshPost;
  final void Function(int postNumber)? onJumpToPost;
  final void Function(int postId, bool accepted)? onSolutionChanged;
  final bool useReplyDialog;
  final VoidCallback? onShowPostDetail;

  const LongPostFooterSegment({
    super.key,
    required this.post,
    required this.topicId,
    required this.selected,
    required this.highlight,
    required this.topicHasAcceptedAnswer,
    required this.acceptedAnswerPostNumber,
    required this.bottomDateSeparatorLabel,
    required this.onReply,
    required this.onEdit,
    required this.onShareAsImage,
    required this.onRefreshPost,
    required this.onJumpToPost,
    required this.onSolutionChanged,
    this.useReplyDialog = false,
    this.onShowPostDetail,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final showSignatures = ref.watch(preferencesProvider).showSignatures;
    return PostSegmentFrame(
      post: post,
      selected: selected,
      highlight: highlight,
      showBottomDateSeparator: bottomDateSeparatorLabel != null,
      bottomDateSeparatorLabel: bottomDateSeparatorLabel,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (showSignatures &&
              post.signatureCooked != null &&
              post.signatureCooked!.isNotEmpty)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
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
                  textStyle: theme.textTheme.bodySmall?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant.withValues(
                      alpha: 0.6,
                    ),
                    fontSize: 12,
                    height: 1.4,
                  ),
                  maxLines: 2,
                ),
              ),
            ),
          SelectionContainer.disabled(
            child: PostFooterSection(
              post: post,
              topicId: topicId,
              topicHasAcceptedAnswer: topicHasAcceptedAnswer,
              acceptedAnswerPostNumber: acceptedAnswerPostNumber,
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
              onReply: onReply,
              onEdit: onEdit,
              onShareAsImage: onShareAsImage,
              onRefreshPost: onRefreshPost,
              onJumpToPost: onJumpToPost,
              onSolutionChanged: onSolutionChanged,
              useReplyDialog: useReplyDialog,
              onShowPostDetail: onShowPostDetail,
            ),
          ),
        ],
      ),
    );
  }
}
