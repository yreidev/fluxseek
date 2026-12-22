import 'package:app_icons/app_icons.dart';
import 'package:common_ui/common_ui.dart';
import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:m3e_ui/m3e_ui.dart';
import 'package:material_ui/material_ui.dart';

import '../l10n/s.dart';
import '../models/category.dart';
import '../models/search_filter.dart';
import '../models/topic.dart';
import '../providers/nodeseek_providers.dart';
import '../providers/preferences_provider.dart';
import '../providers/selected_topic_provider.dart';
import '../services/app_error_handler.dart';
import '../utils/dialog_utils.dart';
import '../utils/pagination_helper.dart';
import '../widgets/common/error_view.dart';
import '../widgets/common/tag_selection_sheet.dart';
import '../widgets/desktop_refresh_indicator.dart';
import '../widgets/topic/sort_and_tags_bar.dart';
import '../widgets/topic/topic_item_builder.dart';
import '../widgets/topic/topic_list_skeleton.dart';
import 'create_topic_page.dart';
import 'search_page.dart';
import 'topic_detail_page/topic_detail_page.dart';

/// 分类话题列表页面（独立页面，不影响首页筛选）
class CategoryTopicsPage extends ConsumerStatefulWidget {
  final Category category;

  const CategoryTopicsPage({super.key, required this.category});

  @override
  ConsumerState<CategoryTopicsPage> createState() => _CategoryTopicsPageState();
}

class _CategoryTopicsPageState extends ConsumerState<CategoryTopicsPage> {
  final ScrollController _scrollController = ScrollController();
  List<Topic> _topics = [];
  bool _isLoading = true;
  bool _isLoadingMore = false;
  bool _isLoadMoreFailed = false;
  bool _hasMore = true;
  int _page = 0;
  Object? _error;
  String? _parentSlug;

  late TopicListFilter _currentFilter;
  TopicSortOrder _currentOrder = TopicSortOrder.defaultOrder;
  bool _ascending = false;
  List<String> _selectedTags = [];

  static final _paginationHelper = PaginationHelpers.forTopics<Topic>(
    keyExtractor: (topic) => topic.id,
  );

  @override
  void initState() {
    super.initState();
    _currentFilter = ref.read(topicFilterProvider);
    _currentOrder = ref.read(topicSortOrderProvider);
    _ascending = ref.read(topicSortAscendingProvider);
    _scrollController.addListener(_onScroll);
    _resolveParentSlug();
    _loadTopics();
  }

  @override
  void dispose() {
    _scrollController.dispose();
    super.dispose();
  }

  void _resolveParentSlug() {
    if (widget.category.parentCategoryId != null) {
      final categoryMap = ref.read(categoryMapProvider).value;
      if (categoryMap != null) {
        _parentSlug = categoryMap[widget.category.parentCategoryId]?.slug;
      }
    }
  }

  void _onScroll() {
    if (_scrollController.position.pixels >=
        _scrollController.position.maxScrollExtent - 200) {
      _loadMore();
    }
  }

  Future<void> _loadTopics() async {
    setState(() {
      _isLoading = true;
      _error = null;
    });

    try {
      final service = ref.read(nodeSeekClientProvider);
      final response = await service.getFilteredTopics(
        filter: _currentFilter.filterName,
        categoryId: widget.category.id,
        categorySlug: widget.category.slug,
        parentCategorySlug: _parentSlug,
        tags: _selectedTags.isNotEmpty ? _selectedTags : null,
        period: _currentFilter.period,
        page: 0,
        order: _currentOrder.apiValue,
        ascending: _currentOrder != TopicSortOrder.defaultOrder
            ? _ascending
            : null,
      );

      final result = _paginationHelper.processRefresh(
        PaginationResult(
          items: response.topics,
          moreUrl: response.moreTopicsUrl,
        ),
      );

      if (mounted) {
        setState(() {
          _topics = result.items;
          _hasMore = result.hasMore;
          _page = 0;
          _isLoading = false;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _error = e;
          _isLoading = false;
        });
      }
    }
  }

