import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../constants.dart';
import '../models/local_bookmark.dart';
import '../models/topic.dart';

/// Result returned after importing online bookmarks or a JSON backup.
@immutable
class LocalBookmarkImportResult {
  const LocalBookmarkImportResult({
    required this.added,
    required this.updated,
    required this.skipped,
  });

  final int added;
  final int updated;
  final int skipped;
}

/// Abstract offline article markdown store (file-backed in production,
/// in-memory in tests).
abstract class BookmarkArticleStore {
  Future<String?> read(String accountKey, int topicId);
  Future<void> write(String accountKey, int topicId, String markdown);
  Future<void> delete(String accountKey, int topicId);
  Future<void> clearAccount(String accountKey);
}

class FileBookmarkArticleStore implements BookmarkArticleStore {
  FileBookmarkArticleStore({Future<Directory> Function()? baseDirProvider})
    : _baseDirProvider = baseDirProvider ?? getApplicationSupportDirectory;

  final Future<Directory> Function() _baseDirProvider;

  Future<Directory> _accountDir(String accountKey) async {
    final base = await _baseDirProvider();
    final safeKey = _sanitizeSegment(accountKey);
    return Directory(p.join(base.path, 'local_bookmarks', safeKey, 'articles'));
  }

  Future<File> _fileFor(String accountKey, int topicId) async {
    final dir = await _accountDir(accountKey);
    return File(p.join(dir.path, 'topic_$topicId.md'));
  }

  @override
  Future<String?> read(String accountKey, int topicId) async {
    final file = await _fileFor(accountKey, topicId);
    if (!await file.exists()) return null;
    return file.readAsString();
  }

  @override
  Future<void> write(String accountKey, int topicId, String markdown) async {
    final file = await _fileFor(accountKey, topicId);
    await file.parent.create(recursive: true);
    await file.writeAsString(markdown);
  }

  @override
  Future<void> delete(String accountKey, int topicId) async {
    final file = await _fileFor(accountKey, topicId);
    if (await file.exists()) {
      await file.delete();
    }
  }

  @override
  Future<void> clearAccount(String accountKey) async {
    final base = await _baseDirProvider();
    final safeKey = _sanitizeSegment(accountKey);
    final dir = Directory(p.join(base.path, 'local_bookmarks', safeKey));
    if (await dir.exists()) {
      await dir.delete(recursive: true);
    }
  }

  static String _sanitizeSegment(String input) {
    final cleaned = input.replaceAll(RegExp(r'[^a-zA-Z0-9_\-]'), '_');
    return cleaned.isEmpty ? 'anon' : cleaned;
  }
}

/// In-memory [BookmarkArticleStore] useful for unit tests.
class MemoryBookmarkArticleStore implements BookmarkArticleStore {
  final Map<String, Map<int, String>> _store = {};

  @override
  Future<String?> read(String accountKey, int topicId) async =>
      _store[accountKey]?[topicId];

  @override
  Future<void> write(String accountKey, int topicId, String markdown) async {
    _store.putIfAbsent(accountKey, () => {})[topicId] = markdown;
  }

  @override
  Future<void> delete(String accountKey, int topicId) async {
    _store[accountKey]?.remove(topicId);
  }

  @override
  Future<void> clearAccount(String accountKey) async {
    _store.remove(accountKey);
  }
}

/// Persistent, strictly account-scoped local bookmark library service.
///
/// Key isolation invariants:
/// - Storage keys are namespaced per normalized account key:
///   `local_bookmarks_v1::<accountKey>`.
/// - Offline `.md` snapshots live under `local_bookmarks/<accountKey>/articles/`.
/// - Calling [switchAccount] clears the previous in-memory cache immediately;
///   calling [clearAccountData] permanently wipes both prefs and article files
///   for the specified account.
class LocalBookmarkService extends ChangeNotifier {
  LocalBookmarkService({
    this._prefs,
    this._prefsFuture,
    BookmarkArticleStore? articleStore,
    String initialAccountKey = anonymousAccountKey,
    DateTime Function()? clock,
  }) : _articleStore = articleStore ?? FileBookmarkArticleStore(),
       _accountKey = normalizeAccountKey(initialAccountKey),
       _clock = clock ?? DateTime.now;

