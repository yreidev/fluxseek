import 'dart:async';
import 'dart:collection';

import 'package:app_icons/app_icons.dart';
import 'package:common_ui/common_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:m3e_ui/m3e_ui.dart' show SegmentedCardItem;
import 'package:material_ui/material_ui.dart';

import '../../models/category.dart';
import '../../models/topic.dart';
import '../../providers/nodeseek_providers.dart';
import '../../providers/theme_provider.dart';
import '../../services/app_cache_manager.dart';
import '../../theme/app_colors.dart';
import '../../utils/font_awesome_helper.dart';
import '../../utils/number_utils.dart';
import '../../utils/platform_utils.dart';
import '../../utils/url_helper.dart';
import '../common/category_tags_line.dart';
import '../common/emoji_text.dart';
import '../common/relative_time_text.dart';
import '../common/smart_animated_image.dart';
import '../common/smart_avatar.dart';
import 'pinned_topics_header.dart';
import 'topic_expandable_excerpt.dart';
import 'topic_item_builder.dart' show TopicGroupSlot;

Widget _withDesktopTertiaryTap(Widget child, VoidCallback? onMiddleClick) {
  if (!PlatformUtils.isDesktop || onMiddleClick == null) return child;
  return GestureDetector(onTertiaryTapUp: (_) => onMiddleClick(), child: child);
}

Widget _clipCardIfNeeded({
  required Widget child,
  required BorderRadius borderRadius,
  required bool shouldClip,
}) {
  if (!shouldClip) return child;
  return ClipRSuperellipse(borderRadius: borderRadius, child: child);
}

/// 图标内联进段落：WidgetSpan 行中线对齐的单字形 Text。
InlineSpan _iconGlyphSpan(
  BuildContext context,
  IconData icon, {
  required double size,
  required Color color,
  double gap = 0,
  TextStyle? textStyle,
}) {
  final iconTheme = IconTheme.of(context);
  return WidgetSpan(
    alignment: PlaceholderAlignment.middle,
    style: textStyle,
    child: Text(
      String.fromCharCode(icon.codePoint),
      style: TextStyle(
        fontFamily: icon.fontFamily,
        package: icon.fontPackage,
        fontSize: size,
        color: color,
        letterSpacing: gap,
        height: 1.0,
        fontVariations: appIconFontVariations(iconTheme),
      ),
    ),
  );
}

/// 话题卡交互面（公共）：桌面 = Material + InkWell（hover/水波纹/右键/中键），
/// 移动 = 灰底按压面 + 250ms 预览意图预加载。
class TopicCardInteractiveSurface extends StatelessWidget {
  const TopicCardInteractiveSurface({
    super.key,
    required this.borderRadius,
    required this.child,
    this.onTap,
    this.onLongPress,
    this.onMiddleClick,
    this.onPreviewIntent,
  });

  final BorderRadius borderRadius;
  final Widget child;
  final VoidCallback? onTap;
  final VoidCallback? onLongPress;
  final VoidCallback? onMiddleClick;

  /// 预览意图出现时的回调（预加载正文）：移动端 = 按住不动 250ms；
  /// 桌面端 = 右键按下。与 [onLongPress] 成对使用。
  final VoidCallback? onPreviewIntent;

  @override
  Widget build(BuildContext context) {
    if (!PlatformUtils.isDesktop) {
      return _MobileTopicTapSurface(
        borderRadius: borderRadius,
        onTap: onTap,
        onLongPress: onLongPress,
        onPreviewIntent: onPreviewIntent,
        child: child,
      );
    }

    return Material(
      type: MaterialType.transparency,
      child: _withDesktopTertiaryTap(
        InkWell(
          customBorder: RoundedSuperellipseBorder(borderRadius: borderRadius),
          splashFactory: InkSplash.splashFactory,
          onTap: onTap,
          onLongPress: onLongPress,
          onSecondaryTap: onLongPress,
          onSecondaryTapDown: onPreviewIntent == null
              ? null
              : (_) => onPreviewIntent!(),
          child: child,
        ),
        onMiddleClick,
      ),
    );
  }
}

class _MobileTopicTapSurface extends StatefulWidget {
  const _MobileTopicTapSurface({
    required this.borderRadius,
    required this.child,
    this.onTap,
    this.onLongPress,
    this.onPreviewIntent,
  });

  final BorderRadius borderRadius;
  final Widget child;
  final VoidCallback? onTap;
  final VoidCallback? onLongPress;
  final VoidCallback? onPreviewIntent;

