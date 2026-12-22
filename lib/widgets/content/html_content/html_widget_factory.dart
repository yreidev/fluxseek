import 'package:app_icons/app_icons.dart';
import 'package:flutter/gestures.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_widget_from_html/flutter_widget_from_html.dart';
import 'package:jovial_svg/jovial_svg.dart';
import '../../../models/topic.dart';
import '../../../services/app_cache_manager.dart';
import '../../../utils/responsive.dart';
import '../../../utils/url_helper.dart';
import '../../common/image_context_menu.dart';

import 'builders/video_builder.dart';
import 'image_utils.dart';
import 'lazy_image.dart';
import 'selectable_adapter.dart';

/// 自定义 WidgetFactory，仅用于接管图片渲染
class HtmlWidgetFactory extends WidgetFactory {
  final BuildContext context;
  GalleryInfo? galleryInfo;

  /// 已揭示的 spoiler 图片 URL 集合（引用 State 的 Set，实时反映揭示状态）
  final Set<String> revealedImageUrls;

  /// Post 上下文（用于引用功能）
  final Post? post;
  final int? topicId;

  /// 引用图片回调（插入回复框）
  final void Function(String quote, Post post)? onQuoteImage;

  /// 获取画廊图片列表（原图 URL）
  List<String> get galleryImages => galleryInfo?.images ?? [];

  /// SVG 加载 Future 缓存：确保同一 URL 只加载一次，且 FutureBuilder 不会重复创建 Future
  final Map<String, Future<ScalableImage?>> _svgFutures = {};

  HtmlWidgetFactory({
    required this.context,
    this.galleryInfo,
    Set<String>? revealedImageUrls,
    this.post,
    this.topicId,
    this.onQuoteImage,
  }) : revealedImageUrls = revealedImageUrls ?? {};

  @override
  Widget? buildListMarker(
    BuildTree tree,
    InheritedProperties resolved,
    String listStyleType,
    int index,
  ) {
    final markerText = getListMarkerText(listStyleType, index);
    // 有序列表：使用等宽数字，避免 "1" 比其他数字窄导致的对齐问题
    if (markerText.isNotEmpty) {
      return Text(
        markerText,
        style: resolved.prepareTextStyle().copyWith(
          // 启用表格数字特性，让所有数字宽度一致
          fontFeatures: const [FontFeature.tabularFigures()],
        ),
      );
    }
    return super.buildListMarker(tree, resolved, listStyleType, index);
  }

  @override
  Widget? buildImage(BuildTree tree, ImageMetadata data) {
    final url = data.sources.firstOrNull?.url;
    if (url == null) return super.buildImage(tree, data);

    // 尝试获取宽高信息
    final double? width = data.sources.firstOrNull?.width;
    final double? height = data.sources.firstOrNull?.height;

    // 检查是否是显式的 emoji class
    final bool isEmoji = tree.element.classes.contains('emoji');
    // 独立大表情：消息仅包含 emoji 时服务端会添加 only-emoji class
    final bool isOnlyEmoji =
        isEmoji && tree.element.classes.contains('only-emoji');

    // NodeSeek 贴图（:xhj003: / :ac01: / :yct015: / :emoji00:）
    // 网页端 CSS：img.sticker { max-width: 90px; vertical-align: middle; }
    final bool isSticker = tree.element.classes.contains('sticker');

    // 获取 emoji title（用于 SelectableAdapter，使 emoji 可被选中）
    final String? emojiTitle = isEmoji
        ? (tree.element.attributes['title'] ?? tree.element.attributes['alt'])
        : null;

    // 通过 CSS 继承链直接解析 emoji 的 1em 字号
    // InheritanceResolvers 包含完整的 h1~h6、inline style 等继承信息
    double? emojiFontSize;
    if (isEmoji) {
      try {
        emojiFontSize = tree.inheritanceResolvers
            .resolve(context)
            .prepareTextStyle()
            .fontSize;
      } catch (_) {}
    }

    // NodeSeek 贴图独立分支：限制 max-width 90dp，保持 inline 显示
    if (isSticker) {
      return _buildStickerWidget(url);
    }

    // 普通 URL：直接构建 widget，无需 FutureBuilder
    if (!ContentImageUtils.isUploadUrl(url)) {
      return _buildImageWidget(
        url,
        url,
        width,
        height,
        isEmoji,
        isOnlyEmoji: isOnlyEmoji,
        emojiTitle: emojiTitle,
        emojiFontSize: emojiFontSize,
      );
    }

    // upload:// 短链接：检查缓存
    if (ContentImageUtils.isUploadUrlCached(url)) {
      final resolvedUrl = ContentImageUtils.getCachedUploadUrl(url);
      if (resolvedUrl != null) {
        return _buildImageWidget(
          resolvedUrl,
          url,
          width,
          height,
          isEmoji,
          isOnlyEmoji: isOnlyEmoji,
          emojiTitle: emojiTitle,
          emojiFontSize: emojiFontSize,
        );
      }
      // 解析失败的 URL，显示错误图标
      return Icon(
        Symbols.broken_image_rounded,
        color: Theme.of(context).colorScheme.outline,
        size: 24,
      );
    }

    // upload:// 短链接首次加载：使用 FutureBuilder 解析
    return FutureBuilder<String?>(
      future: ContentImageUtils.resolveUploadUrl(url),
      builder: (context, snapshot) {
        // 解析失败
        if (snapshot.connectionState == ConnectionState.done &&
            snapshot.data == null) {
          return Icon(
            Symbols.broken_image_rounded,
            color: Theme.of(context).colorScheme.outline,
            size: 24,
          );
        }

        return _buildImageWidget(
          snapshot.data,
          url,
          width,
          height,
          isEmoji,
          isOnlyEmoji: isOnlyEmoji,
          emojiTitle: emojiTitle,
          emojiFontSize: emojiFontSize,
        );
      },
    );
  }

