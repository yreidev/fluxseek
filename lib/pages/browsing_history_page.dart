import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../models/search_filter.dart';
import '../models/topic.dart';
import '../navigation/nav_action_bus.dart';
import '../providers/nodeseek_providers.dart';
import '../providers/user_content_search_provider.dart';
import '../widgets/search/searchable_app_bar.dart';
import '../widgets/search/user_content_search_view.dart';
import '../widgets/topic/topic_item_builder.dart';
import '../widgets/topic/topic_list_skeleton.dart';
import '../providers/preferences_provider.dart';
import '../widgets/common/error_view.dart';
import '../l10n/s.dart';
import '../services/nodeseek/node_seek_service.dart';
import '../widgets/desktop_refresh_indicator.dart';
import 'topic_detail_page/topic_detail_page.dart';

/// 浏览历史页面
class BrowsingHistoryPage extends ConsumerStatefulWidget {
  const BrowsingHistoryPage({super.key, this.isActive = true});

  /// 是否为当前活跃的 tab（嵌入底栏时用于决定是否响应 NavActionBus）
  final bool isActive;

  @override
  ConsumerState<BrowsingHistoryPage> createState() =>
      _BrowsingHistoryPageState();
}

class _BrowsingHistoryPageState extends ConsumerState<BrowsingHistoryPage> {
  final ScrollController _scrollController = ScrollController();
  late final UserContentSearchNotifier _searchNotifier;
  Set<int> _blockedUserIds = const {};
  Set<String> _blockedUsernames = const {};
  bool _showBlockedTopics = false;

  @override
  void initState() {
    super.initState();
    _scrollController.addListener(_onScroll);
    _searchNotifier = ref.read(
      userContentSearchProvider(SearchInType.seen).notifier,
    );
    _loadBlockedUsers();
  }

  /// 加载当前账号屏蔽列表（失败时静默降级，不阻塞浏览历史）。
  Future<void> _loadBlockedUsers() async {
    if (!NodeSeekService.isOfficialHost) return;
    if (ref.read(currentUserProvider).value == null) return;
    try {
      final list = await ref.read(nodeSeekClientProvider).getBlockList();
      final ids = <int>{};
      final names = <String>{};
      for (final item in list) {
        final idRaw = item['block_member_id'] ?? item['member_id'] ?? item['id'];
        final id = idRaw is int ? idRaw : int.tryParse(idRaw?.toString() ?? '');
        if (id != null && id > 0) ids.add(id);
        final name =
            (item['block_member_name'] ?? item['member_name'] ?? item['name'])
                ?.toString()
                .trim()
                .toLowerCase();
        if (name != null && name.isNotEmpty) names.add(name);
      }
      if (!mounted) return;
      setState(() {
        _blockedUserIds = ids;
        _blockedUsernames = names;
      });
    } catch (_) {}
  }

  bool _isTopicFromBlockedUser(Topic topic) {
    if (_blockedUserIds.isEmpty && _blockedUsernames.isEmpty) return false;
    if (topic.posters.isNotEmpty) {
      final op = topic.posters.first;
      if (_blockedUserIds.contains(op.userId)) return true;
      final opName = op.user?.username.trim().toLowerCase();
      if (opName != null && _blockedUsernames.contains(opName)) return true;
    }
    final lastPoster = topic.lastPosterUsername?.trim().toLowerCase();
    if (lastPoster != null && _blockedUsernames.contains(lastPoster)) {
      return true;
    }
    return false;
  }

  @override
  void dispose() {
    _scrollController.dispose();
    Future(_searchNotifier.exitSearchMode);
    super.dispose();
  }

  void _onScroll() {
    _publishScrollProgress();
    if (_scrollController.position.pixels >=
        _scrollController.position.maxScrollExtent - 200) {
      ref.read(browsingHistoryProvider.notifier).loadMore();
    }
  }

  void _publishScrollProgress() {
    if (!_scrollController.hasClients) return;
    final raw = _scrollController.offset;
    final progress = raw < 0 ? 0.0 : raw;
    final current = ref.read(navScrollProgressProvider(NavEntryIds.history));
    final atZero = progress == 0 && current != 0;
    final crossed =
        (progress >= navScrollIconThreshold) !=
        (current >= navScrollIconThreshold);
    if (!atZero && !crossed && (progress - current).abs() < 4.0) return;
    ref.read(navScrollProgressProvider(NavEntryIds.history).notifier).state =
        progress;
  }

  Future<void> _onRefresh() async {
    await ref.read(browsingHistoryProvider.notifier).refresh();
  }

