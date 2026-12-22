import 'dart:async';
import 'dart:convert';
import 'dart:io' as io;

import 'package:enhanced_cookie_jar/enhanced_cookie_jar.dart';
import 'package:flutter/foundation.dart';

import '../../../constants.dart';
import 'cookie_jar_service.dart';
import 'cookie_logger.dart';
import 'strategy/platform_cookie_strategy.dart';

/// Dio 收到的原始 Set-Cookie 头持久化队列。
///
/// 打开 WebView 前调用 [flushToWebView] 将队列中的原始头写入 WebView cookie store。
/// 队列持久化到磁盘，杀进程重启后不丢失。
/// 普通 Cookie 合并防抖异步落盘，避免每次请求阻塞磁盘 fsync；
/// 认证/风控关键 Cookie 仍在同一微任务周期合并后立即落盘。
class RawSetCookieQueue {
  RawSetCookieQueue._internal();

  static final RawSetCookieQueue instance = RawSetCookieQueue._internal();

  static const Duration _saveDebounceDuration = Duration(milliseconds: 500);

  String? _filePath;
  List<Map<String, String>>? _cache;
  bool _dirEnsured = false;
  Timer? _saveTimer;
  Completer<void>? _pendingPromptFlush;
  Future<void> _saveChain = Future.value();
  int _mutationGeneration = 0;

  /// 初始化队列存储路径（在 CookieJarService.initialize 中调用）
  Future<void> initialize(String appDocDir) async {
    _filePath = '$appDocDir/.cookies/pending_set_cookies.json';
    _dirEnsured = false;
    // 预加载缓存
    await _load();
  }

  bool get isInitialized => _filePath != null;

  /// 队列变更代际号（供 WebViewHttpAdapter 判断是否跳过冗余同步）。
  int get mutationGeneration => _mutationGeneration;

  /// 内存中是否存在待写入 WebView 的原始 Set-Cookie 条目。
  bool get hasPendingEntries => _cache != null && _cache!.isNotEmpty;

  /// Dio 收到 Set-Cookie 时入队并合并/防抖持久化
  Future<void> enqueue(String url, String rawHeader) async {
    if (_filePath == null) return;

    final queue = await _load();
    queue.add({'url': url, 'raw': rawHeader});
    final normalizedQueue = _dedupeQueue(queue);
    _cache = normalizedQueue;
    _mutationGeneration++;

    final name = _extractCookieName(rawHeader);
    CookieLogger.enqueue(
      name: name,
      url: url,
      queueSize: normalizedQueue.length,
    );

    if (CookieJarService.isCriticalCookie(name)) {
      await _schedulePromptSave();
    } else {
      _scheduleDebouncedSave();
    }
  }

  /// 立即刷盘所有待防抖持久化的队列变更。
  Future<void> flushPersistence() async {
    _saveTimer?.cancel();
    _saveTimer = null;
    final snapshot = _cloneQueue(_cache ?? const []);
    await _enqueueDiskWrite(snapshot);
  }

  /// 打开 WebView 前调用，将队列中的原始 Set-Cookie 头写入 WebView。
  ///
  /// [allowJarFallback] 为 `false` 时，队列为空则直接返回 `0`，
  /// 供已验证 Cookie 未变更的调用方跳过重复的全量 MethodChannel 推送。
  /// 返回成功写入的条数。
  Future<int> flushToWebView({bool allowJarFallback = true}) async {
    var queue = await _load();
    final normalizedQueue = _dedupeQueue(queue);
    if (normalizedQueue.length != queue.length) {
      queue = normalizedQueue;
      _cache = queue;
      _mutationGeneration++;
      _scheduleDebouncedSave();
    } else {
      queue = normalizedQueue;
    }
    if (queue.isEmpty) {
      if (!allowJarFallback) return 0;
      // 队列空（冷启动或长时间无请求），从 jar 的 rawSetCookie 字段兜底
      return _flushFromJar();
    }

    final entries = queue
        .where(
          (e) => (e['url'] ?? '').isNotEmpty && (e['raw'] ?? '').isNotEmpty,
        )
        .map((e) => (e['url']!, e['raw']!))
        .toList();

    final strategy = PlatformCookieStrategy.create();
    final written = await strategy.writeRawCookiesToWebView(entries);

    // 保留写入失败的（写入数 < 队列数时有残留）
    if (written >= entries.length) {
      _cache = [];
      _mutationGeneration++;
      _scheduleDebouncedSave();
    }

    CookieLogger.flush(queued: queue.length, written: written);
    return written;
  }

  /// 清空队列（退出登录时调用）
  Future<void> clear() async {
    _cache = [];
    _mutationGeneration++;
    _saveTimer?.cancel();
    _saveTimer = null;
    await _enqueueDiskWrite(const []);
  }

  /// 清空指定名称的待写入项，避免删除后又被旧队列回灌。
  Future<void> clearCookieNames(Iterable<String> names) async {
    final normalizedNames = names
        .map((name) => name.trim().toLowerCase())
        .where((name) => name.isNotEmpty)
        .toSet();
    if (normalizedNames.isEmpty) return;

    final queue = await _load();
    final filtered = queue
        .where((entry) {
          final raw = entry['raw'] ?? '';
          final cookieName = _extractCookieName(raw).trim().toLowerCase();
          return !normalizedNames.contains(cookieName);
        })
        .toList(growable: true);

    if (filtered.length != queue.length) {
      _cache = filtered;
      _mutationGeneration++;
      _saveTimer?.cancel();
      _saveTimer = null;
      await _enqueueDiskWrite(_cloneQueue(filtered));
    }
  }

