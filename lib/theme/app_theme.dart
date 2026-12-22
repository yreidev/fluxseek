import 'package:app_icons/app_icons.dart';
import 'package:common_ui/common_ui.dart';
import 'package:cupertino_ui/cupertino_ui.dart'
    show CupertinoPageTransitionsBuilder;
import 'package:m3e_ui/m3e_ui.dart';
import 'package:material_ui/material_ui.dart';

import '../services/fonts/font_catalog.dart';
import '../widgets/common/fullscreen_swipe_back.dart';
import 'app_colors.dart';
import 'shape_presets.dart';
import 'style_decorations.dart';
import 'theme_resolver.dart';
import 'theme_spec.dart';
import 'theme_style.dart';

/// 旧 Material 的兼容层会重建 IconTheme，需要在其内部恢复应用的图标主题。
class AppThemeBridge extends StatelessWidget {
  const AppThemeBridge({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    final icons = appIconThemeDefaults.merge(Theme.of(context).iconTheme);
    // ignore: deprecated_member_use
    return MaterialUiCompatibilityBridge(
      child: IconTheme(data: icons, child: child),
    );
  }
}

/// 页面转场装配：全平台支持 5 档高跟手转场（横向视差 / 景深卡片 / 静止覆盖 /
/// 缩放淡入 / 无动画），主力风格全程零整页 saveLayer；Android 同时响应三档预测式
/// 返回模式（原生卡片 / 跟随当前转场 / 关闭），移动端支持全屏侧滑返回。
PageTransitionsTheme _buildPageTransitionsTheme({
  required bool fullscreenSwipeBack,
  required PageTransitionStyle pageTransitionStyle,
  required PredictiveBackMode predictiveBackMode,
}) {
  final androidInner = PredictiveBackCupertinoPageTransitionsBuilder(
    style: pageTransitionStyle,
    predictiveBackMode: predictiveBackMode,
  );
  final PageTransitionsBuilder androidBuilder = fullscreenSwipeBack
      ? FullscreenSwipeBackTransitionsBuilder(androidInner)
      : androidInner;

  final PageTransitionsBuilder desktopBuilder =
      pageTransitionStyle == PageTransitionStyle.slideParallax
      ? const CupertinoPageTransitionsBuilder()
      : AppPageTransitionsBuilder(style: pageTransitionStyle);

  final PageTransitionsBuilder iosBuilder;
  if (pageTransitionStyle == PageTransitionStyle.slideParallax) {
    iosBuilder = fullscreenSwipeBack
        ? const FullscreenSwipeBackTransitionsBuilder(
            CupertinoPageTransitionsBuilder(),
          )
        : const CupertinoPageTransitionsBuilder();
  } else {
    iosBuilder = FullscreenSwipeBackTransitionsBuilder(
      AppPageTransitionsBuilder(style: pageTransitionStyle),
      edgeOnly: !fullscreenSwipeBack,
    );
  }

  return PageTransitionsTheme(
    builders: <TargetPlatform, PageTransitionsBuilder>{
      TargetPlatform.android: InterruptiblePageTransitionsBuilder(
        androidBuilder,
      ),
      TargetPlatform.iOS: InterruptiblePageTransitionsBuilder(iosBuilder),
      TargetPlatform.macOS: InterruptiblePageTransitionsBuilder(desktopBuilder),
      TargetPlatform.windows: InterruptiblePageTransitionsBuilder(
        desktopBuilder,
      ),
      TargetPlatform.linux: InterruptiblePageTransitionsBuilder(desktopBuilder),
    },
  );
}

/// M3E 按钮按压形变：常规态胶囊圆角，按下时收成小圆角方（8dp）。
ButtonStyle _m3ePressedShapeStyle(UiShapes shapes) => ButtonStyle(
  animationDuration: const Duration(milliseconds: 180),
  shape: WidgetStateProperty.resolveWith(
    (states) => states.contains(WidgetState.pressed)
        ? RoundedSuperellipseBorder(borderRadius: shapes.borderRadius(8))
        : RoundedSuperellipseBorder(
            borderRadius: BorderRadius.all(shapes.radius(9999)),
          ),
  ),
);

/// M3E 图标按钮形变：pressed > selected > default。
ButtonStyle _m3eIconButtonShapeStyle(UiShapes shapes) => ButtonStyle(
  animationDuration: const Duration(milliseconds: 180),
  shape: WidgetStateProperty.resolveWith((states) {
    if (states.contains(WidgetState.pressed)) {
      return RoundedSuperellipseBorder(borderRadius: shapes.borderRadius(8));
    }
    if (states.contains(WidgetState.selected)) {
      return RoundedSuperellipseBorder(borderRadius: shapes.borderRadius(12));
    }
    return RoundedSuperellipseBorder(
      borderRadius: BorderRadius.all(shapes.radius(9999)),
    );
  }),
);

/// 图标按钮的统一配色：操作图标一律用次要色，选中态用选中 token。
ButtonStyle _iconButtonColors(ColorScheme scheme, UiEmphasis emphasis) =>
    IconButton.styleFrom(foregroundColor: scheme.onSurfaceVariant).copyWith(
      foregroundColor: WidgetStateProperty.resolveWith((states) {
        if (states.contains(WidgetState.disabled)) {
          return scheme.onSurface.withValues(alpha: 0.38);
        }
        if (states.contains(WidgetState.selected)) return emphasis.selected;
        return scheme.onSurfaceVariant;
      }),
    );

/// 统一构建三档输入框风格（填充 / 描边 / 下划线），保证 TextField 与
/// AppDropdownFormField 在全主题与明暗/纯黑模式下视觉一致。
InputDecorationThemeData _buildInputDecorationTheme(
  ColorScheme scheme,
  UiShapes shapes,
  InputStyle inputStyle,
  Color control,
) {
  final isDark = scheme.brightness == Brightness.dark;
  final floatingLabelStyle = WidgetStateTextStyle.resolveWith((states) {
    if (states.contains(WidgetState.error)) {
      return TextStyle(color: scheme.error);
    }
    if (states.contains(WidgetState.focused)) {
      return TextStyle(color: control);
    }
    if (states.contains(WidgetState.disabled)) {
      return TextStyle(color: scheme.onSurface.withValues(alpha: 0.38));
    }
    return TextStyle(color: scheme.onSurfaceVariant);
  });
  final hintStyle = TextStyle(
    color: scheme.onSurfaceVariant.withValues(alpha: 0.72),
  );

  switch (inputStyle) {
    case InputStyle.filled:
      final radius = shapes.borderRadius(12);
      RoundedSuperellipseInputBorder border(BorderSide side) =>
          RoundedSuperellipseInputBorder(borderRadius: radius, borderSide: side);
      return InputDecorationThemeData(
        filled: true,
        fillColor: WidgetStateColor.resolveWith((states) {
          if (states.contains(WidgetState.disabled)) {
            return scheme.onSurface.withValues(alpha: 0.03);
          }
          if (states.contains(WidgetState.error)) {
            return scheme.errorContainer.withValues(
              alpha: isDark ? 0.22 : 0.28,
            );
          }
          if (states.contains(WidgetState.hovered)) {
            return scheme.onSurface.withValues(alpha: isDark ? 0.10 : 0.08);
          }
          if (states.contains(WidgetState.focused)) {
            return scheme.onSurface.withValues(alpha: isDark ? 0.09 : 0.07);
          }
          return scheme.onSurface.withValues(alpha: isDark ? 0.07 : 0.055);
        }),
        contentPadding: const EdgeInsets.symmetric(
          horizontal: 14,
          vertical: 13,
        ),
        border: border(BorderSide.none),
        enabledBorder: border(BorderSide.none),
        disabledBorder: border(BorderSide.none),
        focusedBorder: border(BorderSide(color: control, width: 1.5)),
        errorBorder: border(BorderSide(color: scheme.error, width: 1.2)),
        focusedErrorBorder: border(BorderSide(color: scheme.error, width: 1.6)),
        floatingLabelStyle: floatingLabelStyle,
        hintStyle: hintStyle,
      );
    case InputStyle.outlined:
      final radius = shapes.borderRadius(10);
      RoundedSuperellipseInputBorder border(BorderSide side) =>
          RoundedSuperellipseInputBorder(borderRadius: radius, borderSide: side);
      return InputDecorationThemeData(
        filled: false,
        contentPadding: const EdgeInsets.symmetric(
          horizontal: 14,
          vertical: 13,
        ),
        border: border(BorderSide(color: scheme.outlineVariant)),
        enabledBorder: border(BorderSide(color: scheme.outlineVariant)),
        disabledBorder: border(
          BorderSide(color: scheme.outlineVariant.withValues(alpha: 0.5)),
        ),
        focusedBorder: border(BorderSide(color: control, width: 1.5)),
        errorBorder: border(BorderSide(color: scheme.error, width: 1.2)),
        focusedErrorBorder: border(BorderSide(color: scheme.error, width: 1.6)),
        floatingLabelStyle: floatingLabelStyle,
        hintStyle: hintStyle,
      );
    case InputStyle.underline:
      return InputDecorationThemeData(
        filled: false,
        border: UnderlineInputBorder(
          borderSide: BorderSide(color: scheme.outline),
        ),
        enabledBorder: UnderlineInputBorder(
          borderSide: BorderSide(color: scheme.outline),
        ),
        disabledBorder: UnderlineInputBorder(
          borderSide: BorderSide(color: scheme.outlineVariant),
        ),
        focusedBorder: UnderlineInputBorder(
          borderSide: BorderSide(color: control, width: 1.5),
        ),
        errorBorder: UnderlineInputBorder(
          borderSide: BorderSide(color: scheme.error, width: 1.2),
        ),
        focusedErrorBorder: UnderlineInputBorder(
          borderSide: BorderSide(color: scheme.error, width: 1.6),
        ),
        floatingLabelStyle: floatingLabelStyle,
        hintStyle: hintStyle,
      );
  }
}

CheckboxThemeData _buildCheckboxTheme(
  ColorScheme scheme,
  UiShapes shapes,
  Color control,
  Color onControl,
) => CheckboxThemeData(
  shape: RoundedSuperellipseBorder(borderRadius: shapes.borderRadius(5)),
  side: WidgetStateBorderSide.resolveWith((states) {
    if (states.contains(WidgetState.selected)) return null;
    if (states.contains(WidgetState.disabled)) {
      return BorderSide(
        color: scheme.onSurface.withValues(alpha: 0.38),
        width: 1.6,
      );
    }
    return BorderSide(color: scheme.outline, width: 1.6);
  }),
  fillColor: WidgetStateProperty.resolveWith((states) {
    if (states.contains(WidgetState.disabled)) {
      return states.contains(WidgetState.selected)
          ? scheme.onSurface.withValues(alpha: 0.38)
          : Colors.transparent;
    }
    if (states.contains(WidgetState.selected)) return control;
    return Colors.transparent;
  }),
  checkColor: WidgetStatePropertyAll(onControl),
);

RadioThemeData _buildRadioTheme(ColorScheme scheme, Color control) =>
    RadioThemeData(
      fillColor: WidgetStateProperty.resolveWith((states) {
        if (states.contains(WidgetState.disabled)) {
          return scheme.onSurface.withValues(alpha: 0.38);
        }
        if (states.contains(WidgetState.selected)) return control;
        return scheme.onSurfaceVariant;
      }),
    );

DropdownMenuThemeData _buildDropdownMenuTheme(
  ColorScheme scheme,
  UiShapes shapes,
  InputDecorationThemeData inputTheme, {
  Color? surfaceColor,
  double? elevation,
  BorderSide side = BorderSide.none,
}) => DropdownMenuThemeData(
  inputDecorationTheme: inputTheme,
  menuStyle: MenuStyle(
    backgroundColor: WidgetStatePropertyAll(
      surfaceColor ?? scheme.surfaceContainerLow,
    ),
    surfaceTintColor: const WidgetStatePropertyAll(Colors.transparent),
    elevation: WidgetStatePropertyAll(elevation ?? 6),
    shadowColor: WidgetStatePropertyAll(scheme.shadow.withValues(alpha: 0.22)),
    padding: const WidgetStatePropertyAll(EdgeInsets.all(6)),
    shape: WidgetStatePropertyAll(
      RoundedSuperellipseBorder(
        borderRadius: shapes.borderRadius(16),
        side: side,
      ),
    ),
  ),
);

/// 组装单侧亮度（light 或 dark）的 [ThemeData]。
///
/// 两侧必须对称注册 [M3eFlags]、[AppColors]、[UiShapes]、[UiEmphasis]、
/// [ThemeStyle]、[SegmentedCardStyle]，避免明暗切换时 `ThemeData.lerp`
/// 单边缺失产生瞬时跳变。
ThemeData buildAppTheme({
  required ColorScheme scheme,
  required AppColors colors,
  required UiShapes shapes,
  required ThemeStyle style,
  required bool m3eEnabled,
  bool fullscreenSwipeBack = true,
  bool pageBackground = false,
  PageTransitionStyle pageTransitionStyle = PageTransitionStyle.slideParallax,
  PredictiveBackMode predictiveBackMode = PredictiveBackMode.nativeCard,
  String? fontFamily,
  List<String>? fontFamilyFallback,
}) {
  final fullShape = RoundedSuperellipseBorder(
    borderRadius: BorderRadius.all(shapes.radius(9999)),
  );
  final roundButtonStyle = ButtonStyle(
    shape: WidgetStatePropertyAll(fullShape),
  );
  final buttonStyle = m3eEnabled
      ? _m3ePressedShapeStyle(shapes)
      : roundButtonStyle;
  final inkControls = style.controls == ControlStyle.ink;
  final emphasisColor = inkControls ? scheme.onSurface : scheme.primary;
  final onEmphasisColor = inkControls ? scheme.surface : scheme.onPrimary;
  final emphasis = UiEmphasis(accent: emphasisColor, selected: emphasisColor);
  final baseInputTheme = _buildInputDecorationTheme(
    scheme,
    shapes,
    InputStyle.filled,
    emphasisColor,
  );

  final base = ThemeData(
    colorScheme: scheme,
    useMaterial3: true,
    fontFamily: fontFamily,
    // 仅注入 fontFamilyFallback，不调用 chinese_font_library 的
    // ThemeData.useSystemChineseFont（避免覆盖 Android OEM 字体导致偏粗）。
    fontFamilyFallback: fontFamilyFallback,
    // 页面背景（自定义背景、主题纹理）：脚手架让出底色，由各页面独立的
    // 背景层显示；阅读内容通过 PageBackgroundScope 选择透明填充。
    scaffoldBackgroundColor: pageBackground ? Colors.transparent : null,
    pageTransitionsTheme: _buildPageTransitionsTheme(
      fullscreenSwipeBack: fullscreenSwipeBack,
      pageTransitionStyle: pageTransitionStyle,
      predictiveBackMode: predictiveBackMode,
    ),
    iconTheme: appIconThemeDefaults.copyWith(color: scheme.onSurface),
    primaryIconTheme: appIconThemeDefaults.copyWith(color: scheme.onPrimary),
    appBarTheme: AppBarThemeData(
      iconTheme: appIconThemeDefaults.copyWith(color: emphasis.accent),
      actionsIconTheme: appIconThemeDefaults.copyWith(color: emphasis.accent),
    ),
    listTileTheme: ListTileThemeData(iconColor: emphasis.accent),
    extensions: [
      M3eFlags(enabled: m3eEnabled),
      colors,
      shapes,
      emphasis,
      style,
      SegmentedCardStyle(
        mode: switch (style.surfaces) {
          SurfaceStyle.filled => SegmentedCardMode.segmented,
          SurfaceStyle.outlined ||
          SurfaceStyle.raised => SegmentedCardMode.outlined,
          SurfaceStyle.flat => SegmentedCardMode.flat,
        },
        background: style.surfaces == SurfaceStyle.raised
            ? raisedSurfaceColor(scheme)
            : null,
      ),
    ],
    // year2023: false 启用进度条/滑块的 M3E 翻新；circularTrackPadding 归零
    // 避免小尺寸加载圈被默认 4dp 内边距压缩。
    progressIndicatorTheme: ProgressIndicatorThemeData(
      // ignore: deprecated_member_use
      year2023: !m3eEnabled,
      circularTrackPadding: EdgeInsets.zero,
    ),
    sliderTheme: SliderThemeData(
      // ignore: deprecated_member_use
      year2023: !m3eEnabled,
    ),
    filledButtonTheme: FilledButtonThemeData(style: buttonStyle),
    elevatedButtonTheme: ElevatedButtonThemeData(style: buttonStyle),
    outlinedButtonTheme: OutlinedButtonThemeData(style: buttonStyle),
    textButtonTheme: TextButtonThemeData(style: buttonStyle),
    iconButtonTheme: IconButtonThemeData(
      style: (m3eEnabled ? _m3eIconButtonShapeStyle(shapes) : roundButtonStyle)
          .merge(_iconButtonColors(scheme, emphasis)),
    ),
    navigationBarTheme: NavigationBarThemeData(indicatorShape: fullShape),
    navigationRailTheme: NavigationRailThemeData(indicatorShape: fullShape),
    tooltipTheme: TooltipThemeData(
      decoration: ShapeDecoration(
        color: scheme.inverseSurface,
        shape: RoundedSuperellipseBorder(borderRadius: shapes.borderRadius(4)),
      ),
      textStyle: TextStyle(color: scheme.onInverseSurface),
    ),
    dialogTheme: DialogThemeData(
      shape: RoundedSuperellipseBorder(
        borderRadius: BorderRadius.all(shapes.radius(28)),
      ),
    ),
    bottomSheetTheme: BottomSheetThemeData(
      shape: RoundedSuperellipseBorder(
        borderRadius: BorderRadius.vertical(top: shapes.radius(28)),
      ),
    ),
    floatingActionButtonTheme: FloatingActionButtonThemeData(
      shape: RoundedSuperellipseBorder(
        borderRadius: BorderRadius.all(shapes.radius(16)),
      ),
    ),
    segmentedButtonTheme: SegmentedButtonThemeData(style: roundButtonStyle),
    searchBarTheme: SearchBarThemeData(
      shape: WidgetStatePropertyAll(fullShape),
    ),
    chipTheme: ChipThemeData(
      shape: RoundedSuperellipseBorder(borderRadius: shapes.borderRadius(8)),
    ),
    snackBarTheme: SnackBarThemeData(
      shape: RoundedSuperellipseBorder(borderRadius: shapes.borderRadius(4)),
    ),
    menuTheme: MenuThemeData(
      style: MenuStyle(
        shape: WidgetStatePropertyAll(
          RoundedSuperellipseBorder(borderRadius: shapes.borderRadius(4)),
        ),
      ),
    ),
    cardTheme: CardThemeData(
      elevation: 0,
      shape: RoundedSuperellipseBorder(borderRadius: shapes.borderRadius(12)),
      color: scheme.surfaceContainerLow,
      margin: EdgeInsets.zero,
    ),
    popupMenuTheme: PopupMenuThemeData(
      shape: RoundedSuperellipseBorder(borderRadius: shapes.borderRadius(20)),
      elevation: 3,
      color: scheme.surfaceContainerLow,
      surfaceTintColor: Colors.transparent,
      menuPadding: const EdgeInsets.symmetric(vertical: 8),
    ),
    inputDecorationTheme: baseInputTheme,
    checkboxTheme: _buildCheckboxTheme(
      scheme,
      shapes,
      emphasisColor,
      onEmphasisColor,
    ),
    radioTheme: _buildRadioTheme(scheme, emphasisColor),
    dropdownMenuTheme: _buildDropdownMenuTheme(
      scheme,
      shapes,
      baseInputTheme,
      side: BorderSide(color: scheme.outlineVariant.withValues(alpha: 0.32)),
    ),
  );

  final themed = style.hasMaterialComponents
      ? base
      : _applyStyle(base, scheme, shapes, style, buttonStyle);
  return pageBackground ? _revealPageBackground(themed, scheme) : themed;
}

/// 有页面背景时，页面级的栏让背景透出来：
/// - 标题栏平时透明，内容滚到它下面时（scrolledUnder）才换成不透明底色；
/// - 底部导航透明（底下由 [PageBackdrop] 垫一层对齐的背景副本）；
/// - 侧边导航与内容并排、不重叠，直接透明。
ThemeData _revealPageBackground(ThemeData theme, ColorScheme scheme) {
  final opaque = theme.appBarTheme.backgroundColor ?? scheme.surface;
  return theme.copyWith(
    appBarTheme: theme.appBarTheme.copyWith(
      backgroundColor: WidgetStateColor.resolveWith(
        (states) => states.contains(WidgetState.scrolledUnder)
            ? opaque
            : Colors.transparent,
      ),
    ),
    navigationBarTheme: theme.navigationBarTheme.copyWith(
      backgroundColor: Colors.transparent,
    ),
    navigationRailTheme: theme.navigationRailTheme.copyWith(
      backgroundColor: Colors.transparent,
    ),
  );
}

/// 标题字体的候选链：宋体 / 等宽 / 字体目录里的字体，带各平台回退。
(String, List<String>, String?)? _titleFontChain(String? titleFont) {
  if (titleFont == null) return null;
  final candidates = switch (titleFont) {
    'serif' => <String>[
      ?FontCatalog.cachedById('source-han-serif')?.family,
      'Songti SC',
      'STSong',
      'Noto Serif CJK SC',
      'Noto Serif SC',
      'SimSun',
    ],
    'mono' => <String>['FiraCode', 'Menlo', 'Consolas'],
    final id => <String>[?FontCatalog.cachedById(id)?.family],
  };
  if (candidates.isEmpty) return null;
  final generic = switch (titleFont) {
    'serif' => 'serif',
    'mono' => 'monospace',
    _ => null,
  };
  return (candidates.first, candidates.skip(1).toList(), generic);
}

TextStyle? _titleFont(TextStyle? style, String? titleFont) {
  final chain = _titleFontChain(titleFont);
  if (style == null || chain == null) return style;
  final (family, rest, generic) = chain;
  return style.copyWith(
    fontFamily: family,
    fontFamilyFallback: [
      ...rest,
      ?style.fontFamily,
      ...?style.fontFamilyFallback,
      ?generic,
    ],
  );
}

/// 按界面风格调整组件主题（Material 风格不经过这里，外观保持不变）。
ThemeData _applyStyle(
  ThemeData base,
  ColorScheme scheme,
  UiShapes shapes,
  ThemeStyle style,
  ButtonStyle buttonStyle,
) {
  final ink = style.controls == ControlStyle.ink;
  final control = ink ? scheme.onSurface : scheme.primary;
  final onControl = ink ? scheme.surface : scheme.onPrimary;
  final hairline = scheme.outlineVariant;
  final filled = style.surfaces == SurfaceStyle.filled;
  final cardColor = switch (style.surfaces) {
    SurfaceStyle.filled => base.cardTheme.color,
    SurfaceStyle.outlined => scheme.surface,
    SurfaceStyle.flat => Colors.transparent,
    SurfaceStyle.raised => raisedSurfaceColor(scheme),
  };
  final overlayColor = switch (style.surfaces) {
    SurfaceStyle.filled => null,
    SurfaceStyle.outlined => scheme.surface,
    SurfaceStyle.flat => scheme.surfaceContainerLowest,
    SurfaceStyle.raised => raisedOverlayColor(scheme),
  };
  final barColor = filled ? null : scheme.surface;
  final elevation = style.shadows ? null : 0.0;
  final hairlineSide = BorderSide(color: hairline);

  WidgetStateProperty<Color?> selectedColor(Color on, Color? off) =>
      WidgetStateProperty.resolveWith(
        (s) => s.contains(WidgetState.selected) ? on : off,
      );

  final navTint = style.navIndicator == NavIndicatorStyle.tint;
  final navBar = style.navIndicator == NavIndicatorStyle.bar;
  final navIndicatorColor = switch (style.navIndicator) {
    NavIndicatorStyle.pill => null,
    NavIndicatorStyle.tint => scheme.onSurface.withValues(alpha: 0.08),
    NavIndicatorStyle.bar => scheme.primary,
  };
  final ShapeBorder? navIndicatorShape = switch (style.navIndicator) {
    NavIndicatorStyle.pill => null,
    NavIndicatorStyle.tint => RoundedSuperellipseBorder(
      borderRadius: shapes.borderRadius(10),
    ),
    NavIndicatorStyle.bar => const ShortBarIndicatorShape(),
  };
  final navIconTheme = WidgetStateProperty.resolveWith(
    (s) => IconThemeData(
      color: s.contains(WidgetState.selected)
          ? scheme.onSurface
          : scheme.onSurfaceVariant,
    ),
  );
  final navLabel = WidgetStateProperty.resolveWith(
    (s) => TextStyle(
      fontSize: 12,
      color: s.contains(WidgetState.selected)
          ? scheme.onSurface
          : scheme.onSurfaceVariant,
      fontWeight: s.contains(WidgetState.selected)
          ? FontWeight.w600
          : FontWeight.w400,
    ),
  );

  final styledInputTheme = _buildInputDecorationTheme(
    scheme,
    shapes,
    style.inputs,
    control,
  );

  final textTheme = base.textTheme.copyWith(
    displayLarge: _titleFont(base.textTheme.displayLarge, style.titleFont),
    displayMedium: _titleFont(base.textTheme.displayMedium, style.titleFont),
    displaySmall: _titleFont(base.textTheme.displaySmall, style.titleFont),
    headlineLarge: _titleFont(base.textTheme.headlineLarge, style.titleFont),
    headlineMedium: _titleFont(base.textTheme.headlineMedium, style.titleFont),
    headlineSmall: _titleFont(base.textTheme.headlineSmall, style.titleFont),
    titleLarge: _titleFont(base.textTheme.titleLarge, style.titleFont),
  );

  return base.copyWith(
    textTheme: textTheme,
    dividerTheme: DividerThemeData(color: hairline, thickness: 0.6, space: 1),
    appBarTheme: base.appBarTheme.copyWith(
      backgroundColor: scheme.surface,
      surfaceTintColor: Colors.transparent,
      scrolledUnderElevation: style.shadows ? null : 0,
    ),
    listTileTheme: ink
        ? base.listTileTheme.copyWith(iconColor: scheme.onSurfaceVariant)
        : null,
    cardTheme: base.cardTheme.copyWith(
      color: cardColor,
      elevation: 0,
      shape: RoundedSuperellipseBorder(
        borderRadius: shapes.borderRadius(12),
        side: filled ? BorderSide.none : hairlineSide,
      ),
    ),
    dialogTheme: base.dialogTheme.copyWith(
      backgroundColor: overlayColor,
      surfaceTintColor: Colors.transparent,
      elevation: elevation,
      shape: RoundedSuperellipseBorder(
        borderRadius: BorderRadius.all(shapes.radius(20)),
        side: style.shadows ? BorderSide.none : hairlineSide,
      ),
    ),
    bottomSheetTheme: base.bottomSheetTheme.copyWith(
      backgroundColor: overlayColor,
      modalBackgroundColor: overlayColor,
      surfaceTintColor: Colors.transparent,
      elevation: elevation,
      modalElevation: elevation,
      dragHandleColor: scheme.outline,
    ),
    popupMenuTheme: base.popupMenuTheme.copyWith(
      color: overlayColor,
      elevation: style.shadows ? null : 0,
      shape: RoundedSuperellipseBorder(
        borderRadius: shapes.borderRadius(12),
        side: style.shadows ? BorderSide.none : hairlineSide,
      ),
    ),
    menuTheme: MenuThemeData(
      style: MenuStyle(
        backgroundColor: overlayColor == null
            ? null
            : WidgetStatePropertyAll(overlayColor),
        surfaceTintColor: const WidgetStatePropertyAll(Colors.transparent),
        elevation: WidgetStatePropertyAll(elevation),
        shape: WidgetStatePropertyAll(
          RoundedSuperellipseBorder(
            borderRadius: shapes.borderRadius(10),
            side: style.shadows ? BorderSide.none : hairlineSide,
          ),
        ),
      ),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: ButtonStyle(
        backgroundColor: WidgetStateProperty.resolveWith(
          (s) => s.contains(WidgetState.disabled)
              ? scheme.onSurface.withValues(alpha: 0.12)
              : control,
        ),
        foregroundColor: WidgetStateProperty.resolveWith(
          (s) => s.contains(WidgetState.disabled)
              ? scheme.onSurface.withValues(alpha: 0.38)
              : onControl,
        ),
      ).merge(buttonStyle),
    ),
    elevatedButtonTheme: ElevatedButtonThemeData(
      style: ButtonStyle(
        elevation: const WidgetStatePropertyAll(0),
        backgroundColor: WidgetStatePropertyAll(scheme.surfaceContainerHigh),
        foregroundColor: WidgetStatePropertyAll(scheme.onSurface),
      ).merge(buttonStyle),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: ButtonStyle(
        foregroundColor: WidgetStatePropertyAll(scheme.onSurface),
        side: WidgetStateProperty.resolveWith(
          (s) => BorderSide(
            color: s.contains(WidgetState.disabled) ? hairline : scheme.outline,
          ),
        ),
      ).merge(buttonStyle),
    ),
    textButtonTheme: TextButtonThemeData(
      style: ButtonStyle(foregroundColor: WidgetStatePropertyAll(control))
          .merge(buttonStyle),
    ),
    floatingActionButtonTheme: base.floatingActionButtonTheme.copyWith(
      backgroundColor: control,
      foregroundColor: onControl,
      elevation: elevation,
      focusElevation: elevation,
      hoverElevation: elevation,
      highlightElevation: elevation,
    ),
    switchTheme: SwitchThemeData(
      thumbColor: selectedColor(onControl, null),
      trackColor: selectedColor(control, null),
      trackOutlineColor: selectedColor(control, null),
    ),
    checkboxTheme: _buildCheckboxTheme(scheme, shapes, control, onControl),
    radioTheme: _buildRadioTheme(scheme, control),
    dropdownMenuTheme: _buildDropdownMenuTheme(
      scheme,
      shapes,
      styledInputTheme,
      surfaceColor: overlayColor,
      elevation: elevation,
      side: style.shadows
          ? BorderSide(color: scheme.outlineVariant.withValues(alpha: 0.32))
          : hairlineSide,
    ),
    chipTheme: base.chipTheme.copyWith(
      backgroundColor: Colors.transparent,
      selectedColor: control,
      checkmarkColor: onControl,
      side: WidgetStateBorderSide.resolveWith(
        (s) => BorderSide(
          color: s.contains(WidgetState.selected) ? control : hairline,
        ),
      ),
      labelStyle: (base.textTheme.labelLarge ?? const TextStyle()).copyWith(
        color: WidgetStateColor.resolveWith(
          (s) => s.contains(WidgetState.selected)
              ? onControl
              : scheme.onSurfaceVariant,
        ),
      ),
    ),
    navigationBarTheme: base.navigationBarTheme.copyWith(
      backgroundColor: barColor,
      surfaceTintColor: Colors.transparent,
      elevation: elevation,
      indicatorColor: navIndicatorColor,
      indicatorShape: navIndicatorShape,
      iconTheme: navTint || navBar ? navIconTheme : null,
      labelTextStyle: navTint || navBar ? navLabel : null,
    ),
    navigationRailTheme: base.navigationRailTheme.copyWith(
      backgroundColor: barColor,
      indicatorColor: navIndicatorColor,
      indicatorShape: navIndicatorShape,
      selectedIconTheme: IconThemeData(color: scheme.onSurface),
      unselectedIconTheme: IconThemeData(color: scheme.onSurfaceVariant),
    ),
    tabBarTheme: TabBarThemeData(
      indicator: switch (style.navIndicator) {
        NavIndicatorStyle.pill => null,
        NavIndicatorStyle.tint => UnderlineTabIndicator(
          borderSide: BorderSide(color: scheme.onSurface, width: 2),
        ),
        NavIndicatorStyle.bar => ShortBarTabIndicator(color: scheme.primary),
      },
      indicatorSize: TabBarIndicatorSize.label,
      labelColor: scheme.onSurface,
      unselectedLabelColor: scheme.onSurfaceVariant,
      dividerColor: hairline,
      labelStyle: const TextStyle(fontWeight: FontWeight.w600),
    ),
    inputDecorationTheme: styledInputTheme,
    sliderTheme: base.sliderTheme.copyWith(
      activeTrackColor: control,
      thumbColor: control,
      inactiveTrackColor: scheme.surfaceContainerHighest,
    ),
    textSelectionTheme: TextSelectionThemeData(
      cursorColor: scheme.primary,
      selectionColor: scheme.primary.withValues(alpha: 0.22),
      selectionHandleColor: scheme.primary,
    ),
  );
}

/// 根据 [ThemeSpec] 与主题偏好一次性构建明暗两套 [ThemeData]。
({ThemeData light, ThemeData dark}) buildLightAndDarkThemes({
  required ThemeSpec spec,
  required ThemeMode mode,
  required bool pureBlack,
  required Color seedColor,
  required DynamicSchemeVariant schemeVariant,
  required bool m3eEnabled,
  bool fullscreenSwipeBack = true,
  bool pageBackground = false,
  PageTransitionStyle pageTransitionStyle = PageTransitionStyle.slideParallax,
  PredictiveBackMode predictiveBackMode = PredictiveBackMode.nativeCard,
  String? accentId,
  ShapePreset? shapeOverride,
  String? fontFamily,
  List<String>? fontFamilyFallback,
}) {
  final effectiveShapes = (shapeOverride ?? spec.shape).shapes;
  UiShapes.current = effectiveShapes;

  final resolved = ThemeResolver.resolve(
    spec: spec,
    mode: mode,
    black: pureBlack,
    seed: seedColor,
    variant: schemeVariant,
    accentId: accentId,
  );

  return (
    light: buildAppTheme(
      scheme: resolved.light,
      colors: resolved.lightColors,
      shapes: effectiveShapes,
      style: spec.style,
      m3eEnabled: m3eEnabled,
      fullscreenSwipeBack: fullscreenSwipeBack,
      pageBackground: pageBackground,
      pageTransitionStyle: pageTransitionStyle,
      predictiveBackMode: predictiveBackMode,
      fontFamily: fontFamily,
      fontFamilyFallback: fontFamilyFallback,
    ),
    dark: buildAppTheme(
      scheme: resolved.dark,
      colors: resolved.darkColors,
      shapes: effectiveShapes,
      style: spec.style,
      m3eEnabled: m3eEnabled,
      fullscreenSwipeBack: fullscreenSwipeBack,
      pageBackground: pageBackground,
      pageTransitionStyle: pageTransitionStyle,
      predictiveBackMode: predictiveBackMode,
      fontFamily: fontFamily,
      fontFamilyFallback: fontFamilyFallback,
    ),
  );
}
