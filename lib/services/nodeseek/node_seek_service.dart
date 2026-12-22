import 'dart:collection';
import 'dart:convert';
import 'dart:isolate';
import 'dart:math' as math;

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart' hide Category;

import '../../constants.dart';
import '../../models/category.dart';
import '../../models/notification.dart';
import '../../models/search_result.dart';
import '../../models/topic.dart';
import '../../models/user.dart';
import '../../models/user_action.dart';
import '../cf_challenge_service.dart';
import '../network/cookie/cookie_jar_service.dart';
import '../network/interceptors/cf_challenge_interceptor.dart';
import '../network/webview/webview_adapter_settings_service.dart';
import '../preloaded_data_service.dart';
import '../../utils/startup_perf_tracker.dart';
import 'ssr_parser.dart';

class NodeSeekTopicPaging {
  const NodeSeekTopicPaging({
    required this.pageSize,
    required this.pageCount,
    required this.totalPosts,
    this.exactTotalPosts = false,
  });

  final int pageSize;
  final int pageCount;
  final int totalPosts;
  final bool exactTotalPosts;
}

class _CachedTopicDetailPage {
  const _CachedTopicDetailPage({
    required this.data,
    required this.cachedAt,
  });

  final NodeSeekTopicDetailSsrData data;
  final DateTime cachedAt;
}

class NodeSeekService {
  factory NodeSeekService(Dio dio) {
    return _instances[dio] ??= NodeSeekService._(dio);
  }

  NodeSeekService._(this._dio);

  final Dio _dio;
  final Map<int, NodeSeekTopicPaging> _topicPaging = {};
  final Map<int, int> _topicRanks = {};
  final Map<int, int> _topicCacheVersion = {};
  final LinkedHashMap<(int, int), _CachedTopicDetailPage>
  _topicDetailPageCache = LinkedHashMap();
  final Map<(int, int), Future<NodeSeekTopicDetailSsrData?>>
  _inFlightTopicDetailPage = {};
  Future<TopicListResponse?>? _inFlightHomeTopics;

  static final Expando<NodeSeekService> _instances = Expando<NodeSeekService>();
  static bool _sortByVerified = false;
  static bool _nativeSsrBlocked = false;

  /// 当前会话是否因原生通道触发 Cloudflare / 403 而切换到 WebView 兜底。
  @visibleForTesting
  static bool get isNativeSsrBlocked => _nativeSsrBlocked;

  /// 重置原生 SSR 降级标记（登录/登出/手动过盾后重新尝试高速 Cronet 通道）。
  static void resetNativeSsrFallback() {
    _nativeSsrBlocked = false;
  }

  /// SSR 页面长度超过阈值时切到后台 Isolate 解析，避免阻塞 UI 帧。
  static const int isolateParseThreshold = 8192;

  /// 话题详情页短期内存缓存 TTL（25s，支持长按预览 -> 点开秒渲染与回看命中）。
  static const Duration topicDetailCacheTtl = Duration(seconds: 25);
  static const int _maxTopicDetailCacheEntries = 32;

  /// 可在测试中替换的时钟源。
  @visibleForTesting
  static DateTime Function() clock = DateTime.now;

  static final RegExp _slugPostIdRegex = RegExp(r'post-(\d+)');
  static final RegExp _slugPostPageRegex = RegExp(r'post-\d+-(\d+)');
  static final RegExp _searchOrderRegex = RegExp(
    r'\border:(relevance|latest|likes|views|latest_topic)\b',
  );
  static final RegExp _searchCategoryRegex = RegExp(
    r'(?:^|\s)#([a-z0-9-]+)(?=\s|$)',
  );
  static final RegExp _searchHashTagRegex = RegExp(
    r'(?:^|\s)#[a-z0-9:-]+(?=\s|$)',
  );
  static final RegExp _searchFilterRegex = RegExp(
    r'\b(tags|status|before|after|in):\S+',
  );
  static final RegExp _multiWhitespaceRegex = RegExp(r'\s+');

  /// 重置 sortBy cookie 校验缓存（登出或清理 Cookie 后调用）。
  static void resetSortByCache() {
    _sortByVerified = false;
  }

  /// 失效指定话题的所有页缓存与在途请求（回复、编辑、删除、下拉刷新时调用）。
  void invalidateTopicCache(int topicId) {
    _topicCacheVersion[topicId] = (_topicCacheVersion[topicId] ?? 0) + 1;
    _topicDetailPageCache.removeWhere((key, _) => key.$1 == topicId);
    _inFlightTopicDetailPage.removeWhere((key, _) => key.$1 == topicId);
    final existingPaging = _topicPaging[topicId];
    if (existingPaging != null && existingPaging.exactTotalPosts) {
      _topicPaging[topicId] = NodeSeekTopicPaging(
        pageSize: existingPaging.pageSize,
        pageCount: existingPaging.pageCount,
        totalPosts: existingPaging.totalPosts,
        exactTotalPosts: false,
      );
    }
  }

  /// 通过评论 ID 失效包含该评论的话题缓存（如 edit-comment / delete-comment 无 topicId）。
  void invalidateTopicCacheByCommentId(int commentId) {
    final affectedTopicIds = <int>{};
    for (final entry in _topicDetailPageCache.entries) {
      final posts = entry.value.data.detail.postStream.posts;
      if (posts.any((post) => post.id == commentId)) {
        affectedTopicIds.add(entry.key.$1);
      }
    }
    if (affectedTopicIds.isEmpty) {
      clearTopicCache();
      return;
    }
    for (final topicId in affectedTopicIds) {
      invalidateTopicCache(topicId);
    }
  }

  /// 清空全部话题详情页缓存（登出等场景调用）。
  void clearTopicCache() {
    for (final key in _topicDetailPageCache.keys) {
      _topicCacheVersion[key.$1] = (_topicCacheVersion[key.$1] ?? 0) + 1;
    }
    for (final key in _inFlightTopicDetailPage.keys) {
      _topicCacheVersion[key.$1] = (_topicCacheVersion[key.$1] ?? 0) + 1;
    }
    _topicDetailPageCache.clear();
    _inFlightTopicDetailPage.clear();
    _topicPaging.clear();
  }

