import 'package:app_icons/app_icons.dart';
import 'package:common_ui/common_ui.dart';
import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart'
    show defaultTargetPlatform, TargetPlatform;
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:m3e_ui/m3e_ui.dart';
import 'package:material_ui/material_ui.dart';

import '../l10n/s.dart';
import '../models/category.dart';
import '../models/topic.dart';
import '../providers/nodeseek_providers.dart';
import '../services/app_error_handler.dart';
import '../services/nodeseek/node_seek_client.dart';
import '../services/nodeseek/node_seek_service.dart';
import '../services/nodeseek/ssr_parser.dart';
import '../services/toast_service.dart';
import '../utils/platform_utils.dart';
import '../widgets/common/error_view.dart';
import '../widgets/common/top_fade_scrim.dart';
import '../widgets/markdown_editor/composer_page_chrome.dart';
import '../widgets/markdown_editor/markdown_editor.dart';
import '../widgets/markdown_editor/markdown_renderer.dart';
import '../widgets/topic/topic_editor_helpers.dart';

/// 编辑话题结果
class EditTopicResult {
  final String? title;
  final int? categoryId;
  final List<String>? tags;
  final Post? updatedFirstPost;

  const EditTopicResult({
    this.title,
    this.categoryId,
    this.tags,
    this.updatedFirstPost,
  });
}

class EditTopicPage extends ConsumerStatefulWidget {
  final TopicDetail topicDetail;

  /// 首贴，可选。如果为 null 会尝试通过 firstPostId 加载
  final Post? firstPost;

  /// 首贴 ID，用于在 firstPost 为 null 时加载首贴
  final int? firstPostId;

  const EditTopicPage({
    super.key,
    required this.topicDetail,
    this.firstPost,
    this.firstPostId,
  });

  @override
  ConsumerState<EditTopicPage> createState() => _EditTopicPageState();
}

class _EditTopicPageState extends ConsumerState<EditTopicPage> {
  final _formKey = GlobalKey<FormState>();
  final _chrome = ComposerChromeController();
  final _titleController = TextEditingController();
  final _titleFocusNode = FocusNode(debugLabel: 'EditTopicTitleFocus');
  final _contentController = TextEditingController();
  final _contentFocusNode = FocusNode(debugLabel: 'EditTopicContentFocus');
  final _editorKey = GlobalKey<MarkdownEditorState>();

  Category? _selectedCategory;
  List<String> _selectedTags = [];
  bool _isSubmitting = false;
  bool _showPreview = false;
  bool _previewHadFocus = false;
  bool _showOverlayPanel = false;
  bool _isLoadingContent = true;

  int _titleLength = 0;
  int _contentLength = 0;

  // 首贴（可能从 widget 传入，也可能异步加载）
  Post? _firstPost;

  // 原始值，用于检测变化
  String? _originalTitle;
  int? _originalCategoryId;
  List<String>? _originalTags;
  String? _originalContent;
  int? _originalRank;
  bool _contentListenerAttached = false;

  /// 是否为私信编辑
  bool get _isPrivateMessage => widget.topicDetail.isPrivateMessage;

  /// 是否可以编辑话题元数据（标题、分类、标签）
  bool get _canEditMetadata => widget.topicDetail.canEdit;

  /// 是否可以编辑首贴内容（需要有首贴且有编辑权限）
  bool get _canEditContent => _firstPost?.canEdit ?? false;

  double get _topChromeInset =>
      TopFadeScrim.barHeightFor(context) +
      (PlatformUtils.isDesktop &&
              MediaQuery.sizeOf(context).width <
                  ComposerPageGrid.expandedWidth &&
              !_isPrivateMessage
          ? 56
          : 0);

  @override
  void initState() {
    super.initState();

    _titleController.text = widget.topicDetail.title;
    _titleLength = _titleController.text.trim().length;
    _originalTitle = widget.topicDetail.title;
    _originalCategoryId = widget.topicDetail.categoryId;
    _originalTags =
        widget.topicDetail.tags?.map((tag) => tag.name).toList() ?? [];
    _selectedTags = List.from(_originalTags!);

    _titleController.addListener(_updateTitleLength);

    _firstPost = widget.firstPost;
    _loadFirstPostAndContent();

    if (!_isPrivateMessage) {
      WidgetsBinding.instance.addPostFrameCallback(
        (_) => _loadSelectedCategory(),
      );
    }
  }

