import 'package:app_icons/app_icons.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../l10n/s.dart';
import '../../models/topic.dart';
import '../../providers/preferences_provider.dart';
import '../../services/nodeseek/node_seek_client.dart';
import '../../services/toast_service.dart';
import '../../utils/dialog_utils.dart';
import '../../utils/screenshot_utils.dart';
import 'share_image_widget.dart';

/// 预设的分享图片主题
enum ShareImageTheme {
  classic(
    nameKey: 'share_themeClassic',
    bgColor: Color(0xFFF9F1E4),
    cardColor: Colors.white,
    isDark: false,
  ),
  light(
    nameKey: 'share_themeWhite',
    bgColor: Color(0xFFFFFFFF),
    cardColor: Color(0xFFF5F5F5),
    isDark: false,
  ),
  dark(
    nameKey: 'share_themeDark',
    bgColor: Color(0xFF1E1E1E),
    cardColor: Color(0xFF2D2D2D),
    isDark: true,
  ),
  black(
    nameKey: 'share_themeBlack',
    bgColor: Color(0xFF000000),
    cardColor: Color(0xFF1A1A1A),
    isDark: true,
  ),
  blue(
    nameKey: 'share_themeBlue',
    bgColor: Color(0xFFE8F4FC),
    cardColor: Colors.white,
    isDark: false,
  ),
  green(
    nameKey: 'share_themeGreen',
    bgColor: Color(0xFFE8F5E9),
    cardColor: Colors.white,
    isDark: false,
  );

  const ShareImageTheme({
    required this.nameKey,
    required this.bgColor,
    required this.cardColor,
    required this.isDark,
  });

  final String nameKey;

  String get name {
    final l10n = S.current;
    switch (nameKey) {
      case 'share_themeClassic':
        return l10n.share_themeClassic;
      case 'share_themeWhite':
        return l10n.share_themeWhite;
      case 'share_themeDark':
        return l10n.share_themeDark;
      case 'share_themeBlack':
        return l10n.share_themeBlack;
      case 'share_themeBlue':
        return l10n.share_themeBlue;
      case 'share_themeGreen':
        return l10n.share_themeGreen;
      default:
        return nameKey;
    }
  }

  final Color bgColor;
  final Color cardColor;
  final bool isDark;

  static ShareImageTheme fromIndex(int index) {
    if (index >= 0 && index < values.length) {
      return values[index];
    }
    return classic;
  }
}

/// 分享图片预览页（支持单帖快捷分享、OP 快捷分享与多楼层勾选合并长图）
class ShareImagePreview extends ConsumerStatefulWidget {
  final TopicDetail detail;
  final Post? post;
  final List<Post>? initialSelectedPosts;
  final bool startInMultiSelect;

  const ShareImagePreview({
    super.key,
    required this.detail,
    this.post,
    this.initialSelectedPosts,
    this.startInMultiSelect = false,
  });

  /// 单帖/首帖预览（保持向后兼容）
  static Future<void> show(
    BuildContext context,
    TopicDetail detail, {
    Post? post,
  }) {
    return showAppBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (context) => ShareImagePreview(detail: detail, post: post),
    );
  }

  /// 打开多选楼层合并分享长图 Sheet
  static Future<void> showMultiSelect(
    BuildContext context,
    TopicDetail detail, {
    List<Post>? initialSelectedPosts,
  }) {
    return showAppBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (context) => ShareImagePreview(
        detail: detail,
        initialSelectedPosts: initialSelectedPosts,
        startInMultiSelect: true,
      ),
    );
  }

  /// 直接预览指定的多个楼层
  static Future<void> showPosts(
    BuildContext context,
    TopicDetail detail, {
    required List<Post> posts,
  }) {
    final normalized = ShareImageLayoutHelper.normalizePosts(posts);
    return showAppBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (context) => ShareImagePreview(
        detail: detail,
        initialSelectedPosts: normalized,
        startInMultiSelect: normalized.length > 1,
      ),
    );
  }

  @override
  ConsumerState<ShareImagePreview> createState() => _ShareImagePreviewState();
}

