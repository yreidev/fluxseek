import 'dart:async';
import 'dart:math' as math;

import 'package:app_icons/app_icons.dart';
import 'package:common_ui/common_ui.dart';
import 'package:flutter/services.dart';
import 'package:font_awesome_flutter/font_awesome_flutter.dart';
import 'package:image_picker/image_picker.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:super_clipboard/super_clipboard.dart';

import '../../l10n/s.dart';
import '../../services/app_error_handler.dart';
import '../../services/toast_service.dart';
import '../../utils/platform_utils.dart';
import '../common/fading_edge_scroll_view.dart';
import 'composer_island.dart';
import 'composer_tools_panel.dart';
import 'cursor_swipe_control.dart';
import 'image_privacy_mask_page.dart';
import 'link_insert_dialog.dart';

/// Markdown 工具栏组件（1:1 接入 FluxDO ComposerIsland 浮岛 + 可展开 3–6 列 ComposerToolsPanel）
/// 保留 CursorSwipeControl、Undo/Redo 与纯 NodeSeek 隐私打码（saveOnlyMode: true）。
class MarkdownToolbar extends StatefulWidget {
  /// 内容控制器（必需，用于文本操作）
  final TextEditingController controller;

  /// 内容焦点节点（可选，用于恢复焦点）
  final FocusNode? focusNode;

  /// 正文撤销历史（可选，传入时在工具网格与桌面栏提供撤销/重做）
  final UndoHistoryController? undoController;

  /// 是否显示预览按钮
  final bool showPreviewButton;

  /// 预览状态
  final bool isPreview;

  /// 预览切换回调
  final VoidCallback? onTogglePreview;

  /// 混排优化按钮回调
  final VoidCallback? onApplyPangu;

  /// 是否显示混排优化按钮
  final bool showPanguButton;

  /// 表情按钮点击回调
  final VoidCallback? onToggleEmoji;

  /// 表情面板是否可见（控制表情/键盘按钮图标切换）
  final bool isEmojiPanelVisible;

  /// 外部工具锚点（可选，不传则内部创建）
  final ComposerToolsAnchor? toolsAnchor;

  /// 工具面板展开状态变化回调
  final ValueChanged<bool>? onToolsExpandedChanged;

  /// 工具岛上方独立悬浮横幅（如 ComposerDraftRestoreBanner）
  final Widget? topBanner;

  /// 移动端第一行上下文元数据条（如 ComposerMetaBar：分类/标签）
  final Widget? metaBar;

  /// 是否贴底抽屉态（键盘或表情面板展开时贴紧顶部，仅保留顶圆角）
  final bool docked;

  /// 贴底抽屉态下底部的安全区留白
  final double bottomSafeInset;

  const MarkdownToolbar({
    super.key,
    required this.controller,
    this.focusNode,
    this.undoController,
    this.showPreviewButton = true,
    this.isPreview = false,
    this.onTogglePreview,
    this.onApplyPangu,
    this.showPanguButton = false,
    this.onToggleEmoji,
    this.isEmojiPanelVisible = false,
    this.toolsAnchor,
    this.onToolsExpandedChanged,
    this.topBanner,
    this.metaBar,
    this.docked = false,
    this.bottomSafeInset = 0,
  });

  @override
  State<MarkdownToolbar> createState() => MarkdownToolbarState();
}

