import 'dart:math' as math;
import 'dart:typed_data';

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/painting.dart';
import 'package:flutter_cache_manager/flutter_cache_manager.dart';
import 'package:native_animated_image/native_animated_image.dart';

import 'app_cache_manager.dart';

/// 检测到的图片解码路由格式
enum AnimatedImageFormat {
  staticImage,
  gif,
  apng,
  animatedWebp,
  avif,
}

/// 动图格式嗅探与 Provider 路由服务。
///
/// 路由策略：
/// - GIF / APNG / 动画 WebP → `native_animated_image`（Rust 预编译二进制，避开 Skia `#85831`/`#94205`）
/// - AVIF → 现有 `AvifImageProvider`（`flutter_avif 3.1.0`，`native_animated_image` v0.3.0+ 已移除 AVIF）
/// - 静态图片 → `CachedNetworkImageProvider` / `MemoryImage`
class AnimatedImageService {
  AnimatedImageService._();

  static const List<int> _pngSignature = <int>[
    0x89,
    0x50,
    0x4E,
    0x47,
    0x0D,
    0x0A,
    0x1A,
    0x0A,
  ];

  /// 是否路由至 `native_animated_image` 原生解码器
  static bool isNativeAnimatedFormat(AnimatedImageFormat format) {
    return format == AnimatedImageFormat.gif ||
        format == AnimatedImageFormat.apng ||
        format == AnimatedImageFormat.animatedWebp;
  }

  /// 是否路由至 `AvifImageProvider`
  static bool isAvifFormat(AnimatedImageFormat format) {
    return format == AnimatedImageFormat.avif;
  }

  /// 通过魔数与容器头嗅探图片格式（纯 Dart，零原生依赖）。
  static AnimatedImageFormat detectFromBytes(Uint8List bytes) {
    if (bytes.length < 6) return AnimatedImageFormat.staticImage;

    if (_isGif(bytes)) {
      return AnimatedImageFormat.gif;
    }
    if (_isPng(bytes)) {
      return _isApng(bytes)
          ? AnimatedImageFormat.apng
          : AnimatedImageFormat.staticImage;
    }
    if (_isWebp(bytes)) {
      return _isAnimatedWebp(bytes)
          ? AnimatedImageFormat.animatedWebp
          : AnimatedImageFormat.staticImage;
    }
    if (_isAvif(bytes)) {
      return AnimatedImageFormat.avif;
    }
    return AnimatedImageFormat.staticImage;
  }

  /// 从 HTTP `Content-Type` 响应头推断格式。
  ///
  /// 注意：`image/png` 无法从响应头区分 APNG，`image/webp` 也无法区分静态与动画 WebP；
  /// 若已拿到字节，请优先调用 [detect] 让魔数嗅探给出最终结论。
  static AnimatedImageFormat detectFromContentType(String? contentType) {
    if (contentType == null) return AnimatedImageFormat.staticImage;
    final mediaType = contentType.split(';').first.trim().toLowerCase();
    switch (mediaType) {
      case 'image/avif':
        return AnimatedImageFormat.avif;
      case 'image/gif':
        return AnimatedImageFormat.gif;
      case 'image/apng':
        return AnimatedImageFormat.apng;
      case 'image/webp':
        return AnimatedImageFormat.animatedWebp;
      default:
        return AnimatedImageFormat.staticImage;
    }
  }

  /// 从 URL 路径扩展名推断格式。
  static AnimatedImageFormat detectFromUrl(String url) {
    final trimmed = url.trim();
    if (trimmed.isEmpty) return AnimatedImageFormat.staticImage;
    final uri = Uri.tryParse(trimmed);
    final path = (uri?.path ?? trimmed).toLowerCase();
    if (path.endsWith('.avif')) return AnimatedImageFormat.avif;
    if (path.endsWith('.gif')) return AnimatedImageFormat.gif;
    if (path.endsWith('.apng')) return AnimatedImageFormat.apng;
    if (path.endsWith('.webp')) return AnimatedImageFormat.animatedWebp;
    return AnimatedImageFormat.staticImage;
  }

