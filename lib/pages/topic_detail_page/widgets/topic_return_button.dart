import 'package:app_icons/app_icons.dart';
import 'package:common_ui/common_ui.dart';
import 'package:material_ui/material_ui.dart';

import '../../../l10n/s.dart';
import '../../../theme/theme_style.dart';
import 'topic_jump_history.dart';

/// 返回胶囊呈现形态
enum TopicReturnButtonStyle {
  /// 窄屏/普通布局：贴底栏上方的 40dp 柔光玻璃悬浮胶囊
  floating,

  /// 宽屏阅读侧栏：32dp 行内紧凑态
  rail,
}

/// 跳转楼层后的逐级返回胶囊（「回到 #N」+ 一键清空 `×`）
class TopicReturnButton extends StatelessWidget {
  final TopicJumpHistory history;
  final VoidCallback onReturn;
  final VoidCallback? onClear;
  final TopicReturnButtonStyle style;

  const TopicReturnButton({
    super.key,
    required this.history,
    required this.onReturn,
    this.onClear,
    this.style = TopicReturnButtonStyle.floating,
  });

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: history,
      builder: (context, _) {
        final targetFloor = history.targetPostNumber;
        final visible = history.canGoBack && targetFloor != null;

        return AnimatedSwitcher(
          duration: const Duration(milliseconds: 200),
          switchInCurve: Curves.easeOutCubic,
          switchOutCurve: Curves.easeInCubic,
          transitionBuilder: (child, animation) => FadeTransition(
            opacity: animation,
            child: ScaleTransition(
              scale: Tween<double>(begin: 0.9, end: 1.0).animate(animation),
              child: child,
            ),
          ),
          child: !visible
              ? const SizedBox.shrink(key: ValueKey('return_btn_empty'))
              : switch (style) {
                  TopicReturnButtonStyle.floating => _FloatingReturnPill(
                    key: ValueKey('return_btn_floating_$targetFloor'),
                    targetFloor: targetFloor,
                    depth: history.depth,
                    onReturn: onReturn,
                    onClear: onClear ?? history.clear,
                  ),
                  TopicReturnButtonStyle.rail => _RailReturnRow(
                    key: ValueKey('return_btn_rail_$targetFloor'),
                    targetFloor: targetFloor,
                    depth: history.depth,
                    onReturn: onReturn,
                    onClear: onClear ?? history.clear,
                  ),
                },
        );
      },
    );
  }
}

class _FloatingReturnPill extends StatelessWidget {
  const _FloatingReturnPill({
    super.key,
    required this.targetFloor,
    required this.depth,
    required this.onReturn,
    required this.onClear,
  });

  final int targetFloor;
  final int depth;
  final VoidCallback onReturn;
  final VoidCallback onClear;

  static const double _height = 40;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final radius = context.shapes.borderRadius(_height / 2);
    final shape = RoundedSuperellipseBorder(borderRadius: radius);
    final elevation = context.themeStyle.shadows ? 2.5 : 0.0;
    final label = context.l10n.readerEditorUx_returnToFloor(targetFloor);
    final tooltip = context.l10n.readerEditorUx_returnStackTooltip(depth);

