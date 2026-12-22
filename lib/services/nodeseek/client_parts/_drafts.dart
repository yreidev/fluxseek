part of '../node_seek_client.dart';

/// NodeSeek 不支持服务端草稿时抛出的显式异常，
/// 防止上层误将静默空操作当作「云端已保存」。
class DraftLocalOnlyException implements Exception {
  final String operation;
  const DraftLocalOnlyException(this.operation);

  @override
  String toString() =>
      'DraftLocalOnlyException($operation): NodeSeek 不支持云端草稿';
}

/// 草稿保存结果
class DraftSaveResult {
  final int sequence;
  final bool localOnly;

  const DraftSaveResult({required this.sequence, required this.localOnly});
}

/// 草稿相关 API（NodeSeek 仅支持本地草稿存储，无云端草稿接口）
mixin _DraftsMixin on _NodeSeekClientBase {
  /// NodeSeek 不支持远端（云端）草稿 API
  bool get supportsRemoteDrafts => false;

  /// 获取远端草稿列表（NodeSeek 无此接口，显式抛出 [DraftLocalOnlyException]）
  Future<DraftListResponse> getDrafts({int offset = 0, int limit = 20}) async {
    throw const DraftLocalOnlyException('getDrafts');
  }

  /// 获取指定远端草稿（NodeSeek 无服务端草稿，直接返回 null）
  Future<Draft?> getDraft(String draftKey) async {
    return null;
  }

  /// 保存草稿并返回结构化结果（NodeSeek 固定为仅本机模式）
  Future<DraftSaveResult> saveDraftResult({
    required String draftKey,
    required DraftData data,
    int sequence = 0,
  }) async {
    return DraftSaveResult(sequence: sequence, localOnly: true);
  }

  /// 保存草稿至远端服务端（NodeSeek 无此接口，显式抛出 [DraftLocalOnlyException]）
  Future<int> saveDraft({
    required String draftKey,
    required DraftData data,
    int sequence = 0,
  }) async {
    throw const DraftLocalOnlyException('saveDraft');
  }

  /// 删除远端草稿（NodeSeek 无此接口，显式抛出 [DraftLocalOnlyException]）
  Future<void> deleteDraft(String draftKey, {int sequence = 0}) async {
    throw const DraftLocalOnlyException('deleteDraft');
  }
}
