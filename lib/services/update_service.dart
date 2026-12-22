import 'dart:convert';
import 'dart:io';

import 'package:device_info_plus/device_info_plus.dart';
import 'package:dio/dio.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../l10n/s.dart';

/// APK 资源信息
class ApkAsset {
  final String downloadUrl;
  final String? sha256Url;
  final String? sha256;
  final String architecture;
  final int size;
  final String name;

  ApkAsset({
    required this.downloadUrl,
    this.sha256Url,
    this.sha256,
    required this.architecture,
    required this.size,
    required this.name,
  });

  ApkAsset withProxy(String? proxy) {
    final normalizedProxy = UpdateService.normalizeGithubProxy(proxy);
    if (normalizedProxy == null) return this;
    return ApkAsset(
      downloadUrl: UpdateService.applyGithubProxy(downloadUrl, normalizedProxy),
      sha256Url: sha256Url != null
          ? UpdateService.applyGithubProxy(sha256Url!, normalizedProxy)
          : null,
      sha256: sha256,
      architecture: architecture,
      size: size,
      name: name,
    );
  }

  Map<String, dynamic> toJson() => {
    'downloadUrl': downloadUrl,
    'sha256Url': sha256Url,
    'sha256': sha256,
    'architecture': architecture,
    'size': size,
    'name': name,
  };

  factory ApkAsset.fromJson(Map<String, dynamic> json) => ApkAsset(
    downloadUrl: json['downloadUrl'] as String,
    sha256Url: json['sha256Url'] as String?,
    sha256: UpdateService.normalizeSha256(json['sha256'] as String?),
    architecture: json['architecture'] as String,
    size: json['size'] as int,
    name: json['name'] as String,
  );
}

/// 更新信息模型
class UpdateInfo {
  final String currentVersion;
  final String remoteVersion;
  final String releaseUrl;
  final String releaseNotes;
  final bool hasUpdate;
  final List<ApkAsset> apkAssets;

  UpdateInfo({
    required this.currentVersion,
    required this.remoteVersion,
    required this.releaseUrl,
    required this.releaseNotes,
    required this.hasUpdate,
    this.apkAssets = const [],
  });

  Map<String, dynamic> toJson() => {
    'currentVersion': currentVersion,
    'remoteVersion': remoteVersion,
    'releaseUrl': releaseUrl,
    'releaseNotes': releaseNotes,
    'hasUpdate': hasUpdate,
    'apkAssets': apkAssets.map((e) => e.toJson()).toList(),
  };

  factory UpdateInfo.fromJson(Map<String, dynamic> json) => UpdateInfo(
    currentVersion: json['currentVersion'] as String,
    remoteVersion: json['remoteVersion'] as String,
    releaseUrl: json['releaseUrl'] as String,
    releaseNotes: json['releaseNotes'] as String,
    hasUpdate: json['hasUpdate'] as bool,
    apkAssets:
        (json['apkAssets'] as List<dynamic>?)
            ?.map((e) => ApkAsset.fromJson(e as Map<String, dynamic>))
            .toList() ??
        [],
  );
}

/// 应用更新检查服务（保留 `yreidev/fluxseek` 仓库，新增可选 Beta 通道与 GitHub 下载代理）。
class UpdateService {
  static const String _repository = 'yreidev/fluxseek';
  static const String _apiUrl =
      'https://api.github.com/repos/$_repository/releases';
  static const int _releasePageSize = 100;
  static const String _autoCheckUpdateKey = 'auto_check_update';
  static const String _checkBetaUpdatesKey = 'update_check_beta';
  static const String _githubProxyKey = 'update_github_proxy';
  static const String _cacheKey = 'update_cache_v3';
  static const String _cacheTimeKey = 'update_cache_time_v3';
  static const String _etagKey = 'update_etag_v3';

  static const Duration _cacheValidDuration = Duration(hours: 1);

  final Dio _dio;
  final SharedPreferences? _prefs;
  final Future<String> Function()? _currentVersionProvider;

  UpdateService({
    Dio? dio,
    this._prefs,
    this._currentVersionProvider,
  }) : _dio = dio ?? Dio();

  static final RegExp _sha256Pattern = RegExp(r'^[a-fA-F0-9]{64}$');

  /// 当前平台是否支持应用内 APK 下载安装。
  static bool supportsInAppUpdate({bool? isAndroidOverride}) {
    return isAndroidOverride ?? Platform.isAndroid;
  }