  @override
  State<_MobileTopicTapSurface> createState() => _MobileTopicTapSurfaceState();
}

class _MobileTopicTapSurfaceState extends State<_MobileTopicTapSurface> {
  bool _pressed = false;
  Timer? _previewIntentTimer;

  void _armPreviewIntent() {
    if (widget.onPreviewIntent == null) return;
    _previewIntentTimer?.cancel();
    _previewIntentTimer = Timer(
      const Duration(milliseconds: 250),
      widget.onPreviewIntent!,
    );
  }

  void _cancelPreviewIntent() {
    _previewIntentTimer?.cancel();
    _previewIntentTimer = null;
  }

  @override
  void dispose() {
    _cancelPreviewIntent();
    super.dispose();
  }

  void _setPressed(bool value) {
    if (_pressed == value || !mounted) return;
    setState(() => _pressed = value);
  }

  void _handleTap() {
    Feedback.forTap(context);
    widget.onTap?.call();
  }

  void _handleLongPress() {
    Feedback.forLongPress(context);
    _setPressed(false);
    widget.onLongPress?.call();
  }

  @override
  Widget build(BuildContext context) {
    final overlayColor = Theme.of(
      context,
    ).colorScheme.onSurface.withValues(alpha: 0.06);
    return Semantics(
      onTap: widget.onTap == null ? null : _handleTap,
      onLongPress: widget.onLongPress == null ? null : _handleLongPress,
      child: Listener(
        onPointerUp: (_) => _setPressed(false),
        onPointerCancel: (_) => _setPressed(false),
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          excludeFromSemantics: true,
          onTapDown: (_) {
            _setPressed(true);
            _armPreviewIntent();
          },
          onTapCancel: () {
            _setPressed(false);
            _cancelPreviewIntent();
          },
          onTapUp: (_) {
            _setPressed(false);
            _cancelPreviewIntent();
          },
          onTap: widget.onTap == null ? null : _handleTap,
          onLongPressStart: widget.onLongPress == null
              ? null
              : (_) => _setPressed(true),
          onLongPress: widget.onLongPress == null ? null : _handleLongPress,
          onLongPressEnd: widget.onLongPress == null
              ? null
              : (_) => _setPressed(false),
          child: DecoratedBox(
            decoration: ShapeDecoration(
              color: _pressed ? overlayColor : Colors.transparent,
              shape: RoundedSuperellipseBorder(
                borderRadius: widget.borderRadius,
              ),
            ),
            child: widget.child,
          ),
        ),
      ),
    );
  }
}

/// 话题卡片组件 — 标题置顶布局：
/// 1. 标题（满宽，最多两行，未读加粗）+ 右侧未读槽位（数字徽章 / 7px 蓝点）
///    （可选）详情摘要（middleWidget / TopicExpandableExcerpt）
/// 2. 头像（inline: 32px 跨两行；column: 40px 独立左列）+ 昵称 ······ 时间
/// 3. ▪分类 + #标签 ······ 统计（👁/❤/💬）
class TopicCard extends ConsumerWidget {
  final Topic topic;
  final VoidCallback? onTap;
  final VoidCallback? onLongPress;
  final VoidCallback? onPreviewIntent;
  final VoidCallback? onMiddleClick;
  final bool isSelected;
  final Color? highlightColor;
  final Widget? topWidget;
  final Widget? middleWidget;
  final Widget? bottomWidget;
  final bool showAvatar;
  final TopicCardDisplayConfig? displayConfig;
  final Map<int, Category>? categoryMap;
  final double? statsAvailableWidth;
  final List<String> imageUrls;
  final bool enableImageStrip;
  final bool allowImageFetch;
  final Future<List<String>> Function(int topicId)? onFetchImages;

  const TopicCard({
    super.key,
    required this.topic,
    this.onTap,
    this.onLongPress,
    this.onPreviewIntent,
    this.onMiddleClick,
    this.isSelected = false,
    this.highlightColor,
    this.topWidget,
    this.middleWidget,
    this.bottomWidget,
    this.showAvatar = true,
    this.displayConfig,
    this.categoryMap,
    this.statsAvailableWidth,
    this.imageUrls = const [],
    this.enableImageStrip = false,
    this.allowImageFetch = false,
    this.onFetchImages,
  });

  static final RegExp _htmlTagRegex = RegExp(r'<[^>]*>');
  static final RegExp _whitespaceRegex = RegExp(r'\s+');
  static const int _maxExcerptCacheEntries = 128;
  static final LinkedHashMap<String, String> _plainExcerptCache =
      LinkedHashMap<String, String>();

