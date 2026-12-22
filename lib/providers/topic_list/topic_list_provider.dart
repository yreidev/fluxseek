import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../../models/topic.dart';
import '../../services/home_feed_cache.dart';
import '../../services/preloaded_data_service.dart';
import '../../services/nodeseek/node_seek_client.dart';
import '../../utils/pagination_helper.dart';
import '../../utils/startup_perf_tracker.dart';
import '../core_providers.dart';
import '../category_provider.dart';
import '../theme_provider.dart' show sharedPreferencesProvider;
import 'filter_provider.dart';
import 'sort_provider.dart';
import 'tab_state_provider.dart';

/// 话题列表 Notifier (支持分页、静默刷新、冷启 SWR 快照和筛选)
class TopicListNotifier extends AsyncNotifier<List<Topic>> {
  TopicListNotifier(this._categoryId);

  final int? _categoryId;

  int _page = 0;
  bool _hasMore = true;
  bool _isLoadMoreFailed = false;
  bool get hasMore => _hasMore;
  bool get isLoadMoreFailed => _isLoadMoreFailed;

  /// 单次进程生命周期内只用磁盘 SWR 缓存兜底一次冷启首屏；
  /// 之后的手动刷新、下拉刷新或显式 invalidate 一律走实时网络。
  static bool _coldStartDiskCacheConsumed = false;

  static void resetColdStartCacheState() {
    _coldStartDiskCacheConsumed = false;
  }

  /// 分页助手
  static final _paginationHelper = PaginationHelpers.forTopics<Topic>(
    keyExtractor: (topic) => topic.id,
  );

  SharedPreferences? _tryReadPrefs() {
    try {
      return ref.read(sharedPreferencesProvider);
    } catch (_) {
      return null;
    }
  }

  void _persistHomeSnapshotIfApplicable(
    TopicListResponse response, {
    required TopicListFilter filter,
    required TopicFilterParams filterParams,
    required String? orderParam,
  }) {
    if (_categoryId != null ||
        filter != TopicListFilter.latest ||
        filterParams.isNotEmpty ||
        orderParam != null ||
        response.topics.isEmpty) {
      return;
    }
    final prefs = _tryReadPrefs();
    if (prefs == null) return;
    unawaited(HomeFeedCache.writeTopics(prefs, response));
  }

  @override
  FutureOr<List<Topic>> build() {
    // 所有参数使用 ref.read（不建立依赖），
    // 由 UI 层在参数变化时主动 invalidate provider
    final currentFilter = ref.read(topicFilterProvider);
    final tags = ref.read(tabTagsProvider(_categoryId));
    final filter = _buildFilterParams(tags);
    final sortOrder = ref.read(topicSortOrderProvider);
    final sortAscending = ref.read(topicSortAscendingProvider);

    _page = 0;
    _hasMore = true;
    _isLoadMoreFailed = false;

    // 获取排序 API 参数
    final orderParam = sortOrder.apiValue;
    final ascendingParam = orderParam != null ? sortAscending : null;

    final isDefaultHomeFeed =
        _categoryId == null &&
        currentFilter == TopicListFilter.latest &&
        filter.isEmpty &&
        orderParam == null;

    // 1. 优先同步使用已就绪的内存预加载数据
    if (isDefaultHomeFeed) {
      final preloadedService = PreloadedDataService();
      final preloadedData = preloadedService.getInitialTopicListSync();
      if (preloadedData != null) {
        final result = _paginationHelper.processRefresh(
          PaginationResult(
            items: preloadedData.topics,
            moreUrl: preloadedData.moreTopicsUrl,
          ),
        );
        _hasMore = result.hasMore;
        _coldStartDiskCacheConsumed = true;
        _persistHomeSnapshotIfApplicable(
          preloadedData,
          filter: currentFilter,
          filterParams: filter,
          orderParam: orderParam,
        );
        StartupPerfTracker.mark('home_fresh_painted');
        return result.items;
      }

      // 2. 冷启 SWR 快照：从内存化 SharedPreferences 同步读出上次首页列表，
      //    第 1 帧直接上屏真实帖子，同时后台静默刷新最新列表无感替换。
      if (!_coldStartDiskCacheConsumed) {
        final prefs = _tryReadPrefs();
        final cached = prefs == null ? null : HomeFeedCache.readTopics(prefs);
        if (cached != null && cached.topics.isNotEmpty) {
          _coldStartDiskCacheConsumed = true;
          final result = _paginationHelper.processRefresh(
            PaginationResult(
              items: cached.topics,
              moreUrl: cached.moreTopicsUrl,
            ),
          );
          _hasMore = result.hasMore;
          StartupPerfTracker.mark('home_swr_painted');
          Future.microtask(_silentRefreshColdStartCache);
          return result.items;
        }
      }
    }

    return _buildFromNetwork(
      currentFilter: currentFilter,
      filter: filter,
      orderParam: orderParam,
      ascendingParam: ascendingParam,
      isDefaultHomeFeed: isDefaultHomeFeed,
    );
  }

