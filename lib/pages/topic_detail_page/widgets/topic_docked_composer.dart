import 'package:app_icons/app_icons.dart';
import 'package:common_ui/common_ui.dart';
import 'package:material_ui/material_ui.dart';

import '../../../l10n/s.dart';
import '../../../models/topic.dart';
import '../../../widgets/post/reply_sheet.dart';

/// 停靠编辑器有未发内容时，切换回复对象的用户选择。
enum ReplyTargetSwitch { keepContent, saveAndStartNew }

/// 宽屏停靠编辑器控制器：停靠在帖子列底部，后方帖子列表照常可滚动与点击。
///
/// 编辑器本体复用完整的 [ReplySheet]（停靠形态）。支持跨楼层追加引用、
/// 最小化折叠保留内容、顶部手柄拖动调整高度。
class TopicDockedComposerController extends ChangeNotifier {
  TopicDockedComposerController({this.confirmSwitch});

  final Future<ReplyTargetSwitch?> Function(Post? from, Post? to)?
  confirmSwitch;

  static const double minHeight = 220;
  static const double defaultHeightFactor = 0.45;
  static const double maxHeightFactor = 0.85;
  static const double minimizedHeight = 48;

  bool _open = false;
  bool _minimized = false;
  Post? _target;
  String? _initialContent;
  bool _initialContentIsComplete = false;
  GlobalKey _editorKey = GlobalKey();
  double? _height;

  bool get isOpen => _open;
  bool get minimized => _minimized;
  Post? get target => _target;
  String? get initialContent => _initialContent;
  bool get initialContentIsComplete => _initialContentIsComplete;
  Key get editorKey => _editorKey;
  double? get height => _height;

  ReplyComposerHandle? get _handle =>
      _editorKey.currentState as ReplyComposerHandle?;

  /// 打开或切换停靠编辑器回复目标；[quote] 非空时将引用插入现有正文。
  Future<void> open({
    Post? target,
    String? quote,
    String? initialContent,
  }) async {
    assert(quote == null || initialContent == null);
    if (!_open) {
      _target = target;
      _rebuild(initialContent: quote ?? initialContent, complete: false);
      _open = true;
      _minimized = false;
      notifyListeners();
      return;
    }

    _minimized = false;
    final handle = _handle;
    final sameTarget = target?.id == _target?.id;

    if (quote != null || (sameTarget && initialContent != null)) {
      if (handle == null) {
        _rebuild(initialContent: quote ?? initialContent, complete: false);
        notifyListeners();
        return;
      }
      final existing = await handle.detachContent(deleteDraft: false);
      if (existing == null || !_open || !identical(_handle, handle)) {
        if (_open) notifyListeners();
        return;
      }
      final merged = quote == null
          ? '$initialContent$existing'
          : _appendQuote(existing, quote);
      _rebuild(initialContent: merged, complete: true);
      notifyListeners();
      return;
    }

    if (sameTarget) {
      notifyListeners();
      return;
    }

    if (handle != null && handle.hasContent && confirmSwitch != null) {
      final choice = await confirmSwitch!(_target, target);
      if (choice == null || !_open || !identical(_handle, handle)) return;
      switch (choice) {
        case ReplyTargetSwitch.keepContent:
          final existing = await handle.detachContent(deleteDraft: true);
          if (existing == null || !_open || !identical(_handle, handle)) return;
          _target = target;
          _rebuild(
            initialContent: '${initialContent ?? ''}$existing',
            complete: true,
          );
        case ReplyTargetSwitch.saveAndStartNew:
          _target = target;
          _rebuild(initialContent: initialContent, complete: false);
      }
    } else {
      _target = target;
      _rebuild(initialContent: initialContent, complete: false);
    }
    notifyListeners();
  }

  static String _appendQuote(String existing, String quote) {
    final trimmedExisting = existing.trimRight();
    if (trimmedExisting.isEmpty) return quote;
    return '$trimmedExisting\n\n$quote';
  }

  void _rebuild({required String? initialContent, required bool complete}) {
    _initialContent = initialContent;
    _initialContentIsComplete = complete;
    _editorKey = GlobalKey();
  }

  /// 编辑器自行关闭（关闭按钮 / 发送完成）。
  void handleClosed() {
    _open = false;
    _minimized = false;
    _target = null;
    _initialContent = null;
    _initialContentIsComplete = false;
    notifyListeners();
  }

  void toggleMinimized() {
    _minimized = !_minimized;
    if (_minimized) FocusManager.instance.primaryFocus?.unfocus();
    notifyListeners();
  }

  void resizeBy(double delta, double maxHeight) {
    final current =
        _height ?? maxHeight / maxHeightFactor * defaultHeightFactor;
    _height = (current - delta).clamp(minHeight, maxHeight);
    notifyListeners();
  }
}

