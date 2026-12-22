import 'package:material_ui/material_ui.dart';

/// 键盘焦点路由守卫。
///
/// 解决移动端常见体验问题：
/// 软键盘已收起但输入框仍持有焦点时，长按弹出菜单或对话框，
/// 关闭弹层后 Flutter 路由焦点恢复会导致软键盘凭空重新弹出。
///
/// 同时保护 `readOnly: true` 的输入框（例如表情/贴图面板激活时的编辑器）
/// 以及通过 [preserveFocusPredicate] 标记需要保留焦点的节点，避免误失焦。
class KeyboardFocusGuard extends NavigatorObserver {
  KeyboardFocusGuard({
    this.preserveFocusPredicate,
    this.keyboardInsetThreshold = 0.0,
    double Function()? viewInsetsBottomProvider,
    FocusNode? Function()? primaryFocusProvider,
  }) : _viewInsetsBottomProvider = viewInsetsBottomProvider, // ignore: prefer_initializing_formals
       _primaryFocusProvider = primaryFocusProvider; // ignore: prefer_initializing_formals

  /// 自定义保留焦点判定；返回 `true` 时不会主动清除焦点。
  final bool Function(FocusNode node)? preserveFocusPredicate;

  /// 判定软键盘处于可见状态的底部 inset 阈值。
  final double keyboardInsetThreshold;

  final double Function()? _viewInsetsBottomProvider;
  final FocusNode? Function()? _primaryFocusProvider;

  /// 记录因弹层推入而抑制焦点恢复的 route，避免弹层关闭后意外弹键盘。
  final Set<Route<dynamic>> _guardedPopups = <Route<dynamic>>{};

  /// 在 [node] 关联的祖先/子树中查找对应的 [EditableText]
  /// （兼容 `EditableText` 内部创建 `Focus(focusNode: widget.focusNode)` 与外层包裹两种层级）。
  static EditableText? _findEditableText(FocusNode node) {
    final context = node.context;
    if (context == null) return null;
    if (context.widget is EditableText) {
      return context.widget as EditableText;
    }
    final ancestor = context.findAncestorWidgetOfExactType<EditableText>();
    if (ancestor != null) {
      return ancestor;
    }
    if (context is! Element) return null;

    EditableText? found;
    void visit(Element element, int depth) {
      if (found != null || depth > 8) return;
      if (element.widget is EditableText) {
        found = element.widget as EditableText;
        return;
      }
      element.visitChildElements((child) => visit(child, depth + 1));
    }

    visit(context, 0);
    return found;
  }

  /// 判断给定 [node] 是否属于 `readOnly: true` 的 [EditableText]。
  static bool isReadOnlyEditable(FocusNode node) {
    return _findEditableText(node)?.readOnly ?? false;
  }

  /// 判断给定 [node] 是否属于任意可编辑文本节点。
  static bool isEditableFocus(FocusNode node) {
    return _findEditableText(node) != null;
  }

  double _currentViewInsetsBottom() {
    final provider = _viewInsetsBottomProvider;
    if (provider != null) return provider();
    final views = WidgetsBinding.instance.platformDispatcher.views;
    if (views.isEmpty) return 0.0;
    final view = views.first;
    final dpr = view.devicePixelRatio;
    if (dpr <= 0) return 0.0;
    return view.viewInsets.bottom / dpr;
  }

  FocusNode? _currentPrimaryFocus() {
    final provider = _primaryFocusProvider;
    if (provider != null) return provider();
    return FocusManager.instance.primaryFocus;
  }

  bool _shouldUnfocusNode(FocusNode node) {
    if (!node.hasFocus) return false;
    if (preserveFocusPredicate?.call(node) == true) return false;
    if (isReadOnlyEditable(node)) return false;
    return isEditableFocus(node);
  }

  bool _isPopupLike(Route<dynamic> route) {
    return route is PopupRoute<dynamic>;
  }

  @override
  void didPush(Route<dynamic> route, Route<dynamic>? previousRoute) {
    super.didPush(route, previousRoute);
    if (!_isPopupLike(route)) return;

    final insetBottom = _currentViewInsetsBottom();
    if (insetBottom > keyboardInsetThreshold) {
      return;
    }

    final focus = _currentPrimaryFocus();
    if (focus != null && _shouldUnfocusNode(focus)) {
      _guardedPopups.add(route);
      focus.unfocus(disposition: UnfocusDisposition.scope);
    }
  }

  @override
  void didPop(Route<dynamic> route, Route<dynamic>? previousRoute) {
    super.didPop(route, previousRoute);
    if (_guardedPopups.remove(route)) {
      final focus = _currentPrimaryFocus();
      if (focus != null && _shouldUnfocusNode(focus)) {
        focus.unfocus(disposition: UnfocusDisposition.scope);
      }
    }
  }

  @override
  void didRemove(Route<dynamic> route, Route<dynamic>? previousRoute) {
    super.didRemove(route, previousRoute);
    _guardedPopups.remove(route);
  }

  @override
  void didReplace({Route<dynamic>? newRoute, Route<dynamic>? oldRoute}) {
    super.didReplace(newRoute: newRoute, oldRoute: oldRoute);
    if (oldRoute != null) {
      _guardedPopups.remove(oldRoute);
    }
  }

  /// 当前仍受保护的弹层数量（便于测试校验无泄漏）。
  @visibleForTesting
  int get guardedPopupCount => _guardedPopups.length;
}
