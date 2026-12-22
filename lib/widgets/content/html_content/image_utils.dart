import 'package:material_ui/material_ui.dart';
import 'package:html/parser.dart' as html_parser;
import '../../../pages/image_viewer_page.dart';
import '../../../services/nodeseek/node_seek_client.dart';
import '../../../utils/url_helper.dart';

/// 画廊信息类
/// 同时保存缩略图 URL（用于匹配）和原图 URL（用于显示）
class GalleryInfo {
  /// 原图 URL 列表（用于画廊显示）
  final List<String> originalUrls;

  /// 每张图片的文件名列表（来自 lightbox title 或 img alt/title，可能为 null）
  final List<String?> filenames;

  /// 缩略图 URL 到索引的映射（用于快速查找）
  final Map<String, int> _thumbnailToIndex;

  /// spoiler 内的图片 URL 集合（揭示前不在画廊中显示）
  final Set<String> _spoilerImageUrls;

  /// 全局 LRU 缓存，避免对同一 HTML 重复执行 DOM 解析（容量 300 防止 >100 帖话题抖动）
  static final Map<(int, int), GalleryInfo> _cache = {};
  static const int _maxCacheSize = 300;

  /// 快速预检正则：若 HTML 不含 `<img` 或 `lightbox`，直接跳过 DOM 解析
  static final RegExp _hasImageOrLightboxRegExp = RegExp(
    r'<img|lightbox',
    caseSensitive: false,
  );

  /// 共享空画廊单例（零分配返回）
  static final GalleryInfo _empty = GalleryInfo._(
    originalUrls: const [],
    thumbnailToIndex: const {},
    filenames: const [],
    spoilerImageUrls: const {},
  );

  /// 非内容图片的 CSS class 集合（不加入画廊）
  static const Set<String> _excludedImgClasses = {
    'emoji',
    'sticker',
    'avatar',
    'site-icon',
    'favicon',
    'onebox-avatar',
    'thumbnail',
    'ytp-thumbnail-image',
    'd-icon',
  };

  /// 仅用于测试验证 fast-path 是否跳过了 DOM 解析
  @visibleForTesting
  static int debugDomParseCount = 0;

  @visibleForTesting
  static void resetDebugState() {
    debugDomParseCount = 0;
    _cache.clear();
  }

  GalleryInfo._({
    required this.originalUrls,
    required this._thumbnailToIndex,
    List<String?>? filenames,
    Set<String>? spoilerImageUrls,
  }) : filenames = filenames ?? List.filled(originalUrls.length, null),
       _spoilerImageUrls = spoilerImageUrls ?? {};

  /// 获取指定索引的文件名
  String? getFilename(int index) {
    if (index >= 0 && index < filenames.length) return filenames[index];
    return null;
  }

  /// 获取可见图片的索引列表（排除未揭示 spoiler 中的图片）
  /// [revealedImageUrls] 为已揭示的 spoiler 图片 URL 集合
  List<int> getVisibleIndices(Set<String> revealedImageUrls) {
    if (_spoilerImageUrls.isEmpty) {
      return List.generate(originalUrls.length, (i) => i);
    }
    return [
      for (int i = 0; i < originalUrls.length; i++)
        if (!_spoilerImageUrls.contains(originalUrls[i]) ||
            revealedImageUrls.contains(originalUrls[i]))
          i,
    ];
  }

