import 'dart:collection';
import 'dart:convert';

import 'package:common_ui/common_ui.dart'
    show PageTransitionStyle, PredictiveBackMode;
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
// ignore: depend_on_referenced_packages
import 'package:flutter_riverpod/legacy.dart';
import 'package:m3e_ui/m3e_ui.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../theme/app_theme.dart';
import '../theme/custom_themes.dart';
import '../theme/shape_presets.dart';
import '../theme/theme_registry.dart';
import '../theme/theme_spec.dart';

/// 内置字体选项
enum AppFontFamily {
  /// 跟随系统默认字体
  system,
}

/// 话题卡片头像布局模式
enum TopicCardAvatarLayout {
  /// 行内小头像
  inline,

  /// 左侧独立头像列
  column,
}

/// 话题卡片显示配置（不可变值对象 + JSON 持久化）。
class TopicCardDisplayConfig {
  final bool showAuthor;
  final bool showTags;
  final bool showReplies;
  final bool showLikes;
  final bool showViews;
  final TopicCardAvatarLayout avatarLayout;
  final double titleFontSize;
  final bool animatedAvatar;
  final bool showExcerpt;
  final int maxCollapsedLines;

  static const double minTitleFontSize = 13.0;
  static const double maxTitleFontSize = 18.0;
  static const double defaultTitleFontSize = 15.0;

  static const TopicCardDisplayConfig defaults = TopicCardDisplayConfig();

  const TopicCardDisplayConfig({
    this.showAuthor = true,
    this.showTags = true,
    this.showReplies = true,
    this.showLikes = true,
    this.showViews = true,
    this.avatarLayout = TopicCardAvatarLayout.inline,
    this.titleFontSize = defaultTitleFontSize,
    this.animatedAvatar = true,
    this.showExcerpt = false,
    this.maxCollapsedLines = 3,
  });

  /// 仅包含离散开关的 key，连续字号滑块拖动时不触发整卡闪烁切换。
  String get discreteKey => [
    showAuthor,
    showTags,
    showReplies,
    showLikes,
    showViews,
    avatarLayout.name,
    animatedAvatar,
    showExcerpt,
    maxCollapsedLines,
  ].join('|');

  factory TopicCardDisplayConfig.fromJson(Map<String, dynamic> json) {
    final layoutRaw = json['avatarLayout'] as String?;
    final layout = TopicCardAvatarLayout.values.firstWhere(
      (e) => e.name == layoutRaw,
      orElse: () => TopicCardAvatarLayout.inline,
    );
    final rawSize = (json['titleFontSize'] as num?)?.toDouble();
    final titleFontSize = (rawSize ?? defaultTitleFontSize)
        .clamp(minTitleFontSize, maxTitleFontSize)
        .toDouble();
    final rawLines = (json['maxCollapsedLines'] as num?)?.toInt();
    final maxCollapsedLines = (rawLines ?? 3).clamp(1, 3);

    return TopicCardDisplayConfig(
      showAuthor: json['showAuthor'] as bool? ?? true,
      showTags: json['showTags'] as bool? ?? true,
      showReplies: json['showReplies'] as bool? ?? true,
      showLikes: json['showLikes'] as bool? ?? true,
      showViews: json['showViews'] as bool? ?? true,
      avatarLayout: layout,
      titleFontSize: titleFontSize,
      animatedAvatar: json['animatedAvatar'] as bool? ?? true,
      showExcerpt: json['showExcerpt'] as bool? ?? false,
      maxCollapsedLines: maxCollapsedLines,
    );
  }

  Map<String, dynamic> toJson() => {
    'showAuthor': showAuthor,
    'showTags': showTags,
    'showReplies': showReplies,
    'showLikes': showLikes,
    'showViews': showViews,
    'avatarLayout': avatarLayout.name,
    'titleFontSize': titleFontSize,
    'animatedAvatar': animatedAvatar,
    'showExcerpt': showExcerpt,
    'maxCollapsedLines': maxCollapsedLines,
  };