  static Future<NodeSeekSsrData?> _parseSsrHtmlAsync(String html) {
    if (html.length <= isolateParseThreshold) {
      return Future.value(parseNodeSeekSsrHtml(html));
    }
    return Isolate.run(() => parseNodeSeekSsrHtml(html));
  }

  static Future<NodeSeekTopicDetailSsrData?> _parseTopicDetailSsrHtmlAsync(
    String html,
  ) {
    if (html.length <= isolateParseThreshold) {
      return Future.value(parseNodeSeekTopicDetailSsrHtml(html));
    }
    return Isolate.run(() => parseNodeSeekTopicDetailSsrHtml(html));
  }

  static const staticCategoryData = <Map<String, dynamic>>[
    {'key': 'daily', 'cn_text': '日常', 'icon': 'tea'},
    {'key': 'tech', 'cn_text': '技术', 'icon': 'formula'},
    {'key': 'info', 'cn_text': '情报', 'icon': 'receiver'},
    {'key': 'review', 'cn_text': '测评', 'icon': 'dashboard-one'},
    {'key': 'trade', 'cn_text': '交易', 'icon': 'dollar'},
    {'key': 'carpool', 'cn_text': '拼车', 'icon': 'car'},
    {'key': 'promotion', 'cn_text': '推广', 'icon': 'hold-interface'},
    {'key': 'life', 'cn_text': '生活', 'icon': 'oval-love-two'},
    {'key': 'dev', 'cn_text': 'Dev', 'icon': 'terminal'},
    {'key': 'photo-share', 'cn_text': '贴图', 'icon': 'pic-one'},
    {'key': 'expose', 'cn_text': '曝光', 'icon': 'face-recognition'},
    {'key': 'inside', 'cn_text': '内版', 'icon': 'open-one'},
    {'key': 'meaningless', 'cn_text': '无意义', 'icon': 'texture'},
    {'key': 'sandbox', 'cn_text': '沙盒', 'icon': 'experiment'},
  ];

  static Map<String, dynamic> asJsonMap(Object? rawData) {
    final data = rawData is String ? _tryDecodeJson(rawData) : rawData;
    if (data is Map) return data.cast<String, dynamic>();
    return const <String, dynamic>{};
  }

  static Object? _tryDecodeJson(String raw) {
    try {
      return jsonDecode(raw);
    } catch (_) {
      return null;
    }
  }

  static Category categoryFromJson(Map<String, dynamic> json, int index) {
    final key = json['key']?.toString() ?? '';
    final isAdminOnly = json['adminOnly'] == true || json['adminOnly'] == 1;
    return Category(
      id: index + 2,
      name: json['cn_text']?.toString() ?? key,
      color: '64748B',
      textColor: 'FFFFFF',
      slug: key,
      description: json['description']?.toString(),
      icon: json['icon']?.toString(),
      readRestricted: isAdminOnly,
      permission: isAdminOnly ? 3 : 0,
    );
  }

  static List<Category> staticCategories() {
    return [
      for (var i = 0; i < staticCategoryData.length; i++)
        categoryFromJson(staticCategoryData[i], i),
    ];
  }

  /// 判断原生直连（Cronet/IO）返回的 SSR 响应是否可直接采用，
  /// 若触发 Cloudflare 挑战、403/429/503 或缺少 NodeSeek SSR 标记则交由 WebView 兜底。
  @visibleForTesting
  static bool isUsableNativeSsrResponse(
    Response<dynamic> response, {
    bool acceptNotFound = false,
  }) {
    final status = response.statusCode ?? 0;
    if (acceptNotFound && status == 404) {
      return !CfChallengeInterceptor.isCfChallengeResponse(response);
    }
    if (status < 200 || status >= 400) return false;
    if (CfChallengeInterceptor.isCfChallengeResponse(response)) return false;

    final raw = response.data;
    final html = raw is String ? raw : raw?.toString() ?? '';
    if (html.length < 64) return false;
    if (CfChallengeService.isCfChallenge(html)) return false;
    if (status >= 200 && status < 300) {
      return html.contains('temp-script') ||
          html.contains('post-list') ||
          html.contains('__config__') ||
          html.contains('nodeseek');
    }
    return true;
  }

  static bool _isHomeSsrPath(String path) =>
      path == '/' || path.isEmpty || path == AppConstants.baseUrl;

  Future<Response<dynamic>> _requestSsr(
    String path, {
    required bool acceptNotFound,
    required bool forceWebView,
    required bool skipWebView,
  }) {
    return _dio.get(
      path,
      options: Options(
        responseType: ResponseType.plain,
        validateStatus: (status) {
          if (status == null) return false;
          if (status >= 200 && status < 400) return true;
          if (acceptNotFound && status == 404) return true;
          return false;
        },
        headers: {
          'Accept':
              'text/html,application/xhtml+xml,application/xml;q=0.9,*/*;q=0.8',
          'X-Requested-With': null,
        },
        extra: {
          if (AppConstants.skipCsrfForHomeRequest) 'skipCsrf': true,
          'skipCfChallenge': true,
          if (forceWebView) 'forceWebViewAdapter': true,
          if (skipWebView) 'skipWebViewAdapter': true,
          if (skipWebView) 'isSilent': true,
        },
      ),
    );
  }

