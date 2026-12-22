import 'dart:async';
import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:font_awesome_flutter/font_awesome_flutter.dart';
import 'package:file_picker/file_picker.dart';
import 'package:image_picker/image_picker.dart';
import 'package:super_clipboard/super_clipboard.dart';
import 'package:path_provider/path_provider.dart';
import 'package:path/path.dart' as p;

import 'package:dio/dio.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../../services/app_error_handler.dart';
import '../../services/nodeseek/node_seek_client.dart';
import '../../services/nodeseek/node_seek_service.dart';
import '../../services/toast_service.dart';
import '../common/fading_edge_scroll_view.dart';
import 'cursor_swipe_control.dart';
import 'image_privacy_mask_page.dart';
import 'image_upload_dialog.dart';
import 'link_insert_dialog.dart';
import '../common/dismissible_popup_menu.dart';
import '../../../../../l10n/s.dart';

/// 可自定义钉选的工具项元数据
class _ComposerToolEntry {
  final String id;
  final String label;
  final List<String> keywords;
  final FaIconData icon;
  final VoidCallback? onTap;
  final bool isLoading;
  final String? badgeLabel;

  const _ComposerToolEntry({
    required this.id,
    required this.label,
    required this.keywords,
    required this.icon,
    this.onTap,
    this.isLoading = false,
    this.badgeLabel,
  });

  bool matches(String query) {
    if (query.isEmpty) return true;
    final lower = query.toLowerCase();
    if (label.toLowerCase().contains(lower)) return true;
    return keywords.any((k) => k.toLowerCase().contains(lower));
  }
}

/// Markdown 工具栏组件
/// 提供格式化按钮、预览切换和图片上传功能（纯按钮行，不含面板和间距）
class MarkdownToolbar extends StatefulWidget {
  /// 内容控制器（必需，用于文本操作）
  final TextEditingController controller;

  /// 内容焦点节点（可选，用于恢复焦点）
  final FocusNode? focusNode;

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

  const MarkdownToolbar({
    super.key,
    required this.controller,
    this.focusNode,
    this.showPreviewButton = true,
    this.isPreview = false,
    this.onTogglePreview,
    this.onApplyPangu,
    this.showPanguButton = false,
    this.onToggleEmoji,
    this.isEmojiPanelVisible = false,
  });

  @override
  State<MarkdownToolbar> createState() => MarkdownToolbarState();
}

class MarkdownToolbarState extends State<MarkdownToolbar> {
  static const String _pinnedToolsPrefsKey = 'pref_composer_pinned_tools_v1';
  static const List<String> _defaultPinnedToolIds = <String>[
    'mask',
    'bold',
    'code',
    'link',
    'quote',
  ];

  final _picker = ImagePicker();
  final _toolSearchController = TextEditingController();
  int _uploadingCount = 0;
  String? _uploadProgress; // 批量上传进度，如 "3/22"
  bool _toolsExpanded = false;
  String _toolQuery = '';
  List<String> _pinnedToolIds = List<String>.from(_defaultPinnedToolIds);

  bool get _isUploading => _uploadingCount > 0;

  @override
  void initState() {
    super.initState();
    HardwareKeyboard.instance.addHandler(_handleRawKeyEvent);
    unawaited(_loadPinnedTools());
  }

  @override
  void dispose() {
    HardwareKeyboard.instance.removeHandler(_handleRawKeyEvent);
    _toolSearchController.dispose();
    super.dispose();
  }