  TopicCardDisplayConfig copyWith({
    bool? showAuthor,
    bool? showTags,
    bool? showReplies,
    bool? showLikes,
    bool? showViews,
    TopicCardAvatarLayout? avatarLayout,
    double? titleFontSize,
    bool? animatedAvatar,
    bool? showExcerpt,
    int? maxCollapsedLines,
  }) {
    return TopicCardDisplayConfig(
      showAuthor: showAuthor ?? this.showAuthor,
      showTags: showTags ?? this.showTags,
      showReplies: showReplies ?? this.showReplies,
      showLikes: showLikes ?? this.showLikes,
      showViews: showViews ?? this.showViews,
      avatarLayout: avatarLayout ?? this.avatarLayout,
      titleFontSize: titleFontSize != null
          ? titleFontSize.clamp(minTitleFontSize, maxTitleFontSize).toDouble()
          : this.titleFontSize,
      animatedAvatar: animatedAvatar ?? this.animatedAvatar,
      showExcerpt: showExcerpt ?? this.showExcerpt,
      maxCollapsedLines: maxCollapsedLines != null
          ? maxCollapsedLines.clamp(1, 3)
          : this.maxCollapsedLines,
    );
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is TopicCardDisplayConfig &&
          other.showAuthor == showAuthor &&
          other.showTags == showTags &&
          other.showReplies == showReplies &&
          other.showLikes == showLikes &&
          other.showViews == showViews &&
          other.avatarLayout == avatarLayout &&
          other.titleFontSize == titleFontSize &&
          other.animatedAvatar == animatedAvatar &&
          other.showExcerpt == showExcerpt &&
          other.maxCollapsedLines == maxCollapsedLines;

  @override
  int get hashCode => Object.hash(
    showAuthor,
    showTags,
    showReplies,
    showLikes,
    showViews,
    avatarLayout,
    titleFontSize,
    animatedAvatar,
    showExcerpt,
    maxCollapsedLines,
  );
}

/// 影响全局 `MaterialApp` 与 `ThemeData` 的视觉主题签名。
///
/// 刻意排除 `topicCardConfig`、`customColors` 及未激活的 `customThemes` 等
/// 与全局 `ThemeData` 无关的字段，供根部 `MainApp` 通过 `.select` 订阅，
/// 避免拖动卡片字号滑块或切换卡片显示开关时重建整棵 `MaterialApp` 树。
@immutable
class ThemeVisualKey {
  const ThemeVisualKey({
    required this.mode,
    required this.activeSpec,
    required this.pureBlack,
    required this.effectiveSeedColorValue,
    required this.schemeVariant,
    required this.m3eEnabled,
    required this.activeAccentId,
    required this.shapeOverride,
    required this.fontFamilyName,
  });

  final ThemeMode mode;
  final ThemeSpec activeSpec;
  final bool pureBlack;
  final int effectiveSeedColorValue;
  final DynamicSchemeVariant schemeVariant;
  final bool m3eEnabled;
  final String? activeAccentId;
  final ShapePreset? shapeOverride;
  final String? fontFamilyName;

  /// 构建或命中缓存的明暗两套 [ThemeData]。
  ({ThemeData light, ThemeData dark}) buildThemes({
    List<String>? fontFamilyFallback,
    bool fullscreenSwipeBack = true,
    bool pageBackground = false,
    PageTransitionStyle pageTransitionStyle = PageTransitionStyle.slideParallax,
    PredictiveBackMode predictiveBackMode = PredictiveBackMode.nativeCard,
  }) => _ThemeDataMemoCache.getOrBuild(
    visualKey: this,
    fontFamilyFallback: fontFamilyFallback,
    fullscreenSwipeBack: fullscreenSwipeBack,
    pageBackground: pageBackground,
    pageTransitionStyle: pageTransitionStyle,
    predictiveBackMode: predictiveBackMode,
  );

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is ThemeVisualKey &&
          other.mode == mode &&
          identical(other.activeSpec, activeSpec) &&
          other.pureBlack == pureBlack &&
          other.effectiveSeedColorValue == effectiveSeedColorValue &&
          other.schemeVariant == schemeVariant &&
          other.m3eEnabled == m3eEnabled &&
          other.activeAccentId == activeAccentId &&
          other.shapeOverride == shapeOverride &&
          other.fontFamilyName == fontFamilyName;

