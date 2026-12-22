import 'dart:async';
import 'dart:collection';

import 'package:flutter/foundation.dart';
import 'package:flutter/scheduler.dart';

import 'scroll_busy_signal.dart';

/// 已调度空闲任务的取消句柄。
class IdleTaskHandle {
  IdleTaskHandle._(this._onCancel);

  final VoidCallback _onCancel;
  bool _isCancelled = false;
  bool _isCompleted = false;

  bool get isCancelled => _isCancelled;
  bool get isCompleted => _isCompleted;

  void cancel() {
    if (_isCancelled || _isCompleted) return;
    _isCancelled = true;
    _onCancel();
  }

  void _markCompleted() {
    _isCompleted = true;
  }
}

/// 非紧急任务空闲窗口调度器（纯 Dart，五平台安全）。
///
/// 相比 `SchedulerBinding.scheduleTask(..., Priority.idle)`，在 Flutter 3.44+
/// 持续动画/Ticker 活跃时不会出现事件循环饥饿活锁：
/// 1. 若 [waitForScrollIdle] 为 `true` 且当前处于滚动繁忙期，则先让路待滚动空闲（含最大等待兜底）；
/// 2. 若当前正处于帧渲染阶段，则等待当前帧结束（`addPostFrameCallback`）；
/// 3. 通过短礼让定时器（默认 8ms）串行逐个执行队列任务，避免多个后台任务在同一帧扎堆。
class IdleTask {
  IdleTask._();

  static const Duration defaultYieldDelay = Duration(milliseconds: 8);
  static const Duration defaultMaxWait = Duration(seconds: 2);

  static final Queue<_IdleEntry> _queue = Queue<_IdleEntry>();
  static bool _draining = false;
  static Timer? _yieldTimer;
  static Timer? _maxWaitTimer;
  static bool _listeningToScroll = false;

  /// 当前排队中的空闲任务数量。
  static int get pendingCount => _queue.length;

  /// 调度一个无返回值的非紧急回调。
  static IdleTaskHandle schedule(
    VoidCallback task, {
    Duration yieldDelay = defaultYieldDelay,
    bool waitForScrollIdle = true,
    Duration? maxWait = defaultMaxWait,
  }) {
    late final _IdleEntry entry;
    final handle = IdleTaskHandle._(() {
      _queue.remove(entry);
      if (_queue.isEmpty) {
        _cleanupTimers();
      }
    });
    entry = _IdleEntry(
      task: task,
      handle: handle,
      yieldDelay: yieldDelay,
      waitForScrollIdle: waitForScrollIdle,
      deadline: maxWait != null ? DateTime.now().add(maxWait) : null,
    );
    _queue.addLast(entry);
    _kick();
    return handle;
  }

  /// 调度一个返回 [FutureOr<T>] 的非紧急任务。
  static Future<T> run<T>(
    FutureOr<T> Function() task, {
    Duration yieldDelay = defaultYieldDelay,
    bool waitForScrollIdle = true,
    Duration? maxWait = defaultMaxWait,
  }) {
    final completer = Completer<T>();
    schedule(
      () {
        try {
          final result = task();
          if (result is Future<T>) {
            result.then(
              completer.complete,
              onError: completer.completeError,
            );
          } else {
            completer.complete(result);
          }
        } catch (error, stackTrace) {
          completer.completeError(error, stackTrace);
        }
      },
      yieldDelay: yieldDelay,
      waitForScrollIdle: waitForScrollIdle,
      maxWait: maxWait,
    );
    return completer.future;
  }

  static void _kick() {
    if (_draining || _queue.isEmpty) return;
    _draining = true;
    _scheduleNext();
  }

