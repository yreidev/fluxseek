import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:device_info_plus/device_info_plus.dart';
import 'package:flutter/foundation.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../constants.dart';
import '../network/adapters/cronet_fallback_service.dart';
import '../network/proxy/proxy_settings_service.dart';
import '../../l10n/s.dart';
import 'log_writer.dart';

/// 日志文件管理工具
class LoggerUtils {
  LoggerUtils._();

  /// 过期天数
  static const int _expireDays = 14;

  /// 获取日志文件
  static Future<File> getLogFile() => LogWriter.getLogFile();

  /// 生成带设备/APP 头信息的分享文件，返回临时文件路径
  static Future<String> getShareFilePath() async {
    final header = await _buildShareHeader();
    final logFile = await getLogFile();
    final logContent = logFile.existsSync() ? await logFile.readAsString() : '';

    final dir = logFile.parent;
    final shareFile = File('${dir.path}/app_log_share.jsonl');
    await shareFile.writeAsString('$header$logContent');
    return shareFile.path;
  }

  /// 获取人类可读的设备和应用信息文本（用于复制）
  static Future<String> getDeviceInfoText() async {
    final buf = StringBuffer();

    try {
      final pkg = await PackageInfo.fromPlatform();
      buf.writeln('应用: ${pkg.appName}');
      buf.writeln('版本: ${pkg.version} (${pkg.buildNumber})');
      buf.writeln('包名: ${pkg.packageName}');
    } catch (_) {}

    try {
      final deviceInfo = DeviceInfoPlugin();
      if (Platform.isAndroid) {
        final info = await deviceInfo.androidInfo;
        buf.writeln(
          '平台: Android ${info.version.release} (SDK ${info.version.sdkInt})',
        );
        buf.writeln('设备: ${info.brand} ${info.model}');
      } else if (Platform.isIOS) {
        final info = await deviceInfo.iosInfo;
        buf.writeln('平台: iOS ${info.systemVersion}');
        buf.writeln('设备: ${info.utsname.machine}');
      } else if (Platform.isMacOS) {
        final info = await deviceInfo.macOsInfo;
        buf.writeln(
          '平台: macOS ${info.majorVersion}.${info.minorVersion}.${info.patchVersion}',
        );
        buf.writeln('设备: ${info.model} (${info.arch})');
      } else if (Platform.isLinux) {
        final info = await deviceInfo.linuxInfo;
        buf.writeln('平台: ${info.prettyName}');
      } else if (Platform.isWindows) {
        final info = await deviceInfo.windowsInfo;
        buf.writeln('平台: Windows (${info.buildNumber})');
        buf.writeln('设备: ${info.computerName}');
      }
    } catch (_) {}

    // WebView 版本
    final webViewVersion = _parseWebViewVersion();
    if (webViewVersion != null) {
      buf.writeln('WebView: $webViewVersion');
    }

    // 网络配置信息
    final networkConfig = _getNetworkConfigLines();
    for (final line in networkConfig) {
      buf.writeln(line);
    }

    return buf.toString().trimRight();
  }

  /// 构建分享文件头部的设备和应用信息（JSONL 格式）
  static Future<String> _buildShareHeader() async {
    final buf = StringBuffer();

    try {
      final pkg = await PackageInfo.fromPlatform();
      buf.writeln(
        jsonEncode({
          '_header': 'app_info',
          'appName': pkg.appName,
          'version': pkg.version,
          'buildNumber': pkg.buildNumber,
          'packageName': pkg.packageName,
        }),
      );
    } catch (_) {}

    try {
      final deviceInfo = DeviceInfoPlugin();
      Map<String, dynamic> device;
      if (Platform.isAndroid) {
        final info = await deviceInfo.androidInfo;
        device = {
          '_header': 'device_info',
          'platform': 'Android',
          'brand': info.brand,
          'model': info.model,
          'sdkInt': info.version.sdkInt,
          'release': info.version.release,
        };
      } else if (Platform.isIOS) {
        final info = await deviceInfo.iosInfo;
        device = {
          '_header': 'device_info',
          'platform': 'iOS',
          'model': info.utsname.machine,
          'systemVersion': info.systemVersion,
        };
      } else if (Platform.isMacOS) {
        final info = await deviceInfo.macOsInfo;
        device = {
          '_header': 'device_info',
          'platform': 'macOS',
          'model': info.model,
          'osVersion':
              '${info.majorVersion}.${info.minorVersion}.${info.patchVersion}',
          'arch': info.arch,
        };
      } else if (Platform.isLinux) {
        final info = await deviceInfo.linuxInfo;
        device = {
          '_header': 'device_info',
          'platform': 'Linux',
          'prettyName': info.prettyName,
        };
      } else if (Platform.isWindows) {
        final info = await deviceInfo.windowsInfo;
        device = {
          '_header': 'device_info',
          'platform': 'Windows',
          'computerName': info.computerName,
          'buildNumber': info.buildNumber,
        };
      } else {
        device = {
          '_header': 'device_info',
          'platform': Platform.operatingSystem,
        };
      }

      // User-Agent
      device['userAgent'] = AppConstants.userAgent;

      // WebView 版本
      final webViewVersion = _parseWebViewVersion();
      if (webViewVersion != null) {
        device['webViewVersion'] = webViewVersion;
      }

      // 网络配置信息
      device.addAll(_getNetworkConfigMap());

      buf.writeln(jsonEncode(device));
    } catch (_) {}

    return buf.toString();
  }

