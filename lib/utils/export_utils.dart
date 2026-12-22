import 'dart:io';

import 'package:cross_file/cross_file.dart';
import 'package:flutter/foundation.dart';

import '../l10n/s.dart';
import '../models/local_bookmark.dart';
import '../models/topic.dart';
import '../services/export_history_service.dart';
import '../services/local_bookmark_service.dart';
import '../services/nodeseek/node_seek_client.dart';
import '../services/notion/notion_config.dart';
import '../services/notion/notion_sync_service.dart';
import 'share_utils.dart';

/// 导出范围
enum ExportScope {
  /// 仅主帖
  firstPostOnly,

  /// 全部帖子
  allPosts,
}

/// 导出格式
enum ExportFormat {
  markdown('Markdown', 'md'),
  html('HTML', 'html');

  const ExportFormat(this.displayName, this.extension);
  final String displayName;
  final String extension;
}

/// 导出目标去向。
enum ExportDestination {
  save,
  saveAs,
  share,
  localBookmark,
  notion,
}

/// 导出结果元数据。
@immutable
class ExportResult {
  const ExportResult({
    required this.postCount,
    this.savedPath,
    this.destination,
  });

  final int postCount;
  final String? savedPath;
  final ExportDestination? destination;
}

/// 导出工具类
class ExportUtils {
  ExportUtils._();

  static final NodeSeekClient _service = NodeSeekClient();

  /// Markdown 导出最大帖子数限制（需要逐个请求原始内容）
  static const int maxMarkdownPosts = 10;

  /// 批量获取帖子的每批数量
  static const int _batchSize = 20;

  /// 请求间隔（毫秒）
  static const int _requestDelayMs = 300;

  /// 导出话题（保留旧签名，支持传入 [destination] 与 [accountKey]）。
  static Future<int> exportTopic({
    required TopicDetail detail,
    required ExportScope scope,
    required ExportFormat format,
    ExportDestination? destination,
    String? accountKey,
    void Function(int current, int total)? onProgress,
  }) async {
    final result = await exportTopicWithResult(
      detail: detail,
      scope: scope,
      format: format,
      destination: destination,
      accountKey: accountKey,
      onProgress: onProgress,
    );
    return result.postCount;
  }

