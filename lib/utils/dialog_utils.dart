import 'package:common_ui/common_ui.dart'
    show
        InteractionModalBottomSheetRoute,
        InteractionPageRoute,
        InterruptibleRoute,
        PredictiveBackModalStyle,
        RouteContentInteraction,
        RouteInputGate,
        wrapPredictiveBackForModalRoute;
import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:m3e_ui/m3e_ui.dart' show M3eFlags, M3eMotion;
import 'package:material_ui/material_ui.dart';

import '../providers/preferences_provider.dart';
import '../providers/shortcut_provider.dart';
import 'blur_config.dart';

/// 根据用户偏好判断是否启用模糊
bool _isBlurEnabled(BuildContext context) {
  final container = ProviderScope.containerOf(context, listen: false);
  final prefs = container.read(preferencesProvider);
  return prefs.dialogBlur;
}

/// 构建带场景分档动画模糊效果的遮罩层
///
/// 固定模糊核（避免转场期间逐帧变更 sigma 导致 GPU 反复重建模糊核），
/// 通过 [FadeTransition] 对模糊层做合成层淡入；当 [ModalBlurCoordinator.blurReady]
/// 为 false 时自动回退纯遮罩，避免首帧卡顿。
Widget _buildAnimatedBlurBarrier({
  required Widget barrier,
  required Animation<double> animation,
  required ModalBlurScene scene,
  ValueListenable<bool>? blurReady,
}) {
  Widget buildLayer(Animation<double> effectiveOpacity) {
    return Stack(
      fit: StackFit.expand,
      children: [
        IgnorePointer(
          child: buildFixedSigmaBlurLayer(
            opacity: effectiveOpacity,
            scene: scene,
          ),
        ),
        barrier,
      ],
    );
  }

  if (blurReady == null) {
    return buildLayer(animation);
  }

  return ValueListenableBuilder<bool>(
    valueListenable: blurReady,
    builder: (context, ready, _) {
      if (!ready) return barrier;
      return buildLayer(animation);
    },
  );
}

Future<T?> _pushShortcutManagedRoute<T>({
  required BuildContext context,
  required NavigatorState navigator,
  required Route<T> route,
  ShortcutSurfaceConfig? shortcutSurface,
}) {
  if (shortcutSurface == null) {
    return navigator.push(route);
  }

  final container = ProviderScope.containerOf(context, listen: false);
  final registry = container.read(shortcutSurfaceRegistryProvider.notifier);
  final owner = Object();

  registry.register(
    owner: owner,
    id: shortcutSurface.id,
    triggerAction: shortcutSurface.triggerAction,
    repeatActions: shortcutSurface.repeatActions,
    kind: shortcutSurface.kind,
    repeatBehavior: shortcutSurface.repeatBehavior,
    blocksShortcuts: shortcutSurface.blocksShortcuts,
    passthroughActions: shortcutSurface.passthroughActions,
    route: route,
    onClose: () {
      final routeNavigator = route.navigator;
      if (routeNavigator != null && (route.isCurrent || route.isActive)) {
        routeNavigator.pop();
      }
    },
    onFocus: () {
      final routeNavigator = route.navigator;
      if (routeNavigator == null || route.isCurrent) return;
      routeNavigator.popUntil((candidate) => identical(candidate, route));
    },
  );

  return navigator.push(route).whenComplete(() {
    registry.unregister(owner: owner);
  });
}

