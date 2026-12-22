import 'dart:collection';

import 'package:app_icons/app_icons.dart';
import 'package:common_ui/common_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:share_plus/share_plus.dart';

import '../../l10n/s.dart';
import '../../models/category.dart';
import '../../models/read_later_item.dart';
import '../../models/topic.dart';
import '../../pages/category_topics_page.dart';
import '../../pages/tag_topics_page.dart';
import '../../pages/topic_detail_page/topic_detail_page.dart';
import '../../providers/nodeseek_providers.dart';
import '../../providers/preferences_provider.dart';
import '../../providers/read_later_provider.dart';
import '../../services/nodeseek/node_seek_client.dart';
import '../../services/toast_service.dart';
import '../../theme/app_colors.dart';
import '../../utils/number_utils.dart';
import '../../utils/share_utils.dart';
import '../common/category_tags_line.dart';
import '../common/emoji_text.dart';
import '../common/morphing_dialog_anchor.dart' as morphing;
import '../common/relative_time_text.dart';
import '../common/skeleton.dart';
import '../common/smart_avatar.dart';
import '../content/html_content/html_content.dart';

/// 预览弹窗中的操作项
class PreviewAction {
  final IconData icon;
  final String label;
  final Color? color;
  final VoidCallback onTap;

  const PreviewAction({
    required this.icon,
    required this.label,
    this.color,
    required this.onTap,
  });
}

class _CachedPreview {
  _CachedPreview(this.cooked, this.cachedAt);
  final String? cooked;
  final DateTime cachedAt;
}

/// 话题预览弹窗 — 支持 250ms 长按意图预加载与一镜到底 morph 展开。
class TopicPreviewDialog extends ConsumerStatefulWidget {
  final Topic topic;
  final VoidCallback? onOpen;
  final List<PreviewAction>? actions;
  final WidgetBuilder? customActionPanelBuilder;
  final Future<String?> Function()? firstPostLoader;

  /// 弹窗路由提供统一表面时，只构建内部内容。
  final bool embedded;

  const TopicPreviewDialog({
    super.key,
    required this.topic,
    this.onOpen,
    this.actions,
    this.customActionPanelBuilder,
    this.firstPostLoader,
    this.embedded = false,
  });

  static const int _maxCacheEntries = 16;
  static const Duration _cacheTtl = Duration(seconds: 60);

  static final LinkedHashMap<int, _CachedPreview> _previewCache =
      LinkedHashMap<int, _CachedPreview>();
  static final Map<int, Future<String?>> _inFlightLoads = {};

  /// 预加载首帖 HTML（在长按 250ms 意图或桌面右键按下时调用）。
  static Future<String?> preload(WidgetRef ref, int topicId) {
    return preloadWithClient(ref.read(nodeSeekClientProvider), topicId);
  }

  /// 通过 [NodeSeekClient] 直接预加载（供非 ConsumerWidget 处调用）。
  static Future<String?> preloadWithClient(
    NodeSeekClient client,
    int topicId,
  ) {
    return preloadWithLoader(
      topicId,
      () => client.getTopicFirstPostCooked(topicId),
    );
  }

  /// 通用预加载入口（便于测试与无 WidgetRef 场景）。
  static Future<String?> preloadWithLoader(
    int topicId,
    Future<String?> Function() loader,
  ) {
    final cached = _getCached(topicId);
    if (cached != null) return Future.value(cached.cooked);

    final pending = _inFlightLoads[topicId];
    if (pending != null) return pending;

    final future = loader()
        .then((cooked) {
          _previewCache[topicId] = _CachedPreview(cooked, DateTime.now());
          while (_previewCache.length > _maxCacheEntries) {
            _previewCache.remove(_previewCache.keys.first);
          }
          return cooked;
        })
        .catchError((_) => null)
        .whenComplete(() {
          _inFlightLoads.remove(topicId);
        });
    _inFlightLoads[topicId] = future;
    return future;
  }

