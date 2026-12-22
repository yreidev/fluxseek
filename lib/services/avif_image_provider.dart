import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/painting.dart';
import 'package:flutter_avif_platform_interface/flutter_avif_platform_interface.dart'
    as avif_platform;
import 'package:flutter_cache_manager/flutter_cache_manager.dart';

import '../l10n/s.dart';
import '../utils/scroll_busy_signal.dart';
import 'app_cache_manager.dart';

/// 限制并发 AVIF 解码数。
/// AV1 解码 CPU 开销大，不加限制时大量图同时解码会阻塞渲染线程。
final _avifDecodeSemaphore = _Semaphore(2);
final _pendingThumbnailTasks = <String, Future<void>>{};
final _knownThumbnailKeys = <String>{};

/// 单帧已解码的 AVIF 纹理与持续时长。
class AvifDecodedFrame {
  const AvifDecodedFrame({required this.duration, required this.image});

  final Duration duration;
  final ui.Image image;
}

/// 可注入测试的 AVIF 解码会话接口。
abstract interface class AvifCodecSession {
  int get frameCount;
  Future<void> ready();
  Future<AvifDecodedFrame> getNextFrame({
    int? targetWidth,
    int? targetHeight,
    int? targetSize,
  });
  void dispose();
}

typedef AvifCodecFactory = AvifCodecSession Function(Uint8List avifBytes);

/// AVIF 图片 Provider
///
/// 通过 CacheManager 下载/缓存文件，
/// 使用 flutter_avif 解码为 `dart:ui` [ui.Image]，支持单帧和多帧（动画）AVIF。
///
/// 性能与内存保障：
/// - `singleFrame == true` 时仅解码第 0 帧，绝不再把 N 帧全部解完后丢弃 N-1 帧；
/// - 支持 [targetWidth] / [targetHeight] / [targetSize] 解码期直接降采样（避免额外离屏绘制）；
/// - [AvifAnimatedImageStreamCompleter] 覆写 `onDisposed()` 释放所有驻留 `ui.Image` 纹理，
///   且处理「解码完成前已 dispose」竞态，防止 GPU 纹理泄漏；
/// - PNG 缩略图解码显式释放 `ImmutableBuffer`、`ImageDescriptor` 与 `Codec`；
/// - 多帧动画响应 [ScrollBusySignal.animationFrozenNotifier] 在快速滑动时冻结后续帧。
class AvifImageProvider extends ImageProvider<AvifImageProvider> {
  final String url;
  final double scale;
  final BaseCacheManager? cacheManager;
  final Map<String, String>? headers;

  /// 只解码第一帧，不播放动画。用于缩略图网格、头像等场景。
  final bool singleFrame;

  /// 缩略图目标像素尺寸（长边）。
  /// 仅在 [singleFrame] 为 true 时生效：首次解码后以 PNG 缓存，
  /// 后续直接读取缓存 PNG，不再触发 AV1 解码。
  final int? targetSize;

  /// 可选解码期降采样最大宽度（物理像素，绝不放大原图）。
  final int? targetWidth;

  /// 可选解码期降采样最大高度（物理像素，绝不放大原图）。
  final int? targetHeight;

  const AvifImageProvider(
    this.url, {
    this.scale = 1.0,
    this.cacheManager,
    this.headers,
    this.singleFrame = false,
    this.targetSize,
    this.targetWidth,
    this.targetHeight,
  });

  /// 返回附带目标解码尺寸上限的副本（保留原有缓存管理器与配置）。
  AvifImageProvider withTargetSize({int? targetWidth, int? targetHeight}) {
    return AvifImageProvider(
      url,
      scale: scale,
      cacheManager: cacheManager,
      headers: headers,
      singleFrame: singleFrame,
      targetSize: targetSize,
      targetWidth: targetWidth ?? this.targetWidth,
      targetHeight: targetHeight ?? this.targetHeight,
    );
  }

  static bool isAvifUrl(String url) {
    try {
      return Uri.parse(url).path.toLowerCase().endsWith('.avif');
    } catch (_) {
      return url.toLowerCase().endsWith('.avif');
    }
  }

