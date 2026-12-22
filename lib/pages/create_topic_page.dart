import 'package:app_icons/app_icons.dart';
import 'package:dio/dio.dart';
import 'package:fluxseek/models/category.dart';
import 'package:fluxseek/models/draft.dart';
import 'package:fluxseek/models/shortcut_binding.dart';
import 'package:fluxseek/providers/nodeseek_providers.dart';
import 'package:fluxseek/providers/shortcut_provider.dart';
import 'package:fluxseek/services/app_error_handler.dart';
import 'package:fluxseek/services/draft_controller.dart';
import 'package:fluxseek/services/network/exceptions/api_exception.dart';
import 'package:fluxseek/services/preloaded_data_service.dart';
import 'package:fluxseek/services/toast_service.dart';
import 'package:fluxseek/widgets/common/dismissible_popup_menu.dart';
import 'package:fluxseek/widgets/markdown_editor/composer_close_confirmation.dart';
import 'package:fluxseek/widgets/markdown_editor/composer_draft_status.dart';
import 'package:fluxseek/widgets/markdown_editor/composer_page_chrome.dart';
import 'package:fluxseek/widgets/markdown_editor/markdown_editor.dart';
import 'package:fluxseek/widgets/markdown_editor/markdown_renderer.dart';
import 'package:fluxseek/widgets/topic/topic_editor_helpers.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../l10n/s.dart';
import '../utils/dialog_utils.dart';

class CreateTopicPage extends ConsumerStatefulWidget {
  final int? initialCategoryId;
  final List<String>? initialTags;

  /// 从草稿箱进入时直接传入，首帧同步预填免阻塞加载
  final Draft? initialDraft;

  const CreateTopicPage({
    super.key,
    this.initialCategoryId,
    this.initialTags,
    this.initialDraft,
  });

  @override
  ConsumerState<CreateTopicPage> createState() => _CreateTopicPageState();
}

class _CreateTopicPageState extends ConsumerState<CreateTopicPage> {
  final _formKey = GlobalKey<FormState>();
  final _titleController = TextEditingController();
  final _contentController = TextEditingController();
  final _contentFocusNode = FocusNode();
  final _editorKey = GlobalKey<MarkdownEditorState>();
  late final ShortcutSurfaceBinding _shortcutSurfaceBinding =
      ShortcutSurfaceBinding(
        ref: ref,
        id: ShortcutSurfaceIds.createTopic,
        triggerAction: ShortcutAction.createTopic,
        kind: ShortcutSurfaceKind.route,
        repeatBehavior: ShortcutSurfaceRepeatBehavior.reveal,
        passthroughActions: ShortcutSurfaceActionSets.globalRoutePassthrough,
      );
  ModalRoute<dynamic>? _route;

  Category? _selectedCategory;
  List<String> _selectedTags = [];
  bool _isSubmitting = false;
  bool _submitted = false;
  bool _showPreview = false;
  String? _templateContent;
  bool _showEmojiPanel = false;
  bool _headerElevated = false;

  /// 待恢复的草稿（非阻塞横幅展示，不弹阻塞式对话框）
  Draft? _pendingRestoreDraft;

  final PageController _pageController = PageController();
  int _contentLength = 0;

  late final DraftController _draftController;

