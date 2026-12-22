import 'dart:convert';

import 'package:html/parser.dart' as html_parser;
import 'package:markdown/markdown.dart' as md;

import '../../models/category.dart';
import '../../models/search_result.dart';
import '../../models/topic.dart';
import '../emoji_handler.dart';

/// 预编译正则常量（避免每次解析重复编译，同时保持纯函数 Isolate 安全）。
final class _SsrRegex {
  static final RegExp tempScript = RegExp(
    r'''<script\b[^>]*id=["']temp-script["'][^>]*>([\s\S]*?)</script>''',
    caseSensitive: false,
  );
  static final RegExp atobCall = RegExp(
    r'''atob\(\s*["']([^"']+)["']\s*\)''',
    dotAll: true,
  );
  static final RegExp longEncodedString = RegExp(
    r'''["']([A-Za-z0-9+/=_-]{40,})["']''',
    dotAll: true,
  );
  static final RegExp categoryHref = RegExp(r'^/categories/([^/?#]+)');
  static final RegExp postIdPath = RegExp(r'/post-(\d+)');
  static final RegExp spaceIdPath = RegExp(r'/space/(\d+)');
  static final RegExp digits = RegExp(r'\d+');
  static final RegExp whitespace = RegExp(r'\s+');
  static final RegExp markdownImageLeading = RegExp(
    r'(?<!\n\n)(!\[[^\]]*\]\([^)]+\))',
  );
  static final RegExp markdownImageTrailing = RegExp(
    r'(!\[[^\]]*\]\([^)]+\))(?!\n\n)',
  );
  static final RegExp tripleNewline = RegExp(r'\n{3,}');
}

class NodeSeekSsrData {
  const NodeSeekSsrData({
    required this.config,
    required this.categories,
    required this.categoryIdByKey,
    required this.topicListData,
    required this.topicListResponse,
  });

  final Map<String, dynamic> config;
  final List<Category> categories;
  final Map<String, int> categoryIdByKey;
  final Map<String, dynamic> topicListData;
  final TopicListResponse topicListResponse;
}

class NodeSeekCommentMeta {
  const NodeSeekCommentMeta({
    this.hot = false,
    this.pined = false,
    this.posterRoles = const [],
    this.posterInfo,
    this.isMe = false,
    this.isOp = false,
  });

  final bool hot;
  final bool pined;
  final List<dynamic> posterRoles;
  final Object? posterInfo;
  final bool isMe;
  final bool isOp;
}

class NodeSeekTopicDetailSsrData {
  const NodeSeekTopicDetailSsrData({
    required this.detail,
    required this.page,
    required this.pageCount,
    this.commentPerPage = 10,
    this.collectionCount = 0,
    this.award = false,
    this.rank = 0,
    this.commentMetaById = const {},
  });

  final TopicDetail detail;
  final int page;
  final int pageCount;
  final int commentPerPage;
  final int collectionCount;
  final bool award;
  final int rank;
  final Map<int, NodeSeekCommentMeta> commentMetaById;
}

class NodeSeekMemberSearchData {
  const NodeSeekMemberSearchData({required this.users});

  final List<SearchUser> users;
}

NodeSeekSsrData? parseNodeSeekSsrHtml(String html) {
  final config = decodeNodeSeekSsrConfig(html);
  if (config == null) return null;

  final categories = <Category>[];
  final categoryIdByKey = <String, int>{};
  final rawCategories = _asList(config['allCategory']);
  for (var i = 0; i < rawCategories.length; i++) {
    final raw = _asMap(rawCategories[i]);
    if (raw == null) continue;
    final key = raw['key']?.toString() ?? '';
    if (key.isEmpty) continue;
    final id = i + 2; // ID 从 2 起编排，保留 1 作为系统未分类占位 ID。
    categoryIdByKey[key] = id;
    categories.add(
      Category(
        id: id,
        name: raw['cn_text']?.toString() ?? key,
        color: _categoryColor(key),
        textColor: 'FFFFFF',
        slug: key,
        icon: raw['icon']?.toString(),
        readRestricted: raw['adminOnly'] == true,
        permission: raw['adminOnly'] == true ? 3 : 0,
      ),
    );
  }

  final topicListData =
      _buildRenderedTopicListData(html, categoryIdByKey) ??
      _buildTopicListData(_asList(config['rotateTopics']), categoryIdByKey);
  return NodeSeekSsrData(
    config: config,
    categories: categories,
    categoryIdByKey: categoryIdByKey,
    topicListData: topicListData,
    topicListResponse: TopicListResponse.fromJson(topicListData),
  );
}

