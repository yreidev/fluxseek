import 'package:flutter/gestures.dart';
import 'package:material_ui/material_ui.dart';

/// 方向判定结果。
enum DirectionalDragDecision { pending, accept, reject }

/// 纯 Dart 横向方向判定函数（零 Flutter SDK 补丁）。
///
/// 规则：
/// - 触控阈值钳位在 `[minTouchHorizontalSlop, maxTouchHorizontalSlop]`（默认 `20~24dp`）；
/// - 只有当 `|dx| >= slop` 且 `|dx| >= directionRatio * |dy|`（默认 `2.5x`）时才接收；
/// - 纵向位移率先达到阈值且大于横向位移时直接拒绝，让垂直滚动立即获胜。
DirectionalDragDecision evaluateDirectionalHorizontalDrag({
  required Offset delta,
  double minTouchHorizontalSlop =
      DirectionalHorizontalDragGestureRecognizer.defaultMinTouchHorizontalSlop,
  double maxTouchHorizontalSlop =
      DirectionalHorizontalDragGestureRecognizer.defaultMaxTouchHorizontalSlop,
  double directionRatio =
      DirectionalHorizontalDragGestureRecognizer.defaultDirectionRatio,
  double? touchSlop,
  bool requirePositiveDx = false,
}) {
  final effectiveSlop = (touchSlop ?? minTouchHorizontalSlop).clamp(
    minTouchHorizontalSlop,
    maxTouchHorizontalSlop,
  );
  final dx = delta.dx;
  final dy = delta.dy;
  final absDx = dx.abs();
  final absDy = dy.abs();

  if (requirePositiveDx && dx <= -effectiveSlop * 0.5) {
    return DirectionalDragDecision.reject;
  }

  if (absDy >= effectiveSlop && absDy > absDx) {
    return DirectionalDragDecision.reject;
  }

  if (absDx >= effectiveSlop) {
    if (requirePositiveDx && dx <= 0) {
      return DirectionalDragDecision.reject;
    }
    if (absDx >= absDy * directionRatio) {
      return DirectionalDragDecision.accept;
    }
    return DirectionalDragDecision.reject;
  }

  return DirectionalDragDecision.pending;
}

