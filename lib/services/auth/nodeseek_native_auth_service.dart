import 'dart:convert';
import 'dart:math';

import 'package:crypto/crypto.dart';
import 'package:dio/dio.dart';

import '../../constants.dart';
import '../auth_session.dart';
import '../network/cookie/cookie_jar_service.dart';
import '../network/cookie/csrf_token_service.dart';
import '../nodeseek/node_seek_client.dart';
import '../preloaded_data_service.dart';
import '../storage/resilient_secure_storage.dart';

/// 原生登录流程结果类型。
sealed class NativeAuthResult {
  const NativeAuthResult();
}

class NativeAuthSuccess extends NativeAuthResult {
  const NativeAuthSuccess({required this.username});
  final String username;
}

class NativeAuthNeedTwoFactor extends NativeAuthResult {
  const NativeAuthNeedTwoFactor({required this.otpSession});
  final String otpSession;
}

class NativeAuthFailure extends NativeAuthResult {
  const NativeAuthFailure({required this.message, this.code});
  final String message;
  final String? code;
}

/// NodeSeek 原生认证服务（适配 `docs/nodeseek-api.md` §4.1）。
///
/// 说明：
/// - 密码登录：`POST /api/account/signIn`
///   - 步骤 1：`{username, password}`，携带 `x-security-token`、`x-integrity-token`、
///     `x-captcha-token`、`x-captcha-source: "turnstile"`
///   - 步骤 2（2FA）：`{otp_code, otp_session}`
/// - 邮箱验证码登录：`POST /api/email`（含 Turnstile `token`）→ `POST /api/account/emailSignIn`
/// - 注意：网页端 `x-integrity-token` 来自 FingerprintJS v5.2.0 `visitorId`；
///   若站点风控拒绝本地生成的设备指纹，UI 始终提供一键回退到 `WebViewLoginPage`。
class NodeSeekNativeAuthService {
  NodeSeekNativeAuthService({
    this._dio,
    this._tokenService,
    this._cookieJar,
    this._storage,
  });

  static final NodeSeekNativeAuthService instance = NodeSeekNativeAuthService();

  /// NodeSeek Turnstile siteKey（对齐 `docs/nodeseek-api.md` §1.1 / §1.5）。
  static const String prodTurnstileSiteKey = '0x4AAAAAAAaNy7leGjewpVyR';
  static const String localTurnstileSiteKey = '0x4AAAAAACYfzKxNfR026Cpk';

  static String get activeTurnstileSiteKey {
    final host = Uri.tryParse(AppConstants.baseUrl)?.host ?? '';
    if (host == 'localhost' || host == '127.0.0.1') {
      return localTurnstileSiteKey;
    }
    return prodTurnstileSiteKey;
  }

  static const String _integrityKey = 'nodeseek_device_integrity_id';

  final Dio? _dio;
  final CsrfTokenService? _tokenService;
  final CookieJarService? _cookieJar;
  final ResilientSecureStorage? _storage;

  Dio get _clientDio => _dio ?? NodeSeekClient().dio;
  CsrfTokenService get _tokens => _tokenService ?? CsrfTokenService();
  CookieJarService get _cookies => _cookieJar ?? CookieJarService();
  ResilientSecureStorage get _secureStorage =>
      _storage ?? ResilientSecureStorage();

  Future<String> _getOrCreateIntegrityToken() async {
    final existing = await _secureStorage.read(key: _integrityKey);
    if (existing != null && existing.length == 32) {
      return existing;
    }
    final random = Random.secure();
    final bytes = List<int>.generate(32, (_) => random.nextInt(256));
    final digest = md5.convert(bytes).toString();
    await _secureStorage.write(key: _integrityKey, value: digest);
    return digest;
  }

