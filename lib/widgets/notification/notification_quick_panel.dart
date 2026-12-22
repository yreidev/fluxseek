import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../l10n/s.dart';
import '../../models/notification.dart';
import '../../models/shortcut_binding.dart';
import '../../pages/notifications_page.dart';
import '../../providers/message_bus_providers.dart';
import '../../providers/nodeseek_providers.dart';
import '../../providers/preferences_provider.dart';
import '../../providers/shortcut_provider.dart';
import '../../services/nodeseek/node_seek_service.dart';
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
  return items.where((item) {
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
  }).toList(growable: false);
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
    required this._barrierColor,
  });

  final WidgetBuilder builder;
  final bool enableBlur;
  final Color _barrierColor;

  @override
  Color? get barrierColor => _barrierColor;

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
  final ScrollController _scrollController = ScrollController();
  double _dragOffset = 0;

  @override
  void dispose() {
    _scrollController.dispose();
    super.dispose();
  }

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
        child: Material(
          color: Theme.of(context).colorScheme.surface,
          borderRadius: const BorderRadius.vertical(top: Radius.circular(20)),
          clipBehavior: Clip.antiAlias,
          elevation: 10,
          child: Column(
            children: [
              GestureDetector(
                behavior: HitTestBehavior.opaque,
                onVerticalDragUpdate: _onDragUpdate,
                onVerticalDragEnd: (d) => _onDragEnd(d, panelHeight),
                child: const SizedBox(
                  width: double.infinity,
                  height: 28,
                  child: _DragHandle(),
                ),
              ),
              Expanded(
                child: _NotificationPanelContent(
                  padding: const EdgeInsets.fromLTRB(20, 6, 12, 6),
                  scrollController: _scrollController,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// 侧栏模式通知面板（嵌入 widget 树，低于路由层）。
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
  late final ShortcutSurfaceBinding _shortcutSurfaceBinding =
      ShortcutSurfaceBinding(
        ref: ref,
        id: ShortcutSurfaceIds.notifications,
        triggerAction: ShortcutAction.toggleNotifications,
        repeatBehavior: ShortcutSurfaceRepeatBehavior.toggle,
      );
  final ScrollController _scrollController = ScrollController();
  bool _wasVisible = false;

  @override
  void initState() {
    super.initState();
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
    _scrollController.dispose();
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
        final panelHeight = (screenSize.height * 0.9).clamp(0.0, 900.0);
        final actualPanelWidth = panelWidth.clamp(0.0, screenSize.width);
        final visiblePanelWidth = actualPanelWidth * _animation.value;
        final panelRRect = RRect.fromRectAndCorners(
          Rect.fromLTWH(
            0,
            screenSize.height - panelHeight,
            visiblePanelWidth,
            panelHeight,
          ),
          topRight: const Radius.circular(20),
        );

        final panel = Material(
          color: Theme.of(context).colorScheme.surface,
          clipBehavior: Clip.antiAlias,
          elevation: 8,
          borderRadius: const BorderRadius.only(topRight: Radius.circular(20)),
          child: _NotificationPanelContent(
            padding: const EdgeInsets.fromLTRB(20, 16, 12, 6),
            scrollController: _scrollController,
          ),
        );

        return Stack(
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
              left: 0,
              bottom: 0,
              width: actualPanelWidth,
              height: panelHeight,
              child: ClipRect(
                child: FractionalTranslation(
                  translation: Offset(_animation.value - 1, 0),
                  child: panel,
                ),
              ),
            ),
          ],
        );
      },
    );
  }
}

class _ExcludeRRectClipper extends CustomClipper<Path> {
  final RRect excludeRRect;
  const _ExcludeRRectClipper(this.excludeRRect);

  @override
  Path getClip(Size size) {
    return Path()
      ..addRect(Rect.fromLTWH(0, 0, size.width, size.height))
      ..addRRect(excludeRRect)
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
    return Center(
      child: Container(
        margin: const EdgeInsets.only(top: 12),
        width: 32,
        height: 4,
        decoration: BoxDecoration(
          color: colorScheme.outlineVariant.withValues(alpha: 0.5),
          borderRadius: BorderRadius.circular(2),
        ),
      ),
    );
  }
}

/// 面板共用内容：标题栏 + 3 个分类 Tab（全部/回复我/@我）+ 列表。
class _NotificationPanelContent extends ConsumerStatefulWidget {
  const _NotificationPanelContent({
    required this.padding,
    this.scrollController,
  });

