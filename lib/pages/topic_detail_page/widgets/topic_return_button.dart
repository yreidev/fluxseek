import 'package:material_ui/material_ui.dart';

import '../../../l10n/s.dart';
import 'topic_jump_history.dart';

/// 返回胶囊呈现形态
enum TopicReturnButtonStyle {
  /// 窄屏/普通布局：贴底栏上方的 40dp 悬浮胶囊
  floating,

  /// 宽屏时间线侧栏：32dp 行内紧凑态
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
    final theme = Theme.of(context);
    final cs = theme.colorScheme;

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
              : _buildPill(
                  context,
                  theme: theme,
                  cs: cs,
                  targetFloor: targetFloor,
                  depth: history.depth,
                ),
        );
      },
    );
  }

  Widget _buildPill(
    BuildContext context, {
    required ThemeData theme,
    required ColorScheme cs,
    required int targetFloor,
    required int depth,
  }) {
    final isRail = style == TopicReturnButtonStyle.rail;
    final height = isRail ? 32.0 : 40.0;
    final radius = height / 2;
    final horizontalPadding = isRail ? 8.0 : 12.0;
    final iconSize = isRail ? 15.0 : 17.0;
    final label = context.l10n.readerEditorUx_returnToFloor(targetFloor);
    final tooltip = context.l10n.readerEditorUx_returnStackTooltip(depth);

    return KeyedSubtree(
      key: ValueKey('return_btn_${style.name}_$targetFloor'),
      child: Tooltip(
        message: tooltip,
        child: Material(
          color: cs.secondaryContainer.withValues(alpha: isRail ? 0.92 : 0.96),
          elevation: isRail ? 2 : 4,
          shadowColor: Colors.black26,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(radius),
            side: BorderSide(
              color: cs.outlineVariant.withValues(alpha: 0.55),
              width: 0.75,
            ),
          ),
          clipBehavior: Clip.antiAlias,
          child: SizedBox(
            height: height,
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                InkWell(
                  onTap: onReturn,
                  child: Padding(
                    padding: EdgeInsets.only(
                      left: horizontalPadding,
                      right: isRail ? 4 : 6,
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          Icons.undo_rounded,
                          size: iconSize,
                          color: cs.onSecondaryContainer,
                        ),
                        const SizedBox(width: 4),
                        Text(
                          label,
                          style: (isRail
                                  ? theme.textTheme.labelSmall
                                  : theme.textTheme.labelMedium)
                              ?.copyWith(
                                color: cs.onSecondaryContainer,
                                fontWeight: FontWeight.w700,
                                fontFeatures: const [
                                  FontFeature.tabularFigures(),
                                ],
                              ),
                        ),
                        if (depth > 1) ...[
                          const SizedBox(width: 4),
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 4,
                              vertical: 1,
                            ),
                            decoration: BoxDecoration(
                              color: cs.primary.withValues(alpha: 0.16),
                              borderRadius: BorderRadius.circular(8),
                            ),
                            child: Text(
                              '$depth',
                              style: theme.textTheme.labelSmall?.copyWith(
                                fontSize: isRail ? 9.5 : 10,
                                height: 1.1,
                                color: cs.primary,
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
                Container(
                  width: 0.5,
                  height: height * 0.45,
                  color: cs.onSecondaryContainer.withValues(alpha: 0.2),
                ),
                Tooltip(
                  message: context.l10n.readerEditorUx_clearReturnHistory,
                  child: InkWell(
                    onTap: onClear ?? history.clear,
                    child: SizedBox(
                      width: isRail ? 28 : 34,
                      height: height,
                      child: Icon(
                        Icons.close_rounded,
                        size: isRail ? 14 : 16,
                        color: cs.onSecondaryContainer.withValues(alpha: 0.8),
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
