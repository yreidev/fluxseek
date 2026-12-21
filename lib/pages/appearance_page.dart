import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:m3e_ui/m3e_ui.dart';
import 'package:material_ui/material_ui.dart';

import '../l10n/s.dart';
import '../providers/theme_provider.dart';
import '../services/toast_service.dart';
import '../settings/definitions/appearance_defs.dart';
import '../settings/settings_model.dart';
import '../settings/settings_renderer.dart';
import '../theme/shape_presets.dart';
import '../utils/dialog_utils.dart';
import '../widgets/theme/theme_preview_card.dart';
import '../widgets/theme/topic_card_preview.dart';
import 'theme_gallery_page.dart';

/// 外观设置页：保留原有设置项（语言、模式、配色、图标、字体、模糊），
/// 并新增主题画廊入口、AMOLED 纯黑、中性表面、M3E 动效开关、圆角预设
/// 与话题卡片显示配置实时预览。
class AppearancePage extends ConsumerStatefulWidget {
  final String? highlightId;

  const AppearancePage({super.key, this.highlightId});

  @override
  ConsumerState<AppearancePage> createState() => _AppearancePageState();
}

class _AppearancePageState extends ConsumerState<AppearancePage> {
  final Map<String, GlobalKey> _itemKeys = {};
  String? _highlightedId;

  @override
  void initState() {
    super.initState();
    if (widget.highlightId != null) {
      _highlightedId = widget.highlightId;
      WidgetsBinding.instance.addPostFrameCallback((_) => _scrollToHighlight());
    }
  }

