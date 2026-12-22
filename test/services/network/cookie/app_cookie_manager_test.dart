import 'dart:io';

import 'package:cookie_jar/cookie_jar.dart';
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fluxseek/services/network/cookie/app_cookie_manager.dart';

void main() {
  group('AppCookieManager.loadCookies', () {
    test('忽略 RequestOptions 上残留的旧 Cookie 头，始终使用 CookieJar 最新值', () async {
      final jar = CookieJar();
      final uri = Uri.parse(
        'https://www.nodeseek.com/api/notification/unread-count',
      );
      await jar.saveFromResponse(uri, [
        Cookie('session', 'new-token')..path = '/',
      ]);

      final manager = AppCookieManager(jar);
      final options = RequestOptions(
        path: '/api/notification/unread-count',
        baseUrl: 'https://www.nodeseek.com',
        method: 'GET',
        headers: {
          HttpHeaders.cookieHeader: 'session=old-token; other=legacy',
        },
      );

      final cookieHeader = await manager.loadCookies(options);

      expect(cookieHeader, 'session=new-token');
      expect(cookieHeader, isNot(contains('old-token')));
      expect(cookieHeader, isNot(contains('other=legacy')));
    });

    test('同名同 path 冲突时优先使用 host-only session Cookie 并记录诊断日志', () async {
      final jar = CookieJar();
      final uri = Uri.parse(
        'https://www.nodeseek.com/api/notification/unread-count',
      );
      await jar.saveFromResponse(uri, [
        Cookie('session', 'host-token')..path = '/',
        Cookie('session', 'domain-token')
          ..domain = '.nodeseek.com'
          ..path = '/',
      ]);

      final logs = <Map<String, dynamic>>[];
      final manager = AppCookieManager(jar, onDiagnosticLog: logs.add);
      final options = RequestOptions(
        path: '/api/notification/unread-count',
        baseUrl: 'https://www.nodeseek.com',
        method: 'GET',
      );

      final cookieHeader = await manager.loadCookies(options);

      expect(cookieHeader, 'session=host-token');
      expect(cookieHeader, isNot(contains('domain-token')));
      expect(
        logs.map((entry) => entry['event']),
        containsAll(const [
          'duplicate_session_cookie_on_request',
          'session_cookie_selected_for_request',
        ]),
      );
    });
  });

  group('AppCookieManager.saveCookies', () {
    test('记录 NodeSeek session cookie 的更新与删除诊断日志', () async {
      final jar = CookieJar();
      final logs = <Map<String, dynamic>>[];
      final manager = AppCookieManager(jar, onDiagnosticLog: logs.add);
      final requestOptions = RequestOptions(
        path: '/api/account/signIn',
        baseUrl: 'https://www.nodeseek.com',
        method: 'POST',
      );

      await manager.saveCookies(
        Response<void>(
          requestOptions: requestOptions,
          statusCode: 200,
          headers: Headers.fromMap({
            HttpHeaders.setCookieHeader: [
              'session=fresh-session-token; Path=/; Secure; HttpOnly',
            ],
          }),
        ),
      );

      await manager.saveCookies(
        Response<void>(
          requestOptions: RequestOptions(
            path: '/api/account/signOut',
            baseUrl: 'https://www.nodeseek.com',
            method: 'POST',
          ),
          statusCode: 200,
          headers: Headers.fromMap({
            HttpHeaders.setCookieHeader: [
              'session=; Path=/; Expires=Thu, 01 Jan 1970 00:00:00 GMT',
            ],
          }),
        ),
      );

      expect(
        logs.where((e) => e['event'] == 'session_cookie_updated').length,
        1,
      );
      expect(
        logs.where((e) => e['event'] == 'session_cookie_deleted').length,
        1,
      );
      expect(logs.every((e) => e['cookieName'] == 'session'), isTrue);
    });
  });
}
