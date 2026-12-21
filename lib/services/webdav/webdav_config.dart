import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Conflict resolution strategy used during WebDAV bookmark sync.
enum WebDavConflictStrategy {
  latestWins,
  preferLocal,
  preferRemote,
}

/// Minimal key-value secret store interface backed by `flutter_secure_storage`.
abstract class SecretKeyValueStore {
  Future<String?> read(String key);
  Future<void> write(String key, String value);
  Future<void> delete(String key);
}

class FlutterSecureSecretStore implements SecretKeyValueStore {
  const FlutterSecureSecretStore([FlutterSecureStorage? storage])
    : _storage =
          storage ??
          const FlutterSecureStorage(
            mOptions: MacOsOptions(usesDataProtectionKeychain: false),
          );

  final FlutterSecureStorage _storage;

  @override
  Future<String?> read(String key) => _storage.read(key: key);

  @override
  Future<void> write(String key, String value) =>
      _storage.write(key: key, value: value);

  @override
  Future<void> delete(String key) => _storage.delete(key: key);
}

/// WebDAV configuration for syncing local bookmarks and offline `.md` articles.
@immutable
class WebDavConfig {
  const WebDavConfig({
    this.enabled = false,
    this.endpointUrl = '',
    this.username = '',
    this.password = '',
    this.remotePath = defaultRemotePath,
    this.syncArticles = true,
    this.conflictStrategy = WebDavConflictStrategy.latestWins,
    this.lastSyncAt,
  });

  static const String defaultRemotePath = 'fluxseek/bookmarks';

  final bool enabled;
  final String endpointUrl;
  final String username;
  final String password;
  final String remotePath;
  final bool syncArticles;
  final WebDavConflictStrategy conflictStrategy;
  final DateTime? lastSyncAt;

  bool get isConfigured =>
      endpointUrl.trim().isNotEmpty &&
      username.trim().isNotEmpty &&
      password.isNotEmpty;

  WebDavConfig copyWith({
    bool? enabled,
    String? endpointUrl,
    String? username,
    String? password,
    String? remotePath,
    bool? syncArticles,
    WebDavConflictStrategy? conflictStrategy,
    DateTime? lastSyncAt,
    bool clearLastSyncAt = false,
  }) {
    return WebDavConfig(
      enabled: enabled ?? this.enabled,
      endpointUrl: endpointUrl ?? this.endpointUrl,
      username: username ?? this.username,
      password: password ?? this.password,
      remotePath: remotePath ?? this.remotePath,
      syncArticles: syncArticles ?? this.syncArticles,
      conflictStrategy: conflictStrategy ?? this.conflictStrategy,
      lastSyncAt: clearLastSyncAt ? null : (lastSyncAt ?? this.lastSyncAt),
    );
  }

  /// Non-secret metadata persisted in `SharedPreferences`.
  Map<String, dynamic> toPublicJson() => {
    'enabled': enabled,
    'endpointUrl': endpointUrl.trim(),
    'remotePath': _normalizeRemotePath(remotePath),
    'syncArticles': syncArticles,
    'conflictStrategy': conflictStrategy.name,
    if (lastSyncAt != null) 'lastSyncAt': lastSyncAt!.toUtc().toIso8601String(),
  };

  static WebDavConfig fromPublicJson(
    Map<String, dynamic> json, {
    String username = '',
    String password = '',
  }) {
    final strategyName = json['conflictStrategy'] as String?;
    final strategy = WebDavConflictStrategy.values.firstWhere(
      (e) => e.name == strategyName,
      orElse: () => WebDavConflictStrategy.latestWins,
    );
    return WebDavConfig(
      enabled: json['enabled'] as bool? ?? false,
      endpointUrl: json['endpointUrl'] as String? ?? '',
      username: username,
      password: password,
      remotePath: _normalizeRemotePath(
        json['remotePath'] as String? ?? defaultRemotePath,
      ),
      syncArticles: json['syncArticles'] as bool? ?? true,
      conflictStrategy: strategy,
      lastSyncAt: DateTime.tryParse(
        json['lastSyncAt'] as String? ?? '',
      )?.toUtc(),
    );
  }

  static String _normalizeRemotePath(String path) {
    final trimmed = path.trim().replaceAll(RegExp(r'^/+|/+$'), '');
    return trimmed.isEmpty ? defaultRemotePath : trimmed;
  }
}

/// Account-scoped WebDAV config storage keeping credentials exclusively in
/// `flutter_secure_storage`.
class WebDavConfigStore {
  WebDavConfigStore({
    this._prefs,
    this._prefsFuture,
    SecretKeyValueStore? secretStore,
  }) : _secretStore = secretStore ?? const FlutterSecureSecretStore();

  static final WebDavConfigStore instance = WebDavConfigStore();

  static const String _prefsPrefix = 'webdav_bookmark_config_v1::';
  static const String _userPrefix = 'webdav_bookmark_user_v1::';
  static const String _passPrefix = 'webdav_bookmark_pass_v1::';

  SharedPreferences? _prefs;
  Future<SharedPreferences>? _prefsFuture;
  final SecretKeyValueStore _secretStore;

  Future<SharedPreferences> _getPrefs() async {
    if (_prefs != null) return _prefs!;
    final future = _prefsFuture ??= SharedPreferences.getInstance();
    _prefs = await future;
    return _prefs!;
  }

  static String _norm(String accountKey) {
    final cleaned = accountKey.trim().toLowerCase();
    return cleaned.isEmpty ? 'anon' : cleaned;
  }

  Future<WebDavConfig> load(String accountKey) async {
    final key = _norm(accountKey);
    final prefs = await _getPrefs();
    final raw = prefs.getString('$_prefsPrefix$key');
    final username = await _secretStore.read('$_userPrefix$key') ?? '';
    final password = await _secretStore.read('$_passPrefix$key') ?? '';
    if (raw == null || raw.isEmpty) {
      return WebDavConfig(username: username, password: password);
    }
    try {
      final decoded = jsonDecode(raw) as Map<String, dynamic>;
      return WebDavConfig.fromPublicJson(
        decoded,
        username: username,
        password: password,
      );
    } catch (_) {
      return WebDavConfig(username: username, password: password);
    }
  }

  Future<void> save(String accountKey, WebDavConfig config) async {
    final key = _norm(accountKey);
    final prefs = await _getPrefs();
    await prefs.setString(
      '$_prefsPrefix$key',
      jsonEncode(config.toPublicJson()),
    );
    if (config.username.trim().isEmpty) {
      await _secretStore.delete('$_userPrefix$key');
    } else {
      await _secretStore.write('$_userPrefix$key', config.username.trim());
    }
    if (config.password.isEmpty) {
      await _secretStore.delete('$_passPrefix$key');
    } else {
      await _secretStore.write('$_passPrefix$key', config.password);
    }
  }

  Future<void> clearCredentials(String accountKey) async {
    final key = _norm(accountKey);
    await _secretStore.delete('$_userPrefix$key');
    await _secretStore.delete('$_passPrefix$key');
  }

  Future<void> clearAccount(String accountKey) async {
    final key = _norm(accountKey);
    final prefs = await _getPrefs();
    await prefs.remove('$_prefsPrefix$key');
    await clearCredentials(key);
  }
}
