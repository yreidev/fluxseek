import 'dart:collection';

import 'package:app_icons/app_icons.dart';
import 'package:material_ui/material_ui.dart';
import 'package:native_animated_image/native_animated_image.dart';
import 'package:visibility_detector/visibility_detector.dart';

import '../../../services/avif_image_provider.dart';
import '../../../services/image_decode_spec_memo.dart';
import '../../../services/media_geometry_memo.dart';
import '../../../utils/image_decode_gate.dart';
import '../../../utils/image_paint_gate.dart';
import '../../../utils/scroll_busy_signal.dart';
import '../../common/hero_image.dart';
import '../lazy_load_scope.dart';

/// 帖子正文懒加载图片组件
///
/// 性能优化策略：
/// - 只有进入视口后才触发加载；若正处于快速滑动（[ScrollBusySignal.isBusy]），
///   则延迟到滚动空闲后再启动加载，滑过视口的图片直接取消排队；
/// - 按屏幕宽度与 DPR 自动包装 [ResizeImage] 解码尺寸上限（默认 720..2048px），
///   并接入 [GatedImageProvider] / [ImageDecodeGate] 防止大图并发解码打满 Impeller 队列；
/// - 首绘经 [ImagePaintGate] 分帧限流（1 张/帧），摊平多图同帧集中纹理上传尖峰；
/// - 对无声明尺寸图片维持 512 条 LRU 实测宽高比记忆并同步读写 [MediaGeometryMemo]，
///   重建/冷启动首帧即按实测比例占位，避免高度跳变与回滚 correction 回跳；
/// - 构建 provider 时写入 [ImageDecodeSpecMemo]，供图片查看器零 miss 复用；
/// - 加载中采用轻量静态占位替代 `CircularProgressIndicator`，避免列表多图并发空转 Ticker；
/// - 外层包 [RepaintBoundary]，将动图逐帧与首绘重绘隔离在图片自身区域。
class LazyImage extends StatefulWidget {
  /// 无声明尺寸图片的实测宽高比记忆上限（LRU 淘汰最久未用项）。
  @visibleForTesting
  static const int maxKnownAspectRatios = 512;

  @visibleForTesting
  static void debugRememberAspectRatio(String key, double ratio) =>
      _LazyImageState._rememberAspectRatio(key, ratio);

  @visibleForTesting
  static double? debugLookupAspectRatio(String key) =>
      _LazyImageState._lookupAspectRatio(key);

  @visibleForTesting
  static int get debugKnownAspectRatioCount =>
      _LazyImageState._knownAspectRatios.length;

  @visibleForTesting
  static void debugClearKnownAspectRatios() =>
      _LazyImageState._knownAspectRatios.clear();

  final ImageProvider imageProvider;
  final double? width;
  final double? height;
  final BoxFit fit;
  final String heroTag;
  final VoidCallback? onTap;

  /// 长按回调
  final VoidCallback? onLongPress;

  /// 右键回调（桌面端）
  final GestureTapUpCallback? onSecondaryTapUp;

  /// 缓存 key（用于判断是否已加载，默认使用 heroTag）
  final String? cacheKey;

  /// 可见比例阈值，超过此值开始加载（0.0 - 1.0）
  final double visibilityThreshold;

  /// 可选显式解码宽度上限（物理像素）；为空时按组件宽度或视口宽度 × DPR 自动计算。
  final int? maxDecodeWidth;

  /// 可选显式解码高度上限（物理像素）。
  final int? maxDecodeHeight;

  /// 滚动繁忙期间是否延后新进入视口的图片加载。
  final bool deferDuringScroll;

  const LazyImage({
    super.key,
    required this.imageProvider,
    this.width,
    this.height,
    this.fit = BoxFit.contain,
    required this.heroTag,
    this.onTap,
    this.onLongPress,
    this.onSecondaryTapUp,
    this.cacheKey,
    this.visibilityThreshold = 0.01,
    this.maxDecodeWidth,
    this.maxDecodeHeight,
    this.deferDuringScroll = true,
  });

  @override
  State<LazyImage> createState() => _LazyImageState();
}

class _LazyImageState extends State<LazyImage> {
  /// 无声明尺寸图片的实测宽高比记忆（cacheKey/URL → w/h）。
  static final LinkedHashMap<String, double> _knownAspectRatios =
      LinkedHashMap<String, double>();