/// 停靠编辑器宿主：位于宽屏帖子列底部，顶部手柄可拖动调高度或最小化。
class TopicDockedComposer extends StatelessWidget {
  const TopicDockedComposer({
    super.key,
    required this.controller,
    required this.topicId,
    required this.onPosted,
    this.categoryId,
    this.isPrivateMessageTopic = false,
  });

  final TopicDockedComposerController controller;
  final int topicId;
  final ValueChanged<Post> onPosted;
  final int? categoryId;
  final bool isPrivateMessageTopic;

  static const double _handleHeight = 22;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final shape = RoundedSuperellipseBorder(
      borderRadius: BorderRadius.vertical(top: context.shapes.radius(18)),
      side: BorderSide(
        color: theme.colorScheme.outlineVariant.withValues(alpha: 0.45),
      ),
    );
    return LayoutBuilder(
      builder: (context, constraints) {
        final maxHeight =
            constraints.maxHeight *
            TopicDockedComposerController.maxHeightFactor;
        return ListenableBuilder(
          listenable: controller,
          builder: (context, _) {
            final height = controller.minimized
                ? TopicDockedComposerController.minimizedHeight
                : (controller.height ??
                          constraints.maxHeight *
                              TopicDockedComposerController.defaultHeightFactor)
                      .clamp(
                        TopicDockedComposerController.minHeight,
                        maxHeight.clamp(
                          TopicDockedComposerController.minHeight,
                          double.infinity,
                        ),
                      );
            return Align(
              alignment: Alignment.bottomCenter,
              child: AnimatedContainer(
                duration: const Duration(milliseconds: 180),
                curve: Curves.easeOutCubic,
                height: height,
                child: Material(
                  type: MaterialType.transparency,
                  elevation: 8,
                  shadowColor: Colors.black38,
                  clipBehavior: Clip.antiAlias,
                  shape: shape,
                  child: GlassSurface(
                    recipe: GlassRecipe.sheet,
                    shape: shape,
                    child: Column(
                      children: [
                        _buildHandle(context, theme, maxHeight),
                        Expanded(
                          child: Offstage(
                            offstage: controller.minimized,
                            child: ReplySheet(
                              key: controller.editorKey,
                              topicId: topicId,
                              categoryId: categoryId,
                              replyToPost: controller.target,
                              initialContent: controller.initialContent,
                              initialContentIsComplete:
                                  controller.initialContentIsComplete,
                              isPrivateMessageTopic: isPrivateMessageTopic,
                              onDockedClose: (post) {
                                controller.handleClosed();
                                if (post != null) onPosted(post);
                              },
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
      },
    );
  }

  Widget _buildHandle(BuildContext context, ThemeData theme, double maxHeight) {
    final l10n = context.l10n;
    final target = controller.target;
    final minimized = controller.minimized;
    return MouseRegion(
      cursor: minimized
          ? SystemMouseCursors.click
          : SystemMouseCursors.resizeRow,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: minimized ? controller.toggleMinimized : null,
        onVerticalDragUpdate: minimized
            ? null
            : (d) => controller.resizeBy(d.delta.dy, maxHeight),
        child: SizedBox(
          width: double.infinity,
          height: minimized
              ? TopicDockedComposerController.minimizedHeight
              : _handleHeight,
          child: minimized
              ? Row(
                  children: [
                    const SizedBox(width: 16),
                    Icon(
                      Symbols.edit_rounded,
                      size: 16,
                      color: context.emphasis.accent,
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        target == null
                            ? l10n.topicReader_quickReplyHint
                            : l10n.topicReader_quickReplyToFloor(
                                target.postNumber,
                                target.username,
                              ),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.labelLarge?.copyWith(
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                    IconButton(
                      visualDensity: VisualDensity.compact,
                      tooltip: l10n.common_close,
                      onPressed: controller.handleClosed,
                      icon: Icon(
                        Symbols.close_rounded,
                        size: 18,
                        color: theme.colorScheme.onSurfaceVariant,
                      ),
                    ),
                    Icon(
                      Symbols.keyboard_arrow_up_rounded,
                      size: 18,
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                    const SizedBox(width: 12),
                  ],
                )
              : Stack(
                  alignment: Alignment.center,
                  children: [
                    Container(
                      width: 34,
                      height: 4,
                      decoration: ShapeDecoration(
                        color: theme.colorScheme.outlineVariant,
                        shape: RoundedSuperellipseBorder(
                          borderRadius: context.shapes.borderRadius(2),
                        ),
                      ),
                    ),
                    Positioned(
                      right: 12,
                      top: 0,
                      bottom: 0,
                      child: Tooltip(
                        message: l10n.common_close,
                        child: InkResponse(
                          onTap: controller.toggleMinimized,
                          radius: 14,
                          child: Icon(
                            Symbols.keyboard_arrow_down_rounded,
                            size: 18,
                            color: theme.colorScheme.onSurfaceVariant,
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
        ),
      ),
    );
  }
}
