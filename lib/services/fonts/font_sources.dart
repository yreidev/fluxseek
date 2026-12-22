import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';

import 'font_catalog.dart';

/// jsDelivr 单文件上限（50 MiB）。超过此体积自动跳过 jsDelivr 源。
const int kJsDelivrMaxFileSizeBytes = 50 * 1024 * 1024;

/// 字体下载镜像源模式。
enum FontSourceMode {
  /// 自动测速，按首字节延迟升序回退。
  auto,

  /// 固定使用某个内置源或自定义 URL 模板。
  npmmirror,
  fastly,
  jsdelivr,
  unpkg,
  npmjs,
  custom;

  static FontSourceMode fromWire(String? raw) {
    for (final mode in FontSourceMode.values) {
      if (mode.name == raw) return mode;
    }
    return FontSourceMode.auto;
  }
}

/// 内置镜像源定义。
@immutable
class FontSourceMirror {
  const FontSourceMirror({
    required this.id,
    required this.label,
    required this.baseHost,
    required this.fileTemplate,
    required this.tarballTemplate,
    required this.rangeSafe,
    this.maxFileSizeBytes,
    this.probeUrl,
  });

  final FontSourceMode id;
  final String label;
  final String baseHost;

  /// 文件直链模板，支持 `{pkg}` / `{ver}` / `{file}`。
  final String fileTemplate;

  /// npm tarball 模板，支持 `{pkg}` / `{ver}` / `{base}`。
  final String? tarballTemplate;

  /// 是否安全支持 HTTP Range 断点续传。
  ///
  /// 某些 CDN（如开启 brotli 透明压缩的边缘节点）切片会返回损坏数据，
  /// 因此仅明确验证安全的源开启 `rangeSafe = true`。
  final bool rangeSafe;

  /// 单文件体积上限；超过则自动跳过此镜像。
  final int? maxFileSizeBytes;

  /// 用于自动测速的轻量探测 URL。
  final String? probeUrl;

  bool supportsSize(int sizeBytes) {
    final limit = maxFileSizeBytes;
    if (limit == null) return true;
    return sizeBytes <= limit;
  }

  String resolveFileUrl(FontCatalogEntry entry) => formatTemplate(
    fileTemplate,
    pkg: entry.packageName,
    ver: entry.version,
    file: entry.file,
    base: entry.tarballPackageBase,
  );

  String? resolveTarballUrl(FontCatalogEntry entry) {
    final template = tarballTemplate;
    if (template == null) return null;
    return formatTemplate(
      template,
      pkg: entry.packageName,
      ver: entry.version,
      file: entry.file,
      base: entry.tarballPackageBase,
    );
  }

  static String formatTemplate(
    String template, {
    required String pkg,
    required String ver,
    required String file,
    String? base,
  }) {
    final resolvedBase = base ?? (pkg.contains('/') ? pkg.split('/').last : pkg);
    return template
        .replaceAll('{pkg}', pkg)
        .replaceAll('{ver}', ver)
        .replaceAll('{file}', file)
        .replaceAll('{base}', resolvedBase);
  }
}

/// 镜像下载候选计划。
@immutable
class FontDownloadCandidate {
  const FontDownloadCandidate({
    required this.source,
    required this.url,
    required this.isTarball,
    required this.rangeSafe,
  });

  final FontSourceMode source;
  final String url;
  final bool isTarball;
  final bool rangeSafe;
}

/// 字体下载镜像源配置与延迟测速器。
class FontSources {
  FontSources._();