/// 推送受快捷键 surface 管理的路由。
///
/// 支持直接传入已有 [route]，或传入 [builder] 自动构造可中断的 [InteractionPageRoute]。
Future<T?> pushAppRoute<T>({
  required BuildContext context,
  Route<T>? route,
  WidgetBuilder? builder,
  RouteSettings? routeSettings,
  bool fullscreenDialog = false,
  bool useRootNavigator = true,
  ShortcutSurfaceConfig? shortcutSurface,
}) {
  assert(
    (route != null) ^ (builder != null),
    'pushAppRoute requires either route or builder, not both.',
  );
  final effectiveRoute =
      route ??
      InteractionPageRoute<T>(
        builder: builder!,
        settings: routeSettings,
        fullscreenDialog: fullscreenDialog,
      );
  final navigator = Navigator.of(context, rootNavigator: useRootNavigator);
  return _pushShortcutManagedRoute(
    context: context,
    navigator: navigator,
    route: effectiveRoute,
    shortcutSurface: shortcutSurface,
  );
}

/// 替代 [showDialog]，自动根据用户偏好与场景分档添加背景高斯模糊，
/// 并接入可中断输入门控与 Android 预测式返回协调。
///
/// 默认使用 [ModalBlurScene.dialog]。
Future<T?> showAppDialog<T>({
  required BuildContext context,
  required WidgetBuilder builder,
  bool barrierDismissible = true,
  Color? barrierColor,
  String? barrierLabel,
  bool useRootNavigator = true,
  RouteSettings? routeSettings,
  bool blur = true,
  ModalBlurScene blurScene = ModalBlurScene.dialog,
  ValueChanged<double>? onBlurSigmaChanged,
  ValueListenable<bool>? blurReady,
  bool filterBackdrop = true,
  Duration transitionDuration = const Duration(milliseconds: 150),
  Duration? reverseTransitionDuration,
  ShortcutSurfaceConfig? shortcutSurface,
  VoidCallback? onDisposed,
}) {
  final enableBlur = blur && _isBlurEnabled(context);
  final navigator = Navigator.of(context, rootNavigator: useRootNavigator);

  final themes = InheritedTheme.capture(from: context, to: navigator.context);

  final route = _BlurRawDialogRoute<T>(
    pageBuilder: (buildContext, animation, secondaryAnimation) {
      final Widget pageChild = Builder(builder: builder);
      return themes.wrap(SafeArea(child: pageChild));
    },
    barrierDismissible: barrierDismissible,
    barrierColor:
        barrierColor ??
        (enableBlur
            ? blurBarrierColorFor(Theme.of(context).brightness, blurScene)
            : Colors.black54),
    barrierLabel:
        barrierLabel ??
        MaterialLocalizations.of(context).modalBarrierDismissLabel,
    transitionDuration: transitionDuration,
    reverseTransitionDuration: reverseTransitionDuration,
    transitionBuilder: _buildMaterialDialogTransitions,
    settings: routeSettings,
    enableBlur: enableBlur,
    blurScene: blurScene,
    onBlurSigmaChanged: onBlurSigmaChanged,
    blurReady: blurReady,
    filterBackdrop: filterBackdrop,
    onDisposed: onDisposed,
  );

  return _pushShortcutManagedRoute(
    context: context,
    navigator: navigator,
    route: route,
    shortcutSurface: shortcutSurface,
  );
}

