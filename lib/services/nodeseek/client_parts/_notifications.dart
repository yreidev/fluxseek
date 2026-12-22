part of '../node_seek_client.dart';

/// 通知相关（纯 NodeSeek API）
mixin _NotificationsMixin on _NodeSeekClientBase {
  NodeSeekService get _nodeSeekNotifications => NodeSeekService(_dio);

  /// 获取最近通知（用于快捷面板）
  Future<NotificationListResponse> getRecentNotifications() {
    return _nodeSeekNotifications.getRecentNotifications();
  }

  /// 获取通知列表
  Future<NotificationListResponse> getNotifications({int? offset}) {
    return _nodeSeekNotifications.getNotifications(offset: offset);
  }

  /// 标记所有通知为已读
  Future<void> markAllNotificationsRead() {
    return _nodeSeekNotifications.markAllNotificationsRead();
  }

  /// 标记单条通知为已读
  Future<void> markNotificationRead(int id) {
    return _nodeSeekNotifications.markNotificationRead(id);
  }
}