  @override
  int get hashCode => Object.hash(
    mode,
    identityHashCode(activeSpec),
    pureBlack,
    effectiveSeedColorValue,
    schemeVariant,
    m3eEnabled,
    activeAccentId,
    shapeOverride,
    fontFamilyName,
  );
}

class _ThemeBuildCacheKey {
  const _ThemeBuildCacheKey({
    required this.activeSpec,
    required this.pureBlack,
    required this.effectiveSeedColorValue,
    required this.schemeVariant,
    required this.m3eEnabled,
    required this.fullscreenSwipeBack,
    required this.pageBackground,
    required this.pageTransitionStyle,
    required this.predictiveBackMode,
    required this.activeAccentId,
    required this.shapeOverride,
    required this.fontFamilyName,
    required this.fontFamilyFallback,
  });

  final ThemeSpec activeSpec;
  final bool pureBlack;
  final int effectiveSeedColorValue;
  final DynamicSchemeVariant schemeVariant;
  final bool m3eEnabled;
  final bool fullscreenSwipeBack;
  final bool pageBackground;
  final PageTransitionStyle pageTransitionStyle;
  final PredictiveBackMode predictiveBackMode;
  final String? activeAccentId;
  final ShapePreset? shapeOverride;
  final String? fontFamilyName;
  final List<String>? fontFamilyFallback;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is _ThemeBuildCacheKey &&
          identical(other.activeSpec, activeSpec) &&
          other.pureBlack == pureBlack &&
          other.effectiveSeedColorValue == effectiveSeedColorValue &&
          other.schemeVariant == schemeVariant &&
          other.m3eEnabled == m3eEnabled &&
          other.fullscreenSwipeBack == fullscreenSwipeBack &&
          other.pageBackground == pageBackground &&
          other.pageTransitionStyle == pageTransitionStyle &&
          other.predictiveBackMode == predictiveBackMode &&
          other.activeAccentId == activeAccentId &&
          other.shapeOverride == shapeOverride &&
          other.fontFamilyName == fontFamilyName &&
          listEquals(other.fontFamilyFallback, fontFamilyFallback);

  @override
  int get hashCode => Object.hash(
    identityHashCode(activeSpec),
    pureBlack,
    effectiveSeedColorValue,
    schemeVariant,
    m3eEnabled,
    fullscreenSwipeBack,
    pageBackground,
    pageTransitionStyle,
    predictiveBackMode,
    activeAccentId,
    shapeOverride,
    fontFamilyName,
    fontFamilyFallback == null ? 0 : Object.hashAll(fontFamilyFallback!),
  );
}

/// 按视觉主题签名记忆化 `(ThemeData light, ThemeData dark)` 的有界 LRU 缓存。
class _ThemeDataMemoCache {
  _ThemeDataMemoCache._();

  static const int _maxEntries = 4;
  static final LinkedHashMap<
    _ThemeBuildCacheKey,
    ({ThemeData light, ThemeData dark})
  >
  _entries =
      LinkedHashMap<
        _ThemeBuildCacheKey,
        ({ThemeData light, ThemeData dark})
      >();

  static int _buildCount = 0;

  @visibleForTesting
  static int get debugBuildCount => _buildCount;

  @visibleForTesting
  static void clear() {
    _entries.clear();
    _buildCount = 0;
  }

