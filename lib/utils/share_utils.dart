import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';

import '../constants.dart';
import '../l10n/s.dart';
import '../services/toast_service.dart';
import 'platform_utils.dart';

/// 分享与文件导出工具类。
///
/// 职责拆分：
/// - [createOutboxFile]：统一将中转文件写入 `tempDir/outbox/` 并自动清理超过 1 天的过期文件。
/// - [saveFile]：仅保存到本地（备份、日志保存等敏感场景禁止弹出系统分享面板）。
/// - [saveAsFile]：弹出系统“另存为”选择器。
/// - [shareFile]：调用系统分享面板。
/// - [shareOrSaveFile]：保留向后兼容（桌面端走另存为，移动端走系统分享）。
class ShareUtils {
  /// 中转目录名（位于系统临时目录下）。
  static const String outboxDirName = 'outbox';

  /// 中转文件默认保留时长（1 天）。
  static const Duration outboxTtl = Duration(days: 1);

  /// 构建分享链接
  ///
  /// [path] 路径部分，如 `/post-123-1` 或 `/space/456`
  /// [username] 当前用户名
  /// [anonymousShare] 是否匿名分享（不附带用户标识）
  static String buildShareUrl({
    required String path,
    String? username,
    required bool anonymousShare,
  }) {
    final base = '${AppConstants.baseUrl}$path';
    if (anonymousShare || username == null || username.isEmpty) {
      return base;
    }
    return '$base?u=$username';
  }

  static int topicPageForPostNumber(int postNumber) {
    if (postNumber <= 1) return 1;
    return ((postNumber - 1) ~/ 10) + 1;
  }

  static String topicPath(int topicId, {int postNumber = 1}) {
    return '/post-$topicId-${topicPageForPostNumber(postNumber)}';
  }

  static String topicUrl(int topicId, {int postNumber = 1}) {
    return '${AppConstants.baseUrl}${topicPath(topicId, postNumber: postNumber)}';
  }

  /// 是否支持直接保存到公用下载目录（桌面端或 Android）。
  static bool canSaveToPublicDownloads() {
    if (kIsWeb) return false;
    return PlatformUtils.isDesktop || Platform.isAndroid;
  }

  /// 是否需要独立展示“另存为”动作（桌面端 [saveFile] 已弹出保存对话框，无需重复）。
  static bool supportsSeparateSaveAs() {
    if (kIsWeb) return false;
    return !PlatformUtils.isDesktop;
  }

  /// 在 `tempDir/outbox/` 下创建中转文件，并在创建前自动清理超过 [ttl] 的过期文件。
  static Future<File> createOutboxFile(
    String fileName, {
    Directory? baseTempDir,
    Duration ttl = outboxTtl,
    DateTime? now,
  }) async {
    final tempRoot = baseTempDir ?? await getTemporaryDirectory();
    final outboxDir = Directory(p.join(tempRoot.path, outboxDirName));
    if (!await outboxDir.exists()) {
      await outboxDir.create(recursive: true);
    }
    await pruneOutboxDirectory(outboxDir, ttl: ttl, now: now);

    final safeName = _sanitizeOutboxFileName(fileName);
    return File(p.join(outboxDir.path, safeName));
  }

  /// 清理 [outboxDir] 中修改时间超过 [ttl] 的过期文件，返回实际删除数量。
  static Future<int> pruneOutboxDirectory(
    Directory outboxDir, {
    Duration ttl = outboxTtl,
    DateTime? now,
  }) async {
    if (!await outboxDir.exists()) return 0;
    final currentTime = now ?? DateTime.now();
    var removed = 0;

    await for (final entity in outboxDir.list(followLinks: false)) {
      try {
        final stat = await entity.stat();
        if (currentTime.difference(stat.modified) > ttl) {
          await entity.delete(recursive: entity is Directory);
          removed++;
        }
      } catch (e) {
        debugPrint('[ShareUtils] prune outbox entry failed: $e');
      }
    }
    return removed;
  }

  static String _sanitizeOutboxFileName(String raw) {
    final base = p.basename(raw.trim());
    if (base.isEmpty || base == '.' || base == '..') {
      return 'export_${DateTime.now().millisecondsSinceEpoch}';
    }
    return base.replaceAll(RegExp(r'[<>:"/\\|?*]'), '_');
  }

