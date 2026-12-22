import 'package:app_icons/app_icons.dart';
import 'package:common_ui/common_ui.dart' show InteractionPageRoute;
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../l10n/s.dart';
import '../providers/theme_provider.dart';
import '../services/toast_service.dart';
import '../theme/custom_themes.dart';
import '../theme/theme_registry.dart';
import '../theme/theme_resolver.dart';
import '../theme/theme_spec.dart';
import '../utils/dialog_utils.dart';
import '../widgets/theme/theme_color_picker_dialog.dart';
import '../widgets/theme/theme_preview_card.dart';
import 'custom_theme_editor_page.dart';

/// 主题画廊页：分组浏览内置与自定义主题、选择主题族变体与强调色、JSON 导入/导出。
class ThemeGalleryPage extends ConsumerWidget {
  const ThemeGalleryPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final themeState = ref.watch(themeProvider);
    final activeSpec = themeState.activeThemeSpec;
    final l10n = context.l10n;
    final theme = Theme.of(context);
    final cs = theme.colorScheme;

    // 同步 custom 列表确保画廊与 state 一致（不包含任何 festival 分组）
    final allSpecs = ThemeRegistry.all;
    final groups = <(ThemeGroup, String)>[
      (ThemeGroup.generated, l10n.themeGallery_groupGenerated),
      (ThemeGroup.clean, l10n.themeGallery_groupClean),
      (ThemeGroup.reading, l10n.themeGallery_groupReading),
      (ThemeGroup.code, l10n.themeGallery_groupCode),
      (ThemeGroup.custom, l10n.themeGallery_groupCustom),
    ];

