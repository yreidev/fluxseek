import 'package:app_icons/app_icons.dart';
import 'package:common_ui/common_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../models/category.dart';
import '../../models/search_result.dart';
import '../../providers/category_provider.dart';
import '../../utils/number_utils.dart';
import '../../utils/platform_utils.dart';
import '../../utils/responsive.dart';
import '../common/category_tags_line.dart';
import '../common/emoji_text.dart';
import '../common/relative_time_text.dart';
import '../common/smart_avatar.dart';

/// 搜索结果帖子卡片 — 与话题卡片同款的标题置顶布局：
/// 1. 标题（满宽，最多两行，支持搜索高亮）+ 右侧 `#楼层` 槽位
///    （可选）摘要 blurb（支持搜索高亮）
/// 2. 头像（32px，跨两行）+ 用户名 ······ 时间
/// 3.                       ▪分类 + 标签 ······ 统计
/// 无分类无标签时退化为单行署名：用户名 ······ 统计 + 时间
class SearchPostCard extends ConsumerWidget {
  final SearchPost post;
  final VoidCallback? onTap;
  final VoidCallback? onLongPress;

  const SearchPostCard({
    super.key,
    required this.post,
    this.onTap,
    this.onLongPress,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final topic = post.topic;

    final categoryMap = ref.watch(categoryMapProvider).value;
    final categoryId = topic?.categoryId;
    final Category? category = (categoryId != null && categoryMap != null)
        ? categoryMap[categoryId]
        : null;

    final titleStyle = theme.textTheme.bodyMedium?.copyWith(
      fontSize: 15,
      fontWeight: FontWeight.w600,
      height: 1.3,
      color: theme.colorScheme.onSurface,
    );
    final metaColor = theme.colorScheme.onSurfaceVariant.withValues(alpha: 0.8);
    final cardRadius = context.shapes.borderRadius(10);

    Widget card = Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: DecoratedBox(
        decoration: ShapeDecoration(
          color: PageBackgroundScope.contentColor(
            context,
            theme.cardTheme.color ?? theme.colorScheme.surfaceContainerLow,
          ),
          shape: RoundedSuperellipseBorder(borderRadius: cardRadius),
        ),
        child: Material(
          type: MaterialType.transparency,
          child: InkWell(
            customBorder: RoundedSuperellipseBorder(borderRadius: cardRadius),
            onTap: onTap,
            onLongPress: onLongPress,
            onSecondaryTap: PlatformUtils.isDesktop ? onLongPress : null,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  // 第 1 行：标题满宽置顶 + 右侧 #楼层 槽位
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(
                        child: _buildTopicTitle(
                          context,
                          post,
                          topic,
                          theme,
                          titleStyle,
                        ),
                      ),
                      if (post.postNumber > 1) ...[
                        const SizedBox(width: 6),
                        Container(
                          margin: const EdgeInsets.only(top: 1, left: 4),
                          padding: const EdgeInsets.symmetric(
                            horizontal: 6,
                            vertical: 2,
                          ),
                          decoration: ShapeDecoration(
                            color: theme.colorScheme.surfaceContainerHighest,
                            shape: RoundedSuperellipseBorder(
                              borderRadius: context.shapes.borderRadius(10),
                            ),
                          ),
                          child: Text(
                            '#${post.postNumber}',
                            style: theme.textTheme.labelSmall?.copyWith(
                              color: theme.colorScheme.onSurfaceVariant,
                              fontWeight: FontWeight.w500,
                              fontSize: 10,
                            ),
                          ),
                        ),
                      ],
                    ],
                  ),

                  // 摘要（支持搜索高亮，最多 2 行）
                  if (post.blurb.isNotEmpty) ...[
                    const SizedBox(height: 4),
                    _buildBlurb(context, post.blurb, theme),
                  ],
                  const SizedBox(height: 8),

                  // 第 2+3 行：32px 头像跨两行，右侧上下两行元信息；
                  // 无分类无标签时退化为单行署名
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.center,
                    children: [
                      SmartAvatar(
                        imageUrl: post.getAvatarUrl().isNotEmpty
                            ? post.getAvatarUrl(size: 64)
                            : null,
                        radius: 16,
                        fallbackText: post.username,
                        backgroundColor: theme.colorScheme.secondaryContainer,
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: LayoutBuilder(
                          builder: (context, constraints) {
                            final stats = _buildStatsCluster(
                              context,
                              topic,
                              constraints.maxWidth,
                            );
                            final hasCatTags =
                                category != null ||
                                (topic != null && topic.tags.isNotEmpty);
                            final catTags = hasCatTags
                                ? CategoryTagsLine(
                                    category: category,
                                    tags: topic?.tags ?? const [],
                                    metaColor: metaColor,
                                  )
                                : null;
                            final timeText = RelativeTimeText(
                              dateTime: post.createdAt,
                              style: theme.textTheme.labelSmall?.copyWith(
                                color: metaColor,
                              ),
                            );
                            final authorName = Text(
                              post.username,
                              style: theme.textTheme.labelSmall?.copyWith(
                                color: theme.colorScheme.onSurface.withValues(
                                  alpha: 0.85,
                                ),
                                fontWeight: FontWeight.w600,
                              ),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            );

                            if (catTags == null) {
                              return Row(
                                children: [
                                  Expanded(child: authorName),
                                  const SizedBox(width: 8),
                                  if (stats != null) ...[
                                    stats,
                                    const SizedBox(width: 10),
                                  ],
                                  timeText,
                                ],
                              );
                            }

                            return Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Row(
                                  children: [
                                    Expanded(child: authorName),
                                    const SizedBox(width: 8),
                                    timeText,
                                  ],
                                ),
                                const SizedBox(height: 2),
                                Row(
                                  children: [
                                    Expanded(child: catTags),
                                    if (stats != null) ...[
                                      const SizedBox(width: 8),
                                      stats,
                                    ],
                                  ],
                                ),
                              ],
                            );
                          },
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );

    if (!Responsive.isMobile(context)) {
      card = Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(
            maxWidth: Breakpoints.maxContentWidth,
          ),
          child: card,
        ),
      );
    }
    return card;
  }