  static double? _lookupAspectRatio(String key) {
    final value = _knownAspectRatios.remove(key);
    if (value != null) {
      _knownAspectRatios[key] = value;
    }
    return value;
  }

  static void _rememberAspectRatio(String key, double ratio) {
    if (key.isEmpty || !ratio.isFinite || ratio <= 0) return;
    _knownAspectRatios.remove(key);
    _knownAspectRatios[key] = ratio;
    while (_knownAspectRatios.length > LazyImage.maxKnownAspectRatios) {
      _knownAspectRatios.remove(_knownAspectRatios.keys.first);
    }
  }

  bool _shouldLoad = false;
  bool _initialized = false;
  bool _pendingVisibleLoad = false;
  bool _listeningScrollBusy = false;

  /// 本次会话解析到的实测比例（优先于静态记忆，驱动 AspectRatio）。
  double? _resolvedRatio;
  ImageStream? _ratioStream;
  ImageStreamListener? _ratioListener;

  /// 首绘闸门：首帧解码完成后是否已获准真正上屏（见 [ImagePaintGate]）。
  bool _paintAdmitted = false;

  /// 非 null = 正在闸门队列中排队（防重复入队；dispose/换图时出队）。
  VoidCallback? _gateWaiter;

  late final DisposableBuildContext<State<LazyImage>> _scrollAwareContext =
      DisposableBuildContext<State<LazyImage>>(this);

  String get _cacheKey => widget.cacheKey ?? widget.heroTag;

  String? get _memoKey {
    final key = widget.cacheKey;
    return (key != null && key.isNotEmpty) ? key : null;
  }

