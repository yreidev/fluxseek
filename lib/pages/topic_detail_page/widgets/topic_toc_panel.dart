import 'package:app_icons/app_icons.dart';
import 'package:common_ui/common_ui.dart';
import 'package:flutter/rendering.dart' show OverflowBoxFit;
import 'package:html/dom.dart' as dom;
import 'package:html/parser.dart' as html_parser;
import 'package:material_ui/material_ui.dart';

import '../../../l10n/s.dart';
import '../../../models/topic.dart';
import '../../../utils/dialog_utils.dart';

/// NodeSeek 首帖目录条目（从 OP HTML h1-h4 或 Markdown 标题提取）。
@immutable
class TopicTocEntry {
  const TopicTocEntry({
    required this.id,
    required this.level,
    required this.text,
    required this.index,
    required this.depth,
    this.parentId,
    this.subItems = const [],
  });

  final String id;
  final int level;
  final String text;
  final int index;
  final int depth;
  final String? parentId;
  final List<TopicTocEntry> subItems;
}

/// 话题目录提取产物。
@immutable
class TopicTocData {
  const TopicTocData({
    required this.postId,
    required this.flat,
    required this.tree,
    required this.parentById,
  });

  final int postId;
  final List<TopicTocEntry> flat;
  final List<TopicTocEntry> tree;
  final Map<String, String?> parentById;
}

/// 从 NodeSeek 首帖 HTML/Markdown 提取 h1–h4 标题并构建层级目录树。
class TopicTocExtractor {
  TopicTocExtractor._();

  static const Set<String> _headingTags = {'h1', 'h2', 'h3', 'h4'};
  static const String _tocMarker = 'data-theme-toc="true"';
  static final RegExp _whitespace = RegExp(r'\s+');
  static final RegExp _markdownHeading = RegExp(
    r'^(#{1,4})\s+(.+?)\s*#*\s*$',
    multiLine: true,
  );

  /// 提取首帖目录；不足 [minHeadings] 条（无显式标记时）返回 null。
  static TopicTocData? extractFromPost(
    Post post, {
    String? rawMarkdown,
    int minHeadings = 2,
  }) {
    final effectiveMin = post.cooked.contains(_tocMarker) ? 1 : minHeadings;
    var rawHeadings = _extractHtmlHeadings(post.cooked);
    if (rawHeadings.isEmpty) {
      if (rawMarkdown != null && rawMarkdown.trim().isNotEmpty) {
        rawHeadings = _extractMarkdownHeadings(rawMarkdown);
      } else if (!post.cooked.contains('<')) {
        rawHeadings = _extractMarkdownHeadings(post.cooked);
      }
    }
    if (rawHeadings.length < effectiveMin) return null;
    return _buildTree(post.id, rawHeadings);
  }

  static List<({String id, int level, String text})> _extractHtmlHeadings(
    String html,
  ) {
    if (html.trim().isEmpty) return const [];
    // 快速路径：不含 <h1..h4 时跳过 DOM 解析。
    final lower = html.toLowerCase();
    if (!lower.contains('<h1') &&
        !lower.contains('<h2') &&
        !lower.contains('<h3') &&
        !lower.contains('<h4')) {
      return const [];
    }
    final fragment = html_parser.parseFragment(html);
    final result = <({String id, int level, String text})>[];
    final usedIds = <String>{};

    void walk(dom.Node node) {
      if (node is dom.Element) {
        final tag = node.localName?.toLowerCase();
        if (tag == 'blockquote' || tag == 'pre' || tag == 'code') return;
        if (tag != null && _headingTags.contains(tag)) {
          final text = node.text.replaceAll(_whitespace, ' ').trim();
          if (text.isNotEmpty) {
            final rawId = node.attributes['id']?.trim();
            final baseId = (rawId != null && rawId.isNotEmpty)
                ? rawId
                : 'toc-${result.length + 1}';
            var id = baseId;
            var suffix = 2;
            while (usedIds.contains(id)) {
              id = '$baseId-$suffix';
              suffix++;
            }
            usedIds.add(id);
            result.add((
              id: id,
              level: int.parse(tag.substring(1)),
              text: text,
            ));
          }
          return;
        }
      }
      for (final child in node.nodes) {
        walk(child);
      }
    }

    walk(fragment);
    return result;
  }

