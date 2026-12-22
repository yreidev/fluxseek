import 'dart:math' as math;

import 'package:app_icons/app_icons.dart';
import 'package:common_ui/common_ui.dart';
import 'package:flutter/services.dart';
import 'package:html/parser.dart' as html_parser;
import 'package:material_ui/material_ui.dart';

import '../../../l10n/s.dart';
import '../../../models/topic.dart';
import '../../../theme/theme_style.dart';
import '../../../utils/share_utils.dart';

/// 垂直时间线拖动的精细调速档位
enum TopicTimelineSpeed {
  /// 近轨道（<= 56px）：×1 等比例拖动
  normal(1.0, '×1', 56.0),

  /// 中距离（<= 128px）：×1/4 精细拖动
  fine(0.25, '×1/4', 128.0),

  /// 远距离（> 128px）：×1/16 单层微调
  ultraFine(1.0 / 16.0, '×1/16', double.infinity);

  const TopicTimelineSpeed(this.multiplier, this.label, this.maxDistance);

  final double multiplier;
  final String label;
  final double maxDistance;

  /// 根据手指相对轨道的横向距离（像素绝对值）返回对应速度档位
  static TopicTimelineSpeed fromHorizontalDistance(double absDistance) {
    if (absDistance <= normal.maxDistance) return normal;
    if (absDistance <= fine.maxDistance) return fine;
    return ultraFine;
  }
}

/// 时间线楼层预览数据（适配 NodeSeek 1-based 楼层与分页）
class TopicFloorPreview {
  final int floor;
  final int page;
  final String? username;
  final String? snippet;
  final DateTime? createdAt;
  final bool isLoaded;

  const TopicFloorPreview({
    required this.floor,
    required this.page,
    this.username,
    this.snippet,
    this.createdAt,
    required this.isLoaded,
  });
}

/// 时间线日期刻度标记
class TopicTimelineDateMarker {
  final int floor;
  final double fraction;
  final String label;

  const TopicTimelineDateMarker({
    required this.floor,
    required this.fraction,
    required this.label,
  });
}

/// NodeSeek 楼层时间线纯数学与预览辅助函数
class TopicTimelineMath {
  TopicTimelineMath._();

  static const double endPadding = 26.0;
  static const double endFeather = 52.0;
  static const double labelMinGap = 18.0;

  static final RegExp _whitespaceRegExp = RegExp(r'\s+');

  /// 按 (postId, cookedHash, cookedLength, maxChars) 缓存已提取的纯文本摘要，避免重复 DOM 解析
  static final Map<(int, int, int, int), String> _snippetCache = {};
  static const int _maxSnippetCacheSize = 300;

  @visibleForTesting
  static int debugSnippetParseCount = 0;

  @visibleForTesting
  static int debugDateMarkerComputeCount = 0;

  @visibleForTesting
  static void resetDebugState() {
    debugSnippetParseCount = 0;
    debugDateMarkerComputeCount = 0;
    _snippetCache.clear();
  }

  /// 计算指定楼层所属的 NodeSeek 页码（每页 10 楼）
  static int pageForFloor(int floor) => ShareUtils.topicPageForPostNumber(floor);

  /// 将楼层转换为 0.0 ~ 1.0 的轨道位置
  static double floorToFraction(int floor, int totalFloors) {
    if (totalFloors <= 1) return 0.0;
    return ((floor.clamp(1, totalFloors) - 1) / (totalFloors - 1)).clamp(
      0.0,
      1.0,
    );
  }

  /// 将 0.0 ~ 1.0 的轨道位置转换为 1-based 楼层
  static int fractionToFloor(double fraction, int totalFloors) {
    if (totalFloors <= 1) return 1;
    return (fraction.clamp(0.0, 1.0) * (totalFloors - 1) + 1).round().clamp(
      1,
      totalFloors,
    );
  }

