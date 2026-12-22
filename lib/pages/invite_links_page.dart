import 'package:app_icons/app_icons.dart';
import 'package:dio/dio.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:share_plus/share_plus.dart';

import '../constants.dart';
import '../l10n/s.dart';
import '../models/user.dart';
import '../providers/nodeseek_providers.dart';
import '../services/preloaded_data_service.dart';
import '../services/toast_service.dart';
import '../utils/time_utils.dart';

/// 邀请码页面（NodeSeek）
///
/// 对齐 docs/nodeseek-api.md §4.8：
/// - `GET /api/invite/config` 读取各支付方式（鸡腿 / 星辰）启用状态与成本
/// - `GET /api/invite/list?page={n}` 列出已购邀请码（1-based，每页 50 条）
/// - `POST /api/invite/buyOne`（`{payment: "coin" | "stardust"}`）购买邀请码
///
/// ⚠️ 购买邀请码会**立即扣除对应资产且不可撤销**，必须通过二次确认。
class InviteLinksPage extends ConsumerStatefulWidget {
  const InviteLinksPage({super.key});

  @override
  ConsumerState<InviteLinksPage> createState() => _InviteLinksPageState();
}

class _InvitePaymentOption {
  final bool enabled;
  final int? cost;

  const _InvitePaymentOption({required this.enabled, this.cost});

  bool get isAvailable => enabled && cost != null && cost! >= 0;

  factory _InvitePaymentOption.fromRaw(Object? raw) {
    if (raw is! Map) {
      return const _InvitePaymentOption(enabled: false);
    }
    final enabledRaw = raw['enabled'];
    final enabled = enabledRaw == true || enabledRaw == 1;
    return _InvitePaymentOption(
      enabled: enabled,
      cost: _parseInt(raw['cost']),
    );
  }
}

int? _parseInt(Object? value) {
  if (value == null) return null;
  if (value is int) return value;
  if (value is num) return value.toInt();
  final text = value.toString().trim();
  if (text.isEmpty) return null;
  return int.tryParse(text) ?? num.tryParse(text)?.toInt();
}

class _InviteLinksPageState extends ConsumerState<InviteLinksPage> {
  static const int _pageSize = 50;
  static const String _paymentCoin = 'coin';
  static const String _paymentStardust = 'stardust';

  bool _isLoadingConfig = false;
  bool _hasLoadedConfig = false;
  String? _configError;
  _InvitePaymentOption _coinOption = const _InvitePaymentOption(enabled: false);
  _InvitePaymentOption _stardustOption = const _InvitePaymentOption(
    enabled: false,
  );
  String _selectedPayment = _paymentCoin;

  int? _coinBalance;
  int? _stardustBalance;
  int? _userRank;
  bool _isLoadingBalances = false;

  bool _isBuying = false;

