import 'package:app_icons/app_icons.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:m3e_ui/m3e_ui.dart';
import 'package:material_ui/material_ui.dart';

import '../l10n/s.dart';
import '../providers/theme_provider.dart';
import '../services/toast_service.dart';
import '../theme/app_colors.dart';
import '../theme/shape_presets.dart';
import '../theme/theme_resolver.dart';
import '../theme/theme_spec.dart';
import '../theme/theme_style.dart';
import '../utils/dialog_utils.dart';
import '../widgets/theme/theme_color_picker_dialog.dart';

/// 自定义主题编辑器（支持浅色/深色色板、7 语义色相、强调色、界面风格与实时预览）。
class CustomThemeEditorPage extends ConsumerStatefulWidget {
  final ThemeSpec initialSpec;
  final bool isNew;

  const CustomThemeEditorPage({
    super.key,
    required this.initialSpec,
    this.isNew = false,
  });

  @override
  ConsumerState<CustomThemeEditorPage> createState() =>
      _CustomThemeEditorPageState();
}

class _CustomThemeEditorPageState extends ConsumerState<CustomThemeEditorPage> {
  late final TextEditingController _nameController;
  late ThemePalette _light;
  late ThemePalette _dark;
  late List<ThemeAccent> _accents;
  late ShapePreset _shape;
  late ThemeStyle _style;

  @override
  void initState() {
    super.initState();
    final spec = widget.initialSpec;
    final initialName = spec.name['zh'] ?? spec.name['en'] ?? '';
    _nameController = TextEditingController(text: initialName);
    _light = spec.light!;
    _dark = spec.dark!;
    _accents = List<ThemeAccent>.from(spec.accents);
    _shape = spec.shape;
    _style = spec.style;
  }

  @override
  void dispose() {
    _nameController.dispose();
    super.dispose();
  }

