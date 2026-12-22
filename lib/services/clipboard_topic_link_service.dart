import 'dart:collection';

import 'package:app_icons/app_icons.dart';
import 'package:common_ui/common_ui.dart' show InteractionPageRoute;
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../constants.dart';
import '../l10n/s.dart';
import '../pages/topic_detail_page/topic_detail_page.dart';
import '../utils/dialog_utils.dart';
import '../utils/node_seek_url_parser.dart';

/// 剪贴板识别到的 NodeSeek 话题链接结果。
class ClipboardTopicMatch {
  const ClipboardTopicMatch({
    required this.uri,
    required this.normalizedUrl,
    required this.hash,
    required this.topicInfo,
  });

  final Uri uri;
  final String normalizedUrl;
  final int hash;
  final TopicLinkInfo topicInfo;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is ClipboardTopicMatch &&
          other.normalizedUrl == normalizedUrl &&
          other.hash == hash &&
          other.topicInfo.topicId == topicInfo.topicId &&
          other.topicInfo.postNumber == topicInfo.postNumber;

  @override
  int get hashCode => Object.hash(normalizedUrl, hash, topicInfo.topicId);
}

/// 剪贴板话题链接识别服务（适配 NodeSeek `/post-<id>-<page>` 与旧 `/t/`）。
///
/// - 边界正则提取独立 URL，排除查询参数内嵌链接和 `mailto:`。
/// - 剥离尾部中英文标点。
/// - 归一化 URL 后做 32 位 FNV-1a Hash 双重去重（内存上限 64 + SharedPreferences 持久化最近一次）。
class ClipboardTopicLinkService {
  ClipboardTopicLinkService._();

  static const String lastHashPrefsKey = 'clipboard_topic_link_last_hash';
  static const int maxSeenHashes = 64;

  static final LinkedHashSet<int> _seenHashes = LinkedHashSet<int>();
  static bool _isChecking = false;

  /// 匹配独立 http/https URL，避免匹配到 `foo=https://...` 或 `mailto:...` 内部片段。
  static final RegExp _urlRegex = RegExp(
    r'(?<![A-Za-z0-9=?&/._:@-])(https?://[^\s<>"\x27]+)',
    caseSensitive: false,
  );

  /// 剥离链接末尾常见的中英文标点与闭合符号。
  static final RegExp _trailingPunctuationRegex = RegExp(
    r'[.,;:!?)\]}"\x27>」』】）》〕〉、。，；：！？]+$',
  );

  /// 32 位 FNV-1a Hash（跨运行稳定，避免 Dart `String.hashCode` 随机化）。
  static int fnv1aHash(String input) {
    var hash = 0x811c9dc5;
    for (final unit in input.codeUnits) {
      hash ^= unit;
      hash = (hash * 0x01000193) & 0xffffffff;
    }
    return hash;
  }

  /// 默认允许匹配的主机集合（始终包含 NodeSeek 官方主域与当前配置域名）。
  static Set<String> defaultAllowedHosts() {
    final hosts = <String>{'www.nodeseek.com', 'nodeseek.com'};
    final configured = Uri.tryParse(AppConstants.baseUrl)?.host.toLowerCase();
    if (configured != null && configured.isNotEmpty) {
      hosts.add(configured);
    }
    return hosts;
  }

  /// 纯函数：从任意剪贴板文本中提取首个合法的 NodeSeek 话题链接。
  static ClipboardTopicMatch? extractTopicLink(
    String? rawText, {
    Set<String>? allowedHosts,
  }) {
    if (rawText == null) return null;
    final text = rawText.trim();
    if (text.isEmpty || text.length > 2048) return null;

    final hosts = {
      for (final h in (allowedHosts ?? defaultAllowedHosts())) h.toLowerCase(),
    };

    for (final match in _urlRegex.allMatches(text)) {
      final start = match.start;
      // 跳过 mailto:、url= 等常见非独立链接上下文
      if (start > 0) {
        final prefix = text.substring(
          (start - 8).clamp(0, start),
          start,
        ).toLowerCase();
        if (prefix.endsWith('mailto:') || prefix.endsWith('url=')) {
          continue;
        }
      }

      var candidate = match.group(1) ?? '';
      // 剥离尾部标点（循环以应对多层标点如 `)。`）
      candidate = candidate.replaceAll(_trailingPunctuationRegex, '');
      if (candidate.isEmpty) continue;

      final uri = Uri.tryParse(candidate);
      if (uri == null || !uri.hasScheme || uri.host.isEmpty) continue;
      if (uri.scheme != 'http' && uri.scheme != 'https') continue;

      final host = uri.host.toLowerCase();
      if (!hosts.contains(host)) continue;

      final topicInfo = NodeSeekUrlParser.parseTopic(uri.path);
      if (topicInfo == null || topicInfo.topicId <= 0) continue;

      final normalizedUrl = normalizeTopicUrl(uri, topicInfo);
      return ClipboardTopicMatch(
        uri: uri,
        normalizedUrl: normalizedUrl,
        hash: fnv1aHash(normalizedUrl),
        topicInfo: topicInfo,
      );
    }

    return null;
  }

