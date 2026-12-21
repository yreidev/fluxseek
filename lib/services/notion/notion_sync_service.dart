import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';

import '../../models/local_bookmark.dart';
import '../local_bookmark_service.dart';
import 'notion_bookmark_backend.dart';
import 'notion_client.dart';
import 'notion_config.dart';

/// Summary of a Notion sync operation.
@immutable
class NotionSyncReport {
  const NotionSyncReport({
    required this.uploaded,
    required this.downloaded,
    required this.archived,
    required this.contentSynced,
    required this.skipped,
    required this.syncedAt,
  });

  final int uploaded;
  final int downloaded;
  final int archived;
  final int contentSynced;
  final int skipped;
  final DateTime syncedAt;

  bool get hasChanges =>
      uploaded > 0 || downloaded > 0 || archived > 0 || contentSynced > 0;
}

/// Orchestrates metadata & content sync between [LocalBookmarkService] and
/// [NotionBookmarkBackend] with strict account-switch guards.
class NotionSyncService {
  NotionSyncService({
    LocalBookmarkService? bookmarkService,
    NotionConfigStore? configStore,
    this._dio,
    DateTime Function()? clock,
  }) : _bookmarkService = bookmarkService ?? LocalBookmarkService.instance,
       _configStore = configStore ?? NotionConfigStore.instance,
       _clock = clock ?? DateTime.now;

  static final NotionSyncService instance = NotionSyncService();

  final LocalBookmarkService _bookmarkService;
  final NotionConfigStore _configStore;
  final Dio? _dio;
  final DateTime Function() _clock;

  NotionBookmarkBackend _buildBackend(NotionConfig config) {
    final client = NotionClient(token: config.token, dio: _dio);
    return NotionBookmarkBackend(
      client: client,
      databaseId: config.normalizedDatabaseId,
    );
  }

  Future<String> testConnection(NotionConfig config) async {
    if (!config.isConfigured) {
      throw const NotionApiException('Token and Database ID are required');
    }
    return _buildBackend(config).testDatabase();
  }

  /// Exports a single bookmark (metadata + optional offline body blocks).
  Future<LocalBookmark> exportBookmark(
    LocalBookmark item, {
    required String accountKey,
    bool overwrite = false,
    NotionConfig? configOverride,
  }) async {
    final normalizedAccount = LocalBookmarkService.normalizeAccountKey(
      accountKey,
    );
    final config = configOverride ?? await _configStore.load(normalizedAccount);
    if (!config.isConfigured) {
      throw const NotionApiException('Notion configuration is incomplete');
    }

    final backend = _buildBackend(config);
    final hasHtml = item.contentHtml != null && item.contentHtml!.trim().isNotEmpty;
    final body = hasHtml
        ? item.contentHtml!
        : (await _bookmarkService.readArticleMarkdown(item) ?? '');

    LocalBookmark updated;
    if (body.trim().isNotEmpty && config.syncContent) {
      final res = await backend.syncContent(
        item,
        contentMarkdownOrHtml: body,
        isHtml: hasHtml,
        overwrite: overwrite,
      );
      updated = item.copyWith(
        notionPageId: res.pageId.isNotEmpty ? res.pageId : item.notionPageId,
        docUrl: res.docUrl ?? item.docUrl,
        contentSyncedAt: _clock().toUtc(),
      );
    } else {
      final res = await backend.upsertMetadata(item);
      updated = item.copyWith(
        notionPageId: res.pageId.isNotEmpty ? res.pageId : item.notionPageId,
        docUrl: res.docUrl ?? item.docUrl,
      );
    }

    // Abort write-back if active account changed mid-request.
    if (_bookmarkService.accountKey == normalizedAccount) {
      await _bookmarkService.upsert(updated);
    }
    return updated;
  }

