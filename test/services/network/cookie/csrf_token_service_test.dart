import 'package:flutter_test/flutter_test.dart';
import 'package:fluxseek/services/network/cookie/cookie_jar_service.dart';
import 'package:fluxseek/services/network/cookie/csrf_token_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    await CsrfTokenService().reset();
  });

  group('CookieJarService cookie classification', () {
    test('uses session as sole sessionCookieNames entry and excludes anti-bot cookies', () {
      expect(CookieJarService.sessionCookieNames, equals(const {'session'}));
      expect(CookieJarService.sessionCookieNames, isNot(contains('_t')));
      expect(
        CookieJarService.sessionCookieNames,
        isNot(contains('_forum_session')),
      );
      for (final name in const ['smac', 'hmti_', 'fog']) {
        expect(CookieJarService.sessionCookieNames, isNot(contains(name)));
        expect(CookieJarService.antiBotCookieNames, contains(name));
        expect(CookieJarService.criticalCookieNames, contains(name));
      }
      expect(CookieJarService.criticalCookieNames, contains('cf_clearance'));
    });
  });

  group('CsrfTokenService', () {
    test('persists, restores, clears, and resets csrf and security tokens', () async {
      final service = CsrfTokenService();

      service.setCsrfToken('  csrf_val_1  ');
      service.setSecurityToken('  sec_val_1  ');
      await Future<void>.delayed(Duration.zero);

      expect(service.csrfToken, 'csrf_val_1');
      expect(service.securityToken, 'sec_val_1');

      service.clearCsrfToken();
      await Future<void>.delayed(Duration.zero);
      expect(service.csrfToken, isNull);
      expect(service.securityToken, 'sec_val_1');

      service.clearSecurityToken();
      await Future<void>.delayed(Duration.zero);
      expect(service.securityToken, isNull);

      service.setCsrfToken('csrf_val_2');
      service.setSecurityToken('sec_val_2');
      await service.reset();
      expect(service.csrfToken, isNull);
      expect(service.securityToken, isNull);

      await service.init();
      expect(service.csrfToken, isNull);
      expect(service.securityToken, isNull);
    });

    test('ignores null, empty, and whitespace-only token updates', () {
      final service = CsrfTokenService();
      service.setCsrfToken('csrf_keep');
      service.setSecurityToken('sec_keep');

      service.setCsrfToken('');
      service.setCsrfToken('   ');
      service.setCsrfToken(null);
      service.setSecurityToken('');
      service.setSecurityToken('   ');
      service.setSecurityToken(null);

      expect(service.csrfToken, 'csrf_keep');
      expect(service.securityToken, 'sec_keep');
    });

    test('generateContentCsrfToken returns alphanumeric token of requested length', () {
      final service = CsrfTokenService();
      final token = service.generateContentCsrfToken();
      expect(token, matches(RegExp(r'^[A-Za-z0-9]{16}$')));
      expect(service.generateContentCsrfToken(24), matches(RegExp(r'^[A-Za-z0-9]{24}$')));
      expect(service.generateContentCsrfToken(0), isEmpty);
    });

    test('updateCsrfToken completes safely without network calls', () async {
      await expectLater(CsrfTokenService().updateCsrfToken(), completes);
    });
  });
}
