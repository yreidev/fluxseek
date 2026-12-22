import 'package:app_icons/app_icons.dart';
import 'package:material_ui/material_ui.dart';

import '../../l10n/s.dart';
import '../../theme/theme_preview_cache.dart';
import '../../theme/theme_registry.dart';
import '../../theme/theme_spec.dart';

/// 主题画廊中的主题预览卡片（支持主题族变体切换与亮暗配色缩略图）。
class ThemePreviewCard extends StatelessWidget {
  final ThemeSpec activeSpec;
  final List<ThemeSpec> variants;
  final bool isSelected;
  final String? accentId;
  final Color seedColor;
  final DynamicSchemeVariant schemeVariant;
  final bool pureBlack;
  final VoidCallback onSelect;
  final ValueChanged<ThemeSpec>? onSelectVariant;
  final VoidCallback? onDuplicate;
  final VoidCallback? onEdit;
  final VoidCallback? onExport;
  final VoidCallback? onDelete;

  const ThemePreviewCard({
    super.key,
    required this.activeSpec,
    this.variants = const [],
    required this.isSelected,
    required this.accentId,
    required this.seedColor,
    required this.schemeVariant,
    required this.pureBlack,
    required this.onSelect,
    this.onSelectVariant,
    this.onDuplicate,
    this.onEdit,
    this.onExport,
    this.onDelete,
  });

