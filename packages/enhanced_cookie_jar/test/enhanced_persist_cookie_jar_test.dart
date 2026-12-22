import 'dart:io';

import 'package:enhanced_cookie_jar/enhanced_cookie_jar.dart';
import 'package:test/test.dart';

void main() {
  group('EnhancedPersistCookieJar', () {
    late Directory tempDir;
    late EnhancedPersistCookieJar jar;

    setUp(() async {
      tempDir = await Directory.systemTemp.createTemp(
        'enhanced_cookie_jar_test_',
      );
      jar = EnhancedPersistCookieJar(
        store: FileCookieStore(tempDir.path),
      );
    });

    tearDown(() async {
      if (await tempDir.exists()) {
        await tempDir.delete(recursive: true);
      }
    });

    test('domain cookie matches subdomain requests', () async {
      await jar.saveFromSetCookieHeaders(
        Uri.parse('https://www.nodeseek.com'),
        ['cf_clearance=abc; Domain=.nodeseek.com; Path=/; Secure; HttpOnly'],
      );

      final cookies = await jar.loadForRequest(
        Uri.parse('https://sub.nodeseek.com/api/v1/status'),
      );

      expect(cookies.map((e) => e.name), contains('cf_clearance'));
    });

    test('host-only cookie only matches exact host', () async {
      await jar.saveFromSetCookieHeaders(
        Uri.parse('https://auth.nodeseek.com/signIn'),
        ['host_session=token123; Path=/; Secure; HttpOnly; SameSite=Lax'],
      );

      final exactHostCookies = await jar.loadForRequest(
        Uri.parse('https://auth.nodeseek.com/callback'),
      );
      final siblingHostCookies = await jar.loadForRequest(
        Uri.parse('https://cdn.nodeseek.com/callback'),
      );

      expect(exactHostCookies.map((e) => e.name), contains('host_session'));
      expect(
        siblingHostCookies.map((e) => e.name),
        isNot(contains('host_session')),
      );
    });

    test('invalid cookie values are encoded when converted to io.Cookie',
        () async {
      await jar.saveCanonicalCookies(
        Uri.parse('https://www.nodeseek.com'),
        [
          CanonicalCookie(
            name: 'g_state',
            value: '{"i_l":0,"i_ll":1774544311822}',
            domain: 'nodeseek.com',
            path: '/',
            originUrl: 'https://www.nodeseek.com',
            hostOnly: false,
          ),
        ],
      );

      final cookies =
          await jar.loadForRequest(Uri.parse('https://www.nodeseek.com'));
      final gState = cookies.firstWhere((e) => e.name == 'g_state');

      expect(gState.value, startsWith('~enc~'));
    });

    // =========================================================================
    // storageKey 去重：同 (name, domain, path) 不同 hostOnly 不共存
    // =========================================================================

    group('storageKey 去重', () {
      test('A1.1: hostOnly=false → hostOnly=true 替换，不共存', () async {
        // 先存 domain cookie (hostOnly=false)
        await jar.saveCanonicalCookies(
          Uri.parse('https://www.nodeseek.com'),
          [
            CanonicalCookie(
              name: 'session',
              value: 'old',
              domain: '.nodeseek.com',
              path: '/',
              hostOnly: false,
              originUrl: 'https://www.nodeseek.com',
            ),
          ],
        );

        // 再存 host-only cookie (hostOnly=true)
        await jar.saveCanonicalCookies(
          Uri.parse('https://www.nodeseek.com'),
          [
            CanonicalCookie(
              name: 'session',
              value: 'new',
              domain: 'nodeseek.com',
              path: '/',
              hostOnly: true,
              originUrl: 'https://www.nodeseek.com',
            ),
          ],
        );

        final all = await jar.readAllCookies();
        final sessionCookies = all.where((c) => c.name == 'session').toList();
        expect(sessionCookies.length, 1, reason: '同名 cookie 只保留一份');
        expect(sessionCookies.first.value, 'new');
        expect(sessionCookies.first.hostOnly, true);
      });

      test('A1.2: hostOnly=true → hostOnly=false 替换', () async {
        await jar.saveCanonicalCookies(
          Uri.parse('https://www.nodeseek.com'),
          [
            CanonicalCookie(
              name: 'session',
              value: 'host_only',
              domain: 'nodeseek.com',
              path: '/',
              hostOnly: true,
              originUrl: 'https://www.nodeseek.com',
            ),
          ],
        );

        await jar.saveCanonicalCookies(
          Uri.parse('https://www.nodeseek.com'),
          [
            CanonicalCookie(
              name: 'session',
              value: 'domain',
              domain: '.nodeseek.com',
              path: '/',
              hostOnly: false,
              originUrl: 'https://www.nodeseek.com',
            ),
          ],
        );

        final all = await jar.readAllCookies();
        final sessionCookies = all.where((c) => c.name == 'session').toList();
        expect(sessionCookies.length, 1);
        expect(sessionCookies.first.value, 'domain');
        expect(sessionCookies.first.hostOnly, false);
      });

      test('A1.3: 不同 domain 不互相覆盖', () async {
        await jar.saveCanonicalCookies(
          Uri.parse('https://www.nodeseek.com'),
          [
            CanonicalCookie(
              name: 'session',
              value: 'main',
              domain: 'nodeseek.com',
              path: '/',
              hostOnly: true,
              originUrl: 'https://www.nodeseek.com',
            ),
          ],
        );

        await jar.saveCanonicalCookies(
          Uri.parse('https://cdn.nodeseek.com'),
          [
            CanonicalCookie(
              name: 'session',
              value: 'cdn',
              domain: 'cdn.nodeseek.com',
              path: '/',
              hostOnly: true,
              originUrl: 'https://cdn.nodeseek.com',
            ),
          ],
        );

        final all = await jar.readAllCookies();
        final sessionCookies = all.where((c) => c.name == 'session').toList();
        expect(sessionCookies.length, 2, reason: '不同域名各自独立');
      });

      test('A1.4: 不同 path 不互相覆盖', () async {
        await jar.saveCanonicalCookies(
          Uri.parse('https://www.nodeseek.com'),
          [
            CanonicalCookie(
              name: 'sid',
              value: 'root',
              domain: 'nodeseek.com',
              path: '/',
              originUrl: 'https://www.nodeseek.com',
            ),
          ],
        );

        await jar.saveCanonicalCookies(
          Uri.parse('https://www.nodeseek.com/forum'),
          [
            CanonicalCookie(
              name: 'sid',
              value: 'forum',
              domain: 'nodeseek.com',
              path: '/forum',
              originUrl: 'https://www.nodeseek.com/forum',
            ),
          ],
        );

        final all = await jar.readAllCookies();
        final sidCookies = all.where((c) => c.name == 'sid').toList();
        expect(sidCookies.length, 2);
      });

      test('A1.5: 不同 partitionKey 不互相覆盖（CHIPS）', () async {
        await jar.saveCanonicalCookies(
          Uri.parse('https://www.nodeseek.com'),
          [
            CanonicalCookie(
              name: 'session',
              value: 'no_pk',
              domain: 'nodeseek.com',
              path: '/',
              partitionKey: null,
              originUrl: 'https://www.nodeseek.com',
            ),
          ],
        );

        await jar.saveCanonicalCookies(
          Uri.parse('https://www.nodeseek.com'),
          [
            CanonicalCookie(
              name: 'session',
              value: 'with_pk',
              domain: 'nodeseek.com',
              path: '/',
              partitionKey: 'https://other.com',
              originUrl: 'https://www.nodeseek.com',
            ),
          ],
        );

        final all = await jar.readAllCookies();
        final sessionCookies = all.where((c) => c.name == 'session').toList();
        expect(sessionCookies.length, 2, reason: '不同 partitionKey 各自独立');
      });

      test('A1.6: 完全相同 storageKey 正常覆盖', () async {
        await jar.saveCanonicalCookies(
          Uri.parse('https://www.nodeseek.com'),
          [
            CanonicalCookie(
              name: 'session',
              value: 'old',
              domain: 'nodeseek.com',
              path: '/',
              hostOnly: true,
              originUrl: 'https://www.nodeseek.com',
            ),
          ],
        );

        await jar.saveCanonicalCookies(
          Uri.parse('https://www.nodeseek.com'),
          [
            CanonicalCookie(
              name: 'session',
              value: 'new',
              domain: 'nodeseek.com',
              path: '/',
              hostOnly: true,
              originUrl: 'https://www.nodeseek.com',
            ),
          ],
        );

        final all = await jar.readAllCookies();
        final sessionCookies = all.where((c) => c.name == 'session').toList();
        expect(sessionCookies.length, 1);
        expect(sessionCookies.first.value, 'new');
      });
    });

    // =========================================================================
    // domain 归一化
    // =========================================================================

    group('domain 归一化', () {
      test('A2.5: .nodeseek.com 和 nodeseek.com 视为同一域名', () async {
        await jar.saveCanonicalCookies(
          Uri.parse('https://www.nodeseek.com'),
          [
            CanonicalCookie(
              name: 'session',
              value: 'with_dot',
              domain: '.nodeseek.com',
              path: '/',
              hostOnly: false,
              originUrl: 'https://www.nodeseek.com',
            ),
          ],
        );

        await jar.saveCanonicalCookies(
          Uri.parse('https://www.nodeseek.com'),
          [
            CanonicalCookie(
              name: 'session',
              value: 'without_dot',
              domain: 'nodeseek.com',
              path: '/',
              hostOnly: true,
              originUrl: 'https://www.nodeseek.com',
            ),
          ],
        );

        final all = await jar.readAllCookies();
        final sessionCookies = all.where((c) => c.name == 'session').toList();
        expect(sessionCookies.length, 1, reason: '归一化后是同一个 storageKey');
        expect(sessionCookies.first.value, 'without_dot');
      });
    });

    // =========================================================================
    // saveFromResponse: io.Cookie → CanonicalCookie hostOnly 解析
    // =========================================================================

    group('saveFromResponse hostOnly 解析', () {
      test('A4.1: domain=null → hostOnly=true', () async {
        final cookie = Cookie('session', 'token')..path = '/';
        await jar
            .saveFromResponse(Uri.parse('https://www.nodeseek.com'), [cookie]);

        final all = await jar.readAllCookies();
        final session = all.firstWhere((c) => c.name == 'session');
        expect(session.hostOnly, true);
      });

      test('A4.2: domain=".nodeseek.com" → hostOnly=false', () async {
        final cookie = Cookie('session', 'token')
          ..domain = '.nodeseek.com'
          ..path = '/';
        await jar
            .saveFromResponse(Uri.parse('https://www.nodeseek.com'), [cookie]);

        final all = await jar.readAllCookies();
        final session = all.firstWhere((c) => c.name == 'session');
        expect(session.hostOnly, false);
      });

      test('A4.3: domain="nodeseek.com" → hostOnly=false', () async {
        final cookie = Cookie('session', 'token')
          ..domain = 'nodeseek.com'
          ..path = '/';
        await jar
            .saveFromResponse(Uri.parse('https://www.nodeseek.com'), [cookie]);

        final all = await jar.readAllCookies();
        final session = all.firstWhere((c) => c.name == 'session');
        expect(session.hostOnly, false);
      });

      test('A4.4: domain="" → hostOnly=true', () async {
        final cookie = Cookie('session', 'token')
          ..domain = ''
          ..path = '/';
        await jar
            .saveFromResponse(Uri.parse('https://www.nodeseek.com'), [cookie]);

        final all = await jar.readAllCookies();
        final session = all.firstWhere((c) => c.name == 'session');
        expect(session.hostOnly, true);
      });
    });

    // =========================================================================
    // loadForRequest 匹配
    // =========================================================================

    group('loadForRequest 匹配', () {
      test('A3.1: host-only cookie 不匹配子域名', () async {
        await jar.saveFromSetCookieHeaders(
          Uri.parse('https://www.nodeseek.com'),
          ['session=token; Path=/; Secure; HttpOnly'],
        );

        final cookies = await jar.loadForRequest(
          Uri.parse('https://cdn.nodeseek.com/image.png'),
        );
        expect(cookies.map((e) => e.name), isNot(contains('session')));
      });

      test('A3.3: host-only cookie 精确匹配主域名', () async {
        await jar.saveFromSetCookieHeaders(
          Uri.parse('https://www.nodeseek.com'),
          ['session=token; Path=/; Secure; HttpOnly'],
        );

        final cookies = await jar.loadForRequest(
          Uri.parse('https://www.nodeseek.com/api/notification/unread-count'),
        );
        expect(cookies.map((e) => e.name), contains('session'));
      });

      test('A3.4: 过期 cookie 不返回', () async {
        final pastDate = DateTime.now().subtract(const Duration(days: 1));
        await jar.saveCanonicalCookies(
          Uri.parse('https://www.nodeseek.com'),
          [
            CanonicalCookie(
              name: 'expired',
              value: 'old',
              domain: 'nodeseek.com',
              path: '/',
              expiresAt: pastDate,
              originUrl: 'https://www.nodeseek.com',
            ),
          ],
        );

        final cookies = await jar.loadForRequest(
          Uri.parse('https://www.nodeseek.com'),
        );
        expect(cookies.map((e) => e.name), isNot(contains('expired')));
      });
    });

    // =========================================================================
    // 持久化
    // =========================================================================

    group('持久化', () {
      test('A5.1: session cookie 不持久化', () async {
        // 无 expires 的 cookie 是 session cookie
        await jar.saveCanonicalCookies(
          Uri.parse('https://www.nodeseek.com'),
          [
            CanonicalCookie(
              name: 'session',
              value: 'temp',
              domain: 'nodeseek.com',
              path: '/',
              originUrl: 'https://www.nodeseek.com',
            ),
          ],
        );

        // 创建新 jar 实例（模拟重启），共享同一磁盘路径
        final jar2 = EnhancedPersistCookieJar(
          store: FileCookieStore(tempDir.path),
        );
        final all = await jar2.readAllCookies();
        expect(all.where((c) => c.name == 'session'), isEmpty,
            reason: 'session cookie 不应持久化到磁盘');
      });

      test('A5.2: persistent cookie 持久化', () async {
        await jar.saveCanonicalCookies(
          Uri.parse('https://www.nodeseek.com'),
          [
            CanonicalCookie(
              name: 'persist',
              value: 'keep',
              domain: 'nodeseek.com',
              path: '/',
              expiresAt: DateTime.now().add(const Duration(days: 30)),
              originUrl: 'https://www.nodeseek.com',
            ),
          ],
        );

        final jar2 = EnhancedPersistCookieJar(
          store: FileCookieStore(tempDir.path),
        );
        final all = await jar2.readAllCookies();
        expect(all.any((c) => c.name == 'persist' && c.value == 'keep'), true);
      });

      test('A5.3: 文件损坏容错', () async {
        // 写入一个合法 cookie
        await jar.saveCanonicalCookies(
          Uri.parse('https://www.nodeseek.com'),
          [
            CanonicalCookie(
              name: 'test',
              value: 'ok',
              domain: 'nodeseek.com',
              path: '/',
              expiresAt: DateTime.now().add(const Duration(days: 1)),
              originUrl: 'https://www.nodeseek.com',
            ),
          ],
        );

        // 手动损坏文件
        final cookieFile = File('${tempDir.path}/cookies.v1.json');
        if (await cookieFile.exists()) {
          await cookieFile.writeAsString('CORRUPTED{{{');
        }

        // 新实例应优雅处理
        final jar2 = EnhancedPersistCookieJar(
          store: FileCookieStore(tempDir.path),
        );
        final all = await jar2.readAllCookies();
        expect(all, isEmpty, reason: '损坏文件返回空列表，不崩溃');
      });
    });

    // =========================================================================
    // 原有测试
    // =========================================================================

    test('redirect auth cookie stays available for same host', () async {
      await jar.saveFromSetCookieHeaders(
        Uri.parse('https://auth.nodeseek.com/signIn?next=home'),
        ['host_session=auth-token; Path=/; Secure; HttpOnly; SameSite=Lax'],
      );

      final cookies = await jar.loadForRequest(
        Uri.parse('https://auth.nodeseek.com/callback/test'),
      );

      expect(
        cookies.any(
          (cookie) =>
              cookie.name == 'host_session' && cookie.value == 'auth-token',
        ),
        isTrue,
      );
    });
    test('saveFromResponse domain cookie → loadForRequest 能读到', () async {
      final cookie = Cookie('session', 'token123')
        ..domain = '.nodeseek.com'
        ..path = '/'
        ..secure = false
        ..httpOnly = false;

      await jar
          .saveFromResponse(Uri.parse('https://www.nodeseek.com'), [cookie]);

      final loaded =
          await jar.loadForRequest(Uri.parse('https://www.nodeseek.com'));

      expect(loaded.any((c) => c.name == 'session'), true,
          reason: 'session should be loadable');
    });
  });
}