  /// 从 HTML 提取画廊信息
  ///
  /// 同时支持 Discourse `a.lightbox` 和 NodeSeek 普通内容 `<img>`（排除 emoji/贴图/头像/onebox），
  /// 并标记 spoiler 内的图片（揭示后才加入可见画廊）。
  /// 结果会被全局 LRU 缓存，且不含图片标记的纯文本 HTML 会零解析快速返回。
  static GalleryInfo fromHtml(String html) {
    // Fast-path：无 `<img` 且无 `lightbox` 时直接返回空画廊，跳过 parseFragment
    if (html.isEmpty || !_hasImageOrLightboxRegExp.hasMatch(html)) {
      return _empty;
    }

    final cacheKey = (html.hashCode, html.length);

    // 检查缓存
    final cached = _cache[cacheKey];
    if (cached != null) {
      // LRU: 移到末尾
      _cache.remove(cacheKey);
      _cache[cacheKey] = cached;
      return cached;
    }

    final List<String> originalUrls = [];
    final List<String?> filenames = [];
    final Map<String, int> thumbnailToIndex = {};
    final Set<String> spoilerImageUrls = {};

    debugDomParseCount++;
    final doc = html_parser.parseFragment(html);

    // 按文档顺序同时遍历 a.lightbox 和内容 img
    final nodes = doc.querySelectorAll('a.lightbox, img');
    final handledImgs = <dynamic>{};

    for (final node in nodes) {
      if (node.localName == 'a' && node.classes.contains('lightbox')) {
        bool inSpoiler = false;
        var parent = node.parent;
        while (parent != null) {
          if (parent.classes.contains('spoiler') ||
              parent.classes.contains('spoiled')) {
            inSpoiler = true;
            break;
          }
          parent = parent.parent;
        }

        final href = node.attributes['href'];
        if (href == null || href.isEmpty) continue;

        final originalUrl = UrlHelper.resolveUrlWithCdn(href);
        final filename = node.attributes['title'];

        final img = node.querySelector('img');
        if (img != null) {
          handledImgs.add(img);
        }
        var thumbnailUrl = img?.attributes['src'];
        if (thumbnailUrl != null && thumbnailUrl.isNotEmpty) {
          thumbnailUrl = UrlHelper.resolveUrlWithCdn(thumbnailUrl);
        }

        final index = originalUrls.length;
        originalUrls.add(originalUrl);
        filenames.add(filename);

        if (inSpoiler) {
          spoilerImageUrls.add(originalUrl);
        }

        if (thumbnailUrl != null && thumbnailUrl.isNotEmpty) {
          thumbnailToIndex.putIfAbsent(thumbnailUrl, () => index);
          final thumbOriginal = ContentImageUtils.getOriginalUrl(thumbnailUrl);
          if (thumbOriginal != thumbnailUrl) {
            thumbnailToIndex.putIfAbsent(thumbOriginal, () => index);
          }
        }
        thumbnailToIndex.putIfAbsent(originalUrl, () => index);
        continue;
      }

      if (node.localName == 'img') {
        if (handledImgs.contains(node)) continue;

        // 排除非内容图片（emoji / sticker / avatar / onebox 图标等）
        bool excludedByClass = false;
        for (final cls in node.classes) {
          if (_excludedImgClasses.contains(cls)) {
            excludedByClass = true;
            break;
          }
        }
        if (excludedByClass) continue;

        // 遍历祖先节点：检查是否在 spoiler、lightbox、onebox、lazy-video、quote title 或非图片链接内
        bool inSpoiler = false;
        bool skipImg = false;
        String? linkedImageHref;
        var parent = node.parent;
        while (parent != null) {
          final pClasses = parent.classes;
          if (pClasses.contains('spoiler') || pClasses.contains('spoiled')) {
            inSpoiler = true;
          }
          if (parent.localName == 'a') {
            if (pClasses.contains('lightbox')) {
              skipImg = true;
              break;
            }
            final href = parent.attributes['href'];
            if (href != null && href.isNotEmpty) {
              if (ContentImageUtils.isImageUrl(href)) {
                linkedImageHref ??= href;
              } else {
                // 指向网页链接的图片（如徽章/外链横幅），保留链接点击而非劫持到画廊
                skipImg = true;
                break;
              }
            }
          } else if ((parent.localName == 'aside' &&
                  pClasses.contains('onebox')) ||
              (parent.localName == 'div' &&
                  pClasses.contains('lazy-video-container')) ||
              (pClasses.contains('title') &&
                  parent.parent?.localName == 'aside' &&
                  (parent.parent?.classes.contains('quote') ?? false))) {
            skipImg = true;
            break;
          }
          parent = parent.parent;
        }
        if (skipImg) continue;

        final rawSrc = node.attributes['src']?.trim();
        if (rawSrc == null ||
            rawSrc.isEmpty ||
            rawSrc.startsWith('data:') ||
            ContentImageUtils.isUploadUrl(rawSrc)) {
          continue;
        }

        final resolvedSrc = UrlHelper.resolveUrlWithCdn(rawSrc);
        final originalUrl = linkedImageHref != null
            ? UrlHelper.resolveUrlWithCdn(linkedImageHref)
            : ContentImageUtils.getOriginalUrl(resolvedSrc);
        final alt = node.attributes['alt']?.trim();
        final title = node.attributes['title']?.trim();
        final filename = (alt != null && alt.isNotEmpty)
            ? alt
            : (title != null && title.isNotEmpty ? title : null);

        final index = originalUrls.length;
        originalUrls.add(originalUrl);
        filenames.add(filename);

        if (inSpoiler) {
          spoilerImageUrls.add(originalUrl);
        }

        thumbnailToIndex.putIfAbsent(resolvedSrc, () => index);
        thumbnailToIndex.putIfAbsent(originalUrl, () => index);
      }
    }

    final result = originalUrls.isEmpty
        ? _empty
        : GalleryInfo._(
            originalUrls: originalUrls,
            thumbnailToIndex: thumbnailToIndex,
            filenames: filenames,
            spoilerImageUrls: spoilerImageUrls,
          );

    // 存入全局 LRU 缓存
    while (_cache.length >= _maxCacheSize) {
      _cache.remove(_cache.keys.first);
    }
    _cache[cacheKey] = result;

    return result;
  }

