import 'package:app_icons/app_icons.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../l10n/s.dart';
import '../../services/crypto_toolbox/crypto_toolbox_service.dart';
import '../../services/toast_service.dart';
import '../../utils/dialog_utils.dart';

/// 弹出划词解密/解码面板，支持复制结果与可选「引用回复」回调。
Future<void> showCryptoDecryptSheet(
  BuildContext context, {
  required String input,
  ValueChanged<String>? onQuoteReply,
}) {
  return showAppBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    builder: (ctx) => Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(ctx).bottom),
      child: CryptoDecryptSheet(input: input, onQuoteReply: onQuoteReply),
    ),
  );
}

/// 划词加解密工具面板（支持 Base64 / URL / Hex / HTML / OpenSSL `U2FsdGVkX1` / `ENC1`）
class CryptoDecryptSheet extends StatefulWidget {
  final String input;
  final ValueChanged<String>? onQuoteReply;

  const CryptoDecryptSheet({
    super.key,
    required this.input,
    this.onQuoteReply,
  });

  @override
  State<CryptoDecryptSheet> createState() => _CryptoDecryptSheetState();
}

class _CryptoDecryptSheetState extends State<CryptoDecryptSheet> {
  final _keyController = TextEditingController();
  late List<CryptoDetectionCandidate> _candidates;
  CryptoFormat? _selectedFormat;
  String? _output;
  String? _method;
  String? _error;

  @override
  void initState() {
    super.initState();
    _candidates = CryptoToolboxService.detectCandidates(widget.input);
    final top = _candidates.firstOrNull;
    _selectedFormat = top?.format;
    if (top != null && !top.format.requiresKey && top.previewOutput != null) {
      _output = top.previewOutput;
      _method = top.format.label;
    }
  }

  @override
  void dispose() {
    _keyController.dispose();
    super.dispose();
  }

  void _runDecrypt() {
    final format = _selectedFormat;
    if (format != null &&
        format.requiresKey &&
        _keyController.text.trim().isEmpty) {
      setState(() {
        _error = context.l10n.readerEditorUx_cryptoEmptyKey;
        _output = null;
      });
      return;
    }

    final result = CryptoToolboxService.decryptAuto(
      widget.input,
      passphrase: _keyController.text,
      preferredFormat: format,
    );

    setState(() {
      if (result.ok) {
        _output = result.output;
        _method = result.method ?? result.format?.label;
        _error = null;
      } else {
        _output = null;
        _method = null;
        _error = context.l10n.readerEditorUx_cryptoDecryptFailed(
          result.error ?? '',
        );
      }
    });
  }

  void _selectFormat(CryptoFormat format) {
    setState(() {
      _selectedFormat = format;
      _error = null;
    });
    if (!format.requiresKey) {
      _runDecrypt();
    } else {
      setState(() {
        _output = null;
        _method = null;
      });
    }
  }

