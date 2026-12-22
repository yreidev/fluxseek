import 'dart:async';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fluxseek/models/category.dart';
import 'package:fluxseek/models/topic.dart';
import 'package:fluxseek/providers/category_provider.dart';
import 'package:fluxseek/providers/core_providers.dart';
import 'package:fluxseek/providers/theme_provider.dart'
    show sharedPreferencesProvider;
import 'package:fluxseek/providers/topic_list/topic_list_provider.dart';
import 'package:fluxseek/services/home_feed_cache.dart';
import 'package:fluxseek/services/network/adapters/webview_http_adapter.dart';
import 'package:fluxseek/services/nodeseek/node_seek_client.dart';
import 'package:fluxseek/services/nodeseek/node_seek_service.dart';
import 'package:fluxseek/services/preloaded_data_service.dart';
import 'package:fluxseek/utils/startup_perf_tracker.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _FakeNodeSeekClient implements NodeSeekClient {
  _FakeNodeSeekClient({required this.onGetLatestTopics});

  final Future<TopicListResponse> Function({int page}) onGetLatestTopics;

  @override
  Future<TopicListResponse> getLatestTopics({
    int page = 0,
    String? order,
    bool? ascending,
  }) => onGetLatestTopics(page: page);

  @override
  Future<List<Category>> getCategories() =>
      Future.value(NodeSeekService.staticCategories());

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _RoutingMockAdapter implements HttpClientAdapter {
  _RoutingMockAdapter(this.handler);

  final FutureOr<ResponseBody> Function(RequestOptions options) handler;
  final List<RequestOptions> requests = [];

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    requests.add(options);
    return handler(options);
  }

  @override
  void close({bool force = false}) {}
}