  Future<void> _silentRefreshColdStartCache() async {
    if (!ref.mounted) return;
    final service = ref.read(nodeSeekClientProvider);
    final filterParams = _currentFilterParams();
    final (order, ascending) = _currentSortParams();
    final filter = _currentFilter;
    try {
      StartupPerfTracker.mark('home_network_start');
      final response = await _fetchTopics(
        service,
        filter,
        0,
        filterParams,
        order: order,
        ascending: ascending,
      );
      if (!ref.mounted) return;
      // 如果用户在后台刷新期间切换了筛选/排序，忽略过期冷启结果
      if (_currentFilter != filter ||
          _currentFilterParams().isNotEmpty != filterParams.isNotEmpty) {
        return;
      }
      _page = 0;
      _isLoadMoreFailed = false;
      final result = _paginationHelper.processRefresh(
        PaginationResult(
          items: response.topics,
          moreUrl: response.moreTopicsUrl,
        ),
      );
      _hasMore = result.hasMore;
      _persistHomeSnapshotIfApplicable(
        response,
        filter: filter,
        filterParams: filterParams,
        orderParam: order,
      );
      state = AsyncValue.data(result.items);
      StartupPerfTracker.mark('home_fresh_painted');
    } catch (e) {
      debugPrint('[TopicList] 冷启静默刷新失败（保留本地缓存展示）: $e');
    }
  }

  Future<List<Topic>> _buildFromNetwork({
    required TopicListFilter currentFilter,
    required TopicFilterParams filter,
    required String? orderParam,
    required bool? ascendingParam,
    required bool isDefaultHomeFeed,
  }) async {
    if (isDefaultHomeFeed) {
      StartupPerfTracker.mark('home_network_start');
      final preloadedService = PreloadedDataService();
      if (preloadedService.hasInitialTopicList || preloadedService.isLoading) {
        final asyncPreloaded = await preloadedService.getInitialTopicList();
        if (asyncPreloaded != null && asyncPreloaded.topics.isNotEmpty) {
          final result = _paginationHelper.processRefresh(
            PaginationResult(
              items: asyncPreloaded.topics,
              moreUrl: asyncPreloaded.moreTopicsUrl,
            ),
          );
          _hasMore = result.hasMore;
          _coldStartDiskCacheConsumed = true;
          _persistHomeSnapshotIfApplicable(
            asyncPreloaded,
            filter: currentFilter,
            filterParams: filter,
            orderParam: orderParam,
          );
          StartupPerfTracker.mark('home_fresh_painted');
          return result.items;
        }
      }
    }

    // 走正常异步网络流程
    final service = ref.read(nodeSeekClientProvider);
    final response = await _fetchTopics(
      service,
      currentFilter,
      0,
      filter,
      order: orderParam,
      ascending: ascendingParam,
    );

    final result = _paginationHelper.processRefresh(
      PaginationResult(items: response.topics, moreUrl: response.moreTopicsUrl),
    );
    _hasMore = result.hasMore;
    if (isDefaultHomeFeed) {
      _coldStartDiskCacheConsumed = true;
      _persistHomeSnapshotIfApplicable(
        response,
        filter: currentFilter,
        filterParams: filter,
        orderParam: orderParam,
      );
      StartupPerfTracker.mark('home_fresh_painted');
    }
    return result.items;
  }

