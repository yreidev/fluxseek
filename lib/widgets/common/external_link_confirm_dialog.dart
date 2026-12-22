import 'package:app_icons/app_icons.dart';
import 'package:common_ui/common_ui.dart' show GlassRecipe, GlassSurfaceFrame;
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../config/site_customization.dart';
import '../../l10n/s.dart';
import '../../services/toast_service.dart';
import '../../utils/dialog_utils.dart';

/// 外部链接打开方式选择。
enum ExternalLinkOpenChoice {
  /// 使用系统默认浏览器打开。
  systemBrowser,

  /// 使用应用内置浏览器打开。
  inAppBrowser,
}

/// 显示外部链接确认弹窗（双选：内置浏览器 / 系统浏览器，禁用下滑手势防误关）。
///
/// 返回用户本次选择的打开方式；取消或返回键关闭时返回 `null`。
Future<ExternalLinkOpenChoice?> showExternalLinkOpenDialog(
  BuildContext context,
  String url,
  LinkRiskLevel riskLevel,
) {
  return showAppBottomSheet<ExternalLinkOpenChoice>(
    context: context,
    isScrollControlled: true,
    enableDrag: false,
    backgroundColor: Colors.transparent,
    builder: (context) =>
        _ExternalLinkConfirmSheet(url: url, riskLevel: riskLevel),
  );
}

/// 显示外部链接确认对话框（向后兼容旧版返回 `bool?` 的调用方）。
///
/// 返回 `true` 表示用户确认继续访问，`false` 表示取消，`null` 表示关闭。
Future<bool?> showExternalLinkConfirmDialog(
  BuildContext context,
  String url,
  LinkRiskLevel riskLevel,
) async {
  final choice = await showExternalLinkOpenDialog(context, url, riskLevel);
  if (choice == null) return false;
  return true;
}

/// 显示链接被阻止的提示（禁用下滑防误关）。
Future<void> showLinkBlockedDialog(BuildContext context, String url) {
  return showAppBottomSheet(
    context: context,
    isScrollControlled: true,
    enableDrag: false,
    backgroundColor: Colors.transparent,
    builder: (context) => _LinkBlockedSheet(url: url),
  );
}

class _ExternalLinkConfirmSheet extends StatelessWidget {
  final String url;
  final LinkRiskLevel riskLevel;

  const _ExternalLinkConfirmSheet({required this.url, required this.riskLevel});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final l10n = context.l10n;
    final config = _getConfigForLevel(riskLevel, theme);
    final urlInfo = _parseUrl(url);

    return Padding(
      padding: const EdgeInsets.all(12),
      child: GlassSurfaceFrame(
        radius: 24,
        recipe: GlassRecipe.sheet,
        child: Material(
          type: MaterialType.transparency,
          child: SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 20, 20, 16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              // 顶部图标和标题
              Container(
                width: 56,
                height: 56,
                decoration: BoxDecoration(
                  color: config.color.withValues(alpha: 0.12),
                  shape: BoxShape.circle,
                ),
                child: Icon(config.icon, color: config.color, size: 28),
              ),
              const SizedBox(height: 16),
              Text(
                config.title,
                style: theme.textTheme.titleLarge?.copyWith(
                  fontWeight: FontWeight.w600,
                ),
              ),
              const SizedBox(height: 8),
              Text(
                config.message,
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
                textAlign: TextAlign.center,
              ),

              const SizedBox(height: 20),

              // URL 显示区域
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(16),
                decoration: BoxDecoration(
                  color: theme.colorScheme.surfaceContainerHighest,
                  borderRadius: BorderRadius.circular(14),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Icon(
                          Symbols.language_rounded,
                          size: 16,
                          color: theme.colorScheme.onSurfaceVariant,
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            urlInfo.host,
                            style: theme.textTheme.titleSmall?.copyWith(
                              fontWeight: FontWeight.w600,
                            ),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                        GestureDetector(
                          onTap: () => _copyUrl(context),
                          child: Container(
                            padding: const EdgeInsets.all(6),
                            decoration: BoxDecoration(
                              color: theme.colorScheme.surfaceContainerLow,
                              borderRadius: BorderRadius.circular(6),
                            ),
                            child: Icon(
                              Symbols.content_copy_rounded,
                              size: 16,
                              color: theme.colorScheme.onSurfaceVariant,
                            ),
                          ),
                        ),
                      ],
                    ),
                    if (urlInfo.path.isNotEmpty) ...[
                      const SizedBox(height: 8),
                      Text(
                        urlInfo.path,
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: theme.colorScheme.onSurfaceVariant,
                          fontFamily: 'monospace',
                        ),
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ],
                  ],
                ),
              ),

