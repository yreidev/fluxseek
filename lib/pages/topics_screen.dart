import 'package:app_icons/app_icons.dart';
import 'package:common_ui/common_ui.dart';
import 'package:flutter/rendering.dart' show MatrixUtils, RenderStack;
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:m3e_ui/m3e_ui.dart';
import 'package:material_ui/material_ui.dart';
import 'package:uuid/uuid.dart';

import '../l10n/s.dart';
import '../models/shortcut_binding.dart';
import '../navigation/nav_action_bus.dart';
import '../providers/nodeseek_providers.dart';
import '../providers/preferences_provider.dart';
import '../providers/selected_topic_provider.dart';
import '../providers/shortcut_provider.dart';
import '../utils/platform_utils.dart';
import '../utils/responsive.dart';
import '../widgets/layout/master_detail_layout.dart';
import 'create_topic_page.dart';
import 'drafts_page.dart';
import 'topic_detail_page/topic_detail_page.dart';
import 'topics_page.dart';

/// 话题屏幕
/// 在手机上显示单栏列表，平板上显示 Master-Detail 双栏
class TopicsScreen extends ConsumerStatefulWidget {
  const TopicsScreen({super.key, this.isActive = true});

  /// 是否为当前活跃的 tab（IndexedStack 中非活跃时跳过导航）
  final bool isActive;

  @override
  ConsumerState<TopicsScreen> createState() => _TopicsScreenState();
}

class _TopicsScreenState extends ConsumerState<TopicsScreen> {
  bool? _lastCanShowDetailPane;
  bool _isAutoSwitching = false;

  String? _activeInstanceId;
  int? _activeTopicId;

  String _getOrCreateInstanceId(int topicId, {String? existingInstanceId}) {
    if (existingInstanceId != null) {
      _activeTopicId = topicId;
      _activeInstanceId = existingInstanceId;
      return existingInstanceId;
    }
    if (_activeTopicId != topicId) {
      _activeTopicId = topicId;
      _activeInstanceId = const Uuid().v4();
    }
    return _activeInstanceId!;
  }