TopicDetail? parseNodeSeekTopicDetailHtml(String html) {
  return parseNodeSeekTopicDetailSsrHtml(html)?.detail;
}

SearchResult parseNodeSeekSearchHtml(String html, {required String term}) {
  final config = decodeNodeSeekSsrConfig(html) ?? const <String, dynamic>{};
  final categoryIdByKey = <String, int>{};
  final rawCategories = _asList(config['allCategory']);
  for (var i = 0; i < rawCategories.length; i++) {
    final raw = _asMap(rawCategories[i]);
    final key = raw?['key']?.toString() ?? '';
    if (key.isNotEmpty) categoryIdByKey[key] = i + 2;
  }

  final topicListData = _buildRenderedTopicListData(html, categoryIdByKey);
  final topicList = _asMap(topicListData?['topic_list']);
  final rawTopics = _asList(topicList?['topics']);
  final rawUsers = _asList(topicListData?['users']);
  final usersById = <int, Map<String, dynamic>>{};
  for (final raw in rawUsers) {
    final user = _asMap(raw);
    final id = _asInt(user?['id']);
    if (user != null && id != null) usersById[id] = user;
  }

  final posts = <Map<String, dynamic>>[];
  final topics = <Map<String, dynamic>>[];
  for (final raw in rawTopics) {
    final topic = _asMap(raw);
    if (topic == null) continue;
    final topicId = _asInt(topic['id']);
    if (topicId == null) continue;
    topics.add(topic);

    Map<String, dynamic>? firstPoster;
    for (final rawPoster in _asList(topic['posters'])) {
      firstPoster = _asMap(rawPoster);
      if (firstPoster != null) break;
    }
    final userId = _asInt(firstPoster?['user_id']);
    final user = userId == null ? null : usersById[userId];
    posts.add({
      'id': topicId,
      'topic_id': topicId,
      'username': user?['username']?.toString() ?? '',
      'avatar_template': user?['avatar_template']?.toString() ?? '',
      'created_at': topic['created_at']?.toString(),
      'like_count': topic['like_count'] ?? 0,
      'blurb': topic['title']?.toString() ?? '',
      'post_number': 1,
      'topic_title_headline': topic['title']?.toString() ?? '',
    });
  }

  return SearchResult.fromJson({
    'posts': posts,
    'topics': topics,
    'users': <Map<String, dynamic>>[],
    'grouped_search_result': {
      'term': term,
      'more_full_page_results': topicList?['more_topics_url'] != null,
      'more_posts': false,
      'more_users': false,
      'more_categories': false,
    },
  });
}

NodeSeekMemberSearchData parseNodeSeekMemberSearchHtml(String html) {
  final document = html_parser.parse(html);
  final byId = <int, SearchUser>{};
  for (final link in document.querySelectorAll('a[href^="/space/"]')) {
    final href = link.attributes['href'] ?? '';
    final id = _spaceIdFromPath(href);
    if (id == null) continue;
    final img = link.querySelector('img') ?? link.parent?.querySelector('img');
    final alt = _cleanText(img?.attributes['alt']);
    final text = _cleanText(link.text);
    final username = alt ?? text ?? 'user$id';
    byId[id] = SearchUser(
      id: id,
      username: username,
      name: text == username ? null : text,
      avatarTemplate: img?.attributes['src'] ?? '/avatar/$id.png',
    );
  }
  return NodeSeekMemberSearchData(users: byId.values.toList());
}