    return Tooltip(
      message: tooltip,
      child: Material(
        type: MaterialType.transparency,
        shape: shape,
        elevation: elevation,
        shadowColor: Colors.black26,
        clipBehavior: Clip.antiAlias,
        child: GlassSurface(
          recipe: GlassRecipe.toolbar,
          shape: shape,
          child: SizedBox(
            height: _height,
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Flexible(
                  child: Semantics(
                    button: true,
                    child: InkWell(
                      onTap: onReturn,
                      child: Padding(
                        padding: const EdgeInsets.only(left: 12, right: 6),
                        child: SizedBox(
                          height: _height,
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(
                                Symbols.undo_rounded,
                                size: 16,
                                color: context.emphasis.selected,
                              ),
                              const SizedBox(width: 6),
                              Flexible(
                                child: Text(
                                  label,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: theme.textTheme.labelMedium?.copyWith(
                                    color: scheme.onSurface,
                                    fontWeight: FontWeight.w600,
                                    fontFeatures: const [
                                      FontFeature.tabularFigures(),
                                    ],
                                  ),
                                ),
                              ),
                              if (depth > 1) ...[
                                const SizedBox(width: 5),
                                Container(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 5,
                                    vertical: 1,
                                  ),
                                  decoration: ShapeDecoration(
                                    color: context.emphasis.selected.withValues(
                                      alpha: 0.14,
                                    ),
                                    shape: RoundedSuperellipseBorder(
                                      borderRadius: context.shapes.borderRadius(
                                        8,
                                      ),
                                    ),
                                  ),
                                  child: Text(
                                    '$depth',
                                    style: theme.textTheme.labelSmall?.copyWith(
                                      fontSize: 10,
                                      height: 1.1,
                                      color: context.emphasis.selected,
                                      fontWeight: FontWeight.w700,
                                      fontFeatures: const [
                                        FontFeature.tabularFigures(),
                                      ],
                                    ),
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
                SizedBox(
                  height: 16,
                  child: VerticalDivider(
                    width: 1,
                    thickness: 1,
                    color: scheme.outlineVariant.withValues(alpha: 0.45),
                  ),
                ),
                Tooltip(
                  message: context.l10n.readerEditorUx_clearReturnHistory,
                  child: Semantics(
                    button: true,
                    label: context.l10n.readerEditorUx_clearReturnHistory,
                    child: InkWell(
                      onTap: onClear,
                      child: SizedBox(
                        width: 34,
                        height: _height,
                        child: Icon(
                          Symbols.close_rounded,
                          size: 16,
                          color: scheme.onSurfaceVariant,
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _RailReturnRow extends StatefulWidget {
  const _RailReturnRow({
    super.key,
    required this.targetFloor,
    required this.depth,
    required this.onReturn,
    required this.onClear,
  });

  final int targetFloor;
  final int depth;
  final VoidCallback onReturn;
  final VoidCallback onClear;

  @override
  State<_RailReturnRow> createState() => _RailReturnRowState();
}

class _RailReturnRowState extends State<_RailReturnRow> {
  static const double _height = 32;
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final radius = context.shapes.borderRadius(10);
    final foreground = _hovered ? scheme.onSurface : scheme.onSurfaceVariant;
    final label = context.l10n.readerEditorUx_returnToFloor(widget.targetFloor);
    final tooltip = context.l10n.readerEditorUx_returnStackTooltip(
      widget.depth,
    );

    return Tooltip(
      message: tooltip,
      child: MouseRegion(
        onEnter: (_) => setState(() => _hovered = true),
        onExit: (_) => setState(() => _hovered = false),
        child: Material(
          color: _hovered
              ? scheme.surfaceContainerHigh.withValues(alpha: 0.72)
              : scheme.surfaceContainerHigh.withValues(alpha: 0.35),
          shape: RoundedSuperellipseBorder(borderRadius: radius),
          clipBehavior: Clip.antiAlias,
          child: SizedBox(
            height: _height,
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Flexible(
                  child: Semantics(
                    button: true,
                    child: InkWell(
                      onTap: widget.onReturn,
                      borderRadius: radius,
                      child: Padding(
                        padding: const EdgeInsets.only(left: 8, right: 6),
                        child: SizedBox(
                          height: _height,
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(
                                Symbols.undo_rounded,
                                size: 15,
                                color: context.emphasis.selected,
                              ),
                              const SizedBox(width: 5),
                              Flexible(
                                child: Text(
                                  label,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: theme.textTheme.labelMedium?.copyWith(
                                    color: foreground,
                                    fontWeight: FontWeight.w600,
                                    fontFeatures: const [
                                      FontFeature.tabularFigures(),
                                    ],
                                  ),
                                ),
                              ),
                              if (widget.depth > 1) ...[
                                const SizedBox(width: 4),
                                Text(
                                  '(${widget.depth})',
                                  style: theme.textTheme.labelSmall?.copyWith(
                                    color: context.emphasis.selected,
                                    fontWeight: FontWeight.w700,
                                    fontFeatures: const [
                                      FontFeature.tabularFigures(),
                                    ],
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
                Tooltip(
                  message: context.l10n.readerEditorUx_clearReturnHistory,
                  child: Semantics(
                    button: true,
                    label: context.l10n.readerEditorUx_clearReturnHistory,
                    child: InkWell(
                      onTap: widget.onClear,
                      borderRadius: radius,
                      child: SizedBox(
                        width: 28,
                        height: _height,
                        child: AnimatedOpacity(
                          duration: const Duration(milliseconds: 140),
                          opacity: _hovered ? 1 : 0.6,
                          child: Icon(
                            Symbols.close_rounded,
                            size: 15,
                            color: scheme.onSurfaceVariant,
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
