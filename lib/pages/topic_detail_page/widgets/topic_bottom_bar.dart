import 'dart:math' as math;

import 'package:app_icons/app_icons.dart';
import 'package:common_ui/common_ui.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../l10n/s.dart';
import '../../../models/topic.dart';
import '../../../providers/preferences_provider.dart';
import '../../../utils/responsive.dart';
import '../../../widgets/common/emoji_text.dart';
import 'topic_floating_bar_edge.dart';
import 'topic_timeline.dart';

/// 话题底栏尺寸契约（1:1 对齐 FluxDO `TopicBottomBarMetrics`）。
///
/// 列表末尾留白、回顶 / 目录按钮定位、原地宫格菜单展开均从这里推导。
abstract final class TopicBottomBarMetrics {
  /// 栏内操作行高度
  static const double contentHeight = 56.0;

  /// 顶边进度线高度（收起后贴底的细线同高）
  static const double progressLineHeight = 2.0;

  /// 悬浮形态（非手机宽度）离底边与两侧的距离
  static const double floatingMargin = 16.0;
  static const double floatingRadius = 24.0;

  static RoundedSuperellipseBorder floatingShape(BuildContext context) =>
      RoundedSuperellipseBorder(
        borderRadius: context.shapes.borderRadius(floatingRadius),
      );

  /// 悬浮于栏上方的按钮与栏之间的间距
  static const double gap = 12.0;

  /// 底栏、悬浮按钮列、收起后进度线共用的一套动效
  static const Duration motionDuration = Duration(milliseconds: 220);
  static const Curve motionCurve = Curves.easeOutCubic;

  /// 非手机宽度用悬浮卡片形态，宽度跟随帖子列
  static bool isFloating(BuildContext context) => !Responsive.isMobile(context);

  /// 栏展开时自底边起占用的高度（含安全区）
  static double occupiedHeight(BuildContext context) {
    final bottomPadding = MediaQuery.paddingOf(context).bottom;
    final bar = progressLineHeight + contentHeight;
    return isFloating(context)
        ? bar + bottomPadding + floatingMargin
        : bar + bottomPadding;
  }

  /// 栏收起时，悬浮按钮离底边的基准高度
  static double collapsedBase(BuildContext context) =>
      MediaQuery.paddingOf(context).bottom + floatingMargin;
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

/// 帖子筛选的当前状态与切换入口（纯 NodeSeek：只看题主 / 只看顶层 / 热门回复）。
@immutable
class TopicFilterControls {
  const TopicFilterControls({
    this.hasSummary = false,
    this.isSummaryMode = false,
    this.isAuthorOnlyMode = false,
    this.isTopLevelMode = false,
    this.isLoading = false,
    this.onShowTopReplies,
    this.onShowAuthorOnly,
    this.onShowTopLevelReplies,
    this.onCancelFilter,
  });

  final bool hasSummary;
  final bool isSummaryMode;
  final bool isAuthorOnlyMode;
  final bool isTopLevelMode;
  final bool isLoading;
  final VoidCallback? onShowTopReplies;
  final VoidCallback? onShowAuthorOnly;
  final VoidCallback? onShowTopLevelReplies;
  final VoidCallback? onCancelFilter;

  bool get hasActiveFilter =>
      isSummaryMode || isAuthorOnlyMode || isTopLevelMode;