  /// 从缓存的 User-Agent 中解析 WebView/浏览器引擎版本
  static String? _parseWebViewVersion() {
    final ua = AppConstants.userAgent;
    // Chrome/xxx.x.x.x（Android WebView 和桌面端）
    final chromeMatch = RegExp(r'Chrome/([\d.]+)').firstMatch(ua);
    if (chromeMatch != null) return 'Chrome/${chromeMatch.group(1)}';
    // Safari/xxx（iOS WKWebView）
    final safariMatch = RegExp(r'Version/([\d.]+).*Safari').firstMatch(ua);
    if (safariMatch != null) return 'Safari/${safariMatch.group(1)}';
    return null;
  }

  /// 获取网络配置的可读文本行（用于复制设备信息）
  static List<String> _getNetworkConfigLines() {
    final lines = <String>[];

    // 适配器
    final cronet = CronetFallbackService.instance;
    lines.add('适配器: ${cronet.hasFallenBack ? 'Dart IO' : 'Cronet'}');

    // DOH 已移除
    lines.add(S.current.deviceInfo_dohOff);

    // HTTP 代理
    final proxy = ProxySettingsService.instance.current;
    if (proxy.isValid) {
      lines.add('代理: ${proxy.host}:${proxy.port}');
    } else {
      lines.add(S.current.deviceInfo_proxyOff);
    }

    return lines;
  }

  /// 获取网络配置的 Map（用于分享日志头）
  static Map<String, dynamic> _getNetworkConfigMap() {
    final map = <String, dynamic>{};

    final cronet = CronetFallbackService.instance;
    map['adapter'] = cronet.hasFallenBack ? 'Dart IO' : 'Cronet';

    // DOH 已移除
    map['dohEnabled'] = false;

    final proxy = ProxySettingsService.instance.current;
    map['proxyEnabled'] = proxy.isValid;
    if (proxy.isValid) {
      map['proxyHost'] = '${proxy.host}:${proxy.port}';
    }

    return map;
  }

  /// 读取并解析 JSONL，逆序返回（最新在前）
  /// 对旧格式条目（无 level/type 字段）默认当作 error + general
  static Future<List<Map<String, dynamic>>> readLogEntries() async {
    final file = await getLogFile();
    if (!file.existsSync()) return [];

    final content = await file.readAsString();
    if (content.trim().isEmpty) return [];

    final lines = content.trim().split('\n');
    final entries = <Map<String, dynamic>>[];

    for (final line in lines) {
      if (line.trim().isEmpty) continue;
      try {
        final json = jsonDecode(line) as Map<String, dynamic>;
        // 兼容旧格式
        json['level'] ??= 'error';
        json['type'] ??= 'general';
        // 旧格式的 message 在 customParameters.message 中
        if (json['message'] == null) {
          final customParams =
              json['customParameters'] as Map<String, dynamic>?;
          json['message'] =
              customParams?['message']?.toString() ?? json['error']?.toString();
          // 同时提升 tag
          json['tag'] ??= customParams?['tag']?.toString();
        }
        entries.add(json);
      } catch (_) {
        // 跳过无法解析的行
      }
    }

    return entries.reversed.toList();
  }

  /// 读取原始文本（用于复制/分享）
  static Future<String> readLogContent() async {
    final file = await getLogFile();
    if (!file.existsSync()) return '';
    return file.readAsString();
  }

  /// 每日去重标记键：同一天内避免重复解析/重写日志文件
  @visibleForTesting
  static const String lastCleanedDateKey = 'app_log_last_cleaned_date';

