import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../l10n/s.dart';
import '../models/notification.dart';
import '../providers/message_bus_providers.dart';
import '../providers/nodeseek_providers.dart';
import '../services/nodeseek/node_seek_service.dart';
import '../services/toast_service.dart';
import '../utils/notification_navigation.dart';
import '../utils/responsive.dart';
import '../widgets/common/error_view.dart';
import '../widgets/desktop_refresh_indicator.dart';
import '../widgets/notification/notification_item.dart';
import '../widgets/notification/notification_list_skeleton.dart';
import '../widgets/notification/notification_quick_panel.dart';

/// 通知历史列表页面（3 分类 Tab + 未读筛选 + 宽屏侧栏）。
class NotificationsPage extends ConsumerStatefulWidget {
  const NotificationsPage({super.key});

  @override
  ConsumerState<NotificationsPage> createState() => _NotificationsPageState();
}

class _NotificationsPageState extends ConsumerState<NotificationsPage>
    with SingleTickerProviderStateMixin {
  final ScrollController _scrollController = ScrollController();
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
      if (!_tabController.indexIsChanging) {
        final next = NotificationCategoryTab.values[_tabController.index];
        if (next != _selectedTab) {
          setState(() => _selectedTab = next);
        }
      }
    });
    _scrollController.addListener(_onScroll);
  }

  @override
  void dispose() {
    _tabController.dispose();
    _scrollController.dispose();
    super.dispose();
  }

  void _onScroll() {
    if (_scrollController.position.pixels >=
        _scrollController.position.maxScrollExtent - 200) {
      ref.read(notificationListProvider.notifier).loadMore();
    }
  }

  Future<void> _onRefresh() async {
    await ref.read(notificationListProvider.notifier).refresh();
  }

  void _selectTab(NotificationCategoryTab tab) {
    if (_selectedTab == tab) return;
    setState(() => _selectedTab = tab);
    _tabController.animateTo(NotificationCategoryTab.values.indexOf(tab));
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

    if (_selectedTab == NotificationCategoryTab.mentions &&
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

  @override
  Widget build(BuildContext context) {
    final notificationsAsync = ref.watch(notificationListProvider);
    final systemAvatarTemplate = ref
        .watch(systemUserAvatarTemplateProvider)
        .value;
    final allItems = notificationsAsync.value ?? const <NodeSeekNotification>[];
    final counts = countUnreadByTab(allItems);
    final isWide = Responsive.showNavigationRail(context);

    return Scaffold(
      appBar: AppBar(
        title: Text(context.l10n.common_notification),
        centerTitle: !isWide,
        actions: [
          if (!isWide)
            FilterChip(
              selected: _unreadOnly,
              label: Text(context.l10n.feedSocialUx_notifFilterUnread),
              visualDensity: VisualDensity.compact,
              onSelected: (value) => setState(() => _unreadOnly = value),
            ),
          IconButton(
            icon: const Icon(Icons.done_all),
            onPressed: () => _markCurrentTabRead(allItems),
            tooltip: _selectedTab == NotificationCategoryTab.all
                ? context.l10n.notification_markAllRead
                : context.l10n.feedSocialUx_notifMarkTabRead,
          ),
        ],
        bottom: isWide
            ? null
            : TabBar(
                controller: _tabController,
                indicatorSize: TabBarIndicatorSize.label,
                tabs: [
                  _TabLabel(
                    label: context.l10n.feedSocialUx_notifTabAll,
                    count: counts[NotificationCategoryTab.all] ?? 0,
                  ),
                  _TabLabel(
                    label: context.l10n.feedSocialUx_notifTabReplies,
                    count: counts[NotificationCategoryTab.replies] ?? 0,
                  ),
                  _TabLabel(
                    label: context.l10n.feedSocialUx_notifTabMentions,
                    count: counts[NotificationCategoryTab.mentions] ?? 0,
                  ),
                ],
              ),
      ),
      body: isWide
          ? Row(
              children: [
                _WideSidebar(
                  selectedTab: _selectedTab,
                  unreadOnly: _unreadOnly,
                  counts: counts,
                  onSelectTab: _selectTab,
                  onUnreadOnlyChanged: (v) => setState(() => _unreadOnly = v),
                ),
                VerticalDivider(
                  width: 1,
                  color: Theme.of(
                    context,
                  ).colorScheme.outlineVariant.withValues(alpha: 0.4),
                ),
                Expanded(
                  child: _buildNotificationList(
                    notificationsAsync,
                    systemAvatarTemplate,
                    maxWidth: Breakpoints.maxContentWidth,
                  ),
                ),
              ],
            )
          : _buildNotificationList(notificationsAsync, systemAvatarTemplate),
    );
  }

  Widget _buildNotificationList(
    AsyncValue<List<NodeSeekNotification>> notificationsAsync,
    String? systemAvatarTemplate, {
    double? maxWidth,
  }) {
    final cs = Theme.of(context).colorScheme;
    return DesktopRefreshIndicator(
      onRefresh: _onRefresh,
      child: notificationsAsync.when(
        data: (notifications) {
          final filtered = filterNotificationsByTab(
            notifications,
            _selectedTab,
            unreadOnly: _unreadOnly,
          );
          if (filtered.isEmpty) {
            return ListView(
              physics: const AlwaysScrollableScrollPhysics(),
              children: [
                const SizedBox(height: 120),
                Center(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Icon(
                        Icons.notifications_none,
                        size: 64,
                        color: Colors.grey,
                      ),
                      const SizedBox(height: 16),
                      Text(
                        _emptyText(context),
                        style: const TextStyle(color: Colors.grey),
                      ),
                    ],
                  ),
                ),
              ],
            );
          }

          final notifier = ref.read(notificationListProvider.notifier);
          return ListView.separated(
            controller: _scrollController,
            itemCount: filtered.length + 1,
            separatorBuilder: (context, index) {
              if (index >= filtered.length - 1) return const SizedBox.shrink();
              return Divider(
                height: 0.5,
                indent: 72,
                color: cs.outlineVariant.withValues(alpha: 0.28),
              );
            },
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
                            Icon(Icons.refresh, size: 16, color: cs.primary),
                            const SizedBox(width: 6),
                            Text(
                              context.l10n.common_loadFailedTapRetry,
                              style: TextStyle(fontSize: 14, color: cs.primary),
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
                        style: const TextStyle(color: Colors.grey),
                      ),
                    ),
                  );
                }
                if (notificationsAsync.isLoading &&
                    !notificationsAsync.hasError) {
                  return const Padding(
                    padding: EdgeInsets.all(16.0),
                    child: Center(child: CircularProgressIndicator()),
                  );
                }
                return const SizedBox.shrink();
              }
              final notification = filtered[index];
              final item = NotificationItem(
                notification: notification,
                systemAvatarTemplate: systemAvatarTemplate,
                onTap: () => handleNotificationTap(context, ref, notification),
              );
              if (maxWidth == null) return item;
              return Center(
                child: ConstrainedBox(
                  constraints: BoxConstraints(maxWidth: maxWidth),
                  child: item,
                ),
              );
            },
          );
        },
        loading: () => const NotificationListSkeleton(),
        error: (error, stack) =>
            ErrorView(error: error, stackTrace: stack, onRetry: _onRefresh),
      ),
    );
  }

  String _emptyText(BuildContext context) {
    if (_unreadOnly) return context.l10n.feedSocialUx_notifEmptyUnread;
    switch (_selectedTab) {
      case NotificationCategoryTab.replies:
        return context.l10n.feedSocialUx_notifEmptyReplies;
      case NotificationCategoryTab.mentions:
        return context.l10n.feedSocialUx_notifEmptyMentions;
      case NotificationCategoryTab.all:
        return context.l10n.notification_empty;
    }
  }
}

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

    Widget navItem({
      required NotificationCategoryTab tab,
      required IconData icon,
      required String label,
    }) {
      final selected = selectedTab == tab;
      final count = counts[tab] ?? 0;
      return ListTile(
        dense: true,
        selected: selected,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
        selectedTileColor: cs.primaryContainer.withValues(alpha: 0.45),
        leading: Icon(
          icon,
          size: 20,
          color: selected ? cs.primary : cs.onSurfaceVariant,
        ),
        title: Text(
          label,
          style: theme.textTheme.bodyMedium?.copyWith(
            fontWeight: selected ? FontWeight.w600 : FontWeight.w400,
            color: selected ? cs.primary : cs.onSurface,
          ),
        ),
        trailing: count > 0
            ? Container(
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
                decoration: BoxDecoration(
                  color: selected ? cs.primary : cs.surfaceContainerHighest,
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Text(
                  count > 99 ? '99+' : '$count',
                  style: theme.textTheme.labelSmall?.copyWith(
                    color: selected ? cs.onPrimary : cs.onSurfaceVariant,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              )
            : null,
        onTap: () => onSelectTab(tab),
      );
    }

    return SizedBox(
      width: 220,
      child: ListView(
        padding: const EdgeInsets.all(12),
        children: [
          navItem(
            tab: NotificationCategoryTab.all,
            icon: Icons.notifications_outlined,
            label: context.l10n.feedSocialUx_notifTabAll,
          ),
          const SizedBox(height: 4),
          navItem(
            tab: NotificationCategoryTab.replies,
            icon: Icons.reply_rounded,
            label: context.l10n.feedSocialUx_notifTabReplies,
          ),
          const SizedBox(height: 4),
          navItem(
            tab: NotificationCategoryTab.mentions,
            icon: Icons.alternate_email_rounded,
            label: context.l10n.feedSocialUx_notifTabMentions,
          ),
          const Divider(height: 24),
          SwitchListTile(
            dense: true,
            contentPadding: const EdgeInsets.symmetric(horizontal: 8),
            title: Text(
              context.l10n.feedSocialUx_notifFilterUnread,
              style: theme.textTheme.bodyMedium,
            ),
            value: unreadOnly,
            onChanged: onUnreadOnlyChanged,
          ),
        ],
      ),
    );
  }
}

class _TabLabel extends StatelessWidget {
  const _TabLabel({required this.label, required this.count});

  final String label;
  final int count;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Tab(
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