NodeSeekTopicDetailSsrData? parseNodeSeekTopicDetailSsrHtml(String html) {
  final config = decodeNodeSeekSsrConfig(html);
  if (config == null) return null;

  final postData = _asMap(config['postData']);
  if (postData == null) return null;

  final postId = _asInt(postData['postId']);
  if (postId == null) return null;
  final page = _asInt(postData['postPage']) ?? 1;
  final pageCount = _asInt(postData['postPageCount']) ?? page;
  // 原站字段拼写为 3 个 m：commmentPerPage
  final rawCommentPerPage = _asInt(config['commmentPerPage']);
  final commentPerPage =
      (rawCommentPerPage != null && rawCommentPerPage > 0)
      ? rawCommentPerPage
      : 10;

  final categoryIdByKey = <String, int>{};
  final rawCategories = _asList(config['allCategory']);
  for (var i = 0; i < rawCategories.length; i++) {
    final raw = _asMap(rawCategories[i]);
    final key = raw?['key']?.toString() ?? '';
    if (key.isNotEmpty) categoryIdByKey[key] = i + 2;
  }

  final rawComments = _asList(postData['comments']);
  final posts = <Post>[];
  final commentMetaById = <int, NodeSeekCommentMeta>{};

  // NodeSeek 数据结构：comments[0] (floorIndex=0) 是主帖，后续是回复
  // postNumber 映射：floorIndex + 1（主帖=1，第一个回复=2）
  for (var i = 0; i < rawComments.length; i++) {
    final raw = _asMap(rawComments[i]);
    if (raw == null) continue;
    final floor = _asInt(raw['floorIndex']) ?? i;
    final commentId = _asInt(raw['commentId']) ?? postId * 1000 + floor;
    final poster = _asMap(raw['poster']);
    final posterName = poster?['name']?.toString();
    final posterId = _asInt(poster?['uid']);
    final createdAt = _parseTime(raw['time']) ?? DateTime.now();
    commentMetaById[commentId] = NodeSeekCommentMeta(
      hot: raw['hot'] == true || raw['hot'] == 1,
      pined: raw['pined'] == true || raw['pined'] == 1,
      posterRoles: _asList(poster?['roles']),
      posterInfo: poster?['info'],
      isMe: poster?['isMe'] == true || poster?['isMe'] == 1,
      isOp: poster?['isOp'] == true || poster?['isOp'] == 1,
    );
    posts.add(
      Post(
        id: commentId,
        name: posterName,
        username: (posterName == null || posterName.isEmpty)
            ? 'user${posterId ?? floor}'
            : posterName,
        avatarTemplate: posterId == null ? '' : '/avatar/$posterId.png',
        cooked: _markdownToBasicHtml(raw['markdown']?.toString() ?? ''),
        postNumber: floor + 1,
        postType: 1,
        updatedAt: createdAt,
        createdAt: createdAt,
        likeCount: _asInt(raw['likeCount']) ?? 0,
        replyCount: floor == 0 ? rawComments.length - 1 : 0,
        hidden: raw['blocked'] == true,
        cookedHidden: raw['blocked'] == true,
        userId: posterId,
        liked: raw['liked'] == true,
        disliked: raw['disliked'] == true,
        upvoted: raw['upvoted'] == true,
        dislikeCount: _asInt(raw['dislikeCount']) ?? 0,
        upvoteCount: _asInt(raw['upvoteCount']) ?? 0,
        signatureCooked: _markdownToBasicHtml(
          raw['signature']?.toString() ?? '',
        ),
      ),
    );
  }

  // Fallback：如果没有评论数据，创建空壳主帖
  if (posts.isEmpty) {
    final op = _asMap(postData['op']);
    final opName = op?['name']?.toString();
    final opId = _asInt(op?['uid']);
    posts.add(
      Post(
        id: postId,
        name: opName,
        username: (opName == null || opName.isEmpty)
            ? 'user${opId ?? postId}'
            : opName,
        avatarTemplate: opId == null ? '' : '/avatar/$opId.png',
        cooked: '',
        postNumber: 1,
        postType: 1,
        updatedAt: DateTime.now(),
        createdAt: DateTime.now(),
        likeCount: 0,
        replyCount: 0,
        userId: opId,
      ),
    );
  }

  final op = _asMap(postData['op']);
  final opId = _asInt(op?['uid']) ?? 0;
  final opName = op?['name']?.toString();
  final categoryKey = postData['category']?.toString() ?? '';
  return NodeSeekTopicDetailSsrData(
    page: page < 1 ? 1 : page,
    pageCount: pageCount < 1 ? 1 : pageCount,
    commentPerPage: commentPerPage,
    collectionCount: _asInt(postData['collectionCount']) ?? 0,
    award: postData['award'] == true || postData['award'] == 1,
    rank: _asInt(postData['rank']) ?? 0,
    commentMetaById: commentMetaById,
    detail: TopicDetail(
      id: postId,
      title: postData['title']?.toString() ?? '',
      slug: 'post-$postId',
      postsCount: posts.length,
      postStream: PostStream(
        posts: posts,
        stream: posts.map((post) => post.id).toList(),
      ),
      categoryId: categoryIdByKey[categoryKey] ?? 0,
      closed: postData['locked'] == true || postData['locked'] == 1,
      archived: false,
      tags: const <Tag>[],
      views: _asInt(postData['views']) ?? 0,
      likeCount: 0,
      createdAt: posts.first.createdAt,
      visible: true,
      createdBy: opId == 0
          ? null
          : TopicUser(
              id: opId,
              username: opName ?? 'user$opId',
              avatarTemplate: '/avatar/$opId.png',
            ),
      bookmarked: postData['collected'] == true || postData['collected'] == 1,
    ),
  );
}

