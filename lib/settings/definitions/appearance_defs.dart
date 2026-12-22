import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:app_icons/app_icons.dart';
import 'package:common_ui/common_ui.dart';
import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_displaymode/flutter_displaymode.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
// ignore: depend_on_referenced_packages
import 'package:flutter_riverpod/legacy.dart';
import 'package:image_picker/image_picker.dart';
import 'package:m3e_ui/m3e_ui.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../l10n/s.dart';
import '../../pages/topic_card_style_settings_page.dart';
import '../../providers/app_icon_provider.dart';
import '../../providers/preferences_provider.dart';
import '../../providers/theme_provider.dart';
import '../../services/data_management/cache_size_service.dart';
import '../../services/fonts/font_catalog.dart';
import '../../services/fonts/font_download_service.dart';
import '../../services/fonts/font_sources.dart';
import '../../services/toast_service.dart';
import '../../theme/app_background.dart';
import '../../theme/app_colors.dart' show AppHue;
import '../../theme/app_palettes.dart';
import '../../theme/color_contrast.dart';
import '../../theme/custom_themes.dart';
import '../../theme/seed_color_scheme.dart';
import '../../theme/shape_presets.dart';
import '../../theme/theme_preview_cache.dart';
import '../../theme/theme_registry.dart';
import '../../theme/theme_resolver.dart';
import '../../theme/theme_spec.dart';
import '../../theme/theme_style.dart';
import '../../utils/dialog_utils.dart';
import '../../widgets/common/app_background_layer.dart';
import '../../widgets/settings/settings_group_page.dart';
import '../settings_model.dart';

part 'appearance_custom_theme_editor.dart';
part 'appearance_font_section.dart';
part 'appearance_theme_section.dart';
part 'appearance_layout.dart';
part 'appearance_press_surface.dart';
part 'appearance_choice_card.dart';

String _uxText(
  BuildContext context,
  String snakeKey,
  String zhFallback,
  String enFallback,
) {
  final dynamic value = context.l10n['settings_export_ux.$snakeKey'];
  if (value is String && value.isNotEmpty) return value;
  return Localizations.localeOf(context).languageCode == 'en'
      ? enFallback
      : zhFallback;
}

/// 背景图与纸张纹理持久化管理（保持 `lib/main.dart` 零修改兼容）。
class AppBackgroundNotifier extends StateNotifier<AppBackground> {
  static const _pathKey = 'app_bg_image_path';
  static const _scrimLightKey = 'app_bg_scrim_light';
  static const _scrimDarkKey = 'app_bg_scrim_dark';
  static const _blurKey = 'app_bg_blur_sigma';

  final SharedPreferences _prefs;

  AppBackgroundNotifier(this._prefs) : super(_load(_prefs));

  static AppBackground _load(SharedPreferences prefs) {
    final path = prefs.getString(_pathKey);
    final validPath =
        path != null && path.isNotEmpty && File(path).existsSync() ? path : null;
    return AppBackground(
      imagePath: validPath,
      scrimLight:
          prefs.getDouble(_scrimLightKey) ?? AppBackground.defaultScrimLight,
      scrimDark:
          prefs.getDouble(_scrimDarkKey) ?? AppBackground.defaultScrimDark,
      blurSigma: prefs.getDouble(_blurKey) ?? 0,
    );
  }

  /// 将所选图片拷贝到应用私有目录 `backgrounds/` 下并持久化。
  Future<void> setImageFromFile(String sourcePath) async {
    final docs = await getApplicationDocumentsDirectory();
    final bgDir = Directory(p.join(docs.path, 'backgrounds'));
    if (!await bgDir.exists()) {
      await bgDir.create(recursive: true);
    }
    final ext = p.extension(sourcePath).isEmpty ? '.jpg' : p.extension(sourcePath);
    final dest = File(
      p.join(bgDir.path, 'bg_${DateTime.now().millisecondsSinceEpoch}$ext'),
    );
    await File(sourcePath).copy(dest.path);

    // 清理旧背景图
    final oldPath = state.imagePath;
    if (oldPath != null && oldPath != dest.path) {
      try {
        final oldFile = File(oldPath);
        if (await oldFile.exists()) await oldFile.delete();
      } catch (_) {}
    }

    state = AppBackground(
      imagePath: dest.path,
      scrimLight: state.scrimLight,
      scrimDark: state.scrimDark,
      blurSigma: state.blurSigma,
    );
    await _prefs.setString(_pathKey, dest.path);
  }

  Future<void> clearImage() async {
    final oldPath = state.imagePath;
    if (oldPath != null) {
      try {
        final oldFile = File(oldPath);
        if (await oldFile.exists()) await oldFile.delete();
      } catch (_) {}
    }
    state = AppBackground(
      imagePath: null,
      scrimLight: state.scrimLight,
      scrimDark: state.scrimDark,
      blurSigma: state.blurSigma,
    );
    await _prefs.remove(_pathKey);
  }

  Future<void> setScrimLight(double value) async {
    final clamped = value.clamp(0.0, 1.0).toDouble();
    state = state.copyWith(scrimLight: clamped);
    await _prefs.setDouble(_scrimLightKey, clamped);
  }

  Future<void> setScrimDark(double value) async {
    final clamped = value.clamp(0.0, 1.0).toDouble();
    state = state.copyWith(scrimDark: clamped);
    await _prefs.setDouble(_scrimDarkKey, clamped);
  }

  Future<void> setBlurSigma(double value) async {
    final clamped = value.clamp(0.0, AppBackground.maxBlurSigma).toDouble();
    state = state.copyWith(blurSigma: clamped);
    await _prefs.setDouble(_blurKey, clamped);
  }
}

final appBackgroundProvider =
    StateNotifierProvider<AppBackgroundNotifier, AppBackground>((ref) {
      final prefs = ref.watch(sharedPreferencesProvider);
      return AppBackgroundNotifier(prefs);
    });

class PaperTextureNotifier extends StateNotifier<bool> {
  static const _key = 'app_paper_texture_enabled';
  final SharedPreferences _prefs;

  PaperTextureNotifier(this._prefs) : super(_prefs.getBool(_key) ?? false);

  Future<void> setEnabled(bool enabled) async {
    state = enabled;
    await _prefs.setBool(_key, enabled);
  }
}

final paperTextureEnabledProvider =
    StateNotifierProvider<PaperTextureNotifier, bool>((ref) {
      final prefs = ref.watch(sharedPreferencesProvider);
      return PaperTextureNotifier(prefs);
    });

class _DisplayModeRefreshRateNotifier extends StateNotifier<int> {
  static const _key = 'pref_display_mode_refresh_rate';
  final SharedPreferences _prefs;

  _DisplayModeRefreshRateNotifier(this._prefs)
    : super(_prefs.getInt(_key) ?? 0);

  Future<void> setRate(int rate) async {
    state = rate;
    await _prefs.setInt(_key, rate);
  }
}

final _displayModeRefreshRateProvider =
    StateNotifierProvider<_DisplayModeRefreshRateNotifier, int>((ref) {
      final prefs = ref.watch(sharedPreferencesProvider);
      return _DisplayModeRefreshRateNotifier(prefs);
    });

