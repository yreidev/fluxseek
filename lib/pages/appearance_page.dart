import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:m3e_ui/m3e_ui.dart';
import 'package:material_ui/material_ui.dart';

import '../l10n/s.dart';
import '../providers/theme_provider.dart';
import '../settings/definitions/appearance_defs.dart';
import '../widgets/theme/theme_preview_card.dart';
import 'appearance_section_page.dart';

/// 外观设置总览页：拆分收纳为 5 大板块（主题库 / 配色 / 字体 / 背景与动效 / 界面）。
///
/// 不包含节日板块。当从全局设置搜索带 [highlightId] 跳转时，直接呈现所属子板块
/// 并定位高亮目标设置项，避免多按一次返回键。
class AppearancePage extends ConsumerWidget {
  final String? highlightId;

  const AppearancePage({super.key, this.highlightId});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (highlightId != null) {
      return AppearanceSectionPage(
        section: sectionForAppearanceHighlightId(highlightId),
        highlightId: highlightId,
      );
    }

    final l10n = context.l10n;
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final themeState = ref.watch(themeProvider);
    final activeName = ThemePreviewCard.resolveThemeDisplayName(
      context,
      themeState.activeThemeSpec,
    );

    final sections = [
      (
        section: AppearanceSection.themeGallery,
        icon: Icons.palette_outlined,
        color: Colors.teal,
        title: l10n.settingsExportUx_secTheme,
        subtitle: '$activeName · ${l10n.settingsExportUx_secThemeDesc}',
      ),
      (
        section: AppearanceSection.colors,
        icon: Icons.color_lens_outlined,
        color: Colors.indigo,
        title: l10n.settingsExportUx_secColors,
        subtitle: l10n.settingsExportUx_secColorsDesc,
      ),
      (
        section: AppearanceSection.fonts,
        icon: Icons.font_download_outlined,
        color: Colors.deepPurple,
        title: l10n.settingsExportUx_secFonts,
        subtitle: l10n.settingsExportUx_secFontsDesc,
      ),
      (
        section: AppearanceSection.backgroundMotion,
        icon: Icons.wallpaper_rounded,
        color: Colors.orange,
        title: l10n.settingsExportUx_secBackground,
        subtitle: l10n.settingsExportUx_secBackgroundDesc,
      ),
      (
        section: AppearanceSection.interface,
        icon: Icons.dashboard_customize_outlined,
        color: Colors.blue,
        title: l10n.settingsExportUx_secInterface,
        subtitle: l10n.settingsExportUx_secInterfaceDesc,
      ),
    ];

    return Scaffold(
      appBar: AppBar(title: Text(l10n.appearance_title)),
      body: ListView(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
        children: [
          // 当前主题概要预览条
          Container(
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(
              color: cs.surfaceContainerLow,
              borderRadius: BorderRadius.circular(20),
              border: Border.all(
                color: cs.outlineVariant.withValues(alpha: 0.4),
              ),
            ),
            child: Row(
              children: [
                Container(
                  width: 44,
                  height: 44,
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(12),
                    gradient: LinearGradient(
                      colors: [cs.primary, cs.tertiary],
                      begin: Alignment.topLeft,
                      end: Alignment.bottomRight,
                    ),
                  ),
                  child: Icon(
                    Icons.auto_awesome_rounded,
                    color: cs.onPrimary,
                    size: 22,
                  ),
                ),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        activeName,
                        style: theme.textTheme.titleMedium?.copyWith(
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        l10n.themeGallery_entrySubtitle,
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: cs.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 20),

          SegmentedCardGroup(
            gap: 3,
            children: [
              for (final item in sections)
                ListTile(
                  key: ValueKey('appearance_section_${item.section.name}'),
                  contentPadding: const EdgeInsets.symmetric(
                    horizontal: 16,
                    vertical: 6,
                  ),
                  leading: Container(
                    padding: const EdgeInsets.all(8),
                    decoration: BoxDecoration(
                      color: item.color.withValues(alpha: 0.12),
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: Icon(item.icon, color: item.color, size: 20),
                  ),
                  title: Text(
                    item.title,
                    style: theme.textTheme.bodyMedium?.copyWith(
                      fontSize: 15,
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                  subtitle: Text(
                    item.subtitle,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: cs.onSurfaceVariant,
                    ),
                  ),
                  trailing: Icon(
                    Icons.chevron_right_rounded,
                    color: cs.outline.withValues(alpha: 0.45),
                  ),
                  onTap: () => Navigator.push<void>(
                    context,
                    MaterialPageRoute(
                      builder: (_) =>
                          AppearanceSectionPage(section: item.section),
                    ),
                  ),
                ),
            ],
          ),
        ],
      ),
    );
  }
}
