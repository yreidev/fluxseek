import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../webdav/webdav_config.dart';

/// Notion synchronization configuration (account-scoped).
///
/// The integration token is stored exclusively in `flutter_secure_storage` via
/// [SecretKeyValueStore].
@immutable
class NotionConfig {
  const NotionConfig({
    this.enabled = false,
    this.databaseId = '',
    this.token = '',
    this.autoSyncEnabled = false,
    this.autoSyncIntervalMinutes = 30,
    this.syncContent = true,
    this.lastSyncAt,
  });

  final bool enabled;
  final String databaseId;
  final String token;
  final bool autoSyncEnabled;
  final int autoSyncIntervalMinutes;
  final bool syncContent;
  final DateTime? lastSyncAt;

  String get normalizedDatabaseId => normalizeDatabaseId(databaseId);

  bool get isConfigured =>
      token.trim().isNotEmpty && normalizedDatabaseId.isNotEmpty;

  NotionConfig copyWith({
    bool? enabled,
    String? databaseId,
    String? token,
    bool? autoSyncEnabled,
    int? autoSyncIntervalMinutes,
    bool? syncContent,
    DateTime? lastSyncAt,
    bool clearLastSyncAt = false,
  }) {
    return NotionConfig(
      enabled: enabled ?? this.enabled,
      databaseId: databaseId ?? this.databaseId,
      token: token ?? this.token,
      autoSyncEnabled: autoSyncEnabled ?? this.autoSyncEnabled,
      autoSyncIntervalMinutes:
          autoSyncIntervalMinutes ?? this.autoSyncIntervalMinutes,
      syncContent: syncContent ?? this.syncContent,
      lastSyncAt: clearLastSyncAt ? null : (lastSyncAt ?? this.lastSyncAt),
    );
  }

  Map<String, dynamic> toPublicJson() => {
    'enabled': enabled,
    'databaseId': normalizedDatabaseId,
    'autoSyncEnabled': autoSyncEnabled,
    'autoSyncIntervalMinutes': autoSyncIntervalMinutes.clamp(5, 1440),
    'syncContent': syncContent,
    if (lastSyncAt != null) 'lastSyncAt': lastSyncAt!.toUtc().toIso8601String(),
  };

  static NotionConfig fromPublicJson(
    Map<String, dynamic> json, {
    String token = '',
  }) {
    return NotionConfig(
      enabled: json['enabled'] as bool? ?? false,
      databaseId: json['databaseId'] as String? ?? '',
      token: token,
      autoSyncEnabled: json['autoSyncEnabled'] as bool? ?? false,
      autoSyncIntervalMinutes:
          ((json['autoSyncIntervalMinutes'] as num?)?.toInt() ?? 30).clamp(
            5,
            1440,
          ),
      syncContent: json['syncContent'] as bool? ?? true,
      lastSyncAt: DateTime.tryParse(
        json['lastSyncAt'] as String? ?? '',
      )?.toUtc(),
    );
  }

  /// Extracts and formats a Notion database UUID from raw ID or share URL.
  static String normalizeDatabaseId(String raw) {
    final trimmed = raw.trim();
    if (trimmed.isEmpty) return '';
    final match = RegExp(
      r'([0-9a-fA-F]{32}|[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12})',
    ).firstMatch(trimmed);
    if (match == null) return trimmed;
    final compact = match.group(1)!.replaceAll('-', '').toLowerCase();
    return '${compact.substring(0, 8)}-'
        '${compact.substring(8, 12)}-'
        '${compact.substring(12, 16)}-'
        '${compact.substring(16, 20)}-'
        '${compact.substring(20, 32)}';
  }
}

/// Account-scoped Notion config storage keeping tokens exclusively in
/// `flutter_secure_storage`.
class NotionConfigStore {
  NotionConfigStore({
    this._prefs,
    this._prefsFuture,
    SecretKeyValueStore? secretStore,
  }) : _secretStore = secretStore ?? const FlutterSecureSecretStore();

  static final NotionConfigStore instance = NotionConfigStore();

  static const String _prefsPrefix = 'notion_bookmark_config_v1::';
  static const String _tokenPrefix = 'notion_bookmark_token_v1::';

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

  Future<NotionConfig> load(String accountKey) async {
    final key = _norm(accountKey);
    final prefs = await _getPrefs();
    final raw = prefs.getString('$_prefsPrefix$key');
    final token = await _secretStore.read('$_tokenPrefix$key') ?? '';
    if (raw == null || raw.isEmpty) {
      return NotionConfig(token: token);
    }
    try {
      final decoded = jsonDecode(raw) as Map<String, dynamic>;
      return NotionConfig.fromPublicJson(decoded, token: token);
    } catch (_) {
      return NotionConfig(token: token);
    }
  }

  Future<void> save(String accountKey, NotionConfig config) async {
    final key = _norm(accountKey);
    final prefs = await _getPrefs();
    await prefs.setString(
      '$_prefsPrefix$key',
      jsonEncode(config.toPublicJson()),
    );
    if (config.token.trim().isEmpty) {
      await _secretStore.delete('$_tokenPrefix$key');
    } else {
      await _secretStore.write('$_tokenPrefix$key', config.token.trim());
    }
  }

  Future<void> clearToken(String accountKey) async {
    final key = _norm(accountKey);
    await _secretStore.delete('$_tokenPrefix$key');
  }

  Future<void> clearAccount(String accountKey) async {
    final key = _norm(accountKey);
    final prefs = await _getPrefs();
    await prefs.remove('$_prefsPrefix$key');
    await clearToken(key);
  }
}
