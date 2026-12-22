part of '../node_seek_client.dart';

class ResolvedUploadUrl {
  final String url;
  final String? shortPath;

  const ResolvedUploadUrl({required this.url, this.shortPath});

  String mediaUrl() {
    if (url.contains('secure-media-uploads') ||
        url.contains('secure-uploads')) {
      return UrlHelper.resolveUrl(url);
    }

    return UrlHelper.resolveUrlWithCdn(url);
  }

  String linkUrl({required bool secureUploads}) {
    if (secureUploads &&
        (url.contains('secure-media-uploads') ||
            url.contains('secure-uploads'))) {
      return url;
    }

    return shortPath ?? url;
  }
}

/// 上传结果
class UploadResult {
  final String shortUrl;
  final String? url;
  final String originalFilename;
  final int? width;
  final int? height;
  final int? thumbnailWidth;
  final int? thumbnailHeight;
  final int? filesize;
  final String? humanFilesize;
  final String? extension;

  UploadResult({
    required this.shortUrl,
    this.url,
    required this.originalFilename,
    this.width,
    this.height,
    this.thumbnailWidth,
    this.thumbnailHeight,
    this.filesize,
    this.humanFilesize,
    this.extension,
  });

  static final _imageExts = RegExp(
    r'\.(png|webp|jpe?g|gif|svg|ico|heic|heif|avif)$',
    caseSensitive: false,
  );
  static final _videoExts = RegExp(
    r'\.(mov|mp4|webm|m4v|3gp|ogv|avi|mpeg)$',
    caseSensitive: false,
  );
  static final _audioExts = RegExp(
    r'\.(mp3|og[ga]|opus|wav|m4[abpr]|aac|flac)$',
    caseSensitive: false,
  );

  bool get isImage => _imageExts.hasMatch(originalFilename);
  bool get isVideo => _videoExts.hasMatch(originalFilename);
  bool get isAudio => _audioExts.hasMatch(originalFilename);

  /// 生成 Markdown 图片语法
  String toMarkdown({String? alt}) {
    final displayAlt = alt ?? originalFilename;
    final w = thumbnailWidth ?? width;
    final h = thumbnailHeight ?? height;

    if (w != null && h != null) {
      return '![$displayAlt|${w}x$h]($shortUrl)';
    }
    return '![$displayAlt]($shortUrl)';
  }

  /// 根据文件类型自动生成正确的 Markdown
  String toAutoMarkdown({String? alt}) {
    if (isImage) return toMarkdown(alt: alt);
    final name = alt ?? originalFilename;
    if (isVideo) return '![$name|video]($shortUrl)';
    if (isAudio) return '![$name|audio]($shortUrl)';
    final sizeStr = filesize != null ? formatFileSize(filesize!) : '';
    return '[$originalFilename|attachment]($shortUrl)${sizeStr.isNotEmpty ? ' ($sizeStr)' : ''}';
  }

  /// 客户端本地化文件大小格式化
  static String formatFileSize(int bytes) {
    if (bytes < 1024) {
      return S.current.common_sizeBytes(bytes.toString());
    }
    if (bytes < 1024 * 1024) {
      final kb = bytes / 1024;
      final str = kb == kb.roundToDouble()
          ? kb.toInt().toString()
          : kb.toStringAsFixed(1);
      return S.current.common_sizeKB(str);
    }
    if (bytes < 1024 * 1024 * 1024) {
      final mb = bytes / (1024 * 1024);
      final str = mb == mb.roundToDouble()
          ? mb.toInt().toString()
          : mb.toStringAsFixed(1);
      return S.current.common_sizeMB(str);
    }
    final gb = bytes / (1024 * 1024 * 1024);
    final str = gb == gb.roundToDouble()
        ? gb.toInt().toString()
        : gb.toStringAsFixed(1);
    return S.current.common_sizeGB(str);
  }
}