  /// 计算保持宽高比且不放大原图的解码降采样尺寸。
  ///
  /// 当原图尺寸已在目标范围内或未指定约束时返回 `(width: null, height: null)`。
  static ({int? width, int? height}) computeFitTargetSize({
    required int srcWidth,
    required int srcHeight,
    int? targetWidth,
    int? targetHeight,
    int? targetSize,
  }) {
    if (srcWidth <= 0 || srcHeight <= 0) {
      return (width: null, height: null);
    }

    final maxW = _positiveOrNull(targetWidth ?? targetSize);
    final maxH = _positiveOrNull(targetHeight ?? targetSize);
    if (maxW == null && maxH == null) {
      return (width: null, height: null);
    }

    final needsScaleW = maxW != null && srcWidth > maxW;
    final needsScaleH = maxH != null && srcHeight > maxH;
    if (!needsScaleW && !needsScaleH) {
      return (width: null, height: null);
    }

    var scaleFactor = 1.0;
    if (maxW != null) {
      scaleFactor = math.min(scaleFactor, maxW / srcWidth);
    }
    if (maxH != null) {
      scaleFactor = math.min(scaleFactor, maxH / srcHeight);
    }

    final w = (srcWidth * scaleFactor).round().clamp(1, srcWidth);
    final h = (srcHeight * scaleFactor).round().clamp(1, srcHeight);
    if (w == srcWidth && h == srcHeight) {
      return (width: null, height: null);
    }
    return (width: w, height: h);
  }

  static int? _positiveOrNull(int? value) =>
      (value != null && value > 0) ? value : null;

  static String _thumbnailCacheKey(String url, int targetSize) {
    return 'avif_thumb:$targetSize:$url';
  }

  /// 预热 AVIF 缩略图缓存。
  ///
  /// 适合在列表展示前后台执行，避免首次进入视口时现场解码 AVIF。
  static Future<void> precacheThumbnail(
    String url, {
    required int targetSize,
    BaseCacheManager? cacheManager,
    Map<String, String>? headers,
  }) async {
    if (!isAvifUrl(url)) return;

    final manager = cacheManager ?? AppCacheManager();
    final thumbKey = _thumbnailCacheKey(url, targetSize);
    if (_knownThumbnailKeys.contains(thumbKey)) return;

    final cachedBytes = await _readCachedThumbnailBytes(manager, thumbKey);
    if (cachedBytes != null) return;

    final pending = _pendingThumbnailTasks[thumbKey];
    if (pending != null) {
      await pending;
      return;
    }

    final task = _warmThumbnail(
      manager: manager,
      url: url,
      targetSize: targetSize,
      thumbKey: thumbKey,
      headers: headers,
    );
    _pendingThumbnailTasks[thumbKey] = task;
    try {
      await task;
    } finally {
      _pendingThumbnailTasks.remove(thumbKey);
    }
  }

  @override
  Future<AvifImageProvider> obtainKey(ImageConfiguration configuration) {
    return SynchronousFuture<AvifImageProvider>(this);
  }

  @override
  ImageStreamCompleter loadImage(
    AvifImageProvider key,
    ImageDecoderCallback decode,
  ) {
    void evictSelf() {
      scheduleMicrotask(() {
        try {
          PaintingBinding.instance.imageCache.evict(key);
        } catch (_) {}
      });
    }

    // 缩略图快速路径：PNG 缓存 → 内置 codec，不走 AV1
    if (key.singleFrame && key.targetSize != null) {
      return OneFrameImageStreamCompleter(
        _loadThumbnail(key).catchError((Object error, StackTrace stack) {
          evictSelf();
          Error.throwWithStackTrace(error, stack);
        }),
      );
    }
    return AvifAnimatedImageStreamCompleter(
      framesLoader: _decodeAvif(key),
      scale: key.scale,
      onErrorEvict: evictSelf,
    );
  }

  // ==================== 缩略图路径 ====================

