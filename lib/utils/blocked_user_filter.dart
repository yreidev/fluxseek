import '../models/notification.dart';
import '../models/topic.dart';

/// 本地内容屏蔽名单与关键词过滤（纯本地设备持久化，不向服务端发送请求）。
class BlockedUserFilter {
  BlockedUserFilter._();

  static String stripAtPrefix(String username) {
    final trimmed = username.trim();
    return trimmed.startsWith('@') ? trimmed.substring(1).trim() : trimmed;
  }

  static String normalizeUsername(String username) =>
      stripAtPrefix(username).toLowerCase();

  /// 去空、按大小写无关去重，同时保留第一条输入的显示形式。
  static List<String> sanitizeUsernames(Iterable<String> usernames) {
    final seen = <String>{};
    final result = <String>[];
    for (final username in usernames) {
      final cleaned = stripAtPrefix(username);
      final normalized = normalizeUsername(cleaned);
      if (normalized.isEmpty || !seen.add(normalized)) continue;
      result.add(cleaned);
    }
    return result;
  }

  static Set<String> normalizedUsernames(Iterable<String> usernames) {
    return Set.unmodifiable(
      usernames.map(normalizeUsername).where((username) => username.isNotEmpty),
    );
  }

  static bool isBlockedUsername(
    String? username,
    Set<String> blockedUsernames,
  ) {
    if (username == null || blockedUsernames.isEmpty) return false;
    return blockedUsernames.contains(normalizeUsername(username));
  }

  /// 判断话题楼主是否在本地屏蔽名单中。
  static bool isBlockedTopic(Topic topic, Set<String> blockedUsernames) {
    if (blockedUsernames.isEmpty) return false;
    final opUsername = topic.posters.isNotEmpty
        ? topic.posters.first.user?.username
        : topic.lastPosterUsername;
    return isBlockedUsername(opUsername, blockedUsernames);
  }

  /// 按关键词列表过滤话题（大小写不敏感匹配标题/摘要/标签）。
  static bool matchesFilterKeywords(Topic topic, List<String> keywords) {
    if (keywords.isEmpty) return false;
    final titleLower = topic.title.toLowerCase();
    final excerptLower = (topic.excerpt ?? '').toLowerCase();
    for (final raw in keywords) {
      final kw = raw.trim().toLowerCase();
      if (kw.isEmpty) continue;
      if (titleLower.contains(kw) || excerptLower.contains(kw)) return true;
      for (final tag in topic.tags) {
        if (tag.name.toLowerCase().contains(kw)) return true;
      }
    }
    return false;
  }

  static List<Topic> visibleTopics(
    Iterable<Topic> topics,
    Set<String> blockedUsernames, {
    List<String> keywords = const [],
  }) {
    if (blockedUsernames.isEmpty && keywords.isEmpty) {
      return List<Topic>.from(topics);
    }
    return topics
        .where(
          (topic) =>
              !isBlockedTopic(topic, blockedUsernames) &&
              !matchesFilterKeywords(topic, keywords),
        )
        .toList(growable: false);
  }

  static List<Post> visiblePosts(
    Iterable<Post> posts,
    Set<String> blockedUsernames,
  ) {
    if (blockedUsernames.isEmpty) return List<Post>.from(posts);
    return posts
        .where((post) => !isBlockedUsername(post.username, blockedUsernames))
        .toList(growable: false);
  }

  static TopicDetail filterTopicDetail(
    TopicDetail detail,
    Set<String> blockedUsernames,
  ) {
    if (blockedUsernames.isEmpty) return detail;
    final source = detail.postStream.posts;
    final visible = visiblePosts(source, blockedUsernames);
    if (visible.length == source.length) return detail;
    return detail.copyWith(
      postStream: PostStream(
        posts: visible,
        stream: detail.postStream.stream,
        gaps: detail.postStream.gaps,
      ),
    );
  }

  static bool isBlockedNotification(
    NodeSeekNotification notification,
    Set<String> blockedUsernames,
  ) {
    return isBlockedUsername(notification.username, blockedUsernames) ||
        isBlockedUsername(
          notification.data.originalUsername,
          blockedUsernames,
        ) ||
        isBlockedUsername(notification.data.username2, blockedUsernames);
  }
}
