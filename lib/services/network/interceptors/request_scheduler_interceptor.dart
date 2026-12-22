import 'dart:async';
import 'dart:collection';

import 'package:collection/collection.dart';
import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';

import '../../cf_challenge_service.dart';
import '../request_scheduler_config.dart';

/// 请求优先级
enum _Priority {
  high(0), // 用户写操作（POST/PUT/DELETE/PATCH）
  normal(1), // 普通 GET 请求
  low(2); // 静默请求（心跳、后台刷新）

  const _Priority(this.value);
  final int value;
}

/// 排队条目
class _RequestEntry {
  final RequestOptions options;
  final RequestInterceptorHandler handler;
  final _Priority priority;
  final int sequence; // 同优先级 FIFO
  final Completer<void> completer = Completer<void>();
  bool isCancelled = false;

  _RequestEntry({
    required this.options,
    required this.handler,
    required this.priority,
    required this.sequence,
  });
}

/// 基于 HeapPriorityQueue 的优先级队列
class _PriorityQueue {
  final _queue = HeapPriorityQueue<_RequestEntry>((a, b) {
    final cmp = a.priority.value.compareTo(b.priority.value);
    if (cmp != 0) return cmp;
    return a.sequence.compareTo(b.sequence);
  });

  bool get isEmpty => _queue.isEmpty;
  bool get isNotEmpty => _queue.isNotEmpty;
  int get length => _queue.length;

  void add(_RequestEntry entry) => _queue.add(entry);

  _RequestEntry removeFirst() => _queue.removeFirst();
}

/// 滑动窗口速率限制器
///
/// 动态读取 [RequestSchedulerConfig] 的配置值，
/// 用户修改设置后立即生效。
class _RateLimiter {
  final _timestamps = Queue<DateTime>();

  void _evict(DateTime now) {
    final cutoff = now.subtract(
      Duration(seconds: RequestSchedulerConfig.windowSeconds),
    );
    while (_timestamps.isNotEmpty && _timestamps.first.isBefore(cutoff)) {
      _timestamps.removeFirst();
    }
  }

  bool canProceed() {
    _evict(DateTime.now());
    return _timestamps.length < RequestSchedulerConfig.maxPerWindow;
  }

  Duration get waitDuration {
    final now = DateTime.now();
    _evict(now);
    if (_timestamps.length < RequestSchedulerConfig.maxPerWindow) {
      return Duration.zero;
    }
    return _timestamps.first
        .add(Duration(seconds: RequestSchedulerConfig.windowSeconds))
        .difference(now);
  }

  void record() {
    _timestamps.add(DateTime.now());
  }
}

/// 请求调度拦截器
///
/// - 优先级调度：用户操作 > 普通 GET > 后台静默请求
/// - 取消过时请求：排队中的请求被 cancelToken 取消时自动跳过
/// - 滑动窗口速率限制：防止密集请求触发服务端 429
/// - Cloudflare 验证期冻结业务流量：
///   - `skipCfBlock == true`（内部重试请求）直接放行
///   - 静默请求直接 cancel，防止过盾瞬间触发 429 洪峰
///   - 用户可见请求抬升验证展示等级至 `blocking` 并等待验证结束
class RequestSchedulerInterceptor extends Interceptor {
  RequestSchedulerInterceptor({
    bool Function()? isCfVerifying,
    Future<void> Function()? waitForCfIdle,
    VoidCallback? onVisibleRequestBlocked,
  }) : _isCfVerifying =
           isCfVerifying ?? (() => CfChallengeService().inProgressNotifier.value),
       _waitForCfIdle =
           waitForCfIdle ?? (() => CfChallengeService().waitForIdle()),
       _onVisibleRequestBlocked =
           onVisibleRequestBlocked ??
           (() => CfChallengeService().escalatePresentation(
             CfVerifyPresentation.blocking,
           ));

  final bool Function() _isCfVerifying;
  final Future<void> Function() _waitForCfIdle;
  final VoidCallback _onVisibleRequestBlocked;

  int _running = 0;
  int _sequence = 0;
  Timer? _pendingTimer;

  late final _PriorityQueue _queue = _PriorityQueue();
  late final _RateLimiter _rateLimiter = _RateLimiter();

  _Priority _inferPriority(RequestOptions options) {
    final explicit = options.extra['priority'];
    if (explicit is String) {
      switch (explicit) {
        case 'high':
          return _Priority.high;
        case 'low':
          return _Priority.low;
        default:
          return _Priority.normal;
      }
    }

    if (options.extra['isSilent'] == true) {
      return _Priority.low;
    }

    final method = options.method.toUpperCase();
    if (method == 'POST' ||
        method == 'PUT' ||
        method == 'DELETE' ||
        method == 'PATCH') {
      return _Priority.high;
    }

    return _Priority.normal;
  }

