import 'package:app_icons/app_icons.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../l10n/s.dart';
import '../providers/core_providers.dart';
import '../services/local_bookmark_service.dart';
import '../services/notion/notion_bookmark_auto_sync.dart';
import '../services/notion/notion_bookmark_backend.dart';
import '../services/notion/notion_config.dart';
import '../services/notion/notion_sync_service.dart';
import '../services/toast_service.dart';
import '../utils/time_utils.dart';

/// Account-scoped Notion bookmark sync settings page.
class NotionSettingsPage extends ConsumerStatefulWidget {
  const NotionSettingsPage({super.key});

  @override
  ConsumerState<NotionSettingsPage> createState() => _NotionSettingsPageState();
}

class _NotionSettingsPageState extends ConsumerState<NotionSettingsPage> {
  final _tokenController = TextEditingController();
  final _databaseIdController = TextEditingController();

  bool _enabled = false;
  bool _syncContent = true;
  bool _autoSyncEnabled = false;
  int _autoSyncIntervalMinutes = 30;
  bool _obscureToken = true;
  DateTime? _lastSyncAt;

  bool _loading = true;
  bool _testing = false;
  bool _syncing = false;
  bool _saving = false;
  String _accountKey = LocalBookmarkService.anonymousAccountKey;

  static const _intervalOptions = [15, 30, 60, 180];

  @override
  void initState() {
    super.initState();
    _loadConfig();
  }

  @override
  void dispose() {
    _tokenController.dispose();
    _databaseIdController.dispose();
    super.dispose();
  }

  String _resolveAccountKey() {
    final user = ref.read(currentUserProvider).value;
    if (user == null) return LocalBookmarkService.anonymousAccountKey;
    return LocalBookmarkService.normalizeAccountKey(
      user.id > 0 ? 'user:${user.id}' : 'name:${user.username}',
    );
  }

  Future<void> _loadConfig() async {
    _accountKey = _resolveAccountKey();
    final cfg = await NotionConfigStore.instance.load(_accountKey);
    if (!mounted) return;
    setState(() {
      _enabled = cfg.enabled;
      _tokenController.text = cfg.token;
      _databaseIdController.text = cfg.databaseId;
      _syncContent = cfg.syncContent;
      _autoSyncEnabled = cfg.autoSyncEnabled;
      _autoSyncIntervalMinutes = cfg.autoSyncIntervalMinutes;
      _lastSyncAt = cfg.lastSyncAt;
      _loading = false;
    });
  }

  NotionConfig _buildDraftConfig() {
    return NotionConfig(
      enabled: _enabled,
      token: _tokenController.text.trim(),
      databaseId: _databaseIdController.text.trim(),
      syncContent: _syncContent,
      autoSyncEnabled: _autoSyncEnabled,
      autoSyncIntervalMinutes: _autoSyncIntervalMinutes,
      lastSyncAt: _lastSyncAt,
    );
  }