  bool _isLoadingList = false;
  bool _isLoadingMore = false;
  String? _listError;
  List<Map<String, dynamic>> _invites = const [];
  int _totalInvites = 0;
  int _currentPage = 1;
  bool _hasMore = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _loadAll());
  }

  Future<void> _loadAll() async {
    _seedBalancesFromLocal();
    await _loadConfig();
    if (!mounted) return;
    await _loadUserBalances();
    if (!mounted) return;
    await _loadInvites(page: 1);
  }

  void _seedBalancesFromLocal() {
    final user = ref.read(currentUserProvider).value;
    final preloaded = PreloadedDataService().currentUserSync;
    _coinBalance ??= user?.gamificationScore ?? _parseInt(preloaded?['coin']);
    _stardustBalance ??= _parseInt(preloaded?['stardust']);
    _userRank ??= user?.trustLevel ?? _parseInt(preloaded?['rank']);
  }

  Future<void> _loadConfig() async {
    if (_isLoadingConfig) return;
    setState(() {
      _isLoadingConfig = true;
      _configError = null;
    });
    try {
      final data = await ref.read(nodeSeekClientProvider).getInviteConfig();
      if (!mounted) return;
      if (data['success'] == false) {
        setState(() {
          _configError = data['message']?.toString() ?? '获取兑换配置失败';
        });
        return;
      }

      final payment = data['payment'];
      if (payment is! Map) {
        setState(() {
          _configError = '兑换配置格式异常';
        });
        return;
      }

      final coinOption = _InvitePaymentOption.fromRaw(payment[_paymentCoin]);
      final stardustOption = _InvitePaymentOption.fromRaw(
        payment[_paymentStardust],
      );

      var nextSelected = _selectedPayment;
      if (nextSelected == _paymentCoin && !coinOption.isAvailable) {
        if (stardustOption.isAvailable) nextSelected = _paymentStardust;
      } else if (nextSelected == _paymentStardust &&
          !stardustOption.isAvailable) {
        if (coinOption.isAvailable) nextSelected = _paymentCoin;
      }

      setState(() {
        _coinOption = coinOption;
        _stardustOption = stardustOption;
        _selectedPayment = nextSelected;
        _hasLoadedConfig = true;
        _configError = null;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _configError = _extractErrorMessage(e, fallback: '获取兑换配置失败');
      });
    } finally {
      if (mounted) setState(() => _isLoadingConfig = false);
    }
  }

  Future<void> _loadUserBalances() async {
    final user = ref.read(currentUserProvider).value;
    if (user == null || user.id <= 0 || _isLoadingBalances) return;

    setState(() => _isLoadingBalances = true);
    try {
      final response = await ref
          .read(nodeSeekClientProvider)
          .dio
          .get('/api/account/getInfo/${user.id}');
      if (!mounted) return;
      final data = response.data;
      if (data is Map && data['success'] != false) {
        final detail = data['detail'];
        if (detail is Map) {
          final coin = _parseInt(detail['coin']);
          final stardust = _parseInt(detail['stardust']);
          final rank = _parseInt(detail['rank']);
          setState(() {
            if (coin != null) _coinBalance = coin;
            if (stardust != null) _stardustBalance = stardust;
            if (rank != null) _userRank = rank;
          });
          if (coin != null && user.gamificationScore != coin) {
            final current = ref.read(currentUserProvider).value;
            if (current != null) {
              ref.read(nodeSeekClientProvider).currentUserNotifier.value =
                  current.copyWith(gamificationScore: coin);
            }
          }
        }
      }
    } catch (e) {
      _debugLog('fetch user balance failed: $e');
    } finally {
      if (mounted) setState(() => _isLoadingBalances = false);
    }
  }

  Future<void> _loadInvites({int page = 1, bool append = false}) async {
    if (append) {
      if (_isLoadingMore || _isLoadingList || !_hasMore) return;
      setState(() => _isLoadingMore = true);
    } else {
      if (_isLoadingList) return;
      setState(() {
        _isLoadingList = true;
        _listError = null;
      });
    }

    try {
      final data = await ref
          .read(nodeSeekClientProvider)
          .getMyInvites(page: page);
      if (!mounted) return;

      if (data['success'] == false) {
        final message = data['message']?.toString() ?? '获取邀请码列表失败';
        if (append) {
          ToastService.showError(message);
        } else {
          setState(() => _listError = message);
        }
        return;
      }

      final rawList = data['data'];
      final pageItems = rawList is List
          ? [
              for (final item in rawList)
                if (item is Map) item.cast<String, dynamic>(),
            ]
          : <Map<String, dynamic>>[];

      final nextItems = append
          ? _mergeInviteLists(_invites, pageItems)
          : pageItems;
      final parsedTotal = _parseInt(data['total']);
      final nextTotal = parsedTotal ?? (append ? _totalInvites : nextItems.length);
      final effectiveTotal = nextTotal < nextItems.length
          ? nextItems.length
          : nextTotal;
      final hasMore =
          pageItems.isNotEmpty &&
          pageItems.length >= _pageSize &&
          nextItems.length < effectiveTotal;

      setState(() {
        _invites = nextItems;
        _totalInvites = effectiveTotal;
        _currentPage = page;
        _hasMore = hasMore;
        _listError = null;
      });
    } catch (e) {
      if (!mounted) return;
      final message = _extractErrorMessage(e, fallback: '获取邀请码列表失败');
      _debugLog('fetch list failed: $e');
      if (append) {
        ToastService.showError(message);
      } else {
        setState(() => _listError = message);
      }
    } finally {
      if (mounted) {
        setState(() {
          if (append) {
            _isLoadingMore = false;
          } else {
            _isLoadingList = false;
          }
        });
      }
    }
  }

  List<Map<String, dynamic>> _mergeInviteLists(
    List<Map<String, dynamic>> existing,
    List<Map<String, dynamic>> incoming,
  ) {
    final merged = List<Map<String, dynamic>>.from(existing);
    final seenCodes = <String>{
      for (final item in existing)
        if (_inviteCodeOf(item).isNotEmpty) _inviteCodeOf(item),
    };
    for (final item in incoming) {
      final code = _inviteCodeOf(item);
      if (code.isNotEmpty && !seenCodes.add(code)) continue;
      merged.add(item);
    }
    return merged;
  }

  void _debugLog(String message) {
    // ignore: avoid_print
    print('[InvitePage] $message');
  }

  _InvitePaymentOption get _selectedOption =>
      _selectedPayment == _paymentStardust ? _stardustOption : _coinOption;

  String _unitLabel(String payment) =>
      payment == _paymentStardust ? '星辰' : '鸡腿';

  int? _currentBalanceFor(String payment, User? user) {
    final preloaded = PreloadedDataService().currentUserSync;
    if (payment == _paymentStardust) {
      return _stardustBalance ?? _parseInt(preloaded?['stardust']);
    }
    return _coinBalance ??
        user?.gamificationScore ??
        _parseInt(preloaded?['coin']);
  }

  int? _effectiveRank(User? user) {
    final preloaded = PreloadedDataService().currentUserSync;
    return _userRank ?? user?.trustLevel ?? _parseInt(preloaded?['rank']);
  }

  /// 处理购买按钮：**必须**先走确认对话框。
  Future<void> _onBuyPressed() async {
    final user = ref.read(currentUserProvider).value;
    if (user == null) {
      ToastService.showError(S.current.common_pleaseLogin);
      return;
    }

    final payment = _selectedPayment;
    final option = _selectedOption;
    if (!option.isAvailable) {
      ToastService.showError('当前支付方式暂不可用');
      return;
    }

    final cost = option.cost!;
    final balance = _currentBalanceFor(payment, user);
    if (balance == null) {
      ToastService.showError('暂未获取到${_unitLabel(payment)}余额，请刷新后重试');
      return;
    }

    if (balance < cost) {
      ToastService.showError(
        payment == _paymentCoin
            ? S.current.invite_insufficientCoin(cost, balance)
            : '星辰不足，需要 $cost，当前只有 $balance',
      );
      return;
    }

    final confirmed = await _showPurchaseConfirmDialog(
      payment: payment,
      currentBalance: balance,
      cost: cost,
      rank: _effectiveRank(user),
    );
    if (confirmed != true) return;

    await _performBuy(payment);
  }

  Future<bool?> _showPurchaseConfirmDialog({
    required String payment,
    required int currentBalance,
    required int cost,
    required int? rank,
  }) async {
    final theme = Theme.of(context);
    final isStardust = payment == _paymentStardust;
    final unit = _unitLabel(payment);
    final remaining = currentBalance - cost;

    final warningText = isStardust
        ? '此操作将立即扣除星辰，一经确认无法撤销！'
        : S.current.invite_buyConfirmWarning;
    final currentLabel = isStardust
        ? '当前星辰余额'
        : S.current.invite_buyConfirmCurrent;
    final noticeText = isStardust
        ? '请再次确认：邀请码一旦生成，即使未被使用也不会返还星辰。'
              '星辰兑换需达到 LV3 及以上等级，且每 7 天仅可兑换一次（以服务端校验为准）。'
        : S.current.invite_buyConfirmNotice;

    return showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => AlertDialog(
        icon: Icon(
          Symbols.warning_rounded,
          color: theme.colorScheme.error,
          size: 36,
        ),
        title: Text(S.current.invite_buyConfirmTitle),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: theme.colorScheme.errorContainer,
                borderRadius: BorderRadius.circular(8),
              ),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Icon(
                    Symbols.error_rounded,
                    size: 20,
                    color: theme.colorScheme.onErrorContainer,
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      warningText,
                      style: theme.textTheme.bodyMedium?.copyWith(
                        color: theme.colorScheme.onErrorContainer,
                        fontWeight: FontWeight.w600,
                        height: 1.4,
                      ),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 16),
            _buildDetailRow(theme, label: '支付方式', value: unit),
            const SizedBox(height: 8),
            _buildDetailRow(
              theme,
              label: currentLabel,
              value: '$currentBalance $unit',
            ),
            const SizedBox(height: 8),
            _buildDetailRow(
              theme,
              label: S.current.invite_buyConfirmCost,
              value: '-$cost $unit',
              valueColor: theme.colorScheme.error,
              valueBold: true,
            ),
            const Divider(height: 20),
            _buildDetailRow(
              theme,
              label: S.current.invite_buyConfirmRemaining,
              value: '$remaining $unit',
              valueBold: true,
            ),
            if (isStardust && rank != null && rank < 3) ...[
              const SizedBox(height: 12),
              Container(
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: theme.colorScheme.tertiaryContainer,
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Text(
                  '提示：当前账号等级为 LV$rank，可能未满足星辰兑换 LV3+ 的要求。',
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: theme.colorScheme.onTertiaryContainer,
                    height: 1.4,
                  ),
                ),
              ),
            ],
            const SizedBox(height: 12),
            Text(
              noticeText,
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
                height: 1.5,
              ),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: Text(S.current.common_cancel),
          ),
          FilledButton.tonal(
            onPressed: () => Navigator.pop(ctx, true),
            style: FilledButton.styleFrom(
              backgroundColor: theme.colorScheme.errorContainer,
              foregroundColor: theme.colorScheme.onErrorContainer,
            ),
            child: Text(S.current.invite_buyConfirmAction),
          ),
        ],
      ),
    );
  }

  Widget _buildDetailRow(
    ThemeData theme, {
    required String label,
    required String value,
    Color? valueColor,
    bool valueBold = false,
  }) {
    return Row(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: [
        Text(
          label,
          style: theme.textTheme.bodyMedium?.copyWith(
            color: theme.colorScheme.onSurfaceVariant,
          ),
        ),
        Text(
          value,
          style: theme.textTheme.titleMedium?.copyWith(
            color: valueColor ?? theme.colorScheme.onSurface,
            fontWeight: valueBold ? FontWeight.bold : FontWeight.w600,
            fontFeatures: const [FontFeature.tabularFigures()],
          ),
        ),
      ],
    );
  }

  Future<void> _performBuy(String payment) async {
    setState(() => _isBuying = true);
    try {
      final result = await ref
          .read(nodeSeekClientProvider)
          .buyInviteCode(payment: payment);
      if (!mounted) return;

      if (result['success'] == false) {
        ToastService.showError(
          result['message']?.toString() ?? S.current.invite_createFailed,
        );
        return;
      }

      final newCoin = _parseInt(result['coin']);
      final newStardust = _parseInt(result['stardust']);
      final code = (result['code'] ?? result['invite_code'])?.toString().trim();

      if (newCoin != null || newStardust != null) {
        setState(() {
          if (newCoin != null) _coinBalance = newCoin;
          if (newStardust != null) _stardustBalance = newStardust;
        });
      }

      // 同步鸡腿余额到 currentUserNotifier（立即刷新个人卡片的鸡腿数）
      if (newCoin != null) {
        final current = ref.read(currentUserProvider).value;
        if (current != null) {
          final updated = current.copyWith(gamificationScore: newCoin);
          ref.read(nodeSeekClientProvider).currentUserNotifier.value = updated;
        }
      }

      ToastService.showSuccess(S.current.invite_buySuccess);
      if (code != null && code.isNotEmpty) {
        await _showNewInviteSheet(code);
      }

      if (!mounted) return;
      await _loadInvites(page: 1);

      final missingUpdatedBalance =
          (payment == _paymentCoin && newCoin == null) ||
          (payment == _paymentStardust && newStardust == null);
      if (mounted && missingUpdatedBalance) {
        await _loadUserBalances();
      }
    } catch (e) {
      if (!mounted) return;
      ToastService.showError(
        _extractErrorMessage(e, fallback: S.current.invite_createFailed),
      );
    } finally {
      if (mounted) setState(() => _isBuying = false);
    }
  }

  String _extractErrorMessage(Object error, {required String fallback}) {
    if (error is DioException) {
      final data = error.response?.data;
      if (data is Map && data['message'] != null) {
        final msg = data['message'].toString().trim();
        if (msg.isNotEmpty) return msg;
      }
      final msg = error.message?.trim();
      if (msg != null && msg.isNotEmpty) return msg;
      return fallback;
    }
    final text = error.toString().replaceFirst(RegExp(r'^Exception:\s*'), '');
    return text.trim().isEmpty ? fallback : text.trim();
  }

  Future<void> _showNewInviteSheet(String code) async {
    final theme = Theme.of(context);
    final registerUrl = _buildRegisterUrl();
    final shareText = _buildShareText(code);

    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (ctx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Icon(
                    Symbols.check_circle_rounded,
                    fill: 1,
                    color: theme.colorScheme.primary,
                    size: 28,
                  ),
                  const SizedBox(width: 8),
                  Text(
                    S.current.invite_buySuccessTitle,
                    style: theme.textTheme.titleMedium?.copyWith(
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 16),
              _InviteCodeBlock(code: code, registerUrl: registerUrl),
              const SizedBox(height: 16),
              Row(
                children: [
                  Expanded(
                    child: OutlinedButton.icon(
                      onPressed: () {
                        Clipboard.setData(ClipboardData(text: code));
                        ToastService.showSuccess(S.current.invite_codeCopied);
                      },
                      icon: const Icon(Symbols.content_copy_rounded),
                      label: Text(S.current.invite_copyCode),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: FilledButton.icon(
                      onPressed: () {
                        SharePlus.instance.share(
                          ShareParams(
                            text: shareText,
                            subject: S.current.invite_shareSubject,
                          ),
                        );
                      },
                      icon: const Icon(Symbols.share_rounded),
                      label: Text(S.current.common_share),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  /// NodeSeek `/register.html` 不会读取 `?invite_code=` 参数，因此不拼装伪自动填充链接。
  String _buildRegisterUrl() => '${AppConstants.baseUrl}/register.html';

  String _buildShareText(String code) {
    return 'NodeSeek 邀请码：$code\n'
        '注册地址：${_buildRegisterUrl()}\n'
        '（注册页面不会自动填入邀请码，请复制后手动粘贴）';
  }

  String _inviteCodeOf(Map<String, dynamic> item) {
    return (item['code'] ?? item['invite_code'])?.toString().trim() ?? '';
  }

  bool _isInviteUsed(Map<String, dynamic> item) {
    final applied = item['applied'];
    if (applied == true || applied == 1) return true;
    final appliedText = applied?.toString().trim().toLowerCase();
    if (appliedText == 'true' || appliedText == '1') return true;
    final usedBy = item['used_by'];
    return usedBy is Map && usedBy['member_id'] != null;
  }

  String _formatCreatedAt(Object? raw) {
    if (raw == null) return '';
    DateTime? parsed;
    if (raw is int) {
      parsed = DateTime.fromMillisecondsSinceEpoch(raw, isUtc: true).toLocal();
    } else if (raw is num) {
      parsed = DateTime.fromMillisecondsSinceEpoch(
        raw.toInt(),
        isUtc: true,
      ).toLocal();
    } else {
      final text = raw.toString().trim();
      if (text.isEmpty) return '';
      parsed = TimeUtils.parseUtcTime(text);
      if (parsed == null) return text;
    }
    return TimeUtils.formatDetailTime(parsed);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final user = ref.watch(currentUserProvider).value;

    return Scaffold(
      appBar: AppBar(title: Text(context.l10n.invite_title)),
      body: RefreshIndicator(
        onRefresh: _loadAll,
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            _buildBuyCard(theme, user),
            const SizedBox(height: 16),
            _buildHistoryHeader(theme),
            const SizedBox(height: 8),
            if (_listError != null && _invites.isNotEmpty)
              _buildInlineErrorBanner(
                theme,
                message: _listError!,
                onRetry: () => _loadInvites(page: 1),
              ),
            if (_isLoadingList && _invites.isEmpty)
              const Padding(
                padding: EdgeInsets.symmetric(vertical: 40),
                child: Center(child: CircularProgressIndicator()),
              )
            else if (_listError != null && _invites.isEmpty)
              _buildListErrorState(theme, _listError!)
            else if (_invites.isEmpty)
              _buildEmptyState(theme)
            else ...[
              ..._invites.map((item) => _buildInviteCard(theme, item)),
              if (_hasMore)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 8),
                  child: Center(
                    child: OutlinedButton.icon(
                      onPressed: _isLoadingMore
                          ? null
                          : () => _loadInvites(
                              page: _currentPage + 1,
                              append: true,
                            ),
                      icon: _isLoadingMore
                          ? const SizedBox(
                              width: 16,
                              height: 16,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            )
                          : const Icon(Symbols.expand_more_rounded),
                      label: Text(
                        _isLoadingMore
                            ? '加载中...'
                            : '加载更多（${_invites.length} / $_totalInvites）',
                      ),
                    ),
                  ),
                )
              else if (_invites.length > _pageSize)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 12),
                  child: Center(
                    child: Text(
                      '已显示全部 ${_invites.length} 条记录',
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: theme.colorScheme.onSurfaceVariant,
                      ),
                    ),
                  ),
                ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _buildBuyCard(ThemeData theme, User? user) {
    final coinAvailable = _coinOption.isAvailable;
    final stardustAvailable = _stardustOption.isAvailable;
    final hasAnyOption = coinAvailable || stardustAvailable;
    final showSelector = coinAvailable && stardustAvailable;

    final payment = _selectedPayment;
    final option = _selectedOption;
    final isStardust = payment == _paymentStardust;
    final unit = _unitLabel(payment);
    final cost = option.cost;
    final balance = _currentBalanceFor(payment, user);
    final rank = _effectiveRank(user);
    final affordable = cost != null && balance != null && balance >= cost;

    return Card(
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(
                  Symbols.confirmation_number_rounded,
                  color: theme.colorScheme.primary,
                ),
                const SizedBox(width: 8),
                Text(
                  context.l10n.invite_buyTitle,
                  style: theme.textTheme.titleMedium?.copyWith(
                    fontWeight: FontWeight.bold,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),
            if (_isLoadingConfig && !_hasLoadedConfig)
              const Padding(
                padding: EdgeInsets.symmetric(vertical: 16),
                child: Row(
                  children: [
                    SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    ),
                    SizedBox(width: 10),
                    Text('正在加载兑换配置...'),
                  ],
                ),
              )
            else if (_configError != null && !_hasLoadedConfig)
              _buildConfigErrorBox(theme, _configError!)
            else if (!hasAnyOption)
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: theme.colorScheme.surfaceContainerHighest.withValues(
                    alpha: 0.45,
                  ),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Text(
                  '当前暂未开放邀请码兑换',
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
              )
            else ...[
              if (_configError != null)
                Padding(
                  padding: const EdgeInsets.only(bottom: 12),
                  child: _buildInlineErrorBanner(
                    theme,
                    message: _configError!,
                    onRetry: _loadConfig,
                  ),
                ),
              if (showSelector) ...[
                SizedBox(
                  width: double.infinity,
                  child: SegmentedButton<String>(
                    segments: [
                      ButtonSegment<String>(
                        value: _paymentCoin,
                        icon: const Icon(Symbols.restaurant_menu_rounded),
                        label: Text('鸡腿 (${_coinOption.cost})'),
                      ),
                      ButtonSegment<String>(
                        value: _paymentStardust,
                        icon: const Icon(Symbols.auto_awesome_rounded),
                        label: Text('星辰 (${_stardustOption.cost})'),
                      ),
                    ],
                    selected: {payment},
                    onSelectionChanged: _isBuying
                        ? null
                        : (selection) {
                            final next = selection.first;
                            if (next != _selectedPayment) {
                              setState(() => _selectedPayment = next);
                            }
                          },
                  ),
                ),
                const SizedBox(height: 12),
              ],
              Text(
                isStardust
                    ? '花费 $cost 星辰生成一个邀请码，可用于邀请新用户注册 NodeSeek。'
                    : context.l10n.invite_buyDescription(cost ?? 0),
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                  height: 1.5,
                ),
              ),
              if (isStardust) ...[
                const SizedBox(height: 8),
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 10,
                  ),
                  decoration: BoxDecoration(
                    color: (rank != null && rank < 3)
                        ? theme.colorScheme.tertiaryContainer
                        : theme.colorScheme.secondaryContainer.withValues(
                            alpha: 0.45,
                          ),
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Icon(
                        Symbols.info_rounded,
                        size: 18,
                        color: (rank != null && rank < 3)
                            ? theme.colorScheme.onTertiaryContainer
                            : theme.colorScheme.onSecondaryContainer,
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          rank != null && rank < 3
                              ? '星辰兑换需 LV3 及以上且每 7 天限购一次；当前为 LV$rank，可能暂不满足条件。'
                              : '星辰兑换需 LV3 及以上等级，且每 7 天仅可兑换一次（以服务端校验为准）。',
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: (rank != null && rank < 3)
                                ? theme.colorScheme.onTertiaryContainer
                                : theme.colorScheme.onSecondaryContainer,
                            height: 1.4,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
              const SizedBox(height: 8),
              Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 10,
                ),
                decoration: BoxDecoration(
                  color: theme.colorScheme.surfaceContainerHighest.withValues(
                    alpha: 0.45,
                  ),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Row(
                  children: [
                    Icon(
                      isStardust
                          ? Symbols.auto_awesome_rounded
                          : Symbols.restaurant_menu_rounded,
                      size: 18,
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                    const SizedBox(width: 8),
                    Text(
                      '${context.l10n.invite_balanceLabel}（$unit）',
                      style: theme.textTheme.bodyMedium?.copyWith(
                        color: theme.colorScheme.onSurfaceVariant,
                      ),
                    ),
                    const Spacer(),
                    if (balance == null) ...[
                      Text(
                        user == null ? '未登录' : '暂未获取',
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: theme.colorScheme.onSurfaceVariant,
                        ),
                      ),
                      if (user != null)
                        TextButton(
                          onPressed: _isLoadingBalances
                              ? null
                              : _loadUserBalances,
                          style: TextButton.styleFrom(
                            visualDensity: VisualDensity.compact,
                            padding: const EdgeInsets.symmetric(horizontal: 8),
                          ),
                          child: Text(_isLoadingBalances ? '刷新中' : '刷新'),
                        ),
                    ] else
                      Text(
                        '$balance',
                        style: theme.textTheme.titleMedium?.copyWith(
                          fontWeight: FontWeight.bold,
                          fontFeatures: const [FontFeature.tabularFigures()],
                          color: affordable
                              ? theme.colorScheme.onSurface
                              : theme.colorScheme.error,
                        ),
                      ),
                  ],
                ),
              ),
              if (user != null &&
                  balance != null &&
                  cost != null &&
                  balance < cost) ...[
                const SizedBox(height: 8),
                Text(
                  isStardust
                      ? '星辰不足，需要 $cost，当前只有 $balance'
                      : context.l10n.invite_insufficientCoin(cost, balance),
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: theme.colorScheme.error,
                  ),
                ),
              ],
              const SizedBox(height: 16),
              SizedBox(
                width: double.infinity,
                child: FilledButton.icon(
                  onPressed: (_isBuying || !option.isAvailable || !affordable)
                      ? null
                      : _onBuyPressed,
                  icon: _isBuying
                      ? const SizedBox(
                          width: 18,
                          height: 18,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Icon(Symbols.shopping_cart_rounded),
                  label: Text(
                    _isBuying
                        ? context.l10n.invite_buying
                        : (isStardust
                              ? '购买（-$cost 星辰）'
                              : context.l10n.invite_buyAction(cost ?? 0)),
                  ),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _buildConfigErrorBox(ThemeData theme, String message) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: theme.colorScheme.errorContainer.withValues(alpha: 0.7),
        borderRadius: BorderRadius.circular(8),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            message,
            style: theme.textTheme.bodyMedium?.copyWith(
              color: theme.colorScheme.onErrorContainer,
            ),
          ),
          const SizedBox(height: 8),
          TextButton.icon(
            onPressed: _isLoadingConfig ? null : _loadConfig,
            icon: const Icon(Symbols.refresh_rounded, size: 18),
            label: const Text('重试'),
          ),
        ],
      ),
    );
  }

  Widget _buildInlineErrorBanner(
    ThemeData theme, {
    required String message,
    required VoidCallback onRetry,
  }) {
    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      decoration: BoxDecoration(
        color: theme.colorScheme.errorContainer.withValues(alpha: 0.7),
        borderRadius: BorderRadius.circular(8),
      ),
      child: Row(
        children: [
          Icon(
            Symbols.error_rounded,
            size: 18,
            color: theme.colorScheme.onErrorContainer,
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              message,
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.onErrorContainer,
              ),
            ),
          ),
          TextButton(
            onPressed: onRetry,
            style: TextButton.styleFrom(visualDensity: VisualDensity.compact),
            child: const Text('重试'),
          ),
        ],
      ),
    );
  }

  Widget _buildHistoryHeader(ThemeData theme) {
    return Row(
      children: [
        Text(
          context.l10n.invite_historyTitle,
          style: theme.textTheme.titleMedium?.copyWith(
            fontWeight: FontWeight.bold,
          ),
        ),
        const SizedBox(width: 8),
        if (_totalInvites > 0)
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
            decoration: BoxDecoration(
              color: theme.colorScheme.secondaryContainer,
              borderRadius: BorderRadius.circular(999),
            ),
            child: Text(
              '$_totalInvites',
              style: theme.textTheme.labelSmall?.copyWith(
                color: theme.colorScheme.onSecondaryContainer,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
      ],
    );
  }

  Widget _buildInviteCard(ThemeData theme, Map<String, dynamic> item) {
    final code = _inviteCodeOf(item);
    final isUsed = _isInviteUsed(item);
    final usedBy = item['used_by'];
    final usedByName = usedBy is Map
        ? usedBy['member_name']?.toString().trim() ?? ''
        : '';
    final createdAtText = _formatCreatedAt(item['created_at']);

    return Card(
      margin: const EdgeInsets.only(bottom: 8),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: SelectableText(
                    code.isEmpty ? '（无效邀请码）' : code,
                    style: theme.textTheme.bodyMedium?.copyWith(
                      fontFamily: 'monospace',
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
                _StatusChip(
                  label: isUsed
                      ? context.l10n.invite_statusUsed
                      : context.l10n.invite_statusUnused,
                  color: isUsed
                      ? theme.colorScheme.secondary
                      : theme.colorScheme.primary,
                ),
              ],
            ),
            const SizedBox(height: 8),
            Row(
              children: [
                if (createdAtText.isNotEmpty) ...[
                  Icon(
                    Symbols.schedule_rounded,
                    size: 14,
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                  const SizedBox(width: 4),
                  Text(
                    createdAtText,
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                  ),
                ],
                if (isUsed && usedByName.isNotEmpty) ...[
                  const SizedBox(width: 12),
                  Icon(
                    Symbols.person_rounded,
                    size: 14,
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                  const SizedBox(width: 4),
                  Flexible(
                    child: Text(
                      usedByName,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: theme.colorScheme.onSurfaceVariant,
                      ),
                    ),
                  ),
                ],
                const Spacer(),
                if (!isUsed && code.isNotEmpty) ...[
                  IconButton(
                    visualDensity: VisualDensity.compact,
                    tooltip: context.l10n.invite_copyCode,
                    icon: const Icon(Symbols.content_copy_rounded, size: 18),
                    onPressed: () {
                      Clipboard.setData(ClipboardData(text: code));
                      ToastService.showSuccess(S.current.invite_codeCopied);
                    },
                  ),
                  IconButton(
                    visualDensity: VisualDensity.compact,
                    tooltip: S.current.common_share,
                    icon: const Icon(Symbols.share_rounded, size: 18),
                    onPressed: () {
                      SharePlus.instance.share(
                        ShareParams(
                          text: _buildShareText(code),
                          subject: S.current.invite_shareSubject,
                        ),
                      );
                    },
                  ),
                ],
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildListErrorState(ThemeData theme, String message) {
    return Card(
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          children: [
            Text(
              message,
              textAlign: TextAlign.center,
              style: theme.textTheme.bodyMedium?.copyWith(
                color: theme.colorScheme.error,
              ),
            ),
            const SizedBox(height: 12),
            OutlinedButton.icon(
              onPressed: () => _loadInvites(page: 1),
              icon: const Icon(Symbols.refresh_rounded, size: 18),
              label: const Text('重试'),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildEmptyState(ThemeData theme) {
    return Card(
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Center(
          child: Text(
            context.l10n.invite_noLinks,
            style: theme.textTheme.bodyMedium?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
        ),
      ),
    );
  }
}

class _InviteCodeBlock extends StatelessWidget {
  final String code;
  final String registerUrl;

  const _InviteCodeBlock({required this.code, required this.registerUrl});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: theme.colorScheme.surfaceContainerHighest.withValues(
          alpha: 0.45,
        ),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            S.current.invite_codeLabel,
            style: theme.textTheme.labelSmall?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
              fontWeight: FontWeight.w600,
            ),
          ),
          const SizedBox(height: 4),
          SelectableText(
            code,
            style: theme.textTheme.titleMedium?.copyWith(
              fontFamily: 'monospace',
              fontWeight: FontWeight.bold,
            ),
          ),
          const SizedBox(height: 12),
          Text(
            S.current.invite_linkLabel,
            style: theme.textTheme.labelSmall?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
              fontWeight: FontWeight.w600,
            ),
          ),
          const SizedBox(height: 4),
          SelectableText(
            registerUrl,
            style: theme.textTheme.bodySmall?.copyWith(height: 1.4),
          ),
          const SizedBox(height: 6),
          Text(
            '注册页不会自动填入邀请码，请复制上方邀请码后手动粘贴。',
            style: theme.textTheme.bodySmall?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
              height: 1.4,
            ),
          ),
        ],
      ),
    );
  }
}

class _StatusChip extends StatelessWidget {
  final String label;
  final Color color;

  const _StatusChip({required this.label, required this.color});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.15),
        borderRadius: BorderRadius.circular(999),
      ),
      child: Text(
        label,
        style: Theme.of(context).textTheme.labelSmall?.copyWith(
          color: color,
          fontWeight: FontWeight.w600,
        ),
      ),
    );
  }
}