  static String resolveThemeDisplayName(
    BuildContext context,
    ThemeSpec spec,
  ) {
    final l10n = context.l10n;
    if (spec.id == ThemeRegistry.materialId) {
      return l10n.themeGallery_themeMaterial;
    }
    if (spec.id == ThemeRegistry.minimalId) {
      return l10n.themeGallery_themeMinimal;
    }
    final locale = Localizations.localeOf(context);
    return localizedName(spec.name, locale, spec.id);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final l10n = context.l10n;
    final locale = Localizations.localeOf(context);
    final brightness = theme.brightness;

    final scheme = ThemePreviewCache.schemeOf(
      spec: activeSpec,
      brightness: brightness,
      accentId: accentId,
      seed: seedColor,
      variant: schemeVariant,
      black: pureBlack,
    );
    final altScheme = ThemePreviewCache.schemeOf(
      spec: activeSpec,
      brightness: brightness == Brightness.light
          ? Brightness.dark
          : Brightness.light,
      accentId: accentId,
      seed: seedColor,
      variant: schemeVariant,
      black: pureBlack,
    );

    final lightScheme = brightness == Brightness.light ? scheme : altScheme;
    final darkScheme = brightness == Brightness.dark ? scheme : altScheme;
    final title = resolveThemeDisplayName(context, activeSpec);

    return Card(
      clipBehavior: Clip.antiAlias,
      color: cs.surfaceContainerLow,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
        side: BorderSide(
          color: isSelected ? cs.primary : cs.outlineVariant,
          width: isSelected ? 2 : 1,
        ),
      ),
      child: InkWell(
        onTap: onSelect,
        child: Padding(
          padding: const EdgeInsets.all(10),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              ClipRRect(
                borderRadius: BorderRadius.circular(10),
                child: SizedBox(
                  height: 76,
                  child: Row(
                    children: [
                      Expanded(child: _MiniThemePane(scheme: lightScheme)),
                      Container(
                        width: 1,
                        color: cs.outlineVariant.withValues(alpha: 0.4),
                      ),
                      Expanded(child: _MiniThemePane(scheme: darkScheme)),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 8),
              Row(
                children: [
                  Expanded(
                    child: Text(
                      title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.titleSmall?.copyWith(
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                  if (isSelected)
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 6,
                        vertical: 2,
                      ),
                      decoration: BoxDecoration(
                        color: cs.primary,
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: Text(
                        l10n.themeGallery_activeBadge,
                        style: theme.textTheme.labelSmall?.copyWith(
                          color: cs.onPrimary,
                          fontSize: 10,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    )
                  else if (activeSpec.group == ThemeGroup.custom)
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 6,
                        vertical: 2,
                      ),
                      decoration: BoxDecoration(
                        color: cs.secondaryContainer,
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: Text(
                        l10n.themeGallery_customBadge,
                        style: theme.textTheme.labelSmall?.copyWith(
                          color: cs.onSecondaryContainer,
                          fontSize: 10,
                        ),
                      ),
                    ),
                ],
              ),
              if (activeSpec.id == ThemeRegistry.materialId)
                Text(
                  l10n.themeGallery_themeMaterialDesc,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: cs.onSurfaceVariant,
                  ),
                )
              else if (activeSpec.id == ThemeRegistry.minimalId)
                Text(
                  l10n.themeGallery_themeMinimalDesc,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: cs.onSurfaceVariant,
                  ),
                ),
              if (variants.length > 1) ...[
                const SizedBox(height: 6),
                Wrap(
                  spacing: 4,
                  runSpacing: 4,
                  children: [
                    for (final variant in variants)
                      ChoiceChip(
                        label: Text(
                          localizedName(
                            variant.variantName,
                            locale,
                            variant.id,
                          ),
                          style: theme.textTheme.labelSmall?.copyWith(
                            fontSize: 10,
                          ),
                        ),
                        selected: variant.id == activeSpec.id,
                        visualDensity: VisualDensity.compact,
                        materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                        padding: const EdgeInsets.symmetric(horizontal: 4),
                        onSelected: (_) => onSelectVariant?.call(variant),
                      ),
                  ],
                ),
              ],
              const SizedBox(height: 6),
              Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  if (onDuplicate != null)
                    IconButton(
                      tooltip: l10n.themeGallery_duplicateCustomize,
                      visualDensity: VisualDensity.compact,
                      iconSize: 18,
                      onPressed: onDuplicate,
                      icon: const Icon(Symbols.content_copy_rounded),
                    ),
                  if (onEdit != null)
                    IconButton(
                      tooltip: l10n.themeGallery_editTheme,
                      visualDensity: VisualDensity.compact,
                      iconSize: 18,
                      onPressed: onEdit,
                      icon: const Icon(Symbols.edit_rounded),
                    ),
                  if (onExport != null)
                    IconButton(
                      tooltip: l10n.themeGallery_exportTheme,
                      visualDensity: VisualDensity.compact,
                      iconSize: 18,
                      onPressed: onExport,
                      icon: const Icon(Symbols.code_rounded),
                    ),
                  if (onDelete != null)
                    IconButton(
                      tooltip: l10n.themeGallery_deleteTheme,
                      visualDensity: VisualDensity.compact,
                      iconSize: 18,
                      onPressed: onDelete,
                      icon: const Icon(Symbols.delete_rounded),
                    ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _MiniThemePane extends StatelessWidget {
  final ColorScheme scheme;

  const _MiniThemePane({required this.scheme});

  @override
  Widget build(BuildContext context) {
    return Container(
      color: scheme.surface,
      padding: const EdgeInsets.all(6),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            height: 12,
            decoration: BoxDecoration(
              color: scheme.surfaceContainerHigh,
              borderRadius: BorderRadius.circular(4),
            ),
            alignment: Alignment.centerLeft,
            padding: const EdgeInsets.symmetric(horizontal: 4),
            child: Container(
              width: 24,
              height: 4,
              decoration: BoxDecoration(
                color: scheme.onSurface.withValues(alpha: 0.7),
                borderRadius: BorderRadius.circular(2),
              ),
            ),
          ),
          const SizedBox(height: 6),
          Expanded(
            child: Container(
              width: double.infinity,
              padding: const EdgeInsets.all(5),
              decoration: BoxDecoration(
                color: scheme.surfaceContainerLow,
                borderRadius: BorderRadius.circular(6),
                border: Border.all(
                  color: scheme.outlineVariant.withValues(alpha: 0.6),
                  width: 0.6,
                ),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Container(
                    width: 44,
                    height: 4,
                    decoration: BoxDecoration(
                      color: scheme.onSurface.withValues(alpha: 0.65),
                      borderRadius: BorderRadius.circular(2),
                    ),
                  ),
                  Container(
                    width: 30,
                    height: 3,
                    decoration: BoxDecoration(
                      color: scheme.onSurfaceVariant.withValues(alpha: 0.55),
                      borderRadius: BorderRadius.circular(2),
                    ),
                  ),
                  Row(
                    children: [
                      Container(
                        width: 14,
                        height: 6,
                        decoration: BoxDecoration(
                          color: scheme.primary,
                          borderRadius: BorderRadius.circular(3),
                        ),
                      ),
                      const SizedBox(width: 4),
                      Container(
                        width: 10,
                        height: 6,
                        decoration: BoxDecoration(
                          color: scheme.tertiary,
                          borderRadius: BorderRadius.circular(3),
                        ),
                      ),
                    ],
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