  Future<Response<dynamic>> getSsrResponse(
    String path, {
    bool acceptNotFound = false,
  }) async {
    final isHome = _isHomeSsrPath(path);
    final preferWebViewDirectly =
        _nativeSsrBlocked || WebViewAdapterSettingsService.instance.enabled;

    if (!preferWebViewDirectly) {
      try {
        final nativeResp = await _requestSsr(
          path,
          acceptNotFound: acceptNotFound,
          forceWebView: false,
          skipWebView: true,
        );
        if (isUsableNativeSsrResponse(
          nativeResp,
          acceptNotFound: acceptNotFound,
        )) {
          if (isHome) {
            StartupPerfTracker.mark('home_html_received', tag: 'native');
          }
          return nativeResp;
        }
        debugPrint(
          '[NodeSeek] Native SSR response unusable (status=${nativeResp.statusCode}), falling back to WebView for $path',
        );
        _nativeSsrBlocked = true;
      } on DioException catch (e) {
        final status = e.response?.statusCode;
        final isBlockOrChallenge =
            status == 403 ||
            status == 429 ||
            status == 503 ||
            CfChallengeInterceptor.isCfChallengeResponse(e.response) ||
            CfChallengeService.isCfChallenge(e.response?.data);
        if (!isBlockOrChallenge) {
          // 非风控类错误（如离线超时/DNS 失败）不误标为 native 被盾，直接抛给上层
          rethrow;
        }
        debugPrint(
          '[NodeSeek] Native SSR blocked (status=$status), switching to WebView fallback for $path',
        );
        _nativeSsrBlocked = true;
      }
    }

    final webViewResp = await _requestSsr(
      path,
      acceptNotFound: acceptNotFound,
      forceWebView: true,
      skipWebView: false,
    );
    if (isHome) {
      StartupPerfTracker.mark('home_html_received', tag: 'webview');
    }
    return webViewResp;
  }

  Future<TopicListResponse?> getSsrTopics(String path) async {
    if (_isHomeSsrPath(path)) {
      final inFlight = _inFlightHomeTopics;
      if (inFlight != null) {
        return inFlight;
      }
      final future = _fetchSsrTopics(path, hydratePreloaded: true);
      _inFlightHomeTopics = future;
      try {
        return await future;
      } finally {
        if (identical(_inFlightHomeTopics, future)) {
          _inFlightHomeTopics = null;
        }
      }
    }
    return _fetchSsrTopics(path, hydratePreloaded: false);
  }

  Future<TopicListResponse?> _fetchSsrTopics(
    String path, {
    required bool hydratePreloaded,
  }) async {
    // 确保每次拉取列表前 sortBy cookie 为 postTime（按发帖时间排序，从新到旧）
    await _ensureSortByPostTime();
    final response = await getSsrResponse(path);
    final data = response.data;
    final html = data is String ? data : data?.toString() ?? '';
    final ssr = await _parseSsrHtmlAsync(html);
    if (hydratePreloaded && ssr != null) {
      PreloadedDataService().hydrateFromSsrData(
        ssr,
        rawHtml: html,
        storeInitialTopicList: false,
      );
    }
    return ssr?.topicListResponse;
  }

  /// 确保 sortBy cookie 为 postTime。NodeSeek SSR 读取该 cookie 决定返回顺序：
  /// - replyTime：按最后回复时间（默认）
  /// - postTime：按发帖时间（新帖优先）
  Future<void> _ensureSortByPostTime() async {
    if (_sortByVerified) return;
    final jar = CookieJarService();
    if (!jar.isInitialized) return;
    try {
      final current = await jar.getCookieValue('sortBy');
      if (current == 'postTime') {
        _sortByVerified = true;
        return;
      }
      await jar.setCookie(
        'sortBy',
        'postTime',
        url: AppConstants.baseUrl,
        path: '/',
        secure: true,
      );
      _sortByVerified = true;
    } catch (e) {
      debugPrint('[NodeSeek] set sortBy cookie failed: $e');
    }
  }

  Future<TopicListResponse> getLatestTopics({
    int page = 0,
    String? order,
    bool? ascending,
  }) async {
    if (page == 0 && order == null && ascending == null) {
      final preloadedList = PreloadedDataService().getInitialTopicListSync();
      if (preloadedList != null) return preloadedList;
    }

    final ssrList = await getSsrTopics(page > 0 ? '/page-${page + 1}' : '/');
    return ssrList ?? TopicListResponse(topics: [], moreTopicsUrl: null);
  }

  Future<TopicListResponse> getFilteredTopics({
    int? categoryId,
    String? categorySlug,
    List<String>? tags,
    String? period,
    int page = 0,
    String? order,
    bool? ascending,
  }) async {
    if (categorySlug != null &&
        tags == null &&
        period == null &&
        order == null &&
        ascending == null) {
      final path = page > 0
          ? '/categories/$categorySlug/page-${page + 1}'
          : '/categories/$categorySlug';
      final ssrList = await getSsrTopics(path);
      return ssrList ?? TopicListResponse(topics: [], moreTopicsUrl: null);
    }

    if (categoryId == null &&
        categorySlug == null &&
        tags == null &&
        period == null) {
      return getLatestTopics(page: page, order: order, ascending: ascending);
    }

    return TopicListResponse(topics: [], moreTopicsUrl: null);
  }

  /// 获取话题主贴的 HTML 内容（仅请求第 1 页并写入共享详情缓存，不阻塞末页请求）。
  Future<String?> getTopicFirstPostCooked(int topicId) async {
    final firstPage = await _getTopicDetailPage(topicId, page: 1);
    return firstPage?.detail.postStream.posts.firstOrNull?.cooked;
  }