/// 完整外观设置目录，供搜索索引、主页面和详情页面复用。
List<SettingsGroup> buildAppearanceSearchGroups(BuildContext context) {
  final l10n = context.l10n;
  final themeTitle = _uxText(
    context,
    'settings_export_ux_appearance_theme',
    '主题',
    'Theme',
  );
  return [
    // ── 主题模式 ───────────────────────────────────────────────────
    SettingsGroup(
      title: l10n.appearance_themeMode,
      icon: Symbols.brightness_6_rounded,
      wrapInCard: false,
      items: [
        CustomModel(
          id: 'themePreview',
          title: themeTitle,
          builder: (context, ref) => const _ThemeLivePreview(),
        ),
        CustomModel(
          id: 'themeMode',
          title: l10n.appearance_themeMode,
          builder: (context, ref) {
            final themeState = ref.watch(themeProvider);
            final currentMode = themeState.mode;
            final l10n = context.l10n;
            final activeSpec = themeState.activeThemeSpec;

            // 卡片预览实时反映主题与纯黑开关
            final preview = ThemeResolver.resolve(
              spec: activeSpec,
              accentId: themeState.themeAccents[activeSpec.familyId],
              mode: currentMode,
              black: themeState.pureBlack,
              seed: themeState.effectiveSeedColor,
              variant: themeState.schemeVariant,
            );
            final lightScheme = preview.light;
            final darkScheme = preview.dark;

            final modes = [
              (ThemeMode.system, l10n.appearance_modeAuto, null),
              (ThemeMode.light, l10n.appearance_modeLight, lightScheme),
              (ThemeMode.dark, l10n.appearance_modeDark, darkScheme),
            ];

            return Row(
              children: [
                for (int i = 0; i < modes.length; i++) ...[
                  if (i > 0) const SizedBox(width: 12),
                  Expanded(
                    child: _ThemeModeCard(
                      mode: modes[i].$1,
                      label: modes[i].$2,
                      previewScheme: modes[i].$3,
                      lightScheme: lightScheme,
                      darkScheme: darkScheme,
                      isSelected: modes[i].$1 == currentMode,
                      onTap: () => ref
                          .read(themeProvider.notifier)
                          .setThemeMode(modes[i].$1),
                    ),
                  ),
                ],
              ],
            );
          },
        ),
      ],
    ),

    // ── 主题 ───────────────────────────────────────────────────────
    SettingsGroup(
      title: themeTitle,
      icon: Symbols.color_lens_rounded,
      wrapInCard: false,
      items: [
        CustomModel(
          id: 'themeGallery',
          title: themeTitle,
          builder: (context, ref) => const _ThemeGallery(),
        ),
        CustomModel(
          id: 'themeOptions',
          title: l10n.themeGallery_accentColors,
          builder: (context, ref) => const Padding(
            padding: EdgeInsets.only(top: 16),
            child: _ThemeOptionsSection(),
          ),
        ),
      ],
    ),

    // ── 圆角风格 ───────────────────────────────────────────────────
    SettingsGroup(
      title: l10n.themeGallery_shapePreset,
      icon: Symbols.rounded_corner_rounded,
      wrapInCard: false,
      items: [
        CustomModel(
          id: 'shapePreset',
          title: l10n.themeGallery_shapePreset,
          builder: (context, ref) => const _ShapeSelector(),
        ),
      ],
    ),

    // ── 表面质感 ───────────────────────────────────────────────────
    SettingsGroup(
      title: _uxText(
        context,
        'settings_export_ux_appearance_surface_style',
        '表面质感',
        'Surface style',
      ),
      icon: Symbols.contrast_rounded,
      items: [
        SwitchModel(
          id: 'pureBlack',
          title: l10n.themeGallery_pureBlack,
          subtitle: l10n.themeGallery_pureBlackDesc,
          icon: Symbols.dark_mode_rounded,
          enabledWhen: (ref) =>
              ref.watch(themeProvider).activeThemeSpec.supportsPureBlack,
          getValue: (ref) => ref.watch(themeProvider).pureBlack,
          onChanged: (ref, v) =>
              ref.read(themeProvider.notifier).setPureBlack(v),
        ),
        SwitchModel(
          id: 'neutralSurface',
          title: l10n.themeGallery_neutralSurface,
          subtitle: l10n.themeGallery_neutralSurfaceDesc,
          icon: Symbols.grain_rounded,
          enabledWhen: (ref) =>
              ref.watch(themeProvider).activeThemeSpec.isGenerated,
          getValue: (ref) => ref.watch(themeProvider).neutralSurface,
          onChanged: (ref, v) =>
              ref.read(themeProvider.notifier).setNeutralSurface(v),
        ),
      ],
    ),

    // ── 自定义背景 ──────────────────────────────────────────────────
    SettingsGroup(
      title: _uxText(
        context,
        'settings_export_ux_appearance_custom_background',
        '自定义背景',
        'Custom background',
      ),
      icon: Symbols.wallpaper_rounded,
      wrapInCard: false,
      items: [
        CustomModel(
          id: 'customBackground',
          title: _uxText(
            context,
            'settings_export_ux_appearance_custom_background',
            '自定义背景',
            'Custom background',
          ),
          builder: (context, ref) => const BackgroundSection(),
        ),
      ],
    ),

    // ── 纸张纹理 ────────────────────────────────────────────────────
    SettingsGroup(
      title: l10n.settingsExportUx_paperTexture,
      icon: Symbols.texture_rounded,
      items: [
        SwitchModel(
          id: 'paperTexture',
          title: l10n.settingsExportUx_paperTexture,
          subtitle: l10n.settingsExportUx_paperTextureDesc,
          icon: Symbols.texture_rounded,
          getValue: (ref) => ref.watch(paperTextureEnabledProvider),
          onChanged: (ref, v) =>
              ref.read(paperTextureEnabledProvider.notifier).setEnabled(v),
        ),
      ],
    ),

    // ── 应用图标（仅 iOS/Android）────────────────────────────────
    SettingsGroup(
      title: l10n.appearance_appIcon,
      icon: Symbols.app_shortcut_rounded,
      wrapInCard: false,
      items: [
        PlatformConditionalModel(
          condition: () => !kIsWeb && (Platform.isIOS || Platform.isAndroid),
          inner: CustomModel(
            id: 'appIcon',
            title: l10n.appearance_appIcon,
            builder: (context, ref) {
              final iconState = ref.watch(appIconProvider);
              final theme = Theme.of(context);
              final isDark = theme.brightness == Brightness.dark;
              final l10n = context.l10n;

              final options = [
                (
                  AppIconStyle.classic,
                  l10n.appearance_iconClassic,
                  isDark
                      ? 'assets/images/icon_default_dark_preview.png'
                      : 'assets/images/icon_default_preview.png',
                ),
                (
                  AppIconStyle.modern,
                  l10n.appearance_iconModern,
                  isDark
                      ? 'assets/images/icon_modern_preview.png'
                      : 'assets/images/icon_modern_light_preview.png',
                ),
              ];

              // 沿用主题模式的三列宽度，两个图标选项靠左排列。
              return LayoutBuilder(
                builder: (context, constraints) {
                  final width = (constraints.maxWidth - 24) / 3;
                  return Row(
                    children: [
                      for (int i = 0; i < options.length; i++) ...[
                        if (i > 0) const SizedBox(width: 12),
                        SizedBox(
                          width: width,
                          child: _AppIconCard(
                            label: options[i].$2,
                            assetPath: options[i].$3,
                            isSelected: iconState.currentStyle == options[i].$1,
                            isChanging: iconState.isChanging,
                            onTap: () async {
                              final success = await ref
                                  .read(appIconProvider.notifier)
                                  .setIconStyle(options[i].$1);
                              if (!success) {
                                ToastService.showError(
                                  l10n.appearance_switchIconFailed,
                                );
                              }
                            },
                          ),
                        ),
                      ],
                    ],
                  );
                },
              );
            },
          ),
        ),
      ],
    ),

    // ── 字体 ──────────────────────────────────────────────────────
    SettingsGroup(
      title: l10n.appearance_font,
      icon: Symbols.font_download_rounded,
      items: [
        CustomModel(
          id: 'fontBody',
          title: l10n.settingsExportUx_fontBodySlot,
          builder: (context, ref) => const _FontSlotSection(FontSlot.body),
        ),
        CustomModel(
          id: 'fontMono',
          title: l10n.settingsExportUx_fontMonoSlot,
          builder: (context, ref) => const _FontSlotSection(FontSlot.mono),
        ),
        CustomModel(
          id: 'fontSource',
          title: l10n.settingsExportUx_fontMirrorSource,
          builder: (context, ref) => const _FontSourceTile(),
        ),
      ],
    ),

    // ── 屏幕帧率（仅 Android）──────────────────────────────────────
    SettingsGroup(
      title: _uxText(
        context,
        'settings_export_ux_appearance_display_mode',
        '屏幕帧率',
        'Display refresh rate',
      ),
      icon: Symbols.monitor_rounded,
      items: [
        PlatformConditionalModel(
          condition: () => !kIsWeb && Platform.isAndroid,
          inner: ActionModel(
            id: 'displayMode',
            title: _uxText(
              context,
              'settings_export_ux_appearance_display_mode',
              '屏幕帧率',
              'Display refresh rate',
            ),
            icon: Symbols.monitor_heart_rounded,
            getDynamicSubtitle: (ref) {
              final rate = ref.watch(_displayModeRefreshRateProvider);
              return rate == 0
                  ? _uxText(
                      context,
                      'settings_export_ux_appearance_display_mode_auto',
                      '自动',
                      'Auto',
                    )
                  : '${rate}Hz';
            },
            onTap: (context, ref) => _showDisplayModeSheet(context, ref),
          ),
        ),
      ],
    ),

    // ── 卡片样式 ──────────────────────────────────────────────────
    SettingsGroup(
      title: _uxText(
        context,
        'settings_export_ux_appearance_card_style_group',
        '卡片样式',
        'Card styles',
      ),
      icon: Symbols.style_rounded,
      items: [
        ActionModel(
          id: 'topicCardStyle',
          title: _uxText(
            context,
            'settings_export_ux_topic_card_style_title',
            '话题卡片样式',
            'Topic card style',
          ),
          subtitle: _uxText(
            context,
            'settings_export_ux_topic_card_style_desc',
            '自定义卡片显示的信息与布局',
            'Customize card info fields and layout',
          ),
          icon: Symbols.view_agenda_rounded,
          onTap: (context, ref) => Navigator.push(
            context,
            InteractionPageRoute(
              builder: (_) => const TopicCardStyleSettingsPage(),
            ),
          ),
        ),
      ],
    ),

    // ── 转场与手势 ──────────────────────────────────────────────────
    SettingsGroup(
      title: l10n.shellMotionUx_motion,
      icon: Symbols.swipe_right_rounded,
      items: [
        ActionModel(
          id: 'pageTransition',
          title: l10n.shellMotionUx_pageTransition,
          subtitle: l10n.shellMotionUx_pageTransitionDesc,
          icon: Symbols.animation_rounded,
          getDynamicSubtitle: (ref) => _pageTransitionLabel(
            context.l10n,
            ref.watch(preferencesProvider).pageTransitionStyle,
          ),
          onTap: (context, ref) => _showPageTransitionDialog(context, ref),
        ),
        PlatformConditionalModel(
          condition: () => !kIsWeb && Platform.isAndroid,
          inner: ActionModel(
            id: 'predictiveBackMode',
            title: l10n.shellMotionUx_predictiveBack,
            subtitle: l10n.shellMotionUx_predictiveBackDesc,
            icon: Symbols.arrow_back_ios_new_rounded,
            getDynamicSubtitle: (ref) => _predictiveBackModeLabel(
              context.l10n,
              ref.watch(preferencesProvider).predictiveBackMode,
            ),
            onTap: (context, ref) =>
                _showPredictiveBackModeDialog(context, ref),
          ),
        ),
        PlatformConditionalModel(
          condition: () => !kIsWeb && (Platform.isIOS || Platform.isAndroid),
          inner: SwitchModel(
            id: 'fullscreenSwipeBack',
            title: l10n.shellMotionUx_fullscreenSwipeBack,
            subtitle: l10n.shellMotionUx_fullscreenSwipeBackDesc,
            icon: Symbols.swipe_right_rounded,
            getValue: (ref) =>
                ref.watch(preferencesProvider).fullscreenSwipeBack,
            onChanged: (ref, v) => ref
                .read(preferencesProvider.notifier)
                .setFullscreenSwipeBack(v),
          ),
        ),
      ],
    ),

    // ── M3E 风格 ─────────────────────────────────────────────────
    SettingsGroup(
      title: l10n.themeGallery_m3eEnabled,
      icon: Symbols.animation_rounded,
      items: [
        SwitchModel(
          id: 'm3eStyle',
          title: l10n.themeGallery_m3eEnabled,
          subtitle: l10n.themeGallery_m3eEnabledDesc,
          icon: Symbols.animation_rounded,
          getValue: (ref) => ref.watch(themeProvider).m3eEnabled,
          onChanged: (ref, v) =>
              ref.read(themeProvider.notifier).setM3eEnabled(v),
        ),
      ],
    ),

    // ── 玻璃组件 ──────────────────────────────────────────────────
    SettingsGroup(
      title: l10n.shellMotionUx_glass,
      icon: Symbols.blur_on_rounded,
      items: [
        SwitchModel(
          id: 'glassEnabled',
          title: l10n.shellMotionUx_glassEnabled,
          subtitle: l10n.shellMotionUx_glassScope,
          icon: Symbols.blur_on_rounded,
          getValue: (ref) => ref.watch(preferencesProvider).glassEnabled,
          onChanged: (ref, value) =>
              ref.read(preferencesProvider.notifier).setGlassEnabled(value),
        ),
        CustomModel(
          id: 'glassEffectLevel',
          title: l10n.shellMotionUx_glassEffectLevel,
          subtitle: l10n.shellMotionUx_glassAutoDesc,
          builder: (context, ref) {
            final preferences = ref.watch(preferencesProvider);
            final l10n = context.l10n;
            final theme = Theme.of(context);
            final options = [
              (
                GlassEffectLevel.auto,
                l10n.shellMotionUx_glassAuto,
                l10n.shellMotionUx_glassAutoDesc,
              ),
              (
                GlassEffectLevel.basic,
                l10n.shellMotionUx_glassBasic,
                l10n.shellMotionUx_glassBasicDesc,
              ),
              (
                GlassEffectLevel.full,
                l10n.shellMotionUx_glassFull,
                l10n.shellMotionUx_glassFullDesc,
              ),
            ];

            return Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 16, 16, 4),
                  child: Text(
                    l10n.shellMotionUx_glassEffectLevel,
                    style: theme.textTheme.titleSmall,
                  ),
                ),
                RadioGroup<GlassEffectLevel>(
                  groupValue: preferences.glassEffectLevel,
                  onChanged: (value) {
                    if (value == null || !preferences.glassEnabled) return;
                    ref
                        .read(preferencesProvider.notifier)
                        .setGlassEffectLevel(value);
                  },
                  child: Column(
                    children: [
                      for (final (level, title, description) in options)
                        RadioListTile<GlassEffectLevel>(
                          value: level,
                          title: Text(title),
                          subtitle: Text(description),
                          enabled: preferences.glassEnabled,
                        ),
                    ],
                  ),
                ),
                if (!GlassSurface.opticalEdgeAvailable)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
                    child: Text(
                      l10n.shellMotionUx_glassUnsupported,
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: theme.colorScheme.onSurfaceVariant,
                      ),
                    ),
                  ),
              ],
            );
          },
        ),
      ],
    ),

    // ── 对话框模糊 ──────────────────────────────────────────────────
    SettingsGroup(
      title: l10n.appearance_dialogBlur,
      icon: Symbols.blur_on_rounded,
      items: [
        SwitchModel(
          id: 'dialogBlur',
          title: l10n.appearance_dialogBlur,
          subtitle: l10n.appearance_dialogBlurDesc,
          icon: Symbols.blur_on_rounded,
          getValue: (ref) => ref.watch(preferencesProvider).dialogBlur,
          onChanged: (ref, v) =>
              ref.read(preferencesProvider.notifier).setDialogBlur(v),
        ),
      ],
    ),
  ];
}

