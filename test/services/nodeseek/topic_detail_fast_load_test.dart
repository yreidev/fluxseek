import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:enhanced_cookie_jar/enhanced_cookie_jar.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fluxseek/services/log/log_writer.dart';
import 'package:fluxseek/services/network/adapters/webview_http_adapter.dart';
import 'package:fluxseek/services/network/cookie/raw_set_cookie_queue.dart';
import 'package:fluxseek/services/network/node_seek_dio.dart';
import 'package:fluxseek/services/nodeseek/node_seek_service.dart';
import 'package:fluxseek/services/sticker_handler.dart';

String _buildTopicDetailHtml({
  required int postId,
  required int page,
  required int pageCount,
  int commentPerPage = 10,
  List<int>? floorIndices,
  String markdownPrefix = 'hello',
  int padChars = 0,
}) {
  final floors =
      floorIndices ??
      List<int>.generate(
        commentPerPage,
        (i) => (page - 1) * commentPerPage + i,
      );
  final config = {
    'commmentPerPage': commentPerPage,
    'allCategory': [
      {'key': 'tech', 'cn_text': '技术', 'icon': 'formula'},
    ],
    'postData': {
      'postId': postId,
      'postPage': page,
      'postPageCount': pageCount,
      'rank': 0,
      'title': 'Topic $postId',
      'views': 123,
      'category': 'tech',
      'op': {'uid': 1, 'name': 'alice'},
      'comments': [
        for (final floor in floors)
          {
            'commentId': postId * 1000 + floor,
            'floorIndex': floor,
            'poster': {'uid': 1, 'name': 'alice'},
            'markdown': '$markdownPrefix floor-$floor :ac01:',
            'signature': '',
            'likeCount': 0,
          },
      ],
    },
  };
  final padding = padChars > 0 ? '<!-- ${'x' * padChars} -->' : '';
  return '<html><body>$padding'
      '<script id="temp-script" type="application/json">${jsonEncode(config)}</script>'
      '</body></html>';
}

String _buildTopicListHtml({required int topicId, int padChars = 0}) {
  final padding = padChars > 0 ? '<!-- ${'y' * padChars} -->' : '';
  return '''
<html>
  <body>
    $padding
    <ul class="post-list">
      <li class="post-list-item">
        <a href="/space/42">
          <img src="/avatar/42.png" data-uid="42" class="avatar-normal">
        </a>
        <div class="post-list-content">
          <div class="post-title"><a href="/post-$topicId-1">Fast List Topic</a></div>
          <div class="post-info">
            <span class="info-author"><a href="/space/42">alice</a></span>
            <span class="info-views"><span>88</span></span>
            <span class="info-comments-count"><span>5</span></span>
            <a href="/categories/tech" class="post-category">技术</a>
          </div>
        </div>
      </li>
    </ul>
    <script id="temp-script" type="application/json">
      {"allCategory":[{"key":"tech","cn_text":"技术","icon":"formula"}]}
    </script>
  </body>
</html>
''';
}

class _CountingHtmlAdapter implements HttpClientAdapter {
  _CountingHtmlAdapter(this.handler);

  final FutureOr<String> Function(RequestOptions options) handler;
  final List<String> requestedPaths = [];

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    requestedPaths.add(options.path);
    final html = await handler(options);
    return ResponseBody.fromString(
      html,
      200,
      headers: const {
        Headers.contentTypeHeader: ['text/html; charset=utf-8'],
      },
    );
  }

  @override
  void close({bool force = false}) {}
}

