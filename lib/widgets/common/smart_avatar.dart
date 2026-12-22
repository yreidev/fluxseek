import 'dart:collection';

import 'package:app_icons/app_icons.dart';
import 'package:cached_network_image/cached_network_image.dart';
import 'package:jovial_svg/jovial_svg.dart';
import 'package:material_ui/material_ui.dart';

import '../../services/app_cache_manager.dart';
import '../../utils/svg_utils.dart';

/// 智能头像组件
///
/// 性能优化设计：
/// - 使用独立 [AvatarCacheManager] 分池，避免头像与帖子正文图片互相淘汰；
/// - 绕过重型 `CachedNetworkImage` / `OctoImage`（每头像 2 个 AnimationController），
///   直接使用轻量 [Image] + DPR 感知 [ResizeImage] 解码上限；
/// - 使用静态浅色圆底占位替代列表中空转的 `CircularProgressIndicator` Ticker；
/// - 按 URL LRU 缓存已解析的 [ScalableImage] 与非 SVG 嗅探结果，`build()` 绝不重复解析 SVG XML。
class SmartAvatar extends StatefulWidget {
  final String? imageUrl;
  final double radius;
  final String? fallbackText;
  final Color? backgroundColor;
  final Color? foregroundColor;
  final BoxBorder? border;

  const SmartAvatar({
    super.key,
    this.imageUrl,
    required this.radius,
    this.fallbackText,
    this.backgroundColor,
    this.foregroundColor,
    this.border,
  });

  /// 清理已解析的 SVG 头像缓存与非 SVG 嗅探备忘（可在内存压力回调中调用）。
  static void clearSvgCache() {
    _SmartAvatarState._clearCaches();
  }

  @override
  State<SmartAvatar> createState() => _SmartAvatarState();
}

class _SmartAvatarState extends State<SmartAvatar> {
  static final AvatarCacheManager _cacheManager = AvatarCacheManager();

  static const int _maxSvgCacheEntries = 200;
  static const int _maxNonSvgMemoEntries = 1500;

  /// 已解析的 SVG 头像 LRU 缓存，避免每次 build 同步重新解析 XML。
  static final LinkedHashMap<String, ScalableImage> _svgCache =
      LinkedHashMap<String, ScalableImage>();

  /// 已知非 SVG URL 备忘 LRU，避免解码失败后重复读取磁盘嗅探。
  static final LinkedHashMap<String, bool> _nonSvgMemo =
      LinkedHashMap<String, bool>();

  /// 并发去重：同一 URL 仅触发一次磁盘读取与 SVG 解析。
  static final Map<String, Future<ScalableImage?>> _inFlightSvgProbes = {};

  static void _clearCaches() {
    _svgCache.clear();
    _nonSvgMemo.clear();
  }

  static ScalableImage? _getCachedSvg(String url) {
    final hit = _svgCache.remove(url);
    if (hit != null) {
      _svgCache[url] = hit;
    }
    return hit;
  }

  static void _putCachedSvg(String url, ScalableImage image) {
    _nonSvgMemo.remove(url);
    _svgCache.remove(url);
    _svgCache[url] = image;
    while (_svgCache.length > _maxSvgCacheEntries) {
      _svgCache.remove(_svgCache.keys.first);
    }
  }

  static bool _isKnownNonSvg(String url) {
    final hit = _nonSvgMemo.remove(url);
    if (hit != null) {
      _nonSvgMemo[url] = hit;
      return true;
    }
    return false;
  }

  static void _markNonSvg(String url) {
    _nonSvgMemo.remove(url);
    _nonSvgMemo[url] = true;
    while (_nonSvgMemo.length > _maxNonSvgMemoEntries) {
      _nonSvgMemo.remove(_nonSvgMemo.keys.first);
    }
  }

  static Future<ScalableImage?> _probeAndParseSvg(String url) {
    final cached = _getCachedSvg(url);
    if (cached != null) return Future<ScalableImage?>.value(cached);
    if (_isKnownNonSvg(url)) return Future<ScalableImage?>.value(null);

    return _inFlightSvgProbes.putIfAbsent(url, () async {
      try {
        final file = await _cacheManager.getSingleFile(url);
        final bytes = await file.readAsBytes();
        if (bytes.isEmpty || !_isSvgContent(bytes)) {
          _markNonSvg(url);
          return null;
        }
        final svgString = SvgUtils.sanitize(String.fromCharCodes(bytes));
        final si = ScalableImage.fromSvgString(svgString, warnF: (_) {});
        _putCachedSvg(url, si);
        return si;
      } catch (_) {
        return null;
      } finally {
        _inFlightSvgProbes.remove(url);
      }
    });
  }

  static bool _isSvgContent(List<int> bytes) {
    if (bytes.length < 5) return false;

    int start = 0;
    while (start < bytes.length &&
        (bytes[start] <= 32 ||
            bytes[start] == 0xEF ||
            bytes[start] == 0xBB ||
            bytes[start] == 0xBF)) {
      start++;
    }

    if (start >= bytes.length - 4) return false;
    final prefix = String.fromCharCodes(bytes.sublist(start, start + 5));
    return prefix.startsWith('<svg') || prefix.startsWith('<?xml');
  }

  ScalableImage? _detectedSvg;

  @override
  void initState() {
    super.initState();
    final url = widget.imageUrl;
    if (url != null && url.isNotEmpty) {
      _detectedSvg = _getCachedSvg(url);
    }
  }