  static ({ThemeData light, ThemeData dark}) getOrBuild({
    required ThemeVisualKey visualKey,
    List<String>? fontFamilyFallback,
    bool fullscreenSwipeBack = true,
    bool pageBackground = false,
    PageTransitionStyle pageTransitionStyle = PageTransitionStyle.slideParallax,
    PredictiveBackMode predictiveBackMode = PredictiveBackMode.nativeCard,
  }) {
    final normalizedFallback = fontFamilyFallback == null
        ? null
        : List<String>.unmodifiable(fontFamilyFallback);
    final cacheKey = _ThemeBuildCacheKey(
      activeSpec: visualKey.activeSpec,
      pureBlack: visualKey.pureBlack,
      effectiveSeedColorValue: visualKey.effectiveSeedColorValue,
      schemeVariant: visualKey.schemeVariant,
      m3eEnabled: visualKey.m3eEnabled,
      fullscreenSwipeBack: fullscreenSwipeBack,
      pageBackground: pageBackground,
      pageTransitionStyle: pageTransitionStyle,
      predictiveBackMode: predictiveBackMode,
      activeAccentId: visualKey.activeAccentId,
      shapeOverride: visualKey.shapeOverride,
      fontFamilyName: visualKey.fontFamilyName,
      fontFamilyFallback: normalizedFallback,
    );

    final effectiveShapes =
        (visualKey.shapeOverride ?? visualKey.activeSpec.shape).shapes;
    final cached = _entries.remove(cacheKey);
    if (cached != null) {
      // 命中缓存时同步更新全局圆角 token，确保切换回已缓存主题后一致
      UiShapes.current = effectiveShapes;
      _entries[cacheKey] = cached;
      return cached;
    }

    _buildCount++;
    final built = buildLightAndDarkThemes(
      spec: visualKey.activeSpec,
      mode: visualKey.mode,
      pureBlack: visualKey.pureBlack,
      seedColor: Color(visualKey.effectiveSeedColorValue),
      schemeVariant: visualKey.schemeVariant,
      m3eEnabled: visualKey.m3eEnabled,
      fullscreenSwipeBack: fullscreenSwipeBack,
      pageBackground: pageBackground,
      pageTransitionStyle: pageTransitionStyle,
      predictiveBackMode: predictiveBackMode,
      accentId: visualKey.activeAccentId,
      shapeOverride: visualKey.shapeOverride,
      fontFamily: visualKey.fontFamilyName,
      fontFamilyFallback: normalizedFallback,
    );
    _entries[cacheKey] = built;
    while (_entries.length > _maxEntries) {
      _entries.remove(_entries.keys.first);
    }
    return built;
  }
}

/// App Theme State
class ThemeState {
  final ThemeMode mode;
  final Color seedColor;
  final bool useDynamicColor;
  final AppFontFamily fontFamily;
  final DynamicSchemeVariant schemeVariant;

  /// 用户自定义颜色列表
  final List<Color> customColors;

  /// 系统动态色原始 primary（由 DynamicColorBuilder 提供）
  final Color? dynamicPrimary;

  /// AMOLED 纯黑深色模式
  final bool pureBlack;

  /// 无色相中性灰表面（开启时生成式主题切至 minimal）
  final bool neutralSurface;

  /// Material 3 Expressive 动效与组件形态开关
  final bool m3eEnabled;

  /// 当前选中的主题 ID（见 [ThemeRegistry]）
  final String selectedThemeId;

  /// 按主题族 ID 记忆的强调色 ID（或 `#RRGGBB` 自定义强调色）
  final Map<String, String> themeAccents;

  /// 圆角风格覆盖（null 表示跟随当前主题推荐）
  final ShapePreset? shapeOverride;

  /// 用户自定义 / 导入的主题列表
  final List<ThemeSpec> customThemes;

  /// 话题卡片显示配置
  final TopicCardDisplayConfig topicCardConfig;

  const ThemeState({
    required this.mode,
    required this.seedColor,
    this.useDynamicColor = false,
    this.fontFamily = AppFontFamily.system,
    this.schemeVariant = DynamicSchemeVariant.tonalSpot,
    this.customColors = const [],
    this.dynamicPrimary,
    this.pureBlack = false,
    this.neutralSurface = false,
    this.m3eEnabled = true,
    this.selectedThemeId = ThemeRegistry.materialId,
    this.themeAccents = const {},
    this.shapeOverride,
    this.customThemes = const [],
    this.topicCardConfig = TopicCardDisplayConfig.defaults,
  });

  /// 获取实际用于 ThemeData 的 fontFamily 字符串
  String? get fontFamilyName {
    switch (fontFamily) {
      case AppFontFamily.system:
        return null;
    }
  }

  /// 当前生效的主题定义；若原主题已删除则回退 Material。
  ThemeSpec get activeThemeSpec {
    final spec = ThemeRegistry.byId(selectedThemeId);
    if (neutralSurface && spec.id == ThemeRegistry.materialId) {
      return ThemeRegistry.minimal;
    }
    return spec;
  }

  /// 当前主题族记忆的强调色 ID（固定配色主题用）。
  String? get activeAccentId => themeAccents[activeThemeSpec.familyId];

  /// 当前生效的圆角预设。
  ShapePreset get effectiveShape => shapeOverride ?? activeThemeSpec.shape;

  /// 当前生效的圆角 token。
  UiShapes get effectiveShapes => effectiveShape.shapes;

  /// 有效种子色（动态色优先）。
  Color get effectiveSeedColor =>
      useDynamicColor ? (dynamicPrimary ?? seedColor) : seedColor;