  void _loadSelectedCategory() {
    ref.listenManual(categoriesProvider, (previous, next) {
      next.whenData((categories) {
        if (!mounted) return;
        final category = categories
            .where((c) => c.id == widget.topicDetail.categoryId)
            .firstOrNull;
        if (category != null && _selectedCategory == null) {
          setState(() => _selectedCategory = category);
        }
      });
    }, fireImmediately: true);
  }

  Future<void> _loadFirstPostAndContent() async {
    final service = ref.read(nodeSeekClientProvider);

    try {
      if (_firstPost == null && widget.firstPostId != null) {
        final postStream = await service.getPosts(widget.topicDetail.id, [
          widget.firstPostId!,
        ]);
        if (mounted && postStream.posts.isNotEmpty) {
          setState(() => _firstPost = postStream.posts.first);
        }
      }

      // NodeSeek: 编辑主题时 edit-discussion 必须保留原 rank，
      // 优先读取 NodeSeekService 缓存的 rank，缺失或需要原帖 markdown 时再拉取第 1 页 SSR。
      String? raw;
      if (!_isPrivateMessage) {
        _originalRank = NodeSeekService(
          service.dio,
        ).cachedTopicRank(widget.topicDetail.id);
        if (_originalRank == null || _firstPost != null) {
          final ssrTopic = await _fetchNodeSeekTopicSsr(service);
          if (ssrTopic != null) {
            _originalRank ??= ssrTopic.rank;
            raw ??= ssrTopic.markdown;
          }
        }
      }

      if (mounted && raw != null) {
        _contentController.text = raw;
        _originalContent = raw;
        _contentLength = raw.length;
      }

      if (mounted && _canEditContent && !_contentListenerAttached) {
        _contentController.addListener(_updateContentLength);
        _contentListenerAttached = true;
      }
    } catch (e) {
      if (mounted) {
        ToastService.showError(
          S.current.editTopic_loadContentFailed(
            e.toString().replaceAll('Exception: ', ''),
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _isLoadingContent = false);
    }
  }

  Future<({int? rank, String? markdown})?> _fetchNodeSeekTopicSsr(
    NodeSeekClient service,
  ) async {
    final response = await NodeSeekService(
      service.dio,
    ).getSsrResponse('/post-${widget.topicDetail.id}-1');
    final data = response.data;
    final html = data is String ? data : data?.toString() ?? '';
    final config = decodeNodeSeekSsrConfig(html);
    final postData = config?['postData'];
    if (postData is! Map) return null;

    final rank = _asInt(postData['rank']);
    String? markdown;
    final comments = postData['comments'];
    if (comments is List) {
      for (final item in comments) {
        if (item is Map && _asInt(item['floorIndex']) == 0) {
          final rawMarkdown = item['markdown'];
          if (rawMarkdown is String) {
            markdown = rawMarkdown;
          }
          break;
        }
      }
    }
    return (rank: rank, markdown: markdown);
  }

  int? _asInt(Object? value) {
    if (value is int) return value;
    if (value is num) return value.toInt();
    return int.tryParse(value?.toString() ?? '');
  }

  @override
  void dispose() {
    _chrome.dispose();
    _titleController.removeListener(_updateTitleLength);
    if (_contentListenerAttached) {
      _contentController.removeListener(_updateContentLength);
    }
    _titleController.dispose();
    _titleFocusNode.dispose();
    _contentController.dispose();
    _contentFocusNode.dispose();
    super.dispose();
  }

  void _updateTitleLength() {
    final len = _titleController.text.trim().length;
    if (len != _titleLength) setState(() => _titleLength = len);
  }

  void _updateContentLength() {
    setState(() => _contentLength = _contentController.text.length);
  }

  void _onCategorySelected(Category category) {
    setState(() => _selectedCategory = category);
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
    if (_isSubmitting || _isLoadingContent) return;
    if (_formKey.currentState?.validate() != true) {
      if (_showPreview) {
        _togglePreview();
        ToastService.showInfo(S.current.common_checkInput);
      }
      _editorKey.currentState?.scrollToTop();
      return;
    }

    if (_canEditContent) {
      final minContentLength = _isPrivateMessage
          ? (ref.read(minPmPostLengthProvider).value ?? 10)
          : (ref.read(minFirstPostLengthProvider).value ?? 20);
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
    }

    if (_canEditMetadata && !_isPrivateMessage && _selectedCategory == null) {
      if (_showPreview) _togglePreview();
      ToastService.showInfo(S.current.createTopic_selectCategory);
      return;
    }

    if (_canEditMetadata &&
        !_isPrivateMessage &&
        _selectedCategory != null &&
        _selectedCategory!.minimumRequiredTags > 0 &&
        _selectedTags.length < _selectedCategory!.minimumRequiredTags) {
      if (_showPreview) _togglePreview();
      ToastService.showInfo(
        S.current.createTopic_minTags(_selectedCategory!.minimumRequiredTags),
      );
      return;
    }

    setState(() => _isSubmitting = true);

    try {
      final service = ref.read(nodeSeekClientProvider);
      final newTitle = _titleController.text.trim();
      final newContent = _contentController.text;

      final titleChanged = _canEditMetadata && newTitle != _originalTitle;
      final categoryChanged =
          _canEditMetadata &&
          !_isPrivateMessage &&
          _selectedCategory != null &&
          _selectedCategory!.id != _originalCategoryId;
      final tagsChanged =
          _canEditMetadata &&
          !_isPrivateMessage &&
          !_listEquals(_selectedTags, _originalTags ?? []);
      final contentChanged = _canEditContent && newContent != _originalContent;

      // NodeSeek: title + content 通过一次 edit-discussion 调用完成，并保留现有 rank
      Post? updatedPost;
      if (titleChanged || contentChanged) {
        _originalRank ??= NodeSeekService(
          service.dio,
        ).cachedTopicRank(widget.topicDetail.id);
        if (_originalRank == null ||
            (!contentChanged && _originalContent == null)) {
          final ssrTopic = await _fetchNodeSeekTopicSsr(service);
          if (ssrTopic != null) {
            _originalRank ??= ssrTopic.rank;
            _originalContent ??= ssrTopic.markdown;
          }
        }

        if (!contentChanged && _originalContent == null) {
          ToastService.showError('未能加载原帖内容，请重试后再保存');
          return;
        }

        updatedPost = await service.updatePost(
          postId: widget.topicDetail.id,
          raw: contentChanged ? newContent : _originalContent!,
          isTopic: true,
          title: titleChanged ? newTitle : (_originalTitle ?? newTitle),
          rank: _originalRank,
        );
      }

      if (!mounted) return;

      Navigator.of(context).pop(
        EditTopicResult(
          title: titleChanged ? newTitle : null,
          categoryId: categoryChanged ? _selectedCategory!.id : null,
          tags: tagsChanged ? _selectedTags : null,
          updatedFirstPost: updatedPost,
        ),
      );
    } on DioException catch (_) {
      // 网络错误已由 ErrorInterceptor 处理
    } catch (e, s) {
      AppErrorHandler.handleUnexpected(e, s);
    } finally {
      if (mounted) setState(() => _isSubmitting = false);
    }
  }

  bool _listEquals(List<String> a, List<String> b) {
    if (a.length != b.length) return false;
    final sortedA = List<String>.from(a)..sort();
    final sortedB = List<String>.from(b)..sort();
    for (int i = 0; i < sortedA.length; i++) {
      if (sortedA[i] != sortedB[i]) return false;
    }
    return true;
  }

  Widget? _buildMetaBar(
    List<Category> categories,
    bool canTagTopics,
    AsyncValue<List<String>> tagsAsync, {
    bool floating = false,
  }) {
    if (_isPrivateMessage) return null;
    return ComposerMetaBar(
      category: _selectedCategory,
      categories: categories,
      onCategorySelected: _onCategorySelected,
      showTags: canTagTopics,
      selectedTags: _selectedTags,
      allTags: tagsAsync.value ?? const [],
      onTagsChanged: (tags) => setState(() => _selectedTags = tags),
      enabled: _canEditMetadata && !_isSubmitting,
      floating: floating,
    );
  }

  Widget _buildComposerHeader(ThemeData theme, int minTitleLength) {
    final cs = theme.colorScheme;
    final remaining = _canEditMetadata ? (minTitleLength - _titleLength) : 0;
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
                enabled: _canEditMetadata,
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
                  color: _canEditMetadata ? null : cs.onSurfaceVariant,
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
                validator: _canEditMetadata
                    ? (value) {
                        if (value == null || value.trim().isEmpty) {
                          return context.l10n.createTopic_enterTitle;
                        }
                        if (value.trim().length < minTitleLength) {
                          return context.l10n.createTopic_minTitleLength(
                            minTitleLength,
                          );
                        }
                        return null;
                      }
                    : null,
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

  @override
  Widget build(BuildContext context) {
    final categoriesAsync = ref.watch(categoriesProvider);
    final categories = categoriesAsync.value ?? const <Category>[];
    final tagsAsync = ref.watch(tagsProvider);
    final canTagTopics = ref.watch(canTagTopicsProvider).value ?? false;
    final theme = Theme.of(context);

    final minTitleLength = _isPrivateMessage
        ? (ref.watch(minPmTitleLengthProvider).value ?? 2)
        : (ref.watch(minTopicTitleLengthProvider).value ?? 15);

    final desktop = PlatformUtils.isDesktop;
    final grid = ComposerPageGrid.of(context);
    final inlineProperties = desktop && grid.expanded;
    final isMac = defaultTargetPlatform == TargetPlatform.macOS;
    final metadata = _buildMetaBar(
      categories,
      canTagTopics,
      tagsAsync,
      floating: true,
    );

    final page = PopScope(
      canPop: !_showOverlayPanel,
      onPopInvokedWithResult: (bool didPop, dynamic result) {
        if (didPop) return;
        _editorKey.currentState?.closeEmojiPanel();
      },
      child: Scaffold(
        resizeToAvoidBottomInset: !_canEditContent,
        extendBodyBehindAppBar: true,
        appBar: ComposerAutoHideAppBar(
          child: AppBar(
            centerTitle: false,
            automaticallyImplyLeading: false,
            leading: grid.leading,
            leadingWidth: grid.leadingWidth,
            titleSpacing: grid.titleSpacing,
            title: Row(
              children: [
                Flexible(
                  child: ComposerBarTitle(
                    child: Text(
                      _isPrivateMessage
                          ? context.l10n.editTopic_editPm
                          : context.l10n.editTopic_editTopic,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                ),
                if (inlineProperties && metadata != null) ...[
                  const SizedBox(width: 20),
                  Flexible(
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 390),
                      child: TextFieldTapRegion(child: metadata),
                    ),
                  ),
                ],
              ],
            ),
            bottom: desktop && !inlineProperties && metadata != null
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
                        child: TextFieldTapRegion(child: metadata),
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
                submitLabel: context.l10n.common_save,
                submitIcon: Symbols.check_rounded,
                onSubmit: (_isSubmitting || _isLoadingContent) ? null : _submit,
                submitting: _isSubmitting,
                previewing: _showPreview,
                onTogglePreview:
                    !_isSubmitting && !_isLoadingContent && _canEditContent
                    ? _togglePreview
                    : null,
              ),
            ],
          ),
        ),
        body: Stack(
          children: [
            _isPrivateMessage
                ? _buildBody(
                    theme,
                    const [],
                    canTagTopics,
                    tagsAsync,
                    minTitleLength,
                    desktop: desktop,
                  )
                : categoriesAsync.when(
                    data: (cats) => _buildBody(
                      theme,
                      cats,
                      canTagTopics,
                      tagsAsync,
                      minTitleLength,
                      desktop: desktop,
                    ),
                    loading: () => const Center(child: LoadingSpinner()),
                    error: (err, stack) => ErrorView(
                      error: err,
                      stackTrace: stack,
                      onRetry: () => ref.invalidate(categoriesProvider),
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
          if (!_isSubmitting && !_isLoadingContent) _submit();
        },
      },
      child: ComposerChromeScope(
        controller: _chrome,
        topInset: _topChromeInset,
        child: page,
      ),
    );
  }

  Widget _buildBody(
    ThemeData theme,
    List<Category> categories,
    bool canTagTopics,
    AsyncValue<List<String>> tagsAsync,
    int minTitleLength, {
    required bool desktop,
  }) {
    if (_isLoadingContent) {
      return const Center(child: LoadingSpinner());
    }

    if (!_canEditContent) {
      return Form(
        key: _formKey,
        child: ListView(
          padding: EdgeInsets.only(
            bottom: MediaQuery.paddingOf(context).bottom + 32,
          ),
          children: [
            _buildComposerHeader(theme, minTitleLength),
            if (!desktop && !_isPrivateMessage)
              ComposerReadingPadding(
                vertical: const EdgeInsets.only(top: 12),
                child: _buildMetaBar(categories, canTagTopics, tagsAsync) ??
                    const SizedBox.shrink(),
              ),
            ComposerReadingPadding(
              vertical: const EdgeInsets.only(top: 20),
              child: MarkdownBody(data: _contentController.text),
            ),
          ],
        ),
      );
    }

    return ComposerPreviewPane(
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
                includeGroups: !_isPrivateMessage,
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
              if (!desktop && !_isPrivateMessage)
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    if (_selectedCategory != null && categories.isNotEmpty)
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
                  style: TextStyle(color: theme.colorScheme.onSurfaceVariant),
                )
              else
                MarkdownBody(data: _contentController.text),
            ],
          ),
        ),
      ),
    );
  }
}
