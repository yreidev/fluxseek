import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:app_icons/app_icons.dart';
import 'package:common_ui/common_ui.dart';
import 'package:flutter/physics.dart';
import 'package:m3e_ui/m3e_ui.dart';
import 'package:material_ui/material_ui.dart';

import '../../l10n/s.dart';
import '../../models/category.dart';
import '../../services/draft_controller.dart';
import '../../theme/theme_style.dart';
import '../../utils/dialog_utils.dart';
import '../../utils/platform_utils.dart';
import '../common/category_selection_sheet.dart';
import '../common/tag_selection_sheet.dart';
import '../topic/topic_editor_helpers.dart';
import 'composer_chrome.dart';
import 'composer_draft_status.dart';

export 'composer_chrome.dart';
export 'composer_draft_restore_banner.dart';

/// 文档操作的统一图标规格。
class ComposerActionButton extends StatelessWidget {
  const ComposerActionButton({
    super.key,
    required this.icon,
    required this.label,
    this.onPressed,
    this.busy = false,
    this.color,
  });

  final Object icon;
  final String label;
  final VoidCallback? onPressed;
  final bool busy;
  final Color? color;

  static ButtonStyle get buttonStyle => IconButton.styleFrom(
    minimumSize: const Size(44, 44),
    maximumSize: const Size(44, 44),
    visualDensity: VisualDensity.standard,
    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
  );

  @override
  Widget build(BuildContext context) => IconButton(
    tooltip: label,
    onPressed: onPressed,
    color: color,
    constraints: const BoxConstraints.tightFor(width: 44, height: 44),
    padding: const EdgeInsets.all(10),
    style: buttonStyle,
    icon: busy
        ? const SizedBox.square(
            dimension: 18,
            child: CircularProgressIndicator(strokeWidth: 2),
          )
        : AppIcon(icon, size: 21),
  );
}

/// 顶栏胶囊：顶栏只有渐隐遮罩、没有实底，返回键、标题和操作落在实色胶囊
/// 上，内容从下面滚过时仍然清楚。内容滚到顶栏下面时胶囊再浮起（加阴影），
/// 阴影跟随主题的阴影开关，关闭时改用发丝描边勾出轮廓。
class ComposerBarCapsule extends StatelessWidget {
  const ComposerBarCapsule({
    super.key,
    required this.child,
    this.padding = EdgeInsets.zero,
    this.height = defaultHeight,
  });

  /// 与提交键的触控外框同高，胶囊内的 44px 图标按钮上下各留 2px
  static const double defaultHeight = 48;

  final Widget child;
  final EdgeInsetsGeometry padding;
  final double height;

  @override
  Widget build(BuildContext context) {
    final scrolledUnder = ComposerChromeScope.scrolledUnderOf(context);
    if (scrolledUnder == null) return _build(context, 1);
    final animate =
        !(MediaQuery.disableAnimationsOf(context) ||
            MediaQuery.reduceMotionOf(context));
    return ValueListenableBuilder<bool>(
      valueListenable: scrolledUnder,
      builder: (context, under, _) => TweenAnimationBuilder<double>(
        tween: Tween(end: under ? 1 : 0),
        duration: animate ? const Duration(milliseconds: 180) : Duration.zero,
        curve: Curves.easeOutCubic,
        builder: (context, t, _) => _build(context, t),
      ),
    );
  }

  /// [t]：0 静止、1 浮起（只影响阴影 / 描边，底色始终保留）
  Widget _build(BuildContext context, double t) {
    final colors = Theme.of(context).colorScheme;
    final shadows = context.themeStyle.shadows;
    return Material(
      color: colors.surfaceContainerHigh,
      shape: RoundedSuperellipseBorder(
        borderRadius: context.shapes.borderRadius(9999),
        side: shadows
            ? BorderSide.none
            : BorderSide(color: colors.outlineVariant.withValues(alpha: t)),
      ),
      clipBehavior: Clip.antiAlias,
      elevation: shadows ? 2 * t : 0,
      shadowColor: Colors.black26,
      animationDuration: Duration.zero,
      child: SizedBox(
        height: height,
        child: Padding(
          padding: padding,
          child: Center(widthFactor: 1, child: child),
        ),
      ),
    );
  }
}