/// 媒体下载与上传占位（NodeSeek 不提供图床上传接口）
mixin _UploadsMixin on _NodeSeekClientBase {
  /// 获取图片请求头
  Future<Map<String, String>> getHeaders() async {
    final headers = <String, String>{'User-Agent': AppConstants.userAgent};

    final cookies = await _cookieJar.getCookieHeader();
    if (cookies != null && cookies.isNotEmpty) {
      headers['Cookie'] = cookies;
    }

    return headers;
  }

  /// 下载图片
  Future<Uint8List?> downloadImage(String url) async {
    try {
      final response = await _dio.get(
        url,
        options: Options(
          responseType: ResponseType.bytes,
          extra: {'skipCsrf': true, 'skipAuthCheck': true},
        ),
      );

      if (response.data is! List<int>) {
        debugPrint(
          '[NodeSeekClient] Invalid response data type for image: $url',
        );
        return null;
      }

      final bytes = Uint8List.fromList(response.data);

      if (bytes.isEmpty) {
        debugPrint('[NodeSeekClient] Empty image data: $url');
        return null;
      }

      final contentType = response.headers.value('content-type')?.toLowerCase();
      if (contentType != null && !contentType.startsWith('image/')) {
        debugPrint(
          '[NodeSeekClient] Invalid content-type for image: $contentType, url: $url',
        );
        return null;
      }

      if (!_isValidImageData(bytes)) {
        debugPrint(
          '[NodeSeekClient] Invalid image data (magic bytes check failed): $url',
        );
        return null;
      }

      return bytes;
    } catch (e) {
      debugPrint('[NodeSeekClient] Download image failed: $e, url: $url');
      return null;
    }
  }

  /// 验证图片数据是否有效
  bool _isValidImageData(Uint8List bytes) {
    if (bytes.length < 4) return false;

    // PNG
    if (bytes[0] == 0x89 &&
        bytes[1] == 0x50 &&
        bytes[2] == 0x4E &&
        bytes[3] == 0x47) {
      return true;
    }

    // JPEG
    if (bytes[0] == 0xFF && bytes[1] == 0xD8 && bytes[2] == 0xFF) {
      return true;
    }

    // GIF
    if (bytes[0] == 0x47 &&
        bytes[1] == 0x49 &&
        bytes[2] == 0x46 &&
        bytes[3] == 0x38) {
      return true;
    }

    // WebP
    if (bytes.length >= 12 &&
        bytes[0] == 0x52 &&
        bytes[1] == 0x49 &&
        bytes[2] == 0x46 &&
        bytes[3] == 0x46 &&
        bytes[8] == 0x57 &&
        bytes[9] == 0x45 &&
        bytes[10] == 0x42 &&
        bytes[11] == 0x50) {
      return true;
    }

    // BMP
    if (bytes[0] == 0x42 && bytes[1] == 0x4D) {
      return true;
    }

    // ICO
    if (bytes[0] == 0x00 &&
        bytes[1] == 0x00 &&
        bytes[2] == 0x01 &&
        bytes[3] == 0x00) {
      return true;
    }

    return false;
  }

  /// 上传文件（NodeSeek 无服务端直传接口）
  Future<UploadResult> uploadFile(String filePath) async {
    _unsupportedNodeSeekFeature('文件上传');
  }

  /// 上传图片（uploadFile 的别名）
  Future<UploadResult> uploadImage(String filePath) => uploadFile(filePath);

  /// 批量解析 short_url（NodeSeek 无此接口）
  Future<List<Map<String, dynamic>>> lookupUrls(List<String> shortUrls) async {
    _unsupportedNodeSeekFeature('文件上传');
  }

  /// 解析单个 short_url
  Future<ResolvedUploadUrl?> resolveShortUpload(String shortUrl) async {
    if (!shortUrl.startsWith('upload://')) {
      return ResolvedUploadUrl(url: shortUrl, shortPath: shortUrl);
    }

    return _urlCache[shortUrl];
  }

  Future<String?> resolveShortUrl(String shortUrl) async {
    if (!shortUrl.startsWith('upload://')) return shortUrl;

    final resolved = await resolveShortUpload(shortUrl);
    return resolved?.mediaUrl();
  }

  Future<String?> resolveShortUrlForLink(String shortUrl) async {
    if (!shortUrl.startsWith('upload://')) return shortUrl;

    final resolved = await resolveShortUpload(shortUrl);
    if (resolved == null) return null;

    final secureUploads =
        PreloadedDataService().siteSettingsSync?['secure_uploads'] == true;
    return resolved.linkUrl(secureUploads: secureUploads);
  }
}