  /// 变速拖动锚点计算：以 (anchorY, anchorFraction) 为基准，按当前速度倍率计算新位置
  ///
  /// 返回值包含新的归一化位置 [fraction] 以及是否触顶/触底（调用方据此重置锚点，
  /// 确保回拉时立即响应）。
  static ({double fraction, bool clamped}) applyScaledDrag({
    required double currentY,
    required double anchorY,
    required double anchorFraction,
    required double trackHeight,
    required TopicTimelineSpeed speed,
  }) {
    if (trackHeight <= 0) {
      return (fraction: 0.0, clamped: true);
    }
    final rawDelta = ((currentY - anchorY) / trackHeight) * speed.multiplier;
    final rawFraction = anchorFraction + rawDelta;
    final clampedFraction = rawFraction.clamp(0.0, 1.0);
    return (fraction: clampedFraction, clamped: clampedFraction != rawFraction);
  }

  /// 从 HTML 提取精简纯文本预览摘要
  static String extractSnippet(String html, {int maxChars = 72}) {
    if (html.trim().isEmpty) return '';
    debugSnippetParseCount++;
    final doc = html_parser.parseFragment(html);
    for (final node in doc.querySelectorAll('script, style, blockquote')) {
      node.remove();
    }
    final normalized = (doc.text ?? '')
        .replaceAll(_whitespaceRegExp, ' ')
        .trim();
    if (normalized.isEmpty) {
      // 仅含引用等节点时退回完整文本
      final fallback = (html_parser.parseFragment(html).text ?? '')
          .replaceAll(_whitespaceRegExp, ' ')
          .trim();
      return _truncate(fallback, maxChars);
    }
    return _truncate(normalized, maxChars);
  }

  static String _cachedSnippetForPost(Post post, {required int maxChars}) {
    final key = (post.id, post.cooked.hashCode, post.cooked.length, maxChars);
    final cached = _snippetCache[key];
    if (cached != null) {
      _snippetCache.remove(key);
      _snippetCache[key] = cached;
      return cached;
    }
    final snippet = extractSnippet(post.cooked, maxChars: maxChars);
    while (_snippetCache.length >= _maxSnippetCacheSize) {
      _snippetCache.remove(_snippetCache.keys.first);
    }
    _snippetCache[key] = snippet;
    return snippet;
  }

  static String _truncate(String text, int maxChars) {
    if (text.length <= maxChars) return text;
    return '${text.substring(0, maxChars).trimRight()}…';
  }

  /// 根据已加载的帖子列表构建目标楼层预览信息（按 post ID 缓存摘要避免重复 DOM 解析）
  static TopicFloorPreview previewForFloor(
    int floor,
    List<Post> loadedPosts, {
    int maxChars = 72,
  }) {
    final safeFloor = floor < 1 ? 1 : floor;
    final page = pageForFloor(safeFloor);
    Post? matched;
    for (final post in loadedPosts) {
      if (post.postNumber == safeFloor) {
        matched = post;
        break;
      }
    }
    if (matched == null) {
      return TopicFloorPreview(floor: safeFloor, page: page, isLoaded: false);
    }
    return TopicFloorPreview(
      floor: safeFloor,
      page: page,
      username: matched.username,
      snippet: _cachedSnippetForPost(matched, maxChars: maxChars),
      createdAt: matched.createdAt,
      isLoaded: true,
    );
  }

