import 'package:ai_model_manager/ai_model_manager.dart';
import 'package:app_icons/app_icons.dart';
import 'package:common_ui/common_ui.dart';
import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/scheduler.dart';
import '../../services/app_error_handler.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:scroll_to_index/scroll_to_index.dart';
import 'package:share_plus/share_plus.dart';
import '../../l10n/s.dart';
import '../../constants.dart';
import '../../theme/app_colors.dart';
import '../../utils/blocked_user_filter.dart';
import '../../utils/html_text_mapper.dart';
import '../../utils/html_to_markdown.dart';
import '../../utils/code_selection_context.dart';
import '../../utils/link_launcher.dart';
import '../../utils/quote_builder.dart';
import 'package:uuid/uuid.dart';
import 'dart:async';
import 'dart:math' as math;
import '../../models/draft.dart';
import '../../models/topic.dart';
import '../../utils/responsive.dart';
import '../../utils/share_utils.dart';
import '../../providers/preferences_provider.dart';
import '../../providers/theme_provider.dart';
import '../../providers/web_history_provider.dart';
import '../reading_settings_page.dart';
import '../../providers/selected_topic_provider.dart';
import '../../providers/nodeseek_providers.dart';
import '../../providers/pinned_categories_provider.dart';
import '../../services/nodeseek/node_seek_client.dart';
import '../../services/screen_track.dart';
import '../../services/toast_service.dart';
import '../../services/log/log_writer.dart';
import '../../services/navigation/app_route_observer.dart';
import '../../widgets/content/lazy_load_scope.dart';
import '../../widgets/post/post_item/segmented_long_post.dart';
import '../../widgets/post/post_item_skeleton.dart';
import '../../widgets/post/post_replies_sheet.dart';
import '../../widgets/post/reply_sheet.dart';
import '../../widgets/topic/topic_progress.dart';
import '../../widgets/common/app_bottom_sheet.dart' show AppBottomSheet;
import '../../widgets/common/emoji_text.dart';
import '../../widgets/common/error_view.dart';
import '../../widgets/content/html_content/chunked/chunked_html_content.dart';
import '../../widgets/content/html_content/html_content_widget.dart';
import 'controllers/topic_detail_controller.dart';
import 'widgets/inline_quick_reply_sheet.dart';
import 'widgets/pure_reading_page.dart';
import 'widgets/topic_bottom_bar.dart';
import 'widgets/topic_bottom_menu_layer.dart';
import 'widgets/topic_detail_overlay.dart';
import 'widgets/topic_docked_composer.dart';
import 'widgets/topic_jump_history.dart';
import 'widgets/topic_post_list.dart';
import 'widgets/topic_detail_header.dart';
import 'widgets/topic_reading_rail.dart';
import 'widgets/topic_toc_panel.dart';
import '../../widgets/layout/master_detail_layout.dart';
import '../../widgets/share/share_image_preview.dart';
import '../../widgets/share/export_sheet.dart';
import '../../widgets/bookmark/bookmark_edit_sheet.dart';
import '../../widgets/search/topic_search_view.dart';
import '../../providers/read_later_provider.dart';
import '../../models/read_later_item.dart';
import '../../providers/topic_search_provider.dart';
import '../edit_topic_page.dart';
import 'widgets/ai_chat_page.dart';
import 'widgets/ai_chat_guide.dart';
import '../../utils/dialog_utils.dart';
import '../../utils/platform_utils.dart';
import '../../models/shortcut_binding.dart';
import '../../providers/shortcut_provider.dart';
import '../../widgets/desktop_refresh_indicator.dart';

part 'actions/_scroll_actions.dart';
part 'actions/_user_actions.dart';
part 'actions/_filter_actions.dart';

/// 话题详情页面
class TopicDetailPage extends ConsumerStatefulWidget {
  final int topicId;
  final String? initialTitle;
  final int? scrollToPostNumber; // 外部控制的跳转位置（如从通知跳转到指定楼层）
  final bool embeddedMode; // 嵌入模式（双栏布局中使用，不显示返回按钮）
  final bool parentActive; // 父容器是否可见（IndexedStack/双栏切 tab 时用）
  final bool autoSwitchToMasterDetail; // 仅在从首页进入时允许自动切换
  final bool autoOpenReply; // 自动打开回复框（从草稿进入时使用）
  final int? autoReplyToPostNumber; // 自动回复的帖子编号（从草稿进入时使用）
  final String? instanceId; // 外部指定的 provider 实例 ID（布局切换时复用）
  final bool autoOpenAiChat; // 自动打开 AI 聊天面板
  final String? initialSessionId; // AI 聊天初始会话 ID

  const TopicDetailPage({
    super.key,
    required this.topicId,
    this.initialTitle,
    this.scrollToPostNumber,
    this.embeddedMode = false,
    this.parentActive = true,
    this.autoSwitchToMasterDetail = false,
    this.autoOpenReply = false,
    this.autoReplyToPostNumber,
    this.instanceId,
    this.autoOpenAiChat = false,
    this.initialSessionId,
  });

  @override
  ConsumerState<TopicDetailPage> createState() => _TopicDetailPageState();
}

