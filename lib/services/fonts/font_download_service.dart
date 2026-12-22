import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'font_archive.dart';
import 'font_catalog.dart';
import 'font_sources.dart';

/// 字体下载进度状态。
@immutable
class FontDownloadProgress {
  const FontDownloadProgress({
    required this.fontId,
    required this.received,
    required this.total,
    this.source,
    this.verifying = false,
  });

  final String fontId;
  final int received;
  final int total;
  final FontSourceMode? source;
  final bool verifying;

  double? get fraction => total > 0 ? (received / total).clamp(0.0, 1.0) : null;
}

/// 按需字体下载、校验、动态注册与本地槽位管理服务。
class FontDownloadService extends ChangeNotifier {
  FontDownloadService({
    Dio? dio,
    Future<Directory> Function()? baseDirProvider,
    Future<List<FontCatalogEntry>> Function()? catalogLoader,
    this._fontLoader,
  }) : _dio = dio ?? Dio(),
       _baseDirProvider = baseDirProvider ?? getApplicationSupportDirectory,
       _catalogLoader = catalogLoader ?? FontCatalog.load;

  static final FontDownloadService instance = FontDownloadService();

  static const String _bodyFontKey = 'app_font_body_id';
  static const String _monoFontKey = 'app_font_mono_id';
  static const String _sourceModeKey = 'app_font_source_mode';
  static const String _customSourceKey = 'app_font_custom_source';

  final Dio _dio;
  final Future<Directory> Function() _baseDirProvider;
  final Future<List<FontCatalogEntry>> Function() _catalogLoader;
  final Future<void> Function(String family, Uint8List bytes)? _fontLoader;

  final Map<String, FontDownloadProgress> _activeDownloads = {};
  final Map<String, CancelToken> _cancelTokens = {};
  final Set<String> _loadedFamilies = {};
  final Set<String> _installedIds = {};

  SharedPreferences? _prefs;
  Directory? _cachedRootDir;
  String? _selectedBodyId;
  String? _selectedMonoId;
  String? _activeBodyFontFamily;
  String? _activeMonoFontFamily;
  FontSourceMode _sourceMode = FontSourceMode.auto;
  String _customTemplate = '';
  bool _initialized = false;
  bool _activeFontsLoaded = false;
  Future<void>? _activeFontsLoadFuture;

  String? get selectedBodyId => _selectedBodyId;
  String? get selectedMonoId => _selectedMonoId;

  /// 当前已注册到引擎的正文字体族名（未选中或尚未加载完成时为 null，可直接接入 ThemeState）。
  String? get activeBodyFontFamily => _activeBodyFontFamily;

  /// 当前已注册到引擎的等宽字体族名（未选中或尚未加载完成时为 null，可直接接入 ThemeState）。
  String? get activeMonoFontFamily => _activeMonoFontFamily;

  bool get isInitialized => _initialized;
  bool get activeFontsLoaded => _activeFontsLoaded;
  FontSourceMode get sourceMode => _sourceMode;
  String get customTemplate => _customTemplate;
  Set<String> get installedIds => Set.unmodifiable(_installedIds);
  Map<String, FontDownloadProgress> get activeDownloads =>
      Map.unmodifiable(_activeDownloads);

  String? selectedIdFor(FontSlot slot) =>
      slot == FontSlot.body ? _selectedBodyId : _selectedMonoId;

  bool isInstalled(String fontId) => _installedIds.contains(fontId);

  bool isDownloading(String fontId) => _activeDownloads.containsKey(fontId);

  FontDownloadProgress? progressFor(String fontId) => _activeDownloads[fontId];

  /// 轻量元数据初始化（仅同步读取 SharedPreferences，零磁盘遍历、零 catalog 解析、零 TTF 读取）。
  ///
  /// 实际字体文件加载推迟到首帧后通过 [loadActiveFonts] 异步执行，避免阻塞 `runApp()`。
  Future<void> init({SharedPreferences? prefs}) async {
    if (_initialized && prefs == null) return;
    _prefs = prefs ?? _prefs ?? await SharedPreferences.getInstance();
    final prevBodyId = _selectedBodyId;
    final prevMonoId = _selectedMonoId;
    _selectedBodyId = _prefs!.getString(_bodyFontKey);
    _selectedMonoId = _prefs!.getString(_monoFontKey);
    _sourceMode = FontSourceMode.fromWire(_prefs!.getString(_sourceModeKey));
    _customTemplate = _prefs!.getString(_customSourceKey) ?? '';
    if (_selectedBodyId == null || _selectedBodyId != prevBodyId) {
      _activeBodyFontFamily = null;
      _activeFontsLoaded = false;
    }
    if (_selectedMonoId == null || _selectedMonoId != prevMonoId) {
      _activeMonoFontFamily = null;
      _activeFontsLoaded = false;
    }
    _initialized = true;
    notifyListeners();
  }

