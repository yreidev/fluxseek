import 'package:app_icons/app_icons.dart';
import 'package:common_ui/common_ui.dart';
import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:flutter/physics.dart' show SpringDescription, SpringSimulation;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:m3e_ui/m3e_ui.dart';
import 'package:material_ui/material_ui.dart';

import '../../l10n/s.dart';
import '../../models/category.dart';
import '../../pages/category_topics_page.dart';
import '../../pages/tag_topics_page.dart';
import '../../providers/pinned_categories_provider.dart';
import '../../services/app_cache_manager.dart';
import '../../theme/theme_style.dart';
import '../../utils/font_awesome_helper.dart';
import '../../utils/tag_icon_list.dart';
import '../../utils/url_helper.dart';
import '../common/category_tags_line.dart';
import 'category_tab_manager_sheet.dart' show PinnedCategoryEditPage;

/// 首页运动系统统一弹簧（临界阻尼，settle ~250ms）。
const M3eSpring kDrawerMotionSpring = M3eSpring(
  dampingRatio: 1.0,
  stiffness: 500.0,
);
final SpringDescription _kDrawerSpring = kDrawerMotionSpring.description;

/// 分类侧栏的全局开关与跟手拖拽入口。
///
/// 首页 `DirectionalTabBarView` 首缘 overscroll 桥逐帧调用 [dragBy]/[settle]
/// 实现整块区域右滑跟手拖出。
class CategoryDrawerHost {
  CategoryDrawerHost._();

  static final GlobalKey<ControlledCategoryDrawerState> drawerKey =
      GlobalKey<ControlledCategoryDrawerState>();

  static ControlledCategoryDrawerState? _activeState;

  static ControlledCategoryDrawerState? get _target =>
      drawerKey.currentState ?? _activeState;

  static bool get isOpen => _target?.isOpen ?? false;

  static void open() => _target?.open();

  static void close() => _target?.close();

  /// 跟手拖拽：水平位移增量（px，向右为正）
  static void dragBy(double dx) => _target?.dragBy(dx);

  /// 松手收尾：按速度/位置就近开或关
  static void settle(double velocityDx) => _target?.settle(velocityDx);
}

/// 受控分类抽屉控制器（兼容保留，同时可配合 [CategoryDrawerHost] 使用）。
class ControlledCategoryDrawerController extends ChangeNotifier {
  double _progress = 0.0;
  bool _isOpen = false;

  double get progress => _progress;
  bool get isOpen => _isOpen;

  void open() {
    if (_isOpen && _progress == 1.0) return;
    _isOpen = true;
    _progress = 1.0;
    notifyListeners();
  }

  void close() {
    if (!_isOpen && _progress == 0.0) return;
    _isOpen = false;
    _progress = 0.0;
    notifyListeners();
  }

  void toggle() => _isOpen ? close() : open();

  void setDragProgress(double value) {
    final clamped = value.clamp(0.0, 1.0);
    if ((clamped - _progress).abs() < 0.001) return;
    _progress = clamped;
    _isOpen = clamped >= 0.5;
    notifyListeners();
  }
}

/// 受控右滑分类/标签抽屉（弹簧跟手交互 + 分类/标签双页签）。
class ControlledCategoryDrawer extends StatefulWidget {
  const ControlledCategoryDrawer({
    super.key,
    this.controller,
    this.child,
    required this.categories,
    this.selectedCategoryId,
    this.selectedTags = const [],
    this.quickTags = const [],
    required this.onSelectCategory,
    this.onToggleTag,
    this.onClearTags,
    this.onManageCategories,
    this.drawerWidth = 304.0,
    this.enableEdgeSwipe = true,
  });

  final ControlledCategoryDrawerController? controller;
  final Widget? child;
  final List<Category> categories;
  final int? selectedCategoryId;
  final List<String> selectedTags;
  final List<String> quickTags;
  final ValueChanged<int?> onSelectCategory;
  final ValueChanged<String>? onToggleTag;
  final VoidCallback? onClearTags;
  final VoidCallback? onManageCategories;
  final double drawerWidth;
  final bool enableEdgeSwipe;

  static const double minFlingVelocity = 365.0;

  @override
  State<ControlledCategoryDrawer> createState() =>
      ControlledCategoryDrawerState();
}

