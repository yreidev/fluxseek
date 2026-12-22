import 'dart:async';

import 'package:ai_model_manager/ai_model_manager.dart';
import 'package:app_icons/app_icons.dart';
import 'package:common_ui/common_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:m3e_ui/m3e_ui.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../constants.dart';
import '../l10n/s.dart';
import '../models/download_item.dart';
import '../navigation/nav_action_bus.dart';
import '../providers/app_state_refresher.dart';
import '../providers/download_provider.dart';
import '../providers/nodeseek_providers.dart';
import '../providers/pinned_categories_provider.dart';
import '../providers/shortcut_provider.dart';
import '../services/browser_tabs.dart';
import '../services/log/log_writer.dart';
import '../theme/app_colors.dart';
import '../utils/dialog_utils.dart';
import '../utils/number_utils.dart';
import '../utils/platform_utils.dart';
import '../utils/responsive.dart';
import '../widgets/common/loading_dialog.dart';
import '../widgets/common/notification_icon_button.dart';
import '../widgets/common/smart_avatar.dart';
import '../widgets/common/spotlight_overlay.dart';
import '../widgets/layout/master_detail_layout.dart';
import '../widgets/profile_stats_card.dart';
import 'bookmarks_page.dart';
import 'download_list_page.dart';
import 'drafts_page.dart';
import 'export_history_page.dart';
import 'invite_links_page.dart';
import 'login_page.dart';
import 'my_browser_page.dart';
import 'my_topics_page.dart';
import 'profile_stats_edit_page.dart';
import 'settings_page.dart';
import 'topic_detail_page/topic_detail_page.dart';
import 'user_profile_page.dart';
import 'web_history_page.dart';
import 'webview_page.dart';

/// 个人页面
class ProfilePage extends ConsumerStatefulWidget {
  final bool isActive;
  const ProfilePage({super.key, this.isActive = false});

  @override
  ConsumerState<ProfilePage> createState() => _ProfilePageState();
}

class _ProfilePageState extends ConsumerState<ProfilePage> {
  late ScrollController _scrollController;
  late ScrollController _rightScrollController;
  bool _showTitle = false;
  bool _isRefreshing = false;

  final GlobalKey<M3eRefreshIndicatorState> _mobileRefreshKey =
      GlobalKey<M3eRefreshIndicatorState>();
  final GlobalKey<M3eRefreshIndicatorState> _rightRefreshKey =
      GlobalKey<M3eRefreshIndicatorState>();

  // 统计卡片引导
  static const String _guideKey = 'profile_stats_card_guide_shown';
  final GlobalKey _statsCardKey = GlobalKey();
  bool _guideShown = false;

  @override
  void initState() {
    super.initState();
    _scrollController = ScrollController();
    _scrollController.addListener(_onScroll);
    _rightScrollController = ScrollController();
    if (PlatformUtils.isDesktop) {
      masterRefreshNotifier.addListener(_onDesktopRefreshSignal);
    }
  }

  void _onDesktopRefreshSignal() {
    if (!mounted || !widget.isActive) return;
    _mobileRefreshKey.currentState?.show();
    _rightRefreshKey.currentState?.show();
  }