Map<String, dynamic>? decodeNodeSeekSsrConfig(String html) {
  final script = _extractTempScript(html);
  if (script == null) return null;
  final trimmed = script.trim();
  if (trimmed.isEmpty) return null;

  // 快路径：直接内联 JSON 对象（常见于测试及未编码 SSR 页面）
  if (trimmed.startsWith('{')) {
    final direct = _tryJsonDecodeMap(trimmed);
    if (direct != null) return direct;
  }

  // 惰性优先匹配 atob("...")，命中后无需再扫描全文长字符串
  for (final match in _SsrRegex.atobCall.allMatches(script)) {
    final decoded = _tryDecodeConfigCandidate(
      match.group(1)!,
      preferBase64: true,
    );
    if (decoded != null) return decoded;
  }

  for (final match in _SsrRegex.longEncodedString.allMatches(script)) {
    final decoded = _tryDecodeConfigCandidate(
      match.group(1)!,
      preferBase64: true,
    );
    if (decoded != null) return decoded;
  }

  final fallback = _tryDecodeConfigCandidate(trimmed);
  if (fallback != null) return fallback;

  return _tryExtractObjectAssignment(script);
}

String? _extractTempScript(String html) {
  final match = _SsrRegex.tempScript.firstMatch(html);
  return match?.group(1);
}

Map<String, dynamic>? _tryJsonDecodeMap(String text) {
  if (text.isEmpty) return null;
  try {
    final decoded = jsonDecode(text);
    if (decoded is Map<String, dynamic>) return decoded;
    if (decoded is Map) return decoded.cast<String, dynamic>();
  } catch (_) {}
  return null;
}

Map<String, dynamic>? _tryDecodeJsonOrUriEncoded(String text) {
  if (text.isEmpty) return null;
  if (text.startsWith('{')) {
    final direct = _tryJsonDecodeMap(text);
    if (direct != null) return direct;
  }
  if (text.contains('%')) {
    final uriDecoded = _tryUriDecode(text);
    if (uriDecoded != null && uriDecoded.isNotEmpty) {
      final decoded = _tryJsonDecodeMap(uriDecoded);
      if (decoded != null) return decoded;
    }
  }
  if (!text.startsWith('{')) {
    return _tryJsonDecodeMap(text);
  }
  return null;
}

Map<String, dynamic>? _tryDecodeConfigCandidate(
  String raw, {
  bool preferBase64 = false,
}) {
  final trimmed = raw.trim();
  if (trimmed.isEmpty) return null;

  if (!preferBase64) {
    final direct = _tryDecodeJsonOrUriEncoded(trimmed);
    if (direct != null) return direct;
  }

  try {
    final b64Decoded = utf8.decode(base64.decode(base64.normalize(trimmed)));
    final fromBase64 = _tryDecodeJsonOrUriEncoded(b64Decoded);
    if (fromBase64 != null) return fromBase64;
  } catch (_) {}

  if (preferBase64) {
    return _tryDecodeJsonOrUriEncoded(trimmed);
  }
  return null;
}

String? _tryUriDecode(String value) {
  try {
    return Uri.decodeComponent(value);
  } catch (_) {
    return null;
  }
}