class MarkdownToolbarState extends State<MarkdownToolbar>
    with SingleTickerProviderStateMixin {
  static const String _pinnedToolsPrefsKey = 'pref_composer_pinned_tools_v1';
  static const List<String> _defaultPinnedToolIds = <String>[
    'mask',
    'bold',
    'heading',
    'code',
    'link',
    'quote',
  ];

  final _picker = ImagePicker();
  late ComposerToolsAnchor _anchor;
  bool _ownsAnchor = false;
  late final AnimationController _expandAnim = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 280),
    reverseDuration: const Duration(milliseconds: 200),
  );

  List<String> _pinnedToolIds = List<String>.from(_defaultPinnedToolIds);
  bool _presenting = false;
  bool _dragging = false;
  bool _dragWasExpanded = false;
  double _expansionHeight = 320.0;
  double? _lastDragY;
  Widget? _expandedTools;

  bool get isToolsExpanded => _anchor.presenting;

  void dismissTools() {
    _anchor.dismiss();
  }

  @override
  void initState() {
    super.initState();
    if (widget.toolsAnchor != null) {
      _anchor = widget.toolsAnchor!;
    } else {
      _anchor = ComposerToolsAnchor();
      _ownsAnchor = true;
    }
    _anchor.addListener(_onAnchorChanged);
    _expandAnim.addStatusListener(_onExpandStatus);
    HardwareKeyboard.instance.addHandler(_handleRawKeyEvent);
    unawaited(_loadPinnedTools());
  }

  @override
  void didUpdateWidget(covariant MarkdownToolbar oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.toolsAnchor != widget.toolsAnchor) {
      _anchor.removeListener(_onAnchorChanged);
      if (_ownsAnchor) _anchor.dispose();
      if (widget.toolsAnchor != null) {
        _anchor = widget.toolsAnchor!;
        _ownsAnchor = false;
      } else {
        _anchor = ComposerToolsAnchor();
        _ownsAnchor = true;
      }
      _anchor.addListener(_onAnchorChanged);
    }
  }

  @override
  void dispose() {
    HardwareKeyboard.instance.removeHandler(_handleRawKeyEvent);
    _anchor.removeListener(_onAnchorChanged);
    if (_ownsAnchor) {
      _anchor.dispose();
    }
    _expandAnim.removeStatusListener(_onExpandStatus);
    _expandAnim.dispose();
    super.dispose();
  }

  void _onAnchorChanged() {
    if (!mounted) return;
    if (_anchor.expanded && !_presenting) {
      _presenting = true;
      _anchor.animation = _expandAnim;
      _expandedTools = ComposerExpandedTools(
        anchor: _anchor,
        showBottomDivider: !PlatformUtils.isDesktop,
        onCollapseStart: PlatformUtils.isDesktop ? null : _startDrag,
        onCollapseUpdate: PlatformUtils.isDesktop ? null : _dragFromPanel,
        onCollapseEnd: PlatformUtils.isDesktop ? null : _endDrag,
        onCollapseCancel: PlatformUtils.isDesktop ? null : _cancelDrag,
      );
      widget.onToolsExpandedChanged?.call(true);
      setState(() {});
      if (!_dragging) _settle(true);
    } else if (_presenting) {
      if (!_dragging) {
        if (_anchor.expanded && _expandAnim.status != AnimationStatus.forward &&
            _expandAnim.value < 1.0) {
          _settle(true);
        } else if (!_anchor.expanded &&
            _expandAnim.status != AnimationStatus.reverse &&
            _expandAnim.value > 0.0) {
          _settle(false);
        } else if (!_anchor.expanded && _expandAnim.value == 0.0) {
          _finishTools();
        }
      }
      if (mounted) setState(() {});
    }
  }

  void _onExpandStatus(AnimationStatus status) {
    if (status == AnimationStatus.dismissed && _presenting && !_dragging) {
      _finishTools();
    }
  }

  void _finishTools() {
    _presenting = false;
    _expandedTools = null;
    _anchor.finish();
    widget.onToolsExpandedChanged?.call(false);
    if (mounted) setState(() {});
  }

  void _settle(bool open) {
    final target = open ? 1.0 : 0.0;
    final remaining = (target - _expandAnim.value).abs();
    if (remaining == 0) {
      if (!open) _finishTools();
      return;
    }
    final reduceMotion =
        MediaQuery.disableAnimationsOf(context) ||
        MediaQuery.reduceMotionOf(context);
    if (reduceMotion) {
      _expandAnim.value = target;
      if (!open) _finishTools();
      return;
    }
    final duration = Duration(
      milliseconds: ((open ? 280 : 200) * remaining).round().clamp(1, 300),
    );
    if (open) {
      _expandAnim.animateTo(target, duration: duration, curve: Curves.easeOutCubic);
    } else {
      _expandAnim.animateBack(
        target,
        duration: duration,
        curve: Curves.easeOutCubic,
      );
    }
  }

  void _startDrag(DragStartDetails details) {
    _dragWasExpanded = _anchor.expanded;
    _dragging = true;
    _lastDragY = details.globalPosition.dy;
    if (_presenting) _expandAnim.stop();
  }

  void _dragUpdate(DragUpdateDetails details) {
    final y = details.globalPosition.dy;
    final delta = _lastDragY == null ? details.delta.dy : y - _lastDragY!;
    _lastDragY = y;
    _drag(delta);
  }

  void _drag(double delta) {
    if (!_presenting) {
      if (delta >= 0) return;
      _openTools();
      _expandAnim.stop();
    }
    if (!_presenting || _expansionHeight <= 0) return;
    _expandAnim.value = (_expandAnim.value - delta / _expansionHeight).clamp(
      0.0,
      1.0,
    );
  }

  double _dragFromPanel(double delta) {
    final previous = _expandAnim.value;
    _drag(delta);
    return delta - (previous - _expandAnim.value) * _expansionHeight;
  }

  void _cancelDrag() {
    if (!_dragging) return;
    setState(() => _dragging = false);
    if (_presenting) {
      if (_dragWasExpanded) {
        _anchor.reopen();
      } else {
        _anchor.collapse();
      }
      _settle(_dragWasExpanded);
    }
  }

  void _endDrag(double velocity) {
    if (!_dragging) return;
    setState(() => _dragging = false);
    if (!_presenting) return;
    final progress = _expandAnim.value;
    final open =
        velocity < -240 ||
        (velocity <= 240 && progress > (_dragWasExpanded ? 0.84 : 0.16));
    if (open) {
      _anchor.reopen();
    } else {
      _anchor.collapse();
    }
    _settle(open);
  }

  Future<void> _loadPinnedTools() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final saved = prefs.getStringList(_pinnedToolsPrefsKey);
      if (saved != null && saved.isNotEmpty && mounted) {
        setState(() => _pinnedToolIds = saved);
        _anchor.updatePinnedIds(_pinnedToolIds);
      }
    } catch (_) {}
  }

  Future<void> _savePinnedTools(List<String> next) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setStringList(_pinnedToolsPrefsKey, next);
    } catch (_) {}
  }

  void _togglePinTool(String id, String label) {
    final next = List<String>.from(_pinnedToolIds);
    final wasPinned = next.contains(id);
    if (wasPinned) {
      next.remove(id);
    } else {
      next.add(id);
    }
    HapticFeedback.selectionClick();
    setState(() => _pinnedToolIds = next);
    _anchor.updatePinnedIds(next);
    ToastService.showInfo(
      wasPinned
          ? S.current.readerEditorUx_composerUnpinTool(label)
          : S.current.readerEditorUx_composerPinTool(label),
    );
    unawaited(_savePinnedTools(next));
  }

  void _resetPinnedTools() {
    final next = List<String>.from(_defaultPinnedToolIds);
    HapticFeedback.selectionClick();
    setState(() => _pinnedToolIds = next);
    _anchor.updatePinnedIds(next, regroup: true);
    unawaited(_savePinnedTools(next));
  }

  void toggleTools() {
    if (_anchor.presenting) {
      if (_anchor.expanded) {
        _anchor.collapse();
      } else {
        _anchor.reopen();
      }
    } else {
      _openTools();
    }
  }

  void _openTools() {
    if (_anchor.presenting) return;
    final actions = _buildToolActions(context);
    unawaited(
      showComposerTools(
        context,
        actions,
        anchor: _anchor,
        pinnedIds: _pinnedToolIds,
      ),
    );
  }

  /// 全局键盘事件处理，检测 Cmd+V / Ctrl+V 粘贴图片与 Escape 关闭工具面板
  bool _handleRawKeyEvent(KeyEvent event) {
    if (event is KeyDownEvent &&
        event.logicalKey == LogicalKeyboardKey.escape &&
        _presenting) {
      if (_anchor.searching) {
        _anchor.setSearching(false);
      } else {
        _anchor.collapse();
      }
      return true;
    }
    if (widget.focusNode == null || !widget.focusNode!.hasFocus) return false;
    if (event is KeyDownEvent &&
        event.logicalKey == LogicalKeyboardKey.keyV &&
        !HardwareKeyboard.instance.isShiftPressed &&
        !HardwareKeyboard.instance.isAltPressed &&
        (HardwareKeyboard.instance.isMetaPressed ||
            HardwareKeyboard.instance.isControlPressed)) {
      _handlePasteImage();
      return false;
    }
    return false;
  }

  /// 支持的图片格式
  static const _imageFormats = [
    Formats.png,
    Formats.jpeg,
    Formats.gif,
    Formats.webp,
  ];

  /// 从 DataReader 读取图片字节（支持 PNG/JPEG/GIF/WebP）
  static Future<(Uint8List, String)?> readImageFromReader(
    DataReader reader,
  ) async {
    for (final format in _imageFormats) {
      if (reader.canProvide(format)) {
        final completer = Completer<Uint8List?>();
        reader.getFile(
          format,
          (file) async {
            final stream = file.getStream();
            final chunks = <int>[];
            await for (final chunk in stream) {
              chunks.addAll(chunk);
            }
            completer.complete(Uint8List.fromList(chunks));
          },
          onError: (error) {
            completer.complete(null);
          },
        );
        final bytes = await completer.future;
        if (bytes != null && bytes.isNotEmpty) {
          final ext = format == Formats.png
              ? 'png'
              : format == Formats.jpeg
              ? 'jpg'
              : format == Formats.gif
              ? 'gif'
              : 'webp';
          return (bytes, ext);
        }
      }
    }
    return null;
  }

  /// 快速检查剪贴板是否有图片
  static Future<bool> clipboardHasImage() async {
    final clipboard = SystemClipboard.instance;
    if (clipboard == null) return false;
    final reader = await clipboard.read();
    for (final format in _imageFormats) {
      if (reader.canProvide(format)) return true;
    }
    return false;
  }

  Future<void> _handlePasteImage() async {
    try {
      final clipboard = SystemClipboard.instance;
      if (clipboard == null) return;
      final reader = await clipboard.read();
      final result = await readImageFromReader(reader);
      if (result != null && mounted) {
        ToastService.showInfo(
          S.current.readerEditorUx_composerUploadDisabledHint,
        );
      }
    } catch (_) {}
  }

  /// 从字节数据上传图片（NodeSeek 官方站无直接图床上传）
  Future<void> uploadImageFromBytes({
    required Uint8List bytes,
    required String fileName,
  }) async {
    if (!mounted) return;
    ToastService.showInfo(S.current.readerEditorUx_composerUploadDisabledHint);
  }

  /// 从文件路径上传图片（NodeSeek 官方站无直接图床上传）
  Future<void> uploadImageFromPath({
    required String imagePath,
    required String imageName,
  }) async {
    if (!mounted) return;
    ToastService.showInfo(S.current.readerEditorUx_composerUploadDisabledHint);
  }

  /// 插入文本到光标位置
  void insertText(String text) {
    final selection = widget.controller.selection;

    if (selection.isValid) {
      final newText = widget.controller.text.replaceRange(
        selection.start,
        selection.end,
        text,
      );
      final newSelectionIndex = selection.start + text.length;

      widget.controller.value = TextEditingValue(
        text: newText,
        selection: TextSelection.collapsed(offset: newSelectionIndex),
      );
    } else {
      final currentText = widget.controller.text;
      final newText = '$currentText$text';
      widget.controller.value = TextEditingValue(
        text: newText,
        selection: TextSelection.collapsed(offset: newText.length),
      );
    }
  }

  /// 用指定前后缀包裹选中文本（无选中时插入占位符并选中）
  void wrapSelection(String start, String end, {String? placeholder}) {
    final selection = widget.controller.selection;
    final text = widget.controller.text;
    if (!selection.isValid) {
      final body = placeholder ?? '';
      final insertPos = text.length;
      final wrapped = '$start$body$end';
      widget.controller.value = TextEditingValue(
        text: '$text$wrapped',
        selection: TextSelection(
          baseOffset: insertPos + start.length,
          extentOffset: insertPos + start.length + body.length,
        ),
      );
      widget.focusNode?.requestFocus();
      return;
    }

    if (selection.start == selection.end && placeholder != null) {
      final wrapped = '$start$placeholder$end';
      final insertPos = selection.start;
      final newText = text.replaceRange(insertPos, insertPos, wrapped);

      widget.controller.value = TextEditingValue(
        text: newText,
        selection: TextSelection(
          baseOffset: insertPos + start.length,
          extentOffset: insertPos + start.length + placeholder.length,
        ),
      );
      widget.focusNode?.requestFocus();
      return;
    }

    final selectedText = selection.textInside(text);
    final newText = text.replaceRange(
      selection.start,
      selection.end,
      '$start$selectedText$end',
    );

    widget.controller.value = TextEditingValue(
      text: newText,
      selection: TextSelection(
        baseOffset: selection.start + start.length,
        extentOffset: selection.start + start.length + selectedText.length,
      ),
    );
    widget.focusNode?.requestFocus();
  }

  /// 在行首添加或取消前缀（用于标题、列表等）
  void applyLinePrefix(String prefix) {
    final selection = widget.controller.selection;
    final text = widget.controller.text;

    if (!selection.isValid) {
      final newText = text.isEmpty ? prefix : '$text\n$prefix';
      widget.controller.value = TextEditingValue(
        text: newText,
        selection: TextSelection.collapsed(offset: newText.length),
      );
      widget.focusNode?.requestFocus();
      return;
    }

    int lineStart = selection.start;
    while (lineStart > 0 && text[lineStart - 1] != '\n') {
      lineStart--;
    }

    final lineEnd = text.indexOf('\n', lineStart);
    final currentLine = lineEnd == -1
        ? text.substring(lineStart)
        : text.substring(lineStart, lineEnd);

    if (currentLine.startsWith(prefix)) {
      final newText = text.replaceRange(
        lineStart,
        lineStart + prefix.length,
        '',
      );
      widget.controller.value = TextEditingValue(
        text: newText,
        selection: TextSelection.collapsed(
          offset: (selection.start - prefix.length).clamp(0, newText.length),
        ),
      );
    } else {
      final newText = text.replaceRange(lineStart, lineStart, prefix);
      widget.controller.value = TextEditingValue(
        text: newText,
        selection: TextSelection.collapsed(
          offset: selection.start + prefix.length,
        ),
      );
    }
    widget.focusNode?.requestFocus();
  }

  /// 插入分隔线 `---`
  void insertHorizontalRule() {
    final selection = widget.controller.selection;
    final text = widget.controller.text;
    final needsNewline =
        selection.isValid &&
        selection.start > 0 &&
        text[selection.start - 1] != '\n';
    insertText('${needsNewline ? '\n' : ''}---\n');
    widget.focusNode?.requestFocus();
  }

  /// 插入代码块（带占位符并自动选中）
  void insertCodeBlock() {
    final selection = widget.controller.selection;
    final text = widget.controller.text;

    if (!selection.isValid) {
      final placeholder = S.current.toolbar_codePlaceholder;
      final codeBlock = '```\n$placeholder\n```';
      final newText = text.isEmpty ? codeBlock : '$text\n$codeBlock';
      final placeholderStart = newText.length - codeBlock.length + 4;

      widget.controller.value = TextEditingValue(
        text: newText,
        selection: TextSelection(
          baseOffset: placeholderStart,
          extentOffset: placeholderStart + placeholder.length,
        ),
      );
    } else {
      final selectedText = selection.textInside(text);
      final codeBlock = '```\n$selectedText\n```';
      final newText = text.replaceRange(
        selection.start,
        selection.end,
        codeBlock,
      );

      final contentStart = selection.start + 4;
      widget.controller.value = TextEditingValue(
        text: newText,
        selection: TextSelection(
          baseOffset: contentStart,
          extentOffset: contentStart + selectedText.length,
        ),
      );
    }

    widget.focusNode?.requestFocus();
  }

  /// 插入链接（显示对话框）
  Future<void> insertLink(BuildContext context) async {
    final selection = widget.controller.selection;
    final text = widget.controller.text;

    String? initialText;
    if (selection.isValid && selection.start != selection.end) {
      initialText = selection.textInside(text);
    }

    final result = await showLinkInsertDialog(
      context,
      initialText: initialText,
    );

    if (result == null) {
      widget.focusNode?.requestFocus();
      return;
    }

    final linkText = result['text']!;
    final url = result['url']!;
    final link = '[$linkText]($url)';

    final insertPos = selection.isValid ? selection.start : text.length;
    final endPos = selection.isValid && selection.start != selection.end
        ? selection.end
        : insertPos;

    final newText = text.replaceRange(insertPos, endPos, link);

    widget.controller.value = TextEditingValue(
      text: newText,
      selection: TextSelection.collapsed(offset: insertPos + link.length),
    );

    widget.focusNode?.requestFocus();
  }

  /// 插入删除线
  void insertStrikethrough() {
    wrapSelection(
      '~~',
      '~~',
      placeholder: S.current.toolbar_strikethroughPlaceholder,
    );
  }

  /// 插入剧透标记
  void insertSpoiler() {
    wrapSelection(
      '[spoiler]',
      '[/spoiler]',
      placeholder: S.current.toolbar_spoilerPlaceholder,
    );
  }

  /// 插入行内代码
  void insertInlineCode() {
    wrapSelection('`', '`', placeholder: S.current.codeBlock_code);
  }

  /// 将选中的图片包裹为网格
  void wrapImagesInGrid() {
    final text = widget.controller.text;
    final selection = widget.controller.selection;
    if (!selection.isValid) return;

    final imageRegex = RegExp(r'!\[[^\]]*\]\([^)]+\)');

    if (selection.start != selection.end) {
      final selectedText = text.substring(selection.start, selection.end);
      final images = imageRegex.allMatches(selectedText).toList();
      if (images.length >= 2) {
        final wrappedText = '[grid]\n$selectedText\n[/grid]';
        final newText = text.replaceRange(
          selection.start,
          selection.end,
          wrappedText,
        );
        widget.controller.value = TextEditingValue(
          text: newText,
          selection: TextSelection.collapsed(
            offset: selection.start + wrappedText.length,
          ),
        );
        widget.focusNode?.requestFocus();
        return;
      }
    }

    final allImages = imageRegex.allMatches(text).toList();
    if (allImages.length < 2) {
      ToastService.showInfo(S.current.toolbar_gridMinImages);
      return;
    }

    final cursorPos = selection.start;
    int? groupStart;
    int? groupEnd;
    int consecutiveStart = 0;

    for (int i = 0; i < allImages.length; i++) {
      final match = allImages[i];
      if (i == 0) {
        consecutiveStart = i;
      } else {
        final prevMatch = allImages[i - 1];
        final between = text.substring(prevMatch.end, match.start);
        if (between.trim().isNotEmpty) {
          consecutiveStart = i;
        }
      }

      if (cursorPos >= allImages[consecutiveStart].start &&
          cursorPos <= match.end + 10) {
        groupStart = allImages[consecutiveStart].start;
        groupEnd = match.end;
        for (int j = i + 1; j < allImages.length; j++) {
          final nextMatch = allImages[j];
          final between = text.substring(allImages[j - 1].end, nextMatch.start);
          if (between.trim().isEmpty) {
            groupEnd = nextMatch.end;
          } else {
            break;
          }
        }
        break;
      }
    }

    groupStart ??= allImages.first.start;
    groupEnd ??= allImages.last.end;

    final groupText = text.substring(groupStart, groupEnd);
    if (imageRegex.allMatches(groupText).length < 2) {
      ToastService.showInfo(S.current.toolbar_gridNeedConsecutive);
      return;
    }

    final beforeGroup = text.substring(0, groupStart);
    final afterGroup = text.substring(groupEnd);
    if (beforeGroup.trimRight().endsWith('[grid]') &&
        afterGroup.trimLeft().startsWith('[/grid]')) {
      ToastService.showInfo(S.current.toolbar_imagesAlreadyInGrid);
      return;
    }

    final wrappedText = '[grid]\n$groupText\n[/grid]';
    final newText = text.replaceRange(groupStart, groupEnd, wrappedText);
    widget.controller.value = TextEditingValue(
      text: newText,
      selection: TextSelection.collapsed(
        offset: groupStart + wrappedText.length,
      ),
    );
    widget.focusNode?.requestFocus();
  }

  /// 插入模板（NodeSeek 不支持模板功能）
  Future<void> insertTemplate(BuildContext context) async {
    widget.focusNode?.requestFocus();
  }

  /// 插入 Obsidian Callout
  void insertCallout(String type) {
    final selection = widget.controller.selection;
    final text = widget.controller.text;
    final placeholder = S.current.toolbar_calloutPlaceholder;

    if (!selection.isValid || selection.start == selection.end) {
      final callout = '> [!$type]\n> $placeholder';
      final insertPos = selection.isValid ? selection.start : text.length;
      final needNewline = insertPos > 0 && text[insertPos - 1] != '\n';
      final newText = text.replaceRange(
        insertPos,
        insertPos,
        needNewline ? '\n$callout' : callout,
      );
      final placeholderStart =
          insertPos + (needNewline ? 1 : 0) + '> [!$type]\n> '.length;
      widget.controller.value = TextEditingValue(
        text: newText,
        selection: TextSelection(
          baseOffset: placeholderStart,
          extentOffset: placeholderStart + placeholder.length,
        ),
      );
    } else {
      final selectedText = selection.textInside(text);
      final lines = selectedText.split('\n');
      final quotedLines = lines.map((line) => '> $line').join('\n');
      final callout = '> [!$type]\n$quotedLines';
      final newText = text.replaceRange(
        selection.start,
        selection.end,
        callout,
      );
      final contentStart = selection.start + '> [!$type]\n'.length;
      widget.controller.value = TextEditingValue(
        text: newText,
        selection: TextSelection(
          baseOffset: contentStart,
          extentOffset: contentStart + quotedLines.length,
        ),
      );
    }

    widget.focusNode?.requestFocus();
  }

  /// 插入引用
  void insertQuote() {
    final selection = widget.controller.selection;
    final text = widget.controller.text;

    if (!selection.isValid || selection.start == selection.end) {
      final placeholder = S.current.toolbar_quotePlaceholder;
      final quote = '> $placeholder';
      final insertPos = selection.isValid ? selection.start : text.length;
      final needNewline = insertPos > 0 && text[insertPos - 1] != '\n';
      final newText = text.replaceRange(
        insertPos,
        insertPos,
        needNewline ? '\n$quote' : quote,
      );
      final placeholderStart = insertPos + (needNewline ? 1 : 0) + 2;
      widget.controller.value = TextEditingValue(
        text: newText,
        selection: TextSelection(
          baseOffset: placeholderStart,
          extentOffset: placeholderStart + placeholder.length,
        ),
      );
    } else {
      applyLinePrefix('> ');
      return;
    }

    widget.focusNode?.requestFocus();
  }

  /// 选择单张图片进行隐私打码并保存至相册/本地（纯 NodeSeek save-only 模式）。
  Future<void> pickAndMaskImage() async {
    try {
      final image = await _picker.pickImage(source: ImageSource.gallery);
      if (image == null || !mounted) return;
      final rawBytes = await image.readAsBytes();
      if (!mounted) return;
      final baseName = p.basenameWithoutExtension(image.name);
      await showImagePrivacyMaskPageWithResult(
        context,
        bytes: rawBytes,
        encodePng: true,
        saveOnlyMode: true,
        suggestedFilename: '${baseName}_masked',
      );
    } catch (e, s) {
      AppErrorHandler.handleUnexpected(e, s);
    }
  }

  Future<void> _notifyUploadDisabled() async {
    ToastService.showInfo(S.current.readerEditorUx_composerUploadDisabledHint);
  }

  List<ComposerToolAction> _buildToolActions(BuildContext context) {
    final l10n = S.current;
    final undo = widget.undoController;

    ComposerToolAction pinnable({
      required String id,
      required String label,
      required Widget icon,
      required VoidCallback run,
      required ComposerToolGroup group,
      String searchText = '',
      List<ComposerToolAction> children = const [],
      bool enabled = true,
    }) => ComposerToolAction(
      id: id,
      label: label,
      icon: icon,
      run: run,
      group: group,
      searchText: '$id $searchText',
      children: children,
      enabled: enabled,
      isPinned: () => _pinnedToolIds.contains(id),
      togglePinned: () => _togglePinTool(id, label),
    );

    return <ComposerToolAction>[
      if (undo != null) ...[
        pinnable(
          id: 'undo',
          label: l10n.common_undo,
          icon: const Icon(Symbols.undo_rounded),
          group: ComposerToolGroup.editing,
          searchText: 'undo 撤销',
          enabled: undo.value.canUndo,
          run: undo.undo,
        ),
        pinnable(
          id: 'redo',
          label: l10n.common_redo,
          icon: const Icon(Symbols.redo_rounded),
          group: ComposerToolGroup.editing,
          searchText: 'redo 重做',
          enabled: undo.value.canRedo,
          run: undo.redo,
        ),
      ],
      pinnable(
        id: 'bold',
        label: '加粗',
        icon: const FaIcon(FontAwesomeIcons.bold),
        group: ComposerToolGroup.format,
        searchText: 'bold strong 粗体 b',
        run: () => wrapSelection(
          '**',
          '**',
          placeholder: l10n.toolbar_boldPlaceholder,
        ),
      ),
      pinnable(
        id: 'italic',
        label: '斜体',
        icon: const FaIcon(FontAwesomeIcons.italic),
        group: ComposerToolGroup.format,
        searchText: 'italic em i',
        run: () => wrapSelection(
          '*',
          '*',
          placeholder: l10n.toolbar_italicPlaceholder,
        ),
      ),
      pinnable(
        id: 'strike',
        label: '删除线',
        icon: const FaIcon(FontAwesomeIcons.strikethrough),
        group: ComposerToolGroup.format,
        searchText: 'strike strikethrough del 删除',
        run: insertStrikethrough,
      ),
      pinnable(
        id: 'code',
        label: '行内代码',
        icon: const FaIcon(FontAwesomeIcons.code),
        group: ComposerToolGroup.format,
        searchText: 'code inline 代码',
        run: insertInlineCode,
      ),
      pinnable(
        id: 'heading',
        label: l10n.toolbar_h2,
        icon: const FaIcon(FontAwesomeIcons.heading),
        group: ComposerToolGroup.format,
        searchText: 'h1 h2 h3 h4 h5 heading title 标题',
        run: () => applyLinePrefix('## '),
        children: [
          for (var level = 1; level <= 5; level++)
            ComposerToolAction(
              id: 'heading.h$level',
              label: switch (level) {
                1 => l10n.toolbar_h1,
                2 => l10n.toolbar_h2,
                3 => l10n.toolbar_h3,
                4 => l10n.toolbar_h4,
                _ => l10n.toolbar_h5,
              },
              icon: const FaIcon(FontAwesomeIcons.heading),
              group: ComposerToolGroup.format,
              searchText: 'h$level heading 标题',
              run: () => applyLinePrefix('${'#' * level} '),
            ),
        ],
      ),
      pinnable(
        id: 'ul',
        label: '无序列表',
        icon: const FaIcon(FontAwesomeIcons.listUl),
        group: ComposerToolGroup.format,
        searchText: 'list ul bullet 列表',
        run: () => applyLinePrefix('- '),
      ),
      pinnable(
        id: 'ol',
        label: '有序列表',
        icon: const FaIcon(FontAwesomeIcons.listOl),
        group: ComposerToolGroup.format,
        searchText: 'list ol number 编号',
        run: () => applyLinePrefix('1. '),
      ),
      pinnable(
        id: 'quote',
        label: '引用',
        icon: const FaIcon(FontAwesomeIcons.quoteRight),
        group: ComposerToolGroup.format,
        searchText: 'quote blockquote >',
        run: insertQuote,
      ),
      // 插入组
      pinnable(
        id: 'mask',
        label: l10n.imageMask_title,
        icon: const FaIcon(FontAwesomeIcons.userShield),
        group: ComposerToolGroup.insert,
        searchText: 'mask privacy mosaic blur 打码 隐私 马赛克',
        run: pickAndMaskImage,
      ),
      pinnable(
        id: 'link',
        label: '链接',
        icon: const FaIcon(FontAwesomeIcons.link),
        group: ComposerToolGroup.insert,
        searchText: 'link url href 超链接',
        run: () => insertLink(context),
      ),
      pinnable(
        id: 'codeblock',
        label: '代码块',
        icon: const FaIcon(FontAwesomeIcons.fileCode),
        group: ComposerToolGroup.insert,
        searchText: 'codeblock pre snippet 多行代码',
        run: insertCodeBlock,
      ),
      pinnable(
        id: 'spoiler',
        label: l10n.toolbar_spoilerTooltip,
        icon: const FaIcon(FontAwesomeIcons.eyeSlash),
        group: ComposerToolGroup.insert,
        searchText: 'spoiler hide 隐藏 模糊 剧透',
        run: insertSpoiler,
      ),
      pinnable(
        id: 'callout',
        label: l10n.toolbar_calloutTooltip,
        icon: const FaIcon(FontAwesomeIcons.noteSticky),
        group: ComposerToolGroup.insert,
        searchText: 'callout note tip warning danger info 提示框 标注',
        run: () => insertCallout('note'),
        children: [
          for (final entry in const [
            ('note', 'Note', Symbols.sticky_note_2_rounded),
            ('tip', 'Tip', Symbols.lightbulb_rounded),
            ('info', 'Info', Symbols.info_rounded),
            ('warning', 'Warning', Symbols.warning_rounded),
            ('danger', 'Danger', Symbols.bolt_rounded),
          ])
            ComposerToolAction(
              id: 'callout.${entry.$1}',
              label: entry.$2,
              quickLabel: '${l10n.toolbar_calloutTooltip} · ${entry.$2}',
              icon: Icon(entry.$3),
              group: ComposerToolGroup.insert,
              searchText: 'callout ${entry.$1} 标注',
              run: () => insertCallout(entry.$1),
            ),
        ],
      ),
      pinnable(
        id: 'hr',
        label: '分隔线',
        icon: const Icon(Symbols.horizontal_rule_rounded),
        group: ComposerToolGroup.insert,
        searchText: 'hr divider line 分隔线',
        run: insertHorizontalRule,
      ),
      pinnable(
        id: 'grid',
        label: l10n.toolbar_imageGridTooltip,
        icon: const FaIcon(FontAwesomeIcons.tableColumns),
        group: ComposerToolGroup.insert,
        searchText: 'grid gallery 多图 宫格',
        run: wrapImagesInGrid,
      ),
      pinnable(
        id: 'image',
        label: '图片',
        icon: const FaIcon(FontAwesomeIcons.image),
        group: ComposerToolGroup.insert,
        searchText: 'image photo img upload picture 上传',
        run: _notifyUploadDisabled,
      ),
      pinnable(
        id: 'file',
        label: l10n.toolbar_attachFileTooltip,
        icon: const FaIcon(FontAwesomeIcons.paperclip),
        group: ComposerToolGroup.insert,
        searchText: 'file attachment upload paperclip 附件 文件',
        run: _notifyUploadDisabled,
      ),
      if (widget.showPanguButton && widget.onApplyPangu != null)
        pinnable(
          id: 'pangu',
          label: l10n.toolbar_mixOptimize,
          icon: const Icon(Symbols.auto_fix_high_rounded),
          group: ComposerToolGroup.editing,
          searchText: 'pangu spacing 混排 优化 空格',
          run: widget.onApplyPangu!,
        ),
    ];
  }

  Widget _buildPinnedBarButton(
    BuildContext context,
    ComposerToolAction action, {
    required bool compact,
  }) {
    if (action.id == 'heading') {
      final theme = Theme.of(context);
      return SwipeDismissiblePopupMenuButton<int>(
        requestFocus: PlatformUtils.isDesktop,
        icon: IconTheme.merge(
          data: IconThemeData(
            size: 16,
            color: theme.colorScheme.onSurfaceVariant,
          ),
          child: action.icon,
        ),
        tooltip: action.label,
        padding: EdgeInsets.zero,
        iconSize: 18,
        style: composerToolButtonStyle(context, compact: compact),
        itemBuilder: (_) => [
          PopupMenuItem(value: 1, child: Text(S.current.toolbar_h1)),
          PopupMenuItem(value: 2, child: Text(S.current.toolbar_h2)),
          PopupMenuItem(value: 3, child: Text(S.current.toolbar_h3)),
          PopupMenuItem(value: 4, child: Text(S.current.toolbar_h4)),
          PopupMenuItem(value: 5, child: Text(S.current.toolbar_h5)),
        ],
        onSelected: (level) => applyLinePrefix('${'#' * level} '),
      );
    }

    return IconButton(
      visualDensity: VisualDensity.standard,
      tooltip: action.label,
      onPressed: action.enabled ? action.run : null,
      style: composerToolButtonStyle(context, compact: compact),
      icon: IconTheme.merge(
        data: const IconThemeData(size: 16),
        child: action.icon,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final desktop = PlatformUtils.isDesktop;
    final catalog = _buildToolActions(context);
    final byId = {for (final a in catalog) a.id: a};
    final visiblePinned = _pinnedToolIds
        .map((id) => byId[id])
        .whereType<ComposerToolAction>()
        .toList();

    final hasMetadata = widget.metaBar != null;
    final showContextRow = !desktop && (hasMetadata || true);
    final contextRowHeight = hasMetadata
        ? math.max(38.0, MediaQuery.textScalerOf(context).scale(14) + 18)
        : 34.0;
    final formatRowHeight = desktop
        ? math.max(42.0, MediaQuery.textScalerOf(context).scale(14) + 20)
        : math.max(44.0, MediaQuery.textScalerOf(context).scale(14) + 22);
    final handleHeight = desktop ? 0.0 : ComposerToolsHandle.height;
    final contextSectionHeight = showContextRow ? contextRowHeight + 1.0 : 0.0;
    final footerHeight = desktop
        ? formatRowHeight + 4
        : contextSectionHeight + formatRowHeight;
    final baseHeight = footerHeight + handleHeight;

    final maxAvailable = MediaQuery.sizeOf(context).height * 0.48;
    _expansionHeight = math.min(
      desktop ? 340.0 : 320.0,
      math.max(180.0, maxAvailable - baseHeight),
    );

    final emojiButton = IconButton(
      icon: Icon(
        widget.isEmojiPanelVisible
            ? Symbols.keyboard_rounded
            : Symbols.sentiment_satisfied_rounded,
        size: 20,
      ),
      tooltip: widget.isEmojiPanelVisible
          ? context.l10n.common_edit
          : context.l10n.emoji_tab,
      onPressed: () {
        if (_presenting) _anchor.dismiss();
        widget.onToggleEmoji?.call();
      },
      isSelected: widget.isEmojiPanelVisible,
      style: composerToolButtonStyle(
        context,
        active: widget.isEmojiPanelVisible,
        compact: desktop,
      ),
    );

    final cursorSwipe = CursorSwipeControl(
      controller: widget.controller,
      focusNode: widget.focusNode,
      hintText: context.l10n.readerEditorUx_cursorSwipeHint,
      moveTooltip: context.l10n.readerEditorUx_cursorSwipeMove,
      selectTooltip: context.l10n.readerEditorUx_cursorSwipeSelect,
    );

    final toolsRow = Row(
      children: [
        emojiButton,
        ComposerToolbarDivider(anchor: _anchor),
        Expanded(
          child: ComposerCompactTools(
            anchor: _anchor,
            onResetPinned: _resetPinnedTools,
            child: FadingEdgeScrollView(
              fadeLeft: true,
              fadeRight: true,
              fadeExtent: 0.08,
              child: SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: Row(
                  children: [
                    for (final entry in visiblePinned)
                      _buildPinnedBarButton(context, entry, compact: desktop),
                    if (widget.showPanguButton &&
                        widget.onApplyPangu != null &&
                        !_pinnedToolIds.contains('pangu'))
                      IconButton(
                        icon: const Icon(
                          Symbols.auto_fix_high_rounded,
                          size: 19,
                        ),
                        tooltip: S.current.toolbar_mixOptimize,
                        onPressed: widget.onApplyPangu,
                        style: composerToolButtonStyle(
                          context,
                          compact: desktop,
                        ),
                      ),
                  ],
                ),
              ),
            ),
          ),
        ),
        ComposerToolbarDivider(anchor: _anchor),
        ComposerToolsToggle(
          anchor: _anchor,
          active: _anchor.expanded,
          compact: desktop,
          onPressed: toggleTools,
        ),
        if (widget.showPreviewButton) ...[
          const SizedBox(width: 2),
          IconButton(
            icon: AppIcon(
              widget.isPreview ? AppIcons.edit : AppIcons.openBook,
              size: 19,
            ),
            tooltip: widget.isPreview
                ? context.l10n.common_exitPreview
                : context.l10n.common_preview,
            onPressed: widget.onTogglePreview,
            style: composerToolButtonStyle(
              context,
              active: widget.isPreview,
              compact: desktop,
            ),
          ),
        ],
      ],
    );

    Widget buildFooter(double progress) {
      if (desktop) {
        return SizedBox(
          key: const ValueKey('composer-format-row'),
          height: footerHeight,
          child: Row(
            children: [
              Expanded(child: toolsRow),
              if (widget.undoController != null) ...[
                const SizedBox(width: 4),
                SizedBox(
                  height: 18,
                  child: VerticalDivider(
                    width: 8,
                    color: theme.colorScheme.outlineVariant,
                  ),
                ),
                for (final redo in [false, true])
                  ValueListenableBuilder<UndoHistoryValue>(
                    valueListenable: widget.undoController!,
                    builder: (context, val, _) => IconButton(
                      tooltip: redo
                          ? context.l10n.common_redo
                          : context.l10n.common_undo,
                      icon: Icon(
                        redo ? Symbols.redo_rounded : Symbols.undo_rounded,
                        size: 19,
                      ),
                      style: composerToolButtonStyle(context, compact: true),
                      onPressed: (redo ? val.canRedo : val.canUndo)
                          ? (redo
                                ? widget.undoController!.redo
                                : widget.undoController!.undo)
                          : null,
                    ),
                  ),
              ],
            ],
          ),
        );
      }

      return Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (showContextRow)
            ClipRect(
              child: Align(
                alignment: Alignment.topCenter,
                heightFactor: (1 - progress).clamp(0.0, 1.0),
                child: IgnorePointer(
                  ignoring: progress > 0.2,
                  child: Opacity(
                    opacity: (1 - progress * 1.4).clamp(0.0, 1.0),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        SizedBox(
                          key: const ValueKey('composer-context-row'),
                          height: contextRowHeight,
                          child: Padding(
                            padding: const EdgeInsets.symmetric(horizontal: 4),
                            child: Row(
                              mainAxisAlignment: hasMetadata
                                  ? MainAxisAlignment.start
                                  : MainAxisAlignment.end,
                              children: [
                                if (hasMetadata)
                                  Expanded(child: widget.metaBar!),
                                if (hasMetadata) const SizedBox(width: 6),
                                cursorSwipe,
                              ],
                            ),
                          ),
                        ),
                        Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 10),
                          child: Divider(
                            height: 1.0,
                            thickness: 0.6,
                            color: theme.colorScheme.outlineVariant.withValues(
                              alpha: theme.brightness == Brightness.dark
                                  ? 0.54
                                  : 0.4,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          SizedBox(
            key: const ValueKey('composer-format-row'),
            height: formatRowHeight,
            child: toolsRow,
          ),
        ],
      );
    }

    return TextFieldTapRegion(
      child: TapRegion(
        groupId: _anchor,
        onTapOutside: _presenting ? (_) => _anchor.dismiss() : null,
        child: Listener(
          onPointerCancel: (_) => _cancelDrag(),
          child: Center(
            heightFactor: 1,
            child: ConstrainedBox(
              constraints: BoxConstraints(
                maxWidth: desktop
                    ? 640
                    : (widget.docked ? double.infinity : 720),
              ),
              child: AnimatedBuilder(
                animation: _expandAnim,
                builder: (context, _) {
                  final progress = _expandAnim.value.clamp(0.0, 1.0);
                  final revealed = _expansionHeight * progress;
                  final collapsedContext = contextSectionHeight * progress;
                  final toolsFullHeight =
                      _expansionHeight + contextSectionHeight;
                  final toolsRevealedHeight = revealed + collapsedContext;

                  final island = ComposerIsland(
                    key: const ValueKey('composer-workbench'),
                    anchorSurfaceKey: _anchor.surfaceKey,
                    expansion: progress,
                    docked: !desktop && widget.docked,
                    bottomSafeInset: !desktop ? widget.bottomSafeInset : 0,
                    child: IconButtonTheme(
                      data: IconButtonThemeData(
                        style: composerToolButtonStyle(
                          context,
                          compact: desktop,
                        ),
                      ),
                      child: Padding(
                        padding: const EdgeInsets.all(4),
                        child: SizedBox(
                          height: baseHeight + revealed,
                          child: Stack(
                            clipBehavior: Clip.hardEdge,
                            children: [
                              if (_presenting && _expandedTools != null)
                                Positioned(
                                  key: const ValueKey(
                                    'composer-tools-grid-region',
                                  ),
                                  left: 0,
                                  right: 0,
                                  top: handleHeight,
                                  height: toolsFullHeight,
                                  child: ClipRect(
                                    clipper: _ToolsRevealClipper(
                                      toolsRevealedHeight,
                                    ),
                                    child: IgnorePointer(
                                      ignoring: progress < 0.98,
                                      child: Opacity(
                                        opacity: const Interval(
                                          0.08,
                                          0.68,
                                        ).transform(progress),
                                        child: _expandedTools!,
                                      ),
                                    ),
                                  ),
                                ),
                              Positioned(
                                left: 0,
                                right: 0,
                                bottom: 0,
                                child: GestureDetector(
                                  behavior: HitTestBehavior.translucent,
                                  onVerticalDragStart: desktop
                                      ? null
                                      : _startDrag,
                                  onVerticalDragUpdate: desktop
                                      ? null
                                      : _dragUpdate,
                                  onVerticalDragEnd: desktop
                                      ? null
                                      : (details) => _endDrag(
                                          details.primaryVelocity ?? 0,
                                        ),
                                  onVerticalDragCancel: desktop
                                      ? null
                                      : _cancelDrag,
                                  child: buildFooter(progress),
                                ),
                              ),
                              if (!desktop)
                                Positioned(
                                  left: 0,
                                  right: 0,
                                  top: 0,
                                  height: handleHeight,
                                  child: ComposerToolsHandle(
                                    label: _anchor.expanded
                                        ? context
                                              .l10n
                                              .readerEditorUx_composerCollapseTools
                                        : context
                                              .l10n
                                              .readerEditorUx_composerExpandTools,
                                    expanded: _anchor.expanded,
                                    onActivate: toggleTools,
                                    onDragStart: _startDrag,
                                    onDragUpdate: _dragUpdate,
                                    onDragEnd: (details) => _endDrag(
                                      details.primaryVelocity ?? 0,
                                    ),
                                    onDragCancel: _cancelDrag,
                                  ),
                                ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  );

                  final banner = widget.topBanner;
                  if (banner == null) return island;

                  final bannerVisibility = (1 - progress * 2.2).clamp(0.0, 1.0);
                  return Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      if (bannerVisibility > 0)
                        ClipRect(
                          child: Align(
                            alignment: Alignment.bottomCenter,
                            heightFactor: bannerVisibility,
                            child: IgnorePointer(
                              ignoring: progress > 0.1,
                              child: Opacity(
                                opacity: bannerVisibility,
                                child: Padding(
                                  padding: EdgeInsets.fromLTRB(
                                    desktop ? 0 : kComposerIslandInset,
                                    0,
                                    desktop ? 0 : kComposerIslandInset,
                                    8,
                                  ),
                                  child: banner,
                                ),
                              ),
                            ),
                          ),
                        ),
                      island,
                    ],
                  );
                },
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _ToolsRevealClipper extends CustomClipper<Rect> {
  const _ToolsRevealClipper(this.height);

  final double height;

  @override
  Rect getClip(Size size) =>
      Rect.fromLTWH(0, 0, size.width, height.clamp(0.0, size.height));

  @override
  bool shouldReclip(_ToolsRevealClipper oldClipper) =>
      oldClipper.height != height;
}
