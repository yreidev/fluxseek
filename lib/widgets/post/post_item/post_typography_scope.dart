import 'package:material_ui/material_ui.dart';

/// 帖子正文三档响应排版层级
enum PostTypographyTier {
  /// 窄屏手机（< 420dp）
  compact,

  /// 常规手机/小平板（420dp - 839dp）
  regular,

  /// 宽屏平板/桌面（>= 840dp）
  expanded,
}

/// 帖子排版参数契约
///
/// 对齐上游 `post-typography` 规范：
/// - `letterSpacing: 0.0` + `TextLeadingDistribution.even`，避免中文行高上下偏移
/// - 三档响应字号 / 行高 / 块间距 / 引用与代码字号统一推导
@immutable
class PostTypographySpec {
  final PostTypographyTier tier;
  final double fontScale;
  final double bodyFontSize;
  final double lineHeight;
  final double blockSpacing;
  final double paragraphSpacing;
  final double codeFontSize;
  final double metaFontSize;
  final double signatureFontSize;
  final double quoteVerticalPadding;
  final double contentHorizontalPadding;

  const PostTypographySpec({
    required this.tier,
    required this.fontScale,
    required this.bodyFontSize,
    required this.lineHeight,
    required this.blockSpacing,
    required this.paragraphSpacing,
    required this.codeFontSize,
    required this.metaFontSize,
    required this.signatureFontSize,
    required this.quoteVerticalPadding,
    required this.contentHorizontalPadding,
  });

  /// 根据视口宽度与用户字号缩放倍率解析排版参数
  factory PostTypographySpec.resolve({
    required double viewportWidth,
    double fontScale = 1.0,
  }) {
    final safeScale = fontScale.clamp(0.75, 1.8);
    if (viewportWidth < 420) {
      return PostTypographySpec(
        tier: PostTypographyTier.compact,
        fontScale: safeScale,
        bodyFontSize: 14.5 * safeScale,
        lineHeight: 1.52,
        blockSpacing: 10.0,
        paragraphSpacing: 8.0,
        codeFontSize: 12.5 * safeScale,
        metaFontSize: 11.5,
        signatureFontSize: 11.0,
        quoteVerticalPadding: 6.0,
        contentHorizontalPadding: 14.0,
      );
    }
    if (viewportWidth < 840) {
      return PostTypographySpec(
        tier: PostTypographyTier.regular,
        fontScale: safeScale,
        bodyFontSize: 15.0 * safeScale,
        lineHeight: 1.58,
        blockSpacing: 12.0,
        paragraphSpacing: 10.0,
        codeFontSize: 13.0 * safeScale,
        metaFontSize: 12.0,
        signatureFontSize: 11.5,
        quoteVerticalPadding: 8.0,
        contentHorizontalPadding: 16.0,
      );
    }
    return PostTypographySpec(
      tier: PostTypographyTier.expanded,
      fontScale: safeScale,
      bodyFontSize: 15.5 * safeScale,
      lineHeight: 1.62,
      blockSpacing: 14.0,
      paragraphSpacing: 12.0,
      codeFontSize: 13.5 * safeScale,
      metaFontSize: 12.5,
      signatureFontSize: 12.0,
      quoteVerticalPadding: 10.0,
      contentHorizontalPadding: 20.0,
    );
  }

  /// 生成正文 TextStyle（锁定 `letterSpacing: 0.0` 与 `even` 行距分布）
  TextStyle applyBodyStyle(TextStyle? base, {Color? color}) {
    final resolved = (base ?? const TextStyle()).copyWith(
      fontSize: bodyFontSize,
      height: lineHeight,
      letterSpacing: 0.0,
      leadingDistribution: TextLeadingDistribution.even,
      color: color ?? base?.color,
    );
    return resolved;
  }

  /// 生成等宽代码样式
  TextStyle applyCodeStyle(TextStyle? base, {Color? color}) {
    return (base ?? const TextStyle()).copyWith(
      fontSize: codeFontSize,
      height: 1.45,
      letterSpacing: 0.0,
      leadingDistribution: TextLeadingDistribution.even,
      color: color ?? base?.color,
    );
  }

  /// 生成签名样式
  TextStyle applySignatureStyle(TextStyle? base, {Color? color}) {
    return (base ?? const TextStyle()).copyWith(
      fontSize: signatureFontSize,
      height: 1.4,
      letterSpacing: 0.0,
      leadingDistribution: TextLeadingDistribution.even,
      color: color ?? base?.color,
    );
  }

  @override
  bool operator ==(Object other) {
    return identical(this, other) ||
        (other is PostTypographySpec &&
            other.tier == tier &&
            other.fontScale == fontScale &&
            other.bodyFontSize == bodyFontSize &&
            other.lineHeight == lineHeight &&
            other.blockSpacing == blockSpacing &&
            other.paragraphSpacing == paragraphSpacing &&
            other.codeFontSize == codeFontSize &&
            other.metaFontSize == metaFontSize &&
            other.signatureFontSize == signatureFontSize &&
            other.quoteVerticalPadding == quoteVerticalPadding &&
            other.contentHorizontalPadding == contentHorizontalPadding);
  }

  @override
  int get hashCode => Object.hash(
    tier,
    fontScale,
    bodyFontSize,
    lineHeight,
    blockSpacing,
    paragraphSpacing,
    codeFontSize,
    metaFontSize,
    signatureFontSize,
    quoteVerticalPadding,
    contentHorizontalPadding,
  );
}

/// 帖子排版作用域
///
/// 通过 InheritedWidget 向楼层列表、长帖分段与嵌套树统一分发响应排版参数。
class PostTypographyScope extends InheritedWidget {
  final PostTypographySpec spec;

  const PostTypographyScope({
    super.key,
    required this.spec,
    required super.child,
  });

  /// 读取最近的排版参数；若祖先未挂载则返回基于当前视口宽度的默认值。
  static PostTypographySpec of(BuildContext context, {double fontScale = 1.0}) {
    final scope = context
        .dependOnInheritedWidgetOfExactType<PostTypographyScope>();
    if (scope != null) return scope.spec;
    final width = MediaQuery.sizeOf(context).width;
    return PostTypographySpec.resolve(
      viewportWidth: width,
      fontScale: fontScale,
    );
  }

  static PostTypographySpec? maybeOf(BuildContext context) {
    return context
        .dependOnInheritedWidgetOfExactType<PostTypographyScope>()
        ?.spec;
  }

  @override
  bool updateShouldNotify(PostTypographyScope oldWidget) =>
      oldWidget.spec != spec;
}
