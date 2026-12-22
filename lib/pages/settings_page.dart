import 'package:app_icons/app_icons.dart';
import 'package:common_ui/common_ui.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:m3e_ui/m3e_ui.dart';
import 'package:material_ui/material_ui.dart';

import '../l10n/s.dart';
import '../models/shortcut_binding.dart';
import '../providers/shortcut_provider.dart';
import '../providers/theme_provider.dart';
import '../settings/search/settings_search_index.dart';
import '../theme/app_colors.dart';
import '../theme/app_palettes.dart';
import '../theme/seed_color_scheme.dart';
import '../theme/theme_preview_cache.dart';
import '../theme/theme_registry.dart';
import '../utils/platform_utils.dart';
import '../widgets/esc_fallback_observer.dart';
import '../widgets/layout/master_detail_layout.dart';
import 'about_page.dart';
import 'appearance_page.dart';
import 'bottom_nav_settings_page.dart';
import 'data_management_page.dart';
import 'network_settings_page/network_settings_page.dart';
import 'notion_settings_page.dart';
import 'preferences_page.dart';
import 'reading_settings_page.dart';
import 'shortcut_settings_page.dart';
import 'webdav_bookmark_settings_page.dart';

/// 外观设置页首帧开销的空闲预热（与 FluxDO 1:1 保持一致）。
///
/// 趁界面静止按 idle 优先级逐项预热 `SeedColorScheme` 与 `ThemePreviewCache`，
/// 消除首次进入外观页时几十套配色计算的掉帧。
class AppearanceWarmup {
  AppearanceWarmup._();

  static Object? _lastSignature;

  static void schedule({
    required ThemeState themeState,
    required Brightness brightness,
  }) {
    final variant = themeState.schemeVariant;
    final signature = (
      themeState.useDynamicColor,
      themeState.effectiveSeedColor.toARGB32(),
      variant.index,
      brightness.index,
      themeState.selectedThemeId,
      Object.hashAllUnordered(
        themeState.themeAccents.entries.map((e) => '${e.key}=${e.value}'),
      ),
      themeState.pureBlack,
      themeState.neutralSurface,
    );
    if (signature == _lastSignature) return;
    _lastSignature = signature;

    final scheduler = SchedulerBinding.instance;
    void queue(void Function() task) =>
        scheduler.scheduleTask(task, Priority.idle);

    // 色卡网格：动态色 + 内置调色板（跟随当前配色风格）
    for (final seed in <Color>{
      themeState.effectiveSeedColor,
      ...AppPalettes.builtins.map((p) => p.seedColor),
    }) {
      queue(
        () => SeedColorScheme.from(
          seedColor: seed,
          brightness: brightness,
          variant: variant,
        ),
      );
    }

    // 色卡网格：自定义色
    for (final seed in themeState.customColors) {
      queue(
        () => SeedColorScheme.from(
          seedColor: seed,
          brightness: brightness,
          variant: variant,
        ),
      );
    }

    // 主题模式卡的亮/暗预览
    for (final previewBrightness in Brightness.values) {
      queue(
        () => SeedColorScheme.from(
          seedColor: themeState.effectiveSeedColor,
          brightness: previewBrightness,
          variant: variant,
        ),
      );
    }

    // 配色风格卡：当前生效种子 × 9 种风格
    for (final previewVariant in DynamicSchemeVariant.values) {
      queue(
        () => SeedColorScheme.from(
          seedColor: themeState.effectiveSeedColor,
          brightness: brightness,
          variant: previewVariant,
        ),
      );
    }

    // 主题画廊：全部主题缩略图配色
    for (final spec in ThemeRegistry.all) {
      queue(
        () => ThemePreviewCache.schemeOf(
          spec: spec,
          brightness: brightness,
          accentId: themeState.themeAccents[spec.familyId],
          seed: themeState.effectiveSeedColor,
          variant: variant,
          black: themeState.pureBlack,
        ),
      );
    }
  }
}

class SettingsPage extends ConsumerStatefulWidget {
  static const double parallelMasterWidth = 380;
  static const double parallelMinDetailWidth = 480;

  /// 平行视界嵌入模式：AppBar 用 [onEmbeddedBack] 关闭当前层，而不是
  /// Navigator pop（嵌入面板不在 Navigator 路由栈里）。
  final bool embeddedMode;
  final VoidCallback? onEmbeddedBack;

