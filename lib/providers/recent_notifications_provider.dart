import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../models/notification.dart';
import 'core_providers.dart';
import 'notification_count_provider.dart';

/// 最近通知 Notifier（非分页，供快捷面板使用）
class RecentNotificationsNotifier
    extends AsyncNotifier<List<NodeSeekNotification>> {
  @override
  Future<List<NodeSeekNotification>> build() async {
    final service = ref.read(nodeSeekClientProvider);
    final response = await service.getRecentNotifications();
    return response.notifications;
  }

  /// 标记单个通知为已读
  void markAsRead(int notificationId) {
    state.whenData((list) {
      state = AsyncValue.data(
        list.map((n) {
          if (n.id == notificationId && !n.read) {
            return n.copyWith(read: true);
          }
          return n;
        }).toList(),
      );
    });
  }

  /// 标记所有通知为已读
  Future<void> markAllAsRead() async {
    final service = ref.read(nodeSeekClientProvider);
    await service.markAllNotificationsRead();

    // 重置通知计数
    ref.read(notificationCountStateProvider.notifier).markAllRead();

    // 更新本地状态
    state.whenData((list) {
      state = AsyncValue.data(list.map((n) => n.copyWith(read: true)).toList());
    });
  }
}

final recentNotificationsProvider =
    AsyncNotifierProvider<
      RecentNotificationsNotifier,
      List<NodeSeekNotification>
    >(() {
      return RecentNotificationsNotifier();
    });