  static const String anonymousAccountKey = 'anon';
  static const String _storageKeyPrefix = 'local_bookmarks_v1::';
  static const String _knownAccountsKey = 'local_bookmarks_accounts_v1';

  static final LocalBookmarkService instance = LocalBookmarkService();

  SharedPreferences? _prefs;
  Future<SharedPreferences>? _prefsFuture;
  final BookmarkArticleStore _articleStore;
  final DateTime Function() _clock;

  String _accountKey;
  Map<String, LocalBookmark>? _items;
  String? _loadedAccountKey;

  String get accountKey => _accountKey;
  BookmarkArticleStore get articleStore => _articleStore;

  /// Normalizes a user id / username into a deterministic safe scope key.
  static String normalizeAccountKey(String? raw) {
    final trimmed = raw?.trim().toLowerCase() ?? '';
    if (trimmed.isEmpty) return anonymousAccountKey;
    return trimmed.replaceAll(RegExp(r'[^a-z0-9_\-:]'), '_');
  }

  static String storageKeyFor(String accountKey) =>
      '$_storageKeyPrefix${normalizeAccountKey(accountKey)}';

  Future<SharedPreferences> _getPrefs() async {
    if (_prefs != null) return _prefs!;
    final future = _prefsFuture ??= SharedPreferences.getInstance();
    _prefs = await future;
    return _prefs!;
  }

  /// Switches the active account scope, immediately discarding the prior
  /// account's in-memory cache so no data leaks across sessions.
  Future<void> switchAccount(String? newAccountKey) async {
    final normalized = normalizeAccountKey(newAccountKey);
    if (normalized == _accountKey && _loadedAccountKey == normalized) {
      return;
    }
    _accountKey = normalized;
    _items = null;
    _loadedAccountKey = null;
    await load();
    notifyListeners();
  }

  /// Completely wipes stored bookmarks and offline articles for [accountKey].
  Future<void> clearAccountData(String accountKey) async {
    final normalized = normalizeAccountKey(accountKey);
    final prefs = await _getPrefs();
    await prefs.remove(storageKeyFor(normalized));
    await _articleStore.clearAccount(normalized);

    final known = prefs.getStringList(_knownAccountsKey) ?? const [];
    final nextKnown = known.where((k) => k != normalized).toList();
    await prefs.setStringList(_knownAccountsKey, nextKnown);

    if (_accountKey == normalized) {
      _items = {};
      _loadedAccountKey = normalized;
      notifyListeners();
    }
  }

  /// Loads the active account's bookmark index from [SharedPreferences].
  Future<void> load({bool force = false}) async {
    if (!force && _items != null && _loadedAccountKey == _accountKey) {
      return;
    }
    final activeKey = _accountKey;
    final prefs = await _getPrefs();
    final raw = prefs.getString(storageKeyFor(activeKey));
    final loaded = <String, LocalBookmark>{};
    if (raw != null && raw.isNotEmpty) {
      try {
        final decoded = jsonDecode(raw);
        if (decoded is List) {
          for (final entry in decoded) {
            if (entry is Map<String, dynamic>) {
              final item = LocalBookmark.fromJson(entry);
              loaded[item.dedupeKey] = item;
            } else if (entry is Map) {
              final item = LocalBookmark.fromJson(
                entry.cast<String, dynamic>(),
              );
              loaded[item.dedupeKey] = item;
            }
          }
        }
      } catch (e) {
        debugPrint('[LocalBookmarkService] Failed to parse bookmarks: $e');
      }
    }
    // Guard against concurrent account switch while reading prefs.
    if (_accountKey != activeKey) return;
    _items = loaded;
    _loadedAccountKey = activeKey;
  }

  Future<void> _persist() async {
    final activeKey = _accountKey;
    final items = _items;
    if (items == null) return;
    final prefs = await _getPrefs();
    final encoded = jsonEncode(items.values.map((e) => e.toJson()).toList());
    await prefs.setString(storageKeyFor(activeKey), encoded);

    final known = (prefs.getStringList(_knownAccountsKey) ?? const []).toSet();
    if (known.add(activeKey)) {
      await prefs.setStringList(_knownAccountsKey, known.toList());
    }
  }