  Future<ImageInfo> _loadThumbnail(AvifImageProvider key) async {
    final manager = key.cacheManager ?? AppCacheManager();
    final thumbKey = _thumbnailCacheKey(key.url, key.targetSize!);

    // 快速路径：PNG 缓存命中 → 用 Flutter 内置 codec 解码（毫秒级）
    final cachedBytes = await _readCachedThumbnailBytes(manager, thumbKey);
    if (cachedBytes != null) {
      return _decodeThumbnailBytes(
        cachedBytes,
        key.scale,
        targetWidth: key.targetWidth,
        targetHeight: key.targetHeight,
        targetSize: key.targetSize,
      );
    }

    // 首次解码走预热逻辑，避免并发重复解码同一缩略图
    await precacheThumbnail(
      key.url,
      targetSize: key.targetSize!,
      cacheManager: manager,
      headers: key.headers,
    );
    final warmedBytes = await _readCachedThumbnailBytes(manager, thumbKey);
    if (warmedBytes != null) {
      return _decodeThumbnailBytes(
        warmedBytes,
        key.scale,
        targetWidth: key.targetWidth,
        targetHeight: key.targetHeight,
        targetSize: key.targetSize,
      );
    }

    // 缓存写入失败时兜底：仅解码首帧并按目标尺寸降采样
    final displayImage = await _decodeThumbnailImage(
      manager: manager,
      url: key.url,
      targetSize: key.targetSize!,
      targetWidth: key.targetWidth,
      targetHeight: key.targetHeight,
      headers: key.headers,
    );
    unawaited(_cacheThumbnail(manager, thumbKey, displayImage));

    return ImageInfo(image: displayImage, scale: key.scale);
  }

  static Future<Uint8List?> _readCachedThumbnailBytes(
    BaseCacheManager manager,
    String thumbKey,
  ) async {
    final cached = await manager.getFileFromCache(thumbKey);
    if (cached == null) return null;
    _knownThumbnailKeys.add(thumbKey);
    return cached.file.readAsBytes();
  }

  /// 使用显式 [ui.ImageDescriptor] 解码 PNG 缩略图并在 `finally` 中立即释放
  /// `Codec`、`ImageDescriptor` 与 `ImmutableBuffer`，绝不泄漏原生缓冲区。
  static Future<ImageInfo> _decodeThumbnailBytes(
    Uint8List bytes,
    double scale, {
    int? targetWidth,
    int? targetHeight,
    int? targetSize,
  }) async {
    final buffer = await ui.ImmutableBuffer.fromUint8List(bytes);
    ui.ImageDescriptor? descriptor;
    ui.Codec? codec;
    try {
      descriptor = await ui.ImageDescriptor.encoded(buffer);
      final fit = computeFitTargetSize(
        srcWidth: descriptor.width,
        srcHeight: descriptor.height,
        targetWidth: targetWidth,
        targetHeight: targetHeight,
        targetSize: targetSize,
      );
      codec = await descriptor.instantiateCodec(
        targetWidth: fit.width,
        targetHeight: fit.height,
      );
      final frame = await codec.getNextFrame();
      return ImageInfo(image: frame.image, scale: scale);
    } finally {
      codec?.dispose();
      descriptor?.dispose();
      buffer.dispose();
    }
  }

  /// 仅用于测试：验证 PNG 缩略图解码与 `ImmutableBuffer` 释放链路。
  @visibleForTesting
  static Future<ImageInfo> decodeThumbnailBytesForTesting(
    Uint8List bytes,
    double scale, {
    int? targetWidth,
    int? targetHeight,
    int? targetSize,
  }) => _decodeThumbnailBytes(
    bytes,
    scale,
    targetWidth: targetWidth,
    targetHeight: targetHeight,
    targetSize: targetSize,
  );

  static Future<void> _warmThumbnail({
    required BaseCacheManager manager,
    required String url,
    required int targetSize,
    required String thumbKey,
    Map<String, String>? headers,
  }) async {
    ui.Image? displayImage;
    try {
      displayImage = await _decodeThumbnailImage(
        manager: manager,
        url: url,
        targetSize: targetSize,
        headers: headers,
      );
      await _cacheThumbnail(manager, thumbKey, displayImage);
      _knownThumbnailKeys.add(thumbKey);
    } finally {
      displayImage?.dispose();
    }
  }

