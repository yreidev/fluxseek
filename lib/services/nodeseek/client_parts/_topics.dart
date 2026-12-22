part of '../node_seek_client.dart';

/// 话题相关
mixin _TopicsMixin on _NodeSeekClientBase {
  NodeSeekService get _nodeSeekTopics => NodeSeekService(_dio);

  /// 按 topic_ids 获取话题（对齐网页版 loadBefore 请求）
  Future<TopicListResponse> getTopicsByIds(List<int> topicIds) async {
    return TopicListResponse(topics: [], moreTopicsUrl: null);
  }

  Future<TopicListResponse> getLatestTopics({
    int page = 0,
    String? order,
    bool? ascending,
  }) async {
    if (page == 0 && order == null && ascending == null) {
      final preloadedList = await PreloadedDataService().getInitialTopicList();
      if (preloadedList != null) {
        return preloadedList;
      }
    }

    return _nodeSeekTopics.getLatestTopics(
      page: page,
      order: order,
      ascending: ascending,
    );
  }

  /// 获取话题列表（支持分类和标签筛选）
  Future<TopicListResponse> getFilteredTopics({
    required String filter,
    int? categoryId,
    String? categorySlug,
    String? parentCategorySlug,
    List<String>? tags,
    String? period,
    int page = 0,
    String? order,
    bool? ascending,
  }) async {
    return _nodeSeekTopics.getFilteredTopics(
      categoryId: categoryId,
      categorySlug: categorySlug,
      tags: tags,
      period: period,
      page: page,
      order: order,
      ascending: ascending,
    );
  }

  Future<TopicListResponse> getNewTopics({
    int page = 0,
    String? order,
    bool? ascending,
  }) async {
    return TopicListResponse(topics: [], moreTopicsUrl: null);
  }

  Future<TopicListResponse> getUnreadTopics({
    int page = 0,
    String? order,
    bool? ascending,
  }) async {
    return TopicListResponse(topics: [], moreTopicsUrl: null);
  }

  Future<TopicListResponse> getUnseenTopics({
    int page = 0,
    String? order,
    bool? ascending,
  }) async {
    return TopicListResponse(topics: [], moreTopicsUrl: null);
  }

  Future<TopicListResponse> getHotTopics({
    int page = 0,
    String? order,
    bool? ascending,
  }) async {
    return TopicListResponse(topics: [], moreTopicsUrl: null);
  }

  /// 获取话题详情
  Future<TopicDetail> getTopicDetail(
    int id, {
    int? postNumber,
    bool trackVisit = false,
    String? filter,
    String? usernameFilters,
    bool filterTopLevelReplies = false,
    bool forceRefresh = false,
  }) async {
    final page = postNumber == null
        ? null
        : _nodeSeekTopics.pageForPostNumber(id, postNumber);
    final detail = await _nodeSeekTopics.getTopicDetail(
      id,
      page: page,
      forceRefresh: forceRefresh,
    );
    if (detail != null) return detail;
    throw Exception('NodeSeek topic not found: $id');
  }

  /// 失效指定话题的详情缓存
  void invalidateTopicCache(int topicId) {
    _nodeSeekTopics.invalidateTopicCache(topicId);
  }

  /// 通过 slug 获取话题详情（返回真实的 topic ID）
  Future<TopicDetail> getTopicDetailBySlug(
    String slug, {
    int? postNumber,
    bool trackVisit = false,
  }) async {
    return _nodeSeekTopics.getTopicDetailBySlug(slug);
  }

  /// 批量获取帖子内容
  Future<PostStream> getPosts(int topicId, List<int> postIds) async {
    return PostStream(posts: const [], stream: postIds);
  }

  /// 按帖子编号获取帖子
  Future<PostStream> getPostsByNumber(
    int topicId, {
    required int postNumber,
    required bool asc,
  }) async {
    return _nodeSeekTopics.getPostsByNumber(
      topicId,
      postNumber: postNumber,
      asc: asc,
    );
  }

  Future<TopicListResponse> getTopTopics() async {
    return TopicListResponse(topics: [], moreTopicsUrl: null);
  }

  Future<TopicListResponse> getCategoryTopics(String categorySlug) async {
    return _nodeSeekTopics.getFilteredTopics(categorySlug: categorySlug);
  }

  /// 创建话题
  ///
  /// [rank] 阅读权限：`0` 公开、`1..N` 等级限制、`255` 私有（默认 `0`）。
  Future<int> createTopic({
    required String title,
    required String raw,
    required int categoryId,
    List<String>? tags,
    int? rank,
  }) async {
    final effectiveRank = rank ?? 0;
    if (effectiveRank < 0 || effectiveRank > 255) {
      throw ArgumentError.value(
        effectiveRank,
        'rank',
        'must be 0, 1..N, or 255',
      );
    }
    final categorySlug = await _nodeSeekTopics.categorySlug(categoryId);
    if (categorySlug == null || categorySlug.isEmpty) {
      throw Exception('NodeSeek category not found: $categoryId');
    }
    final response = await _dio.post(
      '/api/content/new-discussion',
      data: {
        'content': raw,
        'mode': 'new-discussion',
        'title': title,
        'category': categorySlug,
        'rank': effectiveRank,
      },
    );
    final data = NodeSeekService.asJsonMap(response.data);
    if (data['success'] == false) {
      throw Exception(
        data['message']?.toString() ?? S.current.error_createTopicFailed,
      );
    }
    final redirect = data['redirect']?.toString();
    final match = redirect == null
        ? null
        : RegExp(r'/post-(\d+)').firstMatch(redirect);
    final postId = match == null ? null : int.tryParse(match[1]!);
    if (postId != null) return postId;
    throw Exception(S.current.error_unknownResponseFormat);
  }

  /// 忽略新话题
  Future<void> dismissNewTopics({int? categoryId}) async {
    return;
  }

  /// 忽略未读话题
  Future<void> dismissUnreadTopics({int? categoryId}) async {
    return;
  }

  /// 设置话题订阅级别
  Future<void> setTopicNotificationLevel(
    int topicId,
    TopicNotificationLevel level,
  ) async {
    return;
  }

  /// 更新话题元数据
  Future<void> updateTopic({
    required int topicId,
    String? title,
    int? categoryId,
    List<String>? tags,
  }) async {
    _unsupportedNodeSeekFeature('单独更新话题元数据');
  }

  /// 获取话题 AI 摘要
  Future<TopicSummary?> getTopicSummary(
    int topicId, {
    bool skipAgeCheck = false,
  }) async {
    return null;
  }

  /// 获取话题主贴的 HTML 内容（轻量请求，仅拉取第 1 页并写入共享详情缓存）
  Future<String?> getTopicFirstPostCooked(int topicId) {
    return _nodeSeekTopics.getTopicFirstPostCooked(topicId);
  }
}
