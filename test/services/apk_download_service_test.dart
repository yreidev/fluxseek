import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fluxseek/services/apk_download_service.dart';
import 'package:fluxseek/services/update_service.dart';
import 'package:ota_update/ota_update.dart';

void main() {
  late Directory tempDir;

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('apk_download_test_');
  });

  tearDown(() async {
    if (await tempDir.exists()) {
      await tempDir.delete(recursive: true);
    }
  });

  ApkAsset buildAsset({
    String name = 'fluxseek-1.0.0-arm64-v8a.apk',
    String? sha256,
    String? sha256Url,
  }) {
    return ApkAsset(
      downloadUrl: 'https://example.com/$name',
      sha256: sha256,
      sha256Url: sha256Url,
      architecture: 'arm64-v8a',
      size: 1024,
      name: name,
    );
  }

  group('UpdateService.normalizeSha256 & ApkAsset digest', () {
    test('normalizes plain, prefixed, and sha256sum formats', () {
      final hash = sha256.convert(utf8.encode('fluxseek')).toString();
      expect(UpdateService.normalizeSha256(hash.toUpperCase()), hash);
      expect(UpdateService.normalizeSha256('sha256:$hash'), hash);
      expect(
        UpdateService.normalizeSha256('$hash  fluxseek-1.0.0-arm64-v8a.apk\n'),
        hash,
      );
      expect(UpdateService.normalizeSha256('not-a-hash'), isNull);
      expect(UpdateService.normalizeSha256(''), isNull);
      expect(UpdateService.normalizeSha256(null), isNull);
    });

    test('ApkAsset serializes sha256 field', () {
      final hash = sha256.convert(utf8.encode('apk')).toString();
      final asset = buildAsset(sha256: hash);
      final restored = ApkAsset.fromJson(asset.toJson());
      expect(restored.sha256, hash);
      expect(restored.name, asset.name);
    });

    test('UpdateService parses GitHub release asset digest', () async {
      final hash = sha256.convert(utf8.encode('release')).toString();
      final dio = Dio()
        ..httpClientAdapter = _SingleJsonAdapter([
          {
            'tag_name': 'v1.2.0',
            'html_url': 'https://github.com/Akuma-real/fluxseek/releases/v1.2.0',
            'body': 'notes',
            'draft': false,
            'prerelease': false,
            'assets': [
              {
                'name': 'fluxseek-1.2.0-arm64-v8a.apk',
                'browser_download_url': 'https://example.com/app.apk',
                'digest': 'sha256:$hash',
                'size': 2048,
              },
            ],
          },
        ]);
      final service = UpdateService(
        dio: dio,
        currentVersionProvider: () async => '1.0.0',
      );
      final info = await service.checkForUpdate();
      expect(info.apkAssets.single.sha256, hash);
    });
  });

  group('ApkDownloadService', () {
    test('reuses SHA256-verified cached APK without re-downloading', () async {
      final bytes = utf8.encode('valid-apk-payload');
      final digest = sha256.convert(bytes).toString();
      final cached = File('${tempDir.path}/fluxseek-1.0.0-arm64-v8a.apk');
      await cached.writeAsBytes(bytes);

      String? receivedChecksum;
      var notifyCount = 0;
      var cancelNotifyCount = 0;
      final service = ApkDownloadService(
        cacheDirProvider: () async => tempDir,
        isAndroidProvider: () => true,
        onProgressNotification: ({
          required progress,
          required title,
          required body,
          indeterminate = false,
        }) async {
          notifyCount++;
        },
        onCancelNotification: () async {
          cancelNotifyCount++;
        },
        otaExecute: (
          asset, {
          required sha256checksum,
          required usePackageInstaller,
          required confirmationNotificationText,
        }) {
          receivedChecksum = sha256checksum;
          expect(usePackageInstaller, isTrue);
          return Stream<OtaEvent>.fromIterable([
            OtaEvent(OtaStatus.DOWNLOADING, '100'),
            OtaEvent(OtaStatus.INSTALLING, ''),
            OtaEvent(OtaStatus.INSTALLATION_DONE, ''),
          ]);
        },
      );

      final asset = buildAsset(sha256: digest);
      expect(await service.findVerifiedCachedApk(asset), isNotNull);

      final events = await service.downloadAndInstall(asset).toList();
      expect(receivedChecksum, digest);
      expect(events.any((e) => e.reusedCache), isTrue);
      expect(events.any((e) => e.checksumMismatchReset), isFalse);
      expect(events.last.status, ApkDownloadStatus.completed);
      expect(await cached.exists(), isTrue);
      expect(notifyCount, 0);
      expect(cancelNotifyCount, greaterThanOrEqualTo(1));
    });

    test('deletes mismatched cached APK and re-downloads', () async {
      final expectedHash = sha256.convert(utf8.encode('good-apk')).toString();
      final corrupt = File('${tempDir.path}/fluxseek-1.0.0-arm64-v8a.apk');
      await corrupt.writeAsBytes(utf8.encode('corrupted-bytes'));

      final reportedProgress = <int>[];
      var cancelNotifyCount = 0;
      final service = ApkDownloadService(
        cacheDirProvider: () async => tempDir,
        isAndroidProvider: () => true,
        onProgressNotification: ({
          required progress,
          required title,
          required body,
          indeterminate = false,
        }) async {
          reportedProgress.add(progress);
        },
        onCancelNotification: () async {
          cancelNotifyCount++;
        },
        otaExecute: (
          asset, {
          required sha256checksum,
          required usePackageInstaller,
          required confirmationNotificationText,
        }) {
          return Stream<OtaEvent>.fromIterable([
            OtaEvent(OtaStatus.DOWNLOADING, '10'),
            OtaEvent(OtaStatus.DOWNLOADING, '10'),
            OtaEvent(OtaStatus.DOWNLOADING, '55'),
            OtaEvent(OtaStatus.DOWNLOADING, '100'),
            OtaEvent(OtaStatus.INSTALLING, ''),
            OtaEvent(OtaStatus.INSTALLATION_DONE, ''),
          ]);
        },
      );

      final events = await service
          .downloadAndInstall(buildAsset(sha256: expectedHash))
          .toList();

      expect(await corrupt.exists(), isFalse);
      expect(events.any((e) => e.checksumMismatchReset), isTrue);
      expect(events.every((e) => !e.reusedCache), isTrue);
      expect(events.last.status, ApkDownloadStatus.completed);
      expect(reportedProgress, [10, 55, 100]);
      expect(cancelNotifyCount, greaterThanOrEqualTo(1));
    });

    test('falls back to system installer on confirmation failure', () async {
      final bytes = utf8.encode('verified-apk');
      final digest = sha256.convert(bytes).toString();
      final cached = File('${tempDir.path}/fluxseek-1.0.0-arm64-v8a.apk');
      await cached.writeAsBytes(bytes);

      File? fallbackFile;
      final service = ApkDownloadService(
        cacheDirProvider: () async => tempDir,
        isAndroidProvider: () => true,
        onProgressNotification: ({
          required progress,
          required title,
          required body,
          indeterminate = false,
        }) async {},
        onCancelNotification: () async {},
        systemInstallerFallback: (file) async {
          fallbackFile = file;
          return true;
        },
        otaExecute: (
          asset, {
          required sha256checksum,
          required usePackageInstaller,
          required confirmationNotificationText,
        }) {
          return Stream<OtaEvent>.fromIterable([
            OtaEvent(OtaStatus.INSTALLING, ''),
            OtaEvent(OtaStatus.INSTALLATION_ERROR, 'Confirmation sheet blocked'),
          ]);
        },
      );

      final events = await service
          .downloadAndInstall(buildAsset(sha256: digest))
          .toList();

      expect(fallbackFile?.path, cached.path);
      expect(events.any((e) => e.fallbackUsed), isTrue);
      expect(events.last.status, ApkDownloadStatus.completed);
    });

    test('does not fall back on signature conflict error', () async {
      final bytes = utf8.encode('verified-apk');
      final digest = sha256.convert(bytes).toString();
      final cached = File('${tempDir.path}/fluxseek-1.0.0-arm64-v8a.apk');
      await cached.writeAsBytes(bytes);

      var fallbackCalled = false;
      final service = ApkDownloadService(
        cacheDirProvider: () async => tempDir,
        isAndroidProvider: () => true,
        onProgressNotification: ({
          required progress,
          required title,
          required body,
          indeterminate = false,
        }) async {},
        onCancelNotification: () async {},
        systemInstallerFallback: (file) async {
          fallbackCalled = true;
          return true;
        },
        otaExecute: (
          asset, {
          required sha256checksum,
          required usePackageInstaller,
          required confirmationNotificationText,
        }) {
          return Stream<OtaEvent>.fromIterable([
            OtaEvent(OtaStatus.INSTALLATION_ERROR, 'Signature conflict'),
          ]);
        },
      );

      final events = await service
          .downloadAndInstall(buildAsset(sha256: digest))
          .toList();

      expect(fallbackCalled, isFalse);
      expect(events.last.status, ApkDownloadStatus.error);
    });

    test('cancelDownload cancels native task and notification', () async {
      final controller = StreamController<OtaEvent>();
      final started = Completer<void>();
      var cancelCalls = 0;
      var cancelNotifyCalls = 0;

      final service = ApkDownloadService(
        cacheDirProvider: () async => tempDir,
        isAndroidProvider: () => true,
        onProgressNotification: ({
          required progress,
          required title,
          required body,
          indeterminate = false,
        }) async {},
        onCancelNotification: () async {
          cancelNotifyCalls++;
        },
        otaCancel: () async {
          cancelCalls++;
          controller.add(OtaEvent(OtaStatus.CANCELED, 'canceled'));
          await controller.close();
        },
        otaExecute: (
          asset, {
          required sha256checksum,
          required usePackageInstaller,
          required confirmationNotificationText,
        }) {
          if (!started.isCompleted) started.complete();
          return controller.stream;
        },
      );

      final futureEvents = service.downloadAndInstall(buildAsset()).toList();
      await started.future;
      controller.add(OtaEvent(OtaStatus.DOWNLOADING, '20'));
      await Future<void>.delayed(Duration.zero);
      await service.cancelDownload();

      final events = await futureEvents;
      expect(cancelCalls, 1);
      expect(cancelNotifyCalls, greaterThanOrEqualTo(1));
      expect(events.any((e) => e.status == ApkDownloadStatus.error), isFalse);
    });

    test('returns safe error on non-Android platforms', () async {
      var executeCalled = false;
      final service = ApkDownloadService(
        cacheDirProvider: () async => tempDir,
        isAndroidProvider: () => false,
        onProgressNotification: ({
          required progress,
          required title,
          required body,
          indeterminate = false,
        }) async {},
        onCancelNotification: () async {},
        otaExecute: (
          asset, {
          required sha256checksum,
          required usePackageInstaller,
          required confirmationNotificationText,
        }) {
          executeCalled = true;
          return const Stream<OtaEvent>.empty();
        },
      );

      final events = await service.downloadAndInstall(buildAsset()).toList();
      expect(executeCalled, isFalse);
      expect(events, hasLength(1));
      expect(events.single.status, ApkDownloadStatus.error);
    });
  });
}

class _SingleJsonAdapter implements HttpClientAdapter {
  _SingleJsonAdapter(this.payload);

  final List<Map<String, dynamic>> payload;

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    return ResponseBody.fromString(
      jsonEncode(payload),
      200,
      headers: {
        Headers.contentTypeHeader: [Headers.jsonContentType],
      },
    );
  }

  @override
  void close({bool force = false}) {}
}
