import 'package:app_icons/app_icons.dart';
import 'dart:async';

import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// 计算滑动步进后的新光标/选区位置（纯函数，便于单元测试）。
///
/// - [expandSelection] 为 false 时，折叠选区并按 [delta] 移动光标。
/// - [expandSelection] 为 true 时，保持 `baseOffset` 固定，仅移动 `extentOffset`。
TextSelection computeNextCursorSelection(
  TextSelection current,
  int textLength,
  int delta, {
  required bool expandSelection,
}) {
  final safeLen = textLength < 0 ? 0 : textLength;
  final base = current.isValid ? current.baseOffset.clamp(0, safeLen) : safeLen;
  final extent = current.isValid
      ? current.extentOffset.clamp(0, safeLen)
      : safeLen;

  final nextExtent = (extent + delta).clamp(0, safeLen);
  if (expandSelection) {
    return TextSelection(baseOffset: base, extentOffset: nextExtent);
  }
  return TextSelection.collapsed(offset: nextExtent);
}

/// 立即在竞技场获胜的水平拖动手势识别器，防止外层左滑返回 / Tab / ScrollView 抢占手势。
class _EagerPanGestureRecognizer extends PanGestureRecognizer {
  _EagerPanGestureRecognizer({super.debugOwner});

  @override
  void addAllowedPointer(PointerDownEvent event) {
    super.addAllowedPointer(event);
    resolve(GestureDisposition.accepted);
  }
}

/// 光标滑动控制钮（独立零耦合组件）
///
/// - 按下即独占手势，横向拖动每 [stepWidth]（默认 12px）步进 1 个字符并触发触觉反馈。
/// - 轻点切换「扩选模式」，保持 `baseOffset` 锚定拖动选区。
/// - 首次按下显示一次性内联提示，达到 [maxHintCount] 次后永久静默。
class CursorSwipeControl extends StatefulWidget {
  final TextEditingController controller;
  final FocusNode? focusNode;
  final double stepWidth;
  final String hintPrefsKey;
  final int maxHintCount;
  final String hintText;
  final String moveTooltip;
  final String selectTooltip;
  final bool? showHintOverride;
  final ValueChanged<bool>? onExpandSelectionChanged;

  const CursorSwipeControl({
    super.key,
    required this.controller,
    this.focusNode,
    this.stepWidth = 12.0,
    this.hintPrefsKey = 'pref_cursor_swipe_hint_count',
    this.maxHintCount = 2,
    this.hintText = '左右拖动移动光标，轻点切换扩选',
    this.moveTooltip = '移动光标（轻点切换扩选）',
    this.selectTooltip = '扩选模式（左右拖动选区，轻点退出）',
    this.showHintOverride,
    this.onExpandSelectionChanged,
  });

  @override
  State<CursorSwipeControl> createState() => _CursorSwipeControlState();
}

class _CursorSwipeControlState extends State<CursorSwipeControl> {
  static const double _tapSlop = 6.0;

  bool _expandSelection = false;
  bool _dragging = false;
  double _accumulatedDx = 0.0;
  double _totalPointerTravel = 0.0;
  bool _steppedDuringDrag = false;
  int _hintSeenCount = 0;
  bool _showInlineHint = false;
  Timer? _hintHideTimer;

  @override
  void initState() {
    super.initState();
    unawaited(_loadHintCount());
  }

  @override
  void dispose() {
    _hintHideTimer?.cancel();
    super.dispose();
  }

