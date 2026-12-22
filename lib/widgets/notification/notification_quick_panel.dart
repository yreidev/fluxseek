import 'package:app_icons/app_icons.dart';
import 'package:common_ui/common_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../l10n/s.dart';
import '../../models/notification.dart';
import '../../models/shortcut_binding.dart';
import '../../pages/notifications_page.dart';
import '../../providers/nodeseek_providers.dart';
import '../../providers/preferences_provider.dart';
import '../../providers/shortcut_provider.dart';
import '../../services/toast_service.dart';
import '../../utils/blur_config.dart';
import '../../utils/notification_navigation.dart';
import '../../utils/responsive.dart';
import 'notification_item.dart';
import 'notification_list_skeleton.dart';

/// 通知分类 Tab（适配 NodeSeek 双原生频道：reply-to-me / at-me）。
enum NotificationCategoryTab { all, replies, mentions }

/// 按分类过滤通知列表。
List<NodeSeekNotification> filterNotificationsByTab(
  List<NodeSeekNotification> items,
  NotificationCategoryTab tab, {
  bool unreadOnly = false,
}) {
  return items
      .where((item) {
        if (unreadOnly && item.read) return false;
        switch (tab) {
          case NotificationCategoryTab.all:
            return true;
          case NotificationCategoryTab.replies:
            return item.notificationType == NotificationType.replied ||
                item.notificationType == NotificationType.quoted ||
                item.notificationType == NotificationType.followingReplied;
          case NotificationCategoryTab.mentions:
            return item.notificationType == NotificationType.mentioned ||
                item.notificationType == NotificationType.groupMentioned ||
                item.notificationType == NotificationType.chatMention;
        }
      })
      .toList(growable: false);
}

/// 统计各分类未读数量。
Map<NotificationCategoryTab, int> countUnreadByTab(
  List<NodeSeekNotification> items,
) {
  var all = 0;
  var replies = 0;
  var mentions = 0;
  for (final item in items) {
    if (item.read) continue;
    all++;
    switch (item.notificationType) {
      case NotificationType.replied:
      case NotificationType.quoted:
      case NotificationType.followingReplied:
        replies++;
      case NotificationType.mentioned:
      case NotificationType.groupMentioned:
      case NotificationType.chatMention:
        mentions++;
      default:
        break;
    }
  }
  return {
    NotificationCategoryTab.all: all,
    NotificationCategoryTab.replies: replies,
    NotificationCategoryTab.mentions: mentions,
  };
}

/// 通知快捷面板控制器。
///
/// - 宽屏侧栏模式：在 widget 树中渲染（低于路由层，新页面自然覆盖）
/// - 手机模式：独立锚定 `_mobileRoute`，`dismiss()` 使用 `removeRoute` 而非 `pop()`，
///   防止点击通知推入详情页后关闭面板时误把详情页 pop 掉！
class NotificationQuickPanel {
  NotificationQuickPanel._();

  static final ValueNotifier<bool> _visible = ValueNotifier(false);
  static ValueNotifier<bool> get visible => _visible;

  static Route<dynamic>? _mobileRoute;
  static NavigatorState? _mobileNavigator;

  static bool get isVisible =>
      _visible.value || (_mobileRoute?.isActive ?? false);

  /// 弹出或关闭快捷面板。
  static Future<void> show(BuildContext context) {
    if (Responsive.showNavigationRail(context)) {
      _visible.value = !_visible.value;
      return Future.value();
    }

    if (_mobileRoute != null && _mobileRoute!.isActive) {
      dismiss();
      return Future.value();
    }

    final navigator = Navigator.of(context, rootNavigator: true);
    final enableBlur = ProviderScope.containerOf(
      context,
      listen: false,
    ).read(preferencesProvider).dialogBlur;

    late final _AnchoredNotificationSheetRoute route;
    route = _AnchoredNotificationSheetRoute(
      enableBlur: enableBlur,
      barrierColor: enableBlur
          ? blurBarrierColor(Theme.of(context).brightness)
          : Colors.black26,
      builder: (_) => _MobileNotificationSheet(
        onRequestClose: () => _removeMobileRoute(route),
      ),
    );
    _mobileRoute = route;
    _mobileNavigator = navigator;
    return navigator.push(route).whenComplete(() {
      if (identical(_mobileRoute, route)) {
        _mobileRoute = null;
        _mobileNavigator = null;
      }
    });
  }

