import 'package:app_icons/app_icons.dart';
import 'package:common_ui/common_ui.dart';
import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../l10n/s.dart';
import '../../models/draft.dart';
import '../../models/topic.dart';
import '../../providers/shortcut_provider.dart';
import '../../services/app_error_handler.dart';
import '../../services/draft_controller.dart';
import '../../services/emoji_handler.dart';
import '../../services/network/exceptions/api_exception.dart';
import '../../services/nodeseek/node_seek_client.dart';
import '../../services/preloaded_data_service.dart';
import '../../services/toast_service.dart';
import '../../utils/dialog_utils.dart';
import '../common/loading_spinner.dart';
import '../common/smart_avatar.dart';
import '../markdown_editor/markdown_editor.dart';

/// 显示回复底部弹框
/// [topicId] 话题 ID (回复话题/帖子时必需)
/// [categoryId] 分类 ID（可选，用于用户搜索）
/// [replyToPost] 可选，被回复的帖子
/// [targetUsername] 可选，私信目标用户名 (创建私信时必需)
/// [preloadedDraftFuture] 预加载的草稿 Future（在点击回复按钮时就发起请求）
/// [initialContent] 可选，预填内容（划词引用时使用）
/// [initialTitle] 可选，预填标题（私信模式时使用）
/// 返回创建的 Post 对象，取消或失败返回 null
Future<Post?> showReplySheet({
  required BuildContext context,
  int? topicId,
  int? categoryId,
  Post? replyToPost,
  String? targetUsername,
  Future<Draft?>? preloadedDraftFuture,
  String? initialContent,
  String? initialTitle,
  bool isPrivateMessageTopic = false,
  ShortcutSurfaceConfig? shortcutSurface,
}) async {
  final result = await showAppBottomSheet<Post?>(
    context: context,
    isScrollControlled: true,
    useSafeArea: false,
    backgroundColor: Colors.transparent,
    shortcutSurface: shortcutSurface,
    builder: (context) => ReplySheet(
      topicId: topicId,
      categoryId: categoryId,
      replyToPost: replyToPost,
      targetUsername: targetUsername,
      preloadedDraftFuture: preloadedDraftFuture,
      initialContent: initialContent,
      initialTitle: initialTitle,
      isPrivateMessageTopic: isPrivateMessageTopic,
    ),
  );
  return result;
}

/// 显示编辑帖子底部弹框
/// [topicId] 话题 ID
/// [post] 要编辑的帖子
/// [categoryId] 分类 ID（可选，用于用户搜索）
/// 返回更新后的 Post 对象，取消或失败返回 null
Future<Post?> showEditSheet({
  required BuildContext context,
  required int topicId,
  required Post post,
  int? categoryId,
  ShortcutSurfaceConfig? shortcutSurface,
}) async {
  final result = await showAppBottomSheet<Post?>(
    context: context,
    isScrollControlled: true,
    useSafeArea: false,
    backgroundColor: Colors.transparent,
    shortcutSurface: shortcutSurface,
    builder: (context) =>
        ReplySheet(topicId: topicId, categoryId: categoryId, editPost: post),
  );
  return result;
}

/// 停靠形态下宿主对编辑器的操作（经 GlobalKey 取 state）
abstract interface class ReplyComposerHandle {
  /// 正文是否有内容
  bool get hasContent;

  /// 取出当前完整正文并让出草稿；[deleteDraft] 为 true 时删除当前回复对象草稿。
  Future<String?> detachContent({required bool deleteDraft});
}

class ReplySheet extends ConsumerStatefulWidget {
  final int? topicId;
  final int? categoryId;
  final Post? replyToPost;
  final String? targetUsername;
  final Post? editPost; // 编辑模式：要编辑的帖子
  final Future<Draft?>? preloadedDraftFuture; // 预加载的草稿
  final String? initialContent; // 预填内容（划词引用时使用）

