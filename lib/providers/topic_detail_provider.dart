import 'dart:async';
import 'dart:collection';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../constants.dart';
import '../l10n/s.dart';
import '../models/topic.dart';
import 'core_providers.dart';
import 'message_bus/models.dart';

part 'topic_detail/_loading_methods.dart';
part 'topic_detail/_filter_methods.dart';
part 'topic_detail/_post_updates.dart';
part 'topic_detail/_gap_methods.dart';

class _KeptAliveTopicEntry {
  _KeptAliveTopicEntry(this._closeLink);

  final VoidCallback _closeLink;
  Timer? timer;

  void close() {
    timer?.cancel();
    timer = null;
    _closeLink();
  }
}

/// 话题详情参数
/// 使用 instanceId 确保每次打开页面都是独立的 provider 实例
/// 解决：打开话题 -> 点击用户 -> 再进入同一话题时应该是新的页面状态
class TopicDetailParams {
  final int topicId;
  final int? postNumber;

  /// 唯一实例 ID，确保每次打开页面都创建新的 provider 实例
  /// 默认为空字符串，用于 MessageBus 等不需要精确匹配的场景
  final String instanceId;

  const TopicDetailParams(
    this.topicId, {
    this.postNumber,
    this.instanceId = '',
  });

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is TopicDetailParams &&
          topicId == other.topicId &&
          instanceId == other.instanceId;

  @override
  int get hashCode => Object.hash(topicId, instanceId);
}

/// 话题详情 Notifier (支持双向加载)
class TopicDetailNotifier extends AsyncNotifier<TopicDetail> {
  TopicDetailNotifier(this.arg);
  final TopicDetailParams arg;

  /// 无 watcher 后最多保留 15 秒，且空闲保活池最多保留 5 个实例（LRU 淘汰），
  /// 防止每次打开随机 instanceId 在内存中堆积。
  @visibleForTesting
  static const Duration idleKeepAliveDuration = Duration(seconds: 15);
  @visibleForTesting
  static const int maxKeptAliveInstances = 5;

  static final LinkedHashMap<TopicDetailParams, _KeptAliveTopicEntry>
  _idleKeepAlivePool = LinkedHashMap();

  @visibleForTesting
  static int get idleKeepAliveCount => _idleKeepAlivePool.length;

  bool _hasMoreAfter = true;
  bool _hasMoreBefore = true;
  bool _isLoadingPrevious = false;
  bool _isLoadingMore = false;
  bool _isLoadMoreFailed = false;
  bool _isLoadPreviousFailed = false;
  String? _filter; // 当前过滤模式（如 'summary' 表示热门回复）
  String? _usernameFilter; // 当前用户名过滤（如只看题主）
  bool _filterTopLevelReplies = false; // 只看顶层回复
  /// 待加载的新帖子 ID 队列（对齐网页端 _newPostsInStream）
  final List<int> _pendingNewPostIds = [];
  bool _isLoadingNewPosts = false;

  bool get hasMoreAfter => _hasMoreAfter;
  bool get hasMoreBefore => _hasMoreBefore;
  bool get isLoadingPrevious => _isLoadingPrevious;
  bool get isLoadingMore => _isLoadingMore;
  bool get isLoadMoreFailed => _isLoadMoreFailed;
  bool get isLoadPreviousFailed => _isLoadPreviousFailed;
  bool get isSummaryMode => _filter == 'summary';
  bool get isAuthorOnlyMode => _usernameFilter != null;
  bool get isTopLevelMode => _filterTopLevelReplies;
  bool get _isFilteredMode =>
      _filter != null || _usernameFilter != null || _filterTopLevelReplies;
  bool get _isOfficialNodeSeekHost {
    final host = Uri.tryParse(AppConstants.baseUrl)?.host;
    return host == 'www.nodeseek.com';
  }

  int _nodeSeekSyntheticPostId(int postNumber) {
    return -((arg.topicId * 1000000) + postNumber);
  }

  List<int> _buildNodeSeekMergedStream(
    TopicDetail detail,
    List<Post> mergedPosts,
  ) {
    var totalPosts = detail.postsCount;
    for (final post in mergedPosts) {
      if (post.postNumber > totalPosts) totalPosts = post.postNumber;
    }
    final postIdByNumber = <int, int>{
      for (final post in mergedPosts) post.postNumber: post.id,
    };
    return [
      for (var postNumber = 1; postNumber <= totalPosts; postNumber++)
        postIdByNumber[postNumber] ?? _nodeSeekSyntheticPostId(postNumber),
    ];
  }

