import 'package:app_icons/app_icons.dart';
import 'package:common_ui/common_ui.dart'
    show
        GlassRecipe,
        GlassSettingsScope,
        GlassSurfaceFrame,
        InteractionPageRoute,
        UiShapesContext;
import 'package:material_ui/material_ui.dart';

import '../../l10n/s.dart';
import '../../pages/webview_page.dart';
import '../../services/browser_tabs.dart';
import '../../services/local_notification_service.dart';
import 'browser_tab_overview.dart';

/// 全局内置浏览器底部收起栏宿主。
///
/// 建议在 `lib/main.dart` 的 `MaterialApp.builder` 或主骨架外层包裹：
/// ```dart
/// BrowserDockHost(child: child)
/// ```
/// 平板/桌面端可通过 [sidebarWidth] 让底栏仅占据侧栏右侧内容区。
class BrowserDockHost extends StatefulWidget {
  const BrowserDockHost({
    super.key,
    required this.child,
    this.controller,
    this.sidebarWidth = 0,
    this.bottomOffset = 0,
    this.onRestoreTab,
  });

  final Widget child;
  final BrowserTabsController? controller;
  final double sidebarWidth;
  final double bottomOffset;
  final void Function(BrowserTab tab)? onRestoreTab;

  /// 通过全局 [navigatorKey] 打开或恢复指定标签页。
  static void openTab(BrowserTab tab) {
    final nav = navigatorKey.currentState;
    if (nav == null) return;
    nav.push<void>(
      InteractionPageRoute(
        builder: (_) => WebViewPage(
          url: tab.url,
          title: tab.title,
          tabId: tab.id,
        ),
      ),
    );
  }

  @override
  State<BrowserDockHost> createState() => _BrowserDockHostState();
}

class _BrowserDockHostState extends State<BrowserDockHost> {
  late BrowserTabsController _controller;

  @override
  void initState() {
    super.initState();
    _controller = widget.controller ?? BrowserTabsController.instance;
    _controller.addListener(_onChanged);
  }

  @override
  void didUpdateWidget(BrowserDockHost oldWidget) {
    super.didUpdateWidget(oldWidget);
    final next = widget.controller ?? BrowserTabsController.instance;
    if (!identical(next, _controller)) {
      _controller.removeListener(_onChanged);
      _controller = next;
      _controller.addListener(_onChanged);
    }
  }

  @override
  void dispose() {
    _controller.removeListener(_onChanged);
    super.dispose();
  }

  void _onChanged() {
    if (mounted) setState(() {});
  }

  void _restore(BrowserTab tab) {
    final restored = _controller.restore(tabId: tab.id);
    if (restored == null) return;
    if (widget.onRestoreTab != null) {
      widget.onRestoreTab!(restored);
    } else {
      BrowserDockHost.openTab(restored);
    }
  }

  void _openNewTab() {
    final tab = _controller.openTab('');
    if (widget.onRestoreTab != null) {
      widget.onRestoreTab!(tab);
    } else {
      BrowserDockHost.openTab(tab);
    }
  }

  @override
  Widget build(BuildContext context) {
    final showDock = _controller.isMinimized && _controller.hasTabs;
    final showOverview = _controller.isOverviewOpen && _controller.hasTabs;
    final activeTab = _controller.activeTab;

    return Stack(
      children: [
        widget.child,
        if (showDock && activeTab != null)
          Positioned(
            left: widget.sidebarWidth + 16,
            right: 16,
            bottom: widget.bottomOffset + 12,
            child: SafeArea(
              top: false,
              child: Align(
                alignment: Alignment.bottomCenter,
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 520),
                  child: _MinimizedDockBar(
                    tab: activeTab,
                    tabCount: _controller.tabCount,
                    onTapRestore: () {
                      if (_controller.tabCount > 1) {
                        _controller.setOverviewOpen(true);
                      } else {
                        _restore(activeTab);
                      }
                    },
                    onSwipeUp: () {
                      if (_controller.tabCount > 1) {
                        _controller.setOverviewOpen(true);
                      } else {
                        _restore(activeTab);
                      }
                    },
                    onOpenOverview: () => _controller.setOverviewOpen(true),
                    onClose: () => _controller.closeTab(activeTab.id),
                  ),
                ),
              ),
            ),
          ),
        if (showOverview)
          Positioned.fill(
            child: BrowserTabOverview(
              tabs: _controller.tabs,
              activeTabId: _controller.activeTabId,
              onSelectTab: _restore,
              onCloseTab: (tab) => _controller.closeTab(tab.id),
              onCloseAll: () => _controller.closeAll(),
              onNewTab: _openNewTab,
              onDismiss: () => _controller.setOverviewOpen(false),
            ),
          ),
      ],
    );
  }
}

