import 'dart:async';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:open_filex/open_filex.dart';
import 'package:ota_update/ota_update.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../l10n/s.dart';
import 'local_notification_service.dart';
import 'update_service.dart';

/// APK 下载状态
enum ApkDownloadStatus {
  idle,
  downloading,
  verifying,
  installing,
  completed,
  error,
}

/// APK 下载进度
class ApkDownloadProgress {
  final ApkDownloadStatus status;
  final int progress; // 0-100
  final String? error;
  final bool reusedCache;
  final bool fallbackUsed;
  final bool checksumMismatchReset;
  final String? localFilePath;

  ApkDownloadProgress({
    required this.status,
    this.progress = 0,
    this.error,
    this.reusedCache = false,
    this.fallbackUsed = false,
    this.checksumMismatchReset = false,
    this.localFilePath,
  });
}

typedef OtaExecuteFn = Stream<OtaEvent> Function(
  ApkAsset asset, {
  required String? sha256checksum,
  required bool usePackageInstaller,
  required String confirmationNotificationText,
});

typedef OtaCancelFn = Future<void> Function();

typedef ProgressNotifier = Future<void> Function({
  required int progress,
  required String title,
  required String body,
  bool indeterminate,
});

typedef CancelNotifier = Future<void> Function();

typedef SystemInstallerFallbackFn = Future<bool> Function(File apkFile);

typedef CacheDirProvider = Future<Directory> Function();

/// APK 下载安装服务
class ApkDownloadService {
  final Dio _dio;
  final OtaExecuteFn? _otaExecuteOverride;
  final OtaCancelFn? _otaCancelOverride;
  final ProgressNotifier _onProgressNotification;
  final CancelNotifier _onCancelNotification;
  final CacheDirProvider _cacheDirProvider;
  final SystemInstallerFallbackFn _systemInstallerFallback;
  final bool Function() _isAndroid;

  bool _cancelled = false;
  int _activeRunId = 0;
  OtaUpdate? _activeUpdate;
  OtaCancelFn? _activeCancel;

  ApkDownloadService({
    Dio? dio,
    OtaExecuteFn? otaExecute,
    OtaCancelFn? otaCancel,
    ProgressNotifier? onProgressNotification,
    CancelNotifier? onCancelNotification,
    CacheDirProvider? cacheDirProvider,
    SystemInstallerFallbackFn? systemInstallerFallback,
    bool Function()? isAndroidProvider,
  }) : _dio = dio ?? Dio(),
       _otaExecuteOverride = otaExecute,
       _otaCancelOverride = otaCancel,
       _onProgressNotification =
           onProgressNotification ?? _defaultProgressNotification,
       _onCancelNotification =
           onCancelNotification ?? _defaultCancelNotification,
       _cacheDirProvider = cacheDirProvider ?? _defaultCacheDirProvider,
       _systemInstallerFallback =
           systemInstallerFallback ?? _defaultSystemInstallerFallback,
       _isAndroid = isAndroidProvider ?? (() => Platform.isAndroid);

  static Future<void> _defaultProgressNotification({
    required int progress,
    required String title,
    required String body,
    bool indeterminate = false,
  }) {
    return LocalNotificationService().showDownloadProgress(
      title: title,
      body: body,
      progress: progress,
      indeterminate: indeterminate,
    );
  }

  static Future<void> _defaultCancelNotification() {
    return LocalNotificationService().cancelDownloadProgress();
  }

  static Future<Directory> _defaultCacheDirProvider() async {
    final supportDir = await getApplicationSupportDirectory();
    return Directory(p.join(supportDir.path, 'ota_update'));
  }

  static Future<bool> _defaultSystemInstallerFallback(File apkFile) async {
    final result = await OpenFilex.open(
      apkFile.path,
      type: 'application/vnd.android.package-archive',
    );
    return result.type == ResultType.done;
  }

  static bool _isSafeFileName(String name) {
    return name.isNotEmpty &&
        !name.contains('/') &&
        !name.contains('\\') &&
        !name.contains('..');
  }

  static String _safeText(String Function() getter, String fallback) {
    try {
      if (navigatorKey.currentContext == null) return fallback;
      return getter();
    } catch (_) {
      return fallback;
    }
  }

  static bool _shouldAttemptSystemInstallerFallback(String? errorMessage) {
    if (errorMessage == null || errorMessage.trim().isEmpty) return true;
    final lower = errorMessage.toLowerCase();
    const nonFallbackTokens = <String>[
      'conflict',
      'signature',
      'incompatible',
      'invalid',
      'storage',
      'space',
      'downgrade',
      'cancel',
      'abort',
      '包名',
      '冲突',
      '签名',
      '不兼容',
      '空间不足',
      '无效',
      '取消',
    ];
    for (final token in nonFallbackTokens) {
      if (lower.contains(token)) return false;
    }
    return true;
  }

