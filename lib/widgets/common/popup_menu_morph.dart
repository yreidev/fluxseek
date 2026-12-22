import 'package:app_icons/app_icons.dart';
import 'package:m3e_ui/m3e_ui.dart' show M3eMotion, UiShapesContext;
import 'package:material_ui/material_ui.dart';

import '../../l10n/s.dart';

/// 弹出菜单顶部的图标快捷动作项（例如复制/分享/刷新/收藏）。
class MenuQuickAction {
  const MenuQuickAction({
    required this.icon,
    required this.label,
    required this.onPressed,
    this.color,
    this.selected = false,
  });

  final IconData icon;
  final String label;
  final VoidCallback onPressed;
  final Color? color;
  final bool selected;
}

/// 菜单内联子面板定义（原地滑入揭开，避免嵌套弹窗抖动）。
class PopupMenuSubpanel {
  const PopupMenuSubpanel({required this.title, required this.builder});

  final String title;
  final Widget Function(BuildContext context, VoidCallback closeSubpanel)
  builder;
}

/// 顶部图标快捷行渲染组件。
class MenuQuickActionRow extends StatelessWidget {
  const MenuQuickActionRow({
    super.key,
    required this.actions,
    this.onActionInvoked,
  });

  final List<MenuQuickAction> actions;
  final VoidCallback? onActionInvoked;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    if (actions.isEmpty) return const SizedBox.shrink();

    return Padding(
      padding: const EdgeInsets.fromLTRB(8, 6, 8, 6),
      child: Row(
        mainAxisSize: MainAxisSize.max,
        children: [
          for (final action in actions)
            Expanded(
              child: Tooltip(
                message: action.label,
                child: InkWell(
                  borderRadius: context.shapes.borderRadius(12),
                  onTap: () {
                    onActionInvoked?.call();
                    action.onPressed();
                  },
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      vertical: 8,
                      horizontal: 4,
                    ),
                    decoration: action.selected
                        ? ShapeDecoration(
                            color: colorScheme.secondaryContainer,
                            shape: RoundedSuperellipseBorder(
                              borderRadius: context.shapes.borderRadius(12),
                            ),
                          )
                        : null,
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          action.icon,
                          size: 20,
                          color:
                              action.color ??
                              (action.selected
                                  ? colorScheme.onSecondaryContainer
                                  : colorScheme.onSurfaceVariant),
                        ),
                        const SizedBox(height: 4),
                        Text(
                          action.label,
                          style: theme.textTheme.labelSmall?.copyWith(
                            color: action.color ?? colorScheme.onSurfaceVariant,
                          ),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// 弹簧锚点展开形变包装器。
///
/// 使用 [M3eMotion.fastSpatial] 弹簧曲线驱动从锚点角落的缩放与透明过渡，
/// 相比原生直线 `widthFactor`/`heightFactor` 更富有回弹质感。
class PopupMenuMorphTransition extends StatelessWidget {
  const PopupMenuMorphTransition({
    super.key,
    required this.animation,
    required this.child,
    this.alignment = Alignment.topRight,
  });

  final Animation<double> animation;
  final Widget child;
  final Alignment alignment;

  static final Curve _springCurve = M3eMotion.fastSpatial.curveFor(
    const Duration(milliseconds: 280),
  );

  @override
  Widget build(BuildContext context) {
    final curved = CurvedAnimation(
      parent: animation,
      curve: _springCurve,
      reverseCurve: Curves.easeInCubic,
    );
    final fade = CurvedAnimation(
      parent: animation,
      curve: const Interval(0.0, 0.45, curve: Curves.easeOut),
      reverseCurve: Curves.easeIn,
    );

    return FadeTransition(
      opacity: fade,
      child: ScaleTransition(
        alignment: alignment,
        scale: Tween<double>(begin: 0.86, end: 1.0).animate(curved),
        child: child,
      ),
    );
  }
}

/// 菜单内联子面板作用域，供自定义菜单项在 desktop/mobile 菜单内原地打开子面板。
class PopupMenuSubpanelScope extends InheritedWidget {
  const PopupMenuSubpanelScope({
    super.key,
    required this.openSubpanel,
    required this.closeSubpanel,
    required super.child,
  });

  final ValueChanged<PopupMenuSubpanel> openSubpanel;
  final VoidCallback closeSubpanel;

  static PopupMenuSubpanelScope? maybeOf(BuildContext context) {
    return context
        .dependOnInheritedWidgetOfExactType<PopupMenuSubpanelScope>();
  }

  @override
  bool updateShouldNotify(covariant PopupMenuSubpanelScope oldWidget) {
    return oldWidget.openSubpanel != openSubpanel ||
        oldWidget.closeSubpanel != closeSubpanel;
  }
}

/// 支持原地滑入子面板的菜单内容容器。
class PopupMenuSubpanelHost extends StatelessWidget {
  const PopupMenuSubpanelHost({
    super.key,
    required this.mainContent,
    this.activeSubpanel,
    required this.onCloseSubpanel,
  });

  final Widget mainContent;
  final PopupMenuSubpanel? activeSubpanel;
  final VoidCallback onCloseSubpanel;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final subpanel = activeSubpanel;

    return AnimatedSize(
      duration: const Duration(milliseconds: 240),
      curve: Curves.easeOutCubic,
      alignment: Alignment.topCenter,
      child: AnimatedSwitcher(
        duration: const Duration(milliseconds: 220),
        switchInCurve: Curves.easeOutCubic,
        switchOutCurve: Curves.easeInCubic,
        transitionBuilder: (child, anim) {
          final slide = Tween<Offset>(
            begin: const Offset(0.12, 0),
            end: Offset.zero,
          ).animate(anim);
          return FadeTransition(
            opacity: anim,
            child: SlideTransition(position: slide, child: child),
          );
        },
        child: subpanel == null
            ? KeyedSubtree(
                key: const ValueKey('menu-panel-main'),
                child: mainContent,
              )
            : KeyedSubtree(
                key: ValueKey('menu-panel-sub-${subpanel.title}'),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Padding(
                      padding: const EdgeInsets.fromLTRB(4, 4, 12, 2),
                      child: Row(
                        children: [
                          IconButton(
                            icon: const Icon(Symbols.arrow_back_rounded, size: 18),
                            tooltip: context.l10n.common_back,
                            onPressed: onCloseSubpanel,
                            visualDensity: VisualDensity.compact,
                          ),
                          Expanded(
                            child: Text(
                              subpanel.title,
                              style: theme.textTheme.titleSmall?.copyWith(
                                fontWeight: FontWeight.w600,
                              ),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                        ],
                      ),
                    ),
                    const Divider(height: 1),
                    subpanel.builder(context, onCloseSubpanel),
                  ],
                ),
              ),
      ),
    );
  }
}