// ── 转场与预测式返回辅助函数 ──────────────────────────────────────

String _pageTransitionLabel(
  AppLocalizations l10n,
  PageTransitionStyle style,
) => switch (style) {
  PageTransitionStyle.slideParallax =>
    l10n.shellMotionUx_pageTransitionSlideParallax,
  PageTransitionStyle.depthCard => l10n.shellMotionUx_pageTransitionDepthCard,
  PageTransitionStyle.coverSlide => l10n.shellMotionUx_pageTransitionCoverSlide,
  PageTransitionStyle.zoomFade => l10n.shellMotionUx_pageTransitionZoomFade,
  PageTransitionStyle.none => l10n.shellMotionUx_pageTransitionNone,
};

String _pageTransitionDesc(
  AppLocalizations l10n,
  PageTransitionStyle style,
) => switch (style) {
  PageTransitionStyle.slideParallax =>
    l10n.shellMotionUx_pageTransitionSlideParallaxDesc,
  PageTransitionStyle.depthCard =>
    l10n.shellMotionUx_pageTransitionDepthCardDesc,
  PageTransitionStyle.coverSlide =>
    l10n.shellMotionUx_pageTransitionCoverSlideDesc,
  PageTransitionStyle.zoomFade => l10n.shellMotionUx_pageTransitionZoomFadeDesc,
  PageTransitionStyle.none => l10n.shellMotionUx_pageTransitionNoneDesc,
};

String _predictiveBackModeLabel(
  AppLocalizations l10n,
  PredictiveBackMode mode,
) => switch (mode) {
  PredictiveBackMode.nativeCard => l10n.shellMotionUx_predictiveBackNativeCard,
  PredictiveBackMode.followTransition =>
    l10n.shellMotionUx_predictiveBackFollowTransition,
  PredictiveBackMode.off => l10n.shellMotionUx_predictiveBackOff,
};

String _predictiveBackModeDesc(
  AppLocalizations l10n,
  PredictiveBackMode mode,
) => switch (mode) {
  PredictiveBackMode.nativeCard =>
    l10n.shellMotionUx_predictiveBackNativeCardDesc,
  PredictiveBackMode.followTransition =>
    l10n.shellMotionUx_predictiveBackFollowTransitionDesc,
  PredictiveBackMode.off => l10n.shellMotionUx_predictiveBackOffDesc,
};

Future<void> _showPageTransitionDialog(
  BuildContext context,
  WidgetRef ref,
) async {
  final current = ref.read(preferencesProvider).pageTransitionStyle;
  final l10n = context.l10n;
  final selected = await showAppDialog<PageTransitionStyle>(
    context: context,
    builder: (ctx) => SimpleDialog(
      title: Text(l10n.shellMotionUx_pageTransition),
      children: [
        for (final option in PageTransitionStyle.values)
          ListTile(
            title: Text(_pageTransitionLabel(l10n, option)),
            subtitle: Text(_pageTransitionDesc(l10n, option)),
            trailing: option == current
                ? Icon(Symbols.check_rounded, color: ctx.emphasis.accent)
                : null,
            onTap: () => Navigator.pop(ctx, option),
          ),
      ],
    ),
  );
  if (selected != null && context.mounted) {
    await ref
        .read(preferencesProvider.notifier)
        .setPageTransitionStyle(selected);
  }
}

Future<void> _showPredictiveBackModeDialog(
  BuildContext context,
  WidgetRef ref,
) async {
  final current = ref.read(preferencesProvider).predictiveBackMode;
  final l10n = context.l10n;
  final selected = await showAppDialog<PredictiveBackMode>(
    context: context,
    builder: (ctx) => SimpleDialog(
      title: Text(l10n.shellMotionUx_predictiveBack),
      children: [
        for (final option in PredictiveBackMode.values)
          ListTile(
            title: Text(_predictiveBackModeLabel(l10n, option)),
            subtitle: Text(_predictiveBackModeDesc(l10n, option)),
            trailing: option == current
                ? Icon(Symbols.check_rounded, color: ctx.emphasis.accent)
                : null,
            onTap: () => Navigator.pop(ctx, option),
          ),
      ],
    ),
  );
  if (selected != null && context.mounted) {
    await ref
        .read(preferencesProvider.notifier)
        .setPredictiveBackMode(selected);
  }
}

// ── 屏幕帧率选择器（仅 Android）────────────────────────────────

Future<void> _showDisplayModeSheet(BuildContext context, WidgetRef ref) async {
  await showAppBottomSheet<void>(
    context: context,
    showDragHandle: true,
    isScrollControlled: true,
    builder: (sheetContext) => const _DisplayModeSheetBody(),
  );
}

class _DisplayModeSheetBody extends ConsumerStatefulWidget {
  const _DisplayModeSheetBody();

  @override
  ConsumerState<_DisplayModeSheetBody> createState() =>
      _DisplayModeSheetBodyState();
}

class _DisplayModeSheetBodyState extends ConsumerState<_DisplayModeSheetBody> {
  late Future<_DisplayModeData> _future;

  @override
  void initState() {
    super.initState();
    _future = _load();
  }

  Future<_DisplayModeData> _load() async {
    final modes = await FlutterDisplayMode.supported;
    final active = await FlutterDisplayMode.active;
    return _DisplayModeData(modes: modes, active: active);
  }

