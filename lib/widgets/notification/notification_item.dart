import 'package:jovial_svg/jovial_svg.dart';
import 'package:material_ui/material_ui.dart';

import '../../models/notification.dart';
import '../../utils/url_helper.dart';
import '../common/emoji_text.dart';
import '../common/relative_time_text.dart';
import '../common/smart_avatar.dart';

// 关注插件的自定义 SVG 图标
const _followNewFollowerSvg =
    '<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 33 30">'
    '<path d="M23.1 29.2h1.5c.8 0 1.5-.7 1.5-1.5v-5.3h5.1c.8 0 1.5-.7 1.5-1.5v-1.5c0-.8-.7-1.5-1.5-1.5h-5.1v-5c0-.8-.7-1.5-1.5-1.5h-1.5c-.8 0-1.5.7-1.5 1.5v5h-4.7c-.8 0-1.5.7-1.5 1.5v1.5c0 .8.7 1.5 1.5 1.5h4.7v5.3c0 .8.6 1.5 1.5 1.5zM18.4 29.1v-3.9c0-.1-.1-.1-.1-.1h-2.5c-2.7 0-3.7-2.1-3.7-4V18c0-.2-.2-.2-.2-.2-1.3 0-2.6-.4-4-1h-.5c-4.1 0-7.4 3.3-7.4 7.4v1.9c0 1.7 1.4 3.1 3.1 3.1h15.2c0 .1.1 0 .1-.1z"/>'
    '<circle cx="12.5" cy="7.1" r="7.1"/>'
    '</svg>';

const _followNewTopicSvg =
    '<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 33 30">'
    '<path d="M32.6 21.6c-.6-.7-1.8-1.7-1.8-5 0-2.4-1.6-4.3-3.8-4.9-.3-1.6-2.4-1.6-2.7 0-2.2.6-3.9 2.5-3.9 4.9 0 3.3-1.2 4.3-1.8 5-.2.2-.3.5-.3.7 0 .5.4 1 1 1h12.5c.9 0 1.4-1.1.8-1.7zM20.1 29.2h-17c-1.7 0-3.1-1.4-3.1-3.1v-1.9c0-4.3 3.7-7.7 8-7.4 2.6 1.3 6 1.4 8.6.1 0 0 .1-.1.1 0 0 2.4-.5 2.8-1.2 3.5-2 2.1-.7 5.9 2.4 5.7h.8c.1 0 .1.3.1.4.1 1.1.6 1.8 1.3 2.7M25.6 29.2c1.7 0 3-1.3 3-2.9h-6c0 1.5 1.3 2.9 3 2.9zM12.3 14.2c3.9 0 7.1-3.2 7.1-7.1-.3-9.5-14-9.5-14.3 0 0 3.9 3.2 7.1 7.2 7.1z"/>'
    '</svg>';

const _followNewReplySvg =
    '<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 33 30">'
    '<path d="M15.2 29.3H3.1c-1.7 0-3.1-1.4-3.1-3.1v-1.8C0 20.3 3.3 17 7.4 17h.5c1.3.6 2.8 1 4.4 1 .2 0 .6 0 1.2-.2 0 0 .3 0 .1.3-.8 1.5-1.1 3.2-1.1 4.8 0 2.5 1 4.7 2.7 6.3 0 0 .2.1 0 .1zM12.3 14.3c4 0 7.2-3.2 7.2-7.2S16.3 0 12.3 0 5.1 3.2 5.1 7.2s3.2 7.1 7.2 7.1zM32.4 17.1 26 11.6c-.6-.5-1.5-.1-1.5.7V15.1c-4.8.5-8.4 2.2-8.4 7.6 0 2.6 1.5 5.1 3.2 6.4.5.4 1.3-.1 1.1-.8-1.4-5 .1-7 4.1-7.5v2.4c0 .7.9 1.1 1.5.7l6.4-5.5c.4-.3.4-1 0-1.3z"/>'
    '</svg>';

/// 通知列表项 widget，快捷面板与通知中心共用。
///
/// 层级规范：
/// - 头像顶部对齐
/// - 单色语义角标挂在头像右下角（未读 primary / 已读 surfaceContainerHighest）
/// - 话题类通知首行弱化动作描述（13sp），主行突出话题标题
class NotificationItem extends StatelessWidget {
  final NodeSeekNotification notification;
  final String? systemAvatarTemplate;
  final VoidCallback onTap;