  /// Runs a full or incremental sync for [accountKey].
  Future<NotionSyncReport> syncAll({
    required String accountKey,
    NotionConfig? configOverride,
    bool? syncContentOverride,
    bool overwriteContent = false,
    bool incremental = true,
  }) async {
    final normalizedAccount = LocalBookmarkService.normalizeAccountKey(
      accountKey,
    );
    final config = configOverride ?? await _configStore.load(normalizedAccount);
    if (!config.isConfigured) {
      throw const NotionApiException('Notion configuration is incomplete');
    }

    final shouldSyncContent = syncContentOverride ?? config.syncContent;
    final backend = _buildBackend(config);
    final since = incremental ? config.lastSyncAt : null;

    final fetchResult = since != null
        ? await backend.fetchSince(since)
        : await backend.fetchAll();

    // Bail out safely if account switched while fetching remote state.
    if (_bookmarkService.accountKey != normalizedAccount) {
      return NotionSyncReport(
        uploaded: 0,
        downloaded: 0,
        archived: 0,
        contentSynced: 0,
        skipped: 0,
        syncedAt: _clock().toUtc(),
      );
    }

    final localItems = await _bookmarkService.getAll(includeDeleted: true);
    final mergedMap = {for (final item in localItems) item.dedupeKey: item};

    var uploaded = 0;
    var downloaded = 0;
    var archived = 0;
    var contentSynced = 0;
    var skipped = 0;

    // 1. Propagate remote archives/deletions locally.
    if (fetchResult.deletedPageIds.isNotEmpty) {
      final now = _clock().toUtc();
      for (final entry in mergedMap.entries.toList()) {
        final item = entry.value;
        if (!item.isDeleted &&
            item.notionPageId != null &&
            fetchResult.deletedPageIds.contains(item.notionPageId)) {
          mergedMap[entry.key] = item.copyWith(
            deletedAt: now,
            updatedAt: now,
            clearLocalContentSavedAt: true,
            clearContentHtml: true,
            clearContentText: true,
          );
          downloaded++;
        }
      }
    }

    // 2. Pull remote active items into local map (latest timestamp wins).
    for (final remote in fetchResult.items) {
      final local = mergedMap[remote.dedupeKey];
      if (local == null) {
        mergedMap[remote.dedupeKey] = remote;
        downloaded++;
      } else if (remote.updatedAt.isAfter(local.updatedAt)) {
        mergedMap[remote.dedupeKey] = local.mergeWith(remote);
        downloaded++;
      }
    }

    // 3. Push local tombstones and newer/missing local entries to Notion.
    for (final entry in mergedMap.entries.toList()) {
      final item = entry.value;
      if (item.isDeleted) {
        if (item.notionPageId != null && item.notionPageId!.isNotEmpty) {
          await backend.deleteItem(item.notionPageId!);
          archived++;
        }
        continue;
      }

      final needMetadataPush =
          item.notionPageId == null ||
          item.notionPageId!.isEmpty ||
          since == null ||
          item.updatedAt.isAfter(since);

      if (!needMetadataPush) {
        skipped++;
        continue;
      }

      final hasUnsyncedContent =
          shouldSyncContent &&
          item.hasOfflineContent &&
          (overwriteContent ||
              item.contentSyncedAt == null ||
              (item.localContentSavedAt != null &&
                  item.localContentSavedAt!.isAfter(item.contentSyncedAt!)));

      if (hasUnsyncedContent) {
        final hasHtml =
            item.contentHtml != null && item.contentHtml!.trim().isNotEmpty;
        final body = hasHtml
            ? item.contentHtml!
            : (await _bookmarkService.readArticleMarkdown(item) ?? '');
        if (body.trim().isNotEmpty) {
          final res = await backend.syncContent(
            item,
            contentMarkdownOrHtml: body,
            isHtml: hasHtml,
            overwrite: overwriteContent,
          );
          mergedMap[entry.key] = item.copyWith(
            notionPageId: res.pageId.isNotEmpty
                ? res.pageId
                : item.notionPageId,
            docUrl: res.docUrl ?? item.docUrl,
            contentSyncedAt: _clock().toUtc(),
          );
          contentSynced++;
          uploaded++;
          continue;
        }
      }

      final meta = await backend.upsertMetadata(item);
      mergedMap[entry.key] = item.copyWith(
        notionPageId: meta.pageId.isNotEmpty ? meta.pageId : item.notionPageId,
        docUrl: meta.docUrl ?? item.docUrl,
      );
      uploaded++;
    }

    final now = _clock().toUtc();
    if (_bookmarkService.accountKey == normalizedAccount) {
      await _bookmarkService.applyMergedItems(
        mergedMap.values.toList(),
        expectedAccountKey: normalizedAccount,
      );
      await _configStore.save(
        normalizedAccount,
        config.copyWith(lastSyncAt: now),
      );
    }

    return NotionSyncReport(
      uploaded: uploaded,
      downloaded: downloaded,
      archived: archived,
      contentSynced: contentSynced,
      skipped: skipped,
      syncedAt: now,
    );
  }
}
