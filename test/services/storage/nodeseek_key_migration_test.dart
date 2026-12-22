import 'dart:io';

import 'package:cookie_jar/cookie_jar.dart';
import 'package:dio/dio.dart';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fluxseek/services/migration_service.dart';
import 'package:fluxseek/services/network/cookie/app_cookie_manager.dart';
import 'package:fluxseek/services/network/cookie/cookie_jar_service.dart';
import 'package:fluxseek/services/network/cookie/csrf_token_service.dart';
import 'package:fluxseek/services/network/webview/webview_adapter_settings_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _InMemorySecureStorage extends FlutterSecureStorage {
  _InMemorySecureStorage([Map<String, String>? initial])
    : values = Map<String, String>.from(initial ?? const {});

  final Map<String, String> values;
  final List<String> readKeys = [];
  final List<String> deletedKeys = [];
  bool failAllOperations = false;

  @override
  Future<String?> read({
    required String key,
    AppleOptions? iOptions,
    AndroidOptions? aOptions,
    LinuxOptions? lOptions,
    WebOptions? webOptions,
    AppleOptions? mOptions,
    WindowsOptions? wOptions,
  }) async {
    readKeys.add(key);
    if (failAllOperations) {
      throw PlatformException(code: 'keyring_unavailable');
    }
    return values[key];
  }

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
    if (failAllOperations) {
      throw PlatformException(code: 'keyring_unavailable');
    }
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
    deletedKeys.add(key);
    if (failAllOperations) {
      throw PlatformException(code: 'keyring_unavailable');
    }
    values.remove(key);
  }
}