  /// 综合判定图片格式，优先级：`bytes` > `contentType` > `url`。
  static AnimatedImageFormat detect({
    Uint8List? bytes,
    String? contentType,
    String? url,
  }) {
    if (bytes != null && bytes.isNotEmpty) {
      return detectFromBytes(bytes);
    }
    if (contentType != null && contentType.trim().isNotEmpty) {
      final fromHeader = detectFromContentType(contentType);
      if (fromHeader != AnimatedImageFormat.staticImage) {
        return fromHeader;
      }
    }
    if (url != null && url.trim().isNotEmpty) {
      return detectFromUrl(url);
    }
    return AnimatedImageFormat.staticImage;
  }

  /// 仅在本地缓存命中时读取缓存字节做精确嗅探，不触发网络下载。
  static Future<AnimatedImageFormat> detectCachedOrUrlFormat(
    String url, {
    BaseCacheManager? cacheManager,
    String? contentType,
  }) async {
    final manager = cacheManager ?? AppCacheManager();
    try {
      final cached = await manager.getFileFromCache(url);
      if (cached != null && await cached.file.exists()) {
        final bytes = await cached.file.readAsBytes();
        return detectFromBytes(bytes);
      }
    } catch (_) {
      // 缓存读取失败时回退到 header / URL 推断
    }
    return detect(contentType: contentType, url: url);
  }

  /// 按检测结果创建对应的 [ImageProvider]，尊重 [AppCacheManager] 缓存管理。
  static ImageProvider<Object> createProvider({
    required String url,
    Uint8List? bytes,
    String? contentType,
    double scale = 1.0,
    BaseCacheManager? cacheManager,
    Map<String, String>? headers,
    int? memCacheWidth,
    int? memCacheHeight,
    bool preferAvifThumbnail = true,
    bool forceStandardFallback = false,
  }) {
    final manager = cacheManager ?? AppCacheManager();
    final hasTargetSize = memCacheWidth != null || memCacheHeight != null;

    if (forceStandardFallback) {
      return _createStandardProvider(
        url: url,
        bytes: bytes,
        scale: scale,
        cacheManager: manager,
        headers: headers,
        memCacheWidth: memCacheWidth,
        memCacheHeight: memCacheHeight,
      );
    }

    final format = detect(bytes: bytes, contentType: contentType, url: url);

    if (isAvifFormat(format)) {
      return AvifImageProvider(
        url,
        scale: scale,
        cacheManager: manager,
        headers: headers,
        singleFrame: preferAvifThumbnail && hasTargetSize,
        targetSize: hasTargetSize ? (memCacheWidth ?? memCacheHeight) : null,
      );
    }

    if (isNativeAnimatedFormat(format)) {
      if (bytes != null && bytes.isNotEmpty) {
        return NativeAnimatedImageProvider.memory(
          bytes,
          tag: url,
          scale: scale,
        );
      }
      return NativeAnimatedImageProvider.fromBytesProvider(
        tag: url,
        scale: scale,
        loader: () async {
          final file = await manager.getSingleFile(
            url,
            headers: headers ?? const <String, String>{},
          );
          return file.readAsBytes();
        },
      );
    }

    return _createStandardProvider(
      url: url,
      bytes: bytes,
      scale: scale,
      cacheManager: manager,
      headers: headers,
      memCacheWidth: memCacheWidth,
      memCacheHeight: memCacheHeight,
    );
  }

  static ImageProvider<Object> _createStandardProvider({
    required String url,
    required Uint8List? bytes,
    required double scale,
    required BaseCacheManager cacheManager,
    required Map<String, String>? headers,
    required int? memCacheWidth,
    required int? memCacheHeight,
  }) {
    final hasTargetSize = memCacheWidth != null || memCacheHeight != null;
    if (bytes != null && bytes.isNotEmpty) {
      final ImageProvider<Object> base = MemoryImage(bytes, scale: scale);
      if (hasTargetSize) {
        return ResizeImage(
          base,
          width: memCacheWidth,
          height: memCacheHeight,
        );
      }
      return base;
    }

    return CachedNetworkImageProvider(
      url,
      scale: scale,
      cacheManager: cacheManager,
      headers: headers,
      maxWidth: memCacheWidth,
      maxHeight: memCacheHeight,
    );
  }

  static bool _isGif(Uint8List bytes) {
    if (bytes.length < 6) return false;
    return bytes[0] == 0x47 && // G
        bytes[1] == 0x49 && // I
        bytes[2] == 0x46 && // F
        bytes[3] == 0x38 && // 8
        (bytes[4] == 0x37 || bytes[4] == 0x39) && // 7 / 9
        bytes[5] == 0x61; // a
  }

