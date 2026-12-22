import 'package:app_icons/app_icons.dart';
import 'package:common_ui/common_ui.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../l10n/s.dart';
import '../../../../models/topic.dart';
import '../../../../theme/app_colors.dart';

/// 帖子底部操作栏（NodeSeek 四种互动：赞 / 给鸡腿 / 踩 / 回复）
class PostActionBar extends StatelessWidget {
  final Post post;
  final bool isGuest;
  final bool isOwnPost;
  final bool isLiking;
  final bool liked;
  final bool disliked;
  final bool upvoted;
  final int likeCount;
  final int dislikeCount;
  final int upvoteCount;
  final GlobalKey likeButtonKey;
  final VoidCallback onToggleLike;
  final VoidCallback onToggleDislike;
  final VoidCallback onToggleUpvote;
  final VoidCallback? onReply;
  final VoidCallback onShowMoreMenu;
  final VoidCallback? onToggleReplies;
  final bool hideRepliesButton;

  const PostActionBar({
    super.key,
    required this.post,
    required this.isGuest,
    required this.isOwnPost,
    required this.isLiking,
    required this.liked,
    required this.disliked,
    required this.upvoted,
    required this.likeCount,
    required this.dislikeCount,
    required this.upvoteCount,
    required this.likeButtonKey,
    required this.onToggleLike,
    required this.onToggleDislike,
    required this.onToggleUpvote,
    this.onReply,
    required this.onShowMoreMenu,
    required this.onToggleReplies,
    this.hideRepliesButton = false,
  });

  Widget _buildReplyCountChip(BuildContext context, ThemeData theme) {
    final chip = Container(
      height: 36,
      padding: const EdgeInsets.symmetric(horizontal: 12),
      decoration: ShapeDecoration(
        color: theme.colorScheme.surfaceContainerHighest.withValues(alpha: 0.3),
        shape: RoundedSuperellipseBorder(
          borderRadius: context.shapes.borderRadius(18),
        ),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(
            Symbols.chat_bubble_rounded,
            size: 15,
            color: theme.colorScheme.onSurfaceVariant,
          ),
          const SizedBox(width: 6),
          Text(
            '${post.replyCount}',
            style: theme.textTheme.labelMedium?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
              fontWeight: FontWeight.w600,
              fontFeatures: const [FontFeature.tabularFigures()],
            ),
          ),
        ],
      ),
    );

    if (onToggleReplies == null) return chip;
    return GestureDetector(
      onTap: onToggleReplies,
      behavior: HitTestBehavior.opaque,
      child: chip,
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final circleShape = context.shapes.circle();

    return Row(
      children: [
        // 回复数按钮
        if (post.replyCount > 0 && !hideRepliesButton)
          _buildReplyCountChip(context, theme),

        const Spacer(),
        if (!isGuest) ...[
          // 赞按钮
          _ActionButton(
            key: likeButtonKey,
            icon: Symbols.favorite_rounded,
            fill: liked ? 1 : 0,
            count: likeCount,
            active: liked,
            activeColor: theme.colorScheme.error,
            onTap: isOwnPost ? null : (isLiking ? null : onToggleLike),
            tooltip: '赞',
          ),
          const SizedBox(width: 4),
          // 给鸡腿按钮
          _ActionButton(
            icon: Symbols.thumb_up_rounded,
            fill: upvoted ? 1 : 0,
            count: upvoteCount,
            active: upvoted,
            activeColor: context.appColors.orange,
            onTap: isOwnPost ? null : onToggleUpvote,
            tooltip: '给鸡腿',
          ),
          const SizedBox(width: 4),
          // 踩按钮
          _ActionButton(
            icon: Symbols.thumb_down_rounded,
            fill: disliked ? 1 : 0,
            count: dislikeCount,
            active: disliked,
            activeColor: theme.colorScheme.onSurfaceVariant,
            onTap: isOwnPost ? null : onToggleDislike,
            tooltip: '踩',
          ),
          const SizedBox(width: 8),
          // 回复按钮
          Tooltip(
            message: context.l10n.common_reply,
            child: GestureDetector(
              onTap: onReply,
              child: Container(
                height: 36,
                width: 36,
                decoration: ShapeDecoration(
                  color: theme.colorScheme.surfaceContainerHighest.withValues(
                    alpha: 0.3,
                  ),
                  shape: circleShape,
                ),
                child: Icon(
                  Symbols.reply_rounded,
                  size: 18,
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
            ),
          ),
        ],

        const SizedBox(width: 8),

        // 更多按钮
        GestureDetector(
          onTap: onShowMoreMenu,
          child: Container(
            height: 36,
            width: 36,
            decoration: ShapeDecoration(
              color: theme.colorScheme.surfaceContainerHighest.withValues(
                alpha: 0.3,
              ),
              shape: circleShape,
            ),
            child: Icon(
              Symbols.more_horiz_rounded,
              size: 18,
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
        ),
      ],
    );
  }
}

/// 单个操作按钮（图标 + 可选计数）
class _ActionButton extends StatelessWidget {
  final IconData icon;
  final double fill;
  final int count;
  final bool active;
  final Color activeColor;
  final VoidCallback? onTap;
  final String? tooltip;

  const _ActionButton({
    super.key,
    required this.icon,
    this.fill = 0,
    required this.count,
    required this.active,
    required this.activeColor,
    this.onTap,
    this.tooltip,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final color = active ? activeColor : theme.colorScheme.onSurfaceVariant;

    Widget button = GestureDetector(
      onTap: onTap,
      behavior: HitTestBehavior.opaque,
      child: Container(
        height: 36,
        padding: const EdgeInsets.symmetric(horizontal: 8),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 18, fill: fill, color: color),
            if (count > 0) ...[
              const SizedBox(width: 4),
              Text(
                '$count',
                style: theme.textTheme.labelMedium?.copyWith(
                  color: color,
                  fontWeight: FontWeight.w600,
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
            ],
          ],
        ),
      ),
    );

    if (tooltip != null) {
      button = Tooltip(message: tooltip!, child: button);
    }

    return button;
  }
}