  Future<TopicDetail?> getTopicDetail(
    int id, {
    int? page,
    bool forceRefresh = false,
  }) async {
    if (forceRefresh) {
      invalidateTopicCache(id);
    }
    final firstPage = await _getTopicDetailPage(
      id,
      page: page,
      forceRefresh: forceRefresh,
    );
    if (firstPage == null) return null;

    final posts = firstPage.detail.postStream.posts;
    final pageCount = firstPage.pageCount < 1 ? 1 : firstPage.pageCount;
    final pageSize = firstPage.commentPerPage > 0
        ? firstPage.commentPerPage
        : 10;
    final maxLoadedPostNumber = _maxPostNumber(posts);
    final isLastPage = firstPage.page >= pageCount;
    final existingPaging = _topicPaging[id];

    int totalPosts;
    bool exactTotalPosts;
    if (isLastPage) {
      totalPosts = math.max(maxLoadedPostNumber, posts.length);
      if (totalPosts == 0) {
        totalPosts = pageCount * pageSize;
      }
      exactTotalPosts = true;
    } else if (existingPaging != null &&
        existingPaging.exactTotalPosts &&
        existingPaging.pageCount == pageCount) {
      totalPosts = math.max(maxLoadedPostNumber, existingPaging.totalPosts);
      exactTotalPosts = true;
    } else {
      // 首屏绝不串行阻塞等待 lastPage；用 max(_maxPostNumber, pageCount * pageSize)
      // 立即返回，待用户翻到末页时再惰性修正精确总楼层数。
      totalPosts = math.max(maxLoadedPostNumber, pageCount * pageSize);
      if (totalPosts < posts.length) {
        totalPosts = posts.length;
      }
      exactTotalPosts = false;
    }

    _topicPaging[id] = NodeSeekTopicPaging(
      pageSize: pageSize,
      pageCount: pageCount,
      totalPosts: totalPosts,
      exactTotalPosts: exactTotalPosts,
    );

    return firstPage.detail.copyWith(
      postsCount: totalPosts,
      postStream: PostStream(
        posts: posts,
        stream: _buildStream(id, posts, totalPosts),
      ),
    );
  }

  Future<TopicDetail> getTopicDetailBySlug(String slug) async {
    final match = _slugPostIdRegex.firstMatch(slug);
    final id = match == null ? int.tryParse(slug) : int.tryParse(match[1]!);
    if (id != null) {
      final pageMatch = _slugPostPageRegex.firstMatch(slug);
      final page = pageMatch == null ? null : int.tryParse(pageMatch[1]!);
      final detail = await getTopicDetail(id, page: page);
      if (detail != null) return detail;
    }
    throw Exception('NodeSeek topic not found: $slug');
  }

  int? cachedTopicRank(int topicId) => _topicRanks[topicId];

  int pageForPostNumber(int topicId, int postNumber) {
    final paging = _topicPaging[topicId];
    final pageSize = paging?.pageSize ?? 10;
    final safePostNumber = postNumber < 1 ? 1 : postNumber;
    return ((safePostNumber - 1) ~/ pageSize) + 1;
  }

  Future<PostStream> getPostsByNumber(
    int topicId, {
    required int postNumber,
    required bool asc,
  }) async {
    final paging = _topicPaging[topicId];
    final pageSize = paging?.pageSize ?? 10;
    final pageCount = paging?.pageCount ?? 1;
    final currentPage = ((postNumber - 1) ~/ pageSize) + 1;
    final targetPage = asc ? currentPage + 1 : currentPage - 1;
    if (targetPage < 1 || targetPage > pageCount) {
      return PostStream(posts: const [], stream: const []);
    }

    final ssrPage = await _getTopicDetailPage(topicId, page: targetPage);
    final posts = ssrPage?.detail.postStream.posts ?? const <Post>[];
    final maxLoadedPostNumber = _maxPostNumber(posts);
    final effectivePageCount = (ssrPage?.pageCount ?? pageCount) < 1
        ? 1
        : (ssrPage?.pageCount ?? pageCount);
    final reachedLastPage = ssrPage != null && targetPage >= effectivePageCount;

    final int totalPosts;
    final bool exactTotalPosts;
    if (reachedLastPage && maxLoadedPostNumber > 0) {
      // 抵达末页时用真实最大楼层号惰性收口总楼层数。
      totalPosts = math.max(maxLoadedPostNumber, posts.length);
      exactTotalPosts = true;
    } else {
      totalPosts = math.max(paging?.totalPosts ?? 0, maxLoadedPostNumber);
      exactTotalPosts =
          paging?.exactTotalPosts == true &&
          paging?.pageCount == effectivePageCount;
    }

    if (ssrPage != null && totalPosts > 0) {
      _topicPaging[topicId] = NodeSeekTopicPaging(
        pageSize: ssrPage.commentPerPage > 0
            ? ssrPage.commentPerPage
            : pageSize,
        pageCount: effectivePageCount,
        totalPosts: totalPosts,
        exactTotalPosts: exactTotalPosts,
      );
    }

    return PostStream(
      posts: posts,
      stream: _buildStream(topicId, posts, totalPosts),
    );
  }

  Future<List<Category>> getCategories() async {
    final preloaded = PreloadedDataService();
    if (!preloaded.isLoaded) return staticCategories();

    final preloadedCategories = await preloaded.getCategories();
    if (preloadedCategories != null && preloadedCategories.isNotEmpty) {
      return preloadedCategories;
    }

    final response = await _dio.post('/api/content/list-categories');
    final data = asJsonMap(response.data);
    if (data['success'] == false) {
      throw Exception(data['message']?.toString() ?? '获取分类列表失败');
    }
    final categories = data['data'];
    if (categories is! List) return const [];

    return [
      for (var i = 0; i < categories.length; i++)
        if (categories[i] is Map)
          categoryFromJson((categories[i] as Map).cast<String, dynamic>(), i),
    ];
  }

  Future<String?> categorySlug(int categoryId) async {
    final categories = await getCategories();
    for (final category in categories) {
      if (category.id == categoryId) return category.slug;
    }
    return null;
  }