  /// 视觉主题签名（排除 `topicCardConfig` / `customColors` 等非主题字段）。
  /// 供根部 `MainApp` 使用 `ref.watch(themeProvider.select((s) => s.themeVisualKey))`
  /// 或 `ref.watch(themeVisualKeyProvider)` 精准订阅。
  ThemeVisualKey get themeVisualKey => ThemeVisualKey(
    mode: mode,
    activeSpec: activeThemeSpec,
    pureBlack: pureBlack,
    effectiveSeedColorValue: effectiveSeedColor.toARGB32(),
    schemeVariant: schemeVariant,
    m3eEnabled: m3eEnabled,
    activeAccentId: activeAccentId,
    shapeOverride: shapeOverride,
    fontFamilyName: fontFamilyName,
  );

  /// 便捷构建当前状态对应的明暗两套 [ThemeData]（按视觉签名自动记忆化缓存）。
  /// [fontFamilyFallback] 保持由调用方传入 `SystemChineseFont.fontFamilyFallback`。
  ({ThemeData light, ThemeData dark}) buildThemes({
    List<String>? fontFamilyFallback,
  }) => themeVisualKey.buildThemes(fontFamilyFallback: fontFamilyFallback);

  /// 清理主题构建缓存（仅用于单元测试）。
  @visibleForTesting
  static void clearThemeCache() => _ThemeDataMemoCache.clear();

  /// 累计实际构建 `ThemeData` 的次数（仅用于单元测试）。
  @visibleForTesting
  static int get debugThemeBuildCount => _ThemeDataMemoCache.debugBuildCount;

  ThemeState copyWith({
    ThemeMode? mode,
    Color? seedColor,
    bool? useDynamicColor,
    AppFontFamily? fontFamily,
    DynamicSchemeVariant? schemeVariant,
    List<Color>? customColors,
    Color? dynamicPrimary,
    bool clearDynamicPrimary = false,
    bool? pureBlack,
    bool? neutralSurface,
    bool? m3eEnabled,
    String? selectedThemeId,
    Map<String, String>? themeAccents,
    ShapePreset? shapeOverride,
    bool clearShapeOverride = false,
    List<ThemeSpec>? customThemes,
    TopicCardDisplayConfig? topicCardConfig,
  }) {
    return ThemeState(
      mode: mode ?? this.mode,
      seedColor: seedColor ?? this.seedColor,
      useDynamicColor: useDynamicColor ?? this.useDynamicColor,
      fontFamily: fontFamily ?? this.fontFamily,
      schemeVariant: schemeVariant ?? this.schemeVariant,
      customColors: customColors ?? this.customColors,
      dynamicPrimary: clearDynamicPrimary
          ? null
          : (dynamicPrimary ?? this.dynamicPrimary),
      pureBlack: pureBlack ?? this.pureBlack,
      neutralSurface: neutralSurface ?? this.neutralSurface,
      m3eEnabled: m3eEnabled ?? this.m3eEnabled,
      selectedThemeId: selectedThemeId ?? this.selectedThemeId,
      themeAccents: themeAccents ?? this.themeAccents,
      shapeOverride: clearShapeOverride
          ? null
          : (shapeOverride ?? this.shapeOverride),
      customThemes: customThemes ?? this.customThemes,
      topicCardConfig: topicCardConfig ?? this.topicCardConfig,
    );
  }
}

/// App Theme Notifier
class ThemeNotifier extends StateNotifier<ThemeState> {
  static const String _themeModeKey = 'theme_mode';
  static const String _seedColorKey = 'seed_color';
  static const String _dynamicColorKey = 'use_dynamic_color';
  static const String _fontFamilyKey = 'font_family';
  static const String _schemeVariantKey = 'scheme_variant';
  static const String _customColorsKey = 'custom_colors';
  static const String _pureBlackKey = 'theme_pure_black';
  static const String _neutralSurfaceKey = 'theme_neutral_surface';
  static const String _m3eEnabledKey = 'theme_m3e_enabled';
  static const String _selectedThemeIdKey = 'selected_theme_id';
  static const String _themeAccentsKey = 'theme_accents';
  static const String _shapeOverrideKey = 'theme_shape_override';
  static const String _topicCardConfigKey = 'topic_card_display_config';

  final SharedPreferences _prefs;

  // Preset Colors
  static const List<Color> presetColors = [
    Colors.blue,
    Colors.purple,
    Colors.green,
    Colors.orange,
    Colors.pink,
    Colors.teal,
    Colors.red,
    Colors.indigo,
    Colors.amber,
    Colors.cyan,
  ];