class _MinimizedDockBar extends StatefulWidget {
  const _MinimizedDockBar({
    required this.tab,
    required this.tabCount,
    required this.onTapRestore,
    required this.onSwipeUp,
    required this.onOpenOverview,
    required this.onClose,
  });

  final BrowserTab tab;
  final int tabCount;
  final VoidCallback onTapRestore;
  final VoidCallback onSwipeUp;
  final VoidCallback onOpenOverview;
  final VoidCallback onClose;

  @override
  State<_MinimizedDockBar> createState() => _MinimizedDockBarState();
}

class _MinimizedDockBarState extends State<_MinimizedDockBar> {
  double _dragUp = 0;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final l10n = context.l10n;

    return GestureDetector(
      onVerticalDragUpdate: (details) {
        if (details.delta.dy < 0 || _dragUp < 0) {
          setState(() => _dragUp = (_dragUp + details.delta.dy).clamp(-48, 0));
        }
      },
      onVerticalDragEnd: (details) {
        final shouldRestore =
            _dragUp <= -24 || (details.primaryVelocity ?? 0) < -300;
        setState(() => _dragUp = 0);
        if (shouldRestore) {
          widget.onSwipeUp();
        }
      },
      child: Transform.translate(
        offset: Offset(0, _dragUp * 0.4),
        child: DecoratedBox(
          decoration: ShapeDecoration(
            shape: RoundedSuperellipseBorder(
              borderRadius: context.shapes.borderRadius(28),
            ),
            shadows: GlassSettingsScope.of(context).shadows
                ? [
                    BoxShadow(
                      color: Colors.black.withValues(
                        alpha: theme.brightness == Brightness.dark
                            ? 0.28
                            : 0.10,
                      ),
                      blurRadius: 20,
                      spreadRadius: -4,
                      offset: const Offset(0, 8),
                    ),
                  ]
                : null,
          ),
          child: GlassSurfaceFrame(
            key: const ValueKey('browser_dock_bar'),
            radius: 28,
            recipe: GlassRecipe.toolbar,
            child: Material(
              type: MaterialType.transparency,
              child: InkWell(
                onTap: widget.onTapRestore,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (widget.tab.isLoading)
                      LinearProgressIndicator(
                        value: widget.tab.progress > 0
                            ? widget.tab.progress
                            : null,
                        minHeight: 2,
                      ),
                    Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 14,
                        vertical: 10,
                      ),
                      child: Row(
                        children: [
                          // 圆角托柄/图标
                          Container(
                            width: 30,
                            height: 30,
                            decoration: BoxDecoration(
                              color: cs.primaryContainer,
                              shape: BoxShape.circle,
                            ),
                            child: Icon(
                              Symbols.language_rounded,
                              size: 16,
                              color: cs.onPrimaryContainer,
                            ),
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Text(
                                  widget.tab.displayTitle,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: theme.textTheme.bodyMedium?.copyWith(
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                                Text(
                                  widget.tabCount > 1
                                      ? l10n.settingsExportUx_openTabsCount(
                                          widget.tabCount,
                                        )
                                      : l10n.settingsExportUx_restoreTab,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: theme.textTheme.labelSmall?.copyWith(
                                    color: cs.onSurfaceVariant,
                                  ),
                                ),
                              ],
                            ),
                          ),
                          if (widget.tabCount > 1)
                            IconButton(
                              key: const ValueKey('browser_dock_overview_btn'),
                              onPressed: widget.onOpenOverview,
                              icon: Container(
                                width: 24,
                                height: 24,
                                alignment: Alignment.center,
                                decoration: BoxDecoration(
                                  borderRadius: BorderRadius.circular(6),
                                  border: Border.all(
                                    color: cs.onSurfaceVariant,
                                    width: 1.5,
                                  ),
                                ),
                                child: Text(
                                  '${widget.tabCount}',
                                  style: theme.textTheme.labelSmall?.copyWith(
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                              ),
                            ),
                          IconButton(
                            key: const ValueKey('browser_dock_close_btn'),
                            icon: const Icon(Symbols.close_rounded, size: 18),
                            onPressed: widget.onClose,
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