class _ShareImagePreviewState extends ConsumerState<ShareImagePreview> {
  final GlobalKey _repaintBoundaryKey = GlobalKey();
  bool _isSaving = false;
  bool _isSharing = false;
  late ShareImageTheme _selectedTheme;

  late bool _multiMode;
  final Set<int> _selectedPostIds = {};
  bool _showFloorPicker = false;

  Post? _opPost;
  bool _isLoadingPost = false;
  String? _loadError;

  List<Post> get _availablePosts {
    final merged = <Post>[
      ...widget.detail.postStream.posts,
      ?widget.post,
      ?_opPost,
      ...?widget.initialSelectedPosts,
    ];
    return ShareImageLayoutHelper.normalizePosts(
      merged,
      maxCount: 1000,
    );
  }

  List<Post> get _activePosts {
    if (!_multiMode) {
      final single = widget.post ?? _opPost;
      return single != null ? [single] : const [];
    }
    final picked = _availablePosts.where((p) => _selectedPostIds.contains(p.id));
    return ShareImageLayoutHelper.normalizePosts(picked);
  }

  @override
  void initState() {
    super.initState();
    final savedIndex = ref.read(preferencesProvider).shareImageThemeIndex;
    _selectedTheme = ShareImageTheme.fromIndex(savedIndex);
    _multiMode = widget.startInMultiSelect;
    _showFloorPicker = widget.startInMultiSelect;

    _initPosts();
  }

  void _initPosts() {
    final initial = widget.initialSelectedPosts;
    if (initial != null && initial.isNotEmpty) {
      final capped = ShareImageLayoutHelper.normalizePosts(initial);
      _selectedPostIds.addAll(capped.map((p) => p.id));
    }

    if (widget.post != null) {
      _opPost = widget.post;
      if (_selectedPostIds.isEmpty) {
        _selectedPostIds.add(widget.post!.id);
      }
      return;
    }

    final mainPost = ShareImageLayoutHelper.pickOpPost(widget.detail);
    if (mainPost != null) {
      _opPost = mainPost;
      if (_selectedPostIds.isEmpty) {
        _selectedPostIds.add(mainPost.id);
      }
      return;
    }

    _fetchMainPost();
  }

  Future<void> _fetchMainPost() async {
    if (_isLoadingPost) return;
    setState(() {
      _isLoadingPost = true;
      _loadError = null;
    });

    try {
      final service = NodeSeekClient();
      final mainPostId = widget.detail.postStream.stream.firstOrNull;
      Post? mainPost;

      if (mainPostId != null && mainPostId < 0) {
        // NodeSeek 合成 ID：直接按 1 楼拉取首帖
        final stream = await service.getPostsByNumber(
          widget.detail.id,
          postNumber: 1,
          asc: true,
        );
        mainPost =
            stream.posts.where((p) => p.postNumber == 1).firstOrNull ??
            stream.posts.firstOrNull;
      } else if (mainPostId != null) {
        final postStream = await service.getPosts(widget.detail.id, [mainPostId]);
        mainPost = postStream.posts.firstOrNull;
      } else {
        throw Exception(S.current.share_cannotGetPostId);
      }

      if (mainPost != null && mounted) {
        setState(() {
          _opPost = mainPost;
          if (_selectedPostIds.isEmpty) {
            _selectedPostIds.add(mainPost!.id);
          }
          _isLoadingPost = false;
        });
      } else {
        throw Exception(S.current.share_getPostFailed);
      }
    } catch (e) {
      debugPrint('[ShareImagePreview] fetchMainPost error: $e');
      if (mounted) {
        setState(() {
          _loadError = S.current.common_loadFailedRetry;
          _isLoadingPost = false;
        });
      }
    }
  }

