import 'package:common_ui/common_ui.dart';
import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart'
    show defaultTargetPlatform, TargetPlatform;
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../l10n/s.dart';
import '../models/category.dart';
import '../models/draft.dart';
import '../models/shortcut_binding.dart';
import '../providers/nodeseek_providers.dart';
import '../providers/shortcut_provider.dart';
import '../services/app_error_handler.dart';
import '../services/draft_controller.dart';
import '../services/network/exceptions/api_exception.dart';
import '../services/preloaded_data_service.dart';
import '../services/toast_service.dart';
import '../utils/dialog_utils.dart';
import '../utils/platform_utils.dart';
import '../widgets/common/error_view.dart';
import '../widgets/common/top_fade_scrim.dart';
import '../widgets/markdown_editor/composer_close_confirmation.dart';
import '../widgets/markdown_editor/composer_page_chrome.dart';
import '../widgets/markdown_editor/markdown_editor.dart';
import '../widgets/markdown_editor/markdown_renderer.dart';
import '../widgets/topic/topic_editor_helpers.dart';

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
  final _chrome = ComposerChromeController();
  final _titleController = TextEditingController();
  final _titleFocusNode = FocusNode(debugLabel: 'CreateTopicTitleFocus');
  final _contentController = TextEditingController();
  final _contentFocusNode = FocusNode(debugLabel: 'CreateTopicContentFocus');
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
  bool _previewHadFocus = false;
  String? _templateContent;
  bool _showOverlayPanel = false;

  /// 待恢复的本地草稿（非阻塞浮卡展示，不弹阻塞式对话框）
  Draft? _pendingRestoreDraft;

  int _titleLength = 0;
  int _contentLength = 0;

  late final DraftController _draftController;

  double get _topChromeInset =>
      TopFadeScrim.barHeightFor(context) +
      (PlatformUtils.isDesktop &&
              MediaQuery.sizeOf(context).width < ComposerPageGrid.expandedWidth
          ? 56
          : 0);

  @override
  void initState() {
    super.initState();
    _draftController = DraftController(draftKey: Draft.newTopicKey);

    final initialDraft = widget.initialDraft;
    if (initialDraft != null && initialDraft.hasContent) {
      _titleController.text = initialDraft.data.title ?? '';
      _contentController.text = initialDraft.data.reply ?? '';
      _titleLength = _titleController.text.trim().length;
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
      _loadExistingDraftSilently();
    }

    _titleController.addListener(_onTitleChanged);
    _contentController.addListener(_onContentChanged);

    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _applyCurrentFilter();
      if (!PlatformUtils.isDesktop &&
          initialDraft == null &&
          !_contentFocusNode.hasFocus &&
          _titleController.text.isEmpty &&
          _contentController.text.isEmpty) {
        _titleFocusNode.requestFocus();
      }
    });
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

  void _onTitleChanged() {
    final nextLen = _titleController.text.trim().length;
    if (nextLen != _titleLength) {
      setState(() => _titleLength = nextLen);
    }
    _onDraftContentChanged();
  }

  void _onContentChanged() {
    final nextLen = _contentController.text.length;
    if (nextLen != _contentLength) {
      setState(() => _contentLength = nextLen);
    }
    _onDraftContentChanged();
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
    _chrome.dispose();
    _titleController.removeListener(_onTitleChanged);
    _contentController.removeListener(_onContentChanged);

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

    _titleController.dispose();
    _titleFocusNode.dispose();
    _contentController.dispose();
    _contentFocusNode.dispose();
    super.dispose();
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
    final leaving = _showPreview;
    if (!leaving) {
      _previewHadFocus = _contentFocusNode.hasFocus;
      _editorKey.currentState?.closeEmojiPanel();
      FocusScope.of(context).unfocus();
    }
    setState(() => _showPreview = !leaving);
    if (leaving && _previewHadFocus) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        _editorKey.currentState?.resumeEditing();
      });
    }
  }

  Future<void> _submit() async {
    if (_isSubmitting) return;
    if (_formKey.currentState?.validate() != true) {
      if (_showPreview) {
        _togglePreview();
        ToastService.showInfo(S.current.common_checkInput);
      }
      _editorKey.currentState?.scrollToTop();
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

      _pendingRestoreDraft = null;
      await _draftController.deleteDraft();
      _submitted = true;

      if (!mounted) return;
      Navigator.of(context).pop(topicId);
    } on PostEnqueuedException {
      _pendingRestoreDraft = null;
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

  Widget _buildComposerHeader(ThemeData theme, int minTitleLength) {
    final cs = theme.colorScheme;
    final remaining = minTitleLength - _titleLength;
    return ComposerReadingPadding(
      vertical: EdgeInsets.only(
        top: _topChromeInset + ComposerChromeScope.contentGap,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Stack(
            children: [
              TextFormField(
                controller: _titleController,
                focusNode: _titleFocusNode,
                decoration: InputDecoration(
                  hintMaxLines: 1,
                  hintText: context.l10n.createTopic_titleHint,
                  hintStyle: TextStyle(
                    color: cs.onSurfaceVariant.withValues(alpha: 0.5),
                    fontWeight: FontWeight.normal,
                  ),
                  contentPadding: EdgeInsets.zero,
                  isDense: true,
                ).withoutBorder(),
                style: theme.textTheme.headlineSmall?.copyWith(
                  fontWeight: FontWeight.w600,
                  letterSpacing: 0,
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
                  if (value == null || value.trim().isEmpty) {
                    return context.l10n.createTopic_enterTitle;
                  }
                  if (value.trim().length < minTitleLength) {
                    return context.l10n.createTopic_minTitleLength(
                      minTitleLength,
                    );
                  }
                  return null;
                },
                onTap: () {
                  _editorKey.currentState?.closeEmojiPanel();
                },
              ),
              if (remaining > 0)
                Positioned(
                  right: 0,
                  bottom: 0,
                  child: IgnorePointer(
                    child: Text(
                      '$_titleLength / $minTitleLength',
                      style: theme.textTheme.labelSmall?.copyWith(
                        color: cs.onSurfaceVariant.withValues(alpha: 0.65),
                      ),
                    ),
                  ),
                ),
            ],
          ),
          const SizedBox(height: 12),
          Divider(height: 1, color: cs.outlineVariant.withValues(alpha: 0.28)),
        ],
      ),
    );
  }

  Widget _buildBodyOverlay(ThemeData theme) {
    final cs = theme.colorScheme;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: ShapeDecoration(
        color: cs.surfaceContainerHigh.withValues(alpha: 0.8),
        shape: RoundedSuperellipseBorder(
          borderRadius: context.shapes.borderRadius(9999),
        ),
      ),
      child: Text(
        context.l10n.createTopic_charCount(_contentLength),
        style: theme.textTheme.labelSmall?.copyWith(color: cs.onSurfaceVariant),
      ),
    );
  }

  Widget _buildMetaBar(
    List<Category> categories,
    bool canTagTopics,
    AsyncValue<List<String>> tagsAsync, {
    bool floating = false,
  }) => ComposerMetaBar(
    category: _selectedCategory,
    categories: categories,
    onCategorySelected: _onCategorySelected,
    showTags: canTagTopics,
    selectedTags: _selectedTags,
    allTags: tagsAsync.value ?? const [],
    onTagsChanged: _onTagsChanged,
    floating: floating,
  );

  @override
  Widget build(BuildContext context) {
    final categoriesAsync = ref.watch(categoriesProvider);
    final categories = categoriesAsync.value ?? const <Category>[];
    final tagsAsync = ref.watch(tagsProvider);
    final canTagTopics = ref.watch(canTagTopicsProvider).value ?? false;
    final theme = Theme.of(context);
    final minTitleLength = ref.watch(minTopicTitleLengthProvider).value ?? 15;

    final desktop = PlatformUtils.isDesktop;
    final grid = ComposerPageGrid.of(context);
    final inlineProperties = desktop && grid.expanded;
    final isMac = defaultTargetPlatform == TargetPlatform.macOS;

    Widget metadata() => TextFieldTapRegion(
      child: _buildMetaBar(
        categories,
        canTagTopics,
        tagsAsync,
        floating: true,
      ),
    );

    final page = PopScope(
      canPop: !_showOverlayPanel,
      onPopInvokedWithResult: (bool didPop, dynamic result) {
        if (didPop) return;
        _editorKey.currentState?.closeEmojiPanel();
      },
      child: Scaffold(
        resizeToAvoidBottomInset: false,
        extendBodyBehindAppBar: true,
        appBar: ComposerAutoHideAppBar(
          child: AppBar(
            centerTitle: false,
            automaticallyImplyLeading: false,
            leading: grid.leading,
            leadingWidth: grid.leadingWidth,
            titleSpacing: grid.titleSpacing,
            title: inlineProperties
                ? Row(
                    children: [
                      ComposerBarTitle(
                        child: Text(
                          context.l10n.createTopic_title,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                      const SizedBox(width: 20),
                      Flexible(
                        child: ConstrainedBox(
                          constraints: const BoxConstraints(maxWidth: 390),
                          child: metadata(),
                        ),
                      ),
                    ],
                  )
                : ComposerBarTitle(
                    child: Text(
                      context.l10n.createTopic_title,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
            bottom: desktop && !inlineProperties
                ? PreferredSize(
                    preferredSize: const Size.fromHeight(56),
                    child: Padding(
                      padding: EdgeInsets.fromLTRB(
                        grid.contentStart,
                        0,
                        grid.end,
                        12,
                      ),
                      child: Align(
                        alignment: Alignment.centerLeft,
                        child: metadata(),
                      ),
                    ),
                  )
                : null,
            backgroundColor: Colors.transparent,
            surfaceTintColor: Colors.transparent,
            elevation: 0,
            scrolledUnderElevation: 0,
            systemOverlayStyle: ComposerAutoHideAppBar.overlayStyle(
              theme.brightness,
            ),
            actions: [
              ComposerHeaderActions(
                floating: true,
                endInset: grid.end,
                submitLabel: context.l10n.common_publish,
                onSubmit: _isSubmitting ? null : _submit,
                submitting: _isSubmitting,
                previewing: _showPreview,
                onTogglePreview: _isSubmitting ? null : _togglePreview,
                draftStatus: _draftController.statusNotifier,
                isLocalOnly: _draftController.isLocalOnly,
                showDiscard: true,
                onDiscard: _isSubmitting ? null : _discardDraft,
              ),
            ],
          ),
        ),
        body: Stack(
          children: [
            if (categoriesAsync.hasError && categories.isEmpty)
              ErrorView(
                error: categoriesAsync.error!,
                stackTrace: categoriesAsync.stackTrace,
                onRetry: () => ref.invalidate(categoriesProvider),
              )
            else
              ComposerPreviewPane(
                previewing: _showPreview,
                editor: Form(
                  key: _formKey,
                  child: MarkdownEditor(
                    key: _editorKey,
                    controller: _contentController,
                    focusNode: _contentFocusNode,
                    header: _buildComposerHeader(theme, minTitleLength),
                    metaBar: desktop
                        ? null
                        : _buildMetaBar(categories, canTagTopics, tagsAsync),
                    toolbarBanner: _pendingRestoreDraft != null
                        ? ComposerDraftRestoreBanner(
                            draft: _pendingRestoreDraft!,
                            desktop: desktop,
                            isLocalOnly: _draftController.isLocalOnly,
                            bannerKey: const ValueKey(
                              'create-topic-draft-banner',
                            ),
                            restoreKey: const ValueKey(
                              'create-topic-draft-restore',
                            ),
                            discardKey: const ValueKey(
                              'create-topic-draft-discard',
                            ),
                            onRestore: () =>
                                _restoreDraft(_pendingRestoreDraft!),
                            onDiscard: _dismissRestoreBanner,
                          )
                        : null,
                    bodyOverlay: _buildBodyOverlay(theme),
                    hintText: context.l10n.createTopic_contentHint,
                    expands: true,
                    emojiPanelHeight: 350,
                    showPreviewButton: false,
                    onTogglePreview: _togglePreview,
                    isPreview: _showPreview,
                    onEmojiPanelChanged: (show) {
                      setState(() => _showOverlayPanel = show);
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
                preview: SingleChildScrollView(
                  padding: EdgeInsets.only(
                    top: _topChromeInset + ComposerChromeScope.contentGap,
                    bottom: MediaQuery.paddingOf(context).bottom + 80,
                  ),
                  child: ComposerReadingPadding(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          _titleController.text.isEmpty
                              ? context.l10n.createTopic_noTitle
                              : _titleController.text,
                          style: theme.textTheme.headlineSmall?.copyWith(
                            fontWeight: FontWeight.w600,
                            letterSpacing: 0,
                          ),
                        ),
                        const SizedBox(height: 16),
                        if (!desktop)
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
                            style: TextStyle(
                              color: theme.colorScheme.onSurfaceVariant,
                            ),
                          )
                        else
                          MarkdownBody(data: _contentController.text),
                      ],
                    ),
                  ),
                ),
              ),
            Positioned(
              top: 0,
              left: 0,
              right: 0,
              child: ComposerTopFade(
                height: _topChromeInset + TopFadeScrim.tail,
                statusBarHeight: MediaQuery.viewPaddingOf(context).top,
              ),
            ),
          ],
        ),
      ),
    );

    return CallbackShortcuts(
      bindings: {
        SingleActivator(
          LogicalKeyboardKey.enter,
          meta: isMac,
          control: !isMac,
        ): () {
          if (!_isSubmitting) _submit();
        },
      },
      child: ComposerChromeScope(
        controller: _chrome,
        topInset: _topChromeInset,
        child: page,
      ),
    );
  }
}