void main() {
  tearDown(() async {
    NodeSeekService.clock = DateTime.now;
    await LogWriter.resetForTesting();
  });

  group('NodeSeekService fast topic detail load & cache', () {
    test('getTopicDetail does NOT fetch lastPage and refines lazily on last page', () async {
      final adapter = _CountingHtmlAdapter((options) {
        if (options.path == '/post-100-1') {
          return _buildTopicDetailHtml(
            postId: 100,
            page: 1,
            pageCount: 3,
            commentPerPage: 10,
          );
        }
        if (options.path == '/post-100-3') {
          return _buildTopicDetailHtml(
            postId: 100,
            page: 3,
            pageCount: 3,
            commentPerPage: 10,
            floorIndices: [20, 21, 22, 23],
          );
        }
        throw StateError('Unexpected path: ${options.path}');
      });
      final dio = Dio(BaseOptions(baseUrl: 'https://www.nodeseek.com'))
        ..httpClientAdapter = adapter;
      final service = NodeSeekService(dio);

      final detail = await service.getTopicDetail(100);

      expect(detail, isNotNull);
      // 仅请求第 1 页，绝不串行阻塞拉取第 3 页
      expect(adapter.requestedPaths, ['/post-100-1']);
      expect(detail!.postsCount, 30);
      expect(detail.postStream.stream, hasLength(30));

      // 用户主动跳到末页（第 3 页）后，惰性收口为真实最大楼层 24（floorIndex 23 -> postNumber 24）
      final lastDetail = await service.getTopicDetail(100, page: 3);
      expect(lastDetail, isNotNull);
      expect(lastDetail!.postsCount, 24);
      expect(adapter.requestedPaths, ['/post-100-1', '/post-100-3']);

      // 再次读取第 1 页命中缓存且复用已精确收敛的 totalPosts=24
      final cachedPage1 = await service.getTopicDetail(100, page: 1);
      expect(cachedPage1!.postsCount, 24);
      expect(adapter.requestedPaths, ['/post-100-1', '/post-100-3']);
    });

    test('getTopicFirstPostCooked shares TTL cache with getTopicDetail', () async {
      var now = DateTime(2026, 12, 22, 10, 0, 0);
      NodeSeekService.clock = () => now;

      final adapter = _CountingHtmlAdapter(
        (_) => _buildTopicDetailHtml(
          postId: 200,
          page: 1,
          pageCount: 4,
          markdownPrefix: 'preview-body',
        ),
      );
      final dio = Dio(BaseOptions(baseUrl: 'https://www.nodeseek.com'))
        ..httpClientAdapter = adapter;
      final service = NodeSeekService(dio);

      // 1. 长按预览仅请求第 1 页，不触发 lastPage
      final cooked = await service.getTopicFirstPostCooked(200);
      expect(cooked, contains('preview-body floor-0'));
      expect(adapter.requestedPaths, ['/post-200-1']);

      // 2. 紧接着点击进入详情：命中 25s 共享缓存，0 次新增请求
      now = now.add(const Duration(seconds: 10));
      final detail = await service.getTopicDetail(200);
      expect(detail, isNotNull);
      expect(detail!.postStream.posts.first.cooked, cooked);
      expect(adapter.requestedPaths, ['/post-200-1']);

      // 3. 超过 25s TTL 后缓存过期，重新发起 1 次请求
      now = now.add(const Duration(seconds: 20));
      final refreshed = await service.getTopicDetail(200);
      expect(refreshed, isNotNull);
      expect(adapter.requestedPaths, ['/post-200-1', '/post-200-1']);
    });

    test('in-flight deduplication shares a single request between preview and detail', () async {
      final requestStarted = Completer<void>();
      final gate = Completer<String>();
      final adapter = _CountingHtmlAdapter((_) {
        if (!requestStarted.isCompleted) requestStarted.complete();
        return gate.future;
      });
      final dio = Dio(BaseOptions(baseUrl: 'https://www.nodeseek.com'))
        ..httpClientAdapter = adapter;
      final service = NodeSeekService(dio);

      final previewFuture = service.getTopicFirstPostCooked(300);
      final detailFuture = service.getTopicDetail(300);
      await requestStarted.future;

      expect(adapter.requestedPaths, ['/post-300-1']);

      gate.complete(
        _buildTopicDetailHtml(
          postId: 300,
          page: 1,
          pageCount: 2,
          markdownPrefix: 'shared-flight',
        ),
      );

      final cooked = await previewFuture;
      final detail = await detailFuture;

      expect(adapter.requestedPaths, ['/post-300-1']);
      expect(cooked, contains('shared-flight floor-0'));
      expect(detail!.postStream.posts.first.cooked, cooked);
    });

    test('invalidateTopicCache & forceRefresh bypass cached pages safely', () async {
      var revision = 1;
      final adapter = _CountingHtmlAdapter(
        (_) => _buildTopicDetailHtml(
          postId: 400,
          page: 1,
          pageCount: 2,
          markdownPrefix: 'rev$revision',
        ),
      );
      final dio = Dio(BaseOptions(baseUrl: 'https://www.nodeseek.com'))
        ..httpClientAdapter = adapter;
      final service = NodeSeekService(dio);

      final first = await service.getTopicDetail(400);
      expect(first!.postStream.posts.first.cooked, contains('rev1'));
      expect(adapter.requestedPaths, hasLength(1));

      revision = 2;
      service.invalidateTopicCache(400);
      final afterInvalidate = await service.getTopicDetail(400);
      expect(afterInvalidate!.postStream.posts.first.cooked, contains('rev2'));
      expect(adapter.requestedPaths, hasLength(2));

      revision = 3;
      final afterForce = await service.getTopicDetail(400, forceRefresh: true);
      expect(afterForce!.postStream.posts.first.cooked, contains('rev3'));
      expect(adapter.requestedPaths, hasLength(3));
    });

    test('offloads heavy SSR HTML (> 8192 bytes) to Isolate.run cleanly', () async {
      final adapter = _CountingHtmlAdapter((options) {
        if (options.path == '/post-500-1') {
          return _buildTopicDetailHtml(
            postId: 500,
            page: 1,
            pageCount: 1,
            markdownPrefix: 'isolate-detail',
            padChars: 12000,
          );
        }
        return _buildTopicListHtml(topicId: 500, padChars: 12000);
      });
      final dio = Dio(BaseOptions(baseUrl: 'https://www.nodeseek.com'))
        ..httpClientAdapter = adapter;
      final service = NodeSeekService(dio);

      final list = await service.getSsrTopics('/');
      expect(list, isNotNull);
      expect(list!.topics.single.id, 500);
      expect(list.topics.single.title, 'Fast List Topic');

      final detail = await service.getTopicDetail(500);
      expect(detail, isNotNull);
      expect(detail!.id, 500);
      expect(detail.postStream.posts.first.cooked, contains('isolate-detail'));
      expect(
        detail.postStream.posts.first.cooked,
        contains('/static/image/sticker/ac/01.png'),
      );
    });
  });

  group('StickerHandler O(1) lookup', () {
    test('resolves all sticker groups including tail ac items and app group', () {
      expect(StickerHandler.isSticker('ac01'), isTrue);
      expect(StickerHandler.isSticker('ac1020'), isTrue);
      expect(StickerHandler.isSticker('ac2055'), isTrue);
      expect(StickerHandler.isSticker('xhj032'), isTrue);
      expect(StickerHandler.isSticker('yct022'), isTrue);
      expect(StickerHandler.isSticker('emoji48'), isTrue);
      expect(StickerHandler.isSticker('appvote'), isTrue);
      expect(StickerHandler.isSticker('appstardust'), isTrue);
      expect(StickerHandler.isSticker('ac9999'), isFalse);
      expect(StickerHandler.isSticker('not_a_sticker'), isFalse);

      expect(
        StickerHandler.resolveUrl('ac2055'),
        endsWith('/static/image/sticker/ac/2055.png'),
      );
      expect(
        StickerHandler.resolveUrl('emoji48'),
        endsWith('/static/image/sticker/emoji/48.png'),
      );
      expect(
        StickerHandler.resolveUrl('appvote'),
        endsWith('/static/image/sticker/app/vote.png'),
      );
      expect(StickerHandler.shortcodesOf('ac'), hasLength(149));
      expect(StickerHandler.shortcodesOf('unknown'), isEmpty);
    });
  });

  group('LogWriter batched async flush', () {
    test('buffers info entries and flushes in batches, immediately on error/threshold/flush', () async {
      final tempDir = await Directory.systemTemp.createTemp('fluxseek_log_');
      addTearDown(() async {
        if (await tempDir.exists()) {
          await tempDir.delete(recursive: true);
        }
      });

      final logFile = File('${tempDir.path}/app_log.jsonl');
      await LogWriter.resetForTesting();
      LogWriter.flushInterval = const Duration(seconds: 30);
      LogWriter.logFileProviderForTesting = () async => logFile;

      // 普通 info 日志先进入内存缓冲，不立即同步刷盘
      LogWriter.instance.write({
        'level': 'info',
        'message': 'first',
        'token': 'secret-value',
        'url': 'https://www.nodeseek.com/api?token=abc&page=1',
      });
      LogWriter.instance.write({'level': 'info', 'message': 'second'});

      expect(LogWriter.instance.pendingEntryCount, 2);
      expect(await logFile.exists(), isFalse);

      // 显式 flush 一次性批量写入并完成脱敏
      await LogWriter.instance.flush(syncToDisk: true);
      expect(LogWriter.instance.pendingEntryCount, 0);
      expect(await logFile.exists(), isTrue);

      var lines = (await logFile.readAsString())
          .split('\n')
          .where((l) => l.trim().isNotEmpty)
          .toList();
      expect(lines, hasLength(2));
      final firstJson = jsonDecode(lines[0]) as Map<String, dynamic>;
      expect(firstJson['token'], '***');
      expect(firstJson['url'], isNot(contains('abc')));

      // error 级别日志立即触发异步刷盘
      LogWriter.instance.write({'level': 'error', 'message': 'boom'});
      await LogWriter.instance.flush();
      lines = (await logFile.readAsString())
          .split('\n')
          .where((l) => l.trim().isNotEmpty)
          .toList();
      expect(lines, hasLength(3));
      expect((jsonDecode(lines[2]) as Map)['message'], 'boom');

      // 达到缓冲条数阈值自动批量刷盘
      for (var i = 0; i < LogWriter.flushThresholdCount; i++) {
        LogWriter.instance.write({'level': 'info', 'message': 'batch-$i'});
      }
      expect(LogWriter.instance.pendingEntryCount, 0);
      await LogWriter.instance.flush();
      lines = (await logFile.readAsString())
          .split('\n')
          .where((l) => l.trim().isNotEmpty)
          .toList();
      expect(lines, hasLength(3 + LogWriter.flushThresholdCount));

      // 定时器自动刷盘
      LogWriter.flushInterval = const Duration(milliseconds: 50);
      LogWriter.instance.write({'level': 'info', 'message': 'timer-entry'});
      expect(LogWriter.instance.pendingEntryCount, 1);
      await Future<void>.delayed(const Duration(milliseconds: 120));
      await LogWriter.instance.flush();
      lines = (await logFile.readAsString())
          .split('\n')
          .where((l) => l.trim().isNotEmpty)
          .toList();
      expect((jsonDecode(lines.last) as Map)['message'], 'timer-entry');
    });
  });

  group('WebViewHttpAdapter & NodeSeekDio & RawSetCookieQueue helpers', () {
    test('canReuseInitialPageUri & isReusableInitialHtml match homepage safely', () {
      expect(
        WebViewHttpAdapter.canReuseInitialPageUri(
          Uri.parse('https://www.nodeseek.com'),
          Uri.parse('https://www.nodeseek.com/'),
        ),
        isTrue,
      );
      expect(
        WebViewHttpAdapter.canReuseInitialPageUri(
          Uri.parse('https://www.nodeseek.com/post-1-1'),
          Uri.parse('https://www.nodeseek.com/'),
        ),
        isFalse,
      );
      expect(
        WebViewHttpAdapter.isReusableInitialHtml(
          '<html><body><ul class="post-list"><li>item</li></ul><script id="temp-script">{}</script></body></html>',
        ),
        isTrue,
      );
      expect(
        WebViewHttpAdapter.isReusableInitialHtml(
          '<html><body>Just a moment...</body></html>',
        ),
        isFalse,
      );
    });

    test('computeCookieFingerprint changes when cookie value changes', () {
      final a = CanonicalCookie(
        name: 'session',
        value: 'tok1',
        domain: 'www.nodeseek.com',
        path: '/',
        secure: true,
        httpOnly: true,
        hostOnly: true,
        persistent: true,
      );
      final b = a.copyWith(value: 'tok2');
      expect(
        WebViewHttpAdapter.computeCookieFingerprint([a]),
        WebViewHttpAdapter.computeCookieFingerprint([a]),
      );
      expect(
        WebViewHttpAdapter.computeCookieFingerprint([a]),
        isNot(WebViewHttpAdapter.computeCookieFingerprint([b])),
      );
    });

    test('NodeSeekDio.shouldRetryIdempotentGet retries only GET/HEAD 502/503/504', () {
      DioException makeErr(String method, int statusCode) {
        final req = RequestOptions(path: '/test', method: method);
        return DioException.badResponse(
          statusCode: statusCode,
          requestOptions: req,
          response: Response(requestOptions: req, statusCode: statusCode),
        );
      }

      expect(NodeSeekDio.shouldRetryIdempotentGet(makeErr('GET', 502), 1), isTrue);
      expect(NodeSeekDio.shouldRetryIdempotentGet(makeErr('GET', 503), 1), isTrue);
      expect(NodeSeekDio.shouldRetryIdempotentGet(makeErr('HEAD', 504), 1), isTrue);
      expect(NodeSeekDio.shouldRetryIdempotentGet(makeErr('GET', 500), 1), isFalse);
      expect(NodeSeekDio.shouldRetryIdempotentGet(makeErr('GET', 403), 1), isFalse);
      expect(NodeSeekDio.shouldRetryIdempotentGet(makeErr('POST', 503), 1), isFalse);
    });

    test('RawSetCookieQueue coalesces disk writes and bumps mutationGeneration', () async {
      final tempDir = await Directory.systemTemp.createTemp('fluxseek_cookie_');
      addTearDown(() async {
        await RawSetCookieQueue.instance.clear();
        if (await tempDir.exists()) {
          await tempDir.delete(recursive: true);
        }
      });

      await RawSetCookieQueue.instance.initialize(tempDir.path);
      final genBefore = RawSetCookieQueue.instance.mutationGeneration;

      await RawSetCookieQueue.instance.enqueue(
        'https://www.nodeseek.com/',
        'sortBy=postTime; Path=/; Secure',
      );
      expect(RawSetCookieQueue.instance.mutationGeneration, greaterThan(genBefore));
      expect(RawSetCookieQueue.instance.hasPendingEntries, isTrue);

      await RawSetCookieQueue.instance.flushPersistence();
      final persistedFile = File(
        '${tempDir.path}/.cookies/pending_set_cookies.json',
      );
      expect(await persistedFile.exists(), isTrue);
      expect(await persistedFile.readAsString(), contains('sortBy=postTime'));
    });
  });
}
