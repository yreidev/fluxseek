import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/painting.dart';
import 'package:flutter_cache_manager/flutter_cache_manager.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../constants.dart';
import 'avif_image_provider.dart';
export 'avif_image_provider.dart' show AvifImageProvider;
import 'dio_http_client.dart';

/// 合并/防抖写盘的 JSON 缓存元数据仓库。
///
/// 保持与 `flutter_cache_manager` 原生 `JsonCacheInfoRepository` 完全兼容的
/// 磁盘路径（`ApplicationSupport/{databaseName}.json`）与 JSON 结构，同时修复其三大瓶颈：
/// 1. `get(key)` 由 O(N) 线性扫描优化为 O(1) `Map` 直接查找；
/// 2. 自增 ID 生成由 O(N) `reduce(max)` 优化为 O(1) 单调计数器；
/// 3. 短时间内的频繁 LRU touch 与批量写入防抖合并为单次原子写盘（`.tmp` -> `rename`），
///    显著降低滚动场景下主线程 JSON 序列化与磁盘 IO 抖动。
class DebouncedJsonCacheInfoRepository implements CacheInfoRepository {
  DebouncedJsonCacheInfoRepository({
    this.path,
    this.databaseName,
    this.persistDebounce = const Duration(seconds: 2),
    this.touchThrottle = const Duration(seconds: 60),
    this.maxDirtyOpsBeforeFlush = 32,
  }) : assert(path != null || databaseName != null),
       assert(path == null || databaseName == null);

  DebouncedJsonCacheInfoRepository.withFile(
    File file, {
    this.persistDebounce = const Duration(seconds: 2),
    this.touchThrottle = const Duration(seconds: 60),
    this.maxDirtyOpsBeforeFlush = 32,
  }) : _file = file,
       path = file.path,
       databaseName = null;

  static final Set<DebouncedJsonCacheInfoRepository> _activeRepos = {};

  /// 主动刷盘所有活跃的缓存元数据仓库（适合应用退后台或退出时调用）。
  static Future<void> flushAll() async {
    final snapshot = List<DebouncedJsonCacheInfoRepository>.of(_activeRepos);
    await Future.wait([for (final repo in snapshot) repo.flush()]);
  }

  String? path;
  final String? databaseName;
  final Duration persistDebounce;
  final Duration touchThrottle;
  final int maxDirtyOpsBeforeFlush;

  File? _file;
  final Map<String, CacheObject> _cacheObjects = {};
  final Map<int, String> _keyById = {};
  final Map<int, Map<String, dynamic>> _jsonCache = {};
  int _lastId = 0;

  int _openConnections = 0;
  Completer<bool>? _openCompleter;
  bool _dirty = false;
  int _dirtyOps = 0;
  Timer? _debounceTimer;
  Future<void> _writeQueue = Future<void>.value();

  @override
  Future<bool> open() async {
    _openConnections++;
    if (_openConnections > 1 && _openCompleter != null) {
      return _openCompleter!.future;
    }
    final completer = Completer<bool>();
    _openCompleter = completer;
    try {
      final file = await _getFile();
      await _readFile(file);
      _activeRepos.add(this);
      if (!completer.isCompleted) {
        completer.complete(true);
      }
      return true;
    } catch (e, stack) {
      _openConnections = 0;
      _openCompleter = null;
      if (!completer.isCompleted) {
        completer.completeError(e, stack);
      }
      rethrow;
    }
  }

  @override
  Future<CacheObject?> get(String key) async {
    return _cacheObjects[key];
  }

  @override
  Future<List<CacheObject>> getAllObjects() async {
    return _cacheObjects.values.toList();
  }

  @override
  Future<CacheObject> insert(
    CacheObject cacheObject, {
    bool setTouchedToNow = true,
  }) async {
    if (cacheObject.id != null) {
      throw ArgumentError("Inserted objects shouldn't have an existing id.");
    }
    final id = ++_lastId;
    final withId = cacheObject.copyWith(id: id);
    return _put(withId, setTouchedToNow: setTouchedToNow, forceDirty: true);
  }

