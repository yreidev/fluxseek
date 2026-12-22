import 'dart:math' as math;

import 'package:app_icons/app_icons.dart';
import 'package:common_ui/common_ui.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../l10n/s.dart';
import '../../../models/topic.dart';
import '../../../theme/theme_style.dart';
import '../../../utils/dialog_utils.dart';
import '../../../utils/responsive.dart';
import 'topic_floating_bar_edge.dart';
import 'topic_timeline.dart';

/// 话题底栏尺寸契约（列表留白与悬浮定位统一从这里推导）
class TopicBottomBarMetrics {
  TopicBottomBarMetrics._();

  static const double contentHeight = 56.0;
  static const double progressLineHeight = 2.0;
  static const double floatingMargin = 16.0;
  static const double mobileFloatingMargin = 10.0;
  static const double mobileBottomMargin = 8.0;
  static const double floatingRadius = 24.0;
  static const double floatingMaxWidth = 760.0;
  static const double gap = 12.0;
  static const Duration motionDuration = Duration(milliseconds: 220);
  static const Curve motionCurve = Curves.easeOutCubic;

  static bool isFloating(BuildContext context) => !Responsive.isMobile(context);

  static RoundedSuperellipseBorder floatingShape(BuildContext context) =>
      RoundedSuperellipseBorder(
        borderRadius: context.shapes.borderRadius(floatingRadius),
      );

  static double occupiedHeight(BuildContext context) {
    final bottomPadding = MediaQuery.paddingOf(context).bottom;
    if (isFloating(context)) {
      return contentHeight + floatingMargin + bottomPadding;
    }
    return contentHeight + mobileBottomMargin + bottomPadding;
  }

  static double collapsedBase(BuildContext context) {
    final bottomPadding = MediaQuery.paddingOf(context).bottom;
    return progressLineHeight + bottomPadding;
  }
}

/// 话题底栏回复入口状态
enum TopicReplyEntryState {
  reply,
  login,
  closed,
  noPermission;

  bool get interactive => this == reply || this == login;
}

/// 话题底栏行为偏好（本地持久化）
class TopicBottomBarPrefs {
  TopicBottomBarPrefs._();

  static const String autoHideKey = 'pref_topic_bottom_bar_auto_hide';

  static Future<bool> loadAutoHide() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getBool(autoHideKey) ?? true;
  }

  static Future<void> saveAutoHide(bool enabled) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(autoHideKey, enabled);
  }
}

/// 话题详情页底部玻璃悬浮操作栏（严格适配 NodeSeek 1-based 楼层与分页模型）
///
/// 特性：
/// - `GlassSurface(recipe: GlassRecipe.toolbar)` + 超椭圆悬浮胶囊轮廓
/// - `TopicFloatingBarEdge` 沿超椭圆顶肩平滑弯曲的阅读进度描边（含上次阅读标记点）
/// - 横向拖动楼层选择器（含目标楼层预览摘要与页码）
/// - 离开顶部时显示回到顶部按钮
/// - 内联快捷回复入口（含草稿指示）、目录入口（有标题时展示）、筛选与更多菜单
/// - 可选"下滑自动隐藏底栏"开关（持久化至 SharedPreferences）
class TopicBottomBar extends StatefulWidget {
  final int currentFloor;
  final int totalFloors;
  final int? lastReadFloor;
  final List<Post> loadedPosts;
  final bool showScrollToTop;
  final bool autoHideEnabled;
  final ValueChanged<bool>? onAutoHideChanged;
  final ValueChanged<int>? onScrubCommitFloor;
  final VoidCallback? onProgressTap;
  final VoidCallback? onScrollToTop;
  final VoidCallback? onShare;
  final VoidCallback? onShareAsImage;
  final VoidCallback? onShareMultiPostImage;
  final VoidCallback? onExport;
  final VoidCallback? onOpenInBrowser;
  final VoidCallback? onOpenPureReading;
  final VoidCallback? onQuickReplyTap;
  final TopicReplyEntryState replyEntryState;
  final ValueNotifier<String>? draftTextListenable;
  final GlobalKey? replyEntryKey;
  final bool hasSummary;
  final bool isSummaryMode;
  final bool isAuthorOnlyMode;
  final bool isTopLevelMode;
  final bool isLoading;
  final VoidCallback? onShowTopReplies;
  final VoidCallback? onShowAuthorOnly;
  final VoidCallback? onShowTopLevelReplies;
  final VoidCallback? onCancelFilter;
  final bool isPrivateMessage;
  final bool hasToc;
  final VoidCallback? onOpenToc;

