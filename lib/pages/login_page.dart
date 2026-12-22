import 'dart:io';

import 'package:app_icons/app_icons.dart';
import 'package:common_ui/common_ui.dart';
import 'package:material_ui/material_ui.dart';

import '../constants.dart';
import '../l10n/s.dart';
import '../services/credential_store_service.dart';
import '../services/toast_service.dart';
import '../utils/blur_config.dart';
import '../utils/dialog_utils.dart';
import '../widgets/auth/login_form.dart';
import '../widgets/auth/manual_cookie_login_dialog.dart';
import '../widgets/common/ambient_background.dart';
import '../widgets/common/floating_logo.dart';
import 'webview_login_page.dart';

/// 品牌统一登录页（对齐 FluxDO 极光氛围 + 磨砂玻璃超椭圆卡片 + 阶梯入场节奏）。
///
/// 主路径保持可靠的 [WebViewLoginPage]，同时提供可选的 NodeSeek 原生账号/邮箱登录
/// 与 Linux 浏览器 Cookie 导入入口。
class LoginPage extends StatefulWidget {
  const LoginPage({super.key});

  @override
  State<LoginPage> createState() => _LoginPageState();
}

class _LoginPageState extends State<LoginPage>
    with SingleTickerProviderStateMixin {
  late final AnimationController _entryController;
  final List<Animation<double>> _fades = [];
  final List<Animation<Offset>> _slides = [];
  bool _motionChecked = false;
  bool _hasSavedCredentials = false;
  bool _showNativeForm = false;

  @override
  void initState() {
    super.initState();
    _entryController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1400),
    );
    for (var i = 0; i < 5; i++) {
      final start = i * 0.12;
      final end = (start + 0.6).clamp(0.0, 1.0);
      _fades.add(
        Tween<double>(begin: 0.0, end: 1.0).animate(
          CurvedAnimation(
            parent: _entryController,
            curve: Interval(start, end, curve: Curves.easeOut),
          ),
        ),
      );
      _slides.add(
        Tween<Offset>(begin: const Offset(0, 0.12), end: Offset.zero).animate(
          CurvedAnimation(
            parent: _entryController,
            curve: Interval(start, end, curve: Curves.easeOutCubic),
          ),
        ),
      );
    }
    _checkSavedCredentials();
  }

  Future<void> _checkSavedCredentials() async {
    final has = await CredentialStoreService().hasCredentials();
    if (mounted) setState(() => _hasSavedCredentials = has);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_motionChecked) return;
    _motionChecked = true;
    final reduceMotion =
        MediaQuery.disableAnimationsOf(context) ||
        MediaQuery.reduceMotionOf(context);
    if (reduceMotion) {
      _entryController.value = 1.0;
    } else {
      _entryController.forward();
    }
  }

  @override
  void dispose() {
    _entryController.dispose();
    super.dispose();
  }

  Future<void> _clearSavedCredentials() async {
    final l10n = context.l10n;
    final confirmed = await showAppDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(l10n.authCf_clearSavedCredentials),
        content: Text(l10n.authCf_clearSavedCredentialsConfirm),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: Text(l10n.common_cancel),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: Text(l10n.common_confirm),
          ),
        ],
      ),
    );
    if (confirmed != true) return;
    await CredentialStoreService().clear();
    if (!mounted) return;
    setState(() => _hasSavedCredentials = false);
    ToastService.showSuccess(S.current.authCf_clearSavedCredentialsDone);
  }

  Future<void> _loginWithWebView() async {
    final result = await Navigator.of(
      context,
    ).push<bool>(InteractionPageRoute(builder: (_) => const WebViewLoginPage()));
    if (result == true && mounted) {
      Navigator.of(context).pop(true);
    }
  }

  Future<void> _loginWithCookie() async {
    final result = await ManualCookieLoginDialog.show(context);
    if (result == true && mounted) {
      Navigator.of(context).pop(true);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final l10n = context.l10n;
    final canPop = Navigator.of(context).canPop();

    return Scaffold(
      body: Stack(
        children: [
          const AmbientBackground(),
          SafeArea(
            child: Stack(
              children: [
                if (canPop)
                  Positioned(
                    top: 4,
                    left: 4,
                    child: _stagger(
                      0,
                      AmbientIconButton(
                        icon: const Icon(Symbols.arrow_back_rounded),
                        tooltip: l10n.authCf_backTooltip,
                        onPressed: () => Navigator.of(context).pop(false),
                      ),
                    ),
                  ),
                if (_hasSavedCredentials)
                  Positioned(
                    top: 4,
                    right: 4,
                    child: _stagger(
                      0,
                      AmbientIconButton(
                        icon: const Icon(Symbols.delete_sweep_rounded),
                        tooltip: l10n.authCf_clearSavedCredentials,
                        onPressed: _clearSavedCredentials,
                      ),
                    ),
                  ),
                Center(
                  child: SingleChildScrollView(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 28,
                      vertical: 32,
                    ),
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 440),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          _stagger(
                            0,
                            const Center(
                              child: FloatingLogo(size: 88, glowSize: 80),
                            ),
                          ),
                          const SizedBox(height: 28),
                          _stagger(
                            1,
                            Text(
                              AppConstants.siteName,
                              textAlign: TextAlign.center,
                              style: theme.textTheme.headlineMedium?.copyWith(
                                fontWeight: FontWeight.w700,
                                letterSpacing: 1.5,
                                color: scheme.onSurface,
                              ),
                            ),
                          ),
                          const SizedBox(height: 8),
                          _stagger(
                            2,
                            Text(
                              l10n.login_slogan,
                              textAlign: TextAlign.center,
                              style: theme.textTheme.titleMedium?.copyWith(
                                color: scheme.onSurfaceVariant.withValues(
                                  alpha: 0.85,
                                ),
                                letterSpacing: 2,
                                fontWeight: FontWeight.w400,
                              ),
                            ),
                          ),
                          const SizedBox(height: 32),
                          _stagger(3, _buildFormCard(theme, scheme)),
                          const SizedBox(height: 24),
                          _stagger(4, _buildAltLogin(context, scheme)),
                        ],
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  /// 磨砂玻璃超椭圆表单卡片（与 FluxDO 卡片材质、圆角与阴影严格对齐）
  Widget _buildFormCard(ThemeData theme, ColorScheme scheme) {
    final l10n = context.l10n;
    final radius = context.shapes.borderRadius(24);
    final reduceMotion =
        MediaQuery.disableAnimationsOf(context) ||
        MediaQuery.reduceMotionOf(context);

    return DecoratedBox(
      decoration: ShapeDecoration(
        shadows: [
          BoxShadow(
            color: Colors.black.withValues(
              alpha: theme.brightness == Brightness.dark ? 0.4 : 0.1,
            ),
            blurRadius: 24,
            offset: const Offset(0, 8),
          ),
        ],
        shape: RoundedSuperellipseBorder(borderRadius: radius),
      ),
      child: ClipRSuperellipse(
        borderRadius: radius,
        child: BackdropFilter(
          filter: createBlurFilter(blurSigma),
          child: Container(
            padding: const EdgeInsets.fromLTRB(20, 24, 20, 20),
            decoration: ShapeDecoration(
              color: scheme.surfaceContainer.withValues(alpha: 0.72),
              shape: RoundedSuperellipseBorder(
                borderRadius: radius,
                side: BorderSide(
                  color: scheme.outlineVariant.withValues(alpha: 0.4),
                ),
              ),
            ),
            child: AnimatedSize(
              duration: reduceMotion
                  ? Duration.zero
                  : const Duration(milliseconds: 240),
              curve: Curves.easeOutCubic,
              child: _showNativeForm
                  ? LoginForm(
                      onSuccess: () {
                        if (mounted) {
                          Navigator.of(context).pop(true);
                        }
                      },
                      onFallbackToWebView: _loginWithWebView,
                    )
                  : Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        FilledButton.icon(
                          key: const ValueKey('login-webview-primary'),
                          onPressed: _loginWithWebView,
                          icon: const Icon(Symbols.login_rounded, size: 20),
                          label: Text(l10n.authCf_webViewLogin),
                          style: FilledButton.styleFrom(
                            minimumSize: const Size(double.infinity, 52),
                            shape: RoundedSuperellipseBorder(
                              borderRadius: context.shapes.borderRadius(28),
                            ),
                          ),
                        ),
                        const SizedBox(height: 12),
                        Text(
                          l10n.login_browserHint,
                          textAlign: TextAlign.center,
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: scheme.onSurfaceVariant.withValues(
                              alpha: 0.8,
                            ),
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

  /// 分割线 + NodeSeek 备选登录方式（原生密码/邮箱验证码 + Linux Cookie 导入）
  Widget _buildAltLogin(BuildContext context, ColorScheme scheme) {
    final l10n = context.l10n;
    final buttonStyle = OutlinedButton.styleFrom(
      minimumSize: const Size(double.infinity, 52),
      shape: RoundedSuperellipseBorder(
        borderRadius: context.shapes.borderRadius(28),
      ),
      side: BorderSide(color: scheme.outlineVariant.withValues(alpha: 0.6)),
    );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _DividerWithLabel(label: l10n.authCf_orDivider),
        const SizedBox(height: 16),
        if (!_showNativeForm)
          OutlinedButton.icon(
            key: const ValueKey('login-native-toggle'),
            onPressed: () => setState(() => _showNativeForm = true),
            icon: const Icon(Symbols.password_rounded, size: 20),
            label: Text(l10n.authCf_nativeLogin),
            style: buttonStyle,
          )
        else
          OutlinedButton.icon(
            onPressed: () => setState(() => _showNativeForm = false),
            icon: const Icon(Symbols.language_rounded, size: 20),
            label: Text(l10n.authCf_webViewLogin),
            style: buttonStyle,
          ),
        if (Platform.isLinux) ...[
          const SizedBox(height: 10),
          OutlinedButton.icon(
            key: const ValueKey('login-cookie-import'),
            onPressed: _loginWithCookie,
            icon: const Icon(Symbols.cookie_rounded, size: 20),
            label: Text(l10n.authCf_cookieImport),
            style: buttonStyle,
          ),
        ],
      ],
    );
  }

  Widget _stagger(int index, Widget child) {
    return FadeTransition(
      opacity: _fades[index],
      child: SlideTransition(position: _slides[index], child: child),
    );
  }
}

class _DividerWithLabel extends StatelessWidget {
  const _DividerWithLabel({required this.label});

  final String label;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        const Expanded(child: Divider()),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12),
          child: Text(
            label,
            style: Theme.of(context).textTheme.bodySmall?.copyWith(
              color: Theme.of(context).colorScheme.onSurfaceVariant,
            ),
          ),
        ),
        const Expanded(child: Divider()),
      ],
    );
  }
}