/// 纯 Dart 方向敏感横向拖动手势识别器（零 Flutter SDK 补丁）。
///
/// 对齐上游规则：
/// - 触控 slop：`20~24dp`；
/// - 方向比：`2.5x`（`|dx| >= 2.5 * |dy|`）；
/// - `onlyAcceptDragOnThreshold: true`；
/// - `minFlingVelocity: 365.0`。
class DirectionalHorizontalDragGestureRecognizer
    extends HorizontalDragGestureRecognizer {
  DirectionalHorizontalDragGestureRecognizer({
    super.debugOwner,
    super.supportedDevices,
    super.allowedButtonsFilter,
    this.minTouchHorizontalSlop = defaultMinTouchHorizontalSlop,
    this.maxTouchHorizontalSlop = defaultMaxTouchHorizontalSlop,
    this.directionRatio = defaultDirectionRatio,
    double minFlingVelocity = defaultMinFlingVelocity,
    this.requirePositiveDx = false,
    this.startAllowedPredicate,
  }) : assert(minTouchHorizontalSlop >= 0),
       assert(maxTouchHorizontalSlop >= minTouchHorizontalSlop),
       assert(directionRatio >= 1.0) {
    onlyAcceptDragOnThreshold = true;
    super.minFlingVelocity = minFlingVelocity;
  }

  static const double defaultMinTouchHorizontalSlop = 20.0;
  static const double defaultMaxTouchHorizontalSlop = 24.0;
  static const double defaultDirectionRatio = 2.5;
  static const double defaultMinFlingVelocity = 365.0;

  final double minTouchHorizontalSlop;
  final double maxTouchHorizontalSlop;
  final double directionRatio;

  /// 为 `true` 时仅接收向右（`dx > 0`）拖动，适用于右滑返回/抽屉。
  final bool requirePositiveDx;

  /// 可选起始过滤回调；返回 `false` 时直接忽略该指针。
  final bool Function(Offset globalPosition)? startAllowedPredicate;

  final Map<int, Offset> _pointerOrigins = <int, Offset>{};
  final Map<int, List<PointerMoveEvent>> _pendingMoves =
      <int, List<PointerMoveEvent>>{};
  final Set<int> _directionAcceptedPointers = <int>{};
  final Set<int> _arenaAcceptedPointers = <int>{};
  final Set<int> _rejectedPointers = <int>{};

  double _effectiveTouchSlop() {
    final raw = gestureSettings?.touchSlop;
    final candidate = raw ?? minTouchHorizontalSlop;
    return candidate.clamp(minTouchHorizontalSlop, maxTouchHorizontalSlop);
  }

  @override
  bool isPointerAllowed(PointerEvent event) {
    if (startAllowedPredicate != null &&
        !startAllowedPredicate!(event.position)) {
      return false;
    }
    return super.isPointerAllowed(event);
  }

  @override
  void addAllowedPointer(PointerDownEvent event) {
    _pointerOrigins[event.pointer] = event.position;
    _pendingMoves[event.pointer] = <PointerMoveEvent>[];
    _directionAcceptedPointers.remove(event.pointer);
    _arenaAcceptedPointers.remove(event.pointer);
    _rejectedPointers.remove(event.pointer);
    super.addAllowedPointer(event);
  }

  @override
  void handleEvent(PointerEvent event) {
    if (_rejectedPointers.contains(event.pointer)) {
      return;
    }

    if (event is PointerMoveEvent &&
        !_directionAcceptedPointers.contains(event.pointer)) {
      final origin = _pointerOrigins[event.pointer];
      if (origin != null) {
        final decision = evaluateDirectionalHorizontalDrag(
          delta: event.position - origin,
          minTouchHorizontalSlop: minTouchHorizontalSlop,
          maxTouchHorizontalSlop: maxTouchHorizontalSlop,
          directionRatio: directionRatio,
          touchSlop: _effectiveTouchSlop(),
          requirePositiveDx: requirePositiveDx,
        );
        if (decision == DirectionalDragDecision.reject) {
          _rejectedPointers.add(event.pointer);
          _pointerOrigins.remove(event.pointer);
          _pendingMoves.remove(event.pointer);
          if (_arenaAcceptedPointers.contains(event.pointer)) {
            super.rejectGesture(event.pointer);
          } else {
            resolvePointer(event.pointer, GestureDisposition.rejected);
          }
          return;
        }
        if (decision == DirectionalDragDecision.pending) {
          // 暂缓转发给父类，防止内置 18px slop 或单识别器自动胜出绕过方向判定
          _pendingMoves
              .putIfAbsent(event.pointer, () => <PointerMoveEvent>[])
              .add(event);
          return;
        }
        // decision == DirectionalDragDecision.accept
        _directionAcceptedPointers.add(event.pointer);
        final buffered = _pendingMoves.remove(event.pointer);
        if (!_arenaAcceptedPointers.contains(event.pointer)) {
          resolvePointer(event.pointer, GestureDisposition.accepted);
        }
        if (buffered != null) {
          for (final pendingEvent in buffered) {
            super.handleEvent(pendingEvent);
          }
        }
        super.handleEvent(event);
        return;
      }
    }

    if (event is PointerUpEvent || event is PointerCancelEvent) {
      final wasAccepted = _directionAcceptedPointers.contains(event.pointer);
      _pointerOrigins.remove(event.pointer);
      _pendingMoves.remove(event.pointer);
      _directionAcceptedPointers.remove(event.pointer);
      _arenaAcceptedPointers.remove(event.pointer);
      _rejectedPointers.remove(event.pointer);
      if (!wasAccepted) {
        super.handleEvent(event);
        return;
      }
    }

    super.handleEvent(event);
  }

  @override
  void rejectGesture(int pointer) {
    _pointerOrigins.remove(pointer);
    _pendingMoves.remove(pointer);
    _directionAcceptedPointers.remove(pointer);
    _arenaAcceptedPointers.remove(pointer);
    _rejectedPointers.add(pointer);
    super.rejectGesture(pointer);
  }

  @override
  void acceptGesture(int pointer) {
    _arenaAcceptedPointers.add(pointer);
    super.acceptGesture(pointer);
    // 只有方向阈值也已通过时才回放缓存事件，避免单识别器自动胜出提前触发拖动
    if (_directionAcceptedPointers.contains(pointer)) {
      final buffered = _pendingMoves.remove(pointer);
      if (buffered != null) {
        for (final pendingEvent in buffered) {
          super.handleEvent(pendingEvent);
        }
      }
    }
  }

  @override
  void dispose() {
    _pointerOrigins.clear();
    _pendingMoves.clear();
    _directionAcceptedPointers.clear();
    _arenaAcceptedPointers.clear();
    _rejectedPointers.clear();
    super.dispose();
  }

  @override
  String get debugDescription => 'directional horizontal drag';
}

/// 纯 Dart 分页惯性物理（仅提升 [minFlingVelocity] 至 `365.0`，无需 SDK 补丁）。
class DirectionalPagingScrollPhysics extends PageScrollPhysics {
  const DirectionalPagingScrollPhysics({
    super.parent,
    this.pagingMinFlingVelocity =
        DirectionalHorizontalDragGestureRecognizer.defaultMinFlingVelocity,
  });

  final double pagingMinFlingVelocity;

  @override
  DirectionalPagingScrollPhysics applyTo(ScrollPhysics? ancestor) {
    return DirectionalPagingScrollPhysics(
      parent: buildParent(ancestor),
      pagingMinFlingVelocity: pagingMinFlingVelocity,
    );
  }

  @override
  double get minFlingVelocity => pagingMinFlingVelocity;
}