  Future<TopicListResponse> _fetchTopics(
    NodeSeekClient service,
    TopicListFilter filter,
    int page,
    TopicFilterParams filterParams, {
    String? order,
    bool? ascending,
  }) {
    // 如果有筛选条件，使用 getFilteredTopics
    if (filterParams.isNotEmpty) {
      final filterName = _getFilterName(filter);
      return service.getFilteredTopics(
        filter: filterName,
        categoryId: filterParams.categoryId,
        categorySlug: filterParams.categorySlug,
        parentCategorySlug: filterParams.parentCategorySlug,
        tags: filterParams.tags.isNotEmpty ? filterParams.tags : null,
        period: filter.period,
        page: page,
        order: order,
        ascending: ascending,
      );
    }

    // 无筛选条件，使用原有方法
    switch (filter) {
      case TopicListFilter.latest:
        return service.getLatestTopics(
          page: page,
          order: order,
          ascending: ascending,
        );
      case TopicListFilter.newTopics:
        return service.getNewTopics(
          page: page,
          order: order,
          ascending: ascending,
        );
      case TopicListFilter.unread:
        return service.getUnreadTopics(
          page: page,
          order: order,
          ascending: ascending,
        );
      case TopicListFilter.unseen:
        return service.getUnseenTopics(
          page: page,
          order: order,
          ascending: ascending,
        );
      case TopicListFilter.top:
        return service.getTopTopics();
      case TopicListFilter.hot:
        return service.getHotTopics(
          page: page,
          order: order,
          ascending: ascending,
        );
    }
  }

  String _getFilterName(TopicListFilter filter) => filter.filterName;

  /// 根据分类 ID 和标签构建筛选参数
  TopicFilterParams _buildFilterParams(List<String> tags) {
    if (_categoryId == null && tags.isEmpty) {
      return const TopicFilterParams();
    }
    if (_categoryId != null) {
      final categoryMap = ref.read(categoryMapProvider).value ?? {};
      final category = categoryMap[_categoryId];
      String? parentSlug;
      if (category?.parentCategoryId != null) {
        parentSlug = categoryMap[category!.parentCategoryId]?.slug;
      }
      return TopicFilterParams(
        categoryId: _categoryId,
        categorySlug: category?.slug,
        categoryName: category?.name,
        parentCategorySlug: parentSlug,
        tags: tags,
      );
    }
    return TopicFilterParams(tags: tags);
  }

  /// 获取当前筛选参数（供非 build 方法使用）
  TopicFilterParams _currentFilterParams() {
    return _buildFilterParams(ref.read(tabTagsProvider(_categoryId)));
  }

  /// 获取当前筛选模式
  TopicListFilter get _currentFilter => ref.read(topicFilterProvider);

  /// 获取当前排序参数
  (String?, bool?) _currentSortParams() {
    final sortOrder = ref.read(topicSortOrderProvider);
    final orderParam = sortOrder.apiValue;
    final ascendingParam = orderParam != null
        ? ref.read(topicSortAscendingProvider)
        : null;
    return (orderParam, ascendingParam);
  }

  /// 刷新列表
  Future<void> refresh() async {
    state = const AsyncValue.loading();
    state = await AsyncValue.guard(() async {
      _page = 0;
      _hasMore = true;
      _isLoadMoreFailed = false;
      final service = ref.read(nodeSeekClientProvider);
      final filterParams = _currentFilterParams();
      final (order, ascending) = _currentSortParams();
      final response = await _fetchTopics(
        service,
        _currentFilter,
        0,
        filterParams,
        order: order,
        ascending: ascending,
      );

      final result = _paginationHelper.processRefresh(
        PaginationResult(
          items: response.topics,
          moreUrl: response.moreTopicsUrl,
        ),
      );
      _hasMore = result.hasMore;
      _persistHomeSnapshotIfApplicable(
        response,
        filter: _currentFilter,
        filterParams: filterParams,
        orderParam: order,
      );
      return result.items;
    });
  }

