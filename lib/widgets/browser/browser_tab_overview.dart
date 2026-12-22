import 'package:app_icons/app_icons.dart';
import 'package:common_ui/common_ui.dart'
    show GlassRecipe, GlassSurfaceFrame;
import 'package:material_ui/material_ui.dart';

import '../../l10n/s.dart';
import '../../services/browser_tabs.dart';

/// 多标签页概览弹层：支持横滑关闭单个标签、关闭全部、新建标签与点击恢复。
class BrowserTabOverview extends StatelessWidget {
  const BrowserTabOverview({
    super.key,
    required this.tabs,
    required this.activeTabId,
    required this.onSelectTab,
    required this.onCloseTab,
    required this.onCloseAll,
    required this.onNewTab,
    required this.onDismiss,
  });

  final List<BrowserTab> tabs;
  final String? activeTabId;
  final ValueChanged<BrowserTab> onSelectTab;
  final ValueChanged<BrowserTab> onCloseTab;
  final VoidCallback onCloseAll;
  final VoidCallback onNewTab;
  final VoidCallback onDismiss;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final l10n = context.l10n;

    return Material(
      color: cs.scrim.withValues(alpha: 0.45),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onDismiss,
        child: SafeArea(
          child: Align(
            alignment: Alignment.bottomCenter,
            child: GestureDetector(
              onTap: () {},
              child: Padding(
                padding: const EdgeInsets.all(12),
                child: ConstrainedBox(
                  constraints: const BoxConstraints(
                    maxWidth: 640,
                    maxHeight: 520,
                  ),
                  child: GlassSurfaceFrame(
                    radius: 24,
                    recipe: GlassRecipe.sheet,
                    child: Material(
                      type: MaterialType.transparency,
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                    Padding(
                      padding: const EdgeInsets.fromLTRB(18, 14, 10, 10),
                      child: Row(
                        children: [
                          Text(
                            l10n.settingsExportUx_tabOverview,
                            style: theme.textTheme.titleMedium?.copyWith(
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                          const SizedBox(width: 8),
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 8,
                              vertical: 2,
                            ),
                            decoration: BoxDecoration(
                              color: cs.primaryContainer,
                              borderRadius: BorderRadius.circular(12),
                            ),
                            child: Text(
                              '${tabs.length}',
                              style: theme.textTheme.labelSmall?.copyWith(
                                color: cs.onPrimaryContainer,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ),
                          const Spacer(),
                          if (tabs.isNotEmpty)
                            TextButton(
                              onPressed: onCloseAll,
                              child: Text(
                                l10n.settingsExportUx_closeAllTabs,
                                style: TextStyle(color: cs.error),
                              ),
                            ),
                          IconButton(
                            icon: const Icon(Symbols.add_rounded),
                            tooltip: l10n.settingsExportUx_newTab,
                            onPressed: onNewTab,
                          ),
                          IconButton(
                            icon: const Icon(Symbols.close_rounded),
                            onPressed: onDismiss,
                          ),
                        ],
                      ),
                    ),
                    const Divider(height: 1),
                    if (tabs.isEmpty)
                      Padding(
                        padding: const EdgeInsets.all(32),
                        child: Text(
                          l10n.settingsExportUx_noTabs,
                          style: theme.textTheme.bodyMedium?.copyWith(
                            color: cs.onSurfaceVariant,
                          ),
                        ),
                      )
                    else
                      Flexible(
                        child: ListView.separated(
                          shrinkWrap: true,
                          padding: const EdgeInsets.all(12),
                          itemCount: tabs.length,
                          separatorBuilder: (_, _) => const SizedBox(height: 8),
                          itemBuilder: (ctx, index) {
                            final tab = tabs[index];
                            final active = tab.id == activeTabId;
                            return Dismissible(
                              key: ValueKey('browser_overview_${tab.id}'),
                              direction: DismissDirection.horizontal,
                              onDismissed: (_) => onCloseTab(tab),
                              background: Container(
                                alignment: Alignment.centerLeft,
                                padding: const EdgeInsets.only(left: 20),
                                decoration: BoxDecoration(
                                  color: cs.errorContainer,
                                  borderRadius: BorderRadius.circular(16),
                                ),
                                child: Icon(
                                  Symbols.close_rounded,
                                  color: cs.onErrorContainer,
                                ),
                              ),
                              secondaryBackground: Container(
                                alignment: Alignment.centerRight,
                                padding: const EdgeInsets.only(right: 20),
                                decoration: BoxDecoration(
                                  color: cs.errorContainer,
                                  borderRadius: BorderRadius.circular(16),
                                ),
                                child: Icon(
                                  Symbols.close_rounded,
                                  color: cs.onErrorContainer,
                                ),
                              ),
                              child: _TabCard(
                                tab: tab,
                                active: active,
                                onTap: () => onSelectTab(tab),
                                onClose: () => onCloseTab(tab),
                              ),
                            );
                          },
                        ),
                      ),
                  ],
                ),
              ),
            ),
            ),
            ),
            ),
          ),
        ),
      ),
    );
  }
}

class _TabCard extends StatelessWidget {
  const _TabCard({
    required this.tab,
    required this.active,
    required this.onTap,
    required this.onClose,
  });

  final BrowserTab tab;
  final bool active;
  final VoidCallback onTap;
  final VoidCallback onClose;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final dpr = MediaQuery.devicePixelRatioOf(context);
    final thumbCacheWidth = (56 * dpr).round().clamp(56, 256);

    return Material(
      color: active ? cs.secondaryContainer.withValues(alpha: 0.5) : cs.surfaceContainerLow,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: BorderSide(
          color: active ? cs.primary : cs.outlineVariant.withValues(alpha: 0.4),
          width: active ? 1.5 : 1,
        ),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(10),
          child: Row(
            children: [
              // 缩略图或域名占位（限制解码宽度，避免 12 张全屏快照一次性解码占用 ~120MB GPU 纹理）
              ClipRRect(
                borderRadius: BorderRadius.circular(10),
                child: SizedBox(
                  width: 56,
                  height: 44,
                  child: tab.snapshot != null
                      ? Image.memory(
                          tab.snapshot!,
                          cacheWidth: thumbCacheWidth,
                          fit: BoxFit.cover,
                          filterQuality: FilterQuality.low,
                          gaplessPlayback: true,
                        )
                      : Container(
                          color: cs.surfaceContainerHighest,
                          child: Icon(
                            Symbols.public_rounded,
                            size: 20,
                            color: cs.onSurfaceVariant,
                          ),
                        ),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      tab.displayTitle,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.bodyMedium?.copyWith(
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      tab.host.isNotEmpty ? tab.host : tab.url,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: cs.onSurfaceVariant,
                      ),
                    ),
                    if (tab.isLoading) ...[
                      const SizedBox(height: 4),
                      LinearProgressIndicator(
                        value: tab.progress > 0 ? tab.progress : null,
                        minHeight: 2,
                      ),
                    ],
                  ],
                ),
              ),
              IconButton(
                icon: const Icon(Symbols.close_rounded, size: 18),
                onPressed: onClose,
              ),
            ],
          ),
        ),
      ),
    );
  }
}
