import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

class _EscRouteEntry {
  _EscRouteEntry({required this.observer, required this.route});

  final EscFallbackObserver observer;
  final Route<dynamic> route;
}

/// 桌面全屏子页与嵌套 Navigator 的 ESC 兜底观察器。
///
/// 特性：
/// - push 的每个可返回路由自动按 LIFO 登记；
/// - 按下 ESC 时优先调用最顶层活跃路由所属 Navigator 的 `maybePop()`（完整尊重 `PopScope`）；
/// - 嵌套 Navigator 内若存在弹层或子页，会优先关闭嵌套层，再回退到外层路由。
class EscFallbackObserver extends NavigatorObserver {
  EscFallbackObserver({
    this.enableGlobalKeyHandler = false,
    this.isEnabled,
  }) {
    if (enableGlobalKeyHandler) {
      HardwareKeyboard.instance.addHandler(_onHardwareKey);
    }
  }

  /// 是否直接向 [HardwareKeyboard] 注册全局按键监听。
  ///
  /// 推荐仅在根观察器设为 `true`（或在 `MaterialApp` 快捷指令中手动调用 [handleEscape]）。
  final bool enableGlobalKeyHandler;

  /// 可选开关回调，返回 `false` 时跳过 ESC 兜底（如当前正在全屏截图/输入法组合中）。
  final bool Function()? isEnabled;

  /// 跨嵌套 Navigator 共享的 LIFO 路由栈。
  static final List<_EscRouteEntry> _stack = <_EscRouteEntry>[];

  bool _disposed = false;

  /// 释放可能注册的全局按键监听并移除本观察器登记的路由。
  void dispose() {
    if (_disposed) return;
    _disposed = true;
    if (enableGlobalKeyHandler) {
      HardwareKeyboard.instance.removeHandler(_onHardwareKey);
    }
    _stack.removeWhere((entry) => identical(entry.observer, this));
  }

  bool _onHardwareKey(KeyEvent event) {
    if (event is! KeyDownEvent) return false;
    if (event.logicalKey != LogicalKeyboardKey.escape) return false;
    return handleEscape();
  }

  /// 处理一次 ESC 键请求，按 LIFO 顺序弹出最顶层可退出的路由或弹层。
  ///
  /// 返回 `true` 表示已消费本次 ESC（触发了 `maybePop()`）。
  static bool handleEscape() {
    for (var i = _stack.length - 1; i >= 0; i--) {
      final entry = _stack[i];
      if (entry.observer._disposed) {
        _stack.removeAt(i);
        continue;
      }
      if (entry.observer.isEnabled?.call() == false) {
        return false;
      }
      final route = entry.route;
      final nav = route.navigator ?? entry.observer.navigator;
      if (nav == null || !route.isActive) {
        _stack.removeAt(i);
        continue;
      }
      if (!nav.canPop()) {
        continue;
      }
      nav.maybePop();
      return true;
    }
    return false;
  }

  /// 当前已登记的活跃 ESC 路由数量。
  static int get debugStackLength => _stack.length;

  /// 清空全局共享栈（仅供测试使用）。
  @visibleForTesting
  static void resetForTest() {
    _stack.clear();
  }

  void _register(Route<dynamic> route) {
    if (_disposed) return;
    _stack.removeWhere((e) => identical(e.route, route));
    _stack.add(_EscRouteEntry(observer: this, route: route));
  }

  void _unregister(Route<dynamic> route) {
    _stack.removeWhere((e) => identical(e.route, route));
  }

  @override
  void didPush(Route<dynamic> route, Route<dynamic>? previousRoute) {
    super.didPush(route, previousRoute);
    _register(route);
  }

  @override
  void didPop(Route<dynamic> route, Route<dynamic>? previousRoute) {
    super.didPop(route, previousRoute);
    _unregister(route);
  }

  @override
  void didRemove(Route<dynamic> route, Route<dynamic>? previousRoute) {
    super.didRemove(route, previousRoute);
    _unregister(route);
  }

  @override
  void didReplace({Route<dynamic>? newRoute, Route<dynamic>? oldRoute}) {
    super.didReplace(newRoute: newRoute, oldRoute: oldRoute);
    if (oldRoute != null) {
      _unregister(oldRoute);
    }
    if (newRoute != null) {
      _register(newRoute);
    }
  }
}

/// 便捷组件：为子树提供一个自动挂载与销毁的 [EscFallbackObserver] 监听。
class EscFallbackListener extends StatefulWidget {
  const EscFallbackListener({super.key, required this.child, this.isEnabled});

  final Widget child;
  final bool Function()? isEnabled;

  @override
  State<EscFallbackListener> createState() => _EscFallbackListenerState();
}

class _EscFallbackListenerState extends State<EscFallbackListener> {
  bool _onKey(KeyEvent event) {
    if (event is! KeyDownEvent) return false;
    if (event.logicalKey != LogicalKeyboardKey.escape) return false;
    if (widget.isEnabled?.call() == false) return false;
    return EscFallbackObserver.handleEscape();
  }

  @override
  void initState() {
    super.initState();
    HardwareKeyboard.instance.addHandler(_onKey);
  }

  @override
  void dispose() {
    HardwareKeyboard.instance.removeHandler(_onKey);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
