import 'package:app_icons/app_icons.dart';
import 'package:material_ui/material_ui.dart';

import '../widgets/common/app_bottom_sheet.dart';
import '../widgets/common/dismissible_popup_menu.dart';
import '../widgets/common/popup_menu_morph.dart';
import 'platform_utils.dart';
import 'responsive.dart';

export '../widgets/common/popup_menu_morph.dart'
    show MenuQuickAction, PopupMenuSubpanel;

/// 自适应菜单条目。
class AdaptiveMenuItem<T> {
  const AdaptiveMenuItem({
    required this.value,
    required this.label,
    this.icon,
    this.subtitle,
    this.destructive = false,
    this.selected = false,
    this.enabled = true,
    this.subpanel,
  });

  final T value;
  final String label;
  final IconData? icon;
  final String? subtitle;
  final bool destructive;
  final bool selected;
  final bool enabled;

  /// 可选的内联子面板；点击后原地揭开子面板而非立即关闭菜单。
  final PopupMenuSubpanel? subpanel;
}

/// 跨桌面/移动端自动分流的菜单入口。
///
/// - 桌面或宽屏（且传入 [anchorContext] / [position]）：使用弹簧形变锚点弹出菜单；
/// - 手机端：使用 [showUnifiedAppBottomSheet]（[AppSheetForm.edge] 可下滑关闭面板）；
/// - 统一支持顶部 [quickActions] 快捷行与内联 [PopupMenuSubpanel] 子面板。
Future<T?> showAdaptiveMenu<T>({
  required BuildContext context,
  required List<AdaptiveMenuItem<T>> items,
  List<MenuQuickAction> quickActions = const <MenuQuickAction>[],
  String? title,
  RelativeRect? position,
  BuildContext? anchorContext,
  Offset offset = Offset.zero,
  T? initialValue,
  bool? preferSheet,
  bool useRootNavigator = false,
  BoxConstraints? menuConstraints,
}) {
  final useSheet =
      preferSheet ?? (!PlatformUtils.isDesktop && Responsive.isMobile(context));

  if (useSheet) {
    return showUnifiedAppBottomSheet<T>(
      context: context,
      form: AppSheetForm.edge,
      title: title,
      showCloseButton: title != null,
      useRootNavigator: useRootNavigator,
      contentPadding: const EdgeInsets.fromLTRB(8, 0, 8, 12),
      builder: (sheetContext) => _AdaptiveMenuSheetBody<T>(
        items: items,
        quickActions: quickActions,
        initialValue: initialValue,
      ),
    );
  }

  final resolvedPosition =
      position ?? _positionFromAnchor(anchorContext ?? context, offset);

  final entries = <PopupMenuEntry<T>>[
    for (final item in items)
      if (item.subpanel != null)
        _AdaptiveSubpanelMenuEntry<T>(
          item: item,
          selected:
              item.selected ||
              (initialValue != null && item.value == initialValue),
        )
      else
        PopupMenuItem<T>(
          value: item.value,
          enabled: item.enabled,
          child: _AdaptiveMenuTile<T>(
            item: item,
            selected:
                item.selected ||
                (initialValue != null && item.value == initialValue),
          ),
        ),
  ];

  final header = title == null
      ? null
      : Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 6),
          child: Text(
            title,
            style: Theme.of(
              context,
            ).textTheme.labelMedium?.copyWith(fontWeight: FontWeight.w600),
          ),
        );

  return showSwipeDismissibleMenu<T>(
    context: context,
    position: resolvedPosition,
    items: entries,
    initialValue: initialValue,
    useRootNavigator: useRootNavigator,
    constraints: menuConstraints,
    quickActions: quickActions,
    header: header,
    springMorph: true,
  );
}

RelativeRect _positionFromAnchor(BuildContext context, Offset offset) {
  final renderObject = context.findRenderObject();
  final overlayObject = Overlay.maybeOf(context)?.context.findRenderObject();
  if (renderObject is RenderBox && overlayObject is RenderBox) {
    return RelativeRect.fromRect(
      Rect.fromPoints(
        renderObject.localToGlobal(offset, ancestor: overlayObject),
        renderObject.localToGlobal(
          renderObject.size.bottomRight(Offset.zero) + offset,
          ancestor: overlayObject,
        ),
      ),
      Offset.zero & overlayObject.size,
    );
  }
  return const RelativeRect.fromLTRB(16, 80, 16, 0);
}

class _AdaptiveSubpanelMenuEntry<T> extends PopupMenuEntry<T> {
  const _AdaptiveSubpanelMenuEntry({
    required this.item,
    required this.selected,
  });

