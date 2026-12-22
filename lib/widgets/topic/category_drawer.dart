import 'dart:ui';

import 'package:flutter/gestures.dart';
import 'package:material_ui/material_ui.dart';

import '../../l10n/s.dart';
import '../../models/category.dart';
import '../../utils/font_awesome_helper.dart';

/// 受控分类抽屉控制器。
class ControlledCategoryDrawerController extends ChangeNotifier {
  double _progress = 0.0;
  bool _isOpen = false;

  /// 当前展开进度：0.0 = 收起，1.0 = 完全展开。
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

  void toggle() {
    if (_isOpen) {
      close();
    } else {
      open();
    }
  }

  void setDragProgress(double value) {
    final clamped = value.clamp(0.0, 1.0);
    if ((clamped - _progress).abs() < 0.001) return;
    _progress = clamped;
    _isOpen = clamped >= 0.5;
    notifyListeners();
  }
}

/// 纯 Dart 方向锁定横向拖拽识别器（22dp 阈值 & 2.5x 横纵比）。
///
/// 注：集成阶段可统一替换为 `lib/utils/directional_horizontal_drag.dart`
/// 中的 `DirectionalHorizontalDragGestureRecognizer`。
class _CategoryEdgeHorizontalDragRecognizer
    extends HorizontalDragGestureRecognizer {
  _CategoryEdgeHorizontalDragRecognizer() : super();

  static const double slop = 22.0;
  static const double axisRatio = 2.5;

  final Map<int, Offset> _origins = {};

  @override
  void addAllowedPointer(PointerDownEvent event) {
    _origins[event.pointer] = event.position;
    super.addAllowedPointer(event);
  }

  @override
  void handleEvent(PointerEvent event) {
    if (event is PointerMoveEvent) {
      final origin = _origins[event.pointer];
      if (origin != null) {
        final dx = (event.position.dx - origin.dx).abs();
        final dy = (event.position.dy - origin.dy).abs();
        if (dx < slop && dy < slop) {
          return;
        }
        if (dy > 0 && dx <= dy * axisRatio) {
          resolve(GestureDisposition.rejected);
          _origins.remove(event.pointer);
          return;
        }
        if (dx >= slop && dx > dy * axisRatio) {
          _origins.remove(event.pointer);
        }
      }
    } else if (event is PointerUpEvent || event is PointerCancelEvent) {
      _origins.remove(event.pointer);
    }
    super.handleEvent(event);
  }
}

/// 受控右滑分类/标签抽屉（适配 NodeSeek 板块与常用标签）。
class ControlledCategoryDrawer extends StatefulWidget {
  const ControlledCategoryDrawer({
    super.key,
    required this.controller,
    required this.child,
    required this.categories,
    this.selectedCategoryId,
    this.selectedTags = const [],
    this.quickTags = const [],
    required this.onSelectCategory,
    this.onToggleTag,
    this.onClearTags,
    this.onManageCategories,
    this.drawerWidth = 296,
    this.enableEdgeSwipe = true,
  });

  final ControlledCategoryDrawerController controller;
  final Widget child;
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
      _ControlledCategoryDrawerState();
}

