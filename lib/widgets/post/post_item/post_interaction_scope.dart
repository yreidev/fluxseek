import 'package:material_ui/material_ui.dart';

/// 单帖交互状态快照（跨 Sliver / ListView 回收保持）
@immutable
class PostInteractionSnapshot {
  final bool expanded;
  final double horizontalScrollOffset;
  final bool codeWrapped;
  final String? selectedText;
  final Set<String> revealedSpoilers;

  const PostInteractionSnapshot({
    this.expanded = false,
    this.horizontalScrollOffset = 0.0,
    this.codeWrapped = false,
    this.selectedText,
    this.revealedSpoilers = const <String>{},
  });

  PostInteractionSnapshot copyWith({
    bool? expanded,
    double? horizontalScrollOffset,
    bool? codeWrapped,
    String? selectedText,
    bool clearSelectedText = false,
    Set<String>? revealedSpoilers,
  }) {
    return PostInteractionSnapshot(
      expanded: expanded ?? this.expanded,
      horizontalScrollOffset:
          horizontalScrollOffset ?? this.horizontalScrollOffset,
      codeWrapped: codeWrapped ?? this.codeWrapped,
      selectedText: clearSelectedText
          ? null
          : (selectedText ?? this.selectedText),
      revealedSpoilers: revealedSpoilers ?? this.revealedSpoilers,
    );
  }
}

/// 帖子交互状态仓库
///
/// 在长帖分段回收、列表滚动离屏或视图切换时保留展开态、横向滚动偏移、
/// 代码换行态、剧透展开集合与多选/选中状态，避免来回滚动状态丢失。
class PostInteractionStore extends ChangeNotifier {
  final Map<int, PostInteractionSnapshot> _states =
      <int, PostInteractionSnapshot>{};
  final Set<int> _selectedPostNumbers = <int>{};
  final Map<String, double> _segmentScrollOffsets = <String, double>{};

  PostInteractionSnapshot snapshotFor(int postNumber) {
    return _states[postNumber] ?? const PostInteractionSnapshot();
  }

  /// 展开/收起状态（适用于嵌套分支、长内容或隐藏楼层）
  bool isExpanded(int postNumber, {bool fallback = false}) {
    return _states[postNumber]?.expanded ?? fallback;
  }

  void setExpanded(int postNumber, bool expanded) {
    final prev = snapshotFor(postNumber);
    if (prev.expanded == expanded) return;
    _states[postNumber] = prev.copyWith(expanded: expanded);
    notifyListeners();
  }

  /// 保存任意分段/代码块/表格的横向滚动偏移
  double scrollOffsetFor(String segmentKey) {
    return _segmentScrollOffsets[segmentKey] ?? 0.0;
  }

  void setScrollOffset(String segmentKey, double offset) {
    final clamped = offset < 0 ? 0.0 : offset;
    if (_segmentScrollOffsets[segmentKey] == clamped) return;
    _segmentScrollOffsets[segmentKey] = clamped;
  }

  /// 保存某楼层的选中文本
  String? selectedTextFor(int postNumber) => _states[postNumber]?.selectedText;

  void setSelectedText(int postNumber, String? text) {
    final prev = snapshotFor(postNumber);
    if (prev.selectedText == text) return;
    _states[postNumber] = text == null
        ? prev.copyWith(clearSelectedText: true)
        : prev.copyWith(selectedText: text);
    notifyListeners();
  }

  /// 剧透遮挡展开状态
  bool isSpoilerRevealed(int postNumber, String spoilerId) {
    return _states[postNumber]?.revealedSpoilers.contains(spoilerId) ?? false;
  }

  void markSpoilerRevealed(int postNumber, String spoilerId) {
    final prev = snapshotFor(postNumber);
    if (prev.revealedSpoilers.contains(spoilerId)) return;
    _states[postNumber] = prev.copyWith(
      revealedSpoilers: {...prev.revealedSpoilers, spoilerId},
    );
    notifyListeners();
  }

  /// 代码自动换行开关
  bool isCodeWrapped(int postNumber) => _states[postNumber]?.codeWrapped ?? false;

  void setCodeWrapped(int postNumber, bool wrapped) {
    final prev = snapshotFor(postNumber);
    if (prev.codeWrapped == wrapped) return;
    _states[postNumber] = prev.copyWith(codeWrapped: wrapped);
    notifyListeners();
  }

  /// 多选楼层状态（如分享长图/批量操作）
  Set<int> get selectedPostNumbers => Set.unmodifiable(_selectedPostNumbers);

  bool isPostSelected(int postNumber) =>
      _selectedPostNumbers.contains(postNumber);

  void togglePostSelected(int postNumber) {
    if (!_selectedPostNumbers.add(postNumber)) {
      _selectedPostNumbers.remove(postNumber);
    }
    notifyListeners();
  }

  void clearSelectedPosts() {
    if (_selectedPostNumbers.isEmpty) return;
    _selectedPostNumbers.clear();
    notifyListeners();
  }

  /// 清空全部缓存状态
  void clearAll() {
    if (_states.isEmpty &&
        _selectedPostNumbers.isEmpty &&
        _segmentScrollOffsets.isEmpty) {
      return;
    }
    _states.clear();
    _selectedPostNumbers.clear();
    _segmentScrollOffsets.clear();
    notifyListeners();
  }
}

/// 帖子交互状态作用域（InheritedNotifier）
class PostInteractionScope extends InheritedNotifier<PostInteractionStore> {
  const PostInteractionScope({
    super.key,
    required PostInteractionStore store,
    required super.child,
  }) : super(notifier: store);

  static PostInteractionStore? maybeOf(BuildContext context) {
    return context
        .dependOnInheritedWidgetOfExactType<PostInteractionScope>()
        ?.notifier;
  }

  static PostInteractionStore of(BuildContext context) {
    final store = maybeOf(context);
    assert(store != null, 'No PostInteractionScope found in context');
    return store!;
  }
}
