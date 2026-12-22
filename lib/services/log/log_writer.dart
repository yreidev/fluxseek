import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:path_provider/path_provider.dart';

import '../../utils/share_utils.dart';

/// 统一日志写入器，所有日志通过此类写入同一个 JSONL 文件。
///
/// 额外提供：
/// - 进程级 [sessionId] 标记，支持按「本次启动 / 全部保留历史」导出
/// - 敏感键与 URL 查询参数脱敏，避免导出的日志泄露 token / cookie / password
/// - 异步批量缓冲落盘（约每 2 秒 / 达到缓冲阈值 / error / 显式 flush / App 退后台）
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

  /// 最大文件大小 2MB。
  static const int _maxFileSize = 2 * 1024 * 1024;

  /// 新日志文件名。
  static const String _fileName = 'app_log.jsonl';

  /// 旧日志文件名（用于一次性迁移）。
  static const String _oldFileName = 'app_error.jsonl';

  /// 批量刷盘默认间隔与缓冲阈值。
  static const Duration defaultFlushInterval = Duration(seconds: 2);
  static const int flushThresholdCount = 20;
  static const int flushThresholdBytes = 16 * 1024;

  @visibleForTesting
  static Duration flushInterval = defaultFlushInterval;

  @visibleForTesting
  static Future<File> Function()? logFileProviderForTesting;

  static File? _cachedLogFile;
  static Future<File>? _resolvingLogFile;
  static _LogWriterLifecycleObserver? _lifecycleObserver;

  /// 初始化应用版本号并注册应用生命周期监听（应用启动时调用一次）。
  static Future<void> init() async {
    _attachLifecycleObserver();
    try {
      final pkg = await PackageInfo.fromPlatform();
      _appVersion = '${pkg.version}+${pkg.buildNumber}';
    } catch (_) {}
  }

  static void _attachLifecycleObserver() {
    if (_lifecycleObserver != null) return;
    try {
      final observer = _LogWriterLifecycleObserver();
      WidgetsBinding.instance.addObserver(observer);
      _lifecycleObserver = observer;
    } catch (_) {
      // 纯 Dart / 未初始化 WidgetsBinding 的测试环境静默忽略
    }
  }

  /// 用 Future 链串行化异步写入，避免并发冲突。
  Future<void> _writeChain = Future.value();
  final List<String> _buffer = [];
  int _bufferedBytes = 0;
  Timer? _flushTimer;
  int? _knownFileSize;

  /// 当前内存中尚未刷盘的日志条数。
  @visibleForTesting
  int get pendingEntryCount => _buffer.length;

  /// 写入一条日志条目，自动注入 appVersion、sessionId 并脱敏敏感字段。
  ///
  /// 普通日志进入内存缓冲队列批量异步落盘；error/fatal 或达到阈值时立即刷盘。
  void write(Map<String, dynamic> entry) {
    final sanitized = redactEntry(entry);
    if (_appVersion != null) {
      sanitized['appVersion'] = _appVersion;
    }
    sanitized['sessionId'] ??= sessionId;
    final line = '${jsonEncode(sanitized)}\n';

    _buffer.add(line);
    _bufferedBytes += line.length;

    final level = sanitized['level']?.toString().toLowerCase();
    final isUrgent = level == 'error' || level == 'fatal';

    if (isUrgent ||
        _buffer.length >= flushThresholdCount ||
        _bufferedBytes >= flushThresholdBytes) {
      unawaited(flush(syncToDisk: isUrgent));
    } else {
      _flushTimer ??= Timer(flushInterval, () {
        _flushTimer = null;
        unawaited(flush());
      });
    }
  }

  /// 将内存缓冲区中的所有日志条目批量异步写入磁盘。
  Future<void> flush({bool syncToDisk = false}) {
    _flushTimer?.cancel();
    _flushTimer = null;

    if (_buffer.isEmpty) {
      return _writeChain;
    }

    final batch = _buffer.join();
    _buffer.clear();
    _bufferedBytes = 0;

    _writeChain = _writeChain.then(
      (_) => _writeBatch(batch, syncToDisk: syncToDisk),
    );
    return _writeChain;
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
    await instance.flush(syncToDisk: true);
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

  /// 批量写入日志到文件（全异步，无主线程同步文件系统调用）。
  Future<void> _writeBatch(String batch, {required bool syncToDisk}) async {
    try {
      final file = await getLogFile();
      final batchBytes = utf8.encode(batch).length;
      await _truncateIfNeeded(file, incomingBytes: batchBytes);
      await file.writeAsString(batch, mode: FileMode.append, flush: syncToDisk);
      _knownFileSize = (_knownFileSize ?? 0) + batchBytes;
    } catch (_) {
      // 写入失败时静默忽略，避免日志写入导致应用崩溃
    }
  }

  /// 超过 2MB 时截断保留后半部分。
  Future<void> _truncateIfNeeded(File file, {int incomingBytes = 0}) async {
    var size = _knownFileSize;
    if (size == null) {
      if (!await file.exists()) {
        _knownFileSize = 0;
        return;
      }
      size = await file.length();
      _knownFileSize = size;
    }
    if (size + incomingBytes < _maxFileSize) return;
    if (!await file.exists()) {
      _knownFileSize = 0;
      return;
    }

    final actualSize = await file.length();
    if (actualSize < _maxFileSize) {
      _knownFileSize = actualSize;
      return;
    }

    final content = await file.readAsString();
    final lines = content.split('\n');
    final halfIndex = lines.length ~/ 2;
    final retained = lines.sublist(halfIndex).join('\n');
    await file.writeAsString(retained);
    _knownFileSize = utf8.encode(retained).length;
  }

  /// 获取日志文件（含缓存与一次性旧文件异步迁移逻辑）。
  static Future<File> getLogFile() {
    final override = logFileProviderForTesting;
    if (override != null) {
      return override();
    }
    final cached = _cachedLogFile;
    if (cached != null) {
      return Future.value(cached);
    }
    final pending = _resolvingLogFile;
    if (pending != null) {
      return pending;
    }
    final future = _resolveLogFile().then((file) {
      _cachedLogFile = file;
      return file;
    }).whenComplete(() {
      _resolvingLogFile = null;
    });
    _resolvingLogFile = future;
    return future;
  }

  static Future<File> _resolveLogFile() async {
    final dir = await getApplicationDocumentsDirectory();
    final logDir = Directory('${dir.path}/logs');
    if (!await logDir.exists()) {
      await logDir.create(recursive: true);
    }

    final newFile = File('${logDir.path}/$_fileName');
    final oldFile = File('${logDir.path}/$_oldFileName');

    final oldExists = await oldFile.exists();
    if (oldExists) {
      final newExists = await newFile.exists();
      if (!newExists) {
        await oldFile.rename(newFile.path);
      } else {
        final oldContent = await oldFile.readAsString();
        if (oldContent.trim().isNotEmpty) {
          await newFile.writeAsString(oldContent, mode: FileMode.append);
        }
        await oldFile.delete();
      }
    }

    return newFile;
  }

  /// 仅供测试重置缓存与缓冲区状态。
  @visibleForTesting
  static Future<void> resetForTesting() async {
    instance._flushTimer?.cancel();
    instance._flushTimer = null;
    instance._buffer.clear();
    instance._bufferedBytes = 0;
    await instance._writeChain;
    instance._knownFileSize = null;
    _cachedLogFile = null;
    _resolvingLogFile = null;
    flushInterval = defaultFlushInterval;
    logFileProviderForTesting = null;
  }
}

class _LogWriterLifecycleObserver with WidgetsBindingObserver {
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.inactive ||
        state == AppLifecycleState.hidden ||
        state == AppLifecycleState.detached) {
      unawaited(LogWriter.instance.flush(syncToDisk: true));
    }
  }
}
