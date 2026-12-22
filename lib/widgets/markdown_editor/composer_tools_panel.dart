import 'dart:async';
import 'dart:math' as math;

import 'package:app_icons/app_icons.dart';
import 'package:common_ui/common_ui.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../l10n/s.dart';
import 'composer_chrome.dart';
import 'composer_island.dart';

String _uxString(BuildContext context, String snakeKey, String fallback) {
  final v = context.l10n['reader_editor_ux.reader_editor_ux_$snakeKey'];
  return v is String && v.isNotEmpty ? v : fallback;
}

enum ComposerToolGroup {
  format,
  insert,
  editing;

  String labelOf(BuildContext context) => switch (this) {
    ComposerToolGroup.format => _uxString(context, 'tools_format', '格式'),
    ComposerToolGroup.insert => _uxString(context, 'tools_insert', '插入'),
    ComposerToolGroup.editing => _uxString(context, 'tools_editing', '编辑'),
  };
}

class ComposerToolAction {
  const ComposerToolAction({
    required this.label,
    required this.icon,
    required this.run,
    this.id = '',
    this.quickLabel,
    this.children = const [],
    this.searchText = '',
    this.group = ComposerToolGroup.format,
    this.shortcut,
    this.enabled = true,
    this.active = false,
    this.isPinned,
    this.togglePinned,
  });

  String get keyId => id.isEmpty ? label : id;
  final String id;
  final String? quickLabel;
  final List<ComposerToolAction> children;
  final String label;
  final Widget icon;
  final VoidCallback run;
  final String searchText;
  final ComposerToolGroup group;
  final String? shortcut;
  final bool enabled;
  final bool active;
  final bool Function()? isPinned;
  final VoidCallback? togglePinned;
}

/// 网格图标框；宽字形按自然宽度居中，不被方框压缩。
class ComposerToolGlyph extends StatelessWidget {
  const ComposerToolGlyph({super.key, required this.icon});

  static const extent = 20.0;
  final Widget icon;

  @override
  Widget build(BuildContext context) => SizedBox.square(
    dimension: extent,
    child: OverflowBox(
      minWidth: 0,
      maxWidth: double.infinity,
      minHeight: 0,
      maxHeight: extent,
      alignment: Alignment.center,
      child: icon,
    ),
  );
}

/// 网格单元格内容：圆角图标块 + 文字标签（自定义模式下带外显角标）
class ToolCellBody extends StatelessWidget {
  static const iconExtent = 44.0;

  final Widget icon;
  final String label;
  final bool pinned;
  final bool showPinBadge;

  const ToolCellBody({
    super.key,
    required this.icon,
    required this.label,
    this.pinned = false,
    this.showPinBadge = false,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final highlight = pinned;

    return Column(
      mainAxisAlignment: MainAxisAlignment.start,
      children: [
        const SizedBox(height: 2),
        Stack(
          clipBehavior: Clip.none,
          children: [
            Container(
              width: iconExtent,
              height: iconExtent,
              decoration: ShapeDecoration(
                color: highlight
                    ? theme.colorScheme.primaryContainer
                    : theme.colorScheme.surfaceContainerHighest.withValues(
                        alpha: 0.6,
                      ),
                shape: RoundedSuperellipseBorder(
                  borderRadius: context.shapes.borderRadius(12),
                ),
              ),
              alignment: Alignment.center,
              child: IconTheme.merge(
                data: IconThemeData(
                  size: 19,
                  color: highlight
                      ? theme.colorScheme.onPrimaryContainer
                      : theme.colorScheme.onSurfaceVariant,
                ),
                child: icon,
              ),
            ),
            if (showPinBadge)
              Positioned(
                right: -4,
                top: -4,
                child: Container(
                  width: 17,
                  height: 17,
                  decoration: BoxDecoration(
                    color: pinned
                        ? theme.colorScheme.primary
                        : theme.colorScheme.surfaceContainerHighest,
                    shape: BoxShape.circle,
                    border: Border.fromBorderSide(
                      BorderSide(color: theme.colorScheme.surface, width: 1.5),
                    ),
                  ),
                  child: Icon(
                    pinned ? Symbols.check_rounded : Symbols.add_rounded,
                    size: 11,
                    color: pinned
                        ? theme.colorScheme.onPrimary
                        : theme.colorScheme.onSurfaceVariant,
                  ),
                ),
              ),
          ],
        ),
        const SizedBox(height: 3),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 2),
          child: Text(
            label,
            style: TextStyle(
              fontSize: 11.5,
              height: 1.18,
              color: theme.colorScheme.onSurfaceVariant,
            ),
            textAlign: TextAlign.center,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
          ),
        ),
      ],
    );
  }
}