  /// 5 个内置镜像源。
  static const List<FontSourceMirror> builtinMirrors = [
    FontSourceMirror(
      id: FontSourceMode.npmmirror,
      label: 'npmmirror (CN)',
      baseHost: 'registry.npmmirror.com',
      fileTemplate: 'https://registry.npmmirror.com/{pkg}/{ver}/files/{file}',
      tarballTemplate:
          'https://registry.npmmirror.com/{pkg}/-/{base}-{ver}.tgz',
      rangeSafe: true,
      probeUrl: 'https://registry.npmmirror.com/firacode/6.2.0/files/package.json',
    ),
    FontSourceMirror(
      id: FontSourceMode.fastly,
      label: 'Fastly jsDelivr',
      baseHost: 'fastly.jsdelivr.net',
      fileTemplate: 'https://fastly.jsdelivr.net/npm/{pkg}@{ver}/{file}',
      tarballTemplate: null,
      rangeSafe: false,
      maxFileSizeBytes: kJsDelivrMaxFileSizeBytes,
      probeUrl: 'https://fastly.jsdelivr.net/npm/firacode@6.2.0/package.json',
    ),
    FontSourceMirror(
      id: FontSourceMode.jsdelivr,
      label: 'jsDelivr',
      baseHost: 'cdn.jsdelivr.net',
      fileTemplate: 'https://cdn.jsdelivr.net/npm/{pkg}@{ver}/{file}',
      tarballTemplate: null,
      rangeSafe: false,
      maxFileSizeBytes: kJsDelivrMaxFileSizeBytes,
      probeUrl: 'https://cdn.jsdelivr.net/npm/firacode@6.2.0/package.json',
    ),
    FontSourceMirror(
      id: FontSourceMode.unpkg,
      label: 'unpkg',
      baseHost: 'unpkg.com',
      fileTemplate: 'https://unpkg.com/{pkg}@{ver}/{file}',
      tarballTemplate: null,
      rangeSafe: false,
      probeUrl: 'https://unpkg.com/firacode@6.2.0/package.json',
    ),
    FontSourceMirror(
      id: FontSourceMode.npmjs,
      label: 'npmjs Registry',
      baseHost: 'registry.npmjs.org',
      fileTemplate: 'https://registry.npmjs.org/{pkg}/-/{base}-{ver}.tgz',
      tarballTemplate: 'https://registry.npmjs.org/{pkg}/-/{base}-{ver}.tgz',
      rangeSafe: true,
      probeUrl: 'https://registry.npmjs.org/firacode/6.2.0',
    ),
  ];

  static FontSourceMirror? mirrorFor(FontSourceMode mode) {
    for (final mirror in builtinMirrors) {
      if (mirror.id == mode) return mirror;
    }
    return null;
  }

  /// 校验自定义 URL 模板是否合法（必须含 http/https scheme 且包含占位符）。
  static bool isValidCustomTemplate(String raw) {
    final trimmed = raw.trim();
    if (trimmed.isEmpty) return false;
    final sample = FontSourceMirror.formatTemplate(
      trimmed,
      pkg: 'firacode',
      ver: '6.2.0',
      file: 'distr/variable_ttf/FiraCode-VF.ttf',
    );
    final uri = Uri.tryParse(sample);
    if (uri == null || (uri.scheme != 'http' && uri.scheme != 'https')) {
      return false;
    }
    if (uri.host.isEmpty) return false;
    return trimmed.contains('{pkg}') &&
        trimmed.contains('{ver}') &&
        trimmed.contains('{file}');
  }

  /// 并发探测各镜像源首字节延迟（ms），返回按延迟升序排列的可用源列表。
  ///
  /// 探测失败的源排在最后或通过 [probeOverride] 注入测试结果。
  static Future<List<FontSourceMode>> probeOrder({
    Dio? dio,
    Duration timeout = const Duration(seconds: 4),
    Future<Duration?> Function(FontSourceMirror mirror)? probeOverride,
  }) async {
    final client = dio ?? Dio(BaseOptions(connectTimeout: timeout, receiveTimeout: timeout));
    final ownsClient = dio == null;
    try {
      final results = await Future.wait(
        builtinMirrors.map((mirror) async {
          final elapsed = probeOverride != null
              ? await probeOverride(mirror)
              : await _measureMirror(client, mirror, timeout);
          return (mode: mirror.id, latency: elapsed);
        }),
      );
      results.sort((a, b) {
        final la = a.latency;
        final lb = b.latency;
        if (la == null && lb == null) return 0;
        if (la == null) return 1;
        if (lb == null) return -1;
        return la.compareTo(lb);
      });
      return [for (final r in results) r.mode];
    } finally {
      if (ownsClient) client.close();
    }
  }