  static bool _isPng(Uint8List bytes) {
    if (bytes.length < _pngSignature.length) return false;
    for (var i = 0; i < _pngSignature.length; i++) {
      if (bytes[i] != _pngSignature[i]) return false;
    }
    return true;
  }

  static bool _isApng(Uint8List bytes) {
    var offset = _pngSignature.length;
    while (offset + 8 <= bytes.length) {
      final length = _readUint32BE(bytes, offset);
      final type = String.fromCharCodes(bytes, offset + 4, offset + 8);
      if (type == 'acTL') return true;
      // APNG 规范要求 acTL 必须位于首个 IDAT 之前
      if (type == 'IDAT' || type == 'IEND') return false;
      final nextOffset = offset + 12 + length;
      if (nextOffset <= offset || nextOffset > bytes.length) {
        return false;
      }
      offset = nextOffset;
    }
    return false;
  }

  static bool _isWebp(Uint8List bytes) {
    if (bytes.length < 12) return false;
    return bytes[0] == 0x52 && // R
        bytes[1] == 0x49 && // I
        bytes[2] == 0x46 && // F
        bytes[3] == 0x46 && // F
        bytes[8] == 0x57 && // W
        bytes[9] == 0x45 && // E
        bytes[10] == 0x42 && // B
        bytes[11] == 0x50; // P
  }

  static bool _isAnimatedWebp(Uint8List bytes) {
    var offset = 12;
    while (offset + 8 <= bytes.length) {
      final fourCc = String.fromCharCodes(bytes, offset, offset + 4);
      final chunkSize = _readUint32LE(bytes, offset + 4);
      final dataStart = offset + 8;
      if (fourCc == 'VP8X' && chunkSize >= 1 && dataStart < bytes.length) {
        // VP8X flags byte 的 bit 1 (0x02) 表示包含动画
        if ((bytes[dataStart] & 0x02) != 0) return true;
      }
      if (fourCc == 'ANIM') return true;
      final paddedSize = chunkSize + (chunkSize.isOdd ? 1 : 0);
      final nextOffset = dataStart + paddedSize;
      if (nextOffset <= offset || nextOffset > bytes.length) {
        return false;
      }
      offset = nextOffset;
    }
    return false;
  }

  static bool _isAvif(Uint8List bytes) {
    if (bytes.length < 12) return false;
    final boxType = String.fromCharCodes(bytes, 4, 8);
    if (boxType != 'ftyp') return false;

    var rawBoxSize = _readUint32BE(bytes, 0);
    var headerOffset = 8;
    if (rawBoxSize == 1) {
      if (bytes.length < 16) return false;
      final high = _readUint32BE(bytes, 8);
      final low = _readUint32BE(bytes, 12);
      if (high > 0) {
        rawBoxSize = bytes.length;
      } else {
        rawBoxSize = low;
      }
      headerOffset = 16;
    }
    final boxEnd = rawBoxSize == 0
        ? bytes.length
        : math.min(rawBoxSize, bytes.length);
    if (boxEnd < headerOffset + 4) return false;

    final majorBrand = String.fromCharCodes(
      bytes,
      headerOffset,
      headerOffset + 4,
    );
    if (_isAvifBrand(majorBrand)) return true;

    // 跳过 4 字节 majorBrand 与 4 字节 minorVersion
    var brandOffset = headerOffset + 8;
    while (brandOffset + 4 <= boxEnd) {
      final brand = String.fromCharCodes(bytes, brandOffset, brandOffset + 4);
      if (_isAvifBrand(brand)) return true;
      brandOffset += 4;
    }
    return false;
  }

  static bool _isAvifBrand(String brand) => brand == 'avif' || brand == 'avis';

  static int _readUint32BE(Uint8List bytes, int offset) {
    return (bytes[offset] << 24) |
        (bytes[offset + 1] << 16) |
        (bytes[offset + 2] << 8) |
        bytes[offset + 3];
  }

  static int _readUint32LE(Uint8List bytes, int offset) {
    return bytes[offset] |
        (bytes[offset + 1] << 8) |
        (bytes[offset + 2] << 16) |
        (bytes[offset + 3] << 24);
  }
}
