import 'package:material_ui/material_ui.dart';

import '../../l10n/s.dart';
import '../../services/draft_controller.dart';
import '../../utils/dialog_utils.dart';

/// 标准化编辑器放弃确认弹窗。
///
/// 严格区分 NodeSeek 官方站「仅本机保存」与保存失败状态，
/// 避免在无云端草稿站点展示「云端同步/冲突覆盖」文案。
Future<bool?> confirmComposerDiscard(
  BuildContext context, {
  required DraftSaveStatus status,
  required bool isLocalOnly,
}) {
  final l10n = context.l10n;
  final message = status == DraftSaveStatus.error
      ? l10n.readerEditorUx_draftDiscardSyncErrorConfirm
      : isLocalOnly
      ? l10n.readerEditorUx_draftDiscardLocalConfirm
      : l10n.createTopic_discardPostContent;

  return showAppDialog<bool>(
    context: context,
    builder: (dialogContext) => AlertDialog(
      title: Text(dialogContext.l10n.createTopic_discardPost),
      content: Text(message),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(dialogContext, false),
          child: Text(dialogContext.l10n.common_cancel),
        ),
        FilledButton(
          style: FilledButton.styleFrom(
            backgroundColor: Theme.of(dialogContext).colorScheme.error,
            foregroundColor: Theme.of(dialogContext).colorScheme.onError,
          ),
          onPressed: () => Navigator.pop(dialogContext, true),
          child: Text(dialogContext.l10n.common_discard),
        ),
      ],
    ),
  );
}
