import 'package:app_icons/app_icons.dart';
import 'package:material_ui/material_ui.dart';

import '../../l10n/s.dart';
import '../../services/draft_controller.dart';

/// 在「更多」按钮右上角亮 6px 红点，仅在草稿保存失败时提示用户关注。
class ComposerDraftAttention extends StatelessWidget {
  final ValueNotifier<DraftSaveStatus> statusNotifier;
  final Widget child;

  const ComposerDraftAttention({
    super.key,
    required this.statusNotifier,
    required this.child,
  });

  @override
  Widget build(BuildContext context) {
    final errorColor = Theme.of(context).colorScheme.error;

    return ValueListenableBuilder<DraftSaveStatus>(
      valueListenable: statusNotifier,
      builder: (context, status, inner) {
        final needsAttention = status == DraftSaveStatus.error;
        return Stack(
          clipBehavior: Clip.none,
          children: [
            inner!,
            if (needsAttention)
              Positioned(
                top: 8,
                right: 8,
                child: IgnorePointer(
                  child: Container(
                    width: 6,
                    height: 6,
                    decoration: BoxDecoration(
                      color: errorColor,
                      shape: BoxShape.circle,
                    ),
                  ),
                ),
              ),
          ],
        );
      },
      child: child,
    );
  }
}

/// 收纳进「更多」菜单中的实时草稿状态条目（NodeSeek 官方站诚实展示「仅本机」）
class ComposerDraftMenuEntry extends StatelessWidget {
  final ValueNotifier<DraftSaveStatus> statusNotifier;
  final bool isLocalOnly;

  const ComposerDraftMenuEntry({
    super.key,
    required this.statusNotifier,
    required this.isLocalOnly,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final l10n = context.l10n;

    return ValueListenableBuilder<DraftSaveStatus>(
      valueListenable: statusNotifier,
      builder: (context, status, _) {
        final (icon, color, label) = switch (status) {
          DraftSaveStatus.idle => (
            Symbols.drafts_rounded,
            cs.onSurfaceVariant,
            l10n.readerEditorUx_draftStatusIdle,
          ),
          DraftSaveStatus.pending => (
            Symbols.schedule_rounded,
            cs.onSurfaceVariant,
            l10n.readerEditorUx_draftStatusPending,
          ),
          DraftSaveStatus.saving => (
            Symbols.sync_rounded,
            cs.primary,
            l10n.readerEditorUx_draftStatusSaving,
          ),
          DraftSaveStatus.localOnly => (
            Symbols.phone_android_rounded,
            cs.onSurfaceVariant,
            l10n.readerEditorUx_draftLocalOnlySaved,
          ),
          DraftSaveStatus.saved => (
            Symbols.cloud_done_rounded,
            cs.primary,
            l10n.readerEditorUx_draftStatusSaved,
          ),
          DraftSaveStatus.error => (
            Symbols.error_rounded,
            cs.error,
            isLocalOnly
                ? l10n.readerEditorUx_draftLocalSaveFailed
                : l10n.readerEditorUx_draftStatusError,
          ),
        };

        return Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 18, color: color),
            const SizedBox(width: 12),
            Flexible(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    label,
                    style: theme.textTheme.bodyMedium?.copyWith(
                      color: status == DraftSaveStatus.error
                          ? cs.error
                          : cs.onSurface,
                    ),
                  ),
                  if (isLocalOnly)
                    Text(
                      l10n.readerEditorUx_draftLocalBadge,
                      style: theme.textTheme.labelSmall?.copyWith(
                        color: cs.onSurfaceVariant,
                      ),
                    ),
                ],
              ),
            ),
          ],
        );
      },
    );
  }
}
