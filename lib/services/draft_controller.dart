import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../models/draft.dart';
import 'nodeseek/node_seek_client.dart';
import 'nodeseek/node_seek_service.dart';

/// 草稿保存状态
enum DraftSaveStatus {
  idle, // 无操作
  pending, // 等待保存（防抖中）
  saving, // 正在保存
  localOnly, // 已仅保存至本机（官方站无服务端草稿）
  saved, // 已保存至远端服务端
  error, // 保存失败
}

/// 本地草稿存储抽象（便于单元测试注入内存实现）
abstract interface class LocalDraftStore {
  Future<Draft?> getDraft(String draftKey);
  Future<List<Draft>> listDrafts();
  Future<void> saveDraft(Draft draft);
  Future<void> deleteDraft(String draftKey);
}

/// 基于 SharedPreferences 的本地草稿持久化存储
class SharedPreferencesLocalDraftStore implements LocalDraftStore {
  static const String storageKey = 'fluxseek_local_drafts_v1';

  const SharedPreferencesLocalDraftStore();

  Future<Map<String, dynamic>> _readAllMap() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(storageKey);
    if (raw == null || raw.isEmpty) return <String, dynamic>{};
    try {
      final decoded = jsonDecode(raw);
      if (decoded is Map<String, dynamic>) return decoded;
    } catch (e) {
      debugPrint('[LocalDraftStore] failed to decode drafts: $e');
    }
    return <String, dynamic>{};
  }

  Future<void> _writeAllMap(Map<String, dynamic> map) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(storageKey, jsonEncode(map));
  }

  @override
  Future<Draft?> getDraft(String draftKey) async {
    final all = await _readAllMap();
    final entry = all[draftKey];
    if (entry is! Map<String, dynamic>) return null;
    return Draft.fromJson(entry);
  }

  @override
  Future<List<Draft>> listDrafts() async {
    final all = await _readAllMap();
    final drafts = <Draft>[];
    for (final entry in all.values) {
      if (entry is Map<String, dynamic>) {
        final draft = Draft.fromJson(entry);
        if (draft.hasContent) drafts.add(draft);
      }
    }
    drafts.sort((a, b) {
      final at = a.updatedAt ?? DateTime.fromMillisecondsSinceEpoch(0);
      final bt = b.updatedAt ?? DateTime.fromMillisecondsSinceEpoch(0);
      return bt.compareTo(at);
    });
    return drafts;
  }

  @override
  Future<void> saveDraft(Draft draft) async {
    final all = await _readAllMap();
    all[draft.draftKey] = <String, dynamic>{
      'draft_key': draft.draftKey,
      'data': draft.data.toJson(),
      'draft_sequence': draft.sequence,
      if (draft.title != null) 'title': draft.title,
      if (draft.excerpt != null) 'excerpt': draft.excerpt,
      'updated_at': (draft.updatedAt ?? DateTime.now()).toUtc().toIso8601String(),
      if (draft.topicId != null) 'topic_id': draft.topicId,
    };
    await _writeAllMap(all);
  }

  @override
  Future<void> deleteDraft(String draftKey) async {
    final all = await _readAllMap();
    if (all.remove(draftKey) != null) {
      await _writeAllMap(all);
    }
  }
}

/// 草稿控制器（本地优先 + 诚实区分 `localOnly` 与云端 `saved`）
///
/// - 在 NodeSeek 官方站点（无服务端草稿 API）上，草稿只落盘至本地存储，
///   并将状态置为 [DraftSaveStatus.localOnly]，不再伪造「已云端保存」。
/// - 在支持远端草稿的 Discourse 兼容站上，先写入本地兜底，再同步远端。
class DraftController {
  final String draftKey;
  final NodeSeekClient? _injectedService;
  final LocalDraftStore _localStore;
  final bool _localOnlyOverride;

  /// 防抖延迟时间
  static const _debounceDelay = Duration(seconds: 2);

  /// 静态默认本地存储
  static const LocalDraftStore defaultLocalStore =
      SharedPreferencesLocalDraftStore();