  const NotificationItem({
    super.key,
    required this.notification,
    this.systemAvatarTemplate,
    required this.onTap,
  });

  bool get _isTopicCentered {
    switch (notification.notificationType) {
      case NotificationType.grantedBadge:
      case NotificationType.inviteeAccepted:
      case NotificationType.following:
      case NotificationType.likedConsolidated:
      case NotificationType.linkedConsolidated:
      case NotificationType.groupMessageSummary:
      case NotificationType.membershipRequestAccepted:
      case NotificationType.membershipRequestConsolidated:
      case NotificationType.newFeatures:
      case NotificationType.adminProblems:
        return false;
      default:
        return notification.data.topicTitle?.isNotEmpty == true ||
            notification.fancyTitle?.isNotEmpty == true;
    }
  }

  IconData _getNotificationIcon() {
    switch (notification.notificationType) {
      case NotificationType.mentioned:
      case NotificationType.chatMention:
        return Icons.alternate_email_rounded;
      case NotificationType.replied:
      case NotificationType.followingReplied:
        return Icons.reply_rounded;
      case NotificationType.quoted:
      case NotificationType.chatQuotedPost:
        return Icons.format_quote_rounded;
      case NotificationType.liked:
      case NotificationType.likedConsolidated:
        return Icons.favorite_rounded;
      case NotificationType.reaction:
        return Icons.thumb_up_rounded;
      case NotificationType.privateMessage:
      case NotificationType.invitedToPrivateMessage:
        return Icons.mail_rounded;
      case NotificationType.posted:
      case NotificationType.followingCreatedTopic:
        return Icons.post_add_rounded;
      case NotificationType.grantedBadge:
        return Icons.military_tech_rounded;
      case NotificationType.linked:
      case NotificationType.linkedConsolidated:
        return Icons.link_rounded;
      case NotificationType.bookmarkReminder:
        return Icons.bookmark_rounded;
      case NotificationType.groupMentioned:
      case NotificationType.chatGroupMention:
        return Icons.groups_rounded;
      case NotificationType.watchingFirstPost:
        return Icons.visibility_rounded;
      case NotificationType.following:
        return Icons.person_add_rounded;
      case NotificationType.watchingCategoryOrTag:
        return Icons.label_rounded;
      case NotificationType.newFeatures:
        return Icons.new_releases_rounded;
      case NotificationType.adminProblems:
        return Icons.warning_rounded;
      case NotificationType.invitedToTopic:
        return Icons.mail_outline_rounded;
      case NotificationType.inviteeAccepted:
        return Icons.check_circle_rounded;
      case NotificationType.movedPost:
        return Icons.drive_file_move_rounded;
      case NotificationType.topicReminder:
        return Icons.alarm_rounded;
      case NotificationType.eventReminder:
      case NotificationType.eventInvitation:
        return Icons.event_rounded;
      case NotificationType.chatWatchedThread:
        return Icons.chat_bubble_rounded;
      case NotificationType.chatMessage:
      case NotificationType.chatInvitation:
        return Icons.chat_rounded;
      case NotificationType.boost:
        return Icons.rocket_launch_rounded;
      case NotificationType.assignedTopic:
        return Icons.assignment_rounded;
      case NotificationType.questionAnswerUserCommented:
        return Icons.question_answer_rounded;
      case NotificationType.circlesActivity:
        return Icons.groups_rounded;
      default:
        return Icons.notifications_rounded;
    }
  }

  String? _getAvatarUrl() {
    final url = notification.getAvatarUrl();
    if (url.isNotEmpty) return url;
    if (systemAvatarTemplate != null && systemAvatarTemplate!.isNotEmpty) {
      return UrlHelper.resolveUrlWithCdn(systemAvatarTemplate!);
    }
    return null;
  }