  Future<List<LocalBookmark>> getAll({bool includeDeleted = false}) async {
    await load();
    final values = _items!.values;
    if (includeDeleted) return values.toList();
    return values.where((e) => !e.isDeleted).toList();
  }

  Future<LocalBookmark?> getByKey(String dedupeKey) async {
    await load();
    return _items![dedupeKey];
  }

  Future<List<String>> getCategories() async {
    final items = await getAll();
    final set = <String>{};
    for (final item in items) {
      final cat = item.category?.trim();
      if (cat != null && cat.isNotEmpty) set.add(cat);
    }
    final list = set.toList()..sort();
    return list;
  }

  Future<List<String>> getTags() async {
    final items = await getAll();
    final set = <String>{};
    for (final item in items) {
      for (final tag in item.tags) {
        final trimmed = tag.trim();
        if (trimmed.isNotEmpty) set.add(trimmed);
      }
    }
    final list = set.toList()..sort();
    return list;
  }

  /// Queries active bookmarks with filtering, pin-first ordering, and sorting.
  Future<List<LocalBookmark>> query({
    String? search,
    String? category,
    String? tag,
    bool onlyOffline = false,
    bool onlyPinned = false,
    LocalBookmarkSortBy sortBy = LocalBookmarkSortBy.latest,
  }) async {
    final all = await getAll();
    final normalizedQuery = search?.trim().toLowerCase() ?? '';
    final normalizedCategory = category?.trim() ?? '';
    final normalizedTag = tag?.trim() ?? '';

    final filtered = all.where((item) {
      if (onlyPinned && !item.pinned) return false;
      if (onlyOffline && !item.hasOfflineContent) return false;
      if (normalizedCategory.isNotEmpty &&
          (item.category?.trim() ?? '') != normalizedCategory) {
        return false;
      }
      if (normalizedTag.isNotEmpty && !item.tags.contains(normalizedTag)) {
        return false;
      }
      if (normalizedQuery.isNotEmpty &&
          !item.searchableText.contains(normalizedQuery)) {
        return false;
      }
      return true;
    }).toList();

    filtered.sort((a, b) {
      // Pinned items always float to the top (most recently pinned first).
      if (a.pinned != b.pinned) {
        return a.pinned ? -1 : 1;
      }
      if (a.pinned && b.pinned) {
        final pa = a.pinnedAt ?? a.updatedAt;
        final pb = b.pinnedAt ?? b.updatedAt;
        final pinCmp = pb.compareTo(pa);
        if (pinCmp != 0) return pinCmp;
      }
      return switch (sortBy) {
        LocalBookmarkSortBy.latest => b.updatedAt.compareTo(a.updatedAt),
        LocalBookmarkSortBy.oldest => a.createdAt.compareTo(b.createdAt),
        LocalBookmarkSortBy.mostViewed => () {
          final cmp = b.viewCount.compareTo(a.viewCount);
          return cmp != 0 ? cmp : b.updatedAt.compareTo(a.updatedAt);
        }(),
        LocalBookmarkSortBy.title => a.title.toLowerCase().compareTo(
          b.title.toLowerCase(),
        ),
      };
    });

    return filtered;
  }

  Future<LocalBookmark> upsert(LocalBookmark item) async {
    await load();
    _items![item.dedupeKey] = item;
    await _persist();
    notifyListeners();
    return item;
  }

  /// Updates user-owned metadata for an existing bookmark.
  Future<LocalBookmark?> updateMetadata(
    String dedupeKey, {
    String? category,
    bool clearCategory = false,
    List<String>? tags,
    String? note,
    bool clearNote = false,
    bool? pinned,
  }) async {
    await load();
    final existing = _items![dedupeKey];
    if (existing == null || existing.isDeleted) return null;
    final now = _clock().toUtc();
    final nextPinned = pinned ?? existing.pinned;
    final updated = existing.copyWith(
      category: category?.trim(),
      clearCategory: clearCategory || (category != null && category.trim().isEmpty),
      tags: tags
          ?.map((e) => e.trim())
          .where((e) => e.isNotEmpty)
          .toSet()
          .toList(),
      note: note?.trim(),
      clearNote: clearNote || (note != null && note.trim().isEmpty),
      pinned: nextPinned,
      pinnedAt: nextPinned ? (existing.pinnedAt ?? now) : null,
      clearPinnedAt: !nextPinned,
      updatedAt: now,
    );
    _items![dedupeKey] = updated;
    await _persist();
    notifyListeners();
    return updated;
  }