/// 普通工具单元格（点击直接执行，长按进入自定义固定态）
class ToolCell extends StatelessWidget {
  final Widget icon;
  final String label;
  final VoidCallback? onTap;
  final VoidCallback? onLongPress;
  final bool pinned;
  final bool showPinBadge;

  const ToolCell({
    super.key,
    required this.icon,
    required this.label,
    required this.onTap,
    this.onLongPress,
    this.pinned = false,
    this.showPinBadge = false,
  });

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Colors.transparent,
      clipBehavior: Clip.antiAlias,
      shape: RoundedSuperellipseBorder(
        borderRadius: context.shapes.borderRadius(14),
      ),
      child: InkWell(
        customBorder: RoundedSuperellipseBorder(
          borderRadius: context.shapes.borderRadius(14),
        ),
        onTap: onTap,
        onLongPress: onLongPress,
        child: ToolCellBody(
          icon: icon,
          label: label,
          pinned: pinned,
          showPinBadge: showPinBadge,
        ),
      ),
    );
  }
}

/// 工具栏展开状态与交互会话。
class ComposerToolsAnchor extends ChangeNotifier {
  List<ComposerToolAction> actions = const [];
  List<String> pinnedIds = const [];
  final targets = <String, GlobalKey>{};
  Completer<ComposerToolAction?>? _result;
  bool expanded = false;
  bool restoreInput = true;
  bool customizing = false;
  bool searching = false;
  String searchQuery = '';
  FocusNode? _searchFocusNode;
  int _pinnedRevision = 0;
  ComposerToolAction? _picked;
  Animation<double>? animation;

  bool get hasActiveSearchInput => _searchFocusNode?.hasFocus == true;
  int get pinnedRevision => _pinnedRevision;
  bool get presenting => _result != null;

  final surfaceKey = GlobalKey();

  Future<ComposerToolAction?> expand(
    List<ComposerToolAction> items,
    List<String> pinned,
  ) {
    if (_result != null) return _result!.future;
    actions = items;
    pinnedIds = pinned;
    targets.clear();
    _picked = null;
    customizing = false;
    searching = false;
    searchQuery = '';
    _pinnedRevision = 0;
    restoreInput = true;
    _result = Completer<ComposerToolAction?>();
    expanded = true;
    notifyListeners();
    return _result!.future;
  }

  void collapse([ComposerToolAction? picked]) =>
      _collapse(picked, restore: true);

  /// 离开输入、预览或系统返回时收起工具，不重新弹出键盘。
  void dismiss() => _collapse(null, restore: false);

  void _collapse(ComposerToolAction? picked, {required bool restore}) {
    if (_result == null ||
        (!expanded && restoreInput == restore && _picked == picked)) {
      return;
    }
    _picked = picked;
    restoreInput = restore;
    expanded = false;
    notifyListeners();
  }

  /// 收起尚未结束时可以反向展开，继续使用同一次展开会话。
  void reopen() {
    if (_result == null || expanded) return;
    _picked = null;
    restoreInput = true;
    expanded = true;
    notifyListeners();
  }

  void finish() {
    final result = _result;
    _result = null;
    expanded = false;
    searching = false;
    searchQuery = '';
    animation = null;
    targets.clear();
    result?.complete(_picked);
    if (result != null) notifyListeners();
  }

  void toggleCustomizing() {
    customizing = !customizing;
    if (customizing) {
      searching = false;
      searchQuery = '';
    }
    notifyListeners();
  }

  void setSearching(bool value) {
    if (searching == value && (value || searchQuery.isEmpty)) return;
    searching = value;
    if (value) {
      customizing = false;
    } else {
      searchQuery = '';
    }
    notifyListeners();
  }

  void setSearchQuery(String query) {
    if (searchQuery == query) return;
    searchQuery = query;
    notifyListeners();
  }

