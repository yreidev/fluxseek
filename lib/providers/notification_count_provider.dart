import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'core_providers.dart';

/// 通知计数状态
class NotificationCountState {
  final int allUnread;
  final int unread;
  final int highPriority;

  const NotificationCountState({
    this.allUnread = 0,
    this.unread = 0,
    this.highPriority = 0,
  });

  NotificationCountState copyWith({
    int? allUnread,
    int? unread,
    int? highPriority,
  }) {
    return NotificationCountState(
      allUnread: allUnread ?? this.allUnread,
      unread: unread ?? this.unread,
      highPriority: highPriority ?? this.highPriority,
    );
  }
}

/// 通知计数 Notifier
/// 初始值从 currentUser（NodeSeek SSR `unViewedCount`）获取，并支持本地已读状态更新。
class NotificationCountNotifier extends Notifier<NotificationCountState> {
  static NotificationCountState? _lastState;
  static bool _hasLiveUpdate = false;

  @override
  NotificationCountState build() {
    final user = ref.watch(currentUserProvider).value;
    if (user == null) {
      _hasLiveUpdate = false;
      _lastState = null;
      return const NotificationCountState();
    }
    final initial = NotificationCountState(
      allUnread: user.allUnreadNotificationsCount,
      unread: user.unreadNotifications,
      highPriority: user.unreadHighPriorityNotifications,
    );
    if (_hasLiveUpdate && _lastState != null) {
      return _lastState!;
    }
    _lastState = initial;
    return initial;
  }

  void update({int? allUnread, int? unread, int? highPriority}) {
    state = state.copyWith(
      allUnread: allUnread,
      unread: unread,
      highPriority: highPriority,
    );
    _hasLiveUpdate = true;
    _lastState = state;
  }

  /// 标记所有已读后重置计数
  void markAllRead() {
    state = const NotificationCountState();
    _hasLiveUpdate = true;
    _lastState = state;
  }
}

final notificationCountStateProvider =
    NotifierProvider<NotificationCountNotifier, NotificationCountState>(() {
      return NotificationCountNotifier();
    });

/// [notificationCountStateProvider] 的别名，指向同一个 Provider 实例。
final notificationCountProvider = notificationCountStateProvider;