  @override
  Future<int> update(
    CacheObject cacheObject, {
    bool setTouchedToNow = true,
  }) async {
    if (cacheObject.id == null) {
      throw ArgumentError('Updated objects should have an existing id.');
    }
    final existing = _cacheObjects[cacheObject.key];
    // 节流纯 LRU touch 更新：60 秒内元信息未变更时跳过冗余写盘
    if (existing != null &&
        setTouchedToNow &&
        _metadataEquals(existing, cacheObject) &&
        existing.touched != null &&
        DateTime.now().difference(existing.touched!) < touchThrottle) {
      return 1;
    }
    await _put(cacheObject, setTouchedToNow: setTouchedToNow, forceDirty: true);
    return 1;
  }

  @override
  Future<dynamic> updateOrInsert(CacheObject cacheObject) {
    return cacheObject.id == null ? insert(cacheObject) : update(cacheObject);
  }

  @override
  Future<List<CacheObject>> getObjectsOverCapacity(int capacity) async {
    if (_cacheObjects.length <= capacity) return const [];
    final allSorted = _cacheObjects.values.toList()
      ..sort((c1, c2) {
        final t1 = c1.touched ?? DateTime.fromMillisecondsSinceEpoch(0);
        final t2 = c2.touched ?? DateTime.fromMillisecondsSinceEpoch(0);
        return t1.compareTo(t2);
      });
    return allSorted.sublist(0, allSorted.length - capacity);
  }

  @override
  Future<List<CacheObject>> getOldObjects(Duration maxAge) async {
    final oldestTimestamp = DateTime.now().subtract(maxAge);
    return [
      for (final obj in _cacheObjects.values)
        if (obj.touched != null && obj.touched!.isBefore(oldestTimestamp)) obj,
    ];
  }

  @override
  Future<int> delete(int id) async {
    if (!_removeById(id)) return 0;
    _markDirty();
    return 1;
  }

  @override
  Future<int> deleteAll(Iterable<int> ids) async {
    var deleted = 0;
    for (final id in ids) {
      if (_removeById(id)) deleted++;
    }
    if (deleted > 0) {
      _markDirty();
    }
    return deleted;
  }

  /// 立即将未落盘的元数据变更原子写入磁盘。
  Future<void> flush({bool fsync = false}) {
    _debounceTimer?.cancel();
    _debounceTimer = null;
    if (!_dirty) return _writeQueue;
    _writeQueue = _writeQueue.then((_) => _flushIfDirty(fsync: fsync));
    return _writeQueue;
  }

  @override
  Future<bool> close() async {
    if (_openConnections > 0) {
      _openConnections--;
    }
    final shouldCloseRepo = _openConnections == 0;
    await flush(fsync: shouldCloseRepo);
    if (shouldCloseRepo) {
      _openCompleter = null;
      _activeRepos.remove(this);
    }
    return shouldCloseRepo;
  }

  @override
  Future<void> deleteDataFile() async {
    _debounceTimer?.cancel();
    _debounceTimer = null;
    _dirty = false;
    _dirtyOps = 0;
    _cacheObjects.clear();
    _keyById.clear();
    _jsonCache.clear();
    _lastId = 0;
    await _writeQueue;
    final file = await _getFile();
    if (await file.exists()) {
      await file.delete();
    }
    final tempFile = File('${file.path}.tmp');
    if (await tempFile.exists()) {
      await tempFile.delete();
    }
  }

  @override
  Future<bool> exists() async {
    final file = await _getFile();
    return file.exists();
  }

  bool _metadataEquals(CacheObject a, CacheObject b) {
    return a.id == b.id &&
        a.url == b.url &&
        a.key == b.key &&
        a.relativePath == b.relativePath &&
        a.validTill == b.validTill &&
        a.eTag == b.eTag &&
        a.length == b.length;
  }

  Future<CacheObject> _put(
    CacheObject cacheObject, {
    required bool setTouchedToNow,
    required bool forceDirty,
  }) async {
    final map = cacheObject.toMap(setTouchedToNow: setTouchedToNow);
    final updated = CacheObject.fromMap(map);
    final id = updated.id!;
    final previousKey = _keyById[id];
    if (previousKey != null && previousKey != updated.key) {
      _cacheObjects.remove(previousKey);
    }
    _jsonCache[id] = map;
    _keyById[id] = updated.key;
    _cacheObjects[updated.key] = updated;
    if (id > _lastId) _lastId = id;
    if (forceDirty) {
      _markDirty();
    }
    return updated;
  }

