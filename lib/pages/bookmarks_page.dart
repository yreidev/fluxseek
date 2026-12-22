import 'dart:async';
import 'dart:io';

import 'package:app_icons/app_icons.dart';
import 'package:common_ui/common_ui.dart';
import 'package:cross_file/cross_file.dart';
import 'package:dio/dio.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:m3e_ui/m3e_ui.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../l10n/s.dart';
import '../models/local_bookmark.dart';
import '../models/search_filter.dart';
import '../models/topic.dart';
import '../models/user.dart';
import '../navigation/nav_action_bus.dart';
import '../providers/nodeseek_providers.dart';
import '../providers/preferences_provider.dart';
import '../providers/shortcut_provider.dart';
import '../providers/user_content_search_provider.dart';
import '../services/app_error_handler.dart';
import '../services/local_bookmark_service.dart';
import '../services/nodeseek/node_seek_client.dart';
import '../services/notion/notion_bookmark_auto_sync.dart';
import '../services/notion/notion_config.dart';
import '../services/notion/notion_sync_service.dart';
import '../services/toast_service.dart';
import '../services/webdav/webdav_bookmark_sync_service.dart';
import '../services/webdav/webdav_config.dart';
import '../theme/app_colors.dart';
import '../utils/dialog_utils.dart';
import '../utils/platform_utils.dart';
import '../utils/responsive.dart';
import '../utils/share_utils.dart';
import '../utils/time_utils.dart';
import '../widgets/bookmark/bookmark_edit_sheet.dart';
import '../widgets/common/emoji_text.dart';
import '../widgets/common/error_view.dart';
import '../widgets/layout/master_detail_layout.dart';
import '../widgets/search/searchable_app_bar.dart';
import '../widgets/search/user_content_search_view.dart';
import '../widgets/topic/topic_item_builder.dart';
import '../widgets/topic/topic_list_skeleton.dart';
import '../widgets/topic/topic_preview_dialog.dart';
import 'notion_settings_page.dart';
import 'topic_detail_page/topic_detail_page.dart';
import 'webdav_bookmark_settings_page.dart';

/// 我的书签页面（双 Tab：在线书签 / 本地收藏库 + 宽屏 Master-Detail 双栏预览）
class BookmarksPage extends ConsumerStatefulWidget {
  const BookmarksPage({super.key, this.isActive = true});

  /// 是否为当前活跃的 tab（嵌入底栏时用于决定是否响应 NavActionBus）
  final bool isActive;

  @override
  ConsumerState<BookmarksPage> createState() => _BookmarksPageState();
}

