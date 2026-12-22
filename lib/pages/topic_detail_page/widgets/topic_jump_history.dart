import 'package:flutter/foundation.dart';

/// 单条楼层跳转记录
@immutable
class TopicJumpEntry {
  final int postNumber;
  final int? targetPostNumber;
  final DateTime recordedAt;

  const TopicJumpEntry({
    required this.postNumber,
    this.targetPostNumber,
    required this.recordedAt,
  });

  @override
  bool operator ==(Object other) {
    return identical(this, other) ||
        (other is TopicJumpEntry &&
            other.postNumber == postNumber &&
            other.targetPostNumber == targetPostNumber);
  }

  @override
  int get hashCode => Object.hash(postNumber, targetPostNumber);

  @override
  String toString() =>
      'TopicJumpEntry(from: #$postNumber, to: #$targetPostNumber)';
}

/// 话题详情多级跳转返回栈
///
/// 记录用户在楼层、引用链接、搜索结果、时间线之间跳转前所处的楼层，
/// 支持逐级返回「回到 #N」以及一键清空。
class TopicJumpHistory extends ChangeNotifier {
  TopicJumpHistory({this.maxDepth = 20});

  /// 栈深度上限，防止极端情况下内存无限增长
  final int maxDepth;

  final List<TopicJumpEntry> _stack = <TopicJumpEntry>[];

  /// 当前只读历史栈（栈底 -> 栈顶）
  List<TopicJumpEntry> get entries => List<TopicJumpEntry>.unmodifiable(_stack);

  /// 历史步数
  int get depth => _stack.length;

  /// 是否存在可返回的楼层
  bool get canGoBack => _stack.isNotEmpty;

  /// 栈顶条目
  TopicJumpEntry? get current => _stack.isEmpty ? null : _stack.last;

  /// 栈顶返回目标楼层号
  int? get targetPostNumber => _stack.isEmpty ? null : _stack.last.postNumber;

  /// 记录一次跳转：从 [fromPostNumber] 跳转到 [toPostNumber]。
  ///
  /// - 忽略无效楼层号（<= 0）或原地跳转（from == to）。
  /// - 忽略相邻楼层的短距离步进（如 ±1），避免 J/K 逐楼浏览塞满返回栈。
  /// - 如果与栈顶楼层相同，则更新目标而不重复入栈。
  bool recordJump({
    required int? fromPostNumber,
    required int toPostNumber,
    int minDistance = 2,
    DateTime? timestamp,
  }) {
    if (fromPostNumber == null || fromPostNumber <= 0 || toPostNumber <= 0) {
      return false;
    }
    if (fromPostNumber == toPostNumber) return false;
    if ((toPostNumber - fromPostNumber).abs() < minDistance) return false;

    final entry = TopicJumpEntry(
      postNumber: fromPostNumber,
      targetPostNumber: toPostNumber,
      recordedAt: timestamp ?? DateTime.now(),
    );

    if (_stack.isNotEmpty && _stack.last.postNumber == fromPostNumber) {
      _stack[_stack.length - 1] = entry;
      notifyListeners();
      return true;
    }

    _stack.add(entry);
    if (_stack.length > maxDepth) {
      _stack.removeAt(0);
    }
    notifyListeners();
    return true;
  }

  /// 弹出并返回栈顶楼层号；若为空返回 null。
  int? pop() {
    if (_stack.isEmpty) return null;
    final entry = _stack.removeLast();
    notifyListeners();
    return entry.postNumber;
  }

  /// 清空全部返回记录。
  void clear() {
    if (_stack.isEmpty) return;
    _stack.clear();
    notifyListeners();
  }
}