  /// 当前序列号
  int _sequence = 0;
  int get sequence => _sequence;

  /// 上次保存的内容快照（用于检测变化）
  String? _lastSavedContent;
  String? _lastSavedTitle;

  /// 最近一次错误信息
  Object? _lastError;
  Object? get lastError => _lastError;

  /// 当前是否为仅本机模式
  bool _isLocalOnly;
  bool get isLocalOnly => _isLocalOnly;

  /// 防抖定时器
  Timer? _debounceTimer;

  /// 保存状态
  final _statusNotifier = ValueNotifier<DraftSaveStatus>(DraftSaveStatus.idle);
  ValueNotifier<DraftSaveStatus> get statusNotifier => _statusNotifier;
  DraftSaveStatus get status => _statusNotifier.value;

  /// 编辑器打开时间戳（用于计算 composerTime）
  final DateTime _openedAt = DateTime.now();

  /// 是否已释放
  bool _disposed = false;

  /// 当前正在进行的保存操作
  Future<void>? _saveFuture;

  DraftController({
    required this.draftKey,
    NodeSeekClient? service,
    LocalDraftStore? localStore,
    bool? forceLocalOnly,
  }) : _injectedService = service,
       _localStore = localStore ?? defaultLocalStore,
       _localOnlyOverride = forceLocalOnly ?? NodeSeekService.isOfficialHost,
       _isLocalOnly = forceLocalOnly ?? NodeSeekService.isOfficialHost;

  NodeSeekClient get _service => _injectedService ?? NodeSeekClient();

  /// 静态快捷入口：读取全部本地草稿
  static Future<List<Draft>> listAllLocalDrafts({
    LocalDraftStore? store,
  }) => (store ?? defaultLocalStore).listDrafts();

  /// 静态快捷入口：删除指定本地草稿
  static Future<void> deleteLocalDraft(
    String draftKey, {
    LocalDraftStore? store,
  }) => (store ?? defaultLocalStore).deleteDraft(draftKey);

  /// 加载现有草稿（本地优先，远端存在且更新时合并）
  Future<Draft?> loadDraft() async {
    Draft? localDraft;
    try {
      localDraft = await _localStore.getDraft(draftKey);
    } catch (e) {
      debugPrint('[DraftController] load local draft failed: $e');
    }

    Draft? remoteDraft;
    if (!_localOnlyOverride) {
      try {
        remoteDraft = await _service.getDraft(draftKey);
      } on DraftLocalOnlyException {
        _isLocalOnly = true;
      } catch (e) {
        debugPrint('[DraftController] load remote draft failed: $e');
      }
    }

    final resolved = _pickNewerDraft(localDraft, remoteDraft);
    if (resolved != null) {
      syncFromPreloadedDraft(resolved);
      if (_isLocalOnly || remoteDraft == null) {
        if (!_disposed) {
          _statusNotifier.value = DraftSaveStatus.localOnly;
        }
      }
    }
    return resolved;
  }

  Draft? _pickNewerDraft(Draft? local, Draft? remote) {
    if (local == null) return remote;
    if (remote == null) return local;
    final lt = local.updatedAt;
    final rt = remote.updatedAt;
    if (lt != null && rt != null) {
      return rt.isAfter(lt) ? remote : local;
    }
    return local;
  }

  /// 从预加载的草稿同步状态
  void syncFromPreloadedDraft(Draft draft) {
    _sequence = draft.sequence;
    _lastSavedContent = draft.data.reply;
    _lastSavedTitle = draft.data.title;
  }

  /// 触发自动保存（带防抖）
  void scheduleSave(DraftData data) {
    if (_disposed) return;
    if (!data.hasContent) return;
    if (!_hasContentChanged(data)) return;

    _debounceTimer?.cancel();
    _statusNotifier.value = DraftSaveStatus.pending;

    _debounceTimer = Timer(_debounceDelay, () {
      _save(data);
    });
  }

  /// 立即保存（关闭/测试时调用）
  Future<void> saveNow(DraftData data) async {
    if (_disposed) return;

    _debounceTimer?.cancel();
    if (!data.hasContent) return;
    if (!_hasContentChanged(data)) return;

    await _save(data);
  }