class _BookmarksPageState extends ConsumerState<BookmarksPage>
    with SingleTickerProviderStateMixin {
  final ScrollController _onlineScrollController = ScrollController();
  final ScrollController _localScrollController = ScrollController();
  final GlobalKey<M3eRefreshIndicatorState> _onlineRefreshKey =
      GlobalKey<M3eRefreshIndicatorState>();
  final GlobalKey<M3eRefreshIndicatorState> _localRefreshKey =
      GlobalKey<M3eRefreshIndicatorState>();
  late final TabController _libraryTabController;
  late final UserContentSearchNotifier _searchNotifier;

  final LocalBookmarkService _localService = LocalBookmarkService.instance;
  ProviderSubscription<AsyncValue<User?>>? _accountSub;

  String _activeAccountKey = LocalBookmarkService.anonymousAccountKey;
  bool _localLoading = true;
  bool _localSyncing = false;
  bool _localSearchMode = false;
  String _localSearchQuery = '';
  String? _selectedCategory;
  String? _selectedTag;
  bool _onlyPinned = false;
  bool _onlyOffline = false;
  LocalBookmarkSortBy _sortBy = LocalBookmarkSortBy.latest;
  List<LocalBookmark> _localItems = const [];
  List<String> _categories = const [];
  List<String> _tags = const [];

  bool _canShowBothPanes = false;
  ({int topicId, String title, int? scrollToPostNumber})? _selectedDetail;

  bool get _isLocalTab => _libraryTabController.index == 1;

  @override
  void initState() {
    super.initState();
    _libraryTabController = TabController(length: 2, vsync: this)
      ..addListener(_onTabChanged);
    _onlineScrollController.addListener(_onOnlineScroll);
    _searchNotifier = ref.read(
      userContentSearchProvider(SearchInType.bookmarks).notifier,
    );
    _localService.addListener(_onLocalStoreChanged);
    if (PlatformUtils.isDesktop) {
      desktopRefreshNotifier.addListener(_onDesktopRefresh);
    }

    _accountSub = ref.listenManual<AsyncValue<User?>>(
      currentUserProvider,
      (_, next) => unawaited(_syncAccountScope(next.value)),
      fireImmediately: true,
    );
  }

  @override
  void dispose() {
    if (PlatformUtils.isDesktop) {
      desktopRefreshNotifier.removeListener(_onDesktopRefresh);
    }
    _accountSub?.close();
    _localService.removeListener(_onLocalStoreChanged);
    _libraryTabController.removeListener(_onTabChanged);
    _libraryTabController.dispose();
    _onlineScrollController.dispose();
    _localScrollController.dispose();
    Future(_searchNotifier.exitSearchMode);
    super.dispose();
  }

  void _onDesktopRefresh() {
    if (!mounted || !widget.isActive) return;
    if (_isLocalTab) {
      _localRefreshKey.currentState?.show();
    } else {
      _onlineRefreshKey.currentState?.show();
    }
  }

  String _accountKeyForUser(User? user) {
    if (user == null) return LocalBookmarkService.anonymousAccountKey;
    return LocalBookmarkService.normalizeAccountKey(
      user.id > 0 ? 'user:${user.id}' : 'name:${user.username}',
    );
  }

  Future<void> _syncAccountScope(User? user) async {
    final nextKey = _accountKeyForUser(user);
    final changed = nextKey != _activeAccountKey;
    _activeAccountKey = nextKey;
    if (changed) {
      _selectedCategory = null;
      _selectedTag = null;
      _localSearchQuery = '';
    }
    await _localService.switchAccount(nextKey);
    unawaited(NotionBookmarkAutoSync.instance.onAccountChanged(nextKey));
    await _reloadLocalBookmarks();
  }

  void _onLocalStoreChanged() {
    if (!mounted) return;
    unawaited(_reloadLocalBookmarks());
  }

  void _onTabChanged() {
    if (!mounted) return;
    setState(() {
      if (!_isLocalTab && _localSearchMode) {
        _localSearchMode = false;
        _localSearchQuery = '';
      }
    });
  }

  Future<void> _reloadLocalBookmarks() async {
    final items = await _localService.query(
      search: _localSearchQuery,
      category: _selectedCategory,
      tag: _selectedTag,
      onlyOffline: _onlyOffline,
      onlyPinned: _onlyPinned,
      sortBy: _sortBy,
    );
    final cats = await _localService.getCategories();
    final tags = await _localService.getTags();
    if (!mounted) return;
    setState(() {
      _localItems = items;
      _categories = cats;
      _tags = tags;
      _localLoading = false;
      if (_selectedCategory != null && !cats.contains(_selectedCategory)) {
        _selectedCategory = null;
      }
      if (_selectedTag != null && !tags.contains(_selectedTag)) {
        _selectedTag = null;
      }
    });
  }

  void _onOnlineScroll() {
    _publishScrollProgress();
    if (_onlineScrollController.position.pixels >=
        _onlineScrollController.position.maxScrollExtent - 200) {
      ref.read(bookmarksProvider.notifier).loadMore();
    }
  }

  void _publishScrollProgress() {
    if (!_onlineScrollController.hasClients) return;
    final raw = _onlineScrollController.offset;
    final progress = raw < 0 ? 0.0 : raw;
    final current = ref.read(navScrollProgressProvider(NavEntryIds.bookmarks));
    final atZero = progress == 0 && current != 0;
    final crossed =
        (progress >= navScrollIconThreshold) !=
        (current >= navScrollIconThreshold);
    if (!atZero && !crossed && (progress - current).abs() < 4.0) return;
    ref.read(navScrollProgressProvider(NavEntryIds.bookmarks).notifier).state =
        progress;
  }

  Future<void> _onOnlineRefresh() async {
    await ref.read(bookmarksProvider.notifier).refresh();
  }

  Future<void> _onLocalRefresh() async {
    await _localService.load(force: true);
    await _reloadLocalBookmarks();
  }

  void _openTopicTarget({
    required int topicId,
    required String title,
    int? scrollToPostNumber,
  }) {
    if (_canShowBothPanes) {
      setState(() {
        _selectedDetail = (
          topicId: topicId,
          title: title,
          scrollToPostNumber: scrollToPostNumber,
        );
      });
      return;
    }
    Navigator.push(
      context,
      InteractionPageRoute(
        builder: (_) => TopicDetailPage(
          topicId: topicId,
          initialTitle: title,
          scrollToPostNumber: scrollToPostNumber,
        ),
      ),
    );
  }

  void _onItemTap(Topic topic) {
    _openTopicTarget(
      topicId: topic.id,
      title: topic.title,
      scrollToPostNumber: topic.bookmarkedPostNumber ?? topic.lastReadPostNumber,
    );
  }

  Future<void> _importFromOnline() async {
    var topics = ref.read(bookmarksProvider).value;
    if (topics == null || topics.isEmpty) {
      try {
        await ref.read(bookmarksProvider.notifier).refresh();
        topics = ref.read(bookmarksProvider).value;
      } catch (_) {}
    }
    if (topics == null || topics.isEmpty) {
      ToastService.showInfo(S.current.localBookmark_importOnlineEmpty);
      return;
    }
    final result = await _localService.importFromTopics(topics);
    ToastService.showSuccess(
      S.current.localBookmark_importedCount(result.added, result.updated),
    );
    if (_libraryTabController.index != 1) {
      _libraryTabController.animateTo(1);
    }
  }

  Future<void> _syncWebDav() async {
    if (_localSyncing) return;
    final cfg = await WebDavConfigStore.instance.load(_activeAccountKey);
    if (!cfg.isConfigured) {
      if (!mounted) return;
      ToastService.showInfo(S.current.webdav_notConfigured);
      await Navigator.push(
        context,
        InteractionPageRoute(builder: (_) => const WebDavBookmarkSettingsPage()),
      );
      return;
    }
    setState(() => _localSyncing = true);
    try {
      final report = await WebDavBookmarkSyncService.instance.sync(
        accountKey: _activeAccountKey,
        configOverride: cfg,
      );
      if (report.hasChanges) {
        ToastService.showSuccess(
          S.current.webdav_syncComplete(
            report.totalActive,
            report.uploadedArticles,
            report.downloadedArticles,
          ),
        );
      } else {
        ToastService.showInfo(S.current.webdav_syncNoChanges);
      }
    } catch (e) {
      ToastService.showError(S.current.webdav_syncFailed('$e'));
    } finally {
      if (mounted) setState(() => _localSyncing = false);
    }
  }

  Future<void> _syncNotion() async {
    if (_localSyncing) return;
    final cfg = await NotionConfigStore.instance.load(_activeAccountKey);
    if (!cfg.isConfigured) {
      if (!mounted) return;
      ToastService.showInfo(S.current.notion_notConfigured);
      await Navigator.push(
        context,
        InteractionPageRoute(builder: (_) => const NotionSettingsPage()),
      );
      return;
    }
    setState(() => _localSyncing = true);
    try {
      final report = await NotionSyncService.instance.syncAll(
        accountKey: _activeAccountKey,
        configOverride: cfg,
        incremental: true,
      );
      if (report.hasChanges) {
        ToastService.showSuccess(
          S.current.notion_syncComplete(
            report.uploaded,
            report.downloaded,
            report.contentSynced,
          ),
        );
      } else {
        ToastService.showInfo(S.current.notion_syncNoChanges);
      }
    } catch (e) {
      ToastService.showError(S.current.notion_syncFailed('$e'));
    } finally {
      if (mounted) setState(() => _localSyncing = false);
    }
  }

  Future<void> _exportJsonBackup() async {
    try {
      final jsonStr = await _localService.exportJson();
      final count = (await _localService.getAll()).length;
      final dir = await getTemporaryDirectory();
      final filename =
          'fluxseek_bookmarks_${DateTime.now().millisecondsSinceEpoch}.json';
      final file = File(p.join(dir.path, filename));
      await file.writeAsString(jsonStr);
      await ShareUtils.shareOrSaveFile(
        XFile(file.path, mimeType: 'application/json'),
        subject: S.current.localBookmark_exportJson,
      );
      ToastService.showSuccess(S.current.localBookmark_exportSuccess(count));
    } catch (e, s) {
      AppErrorHandler.handleUnexpected(e, s);
    }
  }

  Future<void> _importJsonBackup() async {
    try {
      final files = await FilePicker.pickFiles(
        type: FileType.custom,
        allowedExtensions: ['json'],
      );
      if (files.isEmpty) return;
      final path = files.single.path;
      if (path == null) return;
      final raw = await File(path).readAsString();
      final result = await _localService.importJson(raw);
      ToastService.showSuccess(
        S.current.localBookmark_importSuccess(
          result.added,
          result.updated,
          result.skipped,
        ),
      );
    } catch (e) {
      ToastService.showError(S.current.localBookmark_importFailed('$e'));
    }
  }

  Future<void> _editLocalBookmark(LocalBookmark item) async {
    final result = await LocalBookmarkEditSheet.show(
      context,
      title: item.title,
      initialCategory: item.category,
      initialTags: item.tags,
      initialNote: item.note,
      initialPinned: item.pinned,
    );
    if (result == null || !mounted) return;
    if (result.deleted) {
      await _localService.softDelete(item.dedupeKey);
      ToastService.showSuccess(S.current.localBookmark_deleted);
    } else {
      await _localService.updateMetadata(
        item.dedupeKey,
        category: result.category,
        clearCategory: result.category == null,
        tags: result.tags,
        note: result.note,
        clearNote: result.note == null,
        pinned: result.pinned,
      );
      ToastService.showSuccess(S.current.localBookmark_updated);
    }
  }

  Future<void> _exportItemToNotion(LocalBookmark item) async {
    final cfg = await NotionConfigStore.instance.load(_activeAccountKey);
    if (!cfg.isConfigured) {
      if (!mounted) return;
      ToastService.showInfo(S.current.notion_notConfigured);
      await Navigator.push(
        context,
        InteractionPageRoute(builder: (_) => const NotionSettingsPage()),
      );
      return;
    }
    try {
      await NotionSyncService.instance.exportBookmark(
        item,
        accountKey: _activeAccountKey,
        configOverride: cfg,
      );
      ToastService.showSuccess(S.current.notion_exportSuccess);
    } catch (e) {
      ToastService.showError(S.current.notion_syncFailed('$e'));
    }
  }

  Future<void> _openLocalBookmark(LocalBookmark item) async {
    if (!item.hasOfflineContent) {
      _openTopicTarget(
        topicId: item.topicId,
        title: item.title,
        scrollToPostNumber: item.postId,
      );
      return;
    }

    final snapshot = await _localService.readArticleMarkdown(item);
    if (!mounted) return;
    if (snapshot == null || snapshot.trim().isEmpty) {
      _openTopicTarget(
        topicId: item.topicId,
        title: item.title,
        scrollToPostNumber: item.postId,
      );
      return;
    }

    await showAppBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      builder: (ctx) => DraggableScrollableSheet(
        expand: false,
        initialChildSize: 0.72,
        maxChildSize: 0.94,
        minChildSize: 0.4,
        builder: (_, controller) => Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 8, 8),
              child: Row(
                children: [
                  const Icon(Symbols.offline_pin_rounded, size: 20),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      item.title,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: Theme.of(ctx).textTheme.titleSmall?.copyWith(
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                  TextButton.icon(
                    onPressed: () {
                      Navigator.pop(ctx);
                      _openTopicTarget(
                        topicId: item.topicId,
                        title: item.title,
                        scrollToPostNumber: item.postId,
                      );
                    },
                    icon: const Icon(Symbols.open_in_new_rounded, size: 16),
                    label: Text(ctx.l10n.localBookmark_openOnline),
                  ),
                ],
              ),
            ),
            const Divider(height: 1),
            Expanded(
              child: SingleChildScrollView(
                controller: controller,
                padding: const EdgeInsets.all(16),
                child: SelectableText(
                  snapshot,
                  style: Theme.of(
                    ctx,
                  ).textTheme.bodyMedium?.copyWith(height: 1.55),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  MenuTabBar<void> _buildLibraryTabBar(BuildContext context) {
    final l10n = context.l10n;
    return MenuTabBar<void>(
      controller: _libraryTabController,
      mode: MenuTabMode.label,
      items: [
        MenuTabItem<void>(
          label: l10n.localBookmark_tabOnline,
          icon: Symbols.bookmark_rounded,
        ),
        MenuTabItem<void>(
          label: l10n.localBookmark_tabLocal,
          icon: Symbols.bookmarks_rounded,
        ),
      ],
    );
  }

  List<Widget> _buildOverflowActions(AppLocalizations l10n) {
    return [
      SwipeDismissiblePopupMenuButton<String>(
        tooltip: l10n.common_more,
        icon: _localSyncing
            ? const LoadingSpinner(size: 18)
            : const Icon(Symbols.more_vert_rounded),
        onSelected: (value) {
          switch (value) {
            case 'import_online':
              unawaited(_importFromOnline());
            case 'sync_webdav':
              unawaited(_syncWebDav());
            case 'sync_notion':
              unawaited(_syncNotion());
            case 'export_json':
              unawaited(_exportJsonBackup());
            case 'import_json':
              unawaited(_importJsonBackup());
            case 'webdav_settings':
              Navigator.push(
                context,
                InteractionPageRoute(
                  builder: (_) => const WebDavBookmarkSettingsPage(),
                ),
              );
            case 'notion_settings':
              Navigator.push(
                context,
                InteractionPageRoute(
                  builder: (_) => const NotionSettingsPage(),
                ),
              );
          }
        },
        itemBuilder: (_) => [
          PopupMenuItem(
            value: 'import_online',
            child: ListTile(
              dense: true,
              contentPadding: EdgeInsets.zero,
              leading: const Icon(Symbols.download_for_offline_rounded),
              title: Text(l10n.localBookmark_importFromOnline),
            ),
          ),
          PopupMenuItem(
            value: 'sync_webdav',
            child: ListTile(
              dense: true,
              contentPadding: EdgeInsets.zero,
              leading: const Icon(Symbols.cloud_sync_rounded),
              title: Text(l10n.localBookmark_syncWebdav),
            ),
          ),
          PopupMenuItem(
            value: 'sync_notion',
            child: ListTile(
              dense: true,
              contentPadding: EdgeInsets.zero,
              leading: const Icon(Symbols.sync_alt_rounded),
              title: Text(l10n.localBookmark_syncNotion),
            ),
          ),
          const PopupMenuDivider(),
          PopupMenuItem(
            value: 'export_json',
            child: ListTile(
              dense: true,
              contentPadding: EdgeInsets.zero,
              leading: const Icon(Symbols.upload_file_rounded),
              title: Text(l10n.localBookmark_exportJson),
            ),
          ),
          PopupMenuItem(
            value: 'import_json',
            child: ListTile(
              dense: true,
              contentPadding: EdgeInsets.zero,
              leading: const Icon(Symbols.file_open_rounded),
              title: Text(l10n.localBookmark_importJson),
            ),
          ),
          const PopupMenuDivider(),
          PopupMenuItem(
            value: 'webdav_settings',
            child: ListTile(
              dense: true,
              contentPadding: EdgeInsets.zero,
              leading: const Icon(Symbols.settings_rounded),
              title: Text(l10n.webdav_title),
            ),
          ),
          PopupMenuItem(
            value: 'notion_settings',
            child: ListTile(
              dense: true,
              contentPadding: EdgeInsets.zero,
              leading: const Icon(Symbols.table_chart_rounded),
              title: Text(l10n.notion_title),
            ),
          ),
        ],
      ),
    ];
  }

  @override
  Widget build(BuildContext context) {
    final bookmarksAsync = ref.watch(bookmarksProvider);
    final onlineSearchState = ref.watch(
      userContentSearchProvider(SearchInType.bookmarks),
    );
    _canShowBothPanes = MasterDetailLayout.canShowBothPanesFor(context);

    final isSearchActive = _isLocalTab
        ? _localSearchMode
        : onlineSearchState.isSearchMode;

    ref.listen(navActionBusProvider, (_, event) {
      if (event == null || event.targetId != NavEntryIds.bookmarks) return;
      if (!widget.isActive) return;
      final activeScroll = _isLocalTab
          ? _localScrollController
          : _onlineScrollController;
      switch (event.action) {
        case NavAction.scrollToTop:
          if (activeScroll.hasClients) {
            activeScroll.animateTo(
              0,
              duration: const Duration(milliseconds: 300),
              curve: Curves.easeOut,
            );
          }
          break;
        case NavAction.refresh:
          if (activeScroll.hasClients) {
            activeScroll.animateTo(
              0,
              duration: const Duration(milliseconds: 300),
              curve: Curves.easeOut,
            );
          }
          if (_isLocalTab) {
            _onLocalRefresh();
          } else {
            _onOnlineRefresh();
          }
          ref.resetNavScrollProgress(NavEntryIds.bookmarks);
          break;
      }
    });

    final l10n = context.l10n;

    final master = PopScope(
      canPop: !isSearchActive && !_isLocalTab,
      onPopInvokedWithResult: (bool didPop, dynamic result) {
        if (didPop) return;
        if (_isLocalTab && _localSearchMode) {
          setState(() {
            _localSearchMode = false;
            _localSearchQuery = '';
          });
          unawaited(_reloadLocalBookmarks());
        } else if (!_isLocalTab && onlineSearchState.isSearchMode) {
          ref
              .read(userContentSearchProvider(SearchInType.bookmarks).notifier)
              .exitSearchMode();
        } else if (_isLocalTab) {
          _libraryTabController.animateTo(0);
        }
      },
      child: Scaffold(
        appBar: SearchableAppBar(
          title: l10n.bookmarks_title,
          bottom: _buildLibraryTabBar(context),
          isSearchMode: isSearchActive,
          showSubmitSearchButton: !_isLocalTab,
          initialSearchText: _isLocalTab ? _localSearchQuery : null,
          searchHint: _isLocalTab
              ? l10n.localBookmark_searchHint
              : l10n.bookmarks_searchHint,
          showFilterButton: !_isLocalTab && onlineSearchState.isSearchMode,
          filterActive: onlineSearchState.filter.isNotEmpty,
          onFilterPressed: () =>
              showSearchFilterPanel(context, ref, SearchInType.bookmarks),
          onSearchPressed: () {
            if (_isLocalTab) {
              setState(() => _localSearchMode = true);
            } else {
              ref
                  .read(
                    userContentSearchProvider(SearchInType.bookmarks).notifier,
                  )
                  .enterSearchMode();
            }
          },
          onCloseSearch: () {
            if (_isLocalTab) {
              setState(() {
                _localSearchMode = false;
                _localSearchQuery = '';
              });
              unawaited(_reloadLocalBookmarks());
            } else {
              ref
                  .read(
                    userContentSearchProvider(SearchInType.bookmarks).notifier,
                  )
                  .exitSearchMode();
            }
          },
          onSearchChanged: _isLocalTab
              ? (value) {
                  setState(() => _localSearchQuery = value.trim());
                  unawaited(_reloadLocalBookmarks());
                }
              : null,
          onSearch: (query) {
            if (_isLocalTab) {
              setState(() => _localSearchQuery = query.trim());
              unawaited(_reloadLocalBookmarks());
            } else {
              ref
                  .read(
                    userContentSearchProvider(SearchInType.bookmarks).notifier,
                  )
                  .search(query);
            }
          },
          trailingActions: _buildOverflowActions(l10n),
        ),
        body: TabBarView(
          controller: _libraryTabController,
          children: [
            // Tab 1: 在线书签
            Stack(
              children: [
                Offstage(
                  offstage: onlineSearchState.isSearchMode,
                  child: _buildOnlineTopicList(bookmarksAsync),
                ),
                if (onlineSearchState.isSearchMode)
                  UserContentSearchView(
                    inType: SearchInType.bookmarks,
                    emptySearchHint: l10n.bookmarks_emptySearchHint,
                  ),
              ],
            ),
            // Tab 2: 本地收藏库
            _buildLocalLibraryTab(context),
          ],
        ),
      ),
    );

    if (!_canShowBothPanes) return master;

    final selected = _selectedDetail;
    return MasterDetailLayout(
      master: master,
      detail: selected == null
          ? null
          : TopicDetailPage(
              key: ValueKey('bookmark_topic_${selected.topicId}'),
              topicId: selected.topicId,
              initialTitle: selected.title,
              scrollToPostNumber: selected.scrollToPostNumber,
              embeddedMode: true,
              parentActive: widget.isActive,
            ),
    );
  }

  Widget _buildLocalLibraryTab(BuildContext context) {
    final l10n = context.l10n;
    final bottomPadding = MediaQuery.paddingOf(context).bottom;

    return Column(
      children: [
        // 筛选与排序工具条
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 8, 12, 4),
          child: Row(
            children: [
              Expanded(
                child: SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: Row(
                    children: [
                      FilterChip(
                        label: Text(l10n.localBookmark_filterAll),
                        selected:
                            !_onlyPinned &&
                            !_onlyOffline &&
                            _selectedCategory == null &&
                            _selectedTag == null,
                        onSelected: (_) {
                          setState(() {
                            _onlyPinned = false;
                            _onlyOffline = false;
                            _selectedCategory = null;
                            _selectedTag = null;
                          });
                          unawaited(_reloadLocalBookmarks());
                        },
                      ),
                      const SizedBox(width: 6),
                      FilterChip(
                        label: Text(l10n.localBookmark_filterPinned),
                        selected: _onlyPinned,
                        onSelected: (v) {
                          setState(() => _onlyPinned = v);
                          unawaited(_reloadLocalBookmarks());
                        },
                      ),
                      const SizedBox(width: 6),
                      FilterChip(
                        label: Text(l10n.localBookmark_filterOffline),
                        selected: _onlyOffline,
                        onSelected: (v) {
                          setState(() => _onlyOffline = v);
                          unawaited(_reloadLocalBookmarks());
                        },
                      ),
                      for (final cat in _categories) ...[
                        const SizedBox(width: 6),
                        ChoiceChip(
                          label: Text(cat),
                          selected: _selectedCategory == cat,
                          onSelected: (selected) {
                            setState(
                              () => _selectedCategory = selected ? cat : null,
                            );
                            unawaited(_reloadLocalBookmarks());
                          },
                        ),
                      ],
                      for (final tag in _tags) ...[
                        const SizedBox(width: 6),
                        ChoiceChip(
                          label: Text('#$tag'),
                          selected: _selectedTag == tag,
                          onSelected: (selected) {
                            setState(
                              () => _selectedTag = selected ? tag : null,
                            );
                            unawaited(_reloadLocalBookmarks());
                          },
                        ),
                      ],
                    ],
                  ),
                ),
              ),
              const SizedBox(width: 4),
              SwipeDismissiblePopupMenuButton<LocalBookmarkSortBy>(
                tooltip: _sortLabel(l10n, _sortBy),
                icon: const Icon(Symbols.sort_rounded),
                onSelected: (mode) {
                  setState(() => _sortBy = mode);
                  unawaited(_reloadLocalBookmarks());
                },
                itemBuilder: (_) => LocalBookmarkSortBy.values
                    .map(
                      (mode) => PopupMenuItem<LocalBookmarkSortBy>(
                        value: mode,
                        child: Row(
                          children: [
                            if (_sortBy == mode)
                              const Icon(Symbols.check_rounded, size: 16)
                            else
                              const SizedBox(width: 16),
                            const SizedBox(width: 8),
                            Text(_sortLabel(l10n, mode)),
                          ],
                        ),
                      ),
                    )
                    .toList(),
              ),
            ],
          ),
        ),
        Expanded(
          child: M3eRefreshIndicator(
            key: _localRefreshKey,
            onRefresh: _onLocalRefresh,
            child: _localLoading
                ? const TopicListSkeleton()
                : _localItems.isEmpty
                ? LayoutBuilder(
                    builder: (context, constraints) => SingleChildScrollView(
                      physics: const AlwaysScrollableScrollPhysics(),
                      child: ConstrainedBox(
                        constraints: BoxConstraints(
                          minHeight: constraints.maxHeight,
                        ),
                        child: AppEmptyState(
                          icon: const Icon(Symbols.bookmarks_rounded),
                          title: l10n.localBookmark_empty,
                          message: l10n.localBookmark_emptyHint,
                          action: FilledButton.tonalIcon(
                            onPressed: _importFromOnline,
                            icon: const Icon(
                              Symbols.download_for_offline_rounded,
                              size: 18,
                            ),
                            label: Text(l10n.localBookmark_importFromOnline),
                          ),
                        ),
                      ),
                    ),
                  )
                : ListView.builder(
                    controller: _localScrollController,
                    padding: EdgeInsets.fromLTRB(
                      12,
                      4,
                      12,
                      12 + bottomPadding,
                    ),
                    itemCount: _localItems.length,
                    itemBuilder: (context, index) =>
                        _buildLocalBookmarkCard(context, _localItems[index]),
                  ),
          ),
        ),
      ],
    );
  }

  Widget _buildLocalBookmarkCard(BuildContext context, LocalBookmark item) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final l10n = context.l10n;
    final isSelected =
        _canShowBothPanes && _selectedDetail?.topicId == item.topicId;
    final cardRadius = context.shapes.borderRadius(10);

    Widget card = Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: DecoratedBox(
        decoration: ShapeDecoration(
          color: isSelected
              ? cs.primaryContainer.withValues(alpha: 0.4)
              : PageBackgroundScope.contentColor(
                  context,
                  theme.cardTheme.color ?? cs.surfaceContainerLow,
                ),
          shape: RoundedSuperellipseBorder(
            borderRadius: cardRadius,
            side: isSelected
                ? BorderSide(color: cs.primary.withValues(alpha: 0.5))
                : BorderSide.none,
          ),
        ),
        child: Material(
          type: MaterialType.transparency,
          child: InkWell(
            customBorder: RoundedSuperellipseBorder(borderRadius: cardRadius),
            onTap: () => unawaited(_openLocalBookmark(item)),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      if (item.pinned)
                        Padding(
                          padding: const EdgeInsets.only(right: 6, top: 2),
                          child: Icon(
                            Symbols.push_pin_rounded,
                            fill: 1,
                            size: 15,
                            color: context.emphasis.accent,
                          ),
                        ),
                      Expanded(
                        child: EmojiText(
                          item.title,
                          style: theme.textTheme.bodyMedium?.copyWith(
                            fontSize: 15,
                            fontWeight: FontWeight.w600,
                            height: 1.3,
                          ),
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                      SwipeDismissiblePopupMenuButton<String>(
                        padding: EdgeInsets.zero,
                        iconSize: 20,
                        onSelected: (action) {
                          switch (action) {
                            case 'pin':
                              unawaited(
                                _localService.togglePin(item.dedupeKey),
                              );
                            case 'edit':
                              unawaited(_editLocalBookmark(item));
                            case 'notion':
                              unawaited(_exportItemToNotion(item));
                            case 'open':
                              _openTopicTarget(
                                topicId: item.topicId,
                                title: item.title,
                                scrollToPostNumber: item.postId,
                              );
                            case 'delete':
                              unawaited(
                                _localService.softDelete(item.dedupeKey),
                              );
                              ToastService.showSuccess(
                                S.current.localBookmark_deleted,
                              );
                          }
                        },
                        itemBuilder: (_) => [
                          PopupMenuItem(
                            value: 'pin',
                            child: Text(
                              item.pinned
                                  ? l10n.localBookmark_unpin
                                  : l10n.localBookmark_pin,
                            ),
                          ),
                          PopupMenuItem(
                            value: 'edit',
                            child: Text(l10n.localBookmark_editTitle),
                          ),
                          PopupMenuItem(
                            value: 'open',
                            child: Text(l10n.localBookmark_openOnline),
                          ),
                          PopupMenuItem(
                            value: 'notion',
                            child: Text(l10n.localBookmark_exportToNotion),
                          ),
                          const PopupMenuDivider(),
                          PopupMenuItem(
                            value: 'delete',
                            child: Text(
                              l10n.common_delete,
                              style: TextStyle(color: cs.error),
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                  if (item.note != null && item.note!.isNotEmpty) ...[
                    const SizedBox(height: 6),
                    Text(
                      item.note!,
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: context.emphasis.accent,
                      ),
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ],
                  if (item.excerpt != null && item.excerpt!.isNotEmpty) ...[
                    const SizedBox(height: 6),
                    Text(
                      item.excerpt!,
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: cs.onSurfaceVariant,
                        height: 1.35,
                      ),
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ],
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 6,
                    runSpacing: 4,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      if (item.category != null && item.category!.isNotEmpty)
                        _SmallMetaChip(
                          label: item.category!,
                          color: cs.secondaryContainer,
                          textColor: cs.onSecondaryContainer,
                        ),
                      for (final tag in item.tags)
                        _SmallMetaChip(
                          label: '#$tag',
                          color: cs.surfaceContainerHighest,
                          textColor: cs.onSurfaceVariant,
                        ),
                      if (item.hasOfflineContent)
                        _SmallMetaChip(
                          label: l10n.localBookmark_offlineBadge,
                          color: cs.tertiaryContainer,
                          textColor: cs.onTertiaryContainer,
                          icon: Symbols.offline_pin_rounded,
                        ),
                      if (item.notionPageId != null &&
                          item.notionPageId!.isNotEmpty)
                        _SmallMetaChip(
                          label: 'Notion',
                          color: cs.primaryContainer,
                          textColor: cs.onPrimaryContainer,
                          icon: Symbols.cloud_done_rounded,
                        ),
                    ],
                  ),
                  const SizedBox(height: 6),
                  Row(
                    children: [
                      if (item.author != null && item.author!.isNotEmpty) ...[
                        Text(
                          item.author!,
                          style: theme.textTheme.labelSmall?.copyWith(
                            color: cs.onSurfaceVariant,
                          ),
                        ),
                        const SizedBox(width: 8),
                      ],
                      Text(
                        l10n.localBookmark_viewsCount(item.viewCount),
                        style: theme.textTheme.labelSmall?.copyWith(
                          color: cs.onSurfaceVariant,
                        ),
                      ),
                      const Spacer(),
                      Text(
                        TimeUtils.formatDetailTime(item.updatedAt),
                        style: theme.textTheme.labelSmall?.copyWith(
                          color: cs.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );

    if (!Responsive.isMobile(context)) {
      card = Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(
            maxWidth: Breakpoints.maxContentWidth,
          ),
          child: card,
        ),
      );
    }
    return card;
  }

  String _sortLabel(AppLocalizations l10n, LocalBookmarkSortBy mode) {
    return switch (mode) {
      LocalBookmarkSortBy.latest => l10n.localBookmark_sortLatest,
      LocalBookmarkSortBy.oldest => l10n.localBookmark_sortOldest,
      LocalBookmarkSortBy.mostViewed => l10n.localBookmark_sortMostViewed,
      LocalBookmarkSortBy.title => l10n.localBookmark_sortTitle,
    };
  }

  /// 卡片顶部色带：书签名称、提醒时间
  Widget? _buildBookmarkTopBar(BuildContext context, Topic topic) {
    final hasName =
        topic.bookmarkName != null && topic.bookmarkName!.isNotEmpty;
    final hasReminder = topic.bookmarkReminderAt != null;
    if (!hasName && !hasReminder) return null;

    final colorScheme = Theme.of(context).colorScheme;
    final isExpired =
        hasReminder && topic.bookmarkReminderAt!.isBefore(DateTime.now());
    final bgColor = isExpired
        ? colorScheme.errorContainer.withValues(alpha: 0.5)
        : colorScheme.secondaryContainer.withValues(alpha: 0.6);
    final fgColor = isExpired
        ? colorScheme.error
        : colorScheme.onSecondaryContainer;

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 5),
      color: bgColor,
      child: Text.rich(
        TextSpan(
          children: [
            if (hasName) ...[
              WidgetSpan(
                alignment: PlaceholderAlignment.middle,
                child: Icon(Symbols.bookmark_rounded, size: 13, color: fgColor),
              ),
              TextSpan(text: ' ${topic.bookmarkName!}'),
            ],
            if (hasReminder) ...[
              if (hasName)
                TextSpan(
                  text: '  ·  ',
                  style: TextStyle(color: fgColor.withValues(alpha: 0.4)),
                ),
              WidgetSpan(
                alignment: PlaceholderAlignment.middle,
                child: Icon(Symbols.alarm_rounded, size: 13, color: fgColor),
              ),
              TextSpan(
                text: isExpired
                    ? context.l10n.bookmarks_expired
                    : ' ${TimeUtils.formatDetailTime(topic.bookmarkReminderAt!)}',
              ),
            ],
          ],
        ),
        style: TextStyle(fontSize: 12, color: fgColor, height: 1.3),
      ),
    );
  }

  /// 卡片底部：摘要
  Widget? _buildBookmarkExcerpt(BuildContext context, Topic topic) {
    if (topic.excerpt == null) return null;
    final cleaned = _cleanExcerpt(topic.excerpt!);
    if (cleaned.isEmpty) return null;

    final colorScheme = Theme.of(context).colorScheme;
    return Text(
      cleaned,
      style: TextStyle(
        fontSize: 12,
        color: colorScheme.onSurfaceVariant.withValues(alpha: 0.7),
        height: 1.4,
      ),
      maxLines: 2,
      overflow: TextOverflow.ellipsis,
    );
  }

  String _cleanExcerpt(String html) {
    return html
        .replaceAll(RegExp(r'<[^>]*>'), '')
        .replaceAll('&hellip;', '...')
        .replaceAll('&amp;', '&')
        .replaceAll('&lt;', '<')
        .replaceAll('&gt;', '>')
        .replaceAll('&quot;', '"')
        .replaceAll('&#39;', "'")
        .replaceAll('&nbsp;', ' ')
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();
  }

  List<PreviewAction> _buildPreviewActions(Topic topic) {
    final theme = Theme.of(context);
    final bookmarkId = topic.bookmarkId;
    if (bookmarkId == null) return [];

    return [
      PreviewAction(
        icon: Symbols.edit_rounded,
        label: context.l10n.bookmark_editBookmark,
        color: theme.colorScheme.primary,
        onTap: () => _editBookmark(topic),
      ),
      PreviewAction(
        icon: Symbols.download_for_offline_rounded,
        label: context.l10n.localBookmark_importFromOnline,
        onTap: () async {
          final res = await _localService.importFromTopics([topic]);
          ToastService.showSuccess(
            S.current.localBookmark_importedCount(res.added, res.updated),
          );
        },
      ),
      if (topic.bookmarkReminderAt != null)
        PreviewAction(
          icon: Symbols.alarm_off_rounded,
          label: context.l10n.bookmarks_cancelReminder,
          onTap: () => _clearReminder(topic),
        ),
      PreviewAction(
        icon: Symbols.delete_rounded,
        label: context.l10n.common_deleteBookmark,
        color: theme.colorScheme.error,
        onTap: () => _deleteBookmark(topic),
      ),
    ];
  }

  Future<void> _editBookmark(Topic topic) async {
    final bookmarkId = topic.bookmarkId;
    if (bookmarkId == null) return;

    final result = await BookmarkEditSheet.show(
      context,
      bookmarkId: bookmarkId,
      initialName: topic.bookmarkName,
      initialReminderAt: topic.bookmarkReminderAt,
    );
    if (result == null || !mounted) return;

    final notifier = ref.read(bookmarksProvider.notifier);
    if (result.deleted) {
      notifier.removeBookmarkById(bookmarkId);
    } else {
      notifier.updateBookmarkMeta(
        bookmarkId,
        name: result.name,
        reminderAt: result.reminderAt,
        clearReminderAt: result.reminderAt == null,
      );
    }
  }

  Future<void> _clearReminder(Topic topic) async {
    final bookmarkId = topic.bookmarkId;
    if (bookmarkId == null) return;

    try {
      await NodeSeekClient().clearBookmarkReminder(bookmarkId);
      if (!mounted) return;
      ref
          .read(bookmarksProvider.notifier)
          .updateBookmarkMeta(bookmarkId, clearReminderAt: true);
      ToastService.showSuccess(S.current.bookmarks_reminderCancelled);
    } on DioException catch (_) {
      // 网络错误已由 ErrorInterceptor 处理
    } catch (e, s) {
      AppErrorHandler.handleUnexpected(e, s);
    }
  }

  Future<void> _deleteBookmark(Topic topic) async {
    final bookmarkId = topic.bookmarkId;
    if (bookmarkId == null) return;

    try {
      await NodeSeekClient().deleteBookmark(bookmarkId);
      if (!mounted) return;
      ref.read(bookmarksProvider.notifier).removeBookmarkById(bookmarkId);
      ToastService.showSuccess(S.current.bookmarks_deleted);
    } on DioException catch (_) {
      // 网络错误已由 ErrorInterceptor 处理
    } catch (e, s) {
      AppErrorHandler.handleUnexpected(e, s);
    }
  }

  Widget _buildOnlineTopicList(AsyncValue<List<Topic>> bookmarksAsync) {
    final bottomPadding = MediaQuery.paddingOf(context).bottom;
    return M3eRefreshIndicator(
      key: _onlineRefreshKey,
      onRefresh: _onOnlineRefresh,
      child: bookmarksAsync.when(
        data: (topics) {
          if (topics.isEmpty) {
            return LayoutBuilder(
              builder: (context, constraints) => SingleChildScrollView(
                physics: const AlwaysScrollableScrollPhysics(),
                child: ConstrainedBox(
                  constraints: BoxConstraints(minHeight: constraints.maxHeight),
                  child: AppEmptyState(
                    icon: const Icon(Symbols.bookmark_rounded),
                    title: context.l10n.bookmarks_empty,
                  ),
                ),
              ),
            );
          }

          return ListView.builder(
            controller: _onlineScrollController,
            padding: EdgeInsets.fromLTRB(12, 12, 12, 12 + bottomPadding),
            itemCount: topics.length + 1,
            itemBuilder: (context, index) {
              if (index == topics.length) {
                final notifier = ref.watch(bookmarksProvider.notifier);
                if (!notifier.hasMore) {
                  return Padding(
                    padding: const EdgeInsets.all(16.0),
                    child: Center(
                      child: Text(
                        context.l10n.common_noMore,
                        style: TextStyle(color: context.appColors.grey),
                      ),
                    ),
                  );
                }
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
                              color: context.emphasis.accent,
                            ),
                            const SizedBox(width: 6),
                            Text(
                              context.l10n.common_loadFailedTapRetry,
                              style: TextStyle(
                                fontSize: 14,
                                color: context.emphasis.accent,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  );
                }
                if (bookmarksAsync.isLoading && !bookmarksAsync.hasError) {
                  return const Padding(
                    padding: EdgeInsets.all(16.0),
                    child: Center(child: LoadingSpinner.standard()),
                  );
                }
                return const SizedBox(height: 16);
              }

              final topic = topics[index];
              final enableLongPress = ref
                  .watch(preferencesProvider)
                  .longPressPreview;
              return buildTopicItem(
                context: context,
                topic: topic,
                isSelected:
                    _canShowBothPanes && _selectedDetail?.topicId == topic.id,
                onTap: () => _onItemTap(topic),
                enableLongPress: enableLongPress,
                topWidget: _buildBookmarkTopBar(context, topic),
                bottomWidget: _buildBookmarkExcerpt(context, topic),
                showAvatar: false,
                previewActions: topic.bookmarkId != null
                    ? _buildPreviewActions(topic)
                    : null,
              );
            },
          );
        },
        loading: () => const TopicListSkeleton(),
        error: (error, stack) => ErrorView(
          error: error,
          stackTrace: stack,
          onRetry: _onOnlineRefresh,
        ),
      ),
    );
  }
}

class _SmallMetaChip extends StatelessWidget {
  const _SmallMetaChip({
    required this.label,
    required this.color,
    required this.textColor,
    this.icon,
  });

  final String label;
  final Color color;
  final Color textColor;
  final IconData? icon;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
      decoration: ShapeDecoration(
        color: color,
        shape: RoundedSuperellipseBorder(
          borderRadius: context.shapes.borderRadius(6),
        ),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (icon != null) ...[
            Icon(icon, size: 12, color: textColor),
            const SizedBox(width: 4),
          ],
          Text(
            label,
            style: TextStyle(
              fontSize: 11,
              fontWeight: FontWeight.w500,
              color: textColor,
            ),
          ),
        ],
      ),
    );
  }
}
