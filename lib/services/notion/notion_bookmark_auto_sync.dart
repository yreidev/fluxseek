import 'dart:async';

import '../app_logger.dart';
import '../local_bookmark_service.dart';
import 'notion_bookmark_backend.dart';
import 'notion_config.dart';
import 'notion_sync_service.dart';

/// Throttled background silent auto-sync coordinator for Notion bookmarks.
///
/// Guarantees:
/// - Single-flight execution (overlapping triggers coalesce silently).
/// - Per-account isolation: switching accounts cancels pending timers, clears
///   cached Notion database schemas, and prevents stale writes from landing on
///   the new account.
class NotionBookmarkAutoSync {
  NotionBookmarkAutoSync({
    NotionSyncService? syncService,
    NotionConfigStore? configStore,
    DateTime Function()? clock,
  }) : _syncService = syncService ?? NotionSyncService.instance,
       _configStore = configStore ?? NotionConfigStore.instance,
       _clock = clock ?? DateTime.now;

  static final NotionBookmarkAutoSync instance = NotionBookmarkAutoSync();

  final NotionSyncService _syncService;
  final NotionConfigStore _configStore;
  final DateTime Function() _clock;

  String? _activeAccountKey;
  Timer? _timer;
  bool _running = false;
  DateTime? _lastAttemptAt;
  int _generation = 0;

  /// Updates the active account scope, stopping any prior timer and clearing
  /// cached Notion schema state so nothing leaks across accounts.
  Future<void> onAccountChanged(
    String? newAccountKey, {
    bool clearPreviousAccountData = false,
  }) async {
    final normalized = LocalBookmarkService.normalizeAccountKey(newAccountKey);
    final previous = _activeAccountKey;
    if (previous == normalized) return;

    _generation++;
    _timer?.cancel();
    _timer = null;
    _lastAttemptAt = null;
    NotionBookmarkBackend.clearSchemaCache();

    if (clearPreviousAccountData && previous != null) {
      await _configStore.clearAccount(previous);
    }

    _activeAccountKey = normalized;
    await _scheduleIfEnabled(normalized);
  }

  /// Triggers a silent throttled sync if enabled and interval has elapsed.
  Future<void> maybeSync({bool force = false}) async {
    final accountKey = _activeAccountKey;
    if (accountKey == null || _running) return;

    final config = await _configStore.load(accountKey);
    if (!config.enabled || !config.autoSyncEnabled || !config.isConfigured) {
      return;
    }

    final minInterval = Duration(minutes: config.autoSyncIntervalMinutes);
    final now = _clock();
    if (!force &&
        _lastAttemptAt != null &&
        now.difference(_lastAttemptAt!) < minInterval) {
      return;
    }

    final runGen = _generation;
    _running = true;
    _lastAttemptAt = now;
    try {
      await _syncService.syncAll(
        accountKey: accountKey,
        configOverride: config,
        incremental: true,
      );
    } catch (e, s) {
      if (runGen == _generation) {
        AppLogger.warning(
          'Silent Notion auto-sync failed: $e',
          tag: 'NotionAutoSync',
        );
        AppLogger.error(
          'Notion auto-sync error detail',
          tag: 'NotionAutoSync',
          error: e,
          stackTrace: s,
        );
      }
    } finally {
      _running = false;
    }
  }

  /// Stops background auto-sync scheduling cleanly.
  void dispose() {
    _generation++;
    _timer?.cancel();
    _timer = null;
  }

  Future<void> _scheduleIfEnabled(String accountKey) async {
    final runGen = _generation;
    final config = await _configStore.load(accountKey);
    if (runGen != _generation) return;
    if (!config.enabled || !config.autoSyncEnabled || !config.isConfigured) {
      return;
    }
    final interval = Duration(minutes: config.autoSyncIntervalMinutes);
    _timer = Timer.periodic(interval, (_) {
      unawaited(maybeSync());
    });
    unawaited(maybeSync());
  }
}
