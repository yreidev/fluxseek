import 'package:flutter_test/flutter_test.dart';
import 'package:fluxseek/models/notification.dart';
import 'package:fluxseek/widgets/notification/notification_quick_panel.dart';

NodeSeekNotification _makeNotification({
  required int id,
  required NotificationType type,
  required bool read,
}) {
  return NodeSeekNotification(
    id: id,
    userId: 1,
    notificationType: type,
    read: read,
    highPriority: false,
    createdAt: DateTime(2026, 1, 1, 12, id),
    topicId: 100 + id,
    data: NotificationData(
      displayUsername: 'alice',
      topicTitle: 'Topic $id',
    ),
  );
}

void main() {
  final sample = [
    _makeNotification(id: 1, type: NotificationType.replied, read: false),
    _makeNotification(id: 2, type: NotificationType.replied, read: true),
    _makeNotification(id: 3, type: NotificationType.mentioned, read: false),
    _makeNotification(id: 4, type: NotificationType.quoted, read: false),
    _makeNotification(id: 5, type: NotificationType.following, read: false),
  ];

  test('filterNotificationsByTab splits all / replies / mentions accurately', () {
    expect(
      filterNotificationsByTab(sample, NotificationCategoryTab.all).map((e) => e.id),
      [1, 2, 3, 4, 5],
    );
    expect(
      filterNotificationsByTab(sample, NotificationCategoryTab.replies).map((e) => e.id),
      [1, 2, 4],
    );
    expect(
      filterNotificationsByTab(
        sample,
        NotificationCategoryTab.replies,
        unreadOnly: true,
      ).map((e) => e.id),
      [1, 4],
    );
    expect(
      filterNotificationsByTab(sample, NotificationCategoryTab.mentions).map((e) => e.id),
      [3],
    );
  });

  test('countUnreadByTab counts unread notifications per category', () {
    final counts = countUnreadByTab(sample);
    expect(counts[NotificationCategoryTab.all], 4);
    expect(counts[NotificationCategoryTab.replies], 2);
    expect(counts[NotificationCategoryTab.mentions], 1);
  });
}
