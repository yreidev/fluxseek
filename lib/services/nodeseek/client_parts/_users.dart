part of '../node_seek_client.dart';

/// 用户相关（纯 NodeSeek API）
mixin _UsersMixin on _NodeSeekClientBase {
  /// 获取缓存的用户名
  Future<String?> getUsername() async {
    if (_username != null && _username!.isNotEmpty) return _username;

    final preloadedSync = PreloadedDataService().currentUserSync;
    final preloadedUsername = preloadedSync?['username']?.toString();
    if (preloadedUsername != null && preloadedUsername.isNotEmpty) {
      _username = preloadedUsername;
      await _writeStoredUsername(_username!);
      return _username;
    }

    _username = await _readStoredUsername();
    if (_username != null && _username!.isNotEmpty) return _username;

    try {
      final preloaded = PreloadedDataService();
      final currentUser = await preloaded.getCurrentUser();
      if (currentUser != null && currentUser['username'] != null) {
        _username = currentUser['username'] as String;
        await _writeStoredUsername(_username!);
        return _username;
      }
    } catch (e) {
      debugPrint('[DIO] Failed to get username from preloaded: $e');
    }

    return null;
  }

  /// 获取用户信息
  Future<User> getUser(String username) async {
    final activeRequest = _activeUserRequests[username];
    if (activeRequest != null) return activeRequest;

    late final Future<User> request;
    request = _fetchUser(username).whenComplete(() {
      if (identical(_activeUserRequests[username], request)) {
        _activeUserRequests.remove(username);
      }
    });
    _activeUserRequests[username] = request;
    return request;
  }

  Future<User> getUserByUid(int uid) {
    return NodeSeekService(_dio).getUserByUid(uid);
  }

  Future<UserSummary> getUserSummaryByUid(int uid) {
    return NodeSeekService(_dio).getUserSummaryByUid(uid);
  }

  Future<UserActionResponse> getUserActionsByUid(
    int uid, {
    String? filter,
    int offset = 0,
  }) {
    return NodeSeekService(
      _dio,
    ).getUserActionsByUid(uid, filter: filter, offset: offset);
  }

  Future<User> _fetchUser(String username) async {
    final preloaded = PreloadedDataService().currentUserSync;
    final preloadedUsername = preloaded?['username']?.toString();
    final preloadedId = _asInt(preloaded?['id']);
    if (preloadedUsername == username &&
        preloadedId != null &&
        preloadedId > 0) {
      return getUserByUid(preloadedId);
    }

    final notifierUser = currentUserNotifier.value;
    if (notifierUser?.username == username && notifierUser!.id > 0) {
      return getUserByUid(notifierUser.id);
    }

    throw StateError(
      'NodeSeek user lookup by username requires uid: $username',
    );
  }

  /// 从预加载数据获取当前用户
  Future<User?> getPreloadedCurrentUser() async {
    try {
      final preloaded = PreloadedDataService();
      final currentUserData = await preloaded.getCurrentUser();
      if (currentUserData != null) {
        final user = User.fromJson(currentUserData);
        currentUserNotifier.value = user;
        if (user.username.isNotEmpty) {
          _username = user.username;
          await _writeStoredUsername(_username!);
        }
        return user;
      }
    } catch (e) {
      debugPrint('[NodeSeekClient] getPreloadedCurrentUser failed: $e');
    }
    return null;
  }

  /// 获取当前用户信息
  /// 网络错误时会抛出异常，由调用方决定如何处理
  Future<User?> getCurrentUser() async {
    final preloadedUser = await getPreloadedCurrentUser();
    if (preloadedUser != null) {
      if (preloadedUser.id > 0) {
        try {
          final fullUser = await getUserByUid(preloadedUser.id);
          currentUserNotifier.value = fullUser;
          return fullUser;
        } catch (e) {
          debugPrint(
            '[NodeSeekClient] getCurrentUser detail refresh failed: $e',
          );
        }
      }
      currentUserNotifier.value = preloadedUser;
      return preloadedUser;
    }

    final username = await getUsername();
    if (username == null) return null;
    final user = await getUser(username);
    currentUserNotifier.value = user;
    return user;
  }

  /// 获取用户统计数据（带缓存，按用户名区分）
  Future<UserSummary> getUserSummary(
    String username, {
    bool forceRefresh = false,
  }) async {
    if (!forceRefresh &&
        _cachedUserSummary != null &&
        _cachedUserSummaryUsername == username &&
        _userSummaryCacheTime != null &&
        DateTime.now().difference(_userSummaryCacheTime!) <
            NodeSeekClient._summaryCacheDuration) {
      return _cachedUserSummary!;
    }

    final activeRequest = _activeUserSummaryRequests[username];
    if (activeRequest != null) return activeRequest;

    late final Future<UserSummary> request;
    request = _fetchUserSummary(username).whenComplete(() {
      if (identical(_activeUserSummaryRequests[username], request)) {
        _activeUserSummaryRequests.remove(username);
      }
    });
    _activeUserSummaryRequests[username] = request;
    return request;
  }

  Future<UserSummary> _fetchUserSummary(String username) async {
    final uid = await _resolveUidForUsername(username);
    final summary = uid == null
        ? UserSummary(
            daysVisited: 0,
            postsReadCount: 0,
            likesReceived: 0,
            likesGiven: 0,
            topicCount: 0,
            postCount: 0,
            timeRead: 0,
            bookmarkCount: 0,
          )
        : await getUserSummaryByUid(uid);
    _cachedUserSummary = summary;
    _cachedUserSummaryUsername = username;
    _userSummaryCacheTime = DateTime.now();
    return summary;
  }

  /// 获取用户动态
  Future<UserActionResponse> getUserActions(
    String username, {
    String? filter,
    int offset = 0,
  }) async {
    final uid = await _resolveUidForUsername(username);
    if (uid == null) {
      return UserActionResponse.fromJson({
        'user_actions': <Map<String, dynamic>>[],
      });
    }
    return getUserActionsByUid(uid, filter: filter, offset: offset);
  }

  Future<int?> _resolveUidForUsername(String username) async {
    final cached = _uidForUsername(username);
    if (cached != null) return cached;

    final matches = await NodeSeekService(_dio).searchMembers(username);
    for (final user in matches) {
      if (user.username == username && user.id > 0) {
        return user.id;
      }
    }
    return null;
  }

  int? _uidForUsername(String username) {
    final notifierUser = currentUserNotifier.value;
    if (notifierUser?.username == username && notifierUser!.id > 0) {
      return notifierUser.id;
    }
    final preloaded = PreloadedDataService().currentUserSync;
    if (preloaded?['username']?.toString() == username) {
      final uid = _asInt(preloaded?['id']);
      if (uid != null && uid > 0) return uid;
    }
    return null;
  }

  int? _asInt(Object? value) {
    if (value is int) return value;
    if (value is num) return value.toInt();
    return int.tryParse(value?.toString() ?? '');
  }

  /// 获取用户关注列表
  Future<List<FollowUser>> getFollowing(String username) async {
    final response = await _dio.get('/api/fans/follow');
    final data = response.data;
    if (data is Map && data['success'] == true && data['memberList'] is List) {
      return (data['memberList'] as List)
          .whereType<Map>()
          .map(
            (item) => FollowUser(
              id: _asInt(item['member_id']) ?? 0,
              username: item['member_name']?.toString() ?? '',
              name: item['member_name']?.toString() ?? '',
              avatarTemplate: '/avatar/${item['member_id']}.png',
            ),
          )
          .toList();
    }
    return const [];
  }

  /// 获取用户粉丝列表
  Future<List<FollowUser>> getFollowers(String username) async {
    final response = await _dio.get('/api/fans/fans');
    final data = response.data;
    if (data is Map && data['success'] == true && data['memberList'] is List) {
      return (data['memberList'] as List)
          .whereType<Map>()
          .map(
            (item) => FollowUser(
              id: _asInt(item['member_id']) ?? 0,
              username: item['member_name']?.toString() ?? '',
              name: item['member_name']?.toString() ?? '',
              avatarTemplate: '/avatar/${item['member_id']}.png',
            ),
          )
          .toList();
    }
    return const [];
  }

  /// 关注用户（NodeSeek 使用 uid）
  Future<void> followUser(String username) async {
    final uid = await _resolveUidForUsername(username);
    if (uid == null) {
      throw StateError('NodeSeek follow requires uid, cannot resolve: $username');
    }
    final response = await _dio.post(
      '/api/fans/add',
      data: {'followed_member_id': uid},
    );
    final data = NodeSeekService.asJsonMap(response.data);
    if (data['success'] == false) {
      throw Exception(data['message']?.toString() ?? '关注用户失败');
    }
  }

  /// 取消关注用户（NodeSeek 使用 uid）
  Future<void> unfollowUser(String username) async {
    final uid = await _resolveUidForUsername(username);
    if (uid == null) {
      throw StateError(
        'NodeSeek unfollow requires uid, cannot resolve: $username',
      );
    }
    final response = await _dio.post(
      '/api/fans/del',
      data: {'followed_member_id': uid},
    );
    final data = NodeSeekService.asJsonMap(response.data);
    if (data['success'] == false) {
      throw Exception(data['message']?.toString() ?? '取消关注失败');
    }
  }

  /// 设置用户订阅级别（NodeSeek 无此接口，空操作）
  Future<void> updateUserNotificationLevel(
    String username, {
    required String level,
    String? expiringAt,
  }) async {
    return;
  }

  /// 获取用户浏览历史（NodeSeek 无远端浏览历史接口，返回空列表）
  Future<TopicListResponse> getBrowsingHistory({int page = 0}) async {
    return TopicListResponse(topics: [], moreTopicsUrl: null);
  }

  /// 获取用户个人书签（NodeSeek 收藏列表）
  Future<TopicListResponse> getUserBookmarks({int page = 0}) {
    return NodeSeekService(_dio).getBookmarks(page: page);
  }

  /// 获取用户创建的话题
  Future<TopicListResponse> getUserCreatedTopics({int page = 0}) async {
    var user = currentUserNotifier.value;
    if (user == null || user.id <= 0) {
      user = await getCurrentUser();
    }
    if (user == null || user.id <= 0) {
      throw Exception(S.current.error_notLoggedInNoUsername);
    }
    return NodeSeekService(
      _dio,
    ).getUserCreatedTopicsByUid(user.id, page: page, author: user);
  }
}
