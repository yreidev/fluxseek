import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart' as dio;
import 'package:flutter_test/flutter_test.dart';
import 'package:fluxseek/constants.dart';
import 'package:fluxseek/services/dio_http_client.dart';
import 'package:fluxseek/services/network/cookie/app_cookie_manager.dart';
import 'package:fluxseek/services/network/interceptors/cf_challenge_interceptor.dart';
import 'package:fluxseek/services/network/interceptors/network_log_interceptor.dart';
import 'package:fluxseek/services/network/interceptors/request_header_interceptor.dart';
import 'package:fluxseek/services/network/interceptors/session_guard_interceptor.dart';
import 'package:http/http.dart' as http;

void main() {
  group('DioHttpClient.isSameOriginHost', () {
    test('identifies AppConstants.baseUrl and relative URIs as same-origin', () {
      expect(
        DioHttpClient.isSameOriginHost(
          Uri.parse('${AppConstants.baseUrl}/avatar/123.png'),
        ),
        isTrue,
      );
      expect(
        DioHttpClient.isSameOriginHost(Uri.parse('/static/emoji/smile.png')),
        isTrue,
      );
      expect(
        DioHttpClient.isSameOriginHost(
          Uri.parse('https://WWW.NODESEEK.COM/uploads/pic.jpg'),
        ),
        isTrue,
      );
    });

    test('treats external image hosts and separate CDN subdomains as non-origin', () {
      expect(
        DioHttpClient.isSameOriginHost(
          Uri.parse('https://cdn.nodeseek.com/img/a.webp'),
        ),
        isFalse,
      );
      expect(
        DioHttpClient.isSameOriginHost(
          Uri.parse('https://i.imgur.com/example.jpg'),
        ),
        isFalse,
      );
      expect(
        DioHttpClient.isSameOriginHost(
          Uri.parse('https://cdn.jsdelivr.net/gh/example/emoji.png'),
        ),
        isFalse,
      );
    });
  });

  group('DioHttpClient.createCdnDio interceptor hygiene', () {
    test('bypasses CookieJar, CF challenge, CSRF header, SessionGuard and NetworkLog interceptors', () {
      final cdnDio = DioHttpClient.createCdnDio();

      expect(
        cdnDio.interceptors.whereType<AppCookieManager>(),
        isEmpty,
      );
      expect(
        cdnDio.interceptors.whereType<CfChallengeInterceptor>(),
        isEmpty,
      );
      expect(
        cdnDio.interceptors.whereType<NetworkLogInterceptor>(),
        isEmpty,
      );
      expect(
        cdnDio.interceptors.whereType<RequestHeaderInterceptor>(),
        isEmpty,
      );
      expect(
        cdnDio.interceptors.whereType<SessionGuardInterceptor>(),
        isEmpty,
      );
      expect(cdnDio.options.followRedirects, isTrue);
    });
  });

  group('DioHttpClient dual-client routing', () {
    test('routes same-origin images to authenticated Dio and external/CDN images to lean CDN Dio', () async {
      final authAdapter = _RecordingAdapter('auth-body');
      final cdnAdapter = _RecordingAdapter('cdn-body');

      final authDio = dio.Dio()..httpClientAdapter = authAdapter;
      final cdnDio = dio.Dio()..httpClientAdapter = cdnAdapter;

      final client = DioHttpClient.forTesting(
        authenticatedDio: authDio,
        cdnDio: cdnDio,
        originBaseUrl: 'https://www.nodeseek.com',
      );

      // 1. 同源主站图片走 authenticatedDio
      final originReq = http.Request(
        'GET',
        Uri.parse('https://www.nodeseek.com/avatar/user42.png'),
      );
      final originResp = await client.send(originReq);
      final originBody = await originResp.stream.bytesToString();

      expect(originResp.statusCode, 200);
      expect(originBody, 'auth-body');
      expect(authAdapter.requestedUris, hasLength(1));
      expect(cdnAdapter.requestedUris, isEmpty);

      // 2. 第三方图床走精简 cdnDio
      final externalReq = http.Request(
        'GET',
        Uri.parse('https://i.imgur.com/photo.jpg'),
      );
      final externalResp = await client.send(externalReq);
      final externalBody = await externalResp.stream.bytesToString();

      expect(externalResp.statusCode, 200);
      expect(externalBody, 'cdn-body');
      expect(authAdapter.requestedUris, hasLength(1));
      expect(cdnAdapter.requestedUris, hasLength(1));
      expect(
        cdnAdapter.requestedUris.single.toString(),
        'https://i.imgur.com/photo.jpg',
      );

      // 3. 独立 CDN 子域同样走精简 cdnDio
      final cdnSubdomainReq = http.Request(
        'GET',
        Uri.parse('https://cdn.nodeseek.com/assets/pic.avif'),
      );
      final cdnSubdomainResp = await client.send(cdnSubdomainReq);
      final cdnSubdomainBody = await cdnSubdomainResp.stream.bytesToString();

      expect(cdnSubdomainBody, 'cdn-body');
      expect(authAdapter.requestedUris, hasLength(1));
      expect(cdnAdapter.requestedUris, hasLength(2));
    });
  });
}

class _RecordingAdapter implements dio.HttpClientAdapter {
  _RecordingAdapter(this.payload);

  final String payload;
  final List<Uri> requestedUris = [];

  @override
  Future<dio.ResponseBody> fetch(
    dio.RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    requestedUris.add(options.uri);
    final bytes = Uint8List.fromList(utf8.encode(payload));
    return dio.ResponseBody.fromBytes(
      bytes,
      200,
      headers: {
        'content-type': ['application/octet-stream'],
        'content-length': ['${bytes.length}'],
      },
    );
  }

  @override
  void close({bool force = false}) {}
}
