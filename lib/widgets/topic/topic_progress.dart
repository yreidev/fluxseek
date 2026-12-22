import 'dart:math' as math;

import 'package:app_icons/app_icons.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../../l10n/s.dart';
import '../../models/topic.dart';
import '../../pages/topic_detail_page/widgets/topic_timeline.dart';
import '../../utils/dialog_utils.dart';

/// 话题进度指示器（适配 NodeSeek 1-based 楼层与分页）
class TopicProgress extends StatelessWidget {
  /// 当前楼层 / 索引（1-based）
  final int currentIndex;

  /// 总楼层数
  final int totalCount;

  /// 阅读进度百分比 (0.0 - 1.0)
  final double progressPercent;

  /// 点击回调，展开时间线
  final VoidCallback? onTap;

  const TopicProgress({
    super.key,
    required this.currentIndex,
    required this.totalCount,
    this.progressPercent = 0.0,
    this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final page = TopicTimelineMath.pageForFloor(currentIndex);

    return Card(
      elevation: 4,
      shadowColor: Colors.black26,
      shape: const StadiumBorder(),
      clipBehavior: Clip.antiAlias,
      margin: EdgeInsets.zero,
      child: InkWell(
        onTap: onTap,
        child: SizedBox(
          height: 38,
          width: 132,
          child: Stack(
            children: [
              Positioned.fill(
                child: FractionallySizedBox(
                  alignment: Alignment.centerLeft,
                  widthFactor: progressPercent.clamp(0.0, 1.0),
                  child: Container(
                    color: theme.colorScheme.primary.withValues(alpha: 0.14),
                  ),
                ),
              ),
              Center(
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      '$currentIndex',
                      style: theme.textTheme.titleSmall?.copyWith(
                        color: theme.colorScheme.primary,
                        fontWeight: FontWeight.bold,
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                    ),
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 2),
                      child: Text(
                        '/',
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: theme.colorScheme.onSurfaceVariant.withValues(
                            alpha: 0.5,
                          ),
                        ),
                      ),
                    ),
                    Text(
                      '$totalCount',
                      style: theme.textTheme.titleSmall?.copyWith(
                        color: theme.colorScheme.onSurfaceVariant,
                        fontWeight: FontWeight.w600,
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                    ),
                    const SizedBox(width: 5),
                    Text(
                      'P$page',
                      style: theme.textTheme.labelSmall?.copyWith(
                        fontSize: 10,
                        color: theme.colorScheme.onSurfaceVariant.withValues(
                          alpha: 0.72,
                        ),
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// 话题时间线底部弹窗（集成三档精细变速轨道、页码与楼层预览）
class TopicTimelineSheet extends StatefulWidget {
  /// 当前楼层 / 索引（1-based）
  final int currentIndex;

  /// stream 数组（帖子 ID 或 NodeSeek 合成 ID 列表）
  final List<int> stream;

  /// 跳转回调（兼容旧调用方）
  final void Function(int postId) onJumpToPostId;

  /// 直接按 NodeSeek 楼层跳转（优先于 onJumpToPostId）
  final void Function(int floor)? onJumpToFloor;

  /// 上次阅读楼层
  final int? lastReadFloor;

  /// 起止日期与已加载帖子（用于日期刻度与楼层预览摘要）
  final DateTime? startDate;
  final DateTime? endDate;
  final List<Post> loadedPosts;

  /// 话题标题
  final String? title;

  /// 状态栏高度（从父 context 传入，避免 modal 内部 padding 被清零）
  final double topPadding;

  const TopicTimelineSheet({
    super.key,
    required this.currentIndex,
    required this.stream,
    required this.onJumpToPostId,
    required this.topPadding,
    this.onJumpToFloor,
    this.lastReadFloor,
    this.startDate,
    this.endDate,
    this.loadedPosts = const [],
    this.title,
  });

  @override
  State<TopicTimelineSheet> createState() => _TopicTimelineSheetState();
}

class _TopicTimelineSheetState extends State<TopicTimelineSheet> {
  late int _selectedFloor;
  bool _isEditing = false;
  TopicTimelineSpeed _speed = TopicTimelineSpeed.normal;
  late final TextEditingController _textController;
  final FocusNode _focusNode = FocusNode();

  int get _totalCount => math.max(1, widget.stream.length);

  @override
  void initState() {
    super.initState();
    _selectedFloor = widget.currentIndex.clamp(1, _totalCount);
    _textController = TextEditingController();
  }

  @override
  void dispose() {
    _textController.dispose();
    _focusNode.dispose();
    super.dispose();
  }

  void _enterEditMode() {
    setState(() {
      _isEditing = true;
      _textController.text = '$_selectedFloor';
      _textController.selection = TextSelection(
        baseOffset: 0,
        extentOffset: _textController.text.length,
      );
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _focusNode.requestFocus();
    });
  }

  void _commitEdit() {
    final value = int.tryParse(_textController.text);
    if (value != null && value >= 1 && value <= _totalCount) {
      if (value != _selectedFloor) {
        HapticFeedback.selectionClick();
      }
      setState(() {
        _selectedFloor = value;
        _isEditing = false;
      });
    } else {
      setState(() => _isEditing = false);
    }
    _focusNode.unfocus();
  }

  void _cancelEdit() {
    setState(() => _isEditing = false);
    _focusNode.unfocus();
  }

  void _commitJump() {
    final targetFloor = _selectedFloor.clamp(1, _totalCount);
    if (widget.onJumpToFloor != null) {
      widget.onJumpToFloor!(targetFloor);
    } else if (widget.stream.isNotEmpty) {
      final postId = widget.stream[targetFloor - 1];
      widget.onJumpToPostId(postId);
    }
    Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final mediaQuery = MediaQuery.of(context);
    final bottomInset = mediaQuery.viewInsets.bottom;
    final screenHeight = mediaQuery.size.height;
    final contentHeight = (screenHeight * 0.64)
        .clamp(
          260.0,
          math.max(260.0, screenHeight - widget.topPadding - bottomInset),
        )
        .toDouble();
    final preview = TopicTimelineMath.previewForFloor(
      _selectedFloor,
      widget.loadedPosts,
    );

    return Padding(
      padding: EdgeInsets.only(bottom: bottomInset),
      child: Container(
        height: contentHeight,
        decoration: BoxDecoration(
          color: theme.colorScheme.surface,
          borderRadius: const BorderRadius.vertical(top: Radius.circular(28)),
        ),
        child: SafeArea(
          child: Column(
            children: [
              const SizedBox(height: 12),
              Container(
                width: 36,
                height: 4,
                decoration: BoxDecoration(
                  color: theme.colorScheme.onSurfaceVariant.withValues(
                    alpha: 0.2,
                  ),
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
              if (widget.title != null)
                Padding(
                  padding: const EdgeInsets.fromLTRB(24, 16, 24, 0),
                  child: Text(
                    widget.title!,
                    style: theme.textTheme.titleMedium?.copyWith(
                      fontWeight: FontWeight.bold,
                    ),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              Expanded(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(24, 16, 18, 12),
                  child: Row(
                    children: [
                      // 左侧楼层、分页与预览摘要
                      Expanded(
                        child: Column(
                          mainAxisAlignment: MainAxisAlignment.center,
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              S.current.topic_currentFloor,
                              style: theme.textTheme.labelMedium?.copyWith(
                                color: theme.colorScheme.onSurfaceVariant,
                                letterSpacing: 1.0,
                              ),
                            ),
                            const SizedBox(height: 6),
                            if (_isEditing)
                              Row(
                                crossAxisAlignment: CrossAxisAlignment.baseline,
                                textBaseline: TextBaseline.alphabetic,
                                children: [
                                  SizedBox(
                                    width: 92,
                                    child: TextField(
                                      controller: _textController,
                                      focusNode: _focusNode,
                                      keyboardType: TextInputType.number,
                                      inputFormatters: [
                                        FilteringTextInputFormatter.digitsOnly,
                                      ],
                                      style: theme.textTheme.displaySmall
                                          ?.copyWith(
                                            color: theme.colorScheme.primary,
                                            fontWeight: FontWeight.w900,
                                            fontFeatures: const [
                                              FontFeature.tabularFigures(),
                                            ],
                                          ),
                                      decoration: const InputDecoration(
                                        isDense: true,
                                        contentPadding: EdgeInsets.symmetric(
                                          vertical: 4,
                                        ),
                                      ),
                                      onSubmitted: (_) => _commitEdit(),
                                    ),
                                  ),
                                  const SizedBox(width: 8),
                                  Text(
                                    '/ $_totalCount',
                                    style: theme.textTheme.titleMedium
                                        ?.copyWith(
                                          color: theme
                                              .colorScheme
                                              .onSurfaceVariant
                                              .withValues(alpha: 0.45),
                                          fontFeatures: const [
                                            FontFeature.tabularFigures(),
                                          ],
                                        ),
                                  ),
                                ],
                              )
                            else
                              GestureDetector(
                                onTap: _enterEditMode,
                                child: Row(
                                  crossAxisAlignment:
                                      CrossAxisAlignment.baseline,
                                  textBaseline: TextBaseline.alphabetic,
                                  children: [
                                    Text(
                                      '$_selectedFloor',
                                      style: theme.textTheme.displaySmall
                                          ?.copyWith(
                                            color: theme.colorScheme.primary,
                                            fontWeight: FontWeight.w900,
                                            fontFeatures: const [
                                              FontFeature.tabularFigures(),
                                            ],
                                          ),
                                    ),
                                    const SizedBox(width: 8),
                                    Text(
                                      '/ $_totalCount',
                                      style: theme.textTheme.titleMedium
                                          ?.copyWith(
                                            color: theme
                                                .colorScheme
                                                .onSurfaceVariant
                                                .withValues(alpha: 0.45),
                                            fontFeatures: const [
                                              FontFeature.tabularFigures(),
                                            ],
                                          ),
                                    ),
                                    const SizedBox(width: 6),
                                    Icon(
                                      Symbols.edit_rounded,
                                      size: 16,
                                      color: theme.colorScheme.onSurfaceVariant
                                          .withValues(alpha: 0.5),
                                    ),
                                  ],
                                ),
                              ),
                            const SizedBox(height: 8),
                            // 页码与状态徽章
                            Wrap(
                              spacing: 8,
                              runSpacing: 6,
                              children: [
                                Container(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 10,
                                    vertical: 4,
                                  ),
                                  decoration: BoxDecoration(
                                    color: theme.colorScheme.primaryContainer
                                        .withValues(alpha: 0.45),
                                    borderRadius: BorderRadius.circular(8),
                                  ),
                                  child: Text(
                                    context.l10n.topicReader_floorPageLabel(
                                      preview.floor,
                                      preview.page,
                                    ),
                                    style: theme.textTheme.labelSmall?.copyWith(
                                      color:
                                          theme.colorScheme.onPrimaryContainer,
                                      fontWeight: FontWeight.w700,
                                    ),
                                  ),
                                ),
                                Container(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 10,
                                    vertical: 4,
                                  ),
                                  decoration: BoxDecoration(
                                    color: theme
                                        .colorScheme
                                        .surfaceContainerHighest,
                                    borderRadius: BorderRadius.circular(8),
                                  ),
                                  child: Text(
                                    _selectedFloor == widget.currentIndex
                                        ? S.current.topic_atCurrentPosition
                                        : S.current.topic_readyToJump,
                                    style: theme.textTheme.labelSmall?.copyWith(
                                      color: theme.colorScheme.onSurfaceVariant,
                                      fontWeight: FontWeight.w600,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: 12),
                            if (_isEditing)
                              Row(
                                children: [
                                  TextButton(
                                    onPressed: _cancelEdit,
                                    style: TextButton.styleFrom(
                                      visualDensity: VisualDensity.compact,
                                    ),
                                    child: Text(S.current.common_cancel),
                                  ),
                                  const SizedBox(width: 8),
                                  FilledButton.tonal(
                                    onPressed: _commitEdit,
                                    style: FilledButton.styleFrom(
                                      visualDensity: VisualDensity.compact,
                                    ),
                                    child: Text(S.current.common_confirm),
                                  ),
                                ],
                              )
                            else ...[
                              // 目标楼层内容预览
                              Container(
                                width: double.infinity,
                                padding: const EdgeInsets.all(10),
                                decoration: BoxDecoration(
                                  color: theme.colorScheme.surfaceContainerLow,
                                  borderRadius: BorderRadius.circular(12),
                                  border: Border.all(
                                    color: theme.colorScheme.outlineVariant
                                        .withValues(alpha: 0.45),
                                  ),
                                ),
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    if (preview.username != null)
                                      Padding(
                                        padding: const EdgeInsets.only(
                                          bottom: 3,
                                        ),
                                        child: Text(
                                          '@${preview.username}',
                                          style: theme.textTheme.labelSmall
                                              ?.copyWith(
                                                color:
                                                    theme.colorScheme.primary,
                                                fontWeight: FontWeight.w700,
                                              ),
                                        ),
                                      ),
                                    Text(
                                      preview.isLoaded
                                          ? (preview.snippet?.isNotEmpty == true
                                                ? preview.snippet!
                                                : '…')
                                          : context
                                                .l10n
                                                .topicReader_floorNotLoaded,
                                      maxLines: 3,
                                      overflow: TextOverflow.ellipsis,
                                      style: theme.textTheme.bodySmall
                                          ?.copyWith(
                                            color: theme
                                                .colorScheme
                                                .onSurfaceVariant,
                                            height: 1.4,
                                          ),
                                    ),
                                  ],
                                ),
                              ),
                              const SizedBox(height: 8),
                              Text(
                                context.l10n.topicReader_dragSpeedHint(
                                  _speed.label,
                                ),
                                style: theme.textTheme.labelSmall?.copyWith(
                                  color: theme.colorScheme.onSurfaceVariant
                                      .withValues(alpha: 0.7),
                                  fontSize: 10.5,
                                ),
                              ),
                            ],
                          ],
                        ),
                      ),
                      const SizedBox(width: 12),
                      // 右侧三档精细变速轨道
                      SizedBox(
                        width: 104,
                        child: TopicTimelineTrack(
                          currentFloor: _selectedFloor,
                          totalFloors: _totalCount,
                          lastReadFloor: widget.lastReadFloor,
                          startDate: widget.startDate,
                          endDate: widget.endDate,
                          loadedPosts: widget.loadedPosts,
                          onChanged: (floor) {
                            if (_isEditing) _cancelEdit();
                            setState(() => _selectedFloor = floor);
                          },
                          onSpeedChanged: (speed) {
                            if (_speed != speed) {
                              setState(() => _speed = speed);
                            }
                          },
                          dragPreviewBuilder: (ctx, p) =>
                              TopicFloorPreviewCard(preview: p),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              // 底部操作按钮
              Padding(
                padding: const EdgeInsets.fromLTRB(24, 0, 24, 20),
                child: Row(
                  children: [
                    Expanded(
                      child: TextButton(
                        onPressed: () => Navigator.of(context).pop(),
                        style: TextButton.styleFrom(
                          padding: const EdgeInsets.symmetric(vertical: 14),
                        ),
                        child: Text(S.current.common_cancel),
                      ),
                    ),
                    const SizedBox(width: 16),
                    Expanded(
                      child: FilledButton(
                        onPressed: _commitJump,
                        style: FilledButton.styleFrom(
                          padding: const EdgeInsets.symmetric(vertical: 14),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(16),
                          ),
                        ),
                        child: Text(
                          S.current.topic_jump,
                          style: const TextStyle(fontWeight: FontWeight.bold),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// 显示时间线底部弹窗的便捷方法
Future<void> showTopicTimelineSheet({
  required BuildContext context,
  required int currentIndex,
  required List<int> stream,
  required void Function(int postId) onJumpToPostId,
  void Function(int floor)? onJumpToFloor,
  int? lastReadFloor,
  DateTime? startDate,
  DateTime? endDate,
  List<Post> loadedPosts = const [],
  String? title,
}) {
  final topPadding = MediaQuery.of(context).padding.top;
  return showAppBottomSheet(
    context: context,
    isScrollControlled: true,
    backgroundColor: Colors.transparent,
    builder: (context) => TopicTimelineSheet(
      currentIndex: currentIndex,
      stream: stream,
      onJumpToPostId: onJumpToPostId,
      onJumpToFloor: onJumpToFloor,
      lastReadFloor: lastReadFloor,
      startDate: startDate,
      endDate: endDate,
      loadedPosts: loadedPosts,
      title: title,
      topPadding: topPadding,
    ),
  );
}