  ThemeNotifier(this._prefs) : super(_loadTheme(_prefs));

  static ThemeState _loadTheme(SharedPreferences prefs) {
    // Load Mode
    final savedMode = prefs.getString(_themeModeKey);
    ThemeMode mode = ThemeMode.system;
    if (savedMode == 'light') {
      mode = ThemeMode.light;
    } else if (savedMode == 'dark') {
      mode = ThemeMode.dark;
    }

    // Load Color
    final savedColorValue = prefs.getInt(_seedColorKey);
    Color seedColor = Colors.blue;
    if (savedColorValue != null) {
      seedColor = Color(savedColorValue);
    }

    // Load Dynamic Color
    final useDynamicColor = prefs.getBool(_dynamicColorKey) ?? false;

    // Load Font Family. Legacy "miSans" values are intentionally treated as
    // system to keep release bundles lean.
    const fontFamily = AppFontFamily.system;

    // Load Scheme Variant
    final savedVariant = prefs.getString(_schemeVariantKey);
    DynamicSchemeVariant schemeVariant = DynamicSchemeVariant.tonalSpot;
    for (final v in DynamicSchemeVariant.values) {
      if (v.name == savedVariant) {
        schemeVariant = v;
        break;
      }
    }

    // Load Custom Colors
    final savedCustomColors = prefs.getStringList(_customColorsKey) ?? [];
    final customColors = savedCustomColors
        .map((s) => int.tryParse(s))
        .whereType<int>()
        .map(Color.new)
        .toList();

    // Load Custom Themes & register immediately before resolving selectedThemeId
    final customThemes = CustomThemes.decode(
      prefs.getString(CustomThemes.prefsKey),
    );
    ThemeRegistry.setCustom(customThemes);

    // Load Extended Theme Settings
    final pureBlack = prefs.getBool(_pureBlackKey) ?? false;
    final neutralSurface = prefs.getBool(_neutralSurfaceKey) ?? false;
    final m3eEnabled = prefs.getBool(_m3eEnabledKey) ?? true;

    final rawThemeId = prefs.getString(_selectedThemeIdKey);
    final selectedThemeId = rawThemeId != null
        ? ThemeRegistry.byId(rawThemeId).id
        : (neutralSurface
              ? ThemeRegistry.minimalId
              : ThemeRegistry.materialId);

    Map<String, String> themeAccents = const {};
    final rawAccents = prefs.getString(_themeAccentsKey);
    if (rawAccents != null && rawAccents.isNotEmpty) {
      try {
        final decoded = jsonDecode(rawAccents);
        if (decoded is Map) {
          themeAccents = {
            for (final e in decoded.entries)
              if (e.key is String && e.value is String)
                e.key as String: e.value as String,
          };
        }
      } catch (_) {}
    }

    final rawShape = prefs.getString(_shapeOverrideKey);
    final shapeOverride = rawShape == null
        ? null
        : ShapePreset.values.asNameMap()[rawShape];

    TopicCardDisplayConfig topicCardConfig = TopicCardDisplayConfig.defaults;
    final rawCardConfig = prefs.getString(_topicCardConfigKey);
    if (rawCardConfig != null && rawCardConfig.isNotEmpty) {
      try {
        final decoded = jsonDecode(rawCardConfig);
        if (decoded is Map<String, dynamic>) {
          topicCardConfig = TopicCardDisplayConfig.fromJson(decoded);
        }
      } catch (_) {}
    }

    return ThemeState(
      mode: mode,
      seedColor: seedColor,
      useDynamicColor: useDynamicColor,
      fontFamily: fontFamily,
      schemeVariant: schemeVariant,
      customColors: customColors,
      pureBlack: pureBlack,
      neutralSurface: neutralSurface,
      m3eEnabled: m3eEnabled,
      selectedThemeId: selectedThemeId,
      themeAccents: themeAccents,
      shapeOverride: shapeOverride,
      customThemes: List.unmodifiable(customThemes),
      topicCardConfig: topicCardConfig,
    );
  }

  Future<void> setThemeMode(ThemeMode mode) async {
    state = state.copyWith(mode: mode);
    String value = 'system';
    if (mode == ThemeMode.light) {
      value = 'light';
    } else if (mode == ThemeMode.dark) {
      value = 'dark';
    }
    await _prefs.setString(_themeModeKey, value);
  }

