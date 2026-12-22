import 'package:app_icons/app_icons.dart';
import 'package:common_ui/common_ui.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:share_plus/share_plus.dart';

import '../../../../../l10n/s.dart';
import '../../../../../models/topic.dart';
import '../../../../../providers/nodeseek_providers.dart';
import '../../../../../providers/preferences_provider.dart';
import '../../../../../theme/app_colors.dart';

import 'package:dio/dio.dart';

import '../../../../../services/app_error_handler.dart';
import '../../../../../services/nodeseek/node_seek_client.dart';
import '../../../../../services/toast_service.dart';
import '../../../post_links.dart';
import '../post_action_bar.dart';
import '../../../../bookmark/bookmark_edit_sheet.dart';
import '../../../../../utils/dialog_utils.dart';
import '../../../../../utils/share_utils.dart';

part 'actions/bookmark_actions.dart';
part 'actions/manage_actions.dart';
part 'actions/menu_actions.dart';
part 'actions/reaction_actions.dart';
part 'actions/reply_actions.dart';

class PostFooterSection extends ConsumerStatefulWidget {
  final Post post;
  final int topicId;
  final bool topicHasAcceptedAnswer;
  final int? acceptedAnswerPostNumber;
  final EdgeInsetsGeometry padding;
  final VoidCallback? onReply;
  final VoidCallback? onEdit;
  final VoidCallback? onShareAsImage;
  final void Function(int postId)? onRefreshPost;
  final void Function(int postNumber)? onJumpToPost;
  final void Function(int postId, bool accepted)? onSolutionChanged;
  final ValueChanged<bool>? onAcceptedAnswerChanged;
  final bool useReplyDialog;

  /// 隐藏回复列表按钮（弹框内使用时不需要展示）
  final bool hideRepliesButton;

  /// 查看帖子详情回调（菜单中的"查看帖子详情"或"跳转"）
  final VoidCallback? onShowPostDetail;

  /// 自定义帖子详情菜单项文本（默认"帖子详情"，弹框中可用"跳转"）
  final String? postDetailLabel;

  const PostFooterSection({
    super.key,
    required this.post,
    required this.topicId,
    required this.topicHasAcceptedAnswer,
    required this.acceptedAnswerPostNumber,
    required this.padding,
    required this.onReply,
    required this.onEdit,
    required this.onShareAsImage,
    required this.onRefreshPost,
    required this.onJumpToPost,
    required this.onSolutionChanged,
    this.onAcceptedAnswerChanged,
    this.useReplyDialog = false,
    this.hideRepliesButton = false,
    this.onShowPostDetail,
    this.postDetailLabel,
  });

  @override
  ConsumerState<PostFooterSection> createState() => _PostFooterSectionState();
}

class _PostFooterSectionState extends ConsumerState<PostFooterSection> {
  NodeSeekClient get _service => ref.read(nodeSeekClientProvider);
  final GlobalKey _likeButtonKey = GlobalKey();
  bool _isLiking = false;
  bool _isBookmarked = false;
  int? _bookmarkId;
  String? _bookmarkName;
  DateTime? _bookmarkReminderAt;
  bool _isBookmarking = false;
  late bool _liked;
  late bool _disliked;
  late bool _upvoted;
  late int _likeCount;
  late int _dislikeCount;
  late int _upvoteCount;
  bool _isAcceptedAnswer = false;
  bool _isTogglingAnswer = false;
  bool _isDeleting = false;

  @override
  void initState() {
    super.initState();
    _syncState();
  }

  @override
  void didUpdateWidget(PostFooterSection oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.post != widget.post) {
      _syncState();
    }
  }

  void _syncState() {
    _liked = widget.post.liked;
    _disliked = widget.post.disliked;
    _upvoted = widget.post.upvoted;
    _likeCount = widget.post.likeCount;
    _dislikeCount = widget.post.dislikeCount;
    _upvoteCount = widget.post.upvoteCount;
    _isBookmarked = widget.post.bookmarked;
    _bookmarkId = widget.post.bookmarkId;
    _bookmarkName = widget.post.bookmarkName;
    _bookmarkReminderAt = widget.post.bookmarkReminderAt;
    _isAcceptedAnswer = widget.post.acceptedAnswer;
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final currentUser = ref.read(currentUserProvider).value;
    final isOwnPost =
        currentUser != null && currentUser.username == widget.post.username;
    final isGuest = currentUser == null;

    final isOp = widget.post.postNumber == 1;
    final hideRepliesButton = widget.hideRepliesButton || !isOp;
    final VoidCallback? onToggleReplies =
        isOp && widget.onJumpToPost != null ? _toggleReplies : null;

    return Padding(
      padding: widget.padding,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          PostLinks(
            linkCounts: widget.post.linkCounts,
            defaultExpanded: ref.watch(preferencesProvider).expandRelatedLinks,
          ),
          const SizedBox(height: 12),
          PostActionBar(
            post: widget.post,
            isGuest: isGuest,
            isOwnPost: isOwnPost,
            isLiking: _isLiking,
            liked: _liked,
            disliked: _disliked,
            upvoted: _upvoted,
            likeCount: _likeCount,
            dislikeCount: _dislikeCount,
            upvoteCount: _upvoteCount,
            likeButtonKey: _likeButtonKey,
            hideRepliesButton: hideRepliesButton,
            onToggleLike: _toggleLike,
            onToggleDislike: _toggleDislike,
            onToggleUpvote: _toggleUpvote,
            onReply: widget.onReply,
            onShowMoreMenu: () => _showMoreMenu(context, theme),
            onToggleReplies: onToggleReplies,
          ),
        ],
      ),
    );
  }
}
