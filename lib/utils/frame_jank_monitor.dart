import 'dart:async';
import 'dart:collection';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/scheduler.dart';

/// 轻量级帧耗时统计快照。
@immutable
class FrameJankSnapshot {
  const FrameJankSnapshot({
    required this.totalFrames,
    required this.jankFrames,
    required this.severeJankFrames,
    required this.maxBuildUs,
    required this.maxRasterUs,
    required this.maxTotalUs,
    required this.avgBuildUs,
    required this.avgRasterUs,
    required this.p95TotalUs,
  });

  static const FrameJankSnapshot empty = FrameJankSnapshot(
    totalFrames: 0,
    jankFrames: 0,
    severeJankFrames: 0,
    maxBuildUs: 0,
    maxRasterUs: 0,
    maxTotalUs: 0,
    avgBuildUs: 0,
    avgRasterUs: 0,
    p95TotalUs: 0,
  );

  final int totalFrames;
  final int jankFrames;
  final int severeJankFrames;
  final int maxBuildUs;
  final int maxRasterUs;
  final int maxTotalUs;
  final int avgBuildUs;
  final int avgRasterUs;
  final int p95TotalUs;

  double get jankRatio => totalFrames == 0 ? 0.0 : jankFrames / totalFrames;

  String formatSummary() {
    String ms(int us) => (us / 1000.0).toStringAsFixed(1);
    return '[FrameJank] frames=$totalFrames '
        'jank=$jankFrames (${(jankRatio * 100).toStringAsFixed(1)}%) '
        'severe=$severeJankFrames '
        'avg(build=${ms(avgBuildUs)}ms, raster=${ms(avgRasterUs)}ms) '
        'p95=${ms(p95TotalUs)}ms '
        'max(total=${ms(maxTotalUs)}ms, build=${ms(maxBuildUs)}ms, raster=${ms(maxRasterUs)}ms)';
  }
}

/// 轻量级、显式启用的帧卡顿诊断日志器（纯 Dart，五平台安全）。
///
/// - 默认关闭，未调用 [start] 时零开销；
/// - 默认仅在 Debug/Profile 模式生效（可通过 `allowInRelease: true` 显式开启）；
/// - 内部使用固定容量环形缓冲区（300 帧）计算 P95，绝不无界增长内存。
class FrameJankMonitor {
  FrameJankMonitor({
    this.jankThresholdUs = defaultJankThresholdUs,
    this.severeJankThresholdUs = defaultSevereJankThresholdUs,
    this.reportInterval = defaultReportInterval,
    this.sampleWindowSize = defaultSampleWindowSize,
    this.logIndividualSevereFrames = true,
    void Function(String message)? onLog,
  }) : _onLog = onLog ?? debugPrint;

  /// 全局单例。
  static final FrameJankMonitor instance = FrameJankMonitor();

  /// 默认掉帧阈值（约 60Hz 单帧预算 16.67ms）。
  static const int defaultJankThresholdUs = 16667;

  /// 默认严重卡顿阈值（约 2 帧 33.33ms）。
  static const int defaultSevereJankThresholdUs = 33333;

  /// 默认周期汇总日志间隔。
  static const Duration defaultReportInterval = Duration(seconds: 10);

  /// 用于估算 P95 的滑动样本窗口大小。
  static const int defaultSampleWindowSize = 300;

  final int jankThresholdUs;
  final int severeJankThresholdUs;
  final Duration reportInterval;
  final int sampleWindowSize;
  final bool logIndividualSevereFrames;
  final void Function(String message) _onLog;

  bool _running = false;
  Timer? _reportTimer;
  int _totalFrames = 0;
  int _jankFrames = 0;
  int _severeJankFrames = 0;
  int _sumBuildUs = 0;
  int _sumRasterUs = 0;
  int _maxBuildUs = 0;
  int _maxRasterUs = 0;
  int _maxTotalUs = 0;
  int _lastReportedFrames = 0;
  final Queue<int> _recentTotalUs = Queue<int>();