  final EdgeInsets padding;
  final ScrollController? scrollController;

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
      if (!_tabController.indexIsChanging) {
        final next = NotificationCategoryTab.values[_tabController.index];
        if (next != _currentTab) {
          setState(() => _currentTab = next);
        }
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

    if (_currentTab == NotificationCategoryTab.mentions &&
        NodeSeekService.isOfficialHost) {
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
    final notificationsAsync = ref.watch(recentNotificationsProvider);
    final systemAvatarTemplate = ref
        .watch(systemUserAvatarTemplateProvider)
        .value;
    final allItems = notificationsAsync.value ?? const <NodeSeekNotification>[];
    final counts = countUnreadByTab(allItems);

    return Column(
      children: [
        Padding(
          padding: widget.padding,
          child: Row(
            children: [
              Text(
                context.l10n.common_notification,
                style: theme.textTheme.titleLarge,
              ),
              const Spacer(),
              IconButton(
                onPressed: () => _markCurrentTabRead(allItems),
                icon: const Icon(Icons.done_all, size: 20),
                tooltip: _currentTab == NotificationCategoryTab.all
                    ? context.l10n.notification_markAllRead
                    : context.l10n.feedSocialUx_notifMarkTabRead,
                style: IconButton.styleFrom(
                  foregroundColor: cs.onSurfaceVariant,
                ),
              ),
              TextButton(
                onPressed: () {
                  NotificationQuickPanel.dismiss();
                  Navigator.of(context, rootNavigator: true).push(
                    MaterialPageRoute(
                      builder: (_) => const NotificationsPage(),
                    ),
                  );
                },
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      context.l10n.common_viewAll,
                      style: TextStyle(color: cs.onSurfaceVariant),
                    ),
                    const SizedBox(width: 2),
                    Icon(
                      Icons.chevron_right,
                      size: 18,
                      color: cs.onSurfaceVariant,
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
        // 3 个分类 Tab + 分项未读角标
        Container(
          decoration: BoxDecoration(
            border: Border(
              bottom: BorderSide(
                color: cs.outlineVariant.withValues(alpha: 0.35),
              ),
            ),
          ),
          child: TabBar(
            controller: _tabController,
            indicatorSize: TabBarIndicatorSize.label,
            dividerColor: Colors.transparent,
            tabs: [
              _BadgeTab(
                label: context.l10n.feedSocialUx_notifTabAll,
                count: counts[NotificationCategoryTab.all] ?? 0,
              ),
              _BadgeTab(
                label: context.l10n.feedSocialUx_notifTabReplies,
                count: counts[NotificationCategoryTab.replies] ?? 0,
              ),
              _BadgeTab(
                label: context.l10n.feedSocialUx_notifTabMentions,
                count: counts[NotificationCategoryTab.mentions] ?? 0,
              ),
            ],
          ),
        ),
        Expanded(
          child: notificationsAsync.when(
            data: (notifications) {
              final filtered = filterNotificationsByTab(
                notifications,
                _currentTab,
              );
              if (filtered.isEmpty) {
                return Center(
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      const Icon(
                        Icons.notifications_none,
                        size: 48,
                        color: Colors.grey,
                      ),
                      const SizedBox(height: 12),
                      Text(
                        _emptyLabel(context, _currentTab),
                        style: const TextStyle(color: Colors.grey),
                      ),
                    ],
                  ),
                );
              }
              return ListView.separated(
                controller: widget.scrollController,
                padding: EdgeInsets.only(
                  bottom: MediaQuery.of(context).padding.bottom,
                ),
                itemCount: filtered.length,
                separatorBuilder: (_, _) => Divider(
                  height: 0.5,
                  indent: 72,
                  color: cs.outlineVariant.withValues(alpha: 0.28),
                ),
                itemBuilder: (context, index) {
                  final notification = filtered[index];
                  return NotificationItem(
                    notification: notification,
                    systemAvatarTemplate: systemAvatarTemplate,
                    onTap: () =>
                        handleNotificationTap(context, ref, notification),
                  );
                },
              );
            },
            loading: () => const NotificationListSkeleton(),
            error: (error, _) => Center(
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  const Icon(Icons.error_outline, size: 48, color: Colors.grey),
                  const SizedBox(height: 12),
                  Text(
                    context.l10n.common_loadFailed,
                    style: TextStyle(color: cs.error),
                  ),
                  const SizedBox(height: 8),
                  TextButton(
                    onPressed: () =>
                        ref.invalidate(recentNotificationsProvider),
                    child: Text(context.l10n.common_retry),
                  ),
                ],
              ),
            ),
          ),
        ),
      ],
    );
  }

  String _emptyLabel(BuildContext context, NotificationCategoryTab tab) {
    switch (tab) {
      case NotificationCategoryTab.replies:
        return context.l10n.feedSocialUx_notifEmptyReplies;
      case NotificationCategoryTab.mentions:
        return context.l10n.feedSocialUx_notifEmptyMentions;
      case NotificationCategoryTab.all:
        return context.l10n.notification_empty;
    }
  }
}

class _BadgeTab extends StatelessWidget {
  const _BadgeTab({required this.label, required this.count});

  final String label;
  final int count;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Tab(
      height: 38,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(label),
          if (count > 0) ...[
            const SizedBox(width: 5),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
              decoration: BoxDecoration(
                color: cs.primary,
                borderRadius: BorderRadius.circular(10),
              ),
              child: Text(
                count > 99 ? '99+' : '$count',
                style: TextStyle(
                  color: cs.onPrimary,
                  fontSize: 10,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }
}