  /// 根据 posts 和 stream 统一计算边界状态
  ///
  /// 所有需要更新 hasMoreBefore/hasMoreAfter 的地方都应该调用此方法，
  /// 确保判断逻辑的一致性。
  void _updateBoundaryState(List<Post> posts, List<int> stream) {
    if (posts.isEmpty || stream.isEmpty) {
      _hasMoreBefore = false;
      _hasMoreAfter = false;
      return;
    }

    final firstPostId = posts.first.id;
    final firstIndex = stream.indexOf(firstPostId);
    _hasMoreBefore = firstIndex > 0;

    final lastPostId = posts.last.id;
    final lastIndex = stream.indexOf(lastPostId);
    _hasMoreAfter = lastIndex != -1 && lastIndex < stream.length - 1;
  }

  /// 更新单个帖子的辅助方法
  void _updatePostById(int postId, Post Function(Post) updater) {
    final currentDetail = state.value;
    if (currentDetail == null) return;

    final currentPosts = currentDetail.postStream.posts;
    final index = currentPosts.indexWhere((p) => p.id == postId);
    if (index == -1) return;

    final oldPost = currentPosts[index];
    final newPost = updater(oldPost);

    // 数据没变则跳过，避免触发不必要的 rebuild
    if (oldPost == newPost) return;

    final newPosts = [...currentPosts];
    newPosts[index] = newPost;

    state = AsyncValue.data(
      currentDetail.copyWith(
        postStream: PostStream(
          posts: newPosts,
          stream: currentDetail.postStream.stream,
          gaps: currentDetail.postStream.gaps,
        ),
      ),
    );
  }

  @override
  Future<TopicDetail> build() async {
    debugPrint(
      '[TopicDetailNotifier] build called with topicId=${arg.topicId}, postNumber=${arg.postNumber}',
    );

    // 保持存活，防止布局切换的短暂间隙被 autoDispose 清理；
    // 使用 onCancel/onResume + LRU 上限（最多 5 个空闲实例、15 秒超时），避免随机 instanceId 堆积内存。
    final link = ref.keepAlive();
    final entry = _KeptAliveTopicEntry(link.close);

    void removeFromPool() {
      final existing = _idleKeepAlivePool[arg];
      if (identical(existing, entry)) {
        _idleKeepAlivePool.remove(arg);
      }
    }

    ref.onCancel(() {
      entry.timer?.cancel();
      entry.timer = Timer(idleKeepAliveDuration, () {
        removeFromPool();
        entry.close();
      });

      final previous = _idleKeepAlivePool.remove(arg);
      if (previous != null && !identical(previous, entry)) {
        previous.close();
      }
      _idleKeepAlivePool[arg] = entry;

      while (_idleKeepAlivePool.length > maxKeptAliveInstances) {
        final oldestKey = _idleKeepAlivePool.keys.first;
        final oldest = _idleKeepAlivePool.remove(oldestKey);
        oldest?.close();
      }
    });
    ref.onResume(() {
      entry.timer?.cancel();
      entry.timer = null;
      removeFromPool();
    });
    ref.onDispose(() {
      entry.timer?.cancel();
      entry.timer = null;
      removeFromPool();
    });

    _hasMoreAfter = true;
    _hasMoreBefore = true;
    _isLoadMoreFailed = false;
    _isLoadPreviousFailed = false;
    final service = ref.read(nodeSeekClientProvider);
    final detail = await service.getTopicDetail(
      arg.topicId,
      postNumber: arg.postNumber,
      trackVisit: true,
    );

    _updateBoundaryState(detail.postStream.posts, detail.postStream.stream);

    return detail;
  }
}

final topicDetailProvider = AsyncNotifierProvider.family
    .autoDispose<TopicDetailNotifier, TopicDetail, TopicDetailParams>(
      TopicDetailNotifier.new,
    );

/// 话题 AI 摘要 Provider
final topicSummaryProvider = FutureProvider.autoDispose
    .family<TopicSummary?, int>((ref, topicId) async {
      final service = ref.read(nodeSeekClientProvider);
      return service.getTopicSummary(topicId);
    });
