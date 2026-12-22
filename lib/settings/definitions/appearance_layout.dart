part of 'appearance_defs.dart';

/// 主页面保留常用选择与预览，完整列表及管理操作进入对应设置页。
enum AppearanceSection {
  themes({'themeGallery'}),
  colors({'themeOptions', 'neutralSurface'}),
  fonts({'fontBody', 'fontMono', 'fontSource'}),
  background({
    'customBackground',
    'paperTexture',
    'pageTransition',
    'predictiveBackMode',
    'fullscreenSwipeBack',
    'm3eStyle',
    'glassEnabled',
    'glassEffectLevel',
    'dialogBlur',
  }),
  interface({'appIcon', 'displayMode', 'topicCardStyle'});

  const AppearanceSection(this.settingIds);
  final Set<String> settingIds;

  String title(BuildContext context) {
    final l10n = context.l10n;
    return switch (this) {
      themes => _uxText(
        context,
        'settings_export_ux_appearance_theme_library',
        '全部主题',
        'All themes',
      ),
      colors => _uxText(
        context,
        'settings_export_ux_appearance_color_settings',
        '配色与风格',
        'Colors and style',
      ),
      fonts => l10n.appearance_font,
      background => _uxText(
        context,
        'settings_export_ux_appearance_background_effects',
        '背景与效果',
        'Background and effects',
      ),
      interface => l10n.settingsExportUx_secInterface,
    };
  }
}

AppearanceSection? appearanceSectionForSetting(String? id) {
  for (final section in AppearanceSection.values) {
    if (section.settingIds.contains(id)) return section;
  }
  return null;
}

/// 搜索和旧入口使用原有设置 id，进入收纳后的页面仍能准确定位。
class AppearanceSectionPage extends StatelessWidget {
  const AppearanceSectionPage({
    super.key,
    required this.section,
    this.highlightId,
  });

  final AppearanceSection section;
  final String? highlightId;

  @override
  Widget build(BuildContext context) => SettingsGroupPage(
    title: section.title(context),
    groupsBuilder: (context) => buildAppearanceSectionGroups(context, section),
    highlightId: highlightId,
    maxContentWidth: section == AppearanceSection.themes ? 960 : 720,
  );
}

void _openAppearanceSection(BuildContext context, AppearanceSection section) {
  Navigator.of(context).push(
    InteractionPageRoute(
      builder: (_) => AppearanceSectionPage(section: section),
    ),
  );
}

List<SettingsGroup> buildAppearanceSectionGroups(
  BuildContext context,
  AppearanceSection section,
) {
  final groups = buildAppearanceSearchGroups(context);
  return [
    if ({
      AppearanceSection.fonts,
      AppearanceSection.background,
      AppearanceSection.colors,
    }.contains(section))
      SettingsGroup(
        title: section == AppearanceSection.fonts
            ? _uxText(
                context,
                'settings_export_ux_appearance_font_preview',
                '当前字体与代码预览',
                'Current text and code preview',
              )
            : _uxText(
                context,
                'settings_export_ux_appearance_theme',
                '主题',
                'Theme',
              ),
        icon: Symbols.preview_rounded,
        wrapInCard: false,
        items: [
          CustomModel(
            id: 'appearancePreview',
            title: _uxText(
              context,
              'settings_export_ux_appearance_theme',
              '主题',
              'Theme',
            ),
            builder: (context, ref) => const _ThemeLivePreview(),
          ),
        ],
      ),
    for (final group in groups)
      if (group.items.any((item) => section.settingIds.contains(item.id)))
        SettingsGroup(
          title: group.title,
          icon: group.icon,
          wrapInCard: group.wrapInCard,
          items: [
            for (final item in group.items)
              if (section.settingIds.contains(item.id)) item,
          ],
        ),
  ];
}