  /// 首帧后异步按需加载当前选中的正文/等宽字体。
  ///
  /// - 未选中任何自定义字体时直接短路，不加载 `catalog.json` 也不访问磁盘。
  /// - 仅读取并注册已选中的字体文件（25–60MB CJK TTF），不扫描未选中条目。
  Future<void> loadActiveFonts() {
    final inFlight = _activeFontsLoadFuture;
    if (inFlight != null) return inFlight;
    final future = _doLoadActiveFonts();
    _activeFontsLoadFuture = future.whenComplete(() {
      if (identical(_activeFontsLoadFuture, future)) {
        _activeFontsLoadFuture = null;
      }
    });
    return _activeFontsLoadFuture!;
  }

  Future<void> _doLoadActiveFonts() async {
    if (!_initialized) {
      await init();
    }

    final bodyId = _selectedBodyId;
    final monoId = _selectedMonoId;
    if (bodyId == null && monoId == null) {
      final changed =
          _activeBodyFontFamily != null || _activeMonoFontFamily != null;
      _activeBodyFontFamily = null;
      _activeMonoFontFamily = null;
      _activeFontsLoaded = true;
      if (changed) notifyListeners();
      return;
    }

    final catalog = await _catalogLoader();
    final root = await getFontsRootDir();
    final targetIds = <String>{?bodyId, ?monoId};

    String? resolvedBodyFamily;
    String? resolvedMonoFamily;

    for (final id in targetIds) {
      final entry = FontCatalog.byId(catalog, id);
      if (entry == null) continue;
      final file = _fontFileInRoot(root, entry);
      if (await file.exists() && await file.length() > 0) {
        _installedIds.add(entry.id);
        final loaded = await _loadFontIntoEngine(entry, file);
        if (loaded) {
          if (entry.id == _selectedBodyId) {
            resolvedBodyFamily = entry.family;
          }
          if (entry.id == _selectedMonoId) {
            resolvedMonoFamily = entry.family;
          }
        }
      }
    }

    final changed =
        _activeBodyFontFamily != resolvedBodyFamily ||
        _activeMonoFontFamily != resolvedMonoFamily;
    _activeBodyFontFamily = resolvedBodyFamily;
    _activeMonoFontFamily = resolvedMonoFamily;
    _activeFontsLoaded = true;
    if (changed) {
      notifyListeners();
    }
  }

  /// 获取字体根目录：`appSupportDir/fonts/`（首次解析后缓存，避免重复走平台通道）。
  Future<Directory> getFontsRootDir() async {
    final cached = _cachedRootDir;
    if (cached != null) return cached;
    final base = await _baseDirProvider();
    final dir = Directory(p.join(base.path, 'fonts'));
    _cachedRootDir = dir;
    return dir;
  }

  File _fontFileInRoot(Directory root, FontCatalogEntry entry) {
    return File(p.join(root.path, entry.id, entry.localFileName));
  }

  Future<File> _fontFileFor(FontCatalogEntry entry) async {
    final root = await getFontsRootDir();
    return _fontFileInRoot(root, entry);
  }

  /// 扫描磁盘更新已安装字体集合，并自动加载已选字体到 Flutter FontLoader。
  Future<void> refreshInstalled() async {
    final catalog = await _catalogLoader();
    final root = await getFontsRootDir();
    _installedIds.clear();
    String? resolvedBodyFamily;
    String? resolvedMonoFamily;

    for (final entry in catalog) {
      final file = _fontFileInRoot(root, entry);
      if (await file.exists() && await file.length() > 0) {
        _installedIds.add(entry.id);
        if (entry.id == _selectedBodyId || entry.id == _selectedMonoId) {
          final loaded = await _loadFontIntoEngine(entry, file);
          if (loaded) {
            if (entry.id == _selectedBodyId) {
              resolvedBodyFamily = entry.family;
            }
            if (entry.id == _selectedMonoId) {
              resolvedMonoFamily = entry.family;
            }
          }
        }
      }
    }
    _activeBodyFontFamily = resolvedBodyFamily;
    _activeMonoFontFamily = resolvedMonoFamily;
    _activeFontsLoaded = true;
    notifyListeners();
  }