  Widget _buildTopicTitle(
    BuildContext context,
    SearchPost post,
    SearchTopic? topic,
    ThemeData theme,
    TextStyle? titleStyle,
  ) {
    if (topic == null) return const SizedBox.shrink();

    if (post.topicTitleHeadline != null &&
        post.topicTitleHeadline!.isNotEmpty) {
      return _buildHighlightedTitle(
        context,
        post.topicTitleHeadline!,
        topic,
        theme,
        titleStyle,
      );
    }

    if (!topic.closed && !topic.archived) {
      return EmojiText(
        topic.title,
        style: titleStyle,
        maxLines: 2,
        overflow: TextOverflow.ellipsis,
      );
    }

    return Text.rich(
      TextSpan(
        style: titleStyle,
        children: [
          ..._buildTitleStateIcons(topic, theme),
          ...EmojiText.buildEmojiSpans(context, topic.title, titleStyle),
        ],
      ),
      maxLines: 2,
      overflow: TextOverflow.ellipsis,
    );
  }

  List<InlineSpan> _buildTitleStateIcons(SearchTopic topic, ThemeData theme) {
    return [
      if (topic.closed)
        WidgetSpan(
          alignment: PlaceholderAlignment.middle,
          child: Padding(
            padding: const EdgeInsets.only(right: 4),
            child: Icon(
              Symbols.lock_rounded,
              size: 15,
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
        ),
      if (topic.archived)
        WidgetSpan(
          alignment: PlaceholderAlignment.middle,
          child: Padding(
            padding: const EdgeInsets.only(right: 4),
            child: Icon(
              Symbols.archive_rounded,
              size: 15,
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
        ),
    ];
  }

  Widget _buildHighlightedTitle(
    BuildContext context,
    String headline,
    SearchTopic topic,
    ThemeData theme,
    TextStyle? style,
  ) {
    final spans = <InlineSpan>[..._buildTitleStateIcons(topic, theme)];
    final regex = RegExp(r'<span class="search-highlight">(.*?)</span>');
    final matches = regex.allMatches(headline);

    void addPlain(String html) => spans.addAll(
      EmojiText.buildEmojiSpans(
        context,
        html.replaceAll(RegExp(r'<[^>]*>'), ''),
        style,
      ),
    );

    if (matches.isEmpty) {
      addPlain(headline);
    } else {
      var lastEnd = 0;
      for (final match in matches) {
        if (match.start > lastEnd) {
          addPlain(headline.substring(lastEnd, match.start));
        }
        spans.add(
          TextSpan(
            text: match.group(1) ?? '',
            style: TextStyle(
              backgroundColor: theme.colorScheme.primaryContainer,
              color: theme.colorScheme.onPrimaryContainer,
              fontWeight: FontWeight.w500,
            ),
          ),
        );
        lastEnd = match.end;
      }
      if (lastEnd < headline.length) {
        addPlain(headline.substring(lastEnd));
      }
    }

    return Text.rich(
      TextSpan(style: style, children: spans),
      maxLines: 2,
      overflow: TextOverflow.ellipsis,
    );
  }

  Widget _buildBlurb(BuildContext context, String blurb, ThemeData theme) {
    final style = theme.textTheme.bodySmall?.copyWith(
      color: theme.colorScheme.onSurfaceVariant,
      height: 1.4,
    );

    final regex = RegExp(r'<span class="search-highlight">(.*?)</span>');
    final matches = regex.allMatches(blurb);

    if (matches.isEmpty) {
      final cleanText = blurb.replaceAll(RegExp(r'<[^>]*>'), '');
      return EmojiText(
        cleanText,
        style: style,
        maxLines: 2,
        overflow: TextOverflow.ellipsis,
      );
    }

    final spans = <InlineSpan>[];
    var lastEnd = 0;
    void addPlain(String html) => spans.addAll(
      EmojiText.buildEmojiSpans(
        context,
        html.replaceAll(RegExp(r'<[^>]*>'), ''),
        style,
      ),
    );

    for (final match in matches) {
      if (match.start > lastEnd) {
        addPlain(blurb.substring(lastEnd, match.start));
      }
      spans.add(
        TextSpan(
          text: match.group(1) ?? '',
          style: TextStyle(
            backgroundColor: theme.colorScheme.primaryContainer,
            color: theme.colorScheme.onPrimaryContainer,
            fontWeight: FontWeight.w500,
          ),
        ),
      );
      lastEnd = match.end;
    }

    if (lastEnd < blurb.length) {
      addPlain(blurb.substring(lastEnd));
    }

    return RichText(
      text: TextSpan(style: style, children: spans),
      maxLines: 2,
      overflow: TextOverflow.ellipsis,
    );
  }

  Widget? _buildStatsCluster(
    BuildContext context,
    SearchTopic? topic,
    double availableWidth,
  ) {
    final replies = topic != null ? (topic.postsCount - 1).clamp(0, 999999) : 0;
    final showViews = availableWidth >= 460 && topic != null && topic.views > 0;

    final children = <Widget>[
      if (showViews)
        _buildStat(context, Symbols.visibility_rounded, topic.views),
      if (post.likeCount > 0)
        _buildStat(context, Symbols.favorite_border_rounded, post.likeCount),
      if (replies > 0)
        _buildStat(context, Symbols.chat_bubble_rounded, replies),
    ];
    if (children.isEmpty) return null;

    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        for (var i = 0; i < children.length; i++) ...[
          if (i > 0) const SizedBox(width: 10),
          children[i],
        ],
      ],
    );
  }

  Widget _buildStat(BuildContext context, IconData icon, int count) {
    final theme = Theme.of(context);
    final color = theme.colorScheme.onSurfaceVariant.withValues(alpha: 0.75);
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(icon, size: 13, color: color),
        const SizedBox(width: 3),
        Text(
          NumberUtils.formatCount(count),
          style: theme.textTheme.labelSmall?.copyWith(color: color),
        ),
      ],
    );
  }
}