  Future<void> _save() async {
    if (_saving) return;
    setState(() => _saving = true);
    try {
      await NotionConfigStore.instance.save(_accountKey, _buildDraftConfig());
      NotionBookmarkBackend.clearSchemaCache();
      await NotionBookmarkAutoSync.instance.onAccountChanged(_accountKey);
      ToastService.showSuccess(S.current.notion_saved);
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _testConnection() async {
    final cfg = _buildDraftConfig();
    if (!cfg.isConfigured) {
      ToastService.showInfo(S.current.notion_notConfigured);
      return;
    }
    setState(() => _testing = true);
    try {
      final dbTitle = await NotionSyncService.instance.testConnection(cfg);
      ToastService.showSuccess(S.current.notion_testSuccess(dbTitle));
    } catch (e) {
      ToastService.showError(S.current.notion_testFailed('$e'));
    } finally {
      if (mounted) setState(() => _testing = false);
    }
  }

  Future<void> _syncNow() async {
    final cfg = _buildDraftConfig();
    if (!cfg.isConfigured) {
      ToastService.showInfo(S.current.notion_notConfigured);
      return;
    }
    setState(() => _syncing = true);
    try {
      await NotionConfigStore.instance.save(_accountKey, cfg);
      await LocalBookmarkService.instance.switchAccount(_accountKey);
      final report = await NotionSyncService.instance.syncAll(
        accountKey: _accountKey,
        configOverride: cfg,
        incremental: true,
      );
      final refreshed = await NotionConfigStore.instance.load(_accountKey);
      if (mounted) {
        setState(() => _lastSyncAt = refreshed.lastSyncAt);
      }
      if (report.hasChanges) {
        ToastService.showSuccess(
          S.current.notion_syncComplete(
            report.uploaded,
            report.downloaded,
            report.contentSynced,
          ),
        );
      } else {
        ToastService.showInfo(S.current.notion_syncNoChanges);
      }
    } catch (e) {
      ToastService.showError(S.current.notion_syncFailed('$e'));
    } finally {
      if (mounted) setState(() => _syncing = false);
    }
  }

  Future<void> _clearToken() async {
    await NotionConfigStore.instance.clearToken(_accountKey);
    NotionBookmarkBackend.clearSchemaCache();
    if (!mounted) return;
    setState(() => _tokenController.clear());
    ToastService.showSuccess(S.current.notion_tokenCleared);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final l10n = context.l10n;

    return Scaffold(
      appBar: AppBar(
        title: Text(l10n.notion_title),
        actions: [
          TextButton(
            onPressed: _saving || _loading ? null : _save,
            child: Text(l10n.common_save),
          ),
        ],
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : ListView(
              padding: const EdgeInsets.all(16),
              children: [
                Card(
                  child: Column(
                    children: [
                      SwitchListTile(
                        title: Text(l10n.notion_enable),
                        subtitle: Text(
                          _lastSyncAt != null
                              ? l10n.notion_lastSync(
                                  TimeUtils.formatDetailTime(_lastSyncAt!),
                                )
                              : l10n.notion_neverSynced,
                        ),
                        value: _enabled,
                        onChanged: (v) => setState(() => _enabled = v),
                      ),
                      const Divider(height: 1),
                      SwitchListTile(
                        title: Text(l10n.notion_syncContent),
                        value: _syncContent,
                        onChanged: (v) => setState(() => _syncContent = v),
                      ),
                      const Divider(height: 1),
                      SwitchListTile(
                        title: Text(l10n.notion_autoSync),
                        value: _autoSyncEnabled,
                        onChanged: (v) => setState(() => _autoSyncEnabled = v),
                      ),
                      if (_autoSyncEnabled)
                        Padding(
                          padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
                          child: Row(
                            children: [
                              Expanded(
                                child: Text(
                                  l10n.notion_autoSyncInterval,
                                  style: theme.textTheme.bodyMedium,
                                ),
                              ),
                              DropdownButton<int>(
                                value:
                                    _intervalOptions.contains(
                                      _autoSyncIntervalMinutes,
                                    )
                                    ? _autoSyncIntervalMinutes
                                    : 30,
                                items: _intervalOptions
                                    .map(
                                      (m) => DropdownMenuItem<int>(
                                        value: m,
                                        child: Text(
                                          l10n.notion_intervalMinutes(m),
                                        ),
                                      ),
                                    )
                                    .toList(),
                                onChanged: (v) {
                                  if (v != null) {
                                    setState(
                                      () => _autoSyncIntervalMinutes = v,
                                    );
                                  }
                                },
                              ),
                            ],
                          ),
                        ),
                    ],
                  ),
                ),
                const SizedBox(height: 16),
                Card(
                  child: Padding(
                    padding: const EdgeInsets.all(16),
                    child: Column(
                      children: [
                        TextField(
                          controller: _tokenController,
                          obscureText: _obscureToken,
                          decoration: InputDecoration(
                            labelText: l10n.notion_tokenLabel,
                            hintText: l10n.notion_tokenHint,
                            prefixIcon: const Icon(Symbols.key_rounded),
                            suffixIcon: IconButton(
                              onPressed: () => setState(
                                () => _obscureToken = !_obscureToken,
                              ),
                              icon: Icon(
                                _obscureToken
                                    ? Symbols.visibility_off_rounded
                                    : Symbols.visibility_rounded,
                              ),
                            ),
                            border: const OutlineInputBorder(),
                          ),
                        ),
                        const SizedBox(height: 12),
                        TextField(
                          controller: _databaseIdController,
                          decoration: InputDecoration(
                            labelText: l10n.notion_databaseIdLabel,
                            hintText: l10n.notion_databaseIdHint,
                            prefixIcon: const Icon(Symbols.table_chart_rounded),
                            border: const OutlineInputBorder(),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: 12),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 4),
                  child: Text(
                    l10n.notion_securityHint,
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                  ),
                ),
                const SizedBox(height: 20),
                Wrap(
                  spacing: 12,
                  runSpacing: 12,
                  children: [
                    OutlinedButton.icon(
                      onPressed: _testing ? null : _testConnection,
                      icon: _testing
                          ? const SizedBox(
                              width: 16,
                              height: 16,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            )
                          : const Icon(Symbols.network_check_rounded),
                      label: Text(l10n.notion_testConnection),
                    ),
                    FilledButton.icon(
                      onPressed: _syncing ? null : _syncNow,
                      icon: _syncing
                          ? const SizedBox(
                              width: 16,
                              height: 16,
                              child: CircularProgressIndicator(
                                strokeWidth: 2,
                                color: Colors.white,
                              ),
                            )
                          : const Icon(Symbols.sync_rounded),
                      label: Text(l10n.notion_syncNow),
                    ),
                    TextButton.icon(
                      onPressed: _clearToken,
                      icon: Icon(
                        Symbols.delete_rounded,
                        color: theme.colorScheme.error,
                      ),
                      label: Text(
                        l10n.notion_clearToken,
                        style: TextStyle(color: theme.colorScheme.error),
                      ),
                    ),
                  ],
                ),
              ],
            ),
    );
  }
}