  bool _removeById(int id) {
    final key = _keyById.remove(id);
    if (key == null) return false;
    _cacheObjects.remove(key);
    _jsonCache.remove(id);
    return true;
  }

  void _markDirty() {
    _dirty = true;
    _dirtyOps++;
    if (_dirtyOps >= maxDirtyOpsBeforeFlush || persistDebounce <= Duration.zero) {
      unawaited(flush());
      return;
    }
    _debounceTimer?.cancel();
    _debounceTimer = Timer(persistDebounce, () {
      _debounceTimer = null;
      unawaited(flush());
    });
  }

  Future<void> _flushIfDirty({required bool fsync}) async {
    while (_dirty) {
      _dirty = false;
      _dirtyOps = 0;
      try {
        await _saveFile(fsync: fsync);
      } on Object catch (e, stacktrace) {
        _dirty = true;
        FlutterError.reportError(
          FlutterErrorDetails(
            exception: e,
            stack: stacktrace,
            library: 'fluxseek cache manager',
            context: ErrorDescription(
              'Thrown when writing cache info metadata file.',
            ),
          ),
        );
        return;
      }
    }
  }

  Future<void> _saveFile({required bool fsync}) async {
    final file = await _getFile();
    final content = jsonEncode(_jsonCache.values.toList(growable: false));
    final tempFile = File('${file.path}.tmp');
    await tempFile.writeAsString(content, flush: fsync);
    await tempFile.rename(file.path);
  }

  Future<void> _readFile(File file) async {
    _cacheObjects.clear();
    _keyById.clear();
    _jsonCache.clear();
    _lastId = 0;
    if (!await file.exists()) return;
    try {
      final jsonString = await file.readAsString();
      if (jsonString.trim().isEmpty) return;
      final decoded = jsonDecode(jsonString);
      if (decoded is! List<dynamic>) return;
      for (final element in decoded) {
        if (element is! Map<String, dynamic>) continue;
        final cacheObject = CacheObject.fromMap(element);
        final id = cacheObject.id;
        if (id == null) continue;
        _jsonCache[id] = element;
        _keyById[id] = cacheObject.key;
        _cacheObjects[cacheObject.key] = cacheObject;
        if (id > _lastId) _lastId = id;
      }
    } on Object catch (e, stacktrace) {
      FlutterError.reportError(
        FlutterErrorDetails(
          exception: e,
          stack: stacktrace,
          library: 'fluxseek cache manager',
          context: ErrorDescription(
            'Thrown when reading cache info metadata file.',
          ),
        ),
      );
    }
  }

  Future<File> _getFile() async {
    if (_file != null) return _file!;
    final Directory dir;
    if (path != null) {
      dir = File(path!).parent;
    } else {
      dir = await getApplicationSupportDirectory();
    }
    await dir.create(recursive: true);
    if (path == null || !path!.endsWith('.json')) {
      path = p.join(dir.path, '$databaseName.json');
    }
    _file = File(path!);
    return _file!;
  }
}

/// 帖子正文内容图片缓存管理器（与头像、贴纸、查看器原图分池隔离）。
///
/// 基于 `flutter_cache_manager` + [DioHttpClient]（同源走主站认证，外部图床/CDN 自动旁路 Cookie/CF/日志）。
class AppCacheManager extends CacheManager with ImageCacheManager {
  static const String key = 'nodeSeekImageCache';
  static AppCacheManager? _instance;

  /// 所有分池图片缓存目录 key，供缓存统计与清理统一遍历。
  static const List<String> allCacheKeys = [
    AppCacheManager.key,
    AvatarCacheManager.key,
    OriginalImageCacheManager.key,
    EmojiCacheManager.key,
    StickerCacheManager.key,
    ExternalImageCacheManager.key,
  ];

  /// 清空所有图片缓存分池。
  static Future<void> emptyAllCaches() async {
    await Future.wait([
      AppCacheManager().emptyCache(),
      AvatarCacheManager().emptyCache(),
      OriginalImageCacheManager().emptyCache(),
      EmojiCacheManager().emptyCache(),
      StickerCacheManager().emptyCache(),
      ExternalImageCacheManager().emptyCache(),
    ]);
  }