  Widget _buildBadgeIcon(Color color) {
    String? svgData;
    switch (notification.notificationType) {
      case NotificationType.following:
        svgData = _followNewFollowerSvg;
        break;
      case NotificationType.followingCreatedTopic:
        svgData = _followNewTopicSvg;
        break;
      case NotificationType.followingReplied:
        svgData = _followNewReplySvg;
        break;
      default:
        break;
    }
    if (svgData != null) {
      final si = ScalableImage.fromSvgString(
        svgData,
        warnF: (_) {},
      ).modifyTint(newTintColor: color, newTintMode: BlendMode.srcIn);
      return SizedBox(
        width: 11,
        height: 11,
        child: ScalableImageWidget(si: si),
      );
    }
    return Icon(_getNotificationIcon(), size: 11, color: color);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final isRead = notification.read;

    // 统一单色语义角标
    final badgeBg = isRead ? cs.surfaceContainerHighest : cs.primary;
    final badgeFg = isRead ? cs.onSurfaceVariant : cs.onPrimary;

    final actionStyle = theme.textTheme.bodySmall?.copyWith(
      fontSize: 13,
      fontWeight: isRead ? FontWeight.w400 : FontWeight.w500,
      color: isRead
          ? cs.onSurfaceVariant.withValues(alpha: 0.72)
          : cs.onSurfaceVariant,
      height: 1.3,
    );
    final primaryTitleStyle = theme.textTheme.bodyMedium?.copyWith(
      fontSize: 14.5,
      fontWeight: isRead ? FontWeight.w400 : FontWeight.w600,
      color: isRead ? cs.onSurfaceVariant : cs.onSurface,
      height: 1.35,
    );
    final timeStyle = theme.textTheme.labelSmall?.copyWith(
      color: cs.onSurfaceVariant.withValues(alpha: 0.72),
    );

    final topicCentered = _isTopicCentered;

    return InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // 顶部对齐头像 + 右下角单色语义角标
            SizedBox(
              width: 44,
              height: 44,
              child: Stack(
                clipBehavior: Clip.none,
                children: [
                  SmartAvatar(
                    imageUrl: _getAvatarUrl(),
                    radius: 20,
                    fallbackText: notification.username,
                    backgroundColor: cs.surfaceContainerHighest,
                  ),
                  Positioned(
                    right: -1,
                    bottom: -1,
                    child: Container(
                      width: 19,
                      height: 19,
                      alignment: Alignment.center,
                      decoration: BoxDecoration(
                        color: badgeBg,
                        shape: BoxShape.circle,
                        border: Border.all(color: cs.surface, width: 1.5),
                      ),
                      child: _buildBadgeIcon(badgeFg),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 12),
            // 文本主体
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (topicCentered) ...[
                    // 辅助行：动作描述 + 时间
                    Row(
                      children: [
                        Expanded(
                          child: Text.rich(
                            TextSpan(
                              children: EmojiText.buildEmojiSpans(
                                context,
                                notification.description,
                                actionStyle,
                              ),
                            ),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: actionStyle,
                          ),
                        ),
                        const SizedBox(width: 8),
                        RelativeTimeText(
                          dateTime: notification.createdAt,
                          style: timeStyle,
                        ),
                      ],
                    ),
                    const SizedBox(height: 3),
                    // 主行：突出话题标题
                    Text.rich(
                      TextSpan(
                        children: EmojiText.buildEmojiSpans(
                          context,
                          notification.title,
                          primaryTitleStyle,
                        ),
                      ),
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: primaryTitleStyle,
                    ),
                  ] else ...[
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Expanded(
                          child: Text.rich(
                            TextSpan(
                              children: EmojiText.buildEmojiSpans(
                                context,
                                notification.title,
                                primaryTitleStyle,
                              ),
                            ),
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: primaryTitleStyle,
                          ),
                        ),
                        const SizedBox(width: 8),
                        Padding(
                          padding: const EdgeInsets.only(top: 2),
                          child: RelativeTimeText(
                            dateTime: notification.createdAt,
                            style: timeStyle,
                          ),
                        ),
                      ],
                    ),
                    if (notification.description.isNotEmpty) ...[
                      const SizedBox(height: 3),
                      Text.rich(
                        TextSpan(
                          children: EmojiText.buildEmojiSpans(
                            context,
                            notification.description,
                            actionStyle,
                          ),
                        ),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: actionStyle,
                      ),
                    ],
                  ],
                ],
              ),
            ),
            if (!isRead)
              Padding(
                padding: const EdgeInsets.only(left: 8, top: 6),
                child: Container(
                  width: 8,
                  height: 8,
                  decoration: BoxDecoration(
                    color: cs.primary,
                    shape: BoxShape.circle,
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}