  Future<void> _silentRefresh() async {
    try {
      final service = ref.read(nodeSeekClientProvider);
      final response = await service.getFilteredTopics(
        filter: _currentFilter.filterName,
        categoryId: widget.category.id,
        categorySlug: widget.category.slug,
        parentCategorySlug: _parentSlug,
        tags: _selectedTags.isNotEmpty ? _selectedTags : null,
        period: _currentFilter.period,
        page: 0,
        order: _currentOrder.apiValue,
        ascending: _currentOrder != TopicSortOrder.defaultOrder
            ? _ascending
            : null,
      );

      final result = _paginationHelper.processRefresh(
        PaginationResult(
          items: response.topics,
          moreUrl: response.moreTopicsUrl,
        ),
      );

      if (mounted) {
        setState(() {
          _topics = result.items;
          _hasMore = result.hasMore;
          _page = 0;
        });
      }
    } on DioException catch (_) {
      // 网络错误已由 ErrorInterceptor 处理
    } catch (e, s) {
      AppErrorHandler.handleUnexpected(e, s);
    }
  }

  Future<void> _loadMore() async {
    if (_isLoadMoreFailed) return;
    if (!_hasMore || _isLoadingMore || _isLoading) return;

    setState(() => _isLoadingMore = true);

    try {
      final service = ref.read(nodeSeekClientProvider);
      final nextPage = _page + 1;
      final response = await service.getFilteredTopics(
        filter: _currentFilter.filterName,
        categoryId: widget.category.id,
        categorySlug: widget.category.slug,
        parentCategorySlug: _parentSlug,
        tags: _selectedTags.isNotEmpty ? _selectedTags : null,
        period: _currentFilter.period,
        page: nextPage,
        order: _currentOrder.apiValue,
        ascending: _currentOrder != TopicSortOrder.defaultOrder
            ? _ascending
            : null,
      );

      final currentState = PaginationState(items: _topics);
      final result = _paginationHelper.processLoadMore(
        currentState,
        PaginationResult(
          items: response.topics,
          moreUrl: response.moreTopicsUrl,
        ),
      );

      if (mounted) {
        setState(() {
          _hasMore = result.hasMore;
          if (result.items.length > _topics.length) {
            _page = nextPage;
          }
          _topics = result.items;
          _isLoadingMore = false;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _isLoadingMore = false;
          _isLoadMoreFailed = true;
        });
      }
    }
  }

  void _setFilter(TopicListFilter filter) {
    if (filter == _currentFilter) return;
    setState(() => _currentFilter = filter);
    ref.read(topicFilterProvider.notifier).setFilter(filter);
    _loadTopics();
  }

  void _setOrder(TopicSortOrder order) {
    if (order == _currentOrder) return;
    setState(() => _currentOrder = order);
    _loadTopics();
  }

  void _toggleAscending() {
    setState(() => _ascending = !_ascending);
    _loadTopics();
  }

  void _removeTag(String tag) {
    setState(
      () => _selectedTags = _selectedTags.where((t) => t != tag).toList(),
    );
    _loadTopics();
  }

  Future<void> _openTagSelection() async {
    final tagsAsync = ref.read(tagsProvider);
    final availableTags = tagsAsync.when(
      data: (tags) => tags,
      loading: () => <String>[],
      error: (e, s) => <String>[],
    );

    final result = await showAppBottomSheet<List<String>>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (context) => TagSelectionSheet(
        categoryId: widget.category.id,
        availableTags: availableTags,
        selectedTags: _selectedTags,
        maxTags: 99,
      ),
    );

