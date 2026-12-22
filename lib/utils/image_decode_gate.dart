import 'dart:async';
import 'dart:collection';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';

import 'scroll_busy_signal.dart';

/// 解码排队被取消时抛出的轻量异常（如滚动离屏导致 Codec 提前 dispose）。
class DecodeCancelledException implements Exception {
  const DecodeCancelledException([this.message = 'Image decode cancelled']);

  final String message;

  @override
  String toString() => 'DecodeCancelledException: $message';
}

/// 可取消令牌：允许离屏的 [GatedImageCodec] 或组件在排队阶段主动退队，
/// 避免已不可见的大图继续占用解码槽和纹理上传带宽。
class DecodeCancelToken {
  bool _isCancelled = false;
  final List<VoidCallback> _listeners = [];

  bool get isCancelled => _isCancelled;

  void addListener(VoidCallback listener) {
    if (_isCancelled) {
      listener();
      return;
    }
    _listeners.add(listener);
  }

  void removeListener(VoidCallback listener) {
    _listeners.remove(listener);
  }

  void cancel() {
    if (_isCancelled) return;
    _isCancelled = true;
    final snapshot = List<VoidCallback>.of(_listeners);
    _listeners.clear();
    for (final callback in snapshot) {
      callback();
    }
  }
}

/// 一次大图解码的许可句柄；解码结束（含异常）时必须在 `finally` 中调用 [release]。
class DecodePermit {
  DecodePermit._(this._onRelease, {required this.estimatedBytes, required this.bypassed});

  factory DecodePermit.bypass() =>
      DecodePermit._(null, estimatedBytes: 0, bypassed: true);

  final VoidCallback? _onRelease;
  final int estimatedBytes;
  final bool bypassed;
  bool _released = false;

  bool get isReleased => _released;

  void release() {
    if (_released) return;
    _released = true;
    _onRelease?.call();
  }
}

/// 全局大图解码并发与像素预算闸门（纯 Dart，五平台安全）。
///
/// 针对 Impeller 单条 graphics 队列与中端机内存特点：
/// 1. 有效长边 `<= 128px` 的小图（Emoji、小头像）直接旁路放行，不阻塞面板；
/// 2. 有效长边 `> 128px` 的大图受并发上限（默认 2）与在途像素预算（默认 32 MiB RGBA）约束；
/// 3. 当 [ScrollBusySignal] 指示滚动繁忙时，延后新排入的大图解码，待滚动空闲立即放行；
/// 4. 单张超大图片超过预算时，在 `activeCount == 0` 时仍允许准入，绝不死锁。
class ImageDecodeGate {
  ImageDecodeGate({
    this.maxConcurrent = defaultMaxConcurrent,
    this.maxPixelBytes = defaultMaxPixelBytes,
    this.smallImageThresholdPx = defaultSmallImageThresholdPx,
    ValueListenable<bool>? scrollBusyListenable,
    this.deferDuringScroll = true,
  }) : assert(maxConcurrent > 0),
       assert(maxPixelBytes > 0),
       assert(smallImageThresholdPx >= 0),
       _scrollBusyListenable =
           scrollBusyListenable ?? ScrollBusySignal.busyNotifier;

  /// 全局单例。
  static final ImageDecodeGate instance = ImageDecodeGate();

  /// 默认小图旁路阈值（px）：长边 <= 128px 直接放行。
  static const int defaultSmallImageThresholdPx = 128;

  /// 默认大图最大并发解码数。
  static const int defaultMaxConcurrent = 2;

  /// 默认在途大图 RGBA 像素字节预算（32 MiB）。
  static const int defaultMaxPixelBytes = 32 * 1024 * 1024;

  final int maxConcurrent;
  final int maxPixelBytes;
  final int smallImageThresholdPx;
  final bool deferDuringScroll;
  final ValueListenable<bool> _scrollBusyListenable;