  /// 贴图解码尺寸上限计算并应用 ResizeImage 约束（避免 90dp 贴图解码超大纹理）
  static ImageProvider _boundedStickerProvider(
    BuildContext context,
    String url,
  ) {
    final base = stickerImageProvider(url);
    if (AvifImageProvider.isAvifUrl(url)) return base;
    final dpr = MediaQuery.maybeDevicePixelRatioOf(context) ?? 2.0;
    final maxPx = (90.0 * dpr).round().clamp(90, 270);
    return ResizeImage(
      base,
      width: maxPx,
      height: maxPx,
      policy: ResizeImagePolicy.fit,
    );
  }

  /// 计算内联内容图片的 DPR 感知解码宽度上限（防止 20+ 张 4K 图同时全分辨率解码）
  static int _computeDecodeWidth(
    BuildContext context, {
    double? displayWidth,
  }) {
    final dpr = MediaQuery.maybeDevicePixelRatioOf(context) ?? 2.0;
    final screenWidth = MediaQuery.maybeSizeOf(context)?.width ?? 400.0;
    final logicalWidth = (displayWidth != null && displayWidth > 0)
        ? displayWidth.clamp(1.0, Breakpoints.maxContentWidth)
        : (screenWidth - 32.0).clamp(240.0, Breakpoints.maxContentWidth);
    return (logicalWidth * dpr).round().clamp(128, 1600);
  }

  /// 为常规光栅内容图片包装 DPR 感知的 ResizeImage 解码上限（共享 AppCacheManager 磁盘缓存）
  static ImageProvider _boundedContentImageProvider(
    String url, {
    required int maxDecodeWidth,
  }) {
    final base = appImageProvider(url);
    if (AvifImageProvider.isAvifUrl(url)) {
      return base;
    }
    return ResizeImage(
      base,
      width: maxDecodeWidth,
      policy: ResizeImagePolicy.fit,
    );
  }

