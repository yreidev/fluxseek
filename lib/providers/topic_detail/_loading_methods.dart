part of '../topic_detail_provider.dart';

// ignore_for_file: invalid_use_of_protected_member, invalid_use_of_visible_for_testing_member, invalid_use_of_internal_member

/// 加载相关方法（纯 NodeSeek 分页楼层模型）
extension LoadingMethods on TopicDetailNotifier {
  /// 加载更早的帖子（向上滚动）
  Future<void> loadPrevious() async {
    if (_isLoadPreviousFailed) return; // 失败后需手动重试
    if (!_hasMoreBefore || state.isLoading || _isLoadingPrevious) return;

    _isLoadingPrevious = true;
    try {
      state = const AsyncLoading<TopicDetail>().copyWithPrevious(state);

      final result = await AsyncValue.guard(() async {
        final currentDetail = state.requireValue;
        final currentPosts = currentDetail.postStream.posts;
        if (currentPosts.isEmpty) {
          _hasMoreBefore = false;
          return currentDetail;
        }

        final service = ref.read(nodeSeekClientProvider);
        final newPostStream = await service.getPostsByNumber(
          arg.topicId,
          postNumber: currentPosts.first.postNumber,
          asc: false,
        );
        final existingIds = currentPosts.map((p) => p.id).toSet();
        final newPosts = newPostStream.posts
            .where((p) => !existingIds.contains(p.id))
            .toList();
        if (newPosts.isEmpty) {
          _hasMoreBefore = false;
          return currentDetail;
        }

        final mergedPosts = [...newPosts, ...currentPosts]
          ..sort((a, b) => a.postNumber.compareTo(b.postNumber));
        final mergedStream = _buildNodeSeekMergedStream(
          currentDetail,
          mergedPosts,
        );
        _updateBoundaryState(mergedPosts, mergedStream);

        return currentDetail.copyWith(
          postStream: PostStream(
            posts: mergedPosts,
            stream: mergedStream,
            gaps: currentDetail.postStream.gaps,
          ),
        );
      });
      if (!ref.mounted) return;
      if (result.hasError) {
        _isLoadPreviousFailed = true;
        state = AsyncValue.data(state.requireValue);
      } else {
        state = result;
      }
    } finally {
      _isLoadingPrevious = false;
    }
  }

  /// 手动重试加载更早的帖子
  Future<void> retryLoadPrevious() async {
    _isLoadPreviousFailed = false;
    await loadPrevious();
  }

  /// 加载更多回复（向下滚动）
  Future<void> loadMore() async {
    if (_isLoadMoreFailed) return; // 失败后需手动重试
    if (!_hasMoreAfter || state.isLoading || _isLoadingMore) {
      return;
    }

    _isLoadingMore = true;
    try {
      state = const AsyncLoading<TopicDetail>().copyWithPrevious(state);

      final result = await AsyncValue.guard(() async {
        final currentDetail = state.requireValue;
        final currentPosts = currentDetail.postStream.posts;
        if (currentPosts.isEmpty) {
          _hasMoreAfter = false;
          return currentDetail;
        }

        final service = ref.read(nodeSeekClientProvider);
        final newPostStream = await service.getPostsByNumber(
          arg.topicId,
          postNumber: currentPosts.last.postNumber,
          asc: true,
        );
        final existingIds = currentPosts.map((p) => p.id).toSet();
        final newPosts = newPostStream.posts
            .where((p) => !existingIds.contains(p.id))
            .toList();
        if (newPosts.isEmpty) {
          _hasMoreAfter = false;
          return currentDetail;
        }

        final mergedPosts = [...currentPosts, ...newPosts]
          ..sort((a, b) => a.postNumber.compareTo(b.postNumber));
        final mergedStream = _buildNodeSeekMergedStream(
          currentDetail,
          mergedPosts,
        );
        _updateBoundaryState(mergedPosts, mergedStream);

        return currentDetail.copyWith(
          postStream: PostStream(
            posts: mergedPosts,
            stream: mergedStream,
            gaps: currentDetail.postStream.gaps,
          ),
        );
      });
      if (!ref.mounted) return;
      if (result.hasError) {
        _isLoadMoreFailed = true;
        state = AsyncValue.data(state.requireValue);
      } else {
        state = result;
      }
    } finally {
      _isLoadingMore = false;
    }
  }

  /// 手动重试加载更多
  Future<void> retryLoadMore() async {
    _isLoadMoreFailed = false;
    await loadMore();
  }

  /// 使用新的起始帖子号重新加载数据
  Future<void> reloadWithPostNumber(int postNumber) async {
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
        filterTopLevelReplies: _filterTopLevelReplies,
      );

      _updateBoundaryState(detail.postStream.posts, detail.postStream.stream);

      return detail;
    });
    if (!ref.mounted) return;
    state = result;
  }

  /// 刷新当前话题详情（保持列表可见）
  Future<void> refreshWithPostNumber(int postNumber) async {
    if (state.isLoading) return;
    _isLoadMoreFailed = false;
    _isLoadPreviousFailed = false;

    state = const AsyncLoading<TopicDetail>().copyWithPrevious(state);

    final result = await AsyncValue.guard(() async {
      final service = ref.read(nodeSeekClientProvider);
      final detail = await service.getTopicDetail(
        arg.topicId,
        postNumber: _isFilteredMode ? null : postNumber,
        filter: _filter,
        usernameFilters: _usernameFilter,
      );

      _updateBoundaryState(detail.postStream.posts, detail.postStream.stream);

      return detail;
    });
    if (!ref.mounted) return;
    state = result;
  }

  /// 加载指定楼层的帖子（用于跳转）
  Future<int> loadPostNumber(int postNumber) async {
    final currentDetail = state.value;
    if (currentDetail == null) return -1;

    final currentPosts = currentDetail.postStream.posts;

    final existingIndex = currentPosts.indexWhere(
      (p) => p.postNumber == postNumber,
    );
    if (existingIndex != -1) return existingIndex;

    try {
      final service = ref.read(nodeSeekClientProvider);
      final newDetail = await service.getTopicDetail(
        arg.topicId,
        postNumber: postNumber,
      );

      final newPosts = newDetail.postStream.posts;
      _updateBoundaryState(newPosts, newDetail.postStream.stream);
      if (!ref.mounted) return -1;
      state = AsyncValue.data(newDetail);
      return newPosts.indexWhere((p) => p.postNumber == postNumber);
    } catch (e) {
      debugPrint('[TopicDetail] 加载帖子 #$postNumber 失败: $e');
      return -1;
    }
  }
}