  /// 校验并规范化 GitHub 代理前缀（例如 `https://ghproxy.example.com/`）。
  static String? normalizeGithubProxy(String? raw) {
    if (raw == null) return null;
    final trimmed = raw.trim();
    if (trimmed.isEmpty) return null;
    final uri = Uri.tryParse(trimmed);
    if (uri == null || (uri.scheme != 'http' && uri.scheme != 'https')) {
      return null;
    }
    if (uri.host.isEmpty) return null;
    return trimmed.endsWith('/') ? trimmed : '$trimmed/';
  }

  /// 判断输入是否为合法的代理 URL（空字符串表示清空，返回 true）。
  static bool isValidGithubProxy(String raw) {
    if (raw.trim().isEmpty) return true;
    return normalizeGithubProxy(raw) != null;
  }

  /// 为 GitHub 下载链接添加代理前缀；非 GitHub 链接或未配置代理时原样返回。
  static String applyGithubProxy(String rawUrl, String? proxy) {
    final normalizedProxy = normalizeGithubProxy(proxy);
    if (normalizedProxy == null) return rawUrl;
    if (rawUrl.startsWith(normalizedProxy)) return rawUrl;
    final uri = Uri.tryParse(rawUrl);
    if (uri == null) return rawUrl;
    final host = uri.host.toLowerCase();
    final isGithubHost =
        host == 'github.com' ||
        host.endsWith('.github.com') ||
        host == 'objects.githubusercontent.com' ||
        host == 'api.github.com';
    if (!isGithubHost) return rawUrl;
    return '$normalizedProxy$rawUrl';
  }

  /// 归一化 SHA-256 摘要。
  static String? normalizeSha256(String? raw) {
    if (raw == null) return null;
    final trimmed = raw.trim();
    if (trimmed.isEmpty) return null;
    final firstToken = trimmed.split(RegExp(r'\s+')).first;
    final normalized = firstToken.toLowerCase().startsWith('sha256:')
        ? firstToken.substring(7)
        : firstToken;
    if (!_sha256Pattern.hasMatch(normalized)) return null;
    return normalized.toLowerCase();
  }

  bool getAutoCheckUpdate() {
    return _prefs?.getBool(_autoCheckUpdateKey) ?? true;
  }

  Future<void> setAutoCheckUpdate(bool value) async {
    await _prefs?.setBool(_autoCheckUpdateKey, value);
  }

  /// 是否接收 Beta 预发布更新（未显式设置时为 null，沿用当前版本是否 prerelease）。
  bool? getCheckBetaUpdatesOverride() {
    return _prefs?.getBool(_checkBetaUpdatesKey);
  }

  bool getCheckBetaUpdates({String? currentVersion}) {
    final override = _prefs?.getBool(_checkBetaUpdatesKey);
    if (override != null) return override;
    if (currentVersion != null) return _isPrereleaseVersion(currentVersion);
    return false;
  }

  Future<void> setCheckBetaUpdates(bool value) async {
    final prefs = _prefs ?? await SharedPreferences.getInstance();
    await prefs.setBool(_checkBetaUpdatesKey, value);
    // 切换通道后失效缓存与 ETag，确保下次检查立即生效
    await prefs.remove(_cacheKey);
    await prefs.remove(_cacheTimeKey);
    await prefs.remove(_etagKey);
  }

  String? getGithubProxy() {
    return normalizeGithubProxy(_prefs?.getString(_githubProxyKey));
  }

  Future<String?> loadGithubProxy() async {
    final prefs = _prefs ?? await SharedPreferences.getInstance();
    return normalizeGithubProxy(prefs.getString(_githubProxyKey));
  }

  Future<void> setGithubProxy(String? proxy) async {
    final prefs = _prefs ?? await SharedPreferences.getInstance();
    final normalized = normalizeGithubProxy(proxy);
    if (normalized == null) {
      await prefs.remove(_githubProxyKey);
    } else {
      await prefs.setString(_githubProxyKey, normalized);
    }
  }

  /// 获取当前应用版本号
  Future<String> getCurrentVersion() async {
    final provider = _currentVersionProvider;
    if (provider != null) return provider();
    final packageInfo = await PackageInfo.fromPlatform();
    return packageInfo.version;
  }

