import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

/// 字体槽位：正文或代码等宽。
enum FontSlot {
  body,
  mono;

  static FontSlot fromWire(String? raw) =>
      raw == 'mono' ? FontSlot.mono : FontSlot.body;
}

/// npm tarball 归档元数据，用于下载整包并校验 SRI 完整性。
@immutable
class FontTarballInfo {
  const FontTarballInfo({
    required this.size,
    required this.integrity,
  });

  final int size;
  final String integrity;

  factory FontTarballInfo.fromJson(Map<String, dynamic> json) {
    return FontTarballInfo(
      size: (json['size'] as num?)?.toInt() ?? 0,
      integrity: (json['integrity'] as String? ?? '').trim(),
    );
  }
}

/// 字体目录条目。
@immutable
class FontCatalogEntry {
  const FontCatalogEntry({
    required this.id,
    required this.family,
    required this.slot,
    required this.names,
    required this.license,
    required this.packageName,
    required this.version,
    required this.file,
    required this.size,
    required this.sha256,
    this.tarball,
  });

  final String id;
  final String family;
  final FontSlot slot;
  final Map<String, String> names;
  final String license;
  final String packageName;
  final String version;
  final String file;
  final int size;
  final String sha256;
  final FontTarballInfo? tarball;

  /// 根据当前语言解析展示名称。
  String displayNameFor(Locale locale) {
    final fullKey = locale.countryCode != null && locale.countryCode!.isNotEmpty
        ? '${locale.languageCode}_${locale.countryCode}'
        : locale.languageCode;
    return names[fullKey] ??
        names[locale.languageCode] ??
        names['zh'] ??
        names['en'] ??
        family;
  }

  /// 文件名（去掉子目录前缀）。
  String get localFileName {
    final normalized = file.replaceAll('\\', '/');
    final slash = normalized.lastIndexOf('/');
    return slash >= 0 ? normalized.substring(slash + 1) : normalized;
  }

  /// npm tarball 下载用的 unscoped 包名。
  String get tarballPackageBase {
    final slash = packageName.lastIndexOf('/');
    return slash >= 0 ? packageName.substring(slash + 1) : packageName;
  }

  factory FontCatalogEntry.fromJson(Map<String, dynamic> json) {
    final rawNames = json['name'];
    final names = <String, String>{};
    if (rawNames is Map) {
      for (final entry in rawNames.entries) {
        if (entry.key is String && entry.value is String) {
          names[entry.key as String] = entry.value as String;
        }
      }
    }
    final tarballJson = json['tarball'];
    return FontCatalogEntry(
      id: json['id'] as String,
      family: json['family'] as String,
      slot: FontSlot.fromWire(json['slot'] as String?),
      names: Map.unmodifiable(names),
      license: json['license'] as String? ?? '',
      packageName: json['package'] as String,
      version: json['version'] as String,
      file: json['file'] as String,
      size: (json['size'] as num?)?.toInt() ?? 0,
      sha256: (json['sha256'] as String? ?? '').trim().toLowerCase(),
      tarball: tarballJson is Map<String, dynamic>
          ? FontTarballInfo.fromJson(tarballJson)
          : null,
    );
  }
}

/// 按需下载字体目录加载器。
class FontCatalog {
  FontCatalog._();

  static const String assetPath = 'assets/fonts/catalog.json';

  static List<FontCatalogEntry>? _cached;

  /// 加载并缓存字体目录。测试可通过 [loadFromJson] 直接解析。
  static Future<List<FontCatalogEntry>> load({bool forceReload = false}) async {
    if (!forceReload && _cached != null) return _cached!;
    try {
      final raw = await rootBundle.loadString(assetPath);
      final entries = parseJson(raw);
      _cached = List.unmodifiable(entries);
      return _cached!;
    } catch (e) {
      debugPrint('[FontCatalog] load failed: $e');
      return const [];
    }
  }

  static List<FontCatalogEntry> parseJson(String raw) {
    final decoded = jsonDecode(raw);
    if (decoded is! Map<String, dynamic>) return const [];
    final rawFonts = decoded['fonts'];
    if (rawFonts is! List) return const [];
    return [
      for (final item in rawFonts)
        if (item is Map<String, dynamic>) FontCatalogEntry.fromJson(item),
    ];
  }

  static List<FontCatalogEntry> entriesForSlot(
    List<FontCatalogEntry> all,
    FontSlot slot,
  ) => [
    for (final entry in all)
      if (entry.slot == slot) entry,
  ];

  static FontCatalogEntry? byId(List<FontCatalogEntry> all, String? id) {
    if (id == null || id.isEmpty) return null;
    for (final entry in all) {
      if (entry.id == id) return entry;
    }
    return null;
  }

  /// 从已加载的进程级目录缓存中按 id 查找字体条目。
  static FontCatalogEntry? cachedById(String? id) =>
      byId(_cached ?? const [], id);

  @visibleForTesting
  static void resetCache() => _cached = null;
}