List<SettingsGroup> buildAppearanceGroups(BuildContext context) {
  final l10n = context.l10n;
  final items = {
    for (final group in buildAppearanceSearchGroups(context))
      for (final item in group.items) item.id: item,
  };
  ActionModel entry(
    AppearanceSection section,
    IconData icon, {
    String? Function(WidgetRef)? subtitle,
  }) => ActionModel(
    id: 'appearance_${section.name}',
    title: section.title(context),
    icon: icon,
    getDynamicSubtitle: subtitle,
    onTap: (context, ref) => _openAppearanceSection(context, section),
  );

  final themeTitle = _uxText(
    context,
    'settings_export_ux_appearance_theme',
    '主题',
    'Theme',
  );
  final themeLibraryLabel = _uxText(
    context,
    'settings_export_ux_appearance_theme_library',
    '全部主题',
    'All themes',
  );
  final topicCardTitle = _uxText(
    context,
    'settings_export_ux_topic_card_style_title',
    '话题卡片样式',
    'Topic card style',
  );
  final displayModeTitle = _uxText(
    context,
    'settings_export_ux_appearance_display_mode',
    '屏幕帧率',
    'Display refresh rate',
  );
  final monoSystemLabel = _uxText(
    context,
    'settings_export_ux_appearance_font_mono_system',
    '系统等宽',
    'System monospace',
  );

  return [
    SettingsGroup(
      title: l10n.appearance_themeMode,
      icon: Symbols.brightness_6_rounded,
      wrapInCard: false,
      items: [items['themePreview']!, items['themeMode']!],
    ),
    SettingsGroup(
      title: themeTitle,
      icon: Symbols.color_lens_rounded,
      wrapInCard: false,
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          const _ThemeResetButton(),
          TextButton(
            onPressed: () =>
                _openAppearanceSection(context, AppearanceSection.themes),
            child: Text(themeLibraryLabel),
          ),
        ],
      ),
      items: [
        CustomModel(
          id: 'themeQuickGallery',
          title: themeTitle,
          builder: (context, ref) => const _ThemeQuickGallery(),
        ),
        CustomModel(
          id: 'themeOptions',
          title: l10n.themeGallery_accentColors,
          builder: (context, ref) => const _CompactThemeOptions(),
        ),
      ],
    ),
    SettingsGroup(
      title: l10n.themeGallery_shapePreset,
      icon: Symbols.rounded_corner_rounded,
      wrapInCard: false,
      items: [items['shapePreset']!],
    ),
    SettingsGroup(
      title: _uxText(
        context,
        'settings_export_ux_appearance_surface_style',
        '表面质感',
        'Surface style',
      ),
      icon: Symbols.contrast_rounded,
      items: [items['pureBlack']!, items['neutralSurface']!],
    ),
    SettingsGroup(
      title: l10n.settingsExportUx_secInterface,
      icon: Symbols.tune_rounded,
      items: [
        CustomModel(
          id: 'appearance_${AppearanceSection.fonts.name}',
          title: AppearanceSection.fonts.title(context),
          builder: (context, ref) {
            final theme = Theme.of(context);
            final fontService = FontDownloadService.instance;
            return ListenableBuilder(
              listenable: fontService,
              builder: (context, _) {
                final locale = Localizations.localeOf(context);
                String name(String? id, String fallback) {
                  final entry = FontCatalog.cachedById(id);
                  return entry == null ? fallback : entry.displayNameFor(locale);
                }

                final subtitle =
                    '${name(fontService.selectedBodyId, l10n.appearance_fontSystem)}'
                    ' · ${name(fontService.selectedMonoId, monoSystemLabel)}';
                return ListTile(
                  leading: Icon(
                    Symbols.font_download_rounded,
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                  title: Text(AppearanceSection.fonts.title(context)),
                  subtitle: Text(
                    subtitle,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 12,
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                  ),
                  trailing: Icon(
                    Symbols.chevron_right_rounded,
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                  onTap: () =>
                      _openAppearanceSection(context, AppearanceSection.fonts),
                );
              },
            );
          },
        ),
        entry(
          AppearanceSection.background,
          Symbols.wallpaper_rounded,
          subtitle: (ref) {
            final bg = ref.watch(appBackgroundProvider).hasImage
                ? _uxText(
                    context,
                    'settings_export_ux_appearance_show_background',
                    '显示背景图',
                    'Show background image',
                  )
                : _uxText(
                    context,
                    'settings_export_ux_appearance_bg_none',
                    '未设置背景',
                    'No background',
                  );
            final transition = _pageTransitionLabel(
              l10n,
              ref.watch(preferencesProvider).pageTransitionStyle,
            );
            return '$bg · $transition';
          },
        ),
        entry(
          AppearanceSection.interface,
          Symbols.style_rounded,
          subtitle: (ref) {
            final parts = <String>[
              topicCardTitle,
              if (!kIsWeb && (Platform.isIOS || Platform.isAndroid))
                l10n.appearance_appIcon,
              if (!kIsWeb && Platform.isAndroid) displayModeTitle,
            ];
            return parts.join(' · ');
          },
        ),
      ],
    ),
  ];
}

