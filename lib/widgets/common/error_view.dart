import 'dart:async';
import 'dart:io';

import 'package:app_icons/app_icons.dart';
import 'package:common_ui/common_ui.dart'
    show GlassRecipe, GlassSurface, InteractionPageRoute, UiShapesContext;
import 'package:dio/dio.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../l10n/s.dart';
import '../../pages/network_settings_page/network_settings_page.dart';
import '../../services/cf_challenge_service.dart';
import '../../services/network/exceptions/api_exception.dart';
import '../../services/toast_service.dart';
import '../../utils/dialog_utils.dart';
import '../../utils/error_utils.dart';

/// 判断错误是否属于网络连接/超时/证书类错误。
bool isNetworkError(Object? error) {
  if (error == null) return false;
  if (error is SocketException ||
      error is TimeoutException ||
      error is HttpException) {
    return true;
  }
  if (error is DioException) {
    switch (error.type) {
      case DioExceptionType.connectionTimeout:
      case DioExceptionType.sendTimeout:
      case DioExceptionType.receiveTimeout:
      case DioExceptionType.connectionError:
      case DioExceptionType.badCertificate:
        return true;
      case DioExceptionType.unknown:
        if (error.error is SocketException || error.error is TimeoutException) {
          return true;
        }
        final upper = error.error?.toString().toUpperCase() ?? '';
        return upper.contains('TIMED_OUT') ||
            upper.contains('TIMEOUT') ||
            upper.contains('CONNECTION_REFUSED') ||
            upper.contains('CONNECTION_RESET') ||
            upper.contains('CONNECTION_CLOSED') ||
            upper.contains('CONNECTION_FAILED') ||
            upper.contains('NAME_NOT_RESOLVED') ||
            upper.contains('ADDRESS_UNREACHABLE') ||
            upper.contains('INTERNET_DISCONNECTED') ||
            upper.contains('NETWORK_CHANGED') ||
            upper.contains('SSL') ||
            upper.contains('CERT');
      default:
        return false;
    }
  }
  return false;
}

/// 判断错误是否属于 Cloudflare 安全验证拦截（适配 NodeSeek [CfChallengeService]）。
bool isCfChallengeError(Object? error) {
  if (error is CfChallengeException) return true;
  if (error is DioException) {
    if (error.error is CfChallengeException) return true;
    final response = error.response;
    if (response != null) {
      final mitigated = response.headers.value('cf-mitigated')?.toLowerCase();
      if (mitigated == 'challenge') return true;
      if ((response.statusCode == 403 || response.statusCode == 429) &&
          CfChallengeService.isCfChallenge(response.data)) {
        return true;
      }
    }
  }
  return false;
}

void _openNetworkSettings(BuildContext context) {
  Navigator.of(
    context,
  ).push(InteractionPageRoute(builder: (_) => const NetworkSettingsPage()));
}

Future<void> _triggerCfVerify(
  BuildContext context, {
  VoidCallback? onVerified,
}) async {
  ToastService.showInfo(context.l10n.shellMotionUx_errorVerifyingCf);
  final ok = await CfChallengeService().showManualVerify(
    context,
    forceForeground: true,
    knownChallenge: true,
  );
  if (ok == true) {
    onVerified?.call();
  }
}

/// 通用错误页面组件。
///
/// 显示语义化的错误提示，并按错误类型提供：
/// - 重试按钮；
/// - 断网/超时场景直达「网络设置」；
/// - Cloudflare 验证场景直达 NodeSeek 手动验证（通过后自动重试）；
/// - 查看详情底部面板。
class ErrorView extends StatelessWidget {
  const ErrorView({
    super.key,
    required this.error,
    this.stackTrace,
    this.onRetry,
    this.icon,
    this.iconSize = 48,
    this.title,
    this.showDetails = true,
    this.showNetworkSettingsAction = true,
    this.showCfVerifyAction = true,
    this.onOpenNetworkSettings,
    this.onVerifyCf,
  });