  bool get _hasFixedBox =>
      widget.width != null && widget.height != null && widget.height! > 0;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!_initialized) {
      _initialized = true;
      if (LazyLoadScope.isLoaded(context, _cacheKey)) {
        _shouldLoad = true;
      }
    }
    if (_shouldLoad) {
      _resolveRatioIfNeeded();
    }
  }

  @override
  void didUpdateWidget(LazyImage oldWidget) {
    super.didUpdateWidget(oldWidget);
    final providerChanged = oldWidget.imageProvider != widget.imageProvider;
    final cacheKeyChanged = oldWidget.cacheKey != widget.cacheKey;
    if (providerChanged || cacheKeyChanged) {
      _stopRatioResolve();
      _resolvedRatio = null;
      _cancelGateWait();
      _paintAdmitted = false;
      if (_shouldLoad) {
        _resolveRatioIfNeeded();
      }
    }
  }

  @override
  void dispose() {
    _stopRatioResolve();
    _cancelGateWait();
    _scrollAwareContext.dispose();
    _detachScrollBusyListener();
    super.dispose();
  }

  void _attachScrollBusyListener() {
    if (_listeningScrollBusy) return;
    _listeningScrollBusy = true;
    ScrollBusySignal.busyNotifier.addListener(_onScrollBusyChanged);
  }

  void _detachScrollBusyListener() {
    if (!_listeningScrollBusy) return;
    _listeningScrollBusy = false;
    ScrollBusySignal.busyNotifier.removeListener(_onScrollBusyChanged);
  }

  void _onScrollBusyChanged() {
    if (!ScrollBusySignal.isBusy && _pendingVisibleLoad && mounted) {
      _pendingVisibleLoad = false;
      _detachScrollBusyListener();
      _triggerLoad();
    }
  }

  void _triggerLoad() {
    if (!_shouldLoad && mounted) {
      _pendingVisibleLoad = false;
      _detachScrollBusyListener();
      LazyLoadScope.markLoaded(context, _cacheKey);
      setState(() => _shouldLoad = true);
      _resolveRatioIfNeeded();
    }
  }

  void _handleVisibilityChanged(VisibilityInfo info) {
    if (_shouldLoad) return;
    final isVisible = info.visibleFraction >= widget.visibilityThreshold;
    if (isVisible) {
      if (!widget.deferDuringScroll || !ScrollBusySignal.isBusy) {
        _triggerLoad();
      } else {
        _pendingVisibleLoad = true;
        _attachScrollBusyListener();
      }
    } else if (_pendingVisibleLoad) {
      // 在滚动停稳前已离开视口：取消待加载排队，节省带宽与解码槽
      _pendingVisibleLoad = false;
      _detachScrollBusyListener();
    }
  }

  /// 监听与 build 中同一 provider 的 ImageStream 获取实测尺寸（共享 ImageCache
  /// 条目，不产生第二次解码），记入 LRU 与 [MediaGeometryMemo]。
  /// 仅无声明尺寸的图在进入加载态后启动；拿到首帧即移除监听。
  void _resolveRatioIfNeeded() {
    if (_hasFixedBox || _ratioListener != null) return;

    final stream = ScrollAwareImageProvider(
      context: _scrollAwareContext,
      imageProvider: _resolveBoundedProvider(context),
    ).resolve(createLocalImageConfiguration(context));

    void onImage(ImageInfo info, bool synchronousCall) {
      final imgW = info.image.width.toDouble();
      final imgH = info.image.height.toDouble();
      info.dispose();
      if (imgW <= 0 || imgH <= 0) {
        _stopRatioResolve();
        return;
      }
      final ratio = imgW / imgH;
      final memoKey = _memoKey;
      if (memoKey != null) {
        _rememberAspectRatio(memoKey, ratio);
        // 持久备忘：冷启动后首次挂载也能加载前预留精确高度
        MediaGeometryMemo.remember(memoKey, imgW, imgH);
      }
      _stopRatioResolve();
      if (_resolvedRatio != null && (ratio - _resolvedRatio!).abs() < 0.01) {
        return;
      }
      if (synchronousCall) {
        _resolvedRatio = ratio;
      } else if (mounted) {
        setState(() => _resolvedRatio = ratio);
      }
    }

    final listener = ImageStreamListener(
      onImage,
      onError: (_, _) => _stopRatioResolve(),
    );
    _ratioStream = stream;
    _ratioListener = listener;
    stream.addListener(listener);
  }

  void _stopRatioResolve() {
    final listener = _ratioListener;
    if (listener != null) {
      _ratioStream?.removeListener(listener);
    }
    _ratioListener = null;
    _ratioStream = null;
  }

  void _handleGateAdmitted() {
    _gateWaiter = null;
    if (!mounted) return;
    setState(() => _paintAdmitted = true);
  }

  void _cancelGateWait() {
    final waiter = _gateWaiter;
    if (waiter != null) {
      ImagePaintGate.cancel(waiter);
      _gateWaiter = null;
    }
  }

  double? _lookupKnownRatio() {
    if (_hasFixedBox) return null;
    var knownRatio = _resolvedRatio;
    final memoKey = _memoKey;
    if (knownRatio == null && memoKey != null) {
      knownRatio = _lookupAspectRatio(memoKey);
      if (knownRatio == null) {
        final memo = MediaGeometryMemo.peek(memoKey);
        if (memo != null && memo.$2 > 0) {
          knownRatio = memo.$1 / memo.$2;
          _rememberAspectRatio(memoKey, knownRatio);
        }
      }
    }
    return (knownRatio != null && knownRatio > 0) ? knownRatio : null;
  }

  ImageProvider _resolveBoundedProvider(BuildContext context) {
    final provider = widget.imageProvider;

    ImageProvider resolved;
    // NativeAnimatedImageProvider 不消费 Flutter 的 ResizeImage / instantiateImageCodecWithSize
    if (provider is NativeAnimatedImageProvider) {
      resolved = provider;
    } else {
      final dpr = MediaQuery.devicePixelRatioOf(context);
      final viewportWidth = MediaQuery.sizeOf(context).width;

      final int capWidth;
      if (widget.maxDecodeWidth != null && widget.maxDecodeWidth! > 0) {
        capWidth = widget.maxDecodeWidth!;
      } else if (widget.width != null &&
          widget.width!.isFinite &&
          widget.width! > 0) {
        capWidth = (widget.width! * dpr).round().clamp(1, 2048);
      } else {
        capWidth = (viewportWidth * dpr).round().clamp(720, 2048);
      }

      int? capHeight;
      if (widget.maxDecodeHeight != null && widget.maxDecodeHeight! > 0) {
        capHeight = widget.maxDecodeHeight!;
      } else if (widget.height != null &&
          widget.height!.isFinite &&
          widget.height! > 0) {
        capHeight = (widget.height! * dpr).round().clamp(1, 4096);
      }

      if (provider is AvifImageProvider) {
        if (provider.targetWidth == null &&
            provider.targetHeight == null &&
            provider.targetSize == null) {
          resolved = provider.withTargetSize(
            targetWidth: capWidth,
            targetHeight: capHeight,
          );
        } else {
          resolved = provider;
        }
      } else if (provider is GatedImageProvider) {
        resolved = provider;
      } else {
        final ImageProvider sizedProvider = provider is ResizeImage
            ? provider
            : ResizeImage(
                provider,
                width: capWidth,
                height: capHeight,
                policy: ResizeImagePolicy.fit,
              );
        resolved = GatedImageProvider(sizedProvider);
      }
    }

    final memoKey = _memoKey;
    if (memoKey != null) {
      ImageDecodeSpecMemo.remember(memoKey, resolved);
    }
    return resolved;
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final knownRatio = _lookupKnownRatio();

    if (_shouldLoad) {
      return _buildImageWidget(context, theme, knownRatio: knownRatio);
    }

    final placeholder = _buildStaticPlaceholder(theme, knownRatio: knownRatio);

    return VisibilityDetector(
      key: Key('lazy-image-${widget.heroTag}'),
      onVisibilityChanged: _handleVisibilityChanged,
      child: placeholder,
    );
  }

  Widget _buildStaticPlaceholder(ThemeData theme, {double? knownRatio}) {
    final placeholder = Container(
      decoration: BoxDecoration(
        color: theme.colorScheme.surfaceContainerHighest.withAlpha(60),
        borderRadius: BorderRadius.circular(8),
      ),
    );

    if (_hasFixedBox) {
      return AspectRatio(
        aspectRatio: widget.width! / widget.height!,
        child: placeholder,
      );
    }

    if (knownRatio != null) {
      return AspectRatio(aspectRatio: knownRatio, child: placeholder);
    }

    return SizedBox(
      width: widget.width,
      height: widget.height ?? 200,
      child: placeholder,
    );
  }

  Widget _buildFramePlaceholder(ThemeData theme, {required bool fillParent}) {
    // 静态浅色占位（无 CircularProgressIndicator Ticker，避免长帖快滚多图掉帧）
    return Container(
      width: widget.width,
      height: fillParent ? null : (widget.height ?? 200),
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: theme.colorScheme.surfaceContainerHighest.withValues(
          alpha: 0.28,
        ),
        borderRadius: BorderRadius.circular(8),
      ),
    );
  }

  Widget _buildImageWidget(
    BuildContext context,
    ThemeData theme, {
    double? knownRatio,
  }) {
    final boundedProvider = _resolveBoundedProvider(context);
    final fillParent = _hasFixedBox || knownRatio != null;

    final imageChild = Image(
      image: boundedProvider,
      fit: widget.fit,
      width: widget.width,
      height: widget.height,
      gaplessPlayback: true,
      frameBuilder: (context, child, frame, wasSynchronouslyLoaded) {
        if (frame == null) {
          return _buildFramePlaceholder(theme, fillParent: fillParent);
        }
        // 首绘闸门：缓存同步命中（纹理早已上传）与已获准的直接显示；
        // 新解码完成的图申请本帧名额，拿不到先继续占位，获准回调里
        // setState 放行 —— 多图同帧集中上传由此摊成逐帧一张。
        if (wasSynchronouslyLoaded || _paintAdmitted) return child;
        if (_gateWaiter == null) {
          final waiter = _handleGateAdmitted;
          if (ImagePaintGate.admit(waiter)) {
            _paintAdmitted = true;
            return child;
          }
          _gateWaiter = waiter;
        }
        return _buildFramePlaceholder(theme, fillParent: fillParent);
      },
      errorBuilder: (context, error, stackTrace) {
        return Container(
          width: widget.width,
          height: fillParent ? null : (widget.height ?? 200),
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: theme.colorScheme.surfaceContainerHighest.withValues(
              alpha: 0.2,
            ),
            borderRadius: BorderRadius.circular(8),
          ),
          child: Icon(
            Symbols.broken_image_rounded,
            color: theme.colorScheme.outline,
            size: 32,
          ),
        );
      },
    );

    Widget imageWidget = HeroImage(
      heroTag: widget.heroTag,
      onTap: widget.onTap,
      onLongPress: widget.onLongPress,
      onSecondaryTapUp: widget.onSecondaryTapUp,
      child: imageChild,
    );

    // 重绘隔离：动图逐帧与首绘只重画图片区域，不连带外层帖子节点
    imageWidget = RepaintBoundary(child: imageWidget);

    if (_hasFixedBox) {
      return AspectRatio(
        aspectRatio: widget.width! / widget.height!,
        child: imageWidget,
      );
    }

    if (knownRatio != null) {
      return AspectRatio(aspectRatio: knownRatio, child: imageWidget);
    }

    return imageWidget;
  }
}
