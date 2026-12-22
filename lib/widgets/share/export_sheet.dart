import 'package:app_icons/app_icons.dart';
import 'package:common_ui/common_ui.dart' show GlassRecipe, GlassSurface;
import 'package:m3e_ui/m3e_ui.dart';
import 'package:material_ui/material_ui.dart';

import '../../l10n/s.dart';
import '../../models/topic.dart';
import '../../services/toast_service.dart';
import '../../utils/dialog_utils.dart';
import '../../utils/export_utils.dart';
import '../../utils/share_utils.dart';

/// 3 段式文章导出面板：范围（M3eButtonGroup）/ 格式（M3eButtonGroup）/ 去向（SegmentedCardGroup）。
class ExportSheet extends StatefulWidget {
  final TopicDetail detail;

  const ExportSheet({super.key, required this.detail});

  static Future<void> show(BuildContext context, TopicDetail detail) {
    return showAppBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (context) => ExportSheet(detail: detail),
    );
  }

  @override
  State<ExportSheet> createState() => _ExportSheetState();
}

class _ExportSheetState extends State<ExportSheet> {
  ExportScope _scope = ExportScope.firstPostOnly;
  ExportFormat _format = ExportFormat.markdown;
  bool _isExporting = false;
  ExportDestination? _activeDestination;
  int _progress = 0;
  int _total = 0;

  int get _totalPostsCount => widget.detail.postStream.stream.length;

  bool get _willBeLimited =>
      _format == ExportFormat.markdown &&
      _scope == ExportScope.allPosts &&
      _totalPostsCount > ExportUtils.maxMarkdownPosts;