  /// 执行保存：先写本地确保持久化，再按站点能力决定是否同步远端
  Future<void> _save(DraftData data) async {
    if (_disposed) return;

    final composerTime = DateTime.now().difference(_openedAt).inMilliseconds;
    final dataWithTime = data.copyWith(composerTime: composerTime);

    _statusNotifier.value = DraftSaveStatus.saving;

    final future = _doSave(dataWithTime, data);
    _saveFuture = future;
    await future;
  }

  Future<void> _doSave(DraftData dataWithTime, DraftData data) async {
    _lastError = null;
    final now = DateTime.now();
    final localDraft = Draft(
      draftKey: draftKey,
      data: dataWithTime,
      sequence: _sequence,
      title: data.title?.trim().isNotEmpty == true ? data.title!.trim() : null,
      excerpt: data.reply?.trim().isNotEmpty == true
          ? data.reply!.trim().substring(
              0,
              data.reply!.trim().length > 140 ? 140 : data.reply!.trim().length,
            )
          : null,
      updatedAt: now,
    );

    // 1. 本地优先落盘
    try {
      await _localStore.saveDraft(localDraft);
    } catch (e) {
      _lastError = e;
      debugPrint('[DraftController] local save failed: $e');
      if (!_disposed) {
        _statusNotifier.value = DraftSaveStatus.error;
      }
      _saveFuture = null;
      return;
    }

    // 2. 官方站点无云端草稿 API：诚实标记为 localOnly
    if (_isLocalOnly) {
      _lastSavedContent = data.reply;
      _lastSavedTitle = data.title;
      if (!_disposed) {
        _statusNotifier.value = DraftSaveStatus.localOnly;
      }
      _saveFuture = null;
      return;
    }

    // 3. 非官方兼容站点同步远端
    try {
      final newSequence = await _service.saveDraft(
        draftKey: draftKey,
        data: dataWithTime,
        sequence: _sequence,
      );
      _sequence = newSequence;
      _lastSavedContent = data.reply;
      _lastSavedTitle = data.title;
      await _localStore.saveDraft(localDraft.copyWith(sequence: newSequence));
      if (!_disposed) {
        _statusNotifier.value = DraftSaveStatus.saved;
      }
    } on DraftLocalOnlyException {
      _isLocalOnly = true;
      _lastSavedContent = data.reply;
      _lastSavedTitle = data.title;
      if (!_disposed) {
        _statusNotifier.value = DraftSaveStatus.localOnly;
      }
    } catch (e) {
      // 远端失败但本地已落盘，保留快照以便后续重试并提示错误
      _lastError = e;
      debugPrint('[DraftController] remote save failed: $e');
      if (!_disposed) {
        _statusNotifier.value = DraftSaveStatus.error;
      }
    } finally {
      _saveFuture = null;
    }
  }

  /// 删除草稿（等待进行中的保存完成后再删，避免竞态）
  Future<void> deleteDraft() async {
    _debounceTimer?.cancel();

    if (_saveFuture != null) {
      await _saveFuture;
    }

    try {
      await _localStore.deleteDraft(draftKey);
    } catch (e) {
      debugPrint('[DraftController] local deleteDraft failed: $e');
    }

    _lastSavedContent = null;
    _lastSavedTitle = null;

    if (!_isLocalOnly) {
      try {
        await _service.deleteDraft(draftKey, sequence: _sequence);
      } on DraftLocalOnlyException {
        _isLocalOnly = true;
      } catch (e) {
        debugPrint('[DraftController] remote deleteDraft failed: $e');
      }
    }

    if (!_disposed) {
      _statusNotifier.value = DraftSaveStatus.idle;
    }
  }

  bool _hasContentChanged(DraftData data) {
    return data.reply != _lastSavedContent || data.title != _lastSavedTitle;
  }

  void dispose() {
    _disposed = true;
    _debounceTimer?.cancel();
    _statusNotifier.dispose();
  }
}