  void _scrollToHighlight() {
    final key = _itemKeys[_highlightedId];
    if (key?.currentContext != null) {
      Scrollable.ensureVisible(
        key!.currentContext!,
        duration: const Duration(milliseconds: 300),
        curve: Curves.easeInOut,
        alignment: 0.3,
      );
    }
    Future.delayed(const Duration(seconds: 2), () {
      if (mounted) setState(() => _highlightedId = null);
    });
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final theme = Theme.of(context);
    final groups = buildAppearanceGroups(context);

    return Scaffold(
      appBar: AppBar(title: Text(l10n.appearance_title)),
      body: ListView(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
        children: [
          // ── 主题画廊入口 ──────────────────────────────────────────
          _buildThemeGalleryEntry(context, theme),
          const SizedBox(height: 20),

          // ── 质感与动效（AMOLED / 中性表面 / M3E / 圆角 / 重置）───
          _buildSectionHeader(
            theme,
            l10n.themeGallery_expressiveSection,
            Icons.auto_awesome_outlined,
          ),
          const SizedBox(height: 12),
          _buildExpressiveCard(context, theme),
          const SizedBox(height: 24),

          // ── 话题卡片显示与实时预览 ───────────────────────────────
          _buildSectionHeader(
            theme,
            l10n.themeGallery_topicCardSection,
            Icons.view_agenda_outlined,
          ),
          const SizedBox(height: 12),
          _buildTopicCardSection(context, theme),
          const SizedBox(height: 24),

          // ── 既有外观设置项（兼容设置搜索与高亮定位）──────────────
          for (final group in groups)
            if (_hasVisibleItems(group)) ...[
              _buildSectionHeader(theme, group.title, group.icon),
              const SizedBox(height: 12),
              if (group.wrapInCard)
                Card(
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(16),
                  ),
                  clipBehavior: Clip.antiAlias,
                  child: _buildGroupItems(theme, group),
                )
              else
                _buildGroupItems(theme, group),
              const SizedBox(height: 24),
            ],
        ],
      ),
    );
  }

  Widget _buildThemeGalleryEntry(BuildContext context, ThemeData theme) {
    final l10n = context.l10n;
    final cs = theme.colorScheme;
    final themeState = ref.watch(themeProvider);
    final activeName = ThemePreviewCard.resolveThemeDisplayName(
      context,
      themeState.activeThemeSpec,
    );

    return Card(
      clipBehavior: Clip.antiAlias,
      child: ListTile(
        leading: Container(
          width: 40,
          height: 40,
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(10),
            gradient: LinearGradient(
              colors: [cs.primary, cs.tertiary],
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
            ),
          ),
          child: Icon(Icons.palette_outlined, color: cs.onPrimary, size: 20),
        ),
        title: Text(l10n.themeGallery_entryTitle),
        subtitle: Text('$activeName · ${l10n.themeGallery_entrySubtitle}'),
        trailing: const Icon(Icons.chevron_right),
        onTap: () => Navigator.push<void>(
          context,
          MaterialPageRoute(builder: (_) => const ThemeGalleryPage()),
        ),
      ),
    );
  }

  Widget _buildExpressiveCard(BuildContext context, ThemeData theme) {
    final l10n = context.l10n;
    final themeState = ref.watch(themeProvider);
    final notifier = ref.read(themeProvider.notifier);
    final activeSpec = themeState.activeThemeSpec;

    return Card(
      clipBehavior: Clip.antiAlias,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          M3eSwitchListTile(
            secondary: const Icon(Icons.contrast_rounded),
            title: Text(l10n.themeGallery_pureBlack),
            subtitle: Text(
              activeSpec.supportsPureBlack
                  ? l10n.themeGallery_pureBlackDesc
                  : l10n.themeGallery_pureBlackUnsupported,
            ),
            value: themeState.pureBlack,
            onChanged: activeSpec.supportsPureBlack
                ? (v) => notifier.setPureBlack(v)
                : null,
          ),
          const Divider(height: 1, indent: 56),
          M3eSwitchListTile(
            secondary: const Icon(Icons.grain_rounded),
            title: Text(l10n.themeGallery_neutralSurface),
            subtitle: Text(l10n.themeGallery_neutralSurfaceDesc),
            value: themeState.neutralSurface,
            onChanged: activeSpec.isGenerated
                ? (v) => notifier.setNeutralSurface(v)
                : null,
          ),
          const Divider(height: 1, indent: 56),
          M3eSwitchListTile(
            secondary: const Icon(Icons.animation_rounded),
            title: Text(l10n.themeGallery_m3eEnabled),
            subtitle: Text(l10n.themeGallery_m3eEnabledDesc),
            value: themeState.m3eEnabled,
            onChanged: (v) => notifier.setM3eEnabled(v),
          ),
          const Divider(height: 1, indent: 56),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  l10n.themeGallery_shapePreset,
                  style: theme.textTheme.bodyMedium?.copyWith(
                    fontWeight: FontWeight.w500,
                  ),
                ),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    ChoiceChip(
                      label: Text(l10n.themeGallery_shapeFollowTheme),
                      selected: themeState.shapeOverride == null,
                      onSelected: (_) => notifier.setShapeOverride(null),
                    ),
                    for (final preset in ShapePreset.values)
                      ChoiceChip(
                        label: Text(switch (preset) {
                          ShapePreset.standard =>
                            l10n.themeGallery_shapeStandard,
                          ShapePreset.compact => l10n.themeGallery_shapeCompact,
                          ShapePreset.sharp => l10n.themeGallery_shapeSharp,
                        }),
                        selected: themeState.shapeOverride == preset,
                        onSelected: (_) => notifier.setShapeOverride(preset),
                      ),
                  ],
                ),
              ],
            ),
          ),
          const Divider(height: 1, indent: 56),
          ListTile(
            leading: const Icon(Icons.restart_alt_rounded),
            title: Text(l10n.themeGallery_resetAppearance),
            subtitle: Text(l10n.themeGallery_resetAppearanceDesc),
            onTap: () => _confirmReset(context),
          ),
        ],
      ),
    );
  }

  Widget _buildTopicCardSection(BuildContext context, ThemeData theme) {
    final l10n = context.l10n;
    final config = ref.watch(themeProvider.select((s) => s.topicCardConfig));
    final notifier = ref.read(themeProvider.notifier);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.only(bottom: 8),
          child: Text(
            l10n.themeGallery_topicCardPreview,
            style: theme.textTheme.labelMedium?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
        ),
        TopicCardPreview(config: config),
        const SizedBox(height: 10),
        Card(
          clipBehavior: Clip.antiAlias,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // 头像布局
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      l10n.themeGallery_avatarLayout,
                      style: theme.textTheme.bodyMedium?.copyWith(
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                    const SizedBox(height: 8),
                    Wrap(
                      spacing: 8,
                      children: [
                        ChoiceChip(
                          label: Text(l10n.themeGallery_avatarColumn),
                          selected:
                              config.avatarLayout ==
                              TopicCardAvatarLayout.column,
                          onSelected: (_) => notifier.setTopicCardConfig(
                            config.copyWith(
                              avatarLayout: TopicCardAvatarLayout.column,
                            ),
                          ),
                        ),
                        ChoiceChip(
                          label: Text(l10n.themeGallery_avatarInline),
                          selected:
                              config.avatarLayout ==
                              TopicCardAvatarLayout.inline,
                          onSelected: (_) => notifier.setTopicCardConfig(
                            config.copyWith(
                              avatarLayout: TopicCardAvatarLayout.inline,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
              const Divider(height: 1),
              // 标题字号滑块（13~18，步进 0.5）
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
                child: Row(
                  children: [
                    Expanded(child: Text(l10n.themeGallery_titleFontSize)),
                    Text(
                      config.titleFontSize.toStringAsFixed(1),
                      style: theme.textTheme.labelMedium,
                    ),
                  ],
                ),
              ),
              Slider(
                value: config.titleFontSize,
                min: TopicCardDisplayConfig.minTitleFontSize,
                max: TopicCardDisplayConfig.maxTitleFontSize,
                divisions: 10,
                onChanged: (v) => notifier.setTopicCardConfig(
                  config.copyWith(titleFontSize: v),
                ),
              ),
              const Divider(height: 1),
              M3eSwitchListTile(
                title: Text(l10n.themeGallery_showAuthor),
                value: config.showAuthor,
                onChanged: (v) => notifier.setTopicCardConfig(
                  config.copyWith(showAuthor: v),
                ),
              ),
              M3eSwitchListTile(
                title: Text(l10n.themeGallery_showTags),
                value: config.showTags,
                onChanged: (v) => notifier.setTopicCardConfig(
                  config.copyWith(showTags: v),
                ),
              ),
              M3eSwitchListTile(
                title: Text(l10n.themeGallery_showReplies),
                value: config.showReplies,
                onChanged: (v) => notifier.setTopicCardConfig(
                  config.copyWith(showReplies: v),
                ),
              ),
              M3eSwitchListTile(
                title: Text(l10n.themeGallery_showLikes),
                value: config.showLikes,
                onChanged: (v) => notifier.setTopicCardConfig(
                  config.copyWith(showLikes: v),
                ),
              ),
              M3eSwitchListTile(
                title: Text(l10n.themeGallery_showViews),
                value: config.showViews,
                onChanged: (v) => notifier.setTopicCardConfig(
                  config.copyWith(showViews: v),
                ),
              ),
              M3eSwitchListTile(
                title: Text(l10n.themeGallery_showExcerpt),
                value: config.showExcerpt,
                onChanged: (v) => notifier.setTopicCardConfig(
                  config.copyWith(showExcerpt: v),
                ),
              ),
              if (config.showExcerpt)
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 4, 16, 12),
                  child: Row(
                    children: [
                      Expanded(child: Text(l10n.themeGallery_excerptLines)),
                      Wrap(
                        spacing: 6,
                        children: [
                          for (final lines in const [1, 2, 3])
                            ChoiceChip(
                              label: Text(l10n.themeGallery_linesCount(lines)),
                              selected: config.maxCollapsedLines == lines,
                              visualDensity: VisualDensity.compact,
                              onSelected: (_) => notifier.setTopicCardConfig(
                                config.copyWith(maxCollapsedLines: lines),
                              ),
                            ),
                        ],
                      ),
                    ],
                  ),
                ),
              M3eSwitchListTile(
                title: Text(l10n.themeGallery_animatedAvatar),
                subtitle: Text(l10n.themeGallery_animatedAvatarDesc),
                value: config.animatedAvatar,
                onChanged: (v) => notifier.setTopicCardConfig(
                  config.copyWith(animatedAvatar: v),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Future<void> _confirmReset(BuildContext context) async {
    final l10n = context.l10n;
    final confirmed = await showAppDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(l10n.themeGallery_resetConfirmTitle),
        content: Text(l10n.themeGallery_resetConfirmBody),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: Text(l10n.themeGallery_cancel),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: Text(l10n.themeGallery_confirm),
          ),
        ],
      ),
    );
    if (confirmed == true) {
      await ref.read(themeProvider.notifier).resetAppearance();
      if (context.mounted) {
        ToastService.showSuccess(l10n.themeGallery_resetDone);
      }
    }
  }

  Widget _buildGroupItems(ThemeData theme, SettingsGroup group) {
    final effectiveItems = group.items.where((item) {
      if (item is PlatformConditionalModel) return item.shouldShow;
      return true;
    }).toList();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        for (int i = 0; i < effectiveItems.length; i++) ...[
          _buildItem(theme, effectiveItems[i]),
          if (i < effectiveItems.length - 1)
            if (group.wrapInCard)
              Divider(
                height: 1,
                indent: 56,
                color: theme.colorScheme.outlineVariant.withValues(alpha: 0.3),
              )
            else
              const SizedBox(height: 12),
        ],
      ],
    );
  }

  Widget _buildItem(ThemeData theme, SettingsModel item) {
    final model = item is PlatformConditionalModel ? item.inner : item;
    final key = _itemKeys.putIfAbsent(model.id, () => GlobalKey());
    final isHighlighted = _highlightedId == model.id;

    return AnimatedContainer(
      key: key,
      duration: const Duration(milliseconds: 500),
      color: isHighlighted
          ? theme.colorScheme.primaryContainer.withValues(alpha: 0.4)
          : Colors.transparent,
      child: SettingsRenderer(model: model),
    );
  }

  bool _hasVisibleItems(SettingsGroup group) {
    return group.items.any((item) {
      if (item is PlatformConditionalModel) return item.shouldShow;
      return true;
    });
  }

  Widget _buildSectionHeader(ThemeData theme, String title, IconData icon) {
    return Row(
      children: [
        Icon(icon, size: 18, color: theme.colorScheme.primary),
        const SizedBox(width: 8),
        Text(
          title,
          style: theme.textTheme.titleSmall?.copyWith(
            fontWeight: FontWeight.w600,
          ),
        ),
      ],
    );
  }
}
