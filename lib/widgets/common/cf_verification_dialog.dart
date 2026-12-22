import 'package:app_icons/app_icons.dart';
import 'package:m3e_ui/m3e_ui.dart';
import 'package:material_ui/material_ui.dart';

import '../../l10n/s.dart';

/// Cloudflare 验证状态机（11 态）。
enum CfVerificationState {
  /// 初始空闲态。
  idle,

  /// 正在加载挑战页面。
  loading,

  /// 正在自动检测/静默过盾。
  autoChecking,

  /// 需要用户手动点击复选框或完成挑战。
  interactionRequired,

  /// 用户交互超时或挑战凭证过期。
  interactionExpired,

  /// Turnstile/挑战组件返回错误（可带 [errorCode]）。
  widgetError,

  /// 页面加载完成但未检测到活跃验证挑战。
  noChallengeObserved,

  /// 捕获到候选凭证但尚未完成站点确认/同步。
  unconfirmed,

  /// 挑战已通过且已取得新 `cf_clearance`。
  challengeCleared,

  /// 验证失败（取消、同步失败或不可恢复错误）。
  failed,

  /// 超过最大等待时间超时。
  timedOut;

  /// 是否已进入终态。
  bool get isTerminal =>
      this == noChallengeObserved ||
      this == challengeCleared ||
      this == failed ||
      this == timedOut;

  /// 是否属于错误/异常态。
  bool get isError =>
      this == interactionExpired ||
      this == widgetError ||
      this == failed ||
      this == timedOut;

  /// 是否需要用户介入关注。
  bool get requiresUserAttention =>
      this == interactionRequired ||
      this == interactionExpired ||
      this == widgetError;

  /// 是否处于加载/检查中。
  bool get isBusy =>
      this == loading || this == autoChecking || this == unconfirmed;

  /// 本地化状态文案。
  String localizedLabel(BuildContext context) {
    final l10n = context.l10n;
    return switch (this) {
      CfVerificationState.idle => l10n.cfDialog_stateIdle,
      CfVerificationState.loading => l10n.cfDialog_stateLoading,
      CfVerificationState.autoChecking => l10n.cfDialog_stateAutoChecking,
      CfVerificationState.interactionRequired =>
        l10n.cfDialog_stateInteractionRequired,
      CfVerificationState.interactionExpired =>
        l10n.cfDialog_stateInteractionExpired,
      CfVerificationState.widgetError => l10n.cfDialog_stateWidgetError,
      CfVerificationState.noChallengeObserved => l10n.cfDialog_stateNoChallenge,
      CfVerificationState.unconfirmed => l10n.cfDialog_stateUnconfirmed,
      CfVerificationState.challengeCleared => l10n.cfDialog_stateCleared,
      CfVerificationState.failed => l10n.cfDialog_stateFailed,
      CfVerificationState.timedOut => l10n.cfDialog_stateTimedOut,
    };
  }
}

/// Cloudflare 验证打扰等级（4 档，只升不降）。
enum CfVerifyPresentation {
  /// 完全隐藏（静默探测阶段）。
  hidden(0),

  /// 悬浮小胶囊提示（用户可点开）。
  pill(1),

  /// 有可见请求被阻塞，升级为可见验证框/阻塞态。
  blocking(2),

  /// 前台强制交互（需用户完成挑战）。
  foreground(3);

  const CfVerifyPresentation(this.priority);
  final int priority;

  /// 单调升级：仅当 [requested] 等级更高时才返回 [requested]。
  static CfVerifyPresentation escalate(
    CfVerifyPresentation current,
    CfVerifyPresentation requested,
  ) {
    return requested.priority > current.priority ? requested : current;
  }

  /// 是否展示主验证弹框。
  bool get showsDialog => this == blocking || this == foreground;
}

/// 验证弹框内部单表面视图。
enum CfDialogView { verify, help, confirmExit }

/// 轻量 Cloudflare 品牌标志（纯矢量绘制，无额外资源依赖）。
class CloudflareMark extends StatelessWidget {
  const CloudflareMark({super.key, this.size = 24, this.color});

  final double size;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final tint = color ?? const Color(0xFFF38020);
    return SizedBox.square(
      dimension: size,
      child: CustomPaint(painter: _CloudflareMarkPainter(tint)),
    );
  }
}

class _CloudflareMarkPainter extends CustomPainter {
  const _CloudflareMarkPainter(this.color);
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width;
    final h = size.height;
    final cloudPaint = Paint()
      ..color = color
      ..style = PaintingStyle.fill;