  void _selectTheme(ShareImageTheme theme) {
    setState(() => _selectedTheme = theme);
    ref.read(preferencesProvider.notifier).setShareImageThemeIndex(theme.index);
  }

  void _switchMode(bool multi) {
    setState(() {
      _multiMode = multi;
      if (multi && _selectedPostIds.isEmpty && _opPost != null) {
        _selectedPostIds.add(_opPost!.id);
      }
      _showFloorPicker = multi;
    });
  }

  void _togglePost(Post post) {
    setState(() {
      if (_selectedPostIds.contains(post.id)) {
        _selectedPostIds.remove(post.id);
      } else if (_selectedPostIds.length >=
          ShareImageLayoutHelper.maxSelectedPosts) {
        ToastService.showInfo(
          S.current.topicReader_shareMaxSelectionHint(
            ShareImageLayoutHelper.maxSelectedPosts,
          ),
        );
      } else {
        _selectedPostIds.add(post.id);
      }
    });
  }

  void _selectAllLoaded() {
    setState(() {
      final capped = ShareImageLayoutHelper.normalizePosts(_availablePosts);
      _selectedPostIds
        ..clear()
        ..addAll(capped.map((p) => p.id));
    });
  }

  void _selectOpOnly() {
    final op = ShareImageLayoutHelper.pickOpPost(widget.detail) ?? _opPost;
    setState(() {
      _selectedPostIds.clear();
      if (op != null) _selectedPostIds.add(op.id);
    });
  }

  void _clearSelection() {
    setState(() => _selectedPostIds.clear());
  }

  ThemeData _buildThemeData(ThemeData currentTheme) {
    final brightness = _selectedTheme.isDark
        ? Brightness.dark
        : Brightness.light;
    return ThemeData(
      useMaterial3: true,
      brightness: brightness,
      colorScheme: ColorScheme.fromSeed(
        seedColor: currentTheme.colorScheme.primary,
        brightness: brightness,
      ),
    );
  }

  Future<Uint8List?> _captureImage() async {
    if (_multiMode && _showFloorPicker && mounted) {
      // Offstage 状态下 RepaintBoundary 不参与绘制，先切回预览态再截图
      setState(() => _showFloorPicker = false);
      await WidgetsBinding.instance.endOfFrame;
    }
    await WidgetsBinding.instance.endOfFrame;
    await Future.delayed(const Duration(milliseconds: 60));
    return ScreenshotUtils.captureWidget(_repaintBoundaryKey);
  }

  Future<void> _saveImage() async {
    if (_isSaving || _activePosts.isEmpty) return;
    setState(() => _isSaving = true);

    try {
      final bytes = await _captureImage();
      if (bytes == null) {
        throw Exception(S.current.share_screenshotFailed);
      }
      final success = await ScreenshotUtils.saveToGallery(bytes);
      if (mounted) {
        if (success) {
          ToastService.showSuccess(S.current.share_imageSaved);
        } else {
          ToastService.showError(S.current.share_savePermissionDenied);
        }
      }
    } catch (e) {
      debugPrint('[ShareImagePreview] saveImage error: $e');
      if (mounted) {
        ToastService.showError(S.current.share_saveFailed);
      }
    } finally {
      if (mounted) setState(() => _isSaving = false);
    }
  }

  Future<void> _shareImage() async {
    if (_isSharing || _activePosts.isEmpty) return;
    setState(() => _isSharing = true);

    try {
      final bytes = await _captureImage();
      if (bytes == null) {
        throw Exception(S.current.share_screenshotFailed);
      }
      await ScreenshotUtils.shareImage(bytes);
    } catch (e) {
      debugPrint('[ShareImagePreview] shareImage error: $e');
      if (mounted) {
        ToastService.showError(S.current.common_shareFailed);
      }
    } finally {
      if (mounted) setState(() => _isSharing = false);
    }
  }

