import 'package:flutter/foundation.dart';

import '../constants.dart';
import 'topic.dart';

/// Sorting options for the local bookmark library.
enum LocalBookmarkSortBy {
  latest,
  oldest,
  mostViewed,
  title,
}

/// Offline-capable local bookmark model for NodeSeek posts/topics.
///
/// Uses a composite key [dedupeKey] (`"$topicId:${postId ?? 0}"`) and tracks:
/// - Site metadata (`title`, `url`, `author`, `siteCategory`, `siteTags`, counts)
/// - User metadata (`category`, `tags`, `note`, `pinned`, `pinnedAt`)
/// - Offline snapshot (`excerpt`, `contentHtml`, `contentText`, `localContentSavedAt`)
/// - Sync pointers (`notionPageId`, `docUrl`, `remoteUrl`, `contentSyncedAt`)
/// - Soft-delete tombstone (`deletedAt`) for multi-device propagation
@immutable
class LocalBookmark {
  const LocalBookmark({
    required this.topicId,
    this.postId,
    required this.title,
    required this.url,
    this.author,
    this.siteCategory,
    this.siteTags = const [],
    this.excerpt,
    this.contentHtml,
    this.contentText,
    this.viewCount = 0,
    this.replyCount = 0,
    this.category,
    this.tags = const [],
    this.note,
    this.pinned = false,
    this.pinnedAt,
    required this.createdAt,
    required this.updatedAt,
    this.localContentSavedAt,
    this.contentSyncedAt,
    this.deletedAt,
    this.notionPageId,
    this.docUrl,
    this.remoteUrl,
  });

  final int topicId;
  final int? postId;
  final String title;
  final String url;
  final String? author;
  final String? siteCategory;
  final List<String> siteTags;
  final String? excerpt;
  final String? contentHtml;
  final String? contentText;
  final int viewCount;
  final int replyCount;

  // User-owned organization metadata
  final String? category;
  final List<String> tags;
  final String? note;
  final bool pinned;
  final DateTime? pinnedAt;

  // Timestamps & sync metadata
  final DateTime createdAt;
  final DateTime updatedAt;
  final DateTime? localContentSavedAt;
  final DateTime? contentSyncedAt;
  final DateTime? deletedAt;

  // Cloud pointers
  final String? notionPageId;
  final String? docUrl;
  final String? remoteUrl;

  /// Composite unique key aligning whole-topic bookmarks to `postId = 0`.
  String get dedupeKey => '$topicId:${postId ?? 0}';

  bool get isDeleted => deletedAt != null;

  bool get hasOfflineContent =>
      localContentSavedAt != null ||
      (contentHtml != null && contentHtml!.trim().isNotEmpty) ||
      (contentText != null && contentText!.trim().isNotEmpty);

  /// Plain text fallback suitable for search previews and Notion/WebDAV export.
  String get searchableText => [
    title,
    author ?? '',
    siteCategory ?? '',
    ...siteTags,
    category ?? '',
    ...tags,
    note ?? '',
    excerpt ?? '',
    contentText ?? '',
  ].join(' ').toLowerCase();

  /// Derives a bookmark from an online [Topic] item while honoring NodeSeek URL
  /// format.
  factory LocalBookmark.fromTopic(
    Topic topic, {
    String baseUrl = AppConstants.baseUrl,
    DateTime? now,
  }) {
    final ts = (now ?? DateTime.now()).toUtc();
    final trimmedBase = baseUrl.endsWith('/')
        ? baseUrl.substring(0, baseUrl.length - 1)
        : baseUrl;
    final cleanExcerpt = _stripHtml(topic.excerpt);
    final url = topic.slug.isNotEmpty
        ? '$trimmedBase/t/${topic.slug}/${topic.id}'
        : '$trimmedBase/post-${topic.id}-1';
    return LocalBookmark(
      topicId: topic.id,
      postId: topic.bookmarkedPostNumber,
      title: topic.title,
      url: url,
      author: topic.lastPosterUsername,
      siteCategory: topic.categoryName ?? topic.categorySlug,
      siteTags: topic.tags.map((t) => t.name).where((n) => n.isNotEmpty).toList(),
      excerpt: cleanExcerpt.isNotEmpty ? cleanExcerpt : null,
      viewCount: topic.views,
      replyCount: topic.replyCount,
      note: (topic.bookmarkName != null && topic.bookmarkName!.trim().isNotEmpty)
          ? topic.bookmarkName!.trim()
          : null,
      createdAt: topic.createdAt?.toUtc() ?? ts,
      updatedAt: ts,
    );
  }

