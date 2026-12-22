import 'dart:io';

import 'package:app_icons/app_icons.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_widget_from_html/flutter_widget_from_html.dart';
import 'package:markdown/markdown.dart' as md;
import 'package:url_launcher/url_launcher.dart';
import '../l10n/s.dart';
import '../services/apk_download_service.dart';
import '../services/update_service.dart';

class UpdateDialog extends StatelessWidget {
  final UpdateInfo updateInfo;
  final VoidCallback onUpdate;
  final VoidCallback onCancel;
  final VoidCallback? onIgnore;
  final VoidCallback? onOpenReleasePage;
  final bool hasCachedApk;
  final ApkDownloadProgress? downloadProgress;
  final VoidCallback? onCancelDownload;
  final VoidCallback? onRetry;
  final bool? isAndroidOverride;

  const UpdateDialog({
    super.key,
    required this.updateInfo,
    required this.onUpdate,
    required this.onCancel,
    this.onIgnore,
    this.onOpenReleasePage,
    this.hasCachedApk = false,
    this.downloadProgress,
    this.onCancelDownload,
    this.onRetry,
    this.isAndroidOverride,
  });

  bool get _isAndroid => isAndroidOverride ?? Platform.isAndroid;

  bool get _isBusy {
    final status = downloadProgress?.status;
    return status == ApkDownloadStatus.downloading ||
        status == ApkDownloadStatus.verifying ||
        status == ApkDownloadStatus.installing;
  }

