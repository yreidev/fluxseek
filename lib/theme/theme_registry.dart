import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import 'builtin_themes.dart';
import 'shape_presets.dart';
import 'theme_spec.dart';
import 'theme_style.dart';

/// 主题注册表。
///
/// - 生成式主题（[material]、[minimal]）在这里直接声明；
/// - 固定配色主题默认内置于 [kBuiltinThemeJsonList]（无需额外 asset 配置，
///   启动立即可用且五端一致），同时 [loadBuiltins] 兼容从 `assets/themes/*.json`
///   动态合并外部主题；
/// - 用户自定义 / 导入主题由 [setCustom] 注入。
class ThemeRegistry {
  ThemeRegistry._();

  /// Material：表面随种子色染色，一直以来的默认外观。
  static const String materialId = 'material';

  /// 简约：种子强调色 × 无色相中性灰表面（原"中性"开关）。
  static const String minimalId = 'minimal';

  static const String _assetDir = 'assets/themes/';

  static const ThemeSpec material = ThemeSpec.generated(
    id: materialId,
    surface: GeneratedSurface.tinted,
  );

  /// 简约：锌灰中性面 + 细线描边容器 + 墨色控件，强调色只留给链接、
  /// 选中与焦点；无阴影、圆角收一档。
  static const ThemeSpec minimal = ThemeSpec.generated(
    id: minimalId,
    surface: GeneratedSurface.neutral,
    order: 1,
    shape: ShapePreset.compact,
    style: ThemeStyle(
      surfaces: SurfaceStyle.outlined,
      controls: ControlStyle.ink,
      navIndicator: NavIndicatorStyle.tint,
      inputs: InputStyle.outlined,
      shadows: false,
    ),
  );

  static const List<ThemeSpec> builtins = [material, minimal];

  static List<ThemeSpec> _fixed = _buildDefaultFixed();
  static List<ThemeSpec> _custom = const [];

  static List<ThemeSpec> _buildDefaultFixed() {
    final specs = <ThemeSpec>[];
    for (final json in kBuiltinThemeJsonList) {
      try {
        specs.add(ThemeSpec.fromJson(json));
      } catch (e) {
        debugPrint('[ThemeRegistry] 跳过无效内置主题: $e');
      }
    }
    return _sortFixed(specs);
  }

  static List<ThemeSpec> _sortFixed(List<ThemeSpec> specs) {
    return List.unmodifiable(
      [...specs]..sort((a, b) {
        final g = a.group.index.compareTo(b.group.index);
        return g != 0 ? g : a.order.compareTo(b.order);
      }),
    );
  }

  /// 内置固定配色主题。
  static List<ThemeSpec> get fixed => _fixed;

  /// 用户自定义 / 导入的主题。
  static List<ThemeSpec> get custom => _custom;

  /// 全部可选主题，按分组与 [ThemeSpec.order] 排序。
  static List<ThemeSpec> get all => [...builtins, ..._fixed, ..._custom];

  /// 按 id 取主题，找不到（主题被移除、数据损坏）回退 Material。
  static ThemeSpec byId(String? id) {
    for (final spec in all) {
      if (spec.id == id) return spec;
    }
    return material;
  }

  /// 与 [spec] 同族的全部主题（含自身），按 order 排序。
  static List<ThemeSpec> familyOf(ThemeSpec spec) =>
      all.where((s) => s.familyId == spec.familyId).toList()
        ..sort((a, b) => a.order.compareTo(b.order));

  /// 从资产加载额外内置固定配色主题并与默认内置主题合并。
  /// 若未配置 `assets/themes/` 资产清单，保持内置主题可用不报错。
  static Future<void> loadBuiltins([AssetBundle? bundle]) async {
    final merged = <String, ThemeSpec>{
      for (final spec in _buildDefaultFixed()) spec.id: spec,
    };
    try {
      final assets = bundle ?? rootBundle;
      final manifest = await AssetManifest.loadFromAssetBundle(assets);
      final paths =
          manifest
              .listAssets()
              .where((p) => p.startsWith(_assetDir) && p.endsWith('.json'))
              .toList()
            ..sort();
      for (final path in paths) {
        try {
          final json = jsonDecode(await assets.loadString(path));
          if (json is! Map<String, dynamic>) continue;
          if (json['group'] == 'festival') continue;
          final spec = ThemeSpec.fromJson(json);
          merged[spec.id] = spec;
        } catch (e) {
          debugPrint('[ThemeRegistry] 跳过无效主题 $path: $e');
        }
      }
    } catch (_) {
      // 无 assets/themes/ 目录或清单时静默沿用内置主题。
    }
    _fixed = _sortFixed(merged.values.toList());
  }

  /// 设置内置固定配色主题（测试与外部注入使用）。
  @visibleForTesting
  static void setFixed(List<ThemeSpec> specs) {
    _fixed = _sortFixed(specs);
  }

  /// 恢复默认内置固定配色主题（测试清理使用）。
  @visibleForTesting
  static void resetFixed() {
    _fixed = _buildDefaultFixed();
  }

  /// 设置用户主题。
  static void setCustom(List<ThemeSpec> specs) {
    _custom = List.unmodifiable(specs);
  }
}
