import 'dart:async';

import 'package:app_icons/app_icons.dart';
import 'package:common_ui/common_ui.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../l10n/s.dart';
import '../../../models/topic.dart';
import '../../../services/toast_service.dart';
import '../../../theme/theme_style.dart';
import '../../../utils/platform_utils.dart';

/// 快捷回复草稿本地存储（兼容 NodeSeek 官网无服务端草稿 API 的场景）
class QuickReplyDraftStore {
  QuickReplyDraftStore._();

  static const String _keyPrefix = 'pref_quick_reply_draft_';

  static String storageKey(int topicId, {int? replyToPostNumber}) {
    return '$_keyPrefix${topicId}_${replyToPostNumber ?? 0}';
  }

  static Future<String> load(int topicId, {int? replyToPostNumber}) async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getString(
          storageKey(topicId, replyToPostNumber: replyToPostNumber),
        ) ??
        '';
  }

  static Future<void> save(
    int topicId,
    String text, {
    int? replyToPostNumber,
  }) async {
    final prefs = await SharedPreferences.getInstance();
    final key = storageKey(topicId, replyToPostNumber: replyToPostNumber);
    if (text.trim().isEmpty) {
      await prefs.remove(key);
    } else {
      await prefs.setString(key, text);
    }
  }

  static Future<void> clear(int topicId, {int? replyToPostNumber}) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(
      storageKey(topicId, replyToPostNumber: replyToPostNumber),
    );
  }
}

/// 从快捷回复无缝展开到完整编辑器时传递的草稿快照
class QuickReplyExpansionPayload {
  final String text;
  final TextSelection selection;
  final Post? replyToPost;

  const QuickReplyExpansionPayload({
    required this.text,
    required this.selection,
    this.replyToPost,
  });
}

/// 快捷回复会话控制器（在底栏与快捷回复面板之间共享草稿与展开状态）
class QuickReplySessionController extends ChangeNotifier {
  final int topicId;
  final Post? replyToPost;
  final TextEditingController textController = TextEditingController();
  final FocusNode focusNode = FocusNode();

  bool _isOpen = false;
  bool _isSubmitting = false;
  bool _loaded = false;
  bool _disposed = false;
  Timer? _saveDebounce;

  final ValueNotifier<String> draftNotifier = ValueNotifier<String>('');
  final ValueNotifier<bool> openNotifier = ValueNotifier<bool>(false);

  QuickReplySessionController({required this.topicId, this.replyToPost}) {
    textController.addListener(_onTextChanged);
  }

  bool get isOpen => _isOpen;
  bool get isSubmitting => _isSubmitting;
  bool get hasDraft => textController.text.trim().isNotEmpty;

  Future<void> ensureDraftLoaded() async {
    if (_loaded || _disposed) return;
    _loaded = true;
    final saved = await QuickReplyDraftStore.load(
      topicId,
      replyToPostNumber: replyToPost?.postNumber,
    );
    if (_disposed) return;
    if (saved.isNotEmpty && textController.text.isEmpty) {
      textController.value = TextEditingValue(
        text: saved,
        selection: TextSelection.collapsed(offset: saved.length),
      );
      draftNotifier.value = saved;
      notifyListeners();
    }
  }

