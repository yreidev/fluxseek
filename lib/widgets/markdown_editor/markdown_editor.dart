import 'dart:async';
import 'dart:io';
import 'dart:math';

import 'package:chat_bottom_container/chat_bottom_container.dart';
import 'package:common_ui/common_ui.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pangutext/pangutext.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:super_clipboard/super_clipboard.dart';

import '../../l10n/s.dart';
import '../../providers/preferences_provider.dart';
import '../../services/emoji_handler.dart';
import '../../utils/platform_utils.dart';
import '../mention/mention_autocomplete.dart';
import 'composer_chrome.dart';
import 'composer_draft_restore_banner.dart';
import 'composer_tools_panel.dart';
import 'emoji_sticker_panel.dart';
import 'markdown_renderer.dart';
import 'markdown_toolbar.dart';

/// 编辑器面板类型
enum EditorPanelType { none, keyboard, emoji }

/// 通用 Markdown 编辑器组件
/// 整合浮动 ComposerIsland 工具岛、自适应 3–6 列 ComposerToolsPanel、
/// CursorSwipeControl 与 EmojiStickerPanel。
class MarkdownEditor extends ConsumerStatefulWidget {
  /// 内容控制器（必需）
  final TextEditingController controller;

  /// 焦点节点（可选，不传则内部创建）
  final FocusNode? focusNode;

  /// 是否在挂载首帧自动聚焦正文
  final bool autofocus;

  /// 提示文本
  final String hintText;

  /// 最小行数（仅当 expands 为 false 时生效）
  final int minLines;

  /// 是否扩展填满可用空间
  final bool expands;

  /// 表情面板高度
  final double emojiPanelHeight;

  /// 表情或工具面板状态变化回调
  final ValueChanged<bool>? onEmojiPanelChanged;

  /// 用户提及数据源（可选，不传则不启用 @用户 功能）
  final MentionDataSource? mentionDataSource;

  /// 是否显示预览按钮
  final bool showPreviewButton;

  /// 外部预览切换回调（可选）
  final VoidCallback? onTogglePreview;

  /// 外部预览状态（可选，配合 [onTogglePreview] 使用）
  final bool? isPreview;

  /// 随正文同滚的顶部区域（如标题输入框），与正文共用 CustomScrollView
  final Widget? header;

  /// 底部属性条（移动端嵌入 ComposerIsland 上行：分类/标签）
  final Widget? metaBar;

  /// 悬浮在工具岛上方的横幅（如 ComposerDraftRestoreBanner）
  final Widget? toolbarBanner;

  /// 悬浮在正文区右下角的覆盖层（如字数统计）
  final Widget? bodyOverlay;

  const MarkdownEditor({
    super.key,
    required this.controller,
    this.focusNode,
    this.autofocus = false,
    this.hintText = '',
    this.minLines = 5,
    this.expands = false,
    this.emojiPanelHeight = 280.0,
    this.onEmojiPanelChanged,
    this.mentionDataSource,
    this.showPreviewButton = true,
    this.onTogglePreview,
    this.isPreview,
    this.header,
    this.metaBar,
    this.toolbarBanner,
    this.bodyOverlay,
  });

  @override
  ConsumerState<MarkdownEditor> createState() => MarkdownEditorState();
}

class MarkdownEditorState extends ConsumerState<MarkdownEditor> {
  late FocusNode _focusNode;
  bool _ownsFocusNode = false;

  final _toolbarKey = GlobalKey<MarkdownToolbarState>();
  final _bodyFieldKey = GlobalKey();
  final _scrollController = ScrollController();
  final _undoController = UndoHistoryController();
  final _toolsAnchor = ComposerToolsAnchor();

  final _pangu = Pangu();
  bool _isApplyingPangu = false;
  Timer? _panguTimer;

  bool _showPreview = false;
  String _previousText = '';

  // 面板控制器
  final _panelController =
      ChatBottomPanelContainerController<EditorPanelType>();
  EditorPanelType _currentPanelType = EditorPanelType.none;
  bool _readOnly = false;
  bool _emojiPanelIntended = false;
  bool _toolsExpanded = false;
  Widget? _emojiPanelChild;

