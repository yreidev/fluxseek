import 'package:flutter/foundation.dart';

import '../../models/local_bookmark.dart';
import 'markdown_to_notion_blocks.dart';
import 'notion_client.dart';

/// Incremental query result from Notion containing active items and archived
/// / trashed remote page IDs.
@immutable
class NotionFetchResult {
  const NotionFetchResult({
    required this.items,
    required this.deletedPageIds,
  });

  final List<LocalBookmark> items;
  final Set<String> deletedPageIds;
}

/// Notion database adapter enforcing **metadata/body separation**:
/// - [upsertMetadata] only patches page properties (`PATCH /v1/pages/{id}`)
///   and never overwrites page body blocks.
/// - [syncContent] appends converted Markdown/HTML blocks in batches of 100.
class NotionBookmarkBackend {
  NotionBookmarkBackend({
    required this.client,
    required this.databaseId,
  });

  final NotionClient client;
  final String databaseId;

  static final Map<String, String> _titlePropCache = {};
  static final Set<String> _schemaEnsured = {};

  static void clearSchemaCache() {
    _titlePropCache.clear();
    _schemaEnsured.clear();
  }

  Future<String> _ensureSchema() async {
    final cachedTitle = _titlePropCache[databaseId];
    if (cachedTitle != null && _schemaEnsured.contains(databaseId)) {
      return cachedTitle;
    }

    final db = await client.retrieveDatabase(databaseId);
    final rawProps = (db['properties'] as Map?)?.cast<String, dynamic>() ?? {};

    String titleProp = 'Name';
    for (final entry in rawProps.entries) {
      final def = entry.value;
      if (def is Map && def['type'] == 'title') {
        titleProp = entry.key;
        break;
      }
    }

    final missing = <String, dynamic>{};
    void addIfMissing(String name, Map<String, dynamic> spec) {
      if (!rawProps.containsKey(name)) {
        missing[name] = spec;
      }
    }

    addIfMissing('URL', {'url': <String, dynamic>{}});
    addIfMissing('Author', {'rich_text': <String, dynamic>{}});
    addIfMissing('Category', {'select': <String, dynamic>{}});
    addIfMissing('Tags', {'multi_select': <String, dynamic>{}});
    addIfMissing('Note', {'rich_text': <String, dynamic>{}});
    addIfMissing('Pinned', {'checkbox': <String, dynamic>{}});
    addIfMissing('TopicId', {'number': {'format': 'number'}});
    addIfMissing('PostId', {'number': {'format': 'number'}});
    addIfMissing('UpdatedAt', {'date': <String, dynamic>{}});
    addIfMissing('ContentSyncedAt', {'date': <String, dynamic>{}});

    if (missing.isNotEmpty) {
      await client.updateDatabaseProperties(databaseId, missing);
    }

    _titlePropCache[databaseId] = titleProp;
    _schemaEnsured.add(databaseId);
    return titleProp;
  }

  /// Fetches the database title to verify connectivity and permissions.
  Future<String> testDatabase() async {
    final db = await client.retrieveDatabase(databaseId);
    await _ensureSchema();
    final titleList = db['title'];
    if (titleList is List && titleList.isNotEmpty) {
      final text = titleList
          .map((e) => (e is Map ? e['plain_text'] : null)?.toString() ?? '')
          .join()
          .trim();
      if (text.isNotEmpty) return text;
    }
    return databaseId;
  }

  Future<NotionFetchResult> fetchAll() => _queryPages();

  Future<NotionFetchResult> fetchSince(DateTime sinceUtc) => _queryPages(
    filter: {
      'timestamp': 'last_edited_time',
      'last_edited_time': {'after': sinceUtc.toUtc().toIso8601String()},
    },
  );

  Future<NotionFetchResult> _queryPages({Map<String, dynamic>? filter}) async {
    final titleProp = await _ensureSchema();
    final items = <LocalBookmark>[];
    final deletedIds = <String>{};
    String? cursor;

    do {
      final res = await client.queryDatabase(
        databaseId,
        filter: filter,
        startCursor: cursor,
      );
      final results = res['results'];
      if (results is List) {
        for (final entry in results) {
          if (entry is! Map) continue;
          final page = entry.cast<String, dynamic>();
          final pageId = page['id']?.toString() ?? '';
          final archived =
              page['archived'] == true || page['in_trash'] == true;
          if (archived) {
            if (pageId.isNotEmpty) deletedIds.add(pageId);
            continue;
          }
          final item = _pageToBookmark(page, titleProp);
          if (item != null) items.add(item);
        }
      }
      final hasMore = res['has_more'] == true;
      cursor = hasMore ? res['next_cursor']?.toString() : null;
    } while (cursor != null && cursor.isNotEmpty);

    return NotionFetchResult(items: items, deletedPageIds: deletedIds);
  }

