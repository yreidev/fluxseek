import 'dart:math' as math;

import 'package:app_icons/app_icons.dart';
import 'package:common_ui/common_ui.dart';
import 'package:dio/dio.dart';
import 'package:extended_nested_scroll_view/extended_nested_scroll_view.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:m3e_ui/m3e_ui.dart';
import 'package:material_ui/material_ui.dart';
import 'package:share_plus/share_plus.dart';
import 'package:url_launcher/url_launcher.dart';

import '../l10n/s.dart';
import '../models/user.dart';
import '../models/user_action.dart';
import '../providers/nodeseek_providers.dart';
import '../providers/preferences_provider.dart';
import '../services/app_cache_manager.dart';
import '../services/app_error_handler.dart';
import '../services/emoji_handler.dart';
import '../services/toast_service.dart';
import '../theme/app_colors.dart';
import '../utils/blocked_user_filter.dart';
import '../utils/number_utils.dart';
import '../utils/pagination_helper.dart';
import '../utils/responsive.dart';
import '../utils/share_utils.dart';
import '../utils/time_utils.dart';
import '../widgets/common/emoji_text.dart';
import '../widgets/common/error_view.dart';
import '../widgets/common/hero_image.dart';
import '../widgets/common/relative_time_text.dart';
import '../widgets/common/smart_avatar.dart';
import '../widgets/content/html_content/html_content_widget.dart';
import '../widgets/user/user_profile_header.dart';
import '../widgets/user/user_profile_skeleton.dart';
import 'follow_list_page.dart';
import 'image_viewer_page.dart';
import 'search_page.dart';
import 'topic_detail_page/topic_detail_page.dart';

/// 用户个人页（纯 NodeSeek 数据，1:1 对齐 FluxDO 可折叠景深封面 + 骑缝头像 + MenuTabBar 布局）
class UserProfilePage extends ConsumerStatefulWidget {
  final String username;
  final int? uid;

  const UserProfilePage({super.key, required this.username, this.uid});

  @override
  ConsumerState<UserProfilePage> createState() => _UserProfilePageState();
}