  /// 获取已下载字体总字节数（供数据管理页独立统计，不计入一键清缓存）。
  Future<int> getDownloadedFontsSize() async {
    final root = await getFontsRootDir();
    if (!await root.exists()) return 0;
    int total = 0;
    await for (final entity in root.list(recursive: true, followLinks: false)) {
      if (entity is File) {
        try {
          total += await entity.length();
        } catch (_) {}
      }
    }
    return total;
  }

  /// 下载并校验指定字体。失败时自动按测速顺序回退镜像。
  Future<File> downloadFont(FontCatalogEntry entry) async {
    if (_cancelTokens.containsKey(entry.id)) {
      throw StateError('Font ${entry.id} is already downloading');
    }

    final cancelToken = CancelToken();
    _cancelTokens[entry.id] = cancelToken;
    _activeDownloads[entry.id] = FontDownloadProgress(
      fontId: entry.id,
      received: 0,
      total: entry.size,
    );
    notifyListeners();

    List<FontSourceMode>? probed;
    if (_sourceMode == FontSourceMode.auto) {
      probed = await FontSources.probeOrder(dio: _dio);
    }

    final candidates = FontSources.buildCandidates(
      entry: entry,
      mode: _sourceMode,
      customTemplate: _customTemplate,
      probedOrder: probed,
    );

    final targetFile = await _fontFileFor(entry);
    final tempDir = Directory('${targetFile.parent.path}_tmp');
    await tempDir.create(recursive: true);

    Object? lastError;
    try {
      for (final candidate in candidates) {
        if (cancelToken.isCancelled) {
          throw DioException.requestCancelled(
            requestOptions: RequestOptions(path: candidate.url),
            reason: 'Cancelled by user',
          );
        }

        final tempFile = File(
          p.join(
            tempDir.path,
            candidate.isTarball ? 'pkg.tgz' : entry.localFileName,
          ),
        );
        try {
          if (await tempFile.exists()) {
            await tempFile.delete();
          }

          await _dio.download(
            candidate.url,
            tempFile.path,
            cancelToken: cancelToken,
            deleteOnError: true,
            options: Options(
              followRedirects: true,
              receiveTimeout: const Duration(minutes: 10),
            ),
            onReceiveProgress: (received, total) {
              _activeDownloads[entry.id] = FontDownloadProgress(
                fontId: entry.id,
                received: received,
                total: total > 0 ? total : entry.size,
                source: candidate.source,
              );
              notifyListeners();
            },
          );

          _activeDownloads[entry.id] = FontDownloadProgress(
            fontId: entry.id,
            received: entry.size,
            total: entry.size,
            source: candidate.source,
            verifying: true,
          );
          notifyListeners();

          if (candidate.isTarball) {
            await FontArchive.extractFontFromTarball(
              tarballFile: tempFile,
              targetRelativePath: entry.file,
              outputFile: targetFile,
              expectedTarballIntegrity: entry.tarball?.integrity,
              expectedFontSha256: entry.sha256,
            );
          } else {
            final bytes = await tempFile.readAsBytes();
            if (!FontArchive.verifySha256(bytes, entry.sha256)) {
              throw const FormatException('Font SHA-256 verification failed');
            }
            await targetFile.parent.create(recursive: true);
            await tempFile.rename(targetFile.path);
          }

          final loaded = await _loadFontIntoEngine(entry, targetFile);
          _installedIds.add(entry.id);
          if (loaded) {
            if (entry.id == _selectedBodyId) {
              _activeBodyFontFamily = entry.family;
            }
            if (entry.id == _selectedMonoId) {
              _activeMonoFontFamily = entry.family;
            }
          }
          return targetFile;
        } on DioException catch (e) {
          if (CancelToken.isCancel(e)) rethrow;
          lastError = e;
          debugPrint(
            '[FontDownloadService] mirror ${candidate.source.name} failed for ${entry.id}: $e',
          );
        } catch (e) {
          lastError = e;
          debugPrint(
            '[FontDownloadService] verify/extract failed via ${candidate.source.name} for ${entry.id}: $e',
          );
        }
      }

      throw lastError ?? StateError('All font mirrors failed for ${entry.id}');
    } finally {
      _cancelTokens.remove(entry.id);
      _activeDownloads.remove(entry.id);
      try {
        if (await tempDir.exists()) {
          await tempDir.delete(recursive: true);
        }
      } catch (_) {}
      notifyListeners();
    }
  }