  static Future<ui.Image> _decodeThumbnailImage({
    required BaseCacheManager manager,
    required String url,
    required int targetSize,
    int? targetWidth,
    int? targetHeight,
    Map<String, String>? headers,
  }) async {
    await _avifDecodeSemaphore.acquire();
    ui.Image srcImage;
    try {
      final file = await manager.getSingleFile(
        url,
        headers: headers ?? const {},
      );
      final bytes = await file.readAsBytes();
      // 仅解码第 0 帧，并在 decodeImageFromPixels 阶段直接降采样到目标尺寸
      final frames = await decodeAvifFrames(
        bytes,
        singleFrame: true,
        targetWidth: targetWidth,
        targetHeight: targetHeight,
        targetSize: targetSize,
      );
      if (frames.isEmpty) {
        throw StateError(_safeNoFramesErrorText());
      }
      srcImage = frames.first.image;
      for (int i = 1; i < frames.length; i++) {
        frames[i].image.dispose();
      }
    } finally {
      _avifDecodeSemaphore.release();
    }

    if (srcImage.width > targetSize || srcImage.height > targetSize) {
      final resized = await _resize(srcImage, targetSize);
      srcImage.dispose();
      return resized;
    }
    return srcImage;
  }

  static Future<void> _cacheThumbnail(
    BaseCacheManager manager,
    String key,
    ui.Image image,
  ) async {
    try {
      final byteData = await image.toByteData(format: ui.ImageByteFormat.png);
      if (byteData != null) {
        await manager.putFile(
          key,
          byteData.buffer.asUint8List(),
          fileExtension: 'png',
        );
      }
    } catch (_) {
      // 缓存写入失败不影响显示
    }
  }

  static Future<ui.Image> _resize(ui.Image src, int maxDim) async {
    final double ratio = src.width / src.height;
    final int w, h;
    if (ratio >= 1) {
      w = maxDim;
      h = (maxDim / ratio).round().clamp(1, maxDim);
    } else {
      h = maxDim;
      w = (maxDim * ratio).round().clamp(1, maxDim);
    }
    final recorder = ui.PictureRecorder();
    ui.Canvas(recorder).drawImageRect(
      src,
      ui.Rect.fromLTWH(0, 0, src.width.toDouble(), src.height.toDouble()),
      ui.Rect.fromLTWH(0, 0, w.toDouble(), h.toDouble()),
      ui.Paint()..filterQuality = ui.FilterQuality.low,
    );
    final pic = recorder.endRecording();
    try {
      return await pic.toImage(w, h);
    } finally {
      pic.dispose();
    }
  }

  // ==================== 完整解码路径 ====================

  Future<List<AvifDecodedFrame>> _decodeAvif(AvifImageProvider key) async {
    await _avifDecodeSemaphore.acquire();
    try {
      final manager = key.cacheManager ?? AppCacheManager();
      final file = await manager.getSingleFile(
        key.url,
        headers: key.headers ?? const {},
      );
      final bytes = await file.readAsBytes();
      return await decodeAvifFrames(
        bytes,
        singleFrame: key.singleFrame,
        targetWidth: key.targetWidth,
        targetHeight: key.targetHeight,
        targetSize: key.targetSize,
      );
    } finally {
      _avifDecodeSemaphore.release();
    }
  }

  /// 解码 AVIF 帧列表。
  ///
  /// - [singleFrame] 为 `true` 时**仅解码第 0 帧**，避免 N 帧动画贴纸被全帧解码再丢弃；
  /// - 任意帧解码失败时立即释放已解码的所有 `ui.Image` 与原生解码器；
  /// - 支持通过 [codecFactory] 注入测试替身。
  @visibleForTesting
  static Future<List<AvifDecodedFrame>> decodeAvifFrames(
    Uint8List bytes, {
    bool singleFrame = false,
    int? targetWidth,
    int? targetHeight,
    int? targetSize,
    AvifCodecFactory? codecFactory,
  }) async {
    final codec =
        (codecFactory ?? _defaultCodecFactory)(bytes);
    final frames = <AvifDecodedFrame>[];
    try {
      await codec.ready();
      final totalFrames = codec.frameCount;
      if (totalFrames <= 0) {
        return frames;
      }
      final framesToDecode = singleFrame ? 1 : totalFrames;
      for (int i = 0; i < framesToDecode; i += 1) {
        frames.add(
          await codec.getNextFrame(
            targetWidth: targetWidth,
            targetHeight: targetHeight,
            targetSize: targetSize,
          ),
        );
      }
      return frames;
    } catch (_) {
      for (final frame in frames) {
        frame.image.dispose();
      }
      rethrow;
    } finally {
      codec.dispose();
    }
  }