  /// 归一化话题 URL，统一输出 NodeSeek `/post-<id>-<page>` 格式用于去重与展示。
  static String normalizeTopicUrl(Uri uri, TopicLinkInfo info) {
    final host = uri.host.toLowerCase();
    final canonicalHost = host == 'nodeseek.com' ? 'www.nodeseek.com' : host;
    final path = uri.path.replaceAll(RegExp(r'/+$'), '');
    final lowerPath = path.toLowerCase();

    var page = 1;
    if (lowerPath.startsWith('/post-')) {
      final pageMatch = RegExp(
        r'^/post-\d+(?:-(\d+))?',
        caseSensitive: false,
      ).firstMatch(lowerPath);
      final parsedPage = int.tryParse(pageMatch?.group(1) ?? '');
      if (parsedPage != null && parsedPage > 1) {
        page = parsedPage;
      }
    } else if (info.postNumber != null && info.postNumber! > 1) {
      page = ((info.postNumber! - 1) ~/ 10) + 1;
    }

    return 'https://$canonicalHost/post-${info.topicId}-$page';
  }

  /// 检查并消费剪贴板中的新话题链接（已提示过的 hash 返回 null）。
  static Future<ClipboardTopicMatch?> checkClipboard({
    SharedPreferences? prefs,
    Future<String?> Function()? readClipboard,
    Set<String>? allowedHosts,
    bool force = false,
  }) async {
    if (_isChecking && !force) return null;
    _isChecking = true;
    try {
      final text = await (readClipboard ?? _defaultReadClipboard)();
      final match = extractTopicLink(text, allowedHosts: allowedHosts);
      if (match == null) return null;

      if (!force) {
        if (_seenHashes.contains(match.hash)) return null;
        final resolvedPrefs = prefs ?? await SharedPreferences.getInstance();
        final lastHash = resolvedPrefs.getInt(lastHashPrefsKey);
        if (lastHash == match.hash) {
          _rememberHash(match.hash);
          return null;
        }
        _rememberHash(match.hash);
        await resolvedPrefs.setInt(lastHashPrefsKey, match.hash);
      } else {
        _rememberHash(match.hash);
      }
      return match;
    } catch (_) {
      return null;
    } finally {
      _isChecking = false;
    }
  }

  /// 供 `AppLifecycleState.resumed` 调用的一站式入口。
  static Future<void> checkAndPrompt(
    BuildContext context, {
    SharedPreferences? prefs,
    Future<String?> Function()? readClipboard,
    Set<String>? allowedHosts,
    void Function(ClipboardTopicMatch match)? onOpenTopic,
  }) async {
    final match = await checkClipboard(
      prefs: prefs,
      readClipboard: readClipboard,
      allowedHosts: allowedHosts,
    );
    if (match == null || !context.mounted) return;
    await showDetectedTopicLinkDialog(
      context,
      match,
      onOpenTopic: onOpenTopic,
    );
  }

  /// 弹出「检测到剪贴板话题链接」确认对话框。
  static Future<void> showDetectedTopicLinkDialog(
    BuildContext context,
    ClipboardTopicMatch match, {
    void Function(ClipboardTopicMatch match)? onOpenTopic,
  }) {
    return showAppDialog<void>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        icon: const Icon(Symbols.link_rounded),
        title: Text(dialogContext.l10n.feedSocialUx_clipboardTitle),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              dialogContext.l10n.feedSocialUx_clipboardMessage(
                match.topicInfo.topicId,
              ),
            ),
            const SizedBox(height: 8),
            Text(
              match.normalizedUrl,
              style: Theme.of(dialogContext).textTheme.bodySmall?.copyWith(
                color: Theme.of(dialogContext).colorScheme.onSurfaceVariant,
              ),
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(),
            child: Text(dialogContext.l10n.feedSocialUx_clipboardIgnore),
          ),
          FilledButton(
            onPressed: () {
              Navigator.of(dialogContext).pop();
              if (onOpenTopic != null) {
                onOpenTopic(match);
                return;
              }
              Navigator.of(context, rootNavigator: true).push(
                InteractionPageRoute(
                  builder: (_) => TopicDetailPage(
                    topicId: match.topicInfo.topicId,
                    scrollToPostNumber: match.topicInfo.postNumber,
                  ),
                ),
              );
            },
            child: Text(dialogContext.l10n.feedSocialUx_clipboardOpen),
          ),
        ],
      ),
    );
  }

  /// 仅用于测试重置进程内去重缓存。
  @visibleForTesting
  static void resetMemoryCache() {
    _seenHashes.clear();
    _isChecking = false;
  }

  static void _rememberHash(int hash) {
    _seenHashes.remove(hash);
    _seenHashes.add(hash);
    while (_seenHashes.length > maxSeenHashes) {
      _seenHashes.remove(_seenHashes.first);
    }
  }

  static Future<String?> _defaultReadClipboard() async {
    final data = await Clipboard.getData(Clipboard.kTextPlain);
    return data?.text;
  }
}
