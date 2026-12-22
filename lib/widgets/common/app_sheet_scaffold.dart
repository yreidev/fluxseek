import 'package:app_icons/app_icons.dart';
import 'package:common_ui/common_ui.dart'
    show GlassRecipe, GlassSettingsScope, GlassSurface, UiShapesContext;
import 'package:material_ui/material_ui.dart';

import '../../l10n/s.dart';

/// 底部面板形态。
///
/// - [edge]：贴底展开形态，适合列表/筛选/操作菜单，允许下滑关闭；
/// - [card]：悬浮圆角卡片形态，适合表单/编辑输入，禁用下滑关闭以防误触丢稿。
enum AppSheetForm { edge, card }

/// 统一底部面板脚手架。
///
/// 统一处理：
/// - `edge` / `card` 双形态圆角、外边距与拖拽条；
/// - [GlassSurface]（[GlassRecipe.sheet]）柔光玻璃材质与关闭时实色自动回退；
/// - 统一标题栏、副标题、操作区与关闭按钮；
/// - 滚动内容驱动的顶部渐隐 [_SheetHeaderFade]；
/// - 键盘避让（`viewInsets.bottom`）与底部固定操作栏 [footer]。
class AppSheetScaffold extends StatefulWidget {
  const AppSheetScaffold({
    super.key,
    required this.child,
    this.form = AppSheetForm.edge,
    this.title,
    this.subtitle,
    this.leading,
    this.actions = const <Widget>[],
    this.showCloseButton = true,
    this.showDragHandle,
    this.onClose,
    this.footer,
    this.scrollController,
    this.scrollable = false,
    this.contentPadding = const EdgeInsets.fromLTRB(16, 4, 16, 16),
    this.headerPadding = const EdgeInsets.fromLTRB(16, 8, 12, 8),
    this.backgroundColor,
    this.avoidKeyboard = true,
    this.maxHeightFactor = 0.9,
    this.enableGlass = true,
  });

  final Widget child;
  final AppSheetForm form;
  final String? title;
  final String? subtitle;
  final Widget? leading;
  final List<Widget> actions;
  final bool showCloseButton;

  /// 为 `null` 时跟随 [form]：`edge` 显示拖条，`card` 隐藏拖条。
  final bool? showDragHandle;

  final VoidCallback? onClose;
  final Widget? footer;
  final ScrollController? scrollController;

  /// 为 `true` 时使用内部 [SingleChildScrollView] 包裹 [child]，并自动联动 [_SheetHeaderFade]。
  final bool scrollable;

  final EdgeInsetsGeometry contentPadding;
  final EdgeInsetsGeometry headerPadding;
  final Color? backgroundColor;
  final bool avoidKeyboard;
  final double maxHeightFactor;

  /// 是否启用 [GlassSurface]（关闭或全局玻璃关闭时平滑回退为实色）。
  final bool enableGlass;

  @override
  State<AppSheetScaffold> createState() => _AppSheetScaffoldState();
}

class _AppSheetScaffoldState extends State<AppSheetScaffold> {
  double _scrollOffset = 0;

  bool get _isCard => widget.form == AppSheetForm.card;

  bool get _showHandle => widget.showDragHandle ?? !_isCard;

  bool get _hasHeader =>
      widget.title != null ||
      widget.subtitle != null ||
      widget.leading != null ||
      widget.actions.isNotEmpty ||
      widget.showCloseButton;

  bool _onScrollNotification(ScrollNotification notification) {
    if (notification.depth == 0) {
      final pixels = notification.metrics.pixels.clamp(0.0, 48.0);
      if ((pixels - _scrollOffset).abs() >= 0.5) {
        setState(() => _scrollOffset = pixels);
      }
    }
    return false;
  }