  /// 静默刷新
  Future<void> silentRefresh() async {
    final service = ref.read(nodeSeekClientProvider);
    final filterParams = _currentFilterParams();
    final (order, ascending) = _currentSortParams();
    final filter = _currentFilter;
    try {
      final response = await _fetchTopics(
        service,
        filter,
        0,
        filterParams,
        order: order,
        ascending: ascending,
      );
      _page = 0;
      _isLoadMoreFailed = false;

      final result = _paginationHelper.processRefresh(
        PaginationResult(
          items: response.topics,
          moreUrl: response.moreTopicsUrl,
        ),
      );
      _hasMore = result.hasMore;
      _persistHomeSnapshotIfApplicable(
        response,
        filter: filter,
        filterParams: filterParams,
        orderParam: order,
      );
      if (ref.mounted) {
        state = AsyncValue.data(result.items);
      }
    } catch (e) {
      debugPrint('Silent refresh failed: $e');
    }
  }

  /// 按 topic_ids 加载并插入到列表顶部（对齐网页版 loadBefore）
  ///
  /// 1. NodeSeek 当前没有批量按 ID 刷新接口，服务层会返回空列表
  /// 2. 从当前列表中移除同 ID 旧数据（处理"更新的话题"）
  /// 3. 将 API 返回的话题全部插入列表顶部
  ///
  /// 返回实际被插入到顶部的 topic IDs（用于 UI 高亮）
  Future<List<int>> loadBefore(List<int> topicIds) async {
    if (topicIds.isEmpty) return [];
    final currentTopics = state.value;
    if (currentTopics == null) return [];

    try {
      final service = ref.read(nodeSeekClientProvider);
      final response = await service.getTopicsByIds(topicIds);
      final newTopics = response.topics;
      if (newTopics.isEmpty) return [];

      // 移除列表中已存在的同 ID 话题（刷新重复项，与网页版 removeValuesFromArray 一致）
      final newTopicIds = newTopics.map((t) => t.id).toSet();
      final remaining = currentTopics
          .where((t) => !newTopicIds.contains(t.id))
          .toList();
      // 将新话题全部插入列表顶部
      state = AsyncValue.data([...newTopics, ...remaining]);
      return newTopics.map((t) => t.id).toList();
    } catch (e) {
      debugPrint('[TopicList] loadBefore 失败: $e');
      return [];
    }
  }

  /// 加载更多
  Future<void> loadMore() async {
    if (_isLoadMoreFailed) return; // 失败后需手动重试
    if (!_hasMore || state.isLoading) return;

    // ignore: invalid_use_of_internal_member
    state = const AsyncLoading<List<Topic>>().copyWithPrevious(state);

    final result = await AsyncValue.guard(() async {
      final currentTopics = state.requireValue;
      final nextPage = _page + 1;

      final service = ref.read(nodeSeekClientProvider);
      final filterParams = _currentFilterParams();
      final (order, ascending) = _currentSortParams();
      final response = await _fetchTopics(
        service,
        _currentFilter,
        nextPage,
        filterParams,
        order: order,
        ascending: ascending,
      );

      final currentState = PaginationState(items: currentTopics);
      final paginationResult = _paginationHelper.processLoadMore(
        currentState,
        PaginationResult(
          items: response.topics,
          moreUrl: response.moreTopicsUrl,
        ),
      );

      _hasMore = paginationResult.hasMore;
      if (paginationResult.items.length > currentTopics.length) {
        _page = nextPage;
      } else {
        _hasMore = false;
      }
      return paginationResult.items;
    });
    if (result.hasError) {
      _isLoadMoreFailed = true;
      state = AsyncValue.data(state.requireValue);
    } else {
      state = result;
    }
  }

  /// 手动重试加载更多
  void retryLoadMore() {
    _isLoadMoreFailed = false;
    loadMore();
  }

