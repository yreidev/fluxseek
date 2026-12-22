part of '../node_seek_client.dart';

/// NodeSeek 官方站点不支持服务端草稿时抛出的显式异常，
/// 防止上层误将静默空操作当作「云端已保存」。
class DraftLocalOnlyException implements Exception {
  final String operation;
  const DraftLocalOnlyException(this.operation);

  @override
  String toString() =>
      'DraftLocalOnlyException($operation): NodeSeek 官方站点不支持云端草稿';
}

/// 远端草稿保存结果
class DraftSaveResult {
  final int sequence;
  final bool localOnly;

  const DraftSaveResult({required this.sequence, required this.localOnly});
}

/// 草稿相关 API
mixin _DraftsMixin on _NodeSeekClientBase {
  /// 当前站点是否支持远端（云端）草稿 API
  bool get supportsRemoteDrafts => !NodeSeekService.isOfficialHost;

  /// 获取草稿列表
  Future<DraftListResponse> getDrafts({int offset = 0, int limit = 20}) async {
    if (NodeSeekService.isOfficialHost) {
      throw const DraftLocalOnlyException('getDrafts');
    }

    try {
      final response = await _dio.get(
        '/drafts.json',
        queryParameters: {'offset': offset, 'limit': limit},
      );
      return DraftListResponse.fromJson(response.data as Map<String, dynamic>);
    } on DioException catch (e) {
      _throwApiError(e);
    }
  }

  /// 获取指定草稿
  /// 返回 null 表示草稿不存在（官方站点无服务端草稿，直接返回 null）
  Future<Draft?> getDraft(String draftKey) async {
    if (NodeSeekService.isOfficialHost) {
      return null;
    }

    try {
      final response = await _dio.get('/drafts/$draftKey.json');
      final data = response.data;
      if (data is Map<String, dynamic> && data.containsKey('draft')) {
        final draftData = data['draft'];
        if (draftData == null) return null;
        return Draft.fromJson({
          'draft_key': draftKey,
          'data': draftData,
          'draft_sequence': data['draft_sequence'] as int? ?? 0,
        });
      }
      return null;
    } on DioException catch (e) {
      // 404 表示草稿不存在
      if (e.response?.statusCode == 404) return null;
      _throwApiError(e);
    }
  }

  /// 保存草稿并返回结构化结果（区分远端已保存与仅本机模式）。
  Future<DraftSaveResult> saveDraftResult({
    required String draftKey,
    required DraftData data,
    int sequence = 0,
  }) async {
    if (NodeSeekService.isOfficialHost) {
      return DraftSaveResult(sequence: sequence, localOnly: true);
    }
    final nextSeq = await saveDraft(
      draftKey: draftKey,
      data: data,
      sequence: sequence,
    );
    return DraftSaveResult(sequence: nextSeq, localOnly: false);
  }

  /// 保存草稿至远端服务端。
  ///
  /// 在 NodeSeek 官方站点上不再静默假成功返回 `sequence + 1`，
  /// 而是显式抛出 [DraftLocalOnlyException]，交由本地草稿存储接管。
  Future<int> saveDraft({
    required String draftKey,
    required DraftData data,
    int sequence = 0,
  }) async {
    if (NodeSeekService.isOfficialHost) {
      throw const DraftLocalOnlyException('saveDraft');
    }

    try {
      final response = await _dio.post(
        '/drafts.json',
        data: {
          'draft_key': draftKey,
          'data': data.toJsonString(),
          'sequence': sequence,
        },
        options: Options(contentType: Headers.formUrlEncodedContentType),
      );
      final respData = response.data;
      if (respData is Map) {
        return respData['draft_sequence'] as int? ?? (sequence + 1);
      }
      return sequence + 1;
    } on DioException catch (e) {
      // 409 Conflict 表示序列号冲突，服务器返回最新序列号
      if (e.response?.statusCode == 409) {
        final respData = e.response?.data;
        if (respData is Map && respData['draft_sequence'] != null) {
          return respData['draft_sequence'] as int;
        }
      }
      _throwApiError(e);
    }
  }

  /// 删除草稿（官方站点抛出 [DraftLocalOnlyException] 表示无远端可删）
  Future<void> deleteDraft(String draftKey, {int sequence = 0}) async {
    if (NodeSeekService.isOfficialHost) {
      throw const DraftLocalOnlyException('deleteDraft');
    }

    try {
      await _dio.delete(
        '/drafts/$draftKey.json',
        queryParameters: {'sequence': sequence},
      );
    } on DioException catch (e) {
      // 忽略 404（草稿已不存在）
      if (e.response?.statusCode == 404) return;
      _throwApiError(e);
    }
  }
}
