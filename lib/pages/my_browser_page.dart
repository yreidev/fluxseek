import 'package:common_ui/common_ui.dart' show InteractionPageRoute;
import 'package:app_icons/app_icons.dart';
import 'package:ai_model_manager/ai_model_manager.dart'
    show SwipeActionCell, SwipeAction, SwipeActionScope;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:m3e_ui/m3e_ui.dart';
import 'package:material_ui/material_ui.dart';

import '../l10n/s.dart';
import '../models/web_bookmark.dart';
import '../providers/web_bookmark_provider.dart';
import '../providers/web_history_provider.dart';
import '../services/browser_tabs.dart';
import '../utils/dialog_utils.dart';
import '../utils/time_utils.dart';
import '../widgets/browser/browser_address_panel.dart';
import 'download_list_page.dart';
import 'web_history_page.dart';
import 'webview_page.dart';

// ---------------------------------------------------------------------------
// 内置浏览器主页 — 内嵌地址面板 + 分段卡片入口 + 后台标签入口
// ---------------------------------------------------------------------------

class MyBrowserPage extends ConsumerStatefulWidget {
  const MyBrowserPage({super.key});

  @override
  ConsumerState<MyBrowserPage> createState() => _MyBrowserPageState();
}

class _MyBrowserPageState extends ConsumerState<MyBrowserPage> {
  final _tabsController = BrowserTabsController.instance;
  bool _addressExpanded = false;

  @override
  void initState() {
    super.initState();
    _tabsController.addListener(_onTabsChanged);
  }

  @override
  void dispose() {
    _tabsController.removeListener(_onTabsChanged);
    super.dispose();
  }

  void _onTabsChanged() {
    if (mounted) setState(() {});
  }