  // ---------------------------------------------------------------------------
  // 私有方法
  // ---------------------------------------------------------------------------

  void _scheduleDebouncedSave() {
    if (_filePath == null) return;
    _saveTimer?.cancel();
    _saveTimer = Timer(_saveDebounceDuration, () {
      _saveTimer = null;
      final snapshot = _cloneQueue(_cache ?? const []);
      unawaited(_enqueueDiskWrite(snapshot));
    });
  }

  /// 认证/风控关键 Cookie 在同一微任务内合并后立即落盘，既不丢失也不并发竞态写盘。
  Future<void> _schedulePromptSave() {
    _saveTimer?.cancel();
    _saveTimer = null;

    final pending = _pendingPromptFlush;
    if (pending != null) {
      return pending.future;
    }

    final completer = Completer<void>();
    _pendingPromptFlush = completer;
    scheduleMicrotask(() async {
      if (identical(_pendingPromptFlush, completer)) {
        _pendingPromptFlush = null;
      }
      try {
        final snapshot = _cloneQueue(_cache ?? const []);
        await _enqueueDiskWrite(snapshot);
      } finally {
        if (!completer.isCompleted) {
          completer.complete();
        }
      }
    });
    return completer.future;
  }

  Future<void> _enqueueDiskWrite(List<Map<String, String>> snapshot) {
    final path = _filePath;
    if (path == null) return Future.value();
    _saveChain = _saveChain.then((_) => _writeSnapshotToDisk(path, snapshot));
    return _saveChain;
  }

  Future<void> _writeSnapshotToDisk(
    String path,
    List<Map<String, String>> snapshot,
  ) async {
    try {
      final file = io.File(path);
      if (!_dirEnsured) {
        await file.parent.create(recursive: true);
        _dirEnsured = true;
      }
      await file.writeAsString(jsonEncode(snapshot));
    } catch (e) {
      debugPrint('[RawSetCookieQueue] 持久化失败: $e');
    }
  }

  /// 从 jar 的 rawSetCookie 字段兜底写入 WebView
  Future<int> _flushFromJar() async {
    final jar = CookieJarService();
    if (!jar.isInitialized) await jar.initialize();

    final cookies = await jar.loadAllCanonicalCookies();
    final entries = cookies
        .where((c) => c.rawSetCookie != null && c.rawSetCookie!.isNotEmpty)
        .map((c) => (c.originUrl ?? AppConstants.baseUrl, c.rawSetCookie!))
        .toList();

    if (entries.isEmpty) return 0;

    final strategy = PlatformCookieStrategy.create();
    final written = await strategy.writeRawCookiesToWebView(entries);

    if (written > 0) {
      CookieLogger.flush(queued: entries.length, written: written);
    }
    return written;
  }

  Future<List<Map<String, String>>> _load() async {
    if (_cache != null) {
      return _cache!;
    }
    final path = _filePath;
    if (path == null) {
      _cache = [];
      return _cache!;
    }

    final file = io.File(path);
    if (!await file.exists()) {
      _cache = [];
      return _cache!;
    }

    try {
      final content = await file.readAsString();
      if (content.trim().isEmpty) {
        _cache = [];
        return _cache!;
      }
      final json = jsonDecode(content);
      _cache = (json as List)
          .whereType<Map>()
          .map((e) => e.map((k, v) => MapEntry(k.toString(), v.toString())))
          .toList(growable: true);
    } catch (e) {
      debugPrint('[RawSetCookieQueue] 加载失败，重置队列: $e');
      _cache = [];
    }
    return _cache!;
  }

  /// 从原始 Set-Cookie 头提取 cookie 名（用于日志）
  static String _extractCookieName(String rawHeader) {
    final eqIdx = rawHeader.indexOf('=');
    if (eqIdx <= 0) return rawHeader;
    return rawHeader.substring(0, eqIdx).trim();
  }

  List<Map<String, String>> _dedupeQueue(List<Map<String, String>> queue) {
    if (queue.length < 2) {
      return queue.toList(growable: true);
    }

    final seenKeys = <String>{};
    final dedupedReversed = <Map<String, String>>[];

    for (final entry in queue.reversed) {
      final key = _buildQueueStorageKey(entry);
      if (!seenKeys.add(key)) {
        continue;
      }
      dedupedReversed.add(entry);
    }

    return dedupedReversed.reversed.toList(growable: true);
  }

  String _buildQueueStorageKey(Map<String, String> entry) {
    final rawHeader = entry['raw'] ?? '';
    final url = entry['url'] ?? AppConstants.baseUrl;

    try {
      final uri = Uri.parse(url);
      return SetCookieParser.parse(rawHeader, uri: uri).storageKey;
    } catch (_) {
      final host = Uri.tryParse(url)?.host.toLowerCase() ?? '';
      final name = _extractCookieName(rawHeader).trim().toLowerCase();
      return '$name|$host|$url';
    }
  }

  List<Map<String, String>> _cloneQueue(List<Map<String, String>> queue) {
    return queue
        .map((entry) => Map<String, String>.from(entry))
        .toList(growable: true);
  }
}
