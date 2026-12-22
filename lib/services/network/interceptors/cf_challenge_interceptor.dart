import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';

import '../../../l10n/s.dart';
import '../../app_logger.dart';
import '../../cf_challenge_logger.dart';
import '../../cf_challenge_service.dart';
import '../../cf_clearance_authority.dart';
import '../../cf_clearance_refresh_service.dart';
import '../adapters/webview_http_adapter.dart';
import '../../nodeseek/node_seek_service.dart';
import '../cookie/boundary_sync_service.dart';
import '../cookie/cookie_jar_service.dart';
import '../exceptions/api_exception.dart';

/// Cloudflare 验证拦截器
///
/// 识别两类 CF 挑战信号：
/// 1. `403` + `server: cloudflare` + `text/html` + (`cf-mitigated: challenge` 或挑战体特征)
/// 2. `429` + `cf-mitigated: challenge`（避免把 CF 速率挑战误判为普通 429）
class CfChallengeInterceptor extends Interceptor {
  CfChallengeInterceptor({required this.dio, required this.cookieJarService});

  final Dio dio;
  final CookieJarService cookieJarService;

  /// 共享的 cookie 同步 Future：验证成功后只执行一次 sync
  static Future<bool>? _activeSyncFuture;

  Future<bool> _syncCookiesOnce() async {
    if (_activeSyncFuture != null) return _activeSyncFuture!;

    _activeSyncFuture = _doSync();
    try {
      return await _activeSyncFuture!;
    } finally {
      _activeSyncFuture = null;
    }
  }

  Future<bool> _doSync() async {
    String? cfClearance = await cookieJarService.getCfClearance();
    if (cfClearance != null && cfClearance.isNotEmpty) {
      CfChallengeLogger.log(
        '[INTERCEPTOR] cf_clearance already in CookieJar: ${cfClearance.length} chars',
      );
      return true;
    }

    await Future.delayed(const Duration(milliseconds: 1500));
    await BoundarySyncService.instance.syncFromWebView(
      cookieNames: const {'cf_clearance'},
    );

    for (var i = 0; i < 3; i++) {
      cfClearance = await cookieJarService.getCfClearance();
      if (cfClearance != null && cfClearance.isNotEmpty) break;
      debugPrint('[Dio] cf_clearance not found, retry ${i + 1}/3...');
      await Future.delayed(const Duration(milliseconds: 500));
      await BoundarySyncService.instance.syncFromWebView(
        cookieNames: const {'cf_clearance'},
      );
    }

    if (cfClearance == null || cfClearance.isEmpty) {
      CfChallengeLogger.log('[INTERCEPTOR] cf_clearance not found after sync');
      return false;
    }

    CfClearanceAuthority.instance.record(
      cfClearance,
      source: CfClearanceSource.challenge,
    );
    CfChallengeLogger.log(
      '[INTERCEPTOR] cf_clearance verified: ${cfClearance.length} chars',
    );
    return true;
  }

  /// 综合状态码、响应头 + 响应体判断是否是 CF 挑战响应。
  static bool isCfChallengeResponse(Response? response) {
    if (response == null) return false;

    final statusCode = response.statusCode;
    final headers = response.headers;
    final cfMitigated = (headers.value('cf-mitigated') ?? '').toLowerCase();

    // 429 且携带 cf-mitigated: challenge 明确为 CF 挑战。
    if (statusCode == 429) {
      return cfMitigated.contains('challenge');
    }

    if (statusCode != 403) return false;

    // 403 必须来自 Cloudflare（server: cloudflare）
    final server = (headers.value('server') ?? '').toLowerCase();
    if (!server.contains('cloudflare')) return false;

    // Content-Type 必须是 HTML（站点自身的 403 返回 JSON）
    final contentType = (headers.value('content-type') ?? '').toLowerCase();
    if (!contentType.contains('text/html')) return false;

    // 有 cf-mitigated: challenge 头直接确认
    if (cfMitigated.contains('challenge')) return true;

    // 兜底：检查响应体特征
    return CfChallengeService.isCfChallenge(response.data);
  }