  LocalBookmark copyWith({
    int? topicId,
    int? postId,
    bool clearPostId = false,
    String? title,
    String? url,
    String? author,
    bool clearAuthor = false,
    String? siteCategory,
    List<String>? siteTags,
    String? excerpt,
    bool clearExcerpt = false,
    String? contentHtml,
    bool clearContentHtml = false,
    String? contentText,
    bool clearContentText = false,
    int? viewCount,
    int? replyCount,
    String? category,
    bool clearCategory = false,
    List<String>? tags,
    String? note,
    bool clearNote = false,
    bool? pinned,
    DateTime? pinnedAt,
    bool clearPinnedAt = false,
    DateTime? createdAt,
    DateTime? updatedAt,
    DateTime? localContentSavedAt,
    bool clearLocalContentSavedAt = false,
    DateTime? contentSyncedAt,
    bool clearContentSyncedAt = false,
    DateTime? deletedAt,
    bool clearDeletedAt = false,
    String? notionPageId,
    bool clearNotionPageId = false,
    String? docUrl,
    bool clearDocUrl = false,
    String? remoteUrl,
    bool clearRemoteUrl = false,
  }) {
    return LocalBookmark(
      topicId: topicId ?? this.topicId,
      postId: clearPostId ? null : (postId ?? this.postId),
      title: title ?? this.title,
      url: url ?? this.url,
      author: clearAuthor ? null : (author ?? this.author),
      siteCategory: siteCategory ?? this.siteCategory,
      siteTags: siteTags ?? this.siteTags,
      excerpt: clearExcerpt ? null : (excerpt ?? this.excerpt),
      contentHtml: clearContentHtml ? null : (contentHtml ?? this.contentHtml),
      contentText: clearContentText ? null : (contentText ?? this.contentText),
      viewCount: viewCount ?? this.viewCount,
      replyCount: replyCount ?? this.replyCount,
      category: clearCategory ? null : (category ?? this.category),
      tags: tags ?? this.tags,
      note: clearNote ? null : (note ?? this.note),
      pinned: pinned ?? this.pinned,
      pinnedAt: clearPinnedAt ? null : (pinnedAt ?? this.pinnedAt),
      createdAt: createdAt ?? this.createdAt,
      updatedAt: updatedAt ?? this.updatedAt,
      localContentSavedAt: clearLocalContentSavedAt
          ? null
          : (localContentSavedAt ?? this.localContentSavedAt),
      contentSyncedAt: clearContentSyncedAt
          ? null
          : (contentSyncedAt ?? this.contentSyncedAt),
      deletedAt: clearDeletedAt ? null : (deletedAt ?? this.deletedAt),
      notionPageId: clearNotionPageId
          ? null
          : (notionPageId ?? this.notionPageId),
      docUrl: clearDocUrl ? null : (docUrl ?? this.docUrl),
      remoteUrl: clearRemoteUrl ? null : (remoteUrl ?? this.remoteUrl),
    );
  }

