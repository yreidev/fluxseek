part of 'appearance_defs.dart';

// ══════════════════════════════════════════════════════════════════
// 自定义主题：编辑器、画廊操作（新建 / 复制 / 编辑 / 导入导出 / 删除）
// ══════════════════════════════════════════════════════════════════

String _hueLabel(BuildContext context, AppHue hue) {
  final l10n = context.l10n;
  return switch (hue) {
    AppHue.red => l10n.themeGallery_hueRed,
    AppHue.orange => l10n.themeGallery_hueOrange,
    AppHue.yellow => l10n.themeGallery_hueYellow,
    AppHue.green => l10n.themeGallery_hueGreen,
    AppHue.cyan => l10n.themeGallery_hueCyan,
    AppHue.blue => l10n.themeGallery_hueBlue,
    AppHue.purple => l10n.themeGallery_huePurple,
    _ => hue.name,
  };
}

/// 以 [base] 为底稿打开编辑器（底稿未保存，编辑器里点保存才落盘）。
Future<void> _createThemeFrom(
  BuildContext context,
  WidgetRef ref,
  ThemeSpec base,
) {
  final state = ref.read(themeProvider);
  final resolved = ThemeResolver.resolve(
    spec: base,
    mode: ThemeMode.system,
    black: false,
    seed: state.effectiveSeedColor,
    variant: state.schemeVariant,
    accentId: state.themeAccents[base.familyId],
  );
  final copySuffix = _uxText(
    context,
    'settings_export_ux_appearance_custom_theme_copy_suffix',
    '副本',
    'copy',
  );
  final draft = CustomThemes.draftFrom(
    base,
    name: '${_themeName(context, base)} $copySuffix',
    resolved: resolved,
  );
  return _openThemeEditor(context, draft);
}

Future<void> _openThemeEditor(BuildContext context, ThemeSpec spec) =>
    Navigator.of(context).push(
      InteractionPageRoute<void>(
        builder: (_) => _CustomThemeEditorPage(initial: spec),
      ),
    );

/// 从剪贴板导入主题代码。
Future<void> _importThemeFromClipboard(
  BuildContext context,
  WidgetRef ref,
) async {
  final l10n = context.l10n;
  final importFailed = _uxText(
    context,
    'settings_export_ux_appearance_custom_theme_import_failed',
    '剪贴板里没有可用的主题代码',
    'No valid theme code in the clipboard',
  );
  final data = await Clipboard.getData(Clipboard.kTextPlain);
  final code = data?.text;
  if (code == null || code.trim().isEmpty) {
    ToastService.showError(importFailed);
    return;
  }
  try {
    final spec = await ref.read(themeProvider.notifier).importCustomTheme(code);
    if (!context.mounted) return;
    ToastService.showSuccess(
      l10n.themeGallery_importSuccess(_themeName(context, spec)),
    );
  } on FormatException {
    ToastService.showError(importFailed);
  }
}

/// 主题卡的长按 / 右键操作。
Future<void> _showThemeActions(
  BuildContext context,
  WidgetRef ref,
  ThemeSpec spec,
) {
  final l10n = context.l10n;
  final isCustom = spec.group == ThemeGroup.custom;
  return showAppBottomSheet<void>(
    context: context,
    showDragHandle: true,
    builder: (sheetContext) {
      void close() => Navigator.of(sheetContext).pop();
      return SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (isCustom)
              ListTile(
                leading: const Icon(Symbols.edit_rounded),
                title: Text(l10n.common_edit),
                onTap: () {
                  close();
                  _openThemeEditor(context, spec);
                },
              ),
            ListTile(
              leading: const Icon(Symbols.content_copy_rounded),
              title: Text(l10n.themeGallery_duplicateCustomize),
              onTap: () {
                close();
                _createThemeFrom(context, ref, spec);
              },
            ),
            if (isCustom) ...[
              ListTile(
                leading: const Icon(Symbols.share_rounded),
                title: Text(l10n.themeGallery_exportTheme),
                onTap: () async {
                  close();
                  await Clipboard.setData(
                    ClipboardData(text: CustomThemes.export(spec)),
                  );
                  ToastService.showSuccess(l10n.themeGallery_exported);
                },
              ),
              ListTile(
                leading: Icon(
                  Symbols.delete_rounded,
                  color: Theme.of(context).colorScheme.error,
                ),
                title: Text(l10n.common_delete),
                onTap: () async {
                  close();
                  final confirmed = await showAppDialog<bool>(
                    context: context,
                    builder: (dialogContext) => AlertDialog(
                      content: Text(
                        l10n.themeGallery_deleteConfirmBody(
                          _themeName(context, spec),
                        ),
                      ),
                      actions: [
                        TextButton(
                          onPressed: () =>
                              Navigator.of(dialogContext).pop(false),
                          child: Text(l10n.common_cancel),
                        ),
                        FilledButton(
                          onPressed: () =>
                              Navigator.of(dialogContext).pop(true),
                          child: Text(l10n.common_delete),
                        ),
                      ],
                    ),
                  );
                  if (confirmed == true) {
                    await ref
                        .read(themeProvider.notifier)
                        .deleteCustomTheme(spec.id);
                  }
                },
              ),
            ],
          ],
        ),
      );
    },
  );
}

