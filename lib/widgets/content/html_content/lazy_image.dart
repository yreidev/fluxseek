import 'package:app_icons/app_icons.dart';
import 'package:material_ui/material_ui.dart';
import 'package:native_animated_image/native_animated_image.dart';
import 'package:visibility_detector/visibility_detector.dart';

import '../../../services/avif_image_provider.dart';
import '../../../utils/image_decode_gate.dart';
import '../../../utils/scroll_busy_signal.dart';
import '../../common/hero_image.dart';
import '../lazy_load_scope.dart';

/// 懒加载图片组件
///
/// 性能优化策略：
/// - 只有进入视口后才触发加载；若正处于快速滑动（[ScrollBusySignal.isBusy]），
///   则延迟到滚动空闲后再启动加载，滑过视口的图片直接取消排队；
/// - 按屏幕宽度与 DPR 自动包装 [ResizeImage] 解码尺寸上限（默认 720..2048px），
///   并接入 [GatedImageProvider] / [ImageDecodeGate] 防止大图并发解码打满 Impeller 队列；
/// - 加载中采用轻量静态占位替代 `CircularProgressIndicator`，避免列表多图并发空转 Ticker。
class LazyImage extends StatefulWidget {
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
  bool _shouldLoad = false;
  bool _initialized = false;
  bool _pendingVisibleLoad = false;
  bool _listeningScrollBusy = false;

  String get _cacheKey => widget.cacheKey ?? widget.heroTag;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!_initialized) {
      _initialized = true;
      if (LazyLoadScope.isLoaded(context, _cacheKey)) {
        _shouldLoad = true;
      }
    }
  }

  @override
  void dispose() {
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

  ImageProvider _resolveBoundedProvider(BuildContext context) {
    final provider = widget.imageProvider;

    // NativeAnimatedImageProvider 不消费 Flutter 的 ResizeImage / instantiateImageCodecWithSize
    if (provider is NativeAnimatedImageProvider) {
      return provider;
    }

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
        return provider.withTargetSize(
          targetWidth: capWidth,
          targetHeight: capHeight,
        );
      }
      return provider;
    }

    if (provider is GatedImageProvider) {
      return provider;
    }

    final ImageProvider sizedProvider = provider is ResizeImage
        ? provider
        : ResizeImage(
            provider,
            width: capWidth,
            height: capHeight,
            policy: ResizeImagePolicy.fit,
          );

    return GatedImageProvider(sizedProvider);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    if (_shouldLoad) {
      return _buildImageWidget(context, theme);
    }

    final placeholder = _buildStaticPlaceholder(theme);

    return VisibilityDetector(
      key: Key('lazy-image-${widget.heroTag}'),
      onVisibilityChanged: _handleVisibilityChanged,
      child: placeholder,
    );
  }

  Widget _buildStaticPlaceholder(ThemeData theme) {
    final placeholder = Container(
      decoration: BoxDecoration(
        color: theme.colorScheme.surfaceContainerHighest.withAlpha(60),
        borderRadius: BorderRadius.circular(8),
      ),
    );

    if (widget.width != null && widget.height != null && widget.height! > 0) {
      return AspectRatio(
        aspectRatio: widget.width! / widget.height!,
        child: placeholder,
      );
    }

    return SizedBox(
      width: widget.width,
      height: widget.height ?? 200,
      child: placeholder,
    );
  }

  Widget _buildImageWidget(BuildContext context, ThemeData theme) {
    final boundedProvider = _resolveBoundedProvider(context);

    final imageChild = Image(
      image: boundedProvider,
      fit: widget.fit,
      width: widget.width,
      height: widget.height,
      gaplessPlayback: true,
      frameBuilder: (context, child, frame, wasSynchronouslyLoaded) {
        if (wasSynchronouslyLoaded || frame != null) return child;
        // 静态浅色占位（无 CircularProgressIndicator Ticker，避免长帖快滚多图掉帧）
        return Container(
          width: widget.width,
          height: widget.height ?? 200,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: theme.colorScheme.surfaceContainerHighest.withValues(
              alpha: 0.28,
            ),
            borderRadius: BorderRadius.circular(8),
          ),
        );
      },
      errorBuilder: (context, error, stackTrace) {
        return Container(
          width: widget.width,
          height: widget.height ?? 200,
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

    final imageWidget = HeroImage(
      heroTag: widget.heroTag,
      onTap: widget.onTap,
      onLongPress: widget.onLongPress,
      onSecondaryTapUp: widget.onSecondaryTapUp,
      child: imageChild,
    );

    if (widget.width != null && widget.height != null && widget.height! > 0) {
      return AspectRatio(
        aspectRatio: widget.width! / widget.height!,
        child: imageWidget,
      );
    }

    return imageWidget;
  }
}