  Future<void> _apply(
    int rate,
    List<DisplayMode> modes,
    DisplayMode active,
  ) async {
    await ref.read(_displayModeRefreshRateProvider.notifier).setRate(rate);
    try {
      if (rate == 0) {
        await FlutterDisplayMode.setPreferredMode(DisplayMode.auto);
      } else {
        final matches = modes
            .where((m) => m.refreshRate.round() == rate)
            .toList();
        if (matches.isNotEmpty) {
          final picked = matches.firstWhere(
            (m) => m.width == active.width && m.height == active.height,
            orElse: () => matches.first,
          );
          await FlutterDisplayMode.setPreferredMode(picked);
        }
      }
    } catch (e) {
      debugPrint('[DisplayMode] 切换刷新率失败: $e');
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final theme = Theme.of(context);

    return SafeArea(
      child: FutureBuilder<_DisplayModeData>(
        future: _future,
        builder: (context, snapshot) {
          if (snapshot.connectionState != ConnectionState.done) {
            return const SizedBox(
              height: 200,
              child: Center(child: LoadingSpinner()),
            );
          }
          if (snapshot.hasError || snapshot.data == null) {
            return Padding(
              padding: const EdgeInsets.all(24),
              child: Text(
                snapshot.error?.toString() ?? 'unknown error',
                style: theme.textTheme.bodyMedium,
              ),
            );
          }

          final data = snapshot.data!;
          final currentRate = ref.watch(_displayModeRefreshRateProvider);

          final uniqueRates = <int>{};
          for (final m in data.modes) {
            final rate = m.refreshRate.round();
            if (rate > 0) uniqueRates.add(rate);
          }
          final sortedRates = uniqueRates.toList()
            ..sort((a, b) => b.compareTo(a));

          final activeRate = data.active.refreshRate.round();

          return Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 4, 20, 12),
                child: Text(
                  _uxText(
                    context,
                    'settings_export_ux_appearance_display_mode',
                    '屏幕帧率',
                    'Display refresh rate',
                  ),
                  style: theme.textTheme.titleMedium,
                ),
              ),
              ConstrainedBox(
                constraints: BoxConstraints(
                  maxHeight: MediaQuery.of(context).size.height * 0.5,
                ),
                child: SingleChildScrollView(
                  child: RadioGroup<int>(
                    groupValue: currentRate,
                    onChanged: (value) async {
                      if (value == null) return;
                      await _apply(value, data.modes, data.active);
                    },
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        RadioListTile<int>(
                          value: 0,
                          title: Text(
                            _uxText(
                              context,
                              'settings_export_ux_appearance_display_mode_auto',
                              '自动',
                              'Auto',
                            ),
                          ),
                        ),
                        for (final rate in sortedRates)
                          RadioListTile<int>(
                            value: rate,
                            title: Text(
                              rate == activeRate
                                  ? '${rate}Hz  ·  [${l10n.appearance_languageSystem}]'
                                  : '${rate}Hz',
                            ),
                          ),
                      ],
                    ),
                  ),
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 8, 20, 12),
                child: Text(
                  _uxText(
                    context,
                    'settings_export_ux_appearance_display_mode_restart_hint',
                    '部分设备需重启应用后生效',
                    'May require app restart on some devices',
                  ),
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: theme.colorScheme.outline,
                  ),
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}

class _DisplayModeData {
  final List<DisplayMode> modes;
  final DisplayMode active;

  _DisplayModeData({required this.modes, required this.active});
}

// ── 应用图标选择卡片 ─────────────────────────────────────────────

/// 图标设计稿背景：细网格 + 中心十字线 + keyline 参考形状（圆 / 圆角方），
/// 模拟 icon 设计工具的规格线稿。
class _IconKeylinePainter extends CustomPainter {
  final Color backgroundColor;
  final Color gridColor;
  final Color accentColor;

  _IconKeylinePainter({
    required this.backgroundColor,
    required this.gridColor,
    required this.accentColor,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint();

    // 底色
    paint.color = backgroundColor;
    canvas.drawRect(Offset.zero & size, paint);

    final center = Offset(size.width / 2, size.height / 2);

    // ── 细网格 ──
    paint
      ..color = gridColor.withValues(alpha: 0.08)
      ..strokeWidth = 0.5
      ..style = PaintingStyle.stroke;
    const step = 8.0;
    for (double x = center.dx % step; x < size.width; x += step) {
      canvas.drawLine(Offset(x, 0), Offset(x, size.height), paint);
    }
    for (double y = center.dy % step; y < size.height; y += step) {
      canvas.drawLine(Offset(0, y), Offset(size.width, y), paint);
    }

    // ── 中心十字线 ──
    paint.color = accentColor.withValues(alpha: 0.25);
    canvas.drawLine(
      Offset(center.dx, 0),
      Offset(center.dx, size.height),
      paint,
    );
    canvas.drawLine(Offset(0, center.dy), Offset(size.width, center.dy), paint);

    // ── keyline 参考形状（略大于图标，露出图标四周）──
    paint
      ..color = accentColor.withValues(alpha: 0.35)
      ..strokeWidth = 1;
    canvas.drawCircle(center, 27, paint);
    canvas.drawRSuperellipse(
      RSuperellipse.fromRectAndRadius(
        Rect.fromCenter(center: center, width: 54, height: 54),
        UiShapes.current.radius(12),
      ),
      paint,
    );

    // ── 四角对角短线 ──
    paint.color = accentColor.withValues(alpha: 0.2);
    const d = 19.0;
    const len = 6.0;
    for (final (sx, sy) in [(-1, -1), (1, -1), (-1, 1), (1, 1)]) {
      final from = center + Offset(sx * d, sy * d);
      final to = center + Offset(sx * (d + len), sy * (d + len));
      canvas.drawLine(from, to, paint);
    }
  }

  @override
  bool shouldRepaint(covariant _IconKeylinePainter oldDelegate) {
    return oldDelegate.backgroundColor != backgroundColor ||
        oldDelegate.gridColor != gridColor ||
        oldDelegate.accentColor != accentColor;
  }
}

/// 复用统一选择卡，保留网格线稿和完整的启动器图标预览。
class _AppIconCard extends StatelessWidget {
  final String label;
  final String assetPath;
  final bool isSelected;
  final bool isChanging;
  final FutureOr<void> Function() onTap;

  const _AppIconCard({
    required this.label,
    required this.assetPath,
    required this.isSelected,
    required this.isChanging,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;

    return _AppearanceChoiceCard(
      label: label,
      selected: isSelected,
      onTap: isChanging ? null : onTap,
      preview: ClipRSuperellipse(
        borderRadius: context.shapes.borderRadius(10),
        child: SizedBox(
          height: 80,
          child: Stack(
            fit: StackFit.expand,
            children: [
              CustomPaint(
                painter: _IconKeylinePainter(
                  backgroundColor: cs.surfaceContainerHighest.withValues(
                    alpha: 0.35,
                  ),
                  gridColor: cs.outline,
                  accentColor: isSelected ? cs.primary : cs.outline,
                ),
              ),
              Center(
                child: ClipOval(
                  child: Image.asset(
                    assetPath,
                    width: 52,
                    height: 52,
                    fit: BoxFit.contain,
                  ),
                ),
              ),
              if (isChanging && isSelected)
                Container(
                  color: Colors.black26,
                  child: const Center(
                    child: LoadingSpinner(size: 24, color: Colors.white),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

// ══════════════════════════════════════════════════════════════════
// 主题模式卡片（浅色/深色/跟随系统）
// ══════════════════════════════════════════════════════════════════

class _ThemeModeCard extends StatelessWidget {
  final ThemeMode mode;
  final String label;
  final ColorScheme? previewScheme;
  final ColorScheme lightScheme;
  final ColorScheme darkScheme;
  final bool isSelected;
  final VoidCallback onTap;

  const _ThemeModeCard({
    required this.mode,
    required this.label,
    required this.previewScheme,
    required this.lightScheme,
    required this.darkScheme,
    required this.isSelected,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) => _AppearanceChoiceCard(
    label: label,
    labelIcon: switch (mode) {
      ThemeMode.system => Symbols.auto_mode_rounded,
      ThemeMode.light => Symbols.light_mode_rounded,
      ThemeMode.dark => Symbols.dark_mode_rounded,
    },
    preview: _buildPreview(),
    selected: isSelected,
    onTap: onTap,
  );

  Widget _buildPreview() {
    if (mode == ThemeMode.system) {
      return ClipRSuperellipse(
        borderRadius: UiShapes.current.borderRadius(10),
        child: SizedBox(
          height: 56,
          child: CustomPaint(
            painter: _SplitThemePreviewPainter(
              lightScheme: lightScheme,
              darkScheme: darkScheme,
            ),
            size: Size.infinite,
          ),
        ),
      );
    }

    return ClipRSuperellipse(
      borderRadius: UiShapes.current.borderRadius(10),
      child: SizedBox(height: 56, child: _buildMiniScreen(previewScheme!)),
    );
  }

  Widget _buildMiniScreen(ColorScheme scheme) {
    return Container(
      color: scheme.surface,
      padding: const EdgeInsets.all(4),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            height: 10,
            decoration: ShapeDecoration(
              color: scheme.surfaceContainerHighest,
              shape: RoundedSuperellipseBorder(
                borderRadius: UiShapes.current.borderRadius(3),
              ),
            ),
            child: Row(
              children: [
                const SizedBox(width: 3),
                Container(
                  width: 16,
                  height: 5,
                  decoration: ShapeDecoration(
                    color: scheme.onSurface.withValues(alpha: 0.6),
                    shape: RoundedSuperellipseBorder(
                      borderRadius: UiShapes.current.borderRadius(2),
                    ),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 3),
          _buildContentLine(scheme, 0.7),
          const SizedBox(height: 2),
          _buildContentLine(scheme, 0.5),
          const Spacer(),
          Align(
            alignment: Alignment.centerRight,
            child: Container(
              width: 14,
              height: 6,
              decoration: ShapeDecoration(
                color: scheme.primary,
                shape: RoundedSuperellipseBorder(
                  borderRadius: UiShapes.current.borderRadius(3),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  static Widget _buildContentLine(ColorScheme scheme, double widthFactor) {
    return FractionallySizedBox(
      widthFactor: widthFactor,
      child: Container(
        height: 4,
        decoration: ShapeDecoration(
          color: scheme.onSurface.withValues(alpha: 0.15),
          shape: RoundedSuperellipseBorder(
            borderRadius: UiShapes.current.borderRadius(2),
          ),
        ),
      ),
    );
  }
}

/// 跟随系统预览：同一个屏幕背景，左半亮色右半暗色，
/// UI 元素在分界线处自然切换颜色。
class _SplitThemePreviewPainter extends CustomPainter {
  final ColorScheme lightScheme;
  final ColorScheme darkScheme;

  _SplitThemePreviewPainter({
    required this.lightScheme,
    required this.darkScheme,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final midX = size.width / 2;
    final paint = Paint();

    paint.color = lightScheme.surface;
    canvas.drawRect(Rect.fromLTRB(0, 0, midX, size.height), paint);
    paint.color = darkScheme.surface;
    canvas.drawRect(Rect.fromLTRB(midX, 0, size.width, size.height), paint);

    const pad = 4.0;

    _drawSplitRRect(
      canvas,
      size,
      rect: Rect.fromLTWH(pad, pad, size.width - pad * 2, 10),
      radius: 3,
      lightColor: lightScheme.surfaceContainerHighest,
      darkColor: darkScheme.surfaceContainerHighest,
    );

    _drawSplitRRect(
      canvas,
      size,
      rect: Rect.fromLTWH(pad + 3, pad + 2.5, 16, 5),
      radius: 2,
      lightColor: lightScheme.onSurface.withValues(alpha: 0.6),
      darkColor: darkScheme.onSurface.withValues(alpha: 0.6),
    );

    const y1 = pad + 13.0;
    _drawSplitRRect(
      canvas,
      size,
      rect: Rect.fromLTWH(pad, y1, (size.width - pad * 2) * 0.7, 4),
      radius: 2,
      lightColor: lightScheme.onSurface.withValues(alpha: 0.15),
      darkColor: darkScheme.onSurface.withValues(alpha: 0.15),
    );

    const y2 = y1 + 6;
    _drawSplitRRect(
      canvas,
      size,
      rect: Rect.fromLTWH(pad, y2, (size.width - pad * 2) * 0.5, 4),
      radius: 2,
      lightColor: lightScheme.onSurface.withValues(alpha: 0.15),
      darkColor: darkScheme.onSurface.withValues(alpha: 0.15),
    );

    const btnW = 14.0;
    const btnH = 6.0;
    final btnY = size.height - pad - btnH;
    _drawSplitRRect(
      canvas,
      size,
      rect: Rect.fromLTWH(size.width - pad - btnW, btnY, btnW, btnH),
      radius: 3,
      lightColor: lightScheme.primary,
      darkColor: darkScheme.primary,
    );

    paint
      ..color = lightScheme.outline.withValues(alpha: 0.1)
      ..strokeWidth = 0.5;
    canvas.drawLine(Offset(midX, 0), Offset(midX, size.height), paint);
  }

  void _drawSplitRRect(
    Canvas canvas,
    Size size, {
    required Rect rect,
    required double radius,
    required Color lightColor,
    required Color darkColor,
  }) {
    final midX = size.width / 2;
    final rrect = RSuperellipse.fromRectAndRadius(
      rect,
      Radius.circular(radius),
    );
    final paint = Paint();

    canvas.save();
    canvas.clipRect(Rect.fromLTRB(0, 0, midX, size.height));
    paint.color = lightColor;
    canvas.drawRSuperellipse(rrect, paint);
    canvas.restore();

    canvas.save();
    canvas.clipRect(Rect.fromLTRB(midX, 0, size.width, size.height));
    paint.color = darkColor;
    canvas.drawRSuperellipse(rrect, paint);
    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant _SplitThemePreviewPainter oldDelegate) {
    return oldDelegate.lightScheme != lightScheme ||
        oldDelegate.darkScheme != darkScheme;
  }
}

// ══════════════════════════════════════════════════════════════════
// 自定义背景：背景图开关 + 背景图/遮罩/实时模糊控制
// ══════════════════════════════════════════════════════════════════

@visibleForTesting
class BackgroundSection extends ConsumerStatefulWidget {
  const BackgroundSection({
    super.key,
    this.fileExistsChecker,
    this.importFromGallery,
  });

  @visibleForTesting
  final Future<bool> Function(String path)? fileExistsChecker;

  @visibleForTesting
  final Future<String?> Function()? importFromGallery;

  @override
  ConsumerState<BackgroundSection> createState() => _BackgroundSectionState();
}

class _BackgroundSectionState extends ConsumerState<BackgroundSection> {
  bool _changing = false;

  Future<String?> _pickFromGallery() async {
    if (widget.importFromGallery != null) {
      return widget.importFromGallery!();
    }
    try {
      final picked = await ImagePicker().pickImage(source: ImageSource.gallery);
      return picked?.path;
    } catch (e) {
      ToastService.showError(e.toString());
      return null;
    }
  }

  Future<void> _onTransparentChanged(bool value) async {
    if (_changing) return;
    setState(() => _changing = true);
    try {
      final notifier = ref.read(appBackgroundProvider.notifier);
      if (!value) {
        AppBackgroundLayer.clearCache();
        await notifier.clearImage();
        return;
      }
      final path = await _pickFromGallery();
      if (path == null || !mounted) return;
      AppBackgroundLayer.clearCache();
      await notifier.setImageFromFile(path);
    } finally {
      if (mounted) setState(() => _changing = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final bg = ref.watch(appBackgroundProvider);
    final enabled = bg.hasImage;

    return Material(
      color: cs.surfaceContainerLow,
      clipBehavior: Clip.antiAlias,
      shape: RoundedSuperellipseBorder(
        borderRadius: context.shapes.borderRadius(16),
      ),
      child: Column(
        children: [
          M3eSwitchListTile(
            secondary: Icon(
              Symbols.wallpaper_rounded,
              color: enabled ? context.emphasis.selected : cs.onSurfaceVariant,
            ),
            title: Text(
              _uxText(
                context,
                'settings_export_ux_appearance_show_background',
                '显示背景图',
                'Show background image',
              ),
            ),
            subtitle: Text(
              _uxText(
                context,
                'settings_export_ux_appearance_show_background_desc',
                '背景图显示在话题列表和正文下方，可调整遮罩与模糊以保证阅读清晰',
                'Show the background image beneath topic lists and posts. Adjust the overlay and blur for comfortable reading',
              ),
            ),
            value: enabled,
            onChanged: _changing
                ? null
                : (v) {
                    HapticFeedback.selectionClick();
                    _onTransparentChanged(v);
                  },
          ),
          if (enabled)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
              child: _BackgroundControls(
                fileExistsChecker: widget.fileExistsChecker,
                importFromGallery: _pickFromGallery,
              ),
            ),
        ],
      ),
    );
  }
}

/// 透明模式的背景控制：换图、遮罩透明度（明暗分开记忆 + 实时预览）、背景模糊（拖动实时预览 + 松手防抖烘焙）。
class _BackgroundControls extends ConsumerStatefulWidget {
  const _BackgroundControls({
    this.fileExistsChecker,
    required this.importFromGallery,
  });

  final Future<bool> Function(String path)? fileExistsChecker;
  final Future<String?> Function() importFromGallery;

  @override
  ConsumerState<_BackgroundControls> createState() =>
      _BackgroundControlsState();
}

class _BackgroundControlsState extends ConsumerState<_BackgroundControls> {
  Timer? _blurReleaseDebounce;
  Timer? _blurTapCommitDebounce;
  Timer? _scrimTapDebounce;
  bool _isDraggingBlur = false;
  bool _isDraggingScrim = false;
  double? _draggingBlurSigma;
  double? _draggingScrim;

  @override
  void dispose() {
    _blurReleaseDebounce?.cancel();
    _blurTapCommitDebounce?.cancel();
    _scrimTapDebounce?.cancel();
    AppBackgroundLayer.previewBlurSigmaNotifier.value = null;
    AppBackgroundLayer.previewScrimLightNotifier.value = null;
    AppBackgroundLayer.previewScrimDarkNotifier.value = null;
    AppBackgroundLayer.adjustingNotifier.value = false;
    super.dispose();
  }

  Future<void> _changeImage() async {
    final path = await widget.importFromGallery();
    if (path == null || !mounted) return;
    AppBackgroundLayer.clearCache();
    await ref.read(appBackgroundProvider.notifier).setImageFromFile(path);
  }

  void _commitScrim(Brightness brightness, double v) {
    final notifier = ref.read(appBackgroundProvider.notifier);
    if (brightness == Brightness.light) {
      unawaited(notifier.setScrimLight(v));
      AppBackgroundLayer.previewScrimLightNotifier.value = null;
    } else {
      unawaited(notifier.setScrimDark(v));
      AppBackgroundLayer.previewScrimDarkNotifier.value = null;
    }
  }

  void _setPreviewScrim(Brightness brightness, double v) {
    if (brightness == Brightness.light) {
      AppBackgroundLayer.previewScrimLightNotifier.value = v;
    } else {
      AppBackgroundLayer.previewScrimDarkNotifier.value = v;
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final l10n = context.l10n;
    final background = ref.watch(appBackgroundProvider);
    final bgNotifier = ref.read(appBackgroundProvider.notifier);
    final brightness = theme.brightness;
    final displayScrim = _draggingScrim ?? background.scrimFor(brightness);
    final displayBlur = _draggingBlurSigma ?? background.blurSigma;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        BackgroundImagePreviewRow(
          imagePath: background.imagePath,
          onChangeImage: _changeImage,
          fileExistsChecker: widget.fileExistsChecker,
        ),
        const SizedBox(height: 8),
        _SliderRow(
          icon: Symbols.opacity_rounded,
          label:
              '${_uxText(context, 'settings_export_ux_appearance_bg_scrim', '遮罩透明度', 'Mask opacity')} · '
              '${brightness == Brightness.dark ? l10n.appearance_modeDark : l10n.appearance_modeLight}',
          value: displayScrim,
          max: 1,
          onChangeStart: (_) {
            _scrimTapDebounce?.cancel();
            _isDraggingScrim = true;
          },
          onChanged: (v) {
            setState(() => _draggingScrim = v);
            _setPreviewScrim(brightness, v);
            if (!_isDraggingScrim) {
              _scrimTapDebounce?.cancel();
              _scrimTapDebounce = Timer(const Duration(milliseconds: 160), () {
                _commitScrim(brightness, v);
                if (mounted) setState(() => _draggingScrim = null);
              });
            }
          },
          onChangeEnd: (v) {
            _isDraggingScrim = false;
            _scrimTapDebounce?.cancel();
            _commitScrim(brightness, v);
            setState(() => _draggingScrim = null);
          },
        ),
        _SliderRow(
          icon: Symbols.blur_on_rounded,
          label: l10n.settingsExportUx_bgBlurSigma,
          value: displayBlur,
          max: AppBackground.maxBlurSigma,
          onChangeStart: (_) {
            _blurReleaseDebounce?.cancel();
            _blurTapCommitDebounce?.cancel();
            _isDraggingBlur = true;
            AppBackgroundLayer.adjustingNotifier.value = true;
          },
          onChanged: (v) {
            setState(() => _draggingBlurSigma = v);
            AppBackgroundLayer.previewBlurSigmaNotifier.value = v;
            if (!_isDraggingBlur) {
              AppBackgroundLayer.adjustingNotifier.value = true;
              _blurTapCommitDebounce?.cancel();
              _blurTapCommitDebounce = Timer(
                const Duration(milliseconds: 200),
                () {
                  unawaited(bgNotifier.setBlurSigma(v));
                  AppBackgroundLayer.previewBlurSigmaNotifier.value = null;
                  AppBackgroundLayer.adjustingNotifier.value = false;
                  if (mounted) setState(() => _draggingBlurSigma = null);
                },
              );
            }
          },
          onChangeEnd: (v) {
            _isDraggingBlur = false;
            _blurTapCommitDebounce?.cancel();
            unawaited(bgNotifier.setBlurSigma(v));
            AppBackgroundLayer.previewBlurSigmaNotifier.value = null;
            setState(() => _draggingBlurSigma = null);
            _blurReleaseDebounce?.cancel();
            _blurReleaseDebounce = Timer(
              const Duration(milliseconds: 120),
              () {
                if (!_isDraggingBlur) {
                  AppBackgroundLayer.adjustingNotifier.value = false;
                }
              },
            );
          },
        ),
      ],
    );
  }
}

/// 背景图预览行：异步检查本地文件是否存在（带请求代次防快速切换竞态），
/// 避免在 build() 期间执行同步磁盘 I/O，并对缩略图按展示尺寸下采样解码。
@visibleForTesting
class BackgroundImagePreviewRow extends StatefulWidget {
  const BackgroundImagePreviewRow({
    super.key,
    required this.imagePath,
    required this.onChangeImage,
    this.fileExistsChecker,
  });

  final String? imagePath;
  final VoidCallback onChangeImage;

  @visibleForTesting
  final Future<bool> Function(String path)? fileExistsChecker;

  @override
  State<BackgroundImagePreviewRow> createState() =>
      _BackgroundImagePreviewRowState();
}

class _BackgroundImagePreviewRowState extends State<BackgroundImagePreviewRow> {
  static const double _previewLogicalSize = 56;

  int _checkEpoch = 0;
  String? _checkedPath;
  bool? _imageExists;
  String? _confirmedExistingPath;

  @override
  void initState() {
    super.initState();
    _scheduleExistsCheck(widget.imagePath);
  }

  @override
  void didUpdateWidget(BackgroundImagePreviewRow oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.imagePath != widget.imagePath ||
        oldWidget.fileExistsChecker != widget.fileExistsChecker) {
      _scheduleExistsCheck(widget.imagePath);
    }
  }

  void _scheduleExistsCheck(String? path) {
    final epoch = ++_checkEpoch;
    _checkedPath = path;
    if (path == null || path.isEmpty) {
      _imageExists = false;
      _confirmedExistingPath = null;
      return;
    }
    _imageExists = null;
    final checker = widget.fileExistsChecker;
    final future = checker != null ? checker(path) : File(path).exists();
    unawaited(
      future.then(
        (exists) {
          if (!mounted || epoch != _checkEpoch || _checkedPath != path) {
            return;
          }
          final nextConfirmed = exists ? path : null;
          if (_imageExists == exists &&
              _confirmedExistingPath == nextConfirmed) {
            return;
          }
          setState(() {
            _imageExists = exists;
            _confirmedExistingPath = nextConfirmed;
          });
        },
        onError: (_) {
          if (!mounted || epoch != _checkEpoch || _checkedPath != path) {
            return;
          }
          if (_imageExists == false && _confirmedExistingPath == null) return;
          setState(() {
            _imageExists = false;
            _confirmedExistingPath = null;
          });
        },
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final l10n = context.l10n;
    final isMissing = _imageExists == false;
    final displayPath = isMissing ? null : _confirmedExistingPath;
    final imageFile = (displayPath != null && displayPath.isNotEmpty)
        ? File(displayPath)
        : null;
    final targetExtent =
        (_previewLogicalSize * MediaQuery.devicePixelRatioOf(context))
            .round()
            .clamp(56, 512);

    return Row(
      children: [
        ClipRSuperellipse(
          borderRadius: context.shapes.borderRadius(10),
          child: SizedBox(
            width: _previewLogicalSize,
            height: _previewLogicalSize,
            child: imageFile != null
                ? Image(
                    image: ResizeImage(
                      FileImage(imageFile),
                      width: targetExtent,
                    ),
                    fit: BoxFit.cover,
                    gaplessPlayback: true,
                    errorBuilder: (_, _, _) => ColoredBox(
                      color: cs.surfaceContainerHighest,
                      child: Icon(
                        Symbols.broken_image_rounded,
                        color: cs.onSurfaceVariant,
                      ),
                    ),
                  )
                : ColoredBox(
                    color: cs.surfaceContainerHighest,
                    child: isMissing
                        ? Icon(
                            Symbols.broken_image_rounded,
                            color: cs.onSurfaceVariant,
                          )
                        : null,
                  ),
          ),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Text(
            isMissing
                ? _uxText(
                    context,
                    'settings_export_ux_appearance_bg_missing',
                    '图片不可用，点按右侧重新选择',
                    'Image unavailable, tap to choose again',
                  )
                : l10n.settingsExportUx_bgImage,
            style: theme.textTheme.bodyMedium?.copyWith(
              color: isMissing ? cs.error : cs.onSurface,
            ),
          ),
        ),
        TextButton(
          onPressed: widget.onChangeImage,
          child: Text(
            _uxText(
              context,
              'settings_export_ux_appearance_bg_change',
              '更换图片',
              'Change image',
            ),
          ),
        ),
      ],
    );
  }
}

class _SliderRow extends StatelessWidget {
  final IconData icon;
  final String label;
  final double value;
  final double max;
  final ValueChanged<double>? onChangeStart;
  final ValueChanged<double> onChanged;
  final ValueChanged<double>? onChangeEnd;

  const _SliderRow({
    required this.icon,
    required this.label,
    required this.value,
    required this.max,
    this.onChangeStart,
    required this.onChanged,
    this.onChangeEnd,
  });

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Icon(icon, size: 20, color: cs.onSurfaceVariant),
            const SizedBox(width: 12),
            Expanded(
              child: Text(label, style: Theme.of(context).textTheme.bodyMedium),
            ),
            const SizedBox(width: 8),
            Text(
              max == 1 ? '${(value * 100).round()}%' : value.toStringAsFixed(0),
              style: Theme.of(context).textTheme.labelMedium,
            ),
          ],
        ),
        Slider(
          value: value.clamp(0.0, max),
          max: max,
          label: max == 1
              ? '${(value * 100).round()}%'
              : value.toStringAsFixed(0),
          onChangeStart: onChangeStart,
          onChanged: onChanged,
          onChangeEnd: onChangeEnd,
        ),
      ],
    );
  }
}

// ══════════════════════════════════════════════════════════════════
// 主题色选择器
// ══════════════════════════════════════════════════════════════════

class _ThemeColorSection extends ConsumerStatefulWidget {
  const _ThemeColorSection({super.key});

  @override
  ConsumerState<_ThemeColorSection> createState() => _ThemeColorSectionState();
}

class _ThemeColorSectionState extends ConsumerState<_ThemeColorSection> {
  final ScrollController _variantScrollCtrl = ScrollController();
  bool _didInitialScroll = false;

  @override
  void dispose() {
    _variantScrollCtrl.dispose();
    super.dispose();
  }

  void _scrollToSelectedVariant(DynamicSchemeVariant variant) {
    if (!_variantScrollCtrl.hasClients) return;
    final index = DynamicSchemeVariant.values.indexOf(variant);
    const itemW = 96.0;
    const gap = 10.0;
    final targetOffset = index * (itemW + gap);
    final viewport = _variantScrollCtrl.position.viewportDimension;
    final maxScroll = _variantScrollCtrl.position.maxScrollExtent;
    final centered = (targetOffset - (viewport - itemW) / 2).clamp(
      0.0,
      maxScroll,
    );
    _variantScrollCtrl.animateTo(
      centered,
      duration: const Duration(milliseconds: 300),
      curve: Curves.easeOutCubic,
    );
  }

  @override
  Widget build(BuildContext context) {
    final themeState = ref.watch(themeProvider);
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final isDynamic = themeState.useDynamicColor;
    final activePaletteId = !isDynamic
        ? AppPalettes.bySeed(themeState.seedColor)?.id
        : null;
    final isCustom = !isDynamic && activePaletteId == null;
    final currentColor = themeState.seedColor;
    final variant = themeState.schemeVariant;
    final customColors = themeState.customColors;
    final dynamicPrimary = themeState.dynamicPrimary;
    final notifier = ref.read(themeProvider.notifier);

    Color primaryOf(Color seed) => SeedColorScheme.from(
      seedColor: seed,
      variant: variant,
      brightness: theme.brightness,
    ).primary;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        // ── 配色风格横向滚动 ──
        Text(
          context.l10n.appearance_schemeVariant,
          style: theme.textTheme.titleSmall?.copyWith(
            color: cs.onSurfaceVariant,
          ),
        ),
        const SizedBox(height: 12),
        SizedBox(
          height: 76,
          child: ShaderMask(
            shaderCallback: (Rect rect) {
              return const LinearGradient(
                colors: [Colors.black, Colors.black, Colors.transparent],
                stops: [0.0, 0.88, 1.0],
              ).createShader(rect);
            },
            blendMode: BlendMode.dstIn,
            child: LayoutBuilder(
              builder: (context, constraints) {
                if (!_didInitialScroll) {
                  _didInitialScroll = true;
                  WidgetsBinding.instance.addPostFrameCallback((_) {
                    _scrollToSelectedVariant(variant);
                  });
                }
                return ListView.separated(
                  controller: _variantScrollCtrl,
                  scrollDirection: Axis.horizontal,
                  itemCount: DynamicSchemeVariant.values.length,
                  separatorBuilder: (_, _) => const SizedBox(width: 10),
                  padding: const EdgeInsets.only(right: 48),
                  itemBuilder: (context, index) {
                    final v = DynamicSchemeVariant.values[index];
                    return _VariantChip(
                      variant: v,
                      seedColor: themeState.effectiveSeedColor,
                      isSelected: v == variant,
                      label: _variantLabel(context, v),
                      onTap: () {
                        notifier.setSchemeVariant(v);
                        _scrollToSelectedVariant(v);
                      },
                    );
                  },
                );
              },
            ),
          ),
        ),
        const SizedBox(height: 24),

        // ── 强调色 ──
        _AccentPanel(
          children: [
            _AccentDot(
              color: primaryOf(dynamicPrimary ?? cs.primary),
              tooltip: context.l10n.appearance_modeAuto,
              systemBadge: true,
              selected: isDynamic,
              onTap: () => notifier.setUseDynamicColor(true),
            ),
            for (final palette in AppPalettes.builtins)
              _AccentDot(
                color: primaryOf(palette.seedColor),
                tooltip: _paletteLabel(context, palette.id),
                selected: activePaletteId == palette.id,
                onTap: () => notifier.setSeedColor(palette.seedColor),
              ),
            for (final color in customColors)
              _AccentDot(
                color: primaryOf(color),
                tooltip: context.l10n.themeGallery_customAccent,
                selected:
                    isCustom && color.toARGB32() == currentColor.toARGB32(),
                onTap: () => notifier.setSeedColor(color),
                onEdit: () => _editCustomColor(context, ref, color),
                onDelete: () => notifier.removeCustomColor(color),
              ),
            _AccentAddButton(
              tooltip: context.l10n.themeGallery_customAccent,
              onTap: () => _addCustomColor(context, ref),
            ),
          ],
        ),
      ],
    );
  }

  String _variantLabel(BuildContext context, DynamicSchemeVariant v) {
    final l10n = context.l10n;
    return switch (v) {
      DynamicSchemeVariant.tonalSpot => l10n.schemeVariant_tonalSpot,
      DynamicSchemeVariant.fidelity => l10n.schemeVariant_fidelity,
      DynamicSchemeVariant.monochrome => l10n.schemeVariant_monochrome,
      DynamicSchemeVariant.neutral => l10n.schemeVariant_neutral,
      DynamicSchemeVariant.vibrant => l10n.schemeVariant_vibrant,
      DynamicSchemeVariant.expressive => l10n.schemeVariant_expressive,
      DynamicSchemeVariant.content => l10n.schemeVariant_content,
      DynamicSchemeVariant.rainbow => l10n.schemeVariant_rainbow,
      DynamicSchemeVariant.fruitSalad => l10n.schemeVariant_fruitSalad,
    };
  }
}

// ── 自定义取色弹框（返回所选颜色，用途由调用方决定）──

Future<Color?> _showSeedColorPicker(
  BuildContext context,
  WidgetRef ref, {
  Color? initial,
}) {
  final start = initial == null ? null : HSVColor.fromColor(initial);
  double hue = start?.hue ?? 0;
  double saturation = start?.saturation ?? 0.8;
  double value = start?.value ?? 0.9;
  final hexController = TextEditingController(text: 'E57373');

  void syncHex() {
    final color = HSVColor.fromAHSV(1.0, hue, saturation, value).toColor();
    hexController.text = color
        .toARGB32()
        .toRadixString(16)
        .substring(2)
        .toUpperCase();
  }

  syncHex();

  return showAppBottomSheet<Color>(
    context: context,
    showDragHandle: true,
    isScrollControlled: true,
    builder: (sheetContext) {
      return StatefulBuilder(
        builder: (context, setSheetState) {
          final color = HSVColor.fromAHSV(
            1.0,
            hue,
            saturation,
            value,
          ).toColor();
          final variant = ref.read(themeProvider).schemeVariant;
          final scheme = ColorScheme.fromSeed(
            seedColor: color,
            dynamicSchemeVariant: variant,
            brightness: Theme.of(context).brightness,
          );

          return SafeArea(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(24, 0, 24, 24),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Row(
                    children: [
                      Container(
                        width: 60,
                        height: 60,
                        clipBehavior: Clip.antiAlias,
                        decoration: ShapeDecoration(
                          color: scheme.surfaceContainerLow,
                          shape: RoundedSuperellipseBorder(
                            borderRadius: context.shapes.borderRadius(16),
                            side: BorderSide(color: scheme.primary, width: 2),
                          ),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            Expanded(
                              flex: 7,
                              child: ColoredBox(color: scheme.primary),
                            ),
                            Expanded(
                              flex: 3,
                              child: Center(
                                child: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    _miniDot(scheme.primary),
                                    const SizedBox(width: 5),
                                    _miniDot(scheme.secondary),
                                    const SizedBox(width: 5),
                                    _miniDot(scheme.tertiary),
                                  ],
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(width: 16),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                Text(
                                  '#',
                                  style: Theme.of(context).textTheme.titleMedium
                                      ?.copyWith(
                                        fontWeight: FontWeight.w500,
                                        color: Theme.of(context)
                                            .colorScheme
                                            .onSurfaceVariant,
                                      ),
                                ),
                                const SizedBox(width: 4),
                                Expanded(
                                  child: TextField(
                                    controller: hexController,
                                    style: Theme.of(context)
                                        .textTheme
                                        .titleMedium
                                        ?.copyWith(
                                          fontWeight: FontWeight.w500,
                                          fontFamily: 'monospace',
                                        ),
                                    decoration: const InputDecoration(
                                      isDense: true,
                                      contentPadding: EdgeInsets.zero,
                                    ).withoutBorder(),
                                    onSubmitted: (hex) {
                                      final parsed = int.tryParse(
                                        'FF$hex',
                                        radix: 16,
                                      );
                                      if (parsed != null) {
                                        final c = Color(parsed);
                                        final hsv = HSVColor.fromColor(c);
                                        setSheetState(() {
                                          hue = hsv.hue;
                                          saturation = hsv.saturation;
                                          value = hsv.value;
                                        });
                                      }
                                    },
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: 4),
                            Text(
                              'H:${hue.round()}\u00B0  '
                              'S:${(saturation * 100).round()}%  '
                              'B:${(value * 100).round()}%',
                              style: Theme.of(context).textTheme.bodySmall
                                  ?.copyWith(
                                    color: Theme.of(context)
                                        .colorScheme
                                        .onSurfaceVariant,
                                  ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 24),
                  _HueBar(
                    hue: hue,
                    onChanged: (h) {
                      setSheetState(() => hue = h);
                      syncHex();
                    },
                  ),
                  const SizedBox(height: 16),
                  _GradientSlider(
                    label: 'S',
                    value: saturation,
                    thumbColor: HSVColor.fromAHSV(
                      1,
                      hue,
                      saturation,
                      1,
                    ).toColor(),
                    gradientColors: [
                      HSVColor.fromAHSV(1, hue, 0, value).toColor(),
                      HSVColor.fromAHSV(1, hue, 1, value).toColor(),
                    ],
                    onChanged: (s) {
                      setSheetState(() => saturation = s);
                      syncHex();
                    },
                  ),
                  const SizedBox(height: 12),
                  _GradientSlider(
                    label: 'B',
                    value: value,
                    thumbColor: HSVColor.fromAHSV(
                      1,
                      hue,
                      saturation,
                      value,
                    ).toColor(),
                    gradientColors: [
                      HSVColor.fromAHSV(1, hue, saturation, 0).toColor(),
                      HSVColor.fromAHSV(1, hue, saturation, 1).toColor(),
                    ],
                    onChanged: (v) {
                      setSheetState(() => value = v);
                      syncHex();
                    },
                  ),
                  const SizedBox(height: 24),
                  SizedBox(
                    width: double.infinity,
                    child: FilledButton(
                      onPressed: () => Navigator.pop(sheetContext, color),
                      child: Text(context.l10n.common_confirm),
                    ),
                  ),
                ],
              ),
            ),
          );
        },
      );
    },
  ).whenComplete(() {
    Future.delayed(const Duration(milliseconds: 350), () {
      hexController.dispose();
    });
  });
}

Widget _miniDot(Color color) {
  return Container(
    width: 8,
    height: 8,
    decoration: BoxDecoration(color: color, shape: BoxShape.circle),
  );
}

/// 调色板名字（色卡 tooltip 用）。
String _paletteLabel(BuildContext context, String paletteId) {
  final l10n = context.l10n;
  return switch (paletteId) {
    'default' => _uxText(
      context,
      'settings_export_ux_appearance_color_default',
      '默认',
      'Default',
    ),
    'ocean' => _uxText(
      context,
      'settings_export_ux_appearance_color_ocean',
      '海洋',
      'Ocean',
    ),
    'sakura' => _uxText(
      context,
      'settings_export_ux_appearance_color_sakura',
      '樱花',
      'Sakura',
    ),
    'spring' => _uxText(
      context,
      'settings_export_ux_appearance_color_spring',
      '春',
      'Spring',
    ),
    'autumn' => _uxText(
      context,
      'settings_export_ux_appearance_color_autumn',
      '秋',
      'Autumn',
    ),
    'purple' => l10n.appearance_colorPurple,
    'green' => l10n.appearance_colorGreen,
    'orange' => l10n.appearance_colorOrange,
    'pink' => l10n.appearance_colorPink,
    'teal' => l10n.appearance_colorTeal,
    'red' => l10n.appearance_colorRed,
    'indigo' => l10n.appearance_colorIndigo,
    'amber' => l10n.appearance_colorAmber,
    'cyan' => _uxText(
      context,
      'settings_export_ux_appearance_color_cyan',
      '湖蓝',
      'Cyan',
    ),
    _ => paletteId,
  };
}

// ══════════════════════════════════════════════════════════════════
// 配色风格横向滚动卡片
// ══════════════════════════════════════════════════════════════════

class _VariantChip extends StatelessWidget {
  final DynamicSchemeVariant variant;
  final Color seedColor;
  final bool isSelected;
  final String label;
  final VoidCallback onTap;

  const _VariantChip({
    required this.variant,
    required this.seedColor,
    required this.isSelected,
    required this.label,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final scheme = SeedColorScheme.from(
      seedColor: seedColor,
      variant: variant,
      brightness: Theme.of(context).brightness,
    );

    return _AppearancePressSurface(
      shape: RoundedSuperellipseBorder(
        borderRadius: context.shapes.borderRadius(12),
      ),
      onTap: onTap,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 200),
        width: 96,
        clipBehavior: Clip.antiAlias,
        decoration: ShapeDecoration(
          color: scheme.surfaceContainerLow,
          shape: RoundedSuperellipseBorder(
            borderRadius: context.shapes.borderRadius(12),
          ),
        ),
        foregroundDecoration: ShapeDecoration(
          shape: RoundedSuperellipseBorder(
            borderRadius: context.shapes.borderRadius(12),
            side: BorderSide(
              color: isSelected
                  ? scheme.primary
                  : cs.outlineVariant.withValues(alpha: 0.3),
              width: isSelected ? 1.5 : 1,
            ),
          ),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Expanded(child: ColoredBox(color: scheme.primary)),
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 5),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  _dot(scheme.primary, 5),
                  const SizedBox(width: 3),
                  _dot(scheme.secondary, 5),
                  const SizedBox(width: 3),
                  _dot(scheme.tertiary, 5),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.only(bottom: 5, left: 4, right: 4),
              child: Text(
                label,
                style: Theme.of(context).textTheme.labelSmall?.copyWith(
                  color: isSelected ? scheme.primary : cs.onSurfaceVariant,
                  fontWeight: isSelected ? FontWeight.w500 : FontWeight.normal,
                ),
                textAlign: TextAlign.center,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ),
          ],
        ),
      ),
    );
  }

  static Widget _dot(Color color, double d) {
    return Container(
      width: d,
      height: d,
      decoration: BoxDecoration(color: color, shape: BoxShape.circle),
    );
  }
}

// ══════════════════════════════════════════════════════════════════
// 色相条（彩虹渐变 + 滑块）
// ══════════════════════════════════════════════════════════════════

class _HueBar extends StatelessWidget {
  final double hue;
  final ValueChanged<double> onChanged;

  const _HueBar({required this.hue, required this.onChanged});

  @override
  Widget build(BuildContext context) {
    return Container(
      height: 36,
      decoration: ShapeDecoration(
        gradient: const LinearGradient(
          colors: [
            Color(0xFFFF0000),
            Color(0xFFFFFF00),
            Color(0xFF00FF00),
            Color(0xFF00FFFF),
            Color(0xFF0000FF),
            Color(0xFFFF00FF),
            Color(0xFFFF0000),
          ],
        ),
        shape: RoundedSuperellipseBorder(
          borderRadius: context.shapes.borderRadius(18),
        ),
      ),
      child: SliderTheme(
        data: SliderTheme.of(context).copyWith(
          trackHeight: 36,
          trackShape: const _TransparentTrackShape(),
          thumbShape: _HueThumbShape(
            color: HSVColor.fromAHSV(1, hue, 1, 1).toColor(),
          ),
          overlayShape: const RoundSliderOverlayShape(overlayRadius: 22),
        ),
        child: Slider(value: hue, min: 0, max: 360, onChanged: onChanged),
      ),
    );
  }
}

class _HueThumbShape extends SliderComponentShape {
  final Color color;
  const _HueThumbShape({required this.color});

  @override
  Size getPreferredSize(bool isEnabled, bool isDiscrete) => const Size(28, 28);

  @override
  void paint(
    PaintingContext context,
    Offset center, {
    required Animation<double> activationAnimation,
    required Animation<double> enableAnimation,
    required bool isDiscrete,
    required TextPainter labelPainter,
    required RenderBox parentBox,
    required SliderThemeData sliderTheme,
    required TextDirection textDirection,
    required double value,
    required double textScaleFactor,
    required Size sizeWithOverflow,
  }) {
    final canvas = context.canvas;
    canvas.drawCircle(
      center,
      14,
      Paint()
        ..color = Colors.white
        ..style = PaintingStyle.fill
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 2),
    );
    canvas.drawCircle(center, 14, Paint()..color = Colors.white);
    canvas.drawCircle(center, 11, Paint()..color = color);
  }
}

// ══════════════════════════════════════════════════════════════════
// 渐变滑块（饱和度 / 明度）
// ══════════════════════════════════════════════════════════════════

class _GradientSlider extends StatelessWidget {
  final String label;
  final double value;
  final Color thumbColor;
  final List<Color> gradientColors;
  final ValueChanged<double> onChanged;

  const _GradientSlider({
    required this.label,
    required this.value,
    required this.thumbColor,
    required this.gradientColors,
    required this.onChanged,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    return Row(
      children: [
        SizedBox(
          width: 20,
          child: Text(
            label,
            style: theme.textTheme.labelSmall?.copyWith(
              fontWeight: FontWeight.w500,
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
        ),
        const SizedBox(width: 8),
        Expanded(
          child: Container(
            height: 28,
            decoration: ShapeDecoration(
              gradient: LinearGradient(colors: gradientColors),
              shape: RoundedSuperellipseBorder(
                borderRadius: context.shapes.borderRadius(14),
              ),
            ),
            child: SliderTheme(
              data: SliderTheme.of(context).copyWith(
                trackHeight: 28,
                trackShape: const _TransparentTrackShape(),
                thumbShape: _HueThumbShape(color: thumbColor),
                overlayShape: const RoundSliderOverlayShape(overlayRadius: 18),
              ),
              child: Slider(value: value, onChanged: onChanged),
            ),
          ),
        ),
        SizedBox(
          width: 44,
          child: Text(
            '${(value * 100).round()}%',
            style: theme.textTheme.bodySmall?.copyWith(
              fontWeight: FontWeight.w500,
              color: theme.colorScheme.primary,
            ),
            textAlign: TextAlign.end,
          ),
        ),
      ],
    );
  }
}

/// 透明轨道，让渐变背景可见
class _TransparentTrackShape extends RoundedRectSliderTrackShape {
  const _TransparentTrackShape();

  @override
  void paint(
    PaintingContext context,
    Offset offset, {
    required RenderBox parentBox,
    required SliderThemeData sliderTheme,
    required Animation<double> enableAnimation,
    required TextDirection textDirection,
    required Offset thumbCenter,
    Offset? secondaryOffset,
    bool isDiscrete = false,
    bool isEnabled = false,
    double additionalActiveTrackHeight = 0,
  }) {
    // 不绘制，让背景渐变可见
  }
}