  final Queue<_DecodeWaiter> _queue = Queue<_DecodeWaiter>();
  int _activeCount = 0;
  int _activePixelBytes = 0;
  int _totalAdmitted = 0;
  int _totalBypassed = 0;
  int _totalCancelled = 0;
  bool _listeningToScroll = false;

  int get activeCount => _activeCount;
  int get activePixelBytes => _activePixelBytes;
  int get queuedCount => _queue.length;
  int get totalAdmitted => _totalAdmitted;
  int get totalBypassed => _totalBypassed;
  int get totalCancelled => _totalCancelled;

  /// 判断给定有效解码尺寸是否需要进入限流闸门。
  bool shouldGate(int width, int height) {
    return math.max(width, height) > smallImageThresholdPx;
  }

  /// 估算解码后 RGBA8888 纹理字节数。
  static int estimatePixelBytes(int width, int height) {
    if (width <= 0 || height <= 0) return 0;
    return width * height * 4;
  }

  /// 根据原图固有尺寸与可选目标尺寸推算实际解码尺寸。
  static ({int width, int height}) computeEffectiveSize({
    required int intrinsicWidth,
    required int intrinsicHeight,
    int? targetWidth,
    int? targetHeight,
  }) {
    if (intrinsicWidth <= 0 || intrinsicHeight <= 0) {
      return (
        width: targetWidth ?? math.max(0, intrinsicWidth),
        height: targetHeight ?? math.max(0, intrinsicHeight),
      );
    }
    if (targetWidth != null && targetHeight != null) {
      return (width: targetWidth, height: targetHeight);
    }
    if (targetWidth != null) {
      final h = (intrinsicHeight * targetWidth / intrinsicWidth).round();
      return (width: targetWidth, height: math.max(1, h));
    }
    if (targetHeight != null) {
      final w = (intrinsicWidth * targetHeight / intrinsicHeight).round();
      return (width: math.max(1, w), height: targetHeight);
    }
    return (width: intrinsicWidth, height: intrinsicHeight);
  }

  bool get _isDeferredForScroll =>
      deferDuringScroll && _scrollBusyListenable.value;

  bool _canAdmit(int estimatedBytes) {
    if (_isDeferredForScroll) return false;
    if (_activeCount >= maxConcurrent) return false;
    // 空闲时允许单张超预算大图通过，避免饥饿死锁
    if (_activeCount == 0) return true;
    return _activePixelBytes + estimatedBytes <= maxPixelBytes;
  }

  /// 申请解码许可。小图直接同步返回旁路许可；大图按并发、像素预算与滚动状态排队。
  Future<DecodePermit> acquire({
    required int width,
    required int height,
    DecodeCancelToken? cancelToken,
  }) {
    if (!shouldGate(width, height)) {
      _totalBypassed++;
      return SynchronousFuture<DecodePermit>(DecodePermit.bypass());
    }

    return _acquireGated(
      estimatedBytes: estimatePixelBytes(width, height),
      cancelToken: cancelToken,
    );
  }

  /// 申请受闸门约束的许可（不做小图旁路判断），用于未知尺寸首帧任务或已判定的大图。
  Future<DecodePermit> _acquireGated({
    required int estimatedBytes,
    DecodeCancelToken? cancelToken,
  }) {
    if (cancelToken?.isCancelled ?? false) {
      _totalCancelled++;
      return Future<DecodePermit>.error(const DecodeCancelledException());
    }

    final bytes = math.max(0, estimatedBytes);
    if (_queue.isEmpty && _canAdmit(bytes)) {
      return SynchronousFuture<DecodePermit>(_grantPermit(bytes));
    }

    final completer = Completer<DecodePermit>();
    final waiter = _DecodeWaiter(
      estimatedBytes: bytes,
      completer: completer,
      cancelToken: cancelToken,
    );

    if (cancelToken != null) {
      waiter.cancelListener = () {
        if (_queue.remove(waiter)) {
          _totalCancelled++;
          _detachScrollListenerIfIdle();
          if (!completer.isCompleted) {
            completer.completeError(const DecodeCancelledException());
          }
          _drainQueue();
        }
      };
      cancelToken.addListener(waiter.cancelListener!);
    }

    _queue.addLast(waiter);
    _attachScrollListenerIfNeeded();
    return completer.future;
  }