  static AvifCodecSession _defaultCodecFactory(Uint8List bytes) =>
      _MultiFrameAvifCodec(
        key: math.Random().nextInt(4294967296),
        avifBytes: bytes,
      );

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    return other is AvifImageProvider &&
        other.url == url &&
        other.scale == scale &&
        mapEquals(other.headers, headers) &&
        other.singleFrame == singleFrame &&
        other.targetSize == targetSize &&
        other.targetWidth == targetWidth &&
        other.targetHeight == targetHeight;
  }

  @override
  int get hashCode => Object.hash(
    url,
    scale,
    singleFrame,
    targetSize,
    targetWidth,
    targetHeight,
  );

  @override
  String toString() =>
      'AvifImageProvider("$url", scale: $scale, singleFrame: $singleFrame, '
      'targetSize: $targetSize, targetWidth: $targetWidth, targetHeight: $targetHeight)';
}

/// AVIF 多帧图片流 Completer
///
/// - 单帧 AVIF 直接交由基类管理并释放本地引用，无冗余 clone；
/// - 多帧 AVIF 按帧 duration 循环播放，无监听或滚动冻结时暂停；
/// - 覆写 [onDisposed] 彻底释放所有驻留的 `ui.Image` GPU 纹理；
/// - 若在异步解码完成前已被 dispose，解码完成后会立即释放全部帧纹理。
class AvifAnimatedImageStreamCompleter extends ImageStreamCompleter {
  AvifAnimatedImageStreamCompleter({
    required Future<List<AvifDecodedFrame>> framesLoader,
    required this.scale,
    this.onErrorEvict,
  }) {
    framesLoader.then(
      _handleFrames,
      onError: (Object error, StackTrace stack) {
        if (_isDisposed) return;
        onErrorEvict?.call();
        reportError(
          context: ErrorDescription(_safeDecodeAvifErrorText()),
          exception: error,
          stack: stack,
        );
      },
    );
  }

  final double scale;
  final VoidCallback? onErrorEvict;
  List<AvifDecodedFrame>? _frames;
  int _currentFrameIndex = 0;
  Timer? _timer;
  bool _isDisposed = false;
  bool _listeningScrollFreeze = false;

  void _handleFrames(List<AvifDecodedFrame> frames) {
    // 竞态兜底：若在异步解码完成前 Completer 已被释放，立即回收所有 GPU 纹理
    if (_isDisposed) {
      for (final frame in frames) {
        frame.image.dispose();
      }
      return;
    }

    if (frames.isEmpty) {
      onErrorEvict?.call();
      final msg = _safeNoFramesErrorText();
      reportError(
        context: ErrorDescription(msg),
        exception: Exception(msg),
        stack: StackTrace.current,
      );
      return;
    }

    // 单帧直接移交所有权给 ImageStreamCompleter，基类 dispose 时自动回收
    if (frames.length == 1) {
      setImage(ImageInfo(image: frames.first.image, scale: scale));
      return;
    }

    _frames = frames;
    if (hasListeners) {
      _attachScrollFreezeListener();
    }
    _emitFrame();
  }

  void _emitFrame() {
    final frames = _frames;
    if (_isDisposed || frames == null || !hasListeners) return;

    final frame = frames[_currentFrameIndex];
    setImage(ImageInfo(image: frame.image.clone(), scale: scale));

    if (frames.length > 1) {
      _currentFrameIndex = (_currentFrameIndex + 1) % frames.length;
      _timer?.cancel();
      _timer = null;
      // 滚动繁忙期冻结后续帧调度，待滚动停止后自动恢复
      if (ScrollBusySignal.isAnimationFrozen) {
        return;
      }
      final delay = frame.duration.inMilliseconds > 0
          ? frame.duration
          : const Duration(milliseconds: 100);
      _timer = Timer(delay, _emitFrame);
    }
  }

  void _onScrollFreezeChanged() {
    if (_isDisposed || !hasListeners) return;
    final frames = _frames;
    if (frames == null || frames.length <= 1) return;

    if (ScrollBusySignal.isAnimationFrozen) {
      _timer?.cancel();
      _timer = null;
    } else if (_timer == null) {
      _emitFrame();
    }
  }