  final Object error;
  final StackTrace? stackTrace;
  final VoidCallback? onRetry;
  final IconData? icon;
  final double iconSize;
  final String? title;
  final bool showDetails;
  final bool showNetworkSettingsAction;
  final bool showCfVerifyAction;
  final VoidCallback? onOpenNetworkSettings;
  final VoidCallback? onVerifyCf;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final errorInfo = ErrorUtils.getErrorInfo(error);
    final networkErr = showNetworkSettingsAction && isNetworkError(error);
    final cfErr = showCfVerifyAction && isCfChallengeError(error);

    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              icon ?? errorInfo.icon,
              size: iconSize,
              color: theme.colorScheme.error,
            ),
            const SizedBox(height: 16),
            Text(
              title ?? errorInfo.title,
              style: theme.textTheme.titleMedium?.copyWith(
                fontWeight: FontWeight.bold,
              ),
            ),
            const SizedBox(height: 8),
            Text(
              errorInfo.message,
              textAlign: TextAlign.center,
              style: theme.textTheme.bodyMedium?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
            const SizedBox(height: 24),
            Wrap(
              spacing: 12,
              runSpacing: 8,
              alignment: WrapAlignment.center,
              children: [
                if (cfErr)
                  FilledButton.icon(
                    onPressed:
                        onVerifyCf ??
                        () => _triggerCfVerify(context, onVerified: onRetry),
                    icon: const Icon(Symbols.verified_user_rounded, size: 18),
                    label: Text(context.l10n.shellMotionUx_errorVerifyCf),
                  ),
                if (onRetry != null)
                  cfErr
                      ? OutlinedButton.icon(
                          onPressed: onRetry,
                          icon: const Icon(Symbols.refresh_rounded, size: 18),
                          label: Text(context.l10n.common_retry),
                        )
                      : FilledButton.icon(
                          onPressed: onRetry,
                          icon: const Icon(Symbols.refresh_rounded, size: 18),
                          label: Text(context.l10n.common_retry),
                        ),
                if (networkErr)
                  OutlinedButton.icon(
                    onPressed:
                        onOpenNetworkSettings ??
                        () => _openNetworkSettings(context),
                    icon: const Icon(Symbols.settings_ethernet_rounded, size: 18),
                    label: Text(
                      context.l10n.shellMotionUx_errorNetworkSettings,
                    ),
                  ),
                if (showDetails)
                  OutlinedButton.icon(
                    onPressed: () => _showErrorDetails(context),
                    icon: const Icon(Symbols.info_rounded, size: 18),
                    label: Text(context.l10n.common_viewDetails),
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  void _showErrorDetails(BuildContext context) {
    final details = ErrorUtils.getErrorDetails(error, stackTrace);

    showAppBottomSheet(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: Colors.transparent,
      builder: (context) => ErrorDetailsSheet(details: details),
    );
  }
}

/// 卡片/分区内联错误提示组件（紧凑不撑满屏）。
class InlineErrorView extends StatelessWidget {
  const InlineErrorView({
    super.key,
    required this.error,
    this.onRetry,
    this.message,
    this.padding = const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
    this.onOpenNetworkSettings,
    this.onVerifyCf,
  });

  final Object error;
  final VoidCallback? onRetry;
  final String? message;
  final EdgeInsetsGeometry padding;
  final VoidCallback? onOpenNetworkSettings;
  final VoidCallback? onVerifyCf;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final info = ErrorUtils.getErrorInfo(error);
    final networkErr = isNetworkError(error);
    final cfErr = isCfChallengeError(error);

    return Container(
      padding: padding,
      decoration: ShapeDecoration(
        color: colorScheme.errorContainer.withValues(alpha: 0.35),
        shape: RoundedSuperellipseBorder(
          borderRadius: context.shapes.borderRadius(12),
          side: BorderSide(
            color: colorScheme.error.withValues(alpha: 0.25),
            width: 0.75,
          ),
        ),
      ),
      child: Row(
        children: [
          Icon(info.icon, size: 18, color: colorScheme.error),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              message ?? info.message,
              style: theme.textTheme.bodySmall?.copyWith(
                color: colorScheme.onSurface,
              ),
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
            ),
          ),
          if (cfErr)
            TextButton(
              onPressed:
                  onVerifyCf ??
                  () => _triggerCfVerify(context, onVerified: onRetry),
              style: TextButton.styleFrom(
                visualDensity: VisualDensity.compact,
                padding: const EdgeInsets.symmetric(horizontal: 8),
              ),
              child: Text(context.l10n.shellMotionUx_errorVerifyCf),
            )
          else if (networkErr)
            IconButton(
              icon: const Icon(Symbols.settings_ethernet_rounded, size: 18),
              tooltip: context.l10n.shellMotionUx_errorNetworkSettings,
              visualDensity: VisualDensity.compact,
              onPressed:
                  onOpenNetworkSettings ?? () => _openNetworkSettings(context),
            ),
          if (onRetry != null)
            TextButton(
              onPressed: onRetry,
              style: TextButton.styleFrom(
                visualDensity: VisualDensity.compact,
                padding: const EdgeInsets.symmetric(horizontal: 8),
              ),
              child: Text(context.l10n.common_retry),
            ),
        ],
      ),
    );
  }
}

