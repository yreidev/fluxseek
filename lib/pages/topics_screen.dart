import 'dart:io';

import 'package:app_icons/app_icons.dart';
import 'package:common_ui/common_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:uuid/uuid.dart';

import '../l10n/s.dart';
import '../navigation/nav_action_bus.dart';
import '../providers/nodeseek_providers.dart';
import '../providers/preferences_provider.dart';
import '../providers/selected_topic_provider.dart';
import '../providers/shortcut_provider.dart';
import '../utils/blur_config.dart';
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
          ref.read(fabRefreshModeProvider.notifier).state = false;
          ref.read(scrollToTopProvider.notifier).trigger();
          break;
        case NavAction.refresh:
          ref.read(fabRefreshModeProvider.notifier).state = false;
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
      masterFloatingActionButton: isLoggedIn
          ? _TopicsFab(
              onCreateTopic: () => _createTopic(context, ref),
              onOpenDrafts: () => _openDrafts(context),
            )
          : null,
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

/// 首页 FAB：向上滚动时切换为刷新按钮，正常模式下点击展开 Speed Dial 菜单
class _TopicsFab extends ConsumerStatefulWidget {
  const _TopicsFab({required this.onCreateTopic, required this.onOpenDrafts});

  final VoidCallback onCreateTopic;
  final VoidCallback onOpenDrafts;

  @override
  ConsumerState<_TopicsFab> createState() => _TopicsFabState();
}

