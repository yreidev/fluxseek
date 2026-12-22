import 'dart:io';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../l10n/s.dart';
import '../../services/nodeseek/node_seek_client.dart';
import '../../services/toast_service.dart';
import '../../utils/dialog_utils.dart';

class ManualCookieLoginDialog extends StatefulWidget {
  const ManualCookieLoginDialog({super.key});

  static Future<bool> show(BuildContext context) async {
    if (!Platform.isLinux) return false;
    final result = await showAppDialog<bool>(
      context: context,
      builder: (_) => const ManualCookieLoginDialog(),
    );
    return result == true;
  }

  @override
  State<ManualCookieLoginDialog> createState() =>
      _ManualCookieLoginDialogState();
}

class _ManualCookieLoginDialogState extends State<ManualCookieLoginDialog> {
  final _controller = TextEditingController();
  bool _submitting = false;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  Future<void> _pasteFromClipboard() async {
    final data = await Clipboard.getData(Clipboard.kTextPlain);
    final text = data?.text?.trim();
    if (text == null || text.isEmpty) {
      ToastService.showError(S.current.manualCookie_emptyClipboard);
      return;
    }
    setState(() => _controller.text = text);
  }

  Future<void> _submit() async {
    final text = _controller.text.trim();
    if (text.isEmpty) {
      ToastService.showError(S.current.manualCookie_emptyInput);
      return;
    }

    setState(() => _submitting = true);
    try {
      final user = await NodeSeekClient().importBrowserCookieHeader(text);
      if (!mounted) return;
      ToastService.showSuccess(S.current.manualCookie_success(user.username));
      Navigator.of(context).pop(true);
    } catch (e) {
      if (!mounted) return;
      setState(() => _submitting = false);
      ToastService.showError(e.toString().replaceFirst('Exception: ', ''));
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    return AlertDialog(
      title: Text(l10n.manualCookie_title),
      content: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 560),
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(l10n.manualCookie_desc),
              const SizedBox(height: 12),
              TextField(
                controller: _controller,
                minLines: 5,
                maxLines: 8,
                enabled: !_submitting,
                decoration: InputDecoration(
                  border: const OutlineInputBorder(),
                  hintText: l10n.manualCookie_hint,
                ),
              ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: _submitting ? null : _pasteFromClipboard,
          child: Text(l10n.manualCookie_paste),
        ),
        TextButton(
          onPressed: _submitting
              ? null
              : () => Navigator.of(context).pop(false),
          child: Text(l10n.manualCookie_cancel),
        ),
        FilledButton(
          onPressed: _submitting ? null : _submit,
          child: _submitting
              ? const SizedBox.square(
                  dimension: 18,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : Text(l10n.manualCookie_import),
        ),
      ],
    );
  }
}