  (IconData, String) active(BuildContext context) {
    final l10n = context.l10n;
    if (isSummaryMode) {
      return (Symbols.local_fire_department_rounded, l10n.topicDetail_hotOnly);
    }
    if (isAuthorOnlyMode) {
      return (Symbols.person_rounded, l10n.topicDetail_authorOnly);
    }
    if (isTopLevelMode) {
      return (Symbols.account_tree_rounded, l10n.topicDetail_topLevelOnly);
    }
    return (Symbols.filter_list_rounded, l10n.topicDetail_filter);
  }
}

/// 屏幕左右边缘留给系统返回 / 路由侧滑返回的最小宽度
const double _kEdgeGuardMin = 20.0;

/// 上滑触发打开底栏宫格菜单/时间线的距离阈值
const double _kSwipeUpTriggerDistance = 48.0;

/// 话题详情页底部操作栏（1:1 复刻 FluxDO 移动全宽贴底 / 平板桌面超椭圆悬浮双形态，纯 NodeSeek）。
///
/// - **移动端**：全宽贴底 [PageBackdrop] + 顶部 2px 锐利进度线 + 56dp 操作行
///   （左 `TopicReplyEntry` 胶囊 + 固定宽等宽数字 `_FloorCounter` + 右侧书签与宫格菜单触发器）
/// - **平板/桌面**：超椭圆悬浮胶囊（`floatingRadius: 24`、`GlassSurface(recipe: GlassRecipe.toolbar)`、
///   `TopicFloatingBarEdge` 沿顶肩弯曲进度线、`elevation: 3`）
/// - 支持横向拖动楼层定位（受 `preferencesProvider.progressGesturesEnabled` 控制且避让系统侧滑区）
///   与上滑打开底栏宫格菜单 / 时间线
/// - 底栏宫格菜单弹出期间隐藏右侧原位按钮，避免半透明玻璃下露出重影
class TopicBottomBar extends StatefulWidget {
  final int currentFloor;
  final int totalFloors;
  final int? lastReadFloor;
  final DateTime? topicCreatedAt;
  final List<Post> loadedPosts;
  final ValueChanged<int>? onScrubCommitFloor;
  final VoidCallback? onProgressTap;
  final VoidCallback? onQuickReplyTap;
  final TopicReplyEntryState replyEntryState;
  final ValueListenable<String>? draftTextListenable;
  final GlobalKey? replyEntryKey;
  final ValueListenable<bool>? replyEntryHiddenListenable;
  final bool bookmarked;
  final VoidCallback? onBookmark;
  final TopicFilterControls filter;
  final GlobalKey? menuSourceKey;
  final VoidCallback? onOpenBottomMenu;
  final ValueListenable<bool>? menuPresentedListenable;

  /// 显式覆盖手势开关；为 null 时在存在 [ProviderScope] 时自动监听
  /// `preferencesProvider.select((p) => p.progressGesturesEnabled)`。
  final bool? progressGesturesEnabled;

  const TopicBottomBar({
    super.key,
    this.currentFloor = 1,
    this.totalFloors = 1,
    this.lastReadFloor,
    this.topicCreatedAt,
    this.loadedPosts = const [],
    this.onScrubCommitFloor,
    this.onProgressTap,
    this.onQuickReplyTap,
    this.replyEntryState = TopicReplyEntryState.reply,
    this.draftTextListenable,
    this.replyEntryKey,
    this.replyEntryHiddenListenable,
    this.bookmarked = false,
    this.onBookmark,
    this.filter = const TopicFilterControls(),
    this.menuSourceKey,
    this.onOpenBottomMenu,
    this.menuPresentedListenable,
    this.progressGesturesEnabled,
  });

  @override
  State<TopicBottomBar> createState() => _TopicBottomBarState();
}

class _TopicBottomBarState extends State<TopicBottomBar> {
  static const double _horizontalPadding = 12.0;
  static const double _counterGap = 4.0;
  static const double _compactButtonExtent = 40.0;

  final ValueNotifier<int?> _scrubFloorNotifier = ValueNotifier<int?>(null);
  double _scrubAccumulatedDx = 0.0;
  int _scrubStartFloor = 1;

  // 上滑预览 Overlay 状态
  OverlayEntry? _swipeEntry;
  Offset? _swipeStart;
  Offset _swipeCurrent = Offset.zero;
  bool _swipeTriggerable = false;

  // 左右边缘手势保护区
  double _edgeLeft = _kEdgeGuardMin;
  double _edgeRight = _kEdgeGuardMin;
  double _screenWidth = 0;

  // 楼层计数宽度测量缓存，防止滚动时数字位数变化导致布局抖动
  ({Object key, double full, double compact})? _counterCache;

  // 悬浮胶囊顶肩弧长缓存，仅在尺寸或形状变化时重算
  (Size, RoundedSuperellipseBorder)? _cachedEdgeKey;
  TopicFloatingBarEdge? _cachedEdge;

  int get _safeTotal => math.max(1, widget.totalFloors);
  int get _displayFloor =>
      (_scrubFloorNotifier.value ?? widget.currentFloor).clamp(1, _safeTotal);

  @override
  void dispose() {
    _removeSwipeOverlay();
    _scrubFloorNotifier.dispose();
    super.dispose();
  }

  bool _isOutsideEdgeZones(Offset globalPosition) =>
      globalPosition.dx >= _edgeLeft &&
      globalPosition.dx <= _screenWidth - _edgeRight;

  TopicFloatingBarEdge _edgeFor(Size size, RoundedSuperellipseBorder shape) {
    final key = (size, shape);
    if (_cachedEdgeKey == key && _cachedEdge != null) {
      return _cachedEdge!;
    }
    _cachedEdgeKey = key;
    return _cachedEdge = TopicFloatingBarEdge(size, shape);
  }

