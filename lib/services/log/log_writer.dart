import 'dart:convert';
import 'dart:io';

import 'package:package_info_plus/package_info_plus.dart';
import 'package:path_provider/path_provider.dart';

import '../../utils/share_utils.dart';

/// 统一日志写入器，所有日志通过此类写入同一个 JSONL 文件。
///
/// 额外提供：
/// - 进程级 [sessionId] 标记，支持按「本次启动 / 全部保留历史」导出
/// - 敏感键与 URL 查询参数脱敏，避免导出的日志泄露 token / cookie / password
class LogWriter {
  LogWriter._();

  static final LogWriter instance = LogWriter._();

  /// 本次进程启动的唯一标识。
  static final String sessionId =
      DateTime.now().toUtc().microsecondsSinceEpoch.toRadixString(36);

  /// 本次启动时间（UTC）。
  static final DateTime sessionStartedAt = DateTime.now().toUtc();

  /// 缓存的应用版本号，初始化后自动注入到每条日志。
  static String? _appVersion;

  static final Set<String> _sensitiveKeys = {
    'authorization',
    'cookie',
    'set-cookie',
    'token',
    'access_token',
    'refresh_token',
    'api_key',
    'apikey',
    'password',
    'secret',
    'cf_clearance',
    'x-api-key',
    'proxy-authorization',
  };

  /// 初始化应用版本号（应用启动时调用一次）。
  static Future<void> init() async {
    try {
      final pkg = await PackageInfo.fromPlatform();
      _appVersion = '${pkg.version}+${pkg.buildNumber}';
    } catch (_) {}
  }

  /// 最大文件大小 2MB。
  static const int _maxFileSize = 2 * 1024 * 1024;

  /// 新日志文件名。
  static const String _fileName = 'app_log.jsonl';

  /// 旧日志文件名（用于一次性迁移）。
  static const String _oldFileName = 'app_error.jsonl';

  /// 用 Future 链串行化写入，避免并发冲突。
  Future<void> _writeChain = Future.value();

  /// 写入一条日志条目，自动注入 appVersion、sessionId 并脱敏敏感字段。
  void write(Map<String, dynamic> entry) {
    final sanitized = redactEntry(entry);
    if (_appVersion != null) {
      sanitized['appVersion'] = _appVersion;
    }
    sanitized['sessionId'] ??= sessionId;
    final line = '${jsonEncode(sanitized)}\n';
    _writeChain = _writeChain.then((_) => _writeLine(line));
  }

  /// 递归脱敏敏感键与 URL 查询参数。
  static Map<String, dynamic> redactEntry(Map<String, dynamic> entry) {
    return entry.map((key, value) {
      final lower = key.toLowerCase();
      if (_sensitiveKeys.contains(lower)) {
        return MapEntry(key, '***');
      }
      if (value is String && (lower == 'url' || value.startsWith('http'))) {
        return MapEntry(key, redactUrl(value));
      }
      if (value is Map<String, dynamic>) {
        return MapEntry(key, redactEntry(value));
      }
      return MapEntry(key, value);
    });
  }

  /// 对 URL 中可能携带的敏感查询参数进行脱敏。
  static String redactUrl(String rawUrl) {
    final uri = Uri.tryParse(rawUrl);
    if (uri == null || uri.queryParameters.isEmpty) return rawUrl;
    var changed = false;
    final masked = <String, String>{};
    for (final entry in uri.queryParameters.entries) {
      if (_sensitiveKeys.contains(entry.key.toLowerCase())) {
        masked[entry.key] = '***';
        changed = true;
      } else {
        masked[entry.key] = entry.value;
      }
    }
    if (!changed) return rawUrl;
    return uri.replace(queryParameters: masked).toString();
  }

  /// 将日志按范围导出到 `tempDir/outbox/` 下，返回生成的文件路径。
  ///
  /// [fullHistory] 为 `false` 时仅导出本次进程启动后的条目。
  static Future<String> exportToOutbox({
    required bool fullHistory,
    String headerContent = '',
  }) async {
    final file = await getLogFile();
    final buf = StringBuffer();
    if (headerContent.isNotEmpty) {
      buf.write(headerContent);
    }

    if (await file.exists()) {
      final content = await file.readAsString();
      for (final line in content.split('\n')) {
        if (line.trim().isEmpty) continue;
        if (fullHistory) {
          buf.writeln(line);
          continue;
        }
        try {
          final parsed = jsonDecode(line);
          if (parsed is Map<String, dynamic>) {
            final rowSession = parsed['sessionId']?.toString();
            final rowTime = DateTime.tryParse(
              parsed['timestamp']?.toString() ?? '',
            )?.toUtc();
            final sameSession = rowSession == sessionId;
            final afterStart =
                rowSession == null &&
                rowTime != null &&
                !rowTime.isBefore(sessionStartedAt);
            if (sameSession || afterStart) {
              buf.writeln(line);
            }
          }
        } catch (_) {}
      }
    }

    final suffix = fullHistory ? 'full' : 'session';
    final outFile = await ShareUtils.createOutboxFile(
      'fluxseek_logs_${suffix}_${DateTime.now().millisecondsSinceEpoch}.jsonl',
    );
    await outFile.writeAsString(buf.toString(), flush: true);
    return outFile.path;
  }

  /// 写入一行日志到文件。
  Future<void> _writeLine(String line) async {
    try {
      final file = await getLogFile();
      await _truncateIfNeeded(file);
      await file.writeAsString(line, mode: FileMode.append, flush: true);
    } catch (_) {
      // 写入失败时静默忽略，避免日志写入导致应用崩溃
    }
  }

  /// 超过 2MB 时截断保留后半部分。
  Future<void> _truncateIfNeeded(File file) async {
    if (!file.existsSync()) return;
    final size = await file.length();
    if (size < _maxFileSize) return;

    final content = await file.readAsString();
    final lines = content.split('\n');
    final halfIndex = lines.length ~/ 2;
    final retained = lines.sublist(halfIndex).join('\n');
    await file.writeAsString(retained);
  }

  /// 获取日志文件，包含旧文件迁移逻辑。
  static Future<File> getLogFile() async {
    final dir = await getApplicationDocumentsDirectory();
    final logDir = Directory('${dir.path}/logs');
    if (!logDir.existsSync()) {
      await logDir.create(recursive: true);
    }

    final newFile = File('${logDir.path}/$_fileName');
    final oldFile = File('${logDir.path}/$_oldFileName');

    if (oldFile.existsSync() && !newFile.existsSync()) {
      await oldFile.rename(newFile.path);
    } else if (oldFile.existsSync() && newFile.existsSync()) {
      final oldContent = await oldFile.readAsString();
      if (oldContent.trim().isNotEmpty) {
        await newFile.writeAsString(oldContent, mode: FileMode.append);
      }
      await oldFile.delete();
    }

    return newFile;
  }
}