  /// 计算日期标签刻度，确保相邻标签纵向间距不小于 [minGap]
  static List<TopicTimelineDateMarker> computeDateMarkers({
    required int totalFloors,
    required double trackHeight,
    DateTime? startDate,
    DateTime? endDate,
    List<Post> loadedPosts = const [],
    double minGap = labelMinGap,
  }) {
    debugDateMarkerComputeCount++;
    if (totalFloors <= 1 || trackHeight <= 0) return const [];

    String formatDate(DateTime dt) {
      final local = dt.toLocal();
      final m = local.month.toString().padLeft(2, '0');
      final d = local.day.toString().padLeft(2, '0');
      return '$m/$d';
    }

    final candidates = <TopicTimelineDateMarker>[];
    if (startDate != null) {
      candidates.add(
        TopicTimelineDateMarker(
          floor: 1,
          fraction: 0.0,
          label: formatDate(startDate),
        ),
      );
    }

    if (loadedPosts.isNotEmpty) {
      // 仅当未有序时才拷贝排序，常态已按 postNumber 升序则 O(N) 零分配遍历
      var alreadySorted = true;
      for (int i = 1; i < loadedPosts.length; i++) {
        if (loadedPosts[i].postNumber < loadedPosts[i - 1].postNumber) {
          alreadySorted = false;
          break;
        }
      }
      final ordered = alreadySorted
          ? loadedPosts
          : ([...loadedPosts]
              ..sort((a, b) => a.postNumber.compareTo(b.postNumber)));
      for (final post in ordered) {
        if (post.postNumber <= 1 || post.postNumber >= totalFloors) continue;
        candidates.add(
          TopicTimelineDateMarker(
            floor: post.postNumber,
            fraction: floorToFraction(post.postNumber, totalFloors),
            label: formatDate(post.createdAt),
          ),
        );
      }
    }

    if (endDate != null) {
      candidates.add(
        TopicTimelineDateMarker(
          floor: totalFloors,
          fraction: 1.0,
          label: formatDate(endDate),
        ),
      );
    }

    if (candidates.isEmpty) return const [];

    final accepted = <TopicTimelineDateMarker>[];
    final seenLabels = <String>{};
    double? lastY;

    // 优先保留首尾日期
    for (final marker in candidates) {
      final y = marker.fraction * trackHeight;
      final isEnd = marker.floor == totalFloors;
      if (isEnd && accepted.isNotEmpty) {
        final prevY = lastY ?? 0;
        if (y - prevY < minGap && accepted.length > 1) {
          accepted.removeLast();
        }
        accepted.add(marker);
        lastY = y;
        continue;
      }
      if (lastY != null && (y - lastY).abs() < minGap) continue;
      if (marker.floor != 1 && seenLabels.contains(marker.label)) continue;
      accepted.add(marker);
      seenLabels.add(marker.label);
      lastY = y;
    }

    return accepted;
  }
}

/// 精细变速拖动控制器（维护锚点防止档位切换跳变）
class TopicTimelineDragState {
  TopicTimelineSpeed speed = TopicTimelineSpeed.normal;
  double anchorY = 0.0;
  double anchorFraction = 0.0;
  int startFloor = 1;
  int currentFloor = 1;

  void start({
    required double localY,
    required int initialFloor,
    required int totalFloors,
  }) {
    speed = TopicTimelineSpeed.normal;
    startFloor = initialFloor.clamp(1, math.max(1, totalFloors));
    currentFloor = startFloor;
    anchorY = localY;
    anchorFraction = TopicTimelineMath.floorToFraction(startFloor, totalFloors);
  }

  /// 更新拖动位置，返回 (新楼层, 速度是否变化, 楼层是否变化)
  ({int floor, bool speedChanged, bool floorChanged}) update({
    required double localY,
    required double deltaY,
    required double horizontalDistanceFromTrack,
    required double trackHeight,
    required int totalFloors,
  }) {
    if (totalFloors <= 1 || trackHeight <= 0) {
      return (floor: 1, speedChanged: false, floorChanged: false);
    }

    final nextSpeed = TopicTimelineSpeed.fromHorizontalDistance(
      horizontalDistanceFromTrack.abs(),
    );
    final speedChanged = nextSpeed != speed;
    if (speedChanged) {
      // 档位切换瞬间重置锚点到上一帧位置，避免手柄跳变
      anchorY = localY - deltaY;
      anchorFraction = TopicTimelineMath.floorToFraction(
        currentFloor,
        totalFloors,
      );
      speed = nextSpeed;
    }

    final result = TopicTimelineMath.applyScaledDrag(
      currentY: localY,
      anchorY: anchorY,
      anchorFraction: anchorFraction,
      trackHeight: trackHeight,
      speed: speed,
    );

    if (result.clamped) {
      // 触顶/触底后继续外推时重置锚点，回拉立即响应
      anchorY = localY;
      anchorFraction = result.fraction;
    }

    final nextFloor = TopicTimelineMath.fractionToFloor(
      result.fraction,
      totalFloors,
    );
    final floorChanged = nextFloor != currentFloor;
    currentFloor = nextFloor;

    return (
      floor: nextFloor,
      speedChanged: speedChanged,
      floorChanged: floorChanged,
    );
  }
}