bool _isThemeLookDefault(ThemeState s) =>
    s.selectedThemeId == ThemeRegistry.materialId &&
    !s.useDynamicColor &&
    s.seedColor.toARGB32() == Colors.blue.toARGB32() &&
    s.schemeVariant == DynamicSchemeVariant.tonalSpot &&
    s.shapeOverride == null &&
    !s.pureBlack &&
    !s.neutralSurface &&
    s.themeAccents.isEmpty;

Future<void> _resetThemeLook(WidgetRef ref) async {
  final notifier = ref.read(themeProvider.notifier);
  final state = ref.read(themeProvider);
  await notifier.setSelectedTheme(ThemeRegistry.materialId);
  await notifier.setSeedColor(Colors.blue);
  await notifier.setUseDynamicColor(false);
  await notifier.setSchemeVariant(DynamicSchemeVariant.tonalSpot);
  await notifier.setShapeOverride(null);
  await notifier.setPureBlack(false);
  await notifier.setNeutralSurface(false);
  for (final familyId in state.themeAccents.keys.toList()) {
    await notifier.setThemeAccent(familyId, null);
  }
}

/// 分组标题上的「重置」：只在主题外观偏离默认时出现，确认后恢复默认。
class _ThemeResetButton extends ConsumerWidget {
  const _ThemeResetButton();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final isDefault = ref.watch(
      themeProvider.select(_isThemeLookDefault),
    );
    final l10n = context.l10n;
    return AnimatedSwitcher(
      duration: const Duration(milliseconds: 200),
      transitionBuilder: (child, animation) =>
          ScaleTransition(scale: animation, child: child),
      child: isDefault
          ? const SizedBox.shrink()
          : IconButton(
              tooltip: l10n.common_reset,
              visualDensity: VisualDensity.compact,
              icon: const Icon(Symbols.restart_alt_rounded, size: 20),
              onPressed: () async {
                final confirmed = await showAppDialog<bool>(
                  context: context,
                  builder: (dialogContext) => AlertDialog(
                    content: Text(
                      _uxText(
                        dialogContext,
                        'settings_export_ux_appearance_theme_reset_confirm',
                        '恢复默认的主题、强调色、配色风格和圆角？自定义的颜色与主题会保留。',
                        'Restore the default theme, accent, color style and corners? Your custom colors and themes are kept.',
                      ),
                    ),
                    actions: [
                      TextButton(
                        onPressed: () => Navigator.of(dialogContext).pop(false),
                        child: Text(l10n.common_cancel),
                      ),
                      FilledButton(
                        onPressed: () => Navigator.of(dialogContext).pop(true),
                        child: Text(l10n.common_reset),
                      ),
                    ],
                  ),
                );
                if (confirmed == true) {
                  await _resetThemeLook(ref);
                }
              },
            ),
    );
  }
}

class _ThemeQuickGallery extends ConsumerWidget {
  const _ThemeQuickGallery();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final state = ref.watch(themeProvider);
    final current = state.activeThemeSpec;
    final choices = <ThemeSpec>[];
    for (final id in [ThemeRegistry.materialId, 'catppuccin-mocha', 'nord']) {
      final spec = ThemeRegistry.byId(id);
      if (!choices.any((choice) => choice.familyId == spec.familyId)) {
        choices.add(spec.familyId == current.familyId ? current : spec);
      }
    }
    return LayoutBuilder(
      builder: (context, constraints) {
        final width =
            (constraints.maxWidth - 12 * (choices.length - 1)) / choices.length;
        return Wrap(
          spacing: 12,
          runSpacing: 12,
          children: [
            for (final spec in choices)
              _ThemeCard(
                key: ValueKey('quick-theme-${spec.familyId}'),
                width: width,
                previewHeight: 56,
                name: _themeName(context, spec),
                scheme: _galleryScheme(
                  spec,
                  state,
                  Theme.of(context).brightness,
                ),
                shapes: (state.shapeOverride ?? spec.shape).shapes,
                style: spec.style,
                selected: spec.familyId == current.familyId,
                onTap: () {
                  if (spec.id == current.id) return;
                  ref.read(themeProvider.notifier).setSelectedTheme(spec.id);
                },
                onMore: () => _showThemeActions(context, ref, spec),
              ),
          ],
        );
      },
    );
  }
}