  DateTime? _dateForFloor(int floor) {
    for (final post in widget.loadedPosts) {
      if (post.postNumber == floor) return post.createdAt;
    }
    if (floor == 1) return widget.topicCreatedAt;
    if (floor == _safeTotal && widget.loadedPosts.isNotEmpty) {
      final last = widget.loadedPosts.last;
      if (last.postNumber == _safeTotal) return last.createdAt;
    }
    return null;
  }

  static String _formatSmartDate(BuildContext context, DateTime? time) {
    if (time == null) return '';
    final l10n = context.l10n;
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final local = time.toLocal();
    final date = DateTime(local.year, local.month, local.day);
    if (date == today) return l10n.time_today;
    if (date == today.subtract(const Duration(days: 1))) {
      return l10n.time_yesterday;
    }
    if (local.year == now.year) {
      return l10n.time_shortDate(local.month, local.day);
    }
    return l10n.time_fullDate(local.year, local.month, local.day);
  }

  ({double width, bool compact}) _counterLayout(
    BuildContext context,
    double rowWidth,
    int buttonCount,
  ) {
    final theme = Theme.of(context);
    final textScaler = MediaQuery.textScalerOf(context);
    final dates = [
      _formatSmartDate(context, widget.topicCreatedAt),
      _formatSmartDate(context, _dateForFloor(_safeTotal)),
      _formatSmartDate(context, DateTime.now()),
    ];
    final key = (_safeTotal, dates, textScaler, theme.textTheme);
    var cache = _counterCache;
    if (cache == null || cache.key != key) {
      final total = _safeTotal;
      final numberStyle = _FloorCounter.numberStyle(theme);
      final totalStyle = _FloorCounter.totalStyle(theme);
      final dateStyle = _FloorCounter.dateStyle(theme);

      double measure(InlineSpan span) {
        final painter = TextPainter(
          text: span,
          textDirection: TextDirection.ltr,
          textScaler: textScaler,
          maxLines: 1,
        )..layout();
        final width = painter.width;
        painter.dispose();
        return width;
      }

      final numbers = measure(
        TextSpan(
          children: [
            TextSpan(text: '$total', style: numberStyle),
            TextSpan(text: ' / $total', style: totalStyle),
          ],
        ),
      );
      final current = measure(TextSpan(text: '$total', style: numberStyle));
      var dateWidth = 0.0;
      for (final text in dates) {
        if (text.isEmpty) continue;
        final w = measure(TextSpan(text: text, style: dateStyle));
        if (w > dateWidth) dateWidth = w;
      }
      const padding = _FloorCounter.horizontalPadding * 2;
      cache = (
        key: key,
        full: math.max(numbers, dateWidth) + padding,
        compact: math.max(current, dateWidth) + padding,
      );
      _counterCache = cache;
    }

    final available =
        rowWidth - _counterGap - buttonCount * _compactButtonExtent;
    final minEntry = TopicReplyEntry.naturalWidth(
      context,
      widget.replyEntryState,
    );
    final compact = available - cache.full < minEntry;
    return (width: compact ? cache.compact : cache.full, compact: compact);
  }

  // ===== 横向拖动楼层定位 =====

  void _onScrubStart(DragStartDetails details) {
    if (_safeTotal <= 1 || widget.onScrubCommitFloor == null) return;
    _scrubStartFloor = widget.currentFloor.clamp(1, _safeTotal);
    _scrubAccumulatedDx = 0.0;
    _scrubFloorNotifier.value = _scrubStartFloor;
    HapticFeedback.selectionClick();
    setState(() {});
  }

  void _onScrubUpdate(DragUpdateDetails details, double barWidth) {
    final currentScrub = _scrubFloorNotifier.value;
    if (currentScrub == null || _safeTotal <= 1) return;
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
    if (nextFloor != currentScrub) {
      HapticFeedback.selectionClick();
      _scrubFloorNotifier.value = nextFloor;
      setState(() {});
    }
  }

  void _onScrubEnd(DragEndDetails details) {
    final target = _scrubFloorNotifier.value;
    if (target == null) return;
    _scrubFloorNotifier.value = null;
    setState(() {});
    if (target != widget.currentFloor) {
      HapticFeedback.lightImpact();
      widget.onScrubCommitFloor?.call(target);
    }
  }