  void _openUrl(String input) {
    final resolved = resolveBrowserInput(
      input,
      engine: _tabsController.searchEngine,
    );
    if (resolved.isEmpty) return;
    setState(() => _addressExpanded = false);
    final tab = _tabsController.openTab(resolved);
    WebViewPage.open(context, resolved, tabId: tab.id);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final l10n = context.l10n;
    final bookmarkCount = ref.watch(
      webBookmarkProvider.select((list) => list.length),
    );
    final historyCount = ref.watch(
      webHistoryProvider.select((list) => list.length),
    );
    final tabCount = _tabsController.tabCount;

    return Scaffold(
      appBar: AppBar(title: Text(l10n.myBrowser_title)),
      body: Stack(
        children: [
          ListView(
            padding: const EdgeInsets.all(16),
            children: [
              // 地址栏触发胶囊（点击展开内嵌地址面板）
              Material(
                color: cs.surfaceContainerHighest.withValues(alpha: 0.55),
                borderRadius: BorderRadius.circular(28),
                clipBehavior: Clip.antiAlias,
                child: InkWell(
                  key: const ValueKey('my_browser_address_trigger'),
                  onTap: () => setState(() => _addressExpanded = true),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 20,
                      vertical: 14,
                    ),
                    child: Row(
                      children: [
                        Icon(
                          Symbols.search_rounded,
                          color: cs.onSurfaceVariant,
                          size: 20,
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Text(
                            l10n.settingsExportUx_searchOrUrlHint,
                            style: theme.textTheme.bodyMedium?.copyWith(
                              color: cs.onSurfaceVariant,
                            ),
                          ),
                        ),
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 8,
                            vertical: 2,
                          ),
                          decoration: BoxDecoration(
                            color: cs.surfaceContainerLow,
                            borderRadius: BorderRadius.circular(12),
                          ),
                          child: Text(
                            _tabsController.searchEngine.label,
                            style: theme.textTheme.labelSmall?.copyWith(
                              color: cs.primary,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 24),

              // 功能入口（SegmentedCardGroup）
              SegmentedCardGroup(
                gap: 3,
                children: [
                  if (tabCount > 0)
                    _EntryTile(
                      key: const ValueKey('my_browser_tabs_entry'),
                      icon: Symbols.tab_rounded,
                      iconColor: Colors.indigo,
                      title: l10n.settingsExportUx_tabOverview,
                      subtitle: l10n.settingsExportUx_openTabsCount(tabCount),
                      onTap: () => _tabsController.setOverviewOpen(true),
                    ),
                  _EntryTile(
                    key: const ValueKey('my_browser_bookmarks_entry'),
                    icon: Symbols.star_rounded,
                    iconColor: Colors.amber,
                    title: l10n.myBrowser_bookmarks,
                    subtitle: l10n.myBrowser_bookmarkCount(bookmarkCount),
                    onTap: () => Navigator.push(
                      context,
                      InteractionPageRoute(
                        builder: (_) => const _BookmarkListPage(),
                      ),
                    ),
                  ),
                  _EntryTile(
                    key: const ValueKey('my_browser_history_entry'),
                    icon: Symbols.history_rounded,
                    iconColor: Colors.purple,
                    title: l10n.myBrowser_history,
                    subtitle: historyCount == 0
                        ? l10n.myBrowser_historyDesc
                        : historyCount.toString(),
                    onTap: () => Navigator.push(
                      context,
                      InteractionPageRoute(
                        builder: (_) => const WebHistoryPage(isActive: false),
                      ),
                    ),
                  ),
                  _EntryTile(
                    key: const ValueKey('my_browser_downloads_entry'),
                    icon: Symbols.download_rounded,
                    iconColor: Colors.teal,
                    title: l10n.myBrowser_downloads,
                    subtitle: l10n.myBrowser_downloadsDesc,
                    onTap: () => Navigator.push(
                      context,
                      InteractionPageRoute(
                        builder: (_) => const DownloadListPage(),
                      ),
                    ),
                  ),
                ],
              ),
            ],
          ),
          if (_addressExpanded)
            Positioned.fill(
              child: ColoredBox(
                color: cs.scrim.withValues(alpha: 0.35),
                child: Column(
                  children: [
                    Flexible(
                      child: BrowserAddressPanel(
                        currentUrl: '',
                        currentTitle: '',
                        showCurrentPageCard: false,
                        onNavigate: _openUrl,
                        onDismiss: () =>
                            setState(() => _addressExpanded = false),
                      ),
                    ),
                    Expanded(
                      child: GestureDetector(
                        behavior: HitTestBehavior.opaque,
                        onTap: () => setState(() => _addressExpanded = false),
                      ),
                    ),
                  ],
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// 功能入口行
class _EntryTile extends StatelessWidget {
  final IconData icon;
  final Color iconColor;
  final String title;
  final String subtitle;
  final VoidCallback onTap;

  const _EntryTile({
    super.key,
    required this.icon,
    required this.iconColor,
    required this.title,
    required this.subtitle,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    return InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 16),
        child: Row(
          children: [
            Container(
              padding: const EdgeInsets.all(8),
              decoration: BoxDecoration(
                color: iconColor.withValues(alpha: 0.12),
                borderRadius: BorderRadius.circular(10),
              ),
              child: Icon(icon, color: iconColor, size: 20),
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
                  const SizedBox(height: 2),
                  Text(
                    subtitle,
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                  ),
                ],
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
}

// ---------------------------------------------------------------------------
// 收藏列表页（二级页面）
// ---------------------------------------------------------------------------

class _BookmarkListPage extends ConsumerWidget {
  const _BookmarkListPage();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final bookmarks = ref.watch(webBookmarkProvider);
    final theme = Theme.of(context);

    return Scaffold(
      appBar: AppBar(
        title: Text(context.l10n.myBrowser_bookmarks),
        actions: [
          IconButton(
            icon: const Icon(Symbols.add_rounded),
            tooltip: context.l10n.myBrowser_addManually,
            onPressed: () => _showAddDialog(context, ref),
          ),
        ],
      ),
      body: bookmarks.isEmpty
          ? Center(
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Icon(
                    Symbols.star_rounded,
                    size: 64,
                    color: theme.colorScheme.onSurfaceVariant.withValues(
                      alpha: 0.4,
                    ),
                  ),
                  const SizedBox(height: 16),
                  Text(
                    context.l10n.myBrowser_empty,
                    style: theme.textTheme.bodyLarge?.copyWith(
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                  ),
                ],
              ),
            )
          : SwipeActionScope(
              child: ListView.builder(
                padding: const EdgeInsets.all(16),
                itemCount: bookmarks.length,
                itemBuilder: (context, index) {
                  final item = bookmarks[index];
                  return Padding(
                    padding: EdgeInsets.only(
                      bottom: index < bookmarks.length - 1 ? 12 : 0,
                    ),
                    child: SwipeActionCell(
                      key: ValueKey(item.url),
                      trailingActions: [
                        SwipeAction(
                          icon: Symbols.edit_rounded,
                          color: Colors.blue,
                          label: S.current.myBrowser_edit,
                          onPressed: () => _showEditDialog(context, ref, item),
                        ),
                        SwipeAction(
                          icon: Symbols.delete_rounded,
                          color: theme.colorScheme.error,
                          label: S.current.myBrowser_delete,
                          onPressed: () => _confirmDelete(context, ref, item),
                        ),
                      ],
                      child: _BookmarkCard(
                        item: item,
                        onTap: () => WebViewPage.open(
                          context,
                          item.url,
                          title: item.title,
                        ),
                      ),
                    ),
                  );
                },
              ),
            ),
    );
  }

  void _showAddDialog(BuildContext context, WidgetRef ref) {
    final urlController = TextEditingController();
    final titleController = TextEditingController();

    showAppDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(S.current.myBrowser_addManually),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              controller: urlController,
              autofocus: true,
              keyboardType: TextInputType.url,
              decoration: InputDecoration(
                labelText: S.current.myBrowser_inputUrl,
                hintText: 'https://',
              ),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: titleController,
              decoration: InputDecoration(
                labelText: S.current.myBrowser_inputTitle,
              ),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: Text(S.current.common_cancel),
          ),
          FilledButton(
            onPressed: () {
              var url = urlController.text.trim();
              if (url.isEmpty) return;
              if (!url.startsWith('http://') && !url.startsWith('https://')) {
                url = 'https://$url';
              }
              ref
                  .read(webBookmarkProvider.notifier)
                  .add(
                    WebBookmark(
                      url: url,
                      title: titleController.text.trim(),
                      createdAt: DateTime.now(),
                    ),
                  );
              Navigator.pop(ctx);
            },
            child: Text(S.current.common_confirm),
          ),
        ],
      ),
    );
  }

  void _showEditDialog(BuildContext context, WidgetRef ref, WebBookmark item) {
    final titleController = TextEditingController(text: item.title);

    showAppDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(S.current.myBrowser_editTitle),
        content: TextField(
          controller: titleController,
          autofocus: true,
          decoration: InputDecoration(
            labelText: S.current.myBrowser_inputTitle,
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: Text(S.current.common_cancel),
          ),
          FilledButton(
            onPressed: () {
              final notifier = ref.read(webBookmarkProvider.notifier);
              notifier.removeByUrl(item.url);
              notifier.add(
                WebBookmark(
                  url: item.url,
                  title: titleController.text.trim(),
                  createdAt: item.createdAt,
                ),
              );
              Navigator.pop(ctx);
            },
            child: Text(S.current.common_confirm),
          ),
        ],
      ),
    );
  }

  void _confirmDelete(BuildContext context, WidgetRef ref, WebBookmark item) {
    showAppDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(S.current.myBrowser_delete),
        content: Text(S.current.myBrowser_confirmDelete),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: Text(S.current.common_cancel),
          ),
          FilledButton(
            onPressed: () {
              ref.read(webBookmarkProvider.notifier).removeByUrl(item.url);
              Navigator.pop(ctx);
            },
            style: FilledButton.styleFrom(
              backgroundColor: Theme.of(ctx).colorScheme.error,
            ),
            child: Text(S.current.myBrowser_delete),
          ),
        ],
      ),
    );
  }
}

/// 收藏卡片
class _BookmarkCard extends StatelessWidget {
  final WebBookmark item;
  final VoidCallback onTap;

  const _BookmarkCard({required this.item, required this.onTap});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final uri = Uri.tryParse(item.url);
    final host = uri?.host ?? '';

    return InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Row(
          children: [
            Container(
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: theme.colorScheme.primary.withValues(alpha: 0.1),
                borderRadius: BorderRadius.circular(12),
              ),
              child: Icon(
                Symbols.language_rounded,
                color: theme.colorScheme.primary,
                size: 24,
              ),
            ),
            const SizedBox(width: 16),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    item.title.isNotEmpty ? item.title : item.url,
                    style: theme.textTheme.titleSmall?.copyWith(
                      fontWeight: FontWeight.w600,
                    ),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  const SizedBox(height: 4),
                  Row(
                    children: [
                      Flexible(
                        child: Text(
                          host.isNotEmpty ? host : item.url,
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: theme.colorScheme.onSurfaceVariant,
                          ),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                      const SizedBox(width: 8),
                      Text(
                        TimeUtils.formatRelativeTime(item.createdAt),
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: theme.colorScheme.onSurfaceVariant,
                          fontSize: 11,
                        ),
                      ),
                    ],
                  ),
                ],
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
}