  static Future<Duration?> _measureMirror(
    Dio client,
    FontSourceMirror mirror,
    Duration timeout,
  ) async {
    final url = mirror.probeUrl;
    if (url == null) return null;
    final sw = Stopwatch()..start();
    try {
      final response = await client.head<void>(
        url,
        options: Options(
          sendTimeout: timeout,
          receiveTimeout: timeout,
          followRedirects: true,
          validateStatus: (status) => status != null && status < 400,
        ),
      );
      sw.stop();
      if (response.statusCode != null && response.statusCode! < 400) {
        return sw.elapsed;
      }
      return null;
    } catch (_) {
      return null;
    }
  }

  /// 构建指定字体与模式的有序候选下载 URL 列表。
  ///
  /// - 体积超过 50 MiB 自动跳过 `jsdelivr` 与 `fastly`（jsDelivr CDN 硬上限）。
  /// - `npmjs` 使用 tarball 整包下载并校验 SRI sha512。
  /// - `custom` 模式下将自定义模板置顶，失败后回退到内置镜像。
  static List<FontDownloadCandidate> buildCandidates({
    required FontCatalogEntry entry,
    required FontSourceMode mode,
    String? customTemplate,
    List<FontSourceMode>? probedOrder,
  }) {
    final candidates = <FontDownloadCandidate>[];

    if (mode == FontSourceMode.custom &&
        customTemplate != null &&
        isValidCustomTemplate(customTemplate)) {
      final url = FontSourceMirror.formatTemplate(
        customTemplate.trim(),
        pkg: entry.packageName,
        ver: entry.version,
        file: entry.file,
      );
      candidates.add(
        FontDownloadCandidate(
          source: FontSourceMode.custom,
          url: url,
          isTarball: url.endsWith('.tgz') || url.endsWith('.tar.gz'),
          rangeSafe: false,
        ),
      );
    }

    final orderedModes = <FontSourceMode>[];
    if (mode != FontSourceMode.auto && mode != FontSourceMode.custom) {
      orderedModes.add(mode);
    }
    if (probedOrder != null && probedOrder.isNotEmpty) {
      for (final m in probedOrder) {
        if (!orderedModes.contains(m)) orderedModes.add(m);
      }
    }
    for (final mirror in builtinMirrors) {
      if (!orderedModes.contains(mirror.id)) orderedModes.add(mirror.id);
    }

    for (final m in orderedModes) {
      final mirror = mirrorFor(m);
      if (mirror == null) continue;
      final isNpmjsTarball = m == FontSourceMode.npmjs;
      if (isNpmjsTarball) {
        final tgz = mirror.resolveTarballUrl(entry);
        if (tgz != null) {
          candidates.add(
            FontDownloadCandidate(
              source: m,
              url: tgz,
              isTarball: true,
              rangeSafe: mirror.rangeSafe,
            ),
          );
        }
        continue;
      }

      if (!mirror.supportsSize(entry.size)) {
        // 超过 CDN 单文件限制（如思源宋体 57.1 MB > jsDelivr 50 MB）时自动跳过
        continue;
      }

      candidates.add(
        FontDownloadCandidate(
          source: m,
          url: mirror.resolveFileUrl(entry),
          isTarball: false,
          rangeSafe: mirror.rangeSafe,
        ),
      );

      // npmmirror 额外附加 tarball 兜底，利用 sha512 integrity 整包校验
      if (m == FontSourceMode.npmmirror && entry.tarball != null) {
        final tgz = mirror.resolveTarballUrl(entry);
        if (tgz != null) {
          candidates.add(
            FontDownloadCandidate(
              source: m,
              url: tgz,
              isTarball: true,
              rangeSafe: mirror.rangeSafe,
            ),
          );
        }
      }
    }

    return candidates;
  }
}