class _ControlledCategoryDrawerState extends State<ControlledCategoryDrawer>
    with SingleTickerProviderStateMixin {
  late final AnimationController _animController;
  bool _dragging = false;

  @override
  void initState() {
    super.initState();
    _animController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 260),
      value: widget.controller.progress,
    );
    widget.controller.addListener(_onControllerChanged);
  }

  @override
  void didUpdateWidget(covariant ControlledCategoryDrawer oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.controller != widget.controller) {
      oldWidget.controller.removeListener(_onControllerChanged);
      widget.controller.addListener(_onControllerChanged);
      _animController.value = widget.controller.progress;
    }
  }

  @override
  void dispose() {
    widget.controller.removeListener(_onControllerChanged);
    _animController.dispose();
    super.dispose();
  }

  void _onControllerChanged() {
    if (_dragging) return;
    final target = widget.controller.isOpen ? 1.0 : 0.0;
    if ((_animController.value - target).abs() < 0.001) return;
    _animController.animateTo(
      target,
      curve: target == 1.0 ? Curves.easeOutCubic : Curves.easeInCubic,
    );
  }

  void _onDragUpdate(DragUpdateDetails details) {
    final width = widget.drawerWidth;
    if (width <= 0) return;
    _dragging = true;
    final next = (_animController.value + details.delta.dx / width).clamp(
      0.0,
      1.0,
    );
    _animController.value = next;
    widget.controller.setDragProgress(next);
  }

  void _onDragEnd(DragEndDetails details) {
    _dragging = false;
    final velocity = details.primaryVelocity ?? 0.0;
    final shouldOpen =
        velocity > ControlledCategoryDrawer.minFlingVelocity ||
        (velocity >= -ControlledCategoryDrawer.minFlingVelocity &&
            _animController.value >= 0.42);
    if (shouldOpen) {
      widget.controller.open();
      _animController.animateTo(1.0, curve: Curves.easeOutCubic);
    } else {
      widget.controller.close();
      _animController.animateTo(0.0, curve: Curves.easeInCubic);
    }
  }

  void _closeDrawer() {
    widget.controller.close();
    _animController.animateTo(0.0, curve: Curves.easeInCubic);
  }

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: !widget.controller.isOpen,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && widget.controller.isOpen) {
          _closeDrawer();
        }
      },
      child: Stack(
        children: [
          widget.child,
          if (widget.enableEdgeSwipe)
            Positioned(
              left: 0,
              top: 80,
              bottom: 0,
              width: 24,
              child: RawGestureDetector(
                behavior: HitTestBehavior.translucent,
                gestures: {
                  _CategoryEdgeHorizontalDragRecognizer:
                      GestureRecognizerFactoryWithHandlers<
                        _CategoryEdgeHorizontalDragRecognizer
                      >(
                        () => _CategoryEdgeHorizontalDragRecognizer(),
                        (instance) {
                          instance.onUpdate = _onDragUpdate;
                          instance.onEnd = _onDragEnd;
                        },
                      ),
                },
              ),
            ),
          AnimatedBuilder(
            animation: _animController,
            builder: (context, _) {
              final progress = _animController.value;
              if (progress <= 0.001) return const SizedBox.shrink();

              final width = widget.drawerWidth;
              final slideX = lerpDouble(-width, 0.0, progress)!;

              return Stack(
                children: [
                  Positioned.fill(
                    child: GestureDetector(
                      onTap: _closeDrawer,
                      onHorizontalDragUpdate: _onDragUpdate,
                      onHorizontalDragEnd: _onDragEnd,
                      child: ColoredBox(
                        color: Colors.black.withValues(alpha: 0.36 * progress),
                      ),
                    ),
                  ),
                  Positioned(
                    left: 0,
                    top: 0,
                    bottom: 0,
                    width: width,
                    child: Transform.translate(
                      offset: Offset(slideX, 0),
                      child: GestureDetector(
                        onHorizontalDragUpdate: _onDragUpdate,
                        onHorizontalDragEnd: _onDragEnd,
                        child: _CategoryDrawerPanel(
                          categories: widget.categories,
                          selectedCategoryId: widget.selectedCategoryId,
                          selectedTags: widget.selectedTags,
                          quickTags: widget.quickTags,
                          onSelectCategory: (id) {
                            widget.onSelectCategory(id);
                            _closeDrawer();
                          },
                          onToggleTag: widget.onToggleTag,
                          onClearTags: widget.onClearTags,
                          onManageCategories: widget.onManageCategories == null
                              ? null
                              : () {
                                  _closeDrawer();
                                  widget.onManageCategories!();
                                },
                          onClose: _closeDrawer,
                        ),
                      ),
                    ),
                  ),
                ],
              );
            },
          ),
        ],
      ),
    );
  }
}

class _CategoryDrawerPanel extends StatelessWidget {
  const _CategoryDrawerPanel({
    required this.categories,
    required this.selectedCategoryId,
    required this.selectedTags,
    required this.quickTags,
    required this.onSelectCategory,
    required this.onToggleTag,
    required this.onClearTags,
    required this.onManageCategories,
    required this.onClose,
  });

  final List<Category> categories;
  final int? selectedCategoryId;
  final List<String> selectedTags;
  final List<String> quickTags;
  final ValueChanged<int?> onSelectCategory;
  final ValueChanged<String>? onToggleTag;
  final VoidCallback? onClearTags;
  final VoidCallback? onManageCategories;
  final VoidCallback onClose;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final topPadding = MediaQuery.of(context).padding.top;
    final bottomPadding = MediaQuery.of(context).padding.bottom;