  /// 判断当前配置与 URL 是否启用动态头像渲染。
  static bool shouldUseAnimatedAvatar({
    required TopicCardDisplayConfig config,
    required String imageUrl,
  }) {
    if (!config.animatedAvatar || imageUrl.isEmpty) return false;
    final lower = imageUrl.toLowerCase();
    final path = Uri.tryParse(lower)?.path ?? lower;
    return path.endsWith('.gif') ||
        path.endsWith('.webp') ||
        path.endsWith('.apng');
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final TopicCardDisplayConfig config =
        displayConfig ??
        ref.watch(themeProvider.select((s) => s.topicCardConfig));
    final isUnread = topic.unseen || topic.unread > 0;
    final isFullyRead =
        !topic.unseen && topic.unread == 0 && topic.lastReadPostNumber != null;

    final titleColor = isFullyRead
        ? cs.onSurfaceVariant.withValues(alpha: 0.75)
        : cs.onSurface;
    final metaColor = cs.onSurfaceVariant.withValues(
      alpha: isFullyRead ? 0.6 : 0.8,
    );
    final unreadIndicator = _buildUnreadIndicator(context);

    final effectiveCategoryMap =
        categoryMap ?? ref.watch(categoryMapProvider).value;
    final category = _resolveTopicCategory(topic, effectiveCategoryMap);

    final titleStyle = theme.textTheme.bodyMedium?.copyWith(
      fontSize: config.titleFontSize,
      fontWeight: isFullyRead ? FontWeight.w500 : FontWeight.w600,
      height: 1.3,
      color: titleColor,
    );

    final cardRadius = context.shapes.borderRadius(10);
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: _clipCardIfNeeded(
        borderRadius: cardRadius,
        shouldClip: topWidget != null,
        child: DecoratedBox(
          decoration: ShapeDecoration(
            color: isSelected
                ? cs.primaryContainer.withValues(alpha: 0.4)
                : (highlightColor ??
                      PageBackgroundScope.contentColor(
                        context,
                        theme.cardTheme.color ?? cs.surfaceContainerLow,
                      )),
            shape: RoundedSuperellipseBorder(
              borderRadius: cardRadius,
              side: isSelected
                  ? BorderSide(color: cs.primary.withValues(alpha: 0.5))
                  : BorderSide.none,
            ),
          ),
          child: TopicCardInteractiveSurface(
            borderRadius: cardRadius,
            onTap: onTap,
            onLongPress: onLongPress,
            onPreviewIntent: onPreviewIntent,
            onMiddleClick: onMiddleClick,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                ?topWidget,
                Padding(
                  padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
                  child: _buildNormalBody(
                    context,
                    config: config,
                    titleStyle: titleStyle,
                    titleColor: titleColor,
                    metaColor: metaColor,
                    isUnread: isUnread,
                    isFullyRead: isFullyRead,
                    unreadIndicator: unreadIndicator,
                    category: category,
                  ),
                ),
                if (bottomWidget != null)
                  Padding(
                    padding: EdgeInsets.fromLTRB(
                      showAvatar &&
                              config.avatarLayout ==
                                  TopicCardAvatarLayout.column
                          ? 62
                          : 12,
                      0,
                      12,
                      10,
                    ),
                    child: bottomWidget!,
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildNormalBody(
    BuildContext context, {
    required TopicCardDisplayConfig config,
    required TextStyle? titleStyle,
    required Color titleColor,
    required Color metaColor,
    required bool isUnread,
    required bool isFullyRead,
    required Widget? unreadIndicator,
    required Category? category,
  }) {
    // 第 1 行：满宽标题置顶 + 右上角未读槽位（数字徽章 / 7px 蓝点）
    final titleRow = Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Expanded(
          child: _buildTitleText(
            context,
            style: titleStyle,
            titleColor: titleColor,
            isFullyRead: isFullyRead,
          ),
        ),
        if (unreadIndicator != null) ...[
          const SizedBox(width: 6),
          Padding(
            padding: EdgeInsets.only(top: topic.unread > 0 ? 0 : 5),
            child: unreadIndicator,
          ),
        ],
      ],
    );

    final plainExcerpt = config.showExcerpt ? _plainExcerpt(topic.excerpt) : '';
    final effectiveMiddle =
        middleWidget ??
        (plainExcerpt.isNotEmpty || (enableImageStrip && imageUrls.isNotEmpty)
            ? TopicExpandableExcerpt(
                text: plainExcerpt,
                topicId: topic.id,
                maxCollapsedLines: config.maxCollapsedLines,
                dimmed: isFullyRead,
                imageUrls: imageUrls,
                enableImageStrip: enableImageStrip,
                allowFetch: allowImageFetch,
                onFetchImages: onFetchImages,
              )
            : null);

    Widget metadata({required bool withAvatarInline}) {
      Widget block(double availableWidth) => _buildMetadataBlock(
        context,
        config: config,
        category: category,
        metaColor: metaColor,
        isUnread: isUnread,
        isFullyRead: isFullyRead,
        availableWidth: availableWidth,
      );
      final meta = statsAvailableWidth != null
          ? block(statsAvailableWidth!)
          : LayoutBuilder(
              builder: (context, constraints) => block(constraints.maxWidth),
            );
      if (!withAvatarInline) return meta;
      // 第 2+3 行：32px 头像跨两行，右侧上下两行元信息
      return Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          _buildOriginalPosterAvatar(
            context,
            config: config,
            radius: 16,
            dimmed: isFullyRead,
          ),
          const SizedBox(width: 8),
          Expanded(child: meta),
        ],
      );
    }

    final useColumnAvatar =
        showAvatar && config.avatarLayout == TopicCardAvatarLayout.column;
    final useInlineAvatar =
        showAvatar && config.avatarLayout == TopicCardAvatarLayout.inline;

    final content = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        titleRow,
        if (effectiveMiddle != null) ...[
          const SizedBox(height: 4),
          effectiveMiddle,
        ],
        const SizedBox(height: 8),
        metadata(withAvatarInline: useInlineAvatar),
      ],
    );

