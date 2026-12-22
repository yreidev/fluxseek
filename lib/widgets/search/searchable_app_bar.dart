import 'package:app_icons/app_icons.dart';
import 'package:common_ui/common_ui.dart';
import 'package:material_ui/material_ui.dart';

import '../../l10n/s.dart';

/// 可搜索的 AppBar
///
/// 支持正常模式（显示标题）和搜索模式（显示输入框）之间的平滑切换，
/// 并提供非搜索模式下的 [bottom]（如 [MenuTabBar] / [TabBar]）、
/// [trailingActions] 与 [showSubmitSearchButton]。
class SearchableAppBar extends StatefulWidget implements PreferredSizeWidget {
  final String title;
  final bool isSearchMode;
  final VoidCallback onSearchPressed;
  final VoidCallback onCloseSearch;
  final ValueChanged<String> onSearch;
  final ValueChanged<String>? onSearchChanged;
  final VoidCallback? onFilterPressed;
  final bool showFilterButton;
  final bool filterActive;
  final String? initialSearchText;
  final String searchHint;
  final VoidCallback? onBackPressed;

  /// 非搜索模式下是否显示搜索按钮
  final bool showSearchButton;

  /// 非搜索模式下附加在底部的组件（如 [MenuTabBar] / [TabBar]）。
  final PreferredSizeWidget? bottom;

  /// 附加在默认搜索/筛选按钮之后的右侧操作按钮列表（仅在非搜索模式生效）。
  final List<Widget> trailingActions;

  /// 搜索模式下是否在右侧显示显式“提交搜索”按钮。
  final bool showSubmitSearchButton;

  /// 搜索模式下可选的自定义提交 tooltip；为空时使用本地化默认文案。
  final String? submitSearchTooltip;

  /// 可选的外部搜索控制器。
  final TextEditingController? controller;

  /// 可选的外部焦点节点。
  final FocusNode? focusNode;

  const SearchableAppBar({
    super.key,
    required this.title,
    required this.isSearchMode,
    required this.onSearchPressed,
    required this.onCloseSearch,
    required this.onSearch,
    this.onSearchChanged,
    this.onFilterPressed,
    this.showFilterButton = false,
    this.filterActive = false,
    this.initialSearchText,
    this.searchHint = '',
    this.onBackPressed,
    this.showSearchButton = true,
    this.bottom,
    this.trailingActions = const <Widget>[],
    this.showSubmitSearchButton = true,
    this.submitSearchTooltip,
    this.controller,
    this.focusNode,
  });

  @override
  State<SearchableAppBar> createState() => _SearchableAppBarState();

  @override
  Size get preferredSize => Size.fromHeight(
    kToolbarHeight +
        (!isSearchMode && bottom != null ? bottom!.preferredSize.height : 0.0),
  );
}

class _SearchableAppBarState extends State<SearchableAppBar>
    with SingleTickerProviderStateMixin {
  late TextEditingController _searchController;
  late bool _ownsController;
  late FocusNode _focusNode;
  late bool _ownsFocusNode;
  late AnimationController _animationController;
  late Animation<double> _animation;

  @override
  void initState() {
    super.initState();
    _ownsController = widget.controller == null;
    _searchController =
        widget.controller ??
        TextEditingController(text: widget.initialSearchText);
    _ownsFocusNode = widget.focusNode == null;
    _focusNode = widget.focusNode ?? FocusNode();
    _animationController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 200),
    );
    _animation = CurvedAnimation(
      parent: _animationController,
      curve: Curves.easeInOut,
    );

    if (widget.isSearchMode) {
      _animationController.value = 1.0;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _focusNode.requestFocus();
      });
    }
  }

  @override
  void didUpdateWidget(SearchableAppBar oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.isSearchMode != oldWidget.isSearchMode) {
      if (widget.isSearchMode) {
        _animationController.forward();
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) _focusNode.requestFocus();
        });
      } else {
        _animationController.reverse();
        _searchController.clear();
        _focusNode.unfocus();
      }
    }
  }

  @override
  void dispose() {
    if (_ownsController) {
      _searchController.dispose();
    }
    if (_ownsFocusNode) {
      _focusNode.dispose();
    }
    _animationController.dispose();
    super.dispose();
  }

  void _handleSubmit(String value) {
    final trimmed = value.trim();
    if (trimmed.isNotEmpty) {
      widget.onSearch(trimmed);
    }
  }

  void _handleClear() {
    _searchController.clear();
    widget.onSearchChanged?.call('');
    _focusNode.requestFocus();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    return AppBar(
      leading: widget.isSearchMode
          ? IconButton(
              icon: const Icon(Symbols.arrow_back_rounded),
              onPressed: widget.onCloseSearch,
            )
          : (widget.onBackPressed != null
                ? IconButton(
                    icon: const Icon(Symbols.arrow_back_rounded),
                    onPressed: widget.onBackPressed,
                  )
                : null),
      titleSpacing: widget.isSearchMode ? 0 : null,
      title: AnimatedBuilder(
        animation: _animation,
        builder: (context, child) {
          if (!widget.isSearchMode && _animation.value == 0) {
            return Text(widget.title);
          }
          return Opacity(
            opacity: _animation.value,
            child: ValueListenableBuilder<TextEditingValue>(
              valueListenable: _searchController,
              builder: (context, value, _) {
                return TextField(
                  controller: _searchController,
                  focusNode: _focusNode,
                  onSubmitted: _handleSubmit,
                  onChanged: widget.onSearchChanged,
                  textInputAction: TextInputAction.search,
                  textAlignVertical: TextAlignVertical.center,
                  style: theme.textTheme.bodyLarge,
                  decoration: InputDecoration(
                    hintText: widget.searchHint.isEmpty
                        ? context.l10n.common_searchHint
                        : widget.searchHint,
                    isDense: true,
                    contentPadding: const EdgeInsets.symmetric(
                      horizontal: 8,
                      vertical: 12,
                    ),
                    suffixIcon: value.text.isNotEmpty
                        ? IconButton(
                            icon: const Icon(Symbols.close_rounded, size: 20),
                            onPressed: _handleClear,
                          )
                        : null,
                  ).withoutBorder(),
                );
              },
            ),
          );
        },
      ),
      actions: widget.isSearchMode
          ? [
              if (widget.showSubmitSearchButton)
                IconButton(
                  icon: const Icon(Symbols.search_rounded),
                  onPressed: () => _handleSubmit(_searchController.text),
                  tooltip:
                      widget.submitSearchTooltip ?? context.l10n.common_search,
                ),
              if (widget.showFilterButton) _buildFilterButton(theme),
            ]
          : [
              if (widget.showSearchButton)
                IconButton(
                  icon: const Icon(Symbols.search_rounded),
                  onPressed: widget.onSearchPressed,
                  tooltip: context.l10n.common_search,
                ),
              if (widget.showFilterButton) _buildFilterButton(theme),
              ...widget.trailingActions,
            ],
      bottom: widget.isSearchMode ? null : widget.bottom,
    );
  }

  Widget _buildFilterButton(ThemeData theme) {
    return Stack(
      children: [
        IconButton(
          icon: const Icon(Symbols.tune_rounded),
          onPressed: widget.onFilterPressed,
          tooltip: context.l10n.common_filter,
        ),
        if (widget.filterActive)
          Positioned(
            right: 8,
            top: 8,
            child: Container(
              width: 8,
              height: 8,
              decoration: BoxDecoration(
                color: theme.colorScheme.primary,
                shape: BoxShape.circle,
              ),
            ),
          ),
      ],
    );
  }
}
