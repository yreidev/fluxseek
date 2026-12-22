import 'package:flutter_test/flutter_test.dart';
import 'package:fluxseek/services/cf_clearance_authority.dart';

void main() {
  group('CfClearanceAuthority', () {
    late DateTime now;
    late CfClearanceAuthority authority;

    setUp(() {
      now = DateTime(2026, 12, 22, 10, 0, 0);
      authority = CfClearanceAuthority(clock: () => now);
    });

    test('ignores empty candidate value', () {
      authority.record('token-v1', source: CfClearanceSource.verified);
      final decision = authority.evaluateReplacement(
        candidateValue: '   ',
        candidateSource: CfClearanceSource.webviewSync,
      );
      expect(decision.action, CfClearanceAction.ignoreEmpty);
      expect(decision.shouldPersist, isFalse);
    });

    test('allows initial write when no incumbent exists', () {
      final decision = authority.evaluateReplacement(
        candidateValue: 'token-v1',
        candidateSource: CfClearanceSource.webviewSync,
      );
      expect(decision.action, CfClearanceAction.allow);
      expect(decision.shouldPersist, isTrue);
    });

    test('protects verified token within 30m handoff window', () {
      authority.record('verified-token', source: CfClearanceSource.verified);

      now = now.add(const Duration(minutes: 29, seconds: 59));
      final syncDecision = authority.evaluateReplacement(
        candidateValue: 'stale-copy',
        candidateSource: CfClearanceSource.webviewSync,
      );
      expect(syncDecision.action, CfClearanceAction.keepIncumbent);
      expect(syncDecision.reason, 'within_handoff_window');

      final preflightDecision = authority.evaluateReplacement(
        candidateValue: 'preflight-copy',
        candidateSource: CfClearanceSource.preflight,
      );
      expect(preflightDecision.action, CfClearanceAction.keepIncumbent);
    });

    test('allows replacement after 30m handoff window elapses', () {
      authority.record('verified-token', source: CfClearanceSource.verified);
      now = now.add(const Duration(minutes: 30));

      final decision = authority.evaluateReplacement(
        candidateValue: 'new-sync-token',
        candidateSource: CfClearanceSource.webviewSync,
      );
      expect(decision.action, CfClearanceAction.allow);
      expect(decision.reason, 'handoff_window_elapsed');
    });

    test('protects /challenge token within 2m protection window', () {
      authority.record('challenge-token', source: CfClearanceSource.challenge);

      now = now.add(const Duration(seconds: 90));
      final syncDecision = authority.evaluateReplacement(
        candidateValue: 'older-token',
        candidateSource: CfClearanceSource.webviewSync,
      );
      expect(syncDecision.action, CfClearanceAction.keepIncumbent);
      expect(syncDecision.reason, 'within_challenge_protection_window');

      // 新的 verified 凭证总是允许覆盖
      final verifiedDecision = authority.evaluateReplacement(
        candidateValue: 'fresh-verified',
        candidateSource: CfClearanceSource.verified,
      );
      expect(verifiedDecision.action, CfClearanceAction.allow);
      expect(verifiedDecision.reason, 'candidate_verified');
    });

    test('allows /challenge replacement after 2m window elapses', () {
      authority.record('challenge-token', source: CfClearanceSource.challenge);
      now = now.add(const Duration(minutes: 2));

      final decision = authority.evaluateReplacement(
        candidateValue: 'next-challenge-token',
        candidateSource: CfClearanceSource.challenge,
      );
      expect(decision.action, CfClearanceAction.allow);
      expect(decision.reason, 'challenge_window_elapsed');
    });

    test('challenge hit unlocks protection immediately for matching value', () {
      authority.record('verified-token', source: CfClearanceSource.verified);

      // 并发旧请求撞盾不应解锁当前健康在位值
      authority.markChallengeHit(challengedValue: 'other-old-token');
      expect(authority.hasHealthyIncumbent, isTrue);

      // 在位值自身撞盾立即解锁
      authority.markChallengeHit(challengedValue: 'verified-token');
      expect(authority.hasHealthyIncumbent, isFalse);

      final decision = authority.evaluateReplacement(
        candidateValue: 'replacement-token',
        candidateSource: CfClearanceSource.webviewSync,
      );
      expect(decision.action, CfClearanceAction.allow);
      expect(decision.reason, 'incumbent_invalidated');
    });

    test('same value is always allowed and reset clears state', () {
      authority.record('verified-token', source: CfClearanceSource.verified);
      expect(
        authority
            .evaluateReplacement(
              candidateValue: 'verified-token',
              candidateSource: CfClearanceSource.webviewSync,
            )
            .action,
        CfClearanceAction.allow,
      );

      authority.reset();
      expect(authority.hasHealthyIncumbent, isFalse);
      expect(authority.incumbentSource, isNull);
    });
  });
}