  const TopicBottomBar({
    super.key,
    this.currentFloor = 1,
    this.totalFloors = 1,
    this.lastReadFloor,
    this.loadedPosts = const [],
    this.showScrollToTop = true,
    this.autoHideEnabled = true,
    this.onAutoHideChanged,
    this.onScrubCommitFloor,
    this.onProgressTap,
    this.onScrollToTop,
    this.onShare,
    this.onShareAsImage,
    this.onShareMultiPostImage,
    this.onExport,
    this.onOpenInBrowser,
    this.onOpenPureReading,
    this.onQuickReplyTap,
    this.replyEntryState = TopicReplyEntryState.reply,
    this.draftTextListenable,
    this.replyEntryKey,
    this.hasSummary = false,
    this.isSummaryMode = false,
    this.isAuthorOnlyMode = false,
    this.isTopLevelMode = false,
    this.isLoading = false,
    this.isPrivateMessage = false,
    this.onShowTopReplies,
    this.onShowAuthorOnly,
    this.onShowTopLevelReplies,
    this.onCancelFilter,
    this.hasToc = false,
    this.onOpenToc,
  });

  bool get _hasActiveFilter =>
      isSummaryMode || isAuthorOnlyMode || isTopLevelMode;

  @override
  State<TopicBottomBar> createState() => _TopicBottomBarState();
}

class _TopicBottomBarState extends State<TopicBottomBar> {
  int? _scrubFloor;
  double _scrubAccumulatedDx = 0.0;
  int _scrubStartFloor = 1;

  // 楼层计数器宽度测量缓存，防止滚动时宽度抖动
  _CounterCacheKey? _cachedCounterKey;
  double _cachedCounterWidth = 56.0;

  // 悬浮胶囊顶肩弧长缓存，仅在尺寸或形状变化时重算
  (Size, RoundedSuperellipseBorder)? _cachedEdgeKey;
  TopicFloatingBarEdge? _cachedEdge;

  int get _safeTotal => math.max(1, widget.totalFloors);
  int get _displayFloor =>
      (_scrubFloor ?? widget.currentFloor).clamp(1, _safeTotal);

  TopicFloatingBarEdge _edgeFor(Size size, RoundedSuperellipseBorder shape) {
    final key = (size, shape);
    if (_cachedEdgeKey == key && _cachedEdge != null) {
      return _cachedEdge!;
    }
    _cachedEdgeKey = key;
    return _cachedEdge = TopicFloatingBarEdge(size, shape);
  }

  double _measureCounterWidth(BuildContext context, ThemeData theme) {
    final scaler = MediaQuery.textScalerOf(context);
    final style = theme.textTheme.labelMedium?.copyWith(
      fontWeight: FontWeight.w700,
      fontFeatures: const [FontFeature.tabularFigures()],
    );
    final key = _CounterCacheKey(
      total: _safeTotal,
      scale: scaler.scale(1.0),
      fontSize: style?.fontSize ?? 12.0,
    );
    if (key == _cachedCounterKey) return _cachedCounterWidth;

    final maxDigits = '$_safeTotal'.length;
    final sample = '${'8' * maxDigits}/$_safeTotal';
    final painter = TextPainter(
      text: TextSpan(text: sample, style: style),
      textDirection: TextDirection.ltr,
      textScaler: scaler,
    )..layout();
    _cachedCounterKey = key;
    _cachedCounterWidth = math.max(40.0, painter.width + 16.0);
    painter.dispose();
    return _cachedCounterWidth;
  }

  void _onScrubStart(DragStartDetails details) {
    if (_safeTotal <= 1 || widget.onScrubCommitFloor == null) return;
    _scrubStartFloor = widget.currentFloor.clamp(1, _safeTotal);
    _scrubAccumulatedDx = 0.0;
    setState(() => _scrubFloor = _scrubStartFloor);
  }