  /// Toggles the pinned state of [dedupeKey].
  Future<LocalBookmark?> togglePin(String dedupeKey) async {
    await load();
    final existing = _items![dedupeKey];
    if (existing == null || existing.isDeleted) return null;
    return updateMetadata(dedupeKey, pinned: !existing.pinned);
  }

  /// Saves an offline HTML/text/markdown snapshot for [dedupeKey].
  Future<LocalBookmark?> saveOfflineSnapshot(
    String dedupeKey, {
    String? contentHtml,
    String? contentText,
    String? markdown,
  }) async {
    await load();
    final existing = _items![dedupeKey];
    if (existing == null || existing.isDeleted) return null;
    final now = _clock().toUtc();
    if (markdown != null) {
      await _articleStore.write(_accountKey, existing.topicId, markdown);
    }
    final updated = existing.copyWith(
      contentHtml: contentHtml,
      contentText: contentText,
      localContentSavedAt: now,
      updatedAt: now,
    );
    _items![dedupeKey] = updated;
    await _persist();
    notifyListeners();
    return updated;
  }

  /// Reads the saved offline markdown article if present, falling back to
  /// inline snapshot fields.
  Future<String?> readArticleMarkdown(LocalBookmark item) async {
    final stored = await _articleStore.read(_accountKey, item.topicId);
    if (stored != null && stored.isNotEmpty) return stored;
    if (item.contentText != null && item.contentText!.trim().isNotEmpty) {
      return item.contentText;
    }
    if (item.contentHtml != null && item.contentHtml!.trim().isNotEmpty) {
      return item.contentHtml;
    }
    return null;
  }

  Future<void> saveArticleMarkdown(
    int topicId,
    String markdown, {
    String? targetAccountKey,
  }) async {
    await _articleStore.write(
      normalizeAccountKey(targetAccountKey ?? _accountKey),
      topicId,
      markdown,
    );
  }

  Future<void> deleteArticleMarkdown(
    int topicId, {
    String? targetAccountKey,
  }) async {
    await _articleStore.delete(
      normalizeAccountKey(targetAccountKey ?? _accountKey),
      topicId,
    );
  }

  /// Soft-deletes an item using a tombstone timestamp so sync services can
  /// propagate deletions across devices and clean up remote `.md` articles.
  Future<void> softDelete(String dedupeKey) async {
    await load();
    final existing = _items![dedupeKey];
    if (existing == null || existing.isDeleted) return;
    final now = _clock().toUtc();
    await _articleStore.delete(_accountKey, existing.topicId);
    _items![dedupeKey] = existing.copyWith(
      deletedAt: now,
      updatedAt: now,
      clearLocalContentSavedAt: true,
      clearContentHtml: true,
      clearContentText: true,
    );
    await _persist();
    notifyListeners();
  }

  /// Permanently removes a record without leaving a tombstone.
  Future<void> hardDelete(String dedupeKey) async {
    await load();
    final removed = _items!.remove(dedupeKey);
    if (removed == null) return;
    await _articleStore.delete(_accountKey, removed.topicId);
    await _persist();
    notifyListeners();
  }