  /// 检查本地是否已存在且 SHA-256 校验通过的缓存 APK。
  ///
  /// 仅当提供有效 SHA-256 且文件摘要一致时返回缓存文件。
  Future<File?> findVerifiedCachedApk(
    ApkAsset asset, {
    String? expectedSha256,
  }) async {
    if (!_isAndroid() || !_isSafeFileName(asset.name)) return null;
    final normalized = UpdateService.normalizeSha256(
      expectedSha256 ?? asset.sha256,
    );
    if (normalized == null) return null;

    final file = await _resolveCachedApkFile(asset.name);
    if (file == null || !await file.exists()) return null;

    final digest = await _computeFileSha256(file);
    if (digest == normalized) return file;
    return null;
  }

  /// 解析当前 APK 资源对应的目标 SHA-256（优先直出摘要，其次拉取 `.sha256` 文件）。
  Future<String?> resolveExpectedSha256(ApkAsset asset) async {
    final direct = UpdateService.normalizeSha256(asset.sha256);
    if (direct != null) return direct;
    if (asset.sha256Url == null || asset.sha256Url!.trim().isEmpty) {
      return null;
    }
    return _fetchSha256Checksum(asset.sha256Url!);
  }

  Future<File?> _resolveCachedApkFile(String fileName) async {
    if (!_isSafeFileName(fileName)) return null;
    try {
      final dir = await _cacheDirProvider();
      return File(p.join(dir.path, fileName));
    } catch (e) {
      debugPrint('[ApkDownload] 获取缓存目录失败: $e');
      return null;
    }
  }

  Future<String?> _computeFileSha256(File file) async {
    try {
      final digest = await sha256.bind(file.openRead()).first;
      return digest.toString().toLowerCase();
    } catch (e) {
      debugPrint('[ApkDownload] 计算缓存 APK SHA-256 失败: $e');
      return null;
    }
  }