/// 可复用的垂直时间线轨道（支持三档精细变速拖动、起止/已读标记与目标预览）
class TopicTimelineTrack extends StatefulWidget {
  final int currentFloor;
  final int totalFloors;
  final int? lastReadFloor;
  final DateTime? startDate;
  final DateTime? endDate;
  final List<Post> loadedPosts;
  final bool mirrored;
  final bool showDateLabels;
  final ValueChanged<int>? onChanged;
  final ValueChanged<int>? onChangeEnd;
  final VoidCallback? onChangeCancel;
  final ValueChanged<TopicTimelineSpeed>? onSpeedChanged;
  final Widget Function(BuildContext context, TopicFloorPreview preview)?
  dragPreviewBuilder;

  const TopicTimelineTrack({
    super.key,
    required this.currentFloor,
    required this.totalFloors,
    this.lastReadFloor,
    this.startDate,
    this.endDate,
    this.loadedPosts = const [],
    this.mirrored = false,
    this.showDateLabels = true,
    this.onChanged,
    this.onChangeEnd,
    this.onChangeCancel,
    this.onSpeedChanged,
    this.dragPreviewBuilder,
  });

  @override
  State<TopicTimelineTrack> createState() => _TopicTimelineTrackState();
}

class _TopicTimelineTrackState extends State<TopicTimelineTrack> {
  final TopicTimelineDragState _drag = TopicTimelineDragState();
  bool _isDragging = false;
  late int _displayFloor;
  double _trackX = 24.0;

  /// 缓存日期刻度，避免每滚过 1 楼层即重新排序与计算
  (bool, int, int, int?, int?, int, int?, int?)? _cachedMarkersKey;
  List<TopicTimelineDateMarker> _cachedMarkers = const [];

  List<TopicTimelineDateMarker> _getDateMarkers(double trackHeight) {
    if (!widget.showDateLabels) return const [];
    final posts = widget.loadedPosts;
    final key = (
      widget.showDateLabels,
      widget.totalFloors,
      trackHeight.round(),
      widget.startDate?.millisecondsSinceEpoch,
      widget.endDate?.millisecondsSinceEpoch,
      posts.length,
      posts.firstOrNull?.id,
      posts.lastOrNull?.id,
    );
    if (_cachedMarkersKey == key) {
      return _cachedMarkers;
    }
    _cachedMarkersKey = key;
    _cachedMarkers = TopicTimelineMath.computeDateMarkers(
      totalFloors: widget.totalFloors,
      trackHeight: trackHeight,
      startDate: widget.startDate,
      endDate: widget.endDate,
      loadedPosts: posts,
    );
    return _cachedMarkers;
  }

  @override
  void initState() {
    super.initState();
    _displayFloor = widget.currentFloor.clamp(
      1,
      math.max(1, widget.totalFloors),
    );
  }