    final cloud = Path()
      ..moveTo(w * 0.22, h * 0.72)
      ..cubicTo(w * 0.08, h * 0.72, w * 0.05, h * 0.50, w * 0.19, h * 0.45)
      ..cubicTo(w * 0.21, h * 0.28, w * 0.36, h * 0.18, w * 0.52, h * 0.22)
      ..cubicTo(w * 0.65, h * 0.25, w * 0.72, h * 0.36, w * 0.74, h * 0.45)
      ..cubicTo(w * 0.89, h * 0.45, w * 0.95, h * 0.57, w * 0.88, h * 0.68)
      ..cubicTo(w * 0.85, h * 0.71, w * 0.80, h * 0.72, w * 0.75, h * 0.72)
      ..close();
    canvas.drawPath(cloud, cloudPaint);

    // 简化盾牌/光线内纹增强可辨识度。
    final highlight = Paint()
      ..color = color.withValues(alpha: 0.42)
      ..style = PaintingStyle.fill;
    final cap = Path()
      ..moveTo(w * 0.66, h * 0.72)
      ..lineTo(w * 0.78, h * 0.72)
      ..cubicTo(w * 0.94, h * 0.72, w * 0.96, h * 0.48, w * 0.78, h * 0.46)
      ..cubicTo(w * 0.74, h * 0.55, w * 0.70, h * 0.64, w * 0.66, h * 0.72)
      ..close();
    canvas.drawPath(cap, highlight);
  }

  @override
  bool shouldRepaint(covariant _CloudflareMarkPainter oldDelegate) =>
      oldDelegate.color != color;
}

/// 验证面板展开动效（280ms，遵循 `reduceMotion`）。
class CfVerificationPanelReveal extends StatelessWidget {
  const CfVerificationPanelReveal({
    super.key,
    required this.visible,
    required this.child,
    this.anchorOffset,
  });

  final bool visible;
  final Widget child;
  final Offset? anchorOffset;

  @override
  Widget build(BuildContext context) {
    final reduceMotion =
        MediaQuery.disableAnimationsOf(context) ||
        MediaQuery.reduceMotionOf(context);
    final duration = reduceMotion
        ? Duration.zero
        : const Duration(milliseconds: 280);

    return AnimatedOpacity(
      opacity: visible ? 1.0 : 0.0,
      duration: duration,
      curve: Curves.easeOutCubic,
      child: AnimatedScale(
        scale: visible ? 1.0 : 0.92,
        duration: duration,
        curve: Curves.easeOutCubic,
        alignment: anchorOffset != null
            ? Alignment(anchorOffset!.dx.clamp(-1, 1), anchorOffset!.dy.clamp(-1, 1))
            : Alignment.center,
        child: child,
      ),
    );
  }
}

/// 统一单表面 Cloudflare 安全验证弹框。
///
/// 在同一圆角卡片内平滑切换：验证视图 / 帮助视图 / 确认退出视图。
/// 设置 `borderOnForeground: false` 以避免 macOS 上边框层遮挡 WebView 点击。
class CfVerificationDialog extends StatelessWidget {
  const CfVerificationDialog({
    super.key,
    required this.state,
    required this.view,
    required this.progress,
    required this.elapsedSeconds,
    required this.remainingWarningSeconds,
    required this.webViewChild,
    this.errorCode,
    this.errorMessage,
    this.onRefresh,
    this.onRetry,
    this.onShowHelp,
    this.onBackToVerify,
    this.onRequestExit,
    this.onCancelExit,
    this.onConfirmExit,
  });

  final CfVerificationState state;
  final CfDialogView view;
  final double progress;
  final int elapsedSeconds;
  final int? remainingWarningSeconds;
  final Widget webViewChild;
  final String? errorCode;
  final String? errorMessage;
  final VoidCallback? onRefresh;
  final VoidCallback? onRetry;
  final VoidCallback? onShowHelp;
  final VoidCallback? onBackToVerify;
  final VoidCallback? onRequestExit;
  final VoidCallback? onCancelExit;
  final VoidCallback? onConfirmExit;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final l10n = context.l10n;
    final size = MediaQuery.sizeOf(context);
    final maxWidth = size.width >= 680 ? 520.0 : (size.width - 24).clamp(280.0, 520.0);
    final maxHeight = (size.height * 0.80).clamp(360.0, 680.0);