  /// 下载并安装 APK
  ///
  /// 返回进度 Stream
  Stream<ApkDownloadProgress> downloadAndInstall(ApkAsset asset) async* {
    if (!_isAndroid()) {
      yield ApkDownloadProgress(
        status: ApkDownloadStatus.error,
        error: _safeText(
          () => S.current.updater_inAppUnsupported,
          'In-app installation is not supported on this platform.',
        ),
      );
      return;
    }

    final runId = ++_activeRunId;
    _cancelled = false;
    var reusedCache = false;
    var checksumMismatchReset = false;
    var lastNotifiedProgress = -1;
    File? cachedFile;

    try {
      // 阶段 1：解析 SHA-256 校验和
      String? expectedSha256 = UpdateService.normalizeSha256(asset.sha256);
      if (expectedSha256 == null && asset.sha256Url != null) {
        yield ApkDownloadProgress(
          status: ApkDownloadStatus.verifying,
          progress: 0,
        );
        await _notifyProgressSafe(
          progress: 0,
          indeterminate: true,
          title: _safeText(
            () => S.current.updater_notificationDownloadingTitle,
            'Downloading update',
          ),
          body: _safeText(
            () => S.current.updater_notificationVerifying,
            'Verifying update package...',
          ),
        );
        expectedSha256 = await _fetchSha256Checksum(asset.sha256Url!);
      }

      if (_cancelled || _activeRunId != runId) {
        await _cancelNotificationSafe();
        return;
      }

      // 阶段 2：校验本地缓存 APK，命中则跳过下载；不匹配则删除后重新下载
      if (_isSafeFileName(asset.name)) {
        final candidate = await _resolveCachedApkFile(asset.name);
        if (candidate != null && await candidate.exists()) {
          if (expectedSha256 != null) {
            yield ApkDownloadProgress(
              status: ApkDownloadStatus.verifying,
              progress: 0,
              localFilePath: candidate.path,
            );
            final localDigest = await _computeFileSha256(candidate);
            if (localDigest == expectedSha256) {
              reusedCache = true;
              cachedFile = candidate;
            } else {
              checksumMismatchReset = true;
              try {
                await candidate.delete();
              } catch (e) {
                debugPrint('[ApkDownload] 删除校验不匹配的缓存 APK 失败: $e');
              }
            }
          } else {
            cachedFile = candidate;
          }
        }
      }

      if (_cancelled || _activeRunId != runId) {
        await _cancelNotificationSafe();
        return;
      }

      // 阶段 3：执行下载/缓存复用与安装
      yield ApkDownloadProgress(
        status: ApkDownloadStatus.downloading,
        progress: reusedCache ? 100 : 0,
        reusedCache: reusedCache,
        checksumMismatchReset: checksumMismatchReset,
        localFilePath: cachedFile?.path,
      );

      final confirmationText = _safeText(
        () => S.current.updater_notificationReady,
        'Update ready, tap to continue installing',
      );
      final otaEventStream = _startOtaExecute(
        runId: runId,
        asset: asset,
        expectedSha256: expectedSha256,
        confirmationNotificationText: confirmationText,
      );

      await for (final event in otaEventStream) {
        if (_cancelled || _activeRunId != runId) {
          await _cancelNotificationSafe();
          return;
        }

        switch (event.status) {
          case OtaStatus.DOWNLOADING:
            final parsed = int.tryParse(event.value ?? '0') ?? 0;
            final progress = parsed.clamp(0, 100);
            if (progress != lastNotifiedProgress && !reusedCache) {
              lastNotifiedProgress = progress;
              await _notifyProgressSafe(
                progress: progress,
                indeterminate: progress <= 0,
                title: _safeText(
                  () => S.current.updater_notificationDownloadingTitle,
                  'Downloading update',
                ),
                body: _safeText(
                  () => S.current.updater_notificationDownloadingBody(
                    progress,
                    asset.name,
                  ),
                  'Downloading $progress% · ${asset.name}',
                ),
              );
            }
            yield ApkDownloadProgress(
              status: ApkDownloadStatus.downloading,
              progress: progress,
              reusedCache: reusedCache,
              checksumMismatchReset: checksumMismatchReset,
              localFilePath: cachedFile?.path,
            );
            break;

          case OtaStatus.INSTALLING:
            await _cancelNotificationSafe();
            cachedFile ??= await _resolveCachedApkFile(asset.name);
            yield ApkDownloadProgress(
              status: ApkDownloadStatus.installing,
              progress: 100,
              reusedCache: reusedCache,
              localFilePath: cachedFile?.path,
            );
            break;

          case OtaStatus.ALREADY_RUNNING_ERROR:
            await _cancelNotificationSafe();
            yield ApkDownloadProgress(
              status: ApkDownloadStatus.error,
              error: _safeText(
                () => S.current.download_alreadyInProgress,
                'A download is already in progress',
              ),
              reusedCache: reusedCache,
              localFilePath: cachedFile?.path,
            );
            break;

          case OtaStatus.PERMISSION_NOT_GRANTED_ERROR:
            await _cancelNotificationSafe();
            yield ApkDownloadProgress(
              status: ApkDownloadStatus.error,
              error: _safeText(
                () => S.current.download_noInstallPermission,
                'Install permission not granted',
              ),
              reusedCache: reusedCache,
              localFilePath: cachedFile?.path,
            );
            break;

          case OtaStatus.INTERNAL_ERROR:
            await _cancelNotificationSafe();
            yield ApkDownloadProgress(
              status: ApkDownloadStatus.error,
              error:
                  event.value ??
                  _safeText(
                    () => S.current.download_internalError,
                    'Internal update error',
                  ),
              reusedCache: reusedCache,
              localFilePath: cachedFile?.path,
            );
            break;

          case OtaStatus.DOWNLOAD_ERROR:
            await _cancelNotificationSafe();
            final detail =
                event.value ??
                _safeText(() => S.current.error_unknown, 'Unknown error');
            yield ApkDownloadProgress(
              status: ApkDownloadStatus.error,
              error: _safeText(
                () => S.current.download_failedWithError(detail),
                'Download failed: $detail',
              ),
              reusedCache: reusedCache,
            );
            break;

          case OtaStatus.CHECKSUM_ERROR:
            await _cancelNotificationSafe();
            final targetFile =
                cachedFile ?? await _resolveCachedApkFile(asset.name);
            if (targetFile != null && await targetFile.exists()) {
              try {
                await targetFile.delete();
              } catch (_) {}
            }
            yield ApkDownloadProgress(
              status: ApkDownloadStatus.error,
              error: _safeText(
                () => S.current.download_checksumFailed,
                'Checksum verification failed',
              ),
            );
            break;

          case OtaStatus.INSTALLATION_DONE:
            await _cancelNotificationSafe();
            yield ApkDownloadProgress(
              status: ApkDownloadStatus.completed,
              progress: 100,
              reusedCache: reusedCache,
              localFilePath: cachedFile?.path,
            );
            break;

          case OtaStatus.INSTALLATION_ERROR:
            await _cancelNotificationSafe();
            final fallbackFile =
                cachedFile ?? await _resolveCachedApkFile(asset.name);
            final canFallback =
                fallbackFile != null &&
                await fallbackFile.exists() &&
                _shouldAttemptSystemInstallerFallback(event.value);
            if (canFallback) {
              var verified = expectedSha256 == null;
              if (!verified) {
                verified =
                    await _computeFileSha256(fallbackFile) == expectedSha256;
              }
              if (verified) {
                yield ApkDownloadProgress(
                  status: ApkDownloadStatus.installing,
                  progress: 100,
                  reusedCache: reusedCache,
                  fallbackUsed: true,
                  localFilePath: fallbackFile.path,
                );
                final opened = await _trySystemInstallerFallback(fallbackFile);
                if (opened) {
                  yield ApkDownloadProgress(
                    status: ApkDownloadStatus.completed,
                    progress: 100,
                    reusedCache: reusedCache,
                    fallbackUsed: true,
                    localFilePath: fallbackFile.path,
                  );
                  return;
                }
              }
            }
            final installDetail =
                event.value ??
                _safeText(() => S.current.error_unknown, 'Unknown error');
            yield ApkDownloadProgress(
              status: ApkDownloadStatus.error,
              error: _safeText(
                () => S.current.download_installFailed(installDetail),
                'Install failed: $installDetail',
              ),
              reusedCache: reusedCache,
              localFilePath: fallbackFile?.path,
            );
            break;

          case OtaStatus.CANCELED:
            await _cancelNotificationSafe();
            return;
        }
      }
    } catch (e) {
      await _cancelNotificationSafe();
      yield ApkDownloadProgress(
        status: ApkDownloadStatus.error,
        error: _safeText(
          () => S.current.download_failed('$e'),
          'Download failed: $e',
        ),
        reusedCache: reusedCache,
        localFilePath: cachedFile?.path,
      );
    } finally {
      if (_activeRunId == runId) {
        _activeUpdate = null;
        _activeCancel = null;
      }
    }
  }