  void _handleReleasePageFallback() {
    final openRelease = onOpenReleasePage;
    if (openRelease != null) {
      openRelease();
      return;
    }
    launchUrl(
      Uri.parse(updateInfo.releaseUrl),
      mode: LaunchMode.externalApplication,
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final size = MediaQuery.of(context).size;
    final maxContentHeight = size.height * 0.5;
    final progress = downloadProgress;

    return Dialog(
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(24)),
      elevation: 0,
      backgroundColor: Colors.transparent,
      child: Container(
        constraints: const BoxConstraints(maxWidth: 380),
        decoration: BoxDecoration(
          color: colorScheme.surface,
          borderRadius: BorderRadius.circular(24),
          boxShadow: [
            BoxShadow(
              color: Colors.black.withValues(alpha: 0.15),
              blurRadius: 25,
              offset: const Offset(0, 10),
            ),
          ],
        ),
        clipBehavior: Clip.antiAlias,
        child: Stack(
          children: [
            // Decorative Watermark (Background)
            Positioned(
              right: -30,
              top: -20,
              child: Icon(
                Symbols.rocket_launch_rounded,
                size: 200,
                color: colorScheme.primary.withValues(alpha: 0.05),
              ),
            ),

            Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                // Header (Compact)
                Padding(
                  padding: const EdgeInsets.fromLTRB(24, 24, 24, 0),
                  child: Row(
                    children: [
                      Container(
                        padding: const EdgeInsets.all(8),
                        decoration: BoxDecoration(
                          color: colorScheme.primaryContainer,
                          borderRadius: BorderRadius.circular(12),
                        ),
                        child: Icon(
                          Symbols.auto_awesome_rounded,
                          color: colorScheme.onPrimaryContainer,
                          size: 20,
                        ),
                      ),
                      const SizedBox(width: 16),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              context.l10n.update_newVersionFound,
                              style: theme.textTheme.titleMedium?.copyWith(
                                fontWeight: FontWeight.bold,
                                fontSize: 18,
                              ),
                            ),
                            const SizedBox(height: 2),
                            Row(
                              children: [
                                _buildVersionText(
                                  context,
                                  updateInfo.currentVersion,
                                  false,
                                ),
                                Padding(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 6,
                                  ),
                                  child: Icon(
                                    Symbols.arrow_right_alt_rounded,
                                    size: 16,
                                    color: colorScheme.outline,
                                  ),
                                ),
                                _buildVersionText(
                                  context,
                                  updateInfo.remoteVersion,
                                  true,
                                ),
                              ],
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),

                if (_isAndroid &&
                    hasCachedApk &&
                    (progress == null ||
                        progress.status == ApkDownloadStatus.idle))
                  Padding(
                    padding: const EdgeInsets.fromLTRB(24, 14, 24, 0),
                    child: _buildInfoBanner(
                      context,
                      icon: Symbols.verified_rounded,
                      text: context.l10n.updater_cachedApkReady,
                      background: colorScheme.secondaryContainer,
                      foreground: colorScheme.onSecondaryContainer,
                    ),
                  ),

                if (!_isAndroid)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(24, 14, 24, 0),
                    child: _buildInfoBanner(
                      context,
                      icon: Symbols.info_rounded,
                      text: context.l10n.updater_inAppUnsupported,
                      background: colorScheme.surfaceContainerHighest,
                      foreground: colorScheme.onSurfaceVariant,
                    ),
                  ),

                // Content
                if (updateInfo.releaseNotes.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 24,
                      vertical: 8,
                    ),
                    child: Text(
                      context.l10n.update_changelog,
                      style: theme.textTheme.labelMedium?.copyWith(
                        color: colorScheme.primary,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                  ),

                if (updateInfo.releaseNotes.isNotEmpty)
                  Container(
                    constraints: BoxConstraints(maxHeight: maxContentHeight),
                    child: SingleChildScrollView(
                      padding: const EdgeInsets.fromLTRB(24, 0, 24, 8),
                      child: HtmlWidget(
                        md.markdownToHtml(updateInfo.releaseNotes),
                        textStyle: theme.textTheme.bodyMedium?.copyWith(
                          color: colorScheme.onSurfaceVariant,
                          height: 1.5,
                          fontSize: 14,
                        ),
                        customStylesBuilder: (element) {
                          if (element.localName == 'ul' ||
                              element.localName == 'ol') {
                            return {'padding-left': '20px'};
                          }
                          return null;
                        },
                        onTapUrl: (url) async {
                          return await launchUrl(
                            Uri.parse(url),
                            mode: LaunchMode.externalApplication,
                          );
                        },
                      ),
                    ),
                  ),

                if (progress != null && progress.status != ApkDownloadStatus.idle)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(24, 8, 24, 4),
                    child: _buildProgressSection(context, progress),
                  ),

                // Actions
                Padding(
                  padding: const EdgeInsets.all(24),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      _buildPrimaryAction(context, progress),
                      const SizedBox(height: 12),
                      Wrap(
                        alignment: WrapAlignment.spaceBetween,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        spacing: 4,
                        runSpacing: 4,
                        children: [
                          if (onIgnore != null && !_isBusy)
                            TextButton(
                              onPressed: onIgnore,
                              style: TextButton.styleFrom(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 12,
                                  vertical: 8,
                                ),
                                foregroundColor: colorScheme.onSurfaceVariant
                                    .withValues(alpha: 0.7),
                                minimumSize: Size.zero,
                                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                              ),
                              child: Text(
                                context.l10n.update_dontRemind,
                                style: const TextStyle(fontSize: 13),
                              ),
                            ),
                          if (onOpenReleasePage != null && _isAndroid)
                            TextButton(
                              onPressed: onOpenReleasePage,
                              style: TextButton.styleFrom(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 12,
                                  vertical: 8,
                                ),
                                foregroundColor: colorScheme.primary,
                                minimumSize: Size.zero,
                                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                              ),
                              child: Text(
                                context.l10n.common_viewDetails,
                                style: const TextStyle(fontSize: 13),
                              ),
                            ),
                          TextButton(
                            onPressed: _isBusy
                                ? (onCancelDownload ?? onCancel)
                                : onCancel,
                            style: TextButton.styleFrom(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 12,
                                vertical: 8,
                              ),
                              foregroundColor: colorScheme.onSurfaceVariant,
                              minimumSize: Size.zero,
                              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                            ),
                            child: Text(
                              _isBusy
                                  ? context.l10n.common_cancel
                                  : context.l10n.common_later,
                              style: const TextStyle(fontSize: 13),
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildPrimaryAction(
    BuildContext context,
    ApkDownloadProgress? progress,
  ) {
    if (_isBusy) {
      return OutlinedButton.icon(
        onPressed: onCancelDownload,
        style: OutlinedButton.styleFrom(
          padding: const EdgeInsets.symmetric(vertical: 12),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(12),
          ),
        ),
        icon: const Icon(Symbols.close_rounded, size: 18),
        label: Text(
          context.l10n.common_cancel,
          style: const TextStyle(fontWeight: FontWeight.bold),
        ),
      );
    }

    if (progress?.status == ApkDownloadStatus.error) {
      return Row(
        children: [
          Expanded(
            child: FilledButton(
              onPressed: onRetry ?? onUpdate,
              style: FilledButton.styleFrom(
                padding: const EdgeInsets.symmetric(vertical: 12),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(12),
                ),
              ),
              child: Text(
                context.l10n.common_retry,
                style: const TextStyle(fontWeight: FontWeight.bold),
              ),
            ),
          ),
          const SizedBox(width: 8),
          IconButton.filledTonal(
            tooltip: context.l10n.updater_openReleasePage,
            onPressed: _handleReleasePageFallback,
            icon: const Icon(Symbols.open_in_new_rounded, size: 20),
          ),
        ],
      );
    }

    if (!_isAndroid) {
      return FilledButton.icon(
        onPressed: onOpenReleasePage ?? onUpdate,
        style: FilledButton.styleFrom(
          padding: const EdgeInsets.symmetric(vertical: 12),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(12),
          ),
        ),
        icon: const Icon(Symbols.open_in_new_rounded, size: 18),
        label: Text(
          context.l10n.updater_openReleasePage,
          style: const TextStyle(fontWeight: FontWeight.bold),
        ),
      );
    }

    return FilledButton(
      onPressed: onUpdate,
      style: FilledButton.styleFrom(
        padding: const EdgeInsets.symmetric(vertical: 12),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      ),
      child: Text(
        hasCachedApk
            ? context.l10n.updater_installCachedApk
            : context.l10n.update_now,
        style: const TextStyle(fontWeight: FontWeight.bold),
      ),
    );
  }

  Widget _buildInfoBanner(
    BuildContext context, {
    required IconData icon,
    required String text,
    required Color background,
    required Color foreground,
  }) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      decoration: BoxDecoration(
        color: background,
        borderRadius: BorderRadius.circular(12),
      ),
      child: Row(
        children: [
          Icon(icon, size: 16, color: foreground),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              text,
              style: Theme.of(
                context,
              ).textTheme.bodySmall?.copyWith(color: foreground),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildProgressSection(
    BuildContext context,
    ApkDownloadProgress progress,
  ) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final l10n = context.l10n;
    final isIndeterminate =
        progress.status == ApkDownloadStatus.verifying ||
        progress.status == ApkDownloadStatus.installing ||
        (progress.status == ApkDownloadStatus.downloading &&
            progress.progress <= 0);

    String statusLabel;
    Color statusColor = colorScheme.onSurfaceVariant;
    switch (progress.status) {
      case ApkDownloadStatus.downloading:
        if (progress.reusedCache) {
          statusLabel = l10n.updater_cachedApkUsed;
        } else if (progress.checksumMismatchReset) {
          statusLabel = l10n.updater_checksumMismatchRedownload;
        } else {
          statusLabel = '${progress.progress.clamp(0, 100)}%';
        }
        break;
      case ApkDownloadStatus.verifying:
        statusLabel = l10n.updater_notificationVerifying;
        break;
      case ApkDownloadStatus.installing:
        statusLabel = progress.fallbackUsed
            ? l10n.updater_fallbackSystemInstaller
            : l10n.download_installing;
        break;
      case ApkDownloadStatus.completed:
        statusLabel = l10n.download_installStarted;
        statusColor = colorScheme.primary;
        break;
      case ApkDownloadStatus.error:
        statusLabel = progress.error ?? l10n.common_error;
        statusColor = colorScheme.error;
        break;
      case ApkDownloadStatus.idle:
        statusLabel = '';
        break;
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (_isBusy) ...[
          ClipRRect(
            borderRadius: BorderRadius.circular(4),
            child: LinearProgressIndicator(
              value: isIndeterminate
                  ? null
                  : (progress.progress.clamp(0, 100) / 100),
              minHeight: 6,
            ),
          ),
          const SizedBox(height: 8),
        ],
        Text(
          statusLabel,
          style: theme.textTheme.bodySmall?.copyWith(color: statusColor),
        ),
      ],
    );
  }

  Widget _buildVersionText(BuildContext context, String version, bool isNew) {
    final colorScheme = Theme.of(context).colorScheme;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
      decoration: BoxDecoration(
        color: isNew
            ? colorScheme.primary.withValues(alpha: 0.1)
            : colorScheme.surfaceContainerHighest,
        borderRadius: BorderRadius.circular(4),
      ),
      child: Text(
        'v$version',
        style: TextStyle(
          fontSize: 12,
          fontWeight: isNew ? FontWeight.bold : FontWeight.normal,
          color: isNew ? colorScheme.primary : colorScheme.onSurfaceVariant,
        ),
      ),
    );
  }
}