  ThemeSpec _buildDraft(String fallbackName) {
    final rawName = _nameController.text.trim();
    final name = rawName.isEmpty ? fallbackName : rawName;
    return widget.initialSpec.copyWith(
      name: {'zh': name, 'en': name},
      group: ThemeGroup.custom,
      light: _light,
      dark: _dark,
      accents: _accents,
      shape: _shape,
      style: _style,
      clearFamily: true,
    );
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final draft = _buildDraft(l10n.themeGallery_editorNameDefault);
    final resolved = ThemeResolver.resolve(
      spec: draft,
      mode: ThemeMode.system,
      black: false,
      seed: _accents.first.light,
      variant: DynamicSchemeVariant.tonalSpot,
      accentId: _accents.first.id,
    );

    return Scaffold(
      appBar: AppBar(
        title: Text(l10n.themeGallery_editorTitle),
        actions: [
          IconButton(
            tooltip: l10n.themeGallery_exportTheme,
            icon: const Icon(Symbols.code_rounded),
            onPressed: () async {
              final json = ref
                  .read(themeProvider.notifier)
                  .exportCustomTheme(draft);
              await Clipboard.setData(ClipboardData(text: json));
              if (context.mounted) {
                ToastService.showSuccess(l10n.themeGallery_exported);
              }
            },
          ),
          if (!widget.isNew)
            IconButton(
              tooltip: l10n.themeGallery_deleteTheme,
              icon: const Icon(Symbols.delete_rounded),
              onPressed: () => _confirmDelete(draft),
            ),
          TextButton(
            onPressed: () => _save(draft),
            child: Text(l10n.themeGallery_editorSave),
          ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 36),
        children: [
          // 双侧实时预览
          Row(
            children: [
              Expanded(
                child: _EditorPreviewPane(
                  label: l10n.themeGallery_editorPreviewLight,
                  scheme: resolved.light,
                  shape: _shape,
                  style: _style,
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: _EditorPreviewPane(
                  label: l10n.themeGallery_editorPreviewDark,
                  scheme: resolved.dark,
                  shape: _shape,
                  style: _style,
                ),
              ),
            ],
          ),
          const SizedBox(height: 16),

          // 名称
          TextField(
            controller: _nameController,
            decoration: InputDecoration(
              labelText: l10n.themeGallery_editorName,
            ),
            onChanged: (_) => setState(() {}),
          ),
          const SizedBox(height: 20),

          // 界面风格与圆角
          _SectionTitle(l10n.themeGallery_editorStyleSection),
          Card(
            child: Padding(
              padding: const EdgeInsets.all(14),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  _EnumChipRow<ShapePreset>(
                    label: l10n.themeGallery_shapePreset,
                    values: ShapePreset.values,
                    selected: _shape,
                    labelOf: (v) => switch (v) {
                      ShapePreset.standard => l10n.themeGallery_shapeStandard,
                      ShapePreset.compact => l10n.themeGallery_shapeCompact,
                      ShapePreset.sharp => l10n.themeGallery_shapeSharp,
                    },
                    onSelected: (v) => setState(() => _shape = v),
                  ),
                  const SizedBox(height: 12),
                  _EnumChipRow<SurfaceStyle>(
                    label: l10n.themeGallery_editorSurfaceStyle,
                    values: SurfaceStyle.values,
                    selected: _style.surfaces,
                    labelOf: (v) => switch (v) {
                      SurfaceStyle.filled => l10n.themeGallery_surfaceFilled,
                      SurfaceStyle.outlined =>
                        l10n.themeGallery_surfaceOutlined,
                      SurfaceStyle.flat => l10n.themeGallery_surfaceFlat,
                      SurfaceStyle.raised => l10n.themeGallery_surfaceRaised,
                    },
                    onSelected: (v) =>
                        setState(() => _style = _style.copyWith(surfaces: v)),
                  ),
                  const SizedBox(height: 12),
                  _EnumChipRow<ControlStyle>(
                    label: l10n.themeGallery_editorControlStyle,
                    values: ControlStyle.values,
                    selected: _style.controls,
                    labelOf: (v) => switch (v) {
                      ControlStyle.accent => l10n.themeGallery_controlAccent,
                      ControlStyle.ink => l10n.themeGallery_controlInk,
                    },
                    onSelected: (v) =>
                        setState(() => _style = _style.copyWith(controls: v)),
                  ),
                  const SizedBox(height: 12),
                  _EnumChipRow<NavIndicatorStyle>(
                    label: l10n.themeGallery_editorNavIndicator,
                    values: NavIndicatorStyle.values,
                    selected: _style.navIndicator,
                    labelOf: (v) => switch (v) {
                      NavIndicatorStyle.pill => l10n.themeGallery_navPill,
                      NavIndicatorStyle.bar => l10n.themeGallery_navBar,
                      NavIndicatorStyle.tint => l10n.themeGallery_navTint,
                    },
                    onSelected: (v) => setState(
                      () => _style = _style.copyWith(navIndicator: v),
                    ),
                  ),
                  const SizedBox(height: 12),
                  _EnumChipRow<InputStyle>(
                    label: l10n.themeGallery_editorInputStyle,
                    values: InputStyle.values,
                    selected: _style.inputs,
                    labelOf: (v) => switch (v) {
                      InputStyle.filled => l10n.themeGallery_inputFilled,
                      InputStyle.outlined => l10n.themeGallery_inputOutlined,
                      InputStyle.underline => l10n.themeGallery_inputUnderline,
                    },
                    onSelected: (v) =>
                        setState(() => _style = _style.copyWith(inputs: v)),
                  ),
                  const SizedBox(height: 4),
                  M3eSwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title: Text(l10n.themeGallery_editorShadows),
                    value: _style.shadows,
                    onChanged: (v) =>
                        setState(() => _style = _style.copyWith(shadows: v)),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 20),

          // 强调色列表
          Row(
            children: [
              Expanded(
                child: _SectionTitle(l10n.themeGallery_editorAccents),
              ),
              TextButton.icon(
                onPressed: _addAccent,
                icon: const Icon(Symbols.add_rounded, size: 18),
                label: Text(l10n.themeGallery_editorAddAccent),
              ),
            ],
          ),
          Card(
            child: Column(
              children: [
                for (int i = 0; i < _accents.length; i++)
                  ListTile(
                    title: Text(_accents[i].id),
                    leading: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        _ColorSwatchButton(
                          color: _accents[i].light,
                          onTap: () => _pickAccentColor(i, isLight: true),
                        ),
                        const SizedBox(width: 6),
                        _ColorSwatchButton(
                          color: _accents[i].dark,
                          onTap: () => _pickAccentColor(i, isLight: false),
                        ),
                      ],
                    ),
                    trailing: _accents.length > 1
                        ? IconButton(
                            icon: const Icon(Symbols.close_rounded, size: 18),
                            onPressed: () =>
                                setState(() => _accents.removeAt(i)),
                          )
                        : null,
                  ),
              ],
            ),
          ),
          const SizedBox(height: 20),

          // 浅色色板
          _SectionTitle(l10n.themeGallery_editorPaletteLight),
          _PaletteEditorCard(
            palette: _light,
            onChanged: (updated) => setState(() => _light = updated),
          ),
          const SizedBox(height: 20),

          // 深色色板
          _SectionTitle(l10n.themeGallery_editorPaletteDark),
          _PaletteEditorCard(
            palette: _dark,
            onChanged: (updated) => setState(() => _dark = updated),
          ),
        ],
      ),
    );
  }

  Future<void> _addAccent() async {
    final color = await ThemeColorPickerDialog.show(
      context,
      initialColor: _accents.first.light,
    );
    if (color == null) return;
    setState(() {
      _accents.add(
        ThemeAccent(
          id: 'accent-${DateTime.now().millisecondsSinceEpoch}',
          light: color,
          dark: color,
        ),
      );
    });
  }

  Future<void> _pickAccentColor(int index, {required bool isLight}) async {
    final current = _accents[index];
    final picked = await ThemeColorPickerDialog.show(
      context,
      initialColor: isLight ? current.light : current.dark,
    );
    if (picked == null) return;
    setState(() {
      _accents[index] = ThemeAccent(
        id: current.id,
        name: current.name,
        light: isLight ? picked : current.light,
        dark: isLight ? current.dark : picked,
      );
    });
  }

  Future<void> _save(ThemeSpec draft) async {
    final notifier = ref.read(themeProvider.notifier);
    final saved = await notifier.saveCustomTheme(draft);
    await notifier.setSelectedTheme(saved.id);
    if (!mounted) return;
    ToastService.showSuccess(context.l10n.themeGallery_editorSaved);
    Navigator.pop(context);
  }

  Future<void> _confirmDelete(ThemeSpec draft) async {
    final l10n = context.l10n;
    final name = draft.name['zh'] ?? draft.id;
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
      await ref.read(themeProvider.notifier).deleteCustomTheme(draft.id);
      if (mounted) {
        ToastService.showSuccess(l10n.themeGallery_deleted);
        Navigator.pop(context);
      }
    }
  }
}

