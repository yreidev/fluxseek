import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';

import '../../models/local_bookmark.dart';
import '../local_bookmark_service.dart';
import 'webdav_client.dart';
import 'webdav_config.dart';

/// Summary of a WebDAV bookmark sync run.
@immutable
class WebDavSyncReport {
  const WebDavSyncReport({
    required this.mergedItems,
    required this.totalActive,
    required this.uploadedArticles,
    required this.downloadedArticles,
    required this.deletedArticles,
    required this.pushedIndex,
    required this.pulledIndex,
  });

  final List<LocalBookmark> mergedItems;
  final int totalActive;
  final int uploadedArticles;
  final int downloadedArticles;
  final int deletedArticles;
  final bool pushedIndex;
  final bool pulledIndex;

  bool get hasChanges =>
      pushedIndex ||
      pulledIndex ||
      uploadedArticles > 0 ||
      downloadedArticles > 0 ||
      deletedArticles > 0;
}

/// Bidirectional incremental sync service storing:
/// - `<remotePath>/bookmarks.json` (index including soft-delete tombstones)
/// - `<remotePath>/articles/topic_<id>.md` (optional offline markdown bodies)
class WebDavBookmarkSyncService {
  WebDavBookmarkSyncService({
    LocalBookmarkService? bookmarkService,
    WebDavConfigStore? configStore,
    this._dio,
    DateTime Function()? clock,
  }) : _bookmarkService = bookmarkService ?? LocalBookmarkService.instance,
       _configStore = configStore ?? WebDavConfigStore.instance,
       _clock = clock ?? DateTime.now;

  static final WebDavBookmarkSyncService instance = WebDavBookmarkSyncService();

  final LocalBookmarkService _bookmarkService;
  final WebDavConfigStore _configStore;
  final Dio? _dio;
  final DateTime Function() _clock;

  Future<void> testConnection(WebDavConfig config) async {
    final client = WebDavClient(config: config, dio: _dio);
    await client.testConnection();
  }