  /// 刷盘所有分池尚未落盘的 JSON 索引元数据。
  static Future<void> flushAllMetadata() =>
      DebouncedJsonCacheInfoRepository.flushAll();

  factory AppCacheManager() {
    _instance ??= AppCacheManager._();
    return _instance!;
  }

  AppCacheManager._()
    : super(
        Config(
          key,
          stalePeriod: const Duration(days: 14),
          maxNrOfCacheObjects: 800,
          repo: DebouncedJsonCacheInfoRepository(databaseName: key),
          fileService: HttpFileService(httpClient: DioHttpClient()),
        ),
      );

  /// 内存级 URL 索引：记录已知存在于磁盘缓存中的 URL，跳过重复磁盘查询。
  final Set<String> _knownCachedUrls = {};

  /// 正在下载中的 URL，避免并发重复下载。
  final Set<String> _pendingUrls = {};

  @override
  Future<void> emptyCache() async {
    _knownCachedUrls.clear();
    await super.emptyCache();
  }

  /// 获取图片的字节数据（优先读缓存，未命中则下载）。
  Future<Uint8List?> getImageBytes(String url) async {
    try {
      final file = await getSingleFile(url);
      _knownCachedUrls.add(url);
      return await file.readAsBytes();
    } catch (e) {
      debugPrint('[AppCacheManager] Failed to get image bytes: $e');
      return null;
    }
  }

  /// 获取图片的缓存文件（仅返回已缓存文件，不触发下载）。
  Future<File?> getCachedFile(String url) async {
    try {
      final fileInfo = await getFileFromCache(url);
      if (fileInfo != null) {
        _knownCachedUrls.add(url);
        return fileInfo.file;
      }
      return null;
    } catch (e) {
      debugPrint('[AppCacheManager] Failed to get cached file: $e');
      return null;
    }
  }

  /// 检查图片是否已缓存。
  Future<bool> isImageCached(String url) async {
    if (_knownCachedUrls.contains(url)) return true;

    try {
      final fileInfo = await getFileFromCache(url);
      if (fileInfo != null) {
        _knownCachedUrls.add(url);
        return true;
      }
      return false;
    } catch (e) {
      return false;
    }
  }

  /// 预加载图片到缓存。
  Future<void> preloadImage(String url) async {
    if (_knownCachedUrls.contains(url)) return;
    if (_pendingUrls.contains(url)) return;

    _pendingUrls.add(url);
    try {
      await downloadFile(url);
      _knownCachedUrls.add(url);
    } catch (e) {
      debugPrint('[AppCacheManager] Failed to preload image: $e');
    } finally {
      _pendingUrls.remove(url);
    }
  }

  /// 预加载多张图片。
  Future<void> preloadImages(List<String> urls) async {
    for (final url in urls) {
      unawaited(preloadImage(url));
    }
  }
}

/// 用户头像专用缓存池。
///
/// 独立于正文图片池，避免高频浏览主题列表时大量小头像将帖子正文大图 LRU 挤出。
class AvatarCacheManager extends CacheManager with ImageCacheManager {
  static const String key = 'avatarImageCache';
  static AvatarCacheManager? _instance;

  factory AvatarCacheManager() {
    _instance ??= AvatarCacheManager._();
    return _instance!;
  }

  AvatarCacheManager._()
    : super(
        Config(
          key,
          stalePeriod: const Duration(days: 30),
          maxNrOfCacheObjects: 1500,
          repo: DebouncedJsonCacheInfoRepository(databaseName: key),
          fileService: HttpFileService(httpClient: DioHttpClient()),
        ),
      );
}

/// 查看器高分辨率原图专用缓存池。
///
/// 与正文缩略图/展示图池隔离，控制大体积原图对象上限，防止几张超清原图淘汰正文图缓存。
class OriginalImageCacheManager extends CacheManager with ImageCacheManager {
  static const String key = 'originalImageCache';
  static OriginalImageCacheManager? _instance;

  factory OriginalImageCacheManager() {
    _instance ??= OriginalImageCacheManager._();
    return _instance!;
  }

  OriginalImageCacheManager._()
    : super(
        Config(
          key,
          stalePeriod: const Duration(days: 7),
          maxNrOfCacheObjects: 150,
          repo: DebouncedJsonCacheInfoRepository(databaseName: key),
          fileService: HttpFileService(httpClient: DioHttpClient()),
        ),
      );