  void _attachSearchFocus(FocusNode node) {
    _searchFocusNode = node;
  }

  void _detachSearchFocus(FocusNode node) {
    if (identical(_searchFocusNode, node)) {
      _searchFocusNode = null;
    }
  }

  /// 同步最新固定工具顺序并通知面板刷新；[regroup] 为 true 时立即重排分组。
  void updatePinnedIds(List<String> ids, {bool regroup = false}) {
    pinnedIds = List<String>.unmodifiable(ids);
    if (regroup) _pinnedRevision++;
    notifyListeners();
  }

  @override
  void dispose() {
    finish();
    super.dispose();
  }
}

/// 固定按钮槽与横向可滚工具槽之间的轻竖分隔线；工具岛展开时随进度自然淡出。
class ComposerToolbarDivider extends StatelessWidget {
  const ComposerToolbarDivider({
    super.key,
    this.height = 16,
    this.anchor,
  });

  final double height;
  final ComposerToolsAnchor? anchor;

  Widget _line(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 2),
      child: SizedBox(
        height: height,
        child: VerticalDivider(
          width: 1,
          thickness: 0.8,
          color: theme.colorScheme.outlineVariant.withValues(
            alpha: theme.brightness == Brightness.dark ? 0.7 : 0.52,
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final controller = anchor;
    if (controller == null) return _line(context);
    return AnimatedBuilder(
      animation: controller,
      builder: (context, child) => AnimatedBuilder(
        animation: controller.animation ?? const AlwaysStoppedAnimation(0.0),
        builder: (_, _) {
          final opacity =
              1 -
              const Interval(
                0,
                .32,
                curve: Curves.easeOut,
              ).transform(controller.animation?.value ?? 0);
          return Opacity(opacity: opacity, child: child);
        },
      ),
      child: _line(context),
    );
  }
}

class ComposerToolsToggle extends StatelessWidget {
  const ComposerToolsToggle({
    super.key,
    this.anchor,
    required this.active,
    required this.compact,
    this.axis = Axis.horizontal,
    this.onPressed,
  });

  final ComposerToolsAnchor? anchor;
  final bool active;
  final bool compact;
  final Axis axis;
  final VoidCallback? onPressed;

  Widget _button(BuildContext context) {
    final done = compact && anchor?.customizing == true;
    final expanded = anchor?.expanded ?? active;
    return IconButton(
      icon: Icon(
        done
            ? Symbols.check_rounded
            : axis == Axis.vertical
            ? (expanded ? AppIcons.chevronRight : AppIcons.chevronLeft)
            : expanded
            ? Symbols.expand_more_rounded
            : Symbols.expand_less_rounded,
        size: 20,
      ),
      tooltip: done
          ? context.l10n.common_done
          : expanded
          ? context.l10n.readerEditorUx_composerCollapseTools
          : context.l10n.readerEditorUx_composerExpandTools,
      style: composerToolButtonStyle(
        context,
        active: expanded || done,
        compact: compact,
      ),
      onPressed: done ? anchor?.toggleCustomizing : onPressed,
    );
  }

  @override
  Widget build(BuildContext context) => anchor == null
      ? _button(context)
      : AnimatedBuilder(
          animation: anchor!,
          builder: (context, _) => _button(context),
        );
}

/// 展开时复用底栏原有工具槽：在紧凑工具行与「自定义 / 搜索」控制行之间平滑切换。
class ComposerCompactTools extends StatelessWidget {
  const ComposerCompactTools({
    super.key,
    required this.anchor,
    required this.child,
    this.onResetPinned,
    this.enableSearch = true,
  });

  final ComposerToolsAnchor? anchor;
  final Widget child;
  final VoidCallback? onResetPinned;
  final bool enableSearch;

  @override
  Widget build(BuildContext context) {
    final controller = anchor;
    if (controller == null) return child;
    return AnimatedBuilder(
      animation: controller,
      child: child,
      builder: (context, child) => AnimatedBuilder(
        animation: controller.animation ?? const AlwaysStoppedAnimation(0.0),
        builder: (context, _) => Stack(
          fit: StackFit.passthrough,
          children: [
            IgnorePointer(
              ignoring: controller.presenting,
              child: ExcludeFocus(
                excluding: controller.presenting,
                child: Opacity(
                  key: const ValueKey('composer-compact-visibility'),
                  opacity:
                      1 -
                      const Interval(
                        0,
                        .32,
                        curve: Curves.easeOut,
                      ).transform(controller.animation?.value ?? 0),
                  child: child,
                ),
              ),
            ),
            if (controller.presenting)
              Positioned.fill(
                child: AnimatedBuilder(
                  animation:
                      controller.animation ??
                      const AlwaysStoppedAnimation(1.0),
                  builder: (context, inner) {
                    final opacity = const Interval(
                      .8,
                      1,
                      curve: Curves.easeInCubic,
                    ).transform(controller.animation?.value ?? 1);
                    final interactive = controller.expanded && opacity == 1;
                    return IgnorePointer(
                      ignoring: !interactive,
                      child: ExcludeFocus(
                        excluding: !interactive,
                        child: Opacity(
                          key: const ValueKey('composer-customize-visibility'),
                          opacity: opacity,
                          child: inner,
                        ),
                      ),
                    );
                  },
                  child: controller.searching
                      ? _InlineToolsSearchField(anchor: controller)
                      : Row(
                          children: [
                            TextButton.icon(
                              onPressed: controller.toggleCustomizing,
                              style: TextButton.styleFrom(
                                minimumSize: const Size(0, 34),
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 10,
                                ),
                                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                              ),
                              icon: Icon(
                                controller.customizing
                                    ? Symbols.check_rounded
                                    : Symbols.edit_rounded,
                                size: 16,
                              ),
                              label: Text(
                                controller.customizing
                                    ? context.l10n.common_done
                                    : context.l10n.common_custom,
                              ),
                            ),
                            if (controller.customizing &&
                                onResetPinned != null)
                              TextButton(
                                onPressed: onResetPinned,
                                style: TextButton.styleFrom(
                                  minimumSize: const Size(0, 34),
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 8,
                                  ),
                                  tapTargetSize:
                                      MaterialTapTargetSize.shrinkWrap,
                                ),
                                child: Text(context.l10n.common_reset),
                              ),
                            const Spacer(),
                            if (!controller.customizing && enableSearch)
                              IconButton(
                                key: const ValueKey(
                                  'composer-tools-quick-search',
                                ),
                                tooltip: context
                                    .l10n
                                    .readerEditorUx_composerSearchTools,
                                onPressed: () => controller.setSearching(true),
                                icon: const Icon(
                                  Symbols.search_rounded,
                                  size: 19,
                                ),
                              ),
                          ],
                        ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _InlineToolsSearchField extends StatefulWidget {
  const _InlineToolsSearchField({required this.anchor});

  final ComposerToolsAnchor anchor;

  @override
  State<_InlineToolsSearchField> createState() =>
      _InlineToolsSearchFieldState();
}

class _InlineToolsSearchFieldState extends State<_InlineToolsSearchField> {
  late final TextEditingController _controller = TextEditingController(
    text: widget.anchor.searchQuery,
  );
  final FocusNode _focusNode = FocusNode();

  @override
  void initState() {
    super.initState();
    widget.anchor._attachSearchFocus(_focusNode);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _focusNode.requestFocus();
      SystemChannels.textInput.invokeMethod<void>('TextInput.show');
    });
  }

  @override
  void didUpdateWidget(covariant _InlineToolsSearchField oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.anchor != widget.anchor) {
      oldWidget.anchor._detachSearchFocus(_focusNode);
      widget.anchor._attachSearchFocus(_focusNode);
    }
  }

  @override
  void dispose() {
    widget.anchor._detachSearchFocus(_focusNode);
    _focusNode.dispose();
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 3),
      child: DecoratedBox(
        decoration: ShapeDecoration(
          color: colors.surfaceContainerHighest.withValues(alpha: 0.48),
          shape: RoundedSuperellipseBorder(
            borderRadius: context.shapes.borderRadius(11),
          ),
        ),
        child: Row(
          children: [
            const SizedBox(width: 10),
            Icon(
              Symbols.search_rounded,
              size: 16,
              color: colors.onSurfaceVariant,
            ),
            const SizedBox(width: 6),
            Expanded(
              child: TextField(
                key: const ValueKey('composer-tools-inline-search'),
                controller: _controller,
                focusNode: _focusNode,
                autofocus: true,
                textAlignVertical: TextAlignVertical.center,
                style: theme.textTheme.bodySmall,
                decoration: InputDecoration(
                  hintText: context.l10n.readerEditorUx_composerSearchTools,
                  hintStyle: theme.textTheme.bodySmall?.copyWith(
                    color: colors.onSurfaceVariant,
                  ),
                  isDense: true,
                  filled: false,
                  contentPadding: const EdgeInsets.symmetric(vertical: 8),
                ).withoutBorder(),
                onChanged: widget.anchor.setSearchQuery,
              ),
            ),
            IconButton(
              tooltip: context.l10n.common_cancel,
              style: IconButton.styleFrom(
                minimumSize: const Size(32, 32),
                maximumSize: const Size(32, 32),
                padding: EdgeInsets.zero,
                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
              ),
              onPressed: () {
                _controller.clear();
                widget.anchor.setSearching(false);
                _focusNode.unfocus();
              },
              icon: Icon(
                Symbols.close_rounded,
                size: 16,
                color: colors.onSurfaceVariant,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// 顶部拉杆：支持上下拖拽或点击展开/收起工具网格。
class ComposerToolsHandle extends StatefulWidget {
  const ComposerToolsHandle({
    super.key,
    required this.label,
    required this.onActivate,
    this.expanded = false,
    this.onDragStart,
    this.onDragUpdate,
    this.onDragEnd,
    this.onDragCancel,
  });

  final String label;
  final VoidCallback onActivate;
  final bool expanded;
  final GestureDragStartCallback? onDragStart;
  final GestureDragUpdateCallback? onDragUpdate;
  final GestureDragEndCallback? onDragEnd;
  final VoidCallback? onDragCancel;

  static const height = 16.0;

  @override
  State<ComposerToolsHandle> createState() => _ComposerToolsHandleState();
}

class _ComposerToolsHandleState extends State<ComposerToolsHandle> {
  double _travel = 0;

  @override
  Widget build(BuildContext context) => Semantics(
    button: true,
    label: widget.label,
    onTap: widget.onActivate,
    child: GestureDetector(
      behavior: HitTestBehavior.opaque,
      onVerticalDragStart: (details) {
        _travel = 0;
        widget.onDragStart?.call(details);
      },
      onVerticalDragUpdate: (details) {
        _travel += details.delta.dy;
        widget.onDragUpdate?.call(details);
      },
      onVerticalDragCancel: widget.onDragCancel,
      onVerticalDragEnd: (details) {
        if (widget.onDragEnd != null) {
          widget.onDragEnd!(details);
          return;
        }
        final sign = widget.expanded ? 1 : -1;
        if (_travel * sign > 20 ||
            (details.primaryVelocity ?? 0) * sign > 240) {
          widget.onActivate();
        }
      },
      child: InkWell(
        onTap: widget.onActivate,
        customBorder: RoundedSuperellipseBorder(
          borderRadius: context.shapes.borderRadius(12),
        ),
        child: SizedBox(
          height: ComposerToolsHandle.height,
          width: double.infinity,
          child: Align(
            alignment: Alignment.topCenter,
            child: Padding(
              padding: const EdgeInsets.only(top: 5),
              child: Container(
                width: 28,
                height: 3,
                decoration: ShapeDecoration(
                  color: Theme.of(
                    context,
                  ).colorScheme.onSurfaceVariant.withValues(alpha: .35),
                  shape: RoundedSuperellipseBorder(
                    borderRadius: context.shapes.borderRadius(2),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    ),
  );
}

/// 工具属于浮岛的展开态，不推路由、不创建另一个表面。
Future<bool> showComposerTools(
  BuildContext context,
  List<ComposerToolAction> actions, {
  ComposerToolsAnchor? anchor,
  List<String> pinnedIds = const [],
}) async {
  if (anchor == null) return false;
  final release = ComposerChromeScope.maybeOf(context)?.hold();
  ComposerToolAction? picked;
  try {
    picked = await anchor.expand(actions, pinnedIds);
  } finally {
    release?.call();
  }
  if (!context.mounted || picked == null || !picked.enabled) return false;
  picked.run();
  return true;
}

/// 可展开自适应 3–6 列工具网格面板（支持分组、子菜单、关键词过滤与下拉收起）。
class ComposerExpandedTools extends StatefulWidget {
  const ComposerExpandedTools({
    super.key,
    required this.anchor,
    this.filterQuery = '',
    this.showBottomDivider = false,
    this.onCollapseStart,
    this.onCollapseUpdate,
    this.onCollapseEnd,
    this.onCollapseCancel,
  });

  final ComposerToolsAnchor anchor;
  final String filterQuery;
  final bool showBottomDivider;
  final GestureDragStartCallback? onCollapseStart;
  final double Function(double delta)? onCollapseUpdate;
  final ValueChanged<double>? onCollapseEnd;
  final VoidCallback? onCollapseCancel;

  @override
  State<ComposerExpandedTools> createState() => _ComposerExpandedToolsState();
}

class _ComposerExpandedToolsState extends State<ComposerExpandedTools> {
  final _scroll = ScrollController();
  bool _pulling = false;
  late final _physics = _ToolsPullPhysics(
    pulling: () => _pulling,
    updatePull: _updatePull,
    parent: const AlwaysScrollableScrollPhysics(),
  );

  late List<ComposerToolAction> _pinned = _computePinned();
  late bool _wasCustomizing = widget.anchor.customizing;
  late int _lastPinnedRevision = widget.anchor.pinnedRevision;
  ComposerToolAction? _parent;

  double _updatePull(double delta) {
    final remaining = widget.onCollapseUpdate!(delta);
    if (delta < 0 && remaining < -.01) {
      _pulling = false;
      widget.onCollapseEnd?.call(0);
      return remaining;
    }
    return 0;
  }

  void _cancelPull() {
    if (!_pulling) return;
    _pulling = false;
    widget.onCollapseCancel?.call();
  }

  bool _onScroll(ScrollNotification notification) {
    if (widget.onCollapseUpdate == null || notification.depth != 0) {
      return false;
    }
    if (notification is OverscrollNotification &&
        notification.dragDetails != null &&
        notification.overscroll < 0 &&
        notification.metrics.pixels <=
            notification.metrics.minScrollExtent + .5 &&
        !_pulling) {
      final details = notification.dragDetails!;
      _pulling = true;
      widget.onCollapseStart?.call(
        DragStartDetails(
          sourceTimeStamp: details.sourceTimeStamp,
          globalPosition: details.globalPosition,
          localPosition: details.localPosition,
        ),
      );
      _updatePull(-notification.overscroll);
    } else if (notification is ScrollEndNotification && _pulling) {
      final details = notification.dragDetails;
      if (details == null) {
        _cancelPull();
      } else {
        _pulling = false;
        widget.onCollapseEnd?.call(
          details.primaryVelocity ?? details.velocity.pixelsPerSecond.dy,
        );
      }
    }
    return false;
  }

  List<ComposerToolAction> _computePinned() => <ComposerToolAction>[
    for (final id in widget.anchor.pinnedIds)
      ...widget.anchor.actions.where(
        (a) => a.keyId == id && a.isPinned?.call() == true,
      ),
    ...widget.anchor.actions.where(
      (a) =>
          a.isPinned?.call() == true &&
          !widget.anchor.pinnedIds.contains(a.keyId),
    ),
  ];

  @override
  void initState() {
    super.initState();
    widget.anchor.addListener(_refresh);
  }

  void _refresh() {
    if (!mounted) return;
    final finishedCustomizing = _wasCustomizing && !widget.anchor.customizing;
    final resetTriggered = _lastPinnedRevision != widget.anchor.pinnedRevision;
    _wasCustomizing = widget.anchor.customizing;
    _lastPinnedRevision = widget.anchor.pinnedRevision;
    setState(() {
      if (finishedCustomizing || resetTriggered) {
        _pinned = _computePinned();
      }
    });
  }

  @override
  void dispose() {
    widget.anchor.removeListener(_refresh);
    _scroll.dispose();
    super.dispose();
  }

  void _choose(ComposerToolAction action) {
    if (widget.anchor.customizing) {
      if (action.togglePinned != null) setState(action.togglePinned!);
    } else if (action.children.isNotEmpty) {
      setState(() => _parent = action);
      if (_scroll.hasClients) _scroll.jumpTo(0);
    } else if (action.enabled) {
      widget.anchor.collapse(action);
    }
  }

  Widget _cell(ComposerToolAction action) {
    final canPin = action.togglePinned != null;
    final targetKey = widget.anchor.targets.putIfAbsent(
      action.keyId,
      GlobalKey.new,
    );
    final icon = ComposerToolGlyph(key: targetKey, icon: action.icon);
    return Semantics(
      button: true,
      label: action.label,
      toggled: widget.anchor.customizing && canPin
          ? action.isPinned?.call() == true
          : null,
      child: Opacity(
        opacity: (widget.anchor.customizing ? canPin : action.enabled)
            ? 1
            : .38,
        child: ToolCell(
          key: ValueKey('composer-tool-${action.keyId}'),
          onLongPress: canPin && !widget.anchor.customizing
              ? widget.anchor.toggleCustomizing
              : null,
          icon: icon,
          label: action.label,
          pinned: widget.anchor.customizing
              ? action.isPinned?.call() == true
              : action.active,
          showPinBadge: widget.anchor.customizing && canPin,
          onTap: (widget.anchor.customizing ? canPin : action.enabled)
              ? () => _choose(action)
              : null,
        ),
      ),
    );
  }

  List<ComposerToolAction> _filteredActions(String query) {
    final normalized = query.trim().toLowerCase();
    if (normalized.isEmpty) return const [];
    final tokens = normalized.split(RegExp(r'\s+'));
    List<ComposerToolAction> flatten(List<ComposerToolAction> items) => [
      for (final item in items)
        if (item.children.isEmpty) item else ...flatten(item.children),
    ];
    final pool = widget.anchor.customizing
        ? widget.anchor.actions
        : flatten(widget.anchor.actions);
    return pool.where((action) {
      final text =
          '${(action.quickLabel ?? action.label).toLowerCase()} ${action.label.toLowerCase()} ${action.searchText.toLowerCase()}';
      return tokens.every(text.contains);
    }).toList();
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, bounds) {
      final scaler = MediaQuery.textScalerOf(context);
      final columns = (bounds.maxWidth / math.max(71.0, scaler.scale(48) + 23))
          .floor()
          .clamp(3, 6);
      const gridInset = 4.0;
      final columnWidth = (bounds.maxWidth - gridInset * 2) / columns;
      final headingInset =
          gridInset +
          math.max(0.0, (columnWidth - ToolCellBody.iconExtent) / 2);
      final gridDelegate = SliverGridDelegateWithFixedCrossAxisCount(
        crossAxisCount: columns,
        mainAxisExtent: math.max(77, scaler.scale(11.5) * 2.35 + 50),
        mainAxisSpacing: 4,
      );
      Widget grid(List<ComposerToolAction> actions) => SliverPadding(
        padding: const EdgeInsets.symmetric(horizontal: gridInset),
        sliver: SliverGrid(
          gridDelegate: gridDelegate,
          delegate: SliverChildBuilderDelegate(
            (_, index) => _cell(actions[index]),
            childCount: actions.length,
          ),
        ),
      );
      final query =
          (widget.filterQuery.isNotEmpty
                  ? widget.filterQuery
                  : widget.anchor.searchQuery)
              .trim();
      final filtering = query.isNotEmpty;
      final filtered = filtering
          ? _filteredActions(query)
          : const <ComposerToolAction>[];
      final nested = !filtering && _parent != null && !widget.anchor.customizing;
      final groups = {
        for (final group in ComposerToolGroup.values)
          group: widget.anchor.actions
              .where((a) => a.group == group && !_pinned.contains(a))
              .toList(),
      };
      final theme = Theme.of(context);
      return Column(
        key: const ValueKey('composer-tools-panel'),
        children: [
          if (nested) ...[
            Padding(
              padding: const EdgeInsets.fromLTRB(4, 2, 12, 2),
              child: Row(
                children: [
                  BackButton(onPressed: () => setState(() => _parent = null)),
                  Expanded(
                    child: Text(
                      _parent!.label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.titleSmall,
                    ),
                  ),
                  Text(
                    '${_parent!.children.length}',
                    style: theme.textTheme.labelMedium?.copyWith(
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                  ),
                ],
              ),
            ),
            Divider(
              height: 1,
              indent: 12,
              endIndent: 12,
              color: theme.colorScheme.outlineVariant.withValues(alpha: 0.35),
            ),
          ],
          Expanded(
            child: ClipRect(
              child: Listener(
                onPointerCancel: (_) => _cancelPull(),
                child: NotificationListener<ScrollNotification>(
                  onNotification: _onScroll,
                  child: NotificationListener<OverscrollIndicatorNotification>(
                    onNotification: (notification) {
                      if (widget.onCollapseUpdate != null &&
                          notification.leading) {
                        notification.disallowIndicator();
                      }
                      return false;
                    },
                    child: _VerticalFadeEdge(
                      child: CustomScrollView(
                        controller: _scroll,
                        physics: widget.onCollapseUpdate == null
                            ? null
                            : _physics,
                        slivers: [
                          const SliverToBoxAdapter(child: SizedBox(height: 8)),
                          if (filtering)
                            if (filtered.isEmpty)
                              SliverFillRemaining(
                                hasScrollBody: false,
                                child: Center(
                                  child: Text(
                                    context
                                        .l10n
                                        .readerEditorUx_composerNoToolsFound,
                                    style: theme.textTheme.bodyMedium?.copyWith(
                                      color: theme.colorScheme.onSurfaceVariant,
                                    ),
                                  ),
                                ),
                              )
                            else
                              grid(filtered)
                          else if (nested)
                            grid(_parent!.children)
                          else ...[
                            if (_pinned.isNotEmpty) grid(_pinned),
                            for (final entry in groups.entries)
                              if (entry.value.isNotEmpty) ...[
                                SliverToBoxAdapter(
                                  child: Padding(
                                    padding: EdgeInsets.fromLTRB(
                                      headingInset,
                                      10,
                                      headingInset,
                                      4,
                                    ),
                                    child: Semantics(
                                      headingLevel: 2,
                                      child: Text(
                                        entry.key.labelOf(context),
                                        key: ValueKey(
                                          'composer-tools-group-${entry.key.name}',
                                        ),
                                        style: theme.textTheme.labelMedium
                                            ?.copyWith(
                                              color: theme
                                                  .colorScheme
                                                  .onSurfaceVariant,
                                            ),
                                      ),
                                    ),
                                  ),
                                ),
                                grid(entry.value),
                              ],
                          ],
                          const SliverToBoxAdapter(child: SizedBox(height: 10)),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
          if (widget.showBottomDivider)
            Divider(
              height: 1,
              thickness: 0.6,
              indent: 10,
              endIndent: 10,
              color: theme.colorScheme.outlineVariant.withValues(alpha: 0.32),
            ),
        ],
      );
    },
  );
}

class _ToolsPullPhysics extends ClampingScrollPhysics {
  const _ToolsPullPhysics({
    required this.pulling,
    required this.updatePull,
    super.parent,
  });

  final bool Function() pulling;
  final double Function(double) updatePull;

  @override
  _ToolsPullPhysics applyTo(ScrollPhysics? ancestor) => _ToolsPullPhysics(
    pulling: pulling,
    updatePull: updatePull,
    parent: buildParent(ancestor),
  );

  @override
  double applyPhysicsToUserOffset(ScrollMetrics position, double offset) =>
      pulling()
      ? updatePull(offset)
      : super.applyPhysicsToUserOffset(position, offset);

  @override
  Simulation? createBallisticSimulation(
    ScrollMetrics position,
    double velocity,
  ) => pulling() ? null : super.createBallisticSimulation(position, velocity);
}

class _VerticalFadeEdge extends StatelessWidget {
  const _VerticalFadeEdge({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    return ShaderMask(
      blendMode: BlendMode.dstIn,
      shaderCallback: (bounds) {
        final fade = bounds.height > 0
            ? (10.0 / bounds.height).clamp(0.0, 0.15)
            : 0.0;
        return LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: const [
            Colors.transparent,
            Colors.white,
            Colors.white,
            Colors.transparent,
          ],
          stops: [0.0, fade, 1.0 - fade, 1.0],
        ).createShader(bounds);
      },
      child: child,
    );
  }
}