  /// 关闭面板（手机端严格使用 `removeRoute` 锚定移除，避免误 pop 新页面）。
  static void dismiss() {
    _visible.value = false;
    final route = _mobileRoute;
    if (route != null) {
      _removeMobileRoute(route);
    }
  }

  static void _removeMobileRoute(Route<dynamic> route) {
    final nav = _mobileNavigator ?? route.navigator;
    if (identical(_mobileRoute, route)) {
      _mobileRoute = null;
      _mobileNavigator = null;
    }
    if (nav != null && route.isActive) {
      nav.removeRoute(route);
    }
  }
}

/// 锚定式手机通知底栏路由：独立管理生命周期，不依赖栈顶位置。
class _AnchoredNotificationSheetRoute extends PopupRoute<void> {
  _AnchoredNotificationSheetRoute({
    required this.builder,
    required this.enableBlur,
    required this.barrierColor,
  });

  final WidgetBuilder builder;
  final bool enableBlur;

  @override
  final Color? barrierColor;

  @override
  bool get barrierDismissible => true;

  @override
  String? get barrierLabel => S.current.common_close;

  @override
  Duration get transitionDuration => const Duration(milliseconds: 260);

  @override
  Duration get reverseTransitionDuration => const Duration(milliseconds: 200);

  @override
  Widget buildPage(
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
  ) {
    return builder(context);
  }

  @override
  Widget buildTransitions(
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
    Widget child,
  ) {
    final curved = CurvedAnimation(
      parent: animation,
      curve: Curves.easeOutCubic,
      reverseCurve: Curves.easeInCubic,
    );
    return Stack(
      children: [
        if (enableBlur)
          Positioned.fill(
            child: IgnorePointer(
              child: AnimatedBuilder(
                animation: curved,
                builder: (context, _) {
                  final t = curved.value;
                  if (t <= 0) return const SizedBox.shrink();
                  return BackdropFilter(
                    filter: createBlurFilter(
                      (blurSigma * t).clamp(0.01, blurSigma),
                    ),
                    child: const SizedBox.expand(),
                  );
                },
              ),
            ),
          ),
        Align(
          alignment: Alignment.bottomCenter,
          child: SlideTransition(
            position: Tween<Offset>(
              begin: const Offset(0, 1),
              end: Offset.zero,
            ).animate(curved),
            child: child,
          ),
        ),
      ],
    );
  }
}

class _MobileNotificationSheet extends StatefulWidget {
  const _MobileNotificationSheet({required this.onRequestClose});

  final VoidCallback onRequestClose;

  @override
  State<_MobileNotificationSheet> createState() =>
      _MobileNotificationSheetState();
}

class _MobileNotificationSheetState extends State<_MobileNotificationSheet> {
  double _dragOffset = 0;

  void _onDragUpdate(DragUpdateDetails details) {
    final next = (_dragOffset + details.delta.dy).clamp(0.0, double.infinity);
    if (next == _dragOffset) return;
    setState(() => _dragOffset = next);
  }

  void _onDragEnd(DragEndDetails details, double panelHeight) {
    if (_dragOffset > panelHeight * 0.2 ||
        (details.primaryVelocity ?? 0) > 500) {
      widget.onRequestClose();
      return;
    }
    if (_dragOffset != 0) {
      setState(() => _dragOffset = 0);
    }
  }