  /// 限制首帧解码数量与估算 RGBA 字节；未知尺寸任务仍受并发上限与滚动期延后约束。
  ///
  /// 复用全局 [ImageDecodeGate.instance] 队列，签名兼容
  /// `NativeAnimatedImageProvider.firstFrameGate`。
  static Future<T> run<T>(
    Future<T> Function() task, {
    int estimatedBytes = 0,
  }) async {
    final permit = await instance._acquireGated(estimatedBytes: estimatedBytes);
    try {
      return await task();
    } finally {
      permit.release();
    }
  }

  /// 在闸门保护下执行按尺寸分档的异步解码任务，自动释放许可。
  Future<T> runWithSize<T>({
    required int width,
    required int height,
    DecodeCancelToken? cancelToken,
    required Future<T> Function() task,
  }) async {
    final permit = await acquire(
      width: width,
      height: height,
      cancelToken: cancelToken,
    );
    try {
      return await task();
    } finally {
      permit.release();
    }
  }

  DecodePermit _grantPermit(int bytes) {
    _activeCount++;
    _activePixelBytes += bytes;
    _totalAdmitted++;
    return DecodePermit._(
      () {
        _activeCount = math.max(0, _activeCount - 1);
        _activePixelBytes = math.max(0, _activePixelBytes - bytes);
        _drainQueue();
      },
      estimatedBytes: bytes,
      bypassed: false,
    );
  }

  void _drainQueue() {
    if (_queue.isEmpty) {
      _detachScrollListenerIfIdle();
      return;
    }
    if (_isDeferredForScroll) {
      _attachScrollListenerIfNeeded();
      return;
    }

    while (_queue.isNotEmpty) {
      final head = _queue.first;
      if (head.cancelToken?.isCancelled ?? false) {
        _queue.removeFirst();
        head.detachCancelListener();
        _totalCancelled++;
        if (!head.completer.isCompleted) {
          head.completer.completeError(const DecodeCancelledException());
        }
        continue;
      }
      if (!_canAdmit(head.estimatedBytes)) {
        break;
      }
      _queue.removeFirst();
      head.detachCancelListener();
      final permit = _grantPermit(head.estimatedBytes);
      if (!head.completer.isCompleted) {
        head.completer.complete(permit);
      } else {
        permit.release();
      }
    }

    _detachScrollListenerIfIdle();
  }

  void _onScrollBusyChanged() {
    if (!_scrollBusyListenable.value) {
      _drainQueue();
    }
  }

  void _attachScrollListenerIfNeeded() {
    if (!deferDuringScroll || _listeningToScroll) return;
    _listeningToScroll = true;
    _scrollBusyListenable.addListener(_onScrollBusyChanged);
  }

  void _detachScrollListenerIfIdle() {
    if (_listeningToScroll && _queue.isEmpty) {
      _listeningToScroll = false;
      _scrollBusyListenable.removeListener(_onScrollBusyChanged);
    }
  }

  /// 仅用于测试：清空队列并重置计数器。
  @visibleForTesting
  void resetForTesting() {
    while (_queue.isNotEmpty) {
      final waiter = _queue.removeFirst();
      waiter.detachCancelListener();
      if (!waiter.completer.isCompleted) {
        waiter.completer.completeError(const DecodeCancelledException());
      }
    }
    _detachScrollListenerIfIdle();
    _activeCount = 0;
    _activePixelBytes = 0;
    _totalAdmitted = 0;
    _totalBypassed = 0;
    _totalCancelled = 0;
  }
}

class _DecodeWaiter {
  _DecodeWaiter({
    required this.estimatedBytes,
    required this.completer,
    this.cancelToken,
  });