  Future<WebDavSyncReport> sync({
    required String accountKey,
    WebDavConfig? configOverride,
  }) async {
    final normalizedAccount = LocalBookmarkService.normalizeAccountKey(
      accountKey,
    );
    final config = configOverride ?? await _configStore.load(normalizedAccount);
    if (!config.isConfigured) {
      throw const WebDavException('WebDAV configuration is incomplete');
    }

    final client = WebDavClient(config: config, dio: _dio);
    final remoteBase = config.remotePath.replaceAll(RegExp(r'^/+|/+$'), '');
    final indexPath = '$remoteBase/bookmarks.json';
    final articlesDir = '$remoteBase/articles';

    await client.ensureDirectory(remoteBase);
    if (config.syncArticles) {
      await client.ensureDirectory(articlesDir);
    }

    final localItems = await _bookmarkService.getAll(includeDeleted: true);
    final localMap = {for (final item in localItems) item.dedupeKey: item};

    final remoteRaw = await client.getText(indexPath);
    final remoteItems = _parseRemoteIndex(remoteRaw);
    final remoteMap = {for (final item in remoteItems) item.dedupeKey: item};

    final allKeys = <String>{...localMap.keys, ...remoteMap.keys};
    final mergedMap = <String, LocalBookmark>{};

    var uploadedArticles = 0;
    var downloadedArticles = 0;
    var deletedArticles = 0;
    var localChanged = false;
    var remoteChanged = remoteRaw == null;

    for (final key in allKeys) {
      final local = localMap[key];
      final remote = remoteMap[key];

      LocalBookmark merged;
      if (local != null && remote == null) {
        merged = local;
        remoteChanged = true;
      } else if (local == null && remote != null) {
        merged = remote;
        localChanged = true;
      } else {
        merged = _resolveConflict(local!, remote!, config.conflictStrategy);
        if (!_sameItem(merged, local)) localChanged = true;
        if (!_sameItem(merged, remote)) remoteChanged = true;
      }

      if (config.syncArticles) {
        final articlePath = '$articlesDir/topic_${merged.topicId}.md';
        if (merged.isDeleted) {
          final hadContent =
              (local?.localContentSavedAt != null) ||
              (remote?.localContentSavedAt != null);
          if (hadContent) {
            await _bookmarkService.deleteArticleMarkdown(
              merged.topicId,
              targetAccountKey: normalizedAccount,
            );
            await client.delete(articlePath);
            deletedArticles++;
          }
          merged = merged.copyWith(
            clearLocalContentSavedAt: true,
            clearContentHtml: true,
            clearContentText: true,
          );
        } else {
          final localTime = local?.localContentSavedAt;
          final remoteTime = remote?.localContentSavedAt;
          final needUpload =
              localTime != null &&
              (remoteTime == null || localTime.isAfter(remoteTime));
          final needDownload =
              remoteTime != null &&
              (localTime == null || remoteTime.isAfter(localTime));

          if (needUpload) {
            final markdown = await _bookmarkService.readArticleMarkdown(local!);
            if (markdown != null && markdown.isNotEmpty) {
              await client.putText(
                articlePath,
                markdown,
                contentType: 'text/markdown; charset=utf-8',
              );
              merged = merged.copyWith(localContentSavedAt: localTime);
              uploadedArticles++;
              remoteChanged = true;
            }
          } else if (needDownload) {
            final downloaded = await client.getText(articlePath);
            if (downloaded != null) {
              await _bookmarkService.saveArticleMarkdown(
                merged.topicId,
                downloaded,
                targetAccountKey: normalizedAccount,
              );
              merged = merged.copyWith(
                localContentSavedAt: remoteTime,
                contentText: downloaded,
              );
              downloadedArticles++;
              localChanged = true;
            }
          }
        }
      }

      mergedMap[key] = merged;
    }

    final mergedList = mergedMap.values.toList()
      ..sort((a, b) => a.dedupeKey.compareTo(b.dedupeKey));

    if (localChanged) {
      await _bookmarkService.applyMergedItems(
        mergedList,
        expectedAccountKey: normalizedAccount,
      );
    }

    if (remoteChanged) {
      final payload = jsonEncode({
        'schemaVersion': 1,
        'updatedAt': _clock().toUtc().toIso8601String(),
        'items': mergedList.map((e) => e.toJson()).toList(),
      });
      await client.putText(
        indexPath,
        payload,
        contentType: 'application/json; charset=utf-8',
      );
    }

    await _configStore.save(
      normalizedAccount,
      config.copyWith(lastSyncAt: _clock().toUtc()),
    );

    return WebDavSyncReport(
      mergedItems: mergedList,
      totalActive: mergedList.where((e) => !e.isDeleted).length,
      uploadedArticles: uploadedArticles,
      downloadedArticles: downloadedArticles,
      deletedArticles: deletedArticles,
      pushedIndex: remoteChanged,
      pulledIndex: localChanged,
    );
  }

  LocalBookmark _resolveConflict(
    LocalBookmark local,
    LocalBookmark remote,
    WebDavConflictStrategy strategy,
  ) {
    return switch (strategy) {
      WebDavConflictStrategy.latestWins => local.mergeWith(remote),
      WebDavConflictStrategy.preferLocal => local,
      WebDavConflictStrategy.preferRemote => remote,
    };
  }

  List<LocalBookmark> _parseRemoteIndex(String? raw) {
    if (raw == null || raw.trim().isEmpty) return const [];
    final decoded = jsonDecode(raw);
    List<dynamic>? rawItems;
    if (decoded is Map<String, dynamic>) {
      final items = decoded['items'];
      if (items is List) rawItems = items;
    } else if (decoded is List) {
      rawItems = decoded;
    }
    if (rawItems == null) return const [];
    final result = <LocalBookmark>[];
    for (final entry in rawItems) {
      if (entry is Map<String, dynamic>) {
        result.add(LocalBookmark.fromJson(entry));
      } else if (entry is Map) {
        result.add(LocalBookmark.fromJson(entry.cast<String, dynamic>()));
      }
    }
    return result;
  }

  bool _sameItem(LocalBookmark a, LocalBookmark b) {
    return jsonEncode(a.toJson()) == jsonEncode(b.toJson());
  }
}
