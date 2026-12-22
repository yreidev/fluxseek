import 'package:app_icons/app_icons.dart';
import 'package:common_ui/common_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:m3e_ui/m3e_ui.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../l10n/s.dart';
import '../models/search_filter.dart';
import '../models/search_result.dart';
import '../models/shortcut_binding.dart';
import '../providers/nodeseek_providers.dart';
import '../providers/preferences_provider.dart';
import '../providers/shortcut_provider.dart';
import '../utils/dialog_utils.dart';
import '../widgets/common/search_capsule.dart';
import '../widgets/common/smart_avatar.dart';
import '../widgets/search/search_filter_panel.dart';
import '../widgets/search/search_post_card.dart';
import '../widgets/search/search_preview_dialog.dart';
import 'topic_detail_page/topic_detail_page.dart';
import 'user_profile_page.dart';

/// 搜索页面（纯 NodeSeek 搜索 + 首页搜索胶囊跨页 Hero morph）
class SearchPage extends ConsumerStatefulWidget {
  final String? initialQuery;
  final SearchFilter? initialFilter;

  /// 首页搜索胶囊入口：搜索框包同 tag Hero 做跨页 morph（一镜到底），
  /// 飞行过半后提前聚焦唤起键盘，与胶囊落位衔接。
  final bool heroCapsule;

  const SearchPage({
    super.key,
    this.initialQuery,
    this.initialFilter,
    this.heroCapsule = false,
  });

  @override
  ConsumerState<SearchPage> createState() => _SearchPageState();
}

class _SearchPageState extends ConsumerState<SearchPage> {
  static const double _heroFocusProgressThreshold = 0.65;

  final _searchController = TextEditingController();
  final _focusNode = FocusNode();
  final _scrollController = ScrollController();

  /// 保活 Hero 搜索框子树：飞行期间由 placeholderBuilder 留在树中提前聚焦，
  /// 飞行结束通过 GlobalKey 无缝迁回真身，避免 EditableText 重建闪断键盘。
  final GlobalKey _heroSearchChildKey = GlobalKey();

  late final ShortcutSurfaceBinding _shortcutSurfaceBinding =
      ShortcutSurfaceBinding(
        ref: ref,
        id: ShortcutSurfaceIds.search,
        triggerAction: ShortcutAction.openSearch,
        kind: ShortcutSurfaceKind.route,
        repeatBehavior: ShortcutSurfaceRepeatBehavior.reveal,
        passthroughActions: ShortcutSurfaceActionSets.globalRoutePassthrough,
      );
  ModalRoute<dynamic>? _route;

  String _currentQuery = '';
  int _currentPage = 1;
  bool _isLoadingMore = false;
  bool _isSearching = false;
  List<SearchPost> _standardPosts = [];
  List<SearchPost> _allPosts = [];
  List<SearchUser> _allUsers = [];
  bool _hasMorePosts = false;
  bool _hasMoreUsers = false;
  bool _hasError = false;
  bool _isLoadMoreFailed = false;
  String _errorMessage = '';

  static const String _localRecentSearchesKey = 'local_recent_searches';
  static const int _maxLocalRecentSearches = 20;
  List<String> _recentSearches = [];
  bool _isLoadingRecentSearches = true;
  bool _isClearingRecentSearches = false;
  bool _pendingInitialSearch = false;
  bool _initialFocusRequested = false;
  Animation<double>? _routeAnimation;
  Animation<double>? _focusRouteAnimation;

  late SearchFilter _filter;