  void _onScrubCancel() {
    if (_scrubFloorNotifier.value != null) {
      _scrubFloorNotifier.value = null;
      setState(() {});
    }
  }

  // ===== 上滑手势（打开底栏宫格菜单或时间线） =====

  VoidCallback? get _swipeUpCallback =>
      widget.onOpenBottomMenu ?? widget.onProgressTap;

  void _onSwipeStart(DragStartDetails details) {
    if (_swipeUpCallback == null) return;
    _swipeStart = details.globalPosition;
    _swipeCurrent = details.globalPosition;
    _swipeTriggerable = false;
    final overlay = Overlay.maybeOf(context, rootOverlay: true);
    if (overlay == null) return;
    _swipeEntry = OverlayEntry(builder: (_) => _buildSwipeOverlay());
    overlay.insert(_swipeEntry!);
  }

  void _onSwipeUpdate(DragUpdateDetails details) {
    final start = _swipeStart;
    if (start == null) return;
    _swipeCurrent = details.globalPosition;
    final triggerable = start.dy - _swipeCurrent.dy >= _kSwipeUpTriggerDistance;
    if (triggerable != _swipeTriggerable && triggerable) {
      HapticFeedback.lightImpact();
    }
    _swipeTriggerable = triggerable;
    _swipeEntry?.markNeedsBuild();
  }

  void _onSwipeEnd(DragEndDetails details) {
    final triggered = _swipeTriggerable;
    _removeSwipeOverlay();
    if (triggered) {
      HapticFeedback.mediumImpact();
      _swipeUpCallback?.call();
    }
  }

  void _removeSwipeOverlay() {
    _swipeEntry?.remove();
    _swipeEntry = null;
    _swipeStart = null;
    _swipeCurrent = Offset.zero;
    _swipeTriggerable = false;
  }

  Widget _buildSwipeOverlay() {
    final start = _swipeStart;
    if (start == null) return const SizedBox.shrink();
    final isMenu = widget.onOpenBottomMenu != null;
    return _SwipeUpPreviewOverlay(
      origin: start,
      icon: isMenu ? Symbols.tune_rounded : Symbols.timeline_rounded,
      label: isMenu
          ? context.l10n.topicDetail_moreOptions
          : context.l10n.topicReader_timeline,
      triggerable: _swipeTriggerable,
      delta: _swipeCurrent - start,
      triggerDistance: _kSwipeUpTriggerDistance,
    );
  }

  // ===== 子组件构造 =====

  Widget _buildReplyEntry() {
    final entry = TopicReplyEntry(
      key: widget.replyEntryKey,
      state: widget.replyEntryState,
      draftTextListenable: widget.draftTextListenable,
      onTap: widget.onQuickReplyTap ?? () {},
    );
    final hidden = widget.replyEntryHiddenListenable;
    if (hidden == null) return entry;
    return ValueListenableBuilder<bool>(
      valueListenable: hidden,
      child: entry,
      builder: (context, isHidden, child) =>
          Opacity(opacity: isHidden ? 0 : 1, child: child),
    );
  }

  Widget _buildTrailingActions(
    BuildContext context, {
    required bool showBookmark,
  }) {
    final theme = Theme.of(context);
    final filter = widget.filter;
    final (filterIcon, filterLabel) = filter.active(context);
    final triggerCallback =
        widget.onOpenBottomMenu ??
        (filter.hasActiveFilter && !filter.isLoading
            ? filter.onCancelFilter
            : null);

    final actions = KeyedSubtree(
      key: widget.menuSourceKey,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (showBookmark)
            IconButton(
              onPressed: widget.onBookmark,
              visualDensity: VisualDensity.compact,
              icon: Icon(
                Symbols.bookmark_rounded,
                fill: widget.bookmarked ? 1 : 0,
                color: widget.bookmarked ? context.emphasis.selected : null,
              ),
              tooltip: widget.bookmarked
                  ? context.l10n.topicDetail_editBookmark
                  : context.l10n.common_addBookmark,
            ),
          IconButton(
            onPressed: triggerCallback,
            visualDensity: VisualDensity.compact,
            tooltip: filter.hasActiveFilter
                ? filterLabel
                : context.l10n.topicDetail_moreOptions,
            icon: Icon(
              filterIcon,
              color: filter.hasActiveFilter ? context.emphasis.accent : null,
            ),
            style: filter.hasActiveFilter
                ? IconButton.styleFrom(
                    backgroundColor: theme.colorScheme.primaryContainer,
                  )
                : null,
          ),
        ],
      ),
    );