  Map<String, String> _buildPreLoginHeaders({
    required String integrityToken,
    String? captchaToken,
  }) {
    final securityToken = _tokens.securityToken;
    return {
      Headers.contentTypeHeader: Headers.jsonContentType,
      'x-integrity-token': integrityToken,
      if (securityToken != null && securityToken.isNotEmpty)
        'x-security-token': securityToken,
      if (captchaToken != null && captchaToken.isNotEmpty) ...{
        'x-captcha-token': captchaToken,
        'x-captcha-source': 'turnstile',
      },
    };
  }

  void _captureResponseTokens(Response<dynamic> response) {
    final sec = response.headers.value('x-security-token')?.trim();
    if (sec != null && sec.isNotEmpty) {
      _tokens.setSecurityToken(sec);
    }
    final csrf = response.headers.value('x-csrf-token')?.trim();
    if (csrf != null && csrf.isNotEmpty) {
      _tokens.setCsrfToken(csrf);
    }
  }

  Map<String, dynamic>? _decodeMap(dynamic data) {
    if (data is Map<String, dynamic>) return data;
    if (data is Map) {
      return data.map((k, v) => MapEntry(k.toString(), v));
    }
    if (data is String) {
      final trimmed = data.trim();
      if (trimmed.startsWith('{')) {
        try {
          final decoded = jsonDecode(trimmed);
          if (decoded is Map<String, dynamic>) return decoded;
          if (decoded is Map) {
            return decoded.map((k, v) => MapEntry(k.toString(), v));
          }
        } catch (_) {
          return null;
        }
      }
    }
    return null;
  }

  Future<NativeAuthResult> _finalizeSession(String fallbackUsername) async {
    final sessionValue = await _cookies.getCookieValue('session');
    if (sessionValue == null || sessionValue.isEmpty) {
      return const NativeAuthFailure(
        message: '未收到有效会话 Cookie，请改用网页登录',
        code: 'MISSING_SESSION',
      );
    }

    AuthSession().advance();
    final client = NodeSeekClient();
    client.setToken(sessionValue);
    await PreloadedDataService().refresh();

    final rawUser = PreloadedDataService().currentUserSync;
    final resolvedUsername =
        rawUser?['member_name']?.toString() ??
        rawUser?['username']?.toString() ??
        fallbackUsername;
    if (resolvedUsername.isNotEmpty) {
      await client.saveUsername(resolvedUsername);
    }
    client.onLoginSuccess(sessionValue);
    return NativeAuthSuccess(username: resolvedUsername);
  }

  /// 步骤 1：账号 + 密码 + Turnstile 登录。
  Future<NativeAuthResult> signInWithPassword({
    required String username,
    required String password,
    required String captchaToken,
  }) async {
    try {
      final integrity = await _getOrCreateIntegrityToken();
      final response = await _clientDio.post(
        '/api/account/signIn',
        data: {'username': username.trim(), 'password': password},
        options: Options(
          headers: _buildPreLoginHeaders(
            integrityToken: integrity,
            captchaToken: captchaToken,
          ),
          extra: const {'skipAuthCheck': true, 'skipCsrf': true},
          validateStatus: (status) => status != null && status < 600,
        ),
      );
      _captureResponseTokens(response);
      final map = _decodeMap(response.data);
      if (map == null) {
        return NativeAuthFailure(
          message: '服务器返回异常 (${response.statusCode})',
          code: 'HTTP_${response.statusCode}',
        );
      }
      if (map['need2FA'] == true) {
        final otpSession = map['otpSession']?.toString() ?? '';
        if (otpSession.isEmpty) {
          return const NativeAuthFailure(
            message: '缺少 2FA 会话标识，请改用网页登录',
            code: 'MISSING_OTP_SESSION',
          );
        }
        return NativeAuthNeedTwoFactor(otpSession: otpSession);
      }
      if (map['success'] == true) {
        return await _finalizeSession(username.trim());
      }
      return NativeAuthFailure(
        message:
            map['message']?.toString() ??
            map['error']?.toString() ??
            'HTTP ${response.statusCode}',
        code: map['error']?.toString(),
      );
    } on DioException catch (e) {
      return NativeAuthFailure(
        message: _extractDioMessage(e),
        code: e.response?.statusCode?.toString(),
      );
    } catch (e) {
      return NativeAuthFailure(message: e.toString());
    }
  }