  /// 导出话题并返回详细结果。
  static Future<ExportResult> exportTopicWithResult({
    required TopicDetail detail,
    required ExportScope scope,
    required ExportFormat format,
    ExportDestination? destination,
    String? accountKey,
    void Function(int current, int total)? onProgress,
  }) async {
    final posts = await _collectPostsForExport(
      detail: detail,
      scope: scope,
      format: format,
      onProgress: format == ExportFormat.html ? onProgress : null,
    );

    final sourceUrl = ShareUtils.topicUrl(detail.id);
    final resolvedDestination = destination ?? ExportDestination.share;

    // 存入本地书签（离线 Markdown 快照）
    if (resolvedDestination == ExportDestination.localBookmark) {
      final markdown = await _exportToMarkdown(detail, posts, onProgress);
      final bookmark = _buildBookmarkFromDetail(
        detail: detail,
        posts: posts,
        sourceUrl: sourceUrl,
      );
      await LocalBookmarkService.instance.upsert(bookmark);
      await LocalBookmarkService.instance.saveOfflineSnapshot(
        bookmark.dedupeKey,
        contentHtml: posts.first.cooked,
        contentText: _stripHtml(markdown),
        markdown: markdown,
      );
      await ExportHistoryService.instance.record(
        topicId: detail.id,
        topicTitle: detail.title,
        format: ExportHistoryFormat.markdown,
        destination: resolvedDestination.name,
        postCount: posts.length,
        sourceUrl: sourceUrl,
      );
      return ExportResult(
        postCount: posts.length,
        destination: resolvedDestination,
      );
    }

    // 同步到 Notion
    if (resolvedDestination == ExportDestination.notion) {
      final effectiveAccount = LocalBookmarkService.normalizeAccountKey(
        accountKey ?? LocalBookmarkService.instance.accountKey,
      );
      final config = await NotionConfigStore.instance.load(effectiveAccount);
      if (!config.isConfigured) {
        throw StateError(S.current.settingsExportUx_notionNotConfigured);
      }
      final markdown = await _exportToMarkdown(detail, posts, onProgress);
      final bookmark = _buildBookmarkFromDetail(
        detail: detail,
        posts: posts,
        sourceUrl: sourceUrl,
      );
      await LocalBookmarkService.instance.upsert(bookmark);
      await LocalBookmarkService.instance.saveOfflineSnapshot(
        bookmark.dedupeKey,
        contentHtml: posts.first.cooked,
        contentText: _stripHtml(markdown),
        markdown: markdown,
      );
      final synced = await NotionSyncService.instance.exportBookmark(
        bookmark,
        accountKey: effectiveAccount,
        overwrite: true,
        configOverride: config,
      );
      await ExportHistoryService.instance.record(
        topicId: detail.id,
        topicTitle: detail.title,
        format: ExportHistoryFormat.notion,
        destination: resolvedDestination.name,
        postCount: posts.length,
        filePath: synced.docUrl,
        sourceUrl: sourceUrl,
      );
      return ExportResult(
        postCount: posts.length,
        savedPath: synced.docUrl,
        destination: resolvedDestination,
      );
    }

    // 文件导出：Markdown / HTML
    final content = switch (format) {
      ExportFormat.markdown => await _exportToMarkdown(
        detail,
        posts,
        onProgress,
      ),
      ExportFormat.html => _exportToHtml(detail, posts),
    };

    final file = await _writeOutboxFile(
      content: content,
      title: detail.title,
      extension: format.extension,
    );
    final mimeType = switch (format) {
      ExportFormat.markdown => 'text/markdown',
      ExportFormat.html => 'text/html',
    };
    final xFile = XFile(file.path, mimeType: mimeType);

    String? savedPath;
    switch (resolvedDestination) {
      case ExportDestination.save:
        savedPath = await ShareUtils.saveFile(xFile);
      case ExportDestination.saveAs:
        savedPath = await ShareUtils.saveAsFile(xFile);
      case ExportDestination.share:
        if (destination == null) {
          await ShareUtils.shareOrSaveFile(xFile, subject: detail.title);
        } else {
          await ShareUtils.shareFile(xFile, subject: detail.title);
        }
        savedPath = file.path;
      case ExportDestination.localBookmark:
      case ExportDestination.notion:
        break;
    }

    if (savedPath != null || resolvedDestination == ExportDestination.share) {
      await ExportHistoryService.instance.record(
        topicId: detail.id,
        topicTitle: detail.title,
        format: format == ExportFormat.html
            ? ExportHistoryFormat.html
            : ExportHistoryFormat.markdown,
        destination: resolvedDestination.name,
        postCount: posts.length,
        filePath: savedPath,
        sourceUrl: sourceUrl,
      );
    }

    return ExportResult(
      postCount: posts.length,
      savedPath: savedPath,
      destination: resolvedDestination,
    );
  }

  static Future<List<Post>> _collectPostsForExport({
    required TopicDetail detail,
    required ExportScope scope,
    required ExportFormat format,
    void Function(int current, int total)? onProgress,
  }) async {
    List<int> postIds;
    if (scope == ExportScope.firstPostOnly) {
      if (detail.postStream.stream.isEmpty) {
        throw Exception(S.current.export_noPostsToExport);
      }
      postIds = [detail.postStream.stream.first];
    } else {
      postIds = List.from(detail.postStream.stream);
    }

    if (postIds.isEmpty) {
      throw Exception(S.current.export_noPostsToExport);
    }

    if (format == ExportFormat.markdown && postIds.length > maxMarkdownPosts) {
      postIds = postIds.take(maxMarkdownPosts).toList();
    }

    final posts = await _fetchPosts(
      topicId: detail.id,
      postIds: postIds,
      onProgress: onProgress,
    );

    if (posts.isEmpty) {
      throw Exception(S.current.export_fetchPostsFailed);
    }
    return posts;
  }