Map<String, dynamic>? _tryExtractObjectAssignment(String script) {
  final marker = 'window.__config__';
  final start = script.indexOf(marker);
  if (start < 0) return null;
  final braceStart = script.indexOf('{', start);
  if (braceStart < 0) return null;

  var depth = 0;
  var inString = false;
  var quote = '';
  var escaped = false;
  for (var i = braceStart; i < script.length; i++) {
    final ch = script[i];
    if (inString) {
      if (escaped) {
        escaped = false;
      } else if (ch == r'\') {
        escaped = true;
      } else if (ch == quote) {
        inString = false;
      }
      continue;
    }
    if (ch == '"' || ch == "'") {
      inString = true;
      quote = ch;
      continue;
    }
    if (ch == '{') depth++;
    if (ch == '}') depth--;
    if (depth == 0) {
      final objectLiteral = script.substring(braceStart, i + 1);
      try {
        final decoded = jsonDecode(objectLiteral);
        if (decoded is Map<String, dynamic>) return decoded;
        if (decoded is Map) return decoded.cast<String, dynamic>();
      } catch (_) {
        return null;
      }
    }
  }
  return null;
}

Map<String, dynamic> _buildTopicListData(
  List<dynamic> rawTopics,
  Map<String, int> categoryIdByKey,
) {
  final users = <int, Map<String, dynamic>>{};
  final topics = <Map<String, dynamic>>[];

  for (final item in rawTopics) {
    final raw = _asMap(item);
    if (raw == null) continue;
    final postId = _asInt(raw['postId']);
    if (postId == null) continue;

    final op = _asMap(raw['op']);
    final lastCommenter = _asMap(raw['lastCommenter']);
    final opId = _asInt(op?['uid']) ?? 0;
    final lastId = _asInt(lastCommenter?['uid']);
    if (opId != 0) {
      users[opId] = _buildUser(
        opId,
        op?['name']?.toString(),
        avatarTemplate: _nodeSeekAvatarTemplate(opId),
      );
    }
    if (lastId != null && lastId != 0) {
      users[lastId] = _buildUser(
        lastId,
        lastCommenter?['name']?.toString(),
        avatarTemplate: _nodeSeekAvatarTemplate(lastId),
      );
    }

    final comments = _asInt(raw['comments']) ?? 0;
    final categoryKey = raw['category']?.toString() ?? '';
    final lastPostedAt =
        raw['lastCommentDate']?.toString() ??
        raw['lastCommentDateFormated']?.toString();
    topics.add({
      'id': postId,
      'title': raw['titleText']?.toString() ?? '',
      'slug': 'post-$postId',
      'posts_count': comments + 1,
      'reply_count': comments,
      'views': _asInt(raw['views']) ?? 0,
      'like_count': 0,
      'created_at': lastPostedAt,
      'last_posted_at': lastPostedAt,
      'last_poster_username': lastCommenter?['name']?.toString(),
      'category_id': categoryIdByKey[categoryKey] ?? 0,
      'pinned': raw['pined'] == true || raw['isAnnouncement'] == true,
      'visible': raw['blocked'] != true,
      'closed': raw['locked'] == true,
      'archived': false,
      'tags': <String>[],
      'posters': [
        if (opId != 0)
          {'user_id': opId, 'description': 'Original Poster', 'extras': ''},
        if (lastId != null && lastId != 0 && lastId != opId)
          {
            'user_id': lastId,
            'description': 'Most Recent Poster',
            'extras': 'latest',
          },
      ],
      '_nodeseek_title_link': raw['titleLink']?.toString(),
      '_nodeseek_category_key': categoryKey,
      '_nodeseek_category_word': raw['categoryWord']?.toString(),
    });
  }

  return {
    'users': users.values.toList(),
    'topic_list': {
      'topics': topics,
      'more_topics_url': null,
    },
  };
}

