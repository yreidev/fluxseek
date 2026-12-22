import 'package:app_icons/app_icons.dart';
import 'dart:convert';

import 'package:flutter_inappwebview/flutter_inappwebview.dart';
import 'package:m3e_ui/m3e_ui.dart';
import 'package:material_ui/material_ui.dart';

import '../../constants.dart';
import '../../l10n/s.dart';
import '../../services/auth/nodeseek_native_auth_service.dart';
import '../../services/webview_settings.dart';
import '../../services/windows_webview_environment_service.dart';
import '../../utils/dialog_utils.dart';

/// Turnstile 人机验证面板阶段。
enum CaptchaPhase { loading, checkbox, challenge, submitting, failed }

/// 弹出适配手机/宽屏的 Cloudflare Turnstile 验证面板。
///
/// 窄屏使用 BottomSheet，宽屏（`>= 600px`）使用居中 Dialog；
/// 展开挑战时宽度动态从 `368px` 平滑拓宽至 `560px`，且复用同一 WebView 实例。
Future<String?> showCaptchaSheet(
  BuildContext context, {
  String? siteKey,
  String? baseUrl,
  bool compact = false,
}) {
  final effectiveSiteKey =
      siteKey ?? NodeSeekNativeAuthService.activeTurnstileSiteKey;
  final effectiveBaseUrl = baseUrl ?? AppConstants.baseUrl;
  final isWide = MediaQuery.sizeOf(context).width >= 600;

  if (isWide) {
    return showAppDialog<String>(
      context: context,
      barrierDismissible: true,
      builder: (_) => _CaptchaModalShell(
        siteKey: effectiveSiteKey,
        baseUrl: effectiveBaseUrl,
        compact: compact,
        isDialog: true,
      ),
    );
  }

  return showAppBottomSheet<String>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    builder: (_) => _CaptchaModalShell(
      siteKey: effectiveSiteKey,
      baseUrl: effectiveBaseUrl,
      compact: compact,
      isDialog: false,
    ),
  );
}

class _CaptchaModalShell extends StatefulWidget {
  const _CaptchaModalShell({
    required this.siteKey,
    required this.baseUrl,
    required this.compact,
    required this.isDialog,
  });

  final String siteKey;
  final String baseUrl;
  final bool compact;
  final bool isDialog;

  @override
  State<_CaptchaModalShell> createState() => _CaptchaModalShellState();
}

class _CaptchaModalShellState extends State<_CaptchaModalShell> {
  bool _challengeExpanded = false;

  @override
  Widget build(BuildContext context) {
    final reduceMotion =
        MediaQuery.disableAnimationsOf(context) ||
        MediaQuery.reduceMotionOf(context);
    final targetWidth = _challengeExpanded ? 560.0 : 368.0;
    final panel = CaptchaPanel(
      siteKey: widget.siteKey,
      baseUrl: widget.baseUrl,
      compact: widget.compact,
      onChallengeExpandedChanged: (expanded) {
        if (mounted && expanded != _challengeExpanded) {
          setState(() => _challengeExpanded = expanded);
        }
      },
      onToken: (token) {
        if (mounted) Navigator.of(context).pop(token);
      },
    );

    if (widget.isDialog) {
      return Center(
        child: AnimatedContainer(
          duration: reduceMotion
              ? Duration.zero
              : const Duration(milliseconds: 240),
          curve: Curves.easeOutCubic,
          width: targetWidth,
          constraints: BoxConstraints(
            maxWidth: MediaQuery.sizeOf(context).width - 32,
          ),
          child: Material(
            color: Theme.of(context).colorScheme.surfaceContainerLow,
            borderRadius: BorderRadius.circular(24),
            clipBehavior: Clip.antiAlias,
            elevation: 8,
            child: panel,
          ),
        ),
      );
    }

    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
      child: Material(
        color: Theme.of(context).colorScheme.surfaceContainerLow,
        borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
        clipBehavior: Clip.antiAlias,
        child: panel,
      ),
    );
  }
}

/// Cloudflare Turnstile 验证面板（复用于 Dialog / BottomSheet）。
class CaptchaPanel extends StatefulWidget {
  const CaptchaPanel({
    super.key,
    required this.siteKey,
    required this.baseUrl,
    required this.onToken,
    this.compact = false,
    this.onChallengeExpandedChanged,
  });

  final String siteKey;
  final String baseUrl;
  final ValueChanged<String> onToken;
  final bool compact;
  final ValueChanged<bool>? onChallengeExpandedChanged;

  @override
  State<CaptchaPanel> createState() => _CaptchaPanelState();
}

class _CaptchaPanelState extends State<CaptchaPanel> {
  InAppWebViewController? _controller;
  CaptchaPhase _phase = CaptchaPhase.loading;
  String? _errorCode;

