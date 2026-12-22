import 'package:flutter_test/flutter_test.dart';
import 'package:fluxseek/services/navigation/back_exit_guard.dart';

void main() {
  group('BackExitGuard', () {
    test('returns false on first press and true within window', () {
      var now = DateTime(2026, 1, 1, 12, 0, 0);
      final guard = BackExitGuard(
        window: const Duration(seconds: 2),
        clock: () => now,
      );

      expect(guard.isArmed, isFalse);
      expect(guard.shouldExit(), isFalse);
      expect(guard.isArmed, isTrue);

      now = now.add(const Duration(milliseconds: 1500));
      expect(guard.shouldExit(), isTrue);
      expect(guard.isArmed, isFalse);
    });

    test('expires after window elapses', () {
      var now = DateTime(2026, 1, 1, 12, 0, 0);
      final guard = BackExitGuard(
        window: const Duration(seconds: 2),
        clock: () => now,
      );

      expect(guard.shouldExit(), isFalse);

      now = now.add(const Duration(seconds: 2));
      expect(guard.isArmed, isFalse);
      expect(guard.shouldExit(), isFalse);
      expect(guard.isArmed, isTrue);
    });

    test('reset clears armed state so resume cannot exit accidentally', () {
      var now = DateTime(2026, 1, 1, 12, 0, 0);
      final guard = BackExitGuard(
        window: const Duration(seconds: 2),
        clock: () => now,
      );

      expect(guard.shouldExit(), isFalse);
      expect(guard.isArmed, isTrue);

      guard.reset();
      expect(guard.isArmed, isFalse);

      now = now.add(const Duration(milliseconds: 200));
      expect(guard.shouldExit(), isFalse);
    });

    test('handles backward clock skew safely', () {
      var now = DateTime(2026, 1, 1, 12, 0, 10);
      final guard = BackExitGuard(
        window: const Duration(seconds: 2),
        clock: () => now,
      );

      expect(guard.shouldExit(), isFalse);

      now = now.subtract(const Duration(seconds: 1));
      expect(guard.isArmed, isFalse);
      expect(guard.shouldExit(), isFalse);
    });
  });
}
