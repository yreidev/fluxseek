import 'package:flutter/foundation.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../constants.dart';
import 'network/cookie/android_cdp_feature.dart';
import 'network/cookie/cookie_jar_service.dart';
import 'network/cookie/csrf_token_service.dart';

/// 迁移项定义
class Migration {
  const Migration({
    required this.key,
    required this.name,
    required this.shouldRun,
    required this.run,
  });

  /// SharedPreferences 标记键
  final String key;

  /// 迁移名称（日志用）
  final String name;

  /// 前置检查：返回 true 才真正执行
  /// 全新安装时应返回 false（没有旧数据需要迁移）
  final Future<bool> Function(SharedPreferences prefs) shouldRun;

  /// 执行迁移
  final Future<void> Function() run;
}

/// 统一迁移服务
/// 新增迁移只需在 [_buildMigrations] 列表末尾追加一条即可。
class MigrationService {
  MigrationService._();

  /// 旧版安全存储用户名键（无损迁移至 [currentUsernameKey]）
  static const String legacyUsernameKey = 'linux_do_username';

  /// 当前 NodeSeek 安全存储用户名键
  static const String currentUsernameKey = 'nodeseek_username';

  /// 旧版安全存储 CSRF token 键（无损迁移至 [currentCsrfTokenKey]）
  static const String legacyCsrfTokenKey = CsrfTokenService.legacyCsrfTokenKey;

  /// 当前 NodeSeek 安全存储 CSRF token 键
  static const String currentCsrfTokenKey = CsrfTokenService.csrfTokenKey;

  /// 一次性安全存储键迁移标记
  static const String secureKeyMigrationMarker = 'nodeseek_secure_keys_v1';

  /// 一次性废弃 LDC/CDK SharedPreferences 清理标记
  static const String deadPrefsCleanupMarker =
      'cleanup_legacy_ldc_cdk_prefs_v1';

  /// 一次性废弃全局纸张纹理开关 SharedPreferences 清理标记
  static const String legacyPaperTextureCleanupMarker =
      'cleanup_legacy_paper_texture_pref_v1';

  /// 已下线全局纸张纹理开关遗留键
  static const String legacyPaperTexturePrefKey = 'app_paper_texture_enabled';

  /// 已下线 LDC/CDK 模块遗留的明文 SharedPreferences 键列表
  static const List<String> legacyDeadPreferenceKeys = [
    'ldc_reward_client_id',
    'ldc_reward_client_secret',
    'ldc_enabled',
    'cdk_enabled',
    'ldc_user_info',
    'ldc_user_info_username',
    'cdk_user_info',
    'cdk_user_info_username',
  ];

  /// 本次启动是否需要重新登录（供 UI 弹 Dialog 用）
  static bool requiresRelogin = false;