  @override
  void initState() {
    super.initState();
    _filter = widget.initialFilter ?? const SearchFilter();
    if (widget.initialQuery != null && widget.initialQuery!.isNotEmpty) {
      _searchController.text = widget.initialQuery!;
      _currentQuery = widget.initialQuery!;
      _isSearching = true;
      _pendingInitialSearch = true;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        _scheduleInitialSearchAfterTransition();
      });
    } else {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        _requestFocusAfterTransition();
        _loadRecentSearches();
      });
    }
    _scrollController.addListener(_onScroll);
  }

  void _scheduleInitialSearchAfterTransition() {
    if (!mounted || !_pendingInitialSearch) return;
    final animation = ModalRoute.of(context)?.animation;
    if (animation == null ||
        animation.status == AnimationStatus.completed ||
        animation.status == AnimationStatus.dismissed) {
      _pendingInitialSearch = false;
      _performSearch();
      return;
    }
    _routeAnimation?.removeStatusListener(_onRouteAnimationStatus);
    _routeAnimation = animation;
    animation.addStatusListener(_onRouteAnimationStatus);
  }

  void _onRouteAnimationStatus(AnimationStatus status) {
    if (status == AnimationStatus.completed && _pendingInitialSearch) {
      _pendingInitialSearch = false;
      _routeAnimation?.removeStatusListener(_onRouteAnimationStatus);
      _routeAnimation = null;
      if (mounted) _performSearch();
    }
  }

  void _requestFocusAfterTransition() {
    if (_initialFocusRequested) return;
    final animation = ModalRoute.of(context)?.animation;
    if (!widget.heroCapsule ||
        animation == null ||
        animation.isCompleted ||
        (animation.status == AnimationStatus.forward &&
            animation.value >= _heroFocusProgressThreshold)) {
      _initialFocusRequested = true;
      _focusNode.requestFocus();
      return;
    }

    _detachFocusAnimationListeners();
    _focusRouteAnimation = animation;
    animation.addListener(_onFocusRouteAnimationTick);
    animation.addStatusListener(_onFocusRouteAnimationStatus);
  }

  void _onFocusRouteAnimationTick() {
    final animation = _focusRouteAnimation;
    if (animation == null || _initialFocusRequested) return;
    if (animation.status == AnimationStatus.forward &&
        animation.value >= _heroFocusProgressThreshold) {
      _completeDeferredFocus();
    }
  }

  void _onFocusRouteAnimationStatus(AnimationStatus status) {
    if (status == AnimationStatus.completed) {
      _completeDeferredFocus();
    } else if (status == AnimationStatus.dismissed) {
      _detachFocusAnimationListeners();
    }
  }

  void _completeDeferredFocus() {
    if (_initialFocusRequested) return;
    _initialFocusRequested = true;
    _detachFocusAnimationListeners();
    if (mounted) _focusNode.requestFocus();
  }

  void _detachFocusAnimationListeners() {
    final animation = _focusRouteAnimation;
    if (animation == null) return;
    animation.removeListener(_onFocusRouteAnimationTick);
    animation.removeStatusListener(_onFocusRouteAnimationStatus);
    _focusRouteAnimation = null;
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final route = ModalRoute.of(context);
    if (route == null || identical(route, _route)) return;
    _route = route;
    _shortcutSurfaceBinding.registerDeferred(
      context,
      onClose: () => Navigator.of(context).maybePop(),
      onFocus: _revealSelf,
    );
  }

  void _revealSelf() {
    final route = _route;
    final navigator = route?.navigator;
    if (route == null || navigator == null || route.isCurrent) return;
    navigator.popUntil((candidate) => identical(candidate, route));
  }

  Future<void> _loadRecentSearches() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final list =
          prefs.getStringList(_localRecentSearchesKey) ?? const <String>[];
      if (mounted) {
        setState(() {
          _recentSearches = List<String>.from(list);
          _isLoadingRecentSearches = false;
        });
      }
    } catch (_) {
      if (mounted) {
        setState(() => _isLoadingRecentSearches = false);
      }
    }
  }

  Future<void> _saveLocalRecentSearch(String query) async {
    final clean = query.trim();
    if (clean.isEmpty) return;
    try {
      final prefs = await SharedPreferences.getInstance();
      final next = <String>[
        clean,
        ..._recentSearches.where((item) => item != clean),
      ].take(_maxLocalRecentSearches).toList();
      await prefs.setStringList(_localRecentSearchesKey, next);
      if (mounted) {
        setState(() => _recentSearches = next);
      }
    } catch (_) {}
  }

  Future<void> _removeRecentSearch(String query) async {
    final next = _recentSearches.where((item) => item != query).toList();
    setState(() => _recentSearches = next);
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setStringList(_localRecentSearchesKey, next);
    } catch (_) {}
  }

  Future<void> _clearRecentSearches() async {
    if (_isClearingRecentSearches) return;
    setState(() => _isClearingRecentSearches = true);
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.remove(_localRecentSearchesKey);
    } catch (_) {}
    if (mounted) {
      setState(() {
        _recentSearches = [];
        _isClearingRecentSearches = false;
      });
    }
  }

  @override
  void dispose() {
    _routeAnimation?.removeStatusListener(_onRouteAnimationStatus);
    _routeAnimation = null;
    _detachFocusAnimationListeners();
    _shortcutSurfaceBinding.disposeDeferred();
    _searchController.dispose();
    _focusNode.dispose();
    _scrollController.dispose();
    super.dispose();
  }

  void _onScroll() {
    if (_scrollController.position.pixels >=
            _scrollController.position.maxScrollExtent - 200 &&
        !_isLoadingMore &&
        _hasMorePosts) {
      _loadMore();
    }
  }

  void _onSearch(String query) {
    final trimmed = query.trim();
    if (trimmed.isEmpty) return;
    _focusNode.unfocus();
    if (trimmed != _currentQuery || _allPosts.isEmpty) {
      _saveLocalRecentSearch(trimmed);
      setState(() {
        _currentQuery = trimmed;
        _currentPage = 1;
        _standardPosts = [];
        _allPosts = [];
        _allUsers = [];
        _hasMorePosts = false;
        _hasMoreUsers = false;
        _hasError = false;
        _isLoadMoreFailed = false;
      });
      _performSearch();
    }
  }

  void _onFilterChanged(SearchFilter newFilter) {
    setState(() {
      _filter = newFilter;
      _currentPage = 1;
      _standardPosts = [];
      _allPosts = [];
      _allUsers = [];
    });
    if (_currentQuery.isNotEmpty) {
      _performSearch();
    }
  }

  void _openFilterPanel() {
    showAppBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (context) => DraggableScrollableSheet(
        initialChildSize: 0.85,
        minChildSize: 0.5,
        maxChildSize: 0.95,
        expand: false,
        builder: (context, scrollController) => SearchFilterPanel(
          filter: _filter,
          onFilterChanged: _onFilterChanged,
          hideInType: true,
        ),
      ),
    );
  }

  void _rebuildDisplayPosts() {
    _allPosts = List.of(_standardPosts);
  }

  Future<void> _performSearch() async {
    if (_currentQuery.isEmpty) return;

    final isLoadMore = _currentPage > 1;

    setState(() {
      _hasError = false;
      _isLoadMoreFailed = false;
      if (!isLoadMore) {
        _isLoadingMore = false;
        _isSearching = true;
      }
    });

    try {
      final service = ref.read(nodeSeekClientProvider);

      var searchQuery = _currentQuery.trim();
      final filterQuery = _filter.toQueryString();
      if (filterQuery.isNotEmpty) {
        searchQuery = '$searchQuery $filterQuery';
      }

      final result = await service.search(
        query: searchQuery,
        page: _currentPage,
        typeFilter: 'topic',
      );

      if (!mounted) return;
      setState(() {
        if (_currentPage == 1) {
          _standardPosts = result.posts;
          _allUsers = result.users;
        } else {
          _standardPosts.addAll(result.posts);
        }
        _hasMorePosts = result.hasMorePosts;
        _hasMoreUsers = result.hasMoreUsers;
        _isLoadingMore = false;
        _isSearching = false;
        _rebuildDisplayPosts();
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _isLoadingMore = false;
        if (isLoadMore) {
          _currentPage--;
          _isLoadMoreFailed = true;
        } else {
          _isSearching = false;
          _hasError = true;
          _errorMessage = e.toString();
        }
      });
    }
  }

  Future<void> _loadMore() async {
    if (_isLoadingMore || !_hasMorePosts || _isLoadMoreFailed) return;

    setState(() {
      _isLoadingMore = true;
      _currentPage++;
    });

    await _performSearch();
  }

  void _clearSearch() {
    _searchController.clear();
    setState(() {
      _currentQuery = '';
      _standardPosts = [];
      _allPosts = [];
      _allUsers = [];
      _isSearching = false;
      _hasMorePosts = false;
      _hasMoreUsers = false;
      _currentPage = 1;
    });
    _focusNode.requestFocus();
  }

  void _clearCategory() {
    setState(() {
      _filter = _filter.copyWith(clearCategory: true);
      _currentPage = 1;
      _standardPosts = [];
      _allPosts = [];
      _allUsers = [];
    });
    if (_currentQuery.isNotEmpty) {
      _performSearch();
    }
  }

  void _clearAllFilters() {
    setState(() {
      _filter = _filter.clear();
      _currentPage = 1;
      _standardPosts = [];
      _allPosts = [];
      _allUsers = [];
    });
    if (_currentQuery.isNotEmpty) {
      _performSearch();
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    final searchField = TextField(
      controller: _searchController,
      focusNode: _focusNode,
      onSubmitted: _onSearch,
      textInputAction: TextInputAction.search,
      textAlignVertical: TextAlignVertical.center,
      style: widget.heroCapsule
          ? theme.textTheme.bodyMedium
          : theme.textTheme.bodyLarge,
      decoration: InputDecoration(
        hintText: widget.heroCapsule ? null : context.l10n.search_hintText,
        isDense: true,
        contentPadding: EdgeInsets.symmetric(
          horizontal: 8,
          vertical: widget.heroCapsule ? 8 : 12,
        ),
        suffixIcon: _searchController.text.isNotEmpty
            ? IconButton(
                icon: const Icon(Symbols.close_rounded, size: 20),
                onPressed: _clearSearch,
              )
            : null,
      ).withoutBorder(),
      onChanged: (_) => setState(() {}),
    );

    final Widget heroCapsuleChild = KeyedSubtree(
      key: _heroSearchChildKey,
      child: MediaQuery.withClampedTextScaling(
        maxScaleFactor: 1.2,
        child: Padding(
          padding: const EdgeInsets.only(right: 4),
          child: InputFieldShell(
            height: 40,
            padding: const EdgeInsets.only(left: 8),
            radius: 20,
            child: Material(
              type: MaterialType.transparency,
              child: Stack(
                alignment: Alignment.centerLeft,
                children: [
                  if (_searchController.text.isEmpty)
                    Padding(
                      padding: const EdgeInsets.only(left: 8),
                      child: IgnorePointer(
                        child: Text(
                          context.l10n.search_hintText,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.bodyMedium?.copyWith(
                            color: theme.colorScheme.onSurfaceVariant,
                          ),
                        ),
                      ),
                    ),
                  searchField,
                ],
              ),
            ),
          ),
        ),
      ),
    );

    final Widget titleField = widget.heroCapsule
        ? Hero(
            tag: kSearchCapsuleHeroTag,
            transitionOnUserGestures: true,
            flightShuttleBuilder: searchCapsuleFlightShuttle,
            placeholderBuilder: (context, heroSize, child) => SizedBox.fromSize(
              size: heroSize,
              child: IgnorePointer(
                child: Opacity(opacity: 0, child: child),
              ),
            ),
            child: heroCapsuleChild,
          )
        : searchField;

    return Scaffold(
      resizeToAvoidBottomInset: false,
      appBar: AppBar(
        titleSpacing: 0,
        title: titleField,
        actions: [
          IconButton(
            icon: const Icon(Symbols.search_rounded),
            onPressed: () => _onSearch(_searchController.text),
            tooltip: context.l10n.common_search,
          ),
          Stack(
            children: [
              IconButton(
                icon: const Icon(Symbols.tune_rounded),
                onPressed: _openFilterPanel,
                tooltip: context.l10n.search_advancedSearch,
              ),
              if (_filter.isNotEmpty)
                Positioned(
                  right: 8,
                  top: 8,
                  child: Container(
                    width: 8,
                    height: 8,
                    decoration: BoxDecoration(
                      color: theme.colorScheme.primary,
                      shape: BoxShape.circle,
                    ),
                  ),
                ),
            ],
          ),
        ],
      ),
      body: Column(
        children: [
          if (_filter.isNotEmpty)
            ActiveSearchFiltersBar(
              filter: _filter,
              onClearCategory: _clearCategory,
              onClearAll: _clearAllFilters,
            ),
          Expanded(
            child: _currentQuery.isEmpty
                ? _buildEmptyState(theme)
                : _buildSearchResults(theme),
          ),
        ],
      ),
    );
  }

  Widget _buildEmptyState(ThemeData theme) {
    final keyboardInset = MediaQuery.viewInsetsOf(context).bottom;
    if (_isLoadingRecentSearches) {
      return const Center(child: LoadingSpinner());
    }

    if (_recentSearches.isNotEmpty) {
      return ListView(
        padding: EdgeInsets.fromLTRB(16, 16, 16, 16 + keyboardInset),
        children: [
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Text(
                  context.l10n.search_recentSearches,
                  style: theme.textTheme.titleSmall?.copyWith(
                    fontWeight: FontWeight.w500,
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
                GestureDetector(
                  onTap: _isClearingRecentSearches
                      ? null
                      : _clearRecentSearches,
                  child: _isClearingRecentSearches
                      ? const LoadingSpinner(size: 14)
                      : Padding(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 4,
                            vertical: 2,
                          ),
                          child: Text(
                            context.l10n.common_clear,
                            style: theme.textTheme.bodySmall?.copyWith(
                              color: theme.colorScheme.primary,
                            ),
                          ),
                        ),
                ),
              ],
            ),
          ),
          ..._recentSearches.map(
            (query) => _buildRecentSearchItem(query, theme),
          ),
        ],
      );
    }

    return Padding(
      padding: EdgeInsets.only(bottom: keyboardInset),
      child: AppEmptyState(
        icon: const Icon(Symbols.search_rounded),
        title: context.l10n.search_emptyHint,
      ),
    );
  }

  Widget _buildRecentSearchItem(String query, ThemeData theme) {
    return InkWell(
      onTap: () {
        _searchController.text = query;
        _onSearch(query);
      },
      customBorder: RoundedSuperellipseBorder(
        borderRadius: context.shapes.borderRadius(8),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 8),
        child: Row(
          children: [
            Icon(
              Symbols.history_rounded,
              size: 20,
              color: theme.colorScheme.onSurfaceVariant,
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Text(
                query,
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: theme.colorScheme.onSurface,
                ),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ),
            IconButton(
              icon: Icon(
                Symbols.close_rounded,
                size: 16,
                color: theme.colorScheme.outline,
              ),
              tooltip: context.l10n.feedSocialUx_removeRecentSearch,
              visualDensity: VisualDensity.compact,
              onPressed: () => _removeRecentSearch(query),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildSearchResults(ThemeData theme) {
    final keyboardInset = MediaQuery.viewInsetsOf(context).bottom;
    if (_hasError && _allPosts.isEmpty) {
      return _buildError(_errorMessage);
    }

    if (_allPosts.isEmpty && _allUsers.isEmpty && !_isLoadingMore) {
      if (_isSearching) {
        return const Center(child: LoadingSpinner());
      }
      return _buildNoResults(keyboardInset);
    }

    return Column(
      children: [
        if (_allPosts.isNotEmpty || _allUsers.isNotEmpty)
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
            child: Row(
              children: [
                Text(
                  context.l10n.search_resultCount(
                    _allPosts.length,
                    _hasMorePosts ? '+' : '',
                  ),
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: theme.colorScheme.outline,
                  ),
                ),
              ],
            ),
          ),
        Expanded(
          child: ListView.builder(
            controller: _scrollController,
            padding: EdgeInsets.fromLTRB(16, 16, 16, 16 + keyboardInset),
            itemCount:
                _allPosts.length +
                (_allUsers.isNotEmpty ? _allUsers.length + 1 : 0) +
                (_isLoadingMore || _isLoadMoreFailed ? 1 : 0),
            itemBuilder: (context, index) {
              if (index < _allPosts.length) {
                final searchPost = _allPosts[index];
                final enableLongPress = ref
                    .watch(preferencesProvider)
                    .longPressPreview;
                return SearchPostCard(
                  post: searchPost,
                  onTap: () {
                    final topic = searchPost.topic;
                    if (topic != null) {
                      Navigator.push(
                        context,
                        InteractionPageRoute(
                          builder: (_) => TopicDetailPage(
                            topicId: topic.id,
                            scrollToPostNumber: searchPost.postNumber,
                          ),
                        ),
                      );
                    }
                  },
                  onLongPress: enableLongPress
                      ? () => SearchPreviewDialog.show(
                          context,
                          post: searchPost,
                          onOpen: () {
                            final topic = searchPost.topic;
                            if (topic != null) {
                              Navigator.push(
                                context,
                                InteractionPageRoute(
                                  builder: (_) => TopicDetailPage(
                                    topicId: topic.id,
                                    scrollToPostNumber: searchPost.postNumber,
                                  ),
                                ),
                              );
                            }
                          },
                        )
                      : null,
                );
              }

              final userStartIndex = _allPosts.length;
              if (_allUsers.isNotEmpty && index == userStartIndex) {
                return Padding(
                  padding: const EdgeInsets.only(top: 16, bottom: 8),
                  child: _buildSectionHeader(
                    context.l10n.search_users,
                    _allUsers.length,
                    _hasMoreUsers,
                  ),
                );
              }

              if (_allUsers.isNotEmpty && index > userStartIndex) {
                final userIndex = index - userStartIndex - 1;
                if (userIndex < _allUsers.length) {
                  return _SearchUserCard(
                    user: _allUsers[userIndex],
                    onTap: () {
                      Navigator.push(
                        context,
                        InteractionPageRoute(
                          builder: (_) => UserProfilePage(
                            username: _allUsers[userIndex].username,
                            uid: _allUsers[userIndex].id,
                          ),
                        ),
                      );
                    },
                  );
                }
              }

              if (_isLoadMoreFailed) {
                return Padding(
                  padding: const EdgeInsets.all(16),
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

              if (_isLoadingMore) {
                return const Padding(
                  padding: EdgeInsets.all(16),
                  child: Center(child: LoadingSpinner()),
                );
              }

              return const SizedBox.shrink();
            },
          ),
        ),
      ],
    );
  }

  Widget _buildError(String error) {
    final theme = Theme.of(context);
    return Center(
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Icon(Symbols.error_rounded, size: 48, color: theme.colorScheme.error),
          const SizedBox(height: 16),
          Text(context.l10n.search_error, style: theme.textTheme.titleMedium),
          const SizedBox(height: 8),
          Text(
            error,
            style: theme.textTheme.bodySmall?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
            textAlign: TextAlign.center,
          ),
        ],
      ),
    );
  }

  Widget _buildNoResults(double keyboardInset) {
    return Padding(
      padding: EdgeInsets.only(bottom: keyboardInset),
      child: AppEmptyState(
        icon: const Icon(Symbols.search_off_rounded),
        title: context.l10n.search_noResults,
        message: context.l10n.search_tryOtherKeywords,
      ),
    );
  }

  Widget _buildSectionHeader(String title, int count, bool hasMore) {
    final theme = Theme.of(context);
    return Row(
      children: [
        Text(
          title,
          style: theme.textTheme.titleMedium?.copyWith(
            fontWeight: FontWeight.w500,
          ),
        ),
        const SizedBox(width: 8),
        Text(
          hasMore ? '$count+' : '$count',
          style: theme.textTheme.bodySmall?.copyWith(
            color: theme.colorScheme.outline,
          ),
        ),
      ],
    );
  }
}

class _SearchUserCard extends StatelessWidget {
  final SearchUser user;
  final VoidCallback? onTap;

  const _SearchUserCard({required this.user, this.onTap});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    return Card(
      margin: const EdgeInsets.only(bottom: 8),
      clipBehavior: Clip.antiAlias,
      shape: RoundedSuperellipseBorder(
        borderRadius: context.shapes.borderRadius(10),
      ),
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Row(
            children: [
              SmartAvatar(
                imageUrl: user.getAvatarUrl().isNotEmpty
                    ? user.getAvatarUrl(size: 80)
                    : null,
                radius: 20,
                fallbackText: user.username,
                backgroundColor: theme.colorScheme.secondaryContainer,
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      user.username,
                      style: theme.textTheme.titleSmall?.copyWith(
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                    if (user.name != null && user.name!.isNotEmpty)
                      Text(
                        user.name!,
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: theme.colorScheme.onSurfaceVariant,
                        ),
                      ),
                  ],
                ),
              ),
              Icon(
                Symbols.chevron_right_rounded,
                color: theme.colorScheme.outline,
              ),
            ],
          ),
        ),
      ),
    );
  }
}
