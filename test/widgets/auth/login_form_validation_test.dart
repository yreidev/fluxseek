import 'package:flutter_test/flutter_test.dart';
import 'package:fluxseek/widgets/auth/login_form.dart';
import 'package:fluxseek/widgets/auth/two_factor_dialog.dart';

void main() {
  group('LoginForm validators', () {
    test('validateLoginUsername rejects blank input', () {
      expect(validateLoginUsername(null), isNotNull);
      expect(validateLoginUsername(''), isNotNull);
      expect(validateLoginUsername('   '), isNotNull);
      expect(validateLoginUsername('alice'), isNull);
    });

    test('validateLoginPassword rejects empty input', () {
      expect(validateLoginPassword(null), isNotNull);
      expect(validateLoginPassword(''), isNotNull);
      expect(validateLoginPassword('s3cr3t'), isNull);
    });

    test('validateEmail validates basic email format', () {
      expect(validateEmail(null), isNotNull);
      expect(validateEmail('not-an-email'), isNotNull);
      expect(validateEmail('a@b'), isNotNull);
      expect(validateEmail('alice@nodeseek.com'), isNull);
    });

    test('validateEmailCode rejects blank input', () {
      expect(validateEmailCode(null), isNotNull);
      expect(validateEmailCode('  '), isNotNull);
      expect(validateEmailCode('123456'), isNull);
    });

    test('validateOtpCode requires exactly 6 digits', () {
      expect(validateOtpCode(null), isNotNull);
      expect(validateOtpCode('12345'), isNotNull);
      expect(validateOtpCode('1234567'), isNotNull);
      expect(validateOtpCode('12a456'), isNotNull);
      expect(validateOtpCode('123456'), isNull);
      expect(validateOtpCode(' 009911 '), isNull);
    });
  });
}
