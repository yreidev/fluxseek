import 'package:app_icons/app_icons.dart';
import 'package:common_ui/common_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:m3e_ui/m3e_ui.dart';
import 'package:material_ui/material_ui.dart';

import '../l10n/s.dart';
import '../models/notification.dart';
import '../providers/nodeseek_providers.dart';
import '../services/toast_service.dart';
import '../utils/notification_navigation.dart';
import '../utils/responsive.dart';
import '../widgets/common/error_view.dart';
import '../widgets/desktop_refresh_indicator.dart';
import '../widgets/notification/notification_item.dart';
import '../widgets/notification/notification_list_skeleton.dart';
import '../widgets/notification/notification_quick_panel.dart';

/// 通知历史列表页面（NodeSeek 3 分类 Tab：全部 / 回复我 / @我 + 未读筛选 + 宽屏侧栏）。
class NotificationsPage extends ConsumerStatefulWidget {
  const NotificationsPage({super.key});

  @override
  ConsumerState<NotificationsPage> createState() => _NotificationsPageState();
}

class _NotificationsPageState extends ConsumerState<NotificationsPage>
    with SingleTickerProviderStateMixin {
  late final TabController _tabController;
  NotificationCategoryTab _selectedTab = NotificationCategoryTab.all;
  bool _unreadOnly = false;

  @override
  void initState() {
    super.initState();
    _tabController = TabController(
      length: NotificationCategoryTab.values.length,
      vsync: this,
    );
    _tabController.addListener(() {
      final next = NotificationCategoryTab.values[_tabController.index];
      if (next != _selectedTab) {
        setState(() => _selectedTab = next);
      }
    });
  }

  @override
  void dispose() {
    _tabController.dispose();
    super.dispose();
  }

  Future<void> _onRefresh() async {
    await ref.read(notificationListProvider.notifier).refresh();
  }

  void _selectTab(NotificationCategoryTab tab, {bool? unreadOnly}) {
    setState(() {
      _selectedTab = tab;
      if (unreadOnly != null) _unreadOnly = unreadOnly;
    });
    final index = NotificationCategoryTab.values.indexOf(tab);
    if (_tabController.index != index) {
      _tabController.index = index;
    }
  }

  Future<void> _markCurrentTabRead(List<NodeSeekNotification> items) async {
    if (_selectedTab == NotificationCategoryTab.all) {
      await ref.read(notificationListProvider.notifier).markAllAsRead();
      ToastService.showSuccess(S.current.feedSocialUx_notifTabMarkedRead);
      return;
    }

    final unreadItems = filterNotificationsByTab(
      items,
      _selectedTab,
      unreadOnly: true,
    );
    if (unreadItems.isEmpty) return;

    final client = ref.read(nodeSeekClientProvider);
    final listNotifier = ref.read(notificationListProvider.notifier);

    if (_selectedTab == NotificationCategoryTab.mentions) {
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
      listNotifier.markAsRead(item.id);
    }
    final remainingUnread = items
        .where((n) => !n.read && !unreadItems.any((u) => u.id == n.id))
        .length;
    ref
        .read(notificationCountStateProvider.notifier)
        .update(allUnread: remainingUnread, unread: remainingUnread);
    ToastService.showSuccess(S.current.feedSocialUx_notifTabMarkedRead);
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

  MenuTabBar<bool> _buildTabBar(
    BuildContext context,
    Map<NotificationCategoryTab, int> counts,
  ) {
    return MenuTabBar<bool>(
      controller: _tabController,
      mode: MenuTabMode.label,
      items: [
        for (final tab in NotificationCategoryTab.values)
          tab == NotificationCategoryTab.all
              ? MenuTabItem<bool>(
                  label: _unreadOnly
                      ? context.l10n.feedSocialUx_notifFilterUnread
                      : _tabLabel(context, tab),
                  icon: _unreadOnly
                      ? Symbols.notifications_unread_rounded
                      : _tabIcon(tab),
                  badgeCount: counts[tab],
                  selectedValue: _unreadOnly,
                  onSelected: (unreadOnly) =>
                      _selectTab(tab, unreadOnly: unreadOnly),
                  menuBuilder: (_) => [
                    CheckedPopupMenuItem<bool>(
                      value: false,
                      checked: !_unreadOnly,
                      child: Text(context.l10n.feedSocialUx_notifTabAll),
                    ),
                    CheckedPopupMenuItem<bool>(
                      value: true,
                      checked: _unreadOnly,
                      child: Text(context.l10n.feedSocialUx_notifFilterUnread),
                    ),
                  ],
                )
              : MenuTabItem<bool>(
                  label: _tabLabel(context, tab),
                  icon: _tabIcon(tab),
                  badgeCount: counts[tab],
                ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final notificationsAsync = ref.watch(notificationListProvider);
    final systemAvatarTemplate = ref
        .watch(systemUserAvatarTemplateProvider)
        .value;
    final allItems = notificationsAsync.value ?? const <NodeSeekNotification>[];
    final counts = countUnreadByTab(allItems);
    final isWide = Responsive.showNavigationRail(context);
    final currentUnread = counts[_selectedTab] ?? 0;

    return Scaffold(
      appBar: AppBar(
        title: Text(context.l10n.common_notification),
        centerTitle: true,
        actions: [
          if (!isWide)
            IconButton(
              icon: Icon(
                _unreadOnly
                    ? Symbols.notifications_unread_rounded
                    : Symbols.filter_list_rounded,
                fill: _unreadOnly ? 1 : 0,
                color: _unreadOnly ? context.emphasis.selected : null,
              ),
              onPressed: () => setState(() => _unreadOnly = !_unreadOnly),
              tooltip: context.l10n.feedSocialUx_notifFilterUnread,
            ),
          IconButton(
            icon: const Icon(Symbols.done_all_rounded),
            onPressed: currentUnread > 0
                ? () => _markCurrentTabRead(allItems)
                : null,
            tooltip: _selectedTab == NotificationCategoryTab.all
                ? context.l10n.notification_markAllRead
                : context.l10n.feedSocialUx_notifMarkTabRead,
          ),
        ],
        bottom: isWide ? null : _buildTabBar(context, counts),
      ),
      body: isWide
          ? Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _WideSidebar(
                  selectedTab: _selectedTab,
                  unreadOnly: _unreadOnly,
                  counts: counts,
                  onSelectTab: (tab) => _selectTab(tab),
                  onUnreadOnlyChanged: (v) => setState(() => _unreadOnly = v),
                ),
                Expanded(
                  child: Align(
                    alignment: Alignment.topCenter,
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(
                        maxWidth: Breakpoints.maxContentWidth,
                      ),
                      child: _NotificationTabListView(
                        key: ValueKey('wide_${_selectedTab.name}_$_unreadOnly'),
                        tab: _selectedTab,
                        unreadOnly: _unreadOnly,
                        notificationsAsync: notificationsAsync,
                        systemAvatarTemplate: systemAvatarTemplate,
                        onRefresh: _onRefresh,
                      ),
                    ),
                  ),
                ),
              ],
            )
          : DirectionalTabBarView(
              controller: _tabController,
              children: [
                for (final tab in NotificationCategoryTab.values)
                  _NotificationTabListView(
                    key: ValueKey('mobile_${tab.name}'),
                    tab: tab,
                    unreadOnly: _unreadOnly,
                    notificationsAsync: notificationsAsync,
                    systemAvatarTemplate: systemAvatarTemplate,
                    onRefresh: _onRefresh,
                  ),
              ],
            ),
    );
  }
}

class _NotificationTabListView extends ConsumerStatefulWidget {
  const _NotificationTabListView({
    super.key,
    required this.tab,
    required this.unreadOnly,
    required this.notificationsAsync,
    required this.systemAvatarTemplate,
    required this.onRefresh,
  });

  final NotificationCategoryTab tab;
  final bool unreadOnly;
  final AsyncValue<List<NodeSeekNotification>> notificationsAsync;
  final String? systemAvatarTemplate;
  final Future<void> Function() onRefresh;

  @override
  ConsumerState<_NotificationTabListView> createState() =>
      _NotificationTabListViewState();
}

class _NotificationTabListViewState
    extends ConsumerState<_NotificationTabListView>
    with AutomaticKeepAliveClientMixin {
  final ScrollController _scrollController = ScrollController();

  @override
  bool get wantKeepAlive => true;

  @override
  void initState() {
    super.initState();
    _scrollController.addListener(_onScroll);
  }

  @override
  void dispose() {
    _scrollController.dispose();
    super.dispose();
  }

  void _onScroll() {
    if (!_scrollController.hasClients) return;
    if (_scrollController.position.pixels >=
        _scrollController.position.maxScrollExtent - 200) {
      ref.read(notificationListProvider.notifier).loadMore();
    }
  }

  String _emptyText(BuildContext context) {
    if (widget.unreadOnly) return context.l10n.feedSocialUx_notifEmptyUnread;
    return switch (widget.tab) {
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
    final accent = context.emphasis.accent;
    return DesktopRefreshIndicator(
      onRefresh: widget.onRefresh,
      child: widget.notificationsAsync.when(
        data: (notifications) {
          final filtered = filterNotificationsByTab(
            notifications,
            widget.tab,
            unreadOnly: widget.unreadOnly,
          );
          if (filtered.isEmpty) {
            return LayoutBuilder(
              builder: (context, constraints) => SingleChildScrollView(
                physics: const AlwaysScrollableScrollPhysics(),
                child: SizedBox(
                  height: constraints.maxHeight,
                  child: AppEmptyState(
                    icon: const Icon(Symbols.notifications_rounded),
                    title: _emptyText(context),
                  ),
                ),
              ),
            );
          }

          final notifier = ref.read(notificationListProvider.notifier);
          return ListView.builder(
            controller: _scrollController,
            physics: const AlwaysScrollableScrollPhysics(),
            padding: EdgeInsets.only(
              bottom: MediaQuery.of(context).padding.bottom + 12,
            ),
            itemCount: filtered.length + 1,
            itemBuilder: (context, index) {
              if (index == filtered.length) {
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
                              color: accent,
                            ),
                            const SizedBox(width: 6),
                            Text(
                              context.l10n.common_loadFailedTapRetry,
                              style: TextStyle(fontSize: 14, color: accent),
                            ),
                          ],
                        ),
                      ),
                    ),
                  );
                }
                if (!notifier.hasMore) {
                  return Padding(
                    padding: const EdgeInsets.all(16.0),
                    child: Center(
                      child: Text(
                        context.l10n.common_noMore,
                        style: TextStyle(
                          color: cs.onSurfaceVariant.withValues(alpha: 0.7),
                        ),
                      ),
                    ),
                  );
                }
                if (widget.notificationsAsync.isLoading &&
                    !widget.notificationsAsync.hasError) {
                  return const Padding(
                    padding: EdgeInsets.all(16.0),
                    child: Center(child: CircularProgressIndicator()),
                  );
                }
                return const SizedBox.shrink();
              }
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
        error: (error, stack) => ErrorView(
          error: error,
          stackTrace: stack,
          onRetry: widget.onRefresh,
        ),
      ),
    );
  }
}