  Future<TopicListResponse> getBookmarks({int page = 0}) async {
    final response = await _dio.get(
      '/api/statistics/list-collection',
      queryParameters: {'page': page + 1},
    );
    final data = asJsonMap(response.data);
    if (data['success'] == false) {
      debugPrint('[NodeSeek] list-collection failed: ${data['message']}');
      return TopicListResponse(topics: [], moreTopicsUrl: null);
    }
    final collections = data['collections'];
    final topics = <Map<String, dynamic>>[];
    final users = <Map<String, dynamic>>[];
    final seenUserIds = <int>{};
    if (collections is List) {
      for (final item in collections) {
        if (item is! Map) continue;
        final raw = item.cast<String, dynamic>();
        final postId = int.tryParse(item['post_id']?.toString() ?? '');
        if (postId == null) continue;
        final userId =
            _asInt(raw['member_id']) ??
            _asInt(raw['uid']) ??
            _asInt(raw['user_id']) ??
            _asInt(raw['author_id']);
        final username =
            raw['member_name']?.toString() ??
            raw['username']?.toString() ??
            raw['user_name']?.toString() ??
            raw['author_name']?.toString();
        if (userId != null && userId > 0 && seenUserIds.add(userId)) {
          users.add({
            'id': userId,
            'username': username ?? 'user$userId',
            'avatar_template':
                raw['avatar_template']?.toString() ?? '/avatar/$userId.png',
          });
        }
        topics.add({
          'id': postId,
          'title': item['title']?.toString() ?? '',
          'slug': 'post-$postId',
          'posts_count': 1,
          'reply_count': 0,
          'views': 0,
          'like_count': 0,
          'category_id': 0,
          'pinned': false,
          'visible': item['rank'] != 255,
          'closed': false,
          'archived': false,
          'tags': <String>[],
          'posters': userId != null && userId > 0
              ? <Map<String, dynamic>>[
                  {
                    'user_id': userId,
                    'description': 'Original Poster',
                    'extras': 'latest',
                  },
                ]
              : <Map<String, dynamic>>[],
          'last_poster_username': username,
        });
      }
    }
    final moreUrl = topics.length >= 15
        ? '/api/statistics/list-collection?page=${page + 2}'
        : null;
    return TopicListResponse.fromJson({
      'users': users,
      'topic_list': {'topics': topics, 'more_topics_url': moreUrl},
    });
  }

  Future<TopicListResponse> getUserCreatedTopicsByUid(
    int uid, {
    int page = 0,
    User? author,
  }) async {
    final effectiveAuthor = author ?? await getUserByUid(uid);
    final actions = await _getUserDiscussions(uid, page: page + 1);
    final topics = actions
        .map((action) {
          final topicId = _asInt(action['topic_id']) ?? 0;
          final createdAt = action['created_at']?.toString();
          return {
            'id': topicId,
            'title': action['title']?.toString() ?? '',
            'slug': 'post-$topicId',
            'posts_count': 1,
            'reply_count': 0,
            'views': 0,
            'like_count': 0,
            'category_id': action['category_id'] ?? 0,
            'pinned': false,
            'visible': true,
            'closed': false,
            'archived': false,
            'tags': <String>[],
            'created_at': createdAt,
            'last_posted_at': createdAt,
            'last_poster_username': effectiveAuthor.username,
            'posters': [
              {
                'user_id': effectiveAuthor.id,
                'description': 'Original Poster',
                'extras': 'latest',
              },
            ],
          };
        })
        .where((topic) => (topic['id'] as int) > 0)
        .toList();

    final moreUrl = topics.length >= 15
        ? '/api/content/list-discussions?uid=$uid&page=${page + 2}'
        : null;
    return TopicListResponse.fromJson({
      'users': [
        {
          'id': effectiveAuthor.id,
          'username': effectiveAuthor.username,
          'avatar_template':
              effectiveAuthor.avatarTemplate ??
              '/avatar/${effectiveAuthor.id}.png',
        },
      ],
      'topic_list': {'topics': topics, 'more_topics_url': moreUrl},
    });
  }

  Future<SearchResult> search({required String query, int page = 1}) async {
    final parsed = _parseSearchQuery(query);
    if (parsed.term.isEmpty) {
      return _emptySearchResult(query);
    }

    final path = Uri(
      path: '/search',
      queryParameters: {
        'q': parsed.term,
        if (parsed.categorySlug != null) 'category': parsed.categorySlug!,
        if (page > 1) 'page': '$page',
      },
    ).toString();
    final response = await getSsrResponse(path);
    final html = response.data is String
        ? response.data as String
        : response.data?.toString() ?? '';

    final postResults = _isExternalSearchRedirect(response)
        ? _emptySearchResult(parsed.term)
        : parseNodeSeekSearchHtml(html, term: parsed.term);
    if (_isExternalSearchRedirect(response)) {
      debugPrint('[NodeSeek] search redirected to external engine: $path');
    }
    if (page > 1) return postResults;

    final memberResults = await searchMembers(parsed.term);
    return SearchResult.fromJson({
      'posts': postResults.posts
          .map((post) => _searchPostToJson(post))
          .toList(),
      'topics': postResults.posts
          .map((post) => post.topic)
          .whereType<SearchTopic>()
          .map(_searchTopicToJson)
          .toList(),
      'users': memberResults.map(_searchUserToJson).toList(),
      'grouped_search_result': {
        'term': parsed.term,
        'more_full_page_results': postResults.hasMorePosts,
        'more_posts': false,
        'more_users': false,
        'more_categories': false,
      },
    });
  }

  Future<List<SearchUser>> searchMembers(String query) async {
    final term = query.trim();
    if (term.isEmpty) return const [];

    final data = await _getNodeSeekJson(
      '/api/account/find/${Uri.encodeComponent(term)}',
    );
    final users = data['success'] == false
        ? const <SearchUser>[]
        : _asMapList(data['memberList'])
              .map((raw) {
                final id = _asInt(raw['member_id']) ?? _asInt(raw['id']) ?? 0;
                final username =
                    raw['member_name']?.toString() ??
                    raw['username']?.toString() ??
                    '';
                return SearchUser(
                  id: id,
                  username: username,
                  name: username,
                  avatarTemplate: '/avatar/$id.png',
                );
              })
              .where((user) => user.id > 0 && user.username.isNotEmpty)
              .toList();

    if (data['success'] == false) {
      debugPrint('[NodeSeek] account/find failed: ${data['message']}');
    }

    if (users.isNotEmpty) return users;

    final uid = int.tryParse(term);
    if (uid != null && data['success'] != false) {
      try {
        final user = await getUserByUid(uid);
        return [
          SearchUser(
            id: user.id,
            username: user.username,
            name: user.name,
            avatarTemplate: user.avatarTemplate ?? '/avatar/${user.id}.png',
          ),
        ];
      } catch (e) {
        debugPrint('[NodeSeek] uid search failed: $e');
      }
    }

    return const [];
  }