String _sampleHomeHtml({required int topicId, required String title}) => '''
<html>
  <body>
    <ul class="post-list">
      <li class="post-list-item">
        <a href="/space/7">
          <img src="/avatar/7.png" data-uid="7" class="avatar-normal">
        </a>
        <div class="post-list-content">
          <div class="post-title"><a href="/post-$topicId-1">$title</a></div>
          <div class="post-info">
            <span class="info-author"><a href="/space/7">akuma</a></span>
            <span class="info-views"><span>128</span></span>
            <span class="info-comments-count"><span>9</span></span>
            <a href="/categories/tech" class="post-category">技术</a>
          </div>
        </div>
      </li>
    </ul>
    <script id="temp-script" type="application/json">
      {
        "user": {"member_id": 7, "member_name": "akuma", "rank": 4, "coin": 99},
        "allCategory": [
          {"key": "daily", "cn_text": "日常", "icon": "tea"},
          {"key": "tech", "cn_text": "技术", "icon": "formula"}
        ]
      }
    </script>
  </body>
</html>
''';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  tearDown(() {
    HomeFeedCache.clock = DateTime.now;
    NodeSeekService.resetNativeSsrFallback();
    PreloadedDataService().reset();
    TopicListNotifier.resetColdStartCacheState();
    StartupPerfTracker.resetForTesting();
  });

  group('HomeFeedCache SWR persistence', () {
    test('round-trips topics, posters, categories and enforces expiry', () async {
      var now = DateTime(2026, 12, 22, 20, 0);
      HomeFeedCache.clock = () => now;
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();

      final user = TopicUser(
        id: 7,
        username: 'akuma',
        avatarTemplate: '/avatar/7.png',
      );
      final topics = [
        Topic(
          id: 1001,
          title: 'Cached Fast Topic',
          slug: 'post-1001-1',
          postsCount: 12,
          replyCount: 11,
          views: 345,
          likeCount: 6,
          categoryId: '3',
          categorySlug: 'tech',
          categoryName: '技术',
          tags: const [Tag(name: 'VPS')],
          posters: [
            TopicPoster(
              userId: 7,
              description: 'Original Poster',
              extras: 'latest',
              user: user,
            ),
          ],
          createdAt: DateTime.utc(2026, 12, 22, 10, 0),
          lastPostedAt: DateTime.utc(2026, 12, 22, 11, 0),
        ),
      ];

      await HomeFeedCache.writeTopics(
        prefs,
        TopicListResponse(topics: topics, moreTopicsUrl: '/page-2'),
      );
      await HomeFeedCache.writeCategories(
        prefs,
        NodeSeekService.staticCategories(),
      );

      final restored = HomeFeedCache.readTopics(prefs);
      expect(restored, isNotNull);
      expect(restored!.topics, hasLength(1));
      expect(restored.topics.single.id, 1001);
      expect(restored.topics.single.title, 'Cached Fast Topic');
      expect(restored.topics.single.posters.single.user?.username, 'akuma');
      expect(restored.moreTopicsUrl, '/page-2');

      final restoredCats = HomeFeedCache.readCategories(prefs);
      expect(restoredCats, isNotNull);
      expect(restoredCats!.length, NodeSeekService.staticCategories().length);

      // 超过 7 天过期自动丢弃
      now = now.add(const Duration(days: 8));
      expect(HomeFeedCache.readTopics(prefs), isNull);
      expect(HomeFeedCache.readCategories(prefs), isNull);

      // 恢复时间后 clear 彻底清除
      now = DateTime(2026, 12, 22, 20, 5);
      await HomeFeedCache.clear(prefs);
      expect(HomeFeedCache.readTopics(prefs), isNull);
      expect(HomeFeedCache.readCategories(prefs), isNull);
    });
  });

  group('TopicListNotifier & CategoriesNotifier cold-start SWR', () {
    test('renders cached home topics synchronously then silently refreshes', () async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();

      await HomeFeedCache.writeTopics(
        prefs,
        TopicListResponse(
          topics: [
            Topic(
              id: 1,
              title: 'Cached Title',
              slug: 'post-1-1',
              postsCount: 2,
              replyCount: 1,
              views: 10,
              likeCount: 0,
              categoryId: '2',
            ),
          ],
          moreTopicsUrl: '/page-2',
        ),
      );

      final networkGate = Completer<TopicListResponse>();
      var networkCalls = 0;
      final fakeClient = _FakeNodeSeekClient(
        onGetLatestTopics: ({int page = 0}) {
          networkCalls++;
          return networkGate.future;
        },
      );

      final container = ProviderContainer(
        overrides: [
          sharedPreferencesProvider.overrideWithValue(prefs),
          nodeSeekClientProvider.overrideWithValue(fakeClient),
        ],
      );
      addTearDown(container.dispose);

      // 监听保持 provider 存活
      final sub = container.listen(topicListProvider(null), (_, _) {});
      addTearDown(sub.close);

      // 第 1 帧立即可用（无 AsyncLoading 等待），直接展示本地缓存帖子
      final initialState = container.read(topicListProvider(null));
      expect(initialState.hasValue, isTrue);
      expect(initialState.isLoading, isFalse);
      expect(initialState.requireValue.single.title, 'Cached Title');
      expect(StartupPerfTracker.milestonesMs.containsKey('home_swr_painted'), isTrue);

      // 分类也同步就绪，无需等待网络
      final initialCats = container.read(categoriesProvider);
      expect(initialCats.hasValue, isTrue);
      expect(initialCats.requireValue, isNotEmpty);

      // 等后台静默刷新触发并放行新数据
      await Future<void>.delayed(Duration.zero);
      expect(networkCalls, 1);

      networkGate.complete(
        TopicListResponse(
          topics: [
            Topic(
              id: 2,
              title: 'Fresh Network Title',
              slug: 'post-2-1',
              postsCount: 5,
              replyCount: 4,
              views: 99,
              likeCount: 3,
              categoryId: '3',
            ),
          ],
          moreTopicsUrl: '/page-2',
        ),
      );
      await Future<void>.delayed(const Duration(milliseconds: 20));

      final refreshedState = container.read(topicListProvider(null));
      expect(refreshedState.requireValue.single.title, 'Fresh Network Title');
      expect(
        HomeFeedCache.readTopics(prefs)?.topics.single.title,
        'Fresh Network Title',
      );
      expect(
        StartupPerfTracker.milestonesMs.containsKey('home_fresh_painted'),
        isTrue,
      );
    });
  });

  group('NodeSeekService Cronet-first SSR & single-flight home hydration', () {
    test('uses native fast path first and hydrates PreloadedDataService on /', () async {
      final adapter = _RoutingMockAdapter((options) {
        return ResponseBody.fromString(
          _sampleHomeHtml(topicId: 888, title: 'Cronet Direct Topic'),
          200,
          headers: const {
            Headers.contentTypeHeader: ['text/html; charset=utf-8'],
          },
        );
      });
      final dio = Dio(BaseOptions(baseUrl: 'https://www.nodeseek.com'))
        ..httpClientAdapter = adapter;
      final service = NodeSeekService(dio);

      // 并发发起 2 次首页拉取应合流为 1 次请求
      final results = await Future.wait([
        service.getSsrTopics('/'),
        service.getSsrTopics('/'),
      ]);

      expect(adapter.requests, hasLength(1));
      expect(adapter.requests.single.extra['skipWebViewAdapter'], isTrue);
      expect(adapter.requests.single.extra['forceWebViewAdapter'], isNull);
      expect(NodeSeekService.isNativeSsrBlocked, isFalse);
      expect(results[0]!.topics.single.id, 888);
      expect(results[1]!.topics.single.id, 888);
      expect(StartupPerfTracker.tags['home_html_received'], 'native');

      // 顺手回填 PreloadedDataService，分类与当前用户立即可用
      expect(PreloadedDataService().isLoaded, isTrue);
      expect(PreloadedDataService().categoriesSync, hasLength(2));
      expect(PreloadedDataService().currentUserSync?['username'], 'akuma');
    });

    test('falls back to WebView on Cloudflare 403 and remembers session fallback', () async {
      final adapter = _RoutingMockAdapter((options) {
        if (options.extra['forceWebViewAdapter'] == true) {
          return ResponseBody.fromString(
            _sampleHomeHtml(topicId: 999, title: 'WebView Fallback Topic'),
            200,
            headers: const {
              Headers.contentTypeHeader: ['text/html; charset=utf-8'],
            },
          );
        }
        return ResponseBody.fromString(
          '<html><title>Just a moment...</title></html>',
          403,
          headers: const {
            Headers.contentTypeHeader: ['text/html; charset=utf-8'],
            'server': ['cloudflare'],
            'cf-mitigated': ['challenge'],
          },
        );
      });
      final dio = Dio(BaseOptions(baseUrl: 'https://www.nodeseek.com'))
        ..httpClientAdapter = adapter;
      final service = NodeSeekService(dio);

      final first = await service.getSsrTopics('/');
      expect(first!.topics.single.id, 999);
      expect(NodeSeekService.isNativeSsrBlocked, isTrue);
      expect(adapter.requests, hasLength(2));
      expect(adapter.requests[0].extra['skipWebViewAdapter'], isTrue);
      expect(adapter.requests[1].extra['forceWebViewAdapter'], isTrue);
      expect(StartupPerfTracker.tags['home_html_received'], 'webview');

      // 同一会话后续 SSR 直接走 WebView，不再重复试错原生通道
      final second = await service.getSsrTopics('/page-2');
      expect(second!.topics.single.id, 999);
      expect(adapter.requests, hasLength(3));
      expect(adapter.requests[2].extra['forceWebViewAdapter'], isTrue);
    });
  });

  group('WebViewHttpAdapter headless subresource blocking', () {
    test('blocks CSS/fonts/images/analytics while preserving HTML, API, and Cloudflare', () {
      expect(
        WebViewHttpAdapter.shouldBlockHeadlessSubresource(
          Uri.parse('https://www.nodeseek.com/'),
          isMainFrame: true,
        ),
        isFalse,
      );
      expect(
        WebViewHttpAdapter.shouldBlockHeadlessSubresource(
          Uri.parse('https://www.nodeseek.com/static/app.css'),
          isMainFrame: false,
        ),
        isTrue,
      );
      expect(
        WebViewHttpAdapter.shouldBlockHeadlessSubresource(
          Uri.parse('https://www.nodeseek.com/fonts/inter.woff2'),
          isMainFrame: false,
        ),
        isTrue,
      );
      expect(
        WebViewHttpAdapter.shouldBlockHeadlessSubresource(
          Uri.parse('https://www.nodeseek.com/avatar/1.png'),
          isMainFrame: false,
        ),
        isTrue,
      );
      expect(
        WebViewHttpAdapter.shouldBlockHeadlessSubresource(
          Uri.parse('https://static.cloudflareinsights.com/beacon.min.js'),
          isMainFrame: false,
        ),
        isTrue,
      );
      expect(
        WebViewHttpAdapter.shouldBlockHeadlessSubresource(
          Uri.parse('https://www.nodeseek.com/cdn-cgi/challenge-platform/h/b/orchestrate/chl_page/v1'),
          isMainFrame: false,
        ),
        isFalse,
      );
      expect(
        WebViewHttpAdapter.shouldBlockHeadlessSubresource(
          Uri.parse('https://challenges.cloudflare.com/turnstile/v0/api.js'),
          isMainFrame: false,
        ),
        isFalse,
      );
      expect(
        WebViewHttpAdapter.shouldBlockHeadlessSubresource(
          Uri.parse('https://www.nodeseek.com/api/notification/unread-count'),
          isMainFrame: false,
        ),
        isFalse,
      );
    });
  });
}