  Future<void> setSeedColor(Color color) async {
    state = state.copyWith(seedColor: color, useDynamicColor: false);
    await _prefs.setInt(_seedColorKey, color.toARGB32());
    await _prefs.setBool(_dynamicColorKey, false);
  }

  Future<void> setUseDynamicColor(bool value) async {
    state = state.copyWith(useDynamicColor: value);
    await _prefs.setBool(_dynamicColorKey, value);
  }

  void setDynamicPrimary(Color? color) {
    if (state.dynamicPrimary != color) {
      state = state.copyWith(
        dynamicPrimary: color,
        clearDynamicPrimary: color == null,
      );
    }
  }

  Future<void> setSchemeVariant(DynamicSchemeVariant variant) async {
    state = state.copyWith(schemeVariant: variant);
    await _prefs.setString(_schemeVariantKey, variant.name);
  }

  Future<void> addCustomColor(Color color) async {
    final newColors = [...state.customColors, color];
    state = state.copyWith(customColors: newColors);
    await _saveCustomColors(newColors);
  }

  Future<void> removeCustomColor(Color color) async {
    final newColors = state.customColors
        .where((c) => c.toARGB32() != color.toARGB32())
        .toList();
    state = state.copyWith(customColors: newColors);
    if (state.seedColor.toARGB32() == color.toARGB32() &&
        !state.useDynamicColor) {
      await setSeedColor(Colors.blue);
    }
    await _saveCustomColors(newColors);
  }

  Future<void> _saveCustomColors(List<Color> colors) async {
    await _prefs.setStringList(
      _customColorsKey,
      colors.map((c) => c.toARGB32().toString()).toList(),
    );
  }

  Future<void> setFontFamily(AppFontFamily fontFamily) async {
    state = state.copyWith(fontFamily: fontFamily);
    switch (fontFamily) {
      case AppFontFamily.system:
        await _prefs.setString(_fontFamilyKey, 'system');
    }
  }

  Future<void> setPureBlack(bool value) async {
    state = state.copyWith(pureBlack: value);
    await _prefs.setBool(_pureBlackKey, value);
  }

  Future<void> setNeutralSurface(bool value) async {
    final active = state.activeThemeSpec;
    final nextThemeId = active.isGenerated
        ? (value ? ThemeRegistry.minimalId : ThemeRegistry.materialId)
        : state.selectedThemeId;
    state = state.copyWith(
      neutralSurface: value,
      selectedThemeId: nextThemeId,
    );
    await _prefs.setBool(_neutralSurfaceKey, value);
    await _prefs.setString(_selectedThemeIdKey, nextThemeId);
  }

  Future<void> setM3eEnabled(bool value) async {
    state = state.copyWith(m3eEnabled: value);
    await _prefs.setBool(_m3eEnabledKey, value);
  }

  Future<void> setSelectedTheme(String themeId) async {
    final resolved = ThemeRegistry.byId(themeId);
    final nextNeutral = resolved.isGenerated
        ? resolved.surface == GeneratedSurface.neutral
        : state.neutralSurface;
    state = state.copyWith(
      selectedThemeId: resolved.id,
      neutralSurface: nextNeutral,
    );
    await _prefs.setString(_selectedThemeIdKey, resolved.id);
    await _prefs.setBool(_neutralSurfaceKey, nextNeutral);
  }

  Future<void> setThemeAccent(String familyId, String? accentId) async {
    final updated = Map<String, String>.from(state.themeAccents);
    if (accentId == null || accentId.isEmpty) {
      updated.remove(familyId);
    } else {
      updated[familyId] = accentId;
    }
    state = state.copyWith(themeAccents: Map.unmodifiable(updated));
    await _prefs.setString(_themeAccentsKey, jsonEncode(updated));
  }

  Future<void> setShapeOverride(ShapePreset? preset) async {
    state = state.copyWith(
      shapeOverride: preset,
      clearShapeOverride: preset == null,
    );
    if (preset == null) {
      await _prefs.remove(_shapeOverrideKey);
    } else {
      await _prefs.setString(_shapeOverrideKey, preset.name);
    }
  }

  Future<void> setTopicCardConfig(TopicCardDisplayConfig config) async {
    state = state.copyWith(topicCardConfig: config);
    await _prefs.setString(_topicCardConfigKey, jsonEncode(config.toJson()));
  }