  static _CachedPreview? _getCached(int topicId) {
    final entry = _previewCache[topicId];
    if (entry == null) return null;
    if (DateTime.now().difference(entry.cachedAt) > _cacheTtl) {
      _previewCache.remove(topicId);
      return null;
    }
    return entry;
  }

  /// 一镜到底预览弹窗入口；优先从 [sourceContext] 的 [MorphingDialogAnchor]
  /// 截取快照平滑展开，退化到 [anchorRect]/[sourceRect] 或轻量淡入。
  static Future<void> show(
    BuildContext context, {
    required Topic topic,
    VoidCallback? onOpen,
    List<PreviewAction>? actions,
    WidgetBuilder? customActionPanelBuilder,
    Future<String?> Function()? firstPostLoader,
    BuildContext? sourceContext,
    Rect? anchorRect,
    Rect? sourceRect,
    Color? anchorColor,
    double anchorRadius = 10,
  }) {
    HapticFeedback.mediumImpact();
    return morphing.showMorphingPreviewDialog(
      context,
      sourceContext: sourceContext,
      anchorRect: anchorRect ?? sourceRect,
      anchorColor: anchorColor,
      anchorRadius: anchorRadius,
      builder: (context) => TopicPreviewDialog(
        topic: topic,
        onOpen: onOpen,
        actions: actions,
        customActionPanelBuilder: customActionPanelBuilder,
        firstPostLoader: firstPostLoader,
        embedded: true,
      ),
    );
  }

  /// 兼容旧入口：从 [sourceRect] 或 [sourceContext] 平滑形变至居中预览卡片。
  static Future<void> showMorphingPreviewDialog(
    BuildContext context, {
    required Topic topic,
    VoidCallback? onOpen,
    List<PreviewAction>? actions,
    Rect? sourceRect,
    BuildContext? sourceContext,
    Color? anchorColor,
  }) {
    return show(
      context,
      topic: topic,
      onOpen: onOpen,
      actions: actions,
      sourceContext: sourceContext,
      anchorRect: sourceRect,
      anchorColor: anchorColor,
    );
  }

  @override
  ConsumerState<TopicPreviewDialog> createState() => _TopicPreviewDialogState();
}

class _TopicPreviewDialogState extends ConsumerState<TopicPreviewDialog> {
  static final RegExp _excerptHtmlTagRegex = RegExp(r'<[^>]*>');
  static final RegExp _excerptWhitespaceRegex = RegExp(r'\s+');

  String? _firstPostCooked;
  bool _isLoading = true;
  bool _loadFailed = false;

  Topic get topic => widget.topic;

  bool get _canReadLater => topic.id > 0;

  @override
  void initState() {
    super.initState();
    _loadFirstPost();
  }