  static final bool _isDesktop = PlatformUtils.isDesktop;

  bool get _isPreview => widget.isPreview ?? _showPreview;

  /// 当前是否显示表情面板或工具网格面板
  bool get showEmojiPanel => _emojiPanelIntended || _toolsExpanded;

  @override
  void initState() {
    super.initState();
    if (widget.focusNode != null) {
      _focusNode = widget.focusNode!;
    } else {
      _focusNode = FocusNode();
      _ownsFocusNode = true;
    }
    EmojiHandler().init();
    _previousText = widget.controller.text;
    widget.controller.addListener(_handleTextChange);
  }

  @override
  void didUpdateWidget(covariant MarkdownEditor oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.controller, widget.controller)) {
      oldWidget.controller.removeListener(_handleTextChange);
      _panguTimer?.cancel();
      _panguTimer = null;
      _previousText = widget.controller.text;
      widget.controller.addListener(_handleTextChange);
    }
    if (!identical(oldWidget.focusNode, widget.focusNode)) {
      final oldNode = _focusNode;
      final oldOwned = _ownsFocusNode;
      if (widget.focusNode != null) {
        _focusNode = widget.focusNode!;
        _ownsFocusNode = false;
      } else {
        _focusNode = FocusNode();
        _ownsFocusNode = true;
      }
      if (oldOwned) {
        WidgetsBinding.instance.addPostFrameCallback((_) => oldNode.dispose());
      }
    }
  }

  @override
  void dispose() {
    _panguTimer?.cancel();
    _toolsAnchor.dispose();
    _undoController.dispose();
    widget.controller.removeListener(_handleTextChange);
    _scrollController.dispose();
    if (_ownsFocusNode) {
      _focusNode.dispose();
    }
    super.dispose();
  }

  /// 处理文本变化，实现智能列表续行与防抖混排空格
  void _handleTextChange() {
    final currentText = widget.controller.text;
    final selection = widget.controller.selection;

    if (currentText != _previousText) {
      ComposerChromeScope.maybeOf(context)?.reveal();
    }
    if (_focusNode.hasFocus) {
      _scrollToCursor();
    }

    if (currentText.length <= _previousText.length) {
      _panguTimer?.cancel();
      _previousText = currentText;
      return;
    }

    if (selection.isValid &&
        selection.isCollapsed &&
        selection.start > 0 &&
        currentText.length == _previousText.length + 1 &&
        currentText[selection.start - 1] == '\n') {
      int prevLineStart = selection.start - 2;
      if (prevLineStart < 0) {
        _previousText = currentText;
        return;
      }

      while (prevLineStart > 0 && currentText[prevLineStart - 1] != '\n') {
        prevLineStart--;
      }

      final prevLine = currentText.substring(
        prevLineStart,
        selection.start - 1,
      );

      final unorderedMatch = RegExp(
        r'^(\s*)([-*+])\s+(.*)$',
      ).firstMatch(prevLine);
      if (unorderedMatch != null) {
        final indent = unorderedMatch.group(1)!;
        final marker = unorderedMatch.group(2)!;
        final content = unorderedMatch.group(3)!;

        if (content.isEmpty) {
          final removeStart = prevLineStart > 0
              ? prevLineStart - 1
              : prevLineStart;
          final newText = currentText.replaceRange(
            removeStart,
            selection.start,
            '\n',
          );
          _previousText = newText;
          widget.controller.value = TextEditingValue(
            text: newText,
            selection: TextSelection.collapsed(offset: removeStart + 1),
          );
        } else {
          final prefix = '$indent$marker ';
          final newText = currentText.replaceRange(
            selection.start,
            selection.start,
            prefix,
          );
          _previousText = newText;
          widget.controller.value = TextEditingValue(
            text: newText,
            selection: TextSelection.collapsed(
              offset: selection.start + prefix.length,
            ),
          );
        }
        return;
      }

      final orderedMatch = RegExp(
        r'^(\s*)(\d{1,9})\.\s+(.*)$',
      ).firstMatch(prevLine);
      if (orderedMatch != null) {
        final indent = orderedMatch.group(1)!;
        final number = int.tryParse(orderedMatch.group(2)!);
        if (number == null) {
          _previousText = currentText;
          return;
        }
        final content = orderedMatch.group(3)!;

        if (content.isEmpty) {
          final removeStart = prevLineStart > 0
              ? prevLineStart - 1
              : prevLineStart;
          final newText = currentText.replaceRange(
            removeStart,
            selection.start,
            '\n',
          );
          _previousText = newText;
          widget.controller.value = TextEditingValue(
            text: newText,
            selection: TextSelection.collapsed(offset: removeStart + 1),
          );
        } else {
          final prefix = '$indent${number + 1}. ';
          final newText = currentText.replaceRange(
            selection.start,
            selection.start,
            prefix,
          );
          _previousText = newText;
          widget.controller.value = TextEditingValue(
            text: newText,
            selection: TextSelection.collapsed(
              offset: selection.start + prefix.length,
            ),
          );
        }
        return;
      }
    }

    if (ref.read(preferencesProvider).autoPanguSpacing && !_isApplyingPangu) {
      _panguTimer?.cancel();
      _panguTimer = Timer(const Duration(milliseconds: 300), () {
        if (mounted) _applyPanguSpacing();
      });
    }

    _previousText = currentText;
  }

  void _togglePreview() {
    if (widget.onTogglePreview != null) {
      widget.onTogglePreview!();
    } else {
      setState(() {
        _showPreview = !_showPreview;
        if (_showPreview) {
          FocusScope.of(context).unfocus();
          closeEmojiPanel();
        } else {
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (mounted) _focusNode.requestFocus();
          });
        }
      });
    }
  }

  /// 关闭表情与展开工具面板（供外部调用，如返回键拦截）
  void closeEmojiPanel({bool dismissTools = true}) {
    if (dismissTools) {
      _toolbarKey.currentState?.dismissTools();
    }
    if (_emojiPanelIntended || _currentPanelType == EditorPanelType.emoji) {
      _emojiPanelIntended = false;
      if (!_isDesktop) _updateReadOnly(false);
      _panelController.updatePanelType(
        ChatBottomPanelType.none,
        forceHandleFocus: ChatBottomHandleFocus.none,
      );
      _notifyOverlayState();
    }
  }

  /// 滚回顶部（校验失败露出标题输入框等场景）
  void scrollToTop() {
    if (!_scrollController.hasClients) return;
    _scrollController.animateTo(
      0,
      duration: const Duration(milliseconds: 200),
      curve: Curves.easeOutCubic,
    );
  }

  /// 从预览返回时恢复输入连接
  void resumeEditing() {
    _emojiPanelIntended = false;
    _updateReadOnly(false);
    _focusNode.requestFocus();
    if (!_isDesktop) {
      _panelController.updatePanelType(ChatBottomPanelType.keyboard);
      SystemChannels.textInput.invokeMethod<void>('TextInput.show');
    }
  }

  void _notifyOverlayState() {
    widget.onEmojiPanelChanged?.call(showEmojiPanel);
  }

  void _toggleEmojiPanel() {
    if (_emojiPanelIntended) {
      _emojiPanelIntended = false;
      if (_isDesktop) {
        _panelController.updatePanelType(
          ChatBottomPanelType.none,
          forceHandleFocus: ChatBottomHandleFocus.none,
        );
        _focusNode.requestFocus();
      } else {
        _updateReadOnly(false);
        _panelController.updatePanelType(ChatBottomPanelType.keyboard);
      }
      _notifyOverlayState();
    } else {
      _toolbarKey.currentState?.dismissTools();
      _emojiPanelIntended = true;
      if (!_isDesktop) {
        _updateReadOnly(true);
      }
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted || !_emojiPanelIntended) return;
        _panelController.updatePanelType(
          ChatBottomPanelType.other,
          data: EditorPanelType.emoji,
          forceHandleFocus: ChatBottomHandleFocus.requestFocus,
        );
      });
      _notifyOverlayState();
    }
  }

  void _updateReadOnly(bool value) {
    if (_readOnly != value) {
      setState(() => _readOnly = value);
    }
  }

  void _onBlankAreaTap() {
    if (_toolsExpanded) {
      _toolbarKey.currentState?.dismissTools();
    }
    if (_readOnly) {
      _emojiPanelIntended = false;
      _updateReadOnly(false);
      _panelController.updatePanelType(ChatBottomPanelType.keyboard);
      _notifyOverlayState();
    }
    _focusNode.requestFocus();
    widget.controller.selection = TextSelection.collapsed(
      offset: widget.controller.text.length,
    );
    _scrollToCursor();
  }

  void _scrollToCursor({bool animated = false}) {
    if (!mounted) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_scrollController.hasClients) return;

      final selection = widget.controller.selection;
      if (!selection.isValid) return;

      final renderObject = _bodyFieldKey.currentContext?.findRenderObject();
      if (renderObject == null) return;

      RenderEditable? editable;
      void find(RenderObject obj) {
        if (editable != null) return;
        if (obj is RenderEditable) {
          editable = obj;
        } else {
          obj.visitChildren(find);
        }
      }

      renderObject.visitChildren(find);
      if (editable == null) return;

      final caretLocal = editable!.getLocalRectForCaret(
        TextPosition(offset: selection.baseOffset),
      );
      final position = _scrollController.position;
      final viewportBox = position.context.storageContext.findRenderObject();
      if (viewportBox is! RenderBox || !viewportBox.attached) return;

      final topLeftGlobal = editable!.localToGlobal(caretLocal.topLeft);
      final caretTop = viewportBox.globalToLocal(topLeftGlobal).dy;
      final caretBottom = caretTop + caretLocal.height;

      final visibleTop = ComposerChromeScope.topInsetOf(context);
      final visibleBottom = position.viewportDimension - _estimatedIslandHeight;
      if (visibleBottom <= visibleTop) return;

      final margin = min(
        24.0,
        max(0.0, (visibleBottom - visibleTop - caretLocal.height) / 2),
      );

      double? target;
      if (caretBottom > visibleBottom - margin) {
        target = position.pixels + caretBottom - visibleBottom + margin;
      } else if (caretTop < visibleTop + margin) {
        target = position.pixels + caretTop - visibleTop - margin;
      }

      if (target != null) {
        final clamped = target.clamp(0.0, position.maxScrollExtent);
        if (animated) {
          _scrollController.animateTo(
            clamped,
            duration: const Duration(milliseconds: 150),
            curve: Curves.easeOut,
          );
        } else {
          _scrollController.jumpTo(clamped);
        }
      }
    });
  }

  double get _estimatedIslandHeight {
    final base = _isDesktop ? 66.0 : (widget.metaBar != null ? 116.0 : 108.0);
    final banner = widget.toolbarBanner != null
        ? ComposerDraftRestoreBanner.bannerOccupiedHeight
        : 0.0;
    return base + banner;
  }

  /// 请求焦点
  void requestFocus() {
    _focusNode.requestFocus();
  }

  void _applyPanguSpacing() {
    if (_isApplyingPangu) return;
    final currentText = widget.controller.text;
    final selection = widget.controller.selection;
    if (currentText.isEmpty || !selection.isValid) return;
    if (!selection.isCollapsed) return;
    if (widget.controller.value.composing.isValid &&
        !widget.controller.value.composing.isCollapsed) {
      return;
    }

    final spacedText = _pangu.spacingText(currentText);
    if (spacedText == currentText) return;

    _isApplyingPangu = true;
    final cursor = selection.start.clamp(0, currentText.length);
    final prefix = currentText.substring(0, cursor);
    final newCursor = _pangu.spacingText(prefix).length;
    final clampedCursor = newCursor.clamp(0, spacedText.length);
    widget.controller.value = TextEditingValue(
      text: spacedText,
      selection: TextSelection.collapsed(offset: clampedCursor),
    );
    _previousText = spacedText;
    _isApplyingPangu = false;
  }

  void _handleCustomPaste(EditableTextState editableTextState) async {
    editableTextState.hideToolbar();

    final hasImage = await MarkdownToolbarState.clipboardHasImage();
    if (hasImage) {
      final clipboard = SystemClipboard.instance;
      if (clipboard != null) {
        final reader = await clipboard.read();
        final result = await MarkdownToolbarState.readImageFromReader(reader);
        if (result != null) {
          final (bytes, ext) = result;
          final fileName =
              'paste_${DateTime.now().millisecondsSinceEpoch}.$ext';
          _toolbarKey.currentState?.uploadImageFromBytes(
            bytes: bytes,
            fileName: fileName,
          );
          return;
        }
      }
    }
    editableTextState.pasteText(SelectionChangedCause.toolbar);
  }

  Widget _buildContextMenu(
    BuildContext context,
    EditableTextState editableTextState,
  ) {
    final items = editableTextState.contextMenuButtonItems.toList();

    final pasteIndex = items.indexWhere(
      (item) => item.type == ContextMenuButtonType.paste,
    );
    if (pasteIndex != -1) {
      final originalPaste = items[pasteIndex];
      items[pasteIndex] = ContextMenuButtonItem(
        label: originalPaste.label,
        type: ContextMenuButtonType.paste,
        onPressed: () => _handleCustomPaste(editableTextState),
      );
    }

    if (pasteIndex == -1) {
      return FutureBuilder<bool>(
        future: MarkdownToolbarState.clipboardHasImage(),
        builder: (context, snapshot) {
          final hasImage = snapshot.data ?? false;
          final finalItems = hasImage
              ? [
                  ...items,
                  ContextMenuButtonItem(
                    label: S.current.common_paste,
                    type: ContextMenuButtonType.paste,
                    onPressed: () => _handleCustomPaste(editableTextState),
                  ),
                ]
              : items;
          return AdaptiveTextSelectionToolbar.buttonItems(
            anchors: editableTextState.contextMenuAnchors,
            buttonItems: finalItems,
          );
        },
      );
    }

    return AdaptiveTextSelectionToolbar.buttonItems(
      anchors: editableTextState.contextMenuAnchors,
      buttonItems: items,
    );
  }

  Future<void> _handleContentInserted(KeyboardInsertedContent content) async {
    if (!content.hasData) return;
    final data = content.data;
    if (data == null || data.isEmpty) return;

    final ext = content.mimeType.split('/').last;
    final fileName = 'ime_paste_${DateTime.now().millisecondsSinceEpoch}.$ext';
    final tempDir = await getTemporaryDirectory();
    final tempFile = File(p.join(tempDir.path, fileName));
    await tempFile.writeAsBytes(data);

    if (!mounted) return;
    _toolbarKey.currentState?.uploadImageFromPath(
      imagePath: tempFile.path,
      imageName: fileName,
    );
  }

  Widget _buildTextEditor() {
    final textField = TextField(
      key: _bodyFieldKey,
      controller: widget.controller,
      focusNode: _focusNode,
      autofocus: widget.autofocus,
      undoController: _undoController,
      readOnly: _readOnly,
      showCursor: true,
      maxLines: null,
      minLines: widget.expands ? null : widget.minLines,
      textAlignVertical: TextAlignVertical.top,
      keyboardType: TextInputType.multiline,
      onTap: () {
        if (!_isDesktop) ComposerChromeScope.maybeOf(context)?.beginInput();
      },
      onChanged: (_) {
        if (!_isDesktop) ComposerChromeScope.maybeOf(context)?.beginInput();
      },
      contextMenuBuilder: _buildContextMenu,
      contentInsertionConfiguration: ContentInsertionConfiguration(
        allowedMimeTypes: const [
          'image/png',
          'image/jpeg',
          'image/gif',
          'image/webp',
        ],
        onContentInserted: _handleContentInserted,
      ),
      decoration: InputDecoration(
        hintText: widget.hintText.isEmpty
            ? S.current.editor_hintText
            : widget.hintText,
        filled: false,
        isDense: true,
        contentPadding: const EdgeInsets.symmetric(vertical: 12),
      ).withoutBorder(),
    );

    final wrappedField = Listener(
      onPointerUp: (_) {
        if (_toolsExpanded) {
          _toolbarKey.currentState?.dismissTools();
        }
        if (_readOnly) {
          _emojiPanelIntended = false;
          _updateReadOnly(false);
          _panelController.updatePanelType(ChatBottomPanelType.keyboard);
          _notifyOverlayState();
        }
      },
      child: textField,
    );

    if (widget.mentionDataSource != null) {
      return MentionAutocomplete(
        controller: widget.controller,
        focusNode: _focusNode,
        dataSource: widget.mentionDataSource!,
        child: wrappedField,
      );
    }

    return wrappedField;
  }

  Widget _ensureEmojiPanelChild() {
    _emojiPanelChild ??= EmojiStickerPanel(
      onEmojiSelected: (emoji) {
        if (!_focusNode.hasFocus) {
          _focusNode.requestFocus();
          WidgetsBinding.instance.addPostFrameCallback((_) {
            _toolbarKey.currentState?.insertText(':${emoji.name}:');
          });
        } else {
          _toolbarKey.currentState?.insertText(':${emoji.name}:');
        }
      },
      onStickerSelected: (markdown) {
        if (!_focusNode.hasFocus) {
          _focusNode.requestFocus();
          WidgetsBinding.instance.addPostFrameCallback((_) {
            _toolbarKey.currentState?.insertText(markdown);
          });
        } else {
          _toolbarKey.currentState?.insertText(markdown);
        }
      },
    );
    return _emojiPanelChild!;
  }

  Widget _buildEmojiPanel() {
    final safeBottom = MediaQuery.viewPaddingOf(context).bottom;
    final keyboardHeight = _panelController.keyboardHeight;
    final height = keyboardHeight > 0
        ? max(keyboardHeight, safeBottom)
        : max(widget.emojiPanelHeight, safeBottom);
    return TextFieldTapRegion(
      child: SizedBox(height: height, child: _ensureEmojiPanelChild()),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final safeBottom = MediaQuery.viewPaddingOf(context).bottom;
    final keyboardVisible = MediaQuery.viewInsetsOf(context).bottom > 0;
    final panelActive =
        _emojiPanelIntended || _currentPanelType == EditorPanelType.emoji;
    final docked = !_isDesktop && (keyboardVisible || panelActive);
    final bottomReserve = _estimatedIslandHeight + (docked ? 8.0 : safeBottom + 16.0);
    final useReadingPadding = widget.header != null;

    return ComposerChromeActivity(
      active: keyboardVisible || panelActive || _toolsExpanded,
      child: Column(
        children: [
          Expanded(
            child: Stack(
              children: [
                Positioned.fill(
                  child: _isPreview && widget.onTogglePreview == null
                      ? SingleChildScrollView(
                          padding: EdgeInsets.fromLTRB(
                            16,
                            16,
                            16,
                            bottomReserve,
                          ),
                          child: widget.controller.text.isEmpty
                              ? Text(
                                  S.current.editor_noContent,
                                  style: TextStyle(
                                    color: theme.colorScheme.onSurfaceVariant,
                                  ),
                                )
                              : MarkdownBody(data: widget.controller.text),
                        )
                      : CustomScrollView(
                          controller: _scrollController,
                          slivers: [
                            if (widget.header != null)
                              SliverToBoxAdapter(child: widget.header!),
                            SliverFillRemaining(
                              hasScrollBody: false,
                              child: Padding(
                                padding: EdgeInsets.only(bottom: bottomReserve),
                                child: Column(
                                  crossAxisAlignment:
                                      CrossAxisAlignment.stretch,
                                  children: [
                                    if (useReadingPadding)
                                      ComposerReadingPadding(
                                        child: _buildTextEditor(),
                                      )
                                    else
                                      Padding(
                                        padding: const EdgeInsets.symmetric(
                                          horizontal: 16,
                                        ),
                                        child: _buildTextEditor(),
                                      ),
                                    Expanded(
                                      child: GestureDetector(
                                        behavior: HitTestBehavior.translucent,
                                        onTap: _onBlankAreaTap,
                                        child: const SizedBox(height: 120),
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          ],
                        ),
                ),
                if (widget.bodyOverlay != null)
                  Positioned(
                    right: 16,
                    bottom: bottomReserve - 10,
                    child: IgnorePointer(child: widget.bodyOverlay!),
                  ),
                Positioned(
                  left: 0,
                  right: 0,
                  bottom: docked ? 0 : safeBottom,
                  child: ComposerChromeVisibility(
                    child: MarkdownToolbar(
                      key: _toolbarKey,
                      controller: widget.controller,
                      focusNode: _focusNode,
                      undoController: _undoController,
                      toolsAnchor: _toolsAnchor,
                      showPreviewButton: widget.showPreviewButton,
                      isPreview: _isPreview,
                      onTogglePreview: _togglePreview,
                      onApplyPangu: _applyPanguSpacing,
                      showPanguButton: !ref.watch(
                        preferencesProvider.select((p) => p.autoPanguSpacing),
                      ),
                      onToggleEmoji: _toggleEmojiPanel,
                      isEmojiPanelVisible: _emojiPanelIntended,
                      onToolsExpandedChanged: (expanded) {
                        if (_toolsExpanded == expanded) return;
                        setState(() => _toolsExpanded = expanded);
                        _notifyOverlayState();
                      },
                      topBanner: widget.toolbarBanner,
                      metaBar: widget.metaBar,
                      docked: docked,
                      bottomSafeInset: 0,
                    ),
                  ),
                ),
              ],
            ),
          ),

          // 键盘/表情面板容器（保持与原生键盘等高，切换零跳动）
          ChatBottomPanelContainer<EditorPanelType>(
            controller: _panelController,
            inputFocusNode: _focusNode,
            otherPanelWidget: (type) {
              if (type == EditorPanelType.emoji) {
                return _buildEmojiPanel();
              }
              return const SizedBox.shrink();
            },
            onPanelTypeChange: (panelType, data) {
              EditorPanelType newType;
              switch (panelType) {
                case ChatBottomPanelType.none:
                  newType = EditorPanelType.none;
                case ChatBottomPanelType.keyboard:
                  newType = EditorPanelType.keyboard;
                case ChatBottomPanelType.other:
                  newType = data ?? EditorPanelType.none;
              }

              if (_emojiPanelIntended && newType != EditorPanelType.emoji) {
                return;
              }

              final wasEmoji = _currentPanelType == EditorPanelType.emoji;
              final wasNone = _currentPanelType == EditorPanelType.none;
              final isEmoji = newType == EditorPanelType.emoji;

              setState(() => _currentPanelType = newType);

              if (wasEmoji != isEmoji) {
                _notifyOverlayState();
                if (isEmoji && wasNone) {
                  Future.delayed(const Duration(milliseconds: 200), () {
                    _scrollToCursor(animated: true);
                  });
                }
              }
            },
            customPanelContainer: (panelType, data) {
              if (_emojiPanelIntended &&
                  panelType != ChatBottomPanelType.other) {
                return ColoredBox(
                  color: theme.colorScheme.surface,
                  child: _buildEmojiPanel(),
                );
              }
              switch (panelType) {
                case ChatBottomPanelType.keyboard:
                  return _KeyboardPlaceholder(
                    color: theme.colorScheme.surface,
                    nativeKeyboardHeight: _panelController.keyboardHeight,
                  );
                case ChatBottomPanelType.other:
                  if (data == EditorPanelType.emoji) {
                    return ColoredBox(
                      color: theme.colorScheme.surface,
                      child: _buildEmojiPanel(),
                    );
                  }
                  return const SizedBox.shrink();
                case ChatBottomPanelType.none:
                  return const SizedBox.shrink();
              }
            },
          ),
        ],
      ),
    );
  }
}

/// 键盘占位组件：与表情面板共用 nativeKeyboardHeight，确保切换等高零跳动
class _KeyboardPlaceholder extends StatelessWidget {
  final Color color;
  final double nativeKeyboardHeight;

  const _KeyboardPlaceholder({
    required this.color,
    required this.nativeKeyboardHeight,
  });

  @override
  Widget build(BuildContext context) {
    final safeBottom = MediaQuery.viewPaddingOf(context).bottom;
    final height = max(nativeKeyboardHeight, safeBottom);
    return ColoredBox(
      color: color,
      child: SizedBox(width: double.infinity, height: height),
    );
  }
}