    return Scaffold(
      appBar: AppBar(
        title: Text(l10n.themeGallery_title),
        actions: [
          IconButton(
            tooltip: l10n.themeGallery_importTheme,
            icon: const Icon(Symbols.file_download_rounded),
            onPressed: () => _showImportDialog(context, ref),
          ),
          IconButton(
            tooltip: l10n.themeGallery_createTheme,
            icon: const Icon(Symbols.add_rounded),
            onPressed: () => _createFromCurrent(context, ref),
          ),
        ],
      ),
      body: LayoutBuilder(
        builder: (context, constraints) {
          final width = constraints.maxWidth;
          final crossAxisCount = width >= 960
              ? 4
              : width >= 640
              ? 3
              : 2;

          return ListView(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 32),
            children: [
              // 当前固定配色主题的强调色选择器
              if (!activeSpec.isGenerated) ...[
                _AccentSelectorCard(
                  spec: activeSpec,
                  selectedAccentId: themeState.activeAccentId,
                  onSelectAccent: (accentId) => ref
                      .read(themeProvider.notifier)
                      .setThemeAccent(activeSpec.familyId, accentId),
                ),
                const SizedBox(height: 16),
              ],

              for (final (group, label) in groups) ...[
                () {
                  final groupSpecs = allSpecs
                      .where((s) => s.group == group)
                      .toList();
                  final families = _groupByFamily(groupSpecs);

                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Padding(
                        padding: const EdgeInsets.only(bottom: 10, top: 4),
                        child: Text(
                          label,
                          style: theme.textTheme.titleSmall?.copyWith(
                            fontWeight: FontWeight.w600,
                            color: cs.onSurfaceVariant,
                          ),
                        ),
                      ),
                      if (families.isEmpty && group == ThemeGroup.custom)
                        Card(
                          color: cs.surfaceContainerLow,
                          child: Padding(
                            padding: const EdgeInsets.all(16),
                            child: Row(
                              children: [
                                Icon(
                                  Symbols.palette_rounded,
                                  color: cs.onSurfaceVariant,
                                ),
                                const SizedBox(width: 12),
                                Expanded(
                                  child: Text(
                                    l10n.themeGallery_noCustomThemes,
                                    style: theme.textTheme.bodySmall?.copyWith(
                                      color: cs.onSurfaceVariant,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        )
                      else if (families.isNotEmpty)
                        GridView.builder(
                          shrinkWrap: true,
                          physics: const NeverScrollableScrollPhysics(),
                          gridDelegate:
                              SliverGridDelegateWithFixedCrossAxisCount(
                                crossAxisCount: crossAxisCount,
                                mainAxisSpacing: 10,
                                crossAxisSpacing: 10,
                                mainAxisExtent: 204,
                              ),
                          itemCount: families.length,
                          itemBuilder: (context, index) {
                            final variants = families[index];
                            final selectedInFamily = variants.where(
                              (v) => v.id == activeSpec.id,
                            );
                            final displaySpec = selectedInFamily.isNotEmpty
                                ? selectedInFamily.first
                                : variants.first;
                            final isSelected = selectedInFamily.isNotEmpty;
                            final isCustom =
                                displaySpec.group == ThemeGroup.custom;

                            return ThemePreviewCard(
                              activeSpec: displaySpec,
                              variants: variants,
                              isSelected: isSelected,
                              accentId: themeState
                                  .themeAccents[displaySpec.familyId],
                              seedColor: themeState.effectiveSeedColor,
                              schemeVariant: themeState.schemeVariant,
                              pureBlack: themeState.pureBlack,
                              onSelect: () => ref
                                  .read(themeProvider.notifier)
                                  .setSelectedTheme(displaySpec.id),
                              onSelectVariant: (variant) => ref
                                  .read(themeProvider.notifier)
                                  .setSelectedTheme(variant.id),
                              onDuplicate: () =>
                                  _duplicateToEditor(context, ref, displaySpec),
                              onEdit: isCustom
                                  ? () => _openEditor(context, displaySpec)
                                  : null,
                              onExport: displaySpec.isGenerated
                                  ? null
                                  : () => _exportTheme(
                                      context,
                                      ref,
                                      displaySpec,
                                    ),
                              onDelete: isCustom
                                  ? () => _confirmDelete(
                                      context,
                                      ref,
                                      displaySpec,
                                    )
                                  : null,
                            );
                          },
                        ),
                      const SizedBox(height: 18),
                    ],
                  );
                }(),
              ],
            ],
          );
        },
      ),
    );
  }

  List<List<ThemeSpec>> _groupByFamily(List<ThemeSpec> specs) {
    final map = <String, List<ThemeSpec>>{};
    for (final spec in specs) {
      map.putIfAbsent(spec.familyId, () => []).add(spec);
    }
    return [
      for (final list in map.values)
        list..sort((a, b) => a.order.compareTo(b.order)),
    ];
  }

  Future<void> _createFromCurrent(BuildContext context, WidgetRef ref) async {
    final themeState = ref.read(themeProvider);
    await _duplicateToEditor(context, ref, themeState.activeThemeSpec);
  }

  Future<void> _duplicateToEditor(
    BuildContext context,
    WidgetRef ref,
    ThemeSpec base,
  ) async {
    final l10n = context.l10n;
    final themeState = ref.read(themeProvider);
    final resolved = ThemeResolver.resolve(
      spec: base,
      mode: themeState.mode,
      black: themeState.pureBlack,
      seed: themeState.effectiveSeedColor,
      variant: themeState.schemeVariant,
      accentId: themeState.themeAccents[base.familyId],
    );
    final baseName = ThemePreviewCard.resolveThemeDisplayName(context, base);
    final draft = CustomThemes.draftFrom(
      base,
      name: '$baseName (${l10n.themeGallery_customBadge})',
      resolved: resolved,
    );
    if (!context.mounted) return;
    await Navigator.push<void>(
      context,
      InteractionPageRoute(
        builder: (_) => CustomThemeEditorPage(initialSpec: draft, isNew: true),
      ),
    );
  }

  Future<void> _openEditor(BuildContext context, ThemeSpec spec) async {
    await Navigator.push<void>(
      context,
      InteractionPageRoute(
        builder: (_) => CustomThemeEditorPage(initialSpec: spec, isNew: false),
      ),
    );
  }

  Future<void> _exportTheme(
    BuildContext context,
    WidgetRef ref,
    ThemeSpec spec,
  ) async {
    final json = ref.read(themeProvider.notifier).exportCustomTheme(spec);
    await Clipboard.setData(ClipboardData(text: json));
    if (context.mounted) {
      ToastService.showSuccess(context.l10n.themeGallery_exported);
    }
  }

  Future<void> _confirmDelete(
    BuildContext context,
    WidgetRef ref,
    ThemeSpec spec,
  ) async {
    final l10n = context.l10n;
    final name = ThemePreviewCard.resolveThemeDisplayName(context, spec);
    final confirmed = await showAppDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(l10n.themeGallery_deleteConfirmTitle),
        content: Text(l10n.themeGallery_deleteConfirmBody(name)),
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
      await ref.read(themeProvider.notifier).deleteCustomTheme(spec.id);
      if (context.mounted) {
        ToastService.showSuccess(l10n.themeGallery_deleted);
      }
    }
  }

  Future<void> _showImportDialog(BuildContext context, WidgetRef ref) async {
    final l10n = context.l10n;
    final controller = TextEditingController();
    String? errorText;

    await showAppDialog<void>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (context, setState) => AlertDialog(
          title: Text(l10n.themeGallery_importTitle),
          content: SizedBox(
            width: 400,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  l10n.themeGallery_importHint,
                  style: Theme.of(context).textTheme.bodySmall,
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: controller,
                  maxLines: 8,
                  minLines: 5,
                  style: const TextStyle(fontFamily: 'monospace', fontSize: 12),
                  decoration: InputDecoration(
                    hintText: '{"name": {"zh": "..."}, "light": {...}, ...}',
                    errorText: errorText,
                  ),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext),
              child: Text(l10n.themeGallery_cancel),
            ),
            FilledButton(
              onPressed: () async {
                try {
                  final saved = await ref
                      .read(themeProvider.notifier)
                      .importCustomTheme(controller.text);
                  if (!dialogContext.mounted) return;
                  Navigator.pop(dialogContext);
                  if (context.mounted) {
                    final name = localizedName(
                      saved.name,
                      Localizations.localeOf(context),
                      saved.id,
                    );
                    ToastService.showSuccess(
                      l10n.themeGallery_importSuccess(name),
                    );
                  }
                } catch (e) {
                  setState(
                    () => errorText = l10n.themeGallery_importFailed('$e'),
                  );
                }
              },
              child: Text(l10n.themeGallery_confirm),
            ),
          ],
        ),
      ),
    );
    controller.dispose();
  }
}