  /// 宿主 tab 是否活跃（嵌入模式下用于 surface 注册失活）。
  final bool parentActive;

  const SettingsPage({
    super.key,
    this.embeddedMode = false,
    this.onEmbeddedBack,
    this.parentActive = true,
  });

  @visibleForTesting
  static bool canShowParallelFor(BuildContext context) {
    return MasterDetailLayout.canShowBothPanesFor(
      context,
      masterWidth: parallelMasterWidth,
      minDetailWidth: parallelMinDetailWidth,
    );
  }

  @override
  ConsumerState<SettingsPage> createState() => _SettingsPageState();
}

class _SettingsPageState extends ConsumerState<SettingsPage> {
  final _routeInteractionObserver = RouteInteractionObserver();
  EscFallbackObserver? _escFallbackObserver;
  final _searchController = TextEditingController();
  final _focusNode = FocusNode();
  final _detailNavigatorKey = GlobalKey<NavigatorState>();
  bool _hasParallelNavigator = false;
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

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    AppearanceWarmup.schedule(
      themeState: ref.read(themeProvider),
      brightness: Theme.of(context).brightness,
    );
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

  void _disposeDetailEscFallbackObserver() {
    _escFallbackObserver?.dispose();
    _escFallbackObserver = null;
  }

  @override
  void dispose() {
    _disposeDetailEscFallbackObserver();
    _shortcutSurfaceBinding.disposeDeferred();
    _searchController.dispose();
    _focusNode.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final l10n = context.l10n;
    final isSearching = _query.isNotEmpty;

    final master = _buildSettingsScaffold(theme, l10n, isSearching);
    final canShowParallel = SettingsPage.canShowParallelFor(context);
    if (!canShowParallel) {
      if (_hasParallelNavigator) {
        _hasParallelNavigator = false;
        _disposeDetailEscFallbackObserver();
      }
      return master;
    }
    _hasParallelNavigator = true;
    final escObserver = _escFallbackObserver ??= EscFallbackObserver();

    return MasterDetailLayout(
      masterWidth: SettingsPage.parallelMasterWidth,
      minDetailWidth: SettingsPage.parallelMinDetailWidth,
      master: master,
      detail: Navigator(
        key: _detailNavigatorKey,
        observers: [_routeInteractionObserver, escObserver],
        onGenerateRoute: (_) => InteractionPageRoute(
          settings: const RouteSettings(name: 'settings-detail-empty'),
          builder: (_) => _buildDetailEmptyState(theme),
        ),
      ),
    );
  }

  Widget _buildSettingsScaffold(
    ThemeData theme,
    AppLocalizations l10n,
    bool isSearching,
  ) {
    return Scaffold(
      appBar: AppBar(
        title: Text(l10n.settings_title),
        automaticallyImplyLeading: !widget.embeddedMode,
        leading: widget.embeddedMode && widget.onEmbeddedBack != null
            ? BackButton(onPressed: widget.onEmbeddedBack)
            : null,
      ),
      body: Column(
        children: [
          // 搜索栏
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
          // 内容区域
          Expanded(
            child: isSearching
                ? _buildSearchResults(theme)
                : _buildCategoryList(theme, l10n),
          ),
        ],
      ),
    );
  }