    if (!useColumnAvatar) return content;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _buildOriginalPosterAvatar(
          context,
          config: config,
          radius: 20,
          dimmed: isFullyRead,
        ),
        const SizedBox(width: 10),
        Expanded(child: content),
      ],
    );
  }

  Widget _buildMetadataBlock(
    BuildContext context, {
    required TopicCardDisplayConfig config,
    required Category? category,
    required Color metaColor,
    required bool isUnread,
    required bool isFullyRead,
    required double availableWidth,
  }) {
    final theme = Theme.of(context);
    final stats = _buildStatsCluster(
      context,
      availableWidth,
      config: config,
      dim: isFullyRead,
    );
    final catTags = _buildCategoryTagsLine(
      category,
      metaColor,
      showTags: config.showTags,
      dim: isFullyRead,
    );
    final timeText = RelativeTimeText(
      dateTime: topic.lastPostedAt,
      style: theme.textTheme.labelSmall?.copyWith(
        color: isUnread ? theme.colorScheme.primary : metaColor,
      ),
    );
    final authorName = config.showAuthor
        ? _buildAuthorName(context, metaColor, isFullyRead: isFullyRead)
        : null;

    if (authorName == null || catTags == null) {
      final leftBlock = authorName ?? catTags;
      return Row(
        children: [
          Expanded(child: leftBlock ?? const SizedBox.shrink()),
          const SizedBox(width: 8),
          if (stats != null) ...[stats, const SizedBox(width: 10)],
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
            if (stats != null) ...[const SizedBox(width: 8), stats],
          ],
        ),
      ],
    );
  }

  Widget _buildTitleText(
    BuildContext context, {
    required TextStyle? style,
    required Color titleColor,
    required bool isFullyRead,
  }) {
    final needsRichText =
        topic.closed ||
        topic.hasAcceptedAnswer ||
        topic.canHaveAnswer ||
        topic.title.contains(':');
    if (!needsRichText) {
      return Text(
        topic.title,
        style: style,
        maxLines: 2,
        overflow: TextOverflow.ellipsis,
      );
    }

    final theme = Theme.of(context);
    return Text.rich(
      TextSpan(
        style: style,
        children: [
          if (topic.closed)
            _iconGlyphSpan(
              context,
              Symbols.lock_rounded,
              size: 15,
              color: titleColor,
              gap: 4,
            ),
          if (topic.hasAcceptedAnswer)
            _iconGlyphSpan(
              context,
              Symbols.check_box_rounded,
              size: 15,
              color: isFullyRead
                  ? context.appColors.green.withValues(alpha: 0.5)
                  : context.appColors.green,
              gap: 4,
            )
          else if (topic.canHaveAnswer)
            _iconGlyphSpan(
              context,
              Symbols.check_box_outline_blank_rounded,
              size: 15,
              color: theme.colorScheme.outline,
              gap: 4,
            ),
          ...EmojiText.buildEmojiSpans(context, topic.title, style),
        ],
      ),
      maxLines: 2,
      overflow: TextOverflow.ellipsis,
    );
  }

  Widget _buildAuthorName(
    BuildContext context,
    Color metaColor, {
    required bool isFullyRead,
  }) {
    final theme = Theme.of(context);
    final name = _resolveAuthorName(topic) ?? '';
    return Text(
      name,
      style: theme.textTheme.labelSmall?.copyWith(
        color: isFullyRead
            ? metaColor
            : theme.colorScheme.onSurface.withValues(alpha: 0.85),
        fontWeight: isFullyRead ? null : FontWeight.w600,
      ),
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
    );
  }

  Widget? _buildCategoryTagsLine(
    Category? category,
    Color metaColor, {
    bool showTags = true,
    bool dim = false,
  }) {
    final tags = showTags ? topic.tags : const <Tag>[];
    if (category == null && tags.isEmpty) return null;
    return CategoryTagsLine(
      category: category,
      tags: tags,
      metaColor: metaColor,
      opacityFactor: dim ? 0.55 : 1.0,
    );
  }

  /// 右上角未读槽位：数字徽章（unread）→ 7px 蓝点（unseen）→ null（不占位）
  Widget? _buildUnreadIndicator(BuildContext context) {
    final theme = Theme.of(context);
    if (topic.unread > 0) {
      return Container(
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
        decoration: ShapeDecoration(
          color: theme.colorScheme.primary,
          shape: RoundedSuperellipseBorder(
            borderRadius: context.shapes.borderRadius(10),
          ),
        ),
        child: Text(
          '${topic.unread}',
          style: theme.textTheme.labelSmall?.copyWith(
            color: theme.colorScheme.onPrimary,
            fontWeight: FontWeight.w500,
          ),
        ),
      );
    }
    if (topic.unseen) {
      return Container(
        width: 7,
        height: 7,
        decoration: BoxDecoration(
          color: theme.colorScheme.primary,
          shape: BoxShape.circle,
        ),
      );
    }
    return null;
  }

  /// 第 3 行右侧统计簇：👁浏览、❤点赞、💬回复（热度色）
  Widget? _buildStatsCluster(
    BuildContext context,
    double availableWidth, {
    required TopicCardDisplayConfig config,
    bool dim = false,
  }) {
    final showLikes =
        config.showLikes && availableWidth >= 300 && topic.likeCount > 0;
    final showViews =
        config.showViews && availableWidth >= 460 && topic.views > 0;
    final replies = (topic.postsCount - 1).clamp(0, 999999);
    final showReplies = config.showReplies && replies > 0;
    final heatColor = _replyHeatColor(topic);

    final children = <Widget>[
      if (showViews)
        _buildStat(context, Symbols.visibility_rounded, topic.views, dim: dim),
      if (showLikes)
        _buildStat(
          context,
          Symbols.favorite_border_rounded,
          topic.likeCount,
          dim: dim,
        ),
      if (showReplies)
        _buildStat(
          context,
          Symbols.chat_bubble_rounded,
          replies,
          color: heatColor,
          bold: heatColor != null,
          dim: dim,
        ),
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

  double _heatRatio(Topic topic) {
    if (topic.postsCount < 10) return 0;
    return topic.likeCount / topic.postsCount;
  }

  Color? _replyHeatColor(Topic topic) {
    final ratio = _heatRatio(topic);
    if (ratio > 2.0) return const Color(0xFFFE7A15);
    if (ratio > 1.0) return const Color(0xFFCF7721);
    if (ratio > 0.5) return const Color(0xFF9B764F);
    return null;
  }

  Widget _buildStat(
    BuildContext context,
    IconData icon,
    int count, {
    Color? color,
    bool bold = false,
    bool dim = false,
  }) {
    final theme = Theme.of(context);
    var effectiveColor =
        color ?? theme.colorScheme.onSurfaceVariant.withValues(alpha: 0.75);
    if (dim) {
      effectiveColor = effectiveColor.withValues(
        alpha: effectiveColor.a * 0.55,
      );
    }
    return Text.rich(
      TextSpan(
        children: [
          _iconGlyphSpan(
            context,
            icon,
            size: 13,
            color: effectiveColor,
            gap: 3,
            textStyle: theme.textTheme.labelSmall,
          ),
          TextSpan(
            text: NumberUtils.formatCount(count),
            style: theme.textTheme.labelSmall?.copyWith(
              color: effectiveColor,
              fontWeight: bold ? FontWeight.w600 : null,
            ),
          ),
        ],
      ),
    );
  }

  /// 构建楼主头像（inline = 32px 跨署名两行；column = 40px 独立左列）。
  Widget _buildOriginalPosterAvatar(
    BuildContext context, {
    required TopicCardDisplayConfig config,
    double radius = 16,
    bool dimmed = false,
  }) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    String? avatarUrl;
    String fallback = '';
    bool hasTemplate = false;

    if (topic.posters.isNotEmpty && topic.posters.first.user != null) {
      final op = topic.posters.first.user!;
      hasTemplate = op.avatarTemplate.isNotEmpty;
      avatarUrl = hasTemplate ? op.getAvatarUrl(size: (radius * 4).round()) : '';
      fallback = op.username;
    } else if (topic.lastPosterUsername != null &&
        topic.lastPosterUsername!.isNotEmpty) {
      fallback = topic.lastPosterUsername!;
    } else {
      return SizedBox(width: radius * 2, height: radius * 2);
    }

    final url = avatarUrl ?? '';
    final useAnimated = shouldUseAnimatedAvatar(config: config, imageUrl: url);

    Widget avatar;
    if (useAnimated) {
      avatar = ClipOval(
        child: SizedBox(
          width: radius * 2,
          height: radius * 2,
          child: SmartAnimatedImage(
            url: url,
            width: radius * 2,
            height: radius * 2,
            fit: BoxFit.cover,
            cacheManager: AppCacheManager(),
            errorBuilder: (_, _, _) => SmartAvatar(
              imageUrl: '',
              radius: radius,
              fallbackText: fallback,
              backgroundColor: cs.secondaryContainer,
              foregroundColor: cs.onSecondaryContainer,
            ),
          ),
        ),
      );
    } else {
      avatar = TickerMode(
        enabled: config.animatedAvatar,
        child: SmartAvatar(
          imageUrl: url,
          radius: radius,
          fallbackText: fallback,
          backgroundColor: hasTemplate ? null : cs.secondaryContainer,
          foregroundColor: hasTemplate ? null : cs.onSecondaryContainer,
        ),
      );
    }

    if (!dimmed) return avatar;
    return Stack(
      alignment: Alignment.center,
      children: [
        avatar,
        IgnorePointer(
          child: Container(
            width: radius * 2,
            height: radius * 2,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: cs.surface.withValues(alpha: 0.4),
            ),
          ),
        ),
      ],
    );
  }

  String? _resolveAuthorName(Topic topic) {
    if (topic.posters.isNotEmpty) {
      final username = topic.posters.first.user?.username.trim();
      if (username != null && username.isNotEmpty) return username;
    }
    final lastPoster = topic.lastPosterUsername?.trim();
    if (lastPoster != null && lastPoster.isNotEmpty) return lastPoster;
    return null;
  }

  static String _plainExcerpt(String? raw) {
    if (raw == null || raw.isEmpty) return '';
    final cached = _plainExcerptCache.remove(raw);
    if (cached != null) {
      _plainExcerptCache[raw] = cached;
      return cached;
    }
    final cleaned = raw
        .replaceAll(_htmlTagRegex, ' ')
        .replaceAll('&hellip;', '…')
        .replaceAll('&amp;', '&')
        .replaceAll('&lt;', '<')
        .replaceAll('&gt;', '>')
        .replaceAll('&quot;', '"')
        .replaceAll('&#39;', "'")
        .replaceAll(_whitespaceRegex, ' ')
        .trim();
    _plainExcerptCache[raw] = cleaned;
    while (_plainExcerptCache.length > _maxExcerptCacheEntries) {
      _plainExcerptCache.remove(_plainExcerptCache.keys.first);
    }
    return cleaned;
  }
}

