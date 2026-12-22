import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;

/// 字体完整性校验与归档解包工具。
class FontArchive {
  FontArchive._();

  /// 计算文件 SHA-256 十六进制摘要（小写）。
  static Future<String> sha256Hex(File file) async {
    final bytes = await file.readAsBytes();
    return sha256BytesHex(bytes);
  }

  /// 计算字节数组 SHA-256 十六进制摘要（小写）。
  static String sha256BytesHex(List<int> bytes) {
    return sha256.convert(bytes).toString().toLowerCase();
  }

  /// 计算字节数组 npm SRI 格式 `sha512-<base64>`。
  static String sha512Sri(List<int> bytes) {
    final digest = sha512.convert(bytes);
    return 'sha512-${base64Encode(digest.bytes)}';
  }

  /// 校验 SHA-256 摘要；[expected] 为空时直接返回 true。
  static bool verifySha256(List<int> bytes, String? expected) {
    final normalized = expected?.trim().toLowerCase() ?? '';
    if (normalized.isEmpty) return true;
    return sha256BytesHex(bytes) == normalized;
  }

  /// 校验 npm SRI `sha512-<base64>` 或 `sha256-<base64>` 完整性；[integrity] 为空时返回 true。
  static bool verifySri(List<int> bytes, String? integrity) {
    final raw = integrity?.trim() ?? '';
    if (raw.isEmpty) return true;
    if (raw.startsWith('sha512-')) {
      final expected = raw.substring('sha512-'.length);
      final actual = base64Encode(sha512.convert(bytes).bytes);
      return actual == expected;
    }
    if (raw.startsWith('sha256-')) {
      final expected = raw.substring('sha256-'.length);
      final actual = base64Encode(sha256.convert(bytes).bytes);
      return actual == expected;
    }
    return false;
  }

  /// 从 npm tarball（`.tgz` / `.tar.gz`）中安全提取目标字体文件。
  ///
  /// [targetRelativePath] 例如 `LXGWWenKai-Regular.ttf` 或
  /// `distr/variable_ttf/FiraCode-VF.ttf`（会自动兼容 npm `package/` 前缀）。
  /// 解包前会拒绝任何包含 `..` 的路径遍历条目。
  static Future<File> extractFontFromTarball({
    required File tarballFile,
    required String targetRelativePath,
    required File outputFile,
    String? expectedTarballIntegrity,
    String? expectedFontSha256,
  }) async {
    final tgzBytes = await tarballFile.readAsBytes();
    if (!verifySri(tgzBytes, expectedTarballIntegrity)) {
      throw const FormatException('Font tarball SRI integrity mismatch');
    }

    final tarBytes = GZipDecoder().decodeBytes(tgzBytes);
    final archive = TarDecoder().decodeBytes(tarBytes);

    final normalizedTarget = _normalizeArchivePath(targetRelativePath);
    final packageTarget = 'package/$normalizedTarget';
    final targetBase = p.posix.basename(normalizedTarget).toLowerCase();

    ArchiveFile? matched;
    for (final entry in archive.files) {
      if (!entry.isFile) continue;
      final name = _normalizeArchivePath(entry.name);
      if (name == packageTarget || name == normalizedTarget) {
        matched = entry;
        break;
      }
      if (matched == null && p.posix.basename(name).toLowerCase() == targetBase) {
        matched = entry;
      }
    }

    if (matched == null) {
      throw FormatException(
        'Target font file not found in tarball: $targetRelativePath',
      );
    }

    final fontBytes = matched.content;
    if (!verifySha256(fontBytes, expectedFontSha256)) {
      throw const FormatException('Extracted font SHA-256 mismatch');
    }

    await outputFile.parent.create(recursive: true);
    final tmp = File('${outputFile.path}.part');
    await tmp.writeAsBytes(fontBytes, flush: true);
    return tmp.rename(outputFile.path);
  }

  static String _normalizeArchivePath(String raw) {
    final normalized = p.posix.normalize(raw.replaceAll('\\', '/'));
    if (normalized.startsWith('/') ||
        normalized == '..' ||
        normalized.startsWith('../')) {
      throw FormatException('Unsafe archive path: $raw');
    }
    return normalized.replaceFirst(RegExp(r'^\./'), '');
  }
}