  static List<({String id, int level, String text})> _extractMarkdownHeadings(
    String raw,
  ) {
    final result = <({String id, int level, String text})>[];
    final usedIds = <String>{};
    var inFence = false;
    for (final line in raw.split('\n')) {
      final trimmed = line.trimLeft();
      if (trimmed.startsWith('```') || trimmed.startsWith('~~~')) {
        inFence = !inFence;
        continue;
      }
      if (inFence) continue;
      final match = _markdownHeading.firstMatch(trimmed);
      if (match == null) continue;
      final level = match.group(1)!.length;
      final text = match.group(2)!.replaceAll(_whitespace, ' ').trim();
      if (text.isEmpty) continue;
      var id = 'toc-${result.length + 1}';
      while (!usedIds.add(id)) {
        id = '$id-x';
      }
      result.add((id: id, level: level, text: text));
    }
    return result;
  }

  static TopicTocData _buildTree(
    int postId,
    List<({String id, int level, String text})> headings,
  ) {
    final flat = <TopicTocEntry>[];
    final parentById = <String, String?>{};
    final childrenByParent = <String?, List<TopicTocEntry>>{};
    final stack = <({int level, String id, int depth})>[];

    for (var i = 0; i < headings.length; i++) {
      final h = headings[i];
      while (stack.isNotEmpty && stack.last.level >= h.level) {
        stack.removeLast();
      }
      final parentId = stack.isEmpty ? null : stack.last.id;
      final depth = stack.isEmpty ? 0 : (stack.last.depth + 1).clamp(0, 3);
      parentById[h.id] = parentId;
      final entry = TopicTocEntry(
        id: h.id,
        level: h.level,
        text: h.text,
        index: i,
        depth: depth,
        parentId: parentId,
      );
      flat.add(entry);
      (childrenByParent[parentId] ??= []).add(entry);
      stack.add((level: h.level, id: h.id, depth: depth));
    }

    TopicTocEntry attachChildren(TopicTocEntry node) {
      final kids = childrenByParent[node.id];
      if (kids == null || kids.isEmpty) return node;
      return TopicTocEntry(
        id: node.id,
        level: node.level,
        text: node.text,
        index: node.index,
        depth: node.depth,
        parentId: node.parentId,
        subItems: [for (final k in kids) attachChildren(k)],
      );
    }

    final roots = [
      for (final root in (childrenByParent[null] ?? const <TopicTocEntry>[]))
        attachChildren(root),
    ];

    return TopicTocData(
      postId: postId,
      flat: List.unmodifiable(flat),
      tree: List.unmodifiable(roots),
      parentById: Map.unmodifiable(parentById),
    );
  }
}

/// 话题目录状态控制器（纯 NodeSeek 适配，仅解析首帖）。
class TopicTocController extends ChangeNotifier {
  TopicTocData? _tocData;
  int _signature = 0;
  String? _activeHeadingId;
  Set<String> _activeAncestorIds = const {};

  TopicTocData? get tocData => _tocData;
  bool get hasToc => _tocData != null && _tocData!.flat.isNotEmpty;
  String? get activeHeadingId => _activeHeadingId;
  Set<String> get activeAncestorIds => _activeAncestorIds;

  /// 根据当前话题详情增量更新首帖 TOC；签名未变时零开销短路。
  void updateTopic(TopicDetail detail) {
    final posts = detail.postStream.posts;
    Post? firstPost;
    for (final p in posts) {
      if (p.postNumber == 1) {
        firstPost = p;
        break;
      }
    }
    if (firstPost == null) {
      if (_tocData != null) _clear();
      return;
    }

    final signature = Object.hash(
      firstPost.id,
      firstPost.cooked.length,
      firstPost.cooked.hashCode,
    );
    if (signature == _signature) return;
    _signature = signature;

    final data = TopicTocExtractor.extractFromPost(firstPost);
    if (data == null) {
      if (_tocData != null) _clear();
      return;
    }
    _tocData = data;
    _activeHeadingId = data.flat.first.id;
    _activeAncestorIds = _ancestorsOf(_activeHeadingId);
    notifyListeners();
  }