    final hidden = widget.menuPresentedListenable;
    if (hidden == null) return actions;
    return ValueListenableBuilder<bool>(
      valueListenable: hidden,
      child: actions,
      builder: (context, isHidden, child) => IgnorePointer(
        ignoring: isHidden,
        child: Opacity(opacity: isHidden ? 0 : 1, child: child),
      ),
    );
  }

  Widget _wrapGestures(
    BuildContext context, {
    required bool gesturesEnabled,
    required double barWidth,
    required Widget child,
  }) {
    if (!gesturesEnabled) return child;
    final gestureSettings = MediaQuery.maybeGestureSettingsOf(context);
    return RawGestureDetector(
      behavior: HitTestBehavior.opaque,
      gestures: <Type, GestureRecognizerFactory>{
        if (_safeTotal > 1 && widget.onScrubCommitFloor != null)
          _EdgeGuardedHorizontalDragRecognizer:
              GestureRecognizerFactoryWithHandlers<
                _EdgeGuardedHorizontalDragRecognizer
              >(
                () => _EdgeGuardedHorizontalDragRecognizer(_isOutsideEdgeZones),
                (instance) {
                  instance.gestureSettings = gestureSettings;
                  instance.dragStartBehavior = DragStartBehavior.down;
                  instance.onStart = _onScrubStart;
                  instance.onUpdate = (d) => _onScrubUpdate(d, barWidth);
                  instance.onEnd = _onScrubEnd;
                  instance.onCancel = _onScrubCancel;
                },
              ),
        if (_swipeUpCallback != null)
          VerticalDragGestureRecognizer:
              GestureRecognizerFactoryWithHandlers<
                VerticalDragGestureRecognizer
              >(() => VerticalDragGestureRecognizer(), (instance) {
                instance.gestureSettings = gestureSettings;
                instance.onStart = _onSwipeStart;
                instance.onUpdate = _onSwipeUpdate;
                instance.onEnd = _onSwipeEnd;
                instance.onCancel = _removeSwipeOverlay;
              }),
      },
      child: child,
    );
  }

  bool _hasProviderScope(BuildContext context) {
    try {
      ProviderScope.containerOf(context, listen: false);
      return true;
    } catch (_) {
      return false;
    }
  }

  @override
  Widget build(BuildContext context) {
    if (widget.progressGesturesEnabled != null || !_hasProviderScope(context)) {
      return _buildBar(
        context,
        gesturesEnabled: widget.progressGesturesEnabled ?? true,
      );
    }
    return Consumer(
      builder: (context, ref, _) {
        final gesturesEnabled = ref.watch(
          preferencesProvider.select((p) => p.progressGesturesEnabled),
        );
        return _buildBar(context, gesturesEnabled: gesturesEnabled);
      },
    );
  }

  Widget _buildBar(BuildContext context, {required bool gesturesEnabled}) {
    final theme = Theme.of(context);
    final floating = TopicBottomBarMetrics.isFloating(context);
    final showBookmark =
        widget.replyEntryState != TopicReplyEntryState.login &&
        widget.onBookmark != null;
    final bottomPadding = MediaQuery.paddingOf(context).bottom;
    _screenWidth = MediaQuery.sizeOf(context).width;
    final systemGestureInsets = MediaQuery.systemGestureInsetsOf(context);
    _edgeLeft = math.max(systemGestureInsets.left, _kEdgeGuardMin);
    _edgeRight = math.max(systemGestureInsets.right, _kEdgeGuardMin);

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
    final scrubFloor = _scrubFloorNotifier.value;
    final preview = scrubFloor != null
        ? TopicTimelineMath.previewForFloor(scrubFloor, widget.loadedPosts)
        : null;
    final accent = scrubFloor != null
        ? theme.colorScheme.tertiary
        : context.emphasis.selected;
    final trackColor = theme.colorScheme.outlineVariant.withValues(alpha: 0.55);

    Widget buildRow(double rowWidth) {
      final buttonCount = (showBookmark ? 1 : 0) + 1;
      final counter = _counterLayout(context, rowWidth, buttonCount);
      return Row(
        children: [
          Expanded(child: _buildReplyEntry()),
          const SizedBox(width: _counterGap),
          _FloorCounter(
            width: counter.width,
            compact: counter.compact,
            currentFloor: widget.currentFloor,
            scrubFloorListenable: _scrubFloorNotifier,
            totalCount: _safeTotal,
            dateForFloor: _dateForFloor,
            onTap: widget.onProgressTap,
          ),
          _buildTrailingActions(context, showBookmark: showBookmark),
        ],
      );
    }

    if (floating) {
      final pillShape = TopicBottomBarMetrics.floatingShape(context);
      const barTotalHeight =
          TopicBottomBarMetrics.progressLineHeight +
          TopicBottomBarMetrics.contentHeight;
      final bar = LayoutBuilder(
        builder: (context, constraints) {
          final barWidth = constraints.maxWidth.isFinite
              ? constraints.maxWidth
              : MediaQuery.sizeOf(context).width;
          final edge = _edgeFor(Size(barWidth, barTotalHeight), pillShape);
          final row = Padding(
            padding: const EdgeInsets.only(
              top: TopicBottomBarMetrics.progressLineHeight,
              left: _horizontalPadding,
              right: _horizontalPadding,
            ),
            child: SizedBox(
              height: TopicBottomBarMetrics.contentHeight,
              child: buildRow(math.max(0, barWidth - _horizontalPadding * 2)),
            ),
          );

          return _wrapGestures(
            context,
            gesturesEnabled: gesturesEnabled,
            barWidth: barWidth,
            child: Material(
              color: Colors.transparent,
              shape: pillShape,
              clipBehavior: Clip.antiAlias,
              elevation: 3,
              shadowColor: Colors.black26,
              child: GlassSurface(
                recipe: GlassRecipe.toolbar,
                shape: pillShape,
                tintColor: theme.colorScheme.surfaceContainer,
                child: SizedBox(
                  height: barTotalHeight,
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      row,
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
      );

      if (preview == null) return bar;
      return Stack(
        clipBehavior: Clip.none,
        alignment: Alignment.bottomCenter,
        children: [
          Positioned(
            bottom: barTotalHeight + 10,
            child: IgnorePointer(
              child: TopicFloorPreviewCard(preview: preview),
            ),
          ),
          bar,
        ],
      );
    }

    // 移动端：全宽贴底 PageBackdrop + 顶边 2px 锐利进度线 + 56dp 操作行（1:1 对齐 FluxDO）
    final mobileContent = LayoutBuilder(
      builder: (context, constraints) {
        final barWidth = constraints.maxWidth.isFinite
            ? constraints.maxWidth
            : MediaQuery.sizeOf(context).width;
        return _wrapGestures(
          context,
          gesturesEnabled: gesturesEnabled,
          barWidth: barWidth,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              IgnorePointer(
                child: TopicProgressHairline(
                  progress: progress,
                  lastReadProgress: lastReadProgress,
                  activeColor: accent,
                  trackColor: trackColor,
                  markerColor: theme.colorScheme.tertiary,
                ),
              ),
              SizedBox(
                height: TopicBottomBarMetrics.contentHeight,
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: _horizontalPadding,
                  ),
                  child: buildRow(
                    math.max(0, barWidth - _horizontalPadding * 2),
                  ),
                ),
              ),
            ],
          ),
        );
      },
    );

    final mobileBar = PageBackdrop(
      child: Padding(
        padding: EdgeInsets.only(bottom: bottomPadding),
        child: mobileContent,
      ),
    );

    if (preview == null) return mobileBar;
    return Stack(
      clipBehavior: Clip.none,
      alignment: Alignment.bottomCenter,
      children: [
        Positioned(
          bottom:
              TopicBottomBarMetrics.progressLineHeight +
              TopicBottomBarMetrics.contentHeight +
              bottomPadding +
              10,
          child: IgnorePointer(child: TopicFloorPreviewCard(preview: preview)),
        ),
        mobileBar,
      ],
    );
  }
}

