import 'package:material_ui/material_ui.dart';

/// 缓存的 [ColorScheme.fromSeed] 计算入口，避免主题切换/画廊预览重复推导色板。
class SeedColorScheme {
  SeedColorScheme._();

  static final Map<String, ColorScheme> _cache = {};
  static const int _maxEntries = 96;

  static ColorScheme from({
    required Color seedColor,
    required Brightness brightness,
    DynamicSchemeVariant variant = DynamicSchemeVariant.tonalSpot,
  }) {
    final key = '${seedColor.toARGB32()}|${brightness.index}|${variant.index}';
    final cached = _cache[key];
    if (cached != null) return cached;
    if (_cache.length >= _maxEntries) _cache.clear();
    return _cache[key] = ColorScheme.fromSeed(
      seedColor: seedColor,
      brightness: brightness,
      dynamicSchemeVariant: variant,
    );
  }

  @visibleForTesting
  static void reset() => _cache.clear();
}