  @override
  void didUpdateWidget(ProfilePage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.isActive && !oldWidget.isActive && !_guideShown) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _tryShowStatsGuide();
      });
    }
  }

  /// 刷新页面数据。
  ///
  /// [showAppBarIndicator] 为 false 时不点亮 AppBar 的刷新指示，
  /// 避免下拉刷新时同屏出现双 loading。
  Future<void> _refreshData({bool showAppBarIndicator = true}) async {
    if (!mounted) return;
    if (showAppBarIndicator) setState(() => _isRefreshing = true);
    try {
      await Future.wait([
        ref.read(currentUserProvider.notifier).refreshSilently(force: true),
        ref.read(userSummaryProvider.notifier).refresh(),
      ]);
    } finally {
      if (mounted && showAppBarIndicator) {
        setState(() => _isRefreshing = false);
      }
    }
  }

  @override
  void dispose() {
    if (PlatformUtils.isDesktop) {
      masterRefreshNotifier.removeListener(_onDesktopRefreshSignal);
    }
    SpotlightOverlay.dismiss();
    _scrollController.dispose();
    _rightScrollController.dispose();
    super.dispose();
  }

  /// 统计卡片引导：页面可见且卡片已渲染时触发（仅一次）
  Future<void> _tryShowStatsGuide() async {
    if (_guideShown) return;
    if (!widget.isActive) return;

    final renderObj =
        _statsCardKey.currentContext?.findRenderObject() as RenderBox?;
    if (renderObj == null || !renderObj.hasSize) return;

    _guideShown = true;

    final prefs = await SharedPreferences.getInstance();
    if (prefs.getBool(_guideKey) == true) return;
    await prefs.setBool(_guideKey, true);

    if (!mounted) return;
    SpotlightOverlay.show(
      context,
      targetKey: _statsCardKey,
      message: S.current.profileStats_guideMessage,
    );
  }

  void _onScroll() {
    if (!_scrollController.hasClients) return;

    _publishProfileScrollProgress();

    // 双栏模式下头像始终可见，无需标题动画
    if (MasterDetailLayout.canShowBothPanesFor(context)) {
      if (_showTitle) setState(() => _showTitle = false);
      return;
    }

    final show = _scrollController.offset > 80;
    if (show != _showTitle) {
      setState(() => _showTitle = show);
    }
  }

  void _publishProfileScrollProgress() {
    final raw = _scrollController.offset;
    final progress = raw < 0 ? 0.0 : raw;
    final current = ref.read(navScrollProgressProvider(NavEntryIds.profile));
    final atZero = progress == 0 && current != 0;
    final crossed =
        (progress >= navScrollIconThreshold) !=
        (current >= navScrollIconThreshold);
    if (!atZero && !crossed && (progress - current).abs() < 4.0) return;
    ref.read(navScrollProgressProvider(NavEntryIds.profile).notifier).state =
        progress;
  }

  Future<void> _goToLogin() async {
    final container = ProviderScope.containerOf(context, listen: false);
    final result = await Navigator.of(
      context,
    ).push<bool>(InteractionPageRoute(builder: (_) => const LoginPage()));
    if (result != true) return;

    await WidgetsBinding.instance.endOfFrame;
    if (!mounted) return;

    final loading = LoadingDialog.show(
      context,
      message: S.current.profile_loadingData,
    );
    try {
      AppStateRefresher.refreshAll(ref);
      await Future.wait([
        container.read(currentUserProvider.future),
        container.read(userSummaryProvider.future),
      ]).timeout(const Duration(seconds: 10));
    } catch (_) {
      // 超时或错误时继续
    } finally {
      loading.hide();
    }
  }

  Future<void> _logout() async {
    final confirmed = await showAppDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(context.l10n.profile_confirmLogout),
        content: Text(context.l10n.profile_logoutContent),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: Text(context.l10n.common_cancel),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: Text(context.l10n.common_exit),
          ),
        ],
      ),
    );

    if (confirmed != true || !mounted) return;

    final container = ProviderScope.containerOf(context, listen: false);
    final loading = LoadingDialog.show(
      context,
      message: context.l10n.profile_loggingOut,
    );

    try {
      LogWriter.instance.write({
        'timestamp': DateTime.now().toIso8601String(),
        'level': 'info',
        'type': 'lifecycle',
        'event': 'logout_active',
        'message': '用户主动退出登录',
      });

      await container.read(nodeSeekClientProvider).logout(callApi: true);
      _resetForLogoutWithContainer(container);
    } finally {
      loading.hide();
    }
  }

  void _resetForLogoutWithContainer(ProviderContainer container) {
    container.read(currentUserProvider.notifier).clearCache();
    container.read(userSummaryProvider.notifier).clearCache();

    container.invalidate(currentUserProvider);
    container.invalidate(categoriesProvider);
    container.invalidate(userSummaryProvider);
    container.invalidate(notificationListProvider);
    container.invalidate(tagsProvider);
    container.invalidate(canTagTopicsProvider);
    final activeSlugs = container.read(activeCategorySlugsProvider);
    for (final slug in activeSlugs) {
      container.invalidate(categoryTopicsProvider(slug));
    }
    container.invalidate(browsingHistoryProvider);
    container.invalidate(bookmarksProvider);
    container.invalidate(myTopicsProvider);
    container.invalidate(notificationCountStateProvider);

    container
        .read(topicFilterProvider.notifier)
        .setFilter(TopicListFilter.latest);
    container
        .read(topicSortOrderProvider.notifier)
        .setOrder(TopicSortOrder.defaultOrder);
    container.read(topicSortAscendingProvider.notifier).setAscending(false);
    final pinnedIds = container.read(pinnedCategoriesProvider);
    container.read(tabTagsProvider(null).notifier).state = [];
    for (final id in pinnedIds) {
      container.read(tabTagsProvider(id).notifier).state = [];
    }
    container.read(activeCategorySlugsProvider.notifier).reset();
  }

  Future<void> _openProfileEdit() async {
    final username = ref.read(currentUserProvider).value?.username;
    if (username != null && username.isNotEmpty) {
      await WebViewPage.open(
        context,
        '${AppConstants.baseUrl}/setting',
        title: context.l10n.profile_editProfile,
      );

      // 返回后静默刷新数据
      if (mounted) {
        ref.read(currentUserProvider.notifier).refreshSilently().ignore();
        ref.read(userSummaryProvider.notifier).refresh();
      }
    }
  }

  void _openSettings() {
    Navigator.push(
      context,
      InteractionPageRoute(builder: (_) => const SettingsPage()),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final userState = ref.watch(currentUserProvider);
    final isLoggedIn = userState.value != null;
    final user = userState.value;
    final displayName = user?.name ?? user?.username ?? '';

    final isOffline =
        userState.hasError && userState.hasValue && userState.value != null;
    final showWideLayout = MasterDetailLayout.canShowBothPanesFor(context);

    // 监听底栏派发的快捷动作（仅活跃 tab 响应）
    ref.listen(navActionBusProvider, (_, event) {
      if (event == null) return;
      if (event.targetId != NavEntryIds.profile) return;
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
          _refreshData();
          ref.resetNavScrollProgress(NavEntryIds.profile);
          break;
      }
    });

    return Scaffold(
      appBar: AppBar(
        title: !showWideLayout && _showTitle && displayName.isNotEmpty
            ? GestureDetector(
                onTap: () {
                  _scrollController.animateTo(
                    0,
                    duration: const Duration(milliseconds: 300),
                    curve: Curves.easeOut,
                  );
                },
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    SmartAvatar(
                      imageUrl: user?.getAvatarUrl(),
                      radius: 14,
                      fallbackText: displayName,
                    ),
                    const SizedBox(width: 8),
                    Text(
                      displayName,
                      style: const TextStyle(
                        fontWeight: FontWeight.w600,
                        fontSize: 16,
                      ),
                    ),
                  ],
                ),
              )
            : null,
        centerTitle: false,
        actions: isLoggedIn
            ? [
                // 状态指示（固定占位，避免后方图标闪烁）
                AnimatedSwitcher(
                  duration: const Duration(milliseconds: 200),
                  child: _isRefreshing
                      ? const SizedBox(
                          key: ValueKey('refreshing'),
                          width: 48,
                          height: 48,
                          child: Center(child: LoadingSpinner(size: 18)),
                        )
                      : isOffline
                      ? SizedBox(
                          key: ValueKey('offline'),
                          width: 48,
                          height: 48,
                          child: Icon(
                            Symbols.cloud_off_rounded,
                            color: theme.colorScheme.outline,
                          ),
                        )
                      : const SizedBox(key: ValueKey('idle'), width: 0),
                ),
                IconButton(
                  icon: const Icon(Symbols.manage_accounts_rounded),
                  tooltip: context.l10n.profile_editProfile,
                  onPressed: _openProfileEdit,
                ),
                // 侧栏模式下通知角标已在侧栏头像上显示
                if (!Responsive.showNavigationRail(context))
                  const Padding(
                    padding: EdgeInsets.only(right: 8.0),
                    child: NotificationIconButton(),
                  ),
              ]
            : null,
      ),
      body: showWideLayout
          ? MasterDetailLayout(
              masterWidth: 360,
              master: _buildLeftPanel(theme),
              emptyDetail: _buildRightPanel(theme),
            )
          : _buildMobileBody(theme),
    );
  }

  /// 手机端：单列布局
  Widget _buildMobileBody(ThemeData theme) {
    final userState = ref.watch(currentUserProvider);
    final isLoggedIn = userState.value != null;
    final isLoadingInitial = userState.isLoading && !userState.hasValue;
    final hasError = userState.hasError && !userState.hasValue;
    final errorMessage = userState.error?.toString() ?? '';

    return M3eRefreshIndicator(
      key: _mobileRefreshKey,
      onRefresh: () => _refreshData(showAppBarIndicator: false),
      child: ListView(
        controller: _scrollController,
        // 底部让出 extendBody 注入的底栏高度
        padding: EdgeInsets.only(
          left: 16,
          right: 16,
          top: 12,
          bottom: 12 + MediaQuery.paddingOf(context).bottom,
        ),
        children: [
          const _ProfileHeader(),
          const SizedBox(height: 24),

          if (isLoadingInitial)
            const Center(
              child: Padding(
                padding: EdgeInsets.all(64),
                child: LoadingSpinner(),
              ),
            )
          else if (hasError)
            _buildError(theme, errorMessage)
          else if (isLoggedIn)
            _buildStatsCardWithGuide(),

          if (isLoggedIn) ...[
            _buildContentCard(theme),
            const SizedBox(height: 24),
            _buildCommunityCard(theme),
            const SizedBox(height: 24),
          ],

          _buildSystemAndToolsCard(theme),
          const SizedBox(height: 32),
          _buildAuthButton(theme, isLoggedIn),
          const SizedBox(height: 48),
        ],
      ),
    );
  }

  /// 左面板：资料卡 + 统计 + 快捷入口 + 登录/退出按钮固定底部
  Widget _buildLeftPanel(ThemeData theme) {
    final userState = ref.watch(currentUserProvider);
    final isLoggedIn = userState.value != null;
    final isLoadingInitial = userState.isLoading && !userState.hasValue;
    final hasError = userState.hasError && !userState.hasValue;
    final errorMessage = userState.error?.toString() ?? '';

    return Column(
      children: [
        Expanded(
          child: SingleChildScrollView(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
            child: Column(
              children: [
                const _ProfileHeader(),
                const SizedBox(height: 24),

                if (isLoadingInitial)
                  const Center(
                    child: Padding(
                      padding: EdgeInsets.all(64),
                      child: LoadingSpinner(),
                    ),
                  )
                else if (hasError)
                  _buildError(theme, errorMessage)
                else if (isLoggedIn)
                  _buildStatsCardWithGuide(),

                if (isLoggedIn) ...[
                  _buildContentCard(theme),
                  const SizedBox(height: 24),
                ],
              ],
            ),
          ),
        ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
          child: _buildAuthButton(theme, isLoggedIn),
        ),
      ],
    );
  }

  /// 右面板：功能菜单卡片
  Widget _buildRightPanel(ThemeData theme) {
    final userState = ref.watch(currentUserProvider);
    final isLoggedIn = userState.value != null;

    return M3eRefreshIndicator(
      key: _rightRefreshKey,
      onRefresh: () => _refreshData(showAppBarIndicator: false),
      child: ListView(
        controller: _rightScrollController,
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
        children: [
          if (isLoggedIn) ...[
            _buildCommunityCard(theme),
            const SizedBox(height: 24),
          ],
          _buildSystemAndToolsCard(theme),
          const SizedBox(height: 48),
        ],
      ),
    );
  }

  Widget _buildError(ThemeData theme, String error) {
    return Card(
      color: theme.colorScheme.errorContainer.withValues(alpha: 0.3),
      shape: RoundedSuperellipseBorder(
        borderRadius: context.shapes.borderRadius(20),
      ),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Row(
          children: [
            Icon(Symbols.error_rounded, color: theme.colorScheme.error),
            const SizedBox(width: 12),
            Expanded(
              child: Text(
                '${context.l10n.common_loadFailed}: $error',
                style: theme.textTheme.bodySmall,
              ),
            ),
            TextButton(
              onPressed: () => ref.invalidate(currentUserProvider),
              child: Text(context.l10n.common_retry),
            ),
          ],
        ),
      ),
    );
  }

  /// 统计卡片 + 引导触发
  Widget _buildStatsCardWithGuide() {
    return Column(
      children: [
        ProfileStatsCard(
          statsCardKey: _statsCardKey,
          onEdit: () => Navigator.push(
            context,
            InteractionPageRoute(builder: (_) => const ProfileStatsEditPage()),
          ),
        ),
        const SizedBox(height: 24),
      ],
    );
  }

  /// 4 列快捷内容网格卡片（我的主题 / 我的收藏 / 草稿箱 / 网页历史）
  Widget _buildContentCard(ThemeData theme) {
    final actions = [
      (
        icon: Symbols.article_rounded,
        iconColor: context.appColors.blue,
        title: context.l10n.profile_myTopics,
        onTap: () => Navigator.push(
          context,
          InteractionPageRoute(builder: (_) => const MyTopicsPage()),
        ),
      ),
      (
        icon: Symbols.bookmark_rounded,
        iconColor: context.appColors.orange,
        title: context.l10n.profile_myBookmarks,
        onTap: () => Navigator.push(
          context,
          InteractionPageRoute(builder: (_) => const BookmarksPage()),
        ),
      ),
      (
        icon: Symbols.drafts_rounded,
        iconColor: context.appColors.teal,
        title: context.l10n.profileQuick_drafts,
        onTap: () => Navigator.push(
          context,
          InteractionPageRoute(builder: (_) => const DraftsPage()),
        ),
      ),
      (
        icon: Symbols.history_rounded,
        iconColor: context.appColors.purple,
        title: context.l10n.myBrowser_history,
        onTap: () => Navigator.push(
          context,
          InteractionPageRoute(
            builder: (_) => const WebHistoryPage(isActive: false),
          ),
        ),
      ),
    ];

    return Card(
      color: PageBackgroundScope.contentColor(
        context,
        theme.cardTheme.color ?? theme.colorScheme.surfaceContainerLow,
      ),
      shape: RoundedSuperellipseBorder(
        borderRadius: context.shapes.borderRadius(20),
      ),
      clipBehavior: Clip.antiAlias,
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: LayoutBuilder(
          builder: (context, constraints) {
            const spacing = 8.0;
            final columns = constraints.maxWidth < 220
                ? 1
                : constraints.maxWidth < 300
                ? 2
                : 4;
            final itemWidth =
                (constraints.maxWidth - spacing * (columns - 1)) / columns;

            return Wrap(
              spacing: spacing,
              runSpacing: spacing,
              children: [
                for (final action in actions)
                  SizedBox(
                    width: itemWidth,
                    child: _buildCompactActionItem(
                      theme,
                      action.icon,
                      action.iconColor,
                      action.title,
                      action.onTap,
                    ),
                  ),
              ],
            );
          },
        ),
      ),
    );
  }

  Widget _buildCompactActionItem(
    ThemeData theme,
    IconData icon,
    Color iconColor,
    String title,
    VoidCallback onTap,
  ) {
    return InkWell(
      onTap: onTap,
      customBorder: RoundedSuperellipseBorder(
        borderRadius: context.shapes.borderRadius(12),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
        child: SizedBox(
          width: double.infinity,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                padding: const EdgeInsets.all(10),
                decoration: ShapeDecoration(
                  color: iconColor.withValues(alpha: 0.1),
                  shape: RoundedSuperellipseBorder(
                    borderRadius: context.shapes.borderRadius(12),
                  ),
                ),
                child: Icon(icon, color: iconColor, size: 22),
              ),
              const SizedBox(height: 6),
              Text(
                title,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                textAlign: TextAlign.center,
                style: theme.textTheme.labelMedium?.copyWith(
                  fontWeight: FontWeight.w500,
                  fontSize: 12,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  /// 社区 / 账号分段卡片组
  Widget _buildCommunityCard(ThemeData theme) {
    return SegmentedCardGroup(
      children: [
        _buildOptionTile(
          icon: Symbols.link_rounded,
          iconColor: context.appColors.cyan,
          title: context.l10n.profile_inviteLinks,
          onTap: () => Navigator.push(
            context,
            InteractionPageRoute(builder: (_) => const InviteLinksPage()),
          ),
        ),
        _buildOptionTile(
          icon: Symbols.history_edu_rounded,
          iconColor: context.appColors.pink,
          title: context.l10n.profileQuick_exportHistory,
          onTap: () => Navigator.push(
            context,
            InteractionPageRoute(builder: (_) => const ExportHistoryPage()),
          ),
        ),
      ],
    );
  }

  /// 工具与系统分段卡片组
  Widget _buildSystemAndToolsCard(ThemeData theme) {
    final activeDownloads = ref.watch(
      downloadProvider.select(
        (items) => items
            .where((item) => item.status == DownloadItemStatus.downloading)
            .length,
      ),
    );
    return SegmentedCardGroup(
      children: [
        ListenableBuilder(
          listenable: BrowserTabsController.instance,
          builder: (context, _) {
            final tabCount = BrowserTabsController.instance.tabCount;
            return _buildOptionTile(
              icon: Symbols.language_rounded,
              iconColor: context.appColors.blue,
              title: context.l10n.profileQuick_myBrowser,
              status: tabCount > 0 ? '$tabCount' : null,
              onTap: () => Navigator.push(
                context,
                InteractionPageRoute(builder: (_) => const MyBrowserPage()),
              ),
            );
          },
        ),
        _buildOptionTile(
          icon: Symbols.download_rounded,
          iconColor: context.appColors.teal,
          title: context.l10n.profileQuick_downloads,
          status: activeDownloads > 0
              ? '${context.l10n.myBrowser_downloading} ($activeDownloads)'
              : null,
          onTap: () => Navigator.push(
            context,
            InteractionPageRoute(builder: (_) => const DownloadListPage()),
          ),
        ),
        _buildOptionTile(
          icon: Symbols.smart_toy_rounded,
          iconColor: context.appColors.cyan,
          title: context.l10n.profile_aiModelService,
          onTap: () => Navigator.push(
            context,
            InteractionPageRoute(
              builder: (_) => AiProvidersPage(
                onOpenSession: (ctx, topicId, sessionId) {
                  Navigator.push(
                    ctx,
                    InteractionPageRoute(
                      builder: (_) => TopicDetailPage(
                        topicId: topicId,
                        autoOpenAiChat: true,
                        initialSessionId: sessionId,
                      ),
                    ),
                  );
                },
              ),
            ),
          ),
        ),
        _buildOptionTile(
          icon: Symbols.settings_rounded,
          iconColor: context.appColors.blueGrey,
          title: context.l10n.profile_settings,
          onTap: _openSettings,
        ),
      ],
    );
  }

  Widget _buildOptionTile({
    required IconData icon,
    Color? iconColor,
    required String title,
    String? subtitle,
    String? status,
    required VoidCallback onTap,
  }) {
    final theme = Theme.of(context);
    final finalIconColor = iconColor ?? theme.colorScheme.primary;

    return InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 16),
        child: Row(
          children: [
            Container(
              padding: const EdgeInsets.all(8),
              decoration: ShapeDecoration(
                color: finalIconColor.withValues(alpha: 0.1),
                shape: RoundedSuperellipseBorder(
                  borderRadius: context.shapes.borderRadius(10),
                ),
              ),
              child: Icon(icon, color: finalIconColor, size: 20),
            ),
            const SizedBox(width: 16),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    style: theme.textTheme.bodyMedium?.copyWith(
                      fontSize: 15,
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                  if (subtitle != null)
                    Text(
                      subtitle,
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: theme.colorScheme.onSurfaceVariant,
                      ),
                    ),
                ],
              ),
            ),
            if (status != null)
              Flexible(
                child: Padding(
                  padding: const EdgeInsetsDirectional.only(end: 8),
                  child: Text(
                    status,
                    textAlign: TextAlign.end,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.labelMedium?.copyWith(
                      color: context.emphasis.accent,
                    ),
                  ),
                ),
              ),
            Icon(
              Symbols.chevron_right_rounded,
              color: theme.colorScheme.outline.withValues(alpha: 0.4),
              size: 20,
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildAuthButton(ThemeData theme, bool isLoggedIn) {
    if (isLoggedIn) {
      return Center(
        child: TextButton.icon(
          onPressed: _logout,
          icon: Icon(
            Symbols.logout_rounded,
            size: 18,
            color: theme.colorScheme.error.withValues(alpha: 0.8),
          ),
          label: Text(
            context.l10n.profile_logoutCurrentAccount,
            style: TextStyle(
              color: theme.colorScheme.error.withValues(alpha: 0.8),
              fontWeight: FontWeight.w500,
            ),
          ),
          style: TextButton.styleFrom(
            padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 12),
            backgroundColor: theme.colorScheme.errorContainer.withValues(
              alpha: 0.1,
            ),
            shape: RoundedSuperellipseBorder(
              borderRadius: context.shapes.borderRadius(20),
            ),
          ),
        ),
      );
    } else {
      return Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16),
        child: FilledButton.icon(
          onPressed: _goToLogin,
          icon: const Icon(Symbols.login_rounded, size: 20),
          label: Text(
            context.l10n.profile_loginNodeSeek,
            style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 16),
          ),
          style: FilledButton.styleFrom(
            minimumSize: const Size(double.infinity, 52),
            padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 16),
            shape: RoundedSuperellipseBorder(
              borderRadius: context.shapes.borderRadius(16),
            ),
          ),
        ),
      );
    }
  }
}