  /// 选中并高亮某目录条目（含祖先链）。
  void setActiveEntry(TopicTocEntry entry) {
    if (_activeHeadingId == entry.id) return;
    _activeHeadingId = entry.id;
    _activeAncestorIds = _ancestorsOf(entry.id);
    notifyListeners();
  }

  Set<String> _ancestorsOf(String? id) {
    final data = _tocData;
    if (id == null || data == null) return const {};
    final ancestors = <String>{};
    var cursor = data.parentById[id];
    while (cursor != null) {
      ancestors.add(cursor);
      cursor = data.parentById[cursor];
    }
    return ancestors;
  }

  void _clear() {
    _tocData = null;
    _signature = 0;
    _activeHeadingId = null;
    _activeAncestorIds = const {};
    notifyListeners();
  }
}

Duration _tocMotion(BuildContext context) =>
    MediaQuery.disableAnimationsOf(context) ||
        MediaQuery.reduceMotionOf(context)
    ? Duration.zero
    : const Duration(milliseconds: 180);

/// 正文左侧的目录大纲（宽屏常驻，展开与收起时靠近正文一侧保持固定）。
class TopicTocSidePanel extends StatelessWidget {
  const TopicTocSidePanel({
    super.key,
    required this.controller,
    required this.visible,
    required this.onToggleVisible,
    required this.onEntryTap,
    required this.maxHeight,
  });

  final TopicTocController controller;
  final bool visible;
  final VoidCallback onToggleVisible;
  final ValueChanged<TopicTocEntry> onEntryTap;
  final double maxHeight;

  static const double expandedWidth = 240;
  static const double collapsedWidth = 44;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return AnimatedContainer(
      duration: _tocMotion(context),
      curve: Curves.easeOutCubic,
      width: visible ? expandedWidth : collapsedWidth,
      constraints: BoxConstraints(maxHeight: maxHeight),
      child: ClipRect(
        child: Material(
          type: MaterialType.transparency,
          child: visible
              ? OverflowBox(
                  fit: OverflowBoxFit.deferToChild,
                  alignment: Alignment.topRight,
                  minWidth: expandedWidth,
                  maxWidth: expandedWidth,
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Semantics(
                        button: true,
                        expanded: true,
                        child: Tooltip(
                          message: context.l10n.topicReader_toc,
                          child: ListTile(
                            onTap: onToggleVisible,
                            minTileHeight: collapsedWidth,
                            contentPadding: const EdgeInsets.symmetric(
                              horizontal: 8,
                            ),
                            shape: RoundedSuperellipseBorder(
                              borderRadius: context.shapes.borderRadius(8),
                            ),
                            title: _TocTitle(controller: controller),
                            trailing: Icon(
                              AppIcons.chevronLeft,
                              size: 20,
                              color: scheme.onSurfaceVariant,
                            ),
                          ),
                        ),
                      ),
                      Flexible(
                        child: _TocTree(
                          controller: controller,
                          onEntryTap: onEntryTap,
                        ),
                      ),
                    ],
                  ),
                )
              : Align(
                  alignment: Alignment.topRight,
                  heightFactor: 1,
                  child: Semantics(
                    expanded: false,
                    child: IconButton(
                      tooltip: context.l10n.topicReader_toc,
                      onPressed: onToggleVisible,
                      icon: const Icon(Symbols.toc_rounded),
                    ),
                  ),
                ),
        ),
      ),
    );
  }
}

class _TocTitle extends StatelessWidget {
  const _TocTitle({required this.controller});

  final TopicTocController controller;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Row(
      children: [
        Icon(Symbols.toc_rounded, size: 20, color: context.emphasis.accent),
        const SizedBox(width: 8),
        Flexible(
          child: Text(
            context.l10n.topicReader_toc,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: theme.textTheme.titleSmall?.copyWith(
              fontWeight: FontWeight.w600,
            ),
          ),
        ),
        const SizedBox(width: 8),
        ListenableBuilder(
          listenable: controller,
          builder: (context, _) => Text(
            '${controller.tocData?.flat.length ?? 0}',
            style: theme.textTheme.labelMedium?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
              fontFeatures: const [FontFeature.tabularFigures()],
            ),
          ),
        ),
      ],
    );
  }
}