/// 错误详情底部弹窗
class ErrorDetailsSheet extends StatelessWidget {
  const ErrorDetailsSheet({super.key, required this.details});

  final String details;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final radius = BorderRadius.vertical(top: context.shapes.radius(24));
    final shape = RoundedSuperellipseBorder(borderRadius: radius);

    return DraggableScrollableSheet(
      initialChildSize: 0.5,
      minChildSize: 0.3,
      maxChildSize: 0.9,
      expand: false,
      builder: (context, scrollController) => ClipRSuperellipse(
        borderRadius: radius,
        child: GlassSurface(
          recipe: GlassRecipe.sheet,
          shape: shape,
          child: Material(
            type: MaterialType.transparency,
            child: Column(
              children: [
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 16,
                    vertical: 12,
                  ),
                  decoration: BoxDecoration(
                    border: Border(
                      bottom: BorderSide(
                        color: theme.colorScheme.outlineVariant.withValues(
                          alpha: 0.5,
                        ),
                        width: 0.5,
                      ),
                    ),
                  ),
                  child: Row(
                    children: [
                      Icon(
                        Symbols.bug_report_rounded,
                        size: 20,
                        color: theme.colorScheme.error,
                      ),
                      const SizedBox(width: 8),
                      Text(
                        context.l10n.common_errorDetails,
                        style: theme.textTheme.titleMedium?.copyWith(
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                      const Spacer(),
                      IconButton(
                        icon: const Icon(Symbols.content_copy_rounded, size: 20),
                        tooltip: context.l10n.common_copy,
                        onPressed: () {
                          Clipboard.setData(ClipboardData(text: details));
                          ToastService.showSuccess(
                            S.current.common_copiedToClipboard,
                          );
                        },
                      ),
                      IconButton(
                        icon: const Icon(Symbols.close_rounded, size: 20),
                        tooltip: context.l10n.common_close,
                        onPressed: () => Navigator.pop(context),
                      ),
                    ],
                  ),
                ),
                Expanded(
                  child: SingleChildScrollView(
                    controller: scrollController,
                    padding: const EdgeInsets.all(16),
                    child: SelectableText(
                      details,
                      style: theme.textTheme.bodySmall?.copyWith(
                        fontFamily: 'monospace',
                        height: 1.5,
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Sliver 版本的错误视图（用于 CustomScrollView）
class SliverErrorView extends StatelessWidget {
  const SliverErrorView({
    super.key,
    required this.error,
    this.stackTrace,
    this.onRetry,
    this.icon,
    this.iconSize = 48,
    this.title,
    this.showDetails = true,
    this.showNetworkSettingsAction = true,
    this.showCfVerifyAction = true,
    this.onOpenNetworkSettings,
    this.onVerifyCf,
  });

  final Object error;
  final StackTrace? stackTrace;
  final VoidCallback? onRetry;
  final IconData? icon;
  final double iconSize;
  final String? title;
  final bool showDetails;
  final bool showNetworkSettingsAction;
  final bool showCfVerifyAction;
  final VoidCallback? onOpenNetworkSettings;
  final VoidCallback? onVerifyCf;

  @override
  Widget build(BuildContext context) {
    return SliverFillRemaining(
      hasScrollBody: false,
      child: ErrorView(
        error: error,
        stackTrace: stackTrace,
        onRetry: onRetry,
        icon: icon,
        iconSize: iconSize,
        title: title,
        showDetails: showDetails,
        showNetworkSettingsAction: showNetworkSettingsAction,
        showCfVerifyAction: showCfVerifyAction,
        onOpenNetworkSettings: onOpenNetworkSettings,
        onVerifyCf: onVerifyCf,
      ),
    );
  }
}