  Widget _buildModeSwitcher(ThemeData theme) {
    final activeCount = _selectedPostIds.length;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16),
      child: Row(
        children: [
          ChoiceChip(
            label: Text(context.l10n.topicReader_shareModeOpOnly),
            selected: !_multiMode,
            onSelected: (_) => _switchMode(false),
          ),
          const SizedBox(width: 8),
          ChoiceChip(
            label: Text(
              _multiMode
                  ? context.l10n.topicReader_shareSelectedCount(activeCount)
                  : context.l10n.topicReader_shareModeMulti,
            ),
            selected: _multiMode,
            onSelected: (_) => _switchMode(true),
          ),
          const Spacer(),
          if (_multiMode)
            TextButton.icon(
              onPressed: () =>
                  setState(() => _showFloorPicker = !_showFloorPicker),
              icon: Icon(
                _showFloorPicker
                    ? Symbols.visibility_rounded
                    : Symbols.checklist_rounded,
                size: 16,
              ),
              label: Text(
                _showFloorPicker
                    ? context.l10n.share_shareImageTitle
                    : context.l10n.topicReader_shareAddMoreFloors,
              ),
              style: TextButton.styleFrom(
                visualDensity: VisualDensity.compact,
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildFloorPicker(ThemeData theme) {
    final available = _availablePosts;
    final opUser = widget.detail.createdBy?.username;
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 4),
          child: Row(
            children: [
              TextButton(
                onPressed: _selectAllLoaded,
                style: TextButton.styleFrom(
                  visualDensity: VisualDensity.compact,
                  padding: const EdgeInsets.symmetric(horizontal: 8),
                ),
                child: Text(context.l10n.topicReader_shareSelectAll),
              ),
              TextButton(
                onPressed: _selectOpOnly,
                style: TextButton.styleFrom(
                  visualDensity: VisualDensity.compact,
                  padding: const EdgeInsets.symmetric(horizontal: 8),
                ),
                child: Text(context.l10n.topicReader_shareSelectOpOnly),
              ),
              TextButton(
                onPressed: _clearSelection,
                style: TextButton.styleFrom(
                  visualDensity: VisualDensity.compact,
                  padding: const EdgeInsets.symmetric(horizontal: 8),
                ),
                child: Text(context.l10n.topicReader_shareClearSelection),
              ),
              const Spacer(),
              Text(
                '${_selectedPostIds.length}/${ShareImageLayoutHelper.maxSelectedPosts}',
                style: theme.textTheme.labelSmall?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
            ],
          ),
        ),
        if (_selectedPostIds.length >
            ShareImageLayoutHelper.heavySelectionThreshold)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 6),
            child: Container(
              width: double.infinity,
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
              decoration: BoxDecoration(
                color: theme.colorScheme.tertiaryContainer.withValues(
                  alpha: 0.55,
                ),
                borderRadius: BorderRadius.circular(8),
              ),
              child: Text(
                context.l10n.topicReader_shareHeavyHint,
                style: theme.textTheme.labelSmall?.copyWith(
                  color: theme.colorScheme.onTertiaryContainer,
                ),
              ),
            ),
          ),
        const Divider(height: 1),
        Expanded(
          child: available.isEmpty
              ? Center(child: Text(context.l10n.common_noContent))
              : ListView.separated(
                  padding: const EdgeInsets.symmetric(vertical: 4),
                  itemCount: available.length,
                  separatorBuilder: (_, _) => const Divider(height: 1),
                  itemBuilder: (context, index) {
                    final post = available[index];
                    final selected = _selectedPostIds.contains(post.id);
                    final isOp =
                        post.postNumber == 1 ||
                        (opUser != null && post.username == opUser);
                    final snippet = ShareImageLayoutHelper.extractPlainPreview(
                      post.cooked,
                    );
                    return CheckboxListTile(
                      value: selected,
                      onChanged: (_) => _togglePost(post),
                      controlAffinity: ListTileControlAffinity.leading,
                      dense: true,
                      title: Row(
                        children: [
                          Text(
                            '#${post.postNumber}',
                            style: theme.textTheme.labelMedium?.copyWith(
                              fontWeight: FontWeight.w700,
                              color: theme.colorScheme.primary,
                              fontFeatures: const [FontFeature.tabularFigures()],
                            ),
                          ),
                          const SizedBox(width: 8),
                          Flexible(
                            child: Text(
                              '@${post.username}',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: theme.textTheme.bodySmall?.copyWith(
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ),
                          if (isOp) ...[
                            const SizedBox(width: 6),
                            Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 5,
                                vertical: 1,
                              ),
                              decoration: BoxDecoration(
                                color: theme.colorScheme.primaryContainer,
                                borderRadius: BorderRadius.circular(4),
                              ),
                              child: Text(
                                context.l10n.topicReader_shareOwnerBadge,
                                style: theme.textTheme.labelSmall?.copyWith(
                                  fontSize: 9.5,
                                  color: theme.colorScheme.onPrimaryContainer,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                            ),
                          ],
                        ],
                      ),
                      subtitle: Text(
                        snippet.isNotEmpty ? snippet : '…',
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: theme.colorScheme.onSurfaceVariant,
                        ),
                      ),
                    );
                  },
                ),
        ),
      ],
    );
  }

