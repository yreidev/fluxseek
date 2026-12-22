part of '../node_seek_client.dart';

/// NodeSeek 专属 API
///
/// 对齐 docs/nodeseek-api.md 中 fluxseek 可能调用的端点：
/// - 签到 / 今日额度
/// - Stardust（星辰）流水与转账
/// - 偏好、自定义样式与首页版块
/// - 黑名单
/// - 置顶评论 / 楼层快照
/// - 未读通知计数 / 已读标记 / 私信
/// - 鸡腿积分明细 / 登录历史 / TG 绑定 / 2FA OTP
/// - 邀请配置、列表与购买
/// - 投票
/// - 管理记录（ruling）
/// - 推广
mixin _NodeSeekApisMixin on _NodeSeekClientBase {
  bool get _nodeSeekApiOnly => NodeSeekService.isOfficialHost;

  // ==========================
  // 1. 签到 & 今日额度
  // ==========================

  /// 每日签到。[random]=true 为随机 1-14 鸡腿，false 为固定 5 个。
  /// 返回 `{success, message, current}`。
  Future<Map<String, dynamic>> checkIn({bool random = false}) async {
    _requireNodeSeek('签到');
    final response = await _dio.post(
      '/api/attendance',
      queryParameters: {'random': random ? 'true' : 'false'},
    );
    return _ensureSuccess(_asMap(response.data), '签到失败');
  }

  /// 签到排行榜（响应无 `success` 字段）。
  Future<Map<String, dynamic>> getAttendanceBoard({int page = 1}) async {
    _requireNodeSeek('签到排行榜');
    final response = await _dio.get(
      '/api/attendance/board',
      queryParameters: {'page': page},
    );
    return _asMap(response.data);
  }

  /// 今日额度（回帖奖励、免费点赞等）。
  /// [scope]='freelike' 只校验免费点赞额度。
  Future<Map<String, dynamic>> getTodayProgress({String? scope}) async {
    _requireNodeSeek('今日额度');
    final response = await _dio.get(
      '/api/progress/today',
      queryParameters: scope == null ? null : {'scope': scope},
    );
    return _ensureSuccess(_asMap(response.data), '获取今日额度失败');
  }

  // ==========================
  // 2. Stardust（星辰）
  // ==========================

  /// Stardust（星辰）流水，支持全部 11 个筛选与游标分页参数。
  Future<Map<String, dynamic>> getStardustList({
    int? id,
    int? memberId,
    int? peerId,
    int? commentId,
    String? type,
    int? afterId,
    int? afterTime,
    int? beforeId,
    int? beforeTime,
    int count = 10,
    int? refId,
  }) async {
    _requireNodeSeek('Stardust 流水');
    final queryParameters = <String, dynamic>{
      'id': ?id,
      'member_id': ?memberId,
      'peer_id': ?peerId,
      'comment_id': ?commentId,
      'type': ?type,
      'after_id': ?afterId,
      'after_time': ?afterTime,
      'before_id': ?beforeId,
      'before_time': ?beforeTime,
      'count': count,
      'ref_id': ?refId,
    };
    final response = await _dio.get(
      '/api/stardust/list',
      queryParameters: queryParameters,
    );
    return _ensureSuccess(_asMap(response.data), '获取星辰流水失败');
  }

  /// Stardust（星辰）转账预检。必须在 [sendStardust] 之前调用。
  /// 返回含 `allowedOrigin`；调用方须校验 `allowedOrigin == true` 后再发起转账。
  Future<Map<String, dynamic>> prepareStardustPayment({
    required int receiverId,
    String? origin,
  }) async {
    _requireNodeSeek('Stardust 转账预检');
    final response = await _dio.post(
      '/api/stardust/payment-prepare',
      data: {
        'receiver_id': receiverId,
        'origin': origin ?? AppConstants.baseUrl,
      },
    );
    return _ensureSuccess(_asMap(response.data), '星辰转账预检失败');
  }

  /// 发送 Stardust（星辰）。[refId] 为触发转账的评论 / upvote ID。
  /// [onetime] 为 true 时传递 `'onetime': true`（对齐 `/stardust/payment`）。
  Future<Map<String, dynamic>> sendStardust({
    required int memberId,
    required int diff,
    required int refId,
    bool onetime = false,
  }) async {
    _requireNodeSeek('发送 Stardust');
    final response = await _dio.post(
      '/api/stardust/send',
      data: {
        'member_id': memberId,
        'diff': diff,
        'ref_id': refId,
        if (onetime) 'onetime': true,
      },
    );
    return _ensureSuccess(_asMap(response.data), '发送星辰失败');
  }

  // ==========================
  // 3. 偏好、自定义样式 & 首页版块
  // ==========================

  /// 读取偏好。使用 POST（绕过 GET CSRF 请求门）。
  Future<Map<String, dynamic>> getPreferences(List<String> keys) async {
    _requireNodeSeek('偏好读取');
    final response = await _dio.post(
      '/api/preference/list',
      data: {'keys': keys},
    );
    return _ensureSuccess(_asMap(response.data), '读取偏好失败');
  }

  /// 写入单条偏好。请求体格式为 `{key: value}`。
  Future<Map<String, dynamic>> setPreference(String key, Object? value) async {
    _requireNodeSeek('偏好写入');
    final response = await _dio.post('/api/preference/set', data: {key: value});
    return _ensureSuccess(_asMap(response.data), '写入偏好失败');
  }

  /// 读取自定义 CSS。
  Future<String?> getCustomStyle() async {
    _requireNodeSeek('自定义样式读取');
    final response = await _dio.get('/api/style');
    final data = _ensureSuccess(_asMap(response.data), '读取自定义样式失败');
    final raw = data['data'];
    return raw?.toString();
  }

  /// 写入自定义 CSS（传空字符串清空）。
  Future<Map<String, dynamic>> setCustomStyle(String css) async {
    _requireNodeSeek('自定义样式写入');
    final response = await _dio.post('/api/style', data: {'style': css});
    return _ensureSuccess(_asMap(response.data), '写入自定义样式失败');
  }

  /// 获取首页版块展示配置。
  /// 原站返回 `showInIndex` 为整数 `1` / `0`，这里归一化为 `bool`。
  Future<List<Map<String, dynamic>>> getHomepageCategories() async {
    _requireNodeSeek('首页版块配置');
    final response = await _dio.get(
      '/api/homepage',
      options: Options(contentType: Headers.jsonContentType),
    );
    final data = _ensureSuccess(_asMap(response.data), '获取首页版块配置失败');
    final list = data['data'];
    if (list is List) {
      return [
        for (final item in list)
          if (item is Map)
            {
              ...item.cast<String, dynamic>(),
              if (item.containsKey('showInIndex'))
                'showInIndex':
                    item['showInIndex'] == true || item['showInIndex'] == 1,
            },
      ];
    }
    return const [];
  }

  /// 保存首页版块展示配置。
  Future<Map<String, dynamic>> setHomepageCategories(
    List<Map<String, dynamic>> items,
  ) async {
    _requireNodeSeek('更新首页版块配置');
    final response = await _dio.post('/api/homepage', data: {'data': items});
    return _ensureSuccess(_asMap(response.data), '更新首页版块配置失败');
  }

  // ==========================
  // 4. 黑名单（block-list）
  // ==========================

  /// 黑名单列表。
  Future<List<Map<String, dynamic>>> getBlockList() async {
    _requireNodeSeek('黑名单');
    final response = await _dio.get('/api/block-list/list');
    final data = _ensureSuccess(_asMap(response.data), '获取黑名单失败');
    final list = data['data'];
    if (list is List) {
      return [
        for (final item in list)
          if (item is Map) item.cast<String, dynamic>(),
      ];
    }
    return const [];
  }

  /// 拉黑（按用户名）。
  Future<void> addToBlockList(String username) async {
    _requireNodeSeek('拉黑用户');
    final response = await _dio.post(
      '/api/block-list/add',
      data: {'block_member_name': username},
    );
    _ensureSuccess(_asMap(response.data), '拉黑用户失败');
  }

  /// 取消拉黑（按 uid）。
  Future<void> removeFromBlockList(int memberId) async {
    _requireNodeSeek('取消拉黑');
    final response = await _dio.post(
      '/api/block-list/del',
      data: {'block_member_id': memberId},
    );
    _ensureSuccess(_asMap(response.data), '取消拉黑失败');
  }

  // ==========================
  // 5. 内容操作
  // ==========================

  /// 置顶 / 取消置顶评论（消耗 5 鸡腿）。
  Future<Map<String, dynamic>> pinComment(
    int commentId, {
    required bool pin,
  }) async {
    _requireNodeSeek('置顶评论');
    final response = await _dio.post(
      '/api/content/pin-comment',
      data: {'commentId': commentId, 'action': pin ? 'add' : 'remove'},
    );
    return _ensureSuccess(_asMap(response.data), '置顶评论失败');
  }

  /// 楼层快照（抽奖用）。[timeMs] 必须是 Unix 毫秒时间戳。
  Future<List<Map<String, dynamic>>> getFloorData({
    required int postId,
    required int timeMs,
  }) async {
    _requireNodeSeek('楼层快照');
    final response = await _dio.get(
      '/api/content/floor-data',
      queryParameters: {'postId': postId, 'time': timeMs},
    );
    final data = _ensureSuccess(_asMap(response.data), '获取楼层快照失败');
    final list = data['data'];
    if (list is List) {
      return [
        for (final item in list)
          if (item is Map) item.cast<String, dynamic>(),
      ];
    }
    return const [];
  }

  // ==========================
  // 6. 通知
  // ==========================

  /// 独立的未读通知计数（回退方案，首页 SSR 已内嵌 `unViewedCount`）。
  Future<Map<String, dynamic>> getUnreadNotificationCount() async {
    _requireNodeSeek('未读通知数');
    final response = await _dio.get('/api/notification/unread-count');
    final data = _ensureSuccess(_asMap(response.data), '获取未读通知数失败');
    final counts = data['unreadCount'];
    if (counts is Map) return counts.cast<String, dynamic>();
    return const {'all': 0, 'reply': 0, 'atMe': 0, 'message': 0};
  }

  /// 标记 @我 通知已读。[all]=true 时发 `?all=true` 且不带请求体。
  Future<void> markAtMeRead(List<int> ids, {bool all = false}) async {
    _requireNodeSeek('@我 标记已读');
    if (!all && ids.isEmpty) return;
    final response = all
        ? await _dio.post(
            '/api/notification/at-me/markViewed',
            queryParameters: const {'all': 'true'},
          )
        : await _dio.post(
            '/api/notification/at-me/markViewed',
            data: {'atMe': ids},
          );
    _ensureSuccess(_asMap(response.data), '标记 @我 已读失败');
  }

  /// 楼主打开帖子时标记当前页评论对应的回复通知已读。
  Future<void> markReplyCommentsViewed(List<int> commentIds) async {
    _requireNodeSeek('评论回复标记已读');
    if (commentIds.isEmpty) return;
    final response = await _dio.post(
      '/api/notification/reply-to-me/markViewedComments',
      data: {'comments': commentIds},
    );
    _ensureSuccess(_asMap(response.data), '标记评论回复已读失败');
  }

  /// 标记私信已读。[all]=true 时发 `?all=true` 且不带请求体。
  Future<void> markMessagesRead(
    List<int> messageIds, {
    bool all = false,
  }) async {
    _requireNodeSeek('私信标记已读');
    if (!all && messageIds.isEmpty) return;
    final response = all
        ? await _dio.post(
            '/api/notification/message/markViewed',
            queryParameters: const {'all': 'true'},
          )
        : await _dio.post(
            '/api/notification/message/markViewed',
            data: {'messages': messageIds},
          );
    _ensureSuccess(_asMap(response.data), '标记私信已读失败');
  }

  /// 私信会话列表。
  Future<List<Map<String, dynamic>>> getMessageConversations() async {
    _requireNodeSeek('私信列表');
    final response = await _dio.get('/api/notification/message/list');
    final data = _ensureSuccess(_asMap(response.data), '获取私信列表失败');
    final list = data['msgArray'];
    if (list is List) {
      return [
        for (final item in list)
          if (item is Map) item.cast<String, dynamic>(),
      ];
    }
    return const [];
  }

  /// 与指定用户的会话历史。
  Future<Map<String, dynamic>> getMessagesWithUser(int uid) async {
    _requireNodeSeek('私信会话');
    final response = await _dio.get('/api/notification/message/with/$uid');
    return _ensureSuccess(_asMap(response.data), '获取私信会话失败');
  }

  // ==========================
  // 7. 账号 & 2FA OTP
  // ==========================

  /// 鸡腿积分明细（分页，服务端上限 1..100 页）。
  Future<Map<String, dynamic>> getCreditHistory(int page) async {
    _requireNodeSeek('鸡腿积分明细');
    final safePage = page.clamp(1, 100);
    final response = await _dio.get('/api/account/credit/page-$safePage');
    return _ensureSuccess(_asMap(response.data), '获取鸡腿明细失败');
  }

  /// 登录历史。
  Future<List<Map<String, dynamic>>> getSignInHistory() async {
    _requireNodeSeek('登录历史');
    final response = await _dio.get('/api/account/signIn-history');
    final data = _ensureSuccess(_asMap(response.data), '获取登录历史失败');
    final list = data['historyIp'];
    if (list is List) {
      return [
        for (final item in list)
          if (item is Map) item.cast<String, dynamic>(),
      ];
    }
    return const [];
  }

  /// Telegram 绑定信息。
  Future<Map<String, dynamic>?> getTelegramBinding() async {
    _requireNodeSeek('Telegram 绑定');
    final response = await _dio.get('/api/account/telegram');
    final data = _ensureSuccess(_asMap(response.data), '获取 Telegram 绑定失败');
    final detail = data['telegramDetail'];
    return detail is Map ? detail.cast<String, dynamic>() : null;
  }

  /// 获取 Telegram Login Widget 需要的 Bot ID。
  Future<String?> getTelegramBotId() async {
    _requireNodeSeek('Telegram Bot ID');
    final response = await _dio.get('/api/telegram/botid');
    final data = _ensureSuccess(_asMap(response.data), '获取 Telegram Bot ID 失败');
    return data['botId']?.toString();
  }

  /// 更新个人简介 / 签名 / README。对齐网页端恒传三键，null 默认为空串。
  Future<Map<String, dynamic>> updateIntroduction({
    String? bio,
    String? signature,
    String? readme,
  }) async {
    _requireNodeSeek('更新简介');
    final payload = <String, dynamic>{
      'bio': bio ?? '',
      'signature': signature ?? '',
      'readme': readme ?? '',
    };
    final response = await _dio.post(
      '/api/account/introduction',
      data: payload,
    );
    return _ensureSuccess(_asMap(response.data), '更新简介失败');
  }

  /// 查询 2FA OTP 启用状态。
  Future<Map<String, dynamic>> getOtpStatus() async {
    _requireNodeSeek('2FA 状态');
    final response = await _dio.get('/api/account/otp-status');
    return _ensureSuccess(_asMap(response.data), '获取 2FA 状态失败');
  }

  /// 创建或移除 2FA OTP（[action] 仅允许 `'create'` 或 `'remove'`）。
  Future<Map<String, dynamic>> manageOtp({
    required String action,
    required String password,
  }) async {
    _requireNodeSeek('2FA 管理');
    if (action != 'create' && action != 'remove') {
      throw ArgumentError.value(action, 'action', 'must be create or remove');
    }
    final response = await _dio.post(
      '/api/account/otp',
      data: {'action': action, 'password': password},
    );
    return _ensureSuccess(_asMap(response.data), '操作 2FA 失败');
  }

  // ==========================
  // 8. 邀请
  // ==========================

  /// 注册时是否必须填邀请码。
  Future<bool> isInviteCodeRequired() async {
    final response = await _dio.get(
      '/api/invite/necessary',
      options: Options(extra: const {'skipAuthCheck': true}),
    );
    final data = _ensureSuccess(_asMap(response.data), '获取邀请码配置失败');
    return data['necessary'] == true;
  }

  /// 获取邀请码购买配置（价格与可用支付方式）。
  Future<Map<String, dynamic>> getInviteConfig() async {
    _requireNodeSeek('邀请购买配置');
    final response = await _dio.get('/api/invite/config');
    return _ensureSuccess(_asMap(response.data), '获取邀请购买配置失败');
  }

  /// 我的邀请码列表（1-based，每页 50 条）。
  Future<Map<String, dynamic>> getMyInvites({int page = 1}) async {
    _requireNodeSeek('邀请码列表');
    final response = await _dio.get(
      '/api/invite/list',
      queryParameters: {'page': page},
    );
    return _ensureSuccess(_asMap(response.data), '获取邀请码列表失败');
  }

  /// 购买邀请码（扣鸡腿或星辰）。[payment] 仅允许 `'coin'` 或 `'stardust'`。
  ///
  /// ⚠️⚠️⚠️ **严重警告**：此接口会**立即扣除对应数量的鸡腿或星辰**（实际消耗以
  /// `/api/invite/config` 及响应中的 `coin` / `stardust` 余额为准），**一经调用不可撤销**。
  ///
  /// **禁止在无用户明确二次确认的场景下调用**。UI 层必须：
  /// 1. 弹出确认对话框，展示当前余额、扣除数量、扣除后余额；
  /// 2. 明确告知"不可撤销"；
  /// 3. 用户点击"确认购买"后才可调用本方法。
  ///
  /// 网页端购买后不依赖返回 `invite_code`，而是重新拉取邀请码列表；
  /// 响应 `success == false` 时抛出异常。
  Future<Map<String, dynamic>> buyInviteCode({String payment = 'coin'}) async {
    _requireNodeSeek('购买邀请码');
    if (payment != 'coin' && payment != 'stardust') {
      throw ArgumentError.value(payment, 'payment', 'must be coin or stardust');
    }
    final response = await _dio.post(
      '/api/invite/buyOne',
      data: {'payment': payment},
    );
    return _ensureSuccess(_asMap(response.data), '购买邀请码失败');
  }

  // ==========================
  // 9. 管理记录（Ruling）
  // ==========================

  /// 管理记录列表（上限 1..100 页，每页 20 条）。
  Future<Map<String, dynamic>> getRulingLogs({
    int page = 1,
    String? search,
  }) async {
    _requireNodeSeek('管理记录');
    final safePage = page.clamp(1, 100);
    final query = search?.trim();
    final response = await _dio.get(
      '/api/admin/ruling/page-$safePage',
      queryParameters: (query != null && query.isNotEmpty)
          ? {'search': query}
          : null,
    );
    return _ensureSuccess(_asMap(response.data), '获取管理记录失败');
  }

  /// 单条管理记录详情。
  Future<Map<String, dynamic>> getRulingDetail(int id) async {
    _requireNodeSeek('管理记录详情');
    final response = await _dio.get('/api/admin/ruling/id-$id');
    return _ensureSuccess(_asMap(response.data), '获取管理记录详情失败');
  }

  // ==========================
  // 10. 投票（x-dynamic-sign 由拦截器自动注入）
  // ==========================

  /// 创建投票。
  Future<Map<String, dynamic>> createVote({
    required String title,
    required bool multiple,
    required bool isPublic,
    required List<String> items,
  }) async {
    _requireNodeSeek('创建投票');
    final response = await _dio.post(
      '/api/vote/info',
      data: {
        'title': title,
        'multiple': multiple,
        'isPublic': isPublic,
        'items': items,
      },
    );
    return _ensureSuccess(_asMap(response.data), '创建投票失败');
  }

  /// 获取投票详情。
  Future<Map<String, dynamic>> getVoteInfo(int voteId) async {
    _requireNodeSeek('投票详情');
    final response = await _dio.get('/api/vote/info/$voteId');
    return _ensureSuccess(_asMap(response.data), '获取投票详情失败');
  }

  /// 删除投票。
  Future<Map<String, dynamic>> deleteVote(int voteId) async {
    _requireNodeSeek('删除投票');
    final response = await _dio.delete(
      '/api/vote/info/$voteId',
      data: const {'deleted': true},
      options: Options(contentType: Headers.jsonContentType),
    );
    return _ensureSuccess(_asMap(response.data), '删除投票失败');
  }

  /// 提交投票选择。
  Future<Map<String, dynamic>> voteForItem(List<int> ids) async {
    _requireNodeSeek('投票');
    final response = await _dio.post(
      '/api/vote/voteforitem',
      data: {'ids': ids},
    );
    return _ensureSuccess(_asMap(response.data), '投票失败');
  }

  /// 锁定或解锁投票。
  Future<Map<String, dynamic>> lockVote(
    int voteId, {
    required bool locked,
  }) async {
    _requireNodeSeek('锁定投票');
    final response = await _dio.post(
      '/api/vote/lock/$voteId',
      data: {'locked': locked},
    );
    return _ensureSuccess(_asMap(response.data), '更新投票锁定状态失败');
  }

  /// 获取某投票选项的投票用户 ID 列表（1-based，每页 10 条）。
  Future<Map<String, dynamic>> getVoteVoters({
    required int voteItemId,
    int page = 1,
  }) async {
    _requireNodeSeek('投票明细');
    final response = await _dio.get(
      '/api/vote/voter-of-item',
      queryParameters: {'id': voteItemId, 'page': page},
    );
    return _ensureSuccess(_asMap(response.data), '获取投票明细失败');
  }

  // ==========================
  // 11. 推广
  // ==========================

  /// 推广列表（首页侧栏）。
  Future<List<Map<String, dynamic>>> getPromotions() async {
    final response = await _dio.get('/api/promotion/list');
    final data = _ensureSuccess(_asMap(response.data), '获取推广列表失败');
    final list = data['data'];
    if (list is List) {
      return [
        for (final item in list)
          if (item is Map) item.cast<String, dynamic>(),
      ];
    }
    return const [];
  }

  // ==========================
  // 辅助方法
  // ==========================

  void _requireNodeSeek(String feature) {
    if (!_nodeSeekApiOnly) {
      throw UnsupportedError('当前站点不支持 NodeSeek 专属功能: $feature');
    }
  }

  Map<String, dynamic> _asMap(Object? data) => NodeSeekService.asJsonMap(data);

  Map<String, dynamic> _ensureSuccess(
    Map<String, dynamic> data,
    String fallbackMessage,
  ) {
    if (data['success'] == false) {
      throw Exception(data['message']?.toString() ?? fallbackMessage);
    }
    return data;
  }
}