  static void _scheduleNext() {
    while (_queue.isNotEmpty && _queue.first.handle.isCancelled) {
      _queue.removeFirst();
    }
    if (_queue.isEmpty) {
      _cleanupTimers();
      _draining = false;
      return;
    }

    final head = _queue.first;
    final now = DateTime.now();
    final deadlineReached =
        head.deadline != null && !now.isBefore(head.deadline!);

    if (head.waitForScrollIdle && ScrollBusySignal.isBusy && !deadlineReached) {
      _attachScrollListener();
      if (head.deadline != null) {
        final remaining = head.deadline!.difference(now);
        _maxWaitTimer?.cancel();
        _maxWaitTimer = Timer(
          remaining.isNegative ? Duration.zero : remaining,
          _scheduleNext,
        );
      }
      return;
    }

    _detachScrollListener();
    _maxWaitTimer?.cancel();
    _maxWaitTimer = null;

    void startYieldTimer() {
      _yieldTimer?.cancel();
      _yieldTimer = Timer(head.yieldDelay, _runHead);
    }

    // 若 SchedulerBinding 已初始化且当前正处于帧渲染中，先等待当前帧提交完毕
    try {
      final scheduler = SchedulerBinding.instance;
      if (scheduler.schedulerPhase != SchedulerPhase.idle &&
          scheduler.schedulerPhase != SchedulerPhase.postFrameCallbacks) {
        scheduler.addPostFrameCallback((_) {
          if (_draining) {
            startYieldTimer();
          }
        });
        return;
      }
    } catch (_) {
      // 纯 Dart 测试环境中未初始化 SchedulerBinding 时直接退化到 Timer
    }

    startYieldTimer();
  }

  static void _runHead() {
    _yieldTimer = null;
    while (_queue.isNotEmpty && _queue.first.handle.isCancelled) {
      _queue.removeFirst();
    }
    if (_queue.isEmpty) {
      _cleanupTimers();
      _draining = false;
      return;
    }

    final head = _queue.first;
    final deadlineReached =
        head.deadline != null && !DateTime.now().isBefore(head.deadline!);
    if (head.waitForScrollIdle && ScrollBusySignal.isBusy && !deadlineReached) {
      _scheduleNext();
      return;
    }

    _queue.removeFirst();
    if (!head.handle.isCancelled) {
      head.handle._markCompleted();
      try {
        head.task();
      } catch (error, stackTrace) {
        FlutterError.reportError(
          FlutterErrorDetails(
            exception: error,
            stack: stackTrace,
            library: 'fluxseek idle_task',
            context: ErrorDescription('while running an idle task'),
          ),
        );
      }
    }

    _scheduleNext();
  }

  static void _onScrollBusyChanged() {
    if (!ScrollBusySignal.isBusy) {
      _scheduleNext();
    }
  }

  static void _attachScrollListener() {
    if (_listeningToScroll) return;
    _listeningToScroll = true;
    ScrollBusySignal.busyNotifier.addListener(_onScrollBusyChanged);
  }

  static void _detachScrollListener() {
    if (!_listeningToScroll) return;
    _listeningToScroll = false;
    ScrollBusySignal.busyNotifier.removeListener(_onScrollBusyChanged);
  }

  static void _cleanupTimers() {
    _yieldTimer?.cancel();
    _yieldTimer = null;
    _maxWaitTimer?.cancel();
    _maxWaitTimer = null;
    _detachScrollListener();
  }

  /// 仅用于测试：清空队列与定时器。
  @visibleForTesting
  static void resetForTesting() {
    _queue.clear();
    _cleanupTimers();
    _draining = false;
  }
}

class _IdleEntry {
  _IdleEntry({
    required this.task,
    required this.handle,
    required this.yieldDelay,
    required this.waitForScrollIdle,
    required this.deadline,
  });

  final VoidCallback task;
  final IdleTaskHandle handle;
  final Duration yieldDelay;
  final bool waitForScrollIdle;
  final DateTime? deadline;
}

/// 顶层便捷函数，等价于 [IdleTask.schedule]。
IdleTaskHandle scheduleIdleTask(
  VoidCallback task, {
  Duration yieldDelay = IdleTask.defaultYieldDelay,
  bool waitForScrollIdle = true,
  Duration? maxWait = IdleTask.defaultMaxWait,
}) => IdleTask.schedule(
  task,
  yieldDelay: yieldDelay,
  waitForScrollIdle: waitForScrollIdle,
  maxWait: maxWait,
);