  void _attachScrollFreezeListener() {
    if (_listeningScrollFreeze || _isDisposed) return;
    _listeningScrollFreeze = true;
    ScrollBusySignal.animationFrozenNotifier.addListener(
      _onScrollFreezeChanged,
    );
  }

  void _detachScrollFreezeListener() {
    if (!_listeningScrollFreeze) return;
    _listeningScrollFreeze = false;
    ScrollBusySignal.animationFrozenNotifier.removeListener(
      _onScrollFreezeChanged,
    );
  }

  @override
  void addListener(ImageStreamListener listener) {
    final hadListeners = hasListeners;
    super.addListener(listener);
    if (!hadListeners &&
        !_isDisposed &&
        _frames != null &&
        _frames!.length > 1) {
      _attachScrollFreezeListener();
      if (_timer == null && !ScrollBusySignal.isAnimationFrozen) {
        _emitFrame();
      }
    }
  }

  @override
  void removeListener(ImageStreamListener listener) {
    super.removeListener(listener);
    if (!hasListeners) {
      _timer?.cancel();
      _timer = null;
      _detachScrollFreezeListener();
    }
  }

  @override
  void onDisposed() {
    _isDisposed = true;
    _timer?.cancel();
    _timer = null;
    _detachScrollFreezeListener();
    final frames = _frames;
    _frames = null;
    if (frames != null) {
      for (final frame in frames) {
        frame.image.dispose();
      }
    }
    super.onDisposed();
  }
}

class _MultiFrameAvifCodec implements AvifCodecSession {
  _MultiFrameAvifCodec({required int key, required Uint8List avifBytes})
    : _key = key.toString() {
    final avifFfi = avif_platform.FlutterAvifPlatform.api;
    _ready = avifFfi.initMemoryDecoder(key: _key, avifBytes: avifBytes).then((
      info,
    ) {
      _frameCount = info.imageCount;
    });
  }

  final String _key;
  late final Future<void> _ready;
  int _frameCount = 1;
  bool _disposed = false;

  @override
  int get frameCount => _frameCount;

  @override
  Future<void> ready() => _ready;

  @override
  Future<AvifDecodedFrame> getNextFrame({
    int? targetWidth,
    int? targetHeight,
    int? targetSize,
  }) async {
    final frame = await avif_platform.FlutterAvifPlatform.api.getNextFrame(
      key: _key,
    );
    final rawData = frame.data;
    final pixels = rawData is Uint8List
        ? rawData
        : Uint8List.fromList(rawData);
    final fit = AvifImageProvider.computeFitTargetSize(
      srcWidth: frame.width,
      srcHeight: frame.height,
      targetWidth: targetWidth,
      targetHeight: targetHeight,
      targetSize: targetSize,
    );
    final completer = Completer<ui.Image>.sync();
    ui.decodeImageFromPixels(
      pixels,
      frame.width,
      frame.height,
      ui.PixelFormat.rgba8888,
      completer.complete,
      targetWidth: fit.width,
      targetHeight: fit.height,
      allowUpscaling: false,
    );
    return AvifDecodedFrame(
      image: await completer.future,
      duration: Duration(milliseconds: (frame.duration * 1000).round()),
    );
  }

  @override
  void dispose() {
    if (_disposed) return;
    _disposed = true;
    unawaited(avif_platform.FlutterAvifPlatform.api.disposeDecoder(key: _key));
  }
}

String _safeDecodeAvifErrorText() {
  try {
    return S.current.common_decodeAvif;
  } catch (_) {
    return 'Failed to decode AVIF image';
  }
}

String _safeNoFramesErrorText() {
  try {
    return S.current.error_avifDecodeNoFrames;
  } catch (_) {
    return 'AVIF image contains no frames';
  }
}

/// 简单的异步信号量，用于限制并发操作数。
class _Semaphore {
  _Semaphore(this.maxCount);

  final int maxCount;
  int _current = 0;
  final _queue = <Completer<void>>[];

  Future<void> acquire() {
    if (_current < maxCount) {
      _current++;
      return SynchronousFuture(null);
    }
    final c = Completer<void>();
    _queue.add(c);
    return c.future;
  }

  void release() {
    if (_queue.isNotEmpty) {
      _queue.removeAt(0).complete();
    } else {
      _current--;
    }
  }
}