  bool _isSilentRequest(RequestOptions options, _Priority priority) =>
      options.extra['isSilent'] == true || priority == _Priority.low;

  @override
  void onRequest(
    RequestOptions options,
    RequestInterceptorHandler handler,
  ) async {
    // 内部请求（如 CSRF 刷新）跳过调度，避免与调用方死锁
    if (options.extra['skipScheduler'] == true) {
      handler.next(options);
      return;
    }

    final priority = _inferPriority(options);
    final skipCfBlock = options.extra['skipCfBlock'] == true;

    // cancelToken 已取消，直接拒绝
    if (options.cancelToken?.isCancelled ?? false) {
      handler.reject(
        DioException.requestCancelled(
          requestOptions: options,
          reason: '请求在排队前已被取消',
        ),
        true,
      );
      return;
    }

    // CF 验证期间冻结业务流量，避免旧 cf_clearance 持续撞 403/429
    if (!skipCfBlock && _isCfVerifying()) {
      if (_isSilentRequest(options, priority)) {
        debugPrint(
          '[Scheduler] CF 验证中，取消静默请求: ${options.method} ${options.path}',
        );
        handler.reject(
          DioException.requestCancelled(
            requestOptions: options,
            reason: 'CF 安全验证进行中，已取消后台静默请求',
          ),
          false,
        );
        return;
      }

      debugPrint(
        '[Scheduler] CF 验证中，挂起可见请求等待过盾: ${options.method} ${options.path}',
      );
      _onVisibleRequestBlocked();
      await _waitForCfIdle();

      if (options.cancelToken?.isCancelled ?? false) {
        handler.reject(
          DioException.requestCancelled(
            requestOptions: options,
            reason: '请求在等待 CF 验证期间被取消',
          ),
          true,
        );
        return;
      }
    }

    final maxConcurrent = RequestSchedulerConfig.maxConcurrent;

    if (_running < maxConcurrent && _rateLimiter.canProceed()) {
      _running++;
      _rateLimiter.record();
      options.extra['_schedulerCounted'] = true;
      handler.next(options);
      return;
    }

    final entry = _RequestEntry(
      options: options,
      handler: handler,
      priority: priority,
      sequence: _sequence++,
    );
    _queue.add(entry);

    options.cancelToken?.whenCancel.then((_) {
      if (!entry.completer.isCompleted) {
        entry.isCancelled = true;
        entry.completer.complete();
      }
    });

    debugPrint(
      '[Scheduler] 排队: ${options.method} ${options.path} '
      '优先级=${priority.name} 队列长度=${_queue.length} 并发=$_running',
    );

    await entry.completer.future;

    if (entry.isCancelled) {
      handler.reject(
        DioException.requestCancelled(
          requestOptions: options,
          reason: '请求在排队中被取消',
        ),
        true,
      );
      return;
    }

    handler.next(options);
  }

  @override
  void onResponse(Response response, ResponseInterceptorHandler handler) {
    if (response.requestOptions.extra.remove('_schedulerCounted') == true) {
      _release();
    }
    handler.next(response);
  }

  @override
  void onError(DioException err, ErrorInterceptorHandler handler) {
    if (err.requestOptions.extra.remove('_schedulerCounted') == true) {
      _release();
    }
    handler.next(err);
  }

  void _release() {
    _running--;
    _scheduleNext();
  }

  void _scheduleNext() {
    final maxConcurrent = RequestSchedulerConfig.maxConcurrent;
    while (_queue.isNotEmpty && _running < maxConcurrent) {
      final entry = _queue.removeFirst();

      if (entry.isCancelled || entry.completer.isCompleted) {
        continue;
      }

      if (!_rateLimiter.canProceed()) {
        _queue.add(entry);
        _scheduleDelayed();
        return;
      }

      _running++;
      _rateLimiter.record();
      entry.options.extra['_schedulerCounted'] = true;
      entry.completer.complete();
    }
  }

  void _scheduleDelayed() {
    if (_pendingTimer?.isActive ?? false) return;
    final wait = _rateLimiter.waitDuration;
    if (wait <= Duration.zero) {
      _scheduleNext();
      return;
    }
    _pendingTimer = Timer(wait, () {
      _pendingTimer = null;
      _scheduleNext();
    });
  }
}