  Widget _buildDetailEmptyState(ThemeData theme) {
    return Scaffold(
      body: Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              Symbols.settings_rounded,
              size: 56,
              color: theme.colorScheme.outlineVariant,
            ),
            const SizedBox(height: 12),
            Text(
              context.l10n.settingsExportUx_selectSettingHint,
              style: theme.textTheme.bodyLarge?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
          ],
        ),
      ),
    );
  }

  void _openSettingsPage(WidgetBuilder builder) {
    final canShowParallel = SettingsPage.canShowParallelFor(context);
    if (!canShowParallel) {
      Navigator.push(context, InteractionPageRoute(builder: builder));
      return;
    }

    void pushIntoDetail() {
      final navigator = _detailNavigatorKey.currentState;
      if (navigator == null) return;
      navigator.pushAndRemoveUntil(
        InteractionPageRoute(builder: builder),
        (route) => route.isFirst,
      );
    }

    if (_detailNavigatorKey.currentState == null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) pushIntoDetail();
      });
    } else {
      pushIntoDetail();
    }
  }

  /// 搜索结果（自动从数据声明派生）
  Widget _buildSearchResults(ThemeData theme) {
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
                color: result.categoryColor.withValues(alpha: 0.1),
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
            onTap: () => _openSettingsPage(
              (_) => result.pageBuilder(highlightId: result.model.id),
            ),
          ),
        );
      },
    );
  }

  /// 默认分类列表（与 FluxDO 1:1 保持一致）
  Widget _buildCategoryList(ThemeData theme, AppLocalizations l10n) {
    return ListView(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
      children: [
        SegmentedCardGroup(
          children: [
            _buildOptionTile(
              icon: Symbols.color_lens_rounded,
              iconColor: context.appColors.teal,
              title: l10n.settings_appearance,
              onTap: () => _openSettingsPage((_) => const AppearancePage()),
            ),
            _buildOptionTile(
              icon: Symbols.auto_stories_rounded,
              iconColor: context.appColors.deepOrange,
              title: l10n.settings_reading,
              onTap: () =>
                  _openSettingsPage((_) => const ReadingSettingsPage()),
            ),
            _buildOptionTile(
              icon: Symbols.network_check_rounded,
              iconColor: context.appColors.blueGrey,
              title: l10n.settings_network,
              onTap: () =>
                  _openSettingsPage((_) => const NetworkSettingsPage()),
            ),
            _buildOptionTile(
              icon: Symbols.tune_rounded,
              iconColor: context.appColors.deepPurple,
              title: l10n.settings_preferences,
              onTap: () => _openSettingsPage((_) => const PreferencesPage()),
            ),
            _buildOptionTile(
              icon: Symbols.view_day_rounded,
              iconColor: context.appColors.amber,
              title: l10n.settings_bottomNav,
              onTap: () =>
                  _openSettingsPage((_) => const BottomNavSettingsPage()),
            ),
            _buildOptionTile(
              icon: Symbols.storage_rounded,
              iconColor: context.appColors.brown,
              title: l10n.settings_dataManagement,
              onTap: () => _openSettingsPage((_) => const DataManagementPage()),
            ),
            _buildOptionTile(
              icon: Symbols.bookmarks_rounded,
              iconColor: context.appColors.deepPurple,
              title: l10n.webdav_title,
              onTap: () => _openSettingsPage(
                (_) => const WebDavBookmarkSettingsPage(),
              ),
            ),
            _buildOptionTile(
              icon: Symbols.table_chart_rounded,
              iconColor: context.appColors.blueGrey,
              title: l10n.notion_title,
              onTap: () => _openSettingsPage((_) => const NotionSettingsPage()),
            ),
            // 快捷键（仅桌面端）
            if (PlatformUtils.isDesktop)
              _buildOptionTile(
                icon: Symbols.keyboard_rounded,
                iconColor: context.appColors.cyan,
                title: l10n.settings_shortcuts,
                onTap: () =>
                    _openSettingsPage((_) => const ShortcutSettingsPage()),
              ),
            _buildOptionTile(
              icon: Symbols.info_rounded,
              iconColor: context.appColors.indigo,
              title: l10n.settings_about,
              onTap: () => _openSettingsPage((_) => const AboutPage()),
            ),
          ],
        ),
      ],
    );
  }

  Widget _buildOptionTile({
    required IconData icon,
    Color? iconColor,
    required String title,
    required VoidCallback onTap,
  }) {
    final theme = Theme.of(context);
    final finalIconColor = iconColor ?? theme.colorScheme.primary;

    return InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 16),
        child: Row(
          children: [
            Container(
              padding: const EdgeInsets.all(8),
              decoration: ShapeDecoration(
                color: finalIconColor.withValues(alpha: 0.1),
                shape: RoundedSuperellipseBorder(
                  borderRadius: context.shapes.borderRadius(10),
                ),
              ),
              child: Icon(icon, color: finalIconColor, size: 20),
            ),
            const SizedBox(width: 16),
            Expanded(
              child: Text(
                title,
                style: theme.textTheme.bodyMedium?.copyWith(
                  fontSize: 15,
                  fontWeight: FontWeight.w500,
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
    );
  }
}