  void _maybePushDetail(
    SelectedTopicState selectedTopic,
    bool canShowDetailPane,
  ) {
    if (_isAutoSwitching) return;

    if (!widget.isActive) {
      _lastCanShowDetailPane = canShowDetailPane;
      return;
    }

    final route = ModalRoute.of(context);
    if (route != null && !route.isCurrent) {
      if (!canShowDetailPane && selectedTopic.hasSelection) {
        _activeTopicId = null;
        _activeInstanceId = null;
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) ref.read(selectedTopicProvider.notifier).clear();
        });
      }
      _lastCanShowDetailPane = canShowDetailPane;
      return;
    }

    final previous = _lastCanShowDetailPane;
    _lastCanShowDetailPane = canShowDetailPane;

    if (!canShowDetailPane &&
        selectedTopic.hasSelection &&
        (previous == null || previous == true)) {
      final topicId = selectedTopic.topicId;
      if (topicId == null) return;

      final instanceId = _getOrCreateInstanceId(topicId);
      final scrollPosition =
          ref.read(detailScrollPositionProvider(topicId)) ??
          selectedTopic.scrollToPostNumber;

      _isAutoSwitching = true;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        final navigator = Navigator.of(context);
        ref.read(selectedTopicProvider.notifier).clear();
        navigator
            .push(
              InteractionPageRoute(
                builder: (_) => TopicDetailPage(
                  topicId: topicId,
                  initialTitle: selectedTopic.initialTitle,
                  scrollToPostNumber: scrollPosition,
                  autoSwitchToMasterDetail: true,
                  instanceId: instanceId,
                ),
              ),
            )
            .whenComplete(() {
              if (mounted) {
                setState(() => _isAutoSwitching = false);
              }
            });
      });
      return;
    }
  }

  @override
  Widget build(BuildContext context) {
    final selectedTopic = ref.watch(selectedTopicProvider);
    final canShowDetailPane = MasterDetailLayout.canShowBothPanesFor(context);
    final isLoggedIn = ref.watch(
      currentUserProvider.select((a) => a.value != null),
    );

    ref.listen(navActionBusProvider, (_, event) {
      if (event == null) return;
      if (event.targetId != NavEntryIds.home) return;
      if (!widget.isActive) return;
      switch (event.action) {
        case NavAction.scrollToTop:
          ref.read(scrollToTopProvider.notifier).trigger();
          break;
        case NavAction.refresh:
          ref.read(scrollToTopProvider.notifier).trigger();
          ref.read(fabRefreshSignalProvider.notifier).trigger();
          ref.resetNavScrollProgress(NavEntryIds.home);
          break;
      }
    });

    _maybePushDetail(selectedTopic, canShowDetailPane);

    return MasterDetailLayout(
      master: _wrapPaneTap(
        ActivePane.master,
        TopicsPage(isActive: widget.isActive),
      ),
      detail: selectedTopic.hasSelection && canShowDetailPane
          ? _wrapPaneTap(
              ActivePane.detail,
              TopicDetailPane(
                key: ValueKey(selectedTopic.topicId),
                topicId: selectedTopic.topicId!,
                parentActive: widget.isActive,
                instanceId: _getOrCreateInstanceId(
                  selectedTopic.topicId!,
                  existingInstanceId: selectedTopic.instanceId,
                ),
                initialTitle: selectedTopic.initialTitle,
                scrollToPostNumber: selectedTopic.scrollToPostNumber,
              ),
            )
          : null,
      masterFloatingActionButton: _TopicsFab(
        canCreate: isLoggedIn,
        isActive:
            widget.isActive &&
            (!selectedTopic.hasSelection || canShowDetailPane),
        onRefresh: () {
          ref.read(scrollToTopProvider.notifier).trigger();
          ref.read(fabRefreshSignalProvider.notifier).trigger();
          ref.resetNavScrollProgress(NavEntryIds.home);
        },
        onCreateTopic: () => _createTopic(context, ref),
        onOpenDrafts: () => _openDrafts(context),
      ),
    );
  }

  Widget _wrapPaneTap(ActivePane pane, Widget child) {
    if (!PlatformUtils.isDesktop) return child;
    return Listener(
      behavior: HitTestBehavior.translucent,
      onPointerDown: (_) {
        if (ref.read(activePaneProvider) != pane) {
          ref.read(activePaneProvider.notifier).state = pane;
        }
      },
      child: _PaneActiveIndicator(pane: pane, child: child),
    );
  }

  void _openDrafts(BuildContext context) {
    Navigator.push(
      context,
      InteractionPageRoute(builder: (_) => const DraftsPage()),
    );
  }

  Future<void> _createTopic(BuildContext context, WidgetRef ref) async {
    final categoryId = ref.read(currentTabCategoryIdProvider);
    final tags = ref.read(tabTagsProvider(categoryId));
    final topicId = await Navigator.push<int>(
      context,
      InteractionPageRoute(
        builder: (_) => CreateTopicPage(
          initialCategoryId: categoryId,
          initialTags: tags.isNotEmpty ? tags : null,
        ),
      ),
    );
    if (topicId != null && context.mounted) {
      ref.invalidate(topicListProvider(null));

      final canShowDetailPane = MasterDetailLayout.canShowBothPanesFor(context);
      if (canShowDetailPane) {
        ref.read(selectedTopicProvider.notifier).select(topicId: topicId);
      } else {
        Navigator.of(context).push(
          InteractionPageRoute(
            builder: (_) => TopicDetailPage(
              topicId: topicId,
              autoSwitchToMasterDetail: true,
            ),
          ),
        );
      }
    }
  }
}

/// 首页固定创作入口与独立刷新工具（1:1 对齐 FluxDO M3E FAB Menu 风格）。
class _TopicsFab extends ConsumerStatefulWidget {
  const _TopicsFab({
    required this.onRefresh,
    required this.onCreateTopic,
    required this.onOpenDrafts,
    this.canCreate = true,
    this.isActive = true,
  });

  final VoidCallback onRefresh;
  final VoidCallback onCreateTopic;
  final VoidCallback onOpenDrafts;
  final bool canCreate;
  final bool isActive;

  @override
  ConsumerState<_TopicsFab> createState() => _TopicsFabState();
}