  @override
  Widget build(BuildContext context) {
    final panelHeight = MediaQuery.sizeOf(context).height * 0.8;
    return Transform.translate(
      offset: Offset(0, _dragOffset),
      child: SizedBox(
        width: double.infinity,
        height: panelHeight,
        child: GlassSurfaceFrame(
          radius: 24,
          recipe: GlassRecipe.sheet,
          bottomFlat: true,
          child: Material(
            type: MaterialType.transparency,
            child: Column(
              children: [
                GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onVerticalDragUpdate: _onDragUpdate,
                  onVerticalDragEnd: (d) => _onDragEnd(d, panelHeight),
                  child: const SizedBox(
                    width: double.infinity,
                    child: _DragHandle(),
                  ),
                ),
                const Expanded(
                  child: _NotificationPanelContent(
                    padding: EdgeInsets.fromLTRB(16, 0, 8, 4),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// 侧栏模式通知面板（嵌入 widget 树，低于路由层，GlassSurface 悬浮玻璃卡片）。
class SidebarNotificationPanel extends ConsumerStatefulWidget {
  const SidebarNotificationPanel({super.key});

  @override
  ConsumerState<SidebarNotificationPanel> createState() =>
      _SidebarNotificationPanelState();
}

class _SidebarNotificationPanelState
    extends ConsumerState<SidebarNotificationPanel>
    with SingleTickerProviderStateMixin {
  late final AnimationController _animController;
  late final Animation<double> _animation;
  late final ShortcutSurfaceBinding _shortcutSurfaceBinding;
  bool _wasVisible = false;

  @override
  void initState() {
    super.initState();
    _shortcutSurfaceBinding = ShortcutSurfaceBinding(
      ref: ref,
      id: ShortcutSurfaceIds.notifications,
      triggerAction: ShortcutAction.toggleNotifications,
      repeatBehavior: ShortcutSurfaceRepeatBehavior.toggle,
    );
    _animController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 250),
    );
    _animation = CurvedAnimation(
      parent: _animController,
      curve: Curves.easeOutCubic,
      reverseCurve: Curves.easeInCubic,
    );
    _wasVisible = NotificationQuickPanel._visible.value;
    if (_wasVisible) {
      _animController.value = 1;
      _shortcutSurfaceBinding.registerDeferred(
        context,
        onClose: NotificationQuickPanel.dismiss,
      );
    }
    NotificationQuickPanel._visible.addListener(_onVisibilityChanged);
  }

  @override
  void dispose() {
    NotificationQuickPanel._visible.removeListener(_onVisibilityChanged);
    _shortcutSurfaceBinding.disposeDeferred();
    _animController.dispose();
    super.dispose();
  }

  void _onVisibilityChanged() {
    final isVisible = NotificationQuickPanel._visible.value;
    if (isVisible && !_wasVisible) {
      _animController.forward();
      _shortcutSurfaceBinding.register(
        context,
        onClose: NotificationQuickPanel.dismiss,
      );
    } else if (!isVisible && _wasVisible) {
      _animController.reverse();
      _shortcutSurfaceBinding.clear();
    }
    _wasVisible = isVisible;
  }

  @override
  Widget build(BuildContext context) {
    if (!Responsive.showNavigationRail(context)) {
      return const SizedBox.shrink();
    }

    return AnimatedBuilder(
      animation: _animation,
      builder: (context, _) {
        if (_animation.value == 0 && !_animController.isAnimating) {
          return const SizedBox.shrink();
        }

        final dialogBlur = ProviderScope.containerOf(
          context,
          listen: false,
        ).read(preferencesProvider).dialogBlur;
        final barrierColor = dialogBlur
            ? blurBarrierColor(Theme.of(context).brightness)
            : Colors.black26;

        final screenSize = MediaQuery.sizeOf(context);
        const panelWidth = 420.0;
        const inset = 12.0;
        final panelHeight = (screenSize.height - inset * 2).clamp(0.0, 900.0);
        final actualPanelWidth = panelWidth.clamp(
          0.0,
          (screenSize.width - inset * 2).clamp(0.0, panelWidth),
        );
        final visibleLeft = inset + (_animation.value - 1) * (actualPanelWidth + inset);
        final radius = context.shapes.radius(24);
        final panelRRect = RSuperellipse.fromRectAndCorners(
          Rect.fromLTWH(
            visibleLeft,
            screenSize.height - panelHeight - inset,
            actualPanelWidth,
            panelHeight,
          ),
          topLeft: radius,
          topRight: radius,
          bottomLeft: radius,
          bottomRight: radius,
        );

        final panel = GlassSurfaceFrame(
          radius: 24,
          recipe: GlassRecipe.sheet,
          child: const Material(
            type: MaterialType.transparency,
            child: _NotificationPanelContent(
              padding: EdgeInsets.fromLTRB(16, 14, 8, 4),
            ),
          ),
        );

        return InteractionGate(
          enabled: NotificationQuickPanel.visible,
          child: Stack(
            children: [
              if (dialogBlur)
                Positioned.fill(
                  child: ClipPath(
                    clipper: _ExcludeRRectClipper(panelRRect),
                    child: BackdropFilter(
                      filter: createBlurFilter(
                        (blurSigma * _animation.value).clamp(0.01, blurSigma),
                      ),
                      child: const SizedBox.expand(),
                    ),
                  ),
                ),
              Positioned.fill(
                child: GestureDetector(
                  onTap: NotificationQuickPanel.dismiss,
                  child: ColoredBox(
                    color: barrierColor.withValues(
                      alpha: barrierColor.a * _animation.value,
                    ),
                  ),
                ),
              ),
              Positioned(
                left: inset,
                bottom: inset,
                width: actualPanelWidth,
                height: panelHeight,
                child: FractionalTranslation(
                  translation: Offset(_animation.value - 1, 0),
                  child: panel,
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}

class _ExcludeRRectClipper extends CustomClipper<Path> {
  final RSuperellipse excludeRRect;
  const _ExcludeRRectClipper(this.excludeRRect);

  @override
  Path getClip(Size size) {
    return Path()
      ..addRect(Rect.fromLTWH(0, 0, size.width, size.height))
      ..addRSuperellipse(excludeRRect)
      ..fillType = PathFillType.evenOdd;
  }

  @override
  bool shouldReclip(_ExcludeRRectClipper old) =>
      excludeRRect != old.excludeRRect;
}

class _DragHandle extends StatelessWidget {
  const _DragHandle();

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 10),
      child: Center(
        child: Container(
          width: 32,
          height: 4,
          decoration: ShapeDecoration(
            color: colorScheme.onSurfaceVariant.withValues(alpha: 0.4),
            shape: RoundedSuperellipseBorder(
              borderRadius: context.shapes.borderRadius(2),
            ),
          ),
        ),
      ),
    );
  }
}

/// 面板共用内容：标题栏 + MenuTabBar（全部/回复我/@我）+ DirectionalTabBarView。
class _NotificationPanelContent extends ConsumerStatefulWidget {
  const _NotificationPanelContent({required this.padding});

  final EdgeInsets padding;

  @override
  ConsumerState<_NotificationPanelContent> createState() =>
      _NotificationPanelContentState();
}

class _NotificationPanelContentState
    extends ConsumerState<_NotificationPanelContent>
    with SingleTickerProviderStateMixin {
  late final TabController _tabController;
  NotificationCategoryTab _currentTab = NotificationCategoryTab.all;

  @override
  void initState() {
    super.initState();
    _tabController = TabController(
      length: NotificationCategoryTab.values.length,
      vsync: this,
    );
    _tabController.addListener(() {
      final next = NotificationCategoryTab.values[_tabController.index];
      if (next != _currentTab) {
        setState(() => _currentTab = next);
      }
    });
    Future.microtask(() {
      if (mounted) ref.invalidate(recentNotificationsProvider);
    });
  }

  @override
  void dispose() {
    _tabController.dispose();
    super.dispose();
  }

  String _tabLabel(BuildContext context, NotificationCategoryTab tab) {
    return switch (tab) {
      NotificationCategoryTab.all => context.l10n.feedSocialUx_notifTabAll,
      NotificationCategoryTab.replies =>
        context.l10n.feedSocialUx_notifTabReplies,
      NotificationCategoryTab.mentions =>
        context.l10n.feedSocialUx_notifTabMentions,
    };
  }

  static IconData _tabIcon(NotificationCategoryTab tab) {
    return switch (tab) {
      NotificationCategoryTab.all => Symbols.notifications_rounded,
      NotificationCategoryTab.replies => Symbols.reply_rounded,
      NotificationCategoryTab.mentions => Symbols.alternate_email_rounded,
    };
  }

  Future<void> _markCurrentTabRead(List<NodeSeekNotification> items) async {
    if (_currentTab == NotificationCategoryTab.all) {
      await ref.read(recentNotificationsProvider.notifier).markAllAsRead();
      ToastService.showSuccess(S.current.feedSocialUx_notifTabMarkedRead);
      return;
    }

    final unreadItems = filterNotificationsByTab(
      items,
      _currentTab,
      unreadOnly: true,
    );
    if (unreadItems.isEmpty) return;

    final client = ref.read(nodeSeekClientProvider);
    final notifier = ref.read(recentNotificationsProvider.notifier);

    if (_currentTab == NotificationCategoryTab.mentions) {
      await client.markAtMeRead(
        unreadItems.map((e) => e.id).toList(),
        all: true,
      );
    } else {
      for (final item in unreadItems) {
        await client.markNotificationRead(item.id).catchError((_) {});
      }
    }

    for (final item in unreadItems) {
      notifier.markAsRead(item.id);
    }
    final remainingUnread = items
        .where((n) => !n.read && !unreadItems.any((u) => u.id == n.id))
        .length;
    ref
        .read(notificationCountStateProvider.notifier)
        .update(allUnread: remainingUnread, unread: remainingUnread);
    ToastService.showSuccess(S.current.feedSocialUx_notifTabMarkedRead);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final selectedColor = context.emphasis.selected;
    final notificationsAsync = ref.watch(recentNotificationsProvider);
    final systemAvatarTemplate = ref
        .watch(systemUserAvatarTemplateProvider)
        .value;
    final allItems = notificationsAsync.value ?? const <NodeSeekNotification>[];
    final counts = countUnreadByTab(allItems);
    final currentUnread = counts[_currentTab] ?? 0;

    return Column(
      children: [
        Padding(
          padding: widget.padding,
          child: Row(
            children: [
              Text(
                context.l10n.common_notification,
                style: theme.textTheme.titleMedium?.copyWith(
                  fontSize: 18,
                  fontWeight: FontWeight.w600,
                ),
              ),
              if (currentUnread > 0) ...[
                const SizedBox(width: 8),
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 8,
                    vertical: 2,
                  ),
                  decoration: ShapeDecoration(
                    color: selectedColor.withValues(alpha: 0.12),
                    shape: RoundedSuperellipseBorder(
                      borderRadius: context.shapes.borderRadius(9999),
                    ),
                  ),
                  child: Text(
                    currentUnread > 99 ? '99+' : '$currentUnread',
                    style: theme.textTheme.labelSmall?.copyWith(
                      color: selectedColor,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              ],
              const Spacer(),
              IconButton(
                onPressed: currentUnread > 0
                    ? () => _markCurrentTabRead(allItems)
                    : null,
                icon: const Icon(Symbols.done_all_rounded, size: 20),
                tooltip: _currentTab == NotificationCategoryTab.all
                    ? context.l10n.notification_markAllRead
                    : context.l10n.feedSocialUx_notifMarkTabRead,
                style: IconButton.styleFrom(
                  foregroundColor: cs.onSurfaceVariant,
                ),
              ),
              IconButton(
                onPressed: () {
                  NotificationQuickPanel.dismiss();
                  Navigator.of(context, rootNavigator: true).push(
                    InteractionPageRoute(
                      builder: (_) => const NotificationsPage(),
                    ),
                  );
                },
                icon: const Icon(Symbols.open_in_full_rounded, size: 20),
                tooltip: context.l10n.common_viewAll,
                style: IconButton.styleFrom(
                  foregroundColor: cs.onSurfaceVariant,
                ),
              ),
            ],
          ),
        ),
        // 3 个 NodeSeek 原生分类 Tab（全部 / 回复我 / @我）+ 分项未读角标
        MenuTabBar<Never>(
          controller: _tabController,
          mode: MenuTabMode.label,
          items: [
            for (final tab in NotificationCategoryTab.values)
              MenuTabItem(
                label: _tabLabel(context, tab),
                icon: _tabIcon(tab),
                badgeCount: counts[tab],
              ),
          ],
        ),
        Expanded(
          child: DirectionalTabBarView(
            controller: _tabController,
            children: [
              for (final tab in NotificationCategoryTab.values)
                _PanelNotificationTabView(
                  tab: tab,
                  notificationsAsync: notificationsAsync,
                  systemAvatarTemplate: systemAvatarTemplate,
                ),
            ],
          ),
        ),
      ],
    );
  }
}

class _PanelNotificationTabView extends ConsumerStatefulWidget {
  const _PanelNotificationTabView({
    required this.tab,
    required this.notificationsAsync,
    required this.systemAvatarTemplate,
  });

  final NotificationCategoryTab tab;
  final AsyncValue<List<NodeSeekNotification>> notificationsAsync;
  final String? systemAvatarTemplate;

  @override
  ConsumerState<_PanelNotificationTabView> createState() =>
      _PanelNotificationTabViewState();
}

class _PanelNotificationTabViewState
    extends ConsumerState<_PanelNotificationTabView>
    with AutomaticKeepAliveClientMixin {
  @override
  bool get wantKeepAlive => true;

  String _emptyLabel(BuildContext context, NotificationCategoryTab tab) {
    return switch (tab) {
      NotificationCategoryTab.replies =>
        context.l10n.feedSocialUx_notifEmptyReplies,
      NotificationCategoryTab.mentions =>
        context.l10n.feedSocialUx_notifEmptyMentions,
      NotificationCategoryTab.all => context.l10n.notification_empty,
    };
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    final cs = Theme.of(context).colorScheme;
    return widget.notificationsAsync.when(
      data: (notifications) {
        final filtered = filterNotificationsByTab(notifications, widget.tab);
        if (filtered.isEmpty) {
          return AppEmptyState(
            icon: const Icon(Symbols.notifications_rounded),
            title: _emptyLabel(context, widget.tab),
          );
        }
        return ListView.builder(
          padding: EdgeInsets.only(
            bottom: MediaQuery.of(context).padding.bottom + 8,
          ),
          itemCount: filtered.length,
          itemBuilder: (context, index) {
            final notification = filtered[index];
            return NotificationItem(
              notification: notification,
              systemAvatarTemplate: widget.systemAvatarTemplate,
              showTopDivider: index > 0,
              onTap: () => handleNotificationTap(context, ref, notification),
            );
          },
        );
      },
      loading: () => const NotificationListSkeleton(),
      error: (error, _) => Center(
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(
              Symbols.error_rounded,
              size: 48,
              color: cs.onSurfaceVariant.withValues(alpha: 0.6),
            ),
            const SizedBox(height: 12),
            Text(
              context.l10n.common_loadFailed,
              style: TextStyle(color: cs.error),
            ),
            const SizedBox(height: 8),
            TextButton(
              onPressed: () => ref.invalidate(recentNotificationsProvider),
              child: Text(context.l10n.common_retry),
            ),
          ],
        ),
      ),
    );
  }
}