  final AdaptiveMenuItem<T> item;
  final bool selected;

  @override
  double get height => kMinInteractiveDimension;

  @override
  bool represents(T? value) => item.value == value;

  @override
  State<_AdaptiveSubpanelMenuEntry<T>> createState() =>
      _AdaptiveSubpanelMenuEntryState<T>();
}

class _AdaptiveSubpanelMenuEntryState<T>
    extends State<_AdaptiveSubpanelMenuEntry<T>> {
  @override
  Widget build(BuildContext context) {
    final subpanel = widget.item.subpanel!;
    return InkWell(
      onTap: !widget.item.enabled
          ? null
          : () {
              final scope = PopupMenuSubpanelScope.maybeOf(context);
              if (scope != null) {
                scope.openSubpanel(subpanel);
              } else {
                Navigator.of(context).pop(widget.item.value);
              }
            },
      child: ConstrainedBox(
        constraints: BoxConstraints(minHeight: widget.height),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          child: _AdaptiveMenuTile<T>(
            item: widget.item,
            selected: widget.selected,
          ),
        ),
      ),
    );
  }
}

class _AdaptiveMenuTile<T> extends StatelessWidget {
  const _AdaptiveMenuTile({required this.item, required this.selected});

  final AdaptiveMenuItem<T> item;
  final bool selected;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final foreground = item.destructive
        ? colorScheme.error
        : (selected ? colorScheme.primary : colorScheme.onSurface);

    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (item.icon != null) ...[
          Icon(item.icon, size: 18, color: foreground),
          const SizedBox(width: 12),
        ],
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                item.label,
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: foreground,
                  fontWeight: selected ? FontWeight.w600 : FontWeight.normal,
                ),
              ),
              if (item.subtitle != null)
                Text(
                  item.subtitle!,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: colorScheme.onSurfaceVariant,
                  ),
                ),
            ],
          ),
        ),
        if (item.subpanel != null)
          Icon(
            Symbols.chevron_right_rounded,
            size: 18,
            color: colorScheme.onSurfaceVariant,
          )
        else if (selected)
          Icon(Symbols.check_rounded, size: 18, color: colorScheme.primary),
      ],
    );
  }
}

class _AdaptiveMenuSheetBody<T> extends StatefulWidget {
  const _AdaptiveMenuSheetBody({
    required this.items,
    required this.quickActions,
    this.initialValue,
  });

  final List<AdaptiveMenuItem<T>> items;
  final List<MenuQuickAction> quickActions;
  final T? initialValue;

  @override
  State<_AdaptiveMenuSheetBody<T>> createState() =>
      _AdaptiveMenuSheetBodyState<T>();
}

class _AdaptiveMenuSheetBodyState<T> extends State<_AdaptiveMenuSheetBody<T>> {
  PopupMenuSubpanel? _activeSubpanel;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;

    final mainContent = Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (widget.quickActions.isNotEmpty) ...[
          MenuQuickActionRow(
            actions: widget.quickActions,
            onActionInvoked: () => Navigator.of(context).pop(),
          ),
          const Divider(height: 1),
        ],
        for (final item in widget.items)
          ListTile(
            enabled: item.enabled,
            leading: item.icon != null
                ? Icon(
                    item.icon,
                    color: item.destructive
                        ? colorScheme.error
                        : (item.selected || item.value == widget.initialValue
                              ? colorScheme.primary
                              : colorScheme.onSurfaceVariant),
                  )
                : null,
            title: Text(
              item.label,
              style: theme.textTheme.bodyLarge?.copyWith(
                color: item.destructive
                    ? colorScheme.error
                    : (item.selected || item.value == widget.initialValue
                          ? colorScheme.primary
                          : null),
                fontWeight: (item.selected || item.value == widget.initialValue)
                    ? FontWeight.w600
                    : null,
              ),
            ),
            subtitle: item.subtitle != null ? Text(item.subtitle!) : null,
            trailing: item.subpanel != null
                ? const Icon(Symbols.chevron_right_rounded)
                : (item.selected || item.value == widget.initialValue)
                ? Icon(Symbols.check_rounded, color: colorScheme.primary)
                : null,
            onTap: !item.enabled
                ? null
                : () {
                    if (item.subpanel != null) {
                      setState(() => _activeSubpanel = item.subpanel);
                    } else {
                      Navigator.of(context).pop(item.value);
                    }
                  },
          ),
      ],
    );

    return PopupMenuSubpanelHost(
      mainContent: mainContent,
      activeSubpanel: _activeSubpanel,
      onCloseSubpanel: () => setState(() => _activeSubpanel = null),
    );
  }
}
