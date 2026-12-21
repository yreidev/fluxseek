import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Persisted playback position entry for resuming videos across sessions.
@immutable
class PlaybackPositionEntry {
  const PlaybackPositionEntry({
    required this.positionMs,
    required this.durationMs,
    required this.updatedAtMs,
  });

  final int positionMs;
  final int durationMs;
  final int updatedAtMs;

  Duration get position => Duration(milliseconds: positionMs);
  Duration get duration => Duration(milliseconds: durationMs);

  Map<String, dynamic> toJson() => {
    'p': positionMs,
    'd': durationMs,
    'u': updatedAtMs,
  };

  factory PlaybackPositionEntry.fromJson(Map<String, dynamic> json) {
    return PlaybackPositionEntry(
      positionMs: (json['p'] as num?)?.toInt() ?? 0,
      durationMs: (json['d'] as num?)?.toInt() ?? 0,
      updatedAtMs: (json['u'] as num?)?.toInt() ?? 0,
    );
  }
}

/// Persists per-URL video playback positions via [SharedPreferences].
///
/// - Ignores positions near the start (< [minResumeThreshold]) or near the end
///   (within [endClearThreshold] of duration, clearing any saved entry).
/// - Caps stored entries at [maxEntries] using least-recently-updated eviction.
/// - Batches disk writes behind a dirty flag and [flush].
class PlaybackPositionStore {
  PlaybackPositionStore({
    this._prefsFuture,
    this._prefs,
    this.maxEntries = 200,
    this.minResumeThreshold = const Duration(seconds: 3),
    this.endClearThreshold = const Duration(seconds: 5),
    DateTime Function()? clock,
  }) : _clock = clock ?? DateTime.now;

  static const String storageKey = 'video_playback_positions_v1';
  static final PlaybackPositionStore instance = PlaybackPositionStore();

  final int maxEntries;
  final Duration minResumeThreshold;
  final Duration endClearThreshold;
  final DateTime Function() _clock;

  SharedPreferences? _prefs;
  Future<SharedPreferences>? _prefsFuture;
  Map<String, PlaybackPositionEntry>? _cache;
  bool _dirty = false;

  Future<SharedPreferences> _getPrefs() async {
    if (_prefs != null) return _prefs!;
    final future = _prefsFuture ??= SharedPreferences.getInstance();
    _prefs = await future;
    return _prefs!;
  }

  Future<void> _ensureLoaded() async {
    if (_cache != null) return;
    final prefs = await _getPrefs();
    final raw = prefs.getString(storageKey);
    final loaded = <String, PlaybackPositionEntry>{};
    if (raw != null && raw.isNotEmpty) {
      try {
        final decoded = jsonDecode(raw);
        if (decoded is Map<String, dynamic>) {
          decoded.forEach((key, value) {
            if (value is Map<String, dynamic>) {
              final entry = PlaybackPositionEntry.fromJson(value);
              if (entry.positionMs > 0) {
                loaded[key] = entry;
              }
            } else if (value is Map) {
              final entry = PlaybackPositionEntry.fromJson(
                value.cast<String, dynamic>(),
              );
              if (entry.positionMs > 0) {
                loaded[key] = entry;
              }
            }
          });
        }
      } catch (e) {
        debugPrint('[PlaybackPositionStore] Failed to parse saved map: $e');
      }
    }
    _cache = loaded;
  }

  /// Loads the resumable position for [url], or `null` if none is valid.
  Future<Duration?> load(String url) async {
    await _ensureLoaded();
    final entry = _cache![url];
    if (entry == null) return null;
    if (entry.position < minResumeThreshold) return null;
    if (entry.duration > Duration.zero &&
        entry.duration - entry.position <= endClearThreshold) {
      return null;
    }
    return entry.position;
  }

  /// Updates the in-memory cache for [url] and marks the store dirty.
  ///
  /// Passing a position below [minResumeThreshold] or within
  /// [endClearThreshold] of [duration] removes any existing saved entry.
  /// Call [flush] to persist to disk (or pass `immediate: true`).
  Future<void> save(
    String url,
    Duration position,
    Duration duration, {
    bool immediate = false,
  }) async {
    await _ensureLoaded();
    final cache = _cache!;

    final isNearStart = position < minResumeThreshold;
    final isNearEnd =
        duration > Duration.zero && duration - position <= endClearThreshold;

    if (isNearStart || isNearEnd) {
      if (cache.remove(url) != null) {
        _dirty = true;
      }
    } else {
      cache[url] = PlaybackPositionEntry(
        positionMs: position.inMilliseconds,
        durationMs: duration.inMilliseconds,
        updatedAtMs: _clock().millisecondsSinceEpoch,
      );
      _evictIfNeeded(cache);
      _dirty = true;
    }

    if (immediate) {
      await flush();
    }
  }

  /// Removes a single saved position entry.
  Future<void> remove(String url, {bool immediate = false}) async {
    await _ensureLoaded();
    if (_cache!.remove(url) != null) {
      _dirty = true;
      if (immediate) {
        await flush();
      }
    }
  }

  /// Persists dirty state to [SharedPreferences]; no-ops if clean.
  Future<void> flush() async {
    if (!_dirty || _cache == null) return;
    _dirty = false;
    final prefs = await _getPrefs();
    final payload = <String, dynamic>{};
    _cache!.forEach((key, value) {
      payload[key] = value.toJson();
    });
    await prefs.setString(storageKey, jsonEncode(payload));
  }

  /// Clears all cached and persisted playback positions.
  Future<void> clear() async {
    _cache = {};
    _dirty = false;
    final prefs = await _getPrefs();
    await prefs.remove(storageKey);
  }

  void _evictIfNeeded(Map<String, PlaybackPositionEntry> cache) {
    if (cache.length <= maxEntries) return;
    final sorted = cache.entries.toList()
      ..sort((a, b) => a.value.updatedAtMs.compareTo(b.value.updatedAtMs));
    final removeCount = cache.length - maxEntries;
    for (var i = 0; i < removeCount; i++) {
      cache.remove(sorted[i].key);
    }
  }
}