  final int estimatedBytes;
  final Completer<DecodePermit> completer;
  final DecodeCancelToken? cancelToken;
  VoidCallback? cancelListener;

  void detachCancelListener() {
    final listener = cancelListener;
    if (listener != null) {
      cancelToken?.removeListener(listener);
      cancelListener = null;
    }
  }
}

/// 包装 [ui.Codec]，将 `getNextFrame()` 像素解码与纹理上传纳入 [ImageDecodeGate]。
///
/// 若在排队期间调用 [dispose]，会立即取消排队并释放底层 Codec，绝不泄露槽位。
class GatedImageCodec implements ui.Codec {
  GatedImageCodec(
    this._inner, {
    required this.width,
    required this.height,
    ImageDecodeGate? gate,
  }) : _gate = gate ?? ImageDecodeGate.instance;

  final ui.Codec _inner;
  final ImageDecodeGate _gate;
  final int width;
  final int height;

  bool _disposed = false;
  DecodeCancelToken? _pendingCancelToken;

  @override
  int get frameCount => _inner.frameCount;

  @override
  int get repetitionCount => _inner.repetitionCount;

  @override
  Future<ui.FrameInfo> getNextFrame() async {
    if (_disposed) {
      throw StateError('GatedImageCodec has been disposed');
    }

    final token = DecodeCancelToken();
    _pendingCancelToken = token;
    final DecodePermit permit;
    try {
      permit = await _gate.acquire(
        width: width,
        height: height,
        cancelToken: token,
      );
    } finally {
      if (identical(_pendingCancelToken, token)) {
        _pendingCancelToken = null;
      }
    }

    try {
      if (_disposed) {
        throw const DecodeCancelledException('Codec disposed before frame decode');
      }
      return await _inner.getNextFrame();
    } finally {
      permit.release();
    }
  }

  @override
  void dispose() {
    if (_disposed) return;
    _disposed = true;
    _pendingCancelToken?.cancel();
    _pendingCancelToken = null;
    _inner.dispose();
  }
}

/// [GatedImageProvider] 的缓存键，等价语义代理至内部 [providerCacheKey]。
@immutable
class GatedImageKey {
  const GatedImageKey._(this.providerCacheKey, this.gate);

  final Object providerCacheKey;
  final ImageDecodeGate gate;

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    return other is GatedImageKey &&
        other.providerCacheKey == providerCacheKey &&
        identical(other.gate, gate);
  }

  @override
  int get hashCode => Object.hash(providerCacheKey, identityHashCode(gate));
}

/// 将任意 [ImageProvider] 的底层解码接入 [ImageDecodeGate]。
///
/// 即使调用方尚未切换至 [FluxSeekWidgetsBinding]，仍可对被包装的图片（如 `LazyImage`）
/// 实施 >128px 并发限流、32 MiB 像素预算与滚动期延后；若已启用 [FluxSeekWidgetsBinding]，
/// 会自动检测已包装的 [GatedImageCodec] 避免重复限流。
@immutable
class GatedImageProvider extends ImageProvider<GatedImageKey> {
  const GatedImageProvider(this.imageProvider, {this.gate});

  final ImageProvider<Object> imageProvider;
  final ImageDecodeGate? gate;

  ImageDecodeGate get _effectiveGate => gate ?? ImageDecodeGate.instance;

  @override
  Future<GatedImageKey> obtainKey(ImageConfiguration configuration) {
    Completer<GatedImageKey>? completer;
    SynchronousFuture<GatedImageKey>? syncResult;
    final targetGate = _effectiveGate;

    imageProvider.obtainKey(configuration).then(
      (Object key) {
        final wrapped = GatedImageKey._(key, targetGate);
        if (completer == null) {
          syncResult = SynchronousFuture<GatedImageKey>(wrapped);
        } else {
          completer!.complete(wrapped);
        }
      },
      onError: (Object error, StackTrace stackTrace) {
        if (completer == null) {
          completer = Completer<GatedImageKey>()
            ..completeError(error, stackTrace);
        } else {
          completer!.completeError(error, stackTrace);
        }
      },
    );

    if (syncResult != null) return syncResult!;
    completer ??= Completer<GatedImageKey>();
    return completer!.future;
  }