/// 紧凑型话题卡片 - 用于置顶话题与融合分段置顶组
class CompactTopicCard extends ConsumerWidget {
  final Topic topic;
  final VoidCallback? onTap;
  final VoidCallback? onMiddleClick;
  final VoidCallback? onLongPress;
  final VoidCallback? onPreviewIntent;
  final bool isSelected;
  final Color? highlightColor;
  final Map<int, Category>? categoryMap;

  /// 在置顶分组里的位置；为 null 时是普通紧凑卡
  final TopicGroupSlot? group;

  const CompactTopicCard({
    super.key,
    required this.topic,
    this.onTap,
    this.onMiddleClick,
    this.onLongPress,
    this.onPreviewIntent,
    this.isSelected = false,
    this.highlightColor,
    this.categoryMap,
    this.group,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final isUnread = topic.unseen || topic.unread > 0;

    final effectiveCategoryMap =
        categoryMap ?? ref.watch(categoryMapProvider).value;
    final category = _resolveTopicCategory(topic, effectiveCategoryMap);

    IconData? faIcon = FontAwesomeHelper.getIcon(category?.icon);
    String? logoUrl = category?.uploadedLogo;

    if (faIcon == null &&
        (logoUrl == null || logoUrl.isEmpty) &&
        category?.parentCategoryId != null) {
      final parent = effectiveCategoryMap?[category!.parentCategoryId];
      faIcon = FontAwesomeHelper.getIcon(parent?.icon);
      logoUrl = parent?.uploadedLogo;
    }

    final group = this.group;
    final grouped = group != null;
    final cardRadius = group != null
        ? SegmentedCardItem.borderRadiusOf(
            context,
            index: group.index,
            count: group.count,
            outerRadius: PinnedTopicsGroup.outerRadius,
            innerRadius: PinnedTopicsGroup.innerRadius,
          )
        : context.shapes.borderRadius(10);
    final compactTitleStyle =
        (grouped ? theme.textTheme.bodyMedium : theme.textTheme.labelMedium)
            ?.copyWith(
              fontWeight: isUnread ? FontWeight.w500 : FontWeight.w400,
              color: isUnread
                  ? theme.colorScheme.onSurface
                  : theme.colorScheme.onSurfaceVariant,
            );
    final needsRichTitle =
        category != null ||
        topic.closed ||
        topic.hasAcceptedAnswer ||
        topic.canHaveAnswer ||
        topic.title.contains(':');
    final selectedColor = theme.colorScheme.primaryContainer.withValues(
      alpha: 0.4,
    );
    final selectedSide = BorderSide(
      color: theme.colorScheme.primary.withValues(alpha: 0.5),
    );
    final surface = TopicCardInteractiveSurface(
      borderRadius: cardRadius,
      onTap: onTap,
      onLongPress: onLongPress,
      onPreviewIntent: onPreviewIntent,
      onMiddleClick: onMiddleClick,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          ConstrainedBox(
            constraints: BoxConstraints(minHeight: grouped ? 52 : 0),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
              child: Row(
                children: [
                  Expanded(
                    child: needsRichTitle
                        ? Text.rich(
                            TextSpan(
                              style: compactTitleStyle,
                              children: [
                                if (category != null)
                                  WidgetSpan(
                                    alignment: PlaceholderAlignment.middle,
                                    child: ExcludeSemantics(
                                      child: Padding(
                                        key: ValueKey(
                                          'topic-category-inline-${topic.id}',
                                        ),
                                        padding:
                                            const EdgeInsetsDirectional.only(
                                              end: 8,
                                            ),
                                        child: _buildCategoryIcon(
                                          context,
                                          category,
                                          faIcon,
                                          logoUrl,
                                        ),
                                      ),
                                    ),
                                  ),
                                if (topic.closed)
                                  _iconGlyphSpan(
                                    context,
                                    Symbols.lock_rounded,
                                    size: 12,
                                    color: isUnread
                                        ? theme.colorScheme.onSurface
                                        : theme.colorScheme.onSurfaceVariant,
                                    gap: 3,
                                  ),
                                if (topic.hasAcceptedAnswer)
                                  _iconGlyphSpan(
                                    context,
                                    Symbols.check_box_rounded,
                                    size: 12,
                                    color: context.appColors.green,
                                    gap: 3,
                                  )
                                else if (topic.canHaveAnswer)
                                  _iconGlyphSpan(
                                    context,
                                    Symbols.check_box_outline_blank_rounded,
                                    size: 12,
                                    color: theme.colorScheme.outline,
                                    gap: 3,
                                  ),
                                ...EmojiText.buildEmojiSpans(
                                  context,
                                  topic.title,
                                  compactTitleStyle,
                                ),
                              ],
                            ),
                            maxLines: grouped ? 2 : 1,
                            overflow: TextOverflow.ellipsis,
                          )
                        : Text(
                            topic.title,
                            style: compactTitleStyle,
                            maxLines: grouped ? 2 : 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                  ),
                  const SizedBox(width: 8),
                  if (topic.unread > 0)
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 6,
                        vertical: 2,
                      ),
                      decoration: ShapeDecoration(
                        color: theme.colorScheme.primaryContainer.withValues(
                          alpha: 0.7,
                        ),
                        shape: RoundedSuperellipseBorder(
                          borderRadius: context.shapes.borderRadius(10),
                        ),
                      ),
                      child: Text(
                        '${topic.unread}',
                        style: theme.textTheme.labelSmall?.copyWith(
                          color: theme.colorScheme.onPrimaryContainer,
                          fontWeight: FontWeight.w500,
                          fontSize: 10,
                        ),
                      ),
                    )
                  else if (topic.postsCount > 1)
                    Text.rich(
                      TextSpan(
                        children: [
                          _iconGlyphSpan(
                            context,
                            Symbols.chat_bubble_rounded,
                            size: 12,
                            color: theme.colorScheme.outline.withValues(
                              alpha: 0.7,
                            ),
                            gap: 2,
                            textStyle: theme.textTheme.labelSmall?.copyWith(
                              fontSize: 10,
                            ),
                          ),
                          TextSpan(
                            text: '${topic.postsCount - 1}',
                            style: theme.textTheme.labelSmall?.copyWith(
                              color: theme.colorScheme.outline.withValues(
                                alpha: 0.7,
                              ),
                              fontSize: 10,
                            ),
                          ),
                        ],
                      ),
                    ),
                ],
              ),
            ),
          ),
        ],
      ),
    );

    if (group != null) {
      return Padding(
        padding: EdgeInsets.only(
          bottom: group.index == group.count - 1
              ? PinnedTopicsGroup.trailingGap
              : 0,
        ),
        child: SegmentedCardItem(
          index: group.index,
          count: group.count,
          outerRadius: PinnedTopicsGroup.outerRadius,
          innerRadius: PinnedTopicsGroup.innerRadius,
          gap: PinnedTopicsGroup.gap,
          color: isSelected
              ? selectedColor
              : highlightColor ??
                    (PageBackgroundScope.isActive(context)
                        ? Colors.transparent
                        : null),
          side: isSelected ? selectedSide : BorderSide.none,
          child: surface,
        ),
      );
    }

    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: DecoratedBox(
        decoration: ShapeDecoration(
          color: isSelected
              ? selectedColor
              : highlightColor ??
                    PageBackgroundScope.contentColor(
                      context,
                      theme.colorScheme.surfaceContainerLow.withValues(
                        alpha: 0.5,
                      ),
                    ),
          shape: RoundedSuperellipseBorder(
            borderRadius: cardRadius,
            side: isSelected ? selectedSide : BorderSide.none,
          ),
        ),
        child: surface,
      ),
    );
  }

  Widget _buildCategoryIcon(
    BuildContext context,
    Category category,
    IconData? icon,
    String? logoUrl,
  ) {
    final color = CategoryColorUtils.category(
      category.color,
      Theme.of(context),
    );
    if (icon != null) {
      return Icon(icon, size: 12, color: color);
    }
    if (logoUrl != null && logoUrl.isNotEmpty) {
      return Image(
        image: appImageProvider(UrlHelper.resolveUrlWithCdn(logoUrl)),
        width: 12,
        height: 12,
        fit: BoxFit.contain,
        errorBuilder: (context, error, stackTrace) =>
            _buildCategoryDot(context, category),
      );
    }
    return _buildCategoryDot(context, category);
  }

  Widget _buildCategoryDot(BuildContext context, Category category) {
    return Container(
      width: 6,
      height: 6,
      decoration: BoxDecoration(
        color: CategoryColorUtils.category(category.color, Theme.of(context)),
        shape: BoxShape.circle,
      ),
    );
  }
}

Category? _resolveTopicCategory(Topic topic, Map<int, Category>? categoryMap) {
  final categoryId = int.tryParse(topic.categoryId);
  final category = categoryMap?[categoryId];
  if (category != null) return category;

  final fallbackName = topic.categoryName?.trim();
  final fallbackSlug = topic.categorySlug?.trim();
  final categoryColor = _categoryColorFromSlug(fallbackSlug);
  if ((fallbackName == null || fallbackName.isEmpty) &&
      (fallbackSlug == null || fallbackSlug.isEmpty)) {
    return null;
  }

  return Category(
    id: categoryId ?? 0,
    name: fallbackName == null || fallbackName.isEmpty
        ? fallbackSlug!
        : fallbackName,
    color: categoryColor,
    textColor: 'FFFFFF',
    slug: fallbackSlug ?? '',
  );
}

String _categoryColorFromSlug(String? slug) {
  switch (slug) {
    case 'tech':
      return '2563EB';
    case 'info':
      return '7C3AED';
    case 'review':
      return 'DC2626';
    case 'carpool':
      return '059669';
    case 'daily':
      return 'D97706';
    case 'trade':
      return '0891B2';
    case 'expose':
      return 'BE123C';
    default:
      return '64748B';
  }
}