  Future<void> _loadHintCount() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      if (!mounted) return;
      _hintSeenCount = prefs.getInt(widget.hintPrefsKey) ?? 0;
    } catch (_) {
      // 忽略测试/受限环境下 SharedPreferences 不可用
    }
  }

  void _maybeShowHint() {
    final shouldShow =
        widget.showHintOverride ?? (_hintSeenCount < widget.maxHintCount);
    if (!shouldShow) return;

    _hintHideTimer?.cancel();
    setState(() => _showInlineHint = true);
    _hintHideTimer = Timer(const Duration(seconds: 3), () {
      if (mounted) {
        setState(() => _showInlineHint = false);
      }
    });

    if (widget.showHintOverride == null) {
      _hintSeenCount++;
      unawaited(
        SharedPreferences.getInstance().then(
          (prefs) => prefs.setInt(widget.hintPrefsKey, _hintSeenCount),
          onError: (_) {},
        ),
      );
    }
  }

  void _toggleExpandMode() {
    setState(() => _expandSelection = !_expandSelection);
    HapticFeedback.selectionClick();
    widget.onExpandSelectionChanged?.call(_expandSelection);
    _maybeShowHint();
  }

  void _handleDragDown(DragDownDetails details) {
    _accumulatedDx = 0.0;
    _totalPointerTravel = 0.0;
    _steppedDuringDrag = false;
  }

  void _handleDragStart(DragStartDetails details) {
    if (!_dragging) {
      setState(() => _dragging = true);
    }
    _maybeShowHint();
  }

  void _handleDragUpdate(DragUpdateDetails details) {
    _totalPointerTravel += details.delta.distance;
    final step = widget.stepWidth <= 0 ? 12.0 : widget.stepWidth;
    _accumulatedDx += details.delta.dx;
    final steps = (_accumulatedDx / step).truncate();
    if (steps == 0) return;
    _accumulatedDx -= steps * step;
    _steppedDuringDrag = true;

    final nextSelection = computeNextCursorSelection(
      widget.controller.selection,
      widget.controller.text.length,
      steps,
      expandSelection: _expandSelection,
    );
    if (nextSelection != widget.controller.selection) {
      widget.controller.selection = nextSelection;
      widget.focusNode?.requestFocus();
      HapticFeedback.selectionClick();
    }
  }

  void _handleDragEnd({bool cancelled = false}) {
    final wasTap =
        !cancelled && !_steppedDuringDrag && _totalPointerTravel < _tapSlop;
    _accumulatedDx = 0.0;
    _totalPointerTravel = 0.0;
    _steppedDuringDrag = false;
    if (_dragging) {
      setState(() => _dragging = false);
    }
    if (wasTap) {
      _toggleExpandMode();
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final active = _dragging || _expandSelection;
    final bgColor = _expandSelection
        ? cs.primaryContainer
        : _dragging
        ? cs.surfaceContainerHighest
        : cs.surfaceContainerHigh.withValues(alpha: 0.72);
    final fgColor = _expandSelection ? cs.primary : cs.onSurfaceVariant;

    return Tooltip(
      message: _expandSelection ? widget.selectTooltip : widget.moveTooltip,
      child: Stack(
        clipBehavior: Clip.none,
        alignment: Alignment.center,
        children: [
          if (_showInlineHint)
            Positioned(
              bottom: 40,
              child: IgnorePointer(
                child: Material(
                  color: cs.inverseSurface,
                  elevation: 3,
                  borderRadius: BorderRadius.circular(8),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 5,
                    ),
                    child: Text(
                      widget.hintText,
                      style: theme.textTheme.labelSmall?.copyWith(
                        color: cs.onInverseSurface,
                      ),
                    ),
                  ),
                ),
              ),
            ),
          RawGestureDetector(
            behavior: HitTestBehavior.opaque,
            gestures: <Type, GestureRecognizerFactory>{
              _EagerPanGestureRecognizer:
                  GestureRecognizerFactoryWithHandlers<
                    _EagerPanGestureRecognizer
                  >(() => _EagerPanGestureRecognizer(debugOwner: this), (
                    instance,
                  ) {
                    instance.onDown = _handleDragDown;
                    instance.onStart = _handleDragStart;
                    instance.onUpdate = _handleDragUpdate;
                    instance.onEnd = (_) => _handleDragEnd();
                    instance.onCancel = () => _handleDragEnd(cancelled: true);
                  }),
            },
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 140),
              curve: Curves.easeOut,
              height: 32,
              padding: const EdgeInsets.symmetric(horizontal: 8),
              decoration: BoxDecoration(
                color: bgColor,
                borderRadius: BorderRadius.circular(16),
                border: Border.all(
                  color: active
                      ? cs.primary.withValues(alpha: 0.55)
                      : cs.outlineVariant.withValues(alpha: 0.5),
                  width: active ? 1.0 : 0.6,
                ),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(Symbols.chevron_left_rounded, size: 15, color: fgColor),
                  Icon(
                    _expandSelection
                        ? Symbols.select_all_rounded
                        : Symbols.text_fields_rounded,
                    size: 14,
                    color: fgColor,
                  ),
                  Icon(Symbols.chevron_right_rounded, size: 15, color: fgColor),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}