  /// 获取设备 CPU 架构
  Future<String?> getDeviceArchitecture() async {
    if (!Platform.isAndroid) return null;

    try {
      final deviceInfo = DeviceInfoPlugin();
      final androidInfo = await deviceInfo.androidInfo;
      final abis = androidInfo.supportedAbis;

      if (abis.isEmpty) return null;

      final architectureMap = {
        'arm64-v8a': 'arm64-v8a',
        'armeabi-v7a': 'armeabi-v7a',
        'x86_64': 'x86_64',
        'x86': 'x86_64',
      };

      for (final abi in abis) {
        if (architectureMap.containsKey(abi)) {
          return architectureMap[abi];
        }
      }

      return null;
    } catch (e) {
      return null;
    }
  }

  /// 自动检查更新（应用启动时调用）
  Future<UpdateInfo?> autoCheckUpdate() async {
    if (!getAutoCheckUpdate()) return null;

    try {
      final updateInfo = await checkForUpdate(useCache: true);
      return updateInfo.hasUpdate ? updateInfo : null;
    } catch (e) {
      return null;
    }
  }

  /// 检查更新
  Future<UpdateInfo> checkForUpdate({bool useCache = false}) async {
    final currentVersion = await getCurrentVersion();

    if (useCache && _prefs != null) {
      final cachedInfo = _getCachedUpdateInfo(currentVersion);
      if (cachedInfo != null) {
        return cachedInfo;
      }
    }

    final storedEtag = _prefs?.getString(_etagKey);
    final proxy = getGithubProxy();

    try {
      var response = await _requestReleases(storedEtag, page: 1, proxy: proxy);

      if (response.statusCode == 404) {
        await _prefs?.remove(_etagKey);
        final updateInfo = _noReleaseUpdateInfo(currentVersion);
        await _cacheUpdateInfo(updateInfo);
        return updateInfo;
      }

      if (response.statusCode == 304) {
        final cachedInfo = _getCachedUpdateInfo(
          currentVersion,
          ignoreExpiry: true,
        );
        if (cachedInfo != null) {
          await _prefs?.setInt(
            _cacheTimeKey,
            DateTime.now().millisecondsSinceEpoch,
          );
          return cachedInfo;
        }
        await _prefs?.remove(_etagKey);
        response = await _requestReleases(null, page: 1, proxy: proxy);
      }

      final newEtag = response.headers.value('etag');
      if (newEtag != null) {
        await _prefs?.setString(_etagKey, newEtag);
      }

      final releases = await _collectCandidateReleases(
        response,
        currentVersion,
        proxy: proxy,
      );
      final selectedRelease = _selectRelease(releases, currentVersion);
      final updateInfo = selectedRelease == null
          ? _noReleaseUpdateInfo(currentVersion)
          : _parseUpdateInfo(selectedRelease, currentVersion);

      await _cacheUpdateInfo(updateInfo);

      return updateInfo;
    } on DioException catch (e) {
      if (e.response?.statusCode == 403 || e.response?.statusCode == 429) {
        final cachedInfo = _getCachedUpdateInfo(
          currentVersion,
          ignoreExpiry: true,
        );
        if (cachedInfo != null) {
          return cachedInfo;
        }
        throw Exception(S.current.update_rateLimited);
      }
      rethrow;
    }
  }

  Future<Response<dynamic>> _requestReleases(
    String? etag, {
    required int page,
    String? proxy,
  }) {
    final requestUrl = applyGithubProxy(_apiUrl, proxy);
    return _dio.get(
      requestUrl,
      queryParameters: {'per_page': _releasePageSize, 'page': page},
      options: Options(
        responseType: ResponseType.json,
        headers: {
          'User-Agent': 'FluxSeek-App',
          'Accept': 'application/vnd.github.v3+json',
          if (etag != null && etag.isNotEmpty) 'If-None-Match': etag,
        },
        validateStatus: (status) =>
            status != null && (status == 200 || status == 304 || status == 404),
      ),
    );
  }

  Future<List<dynamic>> _collectCandidateReleases(
    Response<dynamic> firstResponse,
    String currentVersion, {
    String? proxy,
  }) async {
    final includePrerelease = getCheckBetaUpdates(
      currentVersion: currentVersion,
    );
    final collected = <dynamic>[];
    var response = firstResponse;
    var page = 1;

    while (true) {
      final pageReleases = response.data as List<dynamic>? ?? const [];
      collected.addAll(pageReleases);

      final hasCandidate = pageReleases.any((raw) {
        if (raw is! Map) return false;
        final release = raw.cast<String, dynamic>();
        if (release['draft'] == true) return false;
        if (release['tag_name'] is! String) return false;
        return includePrerelease || release['prerelease'] != true;
      });
      if (hasCandidate) break;
      if (!_hasNextReleasePage(response)) break;

      page++;
      response = await _requestReleases(null, page: page, proxy: proxy);
    }

    return collected;
  }

