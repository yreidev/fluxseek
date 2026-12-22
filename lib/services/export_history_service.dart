import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// 导出历史记录格式。
enum ExportHistoryFormat {
  markdown,
  html,
  notion;

  static ExportHistoryFormat fromWire(String? raw) {
    for (final value in ExportHistoryFormat.values) {
      if (value.name == raw) return value;
    }
    return ExportHistoryFormat.markdown;
  }
}

/// 单条导出历史记录。
@immutable
class ExportHistoryRecord {
  const ExportHistoryRecord({
    required this.id,
    required this.topicId,
    required this.topicTitle,
    required this.format,
    required this.destination,
    required this.exportedAt,
    required this.postCount,
    this.filePath,
    this.sourceUrl,
  });

  final String id;
  final int topicId;
  final String topicTitle;
  final ExportHistoryFormat format;
  final String destination;
  final DateTime exportedAt;
  final int postCount;

  /// 本地文件路径或 Android `content://` URI（Notion 导出可为远程 page URL 或 null）。
  final String? filePath;

  final String? sourceUrl;

  bool get isContentUri =>
      filePath != null && filePath!.startsWith('content://');

  bool get isRemoteUrl =>
      filePath != null &&
      (filePath!.startsWith('http://') || filePath!.startsWith('https://'));

  Map<String, dynamic> toJson() => {
    'id': id,
    'topicId': topicId,
    'topicTitle': topicTitle,
    'format': format.name,
    'destination': destination,
    'exportedAt': exportedAt.toUtc().toIso8601String(),
    'postCount': postCount,
    if (filePath != null) 'filePath': filePath,
    if (sourceUrl != null) 'sourceUrl': sourceUrl,
  };

  factory ExportHistoryRecord.fromJson(Map<String, dynamic> json) {
    return ExportHistoryRecord(
      id: json['id'] as String? ?? '',
      topicId: (json['topicId'] as num?)?.toInt() ?? 0,
      topicTitle: json['topicTitle'] as String? ?? '',
      format: ExportHistoryFormat.fromWire(json['format'] as String?),
      destination: json['destination'] as String? ?? 'share',
      exportedAt:
          DateTime.tryParse(json['exportedAt'] as String? ?? '')?.toUtc() ??
          DateTime.fromMillisecondsSinceEpoch(0, isUtc: true),
      postCount: (json['postCount'] as num?)?.toInt() ?? 1,
      filePath: json['filePath'] as String?,
      sourceUrl: json['sourceUrl'] as String?,
    );
  }
}

/// 持久化导出历史记录服务（SharedPreferences JSON 列表，上限 200 条）。
class ExportHistoryService extends ChangeNotifier {
  ExportHistoryService({
    this._prefs,
    DateTime Function()? clock,
  }) : _clock = clock ?? DateTime.now;

  static final ExportHistoryService instance = ExportHistoryService();

  static const String _storageKey = 'export_history_records_v1';
  static const int maxRecords = 200;

  SharedPreferences? _prefs;
  final DateTime Function() _clock;
  List<ExportHistoryRecord>? _records;

  Future<SharedPreferences> _getPrefs() async {
    return _prefs ??= await SharedPreferences.getInstance();
  }

  /// 获取全部导出历史（按导出时间倒序）。
  Future<List<ExportHistoryRecord>> list({ExportHistoryFormat? format}) async {
    final loaded = await _ensureLoaded();
    if (format == null) return List.unmodifiable(loaded);
    return List.unmodifiable(
      loaded.where((record) => record.format == format).toList(),
    );
  }

  Future<List<ExportHistoryRecord>> _ensureLoaded() async {
    if (_records != null) return _records!;
    final prefs = await _getPrefs();
    final raw = prefs.getString(_storageKey);
    if (raw == null || raw.isEmpty) {
      _records = [];
      return _records!;
    }
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! List) {
        _records = [];
        return _records!;
      }
      _records = [
        for (final item in decoded)
          if (item is Map<String, dynamic>) ExportHistoryRecord.fromJson(item),
      ]..sort((a, b) => b.exportedAt.compareTo(a.exportedAt));
    } catch (_) {
      _records = [];
    }
    return _records!;
  }

  /// 追加一条导出记录，并截断至 [maxRecords] 条。
  Future<ExportHistoryRecord> record({
    required int topicId,
    required String topicTitle,
    required ExportHistoryFormat format,
    required String destination,
    required int postCount,
    String? filePath,
    String? sourceUrl,
  }) async {
    final loaded = await _ensureLoaded();
    final now = _clock().toUtc();
    final item = ExportHistoryRecord(
      id: '${now.microsecondsSinceEpoch}_$topicId',
      topicId: topicId,
      topicTitle: topicTitle,
      format: format,
      destination: destination,
      exportedAt: now,
      postCount: postCount,
      filePath: filePath,
      sourceUrl: sourceUrl,
    );
    loaded.insert(0, item);
    if (loaded.length > maxRecords) {
      loaded.removeRange(maxRecords, loaded.length);
    }
    await _persist();
    notifyListeners();
    return item;
  }

  /// 删除单条记录。
  Future<void> deleteById(String id) async {
    final loaded = await _ensureLoaded();
    loaded.removeWhere((item) => item.id == id);
    await _persist();
    notifyListeners();
  }

  /// 清空全部导出记录。
  Future<void> clearAll() async {
    _records = [];
    final prefs = await _getPrefs();
    await prefs.remove(_storageKey);
    notifyListeners();
  }

  Future<void> _persist() async {
    final prefs = await _getPrefs();
    final payload = jsonEncode([for (final r in _records ?? const []) r.toJson()]);
    await prefs.setString(_storageKey, payload);
  }
}
