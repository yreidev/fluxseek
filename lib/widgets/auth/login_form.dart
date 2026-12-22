import 'dart:async';

import 'package:app_icons/app_icons.dart';
import 'package:m3e_ui/m3e_ui.dart';
import 'package:material_ui/material_ui.dart';

import '../../l10n/s.dart';
import '../../services/auth/nodeseek_native_auth_service.dart';
import '../../services/credential_store_service.dart';
import '../../services/toast_service.dart';
import '../common/captcha_panel.dart';
import 'two_factor_dialog.dart';

/// 登录模式。
enum NativeLoginMode { password, emailCode }

/// 校验登录用户名或邮箱。
String? validateLoginUsername(
  String? value, {
  String requiredMessage = '请输入用户名或邮箱',
}) {
  if (value == null || value.trim().isEmpty) {
    return requiredMessage;
  }
  return null;
}

/// 校验登录密码。
String? validateLoginPassword(
  String? value, {
  String requiredMessage = '请输入密码',
}) {
  if (value == null || value.isEmpty) {
    return requiredMessage;
  }
  return null;
}

/// 校验邮箱格式。
String? validateEmail(
  String? value, {
  String invalidMessage = '请输入有效的邮箱地址',
}) {
  final trimmed = value?.trim() ?? '';
  if (trimmed.isEmpty ||
      !RegExp(r'^[^\s@]+@[^\s@]+\.[^\s@]+$').hasMatch(trimmed)) {
    return invalidMessage;
  }
  return null;
}

/// 校验邮件验证码。
String? validateEmailCode(
  String? value, {
  String requiredMessage = '请输入邮件验证码',
}) {
  if (value == null || value.trim().isEmpty) {
    return requiredMessage;
  }
  return null;
}

/// NodeSeek 原生登录表单（支持密码 + Turnstile + 2FA，以及邮箱验证码登录）。
///
/// 保持 `WebViewLoginPage` 为推荐主路径/回退路径，确保现有认证绝不回归。
class LoginForm extends StatefulWidget {
  const LoginForm({
    super.key,
    required this.onSuccess,
    this.onFallbackToWebView,
    this.authService,
    this.requestCaptcha,
    this.initialUsername,
  });

  final VoidCallback onSuccess;
  final VoidCallback? onFallbackToWebView;
  final NodeSeekNativeAuthService? authService;
  final Future<String?> Function(BuildContext context)? requestCaptcha;
  final String? initialUsername;

  @override
  State<LoginForm> createState() => _LoginFormState();
}

class _LoginFormState extends State<LoginForm> {
  static const Duration _feedbackDelay = Duration(milliseconds: 250);

  final _formKey = GlobalKey<FormState>();
  final _usernameController = TextEditingController();
  final _passwordController = TextEditingController();
  final _emailController = TextEditingController();
  final _codeController = TextEditingController();

  NativeLoginMode _mode = NativeLoginMode.password;
  bool _obscurePassword = true;
  bool _rememberPassword = true;
  bool _submitting = false;
  bool _showProgressText = false;
  String? _progressMessage;
  String? _errorMessage;
  Timer? _feedbackTimer;
  Timer? _resendTimer;
  int _resendCooldown = 0;

  NodeSeekNativeAuthService get _service =>
      widget.authService ?? NodeSeekNativeAuthService.instance;

  @override
  void initState() {
    super.initState();
    if (widget.initialUsername != null && widget.initialUsername!.isNotEmpty) {
      _usernameController.text = widget.initialUsername!;
    } else {
      _loadSavedCredentials();
    }
  }

  Future<void> _loadSavedCredentials() async {
    final creds = await CredentialStoreService().load();
    if (!mounted) return;
    if (creds.username != null &&
        creds.username!.isNotEmpty &&
        _usernameController.text.isEmpty) {
      _usernameController.text = creds.username!;
    }
    if (creds.password != null &&
        creds.password!.isNotEmpty &&
        _passwordController.text.isEmpty) {
      _passwordController.text = creds.password!;
    }
  }