  bool _hasNextReleasePage(Response<dynamic> response) {
    final linkHeader = response.headers.value('link');
    if (linkHeader != null && linkHeader.contains('rel="next"')) {
      return true;
    }

    final pageReleases = response.data as List<dynamic>?;
    return pageReleases != null && pageReleases.length >= _releasePageSize;
  }

  UpdateInfo _noReleaseUpdateInfo(String currentVersion) {
    return UpdateInfo(
      currentVersion: currentVersion,
      remoteVersion: currentVersion,
      releaseUrl: 'https://github.com/$_repository/releases',
      releaseNotes: '',
      hasUpdate: false,
    );
  }

  UpdateInfo? _getCachedUpdateInfo(
    String currentVersion, {
    bool ignoreExpiry = false,
  }) {
    if (_prefs == null) return null;

    final cacheJson = _prefs.getString(_cacheKey);
    final cacheTime = _prefs.getInt(_cacheTimeKey);

    if (cacheJson == null || cacheTime == null) return null;

    if (!ignoreExpiry) {
      final cacheDate = DateTime.fromMillisecondsSinceEpoch(cacheTime);
      if (DateTime.now().difference(cacheDate) > _cacheValidDuration) {
        return null;
      }
    }

    try {
      final cached = UpdateInfo.fromJson(
        jsonDecode(cacheJson) as Map<String, dynamic>,
      );

      final hasUpdate =
          compareVersions(cached.remoteVersion, currentVersion) > 0;

      return UpdateInfo(
        currentVersion: currentVersion,
        remoteVersion: cached.remoteVersion,
        releaseUrl: cached.releaseUrl,
        releaseNotes: cached.releaseNotes,
        hasUpdate: hasUpdate,
        apkAssets: cached.apkAssets,
      );
    } catch (e) {
      return null;
    }
  }

  Future<void> _cacheUpdateInfo(UpdateInfo info) async {
    if (_prefs == null) return;

    await _prefs.setString(_cacheKey, jsonEncode(info.toJson()));
    await _prefs.setInt(_cacheTimeKey, DateTime.now().millisecondsSinceEpoch);
  }

  Map<String, dynamic>? _selectRelease(
    List<dynamic> releases,
    String currentVersion,
  ) {
    final includePrerelease = getCheckBetaUpdates(
      currentVersion: currentVersion,
    );
    final candidates = <Map<String, dynamic>>[];

    for (final raw in releases) {
      if (raw is! Map) continue;
      final release = raw.cast<String, dynamic>();
      if (release['draft'] == true) continue;
      if (release['tag_name'] is! String) continue;
      if (release['prerelease'] == true && !includePrerelease) continue;
      candidates.add(release);
    }

    candidates.sort((a, b) {
      final aVersion = _normalizeTagVersion(a['tag_name'] as String);
      final bVersion = _normalizeTagVersion(b['tag_name'] as String);
      return compareVersions(bVersion, aVersion);
    });

    for (final candidate in candidates) {
      final version = _normalizeTagVersion(candidate['tag_name'] as String);
      if (compareVersions(version, currentVersion) > 0) {
        return candidate;
      }
    }

    return candidates.isEmpty ? null : candidates.first;
  }

  UpdateInfo _parseUpdateInfo(
    Map<String, dynamic> data,
    String currentVersion,
  ) {
    final remoteVersion = _normalizeTagVersion(data['tag_name'] as String);
    final releaseUrl = data['html_url'] as String;
    var releaseNotes = data['body'] as String? ?? '';

    const templateMarker = '<div align=center>';
    final markerIndex = releaseNotes.indexOf(templateMarker);
    if (markerIndex != -1) {
      releaseNotes = releaseNotes.substring(0, markerIndex).trim();
    }

    final hasUpdate = compareVersions(remoteVersion, currentVersion) > 0;

    final assets = data['assets'] as List<dynamic>? ?? [];
    final apkAssets = _parseApkAssets(assets);

    return UpdateInfo(
      currentVersion: currentVersion,
      remoteVersion: remoteVersion,
      releaseUrl: releaseUrl,
      releaseNotes: releaseNotes,
      hasUpdate: hasUpdate,
      apkAssets: apkAssets,
    );
  }

