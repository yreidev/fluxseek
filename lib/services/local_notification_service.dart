import 'dart:io';

import 'package:common_ui/common_ui.dart' show InteractionPageRoute;
import 'package:material_ui/material_ui.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import '../l10n/s.dart';
import '../pages/topic_detail_page/topic_detail_page.dart';

/// 全局 NavigatorKey，用于通知点击时导航
final GlobalKey<NavigatorState> navigatorKey = GlobalKey<NavigatorState>();

/// 本地系统通知服务
class LocalNotificationService {
  /// 应用更新下载进度固定通知 ID（避免百分比刷新产生多条通知）
  static const int updateDownloadNotificationId = 9001;

  /// 应用更新下载进度通知渠道 ID
  static const String updateDownloadChannelId = 'app_update_download';

  static final LocalNotificationService _instance =
      LocalNotificationService._internal();
  factory LocalNotificationService() => _instance;
  LocalNotificationService._internal();

  final FlutterLocalNotificationsPlugin _plugin =
      FlutterLocalNotificationsPlugin();
  bool _initialized = false;
  bool _permissionGranted = false;

  /// 初始化通知服务
  Future<void> initialize() async {
    if (_initialized) return;

    const androidSettings = AndroidInitializationSettings(
      '@mipmap/ic_launcher',
    );
    const darwinSettings = DarwinInitializationSettings(
      requestAlertPermission: true,
      requestBadgePermission: true,
      requestSoundPermission: true,
    );
    const linuxSettings = LinuxInitializationSettings(
      defaultActionName: 'Open',
    );
    const windowsSettings = WindowsInitializationSettings(
      appName: 'FluxSeek',
      appUserModelId: 'Com.FluxSeek.FluxSeek',
      guid: 'e965ef8c-b676-47c1-b6e7-297d63942974',
    );

    const settings = InitializationSettings(
      android: androidSettings,
      iOS: darwinSettings,
      macOS: darwinSettings,
      linux: linuxSettings,
      windows: windowsSettings,
    );

    await _plugin.initialize(
      settings: settings,
      onDidReceiveNotificationResponse: _onNotificationTapped,
    );
    _initialized = true;
    debugPrint('[LocalNotification] 初始化完成');

    // 请求通知权限 (Android 13+)
    await _requestPermission();
  }

  /// 通知点击回调
  void _onNotificationTapped(NotificationResponse response) {
    debugPrint('[LocalNotification] 通知被点击: payload=${response.payload}');

    final payload = response.payload;
    if (payload == null || payload.isEmpty) return;

    // payload 格式: "topic:{topicId}" 或 "topic:{topicId}:{postNumber}"
    if (payload.startsWith('topic:')) {
      final parts = payload.substring(6).split(':');
      final topicId = int.tryParse(parts[0]);
      final postNumber = parts.length > 1 ? int.tryParse(parts[1]) : null;

      if (topicId != null) {
        debugPrint('[LocalNotification] 跳转到话题: $topicId, 帖子: $postNumber');
        navigatorKey.currentState?.push(
          InteractionPageRoute(
            builder: (_) => TopicDetailPage(
              topicId: topicId,
              scrollToPostNumber: postNumber,
            ),
          ),
        );
      }
    }
  }

  /// 请求通知权限
  Future<void> _requestPermission() async {
    // Android 平台请求权限
    final androidPlugin = _plugin
        .resolvePlatformSpecificImplementation<
          AndroidFlutterLocalNotificationsPlugin
        >();
    if (androidPlugin != null) {
      final granted = await androidPlugin.requestNotificationsPermission();
      _permissionGranted = granted ?? false;
      debugPrint('[LocalNotification] Android 权限: $_permissionGranted');
    } else {
      // 非 Android 平台默认已授权
      _permissionGranted = true;
    }
  }

  /// 显示通知
  Future<void> show({
    required String title,
    required String body,
    int? id,
    int? topicId,
    int? postNumber,
  }) async {
    if (!_initialized) {
      await initialize();
    }

    if (!_permissionGranted) {
      debugPrint('[LocalNotification] 权限未授予，跳过通知');
      return;
    }

    final androidDetails = AndroidNotificationDetails(
      'nodeseek_notifications',
      S.current.notification_channelNodeSeek,
      channelDescription: S.current.notification_channelNodeSeekDesc,
      importance: Importance.high,
      priority: Priority.high,
    );

    const darwinDetails = DarwinNotificationDetails();

    final details = NotificationDetails(
      android: androidDetails,
      iOS: darwinDetails,
      macOS: darwinDetails,
      windows: const WindowsNotificationDetails(),
    );

    final notificationId =
        id ?? DateTime.now().millisecondsSinceEpoch.remainder(100000);

    // 构建 payload 用于点击回调
    String? payload;
    if (topicId != null) {
      payload = postNumber != null
          ? 'topic:$topicId:$postNumber'
          : 'topic:$topicId';
    }

    await _plugin.show(
      id: notificationId,
      title: title,
      body: body,
      notificationDetails: details,
      payload: payload,
    );
    debugPrint('[LocalNotification] 已发送: $title, payload=$payload');
  }

  /// 显示或更新应用更新下载进度通知（使用固定通知 ID，避免刷屏）。
  ///
  /// 仅在 Android 平台发送系统进度条通知；其他平台安全跳过。
  Future<void> showDownloadProgress({
    required String title,
    required String body,
    required int progress,
    int maxProgress = 100,
    bool indeterminate = false,
    int id = updateDownloadNotificationId,
  }) async {
    if (!Platform.isAndroid) return;
    if (!_initialized) {
      await initialize();
    }
    if (!_permissionGranted) return;

    final hasContext = navigatorKey.currentContext != null;
    final channelName = hasContext
        ? S.current.updater_notificationChannelName
        : 'App updates';
    final channelDesc = hasContext
        ? S.current.updater_notificationChannelDesc
        : 'Shows app update download progress and install reminders';

    final safeMax = maxProgress <= 0 ? 100 : maxProgress;
    final clampedProgress = progress.clamp(0, safeMax);

    final androidDetails = AndroidNotificationDetails(
      updateDownloadChannelId,
      channelName,
      channelDescription: channelDesc,
      importance: Importance.low,
      priority: Priority.low,
      onlyAlertOnce: true,
      ongoing: true,
      autoCancel: false,
      showProgress: true,
      maxProgress: safeMax,
      progress: clampedProgress,
      indeterminate: indeterminate,
    );

    await _plugin.show(
      id: id,
      title: title,
      body: body,
      notificationDetails: NotificationDetails(android: androidDetails),
    );
  }

  /// 取消应用更新下载进度通知（使用固定通知 ID）。
  Future<void> cancelDownloadProgress({
    int id = updateDownloadNotificationId,
  }) async {
    if (!_initialized) return;
    await _plugin.cancel(id: id);
  }

  /// 取消指定 ID 的本地通知。
  Future<void> cancel({required int id}) async {
    if (!_initialized) return;
    await _plugin.cancel(id: id);
  }
}