/// 替代 [showGeneralDialog]，自动根据用户偏好与场景分档添加背景高斯模糊，
/// 并接入可中断输入门控与 Android 预测式返回协调。
Future<T?> showAppGeneralDialog<T extends Object?>({
  required BuildContext context,
  required RoutePageBuilder pageBuilder,
  bool barrierDismissible = false,
  String? barrierLabel,
  Color? barrierColor,
  Duration transitionDuration = const Duration(milliseconds: 200),
  Duration? reverseTransitionDuration,
  RouteTransitionsBuilder? transitionBuilder,
  bool useRootNavigator = true,
  RouteSettings? routeSettings,
  bool blur = true,
  ModalBlurScene blurScene = ModalBlurScene.dialog,
  ValueChanged<double>? onBlurSigmaChanged,
  ValueListenable<bool>? blurReady,
  bool filterBackdrop = true,
  ShortcutSurfaceConfig? shortcutSurface,
  VoidCallback? onDisposed,
}) {
  final enableBlur = blur && _isBlurEnabled(context);
  final navigator = Navigator.of(context, rootNavigator: useRootNavigator);
  final route = _BlurRawDialogRoute<T>(
    pageBuilder: pageBuilder,
    barrierDismissible: barrierDismissible,
    barrierLabel: barrierLabel,
    barrierColor:
        barrierColor ??
        (enableBlur
            ? blurBarrierColorFor(Theme.of(context).brightness, blurScene)
            : const Color(0x80000000)),
    transitionDuration: transitionDuration,
    reverseTransitionDuration: reverseTransitionDuration,
    transitionBuilder: transitionBuilder,
    settings: routeSettings,
    enableBlur: enableBlur,
    blurScene: blurScene,
    onBlurSigmaChanged: onBlurSigmaChanged,
    blurReady: blurReady,
    filterBackdrop: filterBackdrop,
    onDisposed: onDisposed,
  );

  return _pushShortcutManagedRoute(
    context: context,
    navigator: navigator,
    route: route,
    shortcutSurface: shortcutSurface,
  );
}

/// Material Design / M3E 对话框过渡动画
Widget _buildMaterialDialogTransitions(
  BuildContext context,
  Animation<double> animation,
  Animation<double> secondaryAnimation,
  Widget child,
) {
  if (M3eFlags.of(context).enabled) {
    final scale = animation.status == AnimationStatus.reverse
        ? const AlwaysStoppedAnimation(1.0)
        : Tween<double>(begin: 0.92, end: 1.0).animate(
            CurvedAnimation(parent: animation, curve: _kDialogEnterCurve),
          );
    return FadeTransition(
      opacity: CurvedAnimation(parent: animation, curve: Curves.easeOut),
      child: ScaleTransition(scale: scale, child: child),
    );
  }
  return FadeTransition(
    opacity: CurvedAnimation(parent: animation, curve: Curves.easeOut),
    child: child,
  );
}

/// 对话框入场弹簧曲线: defaultSpatial (0.8/380) 在 250ms 窗口内的解析解。
final Curve _kDialogEnterCurve = M3eMotion.defaultSpatial.curveFor(
  const Duration(milliseconds: 250),
);

/// 替代 [showModalBottomSheet]，自动根据用户偏好与场景分档添加背景高斯模糊，
/// 并基于 [InteractionModalBottomSheetRoute] 接入可中断路由与预测式返回协调。
///
/// 默认使用 [ModalBlurScene.sheet]。
Future<T?> showAppBottomSheet<T>({
  required BuildContext context,
  required WidgetBuilder builder,
  Color? backgroundColor,
  String? barrierLabel,
  double? elevation,
  ShapeBorder? shape,
  Clip? clipBehavior,
  BoxConstraints? constraints,
  Color? barrierColor,
  bool isScrollControlled = false,
  bool useRootNavigator = false,
  bool isDismissible = true,
  bool enableDrag = true,
  bool respectPopScopeOnDrag = false,
  bool? showDragHandle,
  bool useSafeArea = false,
  RouteSettings? routeSettings,
  AnimationController? transitionAnimationController,
  VoidCallback? onDisposed,
  Offset? anchorPoint,
  AnimationStyle? sheetAnimationStyle,
  bool blur = true,
  ModalBlurScene blurScene = ModalBlurScene.sheet,
  ValueChanged<double>? onBlurSigmaChanged,
  ValueListenable<bool>? blurReady,
  bool filterBackdrop = true,
  ShortcutSurfaceConfig? shortcutSurface,
}) {
  final enableBlur = blur && _isBlurEnabled(context);
  final NavigatorState navigator = Navigator.of(
    context,
    rootNavigator: useRootNavigator,
  );

  final route = _BlurModalBottomSheetRoute<T>(
    builder: builder,
    capturedThemes: InheritedTheme.capture(
      from: context,
      to: navigator.context,
    ),
    isScrollControlled: isScrollControlled,
    barrierLabel:
        barrierLabel ??
        MaterialLocalizations.of(context).modalBarrierDismissLabel,
    modalBarrierColor:
        barrierColor ??
        (enableBlur
            ? blurBarrierColorFor(Theme.of(context).brightness, blurScene)
            : Theme.of(context).bottomSheetTheme.modalBarrierColor),
    isDismissible: isDismissible,
    enableDrag: enableDrag,
    respectPopScopeOnDrag: respectPopScopeOnDrag,
    showDragHandle: showDragHandle,
    backgroundColor: backgroundColor,
    elevation: elevation,
    shape: shape,
    clipBehavior: clipBehavior,
    constraints: constraints,
    settings: routeSettings,
    transitionAnimationController: transitionAnimationController,
    onDisposed: onDisposed,
    anchorPoint: anchorPoint,
    useSafeArea: useSafeArea,
    sheetAnimationStyle: sheetAnimationStyle,
    enableBlur: enableBlur,
    blurScene: blurScene,
    onBlurSigmaChanged: onBlurSigmaChanged,
    blurReady: blurReady,
    filterBackdrop: filterBackdrop,
  );

  return _pushShortcutManagedRoute(
    context: context,
    navigator: navigator,
    route: route,
    shortcutSurface: shortcutSurface,
  );
}