  /// 仅保存文件到本地（绝不弹出系统分享面板）。
  ///
  /// - 桌面端：调用系统保存对话框（[saveAsFile]）。
  /// - Android：优先写入公用 Download 目录，不可用时回退 [saveAsFile]。
  /// - iOS / 其他：调用 [saveAsFile]。
  ///
  /// 返回保存后的路径/URI；用户取消或失败时返回 null。
  static Future<String?> saveFile(
    XFile file, {
    String? fileName,
  }) async {
    final targetName = _sanitizeOutboxFileName(
      fileName ?? p.basename(file.path),
    );
    if (PlatformUtils.isDesktop) {
      return saveAsFile(file, fileName: targetName);
    }

    if (Platform.isAndroid) {
      try {
        final downloadsDir = await _resolveAndroidPublicDownloadsDir();
        if (downloadsDir != null) {
          final target = await _uniqueFileInDir(downloadsDir, targetName);
          final bytes = await File(file.path).readAsBytes();
          await target.writeAsBytes(bytes, flush: true);
          ToastService.show(S.current.share_fileSaved);
          return target.path;
        }
      } catch (e) {
        debugPrint('[ShareUtils] direct Android save failed, fallback: $e');
      }
    }

    return saveAsFile(file, fileName: targetName);
  }

  /// 弹出系统“另存为”对话框，返回保存后的路径/URI（取消或失败返回 null）。
  static Future<String?> saveAsFile(
    XFile file, {
    String? fileName,
  }) async {
    final resolvedName = _sanitizeOutboxFileName(
      fileName ?? p.basename(file.path),
    );
    final ext = p.extension(resolvedName).replaceFirst('.', '');
    final extensions = ext.isNotEmpty ? [ext] : null;

    try {
      final bytes = await File(file.path).readAsBytes();
      final savedUri = await FilePicker.saveFile(
        dialogTitle: S.current.share_selectSaveLocation,
        fileName: resolvedName,
        bytes: bytes,
        darwinOptions: DarwinOptions(saveExtensions: extensions),
        windowsOptions: WindowsOptions(saveExtensions: extensions),
        linuxOptions: LinuxOptions(saveExtensions: extensions),
      );

      if (savedUri == null) return null;
      ToastService.show(S.current.share_fileSaved);
      return savedUri.scheme == 'file'
          ? savedUri.toFilePath()
          : savedUri.toString();
    } catch (e) {
      debugPrint('[ShareUtils] saveAsFile failed: $e');
      ToastService.showError(S.current.share_saveFailed);
      return null;
    }
  }

  /// 弹出系统分享面板。
  static Future<void> shareFile(XFile file, {String? subject}) async {
    await SharePlus.instance.share(
      ShareParams(files: [file], subject: subject),
    );
  }

  /// 分享或保存文件（保留旧版兼容语义）。
  ///
  /// 桌面端弹出“另存为”对话框，移动端使用系统分享面板。
  static Future<void> shareOrSaveFile(XFile file, {String? subject}) async {
    if (PlatformUtils.isDesktop) {
      await saveAsFile(file);
    } else {
      await shareFile(file, subject: subject);
    }
  }

  static Future<Directory?> _resolveAndroidPublicDownloadsDir() async {
    final publicDir = Directory('/storage/emulated/0/Download');
    try {
      if (await publicDir.exists()) {
        return publicDir;
      }
    } catch (_) {}
    try {
      final fallback = await getDownloadsDirectory();
      if (fallback != null) {
        if (!await fallback.exists()) {
          await fallback.create(recursive: true);
        }
        return fallback;
      }
    } catch (_) {}
    return null;
  }

  static Future<File> _uniqueFileInDir(Directory dir, String fileName) async {
    final candidate = File(p.join(dir.path, fileName));
    if (!await candidate.exists()) return candidate;
    final stem = p.basenameWithoutExtension(fileName);
    final ext = p.extension(fileName);
    for (var i = 1; i < 1000; i++) {
      final next = File(p.join(dir.path, '${stem}_$i$ext'));
      if (!await next.exists()) return next;
    }
    return File(
      p.join(dir.path, '${stem}_${DateTime.now().millisecondsSinceEpoch}$ext'),
    );
  }
}