  @override
  Future<void> onError(
    DioException err,
    ErrorInterceptorHandler handler,
  ) async {
    final statusCode = err.response?.statusCode;
    final skipCfChallenge = err.requestOptions.extra['skipCfChallenge'] == true;

    if ((statusCode == 403 || statusCode == 429) &&
        !skipCfChallenge &&
        isCfChallengeResponse(err.response)) {
      CfClearanceRefreshService().extractAndUpdateSitekey(
        err.response?.data?.toString() ?? '',
      );
      CfClearanceRefreshService().stop();

      // 撞盾立即解除在位值保护窗，允许新过盾值接管。
      final staleValue = await cookieJarService.getCfClearance();
      CfClearanceAuthority.instance.markChallengeHit(
        challengedValue: staleValue,
      );

      final requestUrl = err.requestOptions.uri.toString();
      final requestMethod = err.requestOptions.method.toUpperCase();
      final requestTag = err.requestOptions.extra['requestTag']?.toString();
      final logMessage =
          'CF Challenge detected: $requestMethod $requestUrl '
          '(status=$statusCode, silent=${err.requestOptions.extra['isSilent'] == true}, '
          'tag=${requestTag ?? '-'}, skipCsrf=${err.requestOptions.extra['skipCsrf'] == true})';
      debugPrint('[Dio] $logMessage');
      AppLogger.warning(logMessage, tag: 'CfChallengeInterceptor');
      CfChallengeLogger.logInterceptorDetected(
        url: requestUrl,
        statusCode: statusCode!,
      );
      unawaited(
        CfChallengeLogger.logAccessIps(url: requestUrl, context: 'interceptor'),
      );

      final cfService = CfChallengeService();
      await cfService.ensurePrefsLoaded();

      // 用户已关闭自动验证弹窗时不再打扰，仅提示去网络设置手动验证。
      if (!cfService.isAutoVerifyEnabled) {
        CfChallengeLogger.log('[INTERCEPTOR] Skipped: auto verify disabled');
        CfChallengeService.showGlobalMessage(
          S.current.cfDialog_autoVerifyDisabled,
          isError: false,
        );
        return handler.reject(
          DioException(
            requestOptions: err.requestOptions,
            error: CfChallengeException(
              userCancelled: true,
              cause: 'auto_verify_disabled',
            ),
            type: DioExceptionType.unknown,
          ),
        );
      }

      if (cfService.isInCooldown) {
        debugPrint('[Dio] CF Challenge in cooldown, rejecting request');
        CfChallengeLogger.log('[INTERCEPTOR] Skipped: in cooldown');
        CfChallengeService.showGlobalMessage(
          S.current.cf_challengeFailedCooldown,
        );
        return handler.reject(
          DioException(
            requestOptions: err.requestOptions,
            error: CfChallengeException(inCooldown: true),
            type: DioExceptionType.unknown,
          ),
        );
      }

      final isSilent = err.requestOptions.extra['isSilent'] == true;
      final forceForeground = !isSilent;

      final result = await cfService.showManualVerify(
        null,
        forceForeground: forceForeground,
        verifyUrl: requestUrl,
        knownChallenge: true,
      );

      if (result == true) {
        final syncOk = await _syncCookiesOnce();
        if (!syncOk) {
          cfService.startCooldown();
          CfChallengeService.showGlobalMessage(
            S.current.cf_challengeNotEffective,
          );
          return handler.reject(
            DioException(
              requestOptions: err.requestOptions,
              error: CfChallengeException(cause: 'cf_clearance cookie 同步失败'),
              type: DioExceptionType.unknown,
            ),
          );
        }
        // 新 cf_clearance 已同步，允许后续 SSR 请求重新尝试高速原生通道
        NodeSeekService.resetNativeSsrFallback();

        final retryOptions = err.requestOptions;
        try {
          retryOptions.extra['skipCfChallenge'] = true;
          retryOptions.extra['skipCfBlock'] = true;
          retryOptions.extra['forceWebViewAdapter'] = true;
          retryOptions.headers.remove('cookie');
          retryOptions.headers.remove('Cookie');

          final retryDio = Dio();
          final webViewAdapter = WebViewHttpAdapter();
          retryDio.httpClientAdapter = webViewAdapter;
          Response<dynamic> response;
          try {
            response = await retryDio.fetch(retryOptions);
          } finally {
            webViewAdapter.close(force: false);
            retryDio.close(force: false);
          }
          CfChallengeLogger.logInterceptorRetry(
            url: requestUrl,
            success: true,
            statusCode: response.statusCode,
          );
          return handler.resolve(response);
        } catch (e) {
          CfChallengeLogger.logInterceptorRetry(
            url: requestUrl,
            success: false,
            error: e.toString(),
          );
          if (e is DioException) {
            return handler.reject(e);
          }
          return handler.reject(
            DioException(
              requestOptions: err.requestOptions,
              error: e,
              type: DioExceptionType.unknown,
            ),
          );
        }
      } else if (result == null) {
        if (cfService.isInCooldown) {
          CfChallengeService.showGlobalMessage(
            S.current.cf_challengeFailedCooldown,
          );
          return handler.reject(
            DioException(
              requestOptions: err.requestOptions,
              error: CfChallengeException(inCooldown: true),
              type: DioExceptionType.unknown,
            ),
          );
        }
        CfChallengeLogger.log('[INTERCEPTOR] No context available');
        CfChallengeService.showGlobalMessage(S.current.cf_cannotOpenVerifyPage);
        return handler.reject(
          DioException(
            requestOptions: err.requestOptions,
            error: CfChallengeException(cause: '无法获取 context，验证页面未展示'),
            type: DioExceptionType.unknown,
          ),
        );
      } else {
        CfChallengeLogger.log('[INTERCEPTOR] User cancelled or verify failed');
        CfChallengeService.showGlobalMessage(S.current.cf_verifyIncomplete);
        return handler.reject(
          DioException(
            requestOptions: err.requestOptions,
            error: CfChallengeException(userCancelled: true),
            type: DioExceptionType.unknown,
          ),
        );
      }
    }

    handler.next(err);
  }
}