  /// 按顺序构建迁移列表
  static List<Migration> _buildMigrations(
    SharedPreferences prefs,
    _SecureMigrationStore secureStore,
  ) => <Migration>[
    // v2: enhanced_cookie_jar 切换 — 清空旧 cookie 存储，要求重新登录
    Migration(
      key: 'cookie_clean_slate_v2',
      name: 'Cookie clean slate',
      shouldRun: (prefs) async {
        // 旧迁移标记存在 → 老用户
        if (prefs.getBool('cookie_domain_migration_v2') == true) return true;
        // 兜底：CookieJar 中有登录 token
        try {
          final jar = CookieJarService();
          if (!jar.isInitialized) await jar.initialize();
          final token = await jar.getSessionToken();
          return token != null && token.isNotEmpty;
        } catch (_) {
          return false;
        }
      },
      run: () async {
        final jar = CookieJarService();
        if (!jar.isInitialized) await jar.initialize();
        await jar.clearAll();
        requiresRelogin = true;
      },
    ),
    // v3: 浏览器优先双通道切换 — 对存量用户执行一次全量 Cookie 清理，避免旧污染状态残留。
    // 历史探针：刻意保留对 SharedPreferences 旧键 `linux_do_username` 的只读探测，
    // 以便从更早版本跨版本升级的老用户仍能被正确识别。
    Migration(
      key: 'cookie_clean_slate_v3',
      name: 'Cookie clean slate v3',
      shouldRun: (prefs) async {
        if (_hasLegacyCookieMigrationMarker(prefs)) return true;
        try {
          final jar = CookieJarService();
          if (!jar.isInitialized) await jar.initialize();
          final token = await jar.getSessionToken();
          final cfClearance = await jar.getCfClearance();
          return (token != null && token.isNotEmpty) ||
              (cfClearance != null && cfClearance.isNotEmpty) ||
              prefs.getString(legacyUsernameKey)?.isNotEmpty == true;
        } catch (_) {
          return prefs.getString(legacyUsernameKey)?.isNotEmpty == true;
        }
      },
      run: () async {
        final jar = CookieJarService();
        if (!jar.isInitialized) await jar.initialize();
        await jar.clearAll();
        requiresRelogin = true;
      },
    ),
    Migration(
      key: 'android_native_cdp_default_off_v1',
      name: 'Android native CDP default off',
      shouldRun: (prefs) async {
        return defaultTargetPlatform == TargetPlatform.android &&
            prefs.containsKey(AndroidCdpFeature.prefKey);
      },
      run: () async {
        await prefs.setBool(AndroidCdpFeature.prefKey, false);
      },
    ),
    // v4: storageKey 放宽（去掉 hostOnly）— 清理旧 cookie 防止多副本残留
    // 只要不是全新安装就清除（游客也可能有残留重复 cookie）
    Migration(
      key: 'cookie_relaxed_key_v4',
      name: 'Relaxed storageKey migration',
      shouldRun: (prefs) async {
        // 有任何旧迁移标记 = 非全新安装
        if (_hasLegacyCookieMigrationMarker(prefs)) return true;
        // jar 中有 cookie = 非全新安装
        try {
          final jar = CookieJarService();
          if (!jar.isInitialized) await jar.initialize();
          final cookies = await jar.cookieJar.loadForRequest(
            Uri.parse(AppConstants.baseUrl),
          );
          return cookies.isNotEmpty;
        } catch (_) {
          return false;
        }
      },
      run: () async {
        final jar = CookieJarService();
        if (!jar.isInitialized) await jar.initialize();
        await jar.clearAll();
        requiresRelogin = true;
      },
    ),
    // v5: 无损双读迁移安全存储旧键 `linux_do_username` -> `nodeseek_username`
    // 与 `linux_do_csrf_token` -> `nodeseek_csrf_token`（绝不触发重新登录）
    Migration(
      key: secureKeyMigrationMarker,
      name: 'NodeSeek secure key migration',
      shouldRun: (_) async {
        final hasLegacyUsername = await secureStore.containsKey(
          legacyUsernameKey,
        );
        final hasLegacyCsrf = await secureStore.containsKey(legacyCsrfTokenKey);
        return hasLegacyUsername || hasLegacyCsrf;
      },
      run: () async {
        await _migrateSecureKeyPair(
          secureStore,
          legacyKey: legacyUsernameKey,
          currentKey: currentUsernameKey,
        );
        await _migrateSecureKeyPair(
          secureStore,
          legacyKey: legacyCsrfTokenKey,
          currentKey: currentCsrfTokenKey,
        );
      },
    ),
    // v6: 清理已下线 LDC/CDK 模块遗留的明文 SharedPreferences 键
    Migration(
      key: deadPrefsCleanupMarker,
      name: 'Cleanup legacy LDC/CDK preferences',
      shouldRun: (prefs) async {
        return legacyDeadPreferenceKeys.any(prefs.containsKey);
      },
      run: () async {
        for (final key in legacyDeadPreferenceKeys) {
          if (prefs.containsKey(key)) {
            await prefs.remove(key);
          }
        }
      },
    ),
    // v7: 清理废弃的全局纸张纹理开关（现与 FluxDO 1:1 一致，仅随纸质主题自动启用）
    Migration(
      key: legacyPaperTextureCleanupMarker,
      name: 'Cleanup legacy paper texture preference',
      shouldRun: (prefs) async =>
          prefs.containsKey(legacyPaperTexturePrefKey),
      run: () async {
        await prefs.remove(legacyPaperTexturePrefKey);
      },
    ),
  ];