  /// Merges two versions of the same bookmark using latest-timestamp-wins
  /// semantics while preserving tombstone propagation and cloud pointers.
  LocalBookmark mergeWith(LocalBookmark other) {
    final selfTime = _effectiveEventTime(this);
    final otherTime = _effectiveEventTime(other);
    final winner = otherTime.isAfter(selfTime) ? other : this;
    final loser = identical(winner, this) ? other : this;

    if (winner.isDeleted) {
      return winner.copyWith(
        clearLocalContentSavedAt: true,
        clearContentHtml: true,
        clearContentText: true,
        notionPageId: winner.notionPageId ?? loser.notionPageId,
        docUrl: winner.docUrl ?? loser.docUrl,
        remoteUrl: winner.remoteUrl ?? loser.remoteUrl,
      );
    }

    // Keep whichever side has the newer offline snapshot timestamp.
    final winnerContentTime = winner.localContentSavedAt;
    final loserContentTime = loser.localContentSavedAt;
    final useLoserContent =
        loserContentTime != null &&
        (winnerContentTime == null ||
            loserContentTime.isAfter(winnerContentTime));

    return winner.copyWith(
      clearDeletedAt: true,
      notionPageId: winner.notionPageId ?? loser.notionPageId,
      docUrl: winner.docUrl ?? loser.docUrl,
      remoteUrl: winner.remoteUrl ?? loser.remoteUrl,
      contentSyncedAt: _maxTime(winner.contentSyncedAt, loser.contentSyncedAt),
      contentHtml: useLoserContent ? loser.contentHtml : winner.contentHtml,
      contentText: useLoserContent ? loser.contentText : winner.contentText,
      localContentSavedAt: useLoserContent
          ? loser.localContentSavedAt
          : winner.localContentSavedAt,
    );
  }

  Map<String, dynamic> toJson() => {
    'topicId': topicId,
    if (postId != null) 'postId': postId,
    'title': title,
    'url': url,
    if (author != null) 'author': author,
    if (siteCategory != null) 'siteCategory': siteCategory,
    if (siteTags.isNotEmpty) 'siteTags': siteTags,
    if (excerpt != null) 'excerpt': excerpt,
    if (contentHtml != null) 'contentHtml': contentHtml,
    if (contentText != null) 'contentText': contentText,
    'viewCount': viewCount,
    'replyCount': replyCount,
    if (category != null) 'category': category,
    if (tags.isNotEmpty) 'tags': tags,
    if (note != null) 'note': note,
    'pinned': pinned,
    if (pinnedAt != null) 'pinnedAt': pinnedAt!.toUtc().toIso8601String(),
    'createdAt': createdAt.toUtc().toIso8601String(),
    'updatedAt': updatedAt.toUtc().toIso8601String(),
    if (localContentSavedAt != null)
      'localContentSavedAt': localContentSavedAt!.toUtc().toIso8601String(),
    if (contentSyncedAt != null)
      'contentSyncedAt': contentSyncedAt!.toUtc().toIso8601String(),
    if (deletedAt != null) 'deletedAt': deletedAt!.toUtc().toIso8601String(),
    if (notionPageId != null) 'notionPageId': notionPageId,
    if (docUrl != null) 'docUrl': docUrl,
    if (remoteUrl != null) 'remoteUrl': remoteUrl,
  };

  factory LocalBookmark.fromJson(Map<String, dynamic> json) {
    final topicId = (json['topicId'] as num?)?.toInt();
    if (topicId == null) {
      throw const FormatException('LocalBookmark missing required topicId');
    }
    final now = DateTime.now().toUtc();
    return LocalBookmark(
      topicId: topicId,
      postId: (json['postId'] as num?)?.toInt(),
      title: json['title'] as String? ?? '',
      url: json['url'] as String? ?? '',
      author: json['author'] as String?,
      siteCategory: json['siteCategory'] as String?,
      siteTags: _parseStringList(json['siteTags']),
      excerpt: json['excerpt'] as String?,
      contentHtml: json['contentHtml'] as String?,
      contentText: json['contentText'] as String?,
      viewCount: (json['viewCount'] as num?)?.toInt() ?? 0,
      replyCount: (json['replyCount'] as num?)?.toInt() ?? 0,
      category: json['category'] as String?,
      tags: _parseStringList(json['tags']),
      note: json['note'] as String?,
      pinned: json['pinned'] as bool? ?? false,
      pinnedAt: _parseDate(json['pinnedAt']),
      createdAt: _parseDate(json['createdAt']) ?? now,
      updatedAt: _parseDate(json['updatedAt']) ?? now,
      localContentSavedAt: _parseDate(json['localContentSavedAt']),
      contentSyncedAt: _parseDate(json['contentSyncedAt']),
      deletedAt: _parseDate(json['deletedAt']),
      notionPageId: json['notionPageId'] as String?,
      docUrl: json['docUrl'] as String?,
      remoteUrl: json['remoteUrl'] as String?,
    );
  }