  @override
  void dispose() {
    _feedbackTimer?.cancel();
    _resendTimer?.cancel();
    _usernameController.dispose();
    _passwordController.dispose();
    _emailController.dispose();
    _codeController.dispose();
    super.dispose();
  }

  void _beginFeedback(String message) {
    _feedbackTimer?.cancel();
    _progressMessage = message;
    _showProgressText = false;
    _feedbackTimer = Timer(_feedbackDelay, () {
      if (mounted && _submitting) {
        setState(() => _showProgressText = true);
      }
    });
  }

  void _endFeedback() {
    _feedbackTimer?.cancel();
    _showProgressText = false;
    _progressMessage = null;
  }

  Future<String?> _obtainCaptchaToken(BuildContext context) {
    final override = widget.requestCaptcha;
    if (override != null) return override(context);
    return showCaptchaSheet(context);
  }

  Future<void> _sendEmailCode() async {
    if (_submitting || _resendCooldown > 0) return;
    final l10n = context.l10n;
    final emailErr = validateEmail(
      _emailController.text,
      invalidMessage: l10n.authCf_emailInvalid,
    );
    if (emailErr != null) {
      setState(() => _errorMessage = emailErr);
      return;
    }

    setState(() {
      _submitting = true;
      _errorMessage = null;
    });
    _beginFeedback(l10n.authCf_verifyingProgress);

    try {
      final token = await _obtainCaptchaToken(context);
      if (!mounted) return;
      if (token == null || token.isEmpty) return;

      final res = await _service.sendEmailSignInCode(
        email: _emailController.text,
        captchaToken: token,
      );
      if (!mounted) return;
      if (res.success) {
        ToastService.showSuccess(S.current.authCf_codeSent);
        _startResendCooldown();
      } else {
        setState(() => _errorMessage = res.message ?? l10n.authCf_loginFailed);
      }
    } finally {
      _endFeedback();
      if (mounted) setState(() => _submitting = false);
    }
  }

  void _startResendCooldown() {
    _resendTimer?.cancel();
    setState(() => _resendCooldown = 60);
    _resendTimer = Timer.periodic(const Duration(seconds: 1), (timer) {
      if (!mounted) {
        timer.cancel();
        return;
      }
      if (_resendCooldown <= 1) {
        timer.cancel();
        setState(() => _resendCooldown = 0);
      } else {
        setState(() => _resendCooldown--);
      }
    });
  }

  Future<void> _submit() async {
    if (_submitting) return;
    if (!(_formKey.currentState?.validate() ?? false)) return;

    final l10n = context.l10n;
    setState(() {
      _submitting = true;
      _errorMessage = null;
    });
    _beginFeedback(l10n.authCf_verifyingProgress);

    try {
      if (_mode == NativeLoginMode.password) {
        final username = _usernameController.text.trim();
        final password = _passwordController.text;
        final captchaToken = await _obtainCaptchaToken(context);
        if (!mounted) return;
        if (captchaToken == null || captchaToken.isEmpty) return;

        _beginFeedback(l10n.authCf_signingInProgress);
        final result = await _service.signInWithPassword(
          username: username,
          password: password,
          captchaToken: captchaToken,
        );
        if (!mounted) return;
        await _handleAuthResult(result, username: username, password: password);
      } else {
        _beginFeedback(l10n.authCf_signingInProgress);
        final result = await _service.signInWithEmailCode(
          email: _emailController.text.trim(),
          code: _codeController.text.trim(),
        );
        if (!mounted) return;
        await _handleAuthResult(result);
      }
    } finally {
      _endFeedback();
      if (mounted) setState(() => _submitting = false);
    }
  }