  void _onItemTap(Topic topic) {
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => TopicDetailPage(
          topicId: topic.id,
          scrollToPostNumber: topic.lastReadPostNumber,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final historyAsync = ref.watch(browsingHistoryProvider);
    final searchState = ref.watch(userContentSearchProvider(SearchInType.seen));

    // 嵌入底栏时响应快捷动作（仅活跃 tab 响应）
    ref.listen(navActionBusProvider, (_, event) {
      if (event == null || event.targetId != NavEntryIds.history) return;
      if (!widget.isActive) return;
      switch (event.action) {
        case NavAction.scrollToTop:
          if (_scrollController.hasClients) {
            _scrollController.animateTo(
              0,
              duration: const Duration(milliseconds: 300),
              curve: Curves.easeOut,
            );
          }
          break;
        case NavAction.refresh:
          if (_scrollController.hasClients) {
            _scrollController.animateTo(
              0,
              duration: const Duration(milliseconds: 300),
              curve: Curves.easeOut,
            );
          }
          _onRefresh();
          ref.resetNavScrollProgress(NavEntryIds.history);
          break;
      }
    });

    return PopScope(
      canPop: !searchState.isSearchMode,
      onPopInvokedWithResult: (bool didPop, dynamic result) {
        if (!didPop) {
          // 搜索模式下按返回键，退出搜索而不是退出页面
          ref
              .read(userContentSearchProvider(SearchInType.seen).notifier)
              .exitSearchMode();
        }
      },
      child: Scaffold(
        appBar: SearchableAppBar(
          title: context.l10n.browsingHistory_title,
          isSearchMode: searchState.isSearchMode,
          onSearchPressed: () => ref
              .read(userContentSearchProvider(SearchInType.seen).notifier)
              .enterSearchMode(),
          onCloseSearch: () => ref
              .read(userContentSearchProvider(SearchInType.seen).notifier)
              .exitSearchMode(),
          onSearch: (query) => ref
              .read(userContentSearchProvider(SearchInType.seen).notifier)
              .search(query),
          showFilterButton: searchState.isSearchMode,
          filterActive: searchState.filter.isNotEmpty,
          onFilterPressed: () =>
              showSearchFilterPanel(context, ref, SearchInType.seen),
          searchHint: context.l10n.browsingHistory_searchHint,
        ),
        body: Stack(
          children: [
            // 使用 Offstage 保持列表存在但在搜索模式下隐藏，保留滚动位置
            Offstage(
              offstage: searchState.isSearchMode,
              child: _buildTopicList(historyAsync),
            ),
            if (searchState.isSearchMode)
              UserContentSearchView(
                inType: SearchInType.seen,
                emptySearchHint: context.l10n.browsingHistory_emptySearchHint,
              ),
          ],
        ),
      ),
    );
  }

  Widget _buildTopicList(AsyncValue<List<Topic>> historyAsync) {
    return DesktopRefreshIndicator(
      onRefresh: _onRefresh,
      child: historyAsync.when(
        data: (topics) {
          final blockedCount = topics.where(_isTopicFromBlockedUser).length;
          final visibleTopics = _showBlockedTopics || blockedCount == 0
              ? topics
              : topics.where((t) => !_isTopicFromBlockedUser(t)).toList();

          if (visibleTopics.isEmpty && blockedCount == 0) {
            return Center(
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  const Icon(Icons.history, size: 64, color: Colors.grey),
                  const SizedBox(height: 16),
                  Text(
                    context.l10n.browsingHistory_empty,
                    style: const TextStyle(color: Colors.grey),
                  ),
                ],
              ),
            );
          }

          final hasBanner = blockedCount > 0;
          final bannerOffset = hasBanner ? 1 : 0;

          return ListView.builder(
            controller: _scrollController,
            padding: const EdgeInsets.all(12),
            itemCount: visibleTopics.length + bannerOffset + 1,
            itemBuilder: (context, index) {
              if (hasBanner && index == 0) {
                final cs = Theme.of(context).colorScheme;
                return Padding(
                  padding: const EdgeInsets.only(bottom: 10),
                  child: Material(
                    color: cs.surfaceContainerLow,
                    borderRadius: BorderRadius.circular(12),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 8,
                      ),
                      child: Row(
                        children: [
                          Icon(
                            Icons.block_rounded,
                            size: 16,
                            color: cs.onSurfaceVariant,
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              context.l10n.feedSocialUx_blockedHiddenCount(
                                blockedCount,
                              ),
                              style: Theme.of(context).textTheme.bodySmall
                                  ?.copyWith(color: cs.onSurfaceVariant),
                            ),
                          ),
                          TextButton(
                            onPressed: () => setState(
                              () => _showBlockedTopics = !_showBlockedTopics,
                            ),
                            style: TextButton.styleFrom(
                              minimumSize: const Size(0, 28),
                              padding: const EdgeInsets.symmetric(
                                horizontal: 10,
                              ),
                              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                            ),
                            child: Text(
                              _showBlockedTopics
                                  ? context.l10n.feedSocialUx_blockedHide
                                  : context.l10n.feedSocialUx_blockedShow,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                );
              }

              final topicIndex = index - bannerOffset;
              if (topicIndex == visibleTopics.length) {
                final notifier = ref.watch(browsingHistoryProvider.notifier);
                if (!notifier.hasMore) {
                  return Padding(
                    padding: const EdgeInsets.all(16.0),
                    child: Center(
                      child: Text(
                        context.l10n.common_noMore,
                        style: const TextStyle(color: Colors.grey),
                      ),
                    ),
                  );
                }
                if (notifier.isLoadMoreFailed) {
                  return Padding(
                    padding: const EdgeInsets.all(16.0),
                    child: Center(
                      child: GestureDetector(
                        onTap: () => notifier.retryLoadMore(),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(
                              Icons.refresh,
                              size: 16,
                              color: Theme.of(context).colorScheme.primary,
                            ),
                            const SizedBox(width: 6),
                            Text(
                              context.l10n.common_loadFailedTapRetry,
                              style: TextStyle(
                                fontSize: 14,
                                color: Theme.of(context).colorScheme.primary,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  );
                }
                if (historyAsync.isLoading && !historyAsync.hasError) {
                  return const Padding(
                    padding: EdgeInsets.all(16.0),
                    child: Center(child: CircularProgressIndicator()),
                  );
                }
                return const SizedBox();
              }

              final topic = visibleTopics[topicIndex];
              final enableLongPress = ref
                  .watch(preferencesProvider)
                  .longPressPreview;
              return buildTopicItem(
                context: context,
                topic: topic,
                isSelected: false,
                onTap: () => _onItemTap(topic),
                enableLongPress: enableLongPress,
              );
            },
          );
        },
        loading: () => const TopicListSkeleton(),
        error: (error, stack) =>
            ErrorView(error: error, stackTrace: stack, onRetry: _onRefresh),
      ),
    );
  }
}