  Future<void> _loadPinnedTools() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final saved = prefs.getStringList(_pinnedToolsPrefsKey);
      if (saved != null && saved.isNotEmpty && mounted) {
        setState(() => _pinnedToolIds = saved);
      }
    } catch (_) {}
  }

  Future<void> _togglePinTool(_ComposerToolEntry entry) async {
    final next = List<String>.from(_pinnedToolIds);
    final pinned = next.contains(entry.id);
    if (pinned) {
      next.remove(entry.id);
    } else {
      next.add(entry.id);
    }
    HapticFeedback.selectionClick();
    setState(() => _pinnedToolIds = next);
    ToastService.showInfo(
      pinned
          ? S.current.readerEditorUx_composerUnpinTool(entry.label)
          : S.current.readerEditorUx_composerPinTool(entry.label),
    );
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setStringList(_pinnedToolsPrefsKey, next);
    } catch (_) {}
  }

  /// 全局键盘事件处理，检测 Cmd+V / Ctrl+V 粘贴图片
  bool _handleRawKeyEvent(KeyEvent event) {
    if (widget.focusNode == null || !widget.focusNode!.hasFocus) return false;
    if (event is KeyDownEvent &&
        event.logicalKey == LogicalKeyboardKey.keyV &&
        !HardwareKeyboard.instance.isShiftPressed &&
        !HardwareKeyboard.instance.isAltPressed &&
        (HardwareKeyboard.instance.isMetaPressed ||
            HardwareKeyboard.instance.isControlPressed)) {
      _handlePasteImage();
      // 不返回 true：让 TextField 自行处理文本粘贴，
      // 仅在检测到图片时通过上传流程处理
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

  /// 处理粘贴事件：仅检测剪贴板图片，文本粘贴由 TextField 自行处理
  Future<void> _handlePasteImage() async {
    try {
      final clipboard = SystemClipboard.instance;
      if (clipboard == null) return;
      final reader = await clipboard.read();
      final result = await readImageFromReader(reader);
      if (result != null) {
        final (bytes, ext) = result;
        final tempDir = await getTemporaryDirectory();
        final fileName = 'paste_${DateTime.now().millisecondsSinceEpoch}.$ext';
        final tempFile = File(p.join(tempDir.path, fileName));
        await tempFile.writeAsBytes(bytes);

        if (!mounted) return;
        await uploadImageFromPath(
          imagePath: tempFile.path,
          imageName: fileName,
        );
      }
    } catch (_) {
      // 读取图片失败，忽略，文本粘贴由 TextField 自行处理
    }
  }

  /// 从字节数据上传图片（供 markdown_editor.dart 调用）
  Future<void> uploadImageFromBytes({
    required Uint8List bytes,
    required String fileName,
  }) async {
    try {
      final tempDir = await getTemporaryDirectory();
      final tempFile = File(p.join(tempDir.path, fileName));
      await tempFile.writeAsBytes(bytes);

      if (!mounted) return;
      await uploadImageFromPath(imagePath: tempFile.path, imageName: fileName);
    } on DioException catch (_) {
      // 网络错误已由 ErrorInterceptor 处理
    } catch (e, s) {
      AppErrorHandler.handleUnexpected(e, s);
    }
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
    if (!selection.isValid) return;

    final text = widget.controller.text;

    if (selection.start == selection.end && placeholder != null) {
      // 没有选中文本，插入带占位符的内容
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
  }

  /// 在行首添加前缀（用于标题、列表等）
  void applyLinePrefix(String prefix) {
    final selection = widget.controller.selection;
    final text = widget.controller.text;

    if (!selection.isValid) {
      // 没有选中，在文本末尾添加
      final newText = text.isEmpty ? prefix : '$text\n$prefix';
      widget.controller.value = TextEditingValue(
        text: newText,
        selection: TextSelection.collapsed(offset: newText.length),
      );
      return;
    }

    // 找到选中区域所在行的开始位置
    int lineStart = selection.start;
    while (lineStart > 0 && text[lineStart - 1] != '\n') {
      lineStart--;
    }

    // 检查行首是否已有相同前缀
    final lineEnd = text.indexOf('\n', lineStart);
    final currentLine = lineEnd == -1
        ? text.substring(lineStart)
        : text.substring(lineStart, lineEnd);

    if (currentLine.startsWith(prefix)) {
      // 已有前缀，移除它
      final newText = text.replaceRange(
        lineStart,
        lineStart + prefix.length,
        '',
      );
      widget.controller.value = TextEditingValue(
        text: newText,
        selection: TextSelection.collapsed(
          offset: selection.start - prefix.length,
        ),
      );
    } else {
      // 添加前缀
      final newText = text.replaceRange(lineStart, lineStart, prefix);
      widget.controller.value = TextEditingValue(
        text: newText,
        selection: TextSelection.collapsed(
          offset: selection.start + prefix.length,
        ),
      );
    }
  }

  /// 插入代码块（带占位符并自动选中）
  void insertCodeBlock() {
    final selection = widget.controller.selection;
    final text = widget.controller.text;

    if (!selection.isValid) {
      // 没有选中，在文本末尾插入
      final placeholder = S.current.toolbar_codePlaceholder;
      final codeBlock = '```\n$placeholder\n```';
      final newText = text.isEmpty ? codeBlock : '$text\n$codeBlock';
      final placeholderStart =
          newText.length - codeBlock.length + 4; // 4 = '```\n'.length

      widget.controller.value = TextEditingValue(
        text: newText,
        selection: TextSelection(
          baseOffset: placeholderStart,
          extentOffset: placeholderStart + placeholder.length,
        ),
      );
    } else {
      // 有选中文本，用代码块包裹
      final selectedText = selection.textInside(text);
      final codeBlock = '```\n$selectedText\n```';
      final newText = text.replaceRange(
        selection.start,
        selection.end,
        codeBlock,
      );

      // 选中代码块内的文本
      final contentStart = selection.start + 4; // 4 = '```\n'.length
      widget.controller.value = TextEditingValue(
        text: newText,
        selection: TextSelection(
          baseOffset: contentStart,
          extentOffset: contentStart + selectedText.length,
        ),
      );
    }

    // 请求焦点以便用户可以立即开始输入
    widget.focusNode?.requestFocus();
  }

  /// 插入链接（显示对话框）
  Future<void> insertLink(BuildContext context) async {
    final selection = widget.controller.selection;
    final text = widget.controller.text;

    // 获取选中的文本作为初始链接文本
    String? initialText;
    if (selection.isValid && selection.start != selection.end) {
      initialText = selection.textInside(text);
    }

    // 显示对话框
    final result = await showLinkInsertDialog(
      context,
      initialText: initialText,
    );

    if (result == null) {
      // 用户取消
      widget.focusNode?.requestFocus();
      return;
    }

    final linkText = result['text']!;
    final url = result['url']!;
    final link = '[$linkText]($url)';

    // 插入链接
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

  /// 插入删除线（带占位符并自动选中）
  void insertStrikethrough() {
    final selection = widget.controller.selection;
    final text = widget.controller.text;

    if (!selection.isValid || selection.start == selection.end) {
      // 没有选中文本，插入带占位符的删除线
      final placeholder = S.current.toolbar_strikethroughPlaceholder;
      final strikethrough = '~~$placeholder~~';
      final insertPos = selection.isValid ? selection.start : text.length;
      final newText = text.replaceRange(insertPos, insertPos, strikethrough);

      // 选中占位符
      widget.controller.value = TextEditingValue(
        text: newText,
        selection: TextSelection(
          baseOffset: insertPos + 2, // 2 = '~~'.length
          extentOffset: insertPos + 2 + placeholder.length,
        ),
      );
    } else {
      // 有选中文本，用删除线包裹
      final selectedText = selection.textInside(text);
      final strikethrough = '~~$selectedText~~';
      final newText = text.replaceRange(
        selection.start,
        selection.end,
        strikethrough,
      );

      // 选中删除线内容
      widget.controller.value = TextEditingValue(
        text: newText,
        selection: TextSelection(
          baseOffset: selection.start + 2,
          extentOffset: selection.start + 2 + selectedText.length,
        ),
      );
    }

    widget.focusNode?.requestFocus();
  }

  /// 插入剧透标记（带占位符并自动选中）
  void insertSpoiler() {
    final selection = widget.controller.selection;
    final text = widget.controller.text;

    if (!selection.isValid || selection.start == selection.end) {
      // 没有选中文本，插入带占位符的剧透
      final placeholder = S.current.toolbar_spoilerPlaceholder;
      final spoiler = '[spoiler]$placeholder[/spoiler]';
      final insertPos = selection.isValid ? selection.start : text.length;
      final newText = text.replaceRange(insertPos, insertPos, spoiler);

      // 选中占位符
      widget.controller.value = TextEditingValue(
        text: newText,
        selection: TextSelection(
          baseOffset: insertPos + '[spoiler]'.length,
          extentOffset: insertPos + '[spoiler]'.length + placeholder.length,
        ),
      );
    } else {
      // 有选中文本，用剧透标记包裹
      final selectedText = selection.textInside(text);
      final spoiler = '[spoiler]$selectedText[/spoiler]';
      final newText = text.replaceRange(
        selection.start,
        selection.end,
        spoiler,
      );

      // 选中剧透内容
      widget.controller.value = TextEditingValue(
        text: newText,
        selection: TextSelection(
          baseOffset: selection.start + '[spoiler]'.length,
          extentOffset:
              selection.start + '[spoiler]'.length + selectedText.length,
        ),
      );
    }

    widget.focusNode?.requestFocus();
  }

  /// 插入行内代码（带占位符并自动选中）
  void insertInlineCode() {
    final selection = widget.controller.selection;
    final text = widget.controller.text;

    if (!selection.isValid || selection.start == selection.end) {
      // 没有选中文本，插入带占位符的代码
      final placeholder = S.current.codeBlock_code;
      final code = '`$placeholder`';
      final insertPos = selection.isValid ? selection.start : text.length;
      final newText = text.replaceRange(insertPos, insertPos, code);

      // 选中占位符
      widget.controller.value = TextEditingValue(
        text: newText,
        selection: TextSelection(
          baseOffset: insertPos + 1, // 1 = '`'.length
          extentOffset: insertPos + 1 + placeholder.length,
        ),
      );
    } else {
      // 有选中文本，用代码包裹
      final selectedText = selection.textInside(text);
      final code = '`$selectedText`';
      final newText = text.replaceRange(selection.start, selection.end, code);

      // 选中代码内容
      widget.controller.value = TextEditingValue(
        text: newText,
        selection: TextSelection(
          baseOffset: selection.start + 1,
          extentOffset: selection.start + 1 + selectedText.length,
        ),
      );
    }

    widget.focusNode?.requestFocus();
  }

  /// 将选中的图片包裹为网格
  /// 如果没有选中，则查找光标附近的连续图片
  void wrapImagesInGrid() {
    final text = widget.controller.text;
    final selection = widget.controller.selection;
    if (!selection.isValid) return;

    // 图片 markdown 正则：![alt](url) 或 ![alt](url "title")
    final imageRegex = RegExp(r'!\[[^\]]*\]\([^)]+\)');

    // 如果有选中文本，检查是否包含图片
    if (selection.start != selection.end) {
      final selectedText = text.substring(selection.start, selection.end);
      final images = imageRegex.allMatches(selectedText).toList();

      if (images.length >= 2) {
        // 选中区域包含多张图片，直接包裹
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

    // 没有选中或选中区域图片不足，查找所有连续图片块
    final allImages = imageRegex.allMatches(text).toList();
    if (allImages.length < 2) {
      // 图片数量不足
      _showToast(S.current.toolbar_gridMinImages);
      return;
    }

    // 查找光标所在位置附近的连续图片块
    final cursorPos = selection.start;

    // 找到包含光标位置的连续图片组
    int? groupStart;
    int? groupEnd;
    int consecutiveStart = 0;

    for (int i = 0; i < allImages.length; i++) {
      final match = allImages[i];

      // 检查是否与前一个图片连续（之间只有空白）
      if (i == 0) {
        consecutiveStart = i;
      } else {
        final prevMatch = allImages[i - 1];
        final between = text.substring(prevMatch.end, match.start);
        if (between.trim().isNotEmpty) {
          // 不连续，开始新组
          consecutiveStart = i;
        }
      }

      // 检查光标是否在这个图片附近
      if (cursorPos >= allImages[consecutiveStart].start &&
          cursorPos <= match.end + 10) {
        groupStart = allImages[consecutiveStart].start;
        groupEnd = match.end;

        // 继续查找后续连续的图片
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

    if (groupStart == null || groupEnd == null) {
      // 找不到光标附近的图片组，使用所有图片
      groupStart = allImages.first.start;
      groupEnd = allImages.last.end;
    }

    // 检查选中的图片数量
    final groupText = text.substring(groupStart, groupEnd);
    final groupImages = imageRegex.allMatches(groupText).toList();

    if (groupImages.length < 2) {
      _showToast(S.current.toolbar_gridNeedConsecutive);
      return;
    }

    // 检查是否已经在 grid 内
    final beforeGroup = text.substring(0, groupStart);
    final afterGroup = text.substring(groupEnd);
    if (beforeGroup.trimRight().endsWith('[grid]') &&
        afterGroup.trimLeft().startsWith('[/grid]')) {
      _showToast(S.current.toolbar_imagesAlreadyInGrid);
      return;
    }

    // 包裹图片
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

  void _showToast(String message) {
    ToastService.showInfo(message);
  }

  /// 插入模板（NodeSeek 不支持模板功能）
  Future<void> insertTemplate(BuildContext context) async {
    // NodeSeek 没有模板接口，此功能已移除
    widget.focusNode?.requestFocus();
  }

  /// 插入 Obsidian Callout（带占位符并自动选中）
  void insertCallout(String type) {
    final selection = widget.controller.selection;
    final text = widget.controller.text;
    final placeholder = S.current.toolbar_calloutPlaceholder;

    if (!selection.isValid || selection.start == selection.end) {
      // 没有选中文本，插入带占位符的 callout
      final callout = '> [!$type]\n> $placeholder';
      final insertPos = selection.isValid ? selection.start : text.length;

      final needNewline = insertPos > 0 && text[insertPos - 1] != '\n';
      final newText = text.replaceRange(
        insertPos,
        insertPos,
        needNewline ? '\n$callout' : callout,
      );

      // 选中占位符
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
      // 有选中文本，将每行添加 > 前缀并加上 callout 头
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

  /// 插入引用（带占位符并自动选中）
  void insertQuote() {
    final selection = widget.controller.selection;
    final text = widget.controller.text;

    if (!selection.isValid || selection.start == selection.end) {
      // 没有选中文本，插入带占位符的引用
      final placeholder = S.current.toolbar_quotePlaceholder;
      final quote = '> $placeholder';
      final insertPos = selection.isValid ? selection.start : text.length;

      // 如果不在行首，先添加换行
      final needNewline = insertPos > 0 && text[insertPos - 1] != '\n';
      final newText = text.replaceRange(
        insertPos,
        insertPos,
        needNewline ? '\n$quote' : quote,
      );

      // 选中占位符
      final placeholderStart =
          insertPos + (needNewline ? 1 : 0) + 2; // '> '.length
      widget.controller.value = TextEditingValue(
        text: newText,
        selection: TextSelection(
          baseOffset: placeholderStart,
          extentOffset: placeholderStart + placeholder.length,
        ),
      );
    } else {
      // 有选中文本，在行首添加 >
      applyLinePrefix('> ');
      return;
    }

    widget.focusNode?.requestFocus();
  }

  /// 从文件路径上传图片（公开方法，供外部调用）
  Future<void> uploadImageFromPath({
    required String imagePath,
    required String imageName,
  }) async {
    try {
      // 显示确认弹框
      if (!mounted) return;
      final result = await showImageUploadDialog(
        context,
        imagePath: imagePath,
        imageName: imageName,
      );
      if (result == null) return; // 用户取消

      setState(() => _uploadingCount++);

      try {
        final service = NodeSeekClient();
        final uploadResult = await service.uploadImage(result.path);

        if (!mounted) return;
        // 使用 NodeSeek 兼容格式：![alt|widthxheight](url)
        // 图片独占一行：光标前不是换行符或文本开头时，先补一个换行
        final selection = widget.controller.selection;
        final text = widget.controller.text;
        final needsLeadingNewline =
            selection.isValid &&
            selection.start > 0 &&
            text[selection.start - 1] != '\n';
        final prefix = needsLeadingNewline ? '\n' : '';
        insertText(
          '$prefix${uploadResult.toMarkdown(alt: result.originalName)}\n',
        );
      } finally {
        if (mounted) {
          setState(() => _uploadingCount--);
        }
      }
    } on DioException catch (_) {
      // 网络错误已由 ErrorInterceptor 处理
    } catch (e, s) {
      AppErrorHandler.handleUnexpected(e, s);
    }
  }

  /// 选择单张图片进行隐私打码后再进入上传流程。
  /// NodeSeek 官方站点禁用直接文件上传时，自动切换为「仅保存打码图到相册/本地」回退模式。
  Future<void> pickAndMaskImage() async {
    try {
      final image = await _picker.pickImage(source: ImageSource.gallery);
      if (image == null || !mounted) return;
      final rawBytes = await image.readAsBytes();
      if (!mounted) return;
      final baseName = p.basenameWithoutExtension(image.name);
      final saveOnly = NodeSeekService.isOfficialHost;
      final result = await showImagePrivacyMaskPageWithResult(
        context,
        bytes: rawBytes,
        encodePng: true,
        saveOnlyMode: saveOnly,
        suggestedFilename: '${baseName}_masked',
      );
      if (result == null || !mounted) return;
      if (result is ImagePrivacyMaskSaved) {
        return;
      }
      if (result is ImagePrivacyMaskApplied) {
        final tempDir = await getTemporaryDirectory();
        final fileName =
            '${baseName}_masked_${DateTime.now().millisecondsSinceEpoch}.png';
        final tempFile = File(p.join(tempDir.path, fileName));
        await tempFile.writeAsBytes(result.bytes);
        if (!mounted) return;
        await uploadImageFromPath(
          imagePath: tempFile.path,
          imageName: fileName,
        );
      }
    } on DioException catch (_) {
      // 网络错误已由 ErrorInterceptor 处理
    } catch (e, s) {
      AppErrorHandler.handleUnexpected(e, s);
    }
  }

  Future<void> _pickAndUploadImages() async {
    if (NodeSeekService.isOfficialHost) {
      ToastService.showInfo(
        S.current.readerEditorUx_composerUploadDisabledHint,
      );
      return;
    }
    try {
      final List<XFile> images = await _picker.pickMultiImage();
      if (images.isEmpty) return;

      // 只选了一张，走单图流程
      if (images.length == 1) {
        await uploadImageFromPath(
          imagePath: images.first.path,
          imageName: images.first.name,
        );
        return;
      }

      // 多张图片，走多图确认弹框
      if (!mounted) return;
      final results = await showMultiImageUploadDialog(
        context,
        imagePaths: images.map((e) => e.path).toList(),
        imageNames: images.map((e) => e.name).toList(),
      );
      if (results == null || results.isEmpty) return;

      final count = results.length;
      setState(() => _uploadingCount += count);

      try {
        final service = NodeSeekClient();

        // 串行上传，避免触发服务端速率限制
        final markdowns = <String>[];
        for (int i = 0; i < results.length; i++) {
          final result = results[i];
          if (mounted) {
            setState(() => _uploadProgress = '${i + 1}/${results.length}');
          }
          final uploadResult = await service.uploadImage(result.path);
          markdowns.add(uploadResult.toMarkdown(alt: result.originalName));
        }

        if (!mounted) return;

        // 插入 markdown
        final selection = widget.controller.selection;
        final text = widget.controller.text;
        final needsLeadingNewline =
            selection.isValid &&
            selection.start > 0 &&
            text[selection.start - 1] != '\n';
        final prefix = needsLeadingNewline ? '\n' : '';

        if (markdowns.length >= 3) {
          // ≥3 张自动包裹 [grid]
          insertText('$prefix[grid]\n${markdowns.join('\n')}\n[/grid]\n');
        } else {
          insertText('$prefix${markdowns.join('\n')}\n');
        }
      } finally {
        if (mounted) {
          setState(() {
            _uploadingCount -= count;
            _uploadProgress = null;
          });
        }
      }
    } on DioException catch (_) {
      // 网络错误已由 ErrorInterceptor 处理
    } catch (e, s) {
      AppErrorHandler.handleUnexpected(e, s);
    }
  }

  /// 选择并上传附件（支持任意文件类型）
  Future<void> _pickAndUploadFile() async {
    if (NodeSeekService.isOfficialHost) {
      ToastService.showInfo(
        S.current.readerEditorUx_composerUploadDisabledHint,
      );
      return;
    }
    try {
      final files = await FilePicker.pickFiles();
      if (files.isEmpty) return;
      final file = files.first;
      if (file.path == null) return;

      setState(() => _uploadingCount++);

      try {
        final service = NodeSeekClient();
        final uploadResult = await service.uploadFile(file.path!);

        if (!mounted) return;

        final selection = widget.controller.selection;
        final text = widget.controller.text;
        final needsLeadingNewline =
            selection.isValid &&
            selection.start > 0 &&
            text[selection.start - 1] != '\n';
        final prefix = needsLeadingNewline ? '\n' : '';
        insertText('$prefix${uploadResult.toAutoMarkdown()}\n');
      } finally {
        if (mounted) {
          setState(() => _uploadingCount--);
        }
      }
    } on DioException catch (_) {
      // 网络错误已由 ErrorInterceptor 处理
    } catch (e, s) {
      AppErrorHandler.handleUnexpected(e, s);
    }
  }

  List<_ComposerToolEntry> _buildToolCatalog(BuildContext context) {
    final l10n = S.current;
    return [
      _ComposerToolEntry(
        id: 'image',
        label: '图片',
        keywords: const ['image', 'photo', 'img', 'upload', 'picture', '上传'],
        icon: FontAwesomeIcons.image,
        onTap: _isUploading ? null : _pickAndUploadImages,
        isLoading: _isUploading,
        badgeLabel: _uploadProgress,
      ),
      _ComposerToolEntry(
        id: 'mask',
        label: l10n.imageMask_title,
        keywords: const ['mask', 'privacy', 'mosaic', 'blur', '打码', '隐私', '马赛克'],
        icon: FontAwesomeIcons.userShield,
        onTap: _isUploading ? null : pickAndMaskImage,
      ),
      _ComposerToolEntry(
        id: 'file',
        label: '附件',
        keywords: const ['file', 'attachment', 'upload', 'paperclip', '文件'],
        icon: FontAwesomeIcons.paperclip,
        onTap: _isUploading ? null : _pickAndUploadFile,
      ),
      _ComposerToolEntry(
        id: 'h2',
        label: l10n.toolbar_h2,
        keywords: const ['h1', 'h2', 'h3', 'heading', 'title', '标题'],
        icon: FontAwesomeIcons.heading,
        onTap: () => applyLinePrefix('## '),
      ),
      _ComposerToolEntry(
        id: 'bold',
        label: '加粗',
        keywords: const ['bold', 'strong', '粗体', 'b'],
        icon: FontAwesomeIcons.bold,
        onTap: () => wrapSelection(
          '**',
          '**',
          placeholder: l10n.toolbar_boldPlaceholder,
        ),
      ),
      _ComposerToolEntry(
        id: 'italic',
        label: '斜体',
        keywords: const ['italic', 'em', 'i'],
        icon: FontAwesomeIcons.italic,
        onTap: () => wrapSelection(
          '*',
          '*',
          placeholder: l10n.toolbar_italicPlaceholder,
        ),
      ),
      _ComposerToolEntry(
        id: 'strike',
        label: '删除线',
        keywords: const ['strike', 'strikethrough', 'del', '删除'],
        icon: FontAwesomeIcons.strikethrough,
        onTap: insertStrikethrough,
      ),
      _ComposerToolEntry(
        id: 'spoiler',
        label: '剧透',
        keywords: const ['spoiler', 'hide', '隐藏', '模糊'],
        icon: FontAwesomeIcons.eyeSlash,
        onTap: insertSpoiler,
      ),
      _ComposerToolEntry(
        id: 'ul',
        label: '无序列表',
        keywords: const ['list', 'ul', 'bullet', '列表'],
        icon: FontAwesomeIcons.listUl,
        onTap: () => applyLinePrefix('- '),
      ),
      _ComposerToolEntry(
        id: 'ol',
        label: '有序列表',
        keywords: const ['list', 'ol', 'number', '编号'],
        icon: FontAwesomeIcons.listOl,
        onTap: () => applyLinePrefix('1. '),
      ),
      _ComposerToolEntry(
        id: 'link',
        label: '链接',
        keywords: const ['link', 'url', 'href', '超链接'],
        icon: FontAwesomeIcons.link,
        onTap: () => insertLink(context),
      ),
      _ComposerToolEntry(
        id: 'quote',
        label: '引用',
        keywords: const ['quote', 'blockquote', '>'],
        icon: FontAwesomeIcons.quoteRight,
        onTap: insertQuote,
      ),
      _ComposerToolEntry(
        id: 'callout',
        label: 'Callout',
        keywords: const ['callout', 'note', 'tip', 'warning', '提示框'],
        icon: FontAwesomeIcons.noteSticky,
        onTap: () => insertCallout('note'),
      ),
      _ComposerToolEntry(
        id: 'code',
        label: '行内代码',
        keywords: const ['code', 'inline', '代码'],
        icon: FontAwesomeIcons.code,
        onTap: insertInlineCode,
      ),
      _ComposerToolEntry(
        id: 'codeblock',
        label: '代码块',
        keywords: const ['codeblock', 'pre', 'snippet', '多行代码'],
        icon: FontAwesomeIcons.fileCode,
        onTap: insertCodeBlock,
      ),
      _ComposerToolEntry(
        id: 'grid',
        label: '图片网格',
        keywords: const ['grid', 'gallery', '多图', '宫格'],
        icon: FontAwesomeIcons.tableColumns,
        onTap: wrapImagesInGrid,
      ),
    ];
  }

  Widget _buildExpandedToolsPanel(
    BuildContext context,
    ThemeData theme,
    List<_ComposerToolEntry> catalog,
  ) {
    final cs = theme.colorScheme;
    final l10n = context.l10n;
    final filtered = catalog.where((e) => e.matches(_toolQuery)).toList();
    final pinned = filtered
        .where((e) => _pinnedToolIds.contains(e.id))
        .toList();

    return Container(
      constraints: const BoxConstraints(maxHeight: 240),
      margin: const EdgeInsets.fromLTRB(8, 6, 8, 2),
      padding: const EdgeInsets.fromLTRB(10, 8, 10, 8),
      decoration: BoxDecoration(
        color: cs.surfaceContainerLow,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(
          color: cs.outlineVariant.withValues(alpha: 0.45),
          width: 0.75,
        ),
      ),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final columns = (constraints.maxWidth / 76).floor().clamp(3, 6);
          return Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // 搜索输入框
              SizedBox(
                height: 34,
                child: TextField(
                  controller: _toolSearchController,
                  onChanged: (value) =>
                      setState(() => _toolQuery = value.trim()),
                  style: theme.textTheme.bodySmall,
                  decoration: InputDecoration(
                    hintText: l10n.readerEditorUx_composerSearchTools,
                    prefixIcon: const Icon(Icons.search_rounded, size: 16),
                    suffixIcon: _toolQuery.isNotEmpty
                        ? IconButton(
                            icon: const Icon(Icons.close_rounded, size: 14),
                            padding: EdgeInsets.zero,
                            onPressed: () {
                              _toolSearchController.clear();
                              setState(() => _toolQuery = '');
                            },
                          )
                        : null,
                    filled: true,
                    fillColor: cs.surfaceContainerHighest.withValues(
                      alpha: 0.65,
                    ),
                    contentPadding: const EdgeInsets.symmetric(horizontal: 10),
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(10),
                      borderSide: BorderSide.none,
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 8),
              Flexible(
                child: filtered.isEmpty
                    ? Center(
                        child: Padding(
                          padding: const EdgeInsets.all(16),
                          child: Text(
                            l10n.readerEditorUx_composerNoToolsFound,
                            style: theme.textTheme.bodySmall?.copyWith(
                              color: cs.onSurfaceVariant,
                            ),
                          ),
                        ),
                      )
                    : SingleChildScrollView(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            if (pinned.isNotEmpty) ...[
                              Text(
                                l10n.readerEditorUx_composerPinnedTools,
                                style: theme.textTheme.labelSmall?.copyWith(
                                  color: cs.primary,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                              const SizedBox(height: 4),
                              _buildToolGrid(
                                theme,
                                pinned,
                                columns,
                                isPinnedSection: true,
                              ),
                              const SizedBox(height: 8),
                            ],
                            Text(
                              l10n.readerEditorUx_composerAllTools,
                              style: theme.textTheme.labelSmall?.copyWith(
                                color: cs.onSurfaceVariant,
                              ),
                            ),
                            const SizedBox(height: 4),
                            _buildToolGrid(theme, filtered, columns),
                          ],
                        ),
                      ),
              ),
            ],
          );
        },
      ),
    );
  }

  Widget _buildToolGrid(
    ThemeData theme,
    List<_ComposerToolEntry> entries,
    int columns, {
    bool isPinnedSection = false,
  }) {
    final cs = theme.colorScheme;
    return GridView.builder(
      shrinkWrap: true,
      physics: const NeverScrollableScrollPhysics(),
      gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
        crossAxisCount: columns,
        mainAxisSpacing: 6,
        crossAxisSpacing: 6,
        childAspectRatio: 1.25,
      ),
      itemCount: entries.length,
      itemBuilder: (context, index) {
        final entry = entries[index];
        final isPinned = _pinnedToolIds.contains(entry.id);
        return InkWell(
          borderRadius: BorderRadius.circular(10),
          onTap: entry.onTap == null
              ? null
              : () {
                  entry.onTap!();
                  setState(() => _toolsExpanded = false);
                },
          onLongPress: () => _togglePinTool(entry),
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 4),
            decoration: BoxDecoration(
              color: isPinnedSection
                  ? cs.primaryContainer.withValues(alpha: 0.45)
                  : cs.surface,
              borderRadius: BorderRadius.circular(10),
              border: Border.all(
                color: isPinned
                    ? cs.primary.withValues(alpha: 0.45)
                    : cs.outlineVariant.withValues(alpha: 0.4),
                width: 0.6,
              ),
            ),
            child: Stack(
              alignment: Alignment.center,
              children: [
                Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    FaIcon(
                      entry.icon,
                      size: 15,
                      color: isPinned ? cs.primary : cs.onSurfaceVariant,
                    ),
                    const SizedBox(height: 3),
                    Text(
                      entry.label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.labelSmall?.copyWith(fontSize: 10),
                    ),
                  ],
                ),
                if (isPinned)
                  Positioned(
                    top: 1,
                    right: 1,
                    child: Icon(
                      Icons.push_pin_rounded,
                      size: 10,
                      color: cs.primary,
                    ),
                  ),
              ],
            ),
          ),
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final catalog = _buildToolCatalog(context);
    final pinnedEntries = <String, _ComposerToolEntry>{
      for (final e in catalog) e.id: e,
    };
    final visiblePinned = _pinnedToolIds
        .map((id) => pinnedEntries[id])
        .whereType<_ComposerToolEntry>()
        .toList();

    return Container(
      decoration: BoxDecoration(
        color: cs.surface,
        border: Border(
          top: BorderSide(
            color: cs.outlineVariant.withValues(alpha: 0.5),
            width: 0.5,
          ),
        ),
      ),
      child: Focus(
        canRequestFocus: false,
        descendantsAreFocusable: false,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            // 可展开、可搜索、可长按钉选的工具网格
            AnimatedSize(
              duration: const Duration(milliseconds: 200),
              curve: Curves.easeOutCubic,
              child: _toolsExpanded
                  ? _buildExpandedToolsPanel(context, theme, catalog)
                  : const SizedBox.shrink(),
            ),
            // 收起态极简高频工具条 + 光标滑动控制钮 + 展开切换按钮
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
              child: Row(
                children: [
                  IconButton(
                    icon: FaIcon(
                      widget.isEmojiPanelVisible
                          ? FontAwesomeIcons.keyboard
                          : FontAwesomeIcons.faceSmile,
                      size: 19,
                      color: widget.isEmojiPanelVisible
                          ? cs.primary
                          : cs.onSurfaceVariant,
                    ),
                    onPressed: widget.onToggleEmoji,
                  ),
                  CursorSwipeControl(
                    controller: widget.controller,
                    focusNode: widget.focusNode,
                    hintText: context.l10n.readerEditorUx_cursorSwipeHint,
                    moveTooltip: context.l10n.readerEditorUx_cursorSwipeMove,
                    selectTooltip:
                        context.l10n.readerEditorUx_cursorSwipeSelect,
                  ),
                  const SizedBox(width: 4),
                  Container(
                    height: 20,
                    width: 1,
                    color: cs.outlineVariant,
                    margin: const EdgeInsets.symmetric(horizontal: 2),
                  ),
                  Expanded(
                    child: FadingEdgeScrollView(
                      fadeLeft: true,
                      fadeRight: true,
                      child: SingleChildScrollView(
                        scrollDirection: Axis.horizontal,
                        child: Row(
                          children: [
                            for (final entry in visiblePinned)
                              _ToolbarButton(
                                icon: entry.icon,
                                onPressed: entry.onTap,
                                isLoading: entry.isLoading,
                                label: entry.badgeLabel,
                                tooltip: entry.label,
                              ),
                            // 保留标题菜单快速入口
                            SwipeDismissiblePopupMenuButton<int>(
                              icon: FaIcon(
                                FontAwesomeIcons.heading,
                                size: 15,
                                color: cs.onSurfaceVariant,
                              ),
                              itemBuilder: (context) => [
                                PopupMenuItem(
                                  value: 1,
                                  child: Text(S.current.toolbar_h1),
                                ),
                                PopupMenuItem(
                                  value: 2,
                                  child: Text(S.current.toolbar_h2),
                                ),
                                PopupMenuItem(
                                  value: 3,
                                  child: Text(S.current.toolbar_h3),
                                ),
                                PopupMenuItem(
                                  value: 4,
                                  child: Text(S.current.toolbar_h4),
                                ),
                                PopupMenuItem(
                                  value: 5,
                                  child: Text(S.current.toolbar_h5),
                                ),
                              ],
                              onSelected: (level) =>
                                  applyLinePrefix('${'#' * level} '),
                              padding: EdgeInsets.zero,
                              iconSize: 20,
                            ),
                            if (widget.showPanguButton)
                              IconButton(
                                icon: Icon(
                                  Icons.auto_fix_high_rounded,
                                  size: 19,
                                  color: cs.onSurfaceVariant,
                                ),
                                onPressed: widget.onApplyPangu,
                                tooltip: S.current.toolbar_mixOptimize,
                              ),
                          ],
                        ),
                      ),
                    ),
                  ),
                  // 展开/收起全部工具网格
                  IconButton(
                    icon: Icon(
                      _toolsExpanded
                          ? Icons.keyboard_arrow_down_rounded
                          : Icons.apps_rounded,
                      size: 20,
                      color: _toolsExpanded ? cs.primary : cs.onSurfaceVariant,
                    ),
                    tooltip: _toolsExpanded
                        ? context.l10n.readerEditorUx_composerCollapseTools
                        : context.l10n.readerEditorUx_composerExpandTools,
                    onPressed: () {
                      setState(() {
                        _toolsExpanded = !_toolsExpanded;
                        if (!_toolsExpanded) {
                          _toolQuery = '';
                          _toolSearchController.clear();
                        }
                      });
                    },
                  ),
                  if (widget.showPreviewButton)
                    IconButton(
                      icon: Icon(
                        widget.isPreview
                            ? Icons.visibility_off_outlined
                            : Icons.visibility_outlined,
                        size: 20,
                        color: widget.isPreview
                            ? cs.primary
                            : cs.onSurfaceVariant,
                      ),
                      onPressed: widget.onTogglePreview,
                      tooltip: widget.isPreview
                          ? S.current.common_edit
                          : S.current.common_preview,
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _ToolbarButton extends StatelessWidget {
  final FaIconData icon;
  final VoidCallback? onPressed;
  final bool isLoading;
  final String? tooltip;
  final String? label;

  const _ToolbarButton({
    required this.icon,
    this.onPressed,
    this.isLoading = false,
    this.tooltip,
    this.label,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    Widget child;
    if (isLoading && label != null) {
      // 批量上传进度：显示 "3/22" 文本
      child = Text(
        label!,
        style: TextStyle(
          fontSize: 11,
          fontWeight: FontWeight.w600,
          color: theme.colorScheme.primary,
        ),
      );
    } else if (isLoading) {
      child = const SizedBox(
        width: 16,
        height: 16,
        child: CircularProgressIndicator(strokeWidth: 2),
      );
    } else {
      child = FaIcon(icon, size: 16);
    }

    return IconButton(
      icon: child,
      onPressed: onPressed,
      tooltip: tooltip,
      style: IconButton.styleFrom(
        foregroundColor: theme.colorScheme.onSurfaceVariant,
      ),
    );
  }
}