class _CustomThemeEditorPage extends ConsumerStatefulWidget {
  const _CustomThemeEditorPage({required this.initial});

  final ThemeSpec initial;

  @override
  ConsumerState<_CustomThemeEditorPage> createState() =>
      _CustomThemeEditorPageState();
}

class _CustomThemeEditorPageState
    extends ConsumerState<_CustomThemeEditorPage> {
  late ThemeSpec _spec = widget.initial;
  late final TextEditingController _name = TextEditingController(
    text: localizedName(widget.initial.name, const Locale('zh'), ''),
  );
  Brightness? _side;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _side ??= Theme.of(context).brightness;
  }

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  Brightness get side => _side ?? Brightness.light;
  ThemePalette get _palette => _spec.paletteOf(side);

  void _setPalette(ThemePalette palette) => setState(() {
    _spec = side == Brightness.light
        ? _spec.copyWith(light: palette)
        : _spec.copyWith(dark: palette);
  });

  void _setStyle(ThemeStyle style) =>
      setState(() => _spec = _spec.copyWith(style: style));

  Future<void> _pick(Color current, void Function(Color) apply) async {
    final color = await _showSeedColorPicker(context, ref, initial: current);
    if (color != null && mounted) apply(color);
  }

  Future<void> _save() async {
    final name = _name.text.trim();
    final spec = name.isEmpty
        ? _spec
        : _spec.copyWith(name: {'zh': name, 'en': name});
    final notifier = ref.read(themeProvider.notifier);
    await notifier.saveCustomTheme(spec);
    await notifier.setSelectedTheme(spec.id);
    if (mounted) Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final cs = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    final resolved = ThemeResolver.resolve(
      spec: _spec,
      mode: ThemeMode.system,
      black: false,
      seed: Colors.blue,
      variant: DynamicSchemeVariant.tonalSpot,
    );
    final scheme = side == Brightness.light ? resolved.light : resolved.dark;
    final palette = _palette;
    final style = _spec.style;

    Widget sectionTitle(String text) => Padding(
      padding: const EdgeInsets.fromLTRB(16, 20, 16, 8),
      child: Text(
        text,
        style: textTheme.titleSmall?.copyWith(color: cs.onSurfaceVariant),
      ),
    );

    Widget colorRow(
      String label,
      Color color,
      void Function(Color) apply, {
      bool adjusted = false,
    }) => ListTile(
      leading: _ColorDot(color: color),
      title: Text(label),
      subtitle: Text(
        adjusted
            ? _uxText(
                context,
                'settings_export_ux_appearance_theme_editor_adjusted',
                '对比度不足，显示时已自动调整',
                'Low contrast; adjusted automatically when shown',
              )
            : ThemeSpecColor.format(color),
        style: adjusted ? TextStyle(color: cs.error) : null,
      ),
      trailing: const Icon(Symbols.chevron_right_rounded),
      onTap: () => _pick(color, apply),
    );

    Widget styleChoice<T>(
      String label,
      List<T> values,
      String Function(T value) name,
      T selected,
      ThemeStyle Function(T value) apply,
    ) => Padding(
      padding: const EdgeInsets.fromLTRB(8, 0, 8, 4),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 8),
            child: Text(label, style: textTheme.bodyMedium),
          ),
          M3eButtonGroup<T>(
            scrollable: true,
            items: [
              for (final value in values)
                M3eButtonGroupItem(value: value, label: Text(name(value))),
            ],
            selected: selected,
            onSelected: (value) => _setStyle(apply(value)),
          ),
        ],
      ),
    );

    return Scaffold(
      appBar: AppBar(
        title: Text(l10n.themeGallery_editorTitle),
        actions: [
          TextButton(onPressed: _save, child: Text(l10n.common_save)),
          const SizedBox(width: 8),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.only(bottom: 32),
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
            child: TextField(
              controller: _name,
              decoration: InputDecoration(
                labelText: l10n.themeGallery_editorName,
              ),
            ),
          ),
          const SizedBox(height: 16),
          Center(
            child: SizedBox(
              width: 140,
              child: AspectRatio(
                aspectRatio: 9 / 17,
                child: _MiniScreen(
                  scheme: scheme,
                  shapes: _spec.shape.shapes,
                  style: _spec.style,
                  cornerRadius: 20,
                ),
              ),
            ),
          ),
          const SizedBox(height: 16),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: M3eButtonGroup<Brightness>(
              items: [
                M3eButtonGroupItem(
                  value: Brightness.light,
                  icon: const Icon(Symbols.light_mode_rounded),
                  label: Text(l10n.appearance_modeLight),
                ),
                M3eButtonGroupItem(
                  value: Brightness.dark,
                  icon: const Icon(Symbols.dark_mode_rounded),
                  label: Text(l10n.appearance_modeDark),
                ),
              ],
              selected: side,
              onSelected: (value) => setState(() => _side = value),
            ),
          ),
          sectionTitle(
            _uxText(
              context,
              'settings_export_ux_appearance_theme_editor_base',
              '基础色',
              'Base colors',
            ),
          ),
          colorRow(
            l10n.themeGallery_editorBg,
            palette.bg,
            (c) => _setPalette(palette.copyWith(bg: c)),
          ),
          colorRow(
            l10n.themeGallery_editorFg,
            palette.fg,
            (c) => _setPalette(palette.copyWith(fg: c)),
            adjusted: scheme.onSurface != palette.fg,
          ),
          colorRow(
            l10n.themeGallery_editorFgMuted,
            palette.fgMuted,
            (c) => _setPalette(palette.copyWith(fgMuted: c)),
            adjusted: scheme.onSurfaceVariant != palette.fgMuted,
          ),
          colorRow(
            l10n.themeGallery_editorBorder,
            palette.border,
            (c) => _setPalette(palette.copyWith(border: c)),
          ),
          sectionTitle(l10n.themeGallery_editorHues),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: Wrap(
              spacing: 12,
              runSpacing: 12,
              children: [
                for (final hue in AppHue.basics)
                  GestureDetector(
                    onTap: () => _pick(
                      palette.hues[hue]!,
                      (c) => _setPalette(
                        palette.copyWith(hues: {...palette.hues, hue: c}),
                      ),
                    ),
                    child: Column(
                      children: [
                        _ColorDot(color: palette.hues[hue]!, size: 36),
                        const SizedBox(height: 4),
                        Text(
                          _hueLabel(context, hue),
                          style: textTheme.labelSmall,
                        ),
                      ],
                    ),
                  ),
              ],
            ),
          ),
          sectionTitle(l10n.themeGallery_accentColors),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
            child: Text(
              _uxText(
                context,
                'settings_export_ux_appearance_theme_editor_accent_hint',
                '点按修改，长按删除',
                'Tap to edit, long press to remove',
              ),
              style: textTheme.bodySmall?.copyWith(color: cs.onSurfaceVariant),
            ),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: Wrap(
              spacing: 12,
              runSpacing: 12,
              children: [
                for (final (i, accent) in _spec.accents.indexed)
                  GestureDetector(
                    onLongPress: _spec.accents.length <= 1
                        ? null
                        : () => setState(() {
                            _spec = _spec.copyWith(
                              accents: [..._spec.accents]..removeAt(i),
                            );
                          }),
                    child: _AccentDot(
                      color: accent.of(side),
                      tooltip: localizedName(
                        accent.name,
                        Localizations.localeOf(context),
                        accent.id,
                      ),
                      selected: false,
                      onTap: () => _pick(accent.of(side), (c) {
                        final updated = ThemeAccent(
                          id: accent.id,
                          name: accent.name,
                          light: side == Brightness.light ? c : accent.light,
                          dark: side == Brightness.dark ? c : accent.dark,
                        );
                        setState(() {
                          _spec = _spec.copyWith(
                            accents: [..._spec.accents]..[i] = updated,
                          );
                        });
                      }),
                    ),
                  ),
                IconButton.filledTonal(
                  onPressed: () => _pick(_spec.accents.first.of(side), (c) {
                    setState(() {
                      _spec = _spec.copyWith(
                        accents: [
                          ..._spec.accents,
                          ThemeAccent(
                            id: 'a${DateTime.now().microsecondsSinceEpoch}',
                            light: c,
                            dark: c,
                          ),
                        ],
                      );
                    });
                  }),
                  icon: Icon(Symbols.add_rounded, color: context.emphasis.accent),
                ),
              ],
            ),
          ),
          sectionTitle(l10n.themeGallery_shapePreset),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: M3eButtonGroup<ShapePreset>(
              items: [
                M3eButtonGroupItem(
                  value: ShapePreset.standard,
                  label: Text(l10n.themeGallery_shapeStandard),
                ),
                M3eButtonGroupItem(
                  value: ShapePreset.compact,
                  label: Text(l10n.themeGallery_shapeCompact),
                ),
                M3eButtonGroupItem(
                  value: ShapePreset.sharp,
                  label: Text(l10n.themeGallery_shapeSharp),
                ),
              ],
              selected: _spec.shape,
              onSelected: (value) =>
                  setState(() => _spec = _spec.copyWith(shape: value)),
            ),
          ),
          sectionTitle(l10n.themeGallery_editorStyleSection),
          styleChoice(
            l10n.themeGallery_editorSurfaceStyle,
            SurfaceStyle.values,
            (v) => switch (v) {
              SurfaceStyle.filled => l10n.themeGallery_surfaceFilled,
              SurfaceStyle.outlined => l10n.themeGallery_surfaceOutlined,
              SurfaceStyle.flat => l10n.themeGallery_surfaceFlat,
              SurfaceStyle.raised => l10n.themeGallery_surfaceRaised,
            },
            style.surfaces,
            (v) => style.copyWith(surfaces: v),
          ),
          styleChoice(
            l10n.themeGallery_editorControlStyle,
            ControlStyle.values,
            (v) => switch (v) {
              ControlStyle.accent => l10n.themeGallery_controlAccent,
              ControlStyle.ink => l10n.themeGallery_controlInk,
            },
            style.controls,
            (v) => style.copyWith(controls: v),
          ),
          styleChoice(
            l10n.themeGallery_editorNavIndicator,
            NavIndicatorStyle.values,
            (v) => switch (v) {
              NavIndicatorStyle.pill => l10n.themeGallery_navPill,
              NavIndicatorStyle.bar => l10n.themeGallery_navBar,
              NavIndicatorStyle.tint => l10n.themeGallery_navTint,
            },
            style.navIndicator,
            (v) => style.copyWith(navIndicator: v),
          ),
          styleChoice(
            l10n.themeGallery_editorInputStyle,
            InputStyle.values,
            (v) => switch (v) {
              InputStyle.filled => l10n.themeGallery_inputFilled,
              InputStyle.outlined => l10n.themeGallery_inputOutlined,
              InputStyle.underline => l10n.themeGallery_inputUnderline,
            },
            style.inputs,
            (v) => style.copyWith(inputs: v),
          ),
          styleChoice(
            _uxText(
              context,
              'settings_export_ux_appearance_style_quote',
              '引用块',
              'Quotes',
            ),
            QuoteStyle.values,
            (v) => switch (v) {
              QuoteStyle.card => _uxText(
                context,
                'settings_export_ux_appearance_style_quote_card',
                '底块',
                'Block',
              ),
              QuoteStyle.bar => _uxText(
                context,
                'settings_export_ux_appearance_style_quote_bar',
                '竖条',
                'Bar',
              ),
            },
            style.quote,
            (v) => style.copyWith(quote: v),
          ),
          styleChoice(
            _uxText(
              context,
              'settings_export_ux_appearance_style_data_colors',
              '分类与标签颜色',
              'Category and tag colors',
            ),
            DataColorStyle.values,
            (v) => switch (v) {
              DataColorStyle.vivid => _uxText(
                context,
                'settings_export_ux_appearance_style_data_colors_vivid',
                '原色',
                'Original',
              ),
              DataColorStyle.harmonized => _uxText(
                context,
                'settings_export_ux_appearance_style_data_colors_harmonized',
                '协调',
                'Harmonized',
              ),
              DataColorStyle.muted => _uxText(
                context,
                'settings_export_ux_appearance_style_data_colors_muted',
                '柔和',
                'Muted',
              ),
              DataColorStyle.mono => _uxText(
                context,
                'settings_export_ux_appearance_style_data_colors_mono',
                '单色',
                'Mono',
              ),
            },
            style.dataColors,
            (v) => style.copyWith(dataColors: v),
          ),
          styleChoice(
            _uxText(
              context,
              'settings_export_ux_appearance_style_glass',
              '玻璃质感',
              'Glass',
            ),
            GlassStyle.values,
            (v) => switch (v) {
              GlassStyle.optical => l10n.shellMotionUx_glassFull,
              GlassStyle.frosted => l10n.shellMotionUx_glassBasic,
            },
            style.glass,
            (v) => style.copyWith(glass: v),
          ),
          M3eSwitchListTile(
            title: Text(l10n.themeGallery_editorShadows),
            value: style.shadows,
            onChanged: (v) => _setStyle(style.copyWith(shadows: v)),
          ),
          M3eSwitchListTile(
            title: Text(l10n.settingsExportUx_paperTexture),
            value: style.texture == TextureStyle.paper,
            onChanged: (v) => _setStyle(
              style.copyWith(
                texture: v ? TextureStyle.paper : TextureStyle.none,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _ColorDot extends StatelessWidget {
  const _ColorDot({required this.color, this.size = 32});

  final Color color;
  final double size;

  @override
  Widget build(BuildContext context) => Container(
    width: size,
    height: size,
    decoration: BoxDecoration(
      color: color,
      shape: BoxShape.circle,
      border: Border.all(color: Theme.of(context).colorScheme.outlineVariant),
    ),
  );
}

/// 画廊「我的主题」末尾的新建卡：以当前主题为底稿。
class _NewThemeCard extends ConsumerWidget {
  const _NewThemeCard({required this.width});

  final double width;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final cs = Theme.of(context).colorScheme;
    final label = context.l10n.themeGallery_createTheme;
    return SizedBox(
      width: width,
      child: Semantics(
        button: true,
        label: label,
        child: _AppearancePressSurface(
          shape: RoundedSuperellipseBorder(
            borderRadius: context.shapes.borderRadius(21),
          ),
          onTap: () => _createThemeFrom(
            context,
            ref,
            ref.read(themeProvider).activeThemeSpec,
          ),
          child: Column(
            children: [
              Padding(
                padding: const EdgeInsets.all(3),
                child: AspectRatio(
                  aspectRatio: 9 / 14,
                  child: DecoratedBox(
                    decoration: ShapeDecoration(
                      color: cs.surfaceContainerHigh,
                      shape: RoundedSuperellipseBorder(
                        borderRadius: context.shapes.borderRadius(18),
                        side: BorderSide(color: cs.outlineVariant),
                      ),
                    ),
                    child: Icon(
                      Symbols.add_rounded,
                      color: context.emphasis.accent,
                      size: 32,
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 6),
              Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: Theme.of(context).textTheme.labelMedium
                    ?.copyWith(color: cs.onSurfaceVariant),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