  static LocalBookmark _buildBookmarkFromDetail({
    required TopicDetail detail,
    required List<Post> posts,
    required String sourceUrl,
  }) {
    final now = DateTime.now().toUtc();
    final first = posts.first;
    final excerptText = _stripHtml(first.cooked);
    final excerpt = excerptText.length > 180
        ? '${excerptText.substring(0, 180)}…'
        : excerptText;
    return LocalBookmark(
      topicId: detail.id,
      title: detail.title,
      url: sourceUrl,
      author: detail.createdBy?.username ?? first.username,
      siteTags: [for (final tag in detail.tags ?? const <Tag>[]) tag.name],
      excerpt: excerpt,
      viewCount: detail.views,
      replyCount: (detail.postsCount - 1).clamp(0, 1 << 30),
      createdAt: detail.createdAt?.toUtc() ?? now,
      updatedAt: now,
    );
  }

  /// 批量获取帖子数据
  static Future<List<Post>> _fetchPosts({
    required int topicId,
    required List<int> postIds,
    void Function(int current, int total)? onProgress,
  }) async {
    final allPosts = <Post>[];
    final total = postIds.length;

    for (int i = 0; i < postIds.length; i += _batchSize) {
      if (i > 0) {
        await Future.delayed(const Duration(milliseconds: _requestDelayMs));
      }

      final batchIds = postIds.skip(i).take(_batchSize).toList();
      try {
        final postStream = await _service.getPosts(topicId, batchIds);
        allPosts.addAll(postStream.posts);
        onProgress?.call(allPosts.length, total);
      } catch (e) {
        debugPrint(
          '[ExportUtils] getPosts failed for batch starting at $i: $e',
        );
      }
    }

    allPosts.sort((a, b) => a.postNumber.compareTo(b.postNumber));
    return allPosts;
  }

  /// 导出为 Markdown
  static Future<String> _exportToMarkdown(
    TopicDetail detail,
    List<Post> posts,
    void Function(int current, int total)? onProgress,
  ) async {
    final buffer = StringBuffer();

    buffer.writeln('# ${detail.title}');
    buffer.writeln();
    final sourceUrl = ShareUtils.topicUrl(detail.id);
    buffer.writeln('> 来源: $sourceUrl');
    buffer.writeln();
    buffer.writeln('---');
    buffer.writeln();

    for (int i = 0; i < posts.length; i++) {
      final post = posts[i];
      onProgress?.call(i + 1, posts.length);

      if (i > 0) {
        await Future.delayed(const Duration(milliseconds: _requestDelayMs));
      }

      buffer.writeln('## #${post.postNumber} @${post.username}');
      buffer.writeln();

      String? raw;
      try {
        raw = await _service.getPostRaw(post.id);
      } catch (e) {
        debugPrint('[ExportUtils] getPostRaw failed for post ${post.id}: $e');
      }

      if (raw != null && raw.isNotEmpty) {
        buffer.writeln(raw);
      } else {
        buffer.writeln(_stripHtml(post.cooked));
      }

      buffer.writeln();
      buffer.writeln('---');
      buffer.writeln();
    }

    return buffer.toString();
  }

  /// 导出为 HTML
  static String _exportToHtml(TopicDetail detail, List<Post> posts) {
    final buffer = StringBuffer();

    buffer.writeln('<!DOCTYPE html>');
    buffer.writeln('<html lang="zh-CN">');
    buffer.writeln('<head>');
    buffer.writeln('<meta charset="UTF-8">');
    buffer.writeln(
      '<meta name="viewport" content="width=device-width, initial-scale=1.0">',
    );
    buffer.writeln('<title>${_escapeHtml(detail.title)}</title>');
    buffer.writeln('<style>');
    buffer.writeln(_htmlStyles);
    buffer.writeln('</style>');
    buffer.writeln('</head>');
    buffer.writeln('<body>');

    final sourceUrl = ShareUtils.topicUrl(detail.id);
    buffer.writeln('<header>');
    buffer.writeln('<h1>${_escapeHtml(detail.title)}</h1>');
    buffer.writeln(
      '<p class="source">来源: <a href="$sourceUrl">$sourceUrl</a></p>',
    );
    buffer.writeln('</header>');

    for (final post in posts) {
      buffer.writeln('<article class="post">');
      buffer.writeln('<div class="post-header">');
      buffer.writeln('<span class="post-number">#${post.postNumber}</span>');
      buffer.writeln(
        '<span class="username">@${_escapeHtml(post.username)}</span>',
      );
      buffer.writeln('</div>');
      buffer.writeln('<div class="post-content">');
      buffer.writeln(post.cooked);
      buffer.writeln('</div>');
      buffer.writeln('</article>');
    }

    buffer.writeln('</body>');
    buffer.writeln('</html>');

    return buffer.toString();
  }