              if (config.warning != null) ...[
                const SizedBox(height: 12),
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: config.color.withValues(alpha: 0.08),
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(
                      color: config.color.withValues(alpha: 0.2),
                    ),
                  ),
                  child: Row(
                    children: [
                      Icon(
                        Symbols.warning_rounded,
                        color: config.color,
                        size: 20,
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Text(
                          config.warning!,
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: config.color,
                            fontWeight: FontWeight.w500,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ],

              const SizedBox(height: 20),

              // 双打开方式选择
              Row(
                children: [
                  Expanded(
                    child: FilledButton.tonalIcon(
                      key: const ValueKey('ext_link_in_app'),
                      onPressed: () => Navigator.pop(
                        context,
                        ExternalLinkOpenChoice.inAppBrowser,
                      ),
                      icon: const Icon(Symbols.tab_rounded, size: 18),
                      style: FilledButton.styleFrom(
                        padding: const EdgeInsets.symmetric(vertical: 14),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(12),
                        ),
                      ),
                      label: Text(
                        l10n.settingsExportUx_openInApp,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: FilledButton.icon(
                      key: const ValueKey('ext_link_system'),
                      onPressed: () => Navigator.pop(
                        context,
                        ExternalLinkOpenChoice.systemBrowser,
                      ),
                      icon: const Icon(Symbols.open_in_browser_rounded, size: 18),
                      style: FilledButton.styleFrom(
                        backgroundColor: config.buttonColor,
                        padding: const EdgeInsets.symmetric(vertical: 14),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(12),
                        ),
                      ),
                      label: Text(
                        l10n.settingsExportUx_openInSystem,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              SizedBox(
                width: double.infinity,
                child: TextButton(
                  key: const ValueKey('ext_link_cancel'),
                  onPressed: () => Navigator.pop(context),
                  child: Text(l10n.common_cancel),
                ),
              ),
            ],
          ),
        ),
      ),
      ),
      ),
    );
  }

  void _copyUrl(BuildContext context) {
    Clipboard.setData(ClipboardData(text: url));
    ToastService.showSuccess(S.current.common_linkCopied);
  }

  _UrlInfo _parseUrl(String url) {
    final uri = Uri.tryParse(url);
    if (uri == null) return _UrlInfo(host: url, path: '');
    final path = uri.query.isEmpty ? uri.path : '${uri.path}?${uri.query}';
    return _UrlInfo(host: uri.host, path: path);
  }

