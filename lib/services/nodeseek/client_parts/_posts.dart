part of '../node_seek_client.dart';

/// 帖子相关（纯 NodeSeek API）
mixin _PostsMixin on _NodeSeekClientBase {
  NodeSeekService get _nodeSeekPosts => NodeSeekService(_dio);

  /// 创建回复
  Future<Post> createReply({
    required int topicId,
    required String raw,
    int? replyToPostNumber,
  }) async {
    final response = await _dio.post(
      '/api/content/new-comment',
      data: {'content': raw, 'mode': 'new-comment', 'postId': topicId},
      options: Options(
        contentType: Headers.jsonContentType,
        headers: {
          'Accept': '*/*',
          'X-Requested-With': null,
          'Referer': '${AppConstants.baseUrl}/post-$topicId-1',
          'Origin': AppConstants.baseUrl,
          'Sec-Fetch-Dest': 'empty',
          'Sec-Fetch-Mode': 'cors',
          'Sec-Fetch-Site': 'same-origin',
          'csrf-token': _newNodeSeekContentCsrfToken(),
        },
        extra: {'skipCsrf': true, 'skipWebViewAdapter': true},
      ),
    );
    final respData = _ensureNodeSeekPostSuccess(
      response.data,
      S.current.error_replyFailed,
    );

    final hash = respData['redirectHash']?.toString();
    final postNumber = hash == null
        ? null
        : int.tryParse(hash.replaceFirst('#', ''));
    if (postNumber != null) {
      final stream = await _nodeSeekPosts.getPostsByNumber(
        topicId,
        postNumber: postNumber,
        asc: true,
      );
      final matched = stream.posts
          .where((post) => post.postNumber == postNumber)
          .firstOrNull;
      if (matched != null) return matched;
    }

    final detail = await _nodeSeekPosts.getTopicDetail(topicId);
    final posts = detail?.postStream.posts ?? const <Post>[];
    if (posts.isNotEmpty) return posts.last;
    throw Exception(S.current.error_unknownResponseFormat);
  }

  String _newNodeSeekContentCsrfToken() {
    const chars =
        'ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789';
    final random = Random.secure();
    return String.fromCharCodes(
      List<int>.generate(
        16,
        (_) => chars.codeUnitAt(random.nextInt(chars.length)),
        growable: false,
      ),
    );
  }

  Map<String, dynamic> _ensureNodeSeekPostSuccess(
    Object? rawData,
    String fallbackMessage,
  ) {
    final data = NodeSeekService.asJsonMap(rawData);
    if (data['success'] == false) {
      throw Exception(data['message']?.toString() ?? fallbackMessage);
    }
    return data;
  }

  void _syncCoinFromResponse(Map<String, dynamic> data) {
    final rawCoin = data['coin'];
    final coin = rawCoin is int
        ? rawCoin
        : rawCoin is num
        ? rawCoin.toInt()
        : int.tryParse(rawCoin?.toString() ?? '');
    if (coin == null) return;
    final user = currentUserNotifier.value;
    if (user != null) {
      currentUserNotifier.value = user.copyWith(gamificationScore: coin);
    }
  }

  /// 点赞帖子
  Future<void> likePost(int postId) async {
    final response = await _dio.post(
      '/api/statistics/like',
      data: {'commentId': postId, 'action': 'add'},
    );
    final data = _ensureNodeSeekPostSuccess(response.data, '点赞失败');
    _syncCoinFromResponse(data);
  }

  /// 取消点赞
  ///
  /// 注意：NodeSeek 网页端仅发送 `action: 'add'`，`action: 'remove'` 未在网页前端证实。
  Future<void> unlikePost(int postId) async {
    final response = await _dio.post(
      '/api/statistics/like',
      data: {'commentId': postId, 'action': 'remove'},
    );
    final data = _ensureNodeSeekPostSuccess(response.data, '取消点赞失败');
    _syncCoinFromResponse(data);
  }

  /// 切换踩
  ///
  /// 注意：NodeSeek 网页端仅发送 `action: 'add'`，`action: 'remove'` 未在网页前端证实。
  Future<void> toggleDislike(int postId, {required bool add}) async {
    final response = await _dio.post(
      '/api/statistics/dislike',
      data: {'commentId': postId, 'action': add ? 'add' : 'remove'},
    );
    final data = _ensureNodeSeekPostSuccess(response.data, '操作失败');
    _syncCoinFromResponse(data);
  }

  /// 切换给鸡腿（upvote）
  ///
  /// 注意：NodeSeek 网页端仅发送 `action: 'add'`，`action: 'remove'` 未在网页前端证实。
  Future<void> toggleUpvote(int postId, {required bool add}) async {
    final response = await _dio.post(
      '/api/statistics/upvote',
      data: {'commentId': postId, 'action': add ? 'add' : 'remove'},
    );
    _ensureNodeSeekPostSuccess(response.data, '加鸡腿操作失败');
  }

  /// 获取帖子的回复历史（NodeSeek 无此接口，返回空列表）
  Future<List<Post>> getPostReplyHistory(int postId) async {
    return const [];
  }

  /// 获取帖子的回复列表（NodeSeek 无此接口，返回空列表）
  Future<List<Post>> getPostReplies(int postId, {int after = 1}) async {
    return const [];
  }

  /// 通过话题 ID 和楼层编号获取单个帖子
  Future<Post> getPostByNumber(int topicId, int postNumber) async {
    final stream = await _nodeSeekPosts.getPostsByNumber(
      topicId,
      postNumber: postNumber,
      asc: true,
    );
    final matched = stream.posts
        .where((post) => post.postNumber == postNumber)
        .firstOrNull;
    if (matched != null) return matched;
    _unsupportedNodeSeekFeature('按楼层获取未加载评论');
  }

  /// 获取帖子所有层级回复的 ID 列表（NodeSeek 无此接口，返回空列表）
  Future<List<int>> getPostReplyIds(int postId) async {
    return const [];
  }

  /// 获取单个帖子完整数据（NodeSeek 无按评论 ID 查询接口）
  Future<Post> getPost(int postId) async {
    _unsupportedNodeSeekFeature('按评论 ID 获取评论');
  }

  /// 获取帖子原始内容（NodeSeek 需从 SSR 提取，此处固定返回 null）
  Future<String?> getPostRaw(int postId) async {
    return null;
  }

  /// 更新帖子内容
  ///
  /// NodeSeek 区分楼主帖（`edit-discussion`，可带 title/rank）和普通评论
  /// （`edit-comment`，仅带 content）。通过 [isTopic] 区分：
  /// - [isTopic] = true 时走 `edit-discussion`，需要 [title]（或保持不变）。
  /// - 默认走 `edit-comment`。
  Future<Post> updatePost({
    required int postId,
    required String raw,
    String? editReason,
    bool isTopic = false,
    String? title,
    int? rank,
  }) async {
    final Map<String, dynamic> payload;
    if (isTopic) {
      payload = <String, dynamic>{
        'content': raw,
        'mode': 'edit-discussion',
        'postId': postId,
        'title': ?title,
        'rank': ?rank,
      };
    } else {
      payload = <String, dynamic>{
        'content': raw,
        'mode': 'edit-comment',
        'commentId': postId,
      };
    }
    final response = await _dio.post(
      isTopic ? '/api/content/edit-discussion' : '/api/content/edit-comment',
      data: payload,
    );
    _ensureNodeSeekPostSuccess(
      response.data,
      S.current.error_updatePostFailed,
    );
    // NodeSeek 编辑接口不返回完整评论对象；仅 edit-discussion 时可用 SSR 详情刷新
    // （edit-comment 只有 commentId，无法推导 topicId，绝不能请求 /post-0-1）
    if (isTopic) {
      try {
        final detail = await _nodeSeekPosts.getTopicDetail(postId);
        final matched = detail?.postStream.posts
            .where((p) => p.id == postId || p.postNumber == 1)
            .firstOrNull;
        if (matched != null) return matched;
      } catch (_) {
        // 忽略刷新失败，返回占位对象
      }
    }
    // 占位返回，调用方如需最新内容应重新拉列表
    return Post.fromJson({
      'id': postId,
      'post_number': isTopic ? 1 : 0,
      'raw': raw,
      'cooked': raw,
    });
  }

  /// 添加话题书签（NodeSeek 收藏）
  Future<int> bookmarkTopic(
    int topicId, {
    String? name,
    DateTime? reminderAt,
    int? autoDeletePreference,
  }) async {
    final response = await _dio.post(
      '/api/statistics/collection',
      data: {'postId': topicId, 'action': 'add'},
    );
    _ensureNodeSeekPostSuccess(response.data, '收藏失败');
    return topicId;
  }

  /// 添加帖子书签（NodeSeek 收藏）
  Future<int> bookmarkPost(
    int postId, {
    String? name,
    DateTime? reminderAt,
    int? autoDeletePreference,
  }) async {
    final response = await _dio.post(
      '/api/statistics/collection',
      data: {'postId': postId, 'action': 'add'},
    );
    _ensureNodeSeekPostSuccess(response.data, '收藏失败');
    return postId;
  }

  /// 更新书签（NodeSeek 收藏无备注/提醒元数据，空操作）
  Future<void> updateBookmark(
    int bookmarkId, {
    String? name,
    DateTime? reminderAt,
    int? autoDeletePreference,
  }) async {
    return;
  }

  /// 清除书签提醒（NodeSeek 收藏无提醒功能，空操作）
  Future<void> clearBookmarkReminder(int bookmarkId) async {
    return;
  }

  /// 删除书签（NodeSeek 取消收藏）
  Future<void> deleteBookmark(int bookmarkId) async {
    final response = await _dio.post(
      '/api/statistics/collection',
      data: {'postId': bookmarkId, 'action': 'remove'},
    );
    _ensureNodeSeekPostSuccess(response.data, '取消收藏失败');
  }

  /// 举报帖子（NodeSeek 无公开举报接口）
  Future<void> flagPost(int postId, int flagTypeId, {String? message}) async {
    _unsupportedNodeSeekFeature('举报评论');
  }

  /// 获取可用的举报类型（返回默认列表占位）
  Future<List<FlagType>> getFlagTypes() async {
    return FlagType.defaultTypes;
  }

  /// 接受答案（NodeSeek 无此功能）
  Future<Map<String, dynamic>> acceptAnswer(int postId) async {
    _unsupportedNodeSeekFeature('接受答案');
  }

  /// 取消接受答案（NodeSeek 无此功能）
  Future<void> unacceptAnswer(int postId) async {
    _unsupportedNodeSeekFeature('取消接受答案');
  }

  /// 删除帖子
  ///
  /// [isTopic] 为 true 时删除整个话题（NodeSeek 使用 delete-discussion），
  /// 否则只删除评论/回复（delete-comment）。
  Future<void> deletePost(int postId, {bool isTopic = false}) async {
    final response = isTopic
        ? await _dio.post(
            '/api/content/delete-discussion',
            data: {'mode': 'delete-discussion', 'postId': postId},
          )
        : await _dio.post(
            '/api/content/delete-comment',
            data: {'mode': 'delete-comment', 'commentId': postId},
          );
    _ensureNodeSeekPostSuccess(
      response.data,
      isTopic ? '删除话题失败' : '删除评论失败',
    );
  }

  /// 恢复已删除的帖子（NodeSeek 无此功能）
  Future<void> recoverPost(int postId) async {
    _unsupportedNodeSeekFeature('恢复已删除评论');
  }

  /// 获取隐藏帖子的原始 cooked 内容（NodeSeek 无此功能）
  Future<String> getPostCooked(int postId) async {
    _unsupportedNodeSeekFeature('获取隐藏评论内容');
  }

  /// 追踪链接点击（NodeSeek 无外链点击上报接口，空操作）
  void trackClick({
    required String url,
    required int postId,
    required int topicId,
  }) {}
}