class _AccentSelectorCard extends StatelessWidget {
  final ThemeSpec spec;
  final String? selectedAccentId;
  final ValueChanged<String?> onSelectAccent;

  const _AccentSelectorCard({
    required this.spec,
    required this.selectedAccentId,
    required this.onSelectAccent,
  });

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final brightness = theme.brightness;
    final locale = Localizations.localeOf(context);
    final isCustomHex =
        spec.allowCustomAccent && (selectedAccentId?.startsWith('#') ?? false);
    final customColor = isCustomHex
        ? ThemeSpecColor.tryParse(selectedAccentId)
        : null;
    final activeAccent = spec.accentOf(selectedAccentId);

    return Card(
      color: cs.surfaceContainerLow,
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              '${ThemePreviewCard.resolveThemeDisplayName(context, spec)} · ${l10n.themeGallery_accentColors}',
              style: theme.textTheme.titleSmall?.copyWith(
                fontWeight: FontWeight.w600,
              ),
            ),
            const SizedBox(height: 10),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final accent in spec.accents)
                  ChoiceChip(
                    avatar: CircleAvatar(
                      backgroundColor: accent.of(brightness),
                      radius: 8,
                    ),
                    label: Text(
                      localizedName(accent.name, locale, accent.id),
                    ),
                    selected: !isCustomHex && accent.id == activeAccent.id,
                    onSelected: (_) => onSelectAccent(accent.id),
                  ),
                if (spec.allowCustomAccent)
                  ChoiceChip(
                    avatar: customColor != null
                        ? CircleAvatar(backgroundColor: customColor, radius: 8)
                        : const Icon(Symbols.colorize_rounded, size: 16),
                    label: Text(l10n.themeGallery_customAccent),
                    selected: isCustomHex,
                    onSelected: (_) async {
                      final picked = await ThemeColorPickerDialog.show(
                        context,
                        initialColor: customColor ?? activeAccent.of(brightness),
                      );
                      if (picked != null) {
                        onSelectAccent(ThemeSpecColor.format(picked));
                      }
                    },
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
