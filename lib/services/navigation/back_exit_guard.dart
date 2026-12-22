/// 连续返回键退出守卫。
///
/// 将退出判定窗口与时间戳管理从页面 State 中抽离，并在应用从后台切回前台
/// 或路由切换时提供 [reset] 以避免过期时间窗造成误退出。
class BackExitGuard {
  BackExitGuard({
    this.window = const Duration(seconds: 2),
    DateTime Function()? clock,
  }) : _clock = clock ?? DateTime.now;

  /// 允许二次返回直接退出的时间窗口。
  final Duration window;
  final DateTime Function() _clock;

  DateTime? _lastBackPressTime;

  /// 当前是否仍处于可触发退出的时间窗口内。
  bool get isArmed {
    final last = _lastBackPressTime;
    if (last == null) return false;
    final elapsed = _clock().difference(last);
    return !elapsed.isNegative && elapsed < window;
  }

  /// 记录一次返回操作。
  ///
  /// - 若距上次返回未超过 [window]：重置记录并返回 `true`（允许退出）；
  /// - 否则：记录当前时间并返回 `false`（调用方应提示“再按一次退出”）。
  bool shouldExit() {
    final now = _clock();
    final last = _lastBackPressTime;
    if (last != null) {
      final elapsed = now.difference(last);
      if (!elapsed.isNegative && elapsed < window) {
        _lastBackPressTime = null;
        return true;
      }
    }
    _lastBackPressTime = now;
    return false;
  }

  /// 清除已记录的返回时间戳（如回到前台、切换 Tab 或关闭覆盖层时调用）。
  void reset() {
    _lastBackPressTime = null;
  }
}