  String _buildTurnstileHtml(bool isDark) {
    final bg = isDark ? '#1c1d21' : '#f7f8fa';
    final fg = isDark ? '#e6e8ec' : '#1b1d21';
    final theme = isDark ? 'dark' : 'light';
    final size = widget.compact ? 'compact' : 'normal';
    final encodedKey = jsonEncode(widget.siteKey);
    final encodedTheme = jsonEncode(theme);
    final encodedSize = jsonEncode(size);

    return '''
<!DOCTYPE html>
<html>
<head>
  <meta charset="utf-8" />
  <meta name="viewport" content="width=device-width, initial-scale=1.0" />
  <style>
    html, body {
      margin: 0;
      padding: 0;
      height: 100%;
      background: $bg;
      color: $fg;
      display: flex;
      align-items: center;
      justify-content: center;
      overflow: hidden;
      font-family: system-ui, -apple-system, sans-serif;
    }
    #turnstile-box {
      display: flex;
      align-items: center;
      justify-content: center;
    }
  </style>
  <script src="https://challenges.cloudflare.com/turnstile/v0/api.js?render=explicit" async defer></script>
</head>
<body>
  <div id="turnstile-box"></div>
  <script>
    (function waitTurnstile() {
      if (!window.turnstile || !window.turnstile.render) {
        setTimeout(waitTurnstile, 120);
        return;
      }
      try {
        window.turnstile.render('#turnstile-box', {
          sitekey: $encodedKey,
          theme: $encodedTheme,
          size: $encodedSize,
          callback: function(token) {
            window.flutter_inappwebview.callHandler('onTurnstileToken', token);
          },
          'error-callback': function(code) {
            window.flutter_inappwebview.callHandler('onTurnstileError', String(code || 'unknown'));
          },
          'expired-callback': function() {
            window.flutter_inappwebview.callHandler('onTurnstileExpired');
          },
          'before-interactive-callback': function() {
            window.flutter_inappwebview.callHandler('onTurnstileChallenge', true);
          },
          'after-interactive-callback': function() {
            window.flutter_inappwebview.callHandler('onTurnstileChallenge', false);
          }
        });
        window.flutter_inappwebview.callHandler('onTurnstileReady');
      } catch (e) {
        window.flutter_inappwebview.callHandler('onTurnstileError', String(e));
      }
    })();
  </script>
</body>
</html>
''';
  }