  /// 从外部传入的图片列表构建 GalleryInfo
  /// [spoilerImageUrls] 可选，标记哪些图片在 spoiler 内
  static GalleryInfo fromImages(
    List<String> images, {
    Set<String>? spoilerImageUrls,
  }) {
    final Map<String, int> thumbnailToIndex = {};

    for (var i = 0; i < images.length; i++) {
      final url = images[i];
      thumbnailToIndex[url] = i;
      // 同时添加原图 URL 作为 key
      final originalUrl = ContentImageUtils.getOriginalUrl(url);
      if (originalUrl != url) {
        thumbnailToIndex[originalUrl] = i;
      }
    }

    return GalleryInfo._(
      originalUrls: images,
      thumbnailToIndex: thumbnailToIndex,
      spoilerImageUrls: spoilerImageUrls,
    );
  }

  /// 根据任意格式的图片 URL 查找索引
  /// 会尝试多种 URL 变体匹配
  int? findIndex(String imageUrl) {
    // 1. 直接查找
    if (_thumbnailToIndex.containsKey(imageUrl)) {
      return _thumbnailToIndex[imageUrl];
    }

    // 2. 尝试 resolveUrl 后查找（处理相对路径）
    final resolvedUrl = UrlHelper.resolveUrlWithCdn(imageUrl);
    if (_thumbnailToIndex.containsKey(resolvedUrl)) {
      return _thumbnailToIndex[resolvedUrl];
    }

    // 3. 尝试转换为原图 URL 后查找
    final originalUrl = ContentImageUtils.getOriginalUrl(imageUrl);
    if (_thumbnailToIndex.containsKey(originalUrl)) {
      return _thumbnailToIndex[originalUrl];
    }

    // 4. resolvedUrl 转换为原图后查找
    final resolvedOriginalUrl = ContentImageUtils.getOriginalUrl(resolvedUrl);
    if (_thumbnailToIndex.containsKey(resolvedOriginalUrl)) {
      return _thumbnailToIndex[resolvedOriginalUrl];
    }

    return null;
  }

  /// spoiler 内的图片 URL 集合（公开供传递）
  Set<String> get spoilerImageUrls => _spoilerImageUrls;

  /// 获取原图 URL 列表（用于传递给画廊查看器）
  List<String> get images => originalUrls;