  /// 刷新单条话题状态
  Future<void> refreshTopic(int topicId) async {
    final currentTopics = state.value;
    if (currentTopics == null) return;

    final existingIndex = currentTopics.indexWhere((t) => t.id == topicId);
    if (existingIndex == -1) {
      return;
    }
    final existingTopic = currentTopics[existingIndex];

    try {
      final service = ref.read(nodeSeekClientProvider);
      final detail = await service.getTopicDetail(topicId);
      final categoryChanged =
          detail.categoryId.toString() != existingTopic.categoryId;

      final updatedTopic = Topic(
        id: detail.id,
        title: detail.title,
        slug: detail.slug,
        categoryId: detail.categoryId.toString(),
        postsCount: detail.postsCount,
        replyCount: detail.postsCount > 0 ? detail.postsCount - 1 : 0,
        views: existingTopic.views,
        likeCount: existingTopic.likeCount,
        lastPostedAt: existingTopic.lastPostedAt,
        pinned: existingTopic.pinned,
        categorySlug: categoryChanged ? null : existingTopic.categorySlug,
        categoryName: categoryChanged ? null : existingTopic.categoryName,
        tags: detail.tags ?? existingTopic.tags,
        posters: existingTopic.posters,
        unseen: false,
        unread: 0,
        lastReadPostNumber: detail.postsCount,
        highestPostNumber: detail.postsCount,
        lastPosterUsername: detail.postStream.posts.isNotEmpty
            ? detail.postStream.posts.last.username
            : existingTopic.lastPosterUsername,
      );

      final newList = currentTopics.map((t) {
        return t.id == topicId ? updatedTopic : t;
      }).toList();

      state = AsyncValue.data(newList);
    } catch (e) {
      debugPrint('[TopicList] 刷新话题 $topicId 失败: $e');
    }
  }

  /// 忽略全部（新话题或未读话题）
  Future<void> dismissAll() async {
    final service = ref.read(nodeSeekClientProvider);
    final filter = _currentFilter;
    if (filter == TopicListFilter.newTopics) {
      await service.dismissNewTopics(categoryId: _categoryId);
    } else if (filter == TopicListFilter.unread) {
      await service.dismissUnreadTopics(categoryId: _categoryId);
    }
    state = const AsyncValue.data([]);
    _hasMore = false;
  }

  void updateSeen(int topicId, int highestSeen) {
    final topics = state.value;
    if (topics == null) return;

    final index = topics.indexWhere((t) => t.id == topicId);
    if (index == -1) return;

    final topic = topics[index];
    final currentRead = topic.lastReadPostNumber ?? 0;

    if (highestSeen <= currentRead) return;

    final newUnread = (topic.highestPostNumber - highestSeen).clamp(
      0,
      topic.highestPostNumber,
    );

    final updated = Topic(
      id: topic.id,
      title: topic.title,
      slug: topic.slug,
      postsCount: topic.postsCount,
      replyCount: topic.replyCount,
      views: topic.views,
      likeCount: topic.likeCount,
      excerpt: topic.excerpt,
      createdAt: topic.createdAt,
      lastPostedAt: topic.lastPostedAt,
      lastPosterUsername: topic.lastPosterUsername,
      categoryId: topic.categoryId,
      categorySlug: topic.categorySlug,
      categoryName: topic.categoryName,
      pinned: topic.pinned,
      visible: topic.visible,
      closed: topic.closed,
      archived: topic.archived,
      tags: topic.tags,
      posters: topic.posters,
      unseen: false,
      unread: newUnread,
      newPosts: 0,
      lastReadPostNumber: highestSeen,
      highestPostNumber: topic.highestPostNumber,
    );

    final newList = [...topics];
    newList[index] = updated;
    state = AsyncValue.data(newList);
  }
}

final topicListProvider =
    AsyncNotifierProvider.family<TopicListNotifier, List<Topic>, int?>(
      TopicListNotifier.new,
    );

/// 热门话题 Provider
final topTopicsProvider = FutureProvider<TopicListResponse>((ref) async {
  final service = ref.watch(nodeSeekClientProvider);
  return service.getTopTopics();
});
