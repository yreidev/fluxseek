import 'dart:convert';

import 'package:crypto/crypto.dart';

/// `cf_clearance` 来源层级。
enum CfClearanceSource {
  /// 通过真实人机验证/手动或自动过盾新拿到的高权重凭证。
  verified,

  /// `/challenge` 或挑战页阶段刚签发的新凭证。
  challenge,

  /// 预热/预检阶段获得的凭证。
  preflight,

  /// 常规 WebView Cookie 同步读回的副本（可能是旧值）。
  webviewSync,
}

/// 替换闸门判定动作。
enum CfClearanceAction {
  allow,
  keepIncumbent,
  ignoreEmpty,
}

/// 在位值保护决策结果。
class CfClearanceDecision {
  const CfClearanceDecision({
    required this.action,
    required this.reason,
  });

  final CfClearanceAction action;
  final String reason;

  bool get shouldPersist => action == CfClearanceAction.allow;
}

/// `cf_clearance` 在位值保护器。
///
/// 防止旧副本或低置信度预签票顶替刚过盾的高权重 `cf_clearance`，
/// 从而显著减少「过一次盾只管一次」导致的反复弹盾。
///
/// - 30 分钟换届窗：健康在位的 `verified` 凭证在 30 分钟内拒绝被
///   `webviewSync` / `preflight` 副本静默覆盖。
/// - 2 分钟 `/challenge` 保护窗：刚通过 `/challenge` 拿到的新票在
///   2 分钟内拒绝被非 `verified` 来源替换。
/// - 撞盾立即解锁：一旦收到真实 403/429 挑战，立即解除保护窗口。
///
/// 安全约束：内部仅保存 SHA-256 摘要，绝不记录或暴露真实 Cookie 明文。
class CfClearanceAuthority {
  CfClearanceAuthority({DateTime Function()? clock})
      : _clock = clock ?? DateTime.now;

  static final CfClearanceAuthority instance = CfClearanceAuthority();

  static const Duration handoffWindow = Duration(minutes: 30);
  static const Duration challengeProtectionWindow = Duration(minutes: 2);

  final DateTime Function() _clock;

  String? _incumbentHash;
  CfClearanceSource? _incumbentSource;
  DateTime? _acquiredAt;
  bool _invalidated = false;

  bool get hasHealthyIncumbent =>
      _incumbentHash != null && !_invalidated && _acquiredAt != null;

  CfClearanceSource? get incumbentSource => _incumbentSource;
  DateTime? get acquiredAt => _acquiredAt;

  /// 记录一枚新签发的在位 `cf_clearance`（仅存 SHA-256 摘要）。
  void record(
    String value, {
    required CfClearanceSource source,
  }) {
    final trimmed = value.trim();
    if (trimmed.isEmpty) return;
    _incumbentHash = _digest(trimmed);
    _incumbentSource = source;
    _acquiredAt = _clock();
    _invalidated = false;
  }

  /// 收到真实 CF 挑战（403/429 + challenge）时立即解除在位保护。
  void markChallengeHit({String? challengedValue}) {
    if (challengedValue != null && challengedValue.trim().isNotEmpty) {
      final hash = _digest(challengedValue.trim());
      if (_incumbentHash != null && _incumbentHash != hash) {
        // 撞盾的不是当前在位值（可能是并发旧请求），保持健康在位值受保护。
        return;
      }
    }
    _invalidated = true;
  }

  /// 判断候选 `cf_clearance` 是否允许覆盖当前在位值。
  CfClearanceDecision evaluateReplacement({
    String? currentValue,
    required String? candidateValue,
    required CfClearanceSource candidateSource,
  }) {
    final candidate = candidateValue?.trim() ?? '';
    if (candidate.isEmpty) {
      return const CfClearanceDecision(
        action: CfClearanceAction.ignoreEmpty,
        reason: 'candidate_empty',
      );
    }

    final candidateHash = _digest(candidate);

    // 若调用方传入了当前存储值但权威层尚未建档，视作低权重在位值参考。
    if (_incumbentHash == null &&
        currentValue != null &&
        currentValue.trim().isNotEmpty) {
      final currentHash = _digest(currentValue.trim());
      if (currentHash == candidateHash) {
        return const CfClearanceDecision(
          action: CfClearanceAction.allow,
          reason: 'same_as_current',
        );
      }
      return const CfClearanceDecision(
        action: CfClearanceAction.allow,
        reason: 'no_protected_incumbent',
      );
    }

    if (_incumbentHash == null || _acquiredAt == null) {
      return const CfClearanceDecision(
        action: CfClearanceAction.allow,
        reason: 'no_incumbent',
      );
    }

    if (candidateHash == _incumbentHash) {
      return const CfClearanceDecision(
        action: CfClearanceAction.allow,
        reason: 'same_as_incumbent',
      );
    }

    if (_invalidated) {
      return const CfClearanceDecision(
        action: CfClearanceAction.allow,
        reason: 'incumbent_invalidated',
      );
    }

    if (candidateSource == CfClearanceSource.verified) {
      return const CfClearanceDecision(
        action: CfClearanceAction.allow,
        reason: 'candidate_verified',
      );
    }

    final age = _clock().difference(_acquiredAt!);

    if (_incumbentSource == CfClearanceSource.challenge &&
        age < challengeProtectionWindow) {
      return const CfClearanceDecision(
        action: CfClearanceAction.keepIncumbent,
        reason: 'within_challenge_protection_window',
      );
    }

    if (_incumbentSource == CfClearanceSource.verified && age < handoffWindow) {
      return const CfClearanceDecision(
        action: CfClearanceAction.keepIncumbent,
        reason: 'within_handoff_window',
      );
    }

    if (_incumbentSource == CfClearanceSource.challenge &&
        age >= challengeProtectionWindow &&
        candidateSource == CfClearanceSource.challenge) {
      return const CfClearanceDecision(
        action: CfClearanceAction.allow,
        reason: 'challenge_window_elapsed',
      );
    }

    if (age >= handoffWindow) {
      return const CfClearanceDecision(
        action: CfClearanceAction.allow,
        reason: 'handoff_window_elapsed',
      );
    }

    // 其余情况（例如 preflight 期间刚收到 challenge 新票）允许高置信来源替换。
    if (candidateSource == CfClearanceSource.challenge) {
      return const CfClearanceDecision(
        action: CfClearanceAction.allow,
        reason: 'candidate_challenge_upgrade',
      );
    }

    return const CfClearanceDecision(
      action: CfClearanceAction.allow,
      reason: 'default_allow',
    );
  }

  /// 清空记录（登出或测试重置）。
  void reset() {
    _incumbentHash = null;
    _incumbentSource = null;
    _acquiredAt = null;
    _invalidated = false;
  }

  static String _digest(String input) =>
      sha256.convert(utf8.encode(input)).toString();
}