  /// 通过 `ShareUtils.createOutboxFile` 写入中转文件（自动清理超过 1 天的过期文件）。
  static Future<File> _writeOutboxFile({
    required String content,
    required String title,
    required String extension,
  }) async {
    final safeName = _sanitizeFilename(title);
    final file = await ShareUtils.createOutboxFile('$safeName.$extension');
    await file.writeAsString(content, flush: true);
    return file;
  }

  /// 移除 HTML 标签
  static String _stripHtml(String html) {
    String text = html
        .replaceAll(RegExp(r'<br\s*/?>'), '\n')
        .replaceAll(RegExp(r'<p[^>]*>'), '\n')
        .replaceAll('</p>', '\n')
        .replaceAll(RegExp(r'<li[^>]*>'), '- ')
        .replaceAll('</li>', '\n')
        .replaceAll('&nbsp;', ' ')
        .replaceAll('&amp;', '&')
        .replaceAll('&lt;', '<')
        .replaceAll('&gt;', '>')
        .replaceAll('&quot;', '"')
        .replaceAll('&#39;', "'");

    text = text.replaceAll(RegExp(r'<[^>]+>'), '');
    text = text.replaceAll(RegExp(r'\n{3,}'), '\n\n');
    return text.trim();
  }

  /// 转义 HTML 特殊字符
  static String _escapeHtml(String text) {
    return text
        .replaceAll('&', '&amp;')
        .replaceAll('<', '&lt;')
        .replaceAll('>', '&gt;')
        .replaceAll('"', '&quot;')
        .replaceAll("'", '&#39;');
  }

  /// 清理文件名中的非法字符
  static String _sanitizeFilename(String name) {
    final sanitized = name
        .replaceAll(RegExp(r'[<>:"/\\|?*]'), '_')
        .replaceAll(RegExp(r'\s+'), '_');
    return sanitized.length > 50 ? sanitized.substring(0, 50) : sanitized;
  }

