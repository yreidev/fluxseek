import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import 'pane_filmstrip.dart';

/// 平行视界两段式返回与 ESC 作用域。
///
/// 行为：
/// - 面板栈存在多层（`canPop`）或窄屏投影正在显示详情时，第一次返回/ESC 优先退面板栈；
/// - 仅在面板栈已回到根部后，才放行外层路由返回。
class PaneProjectionBackScope extends StatefulWidget {
  const PaneProjectionBackScope({
    super.key,
    required this.controller,
    required this.isNarrowProjectionActive,
    required this.child,
    this.clearOnLastNarrowPop = true,
  });

  final PaneStackController controller;

  /// 当前是否处于窄屏单树投影模式（宽度不足以并排显示双栏，但详情面板覆盖在主列表上方）。
  final bool isNarrowProjectionActive;

  /// 窄屏投影仅剩最后一层详情时，按下返回是否清空栈以回到主列表。
  final bool clearOnLastNarrowPop;

  final Widget child;

  @override
  State<PaneProjectionBackScope> createState() =>
      _PaneProjectionBackScopeState();
}

class _PaneProjectionBackScopeState extends State<PaneProjectionBackScope> {
  bool get _shouldInterceptBack {
    if (widget.controller.canPop) return true;
    if (widget.isNarrowProjectionActive &&
        widget.clearOnLastNarrowPop &&
        widget.controller.isNotEmpty) {
      return true;
    }
    return false;
  }

  void _handleBack() {
    if (widget.controller.canPop) {
      widget.controller.pop();
    } else if (widget.isNarrowProjectionActive &&
        widget.clearOnLastNarrowPop &&
        widget.controller.isNotEmpty) {
      widget.controller.clear();
    }
  }

  bool _onHardwareKey(KeyEvent event) {
    if (event is! KeyDownEvent) return false;
    if (event.logicalKey != LogicalKeyboardKey.escape) return false;
    if (!_shouldInterceptBack) return false;
    _handleBack();
    return true;
  }

  @override
  void initState() {
    super.initState();
    HardwareKeyboard.instance.addHandler(_onHardwareKey);
  }

  @override
  void dispose() {
    HardwareKeyboard.instance.removeHandler(_onHardwareKey);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: widget.controller,
      builder: (context, child) {
        return PopScope(
          canPop: !_shouldInterceptBack,
          onPopInvokedWithResult: (didPop, _) {
            if (!didPop) {
              _handleBack();
            }
          },
          child: child!,
        );
      },
      child: widget.child,
    );
  }
}