Map<String, dynamic>? _buildRenderedTopicListData(
  String html,
  Map<String, int> categoryIdByKey,
) {
  final document = html_parser.parse(html);
  final items = document.querySelectorAll('ul.post-list > li.post-list-item');
  if (items.isEmpty) return null;

  final users = <int, Map<String, dynamic>>{};
  final topics = <Map<String, dynamic>>[];

  for (final item in items) {
    final titleLink = item.querySelector('.post-title a[href^="/post-"]');
    final href = titleLink?.attributes['href'] ?? '';
    final postId = _postIdFromNodeSeekPath(href);
    if (postId == null) continue;

    final authorLink = item.querySelector('.info-author a[href^="/space/"]');
    final authorName = _cleanText(authorLink?.text) ?? 'user$postId';
    final avatar = item.querySelector('img.avatar-normal');
    final avatarUid = _asInt(avatar?.attributes['data-uid']);
    final authorSpaceId = _spaceIdFromPath(authorLink?.attributes['href']);
    final authorId = avatarUid ?? authorSpaceId ?? postId;
    users[authorId] = _buildUser(
      authorId,
      authorName,
      avatarTemplate:
          _nonEmpty(avatar?.attributes['src']) ??
          (avatarUid != null || authorSpaceId != null
              ? _nodeSeekAvatarTemplate(authorId)
              : null),
    );

    final lastCommenterLink = item.querySelector(
      '.info-last-commenter a[href^="/space/"]',
    );
    final lastCommenterId = _spaceIdFromPath(
      lastCommenterLink?.attributes['href'],
    );
    final lastCommenterName = _cleanText(lastCommenterLink?.text);
    if (lastCommenterId != null) {
      users[lastCommenterId] = _buildUser(
        lastCommenterId,
        lastCommenterName,
        avatarTemplate: _nodeSeekAvatarTemplate(lastCommenterId),
      );
    }

    final categoryLink =
        item.querySelector('a.post-category[href^="/categories/"]') ??
        item.querySelector('a[href^="/categories/"]');
    final categoryHref = categoryLink?.attributes['href'] ?? '';
    final categoryKey =
        _SsrRegex.categoryHref.firstMatch(categoryHref)?.group(1) ?? '';
    final categoryWord = _cleanText(categoryLink?.text);

    final lastTime = item.querySelector('.info-last-comment-time time');
    final lastPostedAt =
        lastTime?.attributes['datetime'] ?? lastTime?.attributes['title'];
    final replyCount = _firstInt(
      item.querySelector('.info-comments-count')?.text,
      fallback: _firstInt(
        item.querySelector('.info-comments-count')?.attributes['title'],
      ),
    );
    final views = _firstInt(item.querySelector('.info-views')?.text);

    topics.add({
      'id': postId,
      'title': _cleanText(titleLink?.text) ?? '',
      'slug': 'post-$postId',
      'posts_count': replyCount + 1,
      'reply_count': replyCount,
      'views': views,
      'like_count': 0,
      'created_at': lastPostedAt,
      'last_posted_at': lastPostedAt,
      'last_poster_username': lastCommenterName,
      'category_id': categoryIdByKey[categoryKey] ?? 0,
      'pinned': false,
      'visible': true,
      'closed': false,
      'archived': false,
      'tags': <String>[],
      'posters': [
        {'user_id': authorId, 'description': 'Original Poster', 'extras': ''},
        if (lastCommenterId != null && lastCommenterId != authorId)
          {
            'user_id': lastCommenterId,
            'description': 'Most Recent Poster',
            'extras': 'latest',
          },
      ],
      '_nodeseek_title_link': href,
      '_nodeseek_category_key': categoryKey,
      '_nodeseek_category_word': categoryWord,
    });
  }

  if (topics.isEmpty) return null;
  final nextUrl = document
      .querySelector('.nsk-pager a.pager-next[href*="/page-"]')
      ?.attributes['href'];

  return {
    'users': users.values.toList(),
    'topic_list': {'topics': topics, 'more_topics_url': nextUrl},
  };
}

String _nodeSeekAvatarTemplate(int uid) => '/avatar/$uid.png';

Map<String, dynamic> _buildUser(
  int id,
  String? name, {
  String? avatarTemplate,
}) {
  final username = (name == null || name.isEmpty) ? 'user$id' : name;
  return {
    'id': id,
    'username': username,
    'avatar_template': avatarTemplate ?? '',
  };
}

String? _nonEmpty(String? value) {
  final text = value?.trim();
  return text == null || text.isEmpty ? null : text;
}

int? _postIdFromNodeSeekPath(String path) {
  final match = _SsrRegex.postIdPath.firstMatch(path);
  return match == null ? null : int.tryParse(match[1]!);
}