  /// Upserts metadata ONLY — never modifies page body blocks.
  Future<({String pageId, String? docUrl})> upsertMetadata(
    LocalBookmark item,
  ) async {
    final titleProp = await _ensureSchema();
    final properties = _bookmarkToProperties(item, titleProp);
    final existingId = item.notionPageId;
    if (existingId != null && existingId.isNotEmpty) {
      final updated = await client.updatePageProperties(existingId, properties);
      return (
        pageId: existingId,
        docUrl: updated['url']?.toString() ?? item.docUrl,
      );
    }

    final created = await client.createPage(
      databaseId: databaseId,
      properties: properties,
    );
    return (
      pageId: created['id']?.toString() ?? '',
      docUrl: created['url']?.toString(),
    );
  }

  /// Syncs page body blocks using Markdown/HTML conversion and 100-block batch
  /// appends. Only deletes existing blocks when [overwrite] is `true`.
  Future<({String pageId, String? docUrl, int blockCount})> syncContent(
    LocalBookmark item, {
    required String contentMarkdownOrHtml,
    bool isHtml = false,
    bool overwrite = false,
  }) async {
    final blocks = isHtml
        ? htmlToNotionBlocks(contentMarkdownOrHtml)
        : markdownToNotionBlocks(contentMarkdownOrHtml);

    final meta = await upsertMetadata(item);
    final pageId = meta.pageId;
    if (pageId.isEmpty) {
      return (pageId: '', docUrl: meta.docUrl, blockCount: 0);
    }

    if (overwrite) {
      await _clearPageBlocks(pageId);
    }

    final chunks = chunkNotionBlocks(blocks);
    for (final chunk in chunks) {
      await client.appendBlockChildren(pageId, chunk);
    }

    // Record content sync timestamp in metadata without touching body again.
    await client.updatePageProperties(pageId, {
      'ContentSyncedAt': {
        'date': {'start': DateTime.now().toUtc().toIso8601String()},
      },
    });

    return (pageId: pageId, docUrl: meta.docUrl, blockCount: blocks.length);
  }

  Future<void> deleteItem(String pageId) async {
    if (pageId.trim().isEmpty) return;
    await client.archivePage(pageId);
  }

  Future<void> _clearPageBlocks(String pageId) async {
    String? cursor;
    final ids = <String>[];
    do {
      final res = await client.retrieveBlockChildren(
        pageId,
        startCursor: cursor,
      );
      final results = res['results'];
      if (results is List) {
        for (final entry in results) {
          if (entry is Map && entry['id'] != null) {
            ids.add(entry['id'].toString());
          }
        }
      }
      cursor = res['has_more'] == true ? res['next_cursor']?.toString() : null;
    } while (cursor != null && cursor.isNotEmpty);

    for (final id in ids) {
      await client.deleteBlock(id);
    }
  }

  Map<String, dynamic> _bookmarkToProperties(
    LocalBookmark item,
    String titleProp,
  ) {
    final props = <String, dynamic>{
      titleProp: {
        'title': [
          {
            'type': 'text',
            'text': {
              'content': _clip(item.title.isEmpty ? 'Untitled' : item.title),
            },
          },
        ],
      },
      'Pinned': {'checkbox': item.pinned},
      'TopicId': {'number': item.topicId},
      'PostId': {'number': item.postId ?? 0},
      'UpdatedAt': {
        'date': {'start': item.updatedAt.toUtc().toIso8601String()},
      },
    };
    if (item.url.isNotEmpty) {
      props['URL'] = {'url': item.url};
    }
    if (item.author != null && item.author!.trim().isNotEmpty) {
      props['Author'] = {
        'rich_text': [
          {'type': 'text', 'text': {'content': _clip(item.author!.trim())}},
        ],
      };
    }
    if (item.category != null && item.category!.trim().isNotEmpty) {
      props['Category'] = {
        'select': {'name': _clip(item.category!.trim(), 100)},
      };
    }
    if (item.tags.isNotEmpty) {
      props['Tags'] = {
        'multi_select': item.tags
            .take(20)
            .map((t) => {'name': _clip(t.replaceAll(',', ' ').trim(), 100)})
            .toList(),
      };
    }
    if (item.note != null && item.note!.trim().isNotEmpty) {
      props['Note'] = {
        'rich_text': [
          {'type': 'text', 'text': {'content': _clip(item.note!.trim())}},
        ],
      };
    }
    if (item.contentSyncedAt != null) {
      props['ContentSyncedAt'] = {
        'date': {'start': item.contentSyncedAt!.toUtc().toIso8601String()},
      };
    }
    return props;
  }