  /// Imports online bookmarks from [topics], preserving existing user-owned
  /// metadata (category, tags, note, pinned state, offline snapshots).
  Future<LocalBookmarkImportResult> importFromTopics(
    Iterable<Topic> topics, {
    String baseUrl = AppConstants.baseUrl,
  }) async {
    await load();
    final now = _clock().toUtc();
    var added = 0;
    var updated = 0;
    var skipped = 0;

    for (final topic in topics) {
      final incoming = LocalBookmark.fromTopic(
        topic,
        baseUrl: baseUrl,
        now: now,
      );
      final existing = _items![incoming.dedupeKey];
      if (existing == null) {
        _items![incoming.dedupeKey] = incoming;
        added++;
      } else if (existing.isDeleted) {
        // Re-importing from online bookmarks explicitly restores the item.
        _items![incoming.dedupeKey] = incoming.copyWith(
          category: existing.category,
          tags: existing.tags,
          note: existing.note ?? incoming.note,
          notionPageId: existing.notionPageId,
          docUrl: existing.docUrl,
          clearDeletedAt: true,
          updatedAt: now,
        );
        updated++;
      } else {
        final next = existing.copyWith(
          title: incoming.title.isNotEmpty ? incoming.title : existing.title,
          url: incoming.url.isNotEmpty ? incoming.url : existing.url,
          author: incoming.author ?? existing.author,
          siteCategory: incoming.siteCategory ?? existing.siteCategory,
          siteTags: incoming.siteTags.isNotEmpty
              ? incoming.siteTags
              : existing.siteTags,
          excerpt: incoming.excerpt ?? existing.excerpt,
          viewCount: incoming.viewCount > existing.viewCount
              ? incoming.viewCount
              : existing.viewCount,
          replyCount: incoming.replyCount > existing.replyCount
              ? incoming.replyCount
              : existing.replyCount,
          note: existing.note ?? incoming.note,
        );
        final changed =
            next.title != existing.title ||
            next.viewCount != existing.viewCount ||
            next.replyCount != existing.replyCount ||
            next.excerpt != existing.excerpt ||
            next.note != existing.note;
        if (changed) {
          _items![incoming.dedupeKey] = next.copyWith(updatedAt: now);
          updated++;
        } else {
          skipped++;
        }
      }
    }

    if (added > 0 || updated > 0) {
      await _persist();
      notifyListeners();
    }
    return LocalBookmarkImportResult(
      added: added,
      updated: updated,
      skipped: skipped,
    );
  }

  /// Replaces the active account's bookmark set after a sync merge.
  ///
  /// Ignores the write if the active account changed while syncing.
  Future<void> applyMergedItems(
    List<LocalBookmark> merged, {
    required String expectedAccountKey,
  }) async {
    final normalized = normalizeAccountKey(expectedAccountKey);
    if (_accountKey != normalized) return;
    await load();
    _items = {for (final item in merged) item.dedupeKey: item};
    await _persist();
    notifyListeners();
  }

  /// Exports active (or all, including tombstones) bookmarks as formatted JSON.
  Future<String> exportJson({bool includeDeleted = false}) async {
    final items = await getAll(includeDeleted: includeDeleted);
    final backup = LocalBookmarkBackup(
      exportedAt: _clock().toUtc(),
      accountKey: _accountKey,
      items: items,
    );
    return const JsonEncoder.withIndent('  ').convert(backup.toJson());
  }

  /// Imports bookmarks from a JSON backup created by [exportJson].
  Future<LocalBookmarkImportResult> importJson(
    String jsonString, {
    bool merge = true,
  }) async {
    final decoded = jsonDecode(jsonString);
    if (decoded is! Map<String, dynamic>) {
      throw const FormatException('Backup JSON must be an object');
    }
    final backup = LocalBookmarkBackup.fromJson(decoded);
    await load();

    if (!merge) {
      _items = {for (final item in backup.items) item.dedupeKey: item};
      await _persist();
      notifyListeners();
      return LocalBookmarkImportResult(
        added: backup.items.length,
        updated: 0,
        skipped: 0,
      );
    }

    var added = 0;
    var updated = 0;
    var skipped = 0;

    for (final incoming in backup.items) {
      final existing = _items![incoming.dedupeKey];
      if (existing == null) {
        _items![incoming.dedupeKey] = incoming;
        added++;
      } else {
        final merged = existing.mergeWith(incoming);
        final changed =
            jsonEncode(merged.toJson()) != jsonEncode(existing.toJson());
        if (changed) {
          _items![incoming.dedupeKey] = merged;
          updated++;
        } else {
          skipped++;
        }
      }
    }

    if (added > 0 || updated > 0) {
      await _persist();
      notifyListeners();
    }
    return LocalBookmarkImportResult(
      added: added,
      updated: updated,
      skipped: skipped,
    );
  }
}