/// 回复入口：40dp 胶囊形态的输入按钮，点按打开回复面板（1:1 对齐 FluxDO `TopicReplyEntry`）。
class TopicReplyEntry extends StatelessWidget {
  const TopicReplyEntry({
    super.key,
    required this.state,
    required this.onTap,
    this.draftTextListenable,
  });

  final TopicReplyEntryState state;
  final VoidCallback onTap;

  /// 有未发出的草稿时，以「草稿 + 摘要」代替提示文案
  final ValueListenable<String>? draftTextListenable;

  static const double _height = 40;
  static const double _horizontalPadding = 14;
  static const double _iconSize = 18;
  static const double _iconGap = 8;

  static (IconData, String) _content(
    BuildContext context,
    TopicReplyEntryState state,
  ) {
    final l10n = context.l10n;
    return switch (state) {
      TopicReplyEntryState.reply => (
        Symbols.edit_rounded,
        l10n.topicReader_quickReplyHint,
      ),
      TopicReplyEntryState.login => (
        Symbols.login_rounded,
        l10n.topicReader_quickReplyLogin,
      ),
      TopicReplyEntryState.closed => (
        Symbols.lock_rounded,
        l10n.topicReader_quickReplyClosed,
      ),
      TopicReplyEntryState.noPermission => (
        Symbols.block_rounded,
        l10n.topicReader_quickReplyNoPermission,
      ),
    };
  }

