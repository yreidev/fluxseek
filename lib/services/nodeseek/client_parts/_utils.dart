part of '../node_seek_client.dart';

/// 工具方法（纯 NodeSeek 实现）
mixin _UtilsMixin on _NodeSeekClientBase {
  /// 获取表情列表（NodeSeek 使用内置贴图，无远端 emojis 接口）
  Future<Map<String, List<Emoji>>> getEmojis() async {
    return const {};
  }

  /// 创建私信（NodeSeek 使用 /api/notification/message/send）
  Future<int> createPrivateMessage({
    required List<String> targetUsernames,
    required String title,
    required String raw,
  }) async {
    // NodeSeek 私信需要 receiverUid，不支持多人，取第一个目标用户
    if (targetUsernames.isEmpty) {
      throw Exception(S.current.error_sendPMFailed);
    }
    final targetUsername = targetUsernames.first;
    final users = await NodeSeekService(_dio).searchMembers(targetUsername);
    final targetUser = users
        .where((u) => u.username == targetUsername)
        .firstOrNull;
    if (targetUser == null) {
      throw Exception('无法找到用户: $targetUsername');
    }
    final response = await _dio.post(
      '/api/notification/message/send',
      data: {
        'receiverUid': targetUser.id,
        'content': raw,
        'markdown': true,
      },
    );
    final respData = response.data;
    if (respData is Map && respData['success'] == false) {
      throw Exception(
        respData['message']?.toString() ?? S.current.error_sendPMFailed,
      );
    }
    // NodeSeek 私信没有 topic_id 概念，返回目标用户 id 作为会话标识
    return targetUser.id;
  }

  /// 阅读计时（NodeSeek 无对应接口，返回 null）
  Future<int?> topicsTimings({
    required int topicId,
    required int topicTime,
    required Map<int, int> timings,
    Map<String, dynamic>? logContext,
  }) async {
    return null;
  }
}