class _UserProfilePageState extends ConsumerState<UserProfilePage>
    with TickerProviderStateMixin {
  late TabController _tabController;
  final ScrollController _scrollController = ScrollController();
  late final AnimationController _pinnedActionProgress;
  bool _actionsPinned = false;
  double? _pendingPinnedActionProgress;
  final ValueNotifier<double> _pullExtent = ValueNotifier(0);

  User? _user;
  UserSummary? _summary;
  bool _isLoading = true;
  Object? _error;
  StackTrace? _errorStack;

  // 关注状态
  bool _isFollowed = false;
  bool _isFollowLoading = false;

  // 各 tab 的数据（key 为 filter 字符串）
  final Map<String, List<UserAction>> _actionsCache = {};
  final Map<String, bool> _hasMoreCache = {};
  final Map<String, bool> _loadingCache = {};
  final Map<String, Object> _actionErrors = {};

  // 纯 NodeSeek 栏目：概况 / 主题帖 / 评论 / 关于
  static const List<String> _tabFilters = ['summary', '4', '5', 'about'];

  String get _effectiveUsername => _user?.username.isNotEmpty == true
      ? _user!.username
      : widget.username;

  @override
  void initState() {
    super.initState();
    _pinnedActionProgress = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 240),
    );
    _tabController = TabController(length: _tabFilters.length, vsync: this);
    _tabController.addListener(_onTabChanged);
    _loadUser();
  }

  @override
  void dispose() {
    _tabController.removeListener(_onTabChanged);
    _tabController.dispose();
    _scrollController.dispose();
    _pinnedActionProgress.dispose();
    _pullExtent.dispose();
    super.dispose();
  }

  String _uxLabel(String snakeKey, String fallback) {
    final value = context.l10n['reader_editor_ux.reader_editor_ux_$snakeKey'];
    return value is String && value.isNotEmpty ? value : fallback;
  }

  void _onTabChanged() {
    if (_user == null) return;
    final filter = _tabFilters[_tabController.index];
    if (filter == '4' || filter == '5') {
      if (_loadingCache[filter] != true &&
          !_actionsCache.containsKey(filter) &&
          !_actionErrors.containsKey(filter)) {
        _loadActions(filter);
      }
    }
  }

  Future<void> _loadUser() async {
    try {
      final service = ref.read(nodeSeekClientProvider);
      final uid = widget.uid;
      final results = uid == null
          ? await Future.wait([
              service.getUser(widget.username),
              service.getUserSummary(widget.username),
            ])
          : await Future.wait([
              service.getUserByUid(uid),
              service.getUserSummaryByUid(uid),
            ]);

      if (!mounted) return;
      final user = results[0] as User;
      setState(() {
        _user = user;
        _summary = results[1] as UserSummary;
        _error = null;
        _errorStack = null;
        _isFollowed = user.isFollowed ?? false;
        _isLoading = false;
      });
      _onTabChanged();
    } catch (e, s) {
      if (!mounted) return;
      setState(() {
        _error = e;
        _errorStack = s;
        _isLoading = false;
      });
    }
  }

  Future<void> _refreshProfile() async {
    final filter = _tabFilters[_tabController.index];
    await _loadUser();
    if (!mounted) return;
    if (filter == '4' || filter == '5') {
      await _loadActions(filter);
    }
  }

  Future<void> _toggleFollow() async {
    if (_user == null || _isFollowLoading) return;
    setState(() => _isFollowLoading = true);

    try {
      final service = ref.read(nodeSeekClientProvider);
      if (_isFollowed) {
        await service.unfollowUser(_user!.username);
      } else {
        await service.followUser(_user!.username);
      }
      if (mounted) {
        setState(() => _isFollowed = !_isFollowed);
      }
    } on DioException catch (_) {
      // 网络错误已由 ErrorInterceptor 处理
    } catch (e, s) {
      AppErrorHandler.handleUnexpected(e, s);
    } finally {
      if (mounted) setState(() => _isFollowLoading = false);
    }
  }

  Future<void> _toggleLocalBlock(bool currentlyBlocked) async {
    final username = _effectiveUsername;
    final notifier = ref.read(preferencesProvider.notifier);
    if (currentlyBlocked) {
      await notifier.removeBlockedUsername(username);
      if (mounted) {
        ToastService.showSuccess(
          _uxLabel('user_unblocked_success', '已取消屏蔽该用户'),
        );
      }
    } else {
      await notifier.addBlockedUsername(username);
      if (mounted) {
        ToastService.showSuccess(_uxLabel('user_blocked_success', '已本地屏蔽该用户'));
      }
    }
  }

  void _openUserSearch() {
    Navigator.push(
      context,
      InteractionPageRoute(
        builder: (_) => SearchPage(initialQuery: '@$_effectiveUsername'),
      ),
    );
  }

  void _shareUser() {
    final currentUser = ref.read(currentUserProvider).value;
    final currentUsername = currentUser?.username ?? '';
    final prefs = ref.read(preferencesProvider);
    final resolvedUid = _user?.id ?? widget.uid;
    final url = ShareUtils.buildShareUrl(
      path: (resolvedUid != null && resolvedUid > 0)
          ? '/space/$resolvedUid'
          : '/member?q=$_effectiveUsername',
      username: currentUsername,
      anonymousShare: prefs.anonymousShare,
    );
    SharePlus.instance.share(ShareParams(text: url));
  }

  void _openAboutTab() {
    _tabController.animateTo(_tabFilters.indexOf('about'));
  }

  void _openActivityTab(String filter) {
    final idx = _tabFilters.indexOf(filter);
    if (idx < 0) return;
    _tabController.animateTo(idx);
    if (!_actionsCache.containsKey(filter) && _loadingCache[filter] != true) {
      _loadActions(filter);
    }
  }

  void _openTopic({required int topicId, int? scrollToPostNumber}) {
    Navigator.of(context).push(
      InteractionPageRoute(
        builder: (_) => TopicDetailPage(
          topicId: topicId,
          scrollToPostNumber: scrollToPostNumber,
        ),
      ),
    );
  }

  /// 用户动作分页助手
  static final _actionsPaginationHelper = PaginationHelpers.forList<UserAction>(
    keyExtractor: (a) => '${a.topicId}_${a.postNumber}_${a.actionType}',
    expectedPageSize: 30,
  );

  Future<void> _loadActions(String filter, {bool loadMore = false}) async {
    if (_loadingCache[filter] == true && loadMore) return;

    setState(() {
      _loadingCache[filter] = true;
      if (!loadMore) _actionErrors.remove(filter);
    });

    try {
      final service = ref.read(nodeSeekClientProvider);
      final offset = loadMore ? (_actionsCache[filter]?.length ?? 0) : 0;
      final uid = widget.uid ?? (_user != null && _user!.id > 0 ? _user!.id : null);
      final response = uid == null
          ? await service.getUserActions(
              _effectiveUsername,
              filter: filter,
              offset: offset,
            )
          : await service.getUserActionsByUid(
              uid,
              filter: filter,
              offset: offset,
            );

      if (!mounted) return;
      setState(() {
        if (loadMore) {
          final currentState = PaginationState<UserAction>(
            items: _actionsCache[filter] ?? [],
          );
          final result = _actionsPaginationHelper.processLoadMore(
            currentState,
            PaginationResult(items: response.actions, expectedPageSize: 30),
          );
          _actionsCache[filter] = result.items;
          _hasMoreCache[filter] = result.hasMore;
        } else {
          final result = _actionsPaginationHelper.processRefresh(
            PaginationResult(items: response.actions, expectedPageSize: 30),
          );
          _actionsCache[filter] = result.items;
          _hasMoreCache[filter] = result.hasMore;
        }
        _loadingCache[filter] = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loadingCache[filter] = false;
        if (!loadMore) {
          _actionErrors[filter] = e;
        }
      });
    }
  }

  void _updatePinnedActionProgress(double progress) {
    if (_pendingPinnedActionProgress != null) {
      _pendingPinnedActionProgress = progress;
      return;
    }
    _pendingPinnedActionProgress = progress;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final latestProgress = _pendingPinnedActionProgress!;
      _pendingPinnedActionProgress = null;
      if (!mounted) return;
      final pinned = latestProgress >= (_actionsPinned ? 0.4 : 0.6);
      if (pinned == _actionsPinned) return;
      _actionsPinned = pinned;
      _pinnedActionProgress.animateTo(
        pinned ? 1 : 0,
        duration: const Duration(milliseconds: 240),
        curve: Curves.easeOutCubic,
      );
    });
  }

  Widget _constrainWide(Widget child) {
    if (Responsive.isMobile(context)) return child;
    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(
          maxWidth: Breakpoints.maxContentWidth,
        ),
        child: child,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final currentUser = ref.watch(currentUserProvider).value;
    final blockedSet = ref.watch(
      preferencesProvider.select(
        (p) => BlockedUserFilter.normalizedUsernames(p.blockedUsernames),
      ),
    );

    if (_isLoading) {
      return const UserProfileSkeleton();
    }

    if (_error != null || _user == null) {
      return Scaffold(
        appBar: AppBar(title: Text(widget.username)),
        body: ErrorView(
          error: _error ?? S.current.common_loadFailed,
          stackTrace: _errorStack,
          onRetry: () {
            setState(() {
              _isLoading = true;
              _error = null;
              _errorStack = null;
            });
            _loadUser();
          },
        ),
      );
    }

    final isOwnProfile =
        currentUser != null &&
        currentUser.username.toLowerCase() == _user!.username.toLowerCase();
    final isBlocked =
        !isOwnProfile &&
        BlockedUserFilter.isBlockedUsername(_user!.username, blockedSet);

    return LayoutBuilder(
      builder: (context, constraints) {
        final width = math.min(
          constraints.maxWidth,
          UserProfileWideLayout.maxWidth,
        );
        return PageBackdrop(
          child: Align(
            alignment: Alignment.topCenter,
            child: SizedBox(
              width: width,
              child: _buildProfileBody(
                theme,
                isOwnProfile: isOwnProfile,
                isBlocked: isBlocked,
                width: width,
              ),
            ),
          ),
        );
      },
    );
  }

  Widget _buildProfileBody(
    ThemeData theme, {
    required bool isOwnProfile,
    required bool isBlocked,
    required double width,
  }) {
    final topInset = MediaQuery.paddingOf(context).top;
    final pinnedHeaderHeight = topInset + kToolbarHeight + 48;
    final wide =
        width >= UserProfileWideLayout.minWidth &&
        width >= MediaQuery.textScalerOf(context).scale(14) * 60;
    final buttons = _buildProfileActionButtons(
      theme,
      isOwnProfile: isOwnProfile,
      isBlocked: isBlocked,
    );
    final actionHeight = math.max(
      44.0,
      MediaQuery.textScalerOf(context).scale(14) * 1.4 + 12,
    );

    return Scaffold(
      body: SafeArea(
        top: false,
        bottom: false,
        child: ScrollConfiguration(
          behavior: ScrollConfiguration.of(context).copyWith(
            scrollbars: false,
            overscroll: false,
            physics: const ClampingScrollPhysics(),
          ),
          child: M3eRefreshIndicator(
            displacement: 32,
            triggerDistance: 96,
            triggerMode: RefreshIndicatorTriggerMode.anywhere,
            onPullExtentChanged: (extent) => _pullExtent.value = extent * 2,
            indicatorBuilder: (context, indicator) => Positioned(
              top: topInset,
              left: 0,
              right: 0,
              child: IgnorePointer(
                child: AnimatedBuilder(
                  animation: Listenable.merge([_pullExtent, _scrollController]),
                  child: indicator,
                  builder: (context, child) {
                    final scroll = _scrollController.hasClients
                        ? _scrollController.offset
                        : 0.0;
                    return ClipRect(
                      child: SizedBox(
                        key: const ValueKey('profile-refresh-indicator'),
                        height: math.max(0, _pullExtent.value - scroll),
                        child: Stack(
                          clipBehavior: Clip.none,
                          children: [
                            Positioned(
                              top: -scroll,
                              left: 0,
                              right: 0,
                              height: _pullExtent.value,
                              child: Center(child: child),
                            ),
                          ],
                        ),
                      ),
                    );
                  },
                ),
              ),
            ),
            notificationPredicate: (notification) =>
                notification.metrics.axis == Axis.vertical,
            edgePredicate: (notification) =>
                notification.metrics.extentBefore == 0 &&
                (!_scrollController.hasClients ||
                    _scrollController.offset <= 0),
            onRefresh: _refreshProfile,
            child: ExtendedNestedScrollView(
              physics: const AlwaysScrollableScrollPhysics(
                parent: ClampingScrollPhysics(),
              ),
              controller: _scrollController,
              pinnedHeaderSliverHeightBuilder: () => pinnedHeaderHeight,
              onlyOneScrollInBody: true,
              headerSliverBuilder: (context, innerBoxIsScrolled) => [
                ValueListenableBuilder<double>(
                  valueListenable: _pullExtent,
                  builder: (context, extent, _) => SliverPersistentHeader(
                    pinned: true,
                    delegate: UserProfileHeaderDelegate(
                      context: context,
                      width: width,
                      header: _buildProfileHeader(theme, wide: wide),
                      toolbarBuilder: (opacity, shareCollapsed) =>
                          _buildProfileToolbar(
                            isOwnProfile: isOwnProfile,
                            isBlocked: isBlocked,
                            titleOpacity: opacity,
                            shareCollapsed: shareCollapsed,
                            width: width,
                          ),
                      topInset: topInset,
                      pullExtent: extent,
                    ),
                  ),
                ),
                SliverToBoxAdapter(
                  child: wide
                      ? const SizedBox.shrink()
                      : _buildProfileDetails(theme, isBlocked: isBlocked),
                ),
                SliverLayoutBuilder(
                  builder: (context, constraints) {
                    final progress = buttons.isEmpty
                        ? 0.0
                        : ((constraints.scrollOffset +
                                      constraints.overlap -
                                      actionHeight +
                                      12) /
                                  24)
                              .clamp(0.0, 1.0);
                    _updatePinnedActionProgress(progress);
                    final actions = buttons.isEmpty
                        ? const SizedBox.shrink()
                        : SizedBox(
                            key: const ValueKey('profile-primary-actions'),
                            height: actionHeight,
                            child: Row(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                for (
                                  var index = 0;
                                  index < buttons.length;
                                  index++
                                ) ...[
                                  if (index > 0) const SizedBox(width: 8),
                                  Expanded(child: buttons[index]),
                                ],
                              ],
                            ),
                          );
                    return SliverToBoxAdapter(
                      child: Padding(
                        padding: EdgeInsets.fromLTRB(
                          wide ? 0 : 16,
                          buttons.isEmpty ? 4 : 10,
                          16,
                          wide ? 20 : 8,
                        ),
                        child: wide
                            ? Row(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Expanded(
                                    child: _buildProfileDetails(
                                      theme,
                                      wide: true,
                                      isBlocked: isBlocked,
                                    ),
                                  ),
                                  if (buttons.isNotEmpty) ...[
                                    const SizedBox(width: 24),
                                    SizedBox(
                                      width:
                                          buttons.length * 124 +
                                          (buttons.length - 1) * 8,
                                      child: actions,
                                    ),
                                  ],
                                ],
                              )
                            : actions,
                      ),
                    );
                  },
                ),
                SliverPersistentHeader(
                  pinned: true,
                  delegate: _ProfileTabsDelegate(
                    child: _buildTabBar(theme, wide: wide),
                  ),
                ),
              ],
              body: DirectionalTabBarView(
                controller: _tabController,
                children: _buildTabViews(),
              ),
            ),
          ),
        ),
      ),
    );
  }

  List<Widget> _buildTabViews() {
    return _tabFilters.asMap().entries.map((entry) {
      final index = entry.key;
      final filter = entry.value;
      return ExtendedVisibilityDetector(
        uniqueKey: Key('tab_$index'),
        child: switch (filter) {
          'summary' => _buildSummaryTab(),
          'about' => _constrainWide(_buildProfileInformation()),
          _ => _constrainWide(_buildActionList(filter)),
        },
      );
    }).toList();
  }

  Widget _buildTabBar(ThemeData theme, {bool wide = false}) =>
      MenuTabBar<String>(
        controller: _tabController,
        showAllLabels: wide,
        items: [
          MenuTabItem(
            label: context.l10n.userProfile_tabSummary,
            icon: Symbols.bar_chart_rounded,
          ),
          MenuTabItem(
            label: context.l10n.userProfile_tabTopics,
            icon: Symbols.article_rounded,
          ),
          MenuTabItem(
            label: context.l10n.userProfile_tabReplies,
            icon: Symbols.chat_bubble_rounded,
          ),
          MenuTabItem(
            label: context.l10n.common_about,
            icon: Symbols.info_rounded,
          ),
        ],
      );

  UserProfileHeader _buildProfileHeader(ThemeData theme, {bool wide = false}) {
    final user = _user!;
    return UserProfileHeader(
      user: user,
      wide: wide,
      avatar: _buildTappableAvatar(
        radius: 40,
        borderColor: theme.colorScheme.surface,
        borderWidth: 3,
      ),
      trailing: IconButton.outlined(
        tooltip: context.l10n.userProfile_shareUser,
        onPressed: _shareUser,
        icon: const Icon(Symbols.share_rounded, size: 20),
      ),
      onBackground: () {
        final background = user.backgroundUrl;
        if (background?.isNotEmpty == true) {
          ImageViewerPage.open(
            context,
            background!,
            heroTag: 'user_cover_${user.username}',
            thumbnailUrl: background,
          );
        }
      },
    );
  }

  Widget _buildTappableAvatar({
    required double radius,
    required Color borderColor,
    required double borderWidth,
  }) {
    final user = _user!;
    final avatarUrl = user.getAvatarUrl(size: 144);
    final heroTag = 'user_avatar_${user.username}';
    return Container(
      decoration: ShapeDecoration(
        shape: CircleBorder(
          side: BorderSide(color: borderColor, width: borderWidth),
        ),
      ),
      child: HeroImage(
        heroTag: heroTag,
        onTap: () {
          if (avatarUrl.isEmpty) return;
          ImageViewerPage.open(
            context,
            user.getAvatarUrl(size: 360),
            heroTag: heroTag,
            thumbnailUrl: avatarUrl,
          );
        },
        child: SmartAvatar(
          imageUrl: avatarUrl.isNotEmpty ? avatarUrl : null,
          radius: radius,
          fallbackText: user.username,
          backgroundColor: Theme.of(context).colorScheme.secondaryContainer,
          foregroundColor: Theme.of(context).colorScheme.onSecondaryContainer,
        ),
      ),
    );
  }

  Widget _buildProfileToolbar({
    required bool isOwnProfile,
    required bool isBlocked,
    required double titleOpacity,
    required bool shareCollapsed,
    required double width,
  }) {
    final theme = Theme.of(context);
    final user = _user!;
    final canPinFollow = !isOwnProfile && user.canFollow == true;
    var actionWidth = 48.0;
    if (canPinFollow) {
      final direction = Directionality.of(context);
      final scaler = MediaQuery.textScalerOf(context);
      final labelStyle = theme.textTheme.labelLarge?.copyWith(
        fontWeight: FontWeight.w700,
      );
      for (final label in [
        context.l10n.userProfile_follow,
        context.l10n.userProfile_followed,
      ]) {
        final measuredWidth = ProfileTextMeasureCache.measure(
          text: label,
          style: labelStyle,
          maxWidth: double.infinity,
          textScaler: scaler,
          textDirection: direction,
          maxLines: 1,
        ).width;
        actionWidth = math.max(actionWidth, measuredWidth + 40);
      }
    }
    final iconOnly = actionWidth > width - 112;
    if (iconOnly) actionWidth = 48;

    return ValueListenableBuilder<double>(
      valueListenable: _pinnedActionProgress,
      builder: (context, progress, _) {
        final actionProgress = canPinFollow ? progress : 0.0;
        final searchOpacity = 1 - actionProgress;
        final pinnedOpacity = actionProgress;
        final actions = _buildHeaderActions(
          isOwnProfile: isOwnProfile,
          isBlocked: isBlocked,
          shareCollapsed: shareCollapsed,
          actionsCollapsed: _actionsPinned,
        );
        return AppBar(
          titleSpacing: 4,
          foregroundColor: theme.colorScheme.onSurface,
          title: GestureDetector(
            onTap: titleOpacity > 0.5
                ? () {
                    if (_scrollController.hasClients) {
                      _scrollController.animateTo(
                        0,
                        duration: const Duration(milliseconds: 280),
                        curve: Curves.easeOutCubic,
                      );
                    }
                  }
                : null,
            child: Opacity(
              opacity: titleOpacity,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    user.name?.isNotEmpty == true ? user.name! : user.username,
                    key: const ValueKey('profile-toolbar-name'),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.titleMedium?.copyWith(
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  if (_summary != null &&
                      MediaQuery.textScalerOf(context).scale(14) < 20)
                    Text(
                      'Lv.${user.trustLevel} · ${NumberUtils.formatCount(_summary!.topicCount)} ${context.l10n.userProfile_statsTopics} · ${NumberUtils.formatCount(_summary!.postCount)} ${context.l10n.userProfile_statsReplies}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.bodySmall,
                    ),
                ],
              ),
            ),
          ),
          forceMaterialTransparency: true,
          elevation: 0,
          scrolledUnderElevation: 0,
          actions: [
            SizedBox(
              width: actionWidth + 48,
              height: kToolbarHeight,
              child: Stack(
                alignment: Alignment.center,
                children: [
                  PositionedDirectional(
                    start: (actionWidth - 48) * (1 - actionProgress),
                    width: 48,
                    child: IgnorePointer(
                      ignoring: canPinFollow && _actionsPinned,
                      child: Opacity(
                        key: const ValueKey('profile-toolbar-search-opacity'),
                        opacity: searchOpacity,
                        child: Center(child: actions.first),
                      ),
                    ),
                  ),
                  if (canPinFollow)
                    PositionedDirectional(
                      start: 48,
                      width: actionWidth,
                      child: IgnorePointer(
                        ignoring: !_actionsPinned,
                        child: Opacity(
                          key: const ValueKey('profile-toolbar-action-opacity'),
                          opacity: pinnedOpacity,
                          child: Center(
                            child: Padding(
                              key: const ValueKey('profile-pinned-follow'),
                              padding: const EdgeInsets.symmetric(
                                horizontal: 4,
                              ),
                              child: _buildFollowButton(
                                compact: true,
                                iconOnly: iconOnly,
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  PositionedDirectional(
                    start: actionWidth * (1 - actionProgress),
                    width: 48,
                    child: Center(child: actions.last),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 4),
          ],
        );
      },
    );
  }

  List<Widget> _buildHeaderActions({
    required bool isOwnProfile,
    required bool isBlocked,
    required bool shareCollapsed,
    required bool actionsCollapsed,
  }) {
    final theme = Theme.of(context);
    return <Widget>[
      IconButton(
        icon: const Icon(Symbols.search_rounded),
        onPressed: _openUserSearch,
        tooltip: context.l10n.common_search,
      ),
      SwipeDismissiblePopupMenuButton<String>(
        key: const ValueKey('profile-more-menu'),
        tooltip: context.l10n.common_more,
        icon: const Icon(Symbols.more_vert_rounded),
        onSelected: (value) {
          switch (value) {
            case 'search':
              _openUserSearch();
            case 'share':
              _shareUser();
            case 'about':
              _openAboutTab();
            case 'toggle_block':
              _toggleLocalBlock(isBlocked);
          }
        },
        itemBuilder: (context) => [
          if (actionsCollapsed && !isOwnProfile && _user?.canFollow == true)
            _profileMenuItem(
              'search',
              Symbols.search_rounded,
              context.l10n.common_search,
            ),
          if (shareCollapsed)
            _profileMenuItem(
              'share',
              Symbols.share_rounded,
              context.l10n.userProfile_shareUser,
            ),
          _profileMenuItem(
            'about',
            Symbols.info_rounded,
            context.l10n.common_about,
          ),
          if (!isOwnProfile) ...[
            const PopupMenuDivider(),
            PopupMenuItem<String>(
              value: 'toggle_block',
              child: Row(
                children: [
                  Icon(
                    isBlocked
                        ? Symbols.check_circle_rounded
                        : Symbols.block_rounded,
                    size: 20,
                    color: isBlocked
                        ? theme.colorScheme.primary
                        : theme.colorScheme.error,
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Text(
                      isBlocked
                          ? _uxLabel('unblock_user', '取消屏蔽')
                          : _uxLabel('block_user', '屏蔽用户'),
                      style: TextStyle(
                        color: isBlocked
                            ? theme.colorScheme.primary
                            : theme.colorScheme.error,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ],
      ),
    ];
  }

  PopupMenuItem<String> _profileMenuItem(
    String value,
    IconData icon,
    String label,
  ) => PopupMenuItem<String>(
    value: value,
    child: Row(
      children: [
        Icon(icon, size: 20),
        const SizedBox(width: 12),
        Expanded(child: Text(label)),
      ],
    ),
  );

  List<Widget> _buildProfileActionButtons(
    ThemeData theme, {
    required bool isOwnProfile,
    required bool isBlocked,
  }) {
    final user = _user!;
    final style = OutlinedButton.styleFrom(
      foregroundColor: theme.colorScheme.onSurface,
      textStyle: theme.textTheme.labelLarge?.copyWith(
        fontWeight: FontWeight.w700,
      ),
      padding: const EdgeInsets.symmetric(horizontal: 16),
      side: BorderSide(color: theme.colorScheme.outlineVariant),
      minimumSize: const Size(0, 40),
      visualDensity: VisualDensity.standard,
      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
    );
    return [
      if (!isOwnProfile && user.canFollow == true) _buildFollowButton(),
      if (!isOwnProfile && isBlocked)
        OutlinedButton.icon(
          style: style.copyWith(
            foregroundColor: WidgetStatePropertyAll(theme.colorScheme.error),
            side: WidgetStatePropertyAll(
              BorderSide(
                color: theme.colorScheme.error.withValues(alpha: 0.45),
              ),
            ),
          ),
          onPressed: () => _toggleLocalBlock(true),
          icon: const Icon(Symbols.block_rounded, size: 18),
          label: Text(
            _uxLabel('unblock_user', '取消屏蔽'),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
        ),
    ];
  }

  Widget _buildFollowButton({bool compact = false, bool iconOnly = false}) {
    final theme = Theme.of(context);
    final label = _isFollowLoading
        ? const LoadingSpinner(size: 16)
        : iconOnly
        ? Tooltip(
            message: _isFollowed
                ? context.l10n.userProfile_followed
                : context.l10n.userProfile_follow,
            child: Icon(
              _isFollowed
                  ? Symbols.how_to_reg_rounded
                  : Symbols.person_add_rounded,
              size: 18,
            ),
          )
        : Text(
            _isFollowed
                ? context.l10n.userProfile_followed
                : context.l10n.userProfile_follow,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          );
    final padding = EdgeInsets.symmetric(
      horizontal: iconOnly
          ? 8
          : compact
          ? 16
          : 20,
    );
    return _isFollowed
        ? OutlinedButton(
            style: OutlinedButton.styleFrom(
              padding: padding,
              minimumSize: Size(compact ? 72 : 0, 40),
              visualDensity: VisualDensity.standard,
              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
              foregroundColor: theme.colorScheme.onSurface,
              textStyle: theme.textTheme.labelLarge?.copyWith(
                fontWeight: FontWeight.w700,
              ),
              side: BorderSide(color: theme.colorScheme.outlineVariant),
            ),
            onPressed: _isFollowLoading ? null : _toggleFollow,
            child: label,
          )
        : FilledButton(
            style: FilledButton.styleFrom(
              padding: padding,
              minimumSize: Size(compact ? 72 : 0, 40),
              visualDensity: VisualDensity.standard,
              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
              backgroundColor: theme.colorScheme.onSurface,
              foregroundColor: theme.colorScheme.surface,
              textStyle: theme.textTheme.labelLarge?.copyWith(
                fontWeight: FontWeight.w700,
              ),
            ),
            onPressed: _isFollowLoading ? null : _toggleFollow,
            child: label,
          );
  }

  Widget _buildProfileDetails(
    ThemeData theme, {
    bool wide = false,
    required bool isBlocked,
  }) {
    final user = _user!;
    return UserProfileDetails(
      user: user,
      summary: _summary,
      showUsername: !wide,
      isBlocked: isBlocked,
      statusIcon: user.status?.emoji?.isNotEmpty == true
          ? _buildStatusEmoji(user.status!)
          : null,
      onAbout: _openAboutTab,
      onFollowing: () => Navigator.of(context).push(
        InteractionPageRoute(
          builder: (_) =>
              FollowListPage(username: user.username, isFollowing: true),
        ),
      ),
      onFollowers: () => Navigator.of(context).push(
        InteractionPageRoute(
          builder: (_) =>
              FollowListPage(username: user.username, isFollowing: false),
        ),
      ),
      restriction: user.isSuspended || user.isSilenced
          ? Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (user.isSuspended)
                  _buildRestrictionBanner(
                    icon: Symbols.block_rounded,
                    label: user.isSuspendedForever
                        ? context.l10n.userProfile_suspendedBannerForever
                        : context.l10n.userProfile_suspendedBannerUntil(
                            TimeUtils.formatFullDate(user.suspendedTill),
                          ),
                    reason: user.suspendReason,
                    color: theme.colorScheme.error,
                    reasonColor: theme.colorScheme.onSurfaceVariant,
                  ),
                if (user.isSuspended && user.isSilenced)
                  const SizedBox(height: 8),
                if (user.isSilenced)
                  _buildRestrictionBanner(
                    icon: Symbols.mic_off_rounded,
                    label: user.isSilencedForever
                        ? context.l10n.userProfile_silencedBannerForever
                        : context.l10n.userProfile_silencedBannerUntil(
                            TimeUtils.formatFullDate(user.silencedTill),
                          ),
                    reason: user.silenceReason,
                    color: context.appColors.orangeAccent,
                    reasonColor: theme.colorScheme.onSurfaceVariant,
                  ),
              ],
            )
          : null,
    );
  }

  Widget _buildRestrictionBanner({
    required IconData icon,
    required String label,
    required String? reason,
    required Color color,
    Color? reasonColor,
  }) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: ShapeDecoration(
        color: color.withValues(alpha: 0.12),
        shape: RoundedSuperellipseBorder(
          borderRadius: context.shapes.borderRadius(10),
          side: BorderSide(color: color.withValues(alpha: 0.3)),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(icon, size: 16, color: color),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  label,
                  style: TextStyle(
                    color: color,
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            ],
          ),
          if (reason != null && reason.isNotEmpty) ...[
            const SizedBox(height: 6),
            Text(
              reason,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                color: reasonColor ?? Theme.of(context).colorScheme.onSurface,
                fontSize: 12,
                height: 1.4,
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildStatusEmoji(UserStatus status) {
    final emoji = status.emoji;
    if (emoji == null || emoji.isEmpty) return const SizedBox.shrink();
    final isEmojiName =
        emoji.contains(RegExp(r'[a-zA-Z0-9_]')) &&
        !emoji.contains(RegExp(r'[^\x00-\x7F]'));
    if (isEmojiName) {
      final cleanName = emoji.replaceAll(':', '');
      final emojiUrl = EmojiHandler().getEmojiUrl(cleanName);
      return Image(
        image: emojiImageProvider(emojiUrl),
        width: 18,
        height: 18,
        fit: BoxFit.contain,
        errorBuilder: (_, _, _) => const SizedBox.shrink(),
      );
    }
    return Text(emoji, style: const TextStyle(fontSize: 16));
  }

  // ==================== 概况 Tab ====================

  Widget _buildSummaryTab() {
    if (_summary == null) {
      return const SingleChildScrollView(child: UserSummaryStatsSkeleton());
    }

    final theme = Theme.of(context);
    final summary = _summary!;

    return ListView(
      key: PageStorageKey('user_${_effectiveUsername}_summary'),
      physics: const AlwaysScrollableScrollPhysics(),
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
      children: [
        _buildSummaryStats(summary),
        const SizedBox(height: 20),
        _buildSummarySections([
          if (summary.topics.isNotEmpty)
            Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                _buildSectionHeader(
                  theme,
                  Symbols.article_rounded,
                  context.l10n.userProfile_topTopics,
                  onTap: () => _openActivityTab('4'),
                ),
                const SizedBox(height: 8),
                SegmentedCardGroup(
                  children: [
                    for (final topic in summary.topics)
                      _buildSummaryTopicItem(theme, topic),
                  ],
                ),
                const SizedBox(height: 20),
              ],
            ),
          if (summary.replies.isNotEmpty)
            Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                _buildSectionHeader(
                  theme,
                  Symbols.chat_bubble_rounded,
                  context.l10n.userProfile_topReplies,
                  onTap: () => _openActivityTab('5'),
                ),
                const SizedBox(height: 8),
                SegmentedCardGroup(
                  children: [
                    for (final reply in summary.replies)
                      _buildSummaryReplyItem(theme, reply),
                  ],
                ),
                const SizedBox(height: 20),
              ],
            ),
          if (summary.links.isNotEmpty)
            Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                _buildSectionHeader(
                  theme,
                  Symbols.link_rounded,
                  context.l10n.userProfile_topLinks,
                ),
                const SizedBox(height: 8),
                SegmentedCardGroup(
                  children: [
                    for (final link in summary.links)
                      _buildSummaryLinkItem(theme, link),
                  ],
                ),
                const SizedBox(height: 20),
              ],
            ),
          if (summary.mostRepliedToUsers.isNotEmpty)
            Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                _buildSectionHeader(
                  theme,
                  Symbols.reply_rounded,
                  context.l10n.userProfile_mostRepliedTo,
                ),
                const SizedBox(height: 8),
                _buildUserChips(theme, summary.mostRepliedToUsers),
                const SizedBox(height: 20),
              ],
            ),
          if (summary.mostLikedByUsers.isNotEmpty)
            Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                _buildSectionHeader(
                  theme,
                  Symbols.favorite_rounded,
                  context.l10n.userProfile_mostLikedBy,
                ),
                const SizedBox(height: 8),
                _buildUserChips(theme, summary.mostLikedByUsers),
                const SizedBox(height: 20),
              ],
            ),
          if (summary.mostLikedUsers.isNotEmpty)
            Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                _buildSectionHeader(
                  theme,
                  Symbols.thumb_up_rounded,
                  context.l10n.userProfile_mostLiked,
                ),
                const SizedBox(height: 8),
                _buildUserChips(theme, summary.mostLikedUsers),
                const SizedBox(height: 20),
              ],
            ),
          if (summary.topCategories.isNotEmpty)
            Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                _buildSectionHeader(
                  theme,
                  Symbols.category_rounded,
                  context.l10n.userProfile_topCategories,
                ),
                const SizedBox(height: 8),
                SegmentedCardGroup(
                  children: [
                    for (final cat in summary.topCategories)
                      _buildSummaryCategoryItem(theme, cat),
                  ],
                ),
                const SizedBox(height: 20),
              ],
            ),
        ]),
      ],
    );
  }

  Widget _buildSummaryStats(UserSummary summary) {
    final user = _user!;
    final metrics =
        <({int value, String label, IconData icon, String? targetTab})>[
          (
            value: summary.topicCount,
            label: context.l10n.feedSocialUx_userCardTopics,
            icon: Symbols.article_rounded,
            targetTab: '4',
          ),
          (
            value: summary.postCount,
            label: context.l10n.feedSocialUx_userCardComments,
            icon: Symbols.chat_bubble_rounded,
            targetTab: '5',
          ),
          (
            value: user.gamificationScore ?? summary.likesReceived,
            label: context.l10n.feedSocialUx_userCardChickens,
            icon: Symbols.restaurant_menu_rounded,
            targetTab: null,
          ),
          (
            value: summary.daysVisited,
            label: context.l10n.feedSocialUx_userCardDaysJoined,
            icon: Symbols.timer_rounded,
            targetTab: null,
          ),
        ];

    final theme = Theme.of(context);
    return LayoutBuilder(
      builder: (context, constraints) {
        final available =
            constraints.maxWidth / MediaQuery.textScalerOf(context).scale(14);
        final columns = available >= 52
            ? 4
            : available >= 14
            ? 2
            : 1;
        return SegmentedCardGroup(
          color: PageBackgroundScope.contentColor(
            context,
            theme.cardTheme.color ?? theme.colorScheme.surfaceContainerLow,
          ),
          children: [
            for (var row = 0; row < metrics.length; row += columns)
              IntrinsicHeight(
                child: Row(
                  children: [
                    for (
                      var index = row;
                      index < math.min(row + columns, metrics.length);
                      index++
                    ) ...[
                      if (index > row)
                        VerticalDivider(
                          width: 1,
                          indent: 16,
                          endIndent: 16,
                          color: theme.colorScheme.outlineVariant.withValues(
                            alpha: 0.5,
                          ),
                        ),
                      Expanded(
                        child: InkWell(
                          onTap: metrics[index].targetTab != null
                              ? () => _openActivityTab(
                                  metrics[index].targetTab!,
                                )
                              : null,
                          child: Padding(
                            padding: const EdgeInsets.all(16),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Row(
                                  children: [
                                    Icon(
                                      metrics[index].icon,
                                      size: 18,
                                      color: context.emphasis.accent,
                                    ),
                                    const Spacer(),
                                    if (metrics[index].targetTab != null)
                                      Icon(
                                        Symbols.chevron_right_rounded,
                                        size: 16,
                                        color:
                                            theme.colorScheme.onSurfaceVariant,
                                      ),
                                  ],
                                ),
                                const SizedBox(height: 10),
                                Tooltip(
                                  message: '${metrics[index].value}',
                                  child: Text(
                                    NumberUtils.formatCount(
                                      metrics[index].value,
                                    ),
                                    style: theme.textTheme.headlineSmall
                                        ?.copyWith(fontWeight: FontWeight.w700),
                                  ),
                                ),
                                const SizedBox(height: 2),
                                Text(
                                  metrics[index].label,
                                  style: theme.textTheme.bodySmall?.copyWith(
                                    color: theme.colorScheme.onSurfaceVariant,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
          ],
        );
      },
    );
  }

  Widget _buildSummarySections(List<Widget> sections) => LayoutBuilder(
    builder: (context, constraints) {
      final wide =
          constraints.maxWidth >= UserProfileWideLayout.minWidth &&
          constraints.maxWidth >=
              MediaQuery.textScalerOf(context).scale(14) * 60;
      if (!wide) {
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: sections,
        );
      }
      return Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          for (var column = 0; column < 2; column++) ...[
            if (column > 0) const SizedBox(width: 24),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  for (var index = column; index < sections.length; index += 2)
                    sections[index],
                ],
              ),
            ),
          ],
        ],
      );
    },
  );

  Widget _buildSectionHeader(
    ThemeData theme,
    IconData icon,
    String title, {
    VoidCallback? onTap,
  }) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        children: [
          Icon(icon, size: 18, color: context.emphasis.accent),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              title,
              style: theme.textTheme.titleSmall?.copyWith(
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
          if (onTap != null)
            TextButton(
              onPressed: onTap,
              child: Text(context.l10n.common_viewAll),
            ),
        ],
      ),
    );
  }

  Widget _buildSummaryTopicItem(ThemeData theme, SummaryTopic topic) {
    return Material(
      color: Colors.transparent,
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: () => _openTopic(topicId: topic.id),
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Row(
            children: [
              Expanded(
                child: EmojiText(
                  topic.title,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.bodyMedium?.copyWith(
                    fontWeight: FontWeight.w500,
                  ),
                ),
              ),
              if (topic.likeCount > 0) ...[
                const SizedBox(width: 8),
                Icon(
                  Symbols.favorite_rounded,
                  size: 14,
                  color: theme.colorScheme.outline,
                ),
                const SizedBox(width: 2),
                Text(
                  '${topic.likeCount}',
                  style: theme.textTheme.labelSmall?.copyWith(
                    color: theme.colorScheme.outline,
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildSummaryReplyItem(ThemeData theme, SummaryReply reply) {
    final topic = reply.topic;
    final targetTopicId = topic?.id ?? reply.topicId;

    return Material(
      color: Colors.transparent,
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: targetTopicId != null
            ? () => _openTopic(
                topicId: targetTopicId,
                scrollToPostNumber: reply.postNumber,
              )
            : null,
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Row(
            children: [
              Expanded(
                child: EmojiText(
                  topic?.title ??
                      context.l10n.userProfile_topicHash(
                        targetTopicId.toString(),
                      ),
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.bodyMedium?.copyWith(
                    fontWeight: FontWeight.w500,
                  ),
                ),
              ),
              if (reply.likeCount > 0) ...[
                const SizedBox(width: 8),
                Icon(
                  Symbols.favorite_rounded,
                  size: 14,
                  color: theme.colorScheme.outline,
                ),
                const SizedBox(width: 2),
                Text(
                  '${reply.likeCount}',
                  style: theme.textTheme.labelSmall?.copyWith(
                    color: theme.colorScheme.outline,
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildSummaryLinkItem(ThemeData theme, SummaryLink link) {
    return Material(
      color: Colors.transparent,
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: () {
          if (link.topic != null) {
            _openTopic(
              topicId: link.topic!.id,
              scrollToPostNumber: link.postNumber,
            );
          } else {
            launchUrl(Uri.parse(link.url));
          }
        },
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Row(
            children: [
              Icon(
                Symbols.open_in_new_rounded,
                size: 16,
                color: theme.colorScheme.outline,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    EmojiText(
                      link.title ?? link.url,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.bodyMedium?.copyWith(
                        fontWeight: FontWeight.w500,
                        color: theme.colorScheme.primary,
                      ),
                    ),
                    if (link.topic != null) ...[
                      const SizedBox(height: 2),
                      Text(
                        link.topic!.title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.labelSmall?.copyWith(
                          color: theme.colorScheme.outline,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              if (link.clicks > 0) ...[
                const SizedBox(width: 8),
                Text(
                  context.l10n.userProfile_linkClicks(link.clicks),
                  style: theme.textTheme.labelSmall?.copyWith(
                    color: theme.colorScheme.outline,
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildUserChips(ThemeData theme, List<SummaryUserWithCount> users) {
    return Wrap(
      spacing: 8,
      runSpacing: 8,
      children: users
          .map(
            (user) => InkWell(
              onTap: () => Navigator.push(
                context,
                InteractionPageRoute(
                  builder: (_) => UserProfilePage(
                    username: user.username,
                    uid: user.id > 0 ? user.id : null,
                  ),
                ),
              ),
              customBorder: RoundedSuperellipseBorder(
                borderRadius: context.shapes.borderRadius(20),
              ),
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                decoration: ShapeDecoration(
                  color: theme.colorScheme.surfaceContainerLow,
                  shape: RoundedSuperellipseBorder(
                    borderRadius: context.shapes.borderRadius(20),
                  ),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    SmartAvatar(
                      imageUrl: user.getAvatarUrl(size: 48),
                      radius: 12,
                      fallbackText: user.username,
                    ),
                    const SizedBox(width: 6),
                    Text(
                      user.name?.isNotEmpty == true
                          ? user.name!
                          : user.username,
                      style: theme.textTheme.bodySmall?.copyWith(
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                    const SizedBox(width: 4),
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 6,
                        vertical: 1,
                      ),
                      decoration: ShapeDecoration(
                        color: theme.colorScheme.primaryContainer,
                        shape: RoundedSuperellipseBorder(
                          borderRadius: context.shapes.borderRadius(10),
                        ),
                      ),
                      child: Text(
                        '${user.count}',
                        style: theme.textTheme.labelSmall?.copyWith(
                          color: theme.colorScheme.onPrimaryContainer,
                          fontWeight: FontWeight.w600,
                          fontSize: 10,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          )
          .toList(),
    );
  }

  Widget _buildSummaryCategoryItem(ThemeData theme, SummaryCategory cat) {
    final hex = cat.color?.replaceAll('#', '');
    final color = (hex != null && hex.length == 6)
        ? Color(int.tryParse('FF$hex', radix: 16) ?? theme.colorScheme.primary.toARGB32())
        : theme.colorScheme.primary;

    return Padding(
      padding: const EdgeInsets.all(16),
      child: Row(
        children: [
          Container(
            width: 12,
            height: 12,
            decoration: ShapeDecoration(
              color: color,
              shape: RoundedSuperellipseBorder(
                borderRadius: context.shapes.borderRadius(3),
              ),
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  cat.name,
                  style: theme.textTheme.bodyMedium?.copyWith(
                    fontWeight: FontWeight.w500,
                  ),
                ),
                const SizedBox(height: 4),
                Wrap(
                  spacing: 12,
                  runSpacing: 4,
                  children: [
                    Text(
                      context.l10n.userProfile_catTopicCount(cat.topicCount),
                      style: theme.textTheme.labelSmall?.copyWith(
                        color: theme.colorScheme.onSurfaceVariant,
                      ),
                    ),
                    Text(
                      context.l10n.userProfile_catPostCount(cat.postCount),
                      style: theme.textTheme.labelSmall?.copyWith(
                        color: theme.colorScheme.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  // ==================== 主题帖 / 评论 Tab ====================

  Widget _buildActionList(String filter) {
    final actions = _actionsCache[filter];
    final isLoading = _loadingCache[filter] == true;
    final hasMore = _hasMoreCache[filter] ?? true;

    if (_actionErrors.containsKey(filter) && actions == null) {
      return ErrorView(
        error: _actionErrors[filter]!,
        onRetry: () => _loadActions(filter),
      );
    }

    if (actions == null) {
      return const UserActionListSkeleton();
    }

    if (actions.isEmpty) {
      return ListView(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.all(24),
        children: [
          AppEmptyState(
            icon: const Icon(Symbols.inbox_rounded),
            title: context.l10n.userProfile_noContent,
          ),
        ],
      );
    }

    return NotificationListener<ScrollNotification>(
      onNotification: (notification) {
        if (notification.metrics.axis == Axis.vertical &&
            notification.metrics.pixels >=
                notification.metrics.maxScrollExtent - 200 &&
            hasMore &&
            !isLoading) {
          _loadActions(filter, loadMore: true);
        }
        return false;
      },
      child: LayoutBuilder(
        builder: (context, constraints) {
          final compact = constraints.maxWidth < Breakpoints.mobile;
          return ListView.builder(
            key: PageStorageKey('user_${_effectiveUsername}_$filter'),
            physics: const AlwaysScrollableScrollPhysics(),
            padding: EdgeInsets.symmetric(
              horizontal: compact ? 0 : 16,
              vertical: 12,
            ),
            itemCount: actions.length + 1,
            itemBuilder: (context, index) {
              if (index == actions.length) {
                return Padding(
                  padding: const EdgeInsets.symmetric(vertical: 20),
                  child: Center(
                    child: isLoading
                        ? const LoadingSpinner(size: 24)
                        : Text(
                            hasMore
                                ? context.l10n.common_loading
                                : context.l10n.common_noMore,
                            style: Theme.of(context).textTheme.bodySmall
                                ?.copyWith(
                                  color: Theme.of(
                                    context,
                                  ).colorScheme.onSurfaceVariant,
                                ),
                          ),
                  ),
                );
              }
              return _buildActionItem(
                actions[index],
                index: index,
                count: actions.length,
                compact: compact,
              );
            },
          );
        },
      ),
    );
  }

  Widget _buildActionItem(
    UserAction action, {
    required int index,
    required int count,
    required bool compact,
  }) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final cleanExcerpt = action.excerpt
        ?.replaceAll(RegExp(r'<[^>]*>'), ' ')
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();
    final isReply = action.actionType == UserActionType.reply;
    final baseColor = compact
        ? Colors.transparent
        : PageBackgroundScope.contentColor(
            context,
            theme.cardTheme.color ?? scheme.surfaceContainerLow,
          );
    final borderRadius = SegmentedCardItem.borderRadiusOf(
      context,
      index: index,
      count: count,
      outerRadius: compact ? 0 : 20,
    );

    final content = InkWell(
      borderRadius: borderRadius,
      onTap: () => _openTopic(
        topicId: action.topicId,
        scrollToPostNumber: action.postNumber,
      ),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(
                  _getActionIcon(action.actionType),
                  size: 16,
                  color: context.emphasis.accent,
                ),
                const SizedBox(width: 6),
                Text(
                  _getActionLabel(action.actionType),
                  style: theme.textTheme.labelMedium?.copyWith(
                    color: context.emphasis.accent,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                if (action.postNumber != null && action.postNumber! > 1) ...[
                  const SizedBox(width: 6),
                  Text(
                    '#${action.postNumber}',
                    style: theme.textTheme.labelSmall?.copyWith(
                      color: scheme.onSurfaceVariant,
                    ),
                  ),
                ],
                const Spacer(),
                if (action.actingAt != null)
                  RelativeTimeText(
                    dateTime: action.actingAt,
                    style: theme.textTheme.labelSmall?.copyWith(
                      color: scheme.onSurfaceVariant,
                    ),
                  ),
              ],
            ),
            const SizedBox(height: 10),
            EmojiText(
              action.title,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.titleSmall?.copyWith(
                fontWeight: FontWeight.w600,
                height: 1.35,
              ),
            ),
            if (cleanExcerpt != null && cleanExcerpt.isNotEmpty) ...[
              const SizedBox(height: 10),
              Container(
                width: double.infinity,
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 10,
                ),
                decoration: ShapeDecoration(
                  color: isReply
                      ? scheme.surfaceContainerHighest.withValues(alpha: 0.42)
                      : Colors.transparent,
                  shape: RoundedSuperellipseBorder(
                    borderRadius: context.shapes.borderRadius(10),
                    side: isReply
                        ? BorderSide.none
                        : BorderSide(
                            color: scheme.outlineVariant.withValues(alpha: 0.4),
                            width: 0.6,
                          ),
                  ),
                ),
                child: Text(
                  cleanExcerpt,
                  maxLines: 3,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: scheme.onSurfaceVariant,
                    height: 1.48,
                  ),
                ),
              ),
            ],
          ],
        ),
      ),
    );

    final item = SegmentedCardItem(
      index: index,
      count: count,
      gap: 4,
      outerRadius: compact ? 0 : 20,
      color: baseColor,
      child: content,
    );

    final style = SegmentedCardStyle.of(context);
    if (compact && style.mode != SegmentedCardMode.flat) {
      return SegmentedCardStyleScope(
        style: style.copyWith(mode: SegmentedCardMode.flat),
        child: item,
      );
    }
    return item;
  }

  IconData _getActionIcon(int? type) {
    switch (type) {
      case UserActionType.like:
      case UserActionType.wasLiked:
        return Symbols.favorite_rounded;
      case UserActionType.newTopic:
        return Symbols.article_rounded;
      case UserActionType.reply:
        return Symbols.chat_bubble_rounded;
      default:
        return Symbols.history_rounded;
    }
  }

  String _getActionLabel(int? type) {
    switch (type) {
      case UserActionType.like:
        return S.current.userProfile_actionLike;
      case UserActionType.wasLiked:
        return S.current.userProfile_actionLiked;
      case UserActionType.newTopic:
        return S.current.userProfile_actionCreatedTopic;
      case UserActionType.reply:
        return S.current.userProfile_actionReplied;
      default:
        return S.current.userProfile_actionDefault;
    }
  }

  // ==================== 关于 Tab ====================

  Widget _buildProfileInformation() {
    final user = _user!;
    final theme = Theme.of(context);
    final hasAny =
        (user.bio?.isNotEmpty == true) ||
        (user.location?.isNotEmpty == true) ||
        (user.website?.isNotEmpty == true) ||
        user.createdAt != null ||
        user.lastSeenAt != null ||
        user.lastPostedAt != null ||
        user.isSuspended ||
        user.isSilenced;

    if (!hasAny) {
      return ListView(
        key: PageStorageKey('user_${_effectiveUsername}_about'),
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.all(24),
        children: [
          AppEmptyState(
            icon: const Icon(Symbols.info_rounded),
            title: context.l10n.userProfile_noBio,
          ),
        ],
      );
    }

    return ListView(
      key: PageStorageKey('user_${_effectiveUsername}_about'),
      physics: const AlwaysScrollableScrollPhysics(),
      padding: const EdgeInsets.all(20),
      children: [
        if (user.isSuspended)
          _buildRestrictionSection(
            theme,
            icon: Symbols.block_rounded,
            title: context.l10n.userProfile_suspendedStatus,
            label: user.isSuspendedForever
                ? context.l10n.userProfile_permanentlySuspended
                : context.l10n.userProfile_suspendedUntil(
                    TimeUtils.formatFullDate(user.suspendedTill),
                  ),
            reason: user.suspendReason,
            color: theme.colorScheme.error,
          ),
        if (user.isSilenced)
          _buildRestrictionSection(
            theme,
            icon: Symbols.mic_off_rounded,
            title: context.l10n.userProfile_silencedStatus,
            label: user.isSilencedForever
                ? context.l10n.userProfile_permanentlySilenced
                : context.l10n.userProfile_silencedUntil(
                    TimeUtils.formatFullDate(user.silencedTill),
                  ),
            reason: user.silenceReason,
            color: context.appColors.orangeAccent,
          ),
        if (user.bio?.isNotEmpty == true) ...[
          Text(
            context.l10n.userProfile_bio,
            style: theme.textTheme.titleSmall?.copyWith(
              fontWeight: FontWeight.w600,
            ),
          ),
          const SizedBox(height: 12),
          HtmlContent(
            html: user.bio!,
            textStyle: theme.textTheme.bodyLarge?.copyWith(height: 1.6),
          ),
          const SizedBox(height: 24),
        ],
        if (user.location?.isNotEmpty == true)
          _buildInfoRow(
            context,
            Symbols.location_on_rounded,
            context.l10n.userProfile_location,
            user.location!,
          ),
        if (user.website?.isNotEmpty == true)
          _buildInfoRow(
            context,
            Symbols.link_rounded,
            context.l10n.userProfile_website,
            user.websiteName ?? user.website!,
            isLink: true,
            url: user.website,
          ),
        if (user.createdAt != null)
          _buildInfoRow(
            context,
            Symbols.calendar_today_rounded,
            context.l10n.userProfile_joinDate,
            TimeUtils.formatFullDate(user.createdAt),
          ),
        if (user.lastSeenAt != null)
          _buildInfoRow(
            context,
            Symbols.schedule_rounded,
            context.l10n.userProfile_tabActivity,
            TimeUtils.formatFullDate(user.lastSeenAt),
          ),
      ],
    );
  }

  Widget _buildRestrictionSection(
    ThemeData theme, {
    required IconData icon,
    required String title,
    required String label,
    required String? reason,
    required Color color,
  }) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 24),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            title,
            style: theme.textTheme.titleSmall?.copyWith(
              color: color,
              fontWeight: FontWeight.w600,
            ),
          ),
          const SizedBox(height: 12),
          Container(
            width: double.infinity,
            padding: const EdgeInsets.all(12),
            decoration: ShapeDecoration(
              color: color.withValues(alpha: 0.08),
              shape: RoundedSuperellipseBorder(
                borderRadius: context.shapes.borderRadius(12),
                side: BorderSide(color: color.withValues(alpha: 0.2)),
              ),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Icon(icon, size: 18, color: color),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        label,
                        style: theme.textTheme.bodyMedium?.copyWith(
                          color: color,
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                    ),
                  ],
                ),
                if (reason != null && reason.isNotEmpty) ...[
                  const SizedBox(height: 8),
                  Text(
                    reason,
                    style: theme.textTheme.bodyMedium?.copyWith(
                      color: theme.colorScheme.onSurfaceVariant,
                      height: 1.5,
                    ),
                  ),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildInfoRow(
    BuildContext context,
    IconData icon,
    String label,
    String value, {
    String? url,
    bool isLink = false,
  }) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.only(bottom: 16),
      child: InkWell(
        onTap: isLink && url != null ? () => launchUrl(Uri.parse(url)) : null,
        customBorder: RoundedSuperellipseBorder(
          borderRadius: context.shapes.borderRadius(8),
        ),
        child: Row(
          children: [
            Container(
              padding: const EdgeInsets.all(8),
              decoration: ShapeDecoration(
                color: theme.colorScheme.surfaceContainerHighest.withValues(
                  alpha: 0.5,
                ),
                shape: RoundedSuperellipseBorder(
                  borderRadius: context.shapes.borderRadius(8),
                ),
              ),
              child: Icon(
                icon,
                size: 20,
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
            const SizedBox(width: 16),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    label,
                    style: theme.textTheme.labelSmall?.copyWith(
                      color: theme.colorScheme.outline,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    value,
                    style: theme.textTheme.bodyMedium?.copyWith(
                      color: isLink
                          ? theme.colorScheme.primary
                          : theme.colorScheme.onSurface,
                      decoration: isLink ? TextDecoration.underline : null,
                      decorationColor: theme.colorScheme.primary.withValues(
                        alpha: 0.3,
                      ),
                    ),
                  ),
                ],
              ),
            ),
            if (isLink)
              Icon(
                Symbols.open_in_new_rounded,
                size: 16,
                color: theme.colorScheme.outline.withValues(alpha: 0.5),
              ),
          ],
        ),
      ),
    );
  }
}

class _ProfileTabsDelegate extends SliverPersistentHeaderDelegate {
  const _ProfileTabsDelegate({required this.child});

  final Widget child;

  @override
  double get minExtent => 48;

  @override
  double get maxExtent => 48;

  @override
  Widget build(
    BuildContext context,
    double shrinkOffset,
    bool overlapsContent,
  ) => PageBackdrop(child: child);

  @override
  bool shouldRebuild(_ProfileTabsDelegate oldDelegate) =>
      child != oldDelegate.child;
}