  void _onScrubUpdate(DragUpdateDetails details, double barWidth) {
    if (_scrubFloor == null || _safeTotal <= 1) return;
    _scrubAccumulatedDx += details.delta.dx;
    final effectiveWidth = math.max(120.0, barWidth - 64.0);
    final fractionDelta = _scrubAccumulatedDx / effectiveWidth;
    final startFraction = TopicTimelineMath.floorToFraction(
      _scrubStartFloor,
      _safeTotal,
    );
    final nextFloor = TopicTimelineMath.fractionToFloor(
      startFraction + fractionDelta,
      _safeTotal,
    );
    if (nextFloor != _scrubFloor) {
      HapticFeedback.selectionClick();
      setState(() => _scrubFloor = nextFloor);
    }
  }

  void _onScrubEnd(DragEndDetails details) {
    final target = _scrubFloor;
    if (target == null) return;
    setState(() => _scrubFloor = null);
    if (target != widget.currentFloor) {
      widget.onScrubCommitFloor?.call(target);
    }
  }

  void _onScrubCancel() {
    if (_scrubFloor != null) {
      setState(() => _scrubFloor = null);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final floating = TopicBottomBarMetrics.isFloating(context);
    final bottomPadding = MediaQuery.paddingOf(context).bottom;
    final pillShape = TopicBottomBarMetrics.floatingShape(context);
    final horizontalMargin = floating
        ? TopicBottomBarMetrics.floatingMargin
        : TopicBottomBarMetrics.mobileFloatingMargin;
    final bottomMargin = floating
        ? TopicBottomBarMetrics.floatingMargin
        : TopicBottomBarMetrics.mobileBottomMargin;
    final progress = _safeTotal > 1
        ? TopicTimelineMath.floorToFraction(_displayFloor, _safeTotal)
        : 1.0;
    final lastReadProgress =
        widget.lastReadFloor != null &&
            widget.lastReadFloor! >= 1 &&
            widget.lastReadFloor! <= _safeTotal &&
            _safeTotal > 1
        ? TopicTimelineMath.floorToFraction(widget.lastReadFloor!, _safeTotal)
        : null;

    final preview = _scrubFloor != null
        ? TopicTimelineMath.previewForFloor(_scrubFloor!, widget.loadedPosts)
        : null;
    final accent = _scrubFloor != null
        ? theme.colorScheme.tertiary
        : context.emphasis.selected;
    final trackColor = theme.colorScheme.outlineVariant.withValues(alpha: 0.45);
    final elevation = context.themeStyle.shadows ? (floating ? 4.0 : 3.0) : 0.0;

    return Stack(
      clipBehavior: Clip.none,
      alignment: Alignment.bottomCenter,
      children: [
        // 横向拖动时的楼层预览浮层
        if (preview != null)
          Positioned(
            bottom:
                TopicBottomBarMetrics.contentHeight +
                bottomMargin +
                bottomPadding +
                10,
            child: IgnorePointer(
              child: TopicFloorPreviewCard(preview: preview),
            ),
          ),
        // 主底栏：全屏统一超椭圆柔光玻璃胶囊 + 顶肩弯曲进度线
        Padding(
          padding: EdgeInsets.fromLTRB(
            horizontalMargin,
            0,
            horizontalMargin,
            bottomMargin + bottomPadding,
          ),
          child: ConstrainedBox(
            constraints: BoxConstraints(
              maxWidth: floating
                  ? TopicBottomBarMetrics.floatingMaxWidth
                  : double.infinity,
            ),
            child: LayoutBuilder(
              builder: (context, constraints) {
                final barWidth = constraints.maxWidth.isFinite
                    ? constraints.maxWidth
                    : MediaQuery.sizeOf(context).width;
                final isCompact = barWidth < 380;
                const barHeight = TopicBottomBarMetrics.contentHeight;
                final edge = _edgeFor(Size(barWidth, barHeight), pillShape);

                return GestureDetector(
                  behavior: HitTestBehavior.translucent,
                  onHorizontalDragStart: _onScrubStart,
                  onHorizontalDragUpdate: (d) => _onScrubUpdate(d, barWidth),
                  onHorizontalDragEnd: _onScrubEnd,
                  onHorizontalDragCancel: _onScrubCancel,
                  child: Material(
                    type: MaterialType.transparency,
                    elevation: elevation,
                    shadowColor: Colors.black26,
                    shape: pillShape,
                    clipBehavior: Clip.antiAlias,
                    child: GlassSurface(
                      recipe: GlassRecipe.toolbar,
                      shape: pillShape,
                      child: SizedBox(
                        height: barHeight,
                        child: Stack(
                          fit: StackFit.expand,
                          children: [
                            // 内容行
                            Padding(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 8,
                              ),
                              child: Row(
                                children: [
                                  // 回到顶部（仅离开顶部时展示）
                                  AnimatedSize(
                                    duration:
                                        TopicBottomBarMetrics.motionDuration,
                                    curve: TopicBottomBarMetrics.motionCurve,
                                    child: widget.showScrollToTop
                                        ? IconButton(
                                            visualDensity:
                                                VisualDensity.compact,
                                            onPressed: widget.onScrollToTop,
                                            icon: const Icon(
                                              Symbols.vertical_align_top_rounded,
                                              size: 20,
                                            ),
                                            tooltip: context
                                                .l10n
                                                .topicDetail_scrollToTop,
                                          )
                                        : const SizedBox.shrink(),
                                  ),
                                  // 快捷回复胶囊（主操作）
                                  if (widget.onQuickReplyTap != null)
                                    Expanded(
                                      child: _buildReplyCapsule(
                                        context,
                                        theme,
                                        compact: isCompact,
                                      ),
                                    )
                                  else
                                    const Spacer(),
                                  const SizedBox(width: 6),
                                  // 楼层与分页计数器（点击打开时间线，左右拖可切楼层）
                                  _buildFloorPill(
                                    context,
                                    theme,
                                    compact: isCompact,
                                  ),
                                  // 目录按钮（首帖含多级标题时展示）
                                  if (widget.hasToc && widget.onOpenToc != null)
                                    IconButton(
                                      visualDensity: VisualDensity.compact,
                                      onPressed: widget.onOpenToc,
                                      icon: const Icon(
                                        Symbols.toc_rounded,
                                        size: 20,
                                      ),
                                      tooltip: context.l10n.topicReader_toc,
                                    ),
                                  // 筛选按钮/激活状态
                                  if (widget._hasActiveFilter)
                                    _buildActiveFilterChip(context, theme)
                                  else
                                    _buildFilterMenuButton(context, theme),
                                  // 纯净阅读快捷按钮（非紧凑宽显示在底栏，窄屏在菜单中也有）
                                  if (!isCompact &&
                                      widget.onOpenPureReading != null)
                                    IconButton(
                                      visualDensity: VisualDensity.compact,
                                      onPressed: widget.onOpenPureReading,
                                      icon: const Icon(
                                        Symbols.auto_stories_rounded,
                                        size: 20,
                                      ),
                                      tooltip:
                                          context.l10n.topicReader_pureMode,
                                    ),
                                  // 更多/分享菜单
                                  _buildActionMenu(context, theme),
                                ],
                              ),
                            ),
                            // 沿超椭圆顶肩弯曲的阅读进度描边
                            Positioned.fill(
                              child: IgnorePointer(
                                child: CustomPaint(
                                  painter: TopicFloatingProgressPainter(
                                    edge: edge,
                                    progress: progress,
                                    activeColor: accent,
                                    trackColor: trackColor,
                                    lastReadProgress: lastReadProgress,
                                    markerColor: theme.colorScheme.tertiary,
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
              },
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildReplyCapsule(
    BuildContext context,
    ThemeData theme, {
    required bool compact,
  }) {
    final state = widget.replyEntryState;
    final (icon, label) = switch (state) {
      TopicReplyEntryState.login => (
        Symbols.login_rounded,
        context.l10n.topicReader_quickReplyLogin,
      ),
      TopicReplyEntryState.closed => (
        Symbols.lock_rounded,
        context.l10n.topicReader_quickReplyClosed,
      ),
      TopicReplyEntryState.noPermission => (
        Symbols.block_rounded,
        context.l10n.topicReader_quickReplyNoPermission,
      ),
      TopicReplyEntryState.reply => (
        Symbols.edit_rounded,
        context.l10n.topicReader_quickReplyHint,
      ),
    };
    final capsuleShape = RoundedSuperellipseBorder(
      borderRadius: BorderRadius.all(context.shapes.radius(9999)),
    );

    return Semantics(
      button: state.interactive,
      label: label,
      child: Material(
        color: state.interactive
            ? theme.colorScheme.surfaceContainerHighest.withValues(alpha: 0.65)
            : theme.colorScheme.surfaceContainerHighest.withValues(alpha: 0.32),
        shape: capsuleShape,
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          key: widget.replyEntryKey,
          customBorder: capsuleShape,
          onTap: state.interactive ? widget.onQuickReplyTap : null,
          child: SizedBox(
            height: 38,
            child: Padding(
              padding: EdgeInsets.symmetric(horizontal: compact ? 10 : 12),
              child: Row(
                children: [
                  Icon(
                    icon,
                    size: 16,
                    color: state.interactive
                        ? theme.colorScheme.onSurfaceVariant
                        : theme.colorScheme.outline,
                  ),
                  const SizedBox(width: 6),
                  Expanded(
                    child:
                        widget.draftTextListenable != null &&
                            state == TopicReplyEntryState.reply
                        ? ValueListenableBuilder<String>(
                            valueListenable: widget.draftTextListenable!,
                            builder: (context, draft, _) {
                              final trimmed = draft.trim();
                              if (trimmed.isEmpty) {
                                return Text(
                                  label,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: theme.textTheme.bodySmall?.copyWith(
                                    color: theme.colorScheme.onSurfaceVariant,
                                  ),
                                );
                              }
                              return Row(
                                children: [
                                  Container(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 5,
                                      vertical: 1,
                                    ),
                                    decoration: ShapeDecoration(
                                      color: context.emphasis.accent
                                          .withValues(alpha: 0.14),
                                      shape: RoundedSuperellipseBorder(
                                        borderRadius: context.shapes
                                            .borderRadius(6),
                                      ),
                                    ),
                                    child: Text(
                                      context.l10n.topicReader_quickReplyDraft,
                                      style: theme.textTheme.labelSmall
                                          ?.copyWith(
                                            fontSize: 10,
                                            color: context.emphasis.accent,
                                            fontWeight: FontWeight.w700,
                                          ),
                                    ),
                                  ),
                                  const SizedBox(width: 6),
                                  Expanded(
                                    child: Text(
                                      trimmed,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: theme.textTheme.bodySmall
                                          ?.copyWith(
                                            color: theme.colorScheme.onSurface,
                                          ),
                                    ),
                                  ),
                                ],
                              );
                            },
                          )
                        : Text(
                            label,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: theme.textTheme.bodySmall?.copyWith(
                              color: state.interactive
                                  ? theme.colorScheme.onSurfaceVariant
                                  : theme.colorScheme.outline,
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

  Widget _buildFloorPill(
    BuildContext context,
    ThemeData theme, {
    required bool compact,
  }) {
    final counterWidth = _measureCounterWidth(context, theme);
    final isScrubbing = _scrubFloor != null;
    final displayText = compact
        ? '#$_displayFloor'
        : '$_displayFloor/$_safeTotal';
    final shape = RoundedSuperellipseBorder(
      borderRadius: context.shapes.borderRadius(16),
    );

    return Tooltip(
      message: context.l10n.topicReader_scrubHint,
      child: Material(
        color: isScrubbing
            ? theme.colorScheme.primaryContainer
            : theme.colorScheme.surfaceContainerHighest.withValues(alpha: 0.45),
        shape: shape,
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          customBorder: shape,
          onTap: widget.onProgressTap,
          child: Container(
            height: 34,
            constraints: BoxConstraints(
              minWidth: compact ? 40 : counterWidth,
            ),
            padding: const EdgeInsets.symmetric(horizontal: 10),
            alignment: Alignment.center,
            child: Text(
              displayText,
              style: theme.textTheme.labelMedium?.copyWith(
                color: isScrubbing
                    ? theme.colorScheme.onPrimaryContainer
                    : context.emphasis.selected,
                fontWeight: FontWeight.w700,
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildActiveFilterChip(BuildContext context, ThemeData theme) {
    final icon = _activeFilterIcon();
    return IconButton(
      visualDensity: VisualDensity.compact,
      onPressed: widget.isLoading ? null : widget.onCancelFilter,
      icon: Icon(icon, size: 19, color: context.emphasis.selected),
      style: IconButton.styleFrom(
        backgroundColor: theme.colorScheme.primaryContainer,
      ),
      tooltip: context.l10n.common_cancel,
    );
  }

  IconData _activeFilterIcon() {
    if (widget.isSummaryMode) return Symbols.local_fire_department_rounded;
    if (widget.isAuthorOnlyMode) return Symbols.person_rounded;
    if (widget.isTopLevelMode) return Symbols.account_tree_rounded;
    return Symbols.filter_list_rounded;
  }

  Widget _buildFilterMenuButton(BuildContext context, ThemeData theme) {
    return IconButton(
      visualDensity: VisualDensity.compact,
      onPressed: widget.isLoading ? null : () => _showFilterMenu(context),
      icon: const Icon(Symbols.filter_list_rounded, size: 20),
      tooltip: context.l10n.topicDetail_filter,
    );
  }

  void _showFilterMenu(BuildContext context) {
    showAppBottomSheet(
      context: context,
      backgroundColor: Colors.transparent,
      isScrollControlled: true,
      builder: (ctx) {
        return StatefulBuilder(
          builder: (sheetCtx, setSheetState) {
            return AppSheetScaffold(
              title: sheetCtx.l10n.topicDetail_filter,
              contentPadding: EdgeInsets.zero,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (widget.hasSummary)
                    ListTile(
                      leading: const Icon(
                        Symbols.local_fire_department_rounded,
                      ),
                      title: Text(sheetCtx.l10n.topicDetail_hotOnly),
                      onTap: () {
                        Navigator.pop(ctx);
                        widget.onShowTopReplies?.call();
                      },
                    ),
                  ListTile(
                    leading: const Icon(Symbols.person_rounded),
                    title: Text(sheetCtx.l10n.topicDetail_authorOnly),
                    onTap: () {
                      Navigator.pop(ctx);
                      widget.onShowAuthorOnly?.call();
                    },
                  ),
                  ListTile(
                    leading: const Icon(Symbols.account_tree_rounded),
                    title: Text(sheetCtx.l10n.topicDetail_topLevelOnly),
                    onTap: () {
                      Navigator.pop(ctx);
                      widget.onShowTopLevelReplies?.call();
                    },
                  ),
                  if (widget.onAutoHideChanged != null) ...[
                    const Divider(height: 1, indent: 16, endIndent: 16),
                    SwitchListTile(
                      secondary: const Icon(Symbols.visibility_off_rounded),
                      title: Text(sheetCtx.l10n.topicReader_autoHideBar),
                      subtitle: Text(sheetCtx.l10n.topicReader_autoHideBarDesc),
                      value: widget.autoHideEnabled,
                      onChanged: (val) {
                        widget.onAutoHideChanged!(val);
                        setSheetState(() {});
                      },
                    ),
                  ],
                ],
              ),
            );
          },
        );
      },
    );
  }

  Widget _buildActionMenu(BuildContext context, ThemeData theme) {
    return SwipeDismissiblePopupMenuButton<String>(
      icon: const Icon(Symbols.more_horiz_rounded, size: 20),
      iconColor: theme.colorScheme.onSurfaceVariant,
      tooltip: context.l10n.topicReader_barMenu,
      onSelected: (value) {
        switch (value) {
          case 'toc':
            widget.onOpenToc?.call();
          case 'pure_reading':
            widget.onOpenPureReading?.call();
          case 'link':
            widget.onShare?.call();
          case 'image':
            widget.onShareAsImage?.call();
          case 'multi_image':
            widget.onShareMultiPostImage?.call();
          case 'export':
            widget.onExport?.call();
          case 'browser':
            widget.onOpenInBrowser?.call();
          case 'timeline':
            widget.onProgressTap?.call();
        }
      },
      itemBuilder: (context) => [
        if (widget.hasToc && widget.onOpenToc != null)
          PopupMenuItem(
            value: 'toc',
            child: Row(
              children: [
                Icon(
                  Symbols.toc_rounded,
                  size: 20,
                  color: theme.colorScheme.onSurface,
                ),
                const SizedBox(width: 12),
                Text(context.l10n.topicReader_toc),
              ],
            ),
          ),
        if (widget.onOpenPureReading != null)
          PopupMenuItem(
            value: 'pure_reading',
            child: Row(
              children: [
                Icon(
                  Symbols.auto_stories_rounded,
                  size: 20,
                  color: theme.colorScheme.onSurface,
                ),
                const SizedBox(width: 12),
                Text(context.l10n.topicReader_pureMode),
              ],
            ),
          ),
        if (widget.onProgressTap != null)
          PopupMenuItem(
            value: 'timeline',
            child: Row(
              children: [
                Icon(
                  Symbols.timeline_rounded,
                  size: 20,
                  color: theme.colorScheme.onSurface,
                ),
                const SizedBox(width: 12),
                Text(context.l10n.topicReader_timeline),
              ],
            ),
          ),
        if (!widget.isPrivateMessage)
          PopupMenuItem(
            value: 'link',
            child: Row(
              children: [
                Icon(
                  Symbols.link_rounded,
                  size: 20,
                  color: theme.colorScheme.onSurface,
                ),
                const SizedBox(width: 12),
                Text(context.l10n.topicDetail_shareLink),
              ],
            ),
          ),
        if (!widget.isPrivateMessage)
          PopupMenuItem(
            value: 'image',
            child: Row(
              children: [
                Icon(
                  Symbols.image_rounded,
                  size: 20,
                  color: theme.colorScheme.onSurface,
                ),
                const SizedBox(width: 12),
                Text(context.l10n.topicDetail_generateShareImage),
              ],
            ),
          ),
        if (!widget.isPrivateMessage && widget.onShareMultiPostImage != null)
          PopupMenuItem(
            value: 'multi_image',
            child: Row(
              children: [
                Icon(
                  Symbols.collections_rounded,
                  size: 20,
                  color: theme.colorScheme.onSurface,
                ),
                const SizedBox(width: 12),
                Text(context.l10n.topicReader_multiPostShare),
              ],
            ),
          ),
        PopupMenuItem(
          value: 'export',
          child: Row(
            children: [
              Icon(
                Symbols.download_rounded,
                size: 20,
                color: theme.colorScheme.onSurface,
              ),
              const SizedBox(width: 12),
              Text(context.l10n.topicDetail_exportArticle),
            ],
          ),
        ),
        if (widget.onOpenInBrowser != null)
          PopupMenuItem(
            value: 'browser',
            child: Row(
              children: [
                Icon(
                  Symbols.language_rounded,
                  size: 20,
                  color: theme.colorScheme.onSurface,
                ),
                const SizedBox(width: 12),
                Text(context.l10n.topicDetail_openInBrowser),
              ],
            ),
          ),
      ],
    );
  }
}

/// 顶边/底边共用的极细已读进度线（支持上次阅读位置标记点）
class TopicProgressHairline extends StatelessWidget {
  final double progress;
  final double? lastReadProgress;
  final Color activeColor;
  final Color trackColor;
  final Color markerColor;
  final double height;

  const TopicProgressHairline({
    super.key,
    required this.progress,
    this.lastReadProgress,
    required this.activeColor,
    required this.trackColor,
    required this.markerColor,
    this.height = TopicBottomBarMetrics.progressLineHeight,
  });

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: height,
      width: double.infinity,
      child: _TopProgressHairline(
        progress: progress,
        lastReadProgress: lastReadProgress,
        activeColor: activeColor,
        trackColor: trackColor,
        markerColor: markerColor,
      ),
    );
  }
}

class _TopProgressHairline extends StatelessWidget {
  final double progress;
  final double? lastReadProgress;
  final Color activeColor;
  final Color trackColor;
  final Color markerColor;

  const _TopProgressHairline({
    required this.progress,
    this.lastReadProgress,
    required this.activeColor,
    required this.trackColor,
    required this.markerColor,
  });

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final width = constraints.maxWidth;
        final clamped = progress.clamp(0.0, 1.0);
        return Stack(
          fit: StackFit.expand,
          children: [
            ColoredBox(color: trackColor),
            FractionallySizedBox(
              alignment: Alignment.centerLeft,
              widthFactor: clamped,
              child: ColoredBox(color: activeColor),
            ),
            if (lastReadProgress != null)
              Positioned(
                left: (width * lastReadProgress!.clamp(0.0, 1.0) - 2).clamp(
                  0.0,
                  math.max(0.0, width - 4),
                ),
                top: 0,
                bottom: 0,
                child: Container(width: 4, color: markerColor),
              ),
          ],
        );
      },
    );
  }
}

class _CounterCacheKey {
  final int total;
  final double scale;
  final double fontSize;

  const _CounterCacheKey({
    required this.total,
    required this.scale,
    required this.fontSize,
  });

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is _CounterCacheKey &&
          total == other.total &&
          scale == other.scale &&
          fontSize == other.fontSize;

  @override
  int get hashCode => Object.hash(total, scale, fontSize);
}
