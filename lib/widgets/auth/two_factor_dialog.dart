import 'package:flutter/services.dart';
import 'package:m3e_ui/m3e_ui.dart';
import 'package:material_ui/material_ui.dart';

import '../../l10n/s.dart';
import '../../utils/dialog_utils.dart';

/// 校验 6 位数字 TOTP 验证码。
String? validateOtpCode(String? value, {String invalidMessage = '请输入 6 位数字验证码'}) {
  final trimmed = value?.trim() ?? '';
  if (!RegExp(r'^\d{6}$').hasMatch(trimmed)) {
    return invalidMessage;
  }
  return null;
}

/// 弹出双因素认证（2FA）对话框。
///
/// 返回 `true` 表示验证成功，返回 `null`/`false` 表示取消或改用备用方式。
Future<bool?> showTwoFactorDialog(
  BuildContext context, {
  required Future<String?> Function(String code) onSubmit,
  VoidCallback? onFallbackToWebView,
}) {
  return showAppDialog<bool>(
    context: context,
    barrierDismissible: false,
    builder: (_) => _TwoFactorDialog(
      onSubmit: onSubmit,
      onFallbackToWebView: onFallbackToWebView,
    ),
  );
}

class _TwoFactorDialog extends StatefulWidget {
  const _TwoFactorDialog({
    required this.onSubmit,
    this.onFallbackToWebView,
  });

  final Future<String?> Function(String code) onSubmit;
  final VoidCallback? onFallbackToWebView;

  @override
  State<_TwoFactorDialog> createState() => _TwoFactorDialogState();
}

class _TwoFactorDialogState extends State<_TwoFactorDialog> {
  final _controller = TextEditingController();
  bool _submitting = false;
  String? _errorText;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  Future<void> _submit([String? raw]) async {
    if (_submitting) return;
    final code = (raw ?? _controller.text).trim();
    final err = validateOtpCode(
      code,
      invalidMessage: context.l10n.authCf_twoFactorInvalid,
    );
    if (err != null) {
      setState(() => _errorText = err);
      return;
    }

    setState(() {
      _submitting = true;
      _errorText = null;
    });
    final resultError = await widget.onSubmit(code);
    if (!mounted) return;
    if (resultError == null) {
      Navigator.of(context).pop(true);
    } else {
      setState(() {
        _submitting = false;
        _errorText = resultError;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final l10n = context.l10n;

    return AlertDialog(
      title: Text(l10n.authCf_twoFactorTitle),
      content: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 360),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              l10n.authCf_twoFactorDesc,
              style: theme.textTheme.bodyMedium?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
            const SizedBox(height: 16),
            TextField(
              controller: _controller,
              enabled: !_submitting,
              autofocus: true,
              keyboardType: TextInputType.number,
              textAlign: TextAlign.center,
              autofillHints: const [AutofillHints.oneTimeCode],
              inputFormatters: [
                FilteringTextInputFormatter.digitsOnly,
                LengthLimitingTextInputFormatter(6),
              ],
              style: theme.textTheme.headlineSmall?.copyWith(
                letterSpacing: 8,
                fontWeight: FontWeight.w700,
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
              decoration: InputDecoration(
                hintText: l10n.authCf_twoFactorHint,
                hintStyle: theme.textTheme.bodyMedium?.copyWith(
                  letterSpacing: 0,
                  fontWeight: FontWeight.w400,
                ),
                errorText: _errorText,
                border: const OutlineInputBorder(),
              ),
              onChanged: (value) {
                if (_errorText != null) {
                  setState(() => _errorText = null);
                }
                if (value.length == 6) {
                  _submit(value);
                }
              },
              onSubmitted: _submit,
            ),
            if (widget.onFallbackToWebView != null) ...[
              const SizedBox(height: 8),
              Align(
                alignment: Alignment.centerLeft,
                child: TextButton(
                  onPressed: _submitting
                      ? null
                      : () {
                          Navigator.of(context).pop(false);
                          widget.onFallbackToWebView?.call();
                        },
                  child: Text(l10n.authCf_twoFactorFallback),
                ),
              ),
            ],
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: _submitting ? null : () => Navigator.of(context).pop(false),
          child: Text(l10n.common_cancel),
        ),
        FilledButton(
          onPressed: _submitting ? null : _submit,
          child: _submitting
              ? const SizedBox.square(
                  dimension: 18,
                  child: M3eCircularProgress(size: 18, strokeWidth: 2),
                )
              : Text(l10n.authCf_twoFactorSubmit),
        ),
      ],
    );
  }
}