  /// [initialContent] 是否为完整正文（不与已存草稿拼接）
  final bool initialContentIsComplete;
  final String? initialTitle; // 预填标题（私信模式时使用）
  final bool isPrivateMessageTopic; // 当前话题是否为私信话题

  /// 停靠形态（宽屏帖子列底部的非模态编辑器）：非 null 时关闭/发送通过它交还宿主
  final ValueChanged<Post?>? onDockedClose;

  const ReplySheet({
    super.key,
    this.topicId,
    this.categoryId,
    this.replyToPost,
    this.targetUsername,
    this.editPost,
    this.preloadedDraftFuture,
    this.initialContent,
    this.initialContentIsComplete = false,
    this.initialTitle,
    this.isPrivateMessageTopic = false,
    this.onDockedClose,
  });

  @override
  ConsumerState<ReplySheet> createState() => _ReplySheetState();
}

class _ReplySheetState extends ConsumerState<ReplySheet>
    implements ReplyComposerHandle {
  final _titleController = TextEditingController();
  final _contentController = TextEditingController();
  final _contentFocusNode = FocusNode();
  final _editorKey = GlobalKey<MarkdownEditorState>();

  bool _isSubmitting = false;
  bool _submitted = false; // 提交成功标志，防止 dispose 重新保存草稿
  bool _detached = false; // 停靠编辑器迁出正文后跳过 dispose 草稿回写
  bool _showEmojiPanel = false;
  bool _isLoadingRaw = false; // 编辑模式：加载原始内容中
  bool _isLoadingDraft = false; // 加载草稿中

  // 表情面板高度
  static const double _emojiPanelHeight = 280.0;

  // 草稿控制器（仅在回复话题或创建私信时使用，编辑模式不使用）
  DraftController? _draftController;

  bool get _docked => widget.onDockedClose != null;
  bool get _isPrivateMessage => widget.targetUsername != null;

  /// 是否在私信话题中（创建新私信 或 回复已有私信话题）
  bool get _isInPrivateMessageContext =>
      _isPrivateMessage || widget.isPrivateMessageTopic;
  bool get _isEditMode => widget.editPost != null;

  void _finish([Post? result]) {
    final onDockedClose = widget.onDockedClose;
    if (onDockedClose != null) {
      onDockedClose(result);
    } else {
      Navigator.of(context).pop(result);
    }
  }

  @override
  bool get hasContent => _contentController.text.trim().isNotEmpty;

  @override
  Future<String?> detachContent({required bool deleteDraft}) async {
    _detached = true;
    final text = _contentController.text;
    if (deleteDraft) {
      await _draftController?.deleteDraft();
    }
    return text;
  }

  @override
  void initState() {
    super.initState();
    EmojiHandler().init();

    // 编辑模式：加载帖子原始内容
    if (_isEditMode) {
      _loadPostRaw();
    } else {
      // 预填内容（划词引用）
      if (widget.initialContent != null && widget.initialContent!.isNotEmpty) {
        _contentController.text = widget.initialContent!;
        // 光标移到末尾
        _contentController.selection = TextSelection.fromPosition(
          TextPosition(offset: _contentController.text.length),
        );
      }
      // 预填标题（私信模式）
      if (widget.initialTitle != null && widget.initialTitle!.isNotEmpty) {
        _titleController.text = widget.initialTitle!;
      }
      // 非编辑模式：初始化草稿控制器并加载草稿
      _initDraftController();
    }

    // 添加内容变化监听以触发草稿自动保存
    _contentController.addListener(_onContentChanged);
    _titleController.addListener(_onContentChanged);

    // 自动聚焦（非编辑模式时立即聚焦，编辑模式在加载完成后聚焦）
    if (!_isEditMode) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!_isLoadingDraft) {
          _contentFocusNode.requestFocus();
        }
      });
    }
  }

  /// 初始化草稿控制器
  void _initDraftController() {
    String draftKey;
    if (_isPrivateMessage) {
      draftKey = Draft.newPrivateMessageKey;
    } else if (widget.topicId != null) {
      // 区分回复话题和回复帖子
      draftKey = Draft.replyKey(
        widget.topicId!,
        replyToPostNumber: widget.replyToPost?.postNumber,
      );
    } else {
      return;
    }

    _draftController = DraftController(draftKey: draftKey);
    if (!widget.initialContentIsComplete) {
      _loadExistingDraft();
    }
  }

  /// 加载现有草稿
  Future<void> _loadExistingDraft() async {
    setState(() => _isLoadingDraft = true);
    try {
      Draft? draft;
      if (widget.preloadedDraftFuture != null) {
        // 使用预加载的草稿（在点击回复按钮时就已发起请求）
        draft = await widget.preloadedDraftFuture;
        if (draft != null) {
          // 同步 DraftController 的序列号等状态
          _draftController?.syncFromPreloadedDraft(draft);
        }
      } else {
        // 没有预加载，正常加载
        draft = await _draftController?.loadDraft();
      }
      if (!mounted) return;

      if (draft != null && draft.hasContent) {
        // 回复模式直接恢复，不需要确认
        _restoreDraft(draft);
      }
    } finally {
      if (mounted) {
        setState(() => _isLoadingDraft = false);
        _contentFocusNode.requestFocus();
      }
    }
  }

  /// 舍弃草稿
  Future<void> _discardDraft() async {
    final confirm = await showAppDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(context.l10n.post_discardTitle),
        content: Text(context.l10n.post_discardConfirm),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: Text(context.l10n.common_cancel),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: Text(context.l10n.common_discard),
          ),
        ],
      ),
    );

    if (confirm == true && mounted) {
      await _draftController?.deleteDraft();
      _submitted = true;
      if (mounted) _finish();
    }
  }

  /// 恢复草稿内容
  void _restoreDraft(Draft draft) {
    if (draft.data.reply != null) {
      // 有预填内容时，将草稿追加到引用内容后面
      if (widget.initialContent != null && widget.initialContent!.isNotEmpty) {
        _contentController.text = '${widget.initialContent}${draft.data.reply}';
      } else {
        _contentController.text = draft.data.reply!;
      }
    }
    if (_isPrivateMessage && draft.data.title != null) {
      _titleController.text = draft.data.title!;
    }
  }

  /// 内容变化时触发草稿保存
  void _onContentChanged() {
    if (_isEditMode || _draftController == null) return;

    final data = DraftData(
      reply: _contentController.text,
      title: _isPrivateMessage ? _titleController.text : null,
      action: _isPrivateMessage ? 'privateMessage' : 'reply',
      replyToPostNumber: widget.replyToPost?.postNumber,
      recipients: _isPrivateMessage && widget.targetUsername != null
          ? [widget.targetUsername!]
          : null,
      archetypeId: _isPrivateMessage ? 'private_message' : 'regular',
    );

    _draftController!.scheduleSave(data);
  }

  /// 加载帖子原始内容
  Future<void> _loadPostRaw() async {
    setState(() => _isLoadingRaw = true);
    try {
      final raw = await NodeSeekClient().getPostRaw(widget.editPost!.id);
      if (mounted && raw != null) {
        _contentController.text = raw;
        // 加载完成后聚焦并将光标移到末尾
        WidgetsBinding.instance.addPostFrameCallback((_) {
          _contentFocusNode.requestFocus();
          _contentController.selection = TextSelection.fromPosition(
            TextPosition(offset: _contentController.text.length),
          );
        });
      }
    } catch (e) {
      if (mounted) {
        _showError(
          S.current.post_loadContentFailed(
            e.toString().replaceAll('Exception: ', ''),
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _isLoadingRaw = false);
    }
  }

  @override
  void dispose() {
    // 移除监听器
    _contentController.removeListener(_onContentChanged);
    _titleController.removeListener(_onContentChanged);

    // 关闭时处理草稿：已提交或已迁出则跳过，有内容则保存，无内容则删除
    if (_draftController != null && !_submitted && !_detached) {
      final hasContent =
          _contentController.text.trim().isNotEmpty ||
          (_isPrivateMessage && _titleController.text.trim().isNotEmpty);
      if (hasContent) {
        final data = DraftData(
          reply: _contentController.text,
          title: _isPrivateMessage ? _titleController.text : null,
          action: _isPrivateMessage ? 'privateMessage' : 'reply',
          replyToPostNumber: widget.replyToPost?.postNumber,
          recipients: _isPrivateMessage && widget.targetUsername != null
              ? [widget.targetUsername!]
              : null,
          archetypeId: _isPrivateMessage ? 'private_message' : 'regular',
        );
        // 异步保存，不阻塞 dispose
        _draftController!.saveNow(data);
      } else {
        // 内容为空，删除草稿
        _draftController!.deleteDraft();
      }
    }
    _draftController?.dispose();

    _titleController.dispose();
    _contentController.dispose();
    _contentFocusNode.dispose();
    super.dispose();
  }

  void _showError(String message) {
    showAppDialog(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(context.l10n.common_hint),
        content: Text(message),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: Text(context.l10n.common_confirm),
          ),
        ],
      ),
    );
  }

  Future<void> _submit() async {
    final content = _contentController.text.trim();
    if (content.isEmpty) {
      _showError(S.current.post_contentRequired);
      return;
    }

    // 最小字数校验
    final preloaded = PreloadedDataService();
    final minLength = _isInPrivateMessageContext
        ? await preloaded.getMinPmPostLength()
        : await preloaded.getMinPostLength();
    if (content.length < minLength) {
      ToastService.showInfo(S.current.createTopic_minContentLength(minLength));
      return;
    }

    if (_isPrivateMessage && _titleController.text.trim().isEmpty) {
      _showError(S.current.post_titleRequired);
      return;
    }

    setState(() => _isSubmitting = true);

    try {
      if (_isEditMode) {
        // 编辑模式：更新帖子
        final updatedPost = await NodeSeekClient().updatePost(
          postId: widget.editPost!.id,
          raw: content,
        );
        if (!mounted) return;
        _finish(updatedPost);
      } else if (_isPrivateMessage) {
        await NodeSeekClient().createPrivateMessage(
          targetUsernames: [widget.targetUsername!],
          title: _titleController.text.trim(),
          raw: content,
        );
        // 发送成功后删除草稿
        await _draftController?.deleteDraft();
        _submitted = true;
        if (!mounted) return;
        _finish(); // 私信模式不返回 Post
      } else {
        // 回复模式：返回创建的 Post 对象
        final newPost = await NodeSeekClient().createReply(
          topicId: widget.topicId!,
          raw: content,
          replyToPostNumber: widget.replyToPost?.postNumber,
        );
        // 发送成功后删除草稿
        await _draftController?.deleteDraft();
        _submitted = true;
        if (!mounted) return;
        _finish(newPost);
      }
    } on PostEnqueuedException {
      // 审核场景：删除草稿，提示用户，关闭编辑器
      await _draftController?.deleteDraft();
      _submitted = true;
      if (!mounted) return;
      ToastService.showInfo(S.current.post_pendingReview);
      _finish();
    } on DioException catch (_) {
      // 网络错误已由 ErrorInterceptor 处理
    } catch (e, s) {
      AppErrorHandler.handleUnexpected(e, s);
    } finally {
      if (mounted) setState(() => _isSubmitting = false);
    }
  }

  /// 构建草稿保存状态指示器
  Widget _buildDraftStatusIndicator(DraftSaveStatus status, ThemeData theme) {
    switch (status) {
      case DraftSaveStatus.idle:
        return const SizedBox.shrink();
      case DraftSaveStatus.pending:
        return const SizedBox.shrink();
      case DraftSaveStatus.saving:
        return SizedBox(
          width: 12,
          height: 12,
          child: CircularProgressIndicator(
            strokeWidth: 1.5,
            color: theme.colorScheme.outline,
          ),
        );
      case DraftSaveStatus.saved:
        return Icon(
          Symbols.cloud_done_rounded,
          size: 16,
          color: theme.colorScheme.outline,
        );
      case DraftSaveStatus.localOnly:
        return Icon(
          Symbols.phone_android_rounded,
          size: 16,
          color: theme.colorScheme.outline,
        );
      case DraftSaveStatus.error:
        return Icon(
          Symbols.cloud_off_rounded,
          size: 16,
          color: theme.colorScheme.error,
        );
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final topShape = RoundedSuperellipseBorder(
      borderRadius: BorderRadius.vertical(top: context.shapes.radius(18)),
    );

    final body = Stack(
      children: [
        Container(
          decoration: _docked
              ? null
              : ShapeDecoration(
                  color: theme.colorScheme.surface,
                  shape: topShape,
                ),
          child: Column(
            children: [
              // 1. 顶部 Header (固定)
              Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (!_docked)
                    // 拖拽手柄
                    Container(
                      width: 32,
                      height: 4,
                      margin: const EdgeInsets.only(top: 12, bottom: 8),
                      decoration: ShapeDecoration(
                        color: theme.colorScheme.outlineVariant,
                        shape: RoundedSuperellipseBorder(
                          borderRadius: context.shapes.borderRadius(2),
                        ),
                      ),
                    ),

                  // 标题行
                  Padding(
                    padding: EdgeInsets.symmetric(
                      horizontal: _docked ? 12 : 16,
                      vertical: _docked ? 4 : 8,
                    ),
                    child: Row(
                      children: [
                        if (_docked) ...[
                          IconButton(
                            visualDensity: VisualDensity.compact,
                            tooltip: context.l10n.common_close,
                            onPressed: _isSubmitting ? null : () => _finish(),
                            icon: const Icon(Symbols.close_rounded, size: 18),
                          ),
                          const SizedBox(width: 4),
                        ],
                        // 标题信息
                        if (_isEditMode) ...[
                          Icon(
                            Symbols.edit_rounded,
                            size: 18,
                            color: context.emphasis.accent,
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              context.l10n.post_editPostTitle(
                                widget.editPost!.postNumber,
                              ),
                              style: theme.textTheme.titleSmall?.copyWith(
                                fontWeight: FontWeight.w600,
                              ),
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                        ] else if (_isPrivateMessage)
                          Expanded(
                            child: Text(
                              context.l10n.post_sendPmTitle(
                                widget.targetUsername!,
                              ),
                              style: theme.textTheme.titleSmall?.copyWith(
                                fontWeight: FontWeight.w600,
                              ),
                              overflow: TextOverflow.ellipsis,
                            ),
                          )
                        else if (widget.replyToPost != null) ...[
                          SmartAvatar(
                            imageUrl:
                                widget.replyToPost!.getAvatarUrl().isNotEmpty
                                ? widget.replyToPost!.getAvatarUrl()
                                : null,
                            radius: 14,
                            fallbackText: widget.replyToPost!.username,
                            backgroundColor: theme.colorScheme.primaryContainer,
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              context.l10n.post_replyToUser(
                                widget.replyToPost!.username,
                              ),
                              style: theme.textTheme.titleSmall?.copyWith(
                                fontWeight: FontWeight.w600,
                              ),
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                        ] else
                          Text(
                            context.l10n.post_replyToTopic,
                            style: theme.textTheme.titleSmall?.copyWith(
                              fontWeight: FontWeight.w600,
                            ),
                          ),

                        if (!_isPrivateMessage &&
                            !_isEditMode &&
                            widget.replyToPost == null)
                          const Spacer(),

                        // 草稿保存状态指示器
                        if (_draftController != null) ...[
                          ValueListenableBuilder<DraftSaveStatus>(
                            valueListenable: _draftController!.statusNotifier,
                            builder: (context, status, _) {
                              return _buildDraftStatusIndicator(status, theme);
                            },
                          ),
                          const SizedBox(width: 8),
                          // 舍弃按钮
                          TextButton(
                            onPressed: _isSubmitting ? null : _discardDraft,
                            child: Text(context.l10n.common_discard),
                          ),
                          const SizedBox(width: 8),
                        ],

                        // 发送/保存按钮
                        FilledButton(
                          onPressed: (_isSubmitting || _isLoadingRaw)
                              ? null
                              : _submit,
                          style: FilledButton.styleFrom(
                            shape: RoundedSuperellipseBorder(
                              borderRadius: context.shapes.borderRadius(9999),
                            ),
                          ),
                          child: _isSubmitting
                              ? const SizedBox(
                                  width: 20,
                                  height: 20,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2,
                                    color: Colors.white,
                                  ),
                                )
                              : Text(
                                  _isEditMode
                                      ? context.l10n.common_save
                                      : context.l10n.common_send,
                                ),
                        ),
                      ],
                    ),
                  ),

                  Divider(
                    height: 1,
                    color: theme.colorScheme.outlineVariant.withValues(
                      alpha: 0.5,
                    ),
                  ),
                ],
              ),

              // 私信标题输入框（仅私信模式）
              if (_isPrivateMessage) ...[
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  child: TextField(
                    controller: _titleController,
                    decoration: InputDecoration(
                      hintText: context.l10n.common_title,
                      border: InputBorder.none,
                      contentPadding: const EdgeInsets.symmetric(vertical: 12),
                    ),
                    style: const TextStyle(fontWeight: FontWeight.bold),
                    textInputAction: TextInputAction.next,
                    onTap: () {
                      if (_showEmojiPanel) {
                        _editorKey.currentState?.closeEmojiPanel();
                        setState(() => _showEmojiPanel = false);
                      }
                    },
                  ),
                ),
                Divider(
                  height: 1,
                  color: theme.colorScheme.outlineVariant.withValues(
                    alpha: 0.2,
                  ),
                ),
              ],

              // 2. 编辑器区域 (使用 MarkdownEditor)
              Expanded(
                child: MarkdownEditor(
                  key: _editorKey,
                  controller: _contentController,
                  focusNode: _contentFocusNode,
                  hintText: context.l10n.editor_hintText,
                  expands: true,
                  emojiPanelHeight: _emojiPanelHeight,
                  onEmojiPanelChanged: (show) {
                    setState(() => _showEmojiPanel = show);
                  },
                  mentionDataSource: (term) => NodeSeekClient().searchUsers(
                    term: term,
                    topicId: widget.topicId,
                    categoryId: widget.categoryId,
                    includeGroups: !_isInPrivateMessageContext,
                  ),
                ),
              ),
            ],
          ),
        ),
        // 草稿加载遮罩
        if (_isLoadingDraft)
          Positioned.fill(
            child: Container(
              decoration: ShapeDecoration(
                color: theme.colorScheme.surface.withValues(alpha: 0.7),
                shape: topShape,
              ),
              child: const Center(child: LoadingSpinner()),
            ),
          ),
      ],
    );

    if (_docked) {
      return Material(
        type: MaterialType.transparency,
        child: body,
      );
    }

    // 弹层形态：使用 FractionallySizedBox 固定 0.95 高度
    // SafeArea(bottom: false)：顶部安全区域由 SafeArea 处理，
    // 底部安全区域由 ChatBottomPanelContainer 内部管理，避免双重底部间距
    return SafeArea(
      bottom: false,
      child: FractionallySizedBox(
        heightFactor: 0.95,
        alignment: Alignment.bottomCenter,
        child: Scaffold(
          backgroundColor: Colors.transparent,
          resizeToAvoidBottomInset: false,
          // PopScope 用于处理表情面板开启时的返回逻辑
          body: PopScope(
            canPop: !_showEmojiPanel,
            onPopInvokedWithResult: (bool didPop, dynamic result) async {
              if (didPop) return;
              if (_showEmojiPanel) {
                _editorKey.currentState?.closeEmojiPanel();
                setState(() => _showEmojiPanel = false);
              }
            },
            child: body,
          ),
        ),
      ),
    );
  }
}