/// 将公共模糊动画进度同步给无法被 Flutter 背景取样的原生内容。
mixin _ModalBlurSync<T> on ModalRoute<T> {
  bool get enableBlur;
  ValueChanged<double>? get onBlurSigmaChanged;
  ModalBlurScene get blurScene;

  void _syncBlur() => onBlurSigmaChanged?.call(
    enableBlur
        ? blurSigmaFor(blurScene) * (animation?.value ?? 0).clamp(0.0, 1.0)
        : 0,
  );

  @override
  void install() {
    super.install();
    if (onBlurSigmaChanged != null) {
      animation?.addListener(_syncBlur);
      _syncBlur();
    }
  }

  @override
  void dispose() {
    animation?.removeListener(_syncBlur);
    onBlurSigmaChanged?.call(0);
    super.dispose();
  }
}

/// 支持场景分档动画模糊与预测式返回的 InteractionModalBottomSheetRoute 子类
class _BlurModalBottomSheetRoute<T> extends InteractionModalBottomSheetRoute<T>
    with _ModalBlurSync<T> {
  @override
  final bool enableBlur;
  @override
  final ModalBlurScene blurScene;
  @override
  final ValueChanged<double>? onBlurSigmaChanged;
  final ValueListenable<bool>? blurReady;
  final bool filterBackdrop;
  final VoidCallback? onDisposed;
  final bool respectPopScopeOnDrag;
  VoidCallback? _releaseSuspension;

  _BlurModalBottomSheetRoute({
    required super.builder,
    super.capturedThemes,
    super.barrierLabel,
    super.backgroundColor,
    super.elevation,
    super.shape,
    super.clipBehavior,
    super.constraints,
    super.modalBarrierColor,
    super.isDismissible,
    super.enableDrag,
    super.showDragHandle,
    required super.isScrollControlled,
    super.settings,
    super.transitionAnimationController,
    super.anchorPoint,
    super.useSafeArea,
    super.sheetAnimationStyle,
    this.enableBlur = false,
    this.blurScene = ModalBlurScene.sheet,
    this.onBlurSigmaChanged,
    this.blurReady,
    this.filterBackdrop = true,
    this.onDisposed,
    this.respectPopScopeOnDrag = false,
  });

  @override
  void install() {
    super.install();
    if (enableBlur) {
      _releaseSuspension = ModalBlurCoordinator.acquire();
    }
  }

  @override
  bool didPop(T? result) {
    if (respectPopScopeOnDrag &&
        controller?.status == AnimationStatus.reverse &&
        popDisposition == RoutePopDisposition.doNotPop) {
      controller?.forward();
      Future.microtask(() {
        if (isCurrent) onPopInvokedWithResult(false, result);
      });
      return false;
    }
    return super.didPop(result);
  }

  @override
  void dispose() {
    _releaseSuspension?.call();
    _releaseSuspension = null;
    onDisposed?.call();
    super.dispose();
  }

  @override
  Widget buildModalBarrier() {
    final barrier = super.buildModalBarrier();
    if (!enableBlur || !filterBackdrop) return barrier;
    return _buildAnimatedBlurBarrier(
      barrier: barrier,
      animation: animation!,
      scene: blurScene,
      blurReady: blurReady,
    );
  }
}

