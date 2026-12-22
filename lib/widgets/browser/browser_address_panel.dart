import 'package:app_icons/app_icons.dart';
import 'package:common_ui/common_ui.dart'
    show GlassRecipe, GlassSettingsScope, GlassSurface;
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:m3e_ui/m3e_ui.dart';
import 'package:material_ui/material_ui.dart';

import '../../l10n/s.dart';
import '../../providers/web_bookmark_provider.dart';
import '../../providers/web_history_provider.dart';
import '../../services/browser_tabs.dart';
import '../../services/toast_service.dart';

/// 本地地址建议条目（零网络请求，仅匹配收藏与浏览历史）。
class _AddressSuggestion {
  const _AddressSuggestion({
    required this.url,
    required this.title,
    required this.isBookmark,
  });

  final String url;
  final String title;
  final bool isBookmark;
}

/// 内嵌可展开地址面板：
/// - 打开时自动全选网址
/// - 合并当前页卡片（复制链接 / 返回阅读）
/// - 仅匹配本地收藏与历史（零联网请求）
/// - 支持 Google / Bing / DuckDuckGo 搜索引擎切换
class BrowserAddressPanel extends ConsumerStatefulWidget {
  const BrowserAddressPanel({
    super.key,
    required this.currentUrl,
    required this.currentTitle,
    required this.onNavigate,
    required this.onDismiss,
    this.showCurrentPageCard = true,
  });

  final String currentUrl;
  final String currentTitle;
  final ValueChanged<String> onNavigate;
  final VoidCallback onDismiss;
  final bool showCurrentPageCard;

  @override
  ConsumerState<BrowserAddressPanel> createState() =>
      _BrowserAddressPanelState();
}

class _BrowserAddressPanelState extends ConsumerState<BrowserAddressPanel> {
  late final TextEditingController _controller;
  late final FocusNode _focusNode;
  final _tabsController = BrowserTabsController.instance;
  String _query = '';