  void open() {
    if (_disposed) return;
    unawaited(ensureDraftLoaded());
    if (!_isOpen) {
      _isOpen = true;
      openNotifier.value = true;
      notifyListeners();
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!_disposed && _isOpen) {
        focusNode.requestFocus();
      }
    });
  }

  void close({bool persist = true}) {
    if (_disposed) return;
    if (persist) {
      _flushDraft();
    }
    focusNode.unfocus();
    if (_isOpen) {
      _isOpen = false;
      openNotifier.value = false;
      notifyListeners();
    }
  }

  void setSubmitting(bool value) {
    if (_disposed || _isSubmitting == value) return;
    _isSubmitting = value;
    notifyListeners();
  }

  Future<void> clearDraft() async {
    _saveDebounce?.cancel();
    textController.clear();
    draftNotifier.value = '';
    await QuickReplyDraftStore.clear(
      topicId,
      replyToPostNumber: replyToPost?.postNumber,
    );
    if (!_disposed) notifyListeners();
  }

  QuickReplyExpansionPayload captureExpansionPayload() {
    _flushDraft();
    return QuickReplyExpansionPayload(
      text: textController.text,
      selection: textController.selection,
      replyToPost: replyToPost,
    );
  }

  void _onTextChanged() {
    final current = textController.text;
    if (draftNotifier.value != current) {
      draftNotifier.value = current;
    }
    _saveDebounce?.cancel();
    _saveDebounce = Timer(const Duration(milliseconds: 300), _flushDraft);
  }

  void _flushDraft() {
    unawaited(
      QuickReplyDraftStore.save(
        topicId,
        textController.text,
        replyToPostNumber: replyToPost?.postNumber,
      ),
    );
  }

  @override
  void dispose() {
    _disposed = true;
    _saveDebounce?.cancel();
    textController.removeListener(_onTextChanged);
    textController.dispose();
    focusNode.dispose();
    draftNotifier.dispose();
    openNotifier.dispose();
    super.dispose();
  }
}

/// 内联快捷回复面板（从底栏展开）
///
/// 特性：
/// - 本地草稿持久化与实时字数统计
/// - 桌面端 `Ctrl/Cmd + Enter` 提交
/// - 无缝展开到完整编辑器并保留草稿与光标选区
class InlineQuickReplySheet extends StatefulWidget {
  final QuickReplySessionController session;
  final int minLength;
  final Future<Post?> Function(String content, Post? replyToPost) onSubmit;
  final ValueChanged<QuickReplyExpansionPayload> onExpandToFullEditor;
  final bool floating;

  const InlineQuickReplySheet({
    super.key,
    required this.session,
    required this.onSubmit,
    required this.onExpandToFullEditor,
    this.minLength = 2,
    this.floating = false,
  });

  @override
  State<InlineQuickReplySheet> createState() => _InlineQuickReplySheetState();
}