    return Center(
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxWidth: maxWidth,
          maxHeight: maxHeight,
          minWidth: 280,
        ),
        child: Material(
          color: scheme.surfaceContainerLow,
          elevation: 8,
          shadowColor: Colors.black.withValues(alpha: 0.25),
          clipBehavior: Clip.antiAlias,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(24),
            side: BorderSide(
              color: scheme.outlineVariant.withValues(alpha: 0.5),
            ),
          ),
          // 防止 macOS 平台视图与前景边框叠加时吞掉点击事件。
          child: Card(
            margin: EdgeInsets.zero,
            elevation: 0,
            color: Colors.transparent,
            borderOnForeground: false,
            clipBehavior: Clip.antiAlias,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(24),
            ),
            child: Column(
              mainAxisSize: MainAxisSize.max,
              children: [
                _buildHeader(context, theme, scheme, l10n),
                Divider(
                  height: 1,
                  thickness: 0.5,
                  color: scheme.outlineVariant.withValues(alpha: 0.4),
                ),
                Expanded(
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      // 始终挂载 WebView 保持验证会话不丢失；切到帮助/退出确认时仅隐藏并禁点。
                      Offstage(
                        offstage: view != CfDialogView.verify,
                        child: IgnorePointer(
                          ignoring: view != CfDialogView.verify,
                          child: _buildVerifyBody(context, theme, scheme, l10n),
                        ),
                      ),
                      if (view == CfDialogView.help)
                        _buildHelpView(context, theme, scheme, l10n),
                      if (view == CfDialogView.confirmExit)
                        _buildConfirmExitView(context, theme, scheme, l10n),
                    ],
                  ),
                ),
                Divider(
                  height: 1,
                  thickness: 0.5,
                  color: scheme.outlineVariant.withValues(alpha: 0.4),
                ),
                _buildActionBar(context, theme, scheme, l10n),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildHeader(
    BuildContext context,
    ThemeData theme,
    ColorScheme scheme,
    dynamic l10n,
  ) {
    final subtitle = state.localizedLabel(context);
    final statusColor = state.isError
        ? scheme.error
        : state == CfVerificationState.challengeCleared
        ? scheme.primary
        : state == CfVerificationState.interactionRequired
        ? const Color(0xFFF38020)
        : scheme.onSurfaceVariant;

    return Padding(
      padding: const EdgeInsets.fromLTRB(18, 14, 10, 12),
      child: Row(
        children: [
          const CloudflareMark(size: 26),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  l10n.cf_securityVerifyTitle as String,
                  style: theme.textTheme.titleMedium?.copyWith(
                    fontWeight: FontWeight.w700,
                  ),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                const SizedBox(height: 2),
                Row(
                  children: [
                    if (state.isBusy) ...[
                      M3eCircularProgress(
                        size: 13,
                        strokeWidth: 2,
                        value: progress > 0 && state == CfVerificationState.loading
                            ? progress
                            : null,
                        color: scheme.primary,
                      ),
                      const SizedBox(width: 6),
                    ],
                    Expanded(
                      child: Text(
                        elapsedSeconds > 0 && state.isBusy
                            ? '$subtitle (${elapsedSeconds}s)'
                            : subtitle,
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: statusColor,
                          fontWeight: state.requiresUserAttention
                              ? FontWeight.w600
                              : FontWeight.w400,
                        ),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
          IconButton(
            icon: const Icon(Symbols.close_rounded),
            tooltip: l10n.common_close as String,
            onPressed: view == CfDialogView.confirmExit
                ? onCancelExit
                : onRequestExit,
          ),
        ],
      ),
    );
  }

  Widget _buildVerifyBody(
    BuildContext context,
    ThemeData theme,
    ColorScheme scheme,
    dynamic l10n,
  ) {
    return Stack(
      fit: StackFit.expand,
      children: [
        webViewChild,
        if (state == CfVerificationState.loading)
          Positioned(
            top: 0,
            left: 0,
            right: 0,
            child: LinearProgressIndicator(
              value: progress > 0 ? progress : null,
              minHeight: 2.5,
              backgroundColor: scheme.surfaceContainerHighest,
            ),
          ),
        if (errorCode != null || (errorMessage != null && state.isError))
          Positioned(
            left: 12,
            right: 12,
            bottom: remainingWarningSeconds != null ? 64 : 12,
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
              decoration: BoxDecoration(
                color: scheme.errorContainer,
                borderRadius: BorderRadius.circular(12),
              ),
              child: Row(
                children: [
                  Icon(
                    Symbols.error_rounded,
                    size: 18,
                    color: scheme.onErrorContainer,
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        if (errorMessage != null)
                          Text(
                            errorMessage!,
                            style: theme.textTheme.bodySmall?.copyWith(
                              color: scheme.onErrorContainer,
                            ),
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                          ),
                        if (errorCode != null)
                          Text(
                            l10n.cfDialog_errorCode(errorCode!) as String,
                            style: theme.textTheme.labelSmall?.copyWith(
                              color: scheme.onErrorContainer.withValues(
                                alpha: 0.85,
                              ),
                              fontFamily: 'monospace',
                            ),
                          ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        if (remainingWarningSeconds != null)
          Positioned(
            bottom: 12,
            left: 12,
            right: 12,
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
              decoration: BoxDecoration(
                color: scheme.tertiaryContainer,
                borderRadius: BorderRadius.circular(12),
              ),
              child: Row(
                children: [
                  Icon(
                    Symbols.warning_rounded,
                    size: 18,
                    color: scheme.onTertiaryContainer,
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      l10n.cf_verifyLonger(remainingWarningSeconds!) as String,
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: scheme.onTertiaryContainer,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
      ],
    );
  }

  Widget _buildHelpView(
    BuildContext context,
    ThemeData theme,
    ColorScheme scheme,
    dynamic l10n,
  ) {
    return SingleChildScrollView(
      padding: const EdgeInsets.all(20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(Symbols.help_rounded, color: scheme.primary),
              const SizedBox(width: 8),
              Text(
                l10n.cf_helpTitle as String,
                style: theme.textTheme.titleMedium?.copyWith(
                  fontWeight: FontWeight.w700,
                ),
              ),
            ],
          ),
          const SizedBox(height: 16),
          Text(
            l10n.cf_helpContent as String,
            style: theme.textTheme.bodyMedium?.copyWith(
              color: scheme.onSurfaceVariant,
              height: 1.6,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildConfirmExitView(
    BuildContext context,
    ThemeData theme,
    ColorScheme scheme,
    dynamic l10n,
  ) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: scheme.errorContainer.withValues(alpha: 0.4),
                shape: BoxShape.circle,
              ),
              child: Icon(
                Symbols.warning_rounded,
                size: 32,
                color: scheme.error,
              ),
            ),
            const SizedBox(height: 16),
            Text(
              l10n.cf_abandonVerifyTitle as String,
              style: theme.textTheme.titleMedium?.copyWith(
                fontWeight: FontWeight.w700,
              ),
            ),
            const SizedBox(height: 8),
            Text(
              l10n.cf_abandonVerifyMessage as String,
              textAlign: TextAlign.center,
              style: theme.textTheme.bodyMedium?.copyWith(
                color: scheme.onSurfaceVariant,
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// 底部操作栏：窄屏横向可滚动，避免按钮溢出。
  Widget _buildActionBar(
    BuildContext context,
    ThemeData theme,
    ColorScheme scheme,
    dynamic l10n,
  ) {
    final actions = switch (view) {
      CfDialogView.verify => <Widget>[
        TextButton.icon(
          onPressed: onShowHelp,
          icon: const Icon(Symbols.help_rounded, size: 18),
          label: Text(l10n.cfDialog_help as String),
        ),
        TextButton.icon(
          onPressed: state.isError ? onRetry : onRefresh,
          icon: const Icon(Symbols.refresh_rounded, size: 18),
          label: Text(
            (state.isError ? l10n.cfDialog_retry : l10n.common_refresh)
                as String,
          ),
        ),
        TextButton.icon(
          onPressed: onRequestExit,
          icon: Icon(Symbols.exit_to_app_rounded, size: 18, color: scheme.error),
          label: Text(
            l10n.common_exit as String,
            style: TextStyle(color: scheme.error),
          ),
        ),
      ],
      CfDialogView.help => <Widget>[
        FilledButton.tonalIcon(
          onPressed: onBackToVerify,
          icon: const Icon(Symbols.arrow_back_rounded, size: 18),
          label: Text(l10n.cfDialog_backToVerify as String),
        ),
      ],
      CfDialogView.confirmExit => <Widget>[
        TextButton(
          onPressed: onCancelExit,
          child: Text(l10n.cf_continueVerify as String),
        ),
        FilledButton(
          onPressed: onConfirmExit,
          style: FilledButton.styleFrom(
            backgroundColor: scheme.error,
            foregroundColor: scheme.onError,
          ),
          child: Text(l10n.common_exit as String),
        ),
      ],
    };

    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      reverse: true,
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.end,
        children: [
          for (var i = 0; i < actions.length; i++) ...[
            if (i > 0) const SizedBox(width: 4),
            actions[i],
          ],
        ],
      ),
    );
  }
}
