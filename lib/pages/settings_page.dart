import 'package:app_icons/app_icons.dart';
import 'package:common_ui/common_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:m3e_ui/m3e_ui.dart';
import 'package:material_ui/material_ui.dart';

import '../l10n/s.dart';
import '../models/shortcut_binding.dart';
import '../providers/shortcut_provider.dart';
import '../providers/theme_provider.dart';
import '../settings/search/settings_search_index.dart';
import '../theme/app_colors.dart';
import '../theme/theme_preview_cache.dart';
import '../theme/theme_registry.dart';
import '../utils/platform_utils.dart';
import '../widgets/layout/master_detail_layout.dart';
import 'about_page.dart';
import 'appearance_page.dart';
import 'bottom_nav_settings_page.dart';
import 'data_management_page.dart';
import 'download_list_page.dart';
import 'drafts_page.dart';
import 'export_history_page.dart';
import 'my_browser_page.dart';
import 'network_settings_page/network_settings_page.dart';
import 'notion_settings_page.dart';
import 'preferences_page.dart';
import 'reading_settings_page.dart';
import 'shortcut_settings_page.dart';
import 'webdav_bookmark_settings_page.dart';

/// 预热主题画廊配色缓存，消除首次进入外观页时的种子色计算卡顿。
class AppearanceWarmup {
  AppearanceWarmup._();

  static bool _warmed = false;

  static void schedule(BuildContext context, WidgetRef ref) {
    if (_warmed) return;
    _warmed = true;
    final themeState = ref.read(themeProvider);
    final brightness = Theme.of(context).brightness;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      for (final spec in ThemeRegistry.all) {
        ThemePreviewCache.schemeOf(
          spec: spec,
          brightness: brightness,
          accentId: themeState.themeAccents[spec.familyId],
          seed: themeState.effectiveSeedColor,
          variant: themeState.schemeVariant,
          black: themeState.pureBlack,
        );
      }
    });
  }
}

class _SettingsEntry {
  const _SettingsEntry({
    required this.id,
    required this.icon,
    required this.iconColor,
    required this.title,
    required this.pageBuilder,
  });

  final String id;
  final IconData icon;
  final Color iconColor;
  final String title;
  final Widget Function() pageBuilder;
}

class SettingsPage extends ConsumerStatefulWidget {
  const SettingsPage({super.key});

  @override
  ConsumerState<SettingsPage> createState() => _SettingsPageState();
}

