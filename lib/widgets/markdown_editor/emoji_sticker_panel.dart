import 'package:app_icons/app_icons.dart';
import 'dart:async';
import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../l10n/s.dart';
import '../../models/emoji.dart';
import '../../models/sticker.dart';
import '../../providers/emoji_provider.dart';
import '../../providers/sticker_provider.dart';
import '../../services/app_cache_manager.dart';
import '../../services/toast_service.dart';
import '../../utils/dialog_utils.dart';
import '../common/cached_image.dart';
import 'emoji_picker.dart';
import 'sticker_picker.dart';

/// 悬浮 Tab 的高度（含上下内边距），用于给内容区预留底部空间
const double floatingTabHeight = 48;

/// 表情/表情包面板容器
///
/// 改进项：
/// - 缓存 `_pages` 页面实例，避免滚动显隐悬浮 Tab 时重建整棵选择器子树造成掉帧
/// - 顶部内置搜索头（支持表情名/别名/分组及最近/收藏贴图实时搜索 + `initialSearch`）
/// - 移动端悬浮退格键（支持长按连删）
/// - 贴图收藏列表与长按操作菜单（收藏/取消收藏、复制 Markdown、从最近移除）
/// - 桌面端 `compact` 紧凑悬浮模式
class EmojiStickerPanel extends ConsumerStatefulWidget {
  /// 选中内置表情的回调
  final ValueChanged<Emoji> onEmojiSelected;

  /// 选中表情包的回调，参数为 Markdown 图片文本
  final ValueChanged<String> onStickerSelected;

  /// 可选：移动端悬浮退格键回调
  final VoidCallback? onBackspace;

  /// 桌面端紧凑悬浮模式
  final bool compact;

  /// 初始搜索关键词
  final String? initialSearch;

  /// 初始 Tab（0: 表情, 1: 贴图）
  final int initialTabIndex;

  const EmojiStickerPanel({
    super.key,
    required this.onEmojiSelected,
    required this.onStickerSelected,
    this.onBackspace,
    this.compact = false,
    this.initialSearch,
    this.initialTabIndex = 0,
  });

  @override
  ConsumerState<EmojiStickerPanel> createState() => _EmojiStickerPanelState();
}

class _EmojiStickerPanelState extends ConsumerState<EmojiStickerPanel> {
  static const String _favoritesPrefsKey = 'fluxseek_favorite_stickers_v1';
  static const String _recentStickersPrefsKey = 'sticker_recent_items';

  late final PageController _pageController;
  late final TextEditingController _searchController;
  int _currentPage = 0;
  String _searchQuery = '';
  bool _tabVisible = true;
  double _scrollDelta = 0;
  Timer? _backspaceTimer;

  // 页面实例缓存，防止滚动显隐 Tab 引起 PageView 子树重建掉帧
  List<Widget>? _cachedPages;
  double? _cachedBottomPadding;

  // 收藏与本地移除的最近项
  List<StickerItem> _favorites = const [];
  final Set<String> _hiddenRecentIds = <String>{};

  @override
  void initState() {
    super.initState();
    _currentPage = widget.initialTabIndex.clamp(0, 1);
    _searchQuery = widget.initialSearch?.trim() ?? '';
    _pageController = PageController(initialPage: _currentPage);
    _searchController = TextEditingController(text: _searchQuery);
    unawaited(_loadFavorites());
  }