  @override
  void didUpdateWidget(covariant TopicTimelineTrack oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!_isDragging) {
      _displayFloor = widget.currentFloor.clamp(
        1,
        math.max(1, widget.totalFloors),
      );
    }
  }

  double _trackHeight(double maxHeight) {
    return math.max(1.0, maxHeight - TopicTimelineMath.endPadding * 2);
  }

  void _handleStart(DragStartDetails details, BoxConstraints constraints) {
    final trackHeight = _trackHeight(constraints.maxHeight);
    final localY = (details.localPosition.dy - TopicTimelineMath.endPadding)
        .clamp(0.0, trackHeight);
    final tapFloor = TopicTimelineMath.fractionToFloor(
      localY / trackHeight,
      widget.totalFloors,
    );

    _drag.start(
      localY: localY,
      initialFloor: tapFloor,
      totalFloors: widget.totalFloors,
    );

    setState(() {
      _isDragging = true;
      _displayFloor = tapFloor;
    });
    HapticFeedback.selectionClick();
    widget.onSpeedChanged?.call(_drag.speed);
    widget.onChanged?.call(tapFloor);
  }

  void _handleUpdate(DragUpdateDetails details, BoxConstraints constraints) {
    final trackHeight = _trackHeight(constraints.maxHeight);
    final localY = details.localPosition.dy - TopicTimelineMath.endPadding;
    final horizontalDist = (details.localPosition.dx - _trackX).abs();

    final res = _drag.update(
      localY: localY,
      deltaY: details.delta.dy,
      horizontalDistanceFromTrack: horizontalDist,
      trackHeight: trackHeight,
      totalFloors: widget.totalFloors,
    );

    if (res.speedChanged) {
      widget.onSpeedChanged?.call(_drag.speed);
    }
    if (res.floorChanged) {
      HapticFeedback.selectionClick();
      setState(() => _displayFloor = res.floor);
      widget.onChanged?.call(res.floor);
    } else if (res.speedChanged) {
      setState(() {});
    }
  }

  void _handleEnd(DragEndDetails details) {
    final target = _displayFloor;
    setState(() => _isDragging = false);
    widget.onSpeedChanged?.call(TopicTimelineSpeed.normal);
    widget.onChangeEnd?.call(target);
  }

  void _handleCancel() {
    final start = _drag.startFloor;
    setState(() {
      _isDragging = false;
      _displayFloor = start;
    });
    widget.onSpeedChanged?.call(TopicTimelineSpeed.normal);
    widget.onChangeCancel?.call();
  }

  void _handleTapUp(TapUpDetails details, BoxConstraints constraints) {
    final trackHeight = _trackHeight(constraints.maxHeight);
    final localY = (details.localPosition.dy - TopicTimelineMath.endPadding)
        .clamp(0.0, trackHeight);
    final floor = TopicTimelineMath.fractionToFloor(
      localY / trackHeight,
      widget.totalFloors,
    );
    HapticFeedback.selectionClick();
    setState(() => _displayFloor = floor);
    widget.onChanged?.call(floor);
    widget.onChangeEnd?.call(floor);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final disableAnim = MediaQuery.maybeDisableAnimationsOf(context) ?? false;

    return LayoutBuilder(
      builder: (context, constraints) {
        final trackHeight = _trackHeight(constraints.maxHeight);
        final width = constraints.maxWidth;
        const railWidth = 4.0;
        final railX = widget.mirrored ? 24.0 : width - 24.0;
        _trackX = railX;

        final fraction = TopicTimelineMath.floorToFraction(
          _displayFloor,
          widget.totalFloors,
        );
        final thumbCenterY =
            TopicTimelineMath.endPadding + fraction * trackHeight;

        final lastReadFraction =
            widget.lastReadFloor != null &&
                widget.lastReadFloor! >= 1 &&
                widget.lastReadFloor! <= widget.totalFloors
            ? TopicTimelineMath.floorToFraction(
                widget.lastReadFloor!,
                widget.totalFloors,
              )
            : null;

        final markers = _getDateMarkers(trackHeight);

        // 仅在真正拖拽且需要渲染预览卡时才构建楼层摘要（彻底避免非拖拽滚动时 DOM 解析）
        final preview = (_isDragging && widget.dragPreviewBuilder != null)
            ? TopicTimelineMath.previewForFloor(
                _displayFloor,
                widget.loadedPosts,
              )
            : null;

        final thumbSize = _isDragging ? 22.0 : 18.0;

        return GestureDetector(
          behavior: HitTestBehavior.opaque,
          onVerticalDragStart: (d) => _handleStart(d, constraints),
          onVerticalDragUpdate: (d) => _handleUpdate(d, constraints),
          onVerticalDragEnd: _handleEnd,
          onVerticalDragCancel: _handleCancel,
          onTapUp: (d) => _handleTapUp(d, constraints),
          child: Stack(
            clipBehavior: Clip.none,
            children: [
              // 轨道底槽
              Positioned(
                left: railX - railWidth / 2,
                top: TopicTimelineMath.endPadding,
                height: trackHeight,
                child: Container(
                  width: railWidth,
                  decoration: BoxDecoration(
                    color: theme.colorScheme.surfaceContainerHighest,
                    borderRadius: BorderRadius.circular(railWidth / 2),
                  ),
                ),
              ),
              // 已读进度填充
              Positioned(
                left: railX - railWidth / 2,
                top: TopicTimelineMath.endPadding,
                height: math.max(0.0, fraction * trackHeight),
                child: Container(
                  width: railWidth,
                  decoration: BoxDecoration(
                    color: theme.colorScheme.primary.withValues(alpha: 0.6),
                    borderRadius: BorderRadius.circular(railWidth / 2),
                  ),
                ),
              ),
              // 上次阅读位置实心点
              if (lastReadFraction != null)
                Positioned(
                  left: railX - 4.5,
                  top:
                      TopicTimelineMath.endPadding +
                      lastReadFraction * trackHeight -
                      4.5,
                  child: Container(
                    width: 9,
                    height: 9,
                    decoration: BoxDecoration(
                      color: theme.colorScheme.tertiary,
                      shape: BoxShape.circle,
                    ),
                  ),
                ),
              // 日期标签
              for (final marker in markers)
                Positioned(
                  top:
                      TopicTimelineMath.endPadding +
                      marker.fraction * trackHeight -
                      8,
                  left: widget.mirrored ? railX + 16 : 0,
                  right: widget.mirrored ? 0 : (width - railX + 16),
                  child: IgnorePointer(
                    child: Align(
                      alignment: widget.mirrored
                          ? Alignment.centerLeft
                          : Alignment.centerRight,
                      child: Text(
                        marker.label,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.labelSmall?.copyWith(
                          color: theme.colorScheme.onSurfaceVariant.withValues(
                            alpha: 0.72,
                          ),
                          fontFeatures: const [FontFeature.tabularFigures()],
                        ),
                      ),
                    ),
                  ),
                ),
              // 当前位置空心环手柄
              AnimatedPositioned(
                duration: (_isDragging || disableAnim)
                    ? Duration.zero
                    : const Duration(milliseconds: 160),
                curve: Curves.easeOutCubic,
                left: railX - thumbSize / 2,
                top: thumbCenterY - thumbSize / 2,
                child: AnimatedContainer(
                  duration: disableAnim
                      ? Duration.zero
                      : const Duration(milliseconds: 120),
                  width: thumbSize,
                  height: thumbSize,
                  decoration: BoxDecoration(
                    color: theme.colorScheme.surface,
                    shape: BoxShape.circle,
                    border: Border.all(
                      color: theme.colorScheme.primary,
                      width: _isDragging ? 4.0 : 3.0,
                    ),
                    boxShadow: [
                      BoxShadow(
                        color: theme.colorScheme.primary.withValues(
                          alpha: _isDragging ? 0.35 : 0.18,
                        ),
                        blurRadius: _isDragging ? 10 : 4,
                      ),
                    ],
                  ),
                ),
              ),
              // 拖动时的锚点预览浮层
              if (preview != null && widget.dragPreviewBuilder != null)
                Positioned(
                  top: (thumbCenterY - 40).clamp(
                    0.0,
                    math.max(0.0, constraints.maxHeight - 84),
                  ),
                  right: widget.mirrored ? null : (width - railX + 22),
                  left: widget.mirrored ? (railX + 22) : null,
                  child: IgnorePointer(
                    child: widget.dragPreviewBuilder!(context, preview),
                  ),
                ),
            ],
          ),
        );
      },
    );
  }
}

