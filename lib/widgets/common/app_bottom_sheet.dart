import 'package:material_ui/material_ui.dart';

import '../../providers/shortcut_provider.dart';
import '../../utils/blur_config.dart';
import '../../utils/dialog_utils.dart';
import 'app_sheet_scaffold.dart';

export 'app_sheet_scaffold.dart' show AppSheetForm, AppSheetScaffold;

/// 统一的底部面板弹出入口（基于 [showAppBottomSheet] + [AppSheetScaffold]）。
///
/// - [AppSheetForm.edge]：默认可下滑关闭、可点击遮罩关闭的贴底面板；
/// - [AppSheetForm.card]：默认禁用下滑关闭（防表单丢稿）的悬浮圆角卡片面板。
Future<T?> showUnifiedAppBottomSheet<T>({
  required BuildContext context,
  required WidgetBuilder builder,
  AppSheetForm form = AppSheetForm.edge,
  String? title,
  String? subtitle,
  Widget? leading,
  List<Widget> actions = const <Widget>[],
  Widget? footer,
  bool showCloseButton = true,
  bool? showDragHandle,
  bool scrollable = false,
  ScrollController? scrollController,
  EdgeInsetsGeometry contentPadding = const EdgeInsets.fromLTRB(16, 4, 16, 16),
  Color? backgroundColor,
  bool enableGlass = true,
  bool isScrollControlled = true,
  bool useRootNavigator = false,
  bool? isDismissible,
  bool? enableDrag,
  bool blur = true,
  ModalBlurScene blurScene = ModalBlurScene.sheet,
  BoxConstraints? constraints,
  RouteSettings? routeSettings,
  ShortcutSurfaceConfig? shortcutSurface,
}) {
  final isCard = form == AppSheetForm.card;
  final effectiveEnableDrag = enableDrag ?? !isCard;
  final effectiveDismissible = isDismissible ?? !isCard;

  return showAppBottomSheet<T>(
    context: context,
    backgroundColor: Colors.transparent,
    elevation: 0,
    isScrollControlled: isScrollControlled,
    useRootNavigator: useRootNavigator,
    isDismissible: effectiveDismissible,
    enableDrag: effectiveEnableDrag,
    showDragHandle: false,
    useSafeArea: false,
    blur: blur,
    blurScene: blurScene,
    constraints: constraints,
    routeSettings: routeSettings,
    shortcutSurface: shortcutSurface,
    builder: (sheetContext) {
      return AppSheetScaffold(
        form: form,
        title: title,
        subtitle: subtitle,
        leading: leading,
        actions: actions,
        footer: footer,
        showCloseButton: showCloseButton,
        showDragHandle: showDragHandle,
        scrollable: scrollable,
        scrollController: scrollController,
        contentPadding: contentPadding,
        backgroundColor: backgroundColor,
        enableGlass: enableGlass,
        child: builder(sheetContext),
      );
    },
  );
}

/// 语义化外壳组件，便于在自定义 [showAppBottomSheet] Builder 中复用双形态与玻璃材质约束。
class AppBottomSheet extends StatelessWidget {
  const AppBottomSheet({
    super.key,
    required this.child,
    this.form = AppSheetForm.edge,
    this.title,
    this.subtitle,
    this.leading,
    this.actions = const <Widget>[],
    this.footer,
    this.showCloseButton = true,
    this.showDragHandle,
    this.scrollable = false,
    this.scrollController,
    this.contentPadding = const EdgeInsets.fromLTRB(16, 4, 16, 16),
    this.backgroundColor,
    this.enableGlass = true,
    this.onClose,
  });

  final Widget child;
  final AppSheetForm form;
  final String? title;
  final String? subtitle;
  final Widget? leading;
  final List<Widget> actions;
  final Widget? footer;
  final bool showCloseButton;
  final bool? showDragHandle;
  final bool scrollable;
  final ScrollController? scrollController;
  final EdgeInsetsGeometry contentPadding;
  final Color? backgroundColor;
  final bool enableGlass;
  final VoidCallback? onClose;

  /// 快捷弹出入口（委托至 [showUnifiedAppBottomSheet]）。
  static Future<T?> show<T>({
    required BuildContext context,
    required WidgetBuilder builder,
    AppSheetForm form = AppSheetForm.edge,
    String? title,
    String? subtitle,
    Widget? leading,
    List<Widget> actions = const <Widget>[],
    Widget? footer,
    bool showCloseButton = true,
    bool? showDragHandle,
    bool scrollable = false,
    ScrollController? scrollController,
    EdgeInsetsGeometry contentPadding = const EdgeInsets.fromLTRB(
      16,
      4,
      16,
      16,
    ),
    Color? backgroundColor,
    bool enableGlass = true,
    bool isScrollControlled = true,
    bool useRootNavigator = false,
    bool? isDismissible,
    bool? enableDrag,
    bool blur = true,
    ModalBlurScene blurScene = ModalBlurScene.sheet,
    BoxConstraints? constraints,
    RouteSettings? routeSettings,
    ShortcutSurfaceConfig? shortcutSurface,
  }) {
    return showUnifiedAppBottomSheet<T>(
      context: context,
      builder: builder,
      form: form,
      title: title,
      subtitle: subtitle,
      leading: leading,
      actions: actions,
      footer: footer,
      showCloseButton: showCloseButton,
      showDragHandle: showDragHandle,
      scrollable: scrollable,
      scrollController: scrollController,
      contentPadding: contentPadding,
      backgroundColor: backgroundColor,
      enableGlass: enableGlass,
      isScrollControlled: isScrollControlled,
      useRootNavigator: useRootNavigator,
      isDismissible: isDismissible,
      enableDrag: enableDrag,
      blur: blur,
      blurScene: blurScene,
      constraints: constraints,
      routeSettings: routeSettings,
      shortcutSurface: shortcutSurface,
    );
  }

  @override
  Widget build(BuildContext context) {
    return AppSheetScaffold(
      form: form,
      title: title,
      subtitle: subtitle,
      leading: leading,
      actions: actions,
      footer: footer,
      showCloseButton: showCloseButton,
      showDragHandle: showDragHandle,
      scrollable: scrollable,
      scrollController: scrollController,
      contentPadding: contentPadding,
      backgroundColor: backgroundColor,
      enableGlass: enableGlass,
      onClose: onClose,
      child: child,
    );
  }
}