  void cancelDownload(String fontId) {
    _cancelTokens[fontId]?.cancel('Cancelled by user');
  }

  /// 选择字体槽位（传 null 表示跟随系统/主题默认）。
  Future<void> selectFont(FontSlot slot, String? fontId) async {
    final prefs = _prefs ?? await SharedPreferences.getInstance();
    _prefs = prefs;
    String? resolvedFamily;
    if (fontId != null) {
      final catalog = await _catalogLoader();
      final entry = FontCatalog.byId(catalog, fontId);
      if (entry != null) {
        final file = await _fontFileFor(entry);
        if (await file.exists() && await file.length() > 0) {
          _installedIds.add(entry.id);
          final loaded = await _loadFontIntoEngine(entry, file);
          if (loaded) {
            resolvedFamily = entry.family;
          }
        }
      }
    }

    if (slot == FontSlot.body) {
      _selectedBodyId = fontId;
      _activeBodyFontFamily = resolvedFamily;
      if (fontId == null) {
        await prefs.remove(_bodyFontKey);
      } else {
        await prefs.setString(_bodyFontKey, fontId);
      }
    } else {
      _selectedMonoId = fontId;
      _activeMonoFontFamily = resolvedFamily;
      if (fontId == null) {
        await prefs.remove(_monoFontKey);
      } else {
        await prefs.setString(_monoFontKey, fontId);
      }
    }
    notifyListeners();
  }

  /// 删除已下载字体文件；如果当前正在使用则重置为跟随主题。
  Future<void> deleteFont(FontCatalogEntry entry) async {
    final dir = (await _fontFileFor(entry)).parent;
    if (await dir.exists()) {
      await dir.delete(recursive: true);
    }
    _installedIds.remove(entry.id);
    if (_selectedBodyId == entry.id) {
      await selectFont(FontSlot.body, null);
    }
    if (_selectedMonoId == entry.id) {
      await selectFont(FontSlot.mono, null);
    }
    notifyListeners();
  }

  /// 删除全部已下载字体文件并重置槽位。
  Future<void> deleteAllDownloadedFonts() async {
    final root = await getFontsRootDir();
    if (await root.exists()) {
      await root.delete(recursive: true);
    }
    _installedIds.clear();
    await selectFont(FontSlot.body, null);
    await selectFont(FontSlot.mono, null);
    notifyListeners();
  }

  Future<void> setSourceConfig({
    required FontSourceMode mode,
    String? customTemplate,
  }) async {
    final prefs = _prefs ?? await SharedPreferences.getInstance();
    _prefs = prefs;
    _sourceMode = mode;
    await prefs.setString(_sourceModeKey, mode.name);
    if (customTemplate != null) {
      _customTemplate = customTemplate.trim();
      await prefs.setString(_customSourceKey, _customTemplate);
    }
    notifyListeners();
  }

  /// 解析当前已加载的正文 / 等宽 fontFamily 名称。
  String? activeFamilyFor(FontSlot slot, List<FontCatalogEntry> catalog) {
    final active = slot == FontSlot.body
        ? _activeBodyFontFamily
        : _activeMonoFontFamily;
    if (active != null) return active;
    final id = selectedIdFor(slot);
    if (id == null || !_installedIds.contains(id)) return null;
    return FontCatalog.byId(catalog, id)?.family;
  }

  Future<bool> _loadFontIntoEngine(FontCatalogEntry entry, File file) async {
    if (_loadedFamilies.contains(entry.family)) return true;
    try {
      final bytes = await file.readAsBytes();
      final customLoader = _fontLoader;
      if (customLoader != null) {
        await customLoader(entry.family, bytes);
      } else {
        final loader = FontLoader(entry.family);
        loader.addFont(Future.value(ByteData.view(bytes.buffer)));
        await loader.load();
      }
      _loadedFamilies.add(entry.family);
      return true;
    } catch (e) {
      debugPrint('[FontDownloadService] FontLoader failed for ${entry.id}: $e');
      return false;
    }
  }
}