    return Material(
      color: cs.surface,
      elevation: 10,
      borderRadius: const BorderRadius.horizontal(right: Radius.circular(20)),
      clipBehavior: Clip.antiAlias,
      child: Padding(
        padding: EdgeInsets.only(top: topPadding, bottom: bottomPadding),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(18, 14, 10, 10),
              child: Row(
                children: [
                  Text(
                    context.l10n.feedSocialUx_categoriesDrawerTitle,
                    style: theme.textTheme.titleMedium?.copyWith(
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  const Spacer(),
                  IconButton(
                    icon: const Icon(Icons.close_rounded, size: 20),
                    onPressed: onClose,
                    visualDensity: VisualDensity.compact,
                  ),
                ],
              ),
            ),
            const Divider(height: 1),
            Expanded(
              child: ListView(
                padding: const EdgeInsets.fromLTRB(10, 10, 10, 16),
                children: [
                  _DrawerCategoryTile(
                    label: context.l10n.feedSocialUx_allCategories,
                    icon: Icons.forum_outlined,
                    color: cs.primary,
                    selected: selectedCategoryId == null,
                    onTap: () => onSelectCategory(null),
                  ),
                  const SizedBox(height: 4),
                  for (final category in categories)
                    _DrawerCategoryTile(
                      label: category.name,
                      icon: FontAwesomeHelper.getIcon(category.icon),
                      color: _parseCategoryColor(category.color),
                      selected: selectedCategoryId == category.id,
                      onTap: () => onSelectCategory(category.id),
                    ),
                  if (quickTags.isNotEmpty && onToggleTag != null) ...[
                    const SizedBox(height: 16),
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 8),
                      child: Row(
                        children: [
                          Text(
                            context.l10n.feedSocialUx_quickTags,
                            style: theme.textTheme.labelMedium?.copyWith(
                              color: cs.onSurfaceVariant,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                          const Spacer(),
                          if (selectedTags.isNotEmpty && onClearTags != null)
                            TextButton(
                              onPressed: onClearTags,
                              style: TextButton.styleFrom(
                                minimumSize: const Size(0, 26),
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 8,
                                ),
                                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                              ),
                              child: Text(
                                context.l10n.feedSocialUx_clearTags,
                                style: theme.textTheme.labelSmall,
                              ),
                            ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 8),
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 8),
                      child: Wrap(
                        spacing: 6,
                        runSpacing: 6,
                        children: [
                          for (final tag in quickTags.take(24))
                            FilterChip(
                              label: Text('#$tag'),
                              selected: selectedTags.contains(tag),
                              onSelected: (_) => onToggleTag!(tag),
                              visualDensity: VisualDensity.compact,
                              labelStyle: theme.textTheme.labelSmall,
                            ),
                        ],
                      ),
                    ),
                  ],
                ],
              ),
            ),
            if (onManageCategories != null) ...[
              const Divider(height: 1),
              Padding(
                padding: const EdgeInsets.all(10),
                child: SizedBox(
                  width: double.infinity,
                  child: TextButton.icon(
                    onPressed: onManageCategories,
                    icon: const Icon(Icons.tune_rounded, size: 18),
                    label: Text(context.l10n.feedSocialUx_manageCategories),
                  ),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _DrawerCategoryTile extends StatelessWidget {
  const _DrawerCategoryTile({
    required this.label,
    this.icon,
    required this.color,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final IconData? icon;
  final Color color;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;

    return ListTile(
      dense: true,
      selected: selected,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      selectedTileColor: cs.primaryContainer.withValues(alpha: 0.45),
      leading: icon != null
          ? Icon(icon, size: 18, color: selected ? cs.primary : color)
          : Container(
              width: 10,
              height: 10,
              decoration: BoxDecoration(color: color, shape: BoxShape.circle),
            ),
      title: Text(
        label,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: theme.textTheme.bodyMedium?.copyWith(
          fontWeight: selected ? FontWeight.w600 : FontWeight.w400,
          color: selected ? cs.primary : cs.onSurface,
        ),
      ),
      onTap: onTap,
    );
  }
}

Color _parseCategoryColor(String hex) {
  final cleaned = hex.replaceAll('#', '');
  if (cleaned.length == 6) {
    final value = int.tryParse('0xFF$cleaned');
    if (value != null) return Color(value);
  }
  return Colors.blueGrey;
}