  @override
  ImageStreamCompleter loadImage(
    GatedImageKey key,
    ImageDecoderCallback decode,
  ) {
    final targetGate = key.gate;
    Future<ui.Codec> gatedDecode(
      ui.ImmutableBuffer buffer, {
      ui.TargetImageSizeCallback? getTargetSize,
    }) async {
      int? effectiveWidth;
      int? effectiveHeight;
      final codec = await decode(
        buffer,
        getTargetSize: (int intrinsicWidth, int intrinsicHeight) {
          final target =
              getTargetSize?.call(intrinsicWidth, intrinsicHeight) ??
              const ui.TargetImageSize();
          final resolved = ImageDecodeGate.computeEffectiveSize(
            intrinsicWidth: intrinsicWidth,
            intrinsicHeight: intrinsicHeight,
            targetWidth: target.width,
            targetHeight: target.height,
          );
          effectiveWidth = resolved.width;
          effectiveHeight = resolved.height;
          return target;
        },
      );
      if (codec is GatedImageCodec) {
        return codec;
      }
      final w = effectiveWidth;
      final h = effectiveHeight;
      if (w != null && h != null && targetGate.shouldGate(w, h)) {
        return GatedImageCodec(
          codec,
          width: w,
          height: h,
          gate: targetGate,
        );
      }
      return codec;
    }

    // ignore: protected_member
    return imageProvider.loadImage(key.providerCacheKey, gatedDecode);
  }

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    return other is GatedImageProvider &&
        other.imageProvider == imageProvider &&
        identical(other._effectiveGate, _effectiveGate);
  }

  @override
  int get hashCode =>
      Object.hash(imageProvider, identityHashCode(_effectiveGate));
}

/// 接入全局 [ImageDecodeGate] 的自定义 [WidgetsFlutterBinding]。
///
/// 在 `main()` 中使用 `FluxSeekWidgetsBinding.ensureInitialized()` 替代
/// `WidgetsFlutterBinding.ensureInitialized()` 即可自动覆盖全应用所有通过
/// `PaintingBinding.instantiateImageCodecWithSize` 解码的图片。
class FluxSeekWidgetsBinding extends WidgetsFlutterBinding {
  static WidgetsBinding ensureInitialized() {
    try {
      return WidgetsBinding.instance;
    } catch (_) {
      FluxSeekWidgetsBinding();
      return WidgetsBinding.instance;
    }
  }

  @override
  Future<ui.Codec> instantiateImageCodecWithSize(
    ui.ImmutableBuffer buffer, {
    ui.TargetImageSizeCallback? getTargetSize,
  }) async {
    final gate = ImageDecodeGate.instance;
    int? effectiveWidth;
    int? effectiveHeight;

    final codec = await super.instantiateImageCodecWithSize(
      buffer,
      getTargetSize: (int intrinsicWidth, int intrinsicHeight) {
        final target =
            getTargetSize?.call(intrinsicWidth, intrinsicHeight) ??
            const ui.TargetImageSize();
        final resolved = ImageDecodeGate.computeEffectiveSize(
          intrinsicWidth: intrinsicWidth,
          intrinsicHeight: intrinsicHeight,
          targetWidth: target.width,
          targetHeight: target.height,
        );
        effectiveWidth = resolved.width;
        effectiveHeight = resolved.height;
        return target;
      },
    );

    final w = effectiveWidth;
    final h = effectiveHeight;
    if (w != null && h != null && gate.shouldGate(w, h)) {
      return GatedImageCodec(
        codec,
        width: w,
        height: h,
        gate: gate,
      );
    }
    return codec;
  }
}