class _TopicDetailPageState extends ConsumerState<TopicDetailPage>
    with WidgetsBindingObserver, SingleTickerProviderStateMixin, RouteAware {
  /// 唯一实例 ID，确保每次打开页面都创建新的 provider 实例
  /// 支持外部传入以在布局切换时复用同一个 provider
  late final String _instanceId = widget.instanceId ?? const Uuid().v4();
  late final int? _providerPostNumber;

  /// Provider 参数只携带首次构建所需的定位信息，运行时浏览位置由 controller 单独维护。
  TopicDetailParams get _params => TopicDetailParams(
    widget.topicId,
    postNumber: _providerPostNumber,
    instanceId: _instanceId,
  );

  // Controller
  late final TopicDetailController _controller;
  late final ScreenTrack _screenTrack;
  final TopicJumpHistory _jumpHistory = TopicJumpHistory();
  final TopicTocController _tocController = TopicTocController();
  bool _tocSideExpanded = true;
  bool _railMode = false;
  double _pageHeight = 0;
  final ValueNotifier<double> _dockedInset = ValueNotifier<double>(0);
  late final TopicDockedComposerController _dockedComposer =
      TopicDockedComposerController(confirmSwitch: _confirmReplyTargetSwitch)
        ..addListener(_syncDockedInset);

  void _syncDockedInset() {
    final c = _dockedComposer;
    final maxH = math.max(
      TopicDockedComposerController.minHeight,
      _pageHeight * TopicDockedComposerController.maxHeightFactor,
    );
    _dockedInset.value = !c.isOpen
        ? 0
        : c.minimized
        ? TopicDockedComposerController.minimizedHeight
        : (c.height ??
                  _pageHeight *
                      TopicDockedComposerController.defaultHeightFactor)
              .clamp(TopicDockedComposerController.minHeight, maxH);
  }

  /// 宽屏阅读栏形态下回复走停靠编辑器（帖子列表照常可滚动）
  bool get _dockedComposerEnabled {
    if (!_railMode) return false;
    if (ref.read(currentUserProvider).value == null) return false;
    final detail = ref.read(topicDetailProvider(_params)).value;
    return detail != null && !detail.closed;
  }

  Future<ReplyTargetSwitch?> _confirmReplyTargetSwitch(
    Post? from,
    Post? to,
  ) async {
    final targetLabel = to == null
        ? context.l10n.post_replyToTopic
        : context.l10n.post_replyToUser(to.username);
    return showAppDialog<ReplyTargetSwitch>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(targetLabel),
        content: Text(context.l10n.post_discardConfirm),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: Text(context.l10n.common_cancel),
          ),
          TextButton(
            onPressed: () =>
                Navigator.pop(ctx, ReplyTargetSwitch.saveAndStartNew),
            child: Text(context.l10n.common_discard),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, ReplyTargetSwitch.keepContent),
            child: Text(context.l10n.common_confirm),
          ),
        ],
      ),
    );
  }

  // UI State
  final GlobalKey _headerKey = GlobalKey();
  final GlobalKey _centerKey = GlobalKey();
  final GlobalKey _replyEntryKey = GlobalKey();
  final TopicBottomMenuSession _bottomMenuSession = TopicBottomMenuSession();
  final GlobalKey _bottomMenuSourceKey = GlobalKey();
  late final QuickReplySessionController _quickReplySession;
  final ValueNotifier<bool> _autoHideBottomBarNotifier = ValueNotifier<bool>(
    true,
  );
  final ValueNotifier<bool> _hasFirstPostNotifier = ValueNotifier<bool>(false);
  final Set<(int, int)> _preloadedPostKeys = {};
  bool _isCheckTitleVisibilityScheduled = false;
  bool _isRefreshing = false;

  /// 标题是否显示（用 ValueNotifier 隔离 AppBar 更新）
  final ValueNotifier<bool> _showTitleNotifier = ValueNotifier<bool>(false);

  /// AppBar 是否有阴影（用 ValueNotifier 隔离 AppBar 更新）
  final ValueNotifier<bool> _isScrolledUnderNotifier = ValueNotifier<bool>(
    false,
  );

  /// 展开头部是否可见（用 ValueNotifier 隔离 UI 更新）
  final ValueNotifier<bool> _isOverlayVisibleNotifier = ValueNotifier<bool>(
    false,
  );
  bool _isSwitchingMode = false; // 切换热门回复模式
  // 搜索相关
  final TextEditingController _searchController = TextEditingController();
  final FocusNode _searchFocusNode = FocusNode();
  late final AnimationController _expandController;
  late final Animation<Offset> _animation;
  Set<int> _lastReadPostNumbers = {};
  bool? _lastCanShowDetailPane;
  bool _isAutoSwitching = false;
  bool _autoOpenReplyHandled = false; // 是否已处理自动打开回复框
  bool _autoOpenAiChatHandled = false; // 是否已处理自动打开 AI 聊天
  late final TopicSearchNotifier _topicSearchNotifier;
  // AI 滑动入口相关
  late final PageController _pageController;
  final ValueNotifier<int> _currentPageNotifier = ValueNotifier<int>(0);
  bool _aiGuideChecked = false;
  late final ShortcutScopeBinding _shortcutScopeBinding = ShortcutScopeBinding(
    ref: ref,
    scope: widget.embeddedMode ? ShortcutScope.detail : ShortcutScope.context,
  );
  ModalRoute<dynamic>? _route;
  bool _isRouteVisible = true;
  bool _isParentActive = true;
  bool _isScreenTrackRunning = false;
  int? _lastRecordedHistoryTopicId;

  int? get _resolvedViewportPostNumber =>
      _controller.viewportPostNumber ?? widget.scrollToPostNumber;

  int? get _resolvedShortcutPostNumber =>
      _controller.effectivePostNumberForActions ?? _resolvedViewportPostNumber;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _isParentActive = widget.parentActive;
    _providerPostNumber = widget.scrollToPostNumber;

    _expandController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 300),
    );

    _animation =
        Tween<Offset>(begin: const Offset(0, -1), end: Offset.zero).animate(
          CurvedAnimation(
            parent: _expandController,
            curve: Curves.easeOutCubic,
          ),
        )..addStatusListener((status) {
          if (status == AnimationStatus.forward) {
            _isOverlayVisibleNotifier.value = true;
          } else if (status == AnimationStatus.dismissed) {
            _isOverlayVisibleNotifier.value = false;
          }
        });

    final trackEnabled = ref.read(currentUserProvider).value != null;
    _topicSearchNotifier = ref.read(
      topicSearchProvider(widget.topicId).notifier,
    );

    _screenTrack = ScreenTrack(
      NodeSeekClient(),
      debugSourceId: _instanceId,
      onTimingsSent: (topicId, postNumbers, highestSeen) {
        debugPrint(
          '[TopicDetail] onTimingsSent callback triggered: topicId=$topicId, highestSeen=$highestSeen',
        );
        // 遍历所有分类 tab，更新所有活跃的 provider 实例
        final pinnedIds = ref.read(pinnedCategoriesProvider);
        final categoryIds = [null, ...pinnedIds];
        for (final categoryId in categoryIds) {
          ref
              .read(topicListProvider(categoryId).notifier)
              .updateSeen(topicId, highestSeen);
        }
        // 更新会话已读状态，触发 PostItem 消除未读圆点
        ref
            .read(topicSessionProvider(topicId).notifier)
            .markAsRead(postNumbers);
      },
    );

    _controller = TopicDetailController(
      scrollController: AutoScrollController(suggestedRowHeight: 180),
      screenTrack: _screenTrack,
      trackEnabled: trackEnabled,
      initialPostNumber: widget.scrollToPostNumber,
      onScrolled: () {
        if (_controller.trackEnabled) {
          _screenTrack.scrolled();
        }
      },
    );

    // 常规进入话题顶部（无指定楼层跳转）时首帧即刻可见，彻底消除 Frame-0 Opacity(0.0) 空白闪屏
    if (widget.scrollToPostNumber == null || widget.scrollToPostNumber == 0) {
      _controller.markPositioned();
    }

    _controller.scrollController.addListener(_onScroll);
    _pageController = PageController(initialPage: 0);
    _quickReplySession = QuickReplySessionController(topicId: widget.topicId);
    unawaited(_quickReplySession.ensureDraftLoaded());
    _initBottomBarPrefs();

    if (widget.initialTitle?.isNotEmpty == true) {
      _recordBrowsingHistory(widget.initialTitle!);
    }

    // 桌面端：注册 J/K 帖子导航 + AI 面板切换
    if (PlatformUtils.isDesktop) {
      toggleAiPanelNotifier.addListener(_onToggleAiPanel);
      _schedulePostShortcutRegistration();
    }
  }

  bool _isAiSheetOpen = false;

  void _onToggleAiPanel() {
    if (!mounted) return;
    final swipeMode = ref.read(preferencesProvider).aiSwipeEntry;
    if (swipeMode) {
      // 滑动模式：PageView 切换
      final target = _currentPageNotifier.value == 0 ? 1 : 0;
      _pageController.animateToPage(
        target,
        duration: const Duration(milliseconds: 300),
        curve: Curves.easeOutCubic,
      );
    } else {
      // 弹窗模式：切换开关
      if (_isAiSheetOpen) {
        Navigator.of(context).pop();
        _isAiSheetOpen = false;
      } else {
        final detail = ref.read(topicDetailProvider(_params)).value;
        if (detail == null) return;
        _isAiSheetOpen = true;
        _showAiAssistantSheet(detail);
      }
    }
  }

  void _registerPostShortcuts() {
    // 闭包内用 mounted 保护，防止 disposed 后被调用
    final shortcuts = <ShortcutAction, VoidCallback>{
      ShortcutAction.nextItem: () {
        if (mounted) _scrollToNextPost();
      },
      ShortcutAction.previousItem: () {
        if (mounted) _scrollToPreviousPost();
      },
      ShortcutAction.jumpToPost: () {
        if (mounted) _showJumpToPostDialog();
      },
      ShortcutAction.goToUnreadPost: () {
        if (mounted) unawaited(_jumpToUnreadPost());
      },
      ShortcutAction.replyTopic: () {
        if (mounted) unawaited(_handleReply(null));
      },
      ShortcutAction.shareTopic: () {
        if (mounted) _shareTopic();
      },
      ShortcutAction.bookmarkTopic: () {
        if (!mounted) return;
        _handleBookmark(ref.read(topicDetailProvider(_params).notifier));
      },
      ShortcutAction.replyPost: () {
        if (!mounted) return;
        final replyTarget = _currentReplyTargetPost();
        unawaited(_handleReply(replyTarget));
      },
      ShortcutAction.quotePost: () {
        if (!mounted) return;
        final post = _currentShortcutPost();
        if (post == null) return;
        unawaited(_handleQuotePost(post));
      },
      ShortcutAction.likePost: () {
        // 点赞操作已移至 PostFooterSection 内部处理
      },
      ShortcutAction.sharePost: () {
        if (!mounted) return;
        final post = _currentShortcutPost();
        if (post == null) return;
        _sharePost(post);
      },
      ShortcutAction.bookmarkPost: () {
        if (!mounted) return;
        final post = _currentShortcutPost();
        if (post == null) return;
        unawaited(_handlePostBookmark(post));
      },
      ShortcutAction.editPost: () {
        if (!mounted) return;
        final post = _currentShortcutPost();
        if (post == null || !post.canEdit) return;
        unawaited(_handleEdit(post));
      },
      ShortcutAction.deletePost: () {
        if (!mounted) return;
        final post = _currentShortcutPost();
        if (post == null || !post.canDelete || post.deletedAt != null) return;
        unawaited(_handleDeletePost(post));
      },
    };
    final registeredShortcuts = widget.embeddedMode
        ? shortcuts
        : {
            ...shortcuts,
            ShortcutAction.closeOverlay: () {
              if (mounted) Navigator.of(context).maybePop();
            },
          };
    _shortcutScopeBinding.register(context, registeredShortcuts);
  }

  void _schedulePostShortcutRegistration() {
    if (!PlatformUtils.isDesktop) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _registerPostShortcuts();
    });
  }

  @override
  void didUpdateWidget(covariant TopicDetailPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.parentActive != widget.parentActive) {
      _isParentActive = widget.parentActive;
      _syncScreenTrackState(
        reason: _isParentActive ? 'parent_active' : 'parent_inactive',
      );
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final route = ModalRoute.of(context);
    if (route == _route || route == null) return;

    if (_route != null) {
      appRouteObserver.unsubscribe(this);
    }

    _route = route;
    appRouteObserver.subscribe(this, route);
    _isRouteVisible = route.isCurrent;
    _schedulePostShortcutRegistration();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _syncScreenTrackState(reason: 'route_subscribed');
    });
  }

  @override
  void dispose() {
    if (_route != null) {
      appRouteObserver.unsubscribe(this);
    }
    WidgetsBinding.instance.removeObserver(this);
    _expandController.dispose();
    _autoHideBottomBarNotifier.dispose();
    _hasFirstPostNotifier.dispose();
    _showTitleNotifier.dispose();
    _isScrolledUnderNotifier.dispose();
    _isOverlayVisibleNotifier.dispose();
    _searchController.dispose();
    _searchFocusNode.dispose();
    _pageController.dispose();
    _currentPageNotifier.dispose();
    _bottomMenuSession.dispose();
    _quickReplySession.dispose();
    _jumpHistory.dispose();
    _tocController.dispose();
    _dockedComposer.removeListener(_syncDockedInset);
    _dockedComposer.dispose();
    _dockedInset.dispose();
    _controller.scrollController.removeListener(_onScroll);
    _screenTrack.stop();
    _controller.dispose();
    if (PlatformUtils.isDesktop) {
      toggleAiPanelNotifier.removeListener(_onToggleAiPanel);
      _shortcutScopeBinding.disposeDeferred();
    }
    // 延迟清理搜索状态，避免在 widget tree finalizing 期间修改 provider
    Future(_topicSearchNotifier.exitSearchMode);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final hasFocus = state == AppLifecycleState.resumed;
    _screenTrack.setHasFocus(hasFocus);
  }

  @override
  void didPush() {
    _setRouteVisible(true, 'did_push');
    _schedulePostShortcutRegistration();
  }

  @override
  void didPopNext() {
    _setRouteVisible(true, 'did_pop_next');
    _schedulePostShortcutRegistration();
  }

  @override
  void didPushNext() {
    _setRouteVisible(false, 'did_push_next');
  }

  @override
  void didPop() {
    _setRouteVisible(false, 'did_pop');
  }

  void _setRouteVisible(bool visible, String reason) {
    if (_isRouteVisible == visible) return;
    _isRouteVisible = visible;
    _syncScreenTrackState(reason: reason);
  }

  void _syncScreenTrackState({required String reason}) {
    final shouldRun =
        _controller.trackEnabled && _isRouteVisible && _isParentActive;
    if (shouldRun == _isScreenTrackRunning) return;

    if (shouldRun) {
      _screenTrack.start(widget.topicId);
      // start() 会 reset _onscreen，用 controller 当前已知的可见帖子恢复
      // 避免因 CF 验证等场景 stop→start 后 _onscreen 为空导致无法记录阅读时长
      if (_controller.visiblePostNumbers.isNotEmpty) {
        _screenTrack.setOnscreen(_controller.visiblePostNumbers);
        _screenTrack.scrolled();
      }
    } else {
      _screenTrack.stop();
    }
    _isScreenTrackRunning = shouldRun;

    LogWriter.instance.write({
      'timestamp': DateTime.now().toIso8601String(),
      'level': 'info',
      'type': 'lifecycle',
      'event': 'screen_track_state',
      'message': shouldRun ? 'ScreenTrack 启动' : 'ScreenTrack 停止',
      'topicId': widget.topicId,
      'screenTrackSourceId': _instanceId,
      'routeVisible': _isRouteVisible,
      'parentActive': _isParentActive,
      'reason': reason,
    });
  }

  void _scheduleCheckTitleVisibility() {
    if (_isCheckTitleVisibilityScheduled || !mounted) return;
    _isCheckTitleVisibilityScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _isCheckTitleVisibilityScheduled = false;
      if (mounted) {
        _checkTitleVisibility();
      }
    });
  }

  void _checkTitleVisibility() {
    final barHeight = kToolbarHeight + MediaQuery.paddingOf(context).top;
    final ctx = _headerKey.currentContext;

    if (ctx == null) {
      // header 不在视图中（未加载或滚动到了远处）
      // 如果滚动位置在顶部附近（比如刚切换视图模式），header 很快就会出现，
      // 先设为不可见状态，等 header 渲染后由滚动事件再次触发更新
      final atTop =
          _controller.scrollController.hasClients &&
          _controller.scrollController.offset <= barHeight;
      if (atTop) {
        _showTitleNotifier.value = false;
        _isScrolledUnderNotifier.value = false;
      } else {
        if (_hasFirstPostNotifier.value) {
          _showTitleNotifier.value = true;
        }
        _isScrolledUnderNotifier.value = true;
      }
    } else {
      final box = ctx.findRenderObject() as RenderBox?;
      if (box != null && box.hasSize) {
        final position = box.localToGlobal(Offset.zero);
        final headerVisible = position.dy >= barHeight;
        _showTitleNotifier.value = !headerVisible;
        _isScrolledUnderNotifier.value =
            !_hasFirstPostNotifier.value || !headerVisible;
      }
    }
  }

  void _toggleExpandedHeader() {
    if (_expandController.status == AnimationStatus.completed ||
        _expandController.status == AnimationStatus.forward) {
      _expandController.reverse();
    } else {
      _expandController.forward();
    }
  }

  void _maybeSwitchToMasterDetail(bool canShowDetailPane, TopicDetail? detail) {
    if (widget.embeddedMode) {
      _lastCanShowDetailPane = canShowDetailPane;
      return;
    }

    if (!widget.autoSwitchToMasterDetail) {
      _lastCanShowDetailPane = canShowDetailPane;
      return;
    }

    if (_isAutoSwitching) return;

    // 当前页面不在栈顶时（有其他页面覆盖），不更新状态也不触发导航
    // 这样返回后能正确检测到布局变化并执行切换
    final route = ModalRoute.of(context);
    if (route != null && !route.isCurrent) return;

    final previous = _lastCanShowDetailPane;
    _lastCanShowDetailPane = canShowDetailPane;

    if (previous == null) {
      if (canShowDetailPane) {
        _switchToMasterDetail(detail);
      }
      return;
    }
    if (previous == canShowDetailPane) return;
    if (!previous && canShowDetailPane) {
      _switchToMasterDetail(detail);
    }
  }

  void _recordBrowsingHistory(String title) {
    if (_lastRecordedHistoryTopicId == widget.topicId) return;
    _lastRecordedHistoryTopicId = widget.topicId;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      ref
          .read(webHistoryProvider.notifier)
          .record(ShareUtils.topicUrl(widget.topicId), title);
    });
  }

  void _switchToMasterDetail(TopicDetail? detail) {
    _isAutoSwitching = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final navigator = Navigator.of(context);
      if (!navigator.canPop()) {
        _isAutoSwitching = false;
        return;
      }

      final currentPostNumber = _resolvedViewportPostNumber;
      ref
          .read(selectedTopicProvider.notifier)
          .select(
            topicId: widget.topicId,
            initialTitle: detail?.title ?? widget.initialTitle,
            scrollToPostNumber: currentPostNumber,
            instanceId: _instanceId,
          );
      navigator.pop();
    });
  }

  /// 在大屏上为内容添加宽度约束
  Widget _wrapWithConstraint(Widget child) {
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

  /// 构建带动画的 AppBar
  PreferredSizeWidget _buildAppBar({
    required ThemeData theme,
    required TopicDetail? detail,
    required TopicDetailNotifier notifier,
  }) {
    final searchState = ref.watch(topicSearchProvider(widget.topicId));

    // 搜索模式下的 AppBar
    if (searchState.isSearchMode) {
      return AppBar(
        automaticallyImplyLeading: false,
        backgroundColor: theme.colorScheme.surface,
        title: TextField(
          controller: _searchController,
          focusNode: _searchFocusNode,
          autofocus: true,
          decoration: InputDecoration(
            hintText: context.l10n.topicDetail_searchHint,
            border: InputBorder.none,
            hintStyle: TextStyle(color: theme.colorScheme.onSurfaceVariant),
          ),
          style: theme.textTheme.bodyLarge,
          textInputAction: TextInputAction.search,
          onSubmitted: (query) {
            ref
                .read(topicSearchProvider(widget.topicId).notifier)
                .search(query);
          },
        ),
        actions: [
          IconButton(
            icon: const Icon(Symbols.close_rounded),
            onPressed: () {
              _searchController.clear();
              ref
                  .read(topicSearchProvider(widget.topicId).notifier)
                  .exitSearchMode();
            },
          ),
        ],
      );
    }

    // 正常模式下的 AppBar
    return PreferredSize(
      preferredSize: const Size.fromHeight(kToolbarHeight),
      child: AnimatedBuilder(
        animation: Listenable.merge([
          _showTitleNotifier,
          _isScrolledUnderNotifier,
          _hasFirstPostNotifier,
          _expandController,
        ]),
        builder: (context, child) {
          final showTitle = _showTitleNotifier.value;
          final isScrolledUnder = _isScrolledUnderNotifier.value;
          final targetElevation = isScrolledUnder ? 3.0 : 0.0;
          final currentElevation =
              targetElevation * (1.0 - _expandController.value);
          final expandProgress = _expandController.value;
          final shouldShowTitle = showTitle || !_hasFirstPostNotifier.value;

          return AppBar(
            automaticallyImplyLeading: !widget.embeddedMode,
            elevation: currentElevation,
            scrolledUnderElevation: currentElevation,
            shadowColor: Colors.transparent,
            surfaceTintColor: theme.colorScheme.surfaceTint.withValues(
              alpha: (1.0 - expandProgress).clamp(0.0, 1.0),
            ),
            backgroundColor: theme.colorScheme.surface,
            title: _buildAppBarTitle(
              theme: theme,
              detail: detail,
              shouldShowTitle: shouldShowTitle,
              expandProgress: expandProgress,
            ),
            centerTitle: false,
            actions: _buildAppBarActions(
              detail: detail,
              notifier: notifier,
              shouldShowTitle: shouldShowTitle,
              expandProgress: expandProgress,
            ),
          );
        },
      ),
    );
  }

  /// 构建 AppBar 标题
  Widget _buildAppBarTitle({
    required ThemeData theme,
    required TopicDetail? detail,
    required bool shouldShowTitle,
    required double expandProgress,
  }) {
    return Opacity(
      opacity: shouldShowTitle ? (1.0 - expandProgress).clamp(0.0, 1.0) : 0.0,
      child: GestureDetector(
        onTap: () {
          if (shouldShowTitle && detail != null) {
            _toggleExpandedHeader();
          }
        },
        child: Text.rich(
          TextSpan(
            style: theme.textTheme.titleMedium,
            children: [
              if (detail?.isPrivateMessage ?? false)
                WidgetSpan(
                  alignment: PlaceholderAlignment.middle,
                  child: Padding(
                    padding: const EdgeInsets.only(right: 4),
                    child: Icon(
                      Symbols.mail_rounded,
                      size: 18,
                      color: theme.colorScheme.primary,
                    ),
                  ),
                ),
              if (detail?.closed ?? false)
                WidgetSpan(
                  alignment: PlaceholderAlignment.middle,
                  child: Padding(
                    padding: const EdgeInsets.only(right: 4),
                    child: Icon(
                      Symbols.lock_rounded,
                      size: 18,
                      color:
                          theme.textTheme.titleMedium?.color ??
                          theme.colorScheme.onSurface,
                    ),
                  ),
                ),
              if (detail?.hasAcceptedAnswer ?? false)
                WidgetSpan(
                  alignment: PlaceholderAlignment.middle,
                  child: Padding(
                    padding: const EdgeInsets.only(right: 4),
                    child: Icon(
                      Symbols.check_box_rounded,
                      size: 18,
                      color: context.appColors.green,
                    ),
                  ),
                ),
              ...EmojiText.buildEmojiSpans(
                context,
                detail?.title ?? widget.initialTitle ?? '',
                theme.textTheme.titleMedium,
              ),
            ],
          ),
          overflow: TextOverflow.ellipsis,
        ),
      ),
    );
  }

  /// 构建 AppBar Actions
  List<Widget> _buildAppBarActions({
    required TopicDetail? detail,
    required TopicDetailNotifier notifier,
    required bool shouldShowTitle,
    required double expandProgress,
  }) {
    if (detail == null) {
      return [];
    }

    // 编辑话题入口：可以编辑话题元数据 或 可以编辑首贴内容
    final firstPost = detail.postStream.posts
        .where((p) => p.postNumber == 1)
        .firstOrNull;
    final canEditTopic = detail.canEdit || (firstPost?.canEdit ?? false);

    final useSwipeEntry = ref.watch(
      preferencesProvider.select((p) => p.aiSwipeEntry),
    );

    return [
      // AI 助手按钮（滑动入口模式下隐藏）
      if (!useSwipeEntry && ref.watch(hasAvailableAiModelProvider))
        IconButton(
          icon: const Icon(Symbols.auto_awesome_rounded),
          tooltip: context.l10n.topicDetail_aiAssistant,
          onPressed: () => _showAiAssistantSheet(detail),
        ),
      // 搜索按钮
      IconButton(
        icon: const Icon(Symbols.search_rounded),
        tooltip: context.l10n.topicDetail_searchTopic,
        onPressed: () {
          ref
              .read(topicSearchProvider(widget.topicId).notifier)
              .enterSearchMode();
        },
      ),
      // 更多选项
      SwipeDismissiblePopupMenuButton<String>(
        icon: const Icon(Symbols.more_vert_rounded),
        tooltip: context.l10n.topicDetail_moreOptions,
        onSelected: (value) {
          switch (value) {
            case 'edit_topic':
              _handleEditTopic();
            case 'bookmark':
              _handleBookmark(notifier);
            case 'read_later':
              _handleReadLater();
            case 'share_link':
              _shareTopic();
            case 'share_image':
              _shareAsImage();
            case 'share_multi_image':
              _shareMultiPostImage(detail);
            case 'pure_reading':
              _openPureReading(detail);
            case 'export':
              _showExportSheet();
            case 'open_in_browser':
              _openInBrowser();
            case 'filter':
              _showFilterSheet();
            case 'reading_settings':
              Navigator.push(
                context,
                InteractionPageRoute(
                  builder: (_) => const ReadingSettingsPage(),
                ),
              );
          }
        },
        itemBuilder: (context) => [
          if (canEditTopic)
            PopupMenuItem(
              value: 'edit_topic',
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    Symbols.edit_rounded,
                    size: 20,
                    color: Theme.of(context).colorScheme.onSurface,
                  ),
                  const SizedBox(width: 12),
                  Text(context.l10n.topicDetail_editTopic),
                ],
              ),
            ),
          PopupMenuItem(
            value: 'bookmark',
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  Symbols.bookmark_rounded,
                  fill: detail.bookmarked ? 1 : 0,
                  size: 20,
                  color: detail.bookmarked
                      ? context.emphasis.selected
                      : Theme.of(context).colorScheme.onSurface,
                ),
                const SizedBox(width: 12),
                Text(
                  detail.bookmarked
                      ? context.l10n.topicDetail_editBookmark
                      : context.l10n.common_addBookmark,
                ),
              ],
            ),
          ),
          PopupMenuItem(
            value: 'read_later',
            child: Builder(
              builder: (context) {
                final isInReadLater = ref
                    .read(readLaterProvider.notifier)
                    .contains(widget.topicId);
                return Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      Symbols.layers_rounded,
                      fill: isInReadLater ? 1 : 0,
                      size: 20,
                      color: isInReadLater
                          ? context.emphasis.selected
                          : Theme.of(context).colorScheme.onSurface,
                    ),
                    const SizedBox(width: 12),
                    Text(
                      isInReadLater
                          ? context.l10n.topicDetail_removeFromReadLater
                          : context.l10n.topicDetail_addToReadLater,
                    ),
                  ],
                );
              },
            ),
          ),
          const PopupMenuDivider(),
          if (!detail.isPrivateMessage)
            PopupMenuItem(
              value: 'share_link',
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    Symbols.link_rounded,
                    size: 20,
                    color: Theme.of(context).colorScheme.onSurface,
                  ),
                  const SizedBox(width: 12),
                  Text(context.l10n.topicDetail_shareLink),
                ],
              ),
            ),
          if (!detail.isPrivateMessage)
            PopupMenuItem(
              value: 'share_image',
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    Symbols.image_rounded,
                    size: 20,
                    color: Theme.of(context).colorScheme.onSurface,
                  ),
                  const SizedBox(width: 12),
                  Text(context.l10n.topicDetail_generateShareImage),
                ],
              ),
            ),
          if (!detail.isPrivateMessage)
            PopupMenuItem(
              value: 'share_multi_image',
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    Symbols.collections_rounded,
                    size: 20,
                    color: Theme.of(context).colorScheme.onSurface,
                  ),
                  const SizedBox(width: 12),
                  Text(context.l10n.topicReader_multiPostShare),
                ],
              ),
            ),
          PopupMenuItem(
            value: 'pure_reading',
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  Symbols.auto_stories_rounded,
                  size: 20,
                  color: Theme.of(context).colorScheme.onSurface,
                ),
                const SizedBox(width: 12),
                Text(context.l10n.topicReader_pureMode),
              ],
            ),
          ),
          PopupMenuItem(
            value: 'export',
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  Symbols.download_rounded,
                  size: 20,
                  color: Theme.of(context).colorScheme.onSurface,
                ),
                const SizedBox(width: 12),
                Text(context.l10n.topicDetail_exportArticle),
              ],
            ),
          ),
          PopupMenuItem(
            value: 'open_in_browser',
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  Symbols.language_rounded,
                  size: 20,
                  color: Theme.of(context).colorScheme.onSurface,
                ),
                const SizedBox(width: 12),
                Text(context.l10n.topicDetail_openInBrowser),
              ],
            ),
          ),
          const PopupMenuDivider(),
          PopupMenuItem(
            value: 'filter',
            child: Builder(
              builder: (context) {
                final hasFilter =
                    notifier.isSummaryMode ||
                    notifier.isAuthorOnlyMode ||
                    notifier.isTopLevelMode;
                return Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      Symbols.filter_list_rounded,
                      size: 20,
                      color: hasFilter
                          ? context.emphasis.selected
                          : Theme.of(context).colorScheme.onSurface,
                    ),
                    const SizedBox(width: 12),
                    Text(
                      context.l10n.topicDetail_filter,
                      style: hasFilter
                          ? TextStyle(color: context.emphasis.selected)
                          : null,
                    ),
                  ],
                );
              },
            ),
          ),
          const PopupMenuDivider(),
          PopupMenuItem(
            value: 'reading_settings',
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  Symbols.menu_book_rounded,
                  size: 20,
                  color: Theme.of(context).colorScheme.onSurface,
                ),
                const SizedBox(width: 12),
                Text(context.l10n.settings_reading),
              ],
            ),
          ),
        ],
      ),
    ];
  }

  void _initBottomBarPrefs() {
    try {
      final prefs = ref.read(sharedPreferencesProvider);
      _autoHideBottomBarNotifier.value =
          prefs.getBool(TopicBottomBarPrefs.autoHideKey) ?? true;
    } catch (_) {
      unawaited(_loadBottomBarPrefs());
    }
  }

  Future<void> _loadBottomBarPrefs() async {
    final autoHide = await TopicBottomBarPrefs.loadAutoHide();
    if (!mounted) return;
    if (_autoHideBottomBarNotifier.value != autoHide) {
      _autoHideBottomBarNotifier.value = autoHide;
    }
  }

  void _handleAutoHideChanged(bool enabled) {
    _autoHideBottomBarNotifier.value = enabled;
    unawaited(TopicBottomBarPrefs.saveAutoHide(enabled));
  }

  void _openPureReading(TopicDetail detail) {
    Navigator.of(context).push(
      InteractionPageRoute(
        builder: (_) => PureReadingPage(detail: detail),
      ),
    );
  }

  void _shareMultiPostImage(TopicDetail detail) {
    ShareImagePreview.showMultiSelect(context, detail);
  }

  void _showShareExportSheet(TopicDetail detail) {
    AppBottomSheet.show<void>(
      context: context,
      title: context.l10n.common_share,
      contentPadding: EdgeInsets.zero,
      builder: (sheetCtx) => Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          ListTile(
            leading: const Icon(Symbols.link_rounded),
            title: Text(sheetCtx.l10n.topicDetail_shareLink),
            onTap: () {
              Navigator.pop(sheetCtx);
              _shareTopic();
            },
          ),
          ListTile(
            leading: const Icon(Symbols.image_rounded),
            title: Text(sheetCtx.l10n.topicDetail_generateShareImage),
            onTap: () {
              Navigator.pop(sheetCtx);
              _shareAsImage();
            },
          ),
          ListTile(
            leading: const Icon(Symbols.collections_rounded),
            title: Text(sheetCtx.l10n.topicReader_multiPostShare),
            onTap: () {
              Navigator.pop(sheetCtx);
              _shareMultiPostImage(detail);
            },
          ),
          ListTile(
            leading: const Icon(Symbols.download_rounded),
            title: Text(sheetCtx.l10n.topicDetail_exportArticle),
            onTap: () {
              Navigator.pop(sheetCtx);
              _showExportSheet();
            },
          ),
        ],
      ),
    );
  }

  void _handleMentionUser(String username) {
    final mention = '@$username ';
    if (_dockedComposerEnabled) {
      unawaited(_dockedComposer.open(quote: mention));
      return;
    }
    if (!_railMode) {
      final controller = _quickReplySession.textController;
      final current = controller.text;
      final next = current.isEmpty || current.endsWith(' ') || current.endsWith('\n')
          ? '$current$mention'
          : '$current $mention';
      controller.value = TextEditingValue(
        text: next,
        selection: TextSelection.collapsed(offset: next.length),
      );
      _quickReplySession.open();
      return;
    }
    final detail = ref.read(topicDetailProvider(_params)).value;
    unawaited(
      showReplySheet(
        context: context,
        topicId: widget.topicId,
        categoryId: detail?.categoryId,
        initialContent: mention,
        isPrivateMessageTopic: detail?.isPrivateMessage ?? false,
      ),
    );
  }

  Widget _buildBottomMenuLayer(
    TopicDetailParams params,
    TopicDetail? detail,
    TopicDetailNotifier notifier,
    bool isLoggedIn,
  ) {
    if (detail == null) return const SizedBox.shrink();
    final isInReadLater = ref.watch(
      readLaterProvider.select(
        (items) => items.any((item) => item.topicId == widget.topicId),
      ),
    );
    return ListenableBuilder(
      listenable: Listenable.merge([
        _tocController,
        _autoHideBottomBarNotifier,
      ]),
      builder: (context, _) {
        final hasToc = _tocController.hasToc;
        return TopicBottomMenuLayer(
          session: _bottomMenuSession,
          sourceKey: _bottomMenuSourceKey,
          data: TopicBottomMenuData(
            filter: TopicFilterControls(
              hasSummary: detail.hasSummary,
              isSummaryMode: notifier.isSummaryMode,
              isAuthorOnlyMode: notifier.isAuthorOnlyMode,
              isTopLevelMode: notifier.isTopLevelMode,
              isLoading: _isSwitchingMode,
              onShowTopReplies: _handleShowTopReplies,
              onShowAuthorOnly: _handleShowAuthorOnly,
              onShowTopLevelReplies: _handleShowTopLevelReplies,
              onCancelFilter: _handleCancelFilter,
            ),
            showBookmark: isLoggedIn,
            bookmarked: detail.bookmarked,
            isInReadLater: isInReadLater,
            isPrivateMessage: detail.isPrivateMessage,
            hasToc: hasToc,
            autoHideEnabled: _autoHideBottomBarNotifier.value,
            onBookmark: () => _handleBookmark(notifier),
            onToggleReadLater: _handleReadLater,
            onOpenFind: () => ref
                .read(topicSearchProvider(widget.topicId).notifier)
                .enterSearchMode(),
            onShareOrExport: () => _showShareExportSheet(detail),
            onOpenInBrowser: _openInBrowser,
            onOpenReadingSettings: () {
              Navigator.push(
                context,
                InteractionPageRoute(
                  builder: (_) => const ReadingSettingsPage(),
                ),
              );
            },
            onOpenPureReading: detail.isPrivateMessage
                ? null
                : () => _openPureReading(detail),
            onOpenToc: hasToc
                ? () => showTopicTocBottomSheet(
                    context: context,
                    controller: _tocController,
                    onEntryTap: (entry) => unawaited(_handleTocEntryTap(entry)),
                    onOpenPureReading: () => _openPureReading(detail),
                  )
                : null,
            onAutoHideChanged: _handleAutoHideChanged,
          ),
        );
      },
    );
  }

  void _handleQuickReplyTap(TopicDetail detail, bool isLoggedIn) {
    if (!isLoggedIn) {
      unawaited(_handleReply(null));
      return;
    }
    if (detail.closed) return;
    if (_dockedComposerEnabled) {
      unawaited(_dockedComposer.open());
      return;
    }
    _quickReplySession.open();
  }

  void _handleDockedReplyPosted(Post newPost) {
    final params = _params;
    final notifier = ref.read(topicDetailProvider(params).notifier);
    final wasAtBottom = !notifier.hasMoreAfter;
    final addedToView = notifier.addPost(newPost, wasAtBottom: wasAtBottom);
    if (addedToView) {
      _scrollAfterKeyboardDismiss(newPost.postNumber);
    } else {
      ToastService.show(
        S.current.post_replySent,
        type: ToastType.success,
        actionLabel: S.current.post_replySentAction,
        onAction: () => _scrollToPost(newPost.postNumber),
      );
    }
  }

  Future<void> _handleTocEntryTap(TopicTocEntry entry) async {
    _tocController.setActiveEntry(entry);
    final detail = ref.read(topicDetailProvider(_params)).value;
    if (detail == null) return;
    final posts = detail.postStream.posts;
    final firstIndex = posts.indexWhere((p) => p.postNumber == 1);
    if (firstIndex == -1) {
      _jumpToPostWithHistory(1);
      return;
    }
    final firstPost = posts[firstIndex];
    final longData = LongPostRenderData.fromHtml(firstPost.cooked);
    if (longData.chunks.isNotEmpty) {
      final needle = entry.text.toLowerCase();
      var targetChunk = -1;
      for (var i = 0; i < longData.chunks.length; i++) {
        final chunkHtml = longData.chunks[i].html;
        if (chunkHtml.contains(entry.id) ||
            chunkHtml.toLowerCase().contains(needle)) {
          targetChunk = i;
          break;
        }
      }
      if (targetChunk >= 0) {
        final baseScrollIndex = _controller.scrollIndexForPostIndex(firstIndex);
        // baseScrollIndex 是 longHeader，紧随其后是 0-based chunks
        await _controller.scrollController.scrollToIndex(
          baseScrollIndex + 1 + targetChunk,
          preferPosition: AutoScrollPosition.begin,
          duration: const Duration(milliseconds: 220),
        );
        return;
      }
    }
    final origin =
        _resolvedViewportPostNumber ?? _controller.currentVisibleStreamIndex;
    if (origin != 1) {
      _jumpToPostWithHistory(1);
    } else {
      await _scrollToTop();
    }
  }

  Future<Post?> _handleQuickReplySubmit(
    String content,
    Post? replyToPost,
  ) async {
    final params = _params;
    final notifier = ref.read(topicDetailProvider(params).notifier);
    final wasAtBottom = !notifier.hasMoreAfter;

    final newPost = await NodeSeekClient().createReply(
      topicId: widget.topicId,
      raw: content,
      replyToPostNumber: replyToPost?.postNumber,
    );
    if (!mounted) return newPost;
    final addedToView = notifier.addPost(newPost, wasAtBottom: wasAtBottom);
    if (addedToView) {
      _scrollAfterKeyboardDismiss(newPost.postNumber);
    } else {
      ToastService.show(
        S.current.post_replySent,
        type: ToastType.success,
        actionLabel: S.current.post_replySentAction,
        onAction: () => _scrollToPost(newPost.postNumber),
      );
    }
    return newPost;
  }

  Future<void> _handleQuickReplyExpand(
    QuickReplyExpansionPayload payload,
    TopicDetail detail,
  ) async {
    final params = _params;
    final notifier = ref.read(topicDetailProvider(params).notifier);
    final wasAtBottom = !notifier.hasMoreAfter;
    _quickReplySession.close(persist: true);

    final newPost = await showReplySheet(
      context: context,
      topicId: widget.topicId,
      categoryId: detail.categoryId,
      replyToPost: payload.replyToPost,
      initialContent: payload.text,
      isPrivateMessageTopic: detail.isPrivateMessage,
      shortcutSurface: const ShortcutSurfaceConfig(
        id: ShortcutSurfaceIds.replyComposer,
        triggerAction: ShortcutAction.replyTopic,
        repeatActions: ShortcutSurfaceActionSets.replyComposerTriggers,
      ),
    );

    if (newPost != null && mounted) {
      await _quickReplySession.clearDraft();
      final addedToView = notifier.addPost(newPost, wasAtBottom: wasAtBottom);
      if (addedToView) {
        _scrollAfterKeyboardDismiss(newPost.postNumber);
      } else {
        ToastService.show(
          S.current.post_replySent,
          type: ToastType.success,
          actionLabel: S.current.post_replySentAction,
          onAction: () => _scrollToPost(newPost.postNumber),
        );
      }
    }
  }

  void _jumpToPostWithHistory(int postNumber) {
    final origin =
        _resolvedViewportPostNumber ?? _controller.currentVisibleStreamIndex;
    _jumpHistory.recordJump(fromPostNumber: origin, toPostNumber: postNumber);
    unawaited(_scrollToPost(postNumber));
  }

  void _jumpToPostByIdWithHistory(int postId) {
    final detail = ref.read(topicDetailProvider(_params)).value;
    final targetPostNumber = detail?.postStream.posts
        .where((p) => p.id == postId)
        .firstOrNull
        ?.postNumber;
    final origin =
        _resolvedViewportPostNumber ?? _controller.currentVisibleStreamIndex;
    if (targetPostNumber != null) {
      _jumpHistory.recordJump(
        fromPostNumber: origin,
        toPostNumber: targetPostNumber,
      );
    }
    unawaited(_scrollToPostById(postId));
  }

  void _handleReturnFromJump() {
    final previousPost = _jumpHistory.pop();
    if (previousPost == null) return;
    unawaited(_scrollToPost(previousPost));
  }

  void _showTimelineSheet(TopicDetail detail) {
    showTopicTimelineSheet(
      context: context,
      currentIndex: _controller.currentVisibleStreamIndex,
      stream: detail.postStream.stream,
      onJumpToPostId: _jumpToPostByIdWithHistory,
      onJumpToFloor: _jumpToPostWithHistory,
      lastReadFloor: detail.lastReadPostNumber,
      startDate: detail.createdAt,
      endDate: detail.postStream.posts.lastOrNull?.createdAt,
      loadedPosts: detail.postStream.posts,
      title: detail.title,
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isLoggedIn = ref.watch(currentUserProvider).value != null;
    final canShowDetailPane = MasterDetailLayout.canShowBothPanesFor(context);

    ref.listen<AsyncValue<void>>(authStateProvider, (_, _) {
      if (!mounted) return;
      final stillLoggedIn = ref.read(currentUserProvider).value != null;
      if (_controller.trackEnabled != stillLoggedIn) {
        _controller.trackEnabled = stillLoggedIn;
        _syncScreenTrackState(
          reason: stillLoggedIn ? 'auth_logged_in' : 'auth_logged_out',
        );
      }
    });

    final params = _params;
    final detailAsync = ref.watch(topicDetailProvider(params));
    final blockedUsernames = ref.watch(
      preferencesProvider.select((p) => p.blockedUsernames),
    );
    final normalizedBlocked = BlockedUserFilter.normalizedUsernames(
      blockedUsernames,
    );
    final rawDetail = detailAsync.value;
    final detail = rawDetail == null
        ? null
        : BlockedUserFilter.filterTopicDetail(rawDetail, normalizedBlocked);
    final notifier = ref.read(topicDetailProvider(params).notifier);

    if (detail != null) {
      _recordBrowsingHistory(detail.title);
      // 同步首帖目录（内部按签名缓存，帧后通知避免 build 期间触发通知）
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _tocController.updateTopic(detail);
      });
    }

    _maybeSwitchToMasterDetail(canShowDetailPane, detail);

    // 增量预解析新到达的帖子 HTML（延后至首帧后执行，避免与首帧 parseSync 竞态重复做功）
    ref.listen(topicDetailProvider(params), (previous, next) {
      if (!mounted) return;
      final detail = next.value;
      final posts = detail?.postStream.posts;
      if (posts != null && posts.isNotEmpty) {
        if (detail != null) {
          _tocController.updateTopic(detail);
        }
        final newHtmlList = <String>[];
        for (final post in posts) {
          final key = (post.id, post.cooked.hashCode);
          if (_preloadedPostKeys.add(key)) {
            newHtmlList.add(post.cooked);
          }
        }
        if (newHtmlList.isNotEmpty) {
          final enablePangu = ref.read(preferencesProvider).displayPanguSpacing;
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (!mounted) return;
            ChunkedHtmlContent.preloadAll(newHtmlList);
            if (enablePangu) {
              HtmlContent.preloadPangu(newHtmlList);
            }
          });
        }

        final hasFirstPost = posts.first.postNumber == 1;
        if (_hasFirstPostNotifier.value != hasFirstPost) {
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (mounted) {
              _hasFirstPostNotifier.value = hasFirstPost;
              _scheduleCheckTitleVisibility();
            }
          });
        }

        // 自动打开回复框（从草稿进入时）
        if (widget.autoOpenReply && !_autoOpenReplyHandled) {
          _autoOpenReplyHandled = true;
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (mounted) {
              // 如果指定了回复帖子编号，找到对应的帖子
              Post? replyToPost;
              if (widget.autoReplyToPostNumber != null) {
                replyToPost = posts
                    .where((p) => p.postNumber == widget.autoReplyToPostNumber)
                    .firstOrNull;
              }
              _handleReply(replyToPost);
            }
          });
        }

        // 自动打开 AI 聊天面板（从会话历史进入时）
        if (widget.autoOpenAiChat && !_autoOpenAiChatHandled) {
          _autoOpenAiChatHandled = true;
          final topicDetail = next.value!;
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (!mounted) return;
            // 如果指定了会话 ID，先切换到该会话
            if (widget.initialSessionId != null) {
              ref
                  .read(topicAiChatProvider(widget.topicId).notifier)
                  .switchSession(widget.initialSessionId!);
            }
            final swipeMode = ref.read(preferencesProvider).aiSwipeEntry;
            if (swipeMode) {
              _pageController.animateToPage(
                1,
                duration: const Duration(milliseconds: 300),
                curve: Curves.easeOutCubic,
              );
            } else {
              _showAiAssistantSheet(topicDetail);
            }
          });
        }
      }
    });

    final searchState = ref.watch(topicSearchProvider(widget.topicId));
    final isSearchMode = searchState.isSearchMode;
    final hasAiModel = ref.watch(hasAvailableAiModelProvider);
    final useSwipeEntry = ref.watch(
      preferencesProvider.select((p) => p.aiSwipeEntry),
    );

    // 首次引导检查（仅滑动入口模式）
    if (useSwipeEntry && hasAiModel && !_aiGuideChecked && detail != null) {
      _aiGuideChecked = true;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) {
          final prefs = ref.read(sharedPreferencesProvider);
          AiChatGuide.checkAndShow(prefs);
        }
      });
    }

    final Widget topicScaffold = Scaffold(
      appBar: _buildAppBar(theme: theme, detail: detail, notifier: notifier),
      body: LayoutBuilder(
        builder: (context, constraints) => Stack(
          fit: StackFit.expand,
          children: [
            _buildBody(
              context,
              detailAsync,
              detail,
              notifier,
              isLoggedIn,
              pageWidth: constraints.maxWidth,
              pageHeight: constraints.maxHeight,
            ),
            // 隔离 AI 聊天 provider 保活，避免流式输出 token 触发整页 TopicDetailPage 重建
            if (hasAiModel)
              Positioned(
                left: 0,
                top: 0,
                width: 0,
                height: 0,
                child: IgnorePointer(
                  child: ExcludeSemantics(
                    child: _TopicAiChatKeepAlive(topicId: widget.topicId),
                  ),
                ),
              ),
          ],
        ),
      ),
    );

    final Widget topicPageWithMenu = Stack(
      fit: StackFit.expand,
      children: [
        topicScaffold,
        _buildBottomMenuLayer(params, detail, notifier, isLoggedIn),
      ],
    );

    // 无 AI 模型或非滑动入口模式：普通布局
    if (!hasAiModel || !useSwipeEntry) {
      return LazyLoadScope(
        child: PopScope(
          canPop: !isSearchMode,
          onPopInvokedWithResult: (bool didPop, dynamic result) {
            if (!didPop && isSearchMode) {
              _searchController.clear();
              ref
                  .read(topicSearchProvider(widget.topicId).notifier)
                  .exitSearchMode();
            }
          },
          child: topicPageWithMenu,
        ),
      );
    }

    // 滑动入口模式：PageView 包裹话题详情和 AI 聊天
    return LazyLoadScope(
      child: ValueListenableBuilder<int>(
        valueListenable: _currentPageNotifier,
        builder: (context, currentPage, _) {
          final isOnAiPage = currentPage != 0;
          return PopScope(
            canPop: !isSearchMode && !isOnAiPage,
            onPopInvokedWithResult: (bool didPop, dynamic result) {
              if (!didPop) {
                if (isOnAiPage) {
                  _pageController.animateToPage(
                    0,
                    duration: const Duration(milliseconds: 300),
                    curve: Curves.easeOutCubic,
                  );
                } else if (isSearchMode) {
                  _searchController.clear();
                  ref
                      .read(topicSearchProvider(widget.topicId).notifier)
                      .exitSearchMode();
                }
              }
            },
            child: PageView(
              controller: _pageController,
              physics: isSearchMode
                  ? const NeverScrollableScrollPhysics()
                  : const ClampingScrollPhysics(),
              onPageChanged: (page) {
                _currentPageNotifier.value = page;
                // 离开 AI 页面时取消输入框焦点，防止返回时键盘意外弹出
                if (page != 1) {
                  FocusManager.instance.primaryFocus?.unfocus();
                }
              },
              children: [
                _KeepAlivePage(child: topicPageWithMenu),
                _KeepAlivePage(
                  child: AiChatPage(
                    topicId: widget.topicId,
                    detail: detail,
                    embedded: true,
                    onReplyToTopic: detail == null
                        ? null
                        : (imageMarkdown) {
                            _pageController.animateToPage(
                              0,
                              duration: const Duration(milliseconds: 300),
                              curve: Curves.easeOutCubic,
                            );
                            showReplySheet(
                              context: context,
                              topicId: widget.topicId,
                              categoryId: detail.categoryId,
                              initialContent: '$imageMarkdown\n',
                              isPrivateMessageTopic: detail.isPrivateMessage,
                            );
                          },
                  ),
                ),
              ],
            ),
          );
        },
      ),
    );
  }

  void _showAiAssistantSheet(TopicDetail detail) {
    // 在 modal 外部获取状态栏高度，因为 showModalBottomSheet 会清零 padding.top
    final topPadding = MediaQuery.paddingOf(context).top;
    showAppBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      shortcutSurface: const ShortcutSurfaceConfig(
        id: ShortcutSurfaceIds.topicAiAssistant,
        triggerAction: ShortcutAction.toggleAiPanel,
        repeatBehavior: ShortcutSurfaceRepeatBehavior.toggle,
      ),
      builder: (sheetContext) => AiChatPage(
        topicId: widget.topicId,
        detail: detail,
        topPadding: topPadding,
        onReplyToTopic: (imageMarkdown) {
          // 关闭 AI Sheet（预览页已在内部自行关闭）
          Navigator.pop(sheetContext);
          // 打开回复框，预填上传后的图片 markdown
          showReplySheet(
            context: context,
            topicId: widget.topicId,
            categoryId: detail.categoryId,
            initialContent: '$imageMarkdown\n',
            isPrivateMessageTopic: detail.isPrivateMessage,
          );
        },
      ),
    ).then((_) => _isAiSheetOpen = false);
  }

  Widget _buildBody(
    BuildContext context,
    AsyncValue<TopicDetail> detailAsync,
    TopicDetail? detail,
    TopicDetailNotifier notifier,
    bool isLoggedIn, {
    required double pageWidth,
    required double pageHeight,
  }) {
    final params = _params;
    final searchState = ref.watch(topicSearchProvider(widget.topicId));
    final isSearchMode = searchState.isSearchMode;

    // 宽屏阅读栏布局：>= 900dp 且非手机端时右侧展示常驻阅读栏，底部停靠编辑器可展开
    final railMode = !Responsive.isMobile(context) && pageWidth >= 900;
    _railMode = railMode;
    _pageHeight = pageHeight;
    final railWidth = pageWidth >= 1120
        ? TopicReadingRail.defaultWidth
        : TopicReadingRail.compactWidth;
    final symmetricRoom =
        Breakpoints.maxContentWidth + 2 * (railWidth + TopicReadingRail.gap + 12);
    final needsRailRightPadding = railMode && pageWidth < symmetricRoom;
    final railRightReserve = railWidth + TopicReadingRail.gap + 16;
    final showLeftTocPanel =
        railMode &&
        pageWidth >=
            Breakpoints.maxContentWidth +
                2 * (TopicTocSidePanel.expandedWidth + 16 + 12);

    // 初始加载或切换模式时显示骨架屏
    // 注意：当 hasError 为 true 时，即使 isLoading 也为 true（AsyncLoading.copyWithPrevious 语义），
    // 也应该优先显示错误页面而不是骨架屏
    if (_isSwitchingMode) {
      final showHeaderSkeleton =
          widget.scrollToPostNumber == null || widget.scrollToPostNumber == 0;
      return _wrapWithConstraint(
        PostListSkeleton(withHeader: showHeaderSkeleton),
      );
    }

    if (detailAsync.isLoading && detail == null) {
      final showHeaderSkeleton =
          widget.scrollToPostNumber == null || widget.scrollToPostNumber == 0;
      return _wrapWithConstraint(
        PostListSkeleton(withHeader: showHeaderSkeleton),
      );
    }

    // 跳转中：等待包含目标帖子的新数据 - 显示骨架屏
    final jumpTarget = _controller.jumpTargetPostNumber;
    if (jumpTarget != null && detail != null) {
      final posts = detail.postStream.posts;
      // 检查目标帖子是否在当前加载的范围内
      final hasTarget =
          posts.isNotEmpty &&
          posts.first.postNumber <= jumpTarget &&
          posts.last.postNumber >= jumpTarget;
      if (!hasTarget) {
        return _wrapWithConstraint(const PostListSkeleton(withHeader: false));
      }
    }

    Widget content = const SizedBox();

    if (detailAsync.hasError && detail == null) {
      // 错误页面
      content = CustomScrollView(
        slivers: [
          SliverErrorView(
            error: detailAsync.error!,
            onRetry: () => ref.refresh(topicDetailProvider(params)),
          ),
        ],
      );
    } else if (detail != null) {
      // 正常内容构建
      content = _buildPostListContent(
        context,
        detail,
        notifier,
        isLoggedIn,
        contentHorizontalPadding: needsRailRightPadding
            ? EdgeInsets.only(left: 12, right: railRightReserve)
            : null,
      );
    }

    // 计算停靠编辑器与帖子列对齐的水平范围
    final availableForColumn = needsRailRightPadding
        ? math.max(320.0, pageWidth - railRightReserve - 12)
        : pageWidth;
    final columnWidth = math.min(
      availableForColumn,
      Breakpoints.maxContentWidth,
    );
    final columnLeft = needsRailRightPadding
        ? 12 + (availableForColumn - columnWidth) / 2
        : (pageWidth - columnWidth) / 2;
    final columnRight = columnLeft + columnWidth;

    final activeFilterLabel = notifier.isSummaryMode
        ? context.l10n.topicDetail_hotOnly
        : notifier.isAuthorOnlyMode
        ? context.l10n.topicDetail_authorOnly
        : notifier.isTopLevelMode
        ? context.l10n.topicDetail_topLevelOnly
        : null;

    // Stack 组装
    return Stack(
      children: [
        // 隔离 topicSessionProvider（每 3s 已读上报），仅同步 controller 而不重建整页/列表
        if (detail != null)
          Positioned(
            left: 0,
            top: 0,
            width: 0,
            height: 0,
            child: IgnorePointer(
              child: ExcludeSemantics(
                child: _TopicSessionReadSync(
                  topicId: widget.topicId,
                  posts: detail.postStream.posts,
                  onReadPostNumbersChanged: _updateReadPostNumbers,
                ),
              ),
            ),
          ),

        // 使用 Offstage 保持帖子列表存在但在搜索模式下隐藏，保留滚动位置
        Offstage(offstage: isSearchMode, child: content),

        // 搜索视图
        if (isSearchMode)
          TopicSearchView(
            topicId: widget.topicId,
            onJumpToPost: (postNumber) {
              // 退出搜索模式并跳转到指定帖子（记录返回栈）
              ref
                  .read(topicSearchProvider(widget.topicId).notifier)
                  .exitSearchMode();
              _searchController.clear();
              _jumpToPostWithHistory(postNumber);
            },
          ),

        // 宽屏左侧常驻首帖目录大纲（空间足够且首帖含多级标题时展示）
        if (detail != null && !isSearchMode && showLeftTocPanel)
          ListenableBuilder(
            listenable: _tocController,
            builder: (context, _) {
              if (!_tocController.hasToc) return const SizedBox.shrink();
              final availHeight = math.max(
                120.0,
                pageHeight - MediaQuery.paddingOf(context).bottom - 40,
              );
              return Positioned(
                right: pageWidth - columnLeft + 16,
                top: 20,
                child: TopicTocSidePanel(
                  controller: _tocController,
                  visible: _tocSideExpanded,
                  maxHeight: availHeight,
                  onToggleVisible: () =>
                      setState(() => _tocSideExpanded = !_tocSideExpanded),
                  onEntryTap: (entry) => unawaited(_handleTocEntryTap(entry)),
                ),
              );
            },
          ),

        // 宽屏右侧常驻阅读栏（>= 900dp 取代底栏）
        if (detail != null && !isSearchMode && railMode)
          Positioned(
            left: needsRailRightPadding
                ? pageWidth - railWidth - 16
                : columnRight + TopicReadingRail.gap,
            top: 20,
            bottom: MediaQuery.paddingOf(context).bottom + 20,
            width: railWidth,
            child: ListenableBuilder(
              listenable: _tocController,
              builder: (context, _) {
                final replyState = !isLoggedIn
                    ? TopicReplyEntryState.login
                    : detail.closed
                    ? TopicReplyEntryState.closed
                    : TopicReplyEntryState.reply;
                final showTocInRail =
                    !showLeftTocPanel && _tocController.hasToc;
                return TopicReadingRail(
                  railWidth: railWidth,
                  currentFloorListenable: _controller.streamIndexNotifier,
                  totalFloors: detail.postStream.stream.length,
                  lastReadFloor: detail.lastReadPostNumber,
                  startDate: detail.createdAt,
                  endDate: detail.postStream.posts.lastOrNull?.createdAt,
                  loadedPosts: detail.postStream.posts,
                  onJumpToFloor: _jumpToPostWithHistory,
                  replyEntryState: replyState,
                  draftTextListenable: _quickReplySession.draftNotifier,
                  onReplyEntryTap: () => _handleQuickReplyTap(detail, isLoggedIn),
                  onOpenTimeline: () => _showTimelineSheet(detail),
                  onShowFilter: _showFilterSheet,
                  bookmarked: detail.bookmarked,
                  onBookmark: () => _handleBookmark(notifier),
                  onShare: _shareTopic,
                  onOpenInBrowser: _openInBrowser,
                  jumpHistory: _jumpHistory,
                  onReturnFromJump: _handleReturnFromJump,
                  onClearJumpHistory: _jumpHistory.clear,
                  hasToc: showTocInRail,
                  tocCount: _tocController.tocData?.flat.length ?? 0,
                  onOpenToc: showTocInRail
                      ? () => showTopicTocBottomSheet(
                          context: context,
                          controller: _tocController,
                          onEntryTap: (entry) =>
                              unawaited(_handleTocEntryTap(entry)),
                          onOpenPureReading: () => _openPureReading(detail),
                        )
                      : null,
                  onOpenPureReading: () => _openPureReading(detail),
                  onScrollToTop: () => unawaited(_scrollToTop()),
                  hasActiveFilter: activeFilterLabel != null,
                  activeFilterLabel: activeFilterLabel,
                  onCancelFilter: _handleCancelFilter,
                  isPrivateMessage: detail.isPrivateMessage,
                );
              },
            ),
          ),

        // 宽屏停靠回复编辑器（贴帖子列底部，后方帖子照常滚动）
        if (detail != null && !isSearchMode && railMode)
          Positioned(
            left: columnLeft,
            width: columnWidth,
            top: 0,
            bottom: MediaQuery.paddingOf(context).bottom,
            child: ListenableBuilder(
              listenable: _dockedComposer,
              builder: (context, _) {
                if (!_dockedComposer.isOpen) return const SizedBox.shrink();
                return TopicDockedComposer(
                  controller: _dockedComposer,
                  topicId: widget.topicId,
                  categoryId: detail.categoryId,
                  isPrivateMessageTopic: detail.isPrivateMessage,
                  onPosted: _handleDockedReplyPosted,
                );
              },
            ),
          ),

        // 窄屏/普通布局浮层：移动贴底 PageBackdrop / 平板悬浮底栏 + 跳回胶囊 + 目录/回顶 FAB + 内联快捷回复
        // 使用 ListenableBuilder 隔离状态变化，避免整页重建
        if (detail != null && !isSearchMode && !railMode)
          AnimatedBuilder(
            animation: Listenable.merge([
              _controller.showBottomBarNotifier,
              _controller.streamIndexNotifier,
              _autoHideBottomBarNotifier,
              _bottomMenuSession.activeNotifier,
              _tocController,
              _controller,
            ]),
            builder: (context, _) {
              return TopicDetailOverlay(
                showBottomBar: _controller.showBottomBarNotifier.value,
                showScrollToTop: _controller.showBackToTop,
                autoHideEnabled: _autoHideBottomBarNotifier.value,
                onAutoHideChanged: _handleAutoHideChanged,
                isLoggedIn: isLoggedIn,
                currentStreamIndex: _controller.streamIndexNotifier.value,
                totalCount: detail.postStream.stream.length,
                detail: detail,
                onScrollToTop: _scrollToTop,
                onShare: _shareTopic,
                onShareAsImage: _shareAsImage,
                onShareMultiPostImage: () => _shareMultiPostImage(detail),
                onExport: _showExportSheet,
                onOpenInBrowser: _openInBrowser,
                onOpenPureReading: () => _openPureReading(detail),
                onReply: () => _handleReply(null),
                onQuickReplyTap: () => _handleQuickReplyTap(detail, isLoggedIn),
                onProgressTap: () => _showTimelineSheet(detail),
                onJumpToFloor: _jumpToPostWithHistory,
                jumpHistory: _jumpHistory,
                onReturnFromJump: _handleReturnFromJump,
                onClearJumpHistory: _jumpHistory.clear,
                tocController: _tocController,
                onTocEntryTap: (entry) => unawaited(_handleTocEntryTap(entry)),
                showSideTimeline: false,
                quickReplySession: _quickReplySession,
                onQuickReplySubmit: _handleQuickReplySubmit,
                onQuickReplyExpand: (payload) =>
                    _handleQuickReplyExpand(payload, detail),
                replyEntryKey: _replyEntryKey,
                bookmarked: detail.bookmarked,
                onBookmark: () => _handleBookmark(notifier),
                menuSession: _bottomMenuSession,
                menuSourceKey: _bottomMenuSourceKey,
                isSummaryMode: notifier.isSummaryMode,
                isAuthorOnlyMode: notifier.isAuthorOnlyMode,
                isTopLevelMode: notifier.isTopLevelMode,
                isLoading: _isSwitchingMode,
                onShowTopReplies: _handleShowTopReplies,
                onShowAuthorOnly: _handleShowAuthorOnly,
                onShowTopLevelReplies: _handleShowTopLevelReplies,
                onCancelFilter: _handleCancelFilter,
              );
            },
          ),

        // Expanded Header 相关组件（使用 ValueListenableBuilder 隔离状态变化）
        if (!isSearchMode)
          ValueListenableBuilder<bool>(
            valueListenable: _isOverlayVisibleNotifier,
            builder: (context, isOverlayVisible, _) {
              if (!isOverlayVisible) return const SizedBox.shrink();

              return Stack(
                children: [
                  // Expanded Header Barrier
                  Positioned.fill(
                    child: GestureDetector(
                      onTap: _toggleExpandedHeader,
                      child: FadeTransition(
                        opacity: _expandController,
                        child: Container(color: Colors.black54),
                      ),
                    ),
                  ),

                  // Expanded Header
                  if (detail != null)
                    Positioned(
                      top: 0,
                      left: 0,
                      right: 0,
                      child: SlideTransition(
                        position: _animation,
                        child: Container(
                          constraints: BoxConstraints(
                            maxHeight: MediaQuery.sizeOf(context).height * 0.7,
                          ),
                          child: Material(
                            color: Theme.of(context).colorScheme.surface,
                            elevation: 0,
                            shape: RoundedSuperellipseBorder(
                              borderRadius: BorderRadius.vertical(
                                bottom: context.shapes.radius(18),
                              ),
                            ),
                            clipBehavior: Clip.antiAlias,
                            child: SingleChildScrollView(
                              child: TopicDetailHeader(
                                detail: detail,
                                headerKey: null,
                                onJumpToPost: _jumpToPostWithHistory,
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                ],
              );
            },
          ),
      ],
    );
  }

  Widget _buildPostListContent(
    BuildContext context,
    TopicDetail detail,
    TopicDetailNotifier notifier,
    bool isLoggedIn, {
    EdgeInsetsGeometry? contentHorizontalPadding,
  }) {
    final posts = detail.postStream.posts;
    final hasFirstPost = posts.isNotEmpty && posts.first.postNumber == 1;

    // 计算分割线位置（热门回复模式下不显示）
    int? dividerPostIndex;
    if (!notifier.isSummaryMode) {
      final lastRead = detail.lastReadPostNumber;
      final totalPosts = detail.postsCount;
      if (lastRead != null && lastRead > 3 && (totalPosts - lastRead) > 1) {
        for (int i = 0; i < posts.length; i++) {
          if (posts[i].postNumber > lastRead) {
            dividerPostIndex = i;
            break;
          }
        }
      }
    }

    // 初始定位
    if (!_controller.hasInitialScrolled && posts.isNotEmpty) {
      _controller.markInitialScrolled(posts.first.postNumber);
      final initialTargetPostNumber =
          _controller.jumpTargetPostNumber ?? _resolvedViewportPostNumber;
      if (initialTargetPostNumber == null || initialTargetPostNumber == 0) {
        if (!_controller.isPositioned) {
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (mounted && !_controller.isPositioned) {
              _controller.markPositioned();
            }
          });
        }
      } else {
        _scrollToInitialPosition(posts, dividerPostIndex);
      }
    }

    final centerPostIndex = _controller.findCenterPostIndex(posts);

    // 将 selectedPostNumber / highlightPostNumber 监听下沉至单个帖子段，避免触发整表 rebuild
    Widget scrollView = TopicPostList(
      detail: detail,
      scrollController: _controller.scrollController,
      centerKey: _centerKey,
      headerKey: _headerKey,
      selectedPostNumberListenable: _controller.selectedPostNumberNotifier,
      highlightPostNumberListenable: _controller.highlightNotifier,
      deferCacheExtent:
          widget.scrollToPostNumber == null || widget.scrollToPostNumber == 0,
      isLoggedIn: isLoggedIn,
      hasMoreBefore: notifier.hasMoreBefore,
      hasMoreAfter: notifier.hasMoreAfter,
      isLoadingPrevious: notifier.isLoadingPrevious,
      isLoadingMore: notifier.isLoadingMore,
      isLoadMoreFailed: notifier.isLoadMoreFailed,
      isLoadPreviousFailed: notifier.isLoadPreviousFailed,
      onRetryLoadMore: () => notifier.retryLoadMore(),
      onRetryLoadPrevious: () => notifier.retryLoadPrevious(),
      centerPostIndex: centerPostIndex,
      dividerPostIndex: dividerPostIndex,
      onFirstVisiblePostChanged: _updateStreamIndexForPostNumber,
      onVisiblePostsChanged: _updateVisiblePosts,
      onScrollIndexMappingChanged: _controller.updateScrollIndexMapping,
      onScrollIndexToPostNumberChanged:
          _controller.updateScrollIndexToPostNumber,
      onPostSegmentRangesChanged: _controller.updatePostSegmentRanges,
      onJumpToPost: _jumpToPostWithHistory,
      onReply: _handleReply,
      onEdit: _handleEdit,
      onShareAsImage: _sharePostAsImage,
      onRefreshPost: _handleRefreshPost,
      onSolutionChanged: _handleSolutionChanged,
      onQuoteSelection: isLoggedIn ? _handleQuoteSelection : null,
      onQuoteImage: isLoggedIn ? _handleImageQuote : null,
      onScrollNotification: _controller.handleScrollNotification,
      onPointerScroll: _controller.handlePointerScroll,
      onFillGapBefore: (postId) => notifier.fillGapBefore(postId),
      onFillGapAfter: (postId) => notifier.fillGapAfter(postId),
      onExpandHiddenPost: (postId) => notifier.expandHiddenPost(postId),
      useReplyDialog: notifier.isTopLevelMode,
      onShowPostDetail: (post) => showPostRepliesSheet(
        context: context,
        post: post,
        topicId: widget.topicId,
        onJumpToPost: _jumpToPostWithHistory,
      ),
      onMentionUser: (isLoggedIn && !detail.closed) ? _handleMentionUser : null,
      extraBottomPaddingListenable: _dockedInset,
      contentHorizontalPadding: contentHorizontalPadding,
    );

    scrollView = DesktopRefreshIndicator(
      refreshNotifier: widget.embeddedMode
          ? detailRefreshNotifier
          : desktopRefreshNotifier,
      onRefresh: _handleRefresh,
      notificationPredicate: (notification) {
        if (!hasFirstPost) return false;
        if (notification.depth != 0) return false;
        return true;
      },
      child: scrollView,
    );

    // 定位完成时直接返回 child（零 Opacity saveLayer）；仅跳转未定位完成时用 Visibility 隐藏
    return ValueListenableBuilder<bool>(
      valueListenable: _controller.isPositionedNotifier,
      builder: (context, isPositioned, child) {
        if (isPositioned) return child!;
        return Visibility(
          visible: false,
          maintainSize: true,
          maintainAnimation: true,
          maintainState: true,
          child: child!,
        );
      },
      child: scrollView,
    );
  }
}

/// 隔离 topicSessionProvider（每 3s 已读上报），避免触发 TopicDetailPage / TopicPostList 整树重建
class _TopicSessionReadSync extends ConsumerWidget {
  final int topicId;
  final List<Post> posts;
  final ValueChanged<Set<int>> onReadPostNumbersChanged;

  const _TopicSessionReadSync({
    required this.topicId,
    required this.posts,
    required this.onReadPostNumbersChanged,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final sessionState = ref.watch(topicSessionProvider(topicId));
    if (posts.isNotEmpty) {
      final readPostNumbers = <int>{};
      for (final post in posts) {
        if (post.read) {
          readPostNumbers.add(post.postNumber);
        }
      }
      readPostNumbers.addAll(sessionState.readPostNumbers);
      onReadPostNumbersChanged(readPostNumbers);
    }
    return const SizedBox.shrink();
  }
}

/// 隔离 topicAiChatProvider 保活：仅用 ref.listen 保持 autoDispose 存活，流式 token 零 rebuild
class _TopicAiChatKeepAlive extends ConsumerWidget {
  final int topicId;

  const _TopicAiChatKeepAlive({required this.topicId});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    ref.listen(topicAiChatProvider(topicId), (_, _) {});
    return const SizedBox.shrink();
  }
}

/// 保持 PageView 子页面存活，防止离屏时 state 被销毁导致滚动位置丢失
class _KeepAlivePage extends StatefulWidget {
  final Widget child;
  const _KeepAlivePage({required this.child});

  @override
  State<_KeepAlivePage> createState() => _KeepAlivePageState();
}

class _KeepAlivePageState extends State<_KeepAlivePage>
    with AutomaticKeepAliveClientMixin {
  @override
  bool get wantKeepAlive => true;

  @override
  Widget build(BuildContext context) {
    super.build(context);
    return widget.child;
  }
}