  /// 小于该阈值的日志文件跳过后台 Isolate 清理（默认 16 KiB）
  static const int _minCleanSizeBytes = 16 * 1024;

  /// 清理 14 天前的过期条目。
  ///
  /// - 同一自然日已清理过时直接跳过（除非 [force] 为 `true`）
  /// - 文件不存在或体积过小（`< minBytesThreshold`）时跳过 Isolate 派生
  /// - 实际 JSONL 逐行解码与过期过滤全部卸载到 `Isolate.run`，避免阻塞主 Isolate
  static Future<void> cleanExpiredLogs({
    SharedPreferences? prefs,
    File? logFile,
    bool force = false,
    int minBytesThreshold = _minCleanSizeBytes,
  }) async {
    SharedPreferences? resolvedPrefs = prefs;
    if (resolvedPrefs == null) {
      try {
        resolvedPrefs = await SharedPreferences.getInstance();
      } catch (_) {}
    }

    final now = DateTime.now();
    final today = _formatDate(now);
    if (!force && resolvedPrefs?.getString(lastCleanedDateKey) == today) {
      return;
    }

    final file = logFile ?? await getLogFile();
    if (!await file.exists()) {
      await _recordCleanedDate(resolvedPrefs, today);
      return;
    }

    final fileSize = await file.length();
    if (fileSize == 0 || (!force && fileSize < minBytesThreshold)) {
      await _recordCleanedDate(resolvedPrefs, today);
      return;
    }

    final filePath = file.path;
    final nowMillis = now.millisecondsSinceEpoch;
    final result = await Isolate.run(
      () => _filterExpiredLogFile(filePath, nowMillis, _expireDays),
    );

    if (result != null && result.changed) {
      String tail = '';
      try {
        final currentLength = await file.length();
        if (currentLength > result.originalByteLength) {
          final raf = await file.open();
          try {
            await raf.setPosition(result.originalByteLength);
            final tailBytes = await raf.read(
              currentLength - result.originalByteLength,
            );
            tail = utf8.decode(tailBytes, allowMalformed: true);
          } finally {
            await raf.close();
          }
        }
      } catch (_) {}

      await file.writeAsString('${result.output}$tail');
    }

    await _recordCleanedDate(resolvedPrefs, today);
  }

  static String _formatDate(DateTime dt) {
    final month = dt.month.toString().padLeft(2, '0');
    final day = dt.day.toString().padLeft(2, '0');
    return '${dt.year}-$month-$day';
  }

  static Future<void> _recordCleanedDate(
    SharedPreferences? prefs,
    String date,
  ) async {
    try {
      await prefs?.setString(lastCleanedDateKey, date);
    } catch (_) {}
  }

  static _CleanLogResult? _filterExpiredLogFile(
    String path,
    int nowMillis,
    int expireDays,
  ) {
    final file = File(path);
    if (!file.existsSync()) return null;
    final bytes = file.readAsBytesSync();
    if (bytes.isEmpty) return null;

    final content = utf8.decode(bytes, allowMalformed: true);
    if (content.trim().isEmpty) return null;

    final lines = content.split('\n');
    final now = DateTime.fromMillisecondsSinceEpoch(nowMillis);
    final retained = <String>[];
    var droppedAny = false;

    for (final rawLine in lines) {
      final line = rawLine.trim();
      if (line.isEmpty) continue;
      try {
        final json = jsonDecode(line);
        if (json is Map<String, dynamic>) {
          final timestamp = json['timestamp'] as String?;
          if (timestamp != null) {
            final time = DateTime.tryParse(timestamp);
            if (time != null && now.difference(time).inDays < expireDays) {
              retained.add(line);
              continue;
            }
          }
        }
      } catch (_) {
        // 无法解析的行也丢弃
      }
      droppedAny = true;
    }

    if (!droppedAny) {
      return _CleanLogResult(
        changed: false,
        output: '',
        originalByteLength: bytes.length,
      );
    }

    final output = retained.isEmpty ? '' : '${retained.join('\n')}\n';
    return _CleanLogResult(
      changed: true,
      output: output,
      originalByteLength: bytes.length,
    );
  }

  /// 清空日志
  static Future<void> clearLogs() async {
    final file = await getLogFile();
    if (file.existsSync()) {
      await file.writeAsString('');
    }
  }
}

class _CleanLogResult {
  const _CleanLogResult({
    required this.changed,
    required this.output,
    required this.originalByteLength,
  });

  final bool changed;
  final String output;
  final int originalByteLength;
}