class _TopicsFabState extends ConsumerState<_TopicsFab>
    with TickerProviderStateMixin {
  final _portal = OverlayPortalController();
  final _tapGroup = Object();
  final _triggerFocus = FocusNode();
  final _menuFocus = FocusNode();
  late final AnimationController _appearanceScale;
  late final AnimationController _appearanceAlpha;
  late final Listenable _appearance;
  bool _present = false;
  bool _reduceMotion = false;
  bool _closeQueued = false;
  bool _hiddenWhileTickerMuted = false;
  double _scrollVisibility = 1;
  late final ShortcutSurfaceBinding _shortcutSurface;

  LocalHistoryEntry? _history;
  bool _expanded = false;

  @override
  void initState() {
    super.initState();
    _appearanceScale = AnimationController.unbounded(vsync: this);
    _appearanceAlpha = AnimationController.unbounded(vsync: this);
    _appearance = Listenable.merge([_appearanceScale, _appearanceAlpha]);
    _shortcutSurface = ShortcutSurfaceBinding(
      ref: ref,
      id: 'home.fabMenu',
      triggerAction: ShortcutAction.createTopic,
    );
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _syncAppearance();
  }

  @override
  void didUpdateWidget(covariant _TopicsFab oldWidget) {
    super.didUpdateWidget(oldWidget);
    _syncAppearance();
  }

  void _syncAppearance() {
    final routeVisible = ModalRoute.isCurrentOf(context) ?? true;
    final present = widget.isActive && routeVisible;
    final reduceMotion =
        !M3eFlags.of(context).enabled ||
        MediaQuery.disableAnimationsOf(context) ||
        MediaQuery.reduceMotionOf(context);
    if (!present && !TickerMode.valuesOf(context).enabled) {
      _hiddenWhileTickerMuted = true;
    }
    if (present && _hiddenWhileTickerMuted) {
      _hiddenWhileTickerMuted = false;
      _appearanceScale.value = 0;
      _appearanceAlpha.value = 0;
    }
    if (present != _present || reduceMotion != _reduceMotion) {
      _present = present;
      _reduceMotion = reduceMotion;
      final target = present ? 1.0 : 0.0;
      if (reduceMotion) {
        _appearanceScale.value = target;
        _appearanceAlpha.value = target;
      } else {
        M3eMotion.fastSpatial.animateTo(_appearanceScale, target);
        M3eMotion.fastEffects.animateTo(_appearanceAlpha, target);
      }
    }
    if ((!present || !widget.canCreate) && _portal.isShowing) {
      _queueHiddenMenuClose();
    }
  }

  void _queueHiddenMenuClose() {
    if (_closeQueued) return;
    _closeQueued = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _closeQueued = false;
      if (!mounted) return;
      if (_expanded) {
        _close(immediately: true, restoreFocus: false);
      } else {
        _onMenuDismissed();
      }
    });
  }

  @override
  void dispose() {
    final history = _history;
    _history = null;
    history?.remove();
    _shortcutSurface.disposeDeferred();
    _appearanceScale.dispose();
    _appearanceAlpha.dispose();
    _triggerFocus.dispose();
    _menuFocus.dispose();
    super.dispose();
  }

  void _onMenuDismissed() {
    if (mounted && !_expanded && _portal.isShowing) setState(_portal.hide);
  }

  void _toggle() {
    if (!_present || _scrollVisibility < 1) return;
    if (_expanded) {
      _close();
      return;
    }
    setState(() => _expanded = true);
    final route = ModalRoute.of(context);
    if (route != null) {
      final entry = LocalHistoryEntry(
        impliesAppBarDismissal: false,
        onRemove: () {
          if (_history == null) return;
          _history = null;
          if (mounted) _close();
        },
      );
      _history = entry;
      route.addLocalHistoryEntry(entry);
    }
    _shortcutSurface.register(context, onClose: _scheduleClose);
    _portal.show();
    _menuFocus.requestFocus();
    HapticFeedback.lightImpact();
  }

  void _scheduleClose() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && _expanded) _close();
    });
    WidgetsBinding.instance.scheduleFrame();
  }

  void _close({bool immediately = false, bool restoreFocus = true}) {
    final history = _history;
    _history = null;
    history?.remove();
    if (!_expanded) return;
    setState(() => _expanded = false);
    _shortcutSurface.clearDeferred();
    if (restoreFocus) _triggerFocus.requestFocus();
    if (immediately || _reduceMotion) _portal.hide();
  }

  void _select(VoidCallback action) {
    _close(immediately: true, restoreFocus: false);
    action();
  }

  @override
  Widget build(BuildContext context) {
    final hideBarOnScroll = ref.watch(
      preferencesProvider.select((p) => p.hideBarOnScroll),
    );
    final showRefresh = ref.watch(
      preferencesProvider.select((p) => p.homeRefreshButton),
    );
    if (!showRefresh && !widget.canCreate) {
      return const SizedBox.shrink();
    }

    final barVisibilityListenable = ref.watch(barVisibilityListenableProvider);
    final showBottomNav = Responsive.showBottomNavigation(context);
    final media = MediaQuery.of(context);
    final barHeight = (media.padding.bottom - media.viewPadding.bottom).clamp(
      0.0,
      double.infinity,
    );
    final refreshCovered = widget.canCreate && _portal.isShowing;
    final refreshStyle = IconButton.styleFrom(
      backgroundColor: Theme.of(context).colorScheme.surfaceContainerHigh,
      minimumSize: const Size.square(48),
    );

    return ValueListenableBuilder<double>(
      valueListenable: barVisibilityListenable,
      builder: (context, rawBarVisibility, _) {
        final barVisibility = rawBarVisibility.clamp(0.0, 1.0);
        final visibility =
            showBottomNav && (hideBarOnScroll || barVisibility == 0)
            ? barVisibility
            : 1.0;
        _scrollVisibility = visibility;
        if (_portal.isShowing && visibility < 1) _queueHiddenMenuClose();

        final controls = TapRegion(
          groupId: _tapGroup,
          onTapOutside: (_) {
            if (_expanded) _close(restoreFocus: false);
          },
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              // 展开时由菜单占据辅助按钮区域，保留槽位避免主按钮跳动。
              if (showRefresh)
                ExcludeFocus(
                  excluding: refreshCovered,
                  child: ExcludeSemantics(
                    excluding: refreshCovered,
                    child: IgnorePointer(
                      ignoring: refreshCovered,
                      child: Opacity(
                        opacity: refreshCovered ? 0 : 1,
                        child: SizedBox(
                          width: 56,
                          height: 48,
                          child: Center(
                            child: _appear(
                              id: 'refresh',
                              visibility: visibility,
                              child: IconButton.filledTonal(
                                key: const ValueKey('topics-refresh'),
                                tooltip: context.l10n.common_refresh,
                                style:
                                    IconButtonTheme.of(
                                      context,
                                    ).style?.merge(refreshStyle) ??
                                    refreshStyle,
                                onPressed: widget.onRefresh,
                                icon: const Icon(Symbols.refresh_rounded),
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              if (widget.canCreate) ...[
                if (showRefresh) const SizedBox(height: 12),
                OverlayPortal.overlayChildLayoutBuilder(
                  controller: _portal,
                  overlayChildBuilder: _buildMenu,
                  child: SizedBox(
                    width: 56,
                    height: 56,
                    child: Center(
                      child: _appear(
                        id: 'create',
                        visibility: visibility,
                        child: M3eFabMenuButton(
                          key: const ValueKey('topics-create-menu'),
                          expanded: _expanded,
                          focusNode: _triggerFocus,
                          tooltip: _expanded
                              ? context.l10n.common_close
                              : context.l10n.topicsScreen_createTopic,
                          icon: const Icon(Symbols.add_rounded),
                          closeIcon: const Icon(Symbols.close_rounded),
                          onPressed: _toggle,
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            ],
          ),
        );

        final interactive = _present && visibility == 1;
        // MasterDetailLayout 已按 padding.bottom（含底栏槽高）定位：
        // 底栏隐藏时向下平移跟随底栏滑出，避免悬空停留在半空。
        return Transform.translate(
          offset: Offset(0, barHeight * (1.0 - visibility)),
          child: IgnorePointer(
            ignoring: !interactive,
            child: ExcludeFocus(
              excluding: !interactive,
              child: ExcludeSemantics(excluding: !interactive, child: controls),
            ),
          ),
        );
      },
    );
  }

  Widget _appear({
    required String id,
    required double visibility,
    required Widget child,
  }) {
    return AnimatedBuilder(
      animation: _appearance,
      child: child,
      builder: (context, child) {
        final opacity = _appearanceAlpha.value.clamp(0.0, 1.0) * visibility;
        final scale = (0.2 + 0.8 * _appearanceScale.value) * visibility;
        return Opacity(
          key: ValueKey('topics-$id-appearance-opacity'),
          opacity: opacity,
          child: Transform.scale(
            key: ValueKey('topics-$id-appearance-scale'),
            scale: _reduceMotion ? 1 : scale,
            alignment: Alignment.center,
            child: child,
          ),
        );
      },
    );
  }

  Widget _buildMenu(BuildContext context, OverlayChildLayoutInfo layout) {
    final media = MediaQuery.of(context);
    final anchor = MatrixUtils.transformPoint(
      layout.childPaintTransform,
      layout.childSize.topRight(Offset.zero),
    );
    final pane = this.context.findAncestorRenderObjectOfType<RenderStack>();
    final overlay = Overlay.of(this.context).context.findRenderObject();
    final paneLeft =
        pane?.localToGlobal(Offset.zero, ancestor: overlay).dx ?? 0;
    final availableWidth = anchor.dx - paneLeft - 16;
    final menuBottom = anchor.dy - 8;
    final availableHeight = menuBottom - media.viewPadding.top - 16;
    final menuVisible = _present && _scrollVisibility == 1;
    return Stack(
      children: [
        Positioned(
          right: layout.overlaySize.width - anchor.dx,
          bottom: layout.overlaySize.height - menuBottom,
          child: Visibility(
            visible: menuVisible,
            maintainState: true,
            child: TapRegion(
              groupId: _tapGroup,
              child: FocusScope(
                child: Focus(
                  focusNode: _menuFocus,
                  onKeyEvent: (_, event) {
                    if (event is KeyDownEvent &&
                        event.logicalKey == LogicalKeyboardKey.escape) {
                      _scheduleClose();
                      return KeyEventResult.handled;
                    }
                    return KeyEventResult.ignored;
                  },
                  child: ConstrainedBox(
                    constraints: BoxConstraints(
                      maxWidth: availableWidth.clamp(0.0, 320.0),
                      maxHeight: availableHeight.clamp(0.0, media.size.height),
                    ),
                    child: SingleChildScrollView(
                      reverse: true,
                      child: M3eFabMenuItems(
                        expanded: _expanded,
                        onDismissed: _onMenuDismissed,
                        iconAlignment: IconAlignment.end,
                        items: [
                          M3eFabMenuItem(
                            label: Text(context.l10n.topicsScreen_myDrafts),
                            icon: const Icon(Symbols.drafts_rounded, size: 24),
                            onPressed: () => _select(widget.onOpenDrafts),
                          ),
                          M3eFabMenuItem(
                            label: Text(context.l10n.topicsScreen_createTopic),
                            icon: const Icon(Symbols.edit_rounded, size: 24),
                            onPressed: () => _select(widget.onCreateTopic),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }
}

/// 面板活跃 HUD 指示器
class _PaneActiveIndicator extends ConsumerStatefulWidget {
  final ActivePane pane;
  final Widget child;

  const _PaneActiveIndicator({required this.pane, required this.child});

  @override
  ConsumerState<_PaneActiveIndicator> createState() =>
      _PaneActiveIndicatorState();
}

class _PaneActiveIndicatorState extends ConsumerState<_PaneActiveIndicator>
    with SingleTickerProviderStateMixin {
  late final AnimationController _anim;

  @override
  void initState() {
    super.initState();
    _anim = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 200),
      reverseDuration: const Duration(milliseconds: 400),
    );
  }

  @override
  void dispose() {
    _anim.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    ref.listen(paneSwitchSignalProvider, (prev, next) {
      if (prev != next && ref.read(activePaneProvider) == widget.pane) {
        _anim.forward(from: 0).then((_) {
          Future.delayed(const Duration(milliseconds: 800), () {
            if (mounted) _anim.reverse();
          });
        });
      }
    });

    final theme = Theme.of(context);
    final label = widget.pane == ActivePane.master
        ? context.l10n.shortcuts_navigation
        : context.l10n.shortcuts_content;
    final icon = widget.pane == ActivePane.master
        ? Symbols.list_rounded
        : Symbols.article_rounded;

    return Stack(
      children: [
        widget.child,
        Positioned.fill(
          child: IgnorePointer(
            child: Center(
              child: FadeTransition(
                opacity: _anim,
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 20,
                    vertical: 14,
                  ),
                  decoration: ShapeDecoration(
                    color: theme.colorScheme.inverseSurface.withValues(
                      alpha: 0.8,
                    ),
                    shape: RoundedSuperellipseBorder(
                      borderRadius: context.shapes.borderRadius(12),
                    ),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        icon,
                        size: 18,
                        color: theme.colorScheme.onInverseSurface,
                      ),
                      const SizedBox(width: 8),
                      Text(
                        label,
                        style: theme.textTheme.labelLarge?.copyWith(
                          color: theme.colorScheme.onInverseSurface,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }
}

/// 话题详情面板（用于双栏模式，不包含返回按钮）
class TopicDetailPane extends ConsumerWidget {
  const TopicDetailPane({
    super.key,
    required this.topicId,
    required this.parentActive,
    this.instanceId,
    this.initialTitle,
    this.scrollToPostNumber,
  });

  final int topicId;
  final bool parentActive;
  final String? instanceId;
  final String? initialTitle;
  final int? scrollToPostNumber;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return TopicDetailPage(
      topicId: topicId,
      instanceId: instanceId,
      initialTitle: initialTitle,
      scrollToPostNumber: scrollToPostNumber,
      embeddedMode: true,
      parentActive: parentActive,
    );
  }
}
