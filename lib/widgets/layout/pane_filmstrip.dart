import 'package:material_ui/material_ui.dart';

/// 嵌入式胶片带中单个面板条目。
@immutable
class PaneEntry {
  const PaneEntry({
    required this.id,
    required this.child,
    this.title,
  });

  /// 稳定唯一键（如 `topic:123` / `user:alice`），确保栈变动时不销毁滚动与视频状态。
  final Object id;
  final Widget child;
  final String? title;
}

/// 标记当前子树处于平行视界嵌入式面板栈中。
class EmbeddedStackScope extends InheritedWidget {
  const EmbeddedStackScope({
    super.key,
    required this.depth,
    required this.canPop,
    required this.onPop,
    required this.onPush,
    super.child = const SizedBox.shrink(),
  });

  /// 当前面板在栈中的深度（0 为根详情层）。
  final int depth;

  /// 是否可以弹回上一层面板。
  final bool canPop;

  final VoidCallback onPop;
  final ValueChanged<PaneEntry> onPush;

  static EmbeddedStackScope? maybeOf(BuildContext context) {
    return context.dependOnInheritedWidgetOfExactType<EmbeddedStackScope>();
  }

  @override
  bool updateShouldNotify(covariant EmbeddedStackScope oldWidget) {
    return oldWidget.depth != depth ||
        oldWidget.canPop != canPop ||
        oldWidget.onPop != onPop ||
        oldWidget.onPush != onPush;
  }
}

/// 多层胶片带面板栈控制器。
///
/// 支持 `话题 → 资料 → 话题` 无限压栈并保留每层的状态键，
/// 同时供宽屏双栏与窄屏单树投影共用。
class PaneStackController extends ChangeNotifier {
  final List<PaneEntry> _entries = <PaneEntry>[];

  List<PaneEntry> get entries => List<PaneEntry>.unmodifiable(_entries);

  int get length => _entries.length;

  bool get isEmpty => _entries.isEmpty;

  bool get isNotEmpty => _entries.isNotEmpty;

  bool get canPop => _entries.length > 1;

  PaneEntry? get top => _entries.isEmpty ? null : _entries.last;

  /// 替换根面板（如在列表中点击新话题）。
  void replaceAll(PaneEntry entry) {
    if (_entries.length == 1 && _entries.first.id == entry.id) {
      _entries[0] = entry;
      notifyListeners();
      return;
    }
    _entries
      ..clear()
      ..add(entry);
    notifyListeners();
  }

  /// 压入新面板层；若栈顶同 id 则原地更新。
  void push(PaneEntry entry) {
    if (_entries.isNotEmpty && _entries.last.id == entry.id) {
      _entries[_entries.length - 1] = entry;
      notifyListeners();
      return;
    }
    _entries.add(entry);
    notifyListeners();
  }

  /// 弹出栈顶面板；返回被弹出的条目（若仅剩 1 层或空栈则返回 `null`）。
  PaneEntry? pop() {
    if (_entries.length <= 1) return null;
    final removed = _entries.removeLast();
    notifyListeners();
    return removed;
  }

  /// 弹出栈顶面板，若只剩 1 层则清空整个栈。
  PaneEntry? popOrClear() {
    if (_entries.isEmpty) return null;
    final removed = _entries.removeLast();
    notifyListeners();
    return removed;
  }

  /// 清空面板栈（返回空详情或单栏列表）。
  void clear() {
    if (_entries.isEmpty) return;
    _entries.clear();
    notifyListeners();
  }
}

/// 平行视界胶片带容器。
///
/// 通过保持所有活跃 [PaneEntry] 在同一 [Stack] 中（仅对非栈顶层施加横向位移），
/// 实现原地平滑滑动切换且绝不销毁下层的滚动位置与视频播放状态。
class PaneFilmstrip extends StatefulWidget {
  const PaneFilmstrip({
    super.key,
    required this.entries,
    required this.onPop,
    required this.onPush,
    this.duration = const Duration(milliseconds: 280),
    this.curve = Curves.easeOutCubic,
    this.parallaxFraction = 0.24,
  });

  final List<PaneEntry> entries;
  final VoidCallback onPop;
  final ValueChanged<PaneEntry> onPush;
  final Duration duration;
  final Curve curve;

  /// 下层面板在被新层覆盖时的微弱视差左移比例。
  final double parallaxFraction;

  @override
  State<PaneFilmstrip> createState() => _PaneFilmstripState();
}

class _PaneFilmstripState extends State<PaneFilmstrip> {
  final Map<Object, GlobalKey> _entryKeys = <Object, GlobalKey>{};

  GlobalKey _keyFor(Object id) {
    return _entryKeys.putIfAbsent(id, () => GlobalKey(debugLabel: 'pane-$id'));
  }

  @override
  void didUpdateWidget(covariant PaneFilmstrip oldWidget) {
    super.didUpdateWidget(oldWidget);
    final aliveIds = widget.entries.map((e) => e.id).toSet();
    _entryKeys.removeWhere((id, _) => !aliveIds.contains(id));
  }

  @override
  Widget build(BuildContext context) {
    if (widget.entries.isEmpty) {
      return const SizedBox.shrink();
    }

    final topIndex = widget.entries.length - 1;
    final theme = Theme.of(context);

    return ClipRect(
      child: Stack(
        fit: StackFit.expand,
        children: [
          for (var i = 0; i < widget.entries.length; i++)
            _buildPane(
              entry: widget.entries[i],
              index: i,
              topIndex: topIndex,
              backgroundColor: theme.colorScheme.surface,
            ),
        ],
      ),
    );
  }

  Widget _buildPane({
    required PaneEntry entry,
    required int index,
    required int topIndex,
    required Color backgroundColor,
  }) {
    final isTop = index == topIndex;
    final offset = isTop
        ? Offset.zero
        : Offset(-widget.parallaxFraction * (topIndex - index).clamp(1, 2), 0);

    return Positioned.fill(
      key: ValueKey<Object>(entry.id),
      child: IgnorePointer(
        ignoring: !isTop,
        child: TickerMode(
          enabled: isTop,
          child: AnimatedSlide(
            offset: offset,
            duration: widget.duration,
            curve: widget.curve,
            child: DecoratedBox(
              decoration: BoxDecoration(
                color: backgroundColor,
                boxShadow: index > 0 && isTop
                    ? [
                        BoxShadow(
                          color: Colors.black.withValues(alpha: 0.12),
                          blurRadius: 16,
                          offset: const Offset(-4, 0),
                        ),
                      ]
                    : null,
              ),
              child: EmbeddedStackScope(
                depth: index,
                canPop: index > 0,
                onPop: widget.onPop,
                onPush: widget.onPush,
                child: KeyedSubtree(
                  key: _keyFor(entry.id),
                  child: entry.child,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