class _ProfileHeader extends ConsumerWidget {
  const _ProfileHeader();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final userId = ref.watch(
      currentUserProvider.select((value) => value.value?.id),
    );
    final username = ref.watch(
      currentUserProvider.select((value) => value.value?.username),
    );
    final isLoggedIn = ref.watch(
      currentUserProvider.select((value) => value.value != null),
    );
    final canNavigate =
        username != null && username.isNotEmpty && userId != null && userId > 0;

    return GestureDetector(
      onTap: canNavigate
          ? () => Navigator.push(
              context,
              InteractionPageRoute(
                builder: (_) =>
                    UserProfilePage(username: username, uid: userId),
              ),
            )
          : null,
      behavior: HitTestBehavior.opaque,
      child: Row(
        children: [
          _ProfileAvatarSection(userId: userId, isLoggedIn: isLoggedIn),
          const SizedBox(width: 16),
          const Expanded(child: _ProfileInfoSection()),
          if (isLoggedIn) ...[
            const SizedBox(width: 4),
            Icon(
              Symbols.chevron_right_rounded,
              size: 16,
              color: Theme.of(context).colorScheme.onSurfaceVariant,
            ),
          ],
        ],
      ),
    );
  }
}

class _ProfileAvatarSection extends ConsumerWidget {
  final int? userId;
  final bool isLoggedIn;