    if (result != null && mounted) {
      setState(() => _selectedTags = result);
      _loadTopics();
    }
  }

  Future<void> _createTopic() async {
    final topicId = await Navigator.push<int>(
      context,
      InteractionPageRoute(
        builder: (_) => CreateTopicPage(
          initialCategoryId: widget.category.id,
          initialTags: _selectedTags.isNotEmpty ? _selectedTags : null,
        ),
      ),
    );
    if (topicId != null && mounted) {
      _silentRefresh();
    }
  }

  Future<void> _openTopic(Topic topic) async {
    await Navigator.of(context).push(
      InteractionPageRoute(
        builder: (_) => TopicDetailPage(
          topicId: topic.id,
          initialTitle: topic.title,
          scrollToPostNumber: topic.lastReadPostNumber,
        ),
      ),
    );

    if (mounted) {
      _silentRefresh();
    }
  }

  @override
  Widget build(BuildContext context) {
    final selectedTopicId = ref.watch(selectedTopicProvider).topicId;
    final isLoggedIn = ref.watch(currentUserProvider).value != null;
    final categoryMap =
        ref.watch(categoryMapProvider).value ?? const <int, Category>{};

    return Scaffold(
      appBar: AppBar(
        title: Text(widget.category.name),
        centerTitle: false,
        actions: [
          IconButton(
            icon: const Icon(Symbols.search_rounded),
            onPressed: () => Navigator.push(
              context,
              InteractionPageRoute(
                builder: (_) => SearchPage(
                  initialFilter: SearchFilter(
                    categoryId: widget.category.id,
                    categorySlug: widget.category.slug,
                    categoryName: widget.category.name,
                    parentCategorySlug: _parentSlug,
                  ),
                ),
              ),
            ),
            tooltip: context.l10n.common_search,
          ),
        ],
      ),
      body: Column(
        children: [
          SortAndTagsBar(
            currentFilter: _currentFilter,
            isLoggedIn: isLoggedIn,
            onFilterChanged: _setFilter,
            currentOrder: _currentOrder,
            ascending: _ascending,
            onOrderChanged: _setOrder,
            onToggleAscending: _toggleAscending,
            selectedTags: _selectedTags,
            onTagRemoved: _removeTag,
            onAddTag: _openTagSelection,
            trailing: isLoggedIn
                ? _CreateTopicButton(onPressed: _createTopic)
                : null,
          ),
          Expanded(child: _buildBody(selectedTopicId, categoryMap)),
        ],
      ),
    );
  }

  Widget _buildBody(int? selectedTopicId, Map<int, Category> categoryMap) {
    if (_isLoading) {
      return const TopicListSkeleton(padding: EdgeInsets.all(12));
    }

    if (_error != null) {
      return ErrorView(error: _error!, onRetry: _loadTopics);
    }

    if (_topics.isEmpty) {
      return AppEmptyState(
        icon: const Icon(Symbols.inbox_rounded),
        title: context.l10n.categoryTopics_empty,
      );
    }

    return DesktopRefreshIndicator(
      onRefresh: _loadTopics,
      child: ListView.builder(
        controller: _scrollController,
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.all(12),
        itemCount: _topics.length + 1,
        itemBuilder: (context, index) {
          if (index >= _topics.length) {
            if (!_hasMore) {
              return Padding(
                padding: const EdgeInsets.all(16.0),
                child: Center(
                  child: Text(
                    context.l10n.common_noMore,
                    style: TextStyle(
                      color: Theme.of(context).colorScheme.outline,
                    ),
                  ),
                ),
              );
            }
            if (_isLoadMoreFailed) {
              return Padding(
                padding: const EdgeInsets.all(16.0),
                child: Center(
                  child: GestureDetector(
                    onTap: () {
                      setState(() => _isLoadMoreFailed = false);
                      _loadMore();
                    },
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          Symbols.refresh_rounded,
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
            return const Padding(
              padding: EdgeInsets.all(16.0),
              child: Center(child: LoadingSpinner(size: 24)),
            );
          }

          final topic = _topics[index];
          final enableLongPress = ref
              .watch(preferencesProvider)
              .longPressPreview;

          return buildTopicItem(
            context: context,
            topic: topic,
            style: topic.pinned
                ? TopicItemStyle.compact
                : TopicItemStyle.standard,
            isSelected: topic.id == selectedTopicId,
            onTap: () => _openTopic(topic),
            enableLongPress: enableLongPress,
            categoryMap: categoryMap,
          );
        },
      ),
    );
  }
}

class _CreateTopicButton extends StatelessWidget {
  final VoidCallback onPressed;

  const _CreateTopicButton({required this.onPressed});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final bgColor = theme.colorScheme.primaryContainer.withValues(alpha: 0.3);
    final fgColor = theme.colorScheme.primary;

    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: onPressed,
        customBorder: RoundedSuperellipseBorder(
          borderRadius: context.shapes.borderRadius(8),
        ),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
          decoration: ShapeDecoration(
            color: bgColor,
            shape: RoundedSuperellipseBorder(
              borderRadius: context.shapes.borderRadius(8),
            ),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Symbols.edit_rounded, size: 14, color: fgColor),
              const SizedBox(width: 4),
              Text(
                context.l10n.categoryTopics_createPost,
                style: theme.textTheme.labelSmall?.copyWith(
                  color: fgColor,
                  fontWeight: FontWeight.w500,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