  static TextStyle? _textStyle(ThemeData theme) => theme.textTheme.bodyMedium;

  Widget _buildLabel(
    BuildContext context,
    ThemeData theme,
    String hint,
    Color foreground,
  ) {
    final style = _textStyle(theme)?.copyWith(color: foreground);
    Widget buildText(String? draft) {
      final trimmed = draft?.trim();
      final hasDraft = trimmed != null && trimmed.isNotEmpty;
      return Text.rich(
        !hasDraft
            ? TextSpan(text: hint)
            : TextSpan(
                children: [
                  TextSpan(
                    text: '${context.l10n.topicReader_quickReplyDraft}  ',
                    style: TextStyle(
                      color: context.emphasis.accent,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  TextSpan(
                    style: TextStyle(color: theme.colorScheme.onSurface),
                    children: EmojiText.buildEmojiSpans(
                      context,
                      trimmed,
                      style,
                    ),
                  ),
                ],
              ),
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: style,
      );
    }

    final listenable = draftTextListenable;
    if (listenable == null || !state.interactive) return buildText(null);
    return ValueListenableBuilder<String>(
      valueListenable: listenable,
      builder: (context, draft, _) =>
          buildText(state == TopicReplyEntryState.login ? null : draft),
    );
  }

  /// 完整放下提示文案所需的宽度：楼层计数让位的依据
  static double naturalWidth(BuildContext context, TopicReplyEntryState state) {
    final (_, label) = _content(context, state);
    final painter = TextPainter(
      text: TextSpan(text: label, style: _textStyle(Theme.of(context))),
      textDirection: TextDirection.ltr,
      textScaler: MediaQuery.textScalerOf(context),
      maxLines: 1,
    )..layout();
    final width = painter.width;
    painter.dispose();
    return _horizontalPadding * 2 + _iconSize + _iconGap + width;
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final (icon, label) = _content(context, state);
    final interactive = state.interactive;
    final foreground = interactive
        ? theme.colorScheme.onSurfaceVariant
        : theme.colorScheme.onSurfaceVariant.withValues(alpha: 0.6);

    return Material(
      color: theme.colorScheme.surfaceContainerHighest,
      shape: RoundedSuperellipseBorder(
        borderRadius: BorderRadius.all(context.shapes.radius(9999)),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: interactive ? onTap : null,
        child: SizedBox(
          height: _height,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: _horizontalPadding),
            child: Row(
              children: [
                Icon(icon, size: _iconSize, color: foreground),
                const SizedBox(width: _iconGap),
                Expanded(child: _buildLabel(context, theme, label, foreground)),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// 固定宽度等宽数字楼层计数（1:1 对齐 FluxDO `_FloorCounter`）。
///
/// 上行「12 / 345」（紧凑模式为「12」），下行该楼层日期；点按打开时间线。
class _FloorCounter extends StatelessWidget {
  const _FloorCounter({
    required this.width,
    required this.compact,
    required this.currentFloor,
    required this.scrubFloorListenable,
    required this.totalCount,
    required this.dateForFloor,
    required this.onTap,
  });

  final double width;
  final bool compact;
  final int currentFloor;
  final ValueListenable<int?> scrubFloorListenable;
  final int totalCount;
  final DateTime? Function(int floor) dateForFloor;
  final VoidCallback? onTap;

  static const double horizontalPadding = 6;
  static const _tabular = [FontFeature.tabularFigures()];

  static TextStyle? numberStyle(ThemeData theme) =>
      theme.textTheme.titleSmall?.copyWith(
        fontWeight: FontWeight.w600,
        fontFeatures: _tabular,
        height: 1.2,
      );

  static TextStyle? totalStyle(ThemeData theme) =>
      theme.textTheme.bodySmall?.copyWith(
        color: theme.colorScheme.onSurfaceVariant,
        fontFeatures: _tabular,
        height: 1.2,
      );

  static TextStyle? dateStyle(ThemeData theme) => theme.textTheme.labelSmall
      ?.copyWith(color: theme.colorScheme.onSurfaceVariant, height: 1.2);

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Tooltip(
      message: context.l10n.topicReader_timeline,
      child: InkWell(
        onTap: onTap,
        customBorder: RoundedSuperellipseBorder(
          borderRadius: context.shapes.borderRadius(12),
        ),
        child: SizedBox(
          width: width,
          height: 44,
          child: RepaintBoundary(
            child: ValueListenableBuilder<int?>(
              valueListenable: scrubFloorListenable,
              builder: (context, scrubFloor, _) {
                final scrubbing = scrubFloor != null;
                final index = (scrubFloor ?? currentFloor).clamp(1, totalCount);
                final date = dateForFloor(index);
                return Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Text.rich(
                      TextSpan(
                        children: [
                          TextSpan(
                            text: '$index',
                            style: numberStyle(theme)?.copyWith(
                              color: scrubbing
                                  ? theme.colorScheme.primary
                                  : theme.colorScheme.onSurface,
                            ),
                          ),
                          if (!compact)
                            TextSpan(
                              text: ' / $totalCount',
                              style: totalStyle(theme),
                            ),
                        ],
                      ),
                      maxLines: 1,
                    ),
                    if (date != null)
                      Text(
                        _TopicBottomBarState._formatSmartDate(context, date),
                        maxLines: 1,
                        overflow: TextOverflow.fade,
                        softWrap: false,
                        style: dateStyle(theme),
                      ),
                  ],
                );
              },
            ),
          ),
        ),
      ),
    );
  }
}

/// 起手落在屏幕边缘手势区时不参与竞技场，把手势让给系统返回与路由侧滑
class _EdgeGuardedHorizontalDragRecognizer
    extends HorizontalDragGestureRecognizer {
  _EdgeGuardedHorizontalDragRecognizer(this._allowPosition);

  final bool Function(Offset globalPosition) _allowPosition;

  @override
  bool isPointerAllowed(PointerEvent event) =>
      _allowPosition(event.position) && super.isPointerAllowed(event);
}

class _SwipeUpPreviewOverlay extends StatelessWidget {
  const _SwipeUpPreviewOverlay({
    required this.origin,
    required this.icon,
    required this.label,
    required this.triggerable,
    required this.delta,
    required this.triggerDistance,
  });

  final Offset origin;
  final IconData icon;
  final String label;
  final bool triggerable;
  final Offset delta;
  final double triggerDistance;

  static const double _pillBaseOffset = 56;
  static const double _pillFollowFactor = 0.55;
  static const double _pillFollowMax = 56;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final progress = (-delta.dy / triggerDistance).clamp(0.0, 1.0);
    final dy =
        (delta.dy * _pillFollowFactor).clamp(-_pillFollowMax, 0.0) -
        _pillBaseOffset;
    final pillCenter = origin + Offset(0, dy);
    final bgColor = triggerable
        ? theme.colorScheme.primary
        : Color.lerp(
            theme.colorScheme.surfaceContainerHighest,
            theme.colorScheme.primary,
            progress * 0.4,
          )!;
    final fgColor = triggerable
        ? theme.colorScheme.onPrimary
        : theme.colorScheme.onSurface;
    final shadow = triggerable
        ? theme.colorScheme.primary.withValues(alpha: 0.4)
        : Colors.black.withValues(alpha: 0.12);

    final screenSize = MediaQuery.sizeOf(context);
    final clampedX = pillCenter.dx.clamp(60.0, screenSize.width - 60.0);
    final clampedY = pillCenter.dy.clamp(40.0, screenSize.height - 40.0);

    return IgnorePointer(
      child: Stack(
        children: [
          Positioned(
            left: clampedX,
            top: clampedY,
            child: FractionalTranslation(
              translation: const Offset(-0.5, -0.5),
              child: AnimatedScale(
                duration: const Duration(milliseconds: 140),
                curve: Curves.easeOutBack,
                scale: triggerable ? 1.04 : 1.0,
                child: Material(
                  color: bgColor,
                  shape: RoundedSuperellipseBorder(
                    borderRadius: context.shapes.borderRadius(20),
                  ),
                  elevation: triggerable ? 6 : 3,
                  shadowColor: shadow,
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 8,
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(icon, size: 18, color: fgColor),
                        const SizedBox(width: 6),
                        Text(
                          label,
                          style: theme.textTheme.labelMedium?.copyWith(
                            color: fgColor,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ],
                    ),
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