/// 宽屏右侧常驻时间线面板（适配 NodeSeek 楼层与分页）
class TopicSideTimeline extends StatefulWidget {
  final int currentFloor;
  final int totalFloors;
  final int? lastReadFloor;
  final DateTime? startDate;
  final DateTime? endDate;
  final List<Post> loadedPosts;
  final ValueChanged<int> onJumpToFloor;
  final VoidCallback? onOpenFullTimeline;

  const TopicSideTimeline({
    super.key,
    required this.currentFloor,
    required this.totalFloors,
    this.lastReadFloor,
    this.startDate,
    this.endDate,
    this.loadedPosts = const [],
    required this.onJumpToFloor,
    this.onOpenFullTimeline,
  });

  @override
  State<TopicSideTimeline> createState() => _TopicSideTimelineState();
}

class _TopicSideTimelineState extends State<TopicSideTimeline> {
  int? _draggingFloor;
  TopicTimelineSpeed _speed = TopicTimelineSpeed.normal;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final safeTotal = math.max(1, widget.totalFloors);
    final activeFloor = (_draggingFloor ?? widget.currentFloor).clamp(
      1,
      safeTotal,
    );
    final activePage = TopicTimelineMath.pageForFloor(activeFloor);

    final panelShape = RoundedSuperellipseBorder(
      borderRadius: context.shapes.borderRadius(20),
    );