  @override
  void initState() {
    super.initState();
    _draftController = DraftController(draftKey: Draft.newTopicKey);

    // 若外部传入 initialDraft：首帧同步预填，避免闪白与弹窗打断
    final initialDraft = widget.initialDraft;
    if (initialDraft != null && initialDraft.hasContent) {
      _titleController.text = initialDraft.data.title ?? '';
      _contentController.text = initialDraft.data.reply ?? '';
      _contentLength = _contentController.text.length;
      if (initialDraft.data.tags != null &&
          initialDraft.data.tags!.isNotEmpty) {
        _selectedTags = List.from(initialDraft.data.tags!);
      }
      _draftController.syncFromPreloadedDraft(initialDraft);
      if (initialDraft.data.categoryId != null) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          _restoreCategoryFromDraft(initialDraft.data.categoryId!);
        });
      }
    } else {
      // 否则异步探测本地草稿，并以非阻塞横幅提示
      _loadExistingDraftSilently();
    }

    _contentController.addListener(_updateContentLength);
    _titleController.addListener(_onDraftContentChanged);
    _contentController.addListener(_onDraftContentChanged);

    WidgetsBinding.instance.addPostFrameCallback((_) => _applyCurrentFilter());
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final route = ModalRoute.of(context);
    if (route == null || identical(route, _route)) return;
    _route = route;
    _shortcutSurfaceBinding.registerDeferred(
      context,
      onClose: () => Navigator.of(context).maybePop(),
      onFocus: _revealSelf,
    );
  }

  void _revealSelf() {
    final route = _route;
    final navigator = route?.navigator;
    if (route == null || navigator == null || route.isCurrent) return;
    navigator.popUntil((candidate) => identical(candidate, route));
  }

  /// 异步读取现有草稿，仅在编辑器仍为空时展示非阻塞恢复横幅
  Future<void> _loadExistingDraftSilently() async {
    final draft = await _draftController.loadDraft();
    if (!mounted) return;
    if (draft == null || !draft.hasContent) return;
    final hasUserInput =
        _titleController.text.trim().isNotEmpty ||
        _contentController.text.trim().isNotEmpty;
    if (hasUserInput) return;
    setState(() => _pendingRestoreDraft = draft);
  }

  void _restoreDraft(Draft draft) {
    setState(() {
      _pendingRestoreDraft = null;
      if (draft.data.title != null) {
        _titleController.text = draft.data.title!;
      }
      if (draft.data.reply != null) {
        _contentController.text = draft.data.reply!;
        _templateContent = null;
      }
      if (draft.data.tags != null && draft.data.tags!.isNotEmpty) {
        _selectedTags = List.from(draft.data.tags!);
      }
    });
    _draftController.syncFromPreloadedDraft(draft);
    if (draft.data.categoryId != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        _restoreCategoryFromDraft(draft.data.categoryId!);
      });
    }
  }

  Future<void> _dismissRestoreBanner() async {
    setState(() => _pendingRestoreDraft = null);
    await _draftController.deleteDraft();
  }

  void _restoreCategoryFromDraft(int categoryId) {
    ref.listenManual(categoriesProvider, (previous, next) {
      next.whenData((categories) {
        if (!mounted) return;
        final category = categories
            .where((c) => c.id == categoryId)
            .firstOrNull;
        if (category != null && category.canCreateTopic) {
          setState(() => _selectedCategory = category);
        }
      });
    }, fireImmediately: true);
  }

  void _onDraftContentChanged() {
    if (_pendingRestoreDraft != null &&
        (_titleController.text.trim().isNotEmpty ||
            _contentController.text.trim().isNotEmpty)) {
      setState(() => _pendingRestoreDraft = null);
    }
    final data = DraftData(
      title: _titleController.text,
      reply: _contentController.text,
      categoryId: _selectedCategory?.id,
      tags: _selectedTags.isNotEmpty ? _selectedTags : null,
      action: 'createTopic',
      archetypeId: 'regular',
    );
    _draftController.scheduleSave(data);
  }

  Future<void> _discardDraft() async {
    final confirm = await confirmComposerDiscard(
      context,
      status: _draftController.status,
      isLocalOnly: _draftController.isLocalOnly,
    );

    if (confirm == true && mounted) {
      await _draftController.deleteDraft();
      _submitted = true;
      if (mounted) Navigator.of(context).pop();
    }
  }

  void _applyCurrentFilter() async {
    int? targetCategoryId = widget.initialCategoryId;
    targetCategoryId ??= await PreloadedDataService()
        .getDefaultComposerCategoryId();

    if (widget.initialTags != null &&
        widget.initialTags!.isNotEmpty &&
        _selectedTags.isEmpty) {
      setState(() => _selectedTags = List.from(widget.initialTags!));
    }

    if (targetCategoryId != null && mounted) {
      ref.listenManual(categoriesProvider, (previous, next) {
        next.whenData((categories) {
          if (!mounted) return;
          final category = categories
              .where((c) => c.id == targetCategoryId)
              .firstOrNull;
          if (category != null &&
              category.canCreateTopic &&
              _selectedCategory == null) {
            _onCategorySelected(category);
          }
        });
      }, fireImmediately: true);
    }
  }

  @override
  void dispose() {
    _shortcutSurfaceBinding.disposeDeferred();
    _titleController.removeListener(_onDraftContentChanged);
    _contentController.removeListener(_onDraftContentChanged);

    if (!_submitted) {
      if (_titleController.text.trim().isNotEmpty ||
          _contentController.text.trim().isNotEmpty) {
        final data = DraftData(
          title: _titleController.text,
          reply: _contentController.text,
          categoryId: _selectedCategory?.id,
          tags: _selectedTags.isNotEmpty ? _selectedTags : null,
          action: 'createTopic',
          archetypeId: 'regular',
        );
        _draftController.saveNow(data);
      } else if (_pendingRestoreDraft == null) {
        _draftController.deleteDraft();
      }
    }
    _draftController.dispose();

    _pageController.dispose();
    _contentController.removeListener(_updateContentLength);
    _titleController.dispose();
    _contentController.dispose();
    _contentFocusNode.dispose();
    super.dispose();
  }

  void _updateContentLength() {
    setState(() => _contentLength = _contentController.text.length);
  }

  void _onCategorySelected(Category category) {
    setState(() => _selectedCategory = category);

    final currentContent = _contentController.text.trim();
    if (currentContent.isEmpty ||
        (_templateContent != null &&
            currentContent == _templateContent!.trim())) {
      if (category.topicTemplate != null &&
          category.topicTemplate!.isNotEmpty) {
        _contentController.text = category.topicTemplate!;
        _templateContent = category.topicTemplate;
      } else {
        _contentController.clear();
        _templateContent = null;
      }
    }
    _onDraftContentChanged();
  }

  void _onTagsChanged(List<String> newTags) {
    setState(() => _selectedTags = newTags);
    _onDraftContentChanged();
  }

  void _togglePreview() {
    if (_showPreview) {
      _pageController.animateToPage(
        0,
        duration: const Duration(milliseconds: 300),
        curve: Curves.easeInOut,
      );
    } else {
      _pageController.animateToPage(
        1,
        duration: const Duration(milliseconds: 300),
        curve: Curves.easeInOut,
      );
      FocusScope.of(context).unfocus();
    }
  }

  Future<void> _submit() async {
    if (!_formKey.currentState!.validate()) {
      if (_showPreview) {
        _togglePreview();
        ToastService.showInfo(S.current.common_checkInput);
      }
      return;
    }

    final minContentLength = ref.read(minFirstPostLengthProvider).value ?? 20;
    final contentText = _contentController.text.trim();
    if (contentText.isEmpty) {
      if (_showPreview) _togglePreview();
      ToastService.showInfo(S.current.createTopic_enterContent);
      return;
    }
    if (contentText.length < minContentLength) {
      if (_showPreview) _togglePreview();
      ToastService.showInfo(
        S.current.createTopic_minContentLength(minContentLength),
      );
      return;
    }

    if (_selectedCategory == null) {
      if (_showPreview) _togglePreview();
      ToastService.showInfo(S.current.createTopic_selectCategory);
      return;
    }

    if (_selectedCategory!.minimumRequiredTags > 0 &&
        _selectedTags.length < _selectedCategory!.minimumRequiredTags) {
      if (_showPreview) _togglePreview();
      ToastService.showInfo(
        S.current.createTopic_minTags(_selectedCategory!.minimumRequiredTags),
      );
      return;
    }

    if (_templateContent != null &&
        _contentController.text.trim() == _templateContent!.trim()) {
      final confirm = await showAppDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: Text(context.l10n.common_hint),
          content: Text(context.l10n.createTopic_templateNotModified),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: Text(context.l10n.createTopic_continueEditing),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: Text(context.l10n.createTopic_confirmPublish),
            ),
          ],
        ),
      );
      if (confirm != true) return;
    }

    setState(() => _isSubmitting = true);

    try {
      final service = ref.read(nodeSeekClientProvider);
      final topicId = await service.createTopic(
        title: _titleController.text.trim(),
        raw: _contentController.text,
        categoryId: _selectedCategory!.id,
        tags: _selectedTags.isNotEmpty ? _selectedTags : null,
      );

      await _draftController.deleteDraft();
      _submitted = true;

      if (!mounted) return;
      Navigator.of(context).pop(topicId);
    } on PostEnqueuedException {
      await _draftController.deleteDraft();
      _submitted = true;
      if (!mounted) return;
      ToastService.showInfo(S.current.createTopic_pendingReview);
      Navigator.of(context).pop();
    } on DioException catch (_) {
      // 网络错误已由 ErrorInterceptor 处理
    } catch (e, s) {
      AppErrorHandler.handleUnexpected(e, s);
    } finally {
      if (mounted) setState(() => _isSubmitting = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final categoriesAsync = ref.watch(categoriesProvider);
    final categories = categoriesAsync.value ?? const <Category>[];
    final tagsAsync = ref.watch(tagsProvider);
    final canTagTopics = ref.watch(canTagTopicsProvider).value ?? false;
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final minTitleLength = ref.watch(minTopicTitleLengthProvider).value ?? 15;
    final isWide = MediaQuery.sizeOf(context).width >= 720;

    return PopScope(
      canPop: !_showEmojiPanel,
      onPopInvokedWithResult: (bool didPop, dynamic result) async {
        if (didPop) return;
        _editorKey.currentState?.closeEmojiPanel();
      },
      child: Scaffold(
        extendBodyBehindAppBar: false,
        resizeToAvoidBottomInset: false,
        appBar: ComposerAutoHideAppBar(
          scrolled: _headerElevated,
          title: isWide
              ? Row(
                  children: [
                    ComposerBarCapsule(
                      elevated: _headerElevated,
                      padding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 4,
                      ),
                      child: Text(
                        context.l10n.createTopic_title,
                        style: theme.textTheme.titleSmall?.copyWith(
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    if (categories.isNotEmpty)
                      CategoryTrigger(
                        category: _selectedCategory,
                        categories: categories,
                        onSelected: _onCategorySelected,
                      ),
                  ],
                )
              : ComposerBarCapsule(
                  elevated: _headerElevated,
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 4,
                  ),
                  child: Text(
                    context.l10n.createTopic_title,
                    style: theme.textTheme.titleSmall?.copyWith(
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
          actions: [
            // 更多菜单：收纳实时草稿状态与舍弃操作，仅失败时右上角亮 6px 红点
            ComposerDraftAttention(
              statusNotifier: _draftController.statusNotifier,
              child: SwipeDismissiblePopupMenuButton<String>(
                icon: const Icon(Symbols.more_vert_rounded),
                tooltip: context.l10n.readerEditorUx_composerMore,
                onSelected: (value) {
                  if (value == 'discard') {
                    _discardDraft();
                  } else if (value == 'preview') {
                    _togglePreview();
                  }
                },
                itemBuilder: (ctx) => [
                  PopupMenuItem<String>(
                    enabled: false,
                    child: ComposerDraftMenuEntry(
                      statusNotifier: _draftController.statusNotifier,
                      isLocalOnly: _draftController.isLocalOnly,
                    ),
                  ),
                  const PopupMenuDivider(),
                  PopupMenuItem<String>(
                    value: 'preview',
                    child: Row(
                      children: [
                        Icon(
                          _showPreview
                              ? Symbols.edit_rounded
                              : Symbols.visibility_rounded,
                          size: 18,
                          color: cs.onSurface,
                        ),
                        const SizedBox(width: 12),
                        Text(
                          _showPreview
                              ? ctx.l10n.common_edit
                              : ctx.l10n.common_preview,
                        ),
                      ],
                    ),
                  ),
                  PopupMenuItem<String>(
                    value: 'discard',
                    enabled: !_isSubmitting,
                    child: Row(
                      children: [
                        Icon(
                          Symbols.delete_rounded,
                          size: 18,
                          color: cs.error,
                        ),
                        const SizedBox(width: 12),
                        Text(
                          ctx.l10n.readerEditorUx_composerDiscardAction,
                          style: TextStyle(color: cs.error),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.only(right: 12, left: 4),
              child: FilledButton(
                onPressed: _isSubmitting ? null : _submit,
                style: FilledButton.styleFrom(
                  visualDensity: VisualDensity.compact,
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                ),
                child: _isSubmitting
                    ? const SizedBox(
                        width: 16,
                        height: 16,
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          color: Colors.white,
                        ),
                      )
                    : Text(context.l10n.common_publish),
              ),
            ),
          ],
        ),
        body: NotificationListener<ScrollNotification>(
          onNotification: (notification) {
            if (notification.metrics.axis == Axis.vertical) {
              final next = notification.metrics.pixels > 8;
              if (next != _headerElevated && mounted) {
                setState(() => _headerElevated = next);
              }
            }
            return false;
          },
          child: Stack(
            children: [
              Column(
                children: [
                  if (_pendingRestoreDraft != null)
                    ComposerDraftRestoreBanner(
                      previewText:
                          _pendingRestoreDraft!.data.title?.isNotEmpty == true
                          ? _pendingRestoreDraft!.data.title
                          : _pendingRestoreDraft!.data.reply,
                      isLocalOnly: _draftController.isLocalOnly,
                      onRestore: () => _restoreDraft(_pendingRestoreDraft!),
                      onDiscard: _dismissRestoreBanner,
                    ),
                  if (categoriesAsync.hasError && categories.isEmpty)
                    Padding(
                      padding: const EdgeInsets.fromLTRB(16, 4, 16, 0),
                      child: Row(
                        children: [
                          Icon(
                            Symbols.warning_rounded,
                            size: 16,
                            color: cs.error,
                          ),
                          const SizedBox(width: 6),
                          Expanded(
                            child: Text(
                              context.l10n.createTopic_loadCategoryFailed(
                                categoriesAsync.error.toString(),
                              ),
                              style: theme.textTheme.labelSmall?.copyWith(
                                color: cs.error,
                              ),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                        ],
                      ),
                    ),
                  Expanded(
                    child: PageView(
                      controller: _pageController,
                      allowImplicitScrolling: true,
                      onPageChanged: (index) {
                        setState(() => _showPreview = index == 1);
                        if (_showPreview) {
                          FocusScope.of(context).unfocus();
                          _editorKey.currentState?.closeEmojiPanel();
                        }
                      },
                      children: [
                        // Page 0: 首帧即用的编辑模式
                        Column(
                          children: [
                            Form(
                              key: _formKey,
                              child: Padding(
                                padding: const EdgeInsets.fromLTRB(
                                  20,
                                  10,
                                  20,
                                  0,
                                ),
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    TextFormField(
                                      controller: _titleController,
                                      decoration: InputDecoration(
                                        hintText: context
                                            .l10n
                                            .createTopic_titleHint,
                                        hintStyle: TextStyle(
                                          color: cs.onSurfaceVariant.withValues(
                                            alpha: 0.5,
                                          ),
                                          fontWeight: FontWeight.normal,
                                        ),
                                        border: InputBorder.none,
                                        contentPadding: EdgeInsets.zero,
                                        isDense: true,
                                      ),
                                      style: theme.textTheme.headlineSmall
                                          ?.copyWith(
                                            fontWeight: FontWeight.w900,
                                            letterSpacing: -0.5,
                                          ),
                                      maxLines: null,
                                      maxLength: 200,
                                      buildCounter:
                                          (
                                            context, {
                                            required currentLength,
                                            required isFocused,
                                            maxLength,
                                          }) => null,
                                      validator: (value) {
                                        if (value == null ||
                                            value.trim().isEmpty) {
                                          return context
                                              .l10n
                                              .createTopic_enterTitle;
                                        }
                                        if (value.trim().length <
                                            minTitleLength) {
                                          return context.l10n
                                              .createTopic_minTitleLength(
                                                minTitleLength,
                                              );
                                        }
                                        return null;
                                      },
                                      onTap: () {
                                        _editorKey.currentState
                                            ?.closeEmojiPanel();
                                      },
                                    ),
                                    const SizedBox(height: 10),
                                    // 紧凑内联分类与标签（宽屏分类已上移至 AppBar 胶囊旁）
                                    if (!isWide || canTagTopics)
                                      ComposerPageGrid(
                                        isWide: isWide,
                                        categorySlot: isWide
                                            ? const SizedBox.shrink()
                                            : (categories.isNotEmpty
                                                  ? CategoryTrigger(
                                                      category:
                                                          _selectedCategory,
                                                      categories: categories,
                                                      onSelected:
                                                          _onCategorySelected,
                                                    )
                                                  : const SizedBox.shrink()),
                                        tagsSlot: canTagTopics
                                            ? tagsAsync.when(
                                                data: (tags) => TagsArea(
                                                  selectedCategory:
                                                      _selectedCategory,
                                                  selectedTags: _selectedTags,
                                                  allTags: tags,
                                                  onTagsChanged: _onTagsChanged,
                                                ),
                                                loading: () =>
                                                    const SizedBox.shrink(),
                                                error: (_, _) =>
                                                    const SizedBox.shrink(),
                                              )
                                            : null,
                                      ),
                                    const SizedBox(height: 10),
                                    Divider(
                                      height: 1,
                                      color: cs.outlineVariant.withValues(
                                        alpha: 0.3,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                            Padding(
                              padding: const EdgeInsets.only(right: 20, top: 6),
                              child: Align(
                                alignment: Alignment.centerRight,
                                child: Text(
                                  context.l10n.createTopic_charCount(
                                    _contentLength,
                                  ),
                                  style: theme.textTheme.labelSmall?.copyWith(
                                    color: cs.onSurfaceVariant,
                                  ),
                                ),
                              ),
                            ),
                            Expanded(
                              child: MarkdownEditor(
                                key: _editorKey,
                                controller: _contentController,
                                focusNode: _contentFocusNode,
                                hintText: context.l10n.createTopic_contentHint,
                                expands: true,
                                emojiPanelHeight: 350,
                                onTogglePreview: _togglePreview,
                                isPreview: _showPreview,
                                onEmojiPanelChanged: (show) {
                                  setState(() => _showEmojiPanel = show);
                                },
                                mentionDataSource: (term) => ref
                                    .read(nodeSeekClientProvider)
                                    .searchUsers(
                                      term: term,
                                      categoryId: _selectedCategory?.id,
                                      includeGroups: true,
                                    ),
                              ),
                            ),
                          ],
                        ),

                        // Page 1: 预览模式
                        SingleChildScrollView(
                          padding: EdgeInsets.fromLTRB(
                            24,
                            24,
                            24,
                            MediaQuery.paddingOf(context).bottom + 80,
                          ),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                _titleController.text.isEmpty
                                    ? context.l10n.createTopic_noTitle
                                    : _titleController.text,
                                style: theme.textTheme.headlineSmall?.copyWith(
                                  fontWeight: FontWeight.w900,
                                  letterSpacing: -0.5,
                                ),
                              ),
                              const SizedBox(height: 16),
                              Wrap(
                                spacing: 8,
                                runSpacing: 8,
                                children: [
                                  if (_selectedCategory != null &&
                                      categories.isNotEmpty)
                                    CategoryTrigger(
                                      category: _selectedCategory,
                                      categories: categories,
                                      onSelected: _onCategorySelected,
                                    ),
                                  PreviewTagsList(tags: _selectedTags),
                                ],
                              ),
                              const Padding(
                                padding: EdgeInsets.symmetric(vertical: 24),
                                child: Divider(height: 1),
                              ),
                              if (_contentController.text.isEmpty)
                                Text(
                                  context.l10n.createTopic_noContent,
                                  style: TextStyle(color: cs.onSurfaceVariant),
                                )
                              else
                                MarkdownBody(data: _contentController.text),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              if (_showPreview)
                Positioned(
                  right: 16,
                  bottom: MediaQuery.paddingOf(context).bottom + 16,
                  child: FloatingActionButton.small(
                    onPressed: _togglePreview,
                    tooltip: context.l10n.common_exitPreview,
                    child: const Icon(Symbols.edit_rounded),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}