  bool get isRunning => _running;

  /// 启动监听。Release 构建默认忽略，除非显式传入 `allowInRelease: true`。
  void start({bool allowInRelease = false}) {
    if (_running) return;
    if (kReleaseMode && !allowInRelease) return;
    _running = true;
    SchedulerBinding.instance.addTimingsCallback(_handleTimings);
    if (reportInterval > Duration.zero) {
      _reportTimer = Timer.periodic(reportInterval, (_) => _logIfDirty());
    }
  }

  /// 停止监听并释放定时器。
  void stop() {
    if (!_running) return;
    _running = false;
    _reportTimer?.cancel();
    _reportTimer = null;
    SchedulerBinding.instance.removeTimingsCallback(_handleTimings);
  }

  /// 读取当前累计统计快照。
  FrameJankSnapshot get snapshot {
    if (_totalFrames == 0) return FrameJankSnapshot.empty;
    final sorted = _recentTotalUs.toList()..sort();
    final p95Index = sorted.isEmpty
        ? 0
        : ((sorted.length - 1) * 0.95).round().clamp(0, sorted.length - 1);
    return FrameJankSnapshot(
      totalFrames: _totalFrames,
      jankFrames: _jankFrames,
      severeJankFrames: _severeJankFrames,
      maxBuildUs: _maxBuildUs,
      maxRasterUs: _maxRasterUs,
      maxTotalUs: _maxTotalUs,
      avgBuildUs: _sumBuildUs ~/ _totalFrames,
      avgRasterUs: _sumRasterUs ~/ _totalFrames,
      p95TotalUs: sorted.isEmpty ? 0 : sorted[p95Index],
    );
  }

  /// 清空统计计数。
  void reset() {
    _totalFrames = 0;
    _jankFrames = 0;
    _severeJankFrames = 0;
    _sumBuildUs = 0;
    _sumRasterUs = 0;
    _maxBuildUs = 0;
    _maxRasterUs = 0;
    _maxTotalUs = 0;
    _lastReportedFrames = 0;
    _recentTotalUs.clear();
  }

  void _handleTimings(List<FrameTiming> timings) {
    for (final timing in timings) {
      recordFrameUs(
        buildUs: timing.buildDuration.inMicroseconds,
        rasterUs: timing.rasterDuration.inMicroseconds,
        totalUs: timing.totalSpan.inMicroseconds,
      );
    }
  }

  /// 记录单帧微秒耗时（同时便于单元测试直接驱动）。
  void recordFrameUs({
    required int buildUs,
    required int rasterUs,
    int? totalUs,
  }) {
    final effectiveTotal = totalUs ?? (buildUs + rasterUs);
    _totalFrames++;
    _sumBuildUs += buildUs;
    _sumRasterUs += rasterUs;
    _maxBuildUs = math.max(_maxBuildUs, buildUs);
    _maxRasterUs = math.max(_maxRasterUs, rasterUs);
    _maxTotalUs = math.max(_maxTotalUs, effectiveTotal);

    _recentTotalUs.addLast(effectiveTotal);
    while (_recentTotalUs.length > sampleWindowSize) {
      _recentTotalUs.removeFirst();
    }

    if (effectiveTotal > jankThresholdUs) {
      _jankFrames++;
      if (effectiveTotal > severeJankThresholdUs) {
        _severeJankFrames++;
        if (logIndividualSevereFrames) {
          _onLog(
            '[FrameJank] severe frame: '
            'total=${(effectiveTotal / 1000.0).toStringAsFixed(1)}ms '
            '(build=${(buildUs / 1000.0).toStringAsFixed(1)}ms, '
            'raster=${(rasterUs / 1000.0).toStringAsFixed(1)}ms)',
          );
        }
      }
    }
  }

  void _logIfDirty() {
    if (_totalFrames == _lastReportedFrames) return;
    _lastReportedFrames = _totalFrames;
    _onLog(snapshot.formatSummary());
  }
}
