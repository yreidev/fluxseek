import 'dart:io';

import 'package:ai_model_manager/ai_model_manager.dart';
import 'package:app_icons/app_icons.dart';
import 'package:cross_file/cross_file.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:m3e_ui/m3e_ui.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../l10n/s.dart';
import '../providers/app_state_refresher.dart';
import '../providers/core_providers.dart';
import '../providers/preferences_provider.dart';
import '../providers/theme_provider.dart';
import '../services/app_cache_manager.dart';
import '../services/data_management/cache_size_service.dart';
import '../services/data_management/data_backup_service.dart';
import '../services/fonts/font_download_service.dart';
import '../services/toast_service.dart';
import '../utils/dialog_utils.dart';
import '../utils/share_utils.dart';

/// 6 类缓存分类枚举（Telegram 风格分段彩条 + 勾选清理）。
enum _CacheCategory {
  images(Color(0xFF4285F4), Symbols.image_rounded),
  emoji(Color(0xFF34A853), Symbols.emoji_emotions_rounded),
  avatar(Color(0xFFAB47BC), Symbols.account_circle_rounded),
  sticker(Color(0xFFFB8C00), Symbols.sticky_note_2_rounded),
  external(Color(0xFF26A69A), Symbols.public_rounded),
  other(Color(0xFF78909C), Symbols.folder_delete_rounded);

  const _CacheCategory(this.color, this.icon);

  final Color color;
  final IconData icon;
}

/// 数据管理页面（SegmentedCardGroup + 6 类缓存分段彩条 + 独立本地数据 + 安全本地备份）。
class DataManagementPage extends ConsumerStatefulWidget {
  final String? highlightId;

  const DataManagementPage({super.key, this.highlightId});

  @override
  ConsumerState<DataManagementPage> createState() => _DataManagementPageState();
}

class _DataManagementPageState extends ConsumerState<DataManagementPage> {
  final Map<String, GlobalKey> _itemKeys = {};
  String? _highlightedId;

  @override
  void initState() {
    super.initState();
    if (widget.highlightId != null) {
      _highlightedId = widget.highlightId;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        final key = _itemKeys[_highlightedId];
        if (key?.currentContext != null) {
          Scrollable.ensureVisible(
            key!.currentContext!,
            duration: const Duration(milliseconds: 300),
            curve: Curves.easeInOut,
            alignment: 0.3,
          );
        }
        Future.delayed(const Duration(seconds: 2), () {
          if (mounted) setState(() => _highlightedId = null);
        });
      });
    }
  }

  Widget _highlightWrap(ThemeData theme, String id, Widget child) {
    final key = _itemKeys.putIfAbsent(id, () => GlobalKey());
    final highlighted = _highlightedId == id;
    return AnimatedContainer(
      key: key,
      duration: const Duration(milliseconds: 450),
      color: highlighted
          ? theme.colorScheme.primaryContainer.withValues(alpha: 0.38)
          : Colors.transparent,
      child: child,
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final l10n = context.l10n;
    final clearOnExit = ref.watch(preferencesProvider).clearCacheOnExit;

    return Scaffold(
      appBar: AppBar(title: Text(l10n.dataManagement_title)),
      body: ListView(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
        children: [
          _buildSectionHeader(
            theme,
            l10n.dataManagement_cacheManagement,
            Symbols.cleaning_services_rounded,
          ),
          const SizedBox(height: 12),
          _highlightWrap(
            theme,
            'cacheManagement',
            const CacheManagementSection(),
          ),
          const SizedBox(height: 24),

          _buildSectionHeader(
            theme,
            l10n.dataManagement_autoManagement,
            Symbols.auto_delete_rounded,
          ),
          const SizedBox(height: 12),
          SegmentedCardGroup(
            children: [
              _highlightWrap(
                theme,
                'clearOnExit',
                M3eSwitchListTile(
                  secondary: Icon(
                    Symbols.auto_delete_rounded,
                    color: clearOnExit
                        ? context.emphasis.selected
                        : theme.colorScheme.onSurfaceVariant,
                  ),
                  title: Text(l10n.dataManagement_clearOnExit),
                  subtitle: Text(l10n.dataManagement_clearOnExitDesc),
                  value: clearOnExit,
                  onChanged: (value) {
                    HapticFeedback.selectionClick();
                    ref
                        .read(preferencesProvider.notifier)
                        .setClearCacheOnExit(value);
                  },
                ),
              ),
            ],
          ),
          const SizedBox(height: 24),

          _buildSectionHeader(
            theme,
            l10n.dataManagement_dataBackup,
            Symbols.backup_rounded,
          ),
          const SizedBox(height: 12),
          _highlightWrap(theme, 'dataBackup', const DataBackupSection()),
          const SizedBox(height: 24),
        ],
      ),
    );
  }

  Widget _buildSectionHeader(ThemeData theme, String title, IconData icon) {
    return Row(
      children: [
        Icon(icon, size: 18, color: context.emphasis.accent),
        const SizedBox(width: 8),
        Text(
          title,
          style: theme.textTheme.titleSmall?.copyWith(
            fontWeight: FontWeight.w500,
          ),
        ),
      ],
    );
  }
}

