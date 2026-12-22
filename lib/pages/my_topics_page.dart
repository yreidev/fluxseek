import 'package:app_icons/app_icons.dart';
import 'package:common_ui/common_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:m3e_ui/m3e_ui.dart';
import 'package:material_ui/material_ui.dart';

import '../l10n/s.dart';
import '../models/search_filter.dart';
import '../models/topic.dart';
import '../providers/nodeseek_providers.dart';
import '../providers/preferences_provider.dart';
import '../providers/shortcut_provider.dart';
import '../providers/user_content_search_provider.dart';
import '../theme/app_colors.dart';
import '../utils/platform_utils.dart';
import '../widgets/common/error_view.dart';
import '../widgets/layout/master_detail_layout.dart';
import '../widgets/search/searchable_app_bar.dart';
import '../widgets/search/user_content_search_view.dart';
import '../widgets/topic/topic_item_builder.dart';
import '../widgets/topic/topic_list_skeleton.dart';
import 'topic_detail_page/topic_detail_page.dart';

/// 我的话题页面（宽屏支持 Master-Detail 双栏预览）
class MyTopicsPage extends ConsumerStatefulWidget {
  const MyTopicsPage({super.key});

  @override
  ConsumerState<MyTopicsPage> createState() => _MyTopicsPageState();
}

class _MyTopicsPageState extends ConsumerState<MyTopicsPage> {
  final ScrollController _scrollController = ScrollController();
  final GlobalKey<M3eRefreshIndicatorState> _refreshKey =
      GlobalKey<M3eRefreshIndicatorState>();
  late final UserContentSearchNotifier _searchNotifier;

  bool _canShowBothPanes = false;
  Topic? _selectedTopic;

  @override
  void initState() {
    super.initState();
    _scrollController.addListener(_onScroll);
    _searchNotifier = ref.read(
      userContentSearchProvider(SearchInType.created).notifier,
    );
    if (PlatformUtils.isDesktop) {
      desktopRefreshNotifier.addListener(_onDesktopRefresh);
    }
  }

  @override
  void dispose() {
    if (PlatformUtils.isDesktop) {
      desktopRefreshNotifier.removeListener(_onDesktopRefresh);
    }
    _scrollController.dispose();
    // 延迟清理搜索状态，避免在 widget tree finalizing 期间修改 provider
    Future(_searchNotifier.exitSearchMode);
    super.dispose();
  }

  void _onDesktopRefresh() {
    if (!mounted) return;
    _refreshKey.currentState?.show();
  }

  void _onScroll() {
    if (_scrollController.position.pixels >=
        _scrollController.position.maxScrollExtent - 200) {
      ref.read(myTopicsProvider.notifier).loadMore();
    }
  }

  Future<void> _onRefresh() async {
    await ref.read(myTopicsProvider.notifier).refresh();
  }