  /// 生成画廊 Hero tags
  List<String> get heroTags =>
      ContentImageUtils.generateGalleryHeroTags(originalUrls);

  /// 获取指定索引的原图 URL
  String? getOriginalUrl(int index) {
    if (index >= 0 && index < originalUrls.length) {
      return originalUrls[index];
    }
    return null;
  }
}

/// 内容图片工具类
/// 集中处理图片 URL 转换、原图查找、查看器打开等通用逻辑
class ContentImageUtils {
  ContentImageUtils._();

  /// upload:// 短链接解析缓存（全局共享）
  static final Map<String, String?> _uploadUrlCache = {};

  /// 检查是否是 upload:// 短链接
  static bool isUploadUrl(String url) => url.startsWith('upload://');

  /// 从缓存中获取已解析的 URL
  /// 返回 null 表示未缓存，需要异步解析
  static String? getCachedUploadUrl(String shortUrl) {
    if (!isUploadUrl(shortUrl)) return shortUrl;
    if (_uploadUrlCache.containsKey(shortUrl)) {
      return _uploadUrlCache[shortUrl];
    }
    return null;
  }

  /// 检查 upload:// URL 是否已缓存
  static bool isUploadUrlCached(String shortUrl) {
    return _uploadUrlCache.containsKey(shortUrl);
  }

  /// 异步解析 upload:// 短链接并缓存结果
  static Future<String?> resolveUploadUrl(String shortUrl) async {
    if (!isUploadUrl(shortUrl)) return shortUrl;

    // 已缓存
    if (_uploadUrlCache.containsKey(shortUrl)) {
      return _uploadUrlCache[shortUrl];
    }

    // 调用 API 解析
    try {
      final resolved = await NodeSeekClient().resolveShortUrl(shortUrl);
      _uploadUrlCache[shortUrl] = resolved;
      return resolved;
    } catch (e) {
      debugPrint(
        '[ContentImageUtils] Failed to resolve upload url: $shortUrl, error: $e',
      );
      _uploadUrlCache[shortUrl] = null; // 缓存失败结果，避免重复请求
      return null;
    }
  }

  /// 预编译优化图分辨率后缀正则，避免重复构造 RegExp
  static final RegExp _optimizedSuffixRegExp = RegExp(
    r'_\d+_\d+x\d+(?=\.[a-zA-Z0-9]+$)',
  );

  /// 将优化图 URL 转换为原图 URL
  ///
  /// 优化图路径: .../uploads/default/optimized/4X/7/5/c/75c...dc_2_690x270.png
  /// 原图路径:            .../uploads/default/original/4X/7/5/c/75c...dc.png
  static String getOriginalUrl(String optimizedUrl) {
    if (!optimizedUrl.contains('/optimized/')) {
      return optimizedUrl;
    }

    try {
      // 1. 替换路径段
      var original = optimizedUrl.replaceFirst('/optimized/', '/original/');

      // 2. 移除分辨率后缀 (e.g. _2_690x270)
      if (_optimizedSuffixRegExp.hasMatch(original)) {
        original = original.replaceAll(_optimizedSuffixRegExp, '');
      }

      return original;
    } catch (e) {
      debugPrint('Error converting to original url: $e');
      return optimizedUrl;
    }
  }