  static Future<void> _migrateSecureKeyPair(
    _SecureMigrationStore store, {
    required String legacyKey,
    required String currentKey,
  }) async {
    final legacyValue = await store.read(legacyKey);
    if (legacyValue == null) return;

    final trimmedLegacy = legacyValue.trim();
    if (trimmedLegacy.isEmpty) {
      await store.delete(legacyKey);
      return;
    }

    final currentValue = await store.read(currentKey);
    if (currentValue == null || currentValue.trim().isEmpty) {
      await store.write(currentKey, trimmedLegacy);
    }
    await store.delete(legacyKey);
  }

  static bool _hasLegacyCookieMigrationMarker(SharedPreferences prefs) {
    return prefs.getBool('cookie_clean_slate_v2') == true ||
        prefs.getBool('cookie_domain_migration_v2') == true;
  }

  /// 在 main() 中调用，在所有依赖持久化状态的认证/网络服务启动之前执行
  static Future<void> runAll(
    SharedPreferences prefs, {
    FlutterSecureStorage? secureStorage,
  }) async {
    requiresRelogin = false;
    final store = _SecureMigrationStore(
      prefs: prefs,
      secureStorage:
          secureStorage ??
          const FlutterSecureStorage(
            mOptions: MacOsOptions(usesDataProtectionKeychain: false),
          ),
    );
    final migrations = _buildMigrations(prefs, store);

    for (final m in migrations) {
      if (prefs.getBool(m.key) == true) continue;

      if (!await m.shouldRun(prefs)) {
        await prefs.setBool(m.key, true);
        debugPrint('[Migration] 跳过（无需迁移）: ${m.name}');
        continue;
      }

      debugPrint('[Migration] 开始: ${m.name}');
      try {
        await m.run();
        await prefs.setBool(m.key, true);
        debugPrint('[Migration] 完成: ${m.name}');
      } catch (e) {
        debugPrint('[Migration] 失败: ${m.name}, $e');
      }
    }
  }
}

/// 与 `ResilientSecureStorage` / `CsrfTokenService` 对齐的安全存储读写器，
/// 同时覆盖 `FlutterSecureStorage` 与 `__secure_fallback__` 降级键。
class _SecureMigrationStore {
  _SecureMigrationStore({
    required this.prefs,
    required this.secureStorage,
  });

  static const String _fallbackPrefix = '__secure_fallback__';

  final SharedPreferences prefs;
  final FlutterSecureStorage secureStorage;
  bool _secureStorageUnavailable = false;

  String _fallbackKey(String key) => '$_fallbackPrefix$key';

  Future<bool> containsKey(String key) async {
    if (prefs.containsKey(_fallbackKey(key))) {
      return true;
    }
    if (!_secureStorageUnavailable) {
      try {
        final value = await secureStorage.read(key: key);
        if (value != null) return true;
      } catch (error) {
        _markFallback('read', key, error);
      }
    }
    return false;
  }

  Future<String?> read(String key) async {
    if (!_secureStorageUnavailable) {
      try {
        final value = await secureStorage.read(key: key);
        if (value != null) {
          return value;
        }
      } catch (error) {
        _markFallback('read', key, error);
      }
    }
    return prefs.getString(_fallbackKey(key));
  }

  Future<void> write(String key, String value) async {
    if (!_secureStorageUnavailable) {
      try {
        await secureStorage.write(key: key, value: value);
        final fbKey = _fallbackKey(key);
        if (prefs.containsKey(fbKey)) {
          await prefs.remove(fbKey);
        }
        return;
      } catch (error) {
        _markFallback('write', key, error);
      }
    }
    await prefs.setString(_fallbackKey(key), value);
  }

  Future<void> delete(String key) async {
    if (!_secureStorageUnavailable) {
      try {
        await secureStorage.delete(key: key);
      } catch (error) {
        _markFallback('delete', key, error);
      }
    }
    final fbKey = _fallbackKey(key);
    if (prefs.containsKey(fbKey)) {
      await prefs.remove(fbKey);
    }
  }

  void _markFallback(String operation, String key, Object error) {
    if (!_secureStorageUnavailable) {
      debugPrint(
        '[Migration] secureStorage.$operation($key) failed, fallback to SharedPreferences: $error',
      );
    }
    _secureStorageUnavailable = true;
  }
}