  List<ApkAsset> _parseApkAssets(List<dynamic> assets) {
    final apkAssets = <ApkAsset>[];
    final sha256Map = <String, String>{};

    for (final asset in assets) {
      final name = asset['name'] as String? ?? '';
      if (name.endsWith('.sha256')) {
        final apkName = name.replaceAll('.sha256', '');
        sha256Map[apkName] = asset['browser_download_url'] as String;
      }
    }

    for (final asset in assets) {
      final name = asset['name'] as String? ?? '';
      if (!name.endsWith('.apk')) continue;

      final architecture = _extractArchitecture(name);
      if (architecture == null) continue;

      final rawDigest = asset['digest'] as String? ?? asset['sha256'] as String?;
      apkAssets.add(
        ApkAsset(
          downloadUrl: asset['browser_download_url'] as String,
          sha256Url: sha256Map[name],
          sha256: normalizeSha256(rawDigest),
          architecture: architecture,
          size: asset['size'] as int? ?? 0,
          name: name,
        ),
      );
    }

    return apkAssets;
  }

  String? _extractArchitecture(String fileName) {
    const architectures = ['arm64-v8a', 'armeabi-v7a', 'x86_64'];
    for (final arch in architectures) {
      if (fileName.contains(arch)) {
        return arch;
      }
    }
    return null;
  }

  /// 获取匹配当前设备架构的 APK 资源（自动应用 GitHub 下载代理）。
  Future<ApkAsset?> getMatchingApkAsset(UpdateInfo updateInfo) async {
    final architecture = await getDeviceArchitecture();
    if (architecture == null) return null;

    final proxy = getGithubProxy();
    for (final asset in updateInfo.apkAssets) {
      if (asset.architecture == architecture) {
        return asset.withProxy(proxy);
      }
    }

    return null;
  }

  static bool _isPrereleaseVersion(String version) {
    return _ParsedVersion.parse(version).prerelease.isNotEmpty;
  }

  static String _normalizeTagVersion(String tagName) {
    return tagName.trim().replaceFirst(RegExp(r'^[vV]'), '');
  }

  /// 比较两个 SemVer 版本号，支持 prerelease，例如 `0.1.0-beta.8`。
  static int compareVersions(String v1, String v2) {
    final parsed1 = _ParsedVersion.parse(v1);
    final parsed2 = _ParsedVersion.parse(v2);

    for (var i = 0; i < 3; i++) {
      final p1 = parsed1.core[i];
      final p2 = parsed2.core[i];
      if (p1 != p2) return p1.compareTo(p2);
    }

    final pre1 = parsed1.prerelease;
    final pre2 = parsed2.prerelease;
    if (pre1.isEmpty && pre2.isEmpty) return 0;
    if (pre1.isEmpty) return 1;
    if (pre2.isEmpty) return -1;

    final length = pre1.length > pre2.length ? pre1.length : pre2.length;
    for (var i = 0; i < length; i++) {
      if (i >= pre1.length) return -1;
      if (i >= pre2.length) return 1;
      final part1 = pre1[i];
      final part2 = pre2[i];
      if (part1 == part2) continue;

      final num1 = int.tryParse(part1);
      final num2 = int.tryParse(part2);
      if (num1 != null && num2 != null) return num1.compareTo(num2);
      if (num1 != null) return -1;
      if (num2 != null) return 1;
      return part1.compareTo(part2);
    }
    return 0;
  }
}

class _ParsedVersion {
  const _ParsedVersion({required this.core, required this.prerelease});

  final List<int> core;
  final List<String> prerelease;

  static _ParsedVersion parse(String raw) {
    final withoutPrefix = raw.trim().replaceFirst(RegExp(r'^[vV]'), '');
    final withoutBuild = withoutPrefix.split('+').first;
    final prereleaseSeparator = withoutBuild.indexOf('-');
    final coreText = prereleaseSeparator == -1
        ? withoutBuild
        : withoutBuild.substring(0, prereleaseSeparator);
    final prereleaseText = prereleaseSeparator == -1
        ? null
        : withoutBuild.substring(prereleaseSeparator + 1);
    final coreParts = coreText.split('.');

    return _ParsedVersion(
      core: [
        for (var i = 0; i < 3; i++)
          i < coreParts.length ? int.tryParse(coreParts[i]) ?? 0 : 0,
      ],
      prerelease: prereleaseText != null
          ? prereleaseText
                .split('.')
                .where((part) => part.trim().isNotEmpty)
                .toList()
          : const [],
    );
  }
}
