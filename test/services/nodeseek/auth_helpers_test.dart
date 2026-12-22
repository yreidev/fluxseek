import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fluxseek/services/network/interceptors/error_interceptor.dart';
import 'package:fluxseek/services/nodeseek/node_seek_client.dart';

void main() {
  group('isNodeSeekUserNotFoundResponse (JSON String support)', () {
    test('matches JSON String body for HTTP 500 USER NOT FOUND', () {
      final body = jsonEncode({
        'message': 'USER NOT FOUND',
        'status': 404,
        'success': false,
      });
      expect(
        isNodeSeekUserNotFoundResponse(statusCode: 500, data: body),
        isTrue,
      );
    });

    test('rejects invalid JSON String or non-matching status', () {
      expect(
        isNodeSeekUserNotFoundResponse(statusCode: 500, data: '{not json'),
        isFalse,
      );
      expect(
        isNodeSeekUserNotFoundResponse(
          statusCode: 500,
          data: jsonEncode({
            'message': 'OTHER ERROR',
            'status': 500,
            'success': false,
          }),
        ),
        isFalse,
      );
      expect(
        isNodeSeekUserNotFoundResponse(
          statusCode: 404,
          data: jsonEncode({
            'message': 'USER NOT FOUND',
            'status': 404,
            'success': false,
          }),
        ),
        isFalse,
      );
    });
  });

  group('ErrorInterceptor NodeSeek handling', () {
    test('forwards HTTP 500 USER NOT FOUND without throwing or toasting', () async {
      final dio = Dio(BaseOptions(baseUrl: 'https://www.nodeseek.com'))
        ..httpClientAdapter = _FixedResponseAdapter(
          statusCode: 500,
          body: jsonEncode({
            'message': 'USER NOT FOUND',
            'status': 404,
            'success': false,
          }),
          contentType: 'text/plain',
        )
        ..interceptors.add(ErrorInterceptor());

      await expectLater(
        dio.post('/api/invite/buyOne', data: const {'payment': 'coin'}),
        throwsA(
          isA<DioException>().having(
            (e) => e.response?.statusCode,
            'statusCode',
            500,
          ),
        ),
      );
    });
  });
}

class _FixedResponseAdapter implements HttpClientAdapter {
  _FixedResponseAdapter({
    required this.statusCode,
    required this.body,
    required this.contentType,
  });

  final int statusCode;
  final String body;
  final String contentType;

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    return ResponseBody.fromString(
      body,
      statusCode,
      headers: {
        Headers.contentTypeHeader: [contentType],
      },
    );
  }

  @override
  void close({bool force = false}) {}
}