  /// 构建 NodeSeek 贴图 widget
  ///
  /// 对齐网页端 CSS：`img.sticker { max-width: 90px; vertical-align: middle; }`。
  /// 用 `InlineCustomWidget` 包裹，使贴图跟文字保持行内排版。
  Widget _buildStickerWidget(String url) {
    final resolved = UrlHelper.resolveUrlWithCdn(url);
    return InlineCustomWidget(
      alignment: PlaceholderAlignment.middle,
      child: Builder(
        builder: (context) => ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 90, maxHeight: 90),
          child: Image(
            image: _boundedStickerProvider(context, resolved),
            fit: BoxFit.contain,
            gaplessPlayback: true,
            errorBuilder: (context, error, stack) => Icon(
              Symbols.broken_image_rounded,
              size: 24,
              color: Theme.of(context).colorScheme.outline,
            ),
          ),
        ),
      ),
    );
  }

  /// 构建图片 widget（从缓存或 FutureBuilder 调用）
  Widget _buildImageWidget(
    String? resolvedUrl,
    String originalUrl,
    double? width,
    double? height,
    bool isEmoji, {
    bool isOnlyEmoji = false,
    String? emojiTitle,
    double? emojiFontSize,
  }) {
    // 检查是否是 SVG（处理带查询参数的 URL）
    final isSvg = _isSvgUrl(resolvedUrl) || _isSvgUrl(originalUrl);

    // SVG emoji 直接渲染，不需要画廊逻辑
    if (isSvg && resolvedUrl != null && isEmoji) {
      return _buildSvgWidget(
        resolvedUrl,
        width,
        height,
        true,
        isOnlyEmoji: isOnlyEmoji,
        emojiFontSize: emojiFontSize,
      );
    }

    // 检查是否在画廊列表中（使用 findIndex 支持缩略图→原图的多种 URL 变体匹配）
    final int galleryIndex = resolvedUrl != null
        ? (galleryInfo?.findIndex(resolvedUrl) ?? -1)
        : -1;
    final bool isGalleryImage = galleryIndex != -1;

    // 生成唯一 Tag
    // 画廊图片使用确定性 tag（基于画廊内容和索引），以便切换图片后 Hero 动画能正确返回
    // 非画廊图片使用 UniqueKey 避免冲突
    final String heroTag;
    if (isGalleryImage) {
      final int galleryHash = Object.hashAll(galleryImages);
      heroTag = "gallery_${galleryHash}_$galleryIndex";
    } else {
      heroTag = "${resolvedUrl ?? originalUrl}_${UniqueKey().toString()}";
    }

    return Builder(
      builder: (context) {
        // 基准字号（1em，跟随 h1~h6、inline style 等缩放）
        final double emojiBaseSize =
            emojiFontSize ??
            DefaultTextStyle.of(context).style.fontSize ??
            16.0;
        // only-emoji: 独立大表情 32dp（CSS: img.emoji.only-emoji { width: 32px; height: 32px }）
        // 普通 emoji: 1em
        final double displaySize = isOnlyEmoji ? 32.0 : emojiBaseSize;

        // 1. Emoji 独立轻量渲染路径（不走 LazyImage / 画廊）
        if (isEmoji) {
          final emojiProvider = resolvedUrl != null && !isSvg
              ? emojiImageProvider(resolvedUrl)
              : null;
          final Widget imageWidget = emojiProvider != null
              ? Image(
                  image: emojiProvider,
                  fit: BoxFit.contain,
                  width: displaySize,
                  height: displaySize,
                  loadingBuilder: (context, child, loadingProgress) {
                    if (loadingProgress == null) return child;
                    return SizedBox(
                      width: displaySize,
                      height: displaySize,
                      child: Center(
                        child: SizedBox(
                          width: 12,
                          height: 12,
                          child: CircularProgressIndicator(
                            strokeWidth: 1.5,
                            value: loadingProgress.expectedTotalBytes != null
                                ? loadingProgress.cumulativeBytesLoaded /
                                      loadingProgress.expectedTotalBytes!
                                : null,
                          ),
                        ),
                      ),
                    );
                  },
                  errorBuilder: (context, error, stackTrace) {
                    return Icon(
                      Symbols.broken_image_rounded,
                      color: Theme.of(context).colorScheme.outline,
                      size: displaySize,
                    );
                  },
                )
              : SizedBox(
                  width: displaySize,
                  height: displaySize,
                  child: const Center(
                    child: SizedBox(
                      width: 12,
                      height: 12,
                      child: CircularProgressIndicator(strokeWidth: 1.5),
                    ),
                  ),
                );

          Widget emojiWidget = Container(
            // only-emoji: 独立大表情添加垂直间距（CSS: margin: .5em 0）
            margin: isOnlyEmoji
                ? EdgeInsets.symmetric(
                    vertical: emojiBaseSize * 0.5,
                    horizontal: 1.0,
                  )
                : const EdgeInsets.symmetric(horizontal: 2.0),
            child: imageWidget,
          );
          // 用 SelectableAdapter 包裹，使 emoji 参与文本选择
          if (emojiTitle != null && emojiTitle.isNotEmpty) {
            emojiWidget = SelectableAdapter(
              selectedText: emojiTitle,
              child: emojiWidget,
            );
          }
          return emojiWidget;
        }

        // 2. SVG 内容图片：渲染 SVG，画廊图片支持点击查看，所有支持长按菜单
        if (isSvg && resolvedUrl != null) {
          final svgWidget = _buildSvgWidget(resolvedUrl, width, height, false);
          return GestureDetector(
            onTap: isGalleryImage
                ? () {
                    ContentImageUtils.openViewerFiltered(
                      context: context,
                      galleryInfo: galleryInfo!,
                      revealedImageUrls: revealedImageUrls,
                      imageUrl: resolvedUrl,
                      heroTag: heroTag,
                      fullGalleryIndex: galleryIndex,
                      thumbnailUrl: resolvedUrl,
                    );
                  }
                : null,
            onLongPress: () {
              _showImageContextMenu(context, resolvedUrl, heroTag);
            },
            onSecondaryTapUp: (details) {
              _showImageContextMenu(
                context,
                resolvedUrl,
                heroTag,
                position: details.globalPosition,
              );
            },
            child: svgWidget,
          );
        }

        // 3. upload:// 短链接仍在解析中：安全尺寸占位防止 CLS 跳动
        if (resolvedUrl == null) {
          final screenWidth = MediaQuery.maybeSizeOf(context)?.width ?? 400.0;
          final double displayWidth = (screenWidth - 32.0).clamp(
            120.0,
            Breakpoints.maxContentWidth,
          );
          final double displayHeight =
              width != null && height != null && width > 0 && height > 0
              ? displayWidth * (height / width)
              : 200.0;

          return Container(
            width: displayWidth,
            height: displayHeight,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: Theme.of(
                context,
              ).colorScheme.surfaceContainerHighest.withValues(alpha: 0.2),
              borderRadius: BorderRadius.circular(8),
            ),
            child: const SizedBox(
              width: 24,
              height: 24,
              child: CircularProgressIndicator(strokeWidth: 2),
            ),
          );
        }

        // 4. 所有内容图片（含 a.lightbox 与 NodeSeek 普通 <img>）
        // 统一路由到 LazyImage + DPR 感知 ResizeImage 解码上限，防止并发全分辨率解码与布局跳动
        final int decodeWidth = _computeDecodeWidth(
          context,
          displayWidth: width,
        );
        final ImageProvider boundedProvider = _boundedContentImageProvider(
          resolvedUrl,
          maxDecodeWidth: decodeWidth,
        );

        Widget lazyWidget = LazyImage(
          imageProvider: boundedProvider,
          width: width,
          height: height,
          maxDecodeWidth: decodeWidth,
          heroTag: heroTag,
          cacheKey: resolvedUrl,
          onTap: isGalleryImage
              ? () {
                  ContentImageUtils.openViewerFiltered(
                    context: context,
                    galleryInfo: galleryInfo!,
                    revealedImageUrls: revealedImageUrls,
                    imageUrl: resolvedUrl,
                    heroTag: heroTag,
                    fullGalleryIndex: galleryIndex,
                    thumbnailUrl: resolvedUrl,
                  );
                }
              : null,
          onLongPress: () {
            _showImageContextMenu(context, resolvedUrl, heroTag);
          },
          onSecondaryTapUp: (details) {
            _showImageContextMenu(
              context,
              resolvedUrl,
              heroTag,
              position: details.globalPosition,
            );
          },
        );

        // 对非画廊且声明了小尺寸的内联图标/徽章限制容器尺寸，避免被占位高度撑大
        if (!isGalleryImage &&
            width != null &&
            height != null &&
            width > 0 &&
            height > 0 &&
            width <= 48 &&
            height <= 48) {
          lazyWidget = ConstrainedBox(
            constraints: BoxConstraints(maxWidth: width, maxHeight: height),
            child: lazyWidget,
          );
        }

        return lazyWidget;
      },
    );
  }

  @override
  Widget? buildGestureDetector(
    BuildTree tree,
    Widget child,
    GestureRecognizer recognizer,
  ) {
    // 对 a.lightbox 或直接指向图片资源的 <a><img></a> 不包裹手势，避免与内部 LazyImage 冲突
    final element = tree.element;
    if (element.localName == 'a') {
      if (element.classes.contains('lightbox')) {
        return child;
      }
      final href = element.attributes['href'];
      if (href != null &&
          href.isNotEmpty &&
          ContentImageUtils.isImageUrl(href) &&
          element.querySelector('img') != null) {
        return child;
      }
    }
    return super.buildGestureDetector(tree, child, recognizer);
  }

  @override
  Widget? buildVideoPlayer(
    BuildTree tree,
    String url, {
    required bool autoplay,
    required bool controls,
    double? height,
    required bool loop,
    String? posterUrl,
    double? width,
  }) {
    final dimensOk = height != null && height > 0 && width != null && width > 0;
    final poster = posterUrl != null
        ? buildImage(tree, ImageMetadata(sources: [ImageSource(posterUrl)]))
        : null;
    return ContentVideoPlayer(
      url,
      aspectRatio: dimensOk ? width / height : 16 / 9,
      autoResize: !dimensOk,
      autoplay: autoplay,
      controls: controls,
      errorBuilder: (context, _, error) =>
          onErrorBuilder(context, tree, error, url) ?? widget0,
      loadingBuilder: (context, _, child) =>
          onLoadingBuilder(context, tree, null, url) ?? widget0,
      loop: loop,
      poster: poster,
    );
  }

  /// 显示图片长按菜单
  void _showImageContextMenu(
    BuildContext context,
    String imageUrl,
    String heroTag, {
    Offset? position,
  }) {
    ImageContextMenu.show(
      context: context,
      imageUrl: imageUrl,
      post: post,
      topicId: topicId,
      onQuoteImage: onQuoteImage,
      position: position,
    );
  }

  /// 检查 URL 是否为 SVG（处理带查询参数的情况）
  bool _isSvgUrl(String? url) {
    if (url == null) return false;
    final uri = Uri.tryParse(url);
    if (uri == null) return false;
    return uri.path.toLowerCase().endsWith('.svg');
  }

  /// 构建 SVG 图片 widget
  ///
  /// 使用 FutureBuilder + 缓存 Future，确保异步加载完成后自动刷新显示。
  /// Future 缓存和 HtmlWidgetFactory 实例同生命周期（跟随 HtmlContent State）。
  Widget _buildSvgWidget(
    String url,
    double? width,
    double? height,
    bool isEmoji, {
    bool isOnlyEmoji = false,
    double? emojiFontSize,
  }) {
    final future = _svgFutures.putIfAbsent(url, () => _loadSvg(url));

    return FutureBuilder<ScalableImage?>(
      future: future,
      builder: (context, snapshot) {
        // 基准字号（1em）
        final emojiBaseSize =
            emojiFontSize ??
            DefaultTextStyle.of(context).style.fontSize ??
            16.0;
        // only-emoji: 独立大表情 32dp; 普通 emoji: 1em
        final emojiSize = isOnlyEmoji ? 32.0 : emojiBaseSize;

        final si = snapshot.data;
        if (si != null) {
          if (isEmoji) {
            return Container(
              margin: isOnlyEmoji
                  ? EdgeInsets.symmetric(
                      vertical: emojiBaseSize * 0.5,
                      horizontal: 1.0,
                    )
                  : const EdgeInsets.symmetric(horizontal: 2.0),
              child: SizedBox(
                width: emojiSize,
                height: emojiSize,
                child: ScalableImageWidget(si: si, fit: BoxFit.contain),
              ),
            );
          }
          // 非 emoji SVG 图片：使用 ScalableImage 自带的 viewport 尺寸
          final siWidth = width ?? si.viewport.width;
          final siHeight = height ?? si.viewport.height;
          return SizedBox(
            width: siWidth,
            height: siHeight,
            child: ScalableImageWidget(si: si, fit: BoxFit.contain),
          );
        }

        // 加载中或失败：占位
        final size = isEmoji ? emojiSize : (width ?? 24.0);
        return SizedBox(
          width: size,
          height: isEmoji ? emojiSize : (height ?? 24.0),
        );
      },
    );
  }

  /// 异步加载 SVG 文件并解析为 ScalableImage
  Future<ScalableImage?> _loadSvg(String url) async {
    try {
      final file = await AppCacheManager().getSingleFile(url);
      final content = await file.readAsString();
      return ScalableImage.fromSvgString(content, warnF: (_) {});
    } catch (_) {
      return null;
    }
  }
}