int? _spaceIdFromPath(String? path) {
  if (path == null) return null;
  final match = _SsrRegex.spaceIdPath.firstMatch(path);
  return match == null ? null : int.tryParse(match[1]!);
}

int _firstInt(String? value, {int fallback = 0}) {
  if (value == null) return fallback;
  final match = _SsrRegex.digits.firstMatch(value.replaceAll(',', ''));
  return match == null ? fallback : int.tryParse(match[0]!) ?? fallback;
}

String? _cleanText(String? value) {
  final text = value?.replaceAll(_SsrRegex.whitespace, ' ').trim();
  return text == null || text.isEmpty ? null : text;
}

List<dynamic> _asList(Object? value) => value is List ? value : const [];

Map<String, dynamic>? _asMap(Object? value) {
  if (value is Map<String, dynamic>) return value;
  if (value is Map) return value.cast<String, dynamic>();
  return null;
}

int? _asInt(Object? value) {
  if (value is int) return value;
  if (value is num) return value.toInt();
  return int.tryParse(value?.toString() ?? '');
}

/// 解析时间字段：支持 ISO 8601 字符串、Unix 毫秒时间戳、NodeSeek 时间对象
DateTime? _parseTime(Object? value) {
  if (value == null) return null;
  // NodeSeek 时间对象：{createdDate: "2025-04-13T05:12:53.000Z", ...}
  if (value is Map) {
    final createdDate = value['createdDate']?.toString();
    if (createdDate != null && createdDate.isNotEmpty) {
      final parsed = DateTime.tryParse(createdDate);
      if (parsed != null) return parsed.toLocal();
    }
    final formatted = value['createdDateFormated']?.toString();
    if (formatted != null && formatted.isNotEmpty) {
      final parsed = DateTime.tryParse(formatted);
      if (parsed != null) return parsed.toLocal();
    }
    return null;
  }
  if (value is int) {
    // Unix 毫秒时间戳
    return DateTime.fromMillisecondsSinceEpoch(value, isUtc: true).toLocal();
  }
  if (value is num) {
    return DateTime.fromMillisecondsSinceEpoch(
      value.toInt(),
      isUtc: true,
    ).toLocal();
  }
  final str = value.toString();
  if (str.isEmpty) return null;
  // 尝试解析为 ISO 8601
  final parsed = DateTime.tryParse(str);
  if (parsed != null) return parsed.toLocal();
  // 尝试解析为纯数字时间戳
  final ms = int.tryParse(str);
  if (ms != null) {
    return DateTime.fromMillisecondsSinceEpoch(ms, isUtc: true).toLocal();
  }
  return null;
}

String _categoryColor(String key) {
  const colors = {
    'daily': '4F46E5',
    'tech': '0EA5E9',
    'info': '16A34A',
    'review': '9333EA',
    'trade': 'EA580C',
    'carpool': '0891B2',
    'promotion': 'DC2626',
    'life': '65A30D',
    'dev': '2563EB',
    'photo-share': 'DB2777',
    'expose': 'B91C1C',
    'inside': '475569',
    'meaningless': '64748B',
    'sandbox': '6B7280',
  };
  return colors[key] ?? '64748B';
}

String _markdownToBasicHtml(String markdown) {
  if (markdown.isEmpty) return '';
  // 先把 NodeSeek 贴图 / emoji 短码替换成 <img>，再交给 markdown 解析
  final withEmoji = markdown.contains(':')
      ? EmojiHandler().replaceEmojis(markdown)
      : markdown;
  var normalized = withEmoji;
  if (normalized.contains('![')) {
    normalized = normalized
        .replaceAllMapped(
          _SsrRegex.markdownImageLeading,
          (match) => '\n\n${match.group(1)!}',
        )
        .replaceAllMapped(
          _SsrRegex.markdownImageTrailing,
          (match) => '${match.group(1)!}\n\n',
        );
  }
  if (normalized.contains('\n\n\n')) {
    normalized = normalized.replaceAll(_SsrRegex.tripleNewline, '\n\n');
  }
  return _markdownToHtmlWithNodeSeekBlocks(normalized.trim());
}