/// 编辑页的布局网格，顶栏与正文共用（1:1 对齐 FluxDO）。
class ComposerPageGrid {
  const ComposerPageGrid._({
    required this.expanded,
    required this.hasBack,
    required this.backStart,
    required this.titleStart,
    required this.contentStart,
    required this.end,
  });

  factory ComposerPageGrid.of(BuildContext context) {
    final width = MediaQuery.sizeOf(context).width;
    final hasBack = ModalRoute.of(context)?.impliesAppBarDismissal ?? false;
    double after(double start) => hasBack ? start + _backSize + _gap : start;
    if (width >= expandedWidth) {
      return ComposerPageGrid._(
        expanded: true,
        hasBack: hasBack,
        backStart: _expandedMargin,
        titleStart: after(_expandedMargin),
        contentStart: _expandedMargin,
        end: _expandedMargin,
      );
    }
    if (PlatformUtils.isDesktop) {
      final gutter = ComposerReadingGutter.pageGutter(width);
      return ComposerPageGrid._(
        expanded: false,
        hasBack: hasBack,
        backStart: (gutter - _backSize) / 2,
        titleStart: gutter,
        contentStart: gutter,
        end: _compactMargin,
      );
    }
    return ComposerPageGrid._(
      expanded: false,
      hasBack: hasBack,
      backStart: _compactMargin,
      titleStart: after(_compactMargin),
      contentStart: _compactMargin,
      end: _compactMargin,
    );
  }

  static const double expandedWidth =
      ComposerReadingGutter.expandedControlWidth;
  static const double _compactMargin = 16;
  static const double _expandedMargin = 24;
  static const double _backSize = ComposerBarCapsule.defaultHeight;
  static const double _gap = 8;

  /// 宽屏：分类 / 标签内联进顶栏，不再单占一行
  final bool expanded;
  final bool hasBack;

  /// 返回键胶囊左缘
  final double backStart;

  /// 标题胶囊左缘
  final double titleStart;

  /// 顶栏第二行（窄屏桌面的分类 / 标签）左缘
  final double contentStart;

  /// 顶栏右边距
  final double end;

  Widget? get leading => hasBack
      ? Padding(
          padding: EdgeInsetsDirectional.only(start: backStart),
          child: const Align(
            alignment: AlignmentDirectional.centerStart,
            child: ComposerBarBack(),
          ),
        )
      : null;

  double? get leadingWidth => hasBack ? titleStart : null;
  double get titleSpacing => hasBack ? 0 : titleStart;
}

/// 顶栏的返回 / 关闭键，单独一块圆形胶囊。
class ComposerBarBack extends StatelessWidget {
  const ComposerBarBack({super.key});

  @override
  Widget build(BuildContext context) {
    final route = ModalRoute.of(context);
    final close = route is PageRoute && route.fullscreenDialog;
    return ComposerBarCapsule(
      padding: const EdgeInsets.symmetric(horizontal: 2),
      child: close
          ? CloseButton(style: ComposerActionButton.buttonStyle)
          : BackButton(style: ComposerActionButton.buttonStyle),
    );
  }
}

/// 顶栏的页面标题胶囊。
class ComposerBarTitle extends StatelessWidget {
  const ComposerBarTitle({super.key, required this.child});

  static const EdgeInsets padding = EdgeInsets.symmetric(horizontal: 16);

  final Widget child;

  @override
  Widget build(BuildContext context) =>
      ComposerBarCapsule(padding: padding, child: child);
}

/// 预览 / 退出预览切换按钮。
class ComposerPreviewButton extends StatelessWidget {
  const ComposerPreviewButton({
    super.key,
    required this.previewing,
    required this.onPressed,
  });

  final bool previewing;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) => ComposerActionButton(
    icon: previewing ? AppIcons.edit : AppIcons.openBook,
    label: previewing
        ? context.l10n.common_exitPreview
        : context.l10n.common_preview,
    onPressed: onPressed,
  );
}

/// 正圆提交按钮。进入提交状态后播放纸飞机起飞动效（或直接显示忙碌环）。
class ComposerSubmitButton extends StatefulWidget {
  const ComposerSubmitButton({
    super.key,
    required this.label,
    required this.onPressed,
    required this.busy,
    this.icon,
    this.animateFlight = true,
    this.compact = false,
  });

