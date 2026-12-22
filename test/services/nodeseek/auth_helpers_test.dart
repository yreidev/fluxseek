import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fluxseek/services/network/interceptors/error_interceptor.dart';
import 'package:fluxseek/services/nodeseek/node_seek_client.dart';
import 'package:fluxseek/services/storage/resilient_secure_storage.dart';
import 'package:shared_preferences/shared_preferences.dart';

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

  group('NodeSeek stored username dual-read migration', () {
    setUp(() {
      SharedPreferences.setMockInitialValues({});
    });

    test('uses nodeseek_username directly when present', () async {
      final fake = _InMemorySecureStorage({
        NodeSeekClient.usernameStorageKey: 'alice_new',
        NodeSeekClient.legacyUsernameStorageKey: 'alice_old',
      });
      final storage = ResilientSecureStorage(secureStorage: fake);

      final username = await readAndMigrateStoredUsername(storage);

      expect(username, 'alice_new');
      expect(fake.values[NodeSeekClient.usernameStorageKey], 'alice_new');
    });

    test(
      'migrates legacy linux_do_username to nodeseek_username and deletes legacy key',
      () async {
        final fake = _InMemorySecureStorage({
          NodeSeekClient.legacyUsernameStorageKey: 'legacy_user',
        });
        final storage = ResilientSecureStorage(secureStorage: fake);

        final username = await readAndMigrateStoredUsername(storage);

        expect(username, 'legacy_user');
        expect(fake.values[NodeSeekClient.usernameStorageKey], 'legacy_user');
        expect(
          fake.values.containsKey(NodeSeekClient.legacyUsernameStorageKey),
          isFalse,
        );
      },
    );

    test('returns null when neither username key exists', () async {
      final fake = _InMemorySecureStorage({});
      final storage = ResilientSecureStorage(secureStorage: fake);

      final username = await readAndMigrateStoredUsername(storage);

      expect(username, isNull);
    });
  });
}

class _InMemorySecureStorage implements FlutterSecureStorage {
  _InMemorySecureStorage(this.values);

  final Map<String, String> values;

  @override
  Future<String?> read({
    required String key,
    AppleOptions? iOptions,
    AndroidOptions? aOptions,
    LinuxOptions? lOptions,
    WebOptions? webOptions,
    AppleOptions? mOptions,
    WindowsOptions? wOptions,
  }) async => values[key];

  @override
  Future<void> write({
    required String key,
    required String? value,
    AppleOptions? iOptions,
    AndroidOptions? aOptions,
    LinuxOptions? lOptions,
    WebOptions? webOptions,
    AppleOptions? mOptions,
    WindowsOptions? wOptions,
  }) async {
    if (value == null) {
      values.remove(key);
    } else {
      values[key] = value;
    }
  }

  @override
  Future<void> delete({
    required String key,
    AppleOptions? iOptions,
    AndroidOptions? aOptions,
    LinuxOptions? lOptions,
    WebOptions? webOptions,
    AppleOptions? mOptions,
    WindowsOptions? wOptions,
  }) async {
    values.remove(key);
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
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