  final Set<String> _knownCachedUrls = {};
  final Set<String> _pendingUrls = {};

  @override
  Future<void> emptyCache() async {
    _knownCachedUrls.clear();
    await super.emptyCache();
  }

  Future<Uint8List?> getImageBytes(String url) async {
    try {
      final file = await getSingleFile(url);
      _knownCachedUrls.add(url);
      return await file.readAsBytes();
    } catch (e) {
      debugPrint('[OriginalImageCacheManager] Failed to get image bytes: $e');
      return null;
    }
  }

  Future<File?> getCachedFile(String url) async {
    try {
      final fileInfo = await getFileFromCache(url);
      if (fileInfo != null) {
        _knownCachedUrls.add(url);
        return fileInfo.file;
      }
      return null;
    } catch (_) {
      return null;
    }
  }

  Future<void> preloadImage(String url) async {
    if (_knownCachedUrls.contains(url) || _pendingUrls.contains(url)) return;
    _pendingUrls.add(url);
    try {
      await downloadFile(url);
      _knownCachedUrls.add(url);
    } catch (e) {
      debugPrint('[OriginalImageCacheManager] Failed to preload image: $e');
    } finally {
      _pendingUrls.remove(url);
    }
  }

  Future<void> preloadImages(List<String> urls) async {
    for (final url in urls) {
      unawaited(preloadImage(url));
    }
  }
}

/// Emoji 专用缓存管理器。
///
/// emoji 体积小（3-10KB）、种类有限、复用率极高，适合独立长期缓存。
class EmojiCacheManager extends CacheManager with ImageCacheManager {
  static const String key = 'emojiImageCache';
  static EmojiCacheManager? _instance;

  factory EmojiCacheManager() {
    _instance ??= EmojiCacheManager._();
    return _instance!;
  }

  EmojiCacheManager._()
    : super(
        Config(
          key,
          stalePeriod: const Duration(days: 30),
          maxNrOfCacheObjects: 5000,
          repo: DebouncedJsonCacheInfoRepository(databaseName: key),
          fileService: HttpFileService(httpClient: DioHttpClient()),
        ),
      );
}

/// 通用外部图片缓存管理器（如 mermaid.ink、GitHub 等第三方服务）。
class ExternalImageCacheManager extends CacheManager with ImageCacheManager {
  static const String key = 'externalImageCache';
  static ExternalImageCacheManager? _instance;

  factory ExternalImageCacheManager() {
    _instance ??= ExternalImageCacheManager._();
    return _instance!;
  }

  ExternalImageCacheManager._()
    : super(
        Config(
          key,
          stalePeriod: const Duration(days: 30),
          maxNrOfCacheObjects: 300,
          repo: DebouncedJsonCacheInfoRepository(databaseName: key),
          fileService: HttpFileService(httpClient: DioHttpClient()),
        ),
      );
}

/// 表情包（Sticker）专用缓存管理器。
///
/// 表情包图片体积较大、数量多，与头像/正文图分池隔离避免互相淘汰。
class StickerCacheManager extends CacheManager with ImageCacheManager {
  static const String key = 'stickerImageCache';
  static StickerCacheManager? _instance;

  factory StickerCacheManager() {
    _instance ??= StickerCacheManager._();
    return _instance!;
  }

  StickerCacheManager._()
    : super(
        Config(
          key,
          stalePeriod: const Duration(days: 30),
          maxNrOfCacheObjects: 2000,
          repo: DebouncedJsonCacheInfoRepository(databaseName: key),
          fileService: HttpFileService(httpClient: DioHttpClient()),
        ),
      );
}

bool _isAvifUrl(String url) => AvifImageProvider.isAvifUrl(url);

ImageProvider _wrapResizeIfNeeded(
  ImageProvider provider, {
  int? maxWidth,
  int? maxHeight,
}) {
  if (maxWidth == null && maxHeight == null) return provider;
  return ResizeImage(
    provider,
    width: maxWidth,
    height: maxHeight,
    policy: ResizeImagePolicy.fit,
  );
}