class _TopicsFabState extends ConsumerState<_TopicsFab>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;
  late final Animation<double> _expandAnimation;
  final LayerLink _layerLink = LayerLink();
  bool _isExpanded = false;
  OverlayEntry? _overlayEntry;
  VoidCallback? _releaseBlurSuspension;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      duration: const Duration(milliseconds: 200),
      vsync: this,
    );
    _expandAnimation = CurvedAnimation(
      parent: _controller,
      curve: Curves.easeOut,
    );
  }

  @override
  void dispose() {
    _removeOverlay();
    _controller.dispose();
    super.dispose();
  }

  void _toggle() {
    if (_isExpanded) {
      _close();
    } else {
      setState(() => _isExpanded = true);
      _controller.forward();
      _showOverlay();
      HapticFeedback.lightImpact();
    }
  }

  void _close({bool immediately = false}) {
    if (!_isExpanded) return;
    setState(() => _isExpanded = false);
    if (immediately) {
      _controller.stop();
      _controller.value = 0;
      _removeOverlay();
      return;
    }
    _controller.reverse().then((_) {
      _removeOverlay();
    });
  }

  void _showOverlay() {
    _removeOverlay();
    final theme = Theme.of(context);
    final dialogBlur = ProviderScope.containerOf(
      context,
      listen: false,
    ).read(preferencesProvider).dialogBlur;

    final showRail = Responsive.showNavigationRail(context);
    final hasAcrylic = Platform.isMacOS || Platform.isWindows;
    final blurLeftInset = (showRail && hasAcrylic) ? 72.0 : 0.0;
    final barrierColor = dialogBlur
        ? blurBarrierColor(Theme.of(context).brightness)
        : Colors.black26;

    if (dialogBlur) {
      _releaseBlurSuspension = ModalBlurCoordinator.acquire();
    }

    _overlayEntry = OverlayEntry(
      builder: (context) => Stack(
        children: [
          GestureDetector(
            onTap: _close,
            behavior: HitTestBehavior.opaque,
            child: FadeTransition(
              opacity: _expandAnimation,
              child: ColoredBox(
                color: barrierColor,
                child: const SizedBox.expand(),
              ),
            ),
          ),
          if (dialogBlur && blurLeftInset > 0)
            Positioned(
              left: 0,
              top: 0,
              bottom: 0,
              width: blurLeftInset,
              child: IgnorePointer(
                child: FadeTransition(
                  opacity: _expandAnimation,
                  child: ColoredBox(
                    color: Theme.of(context).colorScheme.surfaceDim,
                  ),
                ),
              ),
            ),
          if (dialogBlur)
            Positioned.fill(
              left: blurLeftInset,
              child: IgnorePointer(
                child: buildFixedSigmaBlurLayer(
                  opacity: _expandAnimation,
                  scene: ModalBlurScene.dialog,
                ),
              ),
            ),
          if (dialogBlur)
            CompositedTransformFollower(
              link: _layerLink,
              showWhenUnlinked: false,
              targetAnchor: Alignment.center,
              followerAnchor: Alignment.center,
              child: FloatingActionButton(
                heroTag: null,
                onPressed: _close,
                child: AnimatedRotation(
                  turns: 0.125,
                  duration: const Duration(milliseconds: 200),
                  child: const Icon(Symbols.add_rounded),
                ),
              ),
            ),
          CompositedTransformFollower(
            link: _layerLink,
            showWhenUnlinked: false,
            targetAnchor: Alignment.topRight,
            followerAnchor: Alignment.bottomRight,
            offset: const Offset(0, -16),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                _buildMiniAction(
                  icon: Symbols.drafts_rounded,
                  label: context.l10n.topicsScreen_myDrafts,
                  onTap: () {
                    _close(immediately: true);
                    widget.onOpenDrafts();
                  },
                  theme: theme,
                ),
                const SizedBox(height: 12),
                _buildMiniAction(
                  icon: Symbols.edit_rounded,
                  label: context.l10n.topicsScreen_createTopic,
                  onTap: () {
                    _close(immediately: true);
                    widget.onCreateTopic();
                  },
                  theme: theme,
                ),
              ],
            ),
          ),
        ],
      ),
    );
    Overlay.of(context).insert(_overlayEntry!);
  }

  void _removeOverlay() {
    _overlayEntry?.remove();
    _overlayEntry?.dispose();
    _overlayEntry = null;
    _releaseBlurSuspension?.call();
    _releaseBlurSuspension = null;
  }

  void _refreshTopics() {
    ref.read(fabRefreshModeProvider.notifier).state = false;
    ref.read(scrollToTopProvider.notifier).trigger();
    ref.read(fabRefreshSignalProvider.notifier).trigger();
  }

  @override
  Widget build(BuildContext context) {
    final showRefresh = ref.watch(fabRefreshModeProvider);

    if (showRefresh && _isExpanded) {
      _close();
    }

    if (showRefresh) {
      return FloatingActionButton(
        heroTag: 'createTopic',
        onPressed: _refreshTopics,
        child: const Icon(Symbols.refresh_rounded),
      );
    }

    final dialogBlur = ref.watch(
      preferencesProvider.select((p) => p.dialogBlur),
    );
    final hideFab = _isExpanded && dialogBlur;

    return CompositedTransformTarget(
      link: _layerLink,
      child: Visibility(
        visible: !hideFab,
        maintainSize: true,
        maintainAnimation: true,
        maintainState: true,
        child: FloatingActionButton(
          heroTag: 'createTopic',
          onPressed: _toggle,
          child: AnimatedRotation(
            turns: _isExpanded ? 0.125 : 0,
            duration: const Duration(milliseconds: 200),
            child: const Icon(Symbols.add_rounded),
          ),
        ),
      ),
    );
  }

  Widget _buildMiniAction({
    required IconData icon,
    required String label,
    required VoidCallback onTap,
    required ThemeData theme,
  }) {
    return FadeTransition(
      opacity: _expandAnimation,
      child: SlideTransition(
        position: Tween<Offset>(
          begin: const Offset(0, 0.5),
          end: Offset.zero,
        ).animate(_expandAnimation),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Material(
              color: theme.colorScheme.surfaceContainerHigh,
              shape: RoundedSuperellipseBorder(
                borderRadius: context.shapes.borderRadius(8),
              ),
              elevation: 2,
              child: InkWell(
                customBorder: RoundedSuperellipseBorder(
                  borderRadius: context.shapes.borderRadius(8),
                ),
                onTap: onTap,
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 8,
                  ),
                  child: Text(
                    label,
                    style: theme.textTheme.labelLarge?.copyWith(
                      color: theme.colorScheme.onSurface,
                    ),
                  ),
                ),
              ),
            ),
            const SizedBox(width: 12),
            FloatingActionButton.small(
              heroTag: 'fab_$label',
              onPressed: onTap,
              child: Icon(icon),
            ),
          ],
        ),
      ),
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