  /// 步骤 2：提交 6 位 TOTP 验证码完成登录。
  Future<NativeAuthResult> verifyTwoFactor({
    required String otpCode,
    required String otpSession,
    required String fallbackUsername,
  }) async {
    try {
      final integrity = await _getOrCreateIntegrityToken();
      final response = await _clientDio.post(
        '/api/account/signIn',
        data: {'otp_code': otpCode.trim(), 'otp_session': otpSession},
        options: Options(
          headers: _buildPreLoginHeaders(integrityToken: integrity),
          extra: const {'skipAuthCheck': true, 'skipCsrf': true},
          validateStatus: (status) => status != null && status < 600,
        ),
      );
      _captureResponseTokens(response);
      final map = _decodeMap(response.data);
      if (map != null && map['success'] == true) {
        return await _finalizeSession(fallbackUsername);
      }
      final errCode = map?['error']?.toString();
      return NativeAuthFailure(
        message: map?['message']?.toString() ?? errCode ?? '2FA 验证失败',
        code: errCode,
      );
    } on DioException catch (e) {
      return NativeAuthFailure(
        message: _extractDioMessage(e),
        code: e.response?.statusCode?.toString(),
      );
    } catch (e) {
      return NativeAuthFailure(message: e.toString());
    }
  }

  /// 发送邮箱登录验证码（需 Turnstile token）。
  Future<({bool success, String? message})> sendEmailSignInCode({
    required String email,
    required String captchaToken,
  }) async {
    try {
      final response = await _clientDio.post(
        '/api/email',
        data: {
          'email': email.trim(),
          'mode': 'email',
          'token': captchaToken,
          'source': 'turnstile',
          'version': 'v3',
        },
        options: Options(
          headers: const {Headers.contentTypeHeader: Headers.jsonContentType},
          extra: const {'skipAuthCheck': true, 'skipCsrf': true},
          validateStatus: (status) => status != null && status < 600,
        ),
      );
      final map = _decodeMap(response.data);
      if (map != null && map['success'] == true) {
        return (success: true, message: map['message']?.toString());
      }
      return (
        success: false,
        message: map?['message']?.toString() ?? 'HTTP ${response.statusCode}',
      );
    } on DioException catch (e) {
      return (success: false, message: _extractDioMessage(e));
    } catch (e) {
      return (success: false, message: e.toString());
    }
  }

  /// 邮箱验证码登录（无 Turnstile 头）。
  Future<NativeAuthResult> signInWithEmailCode({
    required String email,
    required String code,
  }) async {
    try {
      final integrity = await _getOrCreateIntegrityToken();
      final response = await _clientDio.post(
        '/api/account/emailSignIn',
        data: {'email': email.trim(), 'code': code.trim()},
        options: Options(
          headers: _buildPreLoginHeaders(integrityToken: integrity),
          extra: const {'skipAuthCheck': true, 'skipCsrf': true},
          validateStatus: (status) => status != null && status < 600,
        ),
      );
      _captureResponseTokens(response);
      final map = _decodeMap(response.data);
      if (map != null && map['success'] == true) {
        return await _finalizeSession(email.trim());
      }
      return NativeAuthFailure(
        message: map?['message']?.toString() ?? 'HTTP ${response.statusCode}',
        code: map?['error']?.toString(),
      );
    } on DioException catch (e) {
      return NativeAuthFailure(
        message: _extractDioMessage(e),
        code: e.response?.statusCode?.toString(),
      );
    } catch (e) {
      return NativeAuthFailure(message: e.toString());
    }
  }

  String _extractDioMessage(DioException e) {
    final map = _decodeMap(e.response?.data);
    final msg = map?['message']?.toString();
    if (msg != null && msg.isNotEmpty) return msg;
    return e.message ?? e.type.name;
  }
}
