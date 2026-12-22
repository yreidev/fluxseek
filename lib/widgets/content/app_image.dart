import 'package:app_icons/app_icons.dart';
import 'package:material_ui/material_ui.dart';
import 'package:cached_network_image/cached_network_image.dart';
import 'package:jovial_svg/jovial_svg.dart';
import '../../services/nodeseek/node_seek_client.dart';
import '../../services/app_cache_manager.dart';
import '../../pages/image_viewer_page.dart';
import '../../utils/svg_utils.dart';

/// 内容图片组件
///
/// 基于 CachedNetworkImage，支持：
/// - 内存缓存 + 磁盘缓存
/// - SVG 图片渲染
/// - upload:// 短链接解析
/// - Cloudflare 鉴权
/// - 点击查看大图 (Lightbox)
class AppImage extends StatefulWidget {
  final String url;
  final double? width;
  final double? height;
  final BoxFit fit;
  final bool enableLightbox;
  final String? heroTag;
  final List<String> galleryImages;
  final int initialIndex;

  const AppImage({
    super.key,
    required this.url,
    this.width,
    this.height,
    this.fit = BoxFit.cover,
    this.enableLightbox = false,
    this.heroTag,
    this.galleryImages = const [],
    this.initialIndex = 0,
  });

  @override
  State<AppImage> createState() => _AppImageState();
}

class _AppImageState extends State<AppImage> {
  String? _resolvedUrl;
  bool _isLoading = true;
  bool _hasError = false;

  /// 缓存解析后的 ScalableImage，避免每次 build 都重新执行 getSingleFile() SQLite 查询
  ScalableImage? _svgSi;

  static final AppCacheManager _cacheManager = AppCacheManager();

  @override
  void initState() {
    super.initState();
    _resolveUrl();
  }

  @override
  void didUpdateWidget(AppImage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.url != widget.url) {
      _svgSi = null;
      _resolveUrl();
    }
  }

  Future<void> _resolveUrl() async {
    if (!widget.url.startsWith('upload://')) {
      // 普通 URL，不需要解析
      if (mounted) {
        setState(() {
          _resolvedUrl = widget.url;
          _isLoading = false;
          _hasError = false;
        });
      }
      return;
    }

    // 需要解析短链接
    setState(() {
      _isLoading = true;
      _hasError = false;
    });

    try {
      final resolved = await NodeSeekClient().resolveShortUrl(widget.url);
      if (mounted) {
        setState(() {
          _resolvedUrl = resolved;
          _isLoading = false;
          _hasError = resolved == null;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _isLoading = false;
          _hasError = true;
        });
      }
    }
  }

  bool get _isSvg {
    if (_resolvedUrl == null) return false;
    final uri = Uri.tryParse(_resolvedUrl!);
    if (uri == null) return false;
    return uri.path.toLowerCase().endsWith('.svg');
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    if (_isLoading) {
      return _buildPlaceholder(theme);
    }

    if (_hasError || _resolvedUrl == null) {
      return _buildErrorWidget(theme);
    }

    Widget imageWidget;
    if (_isSvg) {
      imageWidget = _buildSvgImage(theme);
    } else {
      imageWidget = _buildCachedImage(theme);
    }

    // Hero 动画
    if (widget.heroTag != null) {
      imageWidget = Hero(tag: widget.heroTag!, child: imageWidget);
    }

    // Lightbox
    if (widget.enableLightbox && !_isSvg) {
      return GestureDetector(onTap: _openLightbox, child: imageWidget);
    }

    return imageWidget;
  }

  Widget _buildCachedImage(ThemeData theme) {
    final dpr = MediaQuery.of(context).devicePixelRatio;

    // 优化内存占用：始终限制解码尺寸，避免原始分辨率图片占满内存缓存
    // 有明确宽度时按宽度缩放；否则以屏幕宽度为上限
    final int memCacheWidth;
    if (widget.width != null) {
      memCacheWidth = (widget.width! * dpr).toInt();
    } else {
      final screenWidth = MediaQuery.of(context).size.width;
      memCacheWidth = (screenWidth * dpr).toInt();
    }

    return CachedNetworkImage(
      imageUrl: _resolvedUrl!,
      cacheManager: _cacheManager,
      httpHeaders: contentImageRequestHeaders(_resolvedUrl!),
      width: widget.width,
      height: widget.height,
      fit: widget.fit,
      fadeInDuration: const Duration(milliseconds: 200),
      fadeOutDuration: const Duration(milliseconds: 200),
      placeholder: (context, url) => _buildPlaceholder(theme),
      errorWidget: (context, url, error) => _buildErrorWidget(theme),
      memCacheWidth: memCacheWidth,
      memCacheHeight: widget.height != null
          ? (widget.height! * dpr).toInt()
          : null,
    );
  }

  Widget _buildSvgImage(ThemeData theme) {
    // 已缓存 ScalableImage 则直接渲染
    if (_svgSi != null) {
      final siWidth = widget.width ?? _svgSi!.viewport.width;
      final siHeight = widget.height ?? _svgSi!.viewport.height;
      return SizedBox(
        width: siWidth,
        height: siHeight,
        child: ScalableImageWidget(si: _svgSi!, fit: widget.fit),
      );
    }

    // 首次加载：异步获取文件并缓存结果
    _loadSvgContent();
    return _buildPlaceholder(theme);
  }

  Future<void> _loadSvgContent() async {
    try {
      final file = await _cacheManager.getSingleFile(_resolvedUrl!);
      var content = await file.readAsString();
      content = SvgUtils.sanitize(content);
      final si = ScalableImage.fromSvgString(content, warnF: (_) {});

      if (mounted) {
        setState(() {
          _svgSi = si;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() => _hasError = true);
      }
    }
  }

  Widget _buildPlaceholder(ThemeData theme) {
    return Container(
      width: widget.width,
      height: widget.height ?? 100,
      decoration: BoxDecoration(
        color: theme.colorScheme.surfaceContainerHighest.withValues(alpha: 0.3),
        borderRadius: BorderRadius.circular(4),
      ),
      child: Center(
        child: SizedBox(
          width: 20,
          height: 20,
          child: CircularProgressIndicator(
            strokeWidth: 2,
            color: theme.colorScheme.outline.withValues(alpha: 0.5),
          ),
        ),
      ),
    );
  }

  Widget _buildErrorWidget(ThemeData theme) {
    return Container(
      width: widget.width,
      height: widget.height ?? 60,
      decoration: BoxDecoration(
        color: theme.colorScheme.surfaceContainerHighest.withValues(alpha: 0.3),
        borderRadius: BorderRadius.circular(4),
      ),
      child: Center(
        child: Icon(
          Symbols.broken_image_rounded,
          color: theme.colorScheme.outline,
          size: 24,
        ),
      ),
    );
  }

  void _openLightbox() {
    ImageViewerPage.open(
      context,
      _resolvedUrl!,
      heroTag: widget.heroTag,
      galleryImages: widget.galleryImages.isNotEmpty
          ? widget.galleryImages
          : null,
      initialIndex: widget.initialIndex,
      enableShare: true,
    );
  }
}