  static DateTime _effectiveEventTime(LocalBookmark item) {
    final deleted = item.deletedAt;
    if (deleted != null && deleted.isAfter(item.updatedAt)) {
      return deleted;
    }
    return item.updatedAt;
  }

  static DateTime? _maxTime(DateTime? a, DateTime? b) {
    if (a == null) return b;
    if (b == null) return a;
    return a.isAfter(b) ? a : b;
  }

  static DateTime? _parseDate(Object? raw) {
    if (raw is String && raw.isNotEmpty) {
      return DateTime.tryParse(raw)?.toUtc();
    }
    return null;
  }

  static List<String> _parseStringList(Object? raw) {
    if (raw is List) {
      return raw
          .map((e) => e.toString().trim())
          .where((e) => e.isNotEmpty)
          .toList();
    }
    return const [];
  }

  static String _stripHtml(String? html) {
    if (html == null || html.isEmpty) return '';
    return html
        .replaceAll(RegExp(r'<[^>]*>'), '')
        .replaceAll('&hellip;', '...')
        .replaceAll('&amp;', '&')
        .replaceAll('&lt;', '<')
        .replaceAll('&gt;', '>')
        .replaceAll('&quot;', '"')
        .replaceAll('&#39;', "'")
        .replaceAll('&nbsp;', ' ')
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();
  }
}

/// Versioned JSON backup envelope for exporting/importing local bookmarks.
@immutable
class LocalBookmarkBackup {
  const LocalBookmarkBackup({
    this.schemaVersion = currentSchemaVersion,
    required this.exportedAt,
    required this.accountKey,
    required this.items,
  });

  static const int currentSchemaVersion = 1;

  final int schemaVersion;
  final DateTime exportedAt;
  final String accountKey;
  final List<LocalBookmark> items;

  Map<String, dynamic> toJson() => {
    'schemaVersion': schemaVersion,
    'exportedAt': exportedAt.toUtc().toIso8601String(),
    'accountKey': accountKey,
    'items': items.map((e) => e.toJson()).toList(),
  };

  factory LocalBookmarkBackup.fromJson(Map<String, dynamic> json) {
    final version = (json['schemaVersion'] as num?)?.toInt() ?? 1;
    if (version > currentSchemaVersion) {
      throw FormatException('Unsupported backup schemaVersion: $version');
    }
    final rawItems = json['items'];
    if (rawItems is! List) {
      throw const FormatException('Backup JSON missing items list');
    }
    final parsed = <LocalBookmark>[];
    for (final entry in rawItems) {
      if (entry is Map<String, dynamic>) {
        parsed.add(LocalBookmark.fromJson(entry));
      } else if (entry is Map) {
        parsed.add(LocalBookmark.fromJson(entry.cast<String, dynamic>()));
      }
    }
    return LocalBookmarkBackup(
      schemaVersion: version,
      exportedAt:
          DateTime.tryParse(json['exportedAt'] as String? ?? '')?.toUtc() ??
          DateTime.now().toUtc(),
      accountKey: json['accountKey'] as String? ?? 'anon',
      items: parsed,
    );
  }
}
