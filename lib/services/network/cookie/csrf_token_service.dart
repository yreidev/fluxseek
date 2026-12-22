import 'dart:async';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:shared_preferences/shared_preferences.dart';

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

  CsrfTokenService._internal({
    FlutterSecureStorage? secureStorage,
    SharedPreferences? prefs,
  }) : _secureStorage =
           secureStorage ??
           const FlutterSecureStorage(
             mOptions: MacOsOptions(usesDataProtectionKeychain: false),
           ),
       _injectedPrefs = prefs;

  @visibleForTesting
  factory CsrfTokenService.forTesting({
    FlutterSecureStorage? secureStorage,
    SharedPreferences? prefs,
  }) => CsrfTokenService._internal(
    secureStorage: secureStorage,
    prefs: prefs,
  );

  static const String _csrfTokenKey = 'linux_do_csrf_token';
  static const String _securityTokenKey = 'nodeseek_security_token';
  static const String _fallbackPrefix = '__secure_fallback__';
  static const String _tokenAlphabet =
      'ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789';

  final FlutterSecureStorage _secureStorage;
  SharedPreferences? _injectedPrefs;
  bool _secureStorageUnavailable = false;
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

  /// 初始化：并行从本地安全存储恢复 CSRF token 与 security token
  Future<void> init({SharedPreferences? prefs}) async {
    if (prefs != null) {
      _injectedPrefs = prefs;
    }
    final results = await Future.wait<String?>([
      _readToken(_csrfTokenKey),
      _readToken(_securityTokenKey),
    ]);
    final rawCsrf = results[0]?.trim();
    if (rawCsrf != null && rawCsrf.isNotEmpty) {
      _csrfToken = rawCsrf;
    }
    final rawSecurity = results[1]?.trim();
    if (rawSecurity != null && rawSecurity.isNotEmpty) {
      _securityToken = rawSecurity;
    }
  }

  void setCsrfToken(String? token) {
    final trimmed = token?.trim();
    if (trimmed == null || trimmed.isEmpty) return;
    _csrfToken = trimmed;
    unawaited(_writeToken(_csrfTokenKey, trimmed));
  }

  void clearCsrfToken() {
    _csrfToken = null;
    unawaited(_deleteToken(_csrfTokenKey));
  }

  void setSecurityToken(String? token) {
    final trimmed = token?.trim();
    if (trimmed == null || trimmed.isEmpty) return;
    _securityToken = trimmed;
    unawaited(_writeToken(_securityTokenKey, trimmed));
  }

  void clearSecurityToken() {
    _securityToken = null;
    unawaited(_deleteToken(_securityTokenKey));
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
    await Future.wait([
      _deleteToken(_csrfTokenKey),
      _deleteToken(_securityTokenKey),
    ]);
  }

  String _fallbackKey(String key) => '$_fallbackPrefix$key';

  Future<SharedPreferences?> _getPrefs() async {
    if (_injectedPrefs != null) return _injectedPrefs;
    try {
      return await SharedPreferences.getInstance();
    } catch (_) {
      return null;
    }
  }

  void _markFallback(String operation, String key, Object error) {
    if (!_secureStorageUnavailable) {
      debugPrint(
        '[CsrfTokenService] $operation($key) failed, fallback to SharedPreferences: $error',
      );
    }
    _secureStorageUnavailable = true;
  }

  Future<String?> _readToken(String key) async {
    if (!_secureStorageUnavailable) {
      try {
        final value = await _secureStorage.read(key: key);
        if (value != null) {
          await _removeFallbackIfPresent(key);
          return value;
        }
        final fallbackValue = await _readFallback(key);
        if (fallbackValue != null) {
          await _tryPromoteFallback(key, fallbackValue);
        }
        return fallbackValue;
      } catch (error) {
        _markFallback('read', key, error);
      }
    }
    return _readFallback(key);
  }

  Future<void> _writeToken(String key, String value) async {
    if (!_secureStorageUnavailable) {
      try {
        await _secureStorage.write(key: key, value: value);
        await _removeFallbackIfPresent(key);
        return;
      } catch (error) {
        _markFallback('write', key, error);
      }
    }
    final prefs = await _getPrefs();
    await prefs?.setString(_fallbackKey(key), value);
  }

  Future<void> _deleteToken(String key) async {
    if (!_secureStorageUnavailable) {
      try {
        await _secureStorage.delete(key: key);
      } catch (error) {
        _markFallback('delete', key, error);
      }
    }
    await _removeFallbackIfPresent(key);
  }

  Future<void> _tryPromoteFallback(String key, String value) async {
    if (_secureStorageUnavailable) return;
    try {
      await _secureStorage.write(key: key, value: value);
      await _removeFallbackIfPresent(key);
    } catch (error) {
      _markFallback('promote', key, error);
    }
  }

  Future<String?> _readFallback(String key) async {
    final prefs = await _getPrefs();
    return prefs?.getString(_fallbackKey(key));
  }

  /// 仅当 SharedPreferences 中确实存在降级键时才触发 remove，避免冗余磁盘写入。
  Future<void> _removeFallbackIfPresent(String key) async {
    final prefs = await _getPrefs();
    if (prefs == null) return;
    final fbKey = _fallbackKey(key);
    if (prefs.containsKey(fbKey)) {
      await prefs.remove(fbKey);
    }
  }
}