/// 宽屏左侧导航：使用 M3E SegmentedCardGroup（NodeSeek 3 分类 + 未读筛选）。
class _WideSidebar extends StatelessWidget {
  const _WideSidebar({
    required this.selectedTab,
    required this.unreadOnly,
    required this.counts,
    required this.onSelectTab,
    required this.onUnreadOnlyChanged,
  });

  final NotificationCategoryTab selectedTab;
  final bool unreadOnly;
  final Map<NotificationCategoryTab, int> counts;
  final ValueChanged<NotificationCategoryTab> onSelectTab;
  final ValueChanged<bool> onUnreadOnlyChanged;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final selectedColor = context.emphasis.selected;
    final accentColor = context.emphasis.accent;

    Widget navItem({
      required NotificationCategoryTab tab,
      required IconData icon,
      required String label,
    }) {
      final selected = selectedTab == tab;
      final count = counts[tab] ?? 0;
      return ListTile(
        key: ValueKey(tab),
        leading: Icon(
          icon,
          color: selected ? selectedColor : accentColor,
        ),
        title: Text(
          label,
          style: selected
              ? const TextStyle(fontWeight: FontWeight.w600)
              : null,
        ),
        selected: selected,
        selectedColor: selectedColor,
        selectedTileColor: selectedColor.withValues(alpha: 0.1),
        trailing: count > 0
            ? Container(
                padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                decoration: ShapeDecoration(
                  color: selected
                      ? selectedColor.withValues(alpha: 0.16)
                      : cs.surfaceContainerHighest,
                  shape: RoundedSuperellipseBorder(
                    borderRadius: context.shapes.borderRadius(9999),
                  ),
                ),
                child: Text(
                  count > 99 ? '99+' : '$count',
                  style: theme.textTheme.labelSmall?.copyWith(
                    color: selected ? selectedColor : cs.onSurfaceVariant,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              )
            : null,
        onTap: () => onSelectTab(tab),
      );
    }

    return SizedBox(
      width: 240,
      child: ListView(
        padding: const EdgeInsets.fromLTRB(16, 12, 0, 12),
        children: [
          SegmentedCardGroup(
            children: [
              navItem(
                tab: NotificationCategoryTab.all,
                icon: Symbols.notifications_rounded,
                label: context.l10n.feedSocialUx_notifTabAll,
              ),
              navItem(
                tab: NotificationCategoryTab.replies,
                icon: Symbols.reply_rounded,
                label: context.l10n.feedSocialUx_notifTabReplies,
              ),
              navItem(
                tab: NotificationCategoryTab.mentions,
                icon: Symbols.alternate_email_rounded,
                label: context.l10n.feedSocialUx_notifTabMentions,
              ),
            ],
          ),
          const SizedBox(height: 12),
          SegmentedCardGroup(
            children: [
              SwitchListTile(
                key: const ValueKey('unread_only'),
                secondary: Icon(
                  Symbols.notifications_unread_rounded,
                  color: unreadOnly ? selectedColor : accentColor,
                ),
                title: Text(
                  context.l10n.feedSocialUx_notifFilterUnread,
                  style: unreadOnly
                      ? const TextStyle(fontWeight: FontWeight.w600)
                      : null,
                ),
                value: unreadOnly,
                onChanged: onUnreadOnlyChanged,
              ),
            ],
          ),
        ],
      ),
    );
  }
}
