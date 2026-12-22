import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fluxseek/constants.dart';
import 'package:fluxseek/services/network/cookie/csrf_token_service.dart';
import 'package:fluxseek/services/network/dynamic_sign.dart';
import 'package:fluxseek/services/network/interceptors/request_header_interceptor.dart';

void main() {
  group('RequestHeaderInterceptor CSRF headers', () {
    test('content writes inject simple-token and 16-char random csrf-token without refresh', () async {
      var refreshCount = 0;
      final adapter = _CapturingAdapter();
      final dio = Dio(BaseOptions(baseUrl: 'https://www.nodeseek.com'))
        ..httpClientAdapter = adapter
        ..interceptors.add(
          RequestHeaderInterceptor(
            CsrfTokenService(),
            readCsrfToken: () => 'stored-x-csrf-token',
            updateCsrfToken: () async => refreshCount++,
          ),
        );

      for (final path in const [
        '/api/content/new-discussion',
        '/api/content/new-comment',
        '/api/content/edit-discussion',
        '/api/content/edit-comment',
      ]) {
        await dio.post(path, data: const {});
        expect(refreshCount, 0);
        expect(adapter.options?.headers['x-csrf-challenge'], 'simple-token');
        final contentToken = adapter.options?.headers['csrf-token'];
        expect(contentToken, isA<String>());
        expect(contentToken, matches(RegExp(r'^[A-Za-z0-9]{16}$')));
        expect(adapter.options?.headers, isNot(contains('x-csrf-token')));
        expect(adapter.options?.headers, isNot(contains('X-CSRF-Token')));
      }
    });

    test('content writes preserve existing non-empty csrf-token normalized to lowercase', () async {
      final adapter = _CapturingAdapter();
      final dio = Dio(BaseOptions(baseUrl: 'https://www.nodeseek.com'))
        ..httpClientAdapter = adapter
        ..interceptors.add(
          RequestHeaderInterceptor(
            CsrfTokenService(),
            generateContentCsrfToken: () => 'generated0000001',
          ),
        );

      await dio.post(
        '/api/content/new-comment',
        data: const {},
        options: Options(headers: const {'CSRF-Token': 'retryToken123456'}),
      );

      expect(adapter.options?.headers['csrf-token'], 'retryToken123456');
      expect(
        adapter.options?.headers.keys
            .where((k) => k.toLowerCase() == 'csrf-token')
            .toList(),
        const ['csrf-token'],
      );
    });

    test('list-categories omits all CSRF headers and never refreshes token', () async {
      var refreshCount = 0;
      final adapter = _CapturingAdapter();
      final dio = Dio(BaseOptions(baseUrl: 'https://www.nodeseek.com'))
        ..httpClientAdapter = adapter
        ..interceptors.add(
          RequestHeaderInterceptor(
            CsrfTokenService(),
            readCsrfToken: () => 'stored-x-csrf-token',
            updateCsrfToken: () async => refreshCount++,
          ),
        );

      await dio.post('/api/content/list-categories');

      expect(refreshCount, 0);
      expect(adapter.options?.headers, isNot(contains('x-csrf-challenge')));
      expect(adapter.options?.headers, isNot(contains('csrf-token')));
      expect(adapter.options?.headers, isNot(contains('x-csrf-token')));
      expect(adapter.options?.headers, isNot(contains('X-CSRF-Token')));
    });

    test('invite buyOne sends x-csrf-challenge and stored lowercase x-csrf-token', () async {
      var refreshCount = 0;
      final adapter = _CapturingAdapter();
      final dio = Dio(BaseOptions(baseUrl: 'https://www.nodeseek.com'))
        ..httpClientAdapter = adapter
        ..interceptors.add(
          RequestHeaderInterceptor(
            CsrfTokenService(),
            readCsrfToken: () => 'stored-x-csrf-token',
            updateCsrfToken: () async => refreshCount++,
          ),
        );

      await dio.post(
        '/api/invite/buyOne',
        data: const {'payment': 'coin'},
        options: Options(headers: const {'X-CSRF-Token': 'stale-token'}),
      );

      expect(refreshCount, 0);
      expect(adapter.options?.headers['x-csrf-challenge'], 'simple-token');
      expect(adapter.options?.headers['x-csrf-token'], 'stored-x-csrf-token');
      expect(
        adapter.options?.headers.keys
            .where((k) => k.toLowerCase() == 'x-csrf-token')
            .toList(),
        const ['x-csrf-token'],
      );
      expect(adapter.options?.headers, isNot(contains('csrf-token')));
    });

    test('other NodeSeek writes keep only x-csrf-challenge without refresh', () async {
      var refreshCount = 0;
      final adapter = _CapturingAdapter();
      final dio = Dio(BaseOptions(baseUrl: 'https://www.nodeseek.com'))
        ..httpClientAdapter = adapter
        ..interceptors.add(
          RequestHeaderInterceptor(
            CsrfTokenService(),
            readCsrfToken: () => 'stored-x-csrf-token',
            updateCsrfToken: () async => refreshCount++,
          ),
        );

      await dio.post('/api/statistics/like', data: const {});

      expect(refreshCount, 0);
      expect(adapter.options?.headers['x-csrf-challenge'], 'simple-token');
      expect(adapter.options?.headers, isNot(contains('csrf-token')));
      expect(adapter.options?.headers, isNot(contains('x-csrf-token')));
      expect(adapter.options?.headers, isNot(contains('X-CSRF-Token')));
    });

    test('non-invite writes never inject legacy Discourse X-CSRF-Token', () async {
      var refreshCount = 0;
      final adapter = _CapturingAdapter();
      final dio = Dio(BaseOptions(baseUrl: 'https://custom.example.com'))
        ..httpClientAdapter = adapter
        ..interceptors.add(
          RequestHeaderInterceptor(
            CsrfTokenService(),
            readCsrfToken: () => 'stored-token',
            updateCsrfToken: () async => refreshCount++,
          ),
        );

      await dio.post('/api/statistics/collection', data: const {});

      expect(refreshCount, 0);
      expect(adapter.options?.headers['x-csrf-challenge'], 'simple-token');
      expect(adapter.options?.headers, isNot(contains('X-CSRF-Token')));
      expect(adapter.options?.headers, isNot(contains('x-csrf-token')));
      expect(adapter.options?.headers, isNot(contains('csrf-token')));
    });

    test('skipCsrf suppresses CSRF headers', () async {
      final adapter = _CapturingAdapter();
      final dio = Dio(BaseOptions(baseUrl: 'https://www.nodeseek.com'))
        ..httpClientAdapter = adapter
        ..interceptors.add(
          RequestHeaderInterceptor(
            CsrfTokenService(),
            readCsrfToken: () => 'dynamic-token',
          ),
        );

      await dio.post(
        '/api/content/new-comment',
        data: const {},
        options: Options(extra: {'skipCsrf': true}),
      );

      expect(adapter.options?.headers, isNot(contains('x-csrf-challenge')));
      expect(adapter.options?.headers, isNot(contains('csrf-token')));
      expect(adapter.options?.headers, isNot(contains('x-csrf-token')));
      expect(adapter.options?.headers, isNot(contains('X-CSRF-Token')));
    });
  });

  group('Dynamic sign (x-dynamic-sign)', () {
    const testUa = 'Mozilla/5.0 (X11; Linux x86_64) TestUA/1.0';

    test('sha1Hex matches standard and UTF-8 vectors', () {
      expect(sha1Hex(''), 'da39a3ee5e6b4b0d3255bfef95601890afd80709');
      expect(sha1Hex('abc'), 'a9993e364706816aba3e25717850c26c9cd0d89d');
      expect(sha1Hex('你好世界'), 'dabaa5fe7c47fb21be902480a13013f16a1ab6eb');
    });

    test('computeDynamicSign matches exact NodeSeek vectors', () {
      expect(
        computeDynamicSign(
          method: 'GET',
          url: 'https://www.nodeseek.com/api/vote/info/1',
          userAgent: testUa,
        ),
        '6c39e4a2da7087604d549a3430979c5d882f7c97',
      );
      expect(
        computeDynamicSign(
          method: 'get',
          url: 'https://www.nodeseek.com/api/promotion/list',
          userAgent: testUa,
        ),
        '4ab50c40e7cd4da13c1c4ee225c0fbc9b15fb9fd',
      );
      expect(
        computeDynamicSign(
          method: 'POST',
          url: 'https://www.nodeseek.com/api/vote/voteforitem',
          userAgent: testUa,
          body: '{"ids":[1,2]}',
        ),
        '72eae27a1f7ad87b5500c30c55c83897b4864acd',
      );
      expect(
        computeDynamicSign(
          method: 'POST',
          url: 'https://www.nodeseek.com/api/stardust/send',
          userAgent: testUa,
          body: '{"member_id":9,"diff":1,"ref_id":100}',
        ),
        'e0a5c2f97013eda4d004aaafc30f07692217fd29',
      );
    });

    test('requiresDynamicSign matches documented endpoints', () {
      expect(
        requiresDynamicSign(
          Uri.parse('https://www.nodeseek.com/api/vote/info/1'),
        ),
        isTrue,
      );
      expect(
        requiresDynamicSign(
          Uri.parse('https://www.nodeseek.com/api/vote/voter-of-item?id=1'),
        ),
        isTrue,
      );
      expect(
        requiresDynamicSign(
          Uri.parse('https://www.nodeseek.com/api/stardust/payment-prepare'),
        ),
        isTrue,
      );
      expect(
        requiresDynamicSign(
          Uri.parse('https://www.nodeseek.com/api/stardust/send'),
        ),
        isTrue,
      );
      expect(
        requiresDynamicSign(
          Uri.parse('https://www.nodeseek.com/api/promotion/list'),
        ),
        isTrue,
      );
      expect(
        requiresDynamicSign(
          Uri.parse('https://www.nodeseek.com/api/stardust/list?count=10'),
        ),
        isFalse,
      );
      expect(
        requiresDynamicSign(
          Uri.parse('https://www.nodeseek.com/api/notification/unread-count'),
        ),
        isFalse,
      );
    });

    test('injects x-dynamic-sign for signed GET and POST requests', () async {
      final adapter = _CapturingAdapter();
      final dio = Dio(BaseOptions(baseUrl: 'https://www.nodeseek.com'))
        ..httpClientAdapter = adapter
        ..interceptors.add(RequestHeaderInterceptor(CsrfTokenService()));

      await dio.get('/api/promotion/list');
      final ua = adapter.options!.headers['User-Agent'] as String;
      expect(ua, isNotEmpty);
      expect(
        adapter.options?.headers['x-dynamic-sign'],
        sha1Hex('GET\n\nhttps://www.nodeseek.com/api/promotion/list\n\n$ua\n\n'),
      );

      await dio.post(
        '/api/vote/voteforitem',
        data: const {'ids': [1, 2]},
        options: Options(headers: const {'X-Dynamic-Sign': 'stale-sign'}),
      );
      expect(
        adapter.options?.headers.keys
            .where((k) => k.toLowerCase() == 'x-dynamic-sign')
            .toList(),
        const ['x-dynamic-sign'],
      );
      expect(
        adapter.options?.headers['x-dynamic-sign'],
        sha1Hex(
          'POST\n\nhttps://www.nodeseek.com/api/vote/voteforitem\n\n$ua\n\n{"ids":[1,2]}',
        ),
      );
    });

    test('omits x-dynamic-sign for unsigned endpoints or skipDynamicSign', () async {
      final adapter = _CapturingAdapter();
      final dio = Dio(BaseOptions(baseUrl: AppConstants.baseUrl))
        ..httpClientAdapter = adapter
        ..interceptors.add(RequestHeaderInterceptor(CsrfTokenService()));

      await dio.get('/api/stardust/list', queryParameters: const {'count': 10});
      expect(adapter.options?.headers, isNot(contains('x-dynamic-sign')));

      await dio.get(
        '/api/vote/info/1',
        options: Options(extra: const {'skipDynamicSign': true}),
      );
      expect(adapter.options?.headers, isNot(contains('x-dynamic-sign')));
    });
  });
}

class _CapturingAdapter implements HttpClientAdapter {
  RequestOptions? options;

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    this.options = options;
    return ResponseBody.fromString(
      '{}',
      200,
      headers: {
        Headers.contentTypeHeader: [Headers.jsonContentType],
      },
    );
  }

  @override
  void close({bool force = false}) {}
}
