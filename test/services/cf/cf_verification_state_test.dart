import 'dart:ui';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fluxseek/services/cf_verification_page_palette.dart';
import 'package:fluxseek/services/network/interceptors/cf_challenge_interceptor.dart';
import 'package:fluxseek/widgets/common/cf_verification_dialog.dart';

void main() {
  group('CfVerificationState & CfVerifyPresentation', () {
    test('contains all 11 expected states with accurate flags', () {
      expect(CfVerificationState.values, hasLength(11));

      expect(CfVerificationState.noChallengeObserved.isTerminal, isTrue);
      expect(CfVerificationState.challengeCleared.isTerminal, isTrue);
      expect(CfVerificationState.failed.isTerminal, isTrue);
      expect(CfVerificationState.timedOut.isTerminal, isTrue);
      expect(CfVerificationState.autoChecking.isTerminal, isFalse);

      expect(CfVerificationState.interactionRequired.requiresUserAttention, isTrue);
      expect(CfVerificationState.interactionExpired.requiresUserAttention, isTrue);
      expect(CfVerificationState.widgetError.requiresUserAttention, isTrue);
      expect(CfVerificationState.loading.requiresUserAttention, isFalse);

      expect(CfVerificationState.widgetError.isError, isTrue);
      expect(CfVerificationState.timedOut.isError, isTrue);
      expect(CfVerificationState.challengeCleared.isError, isFalse);

      expect(CfVerificationState.loading.isBusy, isTrue);
      expect(CfVerificationState.autoChecking.isBusy, isTrue);
      expect(CfVerificationState.unconfirmed.isBusy, isTrue);
      expect(CfVerificationState.interactionRequired.isBusy, isFalse);
    });

    test('CfVerifyPresentation escalates monotonically', () {
      expect(CfVerifyPresentation.values, hasLength(4));
      expect(
        CfVerifyPresentation.escalate(
          CfVerifyPresentation.hidden,
          CfVerifyPresentation.pill,
        ),
        CfVerifyPresentation.pill,
      );
      expect(
        CfVerifyPresentation.escalate(
          CfVerifyPresentation.foreground,
          CfVerifyPresentation.pill,
        ),
        CfVerifyPresentation.foreground,
      );
      expect(
        CfVerifyPresentation.escalate(
          CfVerifyPresentation.blocking,
          CfVerifyPresentation.hidden,
        ),
        CfVerifyPresentation.blocking,
      );
      expect(CfVerifyPresentation.blocking.showsDialog, isTrue);
      expect(CfVerifyPresentation.pill.showsDialog, isFalse);
    });
  });

  group('CfChallengeInterceptor.isCfChallengeResponse', () {
    Response<dynamic> buildResponse({
      required int status,
      Map<String, List<String>> headers = const {},
      dynamic data,
    }) {
      return Response<dynamic>(
        requestOptions: RequestOptions(path: '/'),
        statusCode: status,
        headers: Headers.fromMap(headers),
        data: data,
      );
    }

    test('detects 429 with cf-mitigated: challenge', () {
      final res = buildResponse(
        status: 429,
        headers: {
          'cf-mitigated': ['challenge'],
        },
      );
      expect(CfChallengeInterceptor.isCfChallengeResponse(res), isTrue);
    });

    test('does not misclassify plain 429 rate limit as CF challenge', () {
      final res = buildResponse(
        status: 429,
        headers: {
          'server': ['cloudflare'],
          'content-type': ['application/json'],
        },
        data: {'message': 'Too many requests'},
      );
      expect(CfChallengeInterceptor.isCfChallengeResponse(res), isFalse);
    });

    test('detects 403 cloudflare html challenge', () {
      final res = buildResponse(
        status: 403,
        headers: {
          'server': ['cloudflare'],
          'content-type': ['text/html; charset=utf-8'],
          'cf-mitigated': ['challenge'],
        },
      );
      expect(CfChallengeInterceptor.isCfChallengeResponse(res), isTrue);
    });

    test('ignores 403 json from application', () {
      final res = buildResponse(
        status: 403,
        headers: {
          'server': ['cloudflare'],
          'content-type': ['application/json'],
        },
        data: {'error': 'forbidden'},
      );
      expect(CfChallengeInterceptor.isCfChallengeResponse(res), isFalse);
    });
  });

  group('cfVerificationPagePaletteScript', () {
    test('generates MutationObserver script with theme colors', () {
      final script = cfVerificationPagePaletteScript(
        background: const Color(0xFF121316),
        foreground: const Color(0xFFE6E8EC),
        isDark: true,
      );
      expect(script, contains('MutationObserver'));
      expect(script, contains('#121316'));
      expect(script, contains('#e6e8ec'));
      expect(script, contains('dark'));
    });

    test('colorToCssHex formats rgb accurately', () {
      expect(colorToCssHex(const Color(0xFF0A1B2C)), '#0a1b2c');
    });
  });
}
