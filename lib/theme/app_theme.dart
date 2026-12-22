import 'package:app_icons/app_icons.dart';
import 'package:common_ui/common_ui.dart';
import 'package:cupertino_ui/cupertino_ui.dart'
    show CupertinoPageTransitionsBuilder;
import 'package:m3e_ui/m3e_ui.dart';
import 'package:material_ui/material_ui.dart';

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
/// 缩放淡入 / 无动画），主力风格全程零整页 saveLayer；Android 响应三档预测式
/// 返回模式，移动端支持全屏侧滑返回。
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

InputDecorationThemeData _buildInputDecorationTheme(
  ColorScheme scheme,
  UiShapes shapes,
  InputStyle inputStyle,
  Color control,
) {
  final radius = shapes.borderRadius(12);
  final outlineColor = scheme.outlineVariant;
  final focusedSide = BorderSide(color: control, width: 1.6);
  final idleSide = BorderSide(color: outlineColor, width: 1);

  return switch (inputStyle) {
    InputStyle.filled => InputDecorationThemeData(
      filled: true,
      fillColor: scheme.surfaceContainerHighest.withValues(alpha: 0.45),
      border: OutlineInputBorder(
        borderRadius: radius,
        borderSide: BorderSide.none,
      ),
      enabledBorder: OutlineInputBorder(
        borderRadius: radius,
        borderSide: BorderSide.none,
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: radius,
        borderSide: focusedSide,
      ),
    ),
    InputStyle.outlined => InputDecorationThemeData(
      filled: false,
      border: OutlineInputBorder(borderRadius: radius, borderSide: idleSide),
      enabledBorder: OutlineInputBorder(
        borderRadius: radius,
        borderSide: idleSide,
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: radius,
        borderSide: focusedSide,
      ),
    ),
    InputStyle.underline => InputDecorationThemeData(
      filled: false,
      border: UnderlineInputBorder(borderSide: idleSide),
      enabledBorder: UnderlineInputBorder(borderSide: idleSide),
      focusedBorder: UnderlineInputBorder(borderSide: focusedSide),
    ),
  };
}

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

  final cardColor = switch (style.surfaces) {
    SurfaceStyle.filled => scheme.surfaceContainerLow,
    SurfaceStyle.outlined => scheme.surface,
    SurfaceStyle.flat => Colors.transparent,
    SurfaceStyle.raised => raisedSurfaceColor(scheme),
  };
  final cardSide = style.surfaces.hasOutline
      ? BorderSide(color: scheme.outlineVariant, width: 1)
      : BorderSide.none;
  final cardShape = RoundedRectangleBorder(
    borderRadius: shapes.borderRadius(12),
    side: cardSide,
  );

  final navIndicatorColor = switch (style.navIndicator) {
    NavIndicatorStyle.pill => scheme.secondaryContainer,
    NavIndicatorStyle.bar => emphasisColor,
    NavIndicatorStyle.tint => scheme.onSurface.withValues(alpha: 0.08),
  };
  final navIndicatorShape = switch (style.navIndicator) {
    NavIndicatorStyle.bar => const ShortBarIndicatorShape(),
    NavIndicatorStyle.pill || NavIndicatorStyle.tint => fullShape,
  };

  final base = ThemeData(
    colorScheme: scheme,
    useMaterial3: true,
    pageTransitionsTheme: _buildPageTransitionsTheme(
      fullscreenSwipeBack: fullscreenSwipeBack,
      pageTransitionStyle: pageTransitionStyle,
      predictiveBackMode: predictiveBackMode,
    ),
    iconTheme: appIconThemeDefaults.copyWith(color: scheme.onSurface),
    fontFamily: fontFamily,
    // 仅注入 fontFamilyFallback，不调用 chinese_font_library 的
    // ThemeData.useSystemChineseFont（避免覆盖 Android OEM 字体导致偏粗）。
    fontFamilyFallback: fontFamilyFallback,
    appBarTheme: AppBarThemeData(
      iconTheme: appIconThemeDefaults.copyWith(color: emphasis.accent),
      actionsIconTheme: appIconThemeDefaults.copyWith(color: emphasis.accent),
      scrolledUnderElevation: style.shadows ? null : 0,
    ),
    listTileTheme: ListTileThemeData(iconColor: emphasis.accent),
    cardTheme: CardThemeData(
      elevation: 0,
      color: cardColor,
      shape: cardShape,
      margin: EdgeInsets.zero,
    ),
    inputDecorationTheme: _buildInputDecorationTheme(
      scheme,
      shapes,
      style.inputs,
      emphasisColor,
    ),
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
    filledButtonTheme: FilledButtonThemeData(
      style: inkControls
          ? FilledButton.styleFrom(
              backgroundColor: emphasisColor,
              foregroundColor: onEmphasisColor,
            ).merge(buttonStyle)
          : buttonStyle,
    ),
    elevatedButtonTheme: ElevatedButtonThemeData(style: buttonStyle),
    outlinedButtonTheme: OutlinedButtonThemeData(style: buttonStyle),
    textButtonTheme: TextButtonThemeData(style: buttonStyle),
    iconButtonTheme: IconButtonThemeData(
      style: (m3eEnabled ? _m3eIconButtonShapeStyle(shapes) : roundButtonStyle)
          .merge(_iconButtonColors(scheme, emphasis)),
    ),
    switchTheme: inkControls
        ? SwitchThemeData(
            trackColor: WidgetStateProperty.resolveWith((states) {
              if (states.contains(WidgetState.selected)) return emphasisColor;
              return null;
            }),
            thumbColor: WidgetStateProperty.resolveWith((states) {
              if (states.contains(WidgetState.selected)) return onEmphasisColor;
              return null;
            }),
          )
        : null,
    floatingActionButtonTheme: FloatingActionButtonThemeData(
      elevation: style.shadows ? null : 0,
      focusElevation: style.shadows ? null : 0,
      hoverElevation: style.shadows ? null : 0,
      highlightElevation: style.shadows ? null : 0,
      backgroundColor: inkControls ? emphasisColor : null,
      foregroundColor: inkControls ? onEmphasisColor : null,
      shape: RoundedRectangleBorder(borderRadius: shapes.borderRadius(16)),
    ),
    navigationBarTheme: NavigationBarThemeData(
      indicatorColor: navIndicatorColor,
      indicatorShape: navIndicatorShape,
    ),
    navigationRailTheme: NavigationRailThemeData(
      indicatorColor: navIndicatorColor,
      indicatorShape: navIndicatorShape,
    ),
    tabBarTheme: style.navIndicator == NavIndicatorStyle.bar
        ? TabBarThemeData(
            indicator: ShortBarTabIndicator(color: emphasisColor),
          )
        : null,
    tooltipTheme: TooltipThemeData(
      decoration: ShapeDecoration(
        color: scheme.inverseSurface,
        shape: RoundedSuperellipseBorder(borderRadius: shapes.borderRadius(4)),
      ),
      textStyle: TextStyle(color: scheme.onInverseSurface),
    ),
    dialogTheme: DialogThemeData(
      elevation: style.shadows ? null : 0,
      backgroundColor: style.surfaces == SurfaceStyle.raised
          ? raisedOverlayColor(scheme)
          : null,
      shape: RoundedSuperellipseBorder(
        borderRadius: BorderRadius.all(shapes.radius(28)),
        side: style.shadows
            ? BorderSide.none
            : BorderSide(color: scheme.outlineVariant),
      ),
    ),
  );

  return base;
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
      pageTransitionStyle: pageTransitionStyle,
      predictiveBackMode: predictiveBackMode,
      fontFamily: fontFamily,
      fontFamilyFallback: fontFamilyFallback,
    ),
  );
}
