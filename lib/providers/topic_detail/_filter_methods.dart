part of '../topic_detail_provider.dart';

// ignore_for_file: invalid_use_of_protected_member, invalid_use_of_visible_for_testing_member

/// 过滤模式相关方法
extension FilterMethods on TopicDetailNotifier {
  /// 切换到热门回复模式
  Future<void> showTopReplies() async {
    if (_filter == 'summary') return;
    _filter = 'summary';
    _usernameFilter = null;
    _filterTopLevelReplies = false;
    await _reloadWithFilter();
  }

  /// 切换到只看题主模式
  Future<void> showAuthorOnly(String username) async {
    if (_usernameFilter == username) return;
    _usernameFilter = username;
    _filter = null;
    _filterTopLevelReplies = false;
    await _reloadWithFilter();
  }

  /// 切换到只看顶层回复模式
  Future<void> showTopLevelReplies() async {
    if (_filterTopLevelReplies) return;

    // 保存主贴（filter_top_level_replies 不返回主贴）
    Post? savedFirstPost;
    if (state.hasValue) {
      final posts = state.requireValue.postStream.posts;
      final idx = posts.indexWhere((p) => p.postNumber == 1);
      if (idx != -1) savedFirstPost = posts[idx];
    }

    _filterTopLevelReplies = true;
    _filter = null;
    _usernameFilter = null;
    await _reloadWithFilter();

    // 主贴不在当前数据中，单独请求
    if (savedFirstPost == null && ref.mounted) {
      try {
        final service = ref.read(nodeSeekClientProvider);
        savedFirstPost = await service.getPostByNumber(arg.topicId, 1);
      } catch (_) {
        // 加载失败不影响主流程
      }
    }

    // 补回主贴
    if (ref.mounted) _prependFirstPost(savedFirstPost);
  }

  /// 补回主贴到 posts 和 stream 开头
  void _prependFirstPost(Post? firstPost) {
    if (firstPost == null || !state.hasValue) return;
    final detail = state.requireValue;
    final posts = detail.postStream.posts;
    if (posts.any((p) => p.postNumber == 1)) return; // 已有主贴

    final updatedPosts = [firstPost, ...posts];
    final stream = detail.postStream.stream;
    final updatedStream = stream.contains(firstPost.id)
        ? stream
        : [firstPost.id, ...stream];

    state = AsyncValue.data(
      detail.copyWith(
        postStream: PostStream(
          posts: updatedPosts,
          stream: updatedStream,
          gaps: detail.postStream.gaps,
        ),
      ),
    );
  }

  /// 取消过滤，显示全部回复
  Future<void> cancelFilter() async {
    if (_filter == null && _usernameFilter == null && !_filterTopLevelReplies) {
      return;
    }
    _filter = null;
    _usernameFilter = null;
    _filterTopLevelReplies = false;
    await _reloadWithFilter();
  }

  /// 取消过滤并跳转到指定帖子
  Future<void> cancelFilterAndReloadWithPostNumber(int postNumber) async {
    _filter = null;
    _usernameFilter = null;
    _filterTopLevelReplies = false;
    state = const AsyncValue.loading();
    _hasMoreAfter = true;
    _hasMoreBefore = true;
    _isLoadMoreFailed = false;
    _isLoadPreviousFailed = false;

    await Future.delayed(Duration.zero);

    final result = await AsyncValue.guard(() async {
      final service = ref.read(nodeSeekClientProvider);
      final detail = await service.getTopicDetail(
        arg.topicId,
        postNumber: postNumber,
        filter: _filter,
        usernameFilters: _usernameFilter,
      );

      _updateBoundaryState(detail.postStream.posts, detail.postStream.stream);

      return detail;
    });
    if (!ref.mounted) return;
    state = result;
  }

  /// 使用当前 filter 重新加载数据
  Future<void> _reloadWithFilter() async {
    state = const AsyncValue.loading();
    _hasMoreAfter = true;
    _hasMoreBefore = true;
    _isLoadMoreFailed = false;
    _isLoadPreviousFailed = false;

    final result = await AsyncValue.guard(() async {
      final service = ref.read(nodeSeekClientProvider);
      final detail = await service.getTopicDetail(
        arg.topicId,
        filter: _filter,
        usernameFilters: _usernameFilter,
        filterTopLevelReplies: _filterTopLevelReplies,
      );

      _updateBoundaryState(detail.postStream.posts, detail.postStream.stream);

      return detail;
    });
    if (!ref.mounted) return;
    state = result;
  }
}
