import 'package:app_icons/app_icons.dart';
import 'dart:io';

import 'package:cross_file/cross_file.dart';
import 'package:flutter/services.dart';
import 'package:m3e_ui/m3e_ui.dart';
import 'package:material_ui/material_ui.dart';
import 'package:open_filex/open_filex.dart';
import 'package:url_launcher/url_launcher.dart';

import '../l10n/s.dart';
import '../services/export_history_service.dart';
import '../services/toast_service.dart';
import '../utils/dialog_utils.dart';
import '../utils/share_utils.dart';
import '../utils/time_utils.dart';
import '../widgets/common/dismissible_popup_menu.dart';

/// 导出历史记录页面。
///
/// 支持按格式筛选、重新打开（兼容 Android `content://` URI 与远程 Notion URL）、
/// 分享、复制源链接、删除单条与清空全部。
class ExportHistoryPage extends StatefulWidget {
  const ExportHistoryPage({super.key});

  @override
  State<ExportHistoryPage> createState() => _ExportHistoryPageState();
}

class _ExportHistoryPageState extends State<ExportHistoryPage> {
  final _service = ExportHistoryService.instance;
  ExportHistoryFormat? _formatFilter;
  List<ExportHistoryRecord> _records = const [];
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _service.addListener(_onServiceChanged);
    _reload();
  }

  @override
  void dispose() {
    _service.removeListener(_onServiceChanged);
    super.dispose();
  }

  void _onServiceChanged() {
    _reload();
  }

  Future<void> _reload() async {
    final items = await _service.list(format: _formatFilter);
    if (!mounted) return;
    setState(() {
      _records = items;
      _loading = false;
    });
  }

  Future<void> _openRecord(ExportHistoryRecord record) async {
    final path = record.filePath;
    if (path != null && path.isNotEmpty) {
      if (record.isRemoteUrl) {
        final uri = Uri.tryParse(path);
        if (uri != null) {
          await launchUrl(uri, mode: LaunchMode.externalApplication);
          return;
        }
      } else if (record.isContentUri) {
        final result = await OpenFilex.open(path);
        if (result.type == ResultType.done) return;
        ToastService.showError(S.current.settingsExportUx_exportHistoryFileMissing);
        return;
      } else {
        final file = File(path);
        if (await file.exists()) {
          final result = await OpenFilex.open(path);
          if (result.type != ResultType.done) {
            await ShareUtils.shareOrSaveFile(XFile(path));
          }
          return;
        }
        ToastService.showError(S.current.settingsExportUx_exportHistoryFileMissing);
        return;
      }
    }

    if (record.sourceUrl != null && record.sourceUrl!.isNotEmpty) {
      final uri = Uri.tryParse(record.sourceUrl!);
      if (uri != null) {
        await launchUrl(uri, mode: LaunchMode.externalApplication);
        return;
      }
    }
    ToastService.showError(S.current.settingsExportUx_exportHistoryFileMissing);
  }

  Future<void> _shareRecord(ExportHistoryRecord record) async {
    final path = record.filePath;
    if (path != null && path.isNotEmpty && !record.isRemoteUrl && !record.isContentUri) {
      final file = File(path);
      if (await file.exists()) {
        await ShareUtils.shareFile(XFile(path), subject: record.topicTitle);
        return;
      }
    }
    if (record.sourceUrl != null && record.sourceUrl!.isNotEmpty) {
      await Clipboard.setData(ClipboardData(text: record.sourceUrl!));
      ToastService.showSuccess(S.current.common_linkCopied);
      return;
    }
    ToastService.showError(S.current.settingsExportUx_exportHistoryFileMissing);
  }

  void _showRecordActions(ExportHistoryRecord record) {
    final theme = Theme.of(context);
    final l10n = context.l10n;
    showAppBottomSheet<void>(
      context: context,
      showDragHandle: true,
      builder: (sheetCtx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              title: Text(
                record.topicTitle,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.titleSmall?.copyWith(
                  fontWeight: FontWeight.w600,
                ),
              ),
              subtitle: Text(_formatSubtitle(sheetCtx, record)),
            ),
            const Divider(height: 1),
            ListTile(
              leading: const Icon(Symbols.open_in_new_rounded),
              title: Text(l10n.settingsExportUx_actionOpen),
              onTap: () {
                Navigator.pop(sheetCtx);
                _openRecord(record);
              },
            ),
            ListTile(
              leading: const Icon(Symbols.share_rounded),
              title: Text(l10n.settingsExportUx_actionShare),
              onTap: () {
                Navigator.pop(sheetCtx);
                _shareRecord(record);
              },
            ),
            if (record.sourceUrl != null && record.sourceUrl!.isNotEmpty)
              ListTile(
                leading: const Icon(Symbols.content_copy_rounded),
                title: Text(l10n.common_copyLink),
                onTap: () async {
                  Navigator.pop(sheetCtx);
                  await Clipboard.setData(
                    ClipboardData(text: record.sourceUrl!),
                  );
                  ToastService.showSuccess(S.current.common_linkCopied);
                },
              ),
            ListTile(
              leading: Icon(
                Symbols.delete_rounded,
                color: theme.colorScheme.error,
              ),
              title: Text(
                l10n.settingsExportUx_actionDelete,
                style: TextStyle(color: theme.colorScheme.error),
              ),
              onTap: () async {
                Navigator.pop(sheetCtx);
                await _service.deleteById(record.id);
              },
            ),
            const SizedBox(height: 8),
          ],
        ),
      ),
    );
  }

  Future<void> _confirmClearAll() async {
    final confirmed = await showAppDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(ctx.l10n.settingsExportUx_exportHistoryClearAll),
        content: Text(ctx.l10n.settingsExportUx_exportHistoryClearConfirm),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: Text(ctx.l10n.common_cancel),
          ),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: Theme.of(ctx).colorScheme.error,
            ),
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(ctx.l10n.common_confirm),
          ),
        ],
      ),
    );
    if (confirmed == true) {
      await _service.clearAll();
    }
  }

  String _formatSubtitle(BuildContext context, ExportHistoryRecord record) {
    final fmt = switch (record.format) {
      ExportHistoryFormat.markdown => 'MD',
      ExportHistoryFormat.html => 'HTML',
      ExportHistoryFormat.notion => 'Notion',
    };
    final posts = context.l10n.settingsExportUx_exportHistoryPosts(
      record.postCount,
    );
    final time = TimeUtils.formatRelativeTime(record.exportedAt.toLocal());
    final destTag = record.isContentUri ? 'content://' : record.destination;
    return '$fmt · $posts · $destTag · $time';
  }

  (IconData, Color) _iconForFormat(
    ExportHistoryFormat format,
    ColorScheme cs,
  ) {
    return switch (format) {
      ExportHistoryFormat.markdown => (Symbols.code_rounded, cs.primary),
      ExportHistoryFormat.html => (Symbols.html_rounded, Colors.deepOrange),
      ExportHistoryFormat.notion => (Symbols.table_chart_rounded, Colors.blueGrey),
    };
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final l10n = context.l10n;

    return Scaffold(
      appBar: AppBar(
        title: Text(l10n.settingsExportUx_exportHistory),
        actions: [
          SwipeDismissiblePopupMenuButton<String>(
            icon: const Icon(Symbols.filter_list_rounded),
            onSelected: (value) {
              setState(() {
                _formatFilter = switch (value) {
                  'markdown' => ExportHistoryFormat.markdown,
                  'html' => ExportHistoryFormat.html,
                  'notion' => ExportHistoryFormat.notion,
                  _ => null,
                };
              });
              _reload();
            },
            itemBuilder: (ctx) => [
              _filterMenuItem(
                ctx,
                value: 'all',
                label: l10n.settingsExportUx_exportHistoryFilterAll,
                selected: _formatFilter == null,
              ),
              _filterMenuItem(
                ctx,
                value: 'markdown',
                label: 'Markdown',
                selected: _formatFilter == ExportHistoryFormat.markdown,
              ),
              _filterMenuItem(
                ctx,
                value: 'html',
                label: 'HTML',
                selected: _formatFilter == ExportHistoryFormat.html,
              ),
              _filterMenuItem(
                ctx,
                value: 'notion',
                label: 'Notion',
                selected: _formatFilter == ExportHistoryFormat.notion,
              ),
            ],
          ),
          if (_records.isNotEmpty)
            IconButton(
              icon: const Icon(Symbols.delete_sweep_rounded),
              tooltip: l10n.settingsExportUx_exportHistoryClearAll,
              onPressed: _confirmClearAll,
            ),
        ],
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : _records.isEmpty
          ? Center(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    Symbols.history_rounded,
                    size: 64,
                    color: theme.colorScheme.onSurfaceVariant.withValues(
                      alpha: 0.4,
                    ),
                  ),
                  const SizedBox(height: 16),
                  Text(
                    l10n.settingsExportUx_exportHistoryEmpty,
                    style: theme.textTheme.bodyLarge?.copyWith(
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                  ),
                ],
              ),
            )
          : ListView(
              padding: const EdgeInsets.all(16),
              children: [
                SegmentedCardGroup(
                  children: [
                    for (final record in _records)
                      _buildRecordTile(context, theme, record),
                  ],
                ),
              ],
            ),
    );
  }

  PopupMenuItem<String> _filterMenuItem(
    BuildContext context, {
    required String value,
    required String label,
    required bool selected,
  }) {
    return PopupMenuItem(
      value: value,
      child: Row(
        children: [
          Icon(
            selected ? Symbols.check_rounded : Symbols.circle_rounded,
            size: 18,
            color: selected
                ? Theme.of(context).colorScheme.primary
                : Theme.of(context).colorScheme.outline,
          ),
          const SizedBox(width: 8),
          Text(label),
        ],
      ),
    );
  }

  Widget _buildRecordTile(
    BuildContext context,
    ThemeData theme,
    ExportHistoryRecord record,
  ) {
    final (icon, color) = _iconForFormat(record.format, theme.colorScheme);
    return ListTile(
      key: ValueKey(record.id),
      leading: Container(
        padding: const EdgeInsets.all(8),
        decoration: BoxDecoration(
          color: color.withValues(alpha: 0.12),
          borderRadius: BorderRadius.circular(10),
        ),
        child: Icon(icon, color: color, size: 20),
      ),
      title: Text(
        record.topicTitle,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
      ),
      subtitle: Text(
        _formatSubtitle(context, record),
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
      ),
      trailing: Icon(
        Symbols.chevron_right_rounded,
        color: theme.colorScheme.outline.withValues(alpha: 0.5),
      ),
      onTap: () => _openRecord(record),
      onLongPress: () => _showRecordActions(record),
    );
  }
}
