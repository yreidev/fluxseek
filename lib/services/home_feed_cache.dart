import 'dart:convert';

import 'package:flutter/foundation.dart' hide Category;
import 'package:shared_preferences/shared_preferences.dart';

import '../models/category.dart';
import '../models/topic.dart';

/// 首页首屏 SWR 持久化快照缓存（基于已预加载到内存的 `SharedPreferences`）。
///
/// 设计要点：
/// - 冷启读取完全同步（< 2ms），无需额外文件 I/O 或 `path_provider` 通道往返；
/// - 仅缓存最新第 0 页无筛选列表（上限 40 条）与分类列表，总大小约 15~25 KB；
/// - 损坏或过期（超过 7 天）自动忽略并回退网络路径；
/// - 登出时清空，避免切换账号残留上一账号可见内容。
class HomeFeedCache {
  HomeFeedCache._();

  static const String topicsCacheKey = 'home_latest_topics_cache_v1';
  static const String categoriesCacheKey = 'home_categories_cache_v1';
  static const int maxCachedTopics = 40;
  static const Duration maxAge = Duration(days: 7);

  /// 测试用可替换时钟源。
  @visibleForTesting
  static DateTime Function() clock = DateTime.now;

  /// 同步读取首页最新话题快照。
  static TopicListResponse? readTopics(SharedPreferences prefs) {
    final raw = prefs.getString(topicsCacheKey);
    if (raw == null || raw.isEmpty) return null;
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map<String, dynamic>) return null;
      final cachedAtMs = decoded['cached_at'] as int?;
      if (cachedAtMs != null) {
        final age = clock().difference(
          DateTime.fromMillisecondsSinceEpoch(cachedAtMs),
        );
        if (age > maxAge) return null;
      }
      final payload = decoded['payload'];
      if (payload is! Map<String, dynamic>) return null;
      final response = TopicListResponse.fromJson(payload);
      if (response.topics.isEmpty) return null;
      return response;
    } catch (e) {
      debugPrint('[HomeFeedCache] 读取首页缓存失败，已忽略: $e');
      return null;
    }
  }

  /// 异步持久化首页最新话题快照（上限 [maxCachedTopics] 条）。
  static Future<void> writeTopics(
    SharedPreferences prefs,
    TopicListResponse response,
  ) async {
    if (response.topics.isEmpty) return;
    try {
      final slice = response.topics.length > maxCachedTopics
          ? response.topics.sublist(0, maxCachedTopics)
          : response.topics;
      final usersById = <int, Map<String, dynamic>>{};
      final encodedTopics = <Map<String, dynamic>>[];

      for (final topic in slice) {
        final encodedPosters = <Map<String, dynamic>>[];
        for (final poster in topic.posters) {
          final user = poster.user;
          if (user != null && !usersById.containsKey(user.id)) {
            usersById[user.id] = {
              'id': user.id,
              'username': user.username,
              'avatar_template': user.avatarTemplate,
            };
          }
          encodedPosters.add({
            'user_id': poster.userId,
            'description': poster.description,
            'extras': poster.extras,
          });
        }

        encodedTopics.add({
          'id': topic.id,
          'title': topic.title,
          'slug': topic.slug,
          'posts_count': topic.postsCount,
          'reply_count': topic.replyCount,
          'views': topic.views,
          'like_count': topic.likeCount,
          if (topic.excerpt != null) 'excerpt': topic.excerpt,
          if (topic.createdAt != null)
            'created_at': topic.createdAt!.toUtc().toIso8601String(),
          if (topic.lastPostedAt != null)
            'last_posted_at': topic.lastPostedAt!.toUtc().toIso8601String(),
          if (topic.lastPosterUsername != null)
            'last_poster_username': topic.lastPosterUsername,
          'category_id': int.tryParse(topic.categoryId) ?? 0,
          if (topic.categorySlug != null) 'category_slug': topic.categorySlug,
          if (topic.categoryName != null) 'category_name': topic.categoryName,
          'pinned': topic.pinned,
          'visible': topic.visible,
          'closed': topic.closed,
          'archived': topic.archived,
          'tags': [
            for (final tag in topic.tags)
              if (tag.id != null || tag.slug != null)
                {
                  if (tag.id != null) 'id': tag.id,
                  'name': tag.name,
                  if (tag.slug != null) 'slug': tag.slug,
                }
              else
                tag.name,
          ],
          'posters': encodedPosters,
          'unseen': topic.unseen,
          'unread_posts': topic.unread,
          'new_posts': topic.newPosts,
          if (topic.lastReadPostNumber != null)
            'last_read_post_number': topic.lastReadPostNumber,
          'highest_post_number': topic.highestPostNumber,
          'has_accepted_answer': topic.hasAcceptedAnswer,
          'can_have_answer': topic.canHaveAnswer,
        });
      }

      final envelope = <String, dynamic>{
        'cached_at': clock().millisecondsSinceEpoch,
        'payload': {
          'users': usersById.values.toList(growable: false),
          'topic_list': {
            'topics': encodedTopics,
            if (response.moreTopicsUrl != null)
              'more_topics_url': response.moreTopicsUrl,
          },
        },
      };
      await prefs.setString(topicsCacheKey, jsonEncode(envelope));
    } catch (e) {
      debugPrint('[HomeFeedCache] 写入首页缓存失败: $e');
    }
  }

  /// 同步读取分类列表缓存。
  static List<Category>? readCategories(SharedPreferences prefs) {
    final raw = prefs.getString(categoriesCacheKey);
    if (raw == null || raw.isEmpty) return null;
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map<String, dynamic>) return null;
      final cachedAtMs = decoded['cached_at'] as int?;
      if (cachedAtMs != null) {
        final age = clock().difference(
          DateTime.fromMillisecondsSinceEpoch(cachedAtMs),
        );
        if (age > maxAge) return null;
      }
      final items = decoded['categories'];
      if (items is! List) return null;
      final list = <Category>[];
      for (final item in items) {
        if (item is Map) {
          list.add(Category.fromJson(item.cast<String, dynamic>()));
        }
      }
      return list.isEmpty ? null : list;
    } catch (e) {
      debugPrint('[HomeFeedCache] 读取分类缓存失败，已忽略: $e');
      return null;
    }
  }

  /// 异步持久化分类列表缓存。
  static Future<void> writeCategories(
    SharedPreferences prefs,
    List<Category> categories,
  ) async {
    if (categories.isEmpty) return;
    try {
      final encoded = [
        for (final c in categories)
          {
            'id': c.id,
            'name': c.name,
            'color': c.color,
            'text_color': c.textColor,
            'slug': c.slug,
            if (c.description != null) 'description': c.description,
            if (c.parentCategoryId != null)
              'parent_category_id': c.parentCategoryId,
            'read_restricted': c.readRestricted,
            if (c.icon != null) 'icon': c.icon,
            if (c.permission != null) 'permission': c.permission,
            if (c.notificationLevel != null)
              'notification_level': c.notificationLevel,
          },
      ];
      final envelope = {
        'cached_at': clock().millisecondsSinceEpoch,
        'categories': encoded,
      };
      await prefs.setString(categoriesCacheKey, jsonEncode(envelope));
    } catch (e) {
      debugPrint('[HomeFeedCache] 写入分类缓存失败: $e');
    }
  }

  /// 清除全部首页 SWR 缓存（登出或切换账号时调用）。
  static Future<void> clear(SharedPreferences prefs) async {
    await prefs.remove(topicsCacheKey);
    await prefs.remove(categoriesCacheKey);
  }
}