class ControlledCategoryDrawerState extends State<ControlledCategoryDrawer>
    with SingleTickerProviderStateMixin {
  late final AnimationController _anim = AnimationController.unbounded(
    vsync: this,
    value: widget.controller?.progress ?? 0.0,
  )..addListener(_syncHistory);

  final _acceptsInput = ValueNotifier(false);
  int _motionGeneration = 0;
  bool _panelDragging = false;
  bool _draggingFromController = false;

  LocalHistoryEntry? _history;
  bool _removingHistory = false;

  bool get isOpen => _anim.value > 0.001;

  @override
  void initState() {
    super.initState();
    CategoryDrawerHost._activeState = this;
    widget.controller?.addListener(_onControllerChanged);
  }

  @override
  void didUpdateWidget(covariant ControlledCategoryDrawer oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.controller != widget.controller) {
      oldWidget.controller?.removeListener(_onControllerChanged);
      widget.controller?.addListener(_onControllerChanged);
    }
  }

  void _onControllerChanged() {
    if (_draggingFromController) return;
    final ctrl = widget.controller;
    if (ctrl == null) return;
    final target = ctrl.isOpen ? 1.0 : 0.0;
    if ((_anim.value - target).abs() < 0.001) return;
    _springTo(target);
  }

  void open() {
    widget.controller?.open();
    _springTo(1.0);
  }

  void close() {
    widget.controller?.close();
    _springTo(0.0);
  }

  void dragBy(double dx) {
    final width = widget.drawerWidth;
    if (width <= 0) return;
    _motionGeneration++;
    _acceptsInput.value = true;
    _anim.stop();
    final next = (_anim.value + dx / width).clamp(0.0, 1.0);
    _anim.value = next;
    _draggingFromController = true;
    widget.controller?.setDragProgress(next);
    _draggingFromController = false;
  }

  void settle(double velocityDx) {
    final width = widget.drawerWidth;
    final v = width > 0 ? velocityDx / width : 0.0;
    final double target;
    if (velocityDx.abs() >= ControlledCategoryDrawer.minFlingVelocity) {
      target = velocityDx > 0 ? 1.0 : 0.0;
    } else {
      target = _anim.value >= 0.45 ? 1.0 : 0.0;
    }
    _draggingFromController = true;
    if (target >= 0.5) {
      widget.controller?.open();
    } else {
      widget.controller?.close();
    }
    _draggingFromController = false;
    _springTo(target, velocity: v);
  }

  Future<void> _springTo(double target, {double velocity = 0}) async {
    final generation = ++_motionGeneration;
    _acceptsInput.value = target != 0;
    if (_anim.value == target && velocity == 0) {
      _anim.stop();
      return;
    }
    try {
      await _anim
          .animateWith(
            SpringSimulation(_kDrawerSpring, _anim.value, target, velocity),
          )
          .orCancel;
      if (!mounted || generation != _motionGeneration) return;
      _anim.value = target;
    } on TickerCanceled {
      // Newer drag/animation or disposal owns the position.
    }
  }

  void _syncHistory() {
    final visible = _anim.value > 0.001;
    if (visible && _history == null) {
      final route = ModalRoute.of(context);
      if (route != null) {
        _history = LocalHistoryEntry(
          onRemove: () {
            _history = null;
            if (!_removingHistory) close();
          },
        );
        route.addLocalHistoryEntry(_history!);
      }
    } else if (!visible && _history != null) {
      final entry = _history;
      _history = null;
      _removingHistory = true;
      entry?.remove();
      _removingHistory = false;
    }
  }

  @override
  void dispose() {
    if (identical(CategoryDrawerHost._activeState, this)) {
      CategoryDrawerHost._activeState = null;
    }
    widget.controller?.removeListener(_onControllerChanged);
    _removingHistory = true;
    _history?.remove();
    _motionGeneration++;
    _anim.dispose();
    _acceptsInput.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final panel = RepaintBoundary(
      child: _CategoryDrawerPanel(
        categories: widget.categories,
        selectedCategoryId: widget.selectedCategoryId,
        selectedTags: widget.selectedTags,
        quickTags: widget.quickTags,
        onSelectCategory: (id) {
          close();
          widget.onSelectCategory(id);
        },
        onToggleTag: widget.onToggleTag,
        onClearTags: widget.onClearTags,
        onManageCategories: widget.onManageCategories == null
            ? null
            : () {
                close();
                widget.onManageCategories!();
              },
        onRequestClose: close,
      ),
    );

    return Stack(
      children: [
        if (widget.child != null) widget.child!,
        if (widget.enableEdgeSwipe)
          Positioned(
            left: 0,
            top: 80,
            bottom: 0,
            width: 24,
            child: RawGestureDetector(
              behavior: HitTestBehavior.translucent,
              gestures: {
                DirectionalHorizontalDragGestureRecognizer:
                    GestureRecognizerFactoryWithHandlers<
                      DirectionalHorizontalDragGestureRecognizer
                    >(
                      () => DirectionalHorizontalDragGestureRecognizer(
                        debugOwner: this,
                      ),
                      (instance) {
                        instance
                          ..gestureSettings = MediaQuery.maybeGestureSettingsOf(
                            context,
                          )
                          ..startDirection = AxisDirection.right
                          ..onUpdate = (d) {
                            dragBy(d.primaryDelta ?? 0);
                          }
                          ..onEnd = (d) {
                            settle(d.velocity.pixelsPerSecond.dx);
                          }
                          ..onCancel = () {
                            settle(0);
                          };
                      },
                    ),
              },
            ),
          ),
        AnimatedBuilder(
          animation: _anim,
          child: SizedBox(width: widget.drawerWidth, child: panel),
          builder: (context, panelChild) {
            final v = _anim.value.clamp(0.0, 1.0);
            if (v <= 0.001) return const SizedBox.shrink();
            return InteractionGate(
              enabled: _acceptsInput,
              child: SizedBox.expand(
                child: Stack(
                  children: [
                    Positioned.fill(
                      child: GestureDetector(
                        behavior: HitTestBehavior.opaque,
                        onTap: close,
                        onHorizontalDragUpdate: (d) =>
                            dragBy(d.primaryDelta ?? 0),
                        onHorizontalDragEnd: (d) =>
                            settle(d.velocity.pixelsPerSecond.dx),
                        child: ColoredBox(
                          color: Colors.black.withValues(alpha: 0.54 * v),
                        ),
                      ),
                    ),
                    Align(
                      alignment: Alignment.centerLeft,
                      child: FractionalTranslation(
                        translation: Offset(v - 1.0, 0),
                        child: RawGestureDetector(
                          gestures: {
                            DirectionalHorizontalDragGestureRecognizer:
                                GestureRecognizerFactoryWithHandlers<
                                  DirectionalHorizontalDragGestureRecognizer
                                >(
                                  () =>
                                      DirectionalHorizontalDragGestureRecognizer(
                                        debugOwner: this,
                                      ),
                                  (instance) {
                                    instance
                                      ..gestureSettings =
                                          MediaQuery.maybeGestureSettingsOf(
                                            context,
                                          )
                                      ..startDirection = AxisDirection.left
                                      ..onStart = (_) {
                                        _panelDragging = true;
                                      }
                                      ..onUpdate = (d) {
                                        dragBy(d.primaryDelta ?? 0);
                                      }
                                      ..onEnd = (d) {
                                        _panelDragging = false;
                                        settle(d.velocity.pixelsPerSecond.dx);
                                      }
                                      ..onCancel = () {
                                        if (!_panelDragging) return;
                                        _panelDragging = false;
                                        settle(0);
                                      };
                                  },
                                ),
                          },
                          child: panelChild,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            );
          },
        ),
      ],
    );
  }
}

class _CategoryDrawerPanel extends ConsumerStatefulWidget {
  const _CategoryDrawerPanel({
    required this.categories,
    required this.selectedCategoryId,
    required this.selectedTags,
    required this.quickTags,
    required this.onSelectCategory,
    required this.onToggleTag,
    required this.onClearTags,
    required this.onManageCategories,
    required this.onRequestClose,
  });

  final List<Category> categories;
  final int? selectedCategoryId;
  final List<String> selectedTags;
  final List<String> quickTags;
  final ValueChanged<int?> onSelectCategory;
  final ValueChanged<String>? onToggleTag;
  final VoidCallback? onClearTags;
  final VoidCallback? onManageCategories;
  final VoidCallback onRequestClose;

  @override
  ConsumerState<_CategoryDrawerPanel> createState() =>
      _CategoryDrawerPanelState();
}

class _CategoryDrawerPanelState extends ConsumerState<_CategoryDrawerPanel> {
  final Set<int> _expandedIds = {};
  bool _showTags = false;
  final TextEditingController _tagQueryController = TextEditingController();
  String _tagQuery = '';
  final ValueNotifier<bool> _scrolledUnder = ValueNotifier(false);

  @override
  void dispose() {
    _tagQueryController.dispose();
    _scrolledUnder.dispose();
    super.dispose();
  }

  void _switchTab(bool showTags) {
    if (_showTags == showTags) return;
    if (!showTags) {
      FocusScope.of(context).unfocus();
    }
    setState(() => _showTags = showTags);
    _scrolledUnder.value = false;
  }

  void _closeAndPush(Widget page) {
    widget.onRequestClose();
    Navigator.of(context).push(InteractionPageRoute(builder: (_) => page));
  }

  Future<void> _showCategoryMenu(
    BuildContext rowContext,
    Category category, {
    required bool pinned,
  }) async {
    final box = rowContext.findRenderObject() as RenderBox?;
    final overlay =
        Overlay.of(rowContext).context.findRenderObject() as RenderBox?;
    if (box == null || overlay == null) return;
    final position = RelativeRect.fromRect(
      box.localToGlobal(Offset.zero, ancestor: overlay) & box.size,
      Offset.zero & overlay.size,
    );

    final action = await showSwipeDismissibleMenu<Symbol>(
      context: rowContext,
      position: position,
      shape: RoundedSuperellipseBorder(
        borderRadius: context.shapes.borderRadius(14),
      ),
      items: [
        PopupMenuItem(
          value: #togglePin,
          child: Row(
            children: [
              Icon(
                Symbols.star_rounded,
                size: 18,
                fill: pinned ? 1 : 0,
                color: pinned ? context.emphasis.selected : null,
              ),
              const SizedBox(width: 10),
              Text(
                pinned
                    ? S.current.localBookmark_unpin
                    : S.current.localBookmark_pin,
              ),
            ],
          ),
        ),
      ],
    );

    if (!mounted || action != #togglePin) return;
    final notifier = ref.read(pinnedCategoriesProvider.notifier);
    if (pinned) {
      notifier.remove(category.id);
    } else {
      notifier.add(category.id);
    }
  }

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final mediaPadding = MediaQuery.paddingOf(context);
    final topPadding = mediaPadding.top;
    final bottomPadding = mediaPadding.bottom;
    final pinnedIds = ref.watch(pinnedCategoriesProvider);

    return Drawer(
      backgroundColor: colorScheme.surface,
      shape: RoundedSuperellipseBorder(
        borderRadius: BorderRadius.horizontal(right: context.shapes.radius(24)),
      ),
      child: SafeArea(
        top: false,
        bottom: false,
        right: false,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: EdgeInsets.fromLTRB(16, topPadding + 10, 12, 8),
              child: Row(
                children: [
                  _DrawerTabSwitcher(
                    showTags: _showTags,
                    scrolledUnder: _scrolledUnder,
                    onChanged: _switchTab,
                  ),
                  const Spacer(),
                  if (!_showTags)
                    _DrawerFloatingSurface(
                      scrolledUnder: _scrolledUnder,
                      borderRadius: 9999,
                      child: IconButton(
                        icon: const Icon(Symbols.edit_rounded, size: 19),
                        tooltip: S.current.common_edit,
                        constraints: const BoxConstraints.tightFor(
                          width: 40,
                          height: 40,
                        ),
                        padding: EdgeInsets.zero,
                        style: IconButton.styleFrom(
                          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                        ),
                        onPressed: () =>
                            _closeAndPush(const PinnedCategoryEditPage()),
                      ),
                    ),
                ],
              ),
            ),
            Expanded(
              child: NotificationListener<ScrollNotification>(
                onNotification: (notification) {
                  if (notification.depth == 0 &&
                      notification.metrics.axis == Axis.vertical) {
                    final under = notification.metrics.extentBefore > 4.0;
                    if (_scrolledUnder.value != under) {
                      _scrolledUnder.value = under;
                    }
                  }
                  return false;
                },
                child: _showTags
                    ? _buildTagsTab(bottomPadding)
                    : _buildCategoriesList(pinnedIds, bottomPadding),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildCategoriesList(List<int> pinnedIds, double bottomPadding) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final categories = widget.categories;
    final categoryMap = {for (final c in categories) c.id: c};
    final pinned = pinnedIds
        .map((id) => categoryMap[id])
        .whereType<Category>()
        .toList();
    final pinnedSet = pinnedIds.toSet();

    final childrenOf = <int, List<Category>>{};
    final topLevel = <Category>[];
    for (final c in categories) {
      final parentId = c.parentCategoryId;
      if (parentId != null && categoryMap.containsKey(parentId)) {
        (childrenOf[parentId] ??= []).add(c);
      } else {
        topLevel.add(c);
      }
    }

    Widget rowFor(
      Category category, {
      required bool indent,
      List<Category> children = const [],
    }) {
      final expanded = _expandedIds.contains(category.id);
      final isPinned = pinnedSet.contains(category.id);
      final hasChildren = children.isNotEmpty;
      return _CategoryRow(
        category: category,
        pinned: isPinned,
        selected: widget.selectedCategoryId == category.id,
        indent: indent,
        expandState: hasChildren ? expanded : null,
        onTap: hasChildren
            ? () => setState(() {
                expanded
                    ? _expandedIds.remove(category.id)
                    : _expandedIds.add(category.id);
              })
            : () => _closeAndPush(CategoryTopicsPage(category: category)),
        onLongPress: (rowContext) =>
            _showCategoryMenu(rowContext, category, pinned: isPinned),
      );
    }

    return ListView(
      padding: EdgeInsets.fromLTRB(12, 4, 12, 24 + bottomPadding),
      children: [
        // 全部话题入口
        _AllTopicsRow(
          label: S.current.feedSocialUx_allCategories,
          parentColor: colorScheme.primary,
          selected: widget.selectedCategoryId == null,
          indent: false,
          onTap: () => widget.onSelectCategory(null),
        ),
        const SizedBox(height: 8),

        // 收藏区（点行切换首页对应分类 tab）
        if (pinned.isNotEmpty) ...[
          _SectionLabel(text: S.current.category_myCategories),
          for (final category in pinned)
            _CategoryRow(
              category: category,
              pinned: true,
              selected: widget.selectedCategoryId == category.id,
              indent: false,
              onTap: () => widget.onSelectCategory(category.id),
              onLongPress: (rowContext) =>
                  _showCategoryMenu(rowContext, category, pinned: true),
            ),
          const SizedBox(height: 12),
        ],

        // 全部分类区（父子分组）
        _SectionLabel(text: S.current.category_allCategories),
        for (final parent in topLevel) ...[
          rowFor(
            parent,
            indent: false,
            children: childrenOf[parent.id] ?? const [],
          ),
          if (_expandedIds.contains(parent.id)) ...[
            _AllTopicsRow(
              label: S.current.feedSocialUx_allCategories,
              parentColor: CategoryColorUtils.category(
                parent.color,
                theme,
                fallback: colorScheme.primary,
              ),
              indent: true,
              onTap: () => _closeAndPush(CategoryTopicsPage(category: parent)),
            ),
            for (final child in childrenOf[parent.id] ?? const [])
              rowFor(child, indent: true),
          ],
        ],
      ],
    );
  }

  Widget _buildTagsTab(double bottomPadding) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final query = _tagQuery.trim().toLowerCase();
    final allTags = widget.quickTags;
    final filtered = query.isEmpty
        ? allTags
        : allTags.where((t) => t.toLowerCase().contains(query)).toList();

    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 2, 12, 8),
          child: InputFieldShell(
            height: 40,
            radius: 20,
            surfaceBuilder: (border, child) => _DrawerFloatingSurface(
              scrolledUnder: _scrolledUnder,
              borderRadius: 20,
              inputBorder: border,
              child: child,
            ),
            child: TextField(
              controller: _tagQueryController,
              onChanged: (v) => setState(() => _tagQuery = v),
              style: const TextStyle(fontSize: 14),
              textAlignVertical: TextAlignVertical.center,
              decoration: InputDecoration(
                isDense: true,
                hintText: S.current.tag_searchHint,
                hintStyle: TextStyle(
                  fontSize: 14,
                  color: colorScheme.onSurfaceVariant.withValues(alpha: 0.7),
                ),
                prefixIcon: Icon(
                  Symbols.search_rounded,
                  size: 20,
                  color: colorScheme.onSurfaceVariant,
                ),
                suffixIcon: _tagQuery.isNotEmpty
                    ? IconButton(
                        icon: const Icon(Symbols.close_rounded, size: 18),
                        color: colorScheme.onSurfaceVariant,
                        visualDensity: VisualDensity.compact,
                        onPressed: () {
                          _tagQueryController.clear();
                          setState(() => _tagQuery = '');
                        },
                      )
                    : null,
                contentPadding: const EdgeInsets.only(right: 12),
              ),
            ),
          ),
        ),
        if (widget.selectedTags.isNotEmpty && widget.onClearTags != null)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 12, 6),
            child: Row(
              children: [
                Text(
                  S.current.search_selectedTags,
                  style: theme.textTheme.labelSmall?.copyWith(
                    color: colorScheme.onSurfaceVariant,
                  ),
                ),
                const Spacer(),
                TextButton(
                  onPressed: widget.onClearTags,
                  style: TextButton.styleFrom(
                    minimumSize: const Size(0, 26),
                    padding: const EdgeInsets.symmetric(horizontal: 8),
                    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  ),
                  child: Text(
                    S.current.feedSocialUx_clearTags,
                    style: theme.textTheme.labelSmall,
                  ),
                ),
              ],
            ),
          ),
        Expanded(
          child: filtered.isEmpty
              ? Center(
                  child: Text(
                    allTags.isEmpty
                        ? S.current.tag_noTags
                        : S.current.tag_noTagsFound,
                    style: TextStyle(color: colorScheme.onSurfaceVariant),
                  ),
                )
              : ListView.builder(
                  padding: EdgeInsets.fromLTRB(12, 2, 12, 24 + bottomPadding),
                  itemCount: filtered.length,
                  itemBuilder: (context, index) {
                    final tag = filtered[index];
                    final isSelected = widget.selectedTags.contains(tag);
                    final tagInfo = TagIconList.get(tag);
                    final accent = tagInfo == null
                        ? colorScheme.primary
                        : CategoryColorUtils.themed(tagInfo.color, theme);
                    return Padding(
                      padding: const EdgeInsets.only(bottom: 2),
                      child: Material(
                        color: isSelected
                            ? colorScheme.secondaryContainer.withValues(
                                alpha: 0.5,
                              )
                            : Colors.transparent,
                        shape: RoundedSuperellipseBorder(
                          borderRadius: context.shapes.borderRadius(14),
                        ),
                        clipBehavior: Clip.antiAlias,
                        child: InkWell(
                          onTap: () =>
                              _closeAndPush(TagTopicsPage(tagName: tag)),
                          onLongPress: widget.onToggleTag != null
                              ? () => widget.onToggleTag!(tag)
                              : null,
                          child: Padding(
                            padding: const EdgeInsets.symmetric(horizontal: 10),
                            child: SizedBox(
                              height: 48,
                              child: Row(
                                children: [
                                  Container(
                                    width: 32,
                                    height: 32,
                                    decoration: ShapeDecoration(
                                      color: accent.withValues(alpha: 0.14),
                                      shape: RoundedSuperellipseBorder(
                                        borderRadius: context.shapes
                                            .borderRadius(9),
                                      ),
                                    ),
                                    child: Center(
                                      child: tagInfo != null
                                          ? Icon(
                                              tagInfo.icon,
                                              size: 15,
                                              color: accent,
                                            )
                                          : Icon(
                                              Symbols.tag_rounded,
                                              size: 17,
                                              color: accent,
                                            ),
                                    ),
                                  ),
                                  const SizedBox(width: 12),
                                  Expanded(
                                    child: Text(
                                      tag,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: TextStyle(
                                        fontSize: 14.5,
                                        fontWeight: isSelected
                                            ? FontWeight.w600
                                            : FontWeight.w400,
                                        color: colorScheme.onSurface,
                                      ),
                                    ),
                                  ),
                                  if (widget.onToggleTag != null)
                                    IconButton(
                                      icon: Icon(
                                        isSelected
                                            ? Symbols.check_circle_rounded
                                            : Symbols.filter_alt_rounded,
                                        size: 18,
                                        fill: isSelected ? 1 : 0,
                                        color: isSelected
                                            ? context.emphasis.selected
                                            : colorScheme.onSurfaceVariant,
                                      ),
                                      visualDensity: VisualDensity.compact,
                                      onPressed: () => widget.onToggleTag!(tag),
                                    ),
                                ],
                              ),
                            ),
                          ),
                        ),
                      ),
                    );
                  },
                ),
        ),
      ],
    );
  }
}

class _SectionLabel extends StatelessWidget {
  const _SectionLabel({required this.text});
  final String text;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.fromLTRB(8, 4, 8, 6),
      child: Text(
        text,
        style: TextStyle(
          fontSize: 12,
          fontWeight: FontWeight.w600,
          letterSpacing: 0.3,
          color: colorScheme.onSurfaceVariant,
        ),
      ),
    );
  }
}