  /// HTML 样式（参考网页端样式）
  static const String _htmlStyles = '''
:root {
  --primary: #222;
  --primary-medium: #72859a;
  --primary-low: #d4dce3;
  --primary-very-low: #f0f3f5;
  --secondary: #fff;
  --tertiary: #0088cc;
  --tertiary-low: #e6f5fb;
  --success: #009900;
  --danger: #dc3545;
  --highlight: #fffbcc;
  --love: #fa6c8d;
}

* { box-sizing: border-box; }

body {
  font-family: -apple-system, BlinkMacSystemFont, 'Segoe UI', Roboto, 'Helvetica Neue', Arial, 'Noto Sans SC', 'PingFang SC', 'Microsoft YaHei', sans-serif;
  max-width: 800px;
  margin: 0 auto;
  padding: 20px;
  line-height: 1.6;
  color: var(--primary);
  background: var(--secondary);
}

header {
  margin-bottom: 24px;
  padding-bottom: 16px;
  border-bottom: 1px solid var(--primary-low);
}

h1 { font-size: 1.5rem; margin: 0 0 8px 0; line-height: 1.3; }
.source { color: var(--primary-medium); font-size: 0.875rem; }
.source a { color: var(--tertiary); text-decoration: none; }
.source a:hover { text-decoration: underline; }

.post { margin-bottom: 24px; padding-bottom: 16px; border-bottom: 1px solid var(--primary-low); }
.post:last-child { border-bottom: none; }
.post-header { margin-bottom: 12px; display: flex; align-items: center; gap: 8px; }
.post-number { display: inline-block; padding: 2px 8px; background: var(--tertiary-low); color: var(--tertiary); border-radius: 4px; font-size: 0.75rem; font-weight: bold; }
.username { color: var(--primary-medium); font-size: 0.875rem; }
.post-content { font-size: 0.9375rem; line-height: 1.5; overflow-wrap: break-word; }
.post-content > *:first-child { margin-top: 0; }
.post-content > *:last-child { margin-bottom: 0; }
.post-content h1, .post-content h2, .post-content h3, .post-content h4, .post-content h5, .post-content h6 { margin: 1.5rem 0 0.5rem; line-height: 1.3; }
.post-content h1 { font-size: 1.5rem; }
.post-content h2 { font-size: 1.25rem; }
.post-content h3 { font-size: 1.125rem; }
.post-content h4 { font-size: 1rem; }
.post-content h5 { font-size: 0.875rem; }
.post-content h6 { font-size: 0.75rem; }
.post-content a { color: var(--tertiary); text-decoration: none; overflow-wrap: break-word; }
.post-content a:hover { text-decoration: underline; }
.post-content img { max-width: 100%; height: auto; display: inline-block; }
.post-content img.emoji { width: 1.25em; height: 1.25em; vertical-align: text-bottom; }
.post-content code { background: var(--primary-very-low); padding: 2px 5px; border-radius: 3px; font-family: 'SF Mono', SFMono-Regular, Consolas, 'Liberation Mono', Menlo, monospace; font-size: 0.875em; white-space: pre-wrap; }
.post-content pre { background: var(--primary-very-low); padding: 12px; border-radius: 4px; overflow-x: auto; max-height: 500px; margin: 1em 0; }
.post-content pre code { display: block; padding: 0; background: none; white-space: pre; line-height: 1.4; }
.hljs-comment, .hljs-doctag, .hljs-meta { color: #6a737d; font-style: italic; }
.hljs-keyword, .hljs-subst { color: #d73a49; }
.hljs-number { color: #005cc5; }
.hljs-string, .hljs-template-tag, .hljs-template-variable { color: #032f62; }
.hljs-title { color: #6f42c1; }
.hljs-name { color: #22863a; }
.hljs-attr { color: #005cc5; }
.hljs-variable { color: #e36209; }
.hljs-deletion { background: #ffeef0; color: #b31d28; }
.hljs-addition { background: #e6ffed; color: #22863a; }
.post-content blockquote { margin: 1em 0; padding: 0.75em 1em; border-left: 4px solid var(--primary-low); background: var(--primary-very-low); color: var(--primary); }
.post-content ul, .post-content ol { margin: 1em 0; padding-left: 2em; }
.post-content li { margin: 0.25em 0; }
.post-content table { width: 100%; border-collapse: collapse; margin: 1em 0; font-size: 0.875rem; }
.post-content thead th { text-align: left; padding: 8px; border-bottom: 2px solid var(--primary-low); font-weight: bold; color: var(--primary); }
.post-content tbody td { padding: 8px; border-bottom: 1px solid var(--primary-low); }
.post-content tbody tr:last-child td { border-bottom: none; }
.post-content hr { border: none; border-top: 1px solid var(--primary-low); margin: 1.5em 0; }
.post-content mark { background-color: var(--highlight); padding: 0 2px; }
.post-content del { background-color: #ffeef0; text-decoration: line-through; }
.post-content ins { background-color: #e6ffed; text-decoration: underline; }
a.mention, a.mention-group { background: var(--primary-very-low); padding: 2px 6px; border-radius: 8px; font-size: 0.9375em; }
kbd { display: inline-flex; align-items: center; border: 1px solid var(--primary-low); background: var(--primary-very-low); border-bottom-width: 2px; border-radius: 3px; padding: 2px 6px; font-size: 0.875em; font-family: inherit; }
details { margin: 1em 0; padding: 0.5em; background: var(--primary-very-low); border-radius: 4px; }
details summary { cursor: pointer; font-weight: bold; padding: 0.5em; margin: -0.5em; }
details[open] summary { margin-bottom: 0.5em; border-bottom: 1px solid var(--primary-low); }
.onebox { margin: 1em 0; padding: 12px; border: 1px solid var(--primary-low); border-radius: 4px; }
.onebox img { max-width: 100%; }
@media (max-width: 600px) {
  body { padding: 12px; }
  .post-content pre { padding: 8px; font-size: 0.8125rem; }
  .post-content table { display: block; overflow-x: auto; }
}
@media print {
  body { max-width: none; padding: 0; }
  .source a::after { content: " (" attr(href) ")"; font-size: 0.75em; color: #666; }
  .post-content a::after { content: " (" attr(href) ")"; font-size: 0.75em; color: #666; }
  .post-content pre { white-space: pre-wrap; max-height: none; }
}
''';
}
