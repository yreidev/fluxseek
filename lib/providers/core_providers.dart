// ignore_for_file: invalid_use_of_internal_member

import 'dart:async';
import 'dart:convert';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../models/user.dart';
import '../services/nodeseek/node_seek_client.dart';
import '../services/preloaded_data_service.dart';
import 'theme_provider.dart' show sharedPreferencesProvider;

/// NodeSeek 客户端 Provider
final nodeSeekClientProvider = Provider((ref) => NodeSeekClient());

/// 认证错误 Provider（监听登录失效事件）
final authErrorProvider = StreamProvider<String>((ref) {
  final service = ref.watch(nodeSeekClientProvider);
  return service.authErrorStream;
});

/// 认证状态变化 Provider（登录/退出）
final authStateProvider = StreamProvider<void>((ref) {
  final service = ref.watch(nodeSeekClientProvider);
  return service.authStateStream;
});

/// 当前用户 Provider
/// 优先使用预加载数据同步返回，避免启动时短暂显示未登录状态
class CurrentUserNotifier extends AsyncNotifier<User?> {
  static const String _cacheKey = 'current_user_cache';
  static const String _cacheUserKey = 'current_user_cache_username';
  static const Duration _refreshCooldown = Duration(minutes: 2);
  DateTime? _lastRefreshTime;

  SharedPreferences? _tryReadPrefs() {
    try {
      return ref.read(sharedPreferencesProvider);
    } catch (_) {
      return null;
    }
  }

  User? _readCachedUserSync(SharedPreferences? prefs) {
    if (prefs == null) return null;
    final cached = prefs.getString(_cacheKey);
    if (cached == null || cached.isEmpty) return null;
    try {
      final json = jsonDecode(cached) as Map<String, dynamic>;
      return User.fromCacheJson(json);
    } catch (_) {
      return null;
    }
  }

  @override
  FutureOr<User?> build() {
    final service = ref.read(nodeSeekClientProvider);
    final preloaded = PreloadedDataService().currentUserSync;
    if (preloaded != null) {
      final preloadedUser = User.fromJson(preloaded);
      service.currentUserNotifier.value = preloadedUser;
      _refreshUser(service, preloadedUser);
      return preloadedUser;
    }

    // 冷启 SWR：如果本地有已缓存用户，第 1 帧先同步返回缓存，避免前 2~3 秒
    // 按未登录态渲染导致头像/铃铛闪烁与整树重建；后台立刻校验登录态并静默刷新。
    final prefs = _tryReadPrefs();
    final cachedUser = _readCachedUserSync(prefs);
    if (cachedUser != null) {
      service.currentUserNotifier.value = cachedUser;
      Future.microtask(
        () => _verifyAndRefreshCachedUser(service, prefs!, cachedUser),
      );
      return cachedUser;
    }

    return _loadUserWithCache(service);
  }

  Future<void> _verifyAndRefreshCachedUser(
    NodeSeekClient service,
    SharedPreferences prefs,
    User cachedUser,
  ) async {
    try {
      final hasToken = await service.isLoggedIn();
      if (!ref.mounted) return;
      if (!hasToken) {
        await prefs.remove(_cacheKey);
        await prefs.remove(_cacheUserKey);
        service.currentUserNotifier.value = null;
        if (ref.mounted) {
          state = const AsyncValue.data(null);
        }
        return;
      }

      final freshUser = await _loadUser(service, preferSsrOnly: true);
      if (!ref.mounted) return;
      if (freshUser != null) {
        _saveCache(prefs, freshUser);
        service.currentUserNotifier.value = freshUser;
        state = AsyncValue.data(freshUser);
      }
    } catch (_) {
      // 网络失败时保留缓存态，避免误判已登出
    }
  }

  Future<User?> _loadUserWithCache(NodeSeekClient service) async {
    final hasToken = await service.isLoggedIn();
    if (!hasToken) {
      final prefs = _tryReadPrefs() ?? await SharedPreferences.getInstance();
      await prefs.remove(_cacheKey);
      await prefs.remove(_cacheUserKey);
      return null;
    }

    // 先尝试从 SP 读取缓存
    final prefs = _tryReadPrefs() ?? await SharedPreferences.getInstance();
    final cachedUser = _readCachedUserSync(prefs);

    try {
      final user = await _loadUser(service, preferSsrOnly: true);
      if (user != null) {
        _saveCache(prefs, user);
        return user;
      }
      // 网络返回 null 但本地有缓存时，保守处理：保留缓存返回，
      // 避免短暂鉴权抖动把 UI 误判成已登出。
      if (cachedUser != null) return cachedUser;
      return null;
    } catch (e) {
      // 网络失败，返回缓存
      if (cachedUser != null) return cachedUser;
      rethrow;
    }
  }

  /// 首屏冷启阶段 [preferSsrOnly]=true：直接复用首页 SSR 里的 `currentUser`
  ///（已包含 uid/username/avatar/rank/coin/unViewedCount），不额外占并发槽位发 `getUserByUid`。
  Future<User?> _loadUser(
    NodeSeekClient service, {
    bool preferSsrOnly = false,
  }) async {
    final preloadedUser = await service.getPreloadedCurrentUser();
    if (preferSsrOnly &&
        preloadedUser != null &&
        preloadedUser.username.isNotEmpty) {
      return preloadedUser;
    }
    final user = await service.getCurrentUser();
    if (user == null) return preloadedUser;
    if (preloadedUser == null) return user;
    return _mergeUser(user, preloadedUser);
  }