  Future<void> _loadFirstPost() async {
    final cached = TopicPreviewDialog._getCached(topic.id);
    if (cached != null) {
      _firstPostCooked = cached.cooked;
      _isLoading = false;
      return;
    }

    try {
      final cooked = widget.firstPostLoader != null
          ? await widget.firstPostLoader!()
          : await TopicPreviewDialog.preload(ref, topic.id);
      if (!mounted) return;
      setState(() {
        _firstPostCooked = cooked;
        _isLoading = false;
        _loadFailed = cooked == null || cooked.isEmpty;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _isLoading = false;
        _loadFailed = true;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final screenSize = MediaQuery.sizeOf(context);
    final maxWidth = screenSize.width * 0.9;
    final maxHeight = screenSize.height * 0.7;

    final categoryMap = ref.watch(categoryMapProvider).value;
    final categoryId = int.tryParse(topic.categoryId);
    final category = _resolvePreviewCategory(topic, categoryMap?[categoryId]);

    final hasActions = widget.actions != null && widget.actions!.isNotEmpty;
    final hasCustomActionPanel = widget.customActionPanelBuilder != null;
    final isMorphing = widget.embedded;

    final sheetBody = Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (hasCustomActionPanel)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 16, 16, 0),
            child: widget.customActionPanelBuilder!(context),
          ),
        Flexible(
          child: SingleChildScrollView(
            padding: EdgeInsets.fromLTRB(
              20,
              hasCustomActionPanel ? 12 : 16,
              20,
              16,
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                _buildTitle(context, theme),
                const SizedBox(height: 8),
                _buildMetaRow(context, theme, category),
                if (topic.tags.isNotEmpty) ...[
                  const SizedBox(height: 6),
                  _buildTagsLine(context, theme),
                ],
                const SizedBox(height: 12),
                _buildPostContent(context, theme),
                if (_canReadLater) ...[
                  const SizedBox(height: 12),
                  _buildStats(theme),
                ],
              ],
            ),
          ),
        ),
        _buildBottomBar(context, theme),
      ],
    );

    final contentColumn = Column(
      key: const ValueKey('topic-preview-root'),
      mainAxisSize: MainAxisSize.min,
      children: [
        Flexible(
          child: isMorphing
              ? Material(type: MaterialType.transparency, child: sheetBody)
              : Material(
                  color: theme.colorScheme.surface,
                  shape: RoundedSuperellipseBorder(
                    borderRadius: context.shapes.borderRadius(20),
                  ),
                  clipBehavior: Clip.antiAlias,
                  elevation: 8,
                  child: sheetBody,
                ),
        ),
        if (hasActions) ...[
          const SizedBox(height: 8),
          _buildCustomActions(context, theme),
        ],
      ],
    );

    if (isMorphing) return contentColumn;

    return Center(
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxWidth: maxWidth.clamp(300, 500),
          maxHeight: maxHeight,
        ),
        child: contentColumn,
      ),
    );
  }

  Widget _buildBodySkeleton() {
    return const Skeleton(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SkeletonBox(height: 12, width: double.infinity),
          SizedBox(height: 10),
          SkeletonBox(height: 12, width: double.infinity),
          SizedBox(height: 10),
          FractionallySizedBox(
            widthFactor: 0.72,
            child: SkeletonBox(height: 12),
          ),
        ],
      ),
    );
  }

  Widget _buildPostContent(BuildContext context, ThemeData theme) {
    if (_isLoading) return _buildBodySkeleton();

    if (_firstPostCooked != null &&
        _firstPostCooked!.isNotEmpty &&
        !_loadFailed) {
      final contentFontScale = ref.watch(
        preferencesProvider.select((p) => p.contentFontScale),
      );
      return HtmlContent(
        html: _firstPostCooked!,
        compact: true,
        textStyle: theme.textTheme.bodyMedium?.copyWith(
          height: 1.5,
          fontSize:
              (theme.textTheme.bodyMedium?.fontSize ?? 14) * contentFontScale,
        ),
        onInternalLinkTap: (topicId, topicSlug, postNumber) {
          final navigator = Navigator.of(context);
          navigator.pop();
          navigator.push(
            InteractionPageRoute(
              builder: (_) => TopicDetailPage(
                topicId: topicId,
                initialTitle: topicSlug,
                scrollToPostNumber: postNumber,
              ),
            ),
          );
        },
      );
    }

    if (topic.excerpt != null && topic.excerpt!.isNotEmpty) {
      return _buildExcerptFallback(theme);
    }

    return const SizedBox.shrink();
  }

  Widget _buildExcerptFallback(ThemeData theme) {
    final cleanExcerpt = topic.excerpt!
        .replaceAll(_excerptHtmlTagRegex, ' ')
        .replaceAll('&hellip;', '…')
        .replaceAll('&amp;', '&')
        .replaceAll('&lt;', '<')
        .replaceAll('&gt;', '>')
        .replaceAll('&quot;', '"')
        .replaceAll('&#39;', "'")
        .replaceAll(_excerptWhitespaceRegex, ' ')
        .trim();

    if (cleanExcerpt.isEmpty) return const SizedBox.shrink();

    final contentFontScale = ref.watch(
      preferencesProvider.select((p) => p.contentFontScale),
    );
    return EmojiText(
      cleanExcerpt,
      style: theme.textTheme.bodyMedium?.copyWith(
        color: theme.colorScheme.onSurfaceVariant,
        height: 1.6,
        fontSize:
            (theme.textTheme.bodyMedium?.fontSize ?? 14) * contentFontScale,
      ),
      maxLines: 8,
      overflow: TextOverflow.ellipsis,
    );
  }

  Widget _buildTitle(BuildContext context, ThemeData theme) {
    final titleStyle = theme.textTheme.titleMedium?.copyWith(
      fontSize: 17,
      fontWeight: FontWeight.w600,
      height: 1.35,
    );
    return Text.rich(
      TextSpan(
        style: titleStyle,
        children: [
          if (topic.closed)
            WidgetSpan(
              alignment: PlaceholderAlignment.middle,
              child: Padding(
                padding: const EdgeInsets.only(right: 5),
                child: Icon(
                  Symbols.lock_rounded,
                  size: 17,
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
            ),
          if (topic.pinned)
            WidgetSpan(
              alignment: PlaceholderAlignment.middle,
              child: Padding(
                padding: const EdgeInsets.only(right: 5),
                child: Icon(
                  Symbols.push_pin_rounded,
                  size: 17,
                  color: context.emphasis.selected,
                ),
              ),
            ),
          if (topic.hasAcceptedAnswer)
            WidgetSpan(
              alignment: PlaceholderAlignment.middle,
              child: Padding(
                padding: const EdgeInsets.only(right: 5),
                child: Icon(
                  Symbols.check_box_rounded,
                  size: 17,
                  color: context.appColors.green,
                ),
              ),
            ),
          ...EmojiText.buildEmojiSpans(context, topic.title, titleStyle),
        ],
      ),
      maxLines: 3,
      overflow: TextOverflow.ellipsis,
    );
  }

  Widget _buildMetaRow(
    BuildContext context,
    ThemeData theme,
    Category? category,
  ) {
    String? avatarUrl;
    String username;
    if (topic.posters.isNotEmpty && topic.posters.first.user != null) {
      final op = topic.posters.first.user!;
      avatarUrl = op.getAvatarUrl(size: 40);
      username = op.username;
    } else {
      username = topic.lastPosterUsername ?? '';
    }
    final metaColor = theme.colorScheme.onSurfaceVariant;
    final separator = Text(
      '·',
      style: theme.textTheme.labelSmall?.copyWith(color: metaColor),
    );

    return Row(
      children: [
        SmartAvatar(imageUrl: avatarUrl, radius: 10, fallbackText: username),
        const SizedBox(width: 8),
        Expanded(
          child: Row(
            children: [
              Flexible(
                child: Text(
                  username,
                  style: theme.textTheme.labelSmall?.copyWith(
                    color: theme.colorScheme.onSurface,
                    fontWeight: FontWeight.w600,
                  ),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              if (category != null) ...[
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 5),
                  child: separator,
                ),
                Flexible(
                  child: GestureDetector(
                    onTap: () {
                      final navigator = Navigator.of(context);
                      navigator.pop();
                      navigator.push(
                        InteractionPageRoute(
                          builder: (_) =>
                              CategoryTopicsPage(category: category),
                        ),
                      );
                    },
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        _buildCategoryDot(context, category),
                        const SizedBox(width: 4),
                        Flexible(
                          child: Text(
                            category.name,
                            style: theme.textTheme.labelSmall?.copyWith(
                              color: metaColor,
                              fontWeight: FontWeight.w500,
                            ),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ],
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 5),
                child: separator,
              ),
              RelativeTimeText(
                dateTime: topic.lastPostedAt,
                style: theme.textTheme.labelSmall?.copyWith(color: metaColor),
              ),
            ],
          ),
        ),
        if (topic.posters.length > 1) ...[
          const SizedBox(width: 8),
          _buildParticipantsStack(theme),
        ],
      ],
    );
  }

  Widget _buildParticipantsStack(ThemeData theme) {
    final participants = topic.posters.take(4).toList();
    return SizedBox(
      height: 18,
      width: 18 + (participants.length - 1) * 12,
      child: Stack(
        children: List.generate(participants.length, (index) {
          final poster = participants[index];
          String? avatarUrl;
          String fallback = '';
          if (poster.user != null) {
            avatarUrl = poster.user!.getAvatarUrl(size: 36);
            fallback = poster.user!.username;
          }
          return Positioned(
            left: index * 12.0,
            child: SmartAvatar(
              imageUrl: avatarUrl,
              radius: 9,
              fallbackText: fallback,
              border: Border.all(color: theme.colorScheme.surface, width: 1.5),
            ),
          );
        }),
      ),
    );
  }

  Widget _buildTagsLine(BuildContext context, ThemeData theme) {
    final metaColor = theme.colorScheme.onSurfaceVariant;
    final style = theme.textTheme.labelSmall?.copyWith(color: metaColor);
    final hashStyle = theme.textTheme.labelSmall?.copyWith(
      color: metaColor.withValues(alpha: 0.6),
    );
    return Wrap(
      spacing: 10,
      runSpacing: 4,
      children: [
        for (final tag in topic.tags)
          GestureDetector(
            onTap: () {
              final navigator = Navigator.of(context);
              navigator.pop();
              navigator.push(
                InteractionPageRoute(
                  builder: (_) => TagTopicsPage(tagName: tag.name),
                ),
              );
            },
            child: Text.rich(
              TextSpan(
                children: [
                  TextSpan(text: '#', style: hashStyle),
                  TextSpan(text: tag.name),
                ],
              ),
              style: style,
            ),
          ),
      ],
    );
  }

  Widget _buildStats(ThemeData theme) {
    final metaColor = theme.colorScheme.onSurfaceVariant;
    final statStyle = theme.textTheme.labelSmall?.copyWith(
      color: metaColor,
      fontWeight: FontWeight.w500,
    );
    final replies = (topic.postsCount - 1).clamp(0, 999999);

    Widget stat(IconData icon, int count) => Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(icon, size: 14, color: metaColor),
        const SizedBox(width: 3),
        Text(NumberUtils.formatCount(count), style: statStyle),
      ],
    );

    return Wrap(
      spacing: 14,
      runSpacing: 4,
      children: [
        stat(Symbols.chat_bubble_rounded, replies),
        stat(Symbols.favorite_border_rounded, topic.likeCount),
        stat(Symbols.visibility_rounded, topic.views),
      ],
    );
  }

  Widget _buildReadLaterButton(BuildContext context) {
    final isInReadLater = ref.watch(
      readLaterProvider.select((list) => list.any((e) => e.topicId == topic.id)),
    );
    return IconButton(
      onPressed: () {
        final notifier = ref.read(readLaterProvider.notifier);
        if (isInReadLater) {
          notifier.remove(topic.id);
          ToastService.showSuccess(S.current.feedSocialUx_readLaterRemoved);
          Navigator.of(context).pop();
        } else {
          final added = notifier.add(
            ReadLaterItem(
              topicId: topic.id,
              title: topic.title,
              scrollToPostNumber: topic.lastReadPostNumber,
              addedAt: DateTime.now(),
            ),
          );
          ToastService.showSuccess(
            added
                ? S.current.feedSocialUx_readLaterAdded
                : S.current.feedSocialUx_readLaterFull,
          );
          if (added) {
            Navigator.of(context).pop();
          }
        }
      },
      icon: Icon(
        Symbols.book_ribbon_rounded,
        size: 20,
        fill: isInReadLater ? 1 : 0,
      ),
      tooltip: isInReadLater
          ? context.l10n.topicDetail_removeFromReadLater
          : context.l10n.topicDetail_addToReadLater,
      visualDensity: VisualDensity.compact,
    );
  }

  Widget _buildBottomBar(BuildContext context, ThemeData theme) {
    final details = FilledButton.icon(
      style: _canReadLater
          ? FilledButton.styleFrom(
              padding: const EdgeInsets.symmetric(horizontal: 12),
            )
          : null,
      onPressed: () {
        Navigator.of(context).pop();
        widget.onOpen?.call();
      },
      icon: const Icon(Symbols.open_in_new_rounded, size: 18),
      label: Text(S.current.common_viewDetails),
    );

    return Container(
      padding: EdgeInsets.fromLTRB(_canReadLater ? 12 : 20, 8, 12, 8),
      decoration: BoxDecoration(
        color: theme.colorScheme.surfaceContainerLow,
        border: Border(
          top: BorderSide(
            color: theme.colorScheme.outlineVariant.withValues(alpha: 0.5),
          ),
        ),
      ),
      child: Row(
        children: [
          if (!_canReadLater) Expanded(child: _buildStats(theme)),
          IconButton(
            onPressed: () {
              final user = ref.read(currentUserProvider).value;
              final prefs = ref.read(preferencesProvider);
              final url = ShareUtils.buildShareUrl(
                path: ShareUtils.topicPath(topic.id),
                username: user?.username,
                anonymousShare: prefs.anonymousShare,
              );
              SharePlus.instance.share(ShareParams(text: url));
            },
            icon: const Icon(Symbols.share_rounded, size: 20),
            tooltip: S.current.common_share,
            visualDensity: VisualDensity.compact,
          ),
          if (_canReadLater) ...[
            _buildReadLaterButton(context),
            Expanded(
              child: Align(
                alignment: AlignmentDirectional.centerEnd,
                heightFactor: 1,
                child: details,
              ),
            ),
          ] else ...[
            const SizedBox(width: 4),
            details,
          ],
        ],
      ),
    );
  }

  Widget _buildCustomActions(BuildContext context, ThemeData theme) {
    return Material(
      color: theme.colorScheme.surface,
      shape: RoundedSuperellipseBorder(
        borderRadius: context.shapes.borderRadius(14),
      ),
      clipBehavior: Clip.antiAlias,
      elevation: 8,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: widget.actions!.asMap().entries.map((entry) {
          final index = entry.key;
          final action = entry.value;
          final color = action.color ?? theme.colorScheme.onSurface;
          return Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (index > 0)
                Divider(
                  height: 0.5,
                  thickness: 0.5,
                  color: theme.colorScheme.outlineVariant.withValues(
                    alpha: 0.4,
                  ),
                ),
              InkWell(
                onTap: () {
                  Navigator.of(context).pop();
                  action.onTap();
                },
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 16,
                    vertical: 12,
                  ),
                  child: Row(
                    children: [
                      Icon(action.icon, size: 20, color: color),
                      const SizedBox(width: 12),
                      Text(
                        action.label,
                        style: theme.textTheme.bodyMedium?.copyWith(
                          color: color,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ],
          );
        }).toList(),
      ),
    );
  }

  Widget _buildCategoryDot(BuildContext context, Category category) {
    final theme = Theme.of(context);
    return Container(
      width: 8,
      height: 8,
      decoration: ShapeDecoration(
        color: CategoryColorUtils.readableOn(
          CategoryColorUtils.category(category.color, theme),
          theme.brightness,
        ),
        shape: RoundedSuperellipseBorder(
          borderRadius: context.shapes.borderRadius(2),
        ),
      ),
    );
  }

  Category? _resolvePreviewCategory(Topic topic, Category? matched) {
    if (matched != null) return matched;
    final name = topic.categoryName?.trim();
    final slug = topic.categorySlug?.trim();
    if ((name == null || name.isEmpty) && (slug == null || slug.isEmpty)) {
      return null;
    }
    return Category(
      id: int.tryParse(topic.categoryId) ?? 0,
      name: (name == null || name.isEmpty) ? slug! : name,
      color: '64748B',
      textColor: 'FFFFFF',
      slug: slug ?? '',
    );
  }
}