  Stream<OtaEvent> _startOtaExecute({
    required int runId,
    required ApkAsset asset,
    required String? expectedSha256,
    required String confirmationNotificationText,
  }) {
    final override = _otaExecuteOverride;
    if (override != null) {
      _activeCancel = _otaCancelOverride;
      return override(
        asset,
        sha256checksum: expectedSha256,
        usePackageInstaller: true,
        confirmationNotificationText: confirmationNotificationText,
      );
    }

    final update = OtaUpdate();
    _activeUpdate = update;
    _activeCancel = _otaCancelOverride ?? () => update.cancel();
    return update.execute(
      asset.downloadUrl,
      destinationFilename: asset.name,
      sha256checksum: expectedSha256,
      usePackageInstaller: true,
      confirmationNotificationText: confirmationNotificationText,
    );
  }

  Future<bool> _trySystemInstallerFallback(File apkFile) async {
    try {
      return await _systemInstallerFallback(apkFile);
    } catch (e) {
      debugPrint('[ApkDownload] 系统安装器回退失败: $e');
      return false;
    }
  }

  Future<void> _notifyProgressSafe({
    required int progress,
    required String title,
    required String body,
    bool indeterminate = false,
  }) async {
    try {
      await _onProgressNotification(
        progress: progress,
        title: title,
        body: body,
        indeterminate: indeterminate,
      );
    } catch (e) {
      debugPrint('[ApkDownload] 更新进度通知失败: $e');
    }
  }

  Future<void> _cancelNotificationSafe() async {
    try {
      await _onCancelNotification();
    } catch (e) {
      debugPrint('[ApkDownload] 取消进度通知失败: $e');
    }
  }

  /// 获取并归一化 SHA256 校验和
  Future<String?> _fetchSha256Checksum(String url) async {
    try {
      final response = await _dio.get<String>(url);
      if (response.statusCode == 200 && response.data != null) {
        return UpdateService.normalizeSha256(response.data);
      }
    } catch (_) {
      // 忽略获取 SHA256 失败
    }
    return null;
  }

  /// 取消当前下载并清理进度通知
  Future<void> cancelDownload() async {
    _cancelled = true;
    final cancel = _activeCancel;
    final update = _activeUpdate;
    try {
      if (cancel != null) {
        await cancel();
      } else if (update != null) {
        await update.cancel();
      }
    } catch (e) {
      debugPrint('[ApkDownload] 取消原生下载失败: $e');
    }
    await _cancelNotificationSafe();
  }
}