/// 主页面保留当前强调色和少量快捷色，完整色板与配色风格小样仍在详情页。
class _CompactThemeOptions extends ConsumerWidget {
  const _CompactThemeOptions();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final state = ref.watch(themeProvider);
    if (!state.activeThemeSpec.isGenerated) return const _FixedThemeOptions();
    final l10n = context.l10n;
    final notifier = ref.read(themeProvider.notifier);
    final isDynamic = state.useDynamicColor;
    final activePalette = !isDynamic
        ? AppPalettes.bySeed(state.seedColor)
        : null;
    final isCustom = !isDynamic && activePalette == null;

    final palettes = [...AppPalettes.builtins.take(4)];
    if (activePalette != null &&
        !palettes.any((p) => p.id == activePalette.id)) {
      palettes.add(activePalette);
    }

    Color color(Color seed) => SeedColorScheme.from(
      seedColor: seed,
      variant: state.schemeVariant,
      brightness: Theme.of(context).brightness,
    ).primary;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                l10n.themeGallery_accentColors,
                style: Theme.of(context).textTheme.titleSmall,
              ),
            ),
            TextButton.icon(
              onPressed: () =>
                  _openAppearanceSection(context, AppearanceSection.colors),
              icon: const Icon(Symbols.palette_rounded, size: 18),
              label: Text(l10n.appearance_schemeVariant),
            ),
          ],
        ),
        const SizedBox(height: 4),
        _AccentPanel(
          children: [
            _AccentDot(
              color: color(state.dynamicPrimary ?? state.seedColor),
              tooltip: l10n.appearance_modeAuto,
              systemBadge: true,
              selected: isDynamic,
              onTap: () => notifier.setUseDynamicColor(true),
            ),
            for (final palette in palettes)
              _AccentDot(
                color: color(palette.seedColor),
                tooltip: _paletteLabel(context, palette.id),
                selected: activePalette?.id == palette.id,
                onTap: () => notifier.setSeedColor(palette.seedColor),
              ),
            if (isCustom)
              _AccentDot(
                color: color(state.seedColor),
                tooltip: l10n.themeGallery_customAccent,
                selected: true,
                onTap: () {},
                onEdit: () => _editCustomColor(context, ref, state.seedColor),
                onDelete: () => notifier.removeCustomColor(state.seedColor),
              ),
            _AccentAddButton(
              tooltip: l10n.themeGallery_customAccent,
              onTap: () => _addCustomColor(context, ref),
            ),
          ],
        ),
      ],
    );
  }
}

Future<void> _addCustomColor(BuildContext context, WidgetRef ref) async {
  final color = await _showSeedColorPicker(context, ref);
  if (color == null || !context.mounted) return;
  final notifier = ref.read(themeProvider.notifier);
  await notifier.addCustomColor(color);
  await notifier.setSeedColor(color);
}

Future<void> _editCustomColor(
  BuildContext context,
  WidgetRef ref,
  Color from,
) async {
  final color = await _showSeedColorPicker(context, ref, initial: from);
  if (color == null || !context.mounted) return;
  final state = ref.read(themeProvider);
  final wasSelected =
      !state.useDynamicColor && state.seedColor.toARGB32() == from.toARGB32();
  final notifier = ref.read(themeProvider.notifier);
  await notifier.removeCustomColor(from);
  await notifier.addCustomColor(color);
  if (wasSelected) {
    await notifier.setSeedColor(color);
  }
}