  void _reload() {
    setState(() {
      _phase = CaptchaPhase.loading;
      _errorCode = null;
    });
    widget.onChallengeExpandedChanged?.call(false);
    final isDark = Theme.of(context).brightness == Brightness.dark;
    _controller?.loadData(
      data: _buildTurnstileHtml(isDark),
      baseUrl: WebUri(widget.baseUrl),
      mimeType: 'text/html',
      encoding: 'utf-8',
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final l10n = context.l10n;
    final isDark = theme.brightness == Brightness.dark;

    final boxWidth = widget.compact ? 158.0 : 302.0;
    final boxHeight = widget.compact ? 138.0 : 76.0;
    final webHeight = _phase == CaptchaPhase.challenge ? 320.0 : boxHeight + 16;

    final statusText = switch (_phase) {
      CaptchaPhase.loading => l10n.authCf_captchaLoading,
      CaptchaPhase.checkbox => l10n.authCf_captchaCheckboxHint,
      CaptchaPhase.challenge => l10n.authCf_captchaChallengeHint,
      CaptchaPhase.submitting => l10n.authCf_captchaSubmitting,
      CaptchaPhase.failed => l10n.authCf_captchaFailed,
    };

    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 16, 20, 20),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  l10n.authCf_captchaTitle,
                  style: theme.textTheme.titleMedium?.copyWith(
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
              IconButton(
                icon: const Icon(Symbols.close_rounded),
                tooltip: l10n.common_close,
                onPressed: () => Navigator.of(context).pop(),
              ),
            ],
          ),
          const SizedBox(height: 4),
          Align(
            alignment: Alignment.centerLeft,
            child: Semantics(
              liveRegion: true,
              child: Text(
                _errorCode != null ? '$statusText ($_errorCode)' : statusText,
                style: theme.textTheme.bodySmall?.copyWith(
                  color: _phase == CaptchaPhase.failed
                      ? scheme.error
                      : scheme.onSurfaceVariant,
                ),
              ),
            ),
          ),
          const SizedBox(height: 16),
          SizedBox(
            width: double.infinity,
            height: webHeight,
            child: Stack(
              alignment: Alignment.center,
              children: [
                // 保持单一平台 WebView 实例常驻，避免 phase 切换重建闪跳。
                Positioned.fill(
                  child: Opacity(
                    opacity: _phase == CaptchaPhase.loading ||
                            _phase == CaptchaPhase.failed
                        ? 0
                        : 1,
                    child: IgnorePointer(
                      ignoring: _phase == CaptchaPhase.loading ||
                          _phase == CaptchaPhase.failed,
                      child: WebViewSettings.wrapWithScrollFix(
                        InAppWebView(
                          webViewEnvironment: WindowsWebViewEnvironmentService
                              .instance
                              .environment,
                          initialData: InAppWebViewInitialData(
                            data: _buildTurnstileHtml(isDark),
                            baseUrl: WebUri(widget.baseUrl),
                            mimeType: 'text/html',
                            encoding: 'utf-8',
                          ),
                          initialSettings: InAppWebViewSettings(
                            javaScriptEnabled: true,
                            transparentBackground: true,
                            userAgent: AppConstants.webViewUserAgentOverride,
                          ),
                          onReceivedServerTrustAuthRequest: (_, challenge) =>
                              WebViewSettings.handleServerTrustAuthRequest(
                                challenge,
                              ),
                          onWebViewCreated: (controller) {
                            _controller = controller;
                            controller.addJavaScriptHandler(
                              handlerName: 'onTurnstileReady',
                              callback: (_) {
                                if (mounted && _phase == CaptchaPhase.loading) {
                                  setState(
                                    () => _phase = CaptchaPhase.checkbox,
                                  );
                                }
                              },
                            );
                            controller.addJavaScriptHandler(
                              handlerName: 'onTurnstileChallenge',
                              callback: (args) {
                                final expanded =
                                    args.isNotEmpty && args[0] == true;
                                widget.onChallengeExpandedChanged?.call(
                                  expanded,
                                );
                                if (mounted) {
                                  setState(
                                    () => _phase = expanded
                                        ? CaptchaPhase.challenge
                                        : CaptchaPhase.checkbox,
                                  );
                                }
                              },
                            );
                            controller.addJavaScriptHandler(
                              handlerName: 'onTurnstileToken',
                              callback: (args) {
                                final token = args.isNotEmpty
                                    ? args[0]?.toString() ?? ''
                                    : '';
                                if (token.isEmpty) return;
                                if (mounted) {
                                  setState(
                                    () => _phase = CaptchaPhase.submitting,
                                  );
                                }
                                widget.onToken(token);
                              },
                            );
                            controller.addJavaScriptHandler(
                              handlerName: 'onTurnstileError',
                              callback: (args) {
                                final code = args.isNotEmpty
                                    ? args[0]?.toString()
                                    : null;
                                if (mounted) {
                                  setState(() {
                                    _phase = CaptchaPhase.failed;
                                    _errorCode = code;
                                  });
                                }
                              },
                            );
                            controller.addJavaScriptHandler(
                              handlerName: 'onTurnstileExpired',
                              callback: (_) {
                                if (mounted) {
                                  setState(
                                    () => _phase = CaptchaPhase.checkbox,
                                  );
                                }
                              },
                            );
                          },
                          onReceivedError: (_, request, error) {
                            if (request.isForMainFrame == false) return;
                            if (mounted) {
                              setState(() {
                                _phase = CaptchaPhase.failed;
                                _errorCode = error.type.toString();
                              });
                            }
                          },
                        ),
                        getController: () => _controller,
                      ),
                    ),
                  ),
                ),
                if (_phase == CaptchaPhase.loading)
                  _CheckboxSkeleton(width: boxWidth, height: boxHeight),
                if (_phase == CaptchaPhase.failed)
                  FilledButton.tonalIcon(
                    onPressed: _reload,
                    icon: const Icon(Symbols.refresh_rounded, size: 18),
                    label: Text(l10n.authCf_captchaRetry),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// 与真实 Turnstile 复选框等尺寸的占位骨架（常规 `302×76` / 紧凑 `158×138`）。
class _CheckboxSkeleton extends StatelessWidget {
  const _CheckboxSkeleton({required this.width, required this.height});

  final double width;
  final double height;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Container(
      width: width,
      height: height,
      padding: const EdgeInsets.symmetric(horizontal: 14),
      decoration: BoxDecoration(
        color: scheme.surfaceContainerHighest.withValues(alpha: 0.6),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(
          color: scheme.outlineVariant.withValues(alpha: 0.6),
        ),
      ),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          const M3eCircularProgress(size: 20, strokeWidth: 2.2),
          const SizedBox(width: 12),
          Flexible(
            child: Container(
              height: 12,
              decoration: BoxDecoration(
                color: scheme.onSurfaceVariant.withValues(alpha: 0.16),
                borderRadius: BorderRadius.circular(6),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