  /// 静默刷新，带冷却时间（默认 2 分钟内不重复请求）
  /// 不提前 emit 中间状态，只在拿到结果后更新一次，避免多余 rebuild
  Future<void> refreshSilently({bool force = false}) async {
    if (!force &&
        _lastRefreshTime != null &&
        DateTime.now().difference(_lastRefreshTime!) < _refreshCooldown) {
      return;
    }
    final service = ref.read(nodeSeekClientProvider);
    final previous = state.value;
    try {
      final user = await _loadUser(service);
      _lastRefreshTime = DateTime.now();
      if (user != null) {
        final prefs = await SharedPreferences.getInstance();
        _saveCache(prefs, user);
      }
      state = AsyncValue.data(user ?? previous);
    } catch (e, st) {
      // 刷新失败，保留旧数据并标记错误状态（用于离线提示）
      if (previous != null) {
        state = AsyncValue<User?>.error(
          e,
          st,
        ).copyWithPrevious(AsyncValue.data(previous));
      }
    }
  }

  void _refreshUser(NodeSeekClient service, User preloadedUser) {
    Future(() async {
      try {
        final user = await service.getCurrentUser();
        if (user == null) return;
        final merged = _mergeUser(user, preloadedUser);
        final prefs = await SharedPreferences.getInstance();
        _saveCache(prefs, merged);
        state = AsyncValue.data(merged);
      } catch (_) {
        // 后台刷新失败时静默忽略，refreshSilently 会负责设置错误状态
      }
    });
  }

  User _mergeUser(User user, User preloadedUser) {
    return user.copyWith(
      unreadNotifications: preloadedUser.unreadNotifications,
      unreadHighPriorityNotifications:
          preloadedUser.unreadHighPriorityNotifications,
      allUnreadNotificationsCount: preloadedUser.allUnreadNotificationsCount,
      seenNotificationId: preloadedUser.seenNotificationId,
      notificationChannelPosition: preloadedUser.notificationChannelPosition,
    );
  }

  void _saveCache(SharedPreferences prefs, User user) {
    prefs.setString(_cacheKey, jsonEncode(user.toCacheJson()));
    prefs.setString(_cacheUserKey, user.username);
  }

  Future<void> clearCache() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(_cacheKey);
    await prefs.remove(_cacheUserKey);
  }
}

final currentUserProvider = AsyncNotifierProvider<CurrentUserNotifier, User?>(
  CurrentUserNotifier.new,
);

/// 系统用户头像模板 Provider
/// 用于通知列表中没有 acting_user 时的默认头像
final systemUserAvatarTemplateProvider = FutureProvider<String?>((ref) async {
  return PreloadedDataService().getSystemUserAvatarTemplate();
});

/// 用户统计数据 Provider
class UserSummaryNotifier extends AsyncNotifier<UserSummary?> {
  static const String _cacheKey = 'user_summary_cache';
  static const String _cacheUserKey = 'user_summary_cache_username';

  @override
  Future<UserSummary?> build() async {
    final service = ref.watch(nodeSeekClientProvider);
    final currentUsername = ref.watch(
      currentUserProvider.select((value) => value.value?.username),
    );
    final username =
        currentUsername ??
        (await ref.watch(currentUserProvider.future))?.username;
    if (username == null) return null;

    // 先尝试从 SP 读取缓存
    final prefs = await SharedPreferences.getInstance();
    final cachedUser = prefs.getString(_cacheUserKey);
    // 切换账号时清除旧缓存
    if (cachedUser != null && cachedUser != username) {
      await _clearCache(prefs);
    }

    final cached = prefs.getString(_cacheKey);
    UserSummary? cachedSummary;
    if (cached != null) {
      try {
        final json = jsonDecode(cached) as Map<String, dynamic>;
        cachedSummary = UserSummary.fromCacheJson(json);
      } catch (_) {
        // 缓存损坏，忽略
      }
    }

    try {
      final summary = await service.getUserSummary(username);
      _saveCache(prefs, summary, username);
      return summary;
    } catch (e) {
      if (cachedSummary != null) return cachedSummary;
      rethrow;
    }
  }

  Future<void> refresh() async {
    final previous = state.value;
    try {
      final service = ref.read(nodeSeekClientProvider);
      final user = ref.read(currentUserProvider).value;
      if (user == null) return;

      final summary = await service.getUserSummary(
        user.username,
        forceRefresh: true,
      );
      final prefs = await SharedPreferences.getInstance();
      _saveCache(prefs, summary, user.username);
      state = AsyncValue.data(summary);
    } catch (e, st) {
      // 刷新失败，保留旧数据并标记错误状态
      if (previous != null) {
        state = AsyncValue<UserSummary?>.error(
          e,
          st,
        ).copyWithPrevious(AsyncValue.data(previous));
      }
    }
  }

  void _saveCache(
    SharedPreferences prefs,
    UserSummary summary,
    String username,
  ) {
    prefs.setString(_cacheKey, jsonEncode(summary.toCacheJson()));
    prefs.setString(_cacheUserKey, username);
  }

  Future<void> clearCache() async {
    final prefs = await SharedPreferences.getInstance();
    await _clearCache(prefs);
  }

  Future<void> _clearCache(SharedPreferences prefs) async {
    await prefs.remove(_cacheKey);
    await prefs.remove(_cacheUserKey);
  }
}

final userSummaryProvider =
    AsyncNotifierProvider<UserSummaryNotifier, UserSummary?>(
      UserSummaryNotifier.new,
    );