  @override
  void didUpdateWidget(covariant EmojiStickerPanel oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.onEmojiSelected != widget.onEmojiSelected ||
        oldWidget.onStickerSelected != widget.onStickerSelected) {
      _cachedPages = null;
    }
  }

  @override
  void dispose() {
    _backspaceTimer?.cancel();
    _pageController.dispose();
    _searchController.dispose();
    super.dispose();
  }

  List<Widget> _getOrBuildPages(double totalBottomPadding) {
    if (_cachedPages != null && _cachedBottomPadding == totalBottomPadding) {
      return _cachedPages!;
    }
    _cachedBottomPadding = totalBottomPadding;
    _cachedPages = <Widget>[
      EmojiPicker(
        onEmojiSelected: widget.onEmojiSelected,
        bottomPadding: totalBottomPadding,
      ),
      StickerPicker(
        onStickerSelected: widget.onStickerSelected,
        bottomPadding: totalBottomPadding,
      ),
    ];
    return _cachedPages!;
  }

  Future<void> _loadFavorites() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_favoritesPrefsKey);
      if (raw == null || raw.isEmpty) return;
      final list = jsonDecode(raw) as List<dynamic>;
      final items = list
          .whereType<Map<String, dynamic>>()
          .map(StickerItem.fromJson)
          .toList();
      if (mounted) setState(() => _favorites = items);
    } catch (_) {}
  }

  Future<void> _saveFavorites(List<StickerItem> items) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(
        _favoritesPrefsKey,
        jsonEncode(items.map((e) => e.toJson()).toList()),
      );
    } catch (_) {}
  }

  bool _isFavorite(StickerItem item) =>
      _favorites.any((f) => f.id == item.id || f.url == item.url);

  Future<void> _toggleFavorite(StickerItem item) async {
    final next = List<StickerItem>.from(_favorites);
    final existed = _isFavorite(item);
    if (existed) {
      next.removeWhere((f) => f.id == item.id || f.url == item.url);
    } else {
      next.insert(0, item);
    }
    setState(() => _favorites = next);
    await _saveFavorites(next);
    ToastService.showSuccess(
      existed
          ? S.current.readerEditorUx_pickerUnfavorited
          : S.current.readerEditorUx_pickerFavorited,
    );
  }

  Future<void> _removeRecentSticker(StickerItem item) async {
    setState(() => _hiddenRecentIds.add(item.id));
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_recentStickersPrefsKey);
      if (raw != null && raw.isNotEmpty) {
        final decoded = jsonDecode(raw) as List<dynamic>;
        final filtered = decoded
            .whereType<Map<String, dynamic>>()
            .where((m) => m['id'] != item.id && m['url'] != item.url)
            .toList();
        await prefs.setString(_recentStickersPrefsKey, jsonEncode(filtered));
      }
      ref.invalidate(recentStickersProvider);
    } catch (_) {}
  }

  void _showStickerMenu(StickerItem item, {required bool isRecent}) {
    final favorited = _isFavorite(item);
    HapticFeedback.mediumImpact();
    showAppBottomSheet<void>(
      context: context,
      useSafeArea: true,
      builder: (ctx) {
        final l10n = ctx.l10n;
        return SafeArea(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              ListTile(
                leading: Icon(
                  Symbols.star_rounded,
                  fill: favorited ? 1 : 0,
                ),
                title: Text(
                  favorited
                      ? l10n.readerEditorUx_pickerRemoveFavorite
                      : l10n.readerEditorUx_pickerAddFavorite,
                ),
                onTap: () {
                  Navigator.pop(ctx);
                  unawaited(_toggleFavorite(item));
                },
              ),
              ListTile(
                leading: const Icon(Symbols.content_copy_rounded),
                title: Text(l10n.readerEditorUx_pickerCopyMarkdown),
                onTap: () {
                  Navigator.pop(ctx);
                  Clipboard.setData(ClipboardData(text: item.toMarkdown()));
                  ToastService.showSuccess(
                    S.current.readerEditorUx_pickerCopiedMarkdown,
                  );
                },
              ),
              if (isRecent)
                ListTile(
                  leading: Icon(
                    Symbols.remove_circle_rounded,
                    color: Theme.of(ctx).colorScheme.error,
                  ),
                  title: Text(
                    l10n.readerEditorUx_pickerRemoveRecent,
                    style: TextStyle(
                      color: Theme.of(ctx).colorScheme.error,
                    ),
                  ),
                  onTap: () {
                    Navigator.pop(ctx);
                    unawaited(_removeRecentSticker(item));
                  },
                ),
            ],
          ),
        );
      },
    );
  }

  void _onScrollUpdate(ScrollUpdateNotification notification) {
    if (notification.metrics.axis != Axis.vertical) return;
    final delta = notification.scrollDelta ?? 0;
    if (delta == 0) return;

    if ((_scrollDelta > 0 && delta < 0) || (_scrollDelta < 0 && delta > 0)) {
      _scrollDelta = 0;
    }
    _scrollDelta += delta;

    if (_scrollDelta > 80 && _tabVisible) {
      setState(() => _tabVisible = false);
      _scrollDelta = 0;
    } else if (_scrollDelta < -40 && !_tabVisible) {
      setState(() => _tabVisible = true);
      _scrollDelta = 0;
    }
  }

  void _startBackspaceRepeat() {
    widget.onBackspace?.call();
    _backspaceTimer?.cancel();
    _backspaceTimer = Timer.periodic(
      const Duration(milliseconds: 90),
      (_) => widget.onBackspace?.call(),
    );
  }

  void _stopBackspaceRepeat() {
    _backspaceTimer?.cancel();
    _backspaceTimer = null;
  }

  @override
  Widget build(BuildContext context) {
    final safeBottom = MediaQuery.viewPaddingOf(context).bottom;
    final tabHeight = widget.compact ? 40.0 : floatingTabHeight;
    final totalBottomPadding = tabHeight + safeBottom;
    final pages = _getOrBuildPages(totalBottomPadding);
    final showSearchResults = _searchQuery.isNotEmpty;

    return Column(
      children: [
        _buildSearchHeader(context),
        Expanded(
          child: Stack(
            children: [
              if (showSearchResults)
                _buildSearchResults(context, totalBottomPadding)
              else
                NotificationListener<ScrollUpdateNotification>(
                  onNotification: (notification) {
                    _onScrollUpdate(notification);
                    return false;
                  },
                  child: PageView(
                    controller: _pageController,
                    onPageChanged: (index) {
                      setState(() {
                        _currentPage = index;
                        _tabVisible = true;
                        _scrollDelta = 0;
                      });
                    },
                    children: pages,
                  ),
                ),

              // 悬浮切换 Tab（搜索态隐藏避免遮挡结果）
              if (!showSearchResults)
                Positioned(
                  left: 0,
                  right: 0,
                  bottom: safeBottom + (widget.compact ? 4 : 6),
                  child: Center(
                    child: AnimatedSlide(
                      offset: _tabVisible ? Offset.zero : const Offset(0, 2),
                      duration: const Duration(milliseconds: 200),
                      curve: Curves.easeInOut,
                      child: _buildFloatingTab(context),
                    ),
                  ),
                ),

              // 移动端悬浮退格键（支持长按连删）
              if (widget.onBackspace != null && !widget.compact)
                Positioned(
                  right: 12,
                  bottom: safeBottom + 6,
                  child: _buildBackspaceButton(context),
                ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildSearchHeader(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    return Padding(
      padding: EdgeInsets.fromLTRB(
        widget.compact ? 8 : 12,
        widget.compact ? 4 : 8,
        widget.compact ? 8 : 12,
        4,
      ),
      child: SizedBox(
        height: widget.compact ? 32 : 36,
        child: TextField(
          controller: _searchController,
          onChanged: (value) => setState(() => _searchQuery = value.trim()),
          style: theme.textTheme.bodySmall,
          decoration: InputDecoration(
            hintText: context.l10n.readerEditorUx_pickerSearchHint,
            prefixIcon: const Icon(Symbols.search_rounded, size: 17),
            suffixIcon: _searchQuery.isNotEmpty
                ? IconButton(
                    icon: const Icon(Symbols.close_rounded, size: 15),
                    padding: EdgeInsets.zero,
                    onPressed: () {
                      _searchController.clear();
                      setState(() => _searchQuery = '');
                    },
                  )
                : null,
            filled: true,
            fillColor: cs.surfaceContainerHighest.withValues(alpha: 0.65),
            contentPadding: const EdgeInsets.symmetric(horizontal: 10),
            border: OutlineInputBorder(
              borderRadius: BorderRadius.circular(18),
              borderSide: BorderSide.none,
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildSearchResults(BuildContext context, double bottomPadding) {
    final query = _searchQuery.toLowerCase();
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final emojiGroupsAsync = ref.watch(emojiGroupsProvider);
    final recentStickers = ref
        .watch(recentStickersProvider)
        .where((s) => !_hiddenRecentIds.contains(s.id))
        .toList();

    final matchedEmojis = <Emoji>[];
    final emojiGroups = emojiGroupsAsync.value;
    if (emojiGroups != null) {
      for (final entry in emojiGroups.entries) {
        final groupMatches = entry.key.toLowerCase().contains(query);
        for (final emoji in entry.value) {
          if (groupMatches ||
              emoji.name.toLowerCase().contains(query) ||
              emoji.searchAliases.any((a) => a.toLowerCase().contains(query))) {
            matchedEmojis.add(emoji);
          }
        }
      }
    }

    final seenUrls = <String>{};
    final matchedStickers = <({StickerItem item, bool isRecent})>[];
    for (final s in _favorites) {
      if (s.name.toLowerCase().contains(query) ||
          s.groupId.toLowerCase().contains(query)) {
        if (seenUrls.add(s.url)) {
          matchedStickers.add((item: s, isRecent: false));
        }
      }
    }
    for (final s in recentStickers) {
      if (s.name.toLowerCase().contains(query) ||
          s.groupId.toLowerCase().contains(query)) {
        if (seenUrls.add(s.url)) {
          matchedStickers.add((item: s, isRecent: true));
        }
      }
    }

    if (matchedEmojis.isEmpty && matchedStickers.isEmpty) {
      return Center(
        child: Text(
          context.l10n.readerEditorUx_pickerNoResults,
          style: theme.textTheme.bodySmall?.copyWith(
            color: cs.onSurfaceVariant,
          ),
        ),
      );
    }

    return ListView(
      padding: EdgeInsets.fromLTRB(12, 6, 12, bottomPadding + 12),
      children: [
        if (matchedEmojis.isNotEmpty) ...[
          Text(
            S.current.emoji_tab,
            style: theme.textTheme.labelSmall?.copyWith(
              color: cs.onSurfaceVariant,
              fontWeight: FontWeight.w700,
            ),
          ),
          const SizedBox(height: 6),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final emoji in matchedEmojis.take(60))
                Tooltip(
                  message: ':${emoji.name}:',
                  child: InkWell(
                    borderRadius: BorderRadius.circular(8),
                    onTap: () => widget.onEmojiSelected(emoji),
                    child: Padding(
                      padding: const EdgeInsets.all(4),
                      child: CachedImage(
                        url: emoji.url,
                        width: 30,
                        height: 30,
                        cacheManager: EmojiCacheManager(),
                      ),
                    ),
                  ),
                ),
            ],
          ),
          const SizedBox(height: 12),
        ],
        if (matchedStickers.isNotEmpty) ...[
          Text(
            '${S.current.sticker_tab} / ${context.l10n.readerEditorUx_pickerFavorites}',
            style: theme.textTheme.labelSmall?.copyWith(
              color: cs.onSurfaceVariant,
              fontWeight: FontWeight.w700,
            ),
          ),
          const SizedBox(height: 6),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final entry in matchedStickers.take(40))
                GestureDetector(
                  onTap: () =>
                      widget.onStickerSelected(entry.item.toMarkdown()),
                  onLongPress: () => _showStickerMenu(
                    entry.item,
                    isRecent: entry.isRecent,
                  ),
                  child: Tooltip(
                    message: entry.item.name,
                    child: Stack(
                      children: [
                        ClipRRect(
                          borderRadius: BorderRadius.circular(10),
                          child: CachedImage(
                            url: entry.item.url,
                            width: 56,
                            height: 56,
                            fit: BoxFit.contain,
                            cacheManager: StickerCacheManager(),
                          ),
                        ),
                        if (_isFavorite(entry.item))
                          Positioned(
                            top: 2,
                            right: 2,
                            child: Icon(
                              Symbols.star_rounded,
                              fill: 1,
                              size: 13,
                              color: cs.primary,
                            ),
                          ),
                      ],
                    ),
                  ),
                ),
            ],
          ),
        ],
      ],
    );
  }

  Widget _buildBackspaceButton(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Tooltip(
      message: context.l10n.readerEditorUx_pickerBackspace,
      child: GestureDetector(
        onLongPressStart: (_) => _startBackspaceRepeat(),
        onLongPressEnd: (_) => _stopBackspaceRepeat(),
        onLongPressCancel: _stopBackspaceRepeat,
        child: Material(
          color: cs.surface.withValues(alpha: 0.95),
          elevation: 3,
          shadowColor: Colors.black26,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(20),
            side: BorderSide(
              color: cs.outlineVariant.withValues(alpha: 0.45),
              width: 0.75,
            ),
          ),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: () {
              HapticFeedback.selectionClick();
              widget.onBackspace?.call();
            },
            child: SizedBox(
              width: 44,
              height: 40,
              child: Icon(
                Symbols.backspace_rounded,
                size: 19,
                color: cs.onSurfaceVariant,
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildFloatingTab(BuildContext context) {
    final theme = Theme.of(context);
    final buttonWidth = widget.compact ? 74.0 : 90.0;
    const gap = 4.0;

    return Container(
      padding: EdgeInsets.all(widget.compact ? 3 : 4),
      decoration: BoxDecoration(
        color: theme.colorScheme.surface.withValues(alpha: 0.95),
        borderRadius: BorderRadius.circular(24),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.1),
            blurRadius: 8,
            offset: const Offset(0, 2),
          ),
        ],
      ),
      child: AnimatedBuilder(
        animation: _pageController,
        builder: (context, _) {
          final page = _pageController.hasClients
              ? (_pageController.page ?? _currentPage.toDouble())
              : _currentPage.toDouble();

          return SizedBox(
            height: widget.compact ? 30 : 34,
            child: Stack(
              children: [
                Positioned(
                  left: page * (buttonWidth + gap),
                  top: 0,
                  bottom: 0,
                  width: buttonWidth,
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      color: theme.colorScheme.primaryContainer.withValues(
                        alpha: 0.7,
                      ),
                      borderRadius: BorderRadius.circular(20),
                    ),
                  ),
                ),
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    _buildTabLabel(
                      theme: theme,
                      icon: _currentPage == 0
                          ? Symbols.emoji_emotions_rounded
                          : Symbols.emoji_emotions_rounded,
                      label: S.current.emoji_tab,
                      selected: _currentPage == 0,
                      width: buttonWidth,
                      onTap: () => _pageController.animateToPage(
                        0,
                        duration: const Duration(milliseconds: 300),
                        curve: Curves.easeInOut,
                      ),
                    ),
                    const SizedBox(width: gap),
                    _buildTabLabel(
                      theme: theme,
                      icon: _currentPage == 1
                          ? Symbols.sticky_note_2_rounded
                          : Symbols.sticky_note_2_rounded,
                      label: S.current.sticker_tab,
                      selected: _currentPage == 1,
                      width: buttonWidth,
                      onTap: () => _pageController.animateToPage(
                        1,
                        duration: const Duration(milliseconds: 300),
                        curve: Curves.easeInOut,
                      ),
                    ),
                  ],
                ),
              ],
            ),
          );
        },
      ),
    );
  }

  Widget _buildTabLabel({
    required ThemeData theme,
    required IconData icon,
    required String label,
    required bool selected,
    required double width,
    required VoidCallback onTap,
  }) {
    return GestureDetector(
      onTap: onTap,
      behavior: HitTestBehavior.opaque,
      child: SizedBox(
        width: width,
        child: Center(
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                icon,
                size: widget.compact ? 16 : 18,
                color: selected
                    ? theme.colorScheme.primary
                    : theme.colorScheme.onSurfaceVariant,
              ),
              SizedBox(width: widget.compact ? 4 : 6),
              Text(
                label,
                style: TextStyle(
                  fontSize: widget.compact ? 12 : 13,
                  fontWeight: selected ? FontWeight.w600 : FontWeight.normal,
                  color: selected
                      ? theme.colorScheme.primary
                      : theme.colorScheme.onSurfaceVariant,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