/// 支持场景分档动画模糊、可中断输入与预测式返回的 RawDialogRoute 替代
class _BlurRawDialogRoute<T> extends PopupRoute<T>
    with _ModalBlurSync<T>, InterruptibleRoute<T> {
  final RoutePageBuilder pageBuilder;
  final bool _barrierDismissible;
  final String? _barrierLabel;
  final Color _barrierColor;
  final Duration _transitionDuration;
  final Duration? _reverseTransitionDuration;
  final RouteTransitionsBuilder? _transitionBuilder;
  @override
  final bool enableBlur;
  @override
  final ModalBlurScene blurScene;
  @override
  final ValueChanged<double>? onBlurSigmaChanged;
  final ValueListenable<bool>? blurReady;
  final bool filterBackdrop;
  final VoidCallback? onDisposed;
  VoidCallback? _releaseSuspension;

  _BlurRawDialogRoute({
    required this.pageBuilder,
    required this._barrierDismissible,
    this._barrierLabel,
    required this._barrierColor,
    required this._transitionDuration,
    this._reverseTransitionDuration,
    this._transitionBuilder,
    super.settings,
    this.enableBlur = false,
    this.blurScene = ModalBlurScene.dialog,
    this.onBlurSigmaChanged,
    this.blurReady,
    this.filterBackdrop = true,
    this.onDisposed,
  });

  @override
  void install() {
    super.install();
    if (enableBlur) {
      _releaseSuspension = ModalBlurCoordinator.acquire();
    }
  }

  @override
  void dispose() {
    _releaseSuspension?.call();
    _releaseSuspension = null;
    onDisposed?.call();
    super.dispose();
  }

  @override
  bool get barrierDismissible => _barrierDismissible;

  @override
  bool get popGestureEnabled => _barrierDismissible && super.popGestureEnabled;

  @override
  String? get barrierLabel => _barrierLabel;

  @override
  Color get barrierColor => _barrierColor;

  @override
  Duration get transitionDuration => _transitionDuration;

  @override
  Duration get reverseTransitionDuration =>
      _reverseTransitionDuration ?? _transitionDuration;

  @override
  Widget buildPage(
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
  ) {
    return pageBuilder(context, animation, secondaryAnimation);
  }

  @override
  Widget buildTransitions(
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
    Widget child,
  ) {
    final content = RouteContentInteraction(route: this, child: child);
    return wrapPredictiveBackForModalRoute(
      route: this,
      style: PredictiveBackModalStyle.dialog,
      child: RouteInputGate(
        route: this,
        child: _transitionBuilder != null
            ? _transitionBuilder(context, animation, secondaryAnimation, content)
            : FadeTransition(
                opacity: CurvedAnimation(
                  parent: animation,
                  curve: Curves.linear,
                ),
                child: content,
              ),
      ),
    );
  }

  @override
  Widget buildModalBarrier() {
    final barrier = super.buildModalBarrier();
    if (!enableBlur || !filterBackdrop) return barrier;
    return _buildAnimatedBlurBarrier(
      barrier: barrier,
      animation: animation!,
      scene: blurScene,
      blurReady: blurReady,
    );
  }
}