/// 正文两侧放不下大纲时从底栏上方打开目录的玻璃悬浮按钮。
class TopicTocFab extends StatelessWidget {
  const TopicTocFab({
    super.key,
    required this.controller,
    required this.onEntryTap,
    this.onOpenPureReading,
  });

  final TopicTocController controller;
  final ValueChanged<TopicTocEntry> onEntryTap;
  final VoidCallback? onOpenPureReading;

  @override
  Widget build(BuildContext context) {
    final shape = RoundedSuperellipseBorder(
      borderRadius: context.shapes.borderRadius(14),
    );
    return Tooltip(
      message: context.l10n.topicReader_toc,
      child: Material(
        type: MaterialType.transparency,
        shape: shape,
        elevation: 3,
        shadowColor: Colors.black26,
        clipBehavior: Clip.antiAlias,
        child: GlassSurface(
          recipe: GlassRecipe.toolbar,
          shape: shape,
          child: InkWell(
            onTap: () => showTopicTocBottomSheet(
              context: context,
              controller: controller,
              onEntryTap: onEntryTap,
              onOpenPureReading: onOpenPureReading,
            ),
            customBorder: shape,
            child: SizedBox(
              width: 40,
              height: 40,
              child: Icon(
                Symbols.toc_rounded,
                size: 20,
                color: context.emphasis.accent,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// 打开首帖目录底部玻璃面板。
Future<void> showTopicTocBottomSheet({
  required BuildContext context,
  required TopicTocController controller,
  required ValueChanged<TopicTocEntry> onEntryTap,
  VoidCallback? onOpenPureReading,
}) async {
  final entry = await showAppBottomSheet<TopicTocEntry>(
    context: context,
    isScrollControlled: true,
    backgroundColor: Colors.transparent,
    showDragHandle: false,
    builder: (_) => _TocSheet(
      controller: controller,
      onOpenPureReading: onOpenPureReading,
    ),
  );
  if (entry != null && context.mounted) onEntryTap(entry);
}

class _TocSheet extends StatefulWidget {
  const _TocSheet({
    required this.controller,
    this.onOpenPureReading,
  });

  final TopicTocController controller;
  final VoidCallback? onOpenPureReading;

  @override
  State<_TocSheet> createState() => _TocSheetState();
}

class _TocSheetState extends State<_TocSheet> {
  static const _initialSize = 0.60;
  static const _minSize = 0.38;
  static const _maxSize = 0.92;
  final _extent = DraggableScrollableController();

  @override
  void dispose() {
    _extent.dispose();
    super.dispose();
  }

  Widget _buildContent(
    BuildContext context, [
    ScrollController? scrollController,
  ]) {
    final shape = RoundedSuperellipseBorder(
      borderRadius: BorderRadius.vertical(top: context.shapes.radius(24)),
    );
    return Material(
      type: MaterialType.transparency,
      shape: shape,
      clipBehavior: Clip.antiAlias,
      child: GlassSurface(
        recipe: GlassRecipe.sheet,
        shape: shape,
        child: AppSheetScaffold(
          titleWidget: _TocTitle(controller: widget.controller),
          actions: [
            if (widget.onOpenPureReading != null)
              IconButton(
                tooltip: context.l10n.topicReader_pureMode,
                visualDensity: VisualDensity.compact,
                icon: const Icon(Symbols.auto_stories_rounded, size: 20),
                onPressed: () {
                  Navigator.of(context).pop();
                  widget.onOpenPureReading!();
                },
              ),
          ],
          contentPadding: EdgeInsets.zero,
          expandToFill: scrollController != null,
          child: _TocTree(
            controller: widget.controller,
            inSheet: true,
            scrollController: scrollController,
            onEntryTap: (entry) => Navigator.of(context).pop(entry),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final listRoom =
            constraints.maxHeight * _initialSize -
            MediaQuery.paddingOf(context).bottom -
            kToolbarHeight -
            24;
        final count = widget.controller.tocData?.flat.length ?? 0;
        if (count * kMinInteractiveDimension <= listRoom) {
          return _buildContent(context);
        }

        return DraggableScrollableSheet(
          controller: _extent,
          initialChildSize: _initialSize,
          minChildSize: _minSize,
          maxChildSize: _maxSize,
          expand: false,
          builder: (context, scrollController) => GestureDetector(
            excludeFromSemantics: true,
            onVerticalDragUpdate: (drag) {
              final size = _extent.size - _extent.pixelsToSize(drag.delta.dy);
              _extent.jumpTo(size.clamp(_minSize, _maxSize));
            },
            child: _buildContent(context, scrollController),
          ),
        );
      },
    );
  }
}

class _TocTree extends StatelessWidget {
  const _TocTree({
    required this.controller,
    required this.onEntryTap,
    this.inSheet = false,
    this.scrollController,
  });

  final TopicTocController controller;
  final ValueChanged<TopicTocEntry> onEntryTap;
  final bool inSheet;
  final ScrollController? scrollController;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: controller,
      builder: (context, _) {
        final entries = controller.tocData?.flat ?? const <TopicTocEntry>[];
        if (entries.isEmpty) {
          return Padding(
            padding: const EdgeInsets.all(24),
            child: Center(
              child: Text(
                context.l10n.topicReader_tocEmpty,
                style: Theme.of(context).textTheme.bodySmall?.copyWith(
                  color: Theme.of(context).colorScheme.onSurfaceVariant,
                ),
              ),
            ),
          );
        }
        final activeId = controller.activeHeadingId;
        final ancestors = controller.activeAncestorIds;
        return ListView.builder(
          primary: false,
          controller: scrollController,
          shrinkWrap: scrollController == null,
          padding: EdgeInsets.fromLTRB(
            inSheet ? 16 : 8,
            2,
            inSheet ? 16 : 4,
            inSheet ? 12 : 4,
          ),
          itemCount: entries.length,
          itemBuilder: (context, index) {
            final entry = entries[index];
            return _TocTile(
              entry: entry,
              inSheet: inSheet,
              isActive: entry.id == activeId,
              isAncestor: ancestors.contains(entry.id),
              onTap: () => onEntryTap(entry),
            );
          },
        );
      },
    );
  }
}

class _TocTile extends StatelessWidget {
  const _TocTile({
    required this.entry,
    required this.inSheet,
    required this.isActive,
    required this.isAncestor,
    required this.onTap,
  });

  final TopicTocEntry entry;
  final bool inSheet;
  final bool isActive;
  final bool isAncestor;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final shape = RoundedSuperellipseBorder(
      borderRadius: context.shapes.borderRadius(8),
    );
    final selectedColor = context.emphasis.selected;
    final prominent = entry.depth == 0 || isAncestor;
    final label = Text(
      entry.text,
      maxLines: inSheet ? null : 2,
      overflow: inSheet ? null : TextOverflow.ellipsis,
      style: theme.textTheme.bodyMedium?.copyWith(
        color: isActive
            ? selectedColor
            : prominent
            ? scheme.onSurface
            : scheme.onSurfaceVariant,
        fontWeight: isActive || isAncestor
            ? FontWeight.w600
            : prominent
            ? FontWeight.w500
            : FontWeight.normal,
      ),
    );
    return Semantics(
      button: true,
      selected: isActive,
      child: Material(
        shape: shape,
        color: isActive
            ? selectedColor.withValues(alpha: 0.08)
            : Colors.transparent,
        child: InkWell(
          onTap: onTap,
          customBorder: shape,
          child: Stack(
            children: [
              PositionedDirectional(
                start: 1,
                top: isActive ? 5 : 0,
                bottom: isActive ? 5 : 0,
                width: isActive ? 3 : 1,
                child: DecoratedBox(
                  decoration: ShapeDecoration(
                    color: isActive ? selectedColor : scheme.outlineVariant,
                    shape: RoundedSuperellipseBorder(
                      borderRadius: context.shapes.borderRadius(2),
                    ),
                  ),
                ),
              ),
              ConstrainedBox(
                constraints: BoxConstraints(
                  minHeight: inSheet ? kMinInteractiveDimension : 36,
                ),
                child: Padding(
                  padding: EdgeInsetsDirectional.fromSTEB(
                    14.0 + entry.depth * 14,
                    inSheet ? 10 : 6,
                    8,
                    inSheet ? 10 : 6,
                  ),
                  child: Align(
                    alignment: AlignmentDirectional.centerStart,
                    heightFactor: 1,
                    child: inSheet
                        ? label
                        : Tooltip(
                            message: entry.text,
                            excludeFromSemantics: true,
                            child: label,
                          ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