  void _copyOutput() {
    final value = _output;
    if (value == null || value.isEmpty) return;
    Clipboard.setData(ClipboardData(text: value));
    ToastService.showSuccess(S.current.readerEditorUx_cryptoCopied);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final l10n = context.l10n;
    final needsKey = _selectedFormat?.requiresKey ?? false;

    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 20),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Icon(Symbols.lock_open_rounded, size: 20, color: cs.primary),
              const SizedBox(width: 8),
              Text(
                l10n.readerEditorUx_cryptoTitle,
                style: theme.textTheme.titleMedium?.copyWith(
                  fontWeight: FontWeight.w700,
                ),
              ),
              const Spacer(),
              IconButton(
                icon: const Icon(Symbols.close_rounded, size: 20),
                onPressed: () => Navigator.pop(context),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Text(
            l10n.readerEditorUx_cryptoInputLabel,
            style: theme.textTheme.labelSmall?.copyWith(
              color: cs.onSurfaceVariant,
            ),
          ),
          const SizedBox(height: 4),
          Container(
            padding: const EdgeInsets.all(10),
            constraints: const BoxConstraints(maxHeight: 96),
            decoration: BoxDecoration(
              color: cs.surfaceContainerLow,
              borderRadius: BorderRadius.circular(10),
              border: Border.all(
                color: cs.outlineVariant.withValues(alpha: 0.45),
              ),
            ),
            child: SingleChildScrollView(
              child: SelectableText(
                widget.input.trim(),
                style: theme.textTheme.bodySmall?.copyWith(
                  fontFamily: 'monospace',
                ),
              ),
            ),
          ),
          const SizedBox(height: 12),
          if (_candidates.isEmpty)
            Text(
              l10n.readerEditorUx_cryptoNoMatch,
              style: theme.textTheme.bodySmall?.copyWith(
                color: cs.onSurfaceVariant,
              ),
            )
          else
            Wrap(
              spacing: 8,
              runSpacing: 6,
              children: [
                for (final candidate in _candidates)
                  ChoiceChip(
                    selected: _selectedFormat == candidate.format,
                    label: Text(
                      l10n.readerEditorUx_cryptoDetected(
                        candidate.format.label,
                      ),
                    ),
                    onSelected: (_) => _selectFormat(candidate.format),
                  ),
              ],
            ),
          if (needsKey) ...[
            const SizedBox(height: 12),
            TextField(
              controller: _keyController,
              obscureText: true,
              decoration: InputDecoration(
                labelText: l10n.readerEditorUx_cryptoKeyLabel,
                hintText: l10n.readerEditorUx_cryptoKeyHint,
                border: const OutlineInputBorder(),
                isDense: true,
              ),
              onSubmitted: (_) => _runDecrypt(),
            ),
            const SizedBox(height: 8),
            FilledButton.icon(
              onPressed: _runDecrypt,
              icon: const Icon(Symbols.key_rounded, size: 18),
              label: Text(l10n.readerEditorUx_cryptoDecrypt),
            ),
          ],
          if (_error != null) ...[
            const SizedBox(height: 10),
            Text(
              _error!,
              style: theme.textTheme.bodySmall?.copyWith(color: cs.error),
            ),
          ],
          if (_output != null) ...[
            const SizedBox(height: 12),
            Row(
              children: [
                Text(
                  l10n.readerEditorUx_cryptoOutputLabel,
                  style: theme.textTheme.labelSmall?.copyWith(
                    color: cs.onSurfaceVariant,
                  ),
                ),
                if (_method != null) ...[
                  const SizedBox(width: 8),
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 6,
                      vertical: 2,
                    ),
                    decoration: BoxDecoration(
                      color: cs.primaryContainer,
                      borderRadius: BorderRadius.circular(6),
                    ),
                    child: Text(
                      _method!,
                      style: theme.textTheme.labelSmall?.copyWith(
                        fontSize: 10,
                        color: cs.onPrimaryContainer,
                      ),
                    ),
                  ),
                ],
              ],
            ),
            const SizedBox(height: 4),
            Container(
              padding: const EdgeInsets.all(10),
              constraints: const BoxConstraints(maxHeight: 160),
              decoration: BoxDecoration(
                color: cs.secondaryContainer.withValues(alpha: 0.45),
                borderRadius: BorderRadius.circular(10),
                border: Border.all(
                  color: cs.primary.withValues(alpha: 0.35),
                ),
              ),
              child: SingleChildScrollView(
                child: SelectableText(
                  _output!,
                  style: theme.textTheme.bodyMedium?.copyWith(
                    fontFamily: 'monospace',
                  ),
                ),
              ),
            ),
            const SizedBox(height: 12),
            Row(
              mainAxisAlignment: MainAxisAlignment.end,
              children: [
                if (widget.onQuoteReply != null) ...[
                  OutlinedButton.icon(
                    onPressed: () {
                      final out = _output!;
                      Navigator.pop(context);
                      widget.onQuoteReply!(out);
                    },
                    icon: const Icon(Symbols.format_quote_rounded, size: 18),
                    label: Text(l10n.readerEditorUx_cryptoQuoteReply),
                  ),
                  const SizedBox(width: 8),
                ],
                FilledButton.icon(
                  onPressed: _copyOutput,
                  icon: const Icon(Symbols.content_copy_rounded, size: 18),
                  label: Text(l10n.readerEditorUx_cryptoCopyResult),
                ),
              ],
            ),
          ],
        ],
      ),
    );
  }
}
