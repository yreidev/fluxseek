import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../utils/time_utils.dart';

/// 全局共享相对时间刷新时钟源。
///
/// 全应用最多仅运行 1 个周期为 [tickInterval]（30 秒）的 [Timer]：
/// - 第 1 个监听者注册时启动定时器；
/// - 全部监听者注销后立即取消定时器，避免后台或测试中残留活跃计时器。
class RelativeTimeTicker extends ValueNotifier<int> {
  RelativeTimeTicker._() : super(0);

  static final RelativeTimeTicker instance = RelativeTimeTicker._();

  /// 全局共享刷新周期（30 秒）。
  static const Duration tickInterval = Duration(seconds: 30);

  Timer? _timer;
  int _listenerCount = 0;
  int _timerCreationCount = 0;

  /// 当前注册的监听者数量。
  int get listenerCount => _listenerCount;

  /// 共享定时器当前是否处于激活状态。
  bool get isTimerActive => _timer?.isActive ?? false;

  /// 累计创建共享定时器的次数（仅用于性能回归测试）。
  @visibleForTesting
  int get debugTimerCreationCount => _timerCreationCount;

  @override
  void addListener(VoidCallback listener) {
    super.addListener(listener);
    _listenerCount++;
    if (_timer == null || !_timer!.isActive) {
      _startTimer();
    }
  }

  @override
  void removeListener(VoidCallback listener) {
    super.removeListener(listener);
    if (!hasListeners) {
      _listenerCount = 0;
      _stopTimer();
    } else if (_listenerCount > 0) {
      _listenerCount--;
    }
  }

  void _startTimer() {
    _timer?.cancel();
    _timerCreationCount++;
    _timer = Timer.periodic(tickInterval, (_) {
      value = value + 1;
    });
  }

  void _stopTimer() {
    _timer?.cancel();
    _timer = null;
  }

  /// 重置测试统计计数（不移除仍在挂载的真实监听者，无监听者时重置计数器）。
  @visibleForTesting
  void resetStatsForTesting() {
    if (!hasListeners) {
      _stopTimer();
      _listenerCount = 0;
      value = 0;
    }
    _timerCreationCount = 0;
  }
}

/// 时间显示样式
enum TimeDisplayStyle {
  /// 纯相对时间："3小时前"
  relative,

  /// 前缀模式："创建于 3小时前"
  prefixed,

  /// 后缀模式："3小时前 获得"
  suffixed,
}

/// 可自动刷新的相对时间 Widget
///
/// 特性：
/// - 长按 Tooltip 显示精确时间
/// - 全应用共享单一定时器（[RelativeTimeTicker]），50 张卡片只占 1 个 Timer
/// - 仅在格式化文本实际变化时触发局部重建，页面不可见（`TickerMode = false`）时自动退订
class RelativeTimeText extends StatefulWidget {
  const RelativeTimeText({
    super.key,
    required this.dateTime,
    this.style,
    this.displayStyle = TimeDisplayStyle.relative,
    this.prefix,
    this.suffix,
  });

  /// 要显示的时间
  final DateTime? dateTime;

  /// 文本样式
  final TextStyle? style;

  /// 显示样式
  final TimeDisplayStyle displayStyle;

  /// 前缀文本，displayStyle 为 prefixed 时使用
  final String? prefix;

  /// 后缀文本，displayStyle 为 suffixed 时使用
  final String? suffix;

  @override
  State<RelativeTimeText> createState() => _RelativeTimeTextState();
}

class _RelativeTimeTextState extends State<RelativeTimeText> {
  bool _subscribed = false;
  bool _tickerEnabled = true;
  String _displayText = '';
  String _tooltipText = '';

  @override
  void initState() {
    super.initState();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _tickerEnabled = TickerMode.valuesOf(context).enabled;
    _syncSubscription();
    _refreshTexts();
  }

  @override
  void didUpdateWidget(RelativeTimeText oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.dateTime != widget.dateTime ||
        oldWidget.displayStyle != widget.displayStyle ||
        oldWidget.prefix != widget.prefix ||
        oldWidget.suffix != widget.suffix) {
      _refreshTexts();
      _syncSubscription();
    }
  }

  @override
  void dispose() {
    _unsubscribe();
    super.dispose();
  }

  void _syncSubscription() {
    final shouldSubscribe = _tickerEnabled && widget.dateTime != null;
    if (shouldSubscribe && !_subscribed) {
      RelativeTimeTicker.instance.addListener(_onGlobalTick);
      _subscribed = true;
    } else if (!shouldSubscribe && _subscribed) {
      _unsubscribe();
    }
  }

  void _unsubscribe() {
    if (_subscribed) {
      RelativeTimeTicker.instance.removeListener(_onGlobalTick);
      _subscribed = false;
    }
  }

  void _onGlobalTick() {
    if (!mounted) return;
    final nextText = _buildDisplayText();
    if (nextText != _displayText) {
      setState(() {
        _displayText = nextText;
      });
    }
  }

  void _refreshTexts() {
    _displayText = _buildDisplayText();
    _tooltipText = TimeUtils.formatTooltipTime(widget.dateTime);
  }

  String _buildDisplayText() {
    final relativeText = TimeUtils.formatRelativeTime(widget.dateTime);

    switch (widget.displayStyle) {
      case TimeDisplayStyle.relative:
        return relativeText;
      case TimeDisplayStyle.prefixed:
        return '${widget.prefix ?? ''}$relativeText';
      case TimeDisplayStyle.suffixed:
        return '$relativeText${widget.suffix ?? ''}';
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_tooltipText.isEmpty) {
      return Text(_displayText, style: widget.style);
    }

    return Tooltip(
      message: _tooltipText,
      preferBelow: true,
      child: Text(_displayText, style: widget.style),
    );
  }
}