Map<String, Object> _completedLegacyCookieMigrations([
  Map<String, Object> extra = const {},
]) => {
  'cookie_clean_slate_v2': true,
  'cookie_clean_slate_v3': true,
  'android_native_cdp_default_off_v1': true,
  'cookie_relaxed_key_v4': true,
  ...extra,
};

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('CsrfTokenService lossless dual-read migration', () {
    test(
      'migrates linux_do_csrf_token to nodeseek_csrf_token and deletes legacy key',
      () async {
        SharedPreferences.setMockInitialValues({});
        final prefs = await SharedPreferences.getInstance();
        final storage = _InMemorySecureStorage({
          'linux_do_csrf_token': '  legacy_csrf_abc  ',
          'nodeseek_security_token': 'sec_123',
        });

        final service = CsrfTokenService.forTesting(
          secureStorage: storage,
          prefs: prefs,
        );
        await service.init();

        expect(service.csrfToken, 'legacy_csrf_abc');
        expect(service.securityToken, 'sec_123');
        expect(storage.values['nodeseek_csrf_token'], 'legacy_csrf_abc');
        expect(storage.values.containsKey('linux_do_csrf_token'), isFalse);
      },
    );

    test(
      'reads nodeseek_csrf_token directly without touching legacy key when already migrated',
      () async {
        SharedPreferences.setMockInitialValues({});
        final prefs = await SharedPreferences.getInstance();
        final storage = _InMemorySecureStorage({
          'nodeseek_csrf_token': 'current_csrf_xyz',
          'nodeseek_security_token': 'sec_456',
        });

        final service = CsrfTokenService.forTesting(
          secureStorage: storage,
          prefs: prefs,
        );
        await service.init();

        expect(service.csrfToken, 'current_csrf_xyz');
        expect(storage.readKeys, contains('nodeseek_csrf_token'));
        expect(storage.readKeys, isNot(contains('linux_do_csrf_token')));
      },
    );

    test(
      'migrates fallback SharedPreferences legacy CSRF key when secure storage fails',
      () async {
        SharedPreferences.setMockInitialValues({
          '__secure_fallback__linux_do_csrf_token': 'fallback_csrf_789',
        });
        final prefs = await SharedPreferences.getInstance();
        final storage = _InMemorySecureStorage()..failAllOperations = true;

        final service = CsrfTokenService.forTesting(
          secureStorage: storage,
          prefs: prefs,
        );
        await service.init();

        expect(service.csrfToken, 'fallback_csrf_789');
        expect(
          prefs.getString('__secure_fallback__nodeseek_csrf_token'),
          'fallback_csrf_789',
        );
        expect(
          prefs.containsKey('__secure_fallback__linux_do_csrf_token'),
          isFalse,
        );
      },
    );

    test('reset deletes both nodeseek and legacy csrf keys', () async {
      SharedPreferences.setMockInitialValues({
        '__secure_fallback__linux_do_csrf_token': 'stale_fb',
      });
      final prefs = await SharedPreferences.getInstance();
      final storage = _InMemorySecureStorage({
        'nodeseek_csrf_token': 'current_csrf',
        'linux_do_csrf_token': 'legacy_csrf',
        'nodeseek_security_token': 'sec_token',
      });

      final service = CsrfTokenService.forTesting(
        secureStorage: storage,
        prefs: prefs,
      );
      await service.reset();

      expect(storage.values, isEmpty);
      expect(
        prefs.containsKey('__secure_fallback__linux_do_csrf_token'),
        isFalse,
      );
    });
  });

  group('MigrationService secure key migration & dead prefs cleanup', () {
    test(
      'migrates linux_do_username and linux_do_csrf_token to nodeseek_* without forcing relogin',
      () async {
        SharedPreferences.setMockInitialValues(
          _completedLegacyCookieMigrations(),
        );
        final prefs = await SharedPreferences.getInstance();
        final storage = _InMemorySecureStorage({
          'linux_do_username': '  nodeseek_user  ',
          'linux_do_csrf_token': 'legacy_csrf_token_1',
        });

        await MigrationService.runAll(prefs, secureStorage: storage);

        expect(MigrationService.requiresRelogin, isFalse);
        expect(storage.values['nodeseek_username'], 'nodeseek_user');
        expect(storage.values['nodeseek_csrf_token'], 'legacy_csrf_token_1');
        expect(storage.values.containsKey('linux_do_username'), isFalse);
        expect(storage.values.containsKey('linux_do_csrf_token'), isFalse);
        expect(
          prefs.getBool(MigrationService.secureKeyMigrationMarker),
          isTrue,
        );
      },
    );

    test(
      'preserves existing nodeseek_* values and cleans stale legacy keys when both exist',
      () async {
        SharedPreferences.setMockInitialValues(
          _completedLegacyCookieMigrations(),
        );
        final prefs = await SharedPreferences.getInstance();
        final storage = _InMemorySecureStorage({
          'nodeseek_username': 'new_user',
          'linux_do_username': 'old_user',
          'nodeseek_csrf_token': 'new_csrf',
          'linux_do_csrf_token': 'old_csrf',
        });

        await MigrationService.runAll(prefs, secureStorage: storage);

        expect(MigrationService.requiresRelogin, isFalse);
        expect(storage.values['nodeseek_username'], 'new_user');
        expect(storage.values['nodeseek_csrf_token'], 'new_csrf');
        expect(storage.values.containsKey('linux_do_username'), isFalse);
        expect(storage.values.containsKey('linux_do_csrf_token'), isFalse);
      },
    );

    test(
      'migrates fallback SharedPreferences secure keys when keyring is unavailable',
      () async {
        SharedPreferences.setMockInitialValues(
          _completedLegacyCookieMigrations({
            '__secure_fallback__linux_do_username': 'fb_user',
            '__secure_fallback__linux_do_csrf_token': 'fb_csrf',
          }),
        );
        final prefs = await SharedPreferences.getInstance();
        final storage = _InMemorySecureStorage()..failAllOperations = true;

        await MigrationService.runAll(prefs, secureStorage: storage);

        expect(MigrationService.requiresRelogin, isFalse);
        expect(
          prefs.getString('__secure_fallback__nodeseek_username'),
          'fb_user',
        );
        expect(
          prefs.getString('__secure_fallback__nodeseek_csrf_token'),
          'fb_csrf',
        );
        expect(
          prefs.containsKey('__secure_fallback__linux_do_username'),
          isFalse,
        );
        expect(
          prefs.containsKey('__secure_fallback__linux_do_csrf_token'),
          isFalse,
        );
      },
    );

    test(
      'deletes all dead plaintext LDC/CDK SharedPreferences keys while keeping active prefs',
      () async {
        SharedPreferences.setMockInitialValues(
          _completedLegacyCookieMigrations({
            'ldc_reward_client_id': 'client_id_1',
            'ldc_reward_client_secret': 'plaintext_secret',
            'ldc_enabled': true,
            'cdk_enabled': true,
            'ldc_user_info': '{"balance":10}',
            'ldc_user_info_username': 'alice',
            'cdk_user_info': '{"score":20}',
            'cdk_user_info_username': 'alice',
            'pref_locale': 'zh',
          }),
        );
        final prefs = await SharedPreferences.getInstance();
        final storage = _InMemorySecureStorage();

        await MigrationService.runAll(prefs, secureStorage: storage);

        expect(MigrationService.requiresRelogin, isFalse);
        for (final deadKey in MigrationService.legacyDeadPreferenceKeys) {
          expect(
            prefs.containsKey(deadKey),
            isFalse,
            reason: '$deadKey should be deleted',
          );
        }
        expect(prefs.getString('pref_locale'), 'zh');
        expect(prefs.getBool(MigrationService.deadPrefsCleanupMarker), isTrue);
      },
    );
  });

  group('NodeSeek session cookie tracking & WebView adapter settings', () {
    test(
      'CookieJarService tracks session cookie as sole session token and ignores Discourse cookies',
      () async {
        final rawJar = CookieJar();
        final uri = Uri.parse('https://www.nodeseek.com');
        await rawJar.saveFromResponse(uri, [
          Cookie('_t', 'legacy_discourse_t')..path = '/',
          Cookie('_forum_session', 'legacy_forum_session')..path = '/',
        ]);

        final jarService = CookieJarService.forTesting(cookieJar: rawJar);
        expect(await jarService.getSessionToken(), isNull);
        expect(await jarService.getTToken(), isNull);
        expect((await jarService.getSessionTokenDiagnostics())['count'], 0);

        await rawJar.saveFromResponse(uri, [
          Cookie('session', 'nodeseek_session_abc')..path = '/',
        ]);

        expect(await jarService.getSessionToken(), 'nodeseek_session_abc');
        expect(await jarService.getTToken(), 'nodeseek_session_abc');
        final diagnostics = await jarService.getSessionTokenDiagnostics();
        expect(diagnostics['count'], 1);
        final variants = diagnostics['variants'] as List<dynamic>;
        expect((variants.single as Map<String, dynamic>)['name'], 'session');
      },
    );

    test(
      'AppCookieManager logs conflicts and deletions for session cookie only',
      () async {
        final rawJar = CookieJar();
        final uri = Uri.parse('https://www.nodeseek.com/api/account/getInfo/1');
        await rawJar.saveFromResponse(uri, [
          Cookie('_t', 'legacy_t_host')..path = '/',
          Cookie('_t', 'legacy_t_domain')
            ..domain = '.nodeseek.com'
            ..path = '/',
        ]);

        final logs = <Map<String, dynamic>>[];
        final manager = AppCookieManager(rawJar, onDiagnosticLog: logs.add);
        final options = RequestOptions(
          path: '/api/account/getInfo/1',
          baseUrl: 'https://www.nodeseek.com',
          method: 'GET',
        );

        await manager.loadCookies(options);
        expect(logs, isEmpty);

        await rawJar.saveFromResponse(uri, [
          Cookie('session', 'host_session_val')..path = '/',
          Cookie('session', 'domain_session_val')
            ..domain = '.nodeseek.com'
            ..path = '/',
        ]);

        final header = await manager.loadCookies(options);
        expect(header, contains('session=host_session_val'));
        expect(header, isNot(contains('domain_session_val')));
        expect(
          logs.map((e) => e['event']),
          containsAll(const [
            'duplicate_session_cookie_on_request',
            'session_cookie_selected_for_request',
          ]),
        );

        logs.clear();
        await manager.saveCookies(
          Response<void>(
            requestOptions: options,
            statusCode: 200,
            headers: Headers.fromMap({
              HttpHeaders.setCookieHeader: [
                '_t=legacy; Path=/',
                '_forum_session=legacy; Path=/',
                'session=del; Path=/',
              ],
            }),
          ),
        );
        expect(logs.length, 1);
        expect(logs.single['event'], 'session_cookie_deleted');
        expect(logs.single['cookieName'], 'session');
      },
    );

    test(
      'WebViewAdapterSettingsService routes all main-host paths without Discourse message-bus exclusion',
      () async {
        SharedPreferences.setMockInitialValues({
          'webview_adapter_enabled': true,
        });
        final prefs = await SharedPreferences.getInstance();
        final settings = WebViewAdapterSettingsService.instance;
        await settings.initialize(prefs);
        await settings.setEnabled(true);
        addTearDown(() => settings.setEnabled(false));

        expect(
          settings.shouldUseWebView(
            Uri.parse('https://www.nodeseek.com/api/notification/unread-count'),
          ),
          isTrue,
        );
        expect(
          settings.shouldUseWebView(
            Uri.parse('https://www.nodeseek.com/message-bus/test/poll'),
          ),
          isTrue,
        );
        expect(
          settings.shouldUseWebView(
            Uri.parse('https://cdn.nodeseek.com/avatar/1.png'),
          ),
          isFalse,
        );
      },
    );
  });
}
