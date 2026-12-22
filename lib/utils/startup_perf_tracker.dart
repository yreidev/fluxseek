import 'package:flutter/foundation.dart';

import '../services/log/log_writer.dart';

/// 冷启动分段耗时打点器（零开销 `Stopwatch`，仅首次冷启记录一次完整摘要）。
///
/// 关键里程碑：
/// - `main_start`: `main()` 入口
/// - `run_app`: 调用 `Catcher2` / `runApp`
/// - `first_frame`: 首帧渲染完成
/// - `home_swr_painted`: 首页本地 SWR 缓存话题上屏
/// - `home_network_start`: 首页首屏网络请求发出
/// - `home_html_received`: 首页 HTML 抵达（附带 `adapter=cronet|webview`）
/// - `home_fresh_painted`: 首页最新网络话题列表就绪
class StartupPerfTracker {
  StartupPerfTracker._();

  static final Stopwatch _stopwatch = Stopwatch();
  static final Map<String, int> _milestonesMs = <String, int>{};
  static final Map<String, String> _tags = <String, String>{};
  static bool _summaryEmitted = false;

  /// 开始本次冷启计时（幂等，多次调用不重置）。
  static void start() {
    if (_stopwatch.isRunning) return;
    _stopwatch.start();
    _milestonesMs.putIfAbsent('main_start', () => 0);
  }

  /// 记录冷启里程碑（同一里程碑只保留首次耗时）。
  static int mark(String name, {String? tag}) {
    if (!_stopwatch.isRunning) {
      _stopwatch.start();
    }
    final ms = _milestonesMs.putIfAbsent(name, () => _stopwatch.elapsedMilliseconds);
    if (tag != null && tag.isNotEmpty) {
      _tags[name] = tag;
    }
    if (name == 'home_fresh_painted') {
      _emitSummaryOnce();
    }
    return ms;
  }

  /// 读取当前已记录里程碑快照（测试与诊断用）。
  static Map<String, int> get milestonesMs => Map.unmodifiable(_milestonesMs);

  /// 读取当前已记录标签快照（测试与诊断用）。
  static Map<String, String> get tags => Map.unmodifiable(_tags);

  static String formatSummary() {
    final parts = <String>[];
    for (final entry in _milestonesMs.entries) {
      final tag = _tags[entry.key];
      parts.add(
        tag == null ? '${entry.key}=${entry.value}ms' : '${entry.key}=${entry.value}ms($tag)',
      );
    }
    return '[StartupPerf] ${parts.join(' ')}';
  }

  static void _emitSummaryOnce() {
    if (_summaryEmitted) return;
    _summaryEmitted = true;
    final summary = formatSummary();
    debugPrint(summary);
    LogWriter.instance.write({
      'timestamp': DateTime.now().toIso8601String(),
      'level': 'info',
      'type': 'perf',
      'event': 'cold_start_summary',
      'message': summary,
      'milestonesMs': Map<String, int>.from(_milestonesMs),
      if (_tags.isNotEmpty) 'tags': Map<String, String>.from(_tags),
    });
  }

  @visibleForTesting
  static void resetForTesting() {
    _stopwatch
      ..stop()
      ..reset();
    _milestonesMs.clear();
    _tags.clear();
    _summaryEmitted = false;
  }
}