  const _ProfileAvatarSection({required this.userId, required this.isLoggedIn});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final avatarUrl = ref.watch(
      currentUserProvider.select((value) => value.value?.getAvatarUrl() ?? ''),
    );

    return _ProfileAvatar(
      key: ValueKey('profile-avatar-$userId'),
      avatarUrl: avatarUrl,
      isLoggedIn: isLoggedIn,
    );
  }
}

class _ProfileInfoSection extends ConsumerWidget {
  const _ProfileInfoSection();

  static String _plainBio(String? raw) {
    if (raw == null || raw.isEmpty) return '';
    return raw
        .replaceAll(RegExp(r'<[^>]*>'), ' ')
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final name = ref.watch(
      currentUserProvider.select((value) => value.value?.name),
    );
    final username = ref.watch(
      currentUserProvider.select((value) => value.value?.username),
    );
    final rank = ref.watch(
      currentUserProvider.select((value) => value.value?.trustLevel ?? 0),
    );
    final coin = ref.watch(
      currentUserProvider.select((value) => value.value?.gamificationScore),
    );
    final bioText = _plainBio(
      ref.watch(
        currentUserProvider.select(
          (value) => value.value?.bioRaw ?? value.value?.bio,
        ),
      ),
    );
    final isLoggedIn = ref.watch(
      currentUserProvider.select((value) => value.value != null),
    );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Flexible(
              child: Text(
                name?.trim().isNotEmpty == true
                    ? name!
                    : username ??
                          (isLoggedIn
                              ? context.l10n.common_loading
                              : context.l10n.profile_notLoggedIn),
                style: theme.textTheme.headlineSmall?.copyWith(
                  fontWeight: FontWeight.w600,
                  fontSize: 22,
                ),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ),
            if (isLoggedIn && rank > 0) ...[
              const SizedBox(width: 8),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 2),
                decoration: ShapeDecoration(
                  color: theme.colorScheme.secondaryContainer,
                  shape: RoundedSuperellipseBorder(
                    borderRadius: context.shapes.borderRadius(4),
                  ),
                ),
                child: Text(
                  'Lv.$rank',
                  key: const ValueKey('my-profile-level'),
                  style: theme.textTheme.labelSmall?.copyWith(
                    color: theme.colorScheme.onSecondaryContainer,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            ],
            if (isLoggedIn && coin != null) ...[
              const SizedBox(width: 6),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                decoration: ShapeDecoration(
                  color: context.appColors.orange.withValues(alpha: 0.12),
                  shape: RoundedSuperellipseBorder(
                    borderRadius: context.shapes.borderRadius(4),
                  ),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      Symbols.toll_rounded,
                      size: 12,
                      color: context.appColors.orange,
                    ),
                    const SizedBox(width: 3),
                    Text(
                      NumberUtils.formatCount(coin),
                      style: theme.textTheme.labelSmall?.copyWith(
                        color: context.appColors.orange,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ],
        ),
        if (isLoggedIn) ...[
          const SizedBox(height: 4),
          Text(
            '@${username ?? ''}',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: theme.textTheme.bodyMedium?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
          if (bioText.isNotEmpty) ...[
            const SizedBox(height: 4),
            Text(
              bioText,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
          ],
        ] else ...[
          const SizedBox(height: 4),
          Text(
            context.l10n.profile_loginForMore,
            style: theme.textTheme.bodyMedium?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
        ],
      ],
    );
  }
}

/// 独立的头像组件，使用 AutomaticKeepAliveClientMixin 避免重建
class _ProfileAvatar extends StatefulWidget {
  final String avatarUrl;
  final bool isLoggedIn;

  const _ProfileAvatar({
    super.key,
    required this.avatarUrl,
    required this.isLoggedIn,
  });

  @override
  State<_ProfileAvatar> createState() => _ProfileAvatarState();
}

class _ProfileAvatarState extends State<_ProfileAvatar>
    with AutomaticKeepAliveClientMixin {
  Widget? _cachedAvatar;
  String _cachedSignature = '';

  @override
  bool get wantKeepAlive => true;

  String _buildCacheSignature() => '${widget.avatarUrl}_${widget.isLoggedIn}';

  @override
  void didUpdateWidget(_ProfileAvatar oldWidget) {
    super.didUpdateWidget(oldWidget);
    final newSignature = _buildCacheSignature();
    if (newSignature != _cachedSignature) {
      _cachedAvatar = null;
    }
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);

    final signature = _buildCacheSignature();
    if (_cachedAvatar != null && signature == _cachedSignature) {
      return _cachedAvatar!;
    }
    _cachedSignature = signature;

    final theme = Theme.of(context);

    _cachedAvatar = SmartAvatar(
      imageUrl: widget.avatarUrl.isNotEmpty ? widget.avatarUrl : null,
      radius: 36,
      fallbackText: widget.isLoggedIn ? null : '',
      backgroundColor: theme.colorScheme.surfaceContainerHighest,
      border: Border.all(
        color: theme.colorScheme.surfaceContainerHighest,
        width: 1,
      ),
    );

    return _cachedAvatar!;
  }
}
