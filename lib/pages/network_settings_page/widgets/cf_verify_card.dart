import 'package:app_icons/app_icons.dart';
import 'package:flutter/services.dart';
import 'package:m3e_ui/m3e_ui.dart';
import 'package:material_ui/material_ui.dart';

import '../../../l10n/s.dart';
import '../../../services/cf_challenge_service.dart';
import '../../../services/toast_service.dart';
import '../../../widgets/common/cf_verification_dialog.dart';

/// Cloudflare 验证设置卡片（自动验证开关 + 细粒度手动验证反馈）。
class CfVerifyCard extends StatefulWidget {
  const CfVerifyCard({super.key});

  @override
  State<CfVerifyCard> createState() => _CfVerifyCardState();
}

class _CfVerifyCardState extends State<CfVerifyCard> {
  final CfChallengeService _cfService = CfChallengeService();
  bool _autoVerifyEnabled = true;
  bool _verifying = false;

  @override
  void initState() {
    super.initState();
    _loadPreference();
  }

  Future<void> _loadPreference() async {
    await _cfService.ensurePrefsLoaded();
    if (!mounted) return;
    setState(() {
      _autoVerifyEnabled = _cfService.isAutoVerifyEnabled;
    });
  }

  Future<void> _toggleAutoVerify(bool value) async {
    HapticFeedback.selectionClick();
    setState(() => _autoVerifyEnabled = value);
    await _cfService.setAutoVerifyEnabled(value);
  }

  Future<void> _showManualVerify(BuildContext context) async {
    if (_verifying) return;
    setState(() => _verifying = true);
    try {
      final outcome = await _cfService.showManualVerifyDetailed(
        context,
        forceForeground: true,
      );
      if (!context.mounted) return;

      switch (outcome) {
        case CfVerifyOutcome.verified:
          ToastService.showSuccess(S.current.cfDialog_reachedOrigin);
        case CfVerifyOutcome.noChallengeObserved:
          ToastService.showInfo(S.current.cfDialog_noChallengeObserved);
        case CfVerifyOutcome.cooldown:
          ToastService.showInfo(S.current.cf_cooldown);
        case CfVerifyOutcome.noContext:
          ToastService.showError(S.current.cf_cannotOpenVerifyPage);
        case CfVerifyOutcome.cancelled:
          ToastService.showInfo(S.current.cf_userCancelled);
        case CfVerifyOutcome.failed:
          final stage =
              _cfService.lastErrorMessage ??
              _cfService.lastErrorCode ??
              _cfService.stateNotifier.value.name;
          ToastService.showError(S.current.cfDialog_failedWithStage(stage));
      }
    } finally {
      if (mounted) setState(() => _verifying = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final scheme = Theme.of(context).colorScheme;

    return SegmentedCardGroup(
      children: [
        M3eSwitchListTile(
          key: const ValueKey('cf-auto-verify-toggle'),
          secondary: Icon(
            Symbols.auto_awesome_rounded,
            color: scheme.primary,
          ),
          title: Text(l10n.cfDialog_autoVerifyTitle),
          subtitle: Text(l10n.cfDialog_autoVerifyDesc),
          value: _autoVerifyEnabled,
          onChanged: _toggleAutoVerify,
        ),
        ListTile(
          key: const ValueKey('cf-manual-verify-tile'),
          leading: const CloudflareMark(size: 24),
          title: Text(l10n.cf_securityVerifyTitle),
          subtitle: Text(l10n.error_securityChallenge),
          trailing: _verifying
              ? const SizedBox.square(
                  dimension: 20,
                  child: M3eCircularProgress(size: 20, strokeWidth: 2.2),
                )
              : FilledButton.tonal(
                  onPressed: () => _showManualVerify(context),
                  child: Text(l10n.cfDialog_manualVerifyAction),
                ),
          onTap: _verifying ? null : () => _showManualVerify(context),
        ),
      ],
    );
  }
}