  Widget _buildPreviewContent(ThemeData theme) {
    if (_isLoadingPost) {
      return Center(
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            const CircularProgressIndicator(),
            const SizedBox(height: 16),
            Text(S.current.share_loadingPost),
          ],
        ),
      );
    }

    if (_loadError != null) {
      return Center(
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(Symbols.error_rounded, size: 48, color: theme.colorScheme.error),
            const SizedBox(height: 16),
            Text(_loadError!),
            const SizedBox(height: 16),
            FilledButton.icon(
              onPressed: _fetchMainPost,
              icon: const Icon(Symbols.refresh_rounded),
              label: Text(S.current.common_retry),
            ),
          ],
        ),
      );
    }

    final activePosts = _activePosts;
    if (activePosts.isEmpty) {
      return Center(
        child: Text(
          context.l10n.topicReader_shareNoPostSelected,
          style: theme.textTheme.bodyMedium?.copyWith(
            color: theme.colorScheme.onSurfaceVariant,
          ),
        ),
      );
    }

    return SingleChildScrollView(
      padding: const EdgeInsets.all(16),
      child: Center(
        child: Container(
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(12),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withValues(alpha: 0.1),
                blurRadius: 20,
                offset: const Offset(0, 4),
              ),
            ],
          ),
          clipBehavior: Clip.antiAlias,
          child: Theme(
            data: _buildThemeData(theme),
            child: ShareImageWidget(
              detail: widget.detail,
              posts: _multiMode ? activePosts : null,
              post: _multiMode ? null : activePosts.first,
              repaintBoundaryKey: _repaintBoundaryKey,
              shareTheme: _selectedTheme,
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final screenHeight = MediaQuery.of(context).size.height;
    final bottomPadding = MediaQuery.of(context).padding.bottom;
    final hasActivePosts = _activePosts.isNotEmpty;

    return Container(
      height: screenHeight * 0.88,
      decoration: BoxDecoration(
        color: theme.colorScheme.surface,
        borderRadius: const BorderRadius.vertical(top: Radius.circular(16)),
      ),
      child: Column(
        children: [
          // 顶部拖动条
          Container(
            margin: const EdgeInsets.symmetric(vertical: 10),
            width: 40,
            height: 4,
            decoration: BoxDecoration(
              color: theme.colorScheme.onSurfaceVariant.withValues(alpha: 0.3),
              borderRadius: BorderRadius.circular(2),
            ),
          ),
          // 标题栏
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12),
            child: Row(
              children: [
                IconButton(
                  onPressed: () => Navigator.pop(context),
                  icon: const Icon(Symbols.close_rounded),
                ),
                Expanded(
                  child: Text(
                    context.l10n.share_shareImageTitle,
                    style: const TextStyle(
                      fontSize: 18,
                      fontWeight: FontWeight.w600,
                    ),
                    textAlign: TextAlign.center,
                  ),
                ),
                const SizedBox(width: 48),
              ],
            ),
          ),
          const SizedBox(height: 4),
          // 单帖 OP / 多选楼层 切换
          _buildModeSwitcher(theme),
          const SizedBox(height: 6),
          // 图片预览或楼层选择器（预览区始终保活挂载 Offstage，确保保存/分享时 key 可截取）
          Expanded(
            child: Stack(
              children: [
                Offstage(
                  offstage: _multiMode && _showFloorPicker,
                  child: _buildPreviewContent(theme),
                ),
                if (_multiMode && _showFloorPicker) _buildFloorPicker(theme),
              ],
            ),
          ),
          // 主题色卡选择
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
            decoration: BoxDecoration(
              color: theme.colorScheme.surfaceContainerHighest.withValues(
                alpha: 0.5,
              ),
            ),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceEvenly,
              children: ShareImageTheme.values.map((t) {
                final isSelected = t == _selectedTheme;
                return GestureDetector(
                  onTap: () => _selectTheme(t),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Container(
                        width: 34,
                        height: 34,
                        decoration: BoxDecoration(
                          color: t.bgColor,
                          shape: BoxShape.circle,
                          border: Border.all(
                            color: isSelected
                                ? theme.colorScheme.primary
                                : theme.colorScheme.outline.withValues(
                                    alpha: 0.3,
                                  ),
                            width: isSelected ? 2.5 : 1,
                          ),
                          boxShadow: isSelected
                              ? [
                                  BoxShadow(
                                    color: theme.colorScheme.primary.withValues(
                                      alpha: 0.3,
                                    ),
                                    blurRadius: 8,
                                  ),
                                ]
                              : null,
                        ),
                        child: isSelected
                            ? Icon(
                                Symbols.check_rounded,
                                size: 17,
                                color: t.isDark ? Colors.white : Colors.black87,
                              )
                            : null,
                      ),
                      const SizedBox(height: 4),
                      Text(
                        t.name,
                        style: TextStyle(
                          fontSize: 10,
                          color: isSelected
                              ? theme.colorScheme.primary
                              : theme.colorScheme.onSurfaceVariant,
                          fontWeight: isSelected
                              ? FontWeight.w600
                              : FontWeight.normal,
                        ),
                      ),
                    ],
                  ),
                );
              }).toList(),
            ),
          ),
          // 底部操作按钮
          Container(
            padding: EdgeInsets.only(
              left: 16,
              right: 16,
              top: 12,
              bottom: 12 + bottomPadding,
            ),
            decoration: BoxDecoration(
              color: theme.colorScheme.surface,
              border: Border(
                top: BorderSide(
                  color: theme.colorScheme.outlineVariant.withValues(
                    alpha: 0.3,
                  ),
                ),
              ),
            ),
            child: Row(
              children: [
                Expanded(
                  child: OutlinedButton.icon(
                    onPressed: (_isSaving || !hasActivePosts)
                        ? null
                        : _saveImage,
                    icon: _isSaving
                        ? const SizedBox(
                            width: 18,
                            height: 18,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : const Icon(Symbols.save_alt_rounded),
                    label: Text(context.l10n.share_saveToGallery),
                    style: OutlinedButton.styleFrom(
                      padding: const EdgeInsets.symmetric(vertical: 12),
                    ),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: FilledButton.icon(
                    onPressed: (_isSharing || !hasActivePosts)
                        ? null
                        : _shareImage,
                    icon: _isSharing
                        ? const SizedBox(
                            width: 18,
                            height: 18,
                            child: CircularProgressIndicator(
                              strokeWidth: 2,
                              color: Colors.white,
                            ),
                          )
                        : const Icon(Symbols.share_rounded),
                    label: Text(context.l10n.common_share),
                    style: FilledButton.styleFrom(
                      padding: const EdgeInsets.symmetric(vertical: 12),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