class _CategoryRow extends StatelessWidget {
  const _CategoryRow({
    required this.category,
    required this.pinned,
    required this.selected,
    required this.indent,
    required this.onTap,
    required this.onLongPress,
    this.expandState,
  });

  final Category category;
  final bool pinned;
  final bool selected;
  final bool indent;
  final VoidCallback onTap;
  final void Function(BuildContext rowContext) onLongPress;
  final bool? expandState;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final categoryColor = CategoryColorUtils.category(
      category.color,
      theme,
      fallback: colorScheme.primary,
    );
    final expanded = expandState;

    return Padding(
      padding: EdgeInsets.only(left: indent ? 20 : 0, bottom: 2),
      child: Material(
        color: selected
            ? colorScheme.secondaryContainer.withValues(alpha: 0.55)
            : Colors.transparent,
        shape: RoundedSuperellipseBorder(
          borderRadius: context.shapes.borderRadius(14),
        ),
        clipBehavior: Clip.antiAlias,
        child: Builder(
          builder: (rowContext) => InkWell(
            onTap: onTap,
            onLongPress: () => onLongPress(rowContext),
            onSecondaryTap: () => onLongPress(rowContext),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 10),
              child: SizedBox(
                height: 48,
                child: Row(
                  children: [
                    _CategoryIconBlock(
                      category: category,
                      color: categoryColor,
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Text(
                        category.name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 14.5,
                          fontWeight: selected || pinned
                              ? FontWeight.w500
                              : FontWeight.w400,
                          color: selected
                              ? colorScheme.onSecondaryContainer
                              : colorScheme.onSurface,
                        ),
                      ),
                    ),
                    if (pinned)
                      Icon(
                        Symbols.star_rounded,
                        size: 16,
                        fill: 1,
                        color: context.emphasis.selected.withValues(
                          alpha: 0.75,
                        ),
                      ),
                    if (expanded != null) ...[
                      const SizedBox(width: 4),
                      AnimatedRotation(
                        turns: expanded ? 0.5 : 0,
                        duration: const Duration(milliseconds: 180),
                        child: Icon(
                          Symbols.keyboard_arrow_down_rounded,
                          size: 20,
                          color: colorScheme.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _CategoryIconBlock extends StatelessWidget {
  const _CategoryIconBlock({required this.category, required this.color});

  final Category category;
  final Color color;

  @override
  Widget build(BuildContext context) {
    final faIcon = FontAwesomeHelper.getIcon(category.icon);
    final logoUrl = category.uploadedLogo;

    Widget content;
    if (faIcon != null) {
      content = Icon(faIcon, size: 15, color: color);
    } else if (logoUrl != null && logoUrl.isNotEmpty) {
      content = Image(
        image: appImageProvider(UrlHelper.resolveUrlWithCdn(logoUrl)),
        width: 18,
        height: 18,
        fit: BoxFit.contain,
        errorBuilder: (_, _, _) => _dot(color),
      );
    } else {
      content = _dot(color);
    }

    return SizedBox(
      width: 32,
      height: 32,
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          Container(
            width: 32,
            height: 32,
            decoration: ShapeDecoration(
              color: color.withValues(alpha: 0.14),
              shape: RoundedSuperellipseBorder(
                borderRadius: context.shapes.borderRadius(9),
              ),
            ),
            child: Center(child: content),
          ),
          if (category.readRestricted)
            Positioned(
              right: -2,
              bottom: -2,
              child: Container(
                width: 14,
                height: 14,
                decoration: BoxDecoration(
                  color: Theme.of(context).colorScheme.surface,
                  shape: BoxShape.circle,
                ),
                child: Icon(Symbols.lock_rounded, size: 9, color: color),
              ),
            ),
        ],
      ),
    );
  }

  Widget _dot(Color color) {
    return Container(
      width: 10,
      height: 10,
      decoration: BoxDecoration(color: color, shape: BoxShape.circle),
    );
  }
}

class _AllTopicsRow extends StatelessWidget {
  const _AllTopicsRow({
    required this.label,
    required this.parentColor,
    required this.onTap,
    this.selected = false,
    this.indent = true,
  });

  final String label;
  final Color parentColor;
  final VoidCallback onTap;
  final bool selected;
  final bool indent;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    return Padding(
      padding: EdgeInsets.only(left: indent ? 20 : 0, bottom: 2),
      child: Material(
        color: selected
            ? colorScheme.secondaryContainer.withValues(alpha: 0.55)
            : Colors.transparent,
        shape: RoundedSuperellipseBorder(
          borderRadius: context.shapes.borderRadius(14),
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 10),
            child: SizedBox(
              height: 48,
              child: Row(
                children: [
                  Container(
                    width: 32,
                    height: 32,
                    decoration: ShapeDecoration(
                      color: parentColor.withValues(alpha: 0.14),
                      shape: RoundedSuperellipseBorder(
                        borderRadius: context.shapes.borderRadius(9),
                      ),
                    ),
                    child: Center(
                      child: Icon(
                        Symbols.clear_all_rounded,
                        size: 18,
                        color: parentColor,
                      ),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Text(
                      label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 14.5,
                        fontWeight: selected
                            ? FontWeight.w500
                            : FontWeight.w400,
                        color: selected
                            ? colorScheme.onSecondaryContainer
                            : colorScheme.onSurface,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _DrawerTabSwitcher extends StatelessWidget {
  const _DrawerTabSwitcher({
    required this.showTags,
    required this.scrolledUnder,
    required this.onChanged,
  });

  final bool showTags;
  final ValueListenable<bool> scrolledUnder;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;

    Widget segment(String label, bool selected, VoidCallback onTap) {
      return GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 220),
          curve: Curves.easeOut,
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 7),
          decoration: ShapeDecoration(
            color: selected ? colorScheme.secondaryContainer : null,
            shape: RoundedSuperellipseBorder(
              borderRadius: context.shapes.borderRadius(20),
            ),
          ),
          child: AnimatedDefaultTextStyle(
            duration: const Duration(milliseconds: 220),
            curve: Curves.easeOut,
            style: TextStyle(
              fontSize: 14,
              fontWeight: selected ? FontWeight.w600 : FontWeight.w400,
              color: selected
                  ? colorScheme.onSecondaryContainer
                  : colorScheme.onSurfaceVariant,
            ),
            child: Text(label),
          ),
        ),
      );
    }

    return _DrawerFloatingSurface(
      scrolledUnder: scrolledUnder,
      borderRadius: 23,
      child: Padding(
        padding: const EdgeInsets.all(3),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            segment(
              S.current.search_category,
              !showTags,
              () => onChanged(false),
            ),
            segment(S.current.search_tags, showTags, () => onChanged(true)),
          ],
        ),
      ),
    );
  }
}

class _DrawerFloatingSurface extends StatelessWidget {
  const _DrawerFloatingSurface({
    required this.scrolledUnder,
    required this.borderRadius,
    required this.child,
    this.inputBorder,
  });

  final ValueListenable<bool> scrolledUnder;
  final double borderRadius;
  final InputBorder? inputBorder;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final animate =
        !(MediaQuery.disableAnimationsOf(context) ||
            MediaQuery.reduceMotionOf(context));
    return ValueListenableBuilder<bool>(
      valueListenable: scrolledUnder,
      builder: (context, under, _) => TweenAnimationBuilder<double>(
        tween: Tween(end: under ? 1.0 : 0.0),
        duration: animate ? const Duration(milliseconds: 180) : Duration.zero,
        curve: Curves.easeOutCubic,
        builder: (context, t, child) {
          final colors = Theme.of(context).colorScheme;
          final shadows = context.themeStyle.shadows;
          final border = inputBorder;
          final outline = RoundedSuperellipseBorder(
            borderRadius: context.shapes.borderRadius(borderRadius),
            side: shadows || border != null
                ? BorderSide.none
                : BorderSide(color: colors.outlineVariant.withValues(alpha: t)),
          );
          return Material(
            color: colors.surfaceContainerHigh,
            shape: border == null
                ? outline
                : InputFieldShell.borderShape(outline, border),
            clipBehavior: Clip.antiAlias,
            elevation: shadows ? 2.0 * t : 0,
            shadowColor: Colors.black26,
            animationDuration: Duration.zero,
            child: child,
          );
        },
        child: child,
      ),
    );
  }
}