class _InlineQuickReplySheetState extends State<InlineQuickReplySheet>
    with SingleTickerProviderStateMixin {
  late final AnimationController _animController;
  late final Animation<double> _curved;
  bool _submitting = false;

  @override
  void initState() {
    super.initState();
    _animController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 260),
      reverseDuration: const Duration(milliseconds: 200),
    )..addStatusListener(_onAnimStatusChanged);
    _curved = CurvedAnimation(
      parent: _animController,
      curve: Curves.easeOutCubic,
      reverseCurve: Curves.easeInCubic,
    );
    widget.session.addListener(_onSessionChanged);
    if (widget.session.isOpen) {
      _animController.forward();
    }
  }

  void _onAnimStatusChanged(AnimationStatus status) {
    if (status == AnimationStatus.dismissed && mounted) {
      setState(() {});
    }
  }

  @override
  void didUpdateWidget(covariant InlineQuickReplySheet oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.session != widget.session) {
      oldWidget.session.removeListener(_onSessionChanged);
      widget.session.addListener(_onSessionChanged);
      _submitting = widget.session.isSubmitting;
      if (widget.session.isOpen) {
        _animController.forward();
      } else {
        _animController.reverse();
      }
    }
  }

  @override
  void dispose() {
    widget.session.removeListener(_onSessionChanged);
    _animController.removeStatusListener(_onAnimStatusChanged);
    _animController.dispose();
    super.dispose();
  }

  void _onSessionChanged() {
    if (!mounted) return;
    if (widget.session.isOpen) {
      _animController.forward();
    } else {
      _animController.reverse();
    }
    setState(() => _submitting = widget.session.isSubmitting);
  }

  Future<void> _handleSubmit() async {
    if (_submitting) return;
    final content = widget.session.textController.text.trim();
    if (content.length < widget.minLength) {
      ToastService.showInfo(
        S.current.topicReader_quickReplyMinLength(widget.minLength),
      );
      return;
    }

    widget.session.setSubmitting(true);
    try {
      final result = await widget.onSubmit(content, widget.session.replyToPost);
      if (!mounted) return;
      if (result != null) {
        await widget.session.clearDraft();
        widget.session.close(persist: false);
      } else {
        ToastService.showError(S.current.topicReader_quickReplyFailed);
      }
    } catch (_) {
      if (mounted) {
        ToastService.showError(S.current.topicReader_quickReplyFailed);
      }
    } finally {
      widget.session.setSubmitting(false);
    }
  }

  void _handleExpand() {
    final payload = widget.session.captureExpansionPayload();
    widget.onExpandToFullEditor(payload);
  }

  @override
  Widget build(BuildContext context) {
    // 闭合态直接早退，避免每次楼层滚动重建时构造整棵快捷回复面板子树
    if (!widget.session.isOpen && _animController.isDismissed) {
      return const SizedBox.shrink();
    }

    return AnimatedBuilder(
      animation: _curved,
      builder: (context, child) {
        if (_curved.value == 0.0 && !widget.session.isOpen) {
          return const SizedBox.shrink();
        }
        return Stack(
          children: [
            // 点击空白处收起
            Positioned.fill(
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: () => widget.session.close(),
                child: ColoredBox(
                  color: Colors.black.withValues(alpha: 0.28 * _curved.value),
                ),
              ),
            ),
            // 底部展开的回复面板
            Align(
              alignment: Alignment.bottomCenter,
              child: SizeTransition(
                sizeFactor: _curved,
                alignment: AlignmentDirectional.topCenter,
                child: FadeTransition(opacity: _curved, child: child),
              ),
            ),
          ],
        );
      },
      child: _buildPanel(context),
    );
  }

  Widget _buildPanel(BuildContext context) {
    final theme = Theme.of(context);
    final bottomInset = MediaQuery.viewInsetsOf(context).bottom;
    final bottomPadding = MediaQuery.paddingOf(context).bottom;
    final effectiveBottom = bottomInset > 0 ? bottomInset : bottomPadding;
    final replyTo = widget.session.replyToPost;

    final panelShape = RoundedSuperellipseBorder(
      borderRadius: widget.floating
          ? context.shapes.borderRadius(24)
          : BorderRadius.vertical(top: context.shapes.radius(24)),
    );

    final panel = Material(
      type: MaterialType.transparency,
      elevation: context.themeStyle.shadows ? 10 : 0,
      shadowColor: Colors.black26,
      shape: panelShape,
      clipBehavior: Clip.antiAlias,
      child: GlassSurface(
        recipe: GlassRecipe.sheet,
        shape: panelShape,
        child: Padding(
          padding: EdgeInsets.fromLTRB(
            16,
            12,
            16,
            widget.floating ? 12 : 12 + (bottomInset > 0 ? 0 : bottomPadding),
          ),
          child: CallbackShortcuts(
            bindings: {
              const SingleActivator(LogicalKeyboardKey.enter, control: true):
                  _handleSubmit,
              const SingleActivator(LogicalKeyboardKey.enter, meta: true):
                  _handleSubmit,
              const SingleActivator(LogicalKeyboardKey.escape): () =>
                  widget.session.close(),
            },
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                // 顶部栏：回复对象 + 展开完整编辑器 + 关闭
                Row(
                  children: [
                    if (replyTo != null)
                      Flexible(
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 8,
                            vertical: 3,
                          ),
                          decoration: ShapeDecoration(
                            color: theme.colorScheme.primaryContainer
                                .withValues(alpha: 0.65),
                            shape: RoundedSuperellipseBorder(
                              borderRadius: context.shapes.borderRadius(8),
                            ),
                          ),
                          child: Text(
                            context.l10n.topicReader_quickReplyToFloor(
                              replyTo.postNumber,
                              replyTo.username,
                            ),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: theme.textTheme.labelSmall?.copyWith(
                              color: theme.colorScheme.onPrimaryContainer,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                      )
                    else
                      Text(
                        context.l10n.common_reply,
                        style: theme.textTheme.titleSmall?.copyWith(
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    const Spacer(),
                    IconButton(
                      visualDensity: VisualDensity.compact,
                      tooltip: context.l10n.topicReader_quickReplyExpand,
                      onPressed: _handleExpand,
                      icon: const Icon(Symbols.open_in_full_rounded, size: 18),
                    ),
                    IconButton(
                      visualDensity: VisualDensity.compact,
                      tooltip: context.l10n.common_close,
                      onPressed: () => widget.session.close(),
                      icon: const Icon(Symbols.keyboard_arrow_down_rounded),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                // 输入框
                ConstrainedBox(
                  constraints: const BoxConstraints(
                    minHeight: 84,
                    maxHeight: 180,
                  ),
                  child: TextField(
                    controller: widget.session.textController,
                    focusNode: widget.session.focusNode,
                    enabled: !_submitting,
                    maxLines: null,
                    minLines: 3,
                    keyboardType: TextInputType.multiline,
                    textInputAction: TextInputAction.newline,
                    decoration: InputDecoration(
                      hintText: context.l10n.topicReader_quickReplyHint,
                      filled: true,
                      fillColor: theme.colorScheme.surface.withValues(
                        alpha: 0.85,
                      ),
                      contentPadding: const EdgeInsets.all(12),
                      border: OutlineInputBorder(
                        borderRadius: context.shapes.borderRadius(14),
                        borderSide: BorderSide(
                          color: theme.colorScheme.outlineVariant.withValues(
                            alpha: 0.5,
                          ),
                        ),
                      ),
                      enabledBorder: OutlineInputBorder(
                        borderRadius: context.shapes.borderRadius(14),
                        borderSide: BorderSide(
                          color: theme.colorScheme.outlineVariant.withValues(
                            alpha: 0.5,
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
                const SizedBox(height: 10),
                // 底栏：字数统计 + 快捷键提示 + 清空 + 发送
                ValueListenableBuilder<String>(
                  valueListenable: widget.session.draftNotifier,
                  builder: (context, text, _) {
                    final count = text.trim().length;
                    final canSend = !_submitting && count >= widget.minLength;
                    return Row(
                      children: [
                        Text(
                          context.l10n.topicReader_quickReplyCharCount(count),
                          style: theme.textTheme.labelSmall?.copyWith(
                            color: count > 0 && count < widget.minLength
                                ? theme.colorScheme.error
                                : theme.colorScheme.onSurfaceVariant,
                            fontFeatures: const [FontFeature.tabularFigures()],
                          ),
                        ),
                        if (PlatformUtils.isDesktop) ...[
                          const SizedBox(width: 8),
                          Flexible(
                            child: Text(
                              context.l10n.topicReader_quickReplyShortcut,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: theme.textTheme.labelSmall?.copyWith(
                                color: theme.colorScheme.onSurfaceVariant
                                    .withValues(alpha: 0.65),
                              ),
                            ),
                          ),
                        ] else
                          const Spacer(),
                        if (PlatformUtils.isDesktop) const Spacer(),
                        if (count > 0 && !_submitting)
                          TextButton(
                            onPressed: () => widget.session.clearDraft(),
                            style: TextButton.styleFrom(
                              visualDensity: VisualDensity.compact,
                              padding: const EdgeInsets.symmetric(
                                horizontal: 10,
                              ),
                            ),
                            child: Text(
                              context.l10n.topicReader_quickReplyDiscard,
                            ),
                          ),
                        const SizedBox(width: 6),
                        FilledButton.icon(
                          onPressed: canSend ? _handleSubmit : null,
                          icon: _submitting
                              ? const SizedBox(
                                  width: 14,
                                  height: 14,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2,
                                  ),
                                )
                              : const Icon(Symbols.send_rounded, size: 16),
                          label: Text(context.l10n.topicReader_quickReplySend),
                          style: FilledButton.styleFrom(
                            visualDensity: VisualDensity.compact,
                            shape: RoundedSuperellipseBorder(
                              borderRadius: context.shapes.borderRadius(9999),
                            ),
                            padding: const EdgeInsets.symmetric(
                              horizontal: 14,
                              vertical: 8,
                            ),
                          ),
                        ),
                      ],
                    );
                  },
                ),
              ],
            ),
          ),
        ),
      ),
    );

    if (widget.floating) {
      return Padding(
        padding: EdgeInsets.fromLTRB(16, 0, 16, 16 + effectiveBottom),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 720),
          child: panel,
        ),
      );
    }

    return Padding(
      padding: EdgeInsets.only(bottom: bottomInset),
      child: panel,
    );
  }
}
