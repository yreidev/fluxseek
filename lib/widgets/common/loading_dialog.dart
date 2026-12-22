import 'package:common_ui/common_ui.dart'
    show GlassRecipe, GlassSettingsScope, GlassSurfaceFrame, UiShapesContext;
import 'package:material_ui/material_ui.dart';
import '../../utils/dialog_utils.dart';
import 'loading_spinner.dart';

/// 持有自身 [NavigatorState] 的弹窗控制器。
///
/// 即使发起弹窗的页面在异步操作期间已经销毁（`mounted == false`），
/// 依然能够安全关闭对应的加载对话框，避免永久卡在「正在退出…」等状态。
class LoadingDialogController {
  LoadingDialogController._(this._navigator);

  final NavigatorState _navigator;
  Route<dynamic>? _route;
  bool _hidden = false;

  void _attachRoute(Route<dynamic> route) {
    _route = route;
    if (_hidden && route.isActive) {
      _removeRouteSafely(route);
    }
  }

  /// 安全关闭本控制器对应的加载弹窗（幂等，不依赖调用方 `mounted`）。
  void hide() {
    if (_hidden) return;
    _hidden = true;

    final route = _route;
    if (route != null) {
      if (route.isActive) {
        _removeRouteSafely(route);
      }
      return;
    }

    // 兜底：route 尚未 attach（例如同一帧立即 hide）时，尝试移除当前顶层弹窗。
    if (_navigator.mounted && _navigator.canPop()) {
      _navigator.pop();
    }
  }

  void _removeRouteSafely(Route<dynamic> route) {
    final nav = route.navigator ?? _navigator;
    if (!nav.mounted || !route.isActive) return;
    if (route.isCurrent) {
      nav.pop();
    } else {
      nav.removeRoute(route);
    }
  }
}

/// 显示 Loading 对话框。
///
/// 推荐用法（防止 `mounted` 变 false 后卡死）：
/// ```dart
/// final loading = LoadingDialog.show(context, message: '正在退出...');
/// try {
///   await doWork();
/// } finally {
///   loading.hide();
/// }
/// ```
///
/// 仍保留静态 [hide] 以兼容旧调用方。
class LoadingDialog {
  static LoadingDialogController show(
    BuildContext context, {
    String? message,
    bool useRootNavigator = true,
  }) {
    final navigator = Navigator.of(context, rootNavigator: useRootNavigator);
    final controller = LoadingDialogController._(navigator);

    showAppDialog<void>(
      context: context,
      barrierDismissible: false,
      barrierColor: Colors.black26,
      useRootNavigator: useRootNavigator,
      builder: (dialogContext) {
        final route = ModalRoute.of(dialogContext);
        if (route != null) {
          controller._attachRoute(route);
        }
        return _LoadingDialogContent(message: message);
      },
    );

    return controller;
  }

  static void hide(BuildContext context, {bool useRootNavigator = true}) {
    final navigator = Navigator.maybeOf(
      context,
      rootNavigator: useRootNavigator,
    );
    if (navigator != null && navigator.canPop()) {
      navigator.pop();
    }
  }
}

class _LoadingDialogContent extends StatelessWidget {
  final String? message;

  const _LoadingDialogContent({this.message});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    return Center(
      child: DecoratedBox(
        decoration: ShapeDecoration(
          shape: RoundedSuperellipseBorder(
            borderRadius: context.shapes.borderRadius(16),
          ),
          shadows: GlassSettingsScope.of(context).shadows
              ? [
                  BoxShadow(
                    color: Colors.black.withValues(
                      alpha: theme.brightness == Brightness.dark ? 0.28 : 0.10,
                    ),
                    blurRadius: 20,
                    offset: const Offset(0, 4),
                  ),
                ]
              : null,
        ),
        child: GlassSurfaceFrame(
          radius: 16,
          recipe: GlassRecipe.dialog,
          child: Material(
            type: MaterialType.transparency,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 32, vertical: 24),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const LoadingSpinner(size: 36),
                  if (message != null) ...[
                    const SizedBox(height: 16),
                    Text(
                      message!,
                      style: theme.textTheme.bodyMedium?.copyWith(
                        color: theme.colorScheme.onSurfaceVariant,
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