  Future<User> getUserByUid(int uid) async {
    final detail = await _getUserDetail(uid);
    final resolvedUid = _asInt(detail['member_id']) ?? uid;
    final username = detail['member_name']?.toString() ?? 'user$resolvedUid';
    final bio = detail['bio']?.toString();
    return User(
      id: resolvedUid,
      username: username,
      name: username,
      avatarTemplate: '/avatar/$resolvedUid.png',
      trustLevel: _asInt(detail['rank']) ?? 0,
      bio: bio,
      bioRaw: bio,
      createdAt: DateTime.tryParse(detail['created_at']?.toString() ?? ''),
      canFollow: false,
      isFollowed: detail['followed'] == true || detail['followed'] == 1,
      totalFollowers: _asInt(detail['fans']),
      totalFollowing: _asInt(detail['follows']),
      canSendPrivateMessages: false,
      canSendPrivateMessageToUser: false,
      gamificationScore: _asInt(detail['coin']),
    );
  }

  Future<UserSummary> getUserSummaryByUid(int uid) async {
    final detail = await _getUserDetail(uid);
    final createdAt = DateTime.tryParse(detail['created_at']?.toString() ?? '');
    final joinDays = createdAt == null
        ? 0
        : DateTime.now()
              .difference(createdAt.toLocal())
              .inDays
              .clamp(0, 1 << 31)
              .toInt();
    return UserSummary(
      daysVisited: joinDays,
      postsReadCount: 0,
      likesReceived: _asInt(detail['coin']) ?? 0,
      likesGiven: 0,
      topicCount: _asInt(detail['nPost']) ?? 0,
      postCount: _asInt(detail['nComment']) ?? 0,
      timeRead: 0,
      bookmarkCount: _asInt(detail['collectionCount']) ?? 0,
    );
  }

  Future<UserActionResponse> getUserActionsByUid(
    int uid, {
    String? filter,
    int offset = 0,
  }) async {
    final page = offset ~/ 15 + 1;
    final actions = <Map<String, dynamic>>[];
    final wantsTopics = filter == null || filter.contains('4');
    final wantsComments = filter == null || filter.contains('5');

    if (wantsTopics) {
      actions.addAll(await _getUserDiscussions(uid, page: page));
    }
    if (wantsComments) {
      actions.addAll(await _getUserComments(uid, page: page));
    }

    return UserActionResponse.fromJson({'user_actions': actions});
  }

  Future<List<Map<String, dynamic>>> _getUserDiscussions(
    int uid, {
    required int page,
  }) async {
    final data = await _getNodeSeekJson(
      '/api/content/list-discussions',
      queryParameters: {'uid': uid, 'page': page},
    );
    if (data['success'] == false) {
      debugPrint('[NodeSeek] list-discussions failed: ${data['message']}');
      return const [];
    }

    return _asMapList(data['discussions'])
        .map((raw) {
          final topicId = _asInt(raw['post_id']) ?? _asInt(raw['id']) ?? 0;
          return {
            'action_type': UserActionType.newTopic,
            'topic_id': topicId,
            'title': raw['title']?.toString() ?? '',
            'slug': 'post-$topicId',
            'post_number': 1,
            'created_at':
                raw['created_at']?.toString() ?? raw['time']?.toString(),
            'excerpt': raw['summary']?.toString() ?? raw['text']?.toString(),
          };
        })
        .where((item) => (item['topic_id'] as int) > 0)
        .toList();
  }

  Future<List<Map<String, dynamic>>> _getUserComments(
    int uid, {
    required int page,
  }) async {
    final data = await _getNodeSeekJson(
      '/api/content/list-comments',
      queryParameters: {'uid': uid, 'page': page},
    );
    if (data['success'] == false) {
      debugPrint('[NodeSeek] list-comments failed: ${data['message']}');
      return const [];
    }

    return _asMapList(data['comments'])
        .map((raw) {
          final topicId = _asInt(raw['post_id']) ?? _asInt(raw['id']) ?? 0;
          final floor = _asInt(raw['floor_id']) ?? _asInt(raw['floor']);
          return {
            'action_type': UserActionType.reply,
            'topic_id': topicId,
            'title': raw['title']?.toString() ?? '',
            'slug': 'post-$topicId',
            'post_number': floor,
            'created_at':
                raw['created_at']?.toString() ?? raw['time']?.toString(),
            'excerpt':
                raw['text']?.toString() ??
                raw['content']?.toString() ??
                raw['markdown']?.toString(),
          };
        })
        .where((item) => (item['topic_id'] as int) > 0)
        .toList();
  }

  Future<Map<String, dynamic>> _getNodeSeekJson(
    String path, {
    Map<String, dynamic>? queryParameters,
  }) async {
    final response = await _dio.get(
      path,
      queryParameters: queryParameters,
      options: Options(
        headers: {
          'Accept': 'application/json, text/javascript, */*; q=0.01',
          'X-Requested-With': 'XMLHttpRequest',
        },
        extra: {
          'forceWebViewAdapter': true,
          'skipCfChallenge': true,
          'isSilent': true,
        },
      ),
    );
    return asJsonMap(response.data);
  }