  Future<void> _exportTo(ExportDestination destination) async {
    if (_isExporting) return;
    setState(() {
      _isExporting = true;
      _activeDestination = destination;
      _progress = 0;
      _total = 0;
    });

    try {
      await ExportUtils.exportTopicWithResult(
        detail: widget.detail,
        scope: _scope,
        format: _format,
        destination: destination,
        onProgress: (current, total) {
          if (mounted) {
            setState(() {
              _progress = current;
              _total = total;
            });
          }
        },
      );
      if (mounted) {
        if (destination == ExportDestination.localBookmark) {
          ToastService.showSuccess(S.current.settingsExportUx_bookmarkSaved);
        } else if (destination == ExportDestination.notion) {
          ToastService.showSuccess(S.current.settingsExportUx_notionExported);
        }
        Navigator.pop(context);
      }
    } catch (e) {
      if (mounted) {
        ToastService.showError(S.current.export_failed('$e'));
      }
    } finally {
      if (mounted) {
        setState(() {
          _isExporting = false;
          _activeDestination = null;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final l10n = context.l10n;
    final bottomPadding = MediaQuery.of(context).padding.bottom;

    final showSave = ShareUtils.canSaveToPublicDownloads();
    final showSaveAs = ShareUtils.supportsSeparateSaveAs();

    final radius = BorderRadius.vertical(top: context.shapes.radius(24));
    final shape = RoundedSuperellipseBorder(borderRadius: radius);

    return ClipRSuperellipse(
      borderRadius: radius,
      child: GlassSurface(
        recipe: GlassRecipe.sheet,
        shape: shape,
        child: Material(
          type: MaterialType.transparency,
          child: SafeArea(
        child: SingleChildScrollView(
          padding: EdgeInsets.fromLTRB(16, 0, 16, 16 + bottomPadding),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // 顶部拖动条
              Center(
                child: Container(
                  margin: const EdgeInsets.symmetric(vertical: 12),
                  width: 40,
                  height: 4,
                  decoration: BoxDecoration(
                    color: theme.colorScheme.onSurfaceVariant.withValues(
                      alpha: 0.3,
                    ),
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
              ),

              Text(
                l10n.export_title,
                style: theme.textTheme.titleLarge?.copyWith(
                  fontWeight: FontWeight.w600,
                ),
              ),
              const SizedBox(height: 20),

              // 1. 导出范围
              Text(
                l10n.export_range,
                style: theme.textTheme.titleSmall?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
              const SizedBox(height: 8),
              M3eButtonGroup<ExportScope>(
                selected: _scope,
                onSelected: (value) {
                  if (!_isExporting) setState(() => _scope = value);
                },
                items: [
                  M3eButtonGroupItem(
                    value: ExportScope.firstPostOnly,
                    icon: const Icon(Symbols.article_rounded, size: 18),
                    label: Text(l10n.export_firstPostOnly),
                  ),
                  M3eButtonGroupItem(
                    value: ExportScope.allPosts,
                    icon: const Icon(Symbols.forum_rounded, size: 18),
                    label: Text(l10n.common_all),
                  ),
                ],
              ),
              const SizedBox(height: 18),

              // 2. 导出格式
              Text(
                l10n.export_format,
                style: theme.textTheme.titleSmall?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
              const SizedBox(height: 8),
              M3eButtonGroup<ExportFormat>(
                selected: _format,
                onSelected: (value) {
                  if (!_isExporting) setState(() => _format = value);
                },
                items: const [
                  M3eButtonGroupItem(
                    value: ExportFormat.markdown,
                    icon: Icon(Symbols.code_rounded, size: 18),
                    label: Text('MD'),
                  ),
                  M3eButtonGroupItem(
                    value: ExportFormat.html,
                    icon: Icon(Symbols.html_rounded, size: 18),
                    label: Text('HTML'),
                  ),
                ],
              ),

              if (_willBeLimited) ...[
                const SizedBox(height: 10),
                Row(
                  children: [
                    Icon(
                      Symbols.info_rounded,
                      size: 14,
                      color: theme.colorScheme.primary,
                    ),
                    const SizedBox(width: 6),
                    Expanded(
                      child: Text(
                        l10n.export_markdownLimit(ExportUtils.maxMarkdownPosts),
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: theme.colorScheme.primary,
                        ),
                      ),
                    ),
                  ],
                ),
              ],

              const SizedBox(height: 20),

              // 3. 导出方式（SegmentedCardGroup）
              Text(
                l10n.settingsExportUx_destTitle,
                style: theme.textTheme.titleSmall?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
              const SizedBox(height: 8),
              SegmentedCardGroup(
                children: [
                  if (showSave)
                    _buildDestinationTile(
                      theme,
                      destination: ExportDestination.save,
                      icon: Symbols.save_alt_rounded,
                      title: l10n.settingsExportUx_destSave,
                      subtitle: l10n.settingsExportUx_destSaveDesc,
                    ),
                  if (showSaveAs)
                    _buildDestinationTile(
                      theme,
                      destination: ExportDestination.saveAs,
                      icon: Symbols.drive_file_move_rounded,
                      title: l10n.settingsExportUx_destSaveAs,
                      subtitle: l10n.settingsExportUx_destSaveAsDesc,
                    ),
                  _buildDestinationTile(
                    theme,
                    destination: ExportDestination.share,
                    icon: Symbols.share_rounded,
                    title: l10n.settingsExportUx_destShare,
                    subtitle: l10n.settingsExportUx_destShareDesc,
                  ),
                  _buildDestinationTile(
                    theme,
                    destination: ExportDestination.localBookmark,
                    icon: Symbols.bookmark_add_rounded,
                    title: l10n.settingsExportUx_destLocalBookmark,
                    subtitle: l10n.settingsExportUx_destLocalBookmarkDesc,
                  ),
                  _buildDestinationTile(
                    theme,
                    destination: ExportDestination.notion,
                    icon: Symbols.table_chart_rounded,
                    title: l10n.settingsExportUx_destNotion,
                    subtitle: l10n.settingsExportUx_destNotionDesc,
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
        ),
      ),
    );
  }

  Widget _buildDestinationTile(
    ThemeData theme, {
    required ExportDestination destination,
    required IconData icon,
    required String title,
    required String subtitle,
  }) {
    final active = _isExporting && _activeDestination == destination;
    final statusText = active
        ? (_total > 0
              ? context.l10n.export_exporting(_progress, _total)
              : context.l10n.export_exportingNoProgress)
        : subtitle;

    return ListTile(
      key: ValueKey('export_dest_${destination.name}'),
      enabled: !_isExporting || active,
      leading: active
          ? const SizedBox(
              width: 22,
              height: 22,
              child: CircularProgressIndicator(strokeWidth: 2),
            )
          : Icon(icon, color: theme.colorScheme.primary),
      title: Text(title),
      subtitle: Text(statusText),
      trailing: Icon(
        Symbols.chevron_right_rounded,
        color: theme.colorScheme.outline.withValues(alpha: 0.5),
      ),
      onTap: _isExporting ? null : () => _exportTo(destination),
    );
  }
}
