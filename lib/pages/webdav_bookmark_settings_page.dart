import 'package:app_icons/app_icons.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../l10n/s.dart';
import '../providers/core_providers.dart';
import '../services/local_bookmark_service.dart';
import '../services/toast_service.dart';
import '../services/webdav/webdav_bookmark_sync_service.dart';
import '../services/webdav/webdav_config.dart';
import '../utils/time_utils.dart';

/// Account-scoped WebDAV bookmark sync settings page.
class WebDavBookmarkSettingsPage extends ConsumerStatefulWidget {
  const WebDavBookmarkSettingsPage({super.key});

  @override
  ConsumerState<WebDavBookmarkSettingsPage> createState() =>
      _WebDavBookmarkSettingsPageState();
}

class _WebDavBookmarkSettingsPageState
    extends ConsumerState<WebDavBookmarkSettingsPage> {
  final _endpointController = TextEditingController();
  final _usernameController = TextEditingController();
  final _passwordController = TextEditingController();
  final _remotePathController = TextEditingController();

  bool _enabled = false;
  bool _syncArticles = true;
  bool _obscurePassword = true;
  WebDavConflictStrategy _conflictStrategy = WebDavConflictStrategy.latestWins;
  DateTime? _lastSyncAt;

  bool _loading = true;
  bool _testing = false;
  bool _syncing = false;
  bool _saving = false;
  String _accountKey = LocalBookmarkService.anonymousAccountKey;

  @override
  void initState() {
    super.initState();
    _loadConfig();
  }

  @override
  void dispose() {
    _endpointController.dispose();
    _usernameController.dispose();
    _passwordController.dispose();
    _remotePathController.dispose();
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
    final cfg = await WebDavConfigStore.instance.load(_accountKey);
    if (!mounted) return;
    setState(() {
      _enabled = cfg.enabled;
      _endpointController.text = cfg.endpointUrl;
      _usernameController.text = cfg.username;
      _passwordController.text = cfg.password;
      _remotePathController.text = cfg.remotePath;
      _syncArticles = cfg.syncArticles;
      _conflictStrategy = cfg.conflictStrategy;
      _lastSyncAt = cfg.lastSyncAt;
      _loading = false;
    });
  }

  WebDavConfig _buildDraftConfig() {
    return WebDavConfig(
      enabled: _enabled,
      endpointUrl: _endpointController.text.trim(),
      username: _usernameController.text.trim(),
      password: _passwordController.text,
      remotePath: _remotePathController.text.trim().isEmpty
          ? WebDavConfig.defaultRemotePath
          : _remotePathController.text.trim(),
      syncArticles: _syncArticles,
      conflictStrategy: _conflictStrategy,
      lastSyncAt: _lastSyncAt,
    );
  }

  Future<void> _save() async {
    if (_saving) return;
    setState(() => _saving = true);
    try {
      await WebDavConfigStore.instance.save(_accountKey, _buildDraftConfig());
      ToastService.showSuccess(S.current.webdav_saved);
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _testConnection() async {
    final cfg = _buildDraftConfig();
    if (!cfg.isConfigured) {
      ToastService.showInfo(S.current.webdav_notConfigured);
      return;
    }
    setState(() => _testing = true);
    try {
      await WebDavBookmarkSyncService.instance.testConnection(cfg);
      ToastService.showSuccess(S.current.webdav_testSuccess);
    } catch (e) {
      ToastService.showError(S.current.webdav_testFailed('$e'));
    } finally {
      if (mounted) setState(() => _testing = false);
    }
  }

  Future<void> _syncNow() async {
    final cfg = _buildDraftConfig();
    if (!cfg.isConfigured) {
      ToastService.showInfo(S.current.webdav_notConfigured);
      return;
    }
    setState(() => _syncing = true);
    try {
      await WebDavConfigStore.instance.save(_accountKey, cfg);
      await LocalBookmarkService.instance.switchAccount(_accountKey);
      final report = await WebDavBookmarkSyncService.instance.sync(
        accountKey: _accountKey,
        configOverride: cfg,
      );
      final refreshed = await WebDavConfigStore.instance.load(_accountKey);
      if (mounted) {
        setState(() => _lastSyncAt = refreshed.lastSyncAt);
      }
      if (report.hasChanges) {
        ToastService.showSuccess(
          S.current.webdav_syncComplete(
            report.totalActive,
            report.uploadedArticles,
            report.downloadedArticles,
          ),
        );
      } else {
        ToastService.showInfo(S.current.webdav_syncNoChanges);
      }
    } catch (e) {
      ToastService.showError(S.current.webdav_syncFailed('$e'));
    } finally {
      if (mounted) setState(() => _syncing = false);
    }
  }

  Future<void> _clearCredentials() async {
    await WebDavConfigStore.instance.clearCredentials(_accountKey);
    if (!mounted) return;
    setState(() {
      _usernameController.clear();
      _passwordController.clear();
    });
    ToastService.showSuccess(S.current.webdav_credentialsCleared);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final l10n = context.l10n;

    return Scaffold(
      appBar: AppBar(
        title: Text(l10n.webdav_title),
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
                        title: Text(l10n.webdav_enable),
                        subtitle: Text(
                          _lastSyncAt != null
                              ? l10n.webdav_lastSync(
                                  TimeUtils.formatDetailTime(_lastSyncAt!),
                                )
                              : l10n.webdav_neverSynced,
                        ),
                        value: _enabled,
                        onChanged: (v) => setState(() => _enabled = v),
                      ),
                      const Divider(height: 1),
                      SwitchListTile(
                        title: Text(l10n.webdav_syncArticles),
                        value: _syncArticles,
                        onChanged: (v) => setState(() => _syncArticles = v),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 16),
                Card(
                  child: Padding(
                    padding: const EdgeInsets.all(16),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        TextField(
                          controller: _endpointController,
                          keyboardType: TextInputType.url,
                          decoration: InputDecoration(
                            labelText: l10n.webdav_endpointLabel,
                            hintText: l10n.webdav_endpointHint,
                            prefixIcon: const Icon(Symbols.cloud_rounded),
                            border: const OutlineInputBorder(),
                          ),
                        ),
                        const SizedBox(height: 12),
                        TextField(
                          controller: _usernameController,
                          decoration: InputDecoration(
                            labelText: l10n.webdav_usernameLabel,
                            prefixIcon: const Icon(Symbols.person_rounded),
                            border: const OutlineInputBorder(),
                          ),
                        ),
                        const SizedBox(height: 12),
                        TextField(
                          controller: _passwordController,
                          obscureText: _obscurePassword,
                          decoration: InputDecoration(
                            labelText: l10n.webdav_passwordLabel,
                            hintText: l10n.webdav_passwordHint,
                            prefixIcon: const Icon(Symbols.lock_rounded),
                            suffixIcon: IconButton(
                              onPressed: () => setState(
                                () => _obscurePassword = !_obscurePassword,
                              ),
                              icon: Icon(
                                _obscurePassword
                                    ? Symbols.visibility_off_rounded
                                    : Symbols.visibility_rounded,
                              ),
                            ),
                            border: const OutlineInputBorder(),
                          ),
                        ),
                        const SizedBox(height: 12),
                        TextField(
                          controller: _remotePathController,
                          decoration: InputDecoration(
                            labelText: l10n.webdav_remotePathLabel,
                            hintText: l10n.webdav_remotePathHint,
                            prefixIcon: const Icon(Symbols.folder_rounded),
                            border: const OutlineInputBorder(),
                          ),
                        ),
                        const SizedBox(height: 16),
                        Text(
                          l10n.webdav_conflictStrategy,
                          style: theme.textTheme.titleSmall,
                        ),
                        const SizedBox(height: 8),
                        SegmentedButton<WebDavConflictStrategy>(
                          segments: [
                            ButtonSegment(
                              value: WebDavConflictStrategy.latestWins,
                              label: Text(l10n.webdav_conflictLatest),
                            ),
                            ButtonSegment(
                              value: WebDavConflictStrategy.preferLocal,
                              label: Text(l10n.webdav_conflictLocal),
                            ),
                            ButtonSegment(
                              value: WebDavConflictStrategy.preferRemote,
                              label: Text(l10n.webdav_conflictRemote),
                            ),
                          ],
                          selected: {_conflictStrategy},
                          onSelectionChanged: (selected) {
                            setState(() => _conflictStrategy = selected.first);
                          },
                        ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: 12),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 4),
                  child: Text(
                    l10n.webdav_securityHint,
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
                      label: Text(l10n.webdav_testConnection),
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
                      label: Text(l10n.webdav_syncNow),
                    ),
                    TextButton.icon(
                      onPressed: _clearCredentials,
                      icon: Icon(
                        Symbols.delete_rounded,
                        color: theme.colorScheme.error,
                      ),
                      label: Text(
                        l10n.webdav_clearCredentials,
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