    return Material(
      type: MaterialType.transparency,
      shape: panelShape,
      elevation: context.themeStyle.shadows ? 3 : 0,
      shadowColor: Colors.black26,
      clipBehavior: Clip.antiAlias,
      child: GlassSurface(
        recipe: GlassRecipe.toolbar,
        shape: panelShape,
        child: Container(
          width: 112,
          padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 8),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              // 当前楼层与页码
              InkWell(
                customBorder: RoundedSuperellipseBorder(
                  borderRadius: context.shapes.borderRadius(10),
                ),
                onTap: widget.onOpenFullTimeline,
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 6,
                    vertical: 4,
                  ),
                  child: Column(
                    children: [
                      Text.rich(
                        TextSpan(
                          children: [
                            TextSpan(
                              text: '$activeFloor',
                              style: theme.textTheme.titleSmall?.copyWith(
                                color: context.emphasis.selected,
                                fontWeight: FontWeight.w700,
                                fontFeatures: const [
                                  FontFeature.tabularFigures(),
                                ],
                              ),
                            ),
                            TextSpan(
                              text: ' / $safeTotal',
                              style: theme.textTheme.labelSmall?.copyWith(
                                color: theme.colorScheme.onSurfaceVariant,
                                fontFeatures: const [
                                  FontFeature.tabularFigures(),
                                ],
                              ),
                            ),
                          ],
                        ),
                        maxLines: 1,
                      ),
                      Text(
                        context.l10n.topicReader_pageLabel(activePage),
                        style: theme.textTheme.labelSmall?.copyWith(
                          fontSize: 10,
                          color: theme.colorScheme.onSurfaceVariant.withValues(
                            alpha: 0.78,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              // 精细变速 HUD
              if (_draggingFloor != null) ...[
                const SizedBox(height: 4),
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 6,
                    vertical: 2,
                  ),
                  decoration: ShapeDecoration(
                    color: _speed == TopicTimelineSpeed.normal
                        ? theme.colorScheme.surfaceContainerHighest
                        : theme.colorScheme.primaryContainer,
                    shape: RoundedSuperellipseBorder(
                      borderRadius: context.shapes.borderRadius(8),
                    ),
                  ),
                  child: Text(
                    _speed.label,
                    style: theme.textTheme.labelSmall?.copyWith(
                      fontSize: 10,
                      fontWeight: FontWeight.w700,
                      color: _speed == TopicTimelineSpeed.normal
                          ? theme.colorScheme.onSurfaceVariant
                          : theme.colorScheme.onPrimaryContainer,
                    ),
                  ),
                ),
              ],
              const SizedBox(height: 4),
              // 回到首楼按钮
              IconButton(
                visualDensity: VisualDensity.compact,
                iconSize: 18,
                tooltip: context.l10n.topicReader_jumpToTop,
                onPressed: () => widget.onJumpToFloor(1),
                icon: const Icon(Symbols.keyboard_arrow_up_rounded),
              ),
              // 垂直轨道
              Flexible(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(
                    minHeight: 140,
                    maxHeight: 300,
                  ),
                  child: TopicTimelineTrack(
                    currentFloor: widget.currentFloor,
                    totalFloors: safeTotal,
                    lastReadFloor: widget.lastReadFloor,
                    startDate: widget.startDate,
                    endDate: widget.endDate,
                    loadedPosts: widget.loadedPosts,
                    onChanged: (floor) {
                      setState(() => _draggingFloor = floor);
                    },
                    onSpeedChanged: (speed) {
                      if (_speed != speed) {
                        setState(() => _speed = speed);
                      }
                    },
                    onChangeEnd: (floor) {
                      setState(() => _draggingFloor = null);
                      widget.onJumpToFloor(floor);
                    },
                    onChangeCancel: () {
                      setState(() => _draggingFloor = null);
                    },
                    dragPreviewBuilder: (context, preview) =>
                        TopicFloorPreviewCard(preview: preview),
                  ),
                ),
              ),
              // 跳到末尾按钮
              IconButton(
                visualDensity: VisualDensity.compact,
                iconSize: 18,
                tooltip: context.l10n.topicReader_jumpToBottom,
                onPressed: () => widget.onJumpToFloor(safeTotal),
                icon: const Icon(Symbols.keyboard_arrow_down_rounded),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// 拖动时展示的目标楼层预览卡片
class TopicFloorPreviewCard extends StatelessWidget {
  final TopicFloorPreview preview;

  const TopicFloorPreviewCard({super.key, required this.preview});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final shape = RoundedSuperellipseBorder(
      borderRadius: context.shapes.borderRadius(14),
    );
    return Material(
      type: MaterialType.transparency,
      shape: shape,
      elevation: context.themeStyle.shadows ? 6 : 0,
      shadowColor: Colors.black26,
      clipBehavior: Clip.antiAlias,
      child: GlassSurface(
        recipe: GlassRecipe.menu,
        shape: shape,
        child: Container(
          constraints: const BoxConstraints(maxWidth: 224),
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    S.current.topicReader_floorPageLabel(
                      preview.floor,
                      preview.page,
                    ),
                    style: theme.textTheme.labelMedium?.copyWith(
                      color: context.emphasis.selected,
                      fontWeight: FontWeight.w700,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
                  if (preview.username != null) ...[
                    const SizedBox(width: 6),
                    Flexible(
                      child: Text(
                        '@${preview.username}',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.labelSmall?.copyWith(
                          color: theme.colorScheme.onSurfaceVariant,
                        ),
                      ),
                    ),
                  ],
                ],
              ),
              const SizedBox(height: 3),
              Text(
                preview.isLoaded
                    ? (preview.snippet?.isNotEmpty == true
                          ? preview.snippet!
                          : '…')
                    : S.current.topicReader_floorNotLoaded,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.bodySmall?.copyWith(
                  color: theme.colorScheme.onSurface.withValues(alpha: 0.86),
                  fontSize: 11.5,
                  height: 1.38,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
