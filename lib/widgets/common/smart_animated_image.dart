import 'package:app_icons/app_icons.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_cache_manager/flutter_cache_manager.dart';
import 'package:material_ui/material_ui.dart';

import '../../l10n/s.dart';
import '../../services/animated_image_service.dart';

/// 智能动图组件：自动按魔数 / Content-Type / URL 路由解码器，并带安全降级。
///
/// - GIF / APNG / 动画 WebP → `native_animated_image`
/// - AVIF → `AvifImageProvider`
/// - 静态图片 → `CachedNetworkImageProvider` / `MemoryImage`
///
/// 当原生动图解码器在特定平台或异常样本上解码失败时，会自动降级一次到
/// Flutter 标准图片 Provider 重试，避免直接白屏。
class SmartAnimatedImage extends StatefulWidget {
  final String url;
  final Uint8List? bytes;
  final String? contentType;
  final double? width;
  final double? height;
  final BoxFit? fit;
  final double scale;
  final BaseCacheManager? cacheManager;
  final Map<String, String>? headers;
  final int? memCacheWidth;
  final int? memCacheHeight;
  final bool preferAvifThumbnail;
  final bool gaplessPlayback;
  final FilterQuality filterQuality;
  final String? semanticLabel;
  final WidgetBuilder? placeholder;
  final ImageErrorWidgetBuilder? errorBuilder;

  const SmartAnimatedImage({
    super.key,
    required this.url,
    this.bytes,
    this.contentType,
    this.width,
    this.height,
    this.fit,
    this.scale = 1.0,
    this.cacheManager,
    this.headers,
    this.memCacheWidth,
    this.memCacheHeight,
    this.preferAvifThumbnail = true,
    this.gaplessPlayback = true,
    this.filterQuality = FilterQuality.low,
    this.semanticLabel,
    this.placeholder,
    this.errorBuilder,
  });

  @override
  State<SmartAnimatedImage> createState() => _SmartAnimatedImageState();
}

class _SmartAnimatedImageState extends State<SmartAnimatedImage> {
  bool _fallbackToStandard = false;

  @override
  void didUpdateWidget(covariant SmartAnimatedImage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.url != widget.url ||
        oldWidget.contentType != widget.contentType ||
        !identical(oldWidget.bytes, widget.bytes)) {
      _fallbackToStandard = false;
    }
  }

  @override
  Widget build(BuildContext context) {
    final detectedFormat = AnimatedImageService.detect(
      bytes: widget.bytes,
      contentType: widget.contentType,
      url: widget.url,
    );
    final usingNativeAnimated =
        !_fallbackToStandard &&
        AnimatedImageService.isNativeAnimatedFormat(detectedFormat);

    final provider = AnimatedImageService.createProvider(
      url: widget.url,
      bytes: widget.bytes,
      contentType: widget.contentType,
      scale: widget.scale,
      cacheManager: widget.cacheManager,
      headers: widget.headers,
      memCacheWidth: widget.memCacheWidth,
      memCacheHeight: widget.memCacheHeight,
      preferAvifThumbnail: widget.preferAvifThumbnail,
      forceStandardFallback: _fallbackToStandard,
    );

    return Image(
      image: provider,
      width: widget.width,
      height: widget.height,
      fit: widget.fit,
      gaplessPlayback: widget.gaplessPlayback,
      filterQuality: widget.filterQuality,
      semanticLabel: widget.semanticLabel,
      frameBuilder: widget.placeholder != null ? _buildFrame : null,
      errorBuilder: (context, error, stackTrace) {
        if (usingNativeAnimated) {
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (mounted && !_fallbackToStandard) {
              setState(() => _fallbackToStandard = true);
            }
          });
          if (widget.placeholder != null) {
            return widget.placeholder!(context);
          }
          return SizedBox(width: widget.width, height: widget.height);
        }
        final customError = widget.errorBuilder;
        if (customError != null) {
          return customError(context, error, stackTrace);
        }
        return _defaultErrorBuilder(context);
      },
    );
  }

  Widget _buildFrame(
    BuildContext context,
    Widget child,
    int? frame,
    bool wasSynchronouslyLoaded,
  ) {
    if (wasSynchronouslyLoaded || frame != null) return child;
    return widget.placeholder!(context);
  }

  Widget _defaultErrorBuilder(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    return Tooltip(
      message: context.l10n.animatedImage_decodeFailed,
      child: SizedBox(
        width: widget.width,
        height: widget.height,
        child: Center(
          child: Icon(
            Symbols.broken_image_rounded,
            color: colorScheme.onSurfaceVariant,
          ),
        ),
      ),
    );
  }
}
