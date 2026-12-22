import 'dart:async';
import 'dart:math';

import '../../storage/resilient_secure_storage.dart';

/// NodeSeek Token 持久化服务。
///
/// 管理：
/// - `csrf_token`（来自 `x-csrf-token` 响应头，用于 `POST /api/invite/buyOne`）
/// - `security_token`（来自 `x-security-token` 响应头，用于登录/注册接口）
/// - 内容写接口随机 16 位 `csrf-token` 生成（对齐 `markdownEditor` `e4(16)`）
///
/// 切勿记录原始 token 值。
class CsrfTokenService {
  static final CsrfTokenService _instance = CsrfTokenService._internal();
  factory CsrfTokenService() => _instance;
  CsrfTokenService._internal() : _storage = ResilientSecureStorage();

  static const String _csrfTokenKey = 'linux_do_csrf_token';
  static const String _securityTokenKey = 'nodeseek_security_token';
  static const String _tokenAlphabet =
      'ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789';

  final ResilientSecureStorage _storage;
  final Random _random = _createRandom();

  String? _csrfToken;
  String? _securityToken;

  static Random _createRandom() {
    try {
      return Random.secure();
    } catch (_) {
      return Random();
    }
  }

  String? get csrfToken => _csrfToken;
  String? get securityToken => _securityToken;

  /// 初始化：从本地存储恢复 CSRF token 与 security token
  Future<void> init() async {
    final rawCsrf = await _storage.read(key: _csrfTokenKey);
    if (rawCsrf != null && rawCsrf.trim().isNotEmpty) {
      _csrfToken = rawCsrf.trim();
    }
    final rawSecurity = await _storage.read(key: _securityTokenKey);
    if (rawSecurity != null && rawSecurity.trim().isNotEmpty) {
      _securityToken = rawSecurity.trim();
    }
  }

  void setCsrfToken(String? token) {
    final trimmed = token?.trim();
    if (trimmed == null || trimmed.isEmpty) return;
    _csrfToken = trimmed;
    unawaited(_storage.write(key: _csrfTokenKey, value: trimmed));
  }

  void clearCsrfToken() {
    _csrfToken = null;
    unawaited(_storage.delete(key: _csrfTokenKey));
  }

  void setSecurityToken(String? token) {
    final trimmed = token?.trim();
    if (trimmed == null || trimmed.isEmpty) return;
    _securityToken = trimmed;
    unawaited(_storage.write(key: _securityTokenKey, value: trimmed));
  }

  void clearSecurityToken() {
    _securityToken = null;
    unawaited(_storage.delete(key: _securityTokenKey));
  }

  /// 生成 NodeSeek 内容写接口使用的随机 `csrf-token`（`[A-Za-z0-9]`）。
  String generateContentCsrfToken([int length = 16]) {
    if (length <= 0) return '';
    final buffer = StringBuffer();
    for (var i = 0; i < length; i++) {
      buffer.write(_tokenAlphabet[_random.nextInt(_tokenAlphabet.length)]);
    }
    return buffer.toString();
  }

  /// NodeSeek 不存在 Discourse 的 `GET /session/csrf`，保留安全空实现以兼容旧调用方。
  ///
  /// - `x-csrf-token` 与 `x-security-token` 仅从登录/注册/改密等响应头持久化
  /// - 内容写接口使用 [generateContentCsrfToken] 生成前端随机 `csrf-token`
  Future<void> updateCsrfToken() async {}

  /// 重置（登出时调用）
  Future<void> reset() async {
    _csrfToken = null;
    _securityToken = null;
    await _storage.delete(key: _csrfTokenKey);
    await _storage.delete(key: _securityTokenKey);
  }
}