  Future<ThemeSpec> saveCustomTheme(ThemeSpec spec) async {
    final normalized = spec.copyWith(
      group: ThemeGroup.custom,
      clearFamily: true,
    );
    final updated = [...state.customThemes];
    final idx = updated.indexWhere((t) => t.id == normalized.id);
    if (idx >= 0) {
      updated[idx] = normalized;
    } else {
      updated.add(normalized);
    }
    ThemeRegistry.setCustom(updated);
    state = state.copyWith(customThemes: List.unmodifiable(updated));
    await _prefs.setString(CustomThemes.prefsKey, CustomThemes.encode(updated));
    return normalized;
  }

  Future<void> deleteCustomTheme(String id) async {
    final updated = state.customThemes.where((t) => t.id != id).toList();
    ThemeRegistry.setCustom(updated);
    final deletedActive = state.selectedThemeId == id;
    final nextThemeId = deletedActive
        ? ThemeRegistry.materialId
        : state.selectedThemeId;
    state = state.copyWith(
      customThemes: List.unmodifiable(updated),
      selectedThemeId: nextThemeId,
      neutralSurface: deletedActive ? false : state.neutralSurface,
    );
    await _prefs.setString(CustomThemes.prefsKey, CustomThemes.encode(updated));
    if (deletedActive) {
      await _prefs.setString(_selectedThemeIdKey, nextThemeId);
      await _prefs.setBool(_neutralSurfaceKey, false);
    }
  }

  Future<ThemeSpec> importCustomTheme(
    String rawJson, {
    bool selectAfterImport = true,
  }) async {
    final existingIds = {for (final s in ThemeRegistry.all) s.id};
    final imported = CustomThemes.importFrom(rawJson, existingIds: existingIds);
    final saved = await saveCustomTheme(imported);
    if (selectAfterImport) {
      await setSelectedTheme(saved.id);
    }
    return saved;
  }

  String exportCustomTheme(ThemeSpec spec) => CustomThemes.export(spec);

  /// 重置外观选项至默认值（保留用户已保存的自定义主题，避免误删创作内容）。
  Future<void> resetAppearance() async {
    state = state.copyWith(
      mode: ThemeMode.system,
      seedColor: Colors.blue,
      useDynamicColor: false,
      schemeVariant: DynamicSchemeVariant.tonalSpot,
      pureBlack: false,
      neutralSurface: false,
      m3eEnabled: true,
      selectedThemeId: ThemeRegistry.materialId,
      themeAccents: const {},
      clearShapeOverride: true,
      topicCardConfig: TopicCardDisplayConfig.defaults,
    );
    await _prefs.setString(_themeModeKey, 'system');
    await _prefs.setInt(_seedColorKey, Colors.blue.toARGB32());
    await _prefs.setBool(_dynamicColorKey, false);
    await _prefs.setString(
      _schemeVariantKey,
      DynamicSchemeVariant.tonalSpot.name,
    );
    await _prefs.setBool(_pureBlackKey, false);
    await _prefs.setBool(_neutralSurfaceKey, false);
    await _prefs.setBool(_m3eEnabledKey, true);
    await _prefs.setString(_selectedThemeIdKey, ThemeRegistry.materialId);
    await _prefs.remove(_themeAccentsKey);
    await _prefs.remove(_shapeOverrideKey);
    await _prefs.remove(_topicCardConfigKey);
  }
}

/// SharedPreferences Provider
final sharedPreferencesProvider = Provider<SharedPreferences>((ref) {
  throw UnimplementedError();
});

/// Theme Provider
final themeProvider = StateNotifierProvider<ThemeNotifier, ThemeState>((ref) {
  final prefs = ref.watch(sharedPreferencesProvider);
  return ThemeNotifier(prefs);
});

/// 仅供 `MainApp` 订阅的视觉主题签名 Provider。
///
/// 修改 `topicCardConfig`（卡片字号滑块/字段开关）或 `customColors` 等无关字段时，
/// [ThemeVisualKey] 保持相等，不会触发 `MainApp` 重建或 `ThemeData` 重算。
final themeVisualKeyProvider = Provider<ThemeVisualKey>((ref) {
  return ref.watch(themeProvider.select((s) => s.themeVisualKey));
});