  Future<void> _handleAuthResult(
    NativeAuthResult result, {
    String? username,
    String? password,
  }) async {
    final l10n = context.l10n;
    switch (result) {
      case NativeAuthSuccess():
        if (username != null && password != null) {
          if (_rememberPassword) {
            await CredentialStoreService().save(username, password);
          } else {
            await CredentialStoreService().clear();
          }
        }
        _passwordController.clear();
        widget.onSuccess();
      case NativeAuthNeedTwoFactor(:final otpSession):
        if (!mounted) return;
        final ok = await showTwoFactorDialog(
          context,
          onFallbackToWebView: widget.onFallbackToWebView,
          onSubmit: (code) async {
            final twoFaRes = await _service.verifyTwoFactor(
              otpCode: code,
              otpSession: otpSession,
              fallbackUsername: username ?? '',
            );
            return switch (twoFaRes) {
              NativeAuthSuccess() => null,
              NativeAuthNeedTwoFactor() => l10n.authCf_loginFailed,
              NativeAuthFailure(:final message) => message,
            };
          },
        );
        if (ok == true && mounted) {
          if (username != null && password != null && _rememberPassword) {
            await CredentialStoreService().save(username, password);
          }
          _passwordController.clear();
          widget.onSuccess();
        }
      case NativeAuthFailure(:final message):
        setState(
          () => _errorMessage = message.isNotEmpty
              ? message
              : l10n.authCf_loginFailed,
        );
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final l10n = context.l10n;

    return AutofillGroup(
      child: Form(
        key: _formKey,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            M3eButtonGroup<NativeLoginMode>(
              selected: _mode,
              items: [
                M3eButtonGroupItem(
                  value: NativeLoginMode.password,
                  label: Text(l10n.authCf_modePassword),
                ),
                M3eButtonGroupItem(
                  value: NativeLoginMode.emailCode,
                  label: Text(l10n.authCf_modeEmail),
                ),
              ],
              onSelected: (mode) {
                if (_submitting) return;
                setState(() {
                  _mode = mode;
                  _errorMessage = null;
                });
              },
            ),
            const SizedBox(height: 16),
            if (_mode == NativeLoginMode.password) ...[
              TextFormField(
                key: const ValueKey('native-login-username'),
                controller: _usernameController,
                enabled: !_submitting,
                textInputAction: TextInputAction.next,
                autofillHints: const [
                  AutofillHints.username,
                  AutofillHints.email,
                ],
                decoration: InputDecoration(
                  labelText: l10n.authCf_usernameLabel,
                  hintText: l10n.authCf_usernameHint,
                  prefixIcon: const Icon(Symbols.person_rounded),
                  border: const OutlineInputBorder(),
                ),
                validator: (v) => validateLoginUsername(
                  v,
                  requiredMessage: l10n.authCf_usernameRequired,
                ),
              ),
              const SizedBox(height: 12),
              TextFormField(
                key: const ValueKey('native-login-password'),
                controller: _passwordController,
                enabled: !_submitting,
                obscureText: _obscurePassword,
                textInputAction: TextInputAction.go,
                autofillHints: const [AutofillHints.password],
                decoration: InputDecoration(
                  labelText: l10n.authCf_passwordLabel,
                  hintText: l10n.authCf_passwordHint,
                  prefixIcon: const Icon(Symbols.lock_rounded),
                  border: const OutlineInputBorder(),
                  suffixIcon: IconButton(
                    key: const ValueKey('native-login-toggle-password'),
                    tooltip: _obscurePassword
                        ? l10n.authCf_showPassword
                        : l10n.authCf_hidePassword,
                    icon: Icon(
                      _obscurePassword
                          ? Symbols.visibility_rounded
                          : Symbols.visibility_off_rounded,
                    ),
                    onPressed: _submitting
                        ? null
                        : () => setState(
                            () => _obscurePassword = !_obscurePassword,
                          ),
                  ),
                ),
                validator: (v) => validateLoginPassword(
                  v,
                  requiredMessage: l10n.authCf_passwordRequired,
                ),
                onFieldSubmitted: (_) => _submit(),
              ),
              const SizedBox(height: 4),
              InkWell(
                borderRadius: BorderRadius.circular(8),
                onTap: _submitting
                    ? null
                    : () => setState(
                        () => _rememberPassword = !_rememberPassword,
                      ),
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 6),
                  child: Row(
                    children: [
                      Checkbox(
                        value: _rememberPassword,
                        onChanged: _submitting
                            ? null
                            : (v) => setState(
                                () => _rememberPassword = v ?? false,
                              ),
                      ),
                      Expanded(
                        child: Text(
                          l10n.authCf_rememberPassword,
                          style: theme.textTheme.bodyMedium,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ] else ...[
              TextFormField(
                key: const ValueKey('native-login-email'),
                controller: _emailController,
                enabled: !_submitting,
                keyboardType: TextInputType.emailAddress,
                textInputAction: TextInputAction.next,
                autofillHints: const [AutofillHints.email],
                decoration: InputDecoration(
                  labelText: l10n.authCf_emailLabel,
                  hintText: l10n.authCf_emailHint,
                  prefixIcon: const Icon(Symbols.email_rounded),
                  border: const OutlineInputBorder(),
                ),
                validator: (v) => validateEmail(
                  v,
                  invalidMessage: l10n.authCf_emailInvalid,
                ),
              ),
              const SizedBox(height: 12),
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                    child: TextFormField(
                      key: const ValueKey('native-login-email-code'),
                      controller: _codeController,
                      enabled: !_submitting,
                      textInputAction: TextInputAction.go,
                      autofillHints: const [AutofillHints.oneTimeCode],
                      decoration: InputDecoration(
                        labelText: l10n.authCf_emailCodeLabel,
                        hintText: l10n.authCf_emailCodeHint,
                        prefixIcon: const Icon(Symbols.pin_rounded),
                        border: const OutlineInputBorder(),
                      ),
                      validator: (v) => validateEmailCode(
                        v,
                        requiredMessage: l10n.authCf_emailCodeRequired,
                      ),
                      onFieldSubmitted: (_) => _submit(),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Padding(
                    padding: const EdgeInsets.only(top: 4),
                    child: OutlinedButton(
                      onPressed: (_submitting || _resendCooldown > 0)
                          ? null
                          : _sendEmailCode,
                      child: Text(
                        _resendCooldown > 0
                            ? l10n.authCf_resendCode(_resendCooldown)
                            : l10n.authCf_sendCode,
                      ),
                    ),
                  ),
                ],
              ),
            ],
            if (_errorMessage != null) ...[
              const SizedBox(height: 10),
              Semantics(
                liveRegion: true,
                child: Text(
                  _errorMessage!,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: scheme.error,
                  ),
                ),
              ),
            ],
            const SizedBox(height: 14),
            FilledButton(
              key: const ValueKey('native-login-submit'),
              onPressed: _submitting ? null : _submit,
              style: FilledButton.styleFrom(
                minimumSize: const Size(double.infinity, 48),
              ),
              child: _submitting
                  ? Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        const SizedBox.square(
                          dimension: 18,
                          child: M3eCircularProgress(size: 18, strokeWidth: 2),
                        ),
                        if (_showProgressText && _progressMessage != null) ...[
                          const SizedBox(width: 10),
                          Semantics(
                            liveRegion: true,
                            child: Text(_progressMessage!),
                          ),
                        ],
                      ],
                    )
                  : Text(l10n.authCf_signInAction),
            ),
            const SizedBox(height: 8),
            Text(
              l10n.authCf_nativeLoginHint,
              textAlign: TextAlign.center,
              style: theme.textTheme.bodySmall?.copyWith(
                color: scheme.onSurfaceVariant,
              ),
            ),
            if (widget.onFallbackToWebView != null) ...[
              const SizedBox(height: 4),
              TextButton(
                onPressed: _submitting ? null : widget.onFallbackToWebView,
                child: Text(l10n.authCf_useWebViewFallback),
              ),
            ],
          ],
        ),
      ),
    );
  }
}