String _markdownToHtmlWithNodeSeekBlocks(String markdown) {
  final lines = markdown.replaceAll('\r\n', '\n').split('\n');
  final html = StringBuffer();
  final plain = <String>[];

  void flushPlain() {
    final segment = plain.join('\n').trim();
    plain.clear();
    if (segment.isEmpty) return;
    html.write(
      md.markdownToHtml(
        _convertSoftBreaks(segment),
        extensionSet: md.ExtensionSet.gitHubFlavored,
      ),
    );
  }

  var i = 0;
  var inFence = false;
  while (i < lines.length) {
    final line = lines[i];
    if (_isFenceLine(line)) {
      inFence = !inFence;
      plain.add(line);
      i++;
      continue;
    }

    if (!inFence && _isNodeSeekTabsStart(line)) {
      final block = <String>[];
      var inTabsFence = false;
      i++;
      while (i < lines.length) {
        final line = lines[i];
        if (_isFenceLine(line)) inTabsFence = !inTabsFence;
        if (!inTabsFence && line.trim() == '::::') break;
        block.add(line);
        i++;
      }

      final tabsHtml = _nodeSeekTabsToHtml(block);
      if (tabsHtml != null) {
        flushPlain();
        html.write(tabsHtml);
        if (i < lines.length && lines[i].trim() == '::::') i++;
        continue;
      }

      plain
        ..add(':::: tabs')
        ..addAll(block);
      if (i < lines.length && lines[i].trim() == '::::') {
        plain.add(lines[i]);
        i++;
      }
      continue;
    }

    plain.add(line);
    i++;
  }

  flushPlain();
  return html.toString();
}

bool _isNodeSeekTabsStart(String line) {
  final trimmed = line.trim();
  return trimmed == ':::: tabs' || trimmed.startsWith(':::: tabs ');
}

bool _isNodeSeekTabItemStart(String line) {
  return line.trimLeft().startsWith('::: tab-item');
}

bool _isFenceLine(String line) {
  final trimmed = line.trimLeft();
  return trimmed.startsWith('```') || trimmed.startsWith('~~~');
}

String? _nodeSeekTabsToHtml(List<String> blockLines) {
  final tabs = <({String title, String body})>[];
  var i = 0;

  while (i < blockLines.length) {
    final line = blockLines[i];
    if (!_isNodeSeekTabItemStart(line)) {
      i++;
      continue;
    }

    final title = line.trimLeft().substring('::: tab-item'.length).trim();
    final body = <String>[];
    var inFence = false;
    i++;
    while (i < blockLines.length) {
      final bodyLine = blockLines[i];
      if (_isFenceLine(bodyLine)) inFence = !inFence;
      if (!inFence && bodyLine.trim() == ':::') break;
      body.add(bodyLine);
      i++;
    }
    if (i < blockLines.length && blockLines[i].trim() == ':::') i++;

    if (title.isNotEmpty) {
      tabs.add((title: title, body: body.join('\n').trim()));
    }
  }

  if (tabs.isEmpty) return null;

  final html = StringBuffer('<div class="nsk-magic-tabs enabled">');
  for (var i = 0; i < tabs.length; i++) {
    final tab = tabs[i];
    final activeClass = i == 0 ? ' is-active' : '';
    html
      ..write('<div class="nsk-magic-tab-title$activeClass">')
      ..write(const HtmlEscape().convert(tab.title))
      ..write('</div><div class="nsk-magic-tab-body">')
      ..write(_markdownToHtmlWithNodeSeekBlocks(tab.body))
      ..write('</div>');
  }
  html.write('</div>');
  return html.toString();
}

String _convertSoftBreaks(String text) {
  final lines = text.split('\n');
  final result = StringBuffer();
  var inCodeBlock = false;

  for (var i = 0; i < lines.length; i++) {
    final line = lines[i];
    if (line.trimLeft().startsWith('```')) {
      inCodeBlock = !inCodeBlock;
    }

    if (!inCodeBlock &&
        i < lines.length - 1 &&
        line.isNotEmpty &&
        lines[i + 1].isNotEmpty &&
        !line.endsWith('  ')) {
      result.write('$line  ');
    } else {
      result.write(line);
    }
    if (i < lines.length - 1) {
      result.write('\n');
    }
  }

  return result.toString();
}
