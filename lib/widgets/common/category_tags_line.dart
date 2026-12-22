import 'package:common_ui/common_ui.dart';
import 'package:material_ui/material_ui.dart';

import '../../models/category.dart';
import '../../models/topic.dart';
import '../../theme/theme_style.dart';

/// 分类色 / 标签色可读性与主题数据色风格适配工具。
class CategoryColorUtils {
  CategoryColorUtils._();

  /// 将为亮色网页设计的品牌色调整到当前主题下可读的亮度区间：
  /// 暗色主题提亮过暗的颜色，亮色主题压暗过亮的颜色，色相/饱和度不变。
  static Color readableOn(Color color, Brightness brightness) {
    final hsl = HSLColor.fromColor(color);
    if (brightness == Brightness.dark) {
      if (hsl.lightness < 0.6) {
        return hsl.withLightness(0.6 + hsl.lightness * 0.2).toColor();
      }
    } else {
      if (hsl.lightness > 0.55) {
        return hsl.withLightness(0.42).toColor();
      }
    }
    return color;
  }

  /// 解析 6 位十六进制色（可带 `#`），无效返回 null。
  static Color? parseHex(String? hex) {
    if (hex == null) return null;
    final clean = hex.startsWith('#') ? hex.substring(1) : hex;
    if (clean.length != 6) return null;
    final value = int.tryParse(clean, radix: 16);
    return value == null ? null : Color(0xFF000000 | value);
  }

  /// 分类色 / 标签色在当前主题下的显示色：解析 [hex]（无效取 [fallback]，
  /// 缺省灰色），再按主题的数据色风格处理。
  static Color category(String? hex, ThemeData theme, {Color? fallback}) =>
      themed(parseHex(hex) ?? fallback ?? Colors.grey, theme);

  /// 按主题的数据色风格（[ThemeStyle.dataColors]）处理一个数据色。
  static Color themed(Color color, ThemeData theme) {
    final style = theme.extension<ThemeStyle>()?.dataColors;
    switch (style) {
      case null || DataColorStyle.vivid:
        return color;
      case DataColorStyle.harmonized:
        return _harmonize(color, theme.colorScheme.primary);
      case DataColorStyle.muted:
        return _mute(color, theme.brightness);
      case DataColorStyle.mono:
        return _mono(theme.colorScheme.primary, theme.brightness);
    }
  }

  static Color _harmonize(Color color, Color anchor) {
    final c = HSVColor.fromColor(color);
    final a = HSVColor.fromColor(anchor);
    if (c.saturation < 0.08 || a.saturation < 0.08) return color;
    var diff = a.hue - c.hue;
    if (diff > 180) diff -= 360;
    if (diff < -180) diff += 360;
    final shift = (diff * 0.5).clamp(-15.0, 15.0);
    return c.withHue((c.hue + shift) % 360).toColor();
  }

  static Color _mono(Color anchor, Brightness brightness) {
    final hsl = HSLColor.fromColor(anchor);
    final dark = brightness == Brightness.dark;
    return hsl
        .withSaturation(hsl.saturation * 0.6)
        .withLightness(dark ? 0.62 : 0.4)
        .toColor();
  }

  static Color _mute(Color color, Brightness brightness) {
    final hsl = HSLColor.fromColor(color);
    final dark = brightness == Brightness.dark;
    return hsl
        .withSaturation(hsl.saturation * 0.42)
        .withLightness(
          dark
              ? hsl.lightness.clamp(0.62, 0.74)
              : hsl.lightness.clamp(0.34, 0.48),
        )
        .toColor();
  }
}

/// ▪分类色标+名 + 标签轻文本，单行 ellipsis。
/// 话题卡片与搜索卡片共用；分类和标签都为空时请勿构造（调用方判空）。
///
/// 形态约定：
/// - 分类：8px 超椭圆圆角色块（按主题亮度与数据色风格适配）+ 中性色名称
/// - 标签：统一使用 "#" 前缀
class CategoryTagsLine extends StatelessWidget {
  final Category? category;
  final List<Tag> tags;
  final Color metaColor;

  /// 整行退灰系数（已读态用）。逐色 alpha 预乘与整层透明像素恒等，
  /// 省掉每张已读卡一个合成层。
  final double opacityFactor;

  const CategoryTagsLine({
    super.key,
    this.category,
    this.tags = const [],
    required this.metaColor,
    this.opacityFactor = 1.0,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final f = opacityFactor;
    final baseColor = f == 1.0
        ? metaColor
        : metaColor.withValues(alpha: metaColor.a * f);
    final style = theme.textTheme.labelSmall?.copyWith(color: baseColor);

    final spans = <InlineSpan>[];
    final category = this.category;
    if (category != null) {
      spans.add(
        TextSpan(
          text: category.name,
          style: const TextStyle(fontWeight: FontWeight.w500),
        ),
      );
    }
    for (final tag in tags) {
      if (spans.isNotEmpty) spans.add(const TextSpan(text: '   '));
      spans.add(
        TextSpan(
          text: '#',
          style: TextStyle(color: metaColor.withValues(alpha: 0.6 * f)),
        ),
      );
      spans.add(TextSpan(text: tag.name));
    }

    final text = Text.rich(
      TextSpan(style: style, children: spans),
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
    );
    if (category == null) return text;

    final categoryColor = CategoryColorUtils.readableOn(
      CategoryColorUtils.category(category.color, theme),
      theme.brightness,
    );
    final chipColor = f == 1.0
        ? categoryColor
        : categoryColor.withValues(alpha: categoryColor.a * f);
    return Row(
      children: [
        Container(
          width: 8,
          height: 8,
          decoration: ShapeDecoration(
            color: chipColor,
            shape: RoundedSuperellipseBorder(
              borderRadius: context.shapes.borderRadius(2),
            ),
          ),
        ),
        const SizedBox(width: 4),
        Expanded(child: text),
      ],
    );
  }
}