class _SettingsPageState extends ConsumerState<SettingsPage> {
  final _searchController = TextEditingController();
  final _focusNode = FocusNode();
  final _detailNavigatorKey = GlobalKey<NavigatorState>();
  late final ShortcutSurfaceBinding _shortcutSurfaceBinding =
      ShortcutSurfaceBinding(
        ref: ref,
        id: ShortcutSurfaceIds.settings,
        triggerAction: ShortcutAction.openSettings,
        kind: ShortcutSurfaceKind.route,
        repeatBehavior: ShortcutSurfaceRepeatBehavior.reveal,
        passthroughActions: ShortcutSurfaceActionSets.globalRoutePassthrough,
      );
  ModalRoute<dynamic>? _route;
  String _query = '';
  String _selectedId = 'appearance';
  Widget Function()? _detailBuilder;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    AppearanceWarmup.schedule(context, ref);
    final route = ModalRoute.of(context);
    if (route == null || identical(route, _route)) return;
    _route = route;
    _shortcutSurfaceBinding.registerDeferred(
      context,
      onClose: () => Navigator.of(context).maybePop(),
      onFocus: _revealSelf,
    );
  }

  void _revealSelf() {
    final route = _route;
    final navigator = route?.navigator;
    if (route == null || navigator == null || route.isCurrent) return;
    navigator.popUntil((candidate) => identical(candidate, route));
  }

  @override
  void dispose() {
    _shortcutSurfaceBinding.disposeDeferred();
    _searchController.dispose();
    _focusNode.dispose();
    super.dispose();
  }

  void _openDetail({
    required bool wideScreen,
    required String id,
    required Widget Function() builder,
  }) {
    if (!wideScreen) {
      Navigator.push(context, InteractionPageRoute(builder: (_) => builder()));
      return;
    }
    setState(() {
      _selectedId = id;
      _detailBuilder = builder;
    });
    _detailNavigatorKey.currentState?.pushAndRemoveUntil(
      InteractionPageRoute(builder: (_) => builder()),
      (_) => false,
    );
  }

  List<_SettingsEntry> _mainEntries(
    BuildContext context,
    AppLocalizations l10n,
  ) => [
    _SettingsEntry(
      id: 'appearance',
      icon: Symbols.color_lens_rounded,
      iconColor: context.appColors.teal,
      title: l10n.settings_appearance,
      pageBuilder: () => const AppearancePage(),
    ),
    _SettingsEntry(
      id: 'reading',
      icon: Symbols.auto_stories_rounded,
      iconColor: context.appColors.deepOrange,
      title: l10n.settings_reading,
      pageBuilder: () => const ReadingSettingsPage(),
    ),
    _SettingsEntry(
      id: 'network',
      icon: Symbols.network_check_rounded,
      iconColor: context.appColors.blueGrey,
      title: l10n.settings_network,
      pageBuilder: () => const NetworkSettingsPage(),
    ),
    _SettingsEntry(
      id: 'preferences',
      icon: Symbols.tune_rounded,
      iconColor: context.appColors.deepPurple,
      title: l10n.settings_preferences,
      pageBuilder: () => const PreferencesPage(),
    ),
    _SettingsEntry(
      id: 'bottom_nav',
      icon: Symbols.view_day_rounded,
      iconColor: context.appColors.amber,
      title: l10n.settings_bottomNav,
      pageBuilder: () => const BottomNavSettingsPage(),
    ),
    _SettingsEntry(
      id: 'data_management',
      icon: Symbols.storage_rounded,
      iconColor: context.appColors.brown,
      title: l10n.settings_dataManagement,
      pageBuilder: () => const DataManagementPage(),
    ),
    _SettingsEntry(
      id: 'webdav',
      icon: Symbols.cloud_sync_rounded,
      iconColor: context.appColors.blue,
      title: l10n.webdav_title,
      pageBuilder: () => const WebDavBookmarkSettingsPage(),
    ),
    _SettingsEntry(
      id: 'notion',
      icon: Symbols.table_chart_rounded,
      iconColor: context.appColors.blueGrey,
      title: l10n.notion_title,
      pageBuilder: () => const NotionSettingsPage(),
    ),
    if (PlatformUtils.isDesktop)
      _SettingsEntry(
        id: 'shortcuts',
        icon: Symbols.keyboard_rounded,
        iconColor: context.appColors.cyan,
        title: l10n.settings_shortcuts,
        pageBuilder: () => const ShortcutSettingsPage(),
      ),
    _SettingsEntry(
      id: 'about',
      icon: Symbols.info_rounded,
      iconColor: context.appColors.indigo,
      title: l10n.settings_about,
      pageBuilder: () => const AboutPage(),
    ),
  ];

  List<_SettingsEntry> _toolEntries(
    BuildContext context,
    AppLocalizations l10n,
  ) => [
    _SettingsEntry(
      id: 'drafts',
      icon: Symbols.drafts_rounded,
      iconColor: context.appColors.orange,
      title: l10n.settingsExportUx_drafts,
      pageBuilder: () => const DraftsPage(),
    ),
    _SettingsEntry(
      id: 'export_history',
      icon: Symbols.history_edu_rounded,
      iconColor: context.appColors.deepPurple,
      title: l10n.settingsExportUx_exportHistory,
      pageBuilder: () => const ExportHistoryPage(),
    ),
    _SettingsEntry(
      id: 'downloads',
      icon: Symbols.download_rounded,
      iconColor: context.appColors.teal,
      title: l10n.settingsExportUx_downloads,
      pageBuilder: () => const DownloadListPage(),
    ),
    _SettingsEntry(
      id: 'my_browser',
      icon: Symbols.language_rounded,
      iconColor: context.appColors.blue,
      title: l10n.settingsExportUx_myBrowser,
      pageBuilder: () => const MyBrowserPage(),
    ),
  ];

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final l10n = context.l10n;
    final wideScreen = MasterDetailLayout.canShowBothPanesFor(context);

    final master = _buildMasterPane(theme, l10n, wideScreen: wideScreen);

    if (!wideScreen) {
      return master;
    }

    return PopScope(
      canPop: !(_detailNavigatorKey.currentState?.canPop() ?? false),
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) return;
        _detailNavigatorKey.currentState?.maybePop();
      },
      child: MasterDetailLayout(
        master: master,
        detail: Navigator(
          key: _detailNavigatorKey,
          onGenerateRoute: (_) => InteractionPageRoute(
            builder: (_) => _detailBuilder?.call() ?? const AppearancePage(),
          ),
        ),
        emptyDetail: Center(
          child: Text(
            l10n.settingsExportUx_selectSettingHint,
            style: theme.textTheme.bodyLarge?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildMasterPane(
    ThemeData theme,
    AppLocalizations l10n, {
    required bool wideScreen,
  }) {
    final isSearching = _query.isNotEmpty;

    return Scaffold(
      appBar: AppBar(title: Text(l10n.settings_title)),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
            child: InputFieldShell(
              radius: 24,
              color: theme.colorScheme.surfaceContainerHighest.withValues(
                alpha: 0.4,
              ),
              child: TextField(
                controller: _searchController,
                focusNode: _focusNode,
                onChanged: (value) => setState(() => _query = value.trim()),
                textAlignVertical: TextAlignVertical.center,
                decoration: InputDecoration(
                  hintText: l10n.settings_searchHint,
                  prefixIcon: const Icon(Symbols.search_rounded, size: 20),
                  suffixIcon: _query.isNotEmpty
                      ? IconButton(
                          icon: const Icon(Symbols.clear_rounded, size: 18),
                          onPressed: () {
                            _searchController.clear();
                            setState(() => _query = '');
                            _focusNode.unfocus();
                          },
                        )
                      : null,
                  contentPadding: const EdgeInsets.symmetric(
                    horizontal: 16,
                    vertical: 10,
                  ),
                  isDense: true,
                ),
                style: theme.textTheme.bodyMedium,
              ),
            ),
          ),
          Expanded(
            child: isSearching
                ? _buildSearchResults(theme, wideScreen: wideScreen)
                : _buildCategoryList(theme, l10n, wideScreen: wideScreen),
          ),
        ],
      ),
    );
  }

  Widget _buildSearchResults(ThemeData theme, {required bool wideScreen}) {
    final allResults = buildSearchIndex(context);
    final q = _query.toLowerCase();
    final filtered = allResults.where((r) => r.model.matchesQuery(q)).toList();

    if (filtered.isEmpty) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              Symbols.search_off_rounded,
              size: 48,
              color: theme.colorScheme.onSurfaceVariant.withValues(alpha: 0.4),
            ),
            const SizedBox(height: 12),
            Text(
              context.l10n.settings_searchEmpty,
              style: theme.textTheme.bodyMedium?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
          ],
        ),
      );
    }

    return ListView.builder(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
      itemCount: filtered.length,
      itemBuilder: (context, index) {
        final result = filtered[index];
        return SegmentedCardItem(
          index: index,
          count: filtered.length,
          gap: 3,
          child: ListTile(
            leading: Container(
              padding: const EdgeInsets.all(6),
              decoration: ShapeDecoration(
                color: result.categoryColor.withValues(alpha: 0.12),
                shape: RoundedSuperellipseBorder(
                  borderRadius: context.shapes.borderRadius(8),
                ),
              ),
              child: Icon(
                result.categoryIcon,
                color: result.categoryColor,
                size: 18,
              ),
            ),
            title: Text(
              result.model.title,
              style: theme.textTheme.bodyMedium?.copyWith(
                fontWeight: FontWeight.w500,
              ),
            ),
            subtitle: Text(
              result.categoryName,
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
                fontSize: 11,
              ),
            ),
            trailing: Icon(
              Symbols.chevron_right_rounded,
              color: theme.colorScheme.outline.withValues(alpha: 0.4),
              size: 18,
            ),
            dense: true,
            onTap: () => _openDetail(
              wideScreen: wideScreen,
              id: 'search_${result.model.id}',
              builder: () => result.pageBuilder(highlightId: result.model.id),
            ),
          ),
        );
      },
    );
  }

  Widget _buildCategoryList(
    ThemeData theme,
    AppLocalizations l10n, {
    required bool wideScreen,
  }) {
    final main = _mainEntries(context, l10n);
    final tools = _toolEntries(context, l10n);

    return ListView(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
      children: [
        SegmentedCardGroup(
          gap: 3,
          children: [
            for (final entry in main)
              _buildOptionTile(theme, entry, wideScreen: wideScreen),
          ],
        ),
        const SizedBox(height: 20),
        Padding(
          padding: const EdgeInsets.fromLTRB(4, 0, 4, 8),
          child: Text(
            l10n.settingsExportUx_toolsSection,
            style: theme.textTheme.labelLarge?.copyWith(
              color: theme.colorScheme.primary,
              fontWeight: FontWeight.w600,
            ),
          ),
        ),
        SegmentedCardGroup(
          gap: 3,
          children: [
            for (final entry in tools)
              _buildOptionTile(theme, entry, wideScreen: wideScreen),
          ],
        ),
        const SizedBox(height: 16),
      ],
    );
  }

  Widget _buildOptionTile(
    ThemeData theme,
    _SettingsEntry entry, {
    required bool wideScreen,
  }) {
    final selected = wideScreen && _selectedId == entry.id;
    return ColoredBox(
      key: ValueKey('settings_row_${entry.id}'),
      color: selected
          ? theme.colorScheme.secondaryContainer.withValues(alpha: 0.55)
          : Colors.transparent,
      child: InkWell(
        onTap: () => _openDetail(
          wideScreen: wideScreen,
          id: entry.id,
          builder: entry.pageBuilder,
        ),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 15),
          child: Row(
            children: [
              Container(
                padding: const EdgeInsets.all(8),
                decoration: ShapeDecoration(
                  color: entry.iconColor.withValues(alpha: 0.12),
                  shape: RoundedSuperellipseBorder(
                    borderRadius: context.shapes.borderRadius(10),
                  ),
                ),
                child: Icon(entry.icon, color: entry.iconColor, size: 20),
              ),
              const SizedBox(width: 16),
              Expanded(
                child: Text(
                  entry.title,
                  style: theme.textTheme.bodyMedium?.copyWith(
                    fontSize: 15,
                    fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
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
      ),
    );
  }
}