/// 内容图片请求头。
///
/// 一些第三方图床会拒绝没有 Referer 的直链下载，但允许图片被网页嵌入。
Map<String, String> contentImageRequestHeaders(String url) => {
  'Accept': 'image/avif,image/webp,image/apng,image/svg+xml,image/*,*/*;q=0.8',
  'Referer': '${AppConstants.baseUrl}/',
};

/// 创建帖子正文图片 Provider。
///
/// - AVIF 自动路由至 [AvifImageProvider]（支持解码期降采样）；
/// - 其他格式使用 [AppCacheManager] 并按需通过原生 [ResizeImage] 限制解码像素，
///   避免 `flutter_cache_manager` 的纯 Dart 磁盘二次编码开销。
ImageProvider appImageProvider(
  String url, {
  double scale = 1.0,
  int? maxWidth,
  int? maxHeight,
}) {
  if (_isAvifUrl(url)) {
    return AvifImageProvider(
      url,
      scale: scale,
      cacheManager: AppCacheManager(),
      headers: contentImageRequestHeaders(url),
      targetWidth: maxWidth,
      targetHeight: maxHeight,
    );
  }
  return _wrapResizeIfNeeded(
    CachedNetworkImageProvider(
      url,
      scale: scale,
      cacheManager: AppCacheManager(),
      headers: contentImageRequestHeaders(url),
    ),
    maxWidth: maxWidth,
    maxHeight: maxHeight,
  );
}

/// 创建用户头像 Provider（独立 [AvatarCacheManager] 分池）。
ImageProvider avatarImageProvider(
  String url, {
  double scale = 1.0,
  int? maxWidth,
  int? maxHeight,
}) {
  if (_isAvifUrl(url)) {
    final target = maxWidth ?? maxHeight;
    return AvifImageProvider(
      url,
      scale: scale,
      cacheManager: AvatarCacheManager(),
      singleFrame: target != null,
      targetSize: target,
      targetWidth: maxWidth,
      targetHeight: maxHeight,
    );
  }
  return _wrapResizeIfNeeded(
    CachedNetworkImageProvider(
      url,
      scale: scale,
      cacheManager: AvatarCacheManager(),
    ),
    maxWidth: maxWidth,
    maxHeight: maxHeight,
  );
}

/// 创建原图查看器 Provider（独立 [OriginalImageCacheManager] 分池）。
ImageProvider originalImageProvider(
  String url, {
  double scale = 1.0,
  int? maxWidth,
  int? maxHeight,
}) {
  if (_isAvifUrl(url)) {
    return AvifImageProvider(
      url,
      scale: scale,
      cacheManager: OriginalImageCacheManager(),
      headers: contentImageRequestHeaders(url),
      targetWidth: maxWidth,
      targetHeight: maxHeight,
    );
  }
  return _wrapResizeIfNeeded(
    CachedNetworkImageProvider(
      url,
      scale: scale,
      cacheManager: OriginalImageCacheManager(),
      headers: contentImageRequestHeaders(url),
    ),
    maxWidth: maxWidth,
    maxHeight: maxHeight,
  );
}

/// 创建 Emoji 图片 Provider（独立 [EmojiCacheManager] 分池）。
ImageProvider emojiImageProvider(
  String url, {
  double scale = 1.0,
  int? maxWidth,
  int? maxHeight,
}) {
  return _wrapResizeIfNeeded(
    CachedNetworkImageProvider(
      url,
      scale: scale,
      cacheManager: EmojiCacheManager(),
    ),
    maxWidth: maxWidth,
    maxHeight: maxHeight,
  );
}

/// 创建表情包（Sticker）图片 Provider（独立 [StickerCacheManager] 分池）。
ImageProvider stickerImageProvider(
  String url, {
  double scale = 1.0,
  int? maxWidth,
  int? maxHeight,
  bool singleFrame = false,
}) {
  if (_isAvifUrl(url)) {
    return AvifImageProvider(
      url,
      scale: scale,
      cacheManager: StickerCacheManager(),
      singleFrame: singleFrame,
      targetSize: singleFrame ? (maxWidth ?? maxHeight) : null,
      targetWidth: maxWidth,
      targetHeight: maxHeight,
    );
  }
  return _wrapResizeIfNeeded(
    CachedNetworkImageProvider(
      url,
      scale: scale,
      cacheManager: StickerCacheManager(),
    ),
    maxWidth: maxWidth,
    maxHeight: maxHeight,
  );
}