  _DialogConfig _getConfigForLevel(LinkRiskLevel level, ThemeData theme) {
    final l10n = S.current;
    switch (level) {
      case LinkRiskLevel.normal:
        return _DialogConfig(
          icon: Symbols.open_in_new_rounded,
          color: theme.colorScheme.primary,
          buttonColor: theme.colorScheme.primary,
          title: l10n.externalLink_leavingTitle,
          message: l10n.externalLink_leavingMessage,
        );
      case LinkRiskLevel.risky:
        return _DialogConfig(
          icon: Symbols.link_off_rounded,
          color: Colors.orange,
          buttonColor: Colors.orange,
          title: l10n.externalLink_shortLinkTitle,
          message: l10n.externalLink_shortLinkMessage,
          warning: l10n.externalLink_shortLinkWarning,
        );
      case LinkRiskLevel.dangerous:
        return _DialogConfig(
          icon: Symbols.shield_rounded,
          color: theme.colorScheme.error,
          buttonColor: theme.colorScheme.error,
          title: l10n.externalLink_securityWarningTitle,
          message: l10n.externalLink_securityWarningMessage,
          warning: l10n.externalLink_securityWarningHint,
        );
      default:
        return _DialogConfig(
          icon: Symbols.open_in_new_rounded,
          color: theme.colorScheme.primary,
          buttonColor: theme.colorScheme.primary,
          title: l10n.externalLink_leavingTitle,
          message: l10n.externalLink_leavingMessage,
        );
    }
  }
}

class _UrlInfo {
  final String host;
  final String path;

  _UrlInfo({required this.host, required this.path});
}

class _DialogConfig {
  final IconData icon;
  final Color color;
  final Color buttonColor;
  final String title;
  final String message;
  final String? warning;

  const _DialogConfig({
    required this.icon,
    required this.color,
    required this.buttonColor,
    required this.title,
    required this.message,
    this.warning,
  });
}

class _LinkBlockedSheet extends StatelessWidget {
  final String url;

  const _LinkBlockedSheet({required this.url});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final uri = Uri.tryParse(url);
    final host = uri?.host ?? url;

    return Padding(
      padding: const EdgeInsets.all(12),
      child: GlassSurfaceFrame(
        radius: 24,
        recipe: GlassRecipe.sheet,
        child: Material(
          type: MaterialType.transparency,
          child: SafeArea(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(20, 20, 20, 16),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Container(
                    width: 56,
                    height: 56,
                    decoration: BoxDecoration(
                      color: theme.colorScheme.error.withValues(alpha: 0.12),
                      shape: BoxShape.circle,
                    ),
                    child: Icon(
                      Symbols.block_rounded,
                      color: theme.colorScheme.error,
                      size: 28,
                    ),
                  ),
              const SizedBox(height: 16),
              Text(
                context.l10n.externalLink_blocked,
                style: theme.textTheme.titleLarge?.copyWith(
                  fontWeight: FontWeight.w600,
                ),
              ),
              const SizedBox(height: 8),
              Text(
                context.l10n.externalLink_blockedMessage,
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
                textAlign: TextAlign.center,
              ),

              const SizedBox(height: 20),

              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(16),
                decoration: BoxDecoration(
                  color: theme.colorScheme.error.withValues(alpha: 0.06),
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(
                    color: theme.colorScheme.error.withValues(alpha: 0.15),
                  ),
                ),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Icon(
                      Symbols.dangerous_rounded,
                      size: 18,
                      color: theme.colorScheme.error,
                    ),
                    const SizedBox(width: 10),
                    Flexible(
                      child: Text(
                        host,
                        style: theme.textTheme.titleSmall?.copyWith(
                          color: theme.colorScheme.error,
                          fontWeight: FontWeight.w500,
                        ),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  ],
                ),
              ),

              const SizedBox(height: 12),

              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: theme.colorScheme.surfaceContainerHighest,
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Row(
                  children: [
                    Icon(
                      Symbols.info_rounded,
                      color: theme.colorScheme.onSurfaceVariant,
                      size: 18,
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        context.l10n.externalLink_contactAdmin,
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: theme.colorScheme.onSurfaceVariant,
                        ),
                      ),
                    ),
                  ],
                ),
              ),

              const SizedBox(height: 24),

              SizedBox(
                width: double.infinity,
                child: FilledButton(
                  onPressed: () => Navigator.pop(context),
                  style: FilledButton.styleFrom(
                    padding: const EdgeInsets.symmetric(vertical: 14),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(12),
                    ),
                  ),
                  child: Text(context.l10n.common_understood),
                ),
              ),
            ],
          ),
        ),
      ),
      ),
      ),
    );
  }
}