  @override
  void initState() {
    super.initState();
    _controller = TextEditingController(text: widget.currentUrl);
    _focusNode = FocusNode();
    _query = widget.currentUrl;
    _tabsController.addListener(_onTabsChange);

    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _focusNode.requestFocus();
      _controller.selection = TextSelection(
        baseOffset: 0,
        extentOffset: _controller.text.length,
      );
    });
  }

  @override
  void dispose() {
    _tabsController.removeListener(_onTabsChange);
    _focusNode.dispose();
    _controller.dispose();
    super.dispose();
  }

  void _onTabsChange() {
    if (mounted) setState(() {});
  }

  void _submit(String raw) {
    final resolved = resolveBrowserInput(
      raw,
      engine: _tabsController.searchEngine,
    );
    if (resolved.isEmpty) return;
    widget.onNavigate(resolved);
  }

  List<_AddressSuggestion> _buildSuggestions() {
    final bookmarks = ref.watch(webBookmarkProvider);
    final history = ref.watch(webHistoryProvider);
    final trimmed = _query.trim().toLowerCase();
    final isShowingCurrentUrl =
        trimmed == widget.currentUrl.trim().toLowerCase() &&
        widget.currentUrl.isNotEmpty;
    final filter = isShowingCurrentUrl ? '' : trimmed;

    final seen = <String>{};
    final results = <_AddressSuggestion>[];

    for (final item in bookmarks) {
      if (filter.isNotEmpty &&
          !item.title.toLowerCase().contains(filter) &&
          !item.url.toLowerCase().contains(filter)) {
        continue;
      }
      if (seen.add(item.url)) {
        results.add(
          _AddressSuggestion(
            url: item.url,
            title: item.title.isNotEmpty ? item.title : item.url,
            isBookmark: true,
          ),
        );
      }
      if (results.length >= 12) return results;
    }

    for (final item in history) {
      if (filter.isNotEmpty &&
          !item.title.toLowerCase().contains(filter) &&
          !item.url.toLowerCase().contains(filter)) {
        continue;
      }
      if (seen.add(item.url)) {
        results.add(
          _AddressSuggestion(
            url: item.url,
            title: item.title.isNotEmpty ? item.title : item.url,
            isBookmark: false,
          ),
        );
      }
      if (results.length >= 12) return results;
    }

    return results;
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final l10n = context.l10n;
    final suggestions = _buildSuggestions();

    final bottomRadius = BorderRadius.vertical(
      bottom: context.shapes.radius(24),
    );
    final shape = RoundedSuperellipseBorder(borderRadius: bottomRadius);
    final isDark = theme.brightness == Brightness.dark;

    return DecoratedBox(
      decoration: ShapeDecoration(
        shape: shape,
        shadows: GlassSettingsScope.of(context).shadows
            ? [
                BoxShadow(
                  color: Colors.black.withValues(alpha: isDark ? 0.24 : 0.08),
                  blurRadius: 18,
                  spreadRadius: -4,
                  offset: const Offset(0, 6),
                ),
              ]
            : null,
      ),
      child: ClipRSuperellipse(
        borderRadius: bottomRadius,
        child: GlassSurface(
          recipe: GlassRecipe.toolbar,
          shape: shape,
          child: Material(
            type: MaterialType.transparency,
            child: SafeArea(
        bottom: false,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            // 输入栏
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 10, 12, 8),
              child: Row(
                children: [
                  Expanded(
                    child: TextField(
                      key: const ValueKey('browser_address_input'),
                      controller: _controller,
                      focusNode: _focusNode,
                      keyboardType: TextInputType.url,
                      textInputAction: TextInputAction.go,
                      onChanged: (value) => setState(() => _query = value),
                      onSubmitted: _submit,
                      decoration: InputDecoration(
                        hintText: l10n.settingsExportUx_searchOrUrlHint,
                        prefixIcon: const Icon(Symbols.search_rounded, size: 20),
                        suffixIcon: _controller.text.isNotEmpty
                            ? IconButton(
                                icon: const Icon(Symbols.close_rounded, size: 18),
                                onPressed: () {
                                  _controller.clear();
                                  setState(() => _query = '');
                                },
                              )
                            : null,
                        filled: true,
                        fillColor: cs.surfaceContainerHighest.withValues(
                          alpha: 0.6,
                        ),
                        border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(24),
                          borderSide: BorderSide.none,
                        ),
                        isDense: true,
                        contentPadding: const EdgeInsets.symmetric(
                          horizontal: 14,
                          vertical: 10,
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  TextButton(
                    onPressed: widget.onDismiss,
                    child: Text(l10n.common_cancel),
                  ),
                ],
              ),
            ),

            // 搜索引擎切换
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 0, 12, 10),
              child: Row(
                children: [
                  Text(
                    l10n.settingsExportUx_searchEngine,
                    style: theme.textTheme.labelSmall?.copyWith(
                      color: cs.onSurfaceVariant,
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: SingleChildScrollView(
                      scrollDirection: Axis.horizontal,
                      child: Row(
                        children: [
                          for (final engine in BrowserSearchEngine.values) ...[
                            Padding(
                              padding: const EdgeInsets.only(right: 6),
                              child: ChoiceChip(
                                key: ValueKey('browser_engine_${engine.name}'),
                                label: Text(engine.label),
                                selected:
                                    _tabsController.searchEngine == engine,
                                visualDensity: VisualDensity.compact,
                                onSelected: (_) =>
                                    _tabsController.setSearchEngine(engine),
                              ),
                            ),
                          ],
                        ],
                      ),
                    ),
                  ),
                ],
              ),
            ),

            // 当前页卡片
            if (widget.showCurrentPageCard && widget.currentUrl.isNotEmpty)
              Padding(
                padding: const EdgeInsets.fromLTRB(12, 0, 12, 10),
                child: SegmentedCardGroup(
                  children: [
                    ListTile(
                      dense: true,
                      leading: Icon(
                        Symbols.language_rounded,
                        color: cs.primary,
                      ),
                      title: Text(
                        widget.currentTitle.isNotEmpty
                            ? widget.currentTitle
                            : widget.currentUrl,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                      subtitle: Text(
                        widget.currentUrl,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                      trailing: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          IconButton(
                            icon: const Icon(Symbols.content_copy_rounded, size: 18),
                            tooltip: l10n.common_copyLink,
                            onPressed: () {
                              Clipboard.setData(
                                ClipboardData(text: widget.currentUrl),
                              );
                              ToastService.showSuccess(
                                S.current.common_linkCopied,
                              );
                            },
                          ),
                          IconButton(
                            icon: const Icon(
                              Symbols.keyboard_return_rounded,
                              size: 18,
                            ),
                            tooltip: l10n.settingsExportUx_returnToPage,
                            onPressed: widget.onDismiss,
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),

            // 本地收藏 / 历史建议（零联网请求）
            if (suggestions.isNotEmpty) ...[
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 2, 16, 6),
                child: Text(
                  l10n.settingsExportUx_localSuggestions,
                  style: theme.textTheme.labelSmall?.copyWith(
                    color: cs.onSurfaceVariant,
                  ),
                ),
              ),
              Flexible(
                child: ListView.builder(
                  shrinkWrap: true,
                  padding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
                  itemCount: suggestions.length,
                  itemBuilder: (ctx, index) {
                    final item = suggestions[index];
                    return SegmentedCardItem(
                      index: index,
                      count: suggestions.length,
                      gap: 2,
                      child: ListTile(
                        dense: true,
                        leading: Icon(
                          item.isBookmark
                              ? Symbols.star_rounded
                              : Symbols.history_rounded,
                          fill: item.isBookmark ? 1 : 0,
                          size: 18,
                          color: item.isBookmark
                              ? Colors.amber
                              : cs.onSurfaceVariant,
                        ),
                        title: Text(
                          item.title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                        subtitle: Text(
                          item.url,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                        onTap: () => widget.onNavigate(item.url),
                      ),
                    );
                  },
                ),
              ),
            ],
          ],
        ),
      ),
    ),
    ),
    ),
    );
  }
}