class _SectionTitle extends StatelessWidget {
  final String text;
  const _SectionTitle(this.text);

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Text(
        text,
        style: Theme.of(context).textTheme.titleSmall?.copyWith(
          fontWeight: FontWeight.w600,
          color: Theme.of(context).colorScheme.onSurfaceVariant,
        ),
      ),
    );
  }
}

class _EditorPreviewPane extends StatelessWidget {
  final String label;
  final ColorScheme scheme;
  final ShapePreset shape;
  final ThemeStyle style;

  const _EditorPreviewPane({
    required this.label,
    required this.scheme,
    required this.shape,
    required this.style,
  });

  @override
  Widget build(BuildContext context) {
    final radius = shape.shapes.borderRadius(12);
    final controlColor = style.controls == ControlStyle.ink
        ? scheme.onSurface
        : scheme.primary;
    final onControlColor = style.controls == ControlStyle.ink
        ? scheme.surface
        : scheme.onPrimary;

    return Container(
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: scheme.surface,
        borderRadius: radius,
        border: Border.all(color: scheme.outlineVariant),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            label,
            style: TextStyle(
              fontSize: 11,
              fontWeight: FontWeight.w600,
              color: scheme.onSurfaceVariant,
            ),
          ),
          const SizedBox(height: 8),
          Container(
            padding: const EdgeInsets.all(8),
            decoration: BoxDecoration(
              color: switch (style.surfaces) {
                SurfaceStyle.filled => scheme.surfaceContainerLow,
                SurfaceStyle.outlined => scheme.surface,
                SurfaceStyle.flat => Colors.transparent,
                SurfaceStyle.raised => raisedSurfaceColor(scheme),
              },
              borderRadius: shape.shapes.borderRadius(10),
              border: style.surfaces.hasOutline
                  ? Border.all(color: scheme.outlineVariant)
                  : null,
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'FluxSeek',
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                    color: scheme.onSurface,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  'Preview',
                  style: TextStyle(
                    fontSize: 11,
                    color: scheme.onSurfaceVariant,
                  ),
                ),
                const SizedBox(height: 8),
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 4,
                  ),
                  decoration: BoxDecoration(
                    color: controlColor,
                    borderRadius: shape.shapes.borderRadius(9999),
                  ),
                  child: Text(
                    'Action',
                    style: TextStyle(
                      fontSize: 10,
                      fontWeight: FontWeight.w600,
                      color: onControlColor,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _PaletteEditorCard extends StatelessWidget {
  final ThemePalette palette;
  final ValueChanged<ThemePalette> onChanged;

  const _PaletteEditorCard({required this.palette, required this.onChanged});

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final hueLabels = <AppHue, String>{
      AppHue.red: l10n.themeGallery_hueRed,
      AppHue.orange: l10n.themeGallery_hueOrange,
      AppHue.yellow: l10n.themeGallery_hueYellow,
      AppHue.green: l10n.themeGallery_hueGreen,
      AppHue.cyan: l10n.themeGallery_hueCyan,
      AppHue.blue: l10n.themeGallery_hueBlue,
      AppHue.purple: l10n.themeGallery_huePurple,
    };

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _colorRow(
              context,
              l10n.themeGallery_editorBg,
              palette.bg,
              (c) => onChanged(palette.copyWith(bg: c)),
            ),
            _colorRow(
              context,
              l10n.themeGallery_editorFg,
              palette.fg,
              (c) => onChanged(palette.copyWith(fg: c)),
            ),
            _colorRow(
              context,
              l10n.themeGallery_editorFgMuted,
              palette.fgMuted,
              (c) => onChanged(palette.copyWith(fgMuted: c)),
            ),
            _colorRow(
              context,
              l10n.themeGallery_editorBorder,
              palette.border,
              (c) => onChanged(palette.copyWith(border: c)),
            ),
            const Divider(height: 20),
            Text(
              l10n.themeGallery_editorHues,
              style: Theme.of(context).textTheme.labelMedium,
            ),
            const SizedBox(height: 8),
            Wrap(
              spacing: 10,
              runSpacing: 10,
              children: [
                for (final hue in AppHue.basics)
                  InkWell(
                    borderRadius: BorderRadius.circular(10),
                    onTap: () async {
                      final picked = await ThemeColorPickerDialog.show(
                        context,
                        initialColor: palette.hues[hue]!,
                        title: hueLabels[hue],
                      );
                      if (picked != null) {
                        final updatedHues = Map<AppHue, Color>.from(
                          palette.hues,
                        )..[hue] = picked;
                        onChanged(palette.copyWith(hues: updatedHues));
                      }
                    },
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Container(
                          width: 30,
                          height: 30,
                          decoration: BoxDecoration(
                            color: palette.hues[hue],
                            shape: BoxShape.circle,
                            border: Border.all(
                              color: Theme.of(
                                context,
                              ).colorScheme.outlineVariant,
                            ),
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          hueLabels[hue] ?? hue.name,
                          style: Theme.of(context).textTheme.labelSmall,
                        ),
                      ],
                    ),
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _colorRow(
    BuildContext context,
    String label,
    Color color,
    ValueChanged<Color> onPicked,
  ) {
    return ListTile(
      dense: true,
      contentPadding: EdgeInsets.zero,
      title: Text(label),
      subtitle: Text(ThemeSpecColor.format(color)),
      trailing: _ColorSwatchButton(
        color: color,
        onTap: () async {
          final picked = await ThemeColorPickerDialog.show(
            context,
            initialColor: color,
            title: label,
          );
          if (picked != null) onPicked(picked);
        },
      ),
    );
  }
}

class _ColorSwatchButton extends StatelessWidget {
  final Color color;
  final VoidCallback onTap;

  const _ColorSwatchButton({required this.color, required this.onTap});

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(16),
      child: Container(
        width: 28,
        height: 28,
        decoration: BoxDecoration(
          color: color,
          shape: BoxShape.circle,
          border: Border.all(
            color: Theme.of(context).colorScheme.outlineVariant,
          ),
        ),
      ),
    );
  }
}

class _EnumChipRow<T extends Enum> extends StatelessWidget {
  final String label;
  final List<T> values;
  final T selected;
  final String Function(T) labelOf;
  final ValueChanged<T> onSelected;

  const _EnumChipRow({
    required this.label,
    required this.values,
    required this.selected,
    required this.labelOf,
    required this.onSelected,
  });

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(label, style: Theme.of(context).textTheme.labelMedium),
        const SizedBox(height: 6),
        Wrap(
          spacing: 6,
          runSpacing: 6,
          children: [
            for (final v in values)
              ChoiceChip(
                label: Text(labelOf(v)),
                selected: v == selected,
                visualDensity: VisualDensity.compact,
                onSelected: (_) => onSelected(v),
              ),
          ],
        ),
      ],
    );
  }
}
