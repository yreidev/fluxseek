import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';

/// 全局滚动/惯性滑动繁忙信号（纯 Dart，五平台安全）。
///
/// 监听根部或局部 [ScrollNotification]，维护两个轻量级状态：
/// - [busyNotifier]：滚动及短冷却期内为 `true`，用于延后大图解码、后台任务与非关键 IO，
///   避免与 Impeller 单条 graphics 队列争抢造成掉帧。
/// - [animationFrozenNotifier]：滚动期冻结动图（AVIF/GIF）与高开销装饰动画，
///   停止滚动约 150ms 后恢复。
///
/// 采用定时器防抖而非嵌套计数，确保可滚动组件在滑动中途卸载时绝不会卡死在繁忙状态。
class ScrollBusySignal {
  ScrollBusySignal._();

  /// 活跃滚动期间的看门狗超时（防止滚动组件中途卸载漏发 ScrollEndNotification）。
  static const Duration defaultActiveWatchdog = Duration(milliseconds: 1000);

  /// 收到 [ScrollEndNotification] 后保持繁忙的冷却窗口。
  static const Duration defaultBusySettleDelay = Duration(milliseconds: 180);

  /// 活跃滚动期间冻结动画的看门狗超时。
  static const Duration defaultFreezeWatchdog = Duration(milliseconds: 220);

  /// 收到 [ScrollEndNotification] 后恢复动图/装饰动画的冷却窗口。
  static const Duration defaultFreezeSettleDelay = Duration(milliseconds: 150);

  /// 当前是否处于滚动繁忙期（解码限流、空闲任务避让）。
  static final ValueNotifier<bool> busyNotifier = ValueNotifier<bool>(false);

  /// 当前是否应冻结非关键动图/粒子动画的后续帧。
  static final ValueNotifier<bool> animationFrozenNotifier =
      ValueNotifier<bool>(false);

  static Timer? _busyTimer;
  static Timer? _freezeTimer;

  static Duration _activeWatchdog = defaultActiveWatchdog;
  static Duration _busySettleDelay = defaultBusySettleDelay;
  static Duration _freezeWatchdog = defaultFreezeWatchdog;
  static Duration _freezeSettleDelay = defaultFreezeSettleDelay;

  /// 当前是否处于滚动繁忙状态。
  static bool get isBusy => busyNotifier.value;

  /// 当前是否处于动画冻结状态。
  static bool get isAnimationFrozen => animationFrozenNotifier.value;

  /// 包装子树并自动监听其内所有 [ScrollNotification]（不拦截通知冒泡）。
  static Widget wrap({required Widget child}) {
    return NotificationListener<ScrollNotification>(
      onNotification: handleNotification,
      child: child,
    );
  }

  /// [NotificationListener<ScrollNotification>] 回调；始终返回 `false` 保持冒泡。
  static bool handleNotification(ScrollNotification notification) {
    if (notification is ScrollStartNotification ||
        notification is ScrollUpdateNotification ||
        notification is OverscrollNotification) {
      markBusy(
        busyDuration: _activeWatchdog,
        freezeDuration: _freezeWatchdog,
      );
    } else if (notification is ScrollEndNotification) {
      _scheduleSettle();
    } else if (notification is UserScrollNotification) {
      if (notification.direction.name != 'idle') {
        markBusy(
          busyDuration: _activeWatchdog,
          freezeDuration: _freezeWatchdog,
        );
      } else if (isBusy || isAnimationFrozen) {
        _scheduleSettle();
      }
    }
    return false;
  }

  /// 手动标记进入滚动繁忙状态，并在给定窗口后自动恢复。
  static void markBusy({
    Duration? busyDuration,
    Duration? freezeDuration,
  }) {
    final effectiveBusy = busyDuration ?? _activeWatchdog;
    final effectiveFreeze = freezeDuration ?? _freezeWatchdog;

    if (!busyNotifier.value) {
      busyNotifier.value = true;
    }
    if (!animationFrozenNotifier.value) {
      animationFrozenNotifier.value = true;
    }

    _busyTimer?.cancel();
    _busyTimer = Timer(effectiveBusy, _clearBusy);

    _freezeTimer?.cancel();
    _freezeTimer = Timer(effectiveFreeze, _clearFreeze);
  }

  static void _scheduleSettle() {
    if (busyNotifier.value) {
      _busyTimer?.cancel();
      _busyTimer = Timer(_busySettleDelay, _clearBusy);
    }
    if (animationFrozenNotifier.value) {
      _freezeTimer?.cancel();
      _freezeTimer = Timer(_freezeSettleDelay, _clearFreeze);
    }
  }

  static void _clearBusy() {
    _busyTimer = null;
    if (busyNotifier.value) {
      busyNotifier.value = false;
    }
  }

  static void _clearFreeze() {
    _freezeTimer = null;
    if (animationFrozenNotifier.value) {
      animationFrozenNotifier.value = false;
    }
  }

  /// 等待直到滚动空闲（若当前已空闲则立即完成）。
  ///
  /// 可传入 [timeout] 作为兜底上限，防止持续缓慢拖拽导致任务无限饥饿。
  static Future<void> waitUntilIdle({Duration? timeout}) {
    if (!isBusy) return SynchronousFuture<void>(null);

    final completer = Completer<void>();
    Timer? timeoutTimer;
    late final VoidCallback listener;

    void finish() {
      if (completer.isCompleted) return;
      timeoutTimer?.cancel();
      busyNotifier.removeListener(listener);
      completer.complete();
    }

    listener = () {
      if (!busyNotifier.value) {
        finish();
      }
    };

    busyNotifier.addListener(listener);
    if (timeout != null) {
      timeoutTimer = Timer(timeout, finish);
    }
    return completer.future;
  }

  /// 立即清除繁忙/冻结状态（用于应用退后台或单元测试重置）。
  static void reset() {
    _busyTimer?.cancel();
    _busyTimer = null;
    _freezeTimer?.cancel();
    _freezeTimer = null;
    if (busyNotifier.value) {
      busyNotifier.value = false;
    }
    if (animationFrozenNotifier.value) {
      animationFrozenNotifier.value = false;
    }
  }

  /// 仅用于测试：覆盖超时与冷却时间，避免测试真实等待。
  @visibleForTesting
  static void configureDurationsForTesting({
    Duration? activeWatchdog,
    Duration? busySettleDelay,
    Duration? freezeWatchdog,
    Duration? freezeSettleDelay,
  }) {
    _activeWatchdog = activeWatchdog ?? defaultActiveWatchdog;
    _busySettleDelay = busySettleDelay ?? defaultBusySettleDelay;
    _freezeWatchdog = freezeWatchdog ?? defaultFreezeWatchdog;
    _freezeSettleDelay = freezeSettleDelay ?? defaultFreezeSettleDelay;
  }
}