  final String label;
  final VoidCallback? onPressed;
  final bool busy;
  final bool compact;
  final bool animateFlight;
  final IconData? icon;

  @override
  State<ComposerSubmitButton> createState() => _ComposerSubmitButtonState();
}

class _ComposerSubmitButtonState extends State<ComposerSubmitButton>
    with SingleTickerProviderStateMixin {
  late final _flight = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 260),
    value: widget.busy ? 1 : 0,
  );
  bool _animate = true;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _animate =
        !(MediaQuery.disableAnimationsOf(context) ||
            MediaQuery.reduceMotionOf(context)) &&
        M3eFlags.of(context).enabled;
    if (!_animate) _flight.value = widget.busy ? 1 : 0;
  }

  @override
  void didUpdateWidget(covariant ComposerSubmitButton oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!widget.busy) {
      _flight.value = 0;
    } else if (!oldWidget.busy) {
      if (_animate && widget.animateFlight && widget.icon == null) {
        _flight.forward(from: 0);
      } else {
        _flight.value = 1;
      }
    } else if (oldWidget.icon != widget.icon) {
      _flight.value = 1;
    }
  }

  @override
  void dispose() {
    _flight.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final size = widget.compact ? 36.0 : 40.0;
    return Tooltip(
      message: widget.label,
      excludeFromSemantics: true,
      child: SizedBox.square(
        dimension: kMinInteractiveDimension,
        child: Center(
          child: FilledButton(
            key: const ValueKey('composer-header-submit'),
            onPressed: widget.busy ? null : widget.onPressed,
            style: FilledButton.styleFrom(
              minimumSize: Size.square(size),
              maximumSize: Size.square(size),
              fixedSize: Size.square(size),
              visualDensity: VisualDensity.standard,
              tapTargetSize: MaterialTapTargetSize.padded,
              padding: EdgeInsets.zero,
              shape: RoundedSuperellipseBorder(
                borderRadius: context.shapes.borderRadius(9999),
              ),
              disabledBackgroundColor: widget.busy ? colors.primary : null,
              disabledForegroundColor: widget.busy ? colors.onPrimary : null,
            ),
            child: Semantics(
              label: widget.label,
              child: ExcludeSemantics(
                child: AnimatedBuilder(
                  animation: _flight,
                  builder: (context, _) {
                    final progress = widget.busy ? _flight.value : 0.0;
                    return SizedBox.square(
                      dimension: size,
                      child: ClipOval(
                        child: Stack(
                          alignment: Alignment.center,
                          children: [
                            if (!widget.busy || progress < 1)
                              Opacity(
                                opacity:
                                    1 -
                                    const Interval(
                                      .35,
                                      .95,
                                      curve: Curves.easeIn,
                                    ).transform(progress),
                                child: Transform.translate(
                                  key: const ValueKey('composer-submit-flight'),
                                  offset:
                                      const Offset(26, -26) *
                                      Curves.easeInQuad.transform(progress),
                                  child: AppIcon(
                                    widget.icon ?? AppIcons.paperPlane,
                                    size: 21,
                                  ),
                                ),
                              ),
                            if (widget.busy)
                              Opacity(
                                opacity: const Interval(
                                  .65,
                                  1,
                                ).transform(progress),
                                child: SizedBox.square(
                                  dimension: 18,
                                  child: CircularProgressIndicator(
                                    color: colors.onPrimary,
                                    strokeWidth: 2,
                                  ),
                                ),
                              ),
                          ],
                        ),
                      ),
                    );
                  },
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// 创建页与编辑页共用的顶栏胶囊操作区（预览 + 更多菜单含本地草稿状态/舍弃 + 圆形提交键）。
class ComposerHeaderActions extends StatelessWidget {
  const ComposerHeaderActions({
    super.key,
    required this.submitLabel,
    required this.onSubmit,
    required this.previewing,
    required this.onTogglePreview,
    this.submitIcon,
    this.submitting = false,
    this.showDiscard = false,
    this.onDiscard,
    this.draftStatus,
    this.isLocalOnly = true,
    this.floating = true,
    this.endInset = 16,
  });

  final String submitLabel;
  final IconData? submitIcon;
  final VoidCallback? onSubmit;
  final bool submitting;
  final bool previewing;
  final VoidCallback? onTogglePreview;
  final bool showDiscard;
  final VoidCallback? onDiscard;
  final ValueNotifier<DraftSaveStatus>? draftStatus;
  final bool isLocalOnly;
  final bool floating;
  final double endInset;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final hasMenu = draftStatus != null || showDiscard;

    final buttons = <Widget>[
      if (onTogglePreview != null)
        ComposerPreviewButton(
          key: const ValueKey('composer-header-preview-inline'),
          previewing: previewing,
          onPressed: onTogglePreview,
        ),
      if (hasMenu)
        SwipeDismissiblePopupMenuButton<String>(
          key: const ValueKey('composer-header-more'),
          tooltip: context.l10n.readerEditorUx_composerMore,
          requestFocus: PlatformUtils.isDesktop,
          position: PopupMenuPosition.under,
          offset: const Offset(0, 4),
          icon: draftStatus == null
              ? const Icon(Symbols.more_horiz_rounded, size: 21)
              : ComposerDraftAttention(
                  statusNotifier: draftStatus!,
                  child: const Icon(Symbols.more_horiz_rounded, size: 21),
                ),
          style: ComposerActionButton.buttonStyle,
          onSelected: (value) {
            if (value == 'discard') onDiscard?.call();
          },
          itemBuilder: (ctx) => [
            if (draftStatus != null)
              PopupMenuItem<String>(
                enabled: false,
                child: ComposerDraftMenuEntry(
                  statusNotifier: draftStatus!,
                  isLocalOnly: isLocalOnly,
                ),
              ),
            if (draftStatus != null && showDiscard) const PopupMenuDivider(),
            if (showDiscard)
              PopupMenuItem<String>(
                key: const ValueKey('composer-header-discard'),
                value: 'discard',
                enabled: onDiscard != null,
                child: Row(
                  children: [
                    Icon(
                      Symbols.delete_rounded,
                      size: 20,
                      color: onDiscard != null ? theme.colorScheme.error : null,
                    ),
                    const SizedBox(width: 12),
                    Flexible(
                      child: Text(
                        ctx.l10n.readerEditorUx_composerDiscardAction,
                        style: onDiscard != null
                            ? TextStyle(color: theme.colorScheme.error)
                            : null,
                      ),
                    ),
                  ],
                ),
              ),
          ],
        ),
    ];

    final submit = ComposerSubmitButton(
      label: submitLabel,
      icon: submitIcon,
      busy: submitting,
      onPressed: onSubmit,
      compact: floating,
    );

    return TextFieldTapRegion(
      child: Padding(
        padding: EdgeInsets.only(right: endInset),
        child: floating
            ? ComposerBarCapsule(
                padding: const EdgeInsetsDirectional.only(start: 2),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [...buttons, submit],
                ),
              )
            : Row(
                mainAxisSize: MainAxisSize.min,
                spacing: 8,
                children: [...buttons, submit],
              ),
      ),
    );
  }
}

/// 预览覆盖当前编辑器，保留其输入状态、选区与撤销历史；临界阻尼弹簧光学模糊过渡（1:1 FluxDO）。
class ComposerPreviewPane extends StatefulWidget {
  const ComposerPreviewPane({
    super.key,
    required this.previewing,
    required this.editor,
    required this.preview,
    this.duration = const Duration(milliseconds: 360),
    this.maxBlurSigma = 7.0,
    this.enterInitialScale = 0.985,
  });

  final bool previewing;
  final Widget editor;
  final Widget preview;
  final Duration duration;
  final double maxBlurSigma;
  final double enterInitialScale;

  @override
  State<ComposerPreviewPane> createState() => _ComposerPreviewPaneState();
}

class _ComposerPreviewPaneState extends State<ComposerPreviewPane>
    with SingleTickerProviderStateMixin {
  static const Tolerance _kTolerance = Tolerance(
    distance: 0.001,
    velocity: 0.001,
  );

  late final AnimationController _anim = AnimationController.unbounded(
    vsync: this,
    value: widget.previewing ? 1.0 : 0.0,
  )..addStatusListener(_onStatusChanged);

  bool _keepPreviewMounted = false;

  @override
  void initState() {
    super.initState();
    _keepPreviewMounted = widget.previewing;
  }

  SpringDescription get _spring {
    final response = (widget.duration.inMicroseconds / 1000000.0).clamp(
      0.12,
      1.0,
    );
    final omega = 2 * math.pi / response;
    return SpringDescription.withDampingRatio(
      mass: 1.0,
      stiffness: omega * omega,
      ratio: 1.0,
    );
  }

  @override
  void didUpdateWidget(covariant ComposerPreviewPane oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.previewing == widget.previewing) return;

    final disableAnimations =
        widget.duration == Duration.zero ||
        (mounted && isReducedMotionEnabled(context));
    final target = widget.previewing ? 1.0 : 0.0;
    if (widget.previewing) {
      _keepPreviewMounted = true;
    }
    if (disableAnimations) {
      _anim.stop();
      _anim.value = target;
      if (!widget.previewing) {
        _keepPreviewMounted = false;
      }
      return;
    }
    final velocity = _anim.velocity;
    _anim.animateWith(
      SpringSimulation(
        _spring,
        _anim.value.clamp(0.0, 1.0),
        target,
        velocity,
        tolerance: _kTolerance,
      ),
    );
  }

  void _onStatusChanged(AnimationStatus status) {
    if (status == AnimationStatus.completed ||
        status == AnimationStatus.dismissed) {
      if (!widget.previewing && _anim.value <= 0.005) {
        _anim.value = 0.0;
        if (_keepPreviewMounted) {
          setState(() => _keepPreviewMounted = false);
        }
      } else if (widget.previewing && _anim.value >= 0.995) {
        _anim.value = 1.0;
        setState(() {});
      }
    }
  }

  @override
  void dispose() {
    _anim.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final reduceMotion = isReducedMotionEnabled(context);
    final allowBlur = isBlurTransitionEnabled(context);
    final editorOffstage = widget.previewing && _anim.value >= 0.999;
    final showPreview = widget.previewing || _keepPreviewMounted;
    return SafeArea(
      top: false,
      bottom: false,
      child: ClipRect(
        child: Stack(
          fit: StackFit.expand,
          children: [
            Offstage(
              offstage: editorOffstage,
              child: TickerMode(
                enabled: !widget.previewing,
                child: ExcludeFocus(
                  excluding: widget.previewing,
                  child: IgnorePointer(
                    ignoring: widget.previewing,
                    child: AnimatedBuilder(
                      animation: _anim,
                      builder: (context, child) {
                        final p = _anim.value.clamp(0.0, 1.0);
                        final settling =
                            !reduceMotion && p > 0.001 && p < 0.999;
                        final opacity = (1.0 - Curves.easeIn.transform(p))
                            .clamp(0.0, 1.0);
                        final sigma = allowBlur && settling
                            ? widget.maxBlurSigma * p
                            : 0.0;
                        final scale = settling
                            ? widget.enterInitialScale +
                                  (1.0 - widget.enterInitialScale) * (1.0 - p)
                            : 1.0;
                        return Transform.scale(
                          scale: scale,
                          filterQuality: settling ? FilterQuality.medium : null,
                          child: ImageFiltered(
                            enabled: sigma > kBlurTransitionDisableThreshold,
                            imageFilter: ui.ImageFilter.blur(
                              sigmaX: sigma,
                              sigmaY: sigma,
                              tileMode: ui.TileMode.clamp,
                            ),
                            child: Opacity(opacity: opacity, child: child),
                          ),
                        );
                      },
                      child: widget.editor,
                    ),
                  ),
                ),
              ),
            ),
            if (showPreview)
              IgnorePointer(
                ignoring: !widget.previewing,
                child: AnimatedBuilder(
                  animation: _anim,
                  builder: (context, child) {
                    final p = _anim.value.clamp(0.0, 1.0);
                    final settling = !reduceMotion && p > 0.001 && p < 0.999;
                    final opacity = Curves.easeOut
                        .transform((p / 0.55).clamp(0.0, 1.0))
                        .clamp(0.0, 1.0);
                    final sigma = allowBlur && settling
                        ? widget.maxBlurSigma * (1.0 - p)
                        : 0.0;
                    final scale = settling
                        ? widget.enterInitialScale +
                              (1.0 - widget.enterInitialScale) * p
                        : 1.0;
                    return Transform.scale(
                      scale: scale,
                      filterQuality: settling ? FilterQuality.medium : null,
                      child: ImageFiltered(
                        enabled: sigma > kBlurTransitionDisableThreshold,
                        imageFilter: ui.ImageFilter.blur(
                          sigmaX: sigma,
                          sigmaY: sigma,
                          tileMode: ui.TileMode.clamp,
                        ),
                        child: Opacity(opacity: opacity, child: child),
                      ),
                    );
                  },
                  child: widget.preview,
                ),
              ),
          ],
        ),
      ),
    );
  }
}

/// 编辑器分类 / 标签属性条：
/// - 桌面端（[floating] = true）：与顶栏一致的实色胶囊内联分类 + 标签；
/// - 移动端：嵌入工具岛第一行左侧，紧凑圆角芯片常驻可见可改。
class ComposerMetaBar extends StatelessWidget {
  const ComposerMetaBar({
    super.key,
    required this.category,
    required this.categories,
    required this.onCategorySelected,
    this.showTags = true,
    required this.selectedTags,
    required this.allTags,
    required this.onTagsChanged,
    this.enabled = true,
    this.floating = false,
  });

  final Category? category;
  final List<Category> categories;
  final ValueChanged<Category> onCategorySelected;
  final bool showTags;
  final List<String> selectedTags;
  final List<String> allTags;
  final ValueChanged<List<String>> onTagsChanged;
  final bool enabled;
  final bool floating;

  static const double _floatingHeight = 36;

  Future<void> _pickCategory(BuildContext context) async {
    if (categories.isEmpty) return;
    final result = await showAppBottomSheet<Category>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: Colors.transparent,
      builder: (_) => CategorySelectionSheet(
        categories: categories,
        selectedCategory: category,
      ),
    );
    if (context.mounted && result != null) onCategorySelected(result);
  }

  List<String> _availableTags() {
    if (category == null) return allTags;
    final c = category!;
    if (c.allowedTags.isEmpty && c.allowedTagGroups.isEmpty) return allTags;
    return allTags.where((tag) {
      if (c.allowedTags.contains(tag)) return true;
      if (c.allowGlobalTags) return true;
      return false;
    }).toList();
  }

  Future<void> _pickTags(BuildContext context) async {
    final result = await showAppBottomSheet<List<String>>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: Colors.transparent,
      builder: (_) => TagSelectionSheet(
        categoryId: category?.id,
        availableTags: _availableTags(),
        selectedTags: selectedTags,
        maxTags: 5,
        minTags: category?.minimumRequiredTags ?? 0,
        filterForInput: true,
      ),
    );
    if (context.mounted && result != null) onTagsChanged(result);
  }

  Widget _pill(
    BuildContext context,
    ThemeData theme, {
    required List<Widget> children,
    required VoidCallback onTap,
    Color? borderColor,
    String? tooltip,
    Key? key,
  }) {
    if (floating) {
      final segment = InkWell(
        key: key,
        onTap: enabled ? onTap : null,
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: _floatingHeight),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12),
            child: Row(mainAxisSize: MainAxisSize.min, children: children),
          ),
        ),
      );
      return tooltip == null
          ? segment
          : Tooltip(message: tooltip, child: segment);
    }

    final pillRadius = context.shapes.borderRadius(11);
    final pill = Material(
      key: key,
      color: theme.colorScheme.surfaceContainerHighest.withValues(alpha: .46),
      clipBehavior: Clip.antiAlias,
      shape: RoundedSuperellipseBorder(
        borderRadius: pillRadius,
        side: borderColor == null
            ? BorderSide.none
            : BorderSide(color: borderColor, width: .8),
      ),
      child: InkWell(
        onTap: enabled ? onTap : null,
        customBorder: RoundedSuperellipseBorder(borderRadius: pillRadius),
        child: SizedBox(
          height: 30,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 9),
            child: Row(mainAxisSize: MainAxisSize.min, children: children),
          ),
        ),
      ),
    );
    return tooltip == null ? pill : Tooltip(message: tooltip, child: pill);
  }

  Widget _categoryPill(BuildContext context, ThemeData theme) {
    if (category == null) {
      return _pill(
        context,
        theme,
        key: const ValueKey('composer-category-chip'),
        tooltip: S.current.topic_selectCategory,
        onTap: () => _pickCategory(context),
        borderColor: theme.colorScheme.primary.withValues(alpha: 0.5),
        children: [
          Flexible(
            child: Text(
              S.current.topic_selectCategory,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.labelMedium?.copyWith(
                color: context.emphasis.accent,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
          Icon(
            Symbols.arrow_drop_down_rounded,
            size: 16,
            color: context.emphasis.accent,
          ),
        ],
      );
    }
    final color = parseHexColor(category!.color);
    return _pill(
      context,
      theme,
      key: const ValueKey('composer-category-chip'),
      tooltip: category!.name,
      onTap: () => _pickCategory(context),
      children: [
        buildColorDot(color),
        const SizedBox(width: 6),
        Flexible(
          child: Text(
            category!.name,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: theme.textTheme.labelMedium?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
              fontWeight: FontWeight.w600,
            ),
          ),
        ),
        const SizedBox(width: 2),
        Icon(
          Symbols.arrow_drop_down_rounded,
          size: 16,
          color: theme.colorScheme.onSurfaceVariant,
        ),
      ],
    );
  }

  Widget _tagsPill(BuildContext context, ThemeData theme) {
    final minTags = category?.minimumRequiredTags ?? 0;
    final groupsSatisfied =
        !(category != null &&
            category!.requiredTagGroups.isNotEmpty &&
            selectedTags.isEmpty);
    final satisfied = selectedTags.length >= minTags && groupsSatisfied;

    final String label;
    if (selectedTags.isEmpty) {
      label = satisfied
          ? S.current.readerEditorUx_composerTagsTrigger
          : S.current.topic_minTagsRequired(minTags > 0 ? minTags : 1);
    } else if (floating) {
      final shown = selectedTags.take(2).map((t) => '#$t').join(' ');
      final more = selectedTags.length - 2;
      label = more > 0 ? '$shown +$more' : shown;
    } else {
      label = selectedTags.length == 1
          ? '#${selectedTags.first}'
          : '#${selectedTags.first} +${selectedTags.length - 1}';
    }

    final color = satisfied
        ? theme.colorScheme.onSurfaceVariant
        : theme.colorScheme.error;

    return _pill(
      context,
      theme,
      key: const ValueKey('composer-tags-chip'),
      tooltip: selectedTags.isEmpty
          ? S.current.topic_addTags
          : selectedTags.map((t) => '#$t').join(' '),
      onTap: () => _pickTags(context),
      borderColor: satisfied
          ? null
          : theme.colorScheme.error.withValues(alpha: 0.5),
      children: [
        Icon(
          selectedTags.isEmpty ? Symbols.add_rounded : Symbols.sell_rounded,
          size: 14,
          color: color,
        ),
        const SizedBox(width: 4),
        Flexible(
          child: Text(
            label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: theme.textTheme.labelMedium?.copyWith(color: color),
          ),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    if (categories.isEmpty && !showTags) return const SizedBox.shrink();

    final row = Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (categories.isNotEmpty) Flexible(child: _categoryPill(context, theme)),
        if (categories.isNotEmpty && showTags)
          floating
              ? SizedBox(
                  height: 18,
                  child: VerticalDivider(
                    width: 1,
                    thickness: 0.8,
                    color: theme.colorScheme.outlineVariant.withValues(
                      alpha: 0.5,
                    ),
                  ),
                )
              : const SizedBox(width: 6),
        if (showTags) Flexible(child: _tagsPill(context, theme)),
      ],
    );

    if (floating) {
      return Opacity(
        opacity: enabled ? 1.0 : 0.55,
        child: ComposerBarCapsule(height: _floatingHeight, child: row),
      );
    }

    return Opacity(
      opacity: enabled ? 1.0 : 0.55,
      child: Align(
        alignment: AlignmentDirectional.centerStart,
        child: SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (categories.isNotEmpty) _categoryPill(context, theme),
              if (categories.isNotEmpty && showTags) const SizedBox(width: 6),
              if (showTags) _tagsPill(context, theme),
            ],
          ),
        ),
      ),
    );
  }
}