  void _onItemTap(Topic topic) {
    if (_canShowBothPanes) {
      setState(() => _selectedTopic = topic);
      return;
    }
    Navigator.push(
      context,
      InteractionPageRoute(
        builder: (_) => TopicDetailPage(
          topicId: topic.id,
          initialTitle: topic.title,
          scrollToPostNumber: topic.lastReadPostNumber,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final myTopicsAsync = ref.watch(myTopicsProvider);
    final searchState = ref.watch(
      userContentSearchProvider(SearchInType.created),
    );
    _canShowBothPanes = MasterDetailLayout.canShowBothPanesFor(context);

    final master = PopScope(
      canPop: !searchState.isSearchMode,
      onPopInvokedWithResult: (bool didPop, dynamic result) {
        if (!didPop) {
          // 搜索模式下按返回键，退出搜索而不是退出页面
          ref
              .read(userContentSearchProvider(SearchInType.created).notifier)
              .exitSearchMode();
        }
      },
      child: Scaffold(
        appBar: SearchableAppBar(
          title: context.l10n.myTopics_title,
          isSearchMode: searchState.isSearchMode,
          onSearchPressed: () => ref
              .read(userContentSearchProvider(SearchInType.created).notifier)
              .enterSearchMode(),
          onCloseSearch: () => ref
              .read(userContentSearchProvider(SearchInType.created).notifier)
              .exitSearchMode(),
          onSearch: (query) => ref
              .read(userContentSearchProvider(SearchInType.created).notifier)
              .search(query),
          showFilterButton: searchState.isSearchMode,
          filterActive: searchState.filter.isNotEmpty,
          onFilterPressed: () =>
              showSearchFilterPanel(context, ref, SearchInType.created),
          searchHint: context.l10n.myTopics_searchHint,
        ),
        body: Stack(
          children: [
            // 使用 Offstage 保持列表存在但在搜索模式下隐藏，保留滚动位置
            Offstage(
              offstage: searchState.isSearchMode,
              child: _buildTopicList(myTopicsAsync),
            ),
            if (searchState.isSearchMode)
              UserContentSearchView(
                inType: SearchInType.created,
                emptySearchHint: context.l10n.myTopics_emptySearchHint,
              ),
          ],
        ),
      ),
    );

    if (!_canShowBothPanes) return master;

    final selected = _selectedTopic;
    return MasterDetailLayout(
      master: master,
      detail: selected == null
          ? null
          : TopicDetailPage(
              key: ValueKey('my_topic_${selected.id}'),
              topicId: selected.id,
              initialTitle: selected.title,
              scrollToPostNumber: selected.lastReadPostNumber,
              embeddedMode: true,
            ),
    );
  }

  Widget _buildTopicList(AsyncValue<List<Topic>> myTopicsAsync) {
    final bottomPadding = MediaQuery.paddingOf(context).bottom;
    return M3eRefreshIndicator(
      key: _refreshKey,
      onRefresh: _onRefresh,
      child: myTopicsAsync.when(
        data: (topics) {
          if (topics.isEmpty) {
            return LayoutBuilder(
              builder: (context, constraints) => SingleChildScrollView(
                physics: const AlwaysScrollableScrollPhysics(),
                child: ConstrainedBox(
                  constraints: BoxConstraints(minHeight: constraints.maxHeight),
                  child: AppEmptyState(
                    icon: const Icon(Symbols.article_rounded),
                    title: context.l10n.myTopics_empty,
                  ),
                ),
              ),
            );
          }

          return ListView.builder(
            controller: _scrollController,
            padding: EdgeInsets.fromLTRB(12, 12, 12, 12 + bottomPadding),
            itemCount: topics.length + 1,
            itemBuilder: (context, index) {
              if (index == topics.length) {
                final notifier = ref.watch(myTopicsProvider.notifier);
                if (!notifier.hasMore) {
                  return Padding(
                    padding: const EdgeInsets.all(16.0),
                    child: Center(
                      child: Text(
                        context.l10n.common_noMore,
                        style: TextStyle(color: context.appColors.grey),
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
                              Symbols.refresh_rounded,
                              size: 16,
                              color: context.emphasis.accent,
                            ),
                            const SizedBox(width: 6),
                            Text(
                              context.l10n.common_loadFailedTapRetry,
                              style: TextStyle(
                                fontSize: 14,
                                color: context.emphasis.accent,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  );
                }
                if (myTopicsAsync.isLoading && !myTopicsAsync.hasError) {
                  return const Padding(
                    padding: EdgeInsets.all(16.0),
                    child: Center(child: LoadingSpinner.standard()),
                  );
                }
                return const SizedBox(height: 16);
              }

              final topic = topics[index];
              final enableLongPress = ref
                  .watch(preferencesProvider)
                  .longPressPreview;
              return buildTopicItem(
                context: context,
                topic: topic,
                isSelected: _canShowBothPanes && topic.id == _selectedTopic?.id,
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