  /// 从 DOM 元素中查找原图 URL
  /// 向上遍历 DOM 树，查找 lightbox 链接
  static String? findOriginalImageUrl(dynamic img) {
    dynamic current = img;

    // 向上遍历最多 5 层
    for (int i = 0; i < 5 && current != null; i++) {
      // 检查当前元素是否是 a 标签
      if (current.localName == 'a') {
        final href = current.attributes['href'] as String?;
        if (href != null && href.isNotEmpty) {
          // 检查是否是 lightbox 链接（通常指向原图）
          final classes =
              (current.classes as Iterable<String>?)?.toList() ?? [];
          if (classes.contains('lightbox') || href.contains('/original/')) {
            return href;
          }
          // 如果 href 指向图片文件，也返回
          if (isImageUrl(href)) {
            return href;
          }
        }
      }

      // 检查是否在 lightbox-wrapper 内
      if (current.localName == 'div' || current.localName == 'span') {
        final classes = (current.classes as Iterable<String>?)?.toList() ?? [];
        if (classes.contains('lightbox-wrapper')) {
          // 在 lightbox-wrapper 内查找 a.lightbox
          final anchors = current.getElementsByTagName('a');
          for (final a in anchors) {
            final aClasses = (a.classes as Iterable<String>?)?.toList() ?? [];
            if (aClasses.contains('lightbox')) {
              final href = a.attributes['href'] as String?;
              if (href != null && href.isNotEmpty) {
                return href;
              }
            }
          }
        }
      }

      current = current.parent;
    }

    return null;
  }

  /// 检查 URL 是否指向图片
  static bool isImageUrl(String url) {
    final lowerUrl = url.toLowerCase();
    return lowerUrl.endsWith('.jpg') ||
        lowerUrl.endsWith('.jpeg') ||
        lowerUrl.endsWith('.png') ||
        lowerUrl.endsWith('.gif') ||
        lowerUrl.endsWith('.webp') ||
        lowerUrl.endsWith('.avif') ||
        lowerUrl.contains('/uploads/') ||
        lowerUrl.contains('/original/');
  }

  /// 打开图片查看器（过滤不可见的 spoiler 图片）
  /// 根据 [revealedImageUrls] 过滤画廊，只显示非 spoiler 图片和已揭示的 spoiler 图片
  static void openViewerFiltered({
    required BuildContext context,
    required GalleryInfo galleryInfo,
    required Set<String> revealedImageUrls,
    required String imageUrl,
    required String heroTag,
    required int fullGalleryIndex,
    String? thumbnailUrl,
  }) {
    final allImages = galleryInfo.images;
    final allHeroTags = galleryInfo.heroTags;
    final visibleIndices = galleryInfo.getVisibleIndices(revealedImageUrls);
    final visibleIndex = visibleIndices.indexOf(fullGalleryIndex);

    openViewer(
      context: context,
      imageUrl: getOriginalUrl(imageUrl),
      heroTag: heroTag,
      galleryImages: visibleIndices
          .map((i) => getOriginalUrl(allImages[i]))
          .toList(),
      heroTags: visibleIndices.map((i) => allHeroTags[i]).toList(),
      initialIndex: visibleIndex >= 0 ? visibleIndex : 0,
      thumbnailUrl: thumbnailUrl ?? imageUrl,
      thumbnailUrls: visibleIndices.map((i) => allImages[i]).toList(),
      filenames: visibleIndices.map((i) => galleryInfo.filenames[i]).toList(),
    );
  }

  /// 打开图片查看器
  static void openViewer({
    required BuildContext context,
    required String imageUrl,
    required String heroTag,
    String? thumbnailUrl,
    List<String>? galleryImages,
    List<String>? thumbnailUrls,
    List<String>? heroTags,
    int initialIndex = 0,
    bool enableShare = true,
    List<String?>? filenames,
  }) {
    ImageViewerPage.open(
      context,
      imageUrl,
      heroTag: heroTag,
      galleryImages: galleryImages,
      heroTags: heroTags,
      initialIndex: initialIndex,
      enableShare: enableShare,
      thumbnailUrl: thumbnailUrl,
      thumbnailUrls: thumbnailUrls,
      filenames: filenames,
    );
  }

  /// 生成画廊 Hero Tag
  static String generateGalleryHeroTag(List<String> galleryImages, int index) {
    final galleryHash = Object.hashAll(galleryImages);
    return "gallery_${galleryHash}_$index";
  }

  /// 生成画廊所有 Hero Tags
  static List<String> generateGalleryHeroTags(List<String> galleryImages) {
    final galleryHash = Object.hashAll(galleryImages);
    return List.generate(
      galleryImages.length,
      (i) => "gallery_${galleryHash}_$i",
    );
  }
}