  Future<NotificationListResponse> getRecentNotifications() async {
    // 并行获取 reply-to-me 和 at-me 两个频道
    final results = await Future.wait([
      _dio.get(
        '/api/notification/reply-to-me/list',
        options: Options(
          headers: {
            'Accept': 'application/json, text/javascript, */*; q=0.01',
            'X-Requested-With': 'XMLHttpRequest',
          },
          extra: {
            'forceWebViewAdapter': true,
            'skipCfChallenge': true,
            'isSilent': true,
          },
        ),
      ).catchError((e) {
        debugPrint('[NodeSeek] reply-to-me/list failed: $e');
        return Response(
          requestOptions: RequestOptions(),
          data: <String, dynamic>{'success': false, 'data': <dynamic>[]},
        );
      }),
      _dio.get(
        '/api/notification/at-me/list',
        options: Options(
          headers: {
            'Accept': 'application/json, text/javascript, */*; q=0.01',
            'X-Requested-With': 'XMLHttpRequest',
          },
          extra: {
            'forceWebViewAdapter': true,
            'skipCfChallenge': true,
            'isSilent': true,
          },
        ),
      ).catchError((e) {
        debugPrint('[NodeSeek] at-me/list failed: $e');
        return Response(
          requestOptions: RequestOptions(),
          data: <String, dynamic>{'success': false, 'data': <dynamic>[]},
        );
      }),
    ]);

    final replyData = asJsonMap(results[0].data);
    final atMeData = asJsonMap(results[1].data);

    // 合并两个频道的原始通知 JSON
    final replyItems = _buildNotificationJsonList(
      replyData,
      notificationType: NotificationType.replied,
    );
    final atMeItems = _buildNotificationJsonList(
      atMeData,
      notificationType: NotificationType.mentioned,
    );

    final allItems = [...replyItems, ...atMeItems];
    // 按 created_at 降序排序
    allItems.sort((a, b) {
      final aTime = a['created_at']?.toString() ?? '';
      final bTime = b['created_at']?.toString() ?? '';
      return bTime.compareTo(aTime);
    });

    return NotificationListResponse.fromJson({
      'notifications': allItems,
      'total_rows_notifications': allItems.length,
      'seen_notification_id': 0,
    });
  }

  int? _currentUserUid() {
    final current = PreloadedDataService().currentUserSync;
    final id = _asInt(current?['id']) ?? _asInt(current?['member_id']);
    return (id != null && id > 0) ? id : null;
  }

  Future<Map<String, dynamic>> _getUserDetail(int uid) async {
    // 查自己传 readme+signature+phone；查他人仅传 readme=1（带 signature=1 会 500）
    final isSelf = _currentUserUid() == uid;
    final data = await _getNodeSeekJson(
      '/api/account/getInfo/$uid',
      queryParameters: isSelf
          ? const {'readme': 1, 'signature': 1, 'phone': 1}
          : const {'readme': 1},
    );
    final detail = data['detail'];
    if (detail is Map) {
      final map = Map<String, dynamic>.from(detail);
      if (map.containsKey('isAdmin')) {
        map['isAdmin'] = map['isAdmin'] == true || map['isAdmin'] == 1;
      }
      return map;
    }
    throw Exception('NodeSeek user not found: $uid');
  }

  _ParsedSearchQuery _parseSearchQuery(String query) {
    var term = query.replaceAll(_searchOrderRegex, ' ');
    String? categorySlug;
    final categoryMatch = _searchCategoryRegex.firstMatch(term);
    if (categoryMatch != null) {
      categorySlug = categoryMatch.group(1);
    }
    term = term
        .replaceAll(_searchHashTagRegex, ' ')
        .replaceAll(_searchFilterRegex, ' ')
        .replaceAll(_multiWhitespaceRegex, ' ')
        .trim();
    return _ParsedSearchQuery(term: term, categorySlug: categorySlug);
  }

  SearchResult _emptySearchResult(String term) => SearchResult.fromJson({
    'posts': <Map<String, dynamic>>[],
    'topics': <Map<String, dynamic>>[],
    'users': <Map<String, dynamic>>[],
    'grouped_search_result': {'term': term},
  });

  bool _isExternalSearchRedirect(Response<dynamic> response) {
    final status = response.statusCode ?? 0;
    final location = response.headers.value('location') ?? '';
    final realHost = response.realUri.host.toLowerCase();
    final realPath = response.realUri.path.toLowerCase();
    final redirected = status >= 300 && status < 400;
    return (redirected && location.contains('google.')) ||
        realHost.contains('google.') ||
        (realHost.contains('google') && realPath.contains('/search'));
  }

  Map<String, dynamic> _searchPostToJson(SearchPost post) => {
    'id': post.id,
    'topic_id': post.topic?.id,
    'username': post.username,
    'avatar_template': post.avatarTemplate,
    'created_at': post.createdAt.toIso8601String(),
    'like_count': post.likeCount,
    'blurb': post.blurb,
    'post_number': post.postNumber,
    'topic_title_headline': post.topicTitleHeadline,
  };

  Map<String, dynamic> _searchTopicToJson(SearchTopic topic) => {
    'id': topic.id,
    'title': topic.title,
    'slug': topic.slug,
    'category_id': topic.categoryId,
    'tags': topic.tags.map((tag) => tag.name).toList(),
    'posts_count': topic.postsCount,
    'views': topic.views,
    'closed': topic.closed,
    'archived': topic.archived,
  };

  Map<String, dynamic> _searchUserToJson(SearchUser user) => {
    'id': user.id,
    'username': user.username,
    'name': user.name,
    'avatar_template': user.avatarTemplate,
  };

  Future<NotificationListResponse> getNotifications({int? offset}) async {
    if (offset != null && offset > 0) {
      return NotificationListResponse.fromJson({
        'notifications': <Map<String, dynamic>>[],
        'total_rows_notifications': 0,
        'seen_notification_id': 0,
      });
    }
    return getRecentNotifications();
  }

  Future<void> markAllNotificationsRead() async {
    // 使用新版 API：三个频道全部标记已读
    await Future.wait([
      _dio.post(
        '/api/notification/reply-to-me/markViewed',
        queryParameters: {'all': 'true'},
      ),
      _dio.post(
        '/api/notification/at-me/markViewed',
        queryParameters: {'all': 'true'},
      ),
      _dio.post(
        '/api/notification/message/markViewed',
        queryParameters: {'all': 'true'},
      ),
    ].map((f) => f.catchError((e) {
      debugPrint('[NodeSeek] markAllNotificationsRead partial failure: $e');
      return Response(requestOptions: RequestOptions());
    })));
  }

