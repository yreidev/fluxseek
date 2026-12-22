import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../models/notification.dart';
import '../providers/nodeseek_providers.dart';
import '../services/nodeseek/node_seek_service.dart';
import '../pages/topic_detail_page/topic_detail_page.dart';
import '../pages/user_profile_page.dart';
import '../pages/badge_page.dart';
import '../services/local_notification_service.dart';
import '../widgets/notification/notification_quick_panel.dart';

NavigatorState? _rootNavigator(BuildContext context) {
  return navigatorKey.currentState ??
      Navigator.of(context, rootNavigator: true);
}

void _pushOnRootNavigator(BuildContext context, Widget page) {
  NotificationQuickPanel.dismiss();
  _rootNavigator(context)?.push(MaterialPageRoute(builder: (_) => page));
}

/// 处理通知点击：标记已读 + 按类型跳转
/// 快捷面板和历史列表页面共用
void handleNotificationTap(
  BuildContext context,
  WidgetRef ref,
  NodeSeekNotification notification,
) {
  // 如果通知未读，先标记为已读
  if (!notification.read) {
    // 更新快捷面板本地状态
    ref.read(recentNotificationsProvider.notifier).markAsRead(notification.id);

    // 异步发送标记已读请求（NodeSeek 区分 at-me 与 reply-to-me 端点）
    final client = ref.read(nodeSeekClientProvider);
    final Future<void> markReadFuture =
        NodeSeekService.isOfficialHost &&
            notification.notificationType == NotificationType.mentioned
        ? client.markAtMeRead([notification.id])
        : client.markNotificationRead(notification.id);
    markReadFuture.catchError((e) {
      debugPrint('标记通知已读失败: $e');
    });
  }

  // 根据通知类型决定跳转逻辑
  switch (notification.notificationType) {
    case NotificationType.inviteeAccepted:
    case NotificationType.following:
      if (notification.username != null) {
        _pushOnRootNavigator(
          context,
          UserProfilePage(
            username: notification.username!,
            uid: notification.userId > 0 ? notification.userId : null,
          ),
        );
      }
      break;

    case NotificationType.grantedBadge:
      if (notification.data.badgeId != null) {
        final currentUser = ref.read(currentUserProvider).value;
        _pushOnRootNavigator(
          context,
          BadgePage(
            badgeId: notification.data.badgeId!,
            badgeSlug: notification.data.badgeSlug,
            username: currentUser?.username,
          ),
        );
      }
      break;

    case NotificationType.membershipRequestAccepted:
      break;

    case NotificationType.boost:
      if (notification.topicId != null) {
        _pushOnRootNavigator(
          context,
          TopicDetailPage(
            topicId: notification.topicId!,
            scrollToPostNumber: notification.postNumber,
          ),
        );
      }
      break;

    default:
      if (notification.topicId != null) {
        _pushOnRootNavigator(
          context,
          TopicDetailPage(
            topicId: notification.topicId!,
            scrollToPostNumber: notification.postNumber,
          ),
        );
      }
      break;
  }
}