  LocalBookmark? _pageToBookmark(
    Map<String, dynamic> page,
    String titleProp,
  ) {
    final props = (page['properties'] as Map?)?.cast<String, dynamic>() ?? {};
    final pageId = page['id']?.toString();
    final docUrl = page['url']?.toString();
    final topicId = _readNumber(props['TopicId'])?.toInt();
    if (topicId == null || topicId <= 0) return null;

    final postIdRaw = _readNumber(props['PostId'])?.toInt();
    final postId = (postIdRaw == null || postIdRaw <= 0) ? null : postIdRaw;
    final lastEdited =
        DateTime.tryParse(page['last_edited_time']?.toString() ?? '')?.toUtc() ??
        DateTime.now().toUtc();
    final updatedAt = _readDate(props['UpdatedAt']) ?? lastEdited;
    final createdAt =
        DateTime.tryParse(page['created_time']?.toString() ?? '')?.toUtc() ??
        updatedAt;

    return LocalBookmark(
      topicId: topicId,
      postId: postId,
      title: _readTitle(props[titleProp]),
      url: _readUrl(props['URL']) ?? '',
      author: _readRichText(props['Author']),
      category: _readSelect(props['Category']),
      tags: _readMultiSelect(props['Tags']),
      note: _readRichText(props['Note']),
      pinned: _readCheckbox(props['Pinned']),
      createdAt: createdAt,
      updatedAt: updatedAt,
      contentSyncedAt: _readDate(props['ContentSyncedAt']),
      notionPageId: pageId,
      docUrl: docUrl,
    );
  }

  static String _clip(String text, [int max = kNotionMaxTextChunk]) =>
      text.length <= max ? text : text.substring(0, max);

  static String _readTitle(Object? prop) {
    if (prop is Map && prop['title'] is List) {
      return (prop['title'] as List)
          .map((e) => (e is Map ? e['plain_text'] : null)?.toString() ?? '')
          .join()
          .trim();
    }
    return '';
  }

  static String? _readRichText(Object? prop) {
    if (prop is Map && prop['rich_text'] is List) {
      final value = (prop['rich_text'] as List)
          .map((e) => (e is Map ? e['plain_text'] : null)?.toString() ?? '')
          .join()
          .trim();
      return value.isEmpty ? null : value;
    }
    return null;
  }

  static String? _readUrl(Object? prop) =>
      prop is Map ? prop['url']?.toString() : null;

  static String? _readSelect(Object? prop) =>
      prop is Map && prop['select'] is Map
      ? (prop['select'] as Map)['name']?.toString()
      : null;

  static List<String> _readMultiSelect(Object? prop) {
    if (prop is Map && prop['multi_select'] is List) {
      return (prop['multi_select'] as List)
          .map((e) => (e is Map ? e['name'] : null)?.toString() ?? '')
          .where((s) => s.isNotEmpty)
          .toList();
    }
    return const [];
  }

  static bool _readCheckbox(Object? prop) =>
      prop is Map && prop['checkbox'] == true;

  static num? _readNumber(Object? prop) =>
      prop is Map && prop['number'] is num ? prop['number'] as num : null;

  static DateTime? _readDate(Object? prop) {
    if (prop is Map && prop['date'] is Map) {
      final start = (prop['date'] as Map)['start']?.toString();
      return start != null ? DateTime.tryParse(start)?.toUtc() : null;
    }
    return null;
  }
}
