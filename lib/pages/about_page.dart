import 'dart:io';

import 'package:app_icons/app_icons.dart';
import 'package:common_ui/common_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:m3e_ui/m3e_ui.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:url_launcher/url_launcher.dart';

import '../constants.dart';
import '../l10n/s.dart';
import '../providers/theme_provider.dart';
import '../services/apk_download_service.dart';
import '../services/cf_challenge_logger.dart';
import '../services/toast_service.dart';
import '../services/update_service.dart';
import '../theme/app_colors.dart';
import '../utils/dialog_utils.dart';
import '../widgets/download_progress_dialog.dart';
import '../widgets/update_dialog.dart';
import 'app_logs_page.dart';

class AboutPage extends ConsumerStatefulWidget {
  const AboutPage({super.key});

  @override
  ConsumerState<AboutPage> createState() => _AboutPageState();
}

class _AboutPageState extends ConsumerState<AboutPage> {
  late UpdateService _updateService;
  String _version = '0.1.0';
  int _versionTapCount = 0;
  DateTime? _lastVersionTapTime;
  bool _developerMode = false;
  bool _checkBetaUpdates = false;
  String? _githubProxy;
  bool _initialized = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_initialized) return;
    _initialized = true;
    final prefs = ref.read(sharedPreferencesProvider);
    _updateService = UpdateService(prefs: prefs);
    _githubProxy = _updateService.getGithubProxy();
    _checkBetaUpdates = _updateService.getCheckBetaUpdates();
    _loadVersion();
    _loadDeveloperMode();
  }

  void _onVersionTap() {
    final now = DateTime.now();
    if (_lastVersionTapTime != null &&
        now.difference(_lastVersionTapTime!) > const Duration(seconds: 2)) {
      _versionTapCount = 0;
    }
    _lastVersionTapTime = now;
    _versionTapCount++;

    if (_versionTapCount == 7) {
      _versionTapCount = 0;
      _enableDeveloperMode();
    }
  }

  Future<void> _enableDeveloperMode() async {
    final prefs = await SharedPreferences.getInstance();
    final alreadyEnabled = prefs.getBool('developer_mode') ?? false;
    if (alreadyEnabled) {
      if (mounted) setState(() => _developerMode = true);
      ToastService.showInfo(S.current.about_developerModeAlreadyEnabled);
      return;
    }
    await _setDeveloperMode(true);
  }

  Future<void> _setDeveloperMode(bool enabled) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool('developer_mode', enabled);
    if (!enabled) {
      await CfChallengeLogger.clear();
    }
    await CfChallengeLogger.setEnabled(enabled);
    if (mounted) {
      setState(() => _developerMode = enabled);
    }
    ToastService.showSuccess(
      enabled
          ? S.current.about_developerModeEnabled
          : S.current.about_developerModeClosed,
    );
  }

  Future<void> _loadVersion() async {
    final version = await _updateService.getCurrentVersion();
    if (!mounted) return;
    setState(() {
      _version = version;
      _checkBetaUpdates = _updateService.getCheckBetaUpdates(
        currentVersion: version,
      );
    });
  }

  Future<void> _loadDeveloperMode() async {
    final prefs = await SharedPreferences.getInstance();
    final enabled = prefs.getBool('developer_mode') ?? false;
    if (mounted) {
      setState(() => _developerMode = enabled);
    }
  }

  Future<void> _toggleBetaUpdates(bool enabled) async {
    HapticFeedback.selectionClick();
    await _updateService.setCheckBetaUpdates(enabled);
    if (mounted) {
      setState(() => _checkBetaUpdates = enabled);
    }
  }

  Future<void> _showGithubProxyDialog() async {
    final controller = TextEditingController(text: _githubProxy ?? '');
    String? errorText;
    try {
      final result = await showAppDialog<String?>(
        context: context,
        builder: (ctx) => StatefulBuilder(
          builder: (ctx, setDialogState) => AlertDialog(
            title: Text(ctx.l10n.settingsExportUx_githubProxy),
            content: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  ctx.l10n.settingsExportUx_githubProxyDesc,
                  style: Theme.of(ctx).textTheme.bodySmall?.copyWith(
                    color: Theme.of(ctx).colorScheme.onSurfaceVariant,
                  ),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: controller,
                  autofocus: true,
                  keyboardType: TextInputType.url,
                  decoration: InputDecoration(
                    hintText: ctx.l10n.settingsExportUx_githubProxyHint,
                    errorText: errorText,
                    border: const OutlineInputBorder(),
                    isDense: true,
                  ),
                ),
              ],
            ),
            actions: [
              if ((_githubProxy ?? '').isNotEmpty)
                TextButton(
                  onPressed: () => Navigator.pop(ctx, ''),
                  child: Text(ctx.l10n.settingsExportUx_clear),
                ),
              TextButton(
                onPressed: () => Navigator.pop(ctx),
                child: Text(ctx.l10n.common_cancel),
              ),
              FilledButton(
                onPressed: () {
                  final raw = controller.text.trim();
                  if (!UpdateService.isValidGithubProxy(raw)) {
                    setDialogState(
                      () => errorText =
                          ctx.l10n.settingsExportUx_githubProxyInvalid,
                    );
                    return;
                  }
                  Navigator.pop(ctx, raw);
                },
                child: Text(ctx.l10n.common_confirm),
              ),
            ],
          ),
        ),
      );
      if (result == null) return;
      await _updateService.setGithubProxy(result);
      final normalized = _updateService.getGithubProxy();
      if (mounted) {
        setState(() => _githubProxy = normalized);
      }
      ToastService.showSuccess(
        normalized == null
            ? S.current.settingsExportUx_githubProxyCleared
            : S.current.settingsExportUx_githubProxySaved,
      );
    } finally {
      Future.delayed(const Duration(milliseconds: 300), controller.dispose);
    }
  }

  Future<void> _checkForUpdate() async {
    if (!mounted) return;

    showAppDialog(
      context: context,
      barrierDismissible: false,
      builder: (context) => const Center(
        child: Card(
          child: Padding(
            padding: EdgeInsets.all(24.0),
            child: CircularProgressIndicator(),
          ),
        ),
      ),
    );

    try {
      final updateInfo = await _updateService.checkForUpdate();

      if (!mounted) return;
      Navigator.of(context, rootNavigator: true).pop();

      if (updateInfo.hasUpdate) {
        showAppDialog(
          context: context,
          builder: (dialogContext) => UpdateDialog(
            updateInfo: updateInfo,
            onUpdate: () {
              Navigator.of(dialogContext).pop();
              _handleUpdate(updateInfo);
            },
            onCancel: () => Navigator.of(dialogContext).pop(),
            onOpenReleasePage: () {
              Navigator.of(dialogContext).pop();
              _openInBrowser(updateInfo.releaseUrl);
            },
          ),
        );
      } else {
        _showNoUpdateDialog(updateInfo.currentVersion);
      }
    } catch (e) {
      if (!mounted) return;
      Navigator.of(context, rootNavigator: true).pop();
      _showErrorDialog(e.toString());
    }
  }

  Future<void> _handleUpdate(UpdateInfo updateInfo) async {
    if (Platform.isAndroid) {
      await _startInAppDownload(updateInfo);
    } else {
      _openInBrowser(updateInfo.releaseUrl);
    }
  }

  Future<void> _startInAppDownload(UpdateInfo updateInfo) async {
    final apkAsset = await _updateService.getMatchingApkAsset(updateInfo);

    if (apkAsset == null) {
      _openInBrowser(updateInfo.releaseUrl);
      return;
    }

    if (!mounted) return;

    showAppDialog(
      context: context,
      barrierDismissible: false,
      builder: (context) => DownloadProgressDialog(
        asset: apkAsset,
        downloadService: ApkDownloadService(),
      ),
    );
  }

  void _openInBrowser(String url) {
    launchUrl(Uri.parse(url), mode: LaunchMode.externalApplication);
  }

  void _showNoUpdateDialog(String currentVersion) {
    showAppDialog(
      context: context,
      builder: (context) => AlertDialog(
        icon: Icon(
          Symbols.check_circle_rounded,
          size: 48,
          color: context.appColors.green,
        ),
        title: Text(context.l10n.about_latestVersion),
        content: Text(context.l10n.about_noUpdateContent(currentVersion)),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: Text(context.l10n.common_ok),
          ),
        ],
      ),
    );
  }

  void _showErrorDialog(String error) {
    showAppDialog(
      context: context,
      builder: (context) => AlertDialog(
        icon: Icon(
          Symbols.error_rounded,
          size: 48,
          color: context.appColors.red,
        ),
        title: Text(context.l10n.about_checkUpdateFailed),
        content: Text(context.l10n.about_checkUpdateError(error)),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: Text(context.l10n.common_confirm),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final l10n = context.l10n;

    return Scaffold(
      appBar: AppBar(title: Text(l10n.about_title), centerTitle: true),
      body: ListView(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
        children: [
          const SizedBox(height: 24),
          Center(
            child: SizedBox(
              width: 96,
              height: 96,
              child: Image.asset(
                'assets/images/nodeseek_logo.png',
                fit: BoxFit.contain,
              ),
            ),
          ),
          const SizedBox(height: 16),
          Center(
            child: Column(
              children: [
                Text(
                  AppConstants.appName,
                  style: theme.textTheme.headlineMedium?.copyWith(
                    fontWeight: FontWeight.bold,
                    color: theme.colorScheme.onSurface,
                  ),
                ),
                const SizedBox(height: 6),
                GestureDetector(
                  onTap: _onVersionTap,
                  child: Text(
                    'Version $_version',
                    style: theme.textTheme.bodyMedium?.copyWith(
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 32),

          _buildSectionTitle(context, l10n.about_info),
          const SizedBox(height: 8),
          SegmentedCardGroup(
            children: [
              ListTile(
                key: const ValueKey('about_check_update'),
                leading: const Icon(Symbols.update_rounded),
                title: Text(l10n.about_checkUpdate),
                trailing: const Icon(Symbols.chevron_right_rounded, size: 20),
                onTap: _checkForUpdate,
              ),
              M3eSwitchListTile(
                key: const ValueKey('about_beta_updates'),
                secondary: const Icon(Symbols.science_rounded),
                title: Text(l10n.settingsExportUx_betaUpdates),
                subtitle: Text(l10n.settingsExportUx_betaUpdatesDesc),
                value: _checkBetaUpdates,
                onChanged: _toggleBetaUpdates,
              ),
              ListTile(
                key: const ValueKey('about_github_proxy'),
                leading: const Icon(Symbols.swap_horiz_rounded),
                title: Text(l10n.settingsExportUx_githubProxy),
                subtitle: Text(
                  _githubProxy ?? l10n.settingsExportUx_githubProxyUnset,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                trailing: const Icon(Symbols.chevron_right_rounded, size: 20),
                onTap: _showGithubProxyDialog,
              ),
              ListTile(
                key: const ValueKey('about_licenses'),
                leading: const Icon(Symbols.description_rounded),
                title: Text(l10n.about_openSourceLicense),
                trailing: const Icon(Symbols.chevron_right_rounded, size: 20),
                onTap: () => showLicensePage(
                  context: context,
                  applicationName: AppConstants.appName,
                  applicationVersion: _version,
                  applicationLegalese: l10n.about_legalese,
                ),
              ),
            ],
          ),

          const SizedBox(height: 24),
          _buildSectionTitle(context, l10n.about_develop),
          const SizedBox(height: 8),
          SegmentedCardGroup(
            children: [
              if (_developerMode)
                M3eSwitchListTile(
                  key: const ValueKey('about_dev_mode'),
                  secondary: const Icon(Symbols.developer_mode_rounded),
                  title: Text(l10n.about_developerMode),
                  subtitle: Text(l10n.about_tapToDisableDeveloperMode),
                  value: true,
                  onChanged: (value) {
                    if (!value) {
                      HapticFeedback.selectionClick();
                      _setDeveloperMode(false);
                    }
                  },
                ),
              ListTile(
                key: const ValueKey('about_source'),
                leading: const Icon(Symbols.code_rounded),
                title: Text(l10n.about_sourceCode),
                subtitle: const Text('GitHub'),
                trailing: const Icon(Symbols.chevron_right_rounded, size: 20),
                onTap: () => launchUrl(
                  Uri.parse('https://github.com/yreidev/fluxseek'),
                  mode: LaunchMode.externalApplication,
                ),
              ),
              ListTile(
                key: const ValueKey('about_logs'),
                leading: const Icon(Symbols.article_rounded),
                title: Text(l10n.about_appLogs),
                trailing: const Icon(Symbols.chevron_right_rounded, size: 20),
                onTap: () => Navigator.push(
                  context,
                  InteractionPageRoute(builder: (_) => const AppLogsPage()),
                ),
              ),
              ListTile(
                key: const ValueKey('about_feedback'),
                leading: const Icon(Symbols.bug_report_rounded),
                title: Text(l10n.about_feedback),
                trailing: const Icon(Symbols.chevron_right_rounded, size: 20),
                onTap: () => launchUrl(
                  Uri.parse('https://github.com/yreidev/fluxseek/issues'),
                  mode: LaunchMode.externalApplication,
                ),
              ),
            ],
          ),

          const SizedBox(height: 36),
          Center(
            child: Text(
              'Made with Flutter & \u2764\uFE0F',
              style: theme.textTheme.labelMedium?.copyWith(
                color: theme.colorScheme.outline,
              ),
            ),
          ),
          const SizedBox(height: 20),
        ],
      ),
    );
  }

  Widget _buildSectionTitle(BuildContext context, String title) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 4),
      child: Text(
        title,
        style: Theme.of(context).textTheme.labelLarge?.copyWith(
          color: Theme.of(context).colorScheme.primary,
          fontWeight: FontWeight.bold,
        ),
      ),
    );
  }
}
