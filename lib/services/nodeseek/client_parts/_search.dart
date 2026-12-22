part of '../node_seek_client.dart';

/// 搜索相关（纯 NodeSeek 实现）
mixin _SearchMixin on _NodeSeekClientBase {
  /// 搜索帖子/用户
  Future<SearchResult> search({
    required String query,
    int page = 1,
    String? typeFilter,
  }) {
    return NodeSeekService(_dio).search(query: query, page: page);
  }

  /// 获取远端最近搜索记录（NodeSeek 无服务端历史，由本机管理）
  Future<List<String>> getRecentSearches() async {
    return const [];
  }

  /// 清空远端最近搜索记录（NodeSeek 无服务端历史）
  Future<void> clearRecentSearches() async {}

  /// 搜索版块标签（返回 NodeSeek 静态版块列表）
  Future<TagSearchResult> searchTags({
    String query = '',
    int? categoryId,
    List<String>? selectedTags,
    int? limit,
    bool filterForInput = false,
  }) async {
    return TagSearchResult(
      results: NodeSeekService.staticCategoryData
          .map(
            (category) => TagInfo(
              name: category['key']!.toString(),
              text: category['cn_text']!.toString(),
              count: 0,
            ),
          )
          .toList(),
    );
  }

  /// 搜索用户（用于 @提及自动补全）
  Future<MentionSearchResult> searchUsers({
    required String term,
    int? topicId,
    int? categoryId,
    bool includeGroups = true,
    int limit = 6,
  }) async {
    final users = await NodeSeekService(_dio).searchMembers(term);
    return MentionSearchResult(
      users: users
          .take(limit)
          .map(
            (user) => MentionUser(
              username: user.username,
              name: user.name,
              avatarTemplate: user.avatarTemplate,
            ),
          )
          .toList(),
      groups: const [],
    );
  }

  /// 验证 @ 提及的用户是否有效（NodeSeek 无需额外校验接口）
  Future<MentionCheckResult> checkMentions(List<String> names) async {
    return MentionCheckResult(validUsernames: names);
  }
}