  @override
  void didUpdateWidget(SmartAvatar oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.imageUrl != widget.imageUrl) {
      final url = widget.imageUrl;
      _detectedSvg = (url != null && url.isNotEmpty) ? _getCachedSvg(url) : null;
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final bgColor = widget.backgroundColor ?? Colors.transparent;
    final fgColor =
        widget.foregroundColor ?? theme.colorScheme.onPrimaryContainer;

    double borderWidth = 0;
    if (widget.border is Border) {
      borderWidth = (widget.border as Border).top.width;
    }
    final innerRadius = (widget.radius - borderWidth).clamp(1.0, double.infinity);
    final innerSize = innerRadius * 2;
    final url = widget.imageUrl;

    Widget child;
    if (url == null || url.isEmpty) {
      child = _buildFallback(fgColor, innerRadius);
    } else {
      final cachedSvg = _detectedSvg ?? _getCachedSvg(url);
      if (cachedSvg != null) {
        child = SizedBox(
          width: innerSize,
          height: innerSize,
          child: ScalableImageWidget(si: cachedSvg, fit: BoxFit.cover),
        );
      } else {
        final dpr = MediaQuery.devicePixelRatioOf(context);
        final decodePx = (innerSize * dpr).round().clamp(1, 512);
        final ImageProvider provider = AvifImageProvider.isAvifUrl(url)
            ? AvifImageProvider(
                url,
                cacheManager: _cacheManager,
                singleFrame: true,
                targetSize: decodePx,
              )
            : ResizeImage(
                CachedNetworkImageProvider(
                  url,
                  cacheManager: _cacheManager,
                ),
                width: decodePx,
                height: decodePx,
                policy: ResizeImagePolicy.fit,
              );

        child = Image(
          image: provider,
          width: innerSize,
          height: innerSize,
          fit: BoxFit.cover,
          gaplessPlayback: true,
          filterQuality: FilterQuality.medium,
          frameBuilder: (context, imageChild, frame, wasSynchronouslyLoaded) {
            if (wasSynchronouslyLoaded || frame != null) return imageChild;
            return _buildStaticLoading(theme, innerSize);
          },
          errorBuilder: (context, error, stackTrace) {
            if (_isKnownNonSvg(url)) {
              return _buildFallback(fgColor, innerRadius);
            }
            return _SvgFallbackBuilder(
              imageUrl: url,
              size: innerSize,
              onSvgDetected: (si) {
                if (mounted && widget.imageUrl == url) {
                  setState(() => _detectedSvg = si);
                }
              },
              placeholder: _buildStaticLoading(theme, innerSize),
              fallback: _buildFallback(fgColor, innerRadius),
            );
          },
        );
      }
    }

    // 使用 BoxDecoration + shape: circle 确保 Hero 动画时保持圆形
    Widget avatar = Container(
      width: innerSize,
      height: innerSize,
      decoration: BoxDecoration(color: bgColor, shape: BoxShape.circle),
      clipBehavior: Clip.antiAlias,
      child: child,
    );

    if (widget.border != null) {
      avatar = Container(
        width: widget.radius * 2,
        height: widget.radius * 2,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          border: widget.border,
        ),
        alignment: Alignment.center,
        child: avatar,
      );
    }

    return avatar;
  }

  /// 轻量静态浅色圆形占位（零 AnimationController / 零 Ticker 开销）。
  Widget _buildStaticLoading(ThemeData theme, double size) {
    return ColoredBox(
      color: theme.colorScheme.surfaceContainerHighest.withValues(alpha: 0.45),
      child: SizedBox(width: size, height: size),
    );
  }

  Widget _buildFallback(Color fgColor, double radius) {
    if (widget.fallbackText != null && widget.fallbackText!.isNotEmpty) {
      return Center(
        child: Text(
          widget.fallbackText![0].toUpperCase(),
          style: TextStyle(
            color: fgColor,
            fontWeight: FontWeight.bold,
            fontSize: radius * 0.8,
          ),
        ),
      );
    }
    return Center(
      child: Icon(Symbols.person_rounded, size: radius, color: fgColor),
    );
  }
}

/// SVG 检测和渲染组件（复用 [_SmartAvatarState] 的并发去重与解析缓存）。
class _SvgFallbackBuilder extends StatefulWidget {
  final String imageUrl;
  final double size;
  final void Function(ScalableImage si) onSvgDetected;
  final Widget placeholder;
  final Widget fallback;

  const _SvgFallbackBuilder({
    required this.imageUrl,
    required this.size,
    required this.onSvgDetected,
    required this.placeholder,
    required this.fallback,
  });

  @override
  State<_SvgFallbackBuilder> createState() => _SvgFallbackBuilderState();
}

class _SvgFallbackBuilderState extends State<_SvgFallbackBuilder> {
  ScalableImage? _svgImage;
  bool _checked = false;

  @override
  void initState() {
    super.initState();
    _checkForSvg();
  }

  @override
  void didUpdateWidget(_SvgFallbackBuilder oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.imageUrl != widget.imageUrl) {
      _svgImage = null;
      _checked = false;
      _checkForSvg();
    }
  }

  Future<void> _checkForSvg() async {
    final url = widget.imageUrl;
    final si = await _SmartAvatarState._probeAndParseSvg(url);
    if (!mounted || widget.imageUrl != url) return;
    if (si != null) {
      setState(() {
        _svgImage = si;
        _checked = true;
      });
      widget.onSvgDetected(si);
    } else {
      setState(() => _checked = true);
    }
  }

  @override
  Widget build(BuildContext context) {
    final si = _svgImage;
    if (si != null) {
      return SizedBox(
        width: widget.size,
        height: widget.size,
        child: ScalableImageWidget(si: si, fit: BoxFit.cover),
      );
    }
    if (!_checked) {
      return widget.placeholder;
    }
    return widget.fallback;
  }
}