  void _handleClose() {
    final onClose = widget.onClose;
    if (onClose != null) {
      onClose();
    } else {
      Navigator.of(context).maybePop();
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final isDark = theme.brightness == Brightness.dark;
    final mediaQuery = MediaQuery.of(context);
    final keyboardInset = widget.avoidKeyboard
        ? mediaQuery.viewInsets.bottom
        : 0.0;
    final bottomSafe = keyboardInset > 0 ? 0.0 : mediaQuery.padding.bottom;
    final maxHeight =
        (mediaQuery.size.height - mediaQuery.padding.top - keyboardInset) *
        widget.maxHeightFactor;

    final resolvedTint = widget.backgroundColor ?? GlassRecipe.tintFor(colorScheme);
    final radius = _isCard
        ? context.shapes.borderRadius(28)
        : BorderRadius.vertical(top: context.shapes.radius(28));
    final shape = RoundedSuperellipseBorder(borderRadius: radius);

    final fadeOpacity = (_scrollOffset / 24.0).clamp(0.0, 1.0);

    final contentBody = widget.scrollable
        ? SingleChildScrollView(
            controller: widget.scrollController,
            padding: widget.contentPadding,
            child: widget.child,
          )
        : Padding(padding: widget.contentPadding, child: widget.child);

    final glassSettings = GlassSettingsScope.of(context);
    final surface = DecoratedBox(
      decoration: ShapeDecoration(
        shape: shape,
        shadows: glassSettings.shadows
            ? [
                BoxShadow(
                  color: Colors.black.withValues(alpha: isDark ? 0.24 : 0.08),
                  blurRadius: 24,
                  spreadRadius: -4,
                  offset: const Offset(0, -4),
                ),
              ]
            : null,
      ),
      child: ClipRSuperellipse(
        borderRadius: radius,
        child: GlassSurface(
          recipe: GlassRecipe.sheet,
          shape: shape,
          tintColor: widget.backgroundColor,
          enabled: widget.enableGlass,
          child: Material(
            type: MaterialType.transparency,
            child: ConstrainedBox(
              constraints: BoxConstraints(
                maxHeight: maxHeight.clamp(120.0, double.infinity),
              ),
              child: NotificationListener<ScrollNotification>(
                onNotification: _onScrollNotification,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    if (_showHandle)
                      Center(
                        child: Container(
                          margin: const EdgeInsets.only(top: 10, bottom: 2),
                          width: 36,
                          height: 4,
                          decoration: BoxDecoration(
                            color: colorScheme.onSurfaceVariant.withValues(
                              alpha: 0.35,
                            ),
                            borderRadius: BorderRadius.circular(999),
                          ),
                        ),
                      ),
                    if (_hasHeader)
                      _SheetHeader(
                        title: widget.title,
                        subtitle: widget.subtitle,
                        leading: widget.leading,
                        actions: widget.actions,
                        showCloseButton: widget.showCloseButton,
                        padding: widget.headerPadding,
                        onClose: _handleClose,
                      ),
                    Flexible(
                      fit: FlexFit.loose,
                      child: Stack(
                        children: [
                          contentBody,
                          Positioned(
                            top: 0,
                            left: 0,
                            right: 0,
                            child: IgnorePointer(
                              child: _SheetHeaderFade(
                                color: resolvedTint,
                                opacity: fadeOpacity,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                    if (widget.footer != null)
                      DecoratedBox(
                        decoration: BoxDecoration(
                          border: Border(
                            top: BorderSide(
                              color: colorScheme.outlineVariant.withValues(
                                alpha: 0.5,
                              ),
                              width: 0.5,
                            ),
                          ),
                        ),
                        child: Padding(
                          padding: EdgeInsets.fromLTRB(
                            16,
                            12,
                            16,
                            12 + (_isCard ? 0.0 : bottomSafe),
                          ),
                          child: widget.footer!,
                        ),
                      )
                    else if (!_isCard && bottomSafe > 0)
                      SizedBox(height: bottomSafe),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );

    if (_isCard) {
      return Padding(
        padding: EdgeInsets.fromLTRB(
          12,
          12,
          12,
          12 + keyboardInset + bottomSafe,
        ),
        child: surface,
      );
    }

    return Padding(
      padding: EdgeInsets.only(bottom: keyboardInset),
      child: surface,
    );
  }
}

class _SheetHeader extends StatelessWidget {
  const _SheetHeader({
    this.title,
    this.subtitle,
    this.leading,
    required this.actions,
    required this.showCloseButton,
    required this.padding,
    required this.onClose,
  });

  final String? title;
  final String? subtitle;
  final Widget? leading;
  final List<Widget> actions;
  final bool showCloseButton;
  final EdgeInsetsGeometry padding;
  final VoidCallback onClose;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: padding,
      child: Row(
        children: [
          if (leading != null) ...[leading!, const SizedBox(width: 8)],
          if (title != null || subtitle != null)
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (title != null)
                    Text(
                      title!,
                      style: theme.textTheme.titleMedium?.copyWith(
                        fontWeight: FontWeight.w700,
                      ),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  if (subtitle != null)
                    Text(
                      subtitle!,
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: theme.colorScheme.onSurfaceVariant,
                      ),
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                    ),
                ],
              ),
            )
          else
            const Spacer(),
          ...actions,
          if (showCloseButton)
            IconButton(
              icon: const Icon(Symbols.close_rounded, size: 20),
              tooltip: context.l10n.common_close,
              onPressed: onClose,
            ),
        ],
      ),
    );
  }
}

/// 内容滚动后在面板顶部渲染的柔和渐隐遮罩。
class _SheetHeaderFade extends StatelessWidget {
  const _SheetHeaderFade({required this.color, required this.opacity});

  final Color color;
  final double opacity;

  @override
  Widget build(BuildContext context) {
    if (opacity <= 0.01) return const SizedBox.shrink();
    return Opacity(
      opacity: opacity,
      child: Container(
        height: 18,
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [color, color.withValues(alpha: 0)],
          ),
        ),
      ),
    );
  }
}