// ─────────────────────────────────────────────
// 6 类缓存分段彩条 + 勾选清理 + 独立本地数据区块
// ─────────────────────────────────────────────

class CacheManagementSection extends ConsumerStatefulWidget {
  const CacheManagementSection({super.key});

  @override
  ConsumerState<CacheManagementSection> createState() =>
      _CacheManagementSectionState();
}

class _CacheManagementSectionState
    extends ConsumerState<CacheManagementSection> {
  final Map<_CacheCategory, int> _sizes = {
    for (final c in _CacheCategory.values) c: -1,
  };
  final Set<_CacheCategory> _selected = _CacheCategory.values.toSet();
  int _aiChatDataSize = -1;
  int _cookieCacheSize = -1;
  int _downloadedFontsSize = -1;
  bool _isClearing = false;

  @override
  void initState() {
    super.initState();
    _loadAllSizes();
  }

  Future<void> _loadAllSizes() async {
    final prefs = ref.read(sharedPreferencesProvider);
    final tempDir = await getTemporaryDirectory();

    final results = await Future.wait([
      _dirSize(Directory(p.join(tempDir.path, AppCacheManager.key))),
      _dirSize(Directory(p.join(tempDir.path, EmojiCacheManager.key))),
      _dirSize(Directory(p.join(tempDir.path, 'avatarImageCache'))),
      _dirSize(Directory(p.join(tempDir.path, StickerCacheManager.key))),
      _dirSize(Directory(p.join(tempDir.path, ExternalImageCacheManager.key))),
      _otherTempSize(tempDir),
      CacheSizeService.getAiChatDataSize(prefs),
      CacheSizeService.getCookieCacheSize(),
      FontDownloadService.instance.getDownloadedFontsSize(),
    ]);

    if (!mounted) return;
    setState(() {
      _sizes[_CacheCategory.images] = results[0];
      _sizes[_CacheCategory.emoji] = results[1];
      _sizes[_CacheCategory.avatar] = results[2];
      _sizes[_CacheCategory.sticker] = results[3];
      _sizes[_CacheCategory.external] = results[4];
      _sizes[_CacheCategory.other] = results[5];
      _aiChatDataSize = results[6];
      _cookieCacheSize = results[7];
      _downloadedFontsSize = results[8];
    });
  }

  Future<int> _otherTempSize(Directory tempDir) async {
    var total = await _dirSize(
      Directory(p.join(tempDir.path, ShareUtils.outboxDirName)),
    );
    total += await _dirSize(Directory(p.join(tempDir.path, '.trash')));
    for (final key in [
      AppCacheManager.key,
      EmojiCacheManager.key,
      StickerCacheManager.key,
      ExternalImageCacheManager.key,
      'avatarImageCache',
    ]) {
      total += await _dirSize(Directory(p.join(tempDir.path, key, '.trash')));
    }
    return total;
  }

  Future<int> _dirSize(Directory dir) async {
    if (!await dir.exists()) return 0;
    var total = 0;
    try {
      await for (final entity in dir.list(
        recursive: true,
        followLinks: false,
      )) {
        if (entity is File) {
          try {
            total += await entity.length();
          } catch (_) {}
        }
      }
    } catch (_) {}
    return total;
  }

  Future<void> _deleteDirIfExists(Directory dir) async {
    if (await dir.exists()) {
      await dir.delete(recursive: true);
    }
  }

  int get _totalCacheBytes {
    var total = 0;
    for (final value in _sizes.values) {
      if (value > 0) total += value;
    }
    return total;
  }

  int get _selectedBytes {
    var total = 0;
    for (final cat in _selected) {
      final value = _sizes[cat] ?? 0;
      if (value > 0) total += value;
    }
    return total;
  }

  String _formatSize(int bytes) {
    if (bytes < 0) return S.current.dataManagement_calculating;
    if (bytes == 0) return S.current.dataManagement_noCache;
    return CacheSizeService.formatSize(bytes);
  }

  String _labelFor(BuildContext context, _CacheCategory cat) {
    final l10n = context.l10n;
    return switch (cat) {
      _CacheCategory.images => l10n.settingsExportUx_cacheImages,
      _CacheCategory.emoji => l10n.settingsExportUx_cacheEmoji,
      _CacheCategory.avatar => l10n.settingsExportUx_cacheAvatar,
      _CacheCategory.sticker => l10n.settingsExportUx_cacheSticker,
      _CacheCategory.external => l10n.settingsExportUx_cacheExternal,
      _CacheCategory.other => l10n.settingsExportUx_cacheOther,
    };
  }

  Future<void> _clearSelectedCategories() async {
    if (_selected.isEmpty) return;
    setState(() => _isClearing = true);
    try {
      final tempDir = await getTemporaryDirectory();
      for (final cat in _selected) {
        switch (cat) {
          case _CacheCategory.images:
            await AppCacheManager().emptyCache();
            await _deleteDirIfExists(
              Directory(p.join(tempDir.path, AppCacheManager.key)),
            );
            PaintingBinding.instance.imageCache.clear();
          case _CacheCategory.emoji:
            await EmojiCacheManager().emptyCache();
            await _deleteDirIfExists(
              Directory(p.join(tempDir.path, EmojiCacheManager.key)),
            );
          case _CacheCategory.avatar:
            await _deleteDirIfExists(
              Directory(p.join(tempDir.path, 'avatarImageCache')),
            );
          case _CacheCategory.sticker:
            await StickerCacheManager().emptyCache();
            await _deleteDirIfExists(
              Directory(p.join(tempDir.path, StickerCacheManager.key)),
            );
          case _CacheCategory.external:
            await ExternalImageCacheManager().emptyCache();
            await _deleteDirIfExists(
              Directory(p.join(tempDir.path, ExternalImageCacheManager.key)),
            );
          case _CacheCategory.other:
            await _deleteDirIfExists(
              Directory(p.join(tempDir.path, ShareUtils.outboxDirName)),
            );
            await _deleteDirIfExists(Directory(p.join(tempDir.path, '.trash')));
            for (final key in [
              AppCacheManager.key,
              EmojiCacheManager.key,
              StickerCacheManager.key,
              ExternalImageCacheManager.key,
              'avatarImageCache',
            ]) {
              await _deleteDirIfExists(
                Directory(p.join(tempDir.path, key, '.trash')),
              );
            }
        }
      }
      await _loadAllSizes();
      ToastService.showSuccess(S.current.settingsExportUx_selectedCleared);
    } catch (e) {
      ToastService.showError(S.current.common_clearFailed(e.toString()));
    } finally {
      if (mounted) setState(() => _isClearing = false);
    }
  }

  Future<void> _clearAiChatData() async {
    final confirmed = await _showConfirmDialog(
      title: S.current.dataManagement_clearAiChatTitle,
      content: S.current.dataManagement_clearAiChatContent,
    );
    if (confirmed != true) return;

    setState(() => _isClearing = true);
    try {
      final prefs = ref.read(sharedPreferencesProvider);
      await AiChatStorageService(prefs).deleteAllSessions();
      if (mounted) setState(() => _aiChatDataSize = 0);
      ToastService.showSuccess(S.current.dataManagement_aiChatCleared);
    } catch (e) {
      ToastService.showError(S.current.common_clearFailed(e.toString()));
    } finally {
      if (mounted) setState(() => _isClearing = false);
    }
  }

  Future<void> _clearCookieCache() async {
    final confirmed = await _showConfirmDialog(
      title: S.current.dataManagement_clearCookieTitle,
      content: S.current.dataManagement_clearCookieContent,
      confirmText: S.current.dataManagement_clearAndLogout,
      isDestructive: true,
    );
    if (confirmed != true) return;

    setState(() => _isClearing = true);
    try {
      await ref.read(nodeSeekClientProvider).logout(callApi: false);
      await AppStateRefresher.resetForLogout(ref);
      if (mounted) setState(() => _cookieCacheSize = 0);
      ToastService.showSuccess(S.current.dataManagement_cookieCleared);
    } catch (e) {
      ToastService.showError(S.current.common_clearFailed(e.toString()));
    } finally {
      if (mounted) setState(() => _isClearing = false);
    }
  }

  Future<void> _clearDownloadedFonts() async {
    final confirmed = await _showConfirmDialog(
      title: S.current.settingsExportUx_downloadedFonts,
      content: S.current.settingsExportUx_clearFontsConfirm,
      isDestructive: true,
    );
    if (confirmed != true) return;

    setState(() => _isClearing = true);
    try {
      await FontDownloadService.instance.deleteAllDownloadedFonts();
      if (mounted) setState(() => _downloadedFontsSize = 0);
      ToastService.showSuccess(S.current.settingsExportUx_clearFontsDone);
    } catch (e) {
      ToastService.showError(S.current.common_clearFailed(e.toString()));
    } finally {
      if (mounted) setState(() => _isClearing = false);
    }
  }

  Future<bool?> _showConfirmDialog({
    required String title,
    required String content,
    String? confirmText,
    bool isDestructive = false,
  }) {
    return showAppDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(title),
        content: Text(content),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: Text(context.l10n.common_cancel),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            style: isDestructive
                ? FilledButton.styleFrom(
                    backgroundColor: Theme.of(context).colorScheme.error,
                  )
                : null,
            child: Text(confirmText ?? context.l10n.common_confirm),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final l10n = context.l10n;
    final sortedCategories = _CacheCategory.values.toList()
      ..sort((a, b) => (_sizes[b] ?? -1).compareTo(_sizes[a] ?? -1));

    final positiveTotal = _totalCacheBytes;
    final activeSegments = [
      for (final cat in sortedCategories)
        if ((_sizes[cat] ?? 0) > 0) (cat, _sizes[cat]!),
    ];

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // 6 类缓存分段彩条
        SegmentedCardGroup(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 16, 16, 14),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          l10n.dataManagement_clearAllCache,
                          style: theme.textTheme.titleSmall?.copyWith(
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                      Text(
                        _formatSize(positiveTotal),
                        style: theme.textTheme.titleSmall?.copyWith(
                          color: theme.colorScheme.primary,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  ClipRSuperellipse(
                    borderRadius: context.shapes.borderRadius(8),
                    child: Container(
                      height: 12,
                      color: theme.colorScheme.surfaceContainerHighest,
                      child: activeSegments.isEmpty
                          ? null
                          : Row(
                              children: [
                                for (final (cat, bytes) in activeSegments)
                                  Expanded(
                                    flex: bytes.clamp(1, 1 << 30),
                                    child: AnimatedContainer(
                                      duration: const Duration(
                                        milliseconds: 220,
                                      ),
                                      color: _selected.contains(cat)
                                          ? cat.color
                                          : cat.color.withValues(alpha: 0.25),
                                    ),
                                  ),
                              ],
                            ),
                    ),
                  ),
                ],
              ),
            ),
            for (final cat in sortedCategories)
              CheckboxListTile(
                key: ValueKey('cache_cat_${cat.name}'),
                value: _selected.contains(cat),
                secondary: Container(
                  padding: const EdgeInsets.all(6),
                  decoration: ShapeDecoration(
                    color: cat.color.withValues(alpha: 0.14),
                    shape: RoundedSuperellipseBorder(
                      borderRadius: context.shapes.borderRadius(8),
                    ),
                  ),
                  child: Icon(cat.icon, color: cat.color, size: 18),
                ),
                title: Text(_labelFor(context, cat)),
                subtitle: Text(_formatSize(_sizes[cat] ?? -1)),
                activeColor: cat.color,
                onChanged: _isClearing
                    ? null
                    : (checked) {
                        HapticFeedback.selectionClick();
                        setState(() {
                          if (checked == true) {
                            _selected.add(cat);
                          } else {
                            _selected.remove(cat);
                          }
                        });
                      },
              ),
            Padding(
              padding: const EdgeInsets.all(12),
              child: FilledButton.icon(
                onPressed: _isClearing || _selected.isEmpty || _selectedBytes <= 0
                    ? null
                    : _clearSelectedCategories,
                icon: _isClearing
                    ? const SizedBox(
                        width: 16,
                        height: 16,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Icon(Symbols.cleaning_services_rounded),
                label: Text(
                  '${l10n.settingsExportUx_clearSelected(_selected.length)} · ${_formatSize(_selectedBytes)}',
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 20),

        // 独立本地数据区块（Cookie / AI / 已下载字体 — 不随一键清缓存误删）
        Padding(
          padding: const EdgeInsets.only(bottom: 10),
          child: Row(
            children: [
              Icon(
                Symbols.shield_rounded,
                size: 18,
                color: context.emphasis.accent,
              ),
              const SizedBox(width: 8),
              Text(
                l10n.settingsExportUx_localDataSection,
                style: theme.textTheme.titleSmall?.copyWith(
                  fontWeight: FontWeight.w500,
                ),
              ),
            ],
          ),
        ),
        SegmentedCardGroup(
          children: [
            ListTile(
              key: const ValueKey('local_ai_chat'),
              leading: const Icon(Symbols.smart_toy_rounded),
              title: Text(l10n.dataManagement_aiChatData),
              subtitle: Text(_formatSize(_aiChatDataSize)),
              trailing: TextButton(
                onPressed: _isClearing || _aiChatDataSize <= 0
                    ? null
                    : _clearAiChatData,
                child: Text(l10n.common_clear),
              ),
            ),
            ListTile(
              key: const ValueKey('local_cookies'),
              leading: const Icon(Symbols.cookie_rounded),
              title: Text(l10n.dataManagement_cookieCache),
              subtitle: Text(_formatSize(_cookieCacheSize)),
              trailing: TextButton(
                onPressed: _isClearing || _cookieCacheSize <= 0
                    ? null
                    : _clearCookieCache,
                child: Text(l10n.common_clear),
              ),
            ),
            ListTile(
              key: const ValueKey('local_fonts'),
              leading: const Icon(Symbols.font_download_rounded),
              title: Text(l10n.settingsExportUx_downloadedFonts),
              subtitle: Text(
                '${_formatSize(_downloadedFontsSize)} · ${l10n.settingsExportUx_downloadedFontsDesc}',
              ),
              trailing: TextButton(
                onPressed: _isClearing || _downloadedFontsSize <= 0
                    ? null
                    : _clearDownloadedFonts,
                child: Text(l10n.common_clear),
              ),
            ),
          ],
        ),
      ],
    );
  }
}

// ─────────────────────────────────────────────
// 数据备份区块（敏感信息警告 + 仅保存本地）
// ─────────────────────────────────────────────

class DataBackupSection extends ConsumerWidget {
  const DataBackupSection({super.key});

  Future<void> _exportData(BuildContext context, WidgetRef ref) async {
    final l10n = context.l10n;
    final confirmed = await showAppDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        icon: Icon(
          Symbols.warning_rounded,
          size: 40,
          color: Theme.of(ctx).colorScheme.error,
        ),
        title: Text(ctx.l10n.settingsExportUx_backupWarnTitle),
        content: Text(ctx.l10n.settingsExportUx_backupWarnBody),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: Text(ctx.l10n.common_cancel),
          ),
          FilledButton.icon(
            onPressed: () => Navigator.pop(ctx, true),
            icon: const Icon(Symbols.save_alt_rounded, size: 18),
            label: Text(ctx.l10n.settingsExportUx_backupSaveLocal),
          ),
        ],
      ),
    );
    if (confirmed != true) return;

    try {
      final prefs = ref.read(sharedPreferencesProvider);
      final filePath = await DataBackupService.exportToFile(prefs);
      final fileName = p.basename(filePath);
      final outboxFile = await ShareUtils.createOutboxFile(fileName);
      await File(filePath).copy(outboxFile.path);
      // 严禁弹出系统分享面板，仅保存至本地。
      await ShareUtils.saveFile(
        XFile(outboxFile.path, mimeType: 'application/json'),
        fileName: fileName,
      );
    } catch (e) {
      ToastService.showError(l10n.dataManagement_exportFailed(e.toString()));
    }
  }

  Future<void> _importData(BuildContext context, WidgetRef ref) async {
    try {
      final files = await FilePicker.pickFiles(
        type: FileType.custom,
        allowedExtensions: ['json'],
      );
      if (files.isEmpty) return;

      final filePath = files.single.path;
      if (filePath == null) return;

      final backup = await DataBackupService.parseBackupFile(filePath);
      final data = backup['data'] as Map<String, dynamic>;
      final apiKeys = backup['apiKeys'] as Map<String, dynamic>?;
      final appVersion =
          backup['appVersion'] as String? ?? S.current.common_unknown;
      final exportTime =
          backup['exportTime'] as String? ?? S.current.common_unknown;

      if (!context.mounted) return;

      final details = StringBuffer()
        ..writeln(S.current.dataManagement_backupSource(appVersion))
        ..writeln(S.current.dataManagement_exportTime(exportTime))
        ..writeln(S.current.dataManagement_settingsCount(data.length));
      if (apiKeys != null && apiKeys.isNotEmpty) {
        details.writeln(S.current.dataManagement_apiKeysCount(apiKeys.length));
      }
      details.write('\n${S.current.dataManagement_importWarning}');

      final confirmed = await showAppDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: Text(S.current.dataManagement_confirmImport),
          content: Text(details.toString()),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: Text(ctx.l10n.common_cancel),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: Text(S.current.dataManagement_importAndRestart),
            ),
          ],
        ),
      );
      if (confirmed != true) return;

      final prefs = ref.read(sharedPreferencesProvider);
      await DataBackupService.importData(prefs, backup);
      ToastService.showSuccess(S.current.dataManagement_importSuccess);
    } on FormatException catch (e) {
      ToastService.showError(e.message);
    } catch (e) {
      ToastService.showError(
        S.current.dataManagement_importFailed(e.toString()),
      );
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    return SegmentedCardGroup(
      children: [
        ListTile(
          key: const ValueKey('backup_export'),
          leading: const Icon(Symbols.save_alt_rounded),
          title: Text(context.l10n.dataManagement_exportData),
          subtitle: Text(context.l10n.dataManagement_exportDesc),
          trailing: Icon(
            Symbols.chevron_right_rounded,
            color: theme.colorScheme.outline.withValues(alpha: 0.4),
            size: 20,
          ),
          onTap: () => _exportData(context, ref),
        ),
        ListTile(
          key: const ValueKey('backup_import'),
          leading: const Icon(Symbols.download_rounded),
          title: Text(context.l10n.dataManagement_importData),
          subtitle: Text(context.l10n.dataManagement_importDesc),
          trailing: Icon(
            Symbols.chevron_right_rounded,
            color: theme.colorScheme.outline.withValues(alpha: 0.4),
            size: 20,
          ),
          onTap: () => _importData(context, ref),
        ),
      ],
    );
  }
}