  Future<void> markNotificationRead(
    int id, {
    NotificationType? notificationType,
  }) async {
    // 网页端按频道区分端点，且均传递通知 item.id
    final isAtMe = notificationType == NotificationType.mentioned;
    final response = await _dio.post(
      isAtMe
          ? '/api/notification/at-me/markViewed'
          : '/api/notification/reply-to-me/markViewed',
      data: isAtMe
          ? {
              'atMe': [id],
            }
          : {
              'replys': [id],
            },
    );
    final data = asJsonMap(response.data);
    if (data['success'] == false) {
      throw Exception(data['message']?.toString() ?? '标记通知已读失败');
    }
  }

  Future<NodeSeekTopicDetailSsrData?> _getTopicDetailPage(
    int id, {
    int? page,
    bool forceRefresh = false,
  }) async {
    final effectivePage = page == null || page < 1 ? 1 : page;
    final cacheKey = (id, effectivePage);

    if (!forceRefresh) {
      final cached = _topicDetailPageCache[cacheKey];
      if (cached != null) {
        if (clock().difference(cached.cachedAt) < topicDetailCacheTtl) {
          // 命中 LRU：移到队尾
          _topicDetailPageCache.remove(cacheKey);
          _topicDetailPageCache[cacheKey] = cached;
          _topicRanks[id] = cached.data.rank;
          return cached.data;
        }
        _topicDetailPageCache.remove(cacheKey);
      }

      final inFlight = _inFlightTopicDetailPage[cacheKey];
      if (inFlight != null) {
        return inFlight;
      }
    } else {
      _topicDetailPageCache.remove(cacheKey);
    }

    final cacheVersion = _topicCacheVersion[id] ?? 0;
    late final Future<NodeSeekTopicDetailSsrData?> future;
    future = _fetchTopicDetailPageFromNetwork(id, effectivePage, cacheVersion)
        .whenComplete(() {
          if (identical(_inFlightTopicDetailPage[cacheKey], future)) {
            _inFlightTopicDetailPage.remove(cacheKey);
          }
        });
    _inFlightTopicDetailPage[cacheKey] = future;
    return future;
  }

  Future<NodeSeekTopicDetailSsrData?> _fetchTopicDetailPageFromNetwork(
    int id,
    int effectivePage,
    int cacheVersion,
  ) async {
    final response = await getSsrResponse(
      '/post-$id-$effectivePage',
      acceptNotFound: true,
    );
    final data = response.data;
    final html = data is String ? data : data?.toString() ?? '';
    final parsed = await _parseTopicDetailSsrHtmlAsync(html);
    if (parsed != null) {
      _topicRanks[id] = parsed.rank;
      if ((_topicCacheVersion[id] ?? 0) == cacheVersion) {
        final cacheKey = (id, effectivePage);
        _topicDetailPageCache.remove(cacheKey);
        _topicDetailPageCache[cacheKey] = _CachedTopicDetailPage(
          data: parsed,
          cachedAt: clock(),
        );
        while (_topicDetailPageCache.length > _maxTopicDetailCacheEntries) {
          _topicDetailPageCache.remove(_topicDetailPageCache.keys.first);
        }
      }
      return parsed;
    }

    if (response.statusCode == 404 && html.contains('本帖需要注册用户才能查看')) {
      throw Exception('本帖需要注册用户才能查看，请先登录 NodeSeek 后再访问。');
    }
    if (response.statusCode == 404) {
      throw Exception('内容不存在或已被删除。');
    }
    return null;
  }

  int _syntheticPostId(int topicId, int postNumber) {
    return -((topicId * 1000000) + postNumber);
  }

  int _maxPostNumber(List<Post> posts) {
    var maxPostNumber = 0;
    for (final post in posts) {
      if (post.postNumber > maxPostNumber) {
        maxPostNumber = post.postNumber;
      }
    }
    return maxPostNumber;
  }

  int? _asInt(Object? value) {
    if (value is int) return value;
    if (value is num) return value.toInt();
    return int.tryParse(value?.toString() ?? '');
  }

  List<Map<String, dynamic>> _asMapList(Object? value) {
    if (value is! List) return const [];
    return [
      for (final item in value)
        if (item is Map) item.cast<String, dynamic>(),
    ];
  }

  List<int> _buildStream(int topicId, List<Post> loadedPosts, int totalPosts) {
    final postIdByNumber = <int, int>{
      for (final post in loadedPosts) post.postNumber: post.id,
    };
    return [
      for (var postNumber = 1; postNumber <= totalPosts; postNumber++)
        postIdByNumber[postNumber] ?? _syntheticPostId(topicId, postNumber),
    ];
  }

  List<Map<String, dynamic>> _buildNotificationJsonList(
    Map<String, dynamic> json, {
    NotificationType notificationType = NotificationType.mentioned,
  }) {
    final rawItems = json['data'];
    final notifications = <Map<String, dynamic>>[];
    if (rawItems is List) {
      for (final item in rawItems) {
        if (item is! Map) continue;
        final map = item.cast<String, dynamic>();
        final notificationId = int.tryParse(map['id']?.toString() ?? '');
        final commentId = int.tryParse(map['comment_id']?.toString() ?? '');
        final topicId = int.tryParse(map['post_id']?.toString() ?? '');
        final commenterId = int.tryParse(map['commenter_id']?.toString() ?? '');
        notifications.add({
          'id': notificationId ?? commentId ?? 0,
          'user_id': commenterId ?? 0,
          'notification_type': notificationType.id,
          'read': map['viewed'] == 1 || map['viewed'] == true,
          'high_priority': false,
          'created_at': map['created_at']?.toString(),
          'post_number': int.tryParse(map['floor_id']?.toString() ?? ''),
          'topic_id': topicId,
          'slug': topicId == null ? null : 'post-$topicId',
          'fancy_title': map['title']?.toString(),
          'data': {
            'display_username': map['commenter_name']?.toString(),
            'topic_title': map['title']?.toString(),
          },
        });
      }
    }
    return notifications;
  }
}

class _ParsedSearchQuery {
  const _ParsedSearchQuery({required this.term, required this.categorySlug});

  final String term;
  final String? categorySlug;
}
