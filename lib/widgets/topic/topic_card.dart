import 'dart:async';
import 'dart:collection';

import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../l10n/s.dart';
import '../../models/category.dart';
import '../../models/topic.dart';
import '../../providers/nodeseek_providers.dart';
import '../../providers/theme_provider.dart';
import '../../services/app_cache_manager.dart';
import '../../services/toast_service.dart';
import '../../utils/font_awesome_helper.dart';
import '../../utils/number_utils.dart';
import '../../utils/platform_utils.dart';
import '../../utils/share_utils.dart';
import '../../utils/url_helper.dart';
import '../common/emoji_text.dart';
import '../common/relative_time_text.dart';
import '../common/smart_animated_image.dart';
import '../common/smart_avatar.dart';
import '../common/topic_badges.dart';
import 'topic_expandable_excerpt.dart';

/// 话题卡片组件 — 标题置顶 3 行布局 + 局部淡化 + 预览意图预加载 + 桌面右键/中键菜单。
class TopicCard extends ConsumerWidget {
  final Topic topic;
  final VoidCallback? onTap;
  final VoidCallback? onLongPress;
  final ValueChanged<Rect?>? onLongPressWithRect;
  final VoidCallback? onPreviewIntent;
  final VoidCallback? onMiddleClick;
  final VoidCallback? onOpenInNewTab;
  final VoidCallback? onOpenInBrowser;
  final ValueChanged<Category>? onCategoryTap;
  final ValueChanged<String>? onTagTap;
  final bool isSelected;
  final Color? highlightColor;
  final Widget? topWidget;
  final Widget? bottomWidget;
  final bool showAvatar;
  final TopicCardDisplayConfig? displayConfig;
  final Map<int, Category>? categoryMap;
  final List<String> imageUrls;
  final bool enableImageStrip;
  final bool allowImageFetch;
  final Future<List<String>> Function(int topicId)? onFetchImages;

  const TopicCard({
    super.key,
    required this.topic,
    this.onTap,
    this.onLongPress,
    this.onLongPressWithRect,
    this.onPreviewIntent,
    this.onMiddleClick,
    this.onOpenInNewTab,
    this.onOpenInBrowser,
    this.onCategoryTap,
    this.onTagTap,
    this.isSelected = false,
    this.highlightColor,
    this.topWidget,
    this.bottomWidget,
    this.showAvatar = true,
    this.displayConfig,
    this.categoryMap,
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

  Rect? _resolveRect(BuildContext context) {
    final box = context.findRenderObject() as RenderBox?;
    if (box == null || !box.hasSize) return null;
    final topLeft = box.localToGlobal(Offset.zero);
    return topLeft & box.size;
  }

  void _triggerPreview(BuildContext context) {
    if (onLongPressWithRect != null) {
      onLongPressWithRect!(_resolveRect(context));
      return;
    }
    onLongPress?.call();
  }

  Future<void> _showDesktopContextMenu(
    BuildContext context,
    Offset globalPosition,
  ) async {
    final overlay = Overlay.of(context).context.findRenderObject() as RenderBox?;
    if (overlay == null) return;

    final link = UrlHelper.resolveUrlWithCdn(ShareUtils.topicPath(topic.id));
    final selected = await showMenu<String>(
      context: context,
      position: RelativeRect.fromRect(
        Rect.fromCenter(center: globalPosition, width: 0, height: 0),
        Offset.zero & overlay.size,
      ),
      items: [
        PopupMenuItem(
          value: 'preview',
          child: Row(
            children: [
              const Icon(Icons.visibility_outlined, size: 18),
              const SizedBox(width: 10),
              Text(context.l10n.feedSocialUx_preview),
            ],
          ),
        ),
        PopupMenuItem(
          value: 'new_tab',
          child: Row(
            children: [
              const Icon(Icons.open_in_new_rounded, size: 18),
              const SizedBox(width: 10),
              Text(context.l10n.feedSocialUx_openInNewTab),
            ],
          ),
        ),
        if (onOpenInBrowser != null)
          PopupMenuItem(
            value: 'browser',
            child: Row(
              children: [
                const Icon(Icons.language_rounded, size: 18),
                const SizedBox(width: 10),
                Text(context.l10n.feedSocialUx_openInBrowser),
              ],
            ),
          ),
        PopupMenuItem(
          value: 'copy_link',
          child: Row(
            children: [
              const Icon(Icons.link_rounded, size: 18),
              const SizedBox(width: 10),
              Text(context.l10n.feedSocialUx_copyLink),
            ],
          ),
        ),
      ],
    );

    if (!context.mounted || selected == null) return;
    switch (selected) {
      case 'preview':
        _triggerPreview(context);
      case 'new_tab':
        (onOpenInNewTab ?? onTap)?.call();
      case 'browser':
        onOpenInBrowser?.call();
      case 'copy_link':
        await Clipboard.setData(ClipboardData(text: link));
        ToastService.showSuccess(S.current.feedSocialUx_linkCopied);
    }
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

    final useColumnAvatar =
        showAvatar && config.avatarLayout == TopicCardAvatarLayout.column;
    final useInlineAvatar =
        showAvatar && config.avatarLayout == TopicCardAvatarLayout.inline;

    // 局部淡化：取代外层 Opacity 离屏合成层，滚动更省帧
    final dimFactor = isFullyRead ? 0.56 : 1.0;
    final baseTitleColor = isUnread ? cs.onSurface : cs.onSurfaceVariant;
    final titleColor = isFullyRead
        ? baseTitleColor.withValues(alpha: baseTitleColor.a * dimFactor)
        : baseTitleColor;
    final metaColor = cs.onSurfaceVariant.withValues(
      alpha: cs.onSurfaceVariant.a * (isFullyRead ? 0.52 : 0.85),
    );
    final titleStyle = theme.textTheme.titleMedium?.copyWith(
      fontSize: config.titleFontSize,
      fontWeight: isUnread ? FontWeight.w600 : FontWeight.w500,
      height: 1.32,
      color: titleColor,
    );
    final authorName = _resolveAuthorName(topic);
    final plainExcerpt = config.showExcerpt
        ? _plainExcerpt(topic.excerpt)
        : '';

    final statsWidgets = <Widget>[
      if (config.showViews && topic.views > 0)
        _buildStat(
          context,
          Icons.visibility_outlined,
          topic.views,
          color: metaColor,
        ),
      if (config.showLikes && topic.likeCount > 0)
        _buildStat(
          context,
          Icons.favorite_border_rounded,
          topic.likeCount,
          color: metaColor,
        ),
    ];

    final cardChild = Card(
      margin: const EdgeInsets.only(bottom: 8),
      clipBehavior: Clip.antiAlias,
      color: isSelected
          ? cs.primaryContainer.withValues(alpha: 0.4)
          : highlightColor,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
        side: isSelected
            ? BorderSide(color: cs.primary.withValues(alpha: 0.5))
            : BorderSide.none,
      ),
      child: _TopicCardInteractiveSurface(
        onTap: onTap,
        onLongPress: (onLongPress != null || onLongPressWithRect != null)
            ? () => _triggerPreview(context)
            : null,
        onPreviewIntent: onPreviewIntent,
        onMiddleClick: onMiddleClick ?? onOpenInNewTab ?? onTap,
        onSecondaryTapDown: PlatformUtils.isDesktop
            ? (details) {
                onPreviewIntent?.call();
                _showDesktopContextMenu(context, details.globalPosition);
              }
            : null,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            ?topWidget,
            Padding(
              padding: const EdgeInsets.fromLTRB(13, 11, 13, 10),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  // 第 1 行：满宽标题置顶 + 右上角回复数/未读胶囊
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(
                        child: Text.rich(
                          TextSpan(
                            style: titleStyle,
                            children: [
                              if (topic.closed)
                                WidgetSpan(
                                  alignment: PlaceholderAlignment.middle,
                                  child: Padding(
                                    padding: const EdgeInsets.only(right: 4),
                                    child: Icon(
                                      Icons.lock_outline,
                                      size: 15,
                                      color: titleColor,
                                    ),
                                  ),
                                ),
                              if (topic.hasAcceptedAnswer)
                                WidgetSpan(
                                  alignment: PlaceholderAlignment.middle,
                                  child: Padding(
                                    padding: const EdgeInsets.only(right: 4),
                                    child: Icon(
                                      Icons.check_box,
                                      size: 15,
                                      color: Colors.green.withValues(
                                        alpha: isFullyRead ? 0.6 : 1.0,
                                      ),
                                    ),
                                  ),
                                )
                              else if (topic.canHaveAnswer)
                                WidgetSpan(
                                  alignment: PlaceholderAlignment.middle,
                                  child: Padding(
                                    padding: const EdgeInsets.only(right: 4),
                                    child: Icon(
                                      Icons.check_box_outline_blank,
                                      size: 15,
                                      color: cs.outline.withValues(
                                        alpha: isFullyRead ? 0.5 : 1.0,
                                      ),
                                    ),
                                  ),
                                ),
                              ...EmojiText.buildEmojiSpans(
                                context,
                                topic.title,
                                titleStyle,
                              ),
                              if (topic.unseen)
                                WidgetSpan(
                                  alignment: PlaceholderAlignment.middle,
                                  child: Container(
                                    margin: const EdgeInsets.only(left: 6),
                                    width: 7,
                                    height: 7,
                                    decoration: BoxDecoration(
                                      color: cs.primary,
                                      shape: BoxShape.circle,
                                    ),
                                  ),
                                ),
                            ],
                          ),
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                      const SizedBox(width: 8),
                      Padding(
                        padding: const EdgeInsets.only(top: 2),
                        child: _buildReplyOrUnread(
                          context,
                          showReplies: config.showReplies,
                          dimmed: isFullyRead,
                        ),
                      ),
                    ],
                  ),

                  // 可选展开摘要 + 限流缩略图条（默认不发起额外请求）
                  if (plainExcerpt.isNotEmpty ||
                      (enableImageStrip && imageUrls.isNotEmpty)) ...[
                    const SizedBox(height: 6),
                    TopicExpandableExcerpt(
                      text: plainExcerpt,
                      topicId: topic.id,
                      maxCollapsedLines: config.maxCollapsedLines,
                      dimmed: isFullyRead,
                      imageUrls: imageUrls,
                      enableImageStrip: enableImageStrip,
                      allowFetch: allowImageFetch,
                      onFetchImages: onFetchImages,
                    ),
                  ],

                  const SizedBox(height: 8),

                  // 第 2–3 行：column 模式下左侧头像列；inline 模式下行内头像
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.center,
                    children: [
                      if (useColumnAvatar) ...[
                        _buildOriginalPosterAvatar(
                          context,
                          config: config,
                          radius: 16,
                          dimmed: isFullyRead,
                        ),
                        const SizedBox(width: 9),
                      ],
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            // 第 2 行：作者 + 相对时间
                            Row(
                              children: [
                                if (useInlineAvatar) ...[
                                  _buildOriginalPosterAvatar(
                                    context,
                                    config: config,
                                    radius: 9,
                                    dimmed: isFullyRead,
                                  ),
                                  const SizedBox(width: 5),
                                ],
                                if (config.showAuthor &&
                                    authorName != null &&
                                    authorName.isNotEmpty)
                                  Expanded(
                                    child: Text(
                                      authorName,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: theme.textTheme.labelSmall
                                          ?.copyWith(
                                            color: metaColor,
                                            fontWeight: FontWeight.w500,
                                          ),
                                    ),
                                  )
                                else
                                  const Spacer(),
                                const SizedBox(width: 8),
                                RelativeTimeText(
                                  dateTime: topic.lastPostedAt,
                                  style: theme.textTheme.labelSmall?.copyWith(
                                    color: metaColor,
                                  ),
                                ),
                              ],
                            ),
                            if (category != null ||
                                (config.showTags && topic.tags.isNotEmpty) ||
                                statsWidgets.isNotEmpty) ...[
                              const SizedBox(height: 4),
                              // 第 3 行：分类 + 轻文本 #tag + 统计
                              Row(
                                crossAxisAlignment: CrossAxisAlignment.center,
                                children: [
                                  Expanded(
                                    child: _CategoryTagsLine(
                                      category: category,
                                      faIcon: faIcon,
                                      logoUrl: logoUrl,
                                      tags: config.showTags
                                          ? topic.tags
                                          : const [],
                                      dimmed: isFullyRead,
                                      onCategoryTap: onCategoryTap,
                                      onTagTap: onTagTap,
                                    ),
                                  ),
                                  if (statsWidgets.isNotEmpty) ...[
                                    const SizedBox(width: 8),
                                    Row(
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        for (
                                          var i = 0;
                                          i < statsWidgets.length;
                                          i++
                                        ) ...[
                                          if (i > 0) ...[
                                            const SizedBox(width: 5),
                                            Text(
                                              '·',
                                              style: theme.textTheme.labelSmall
                                                  ?.copyWith(color: metaColor),
                                            ),
                                            const SizedBox(width: 5),
                                          ],
                                          statsWidgets[i],
                                        ],
                                      ],
                                    ),
                                  ],
                                ],
                              ),
                            ],
                          ],
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
            if (bottomWidget != null)
              Padding(
                padding: EdgeInsets.fromLTRB(
                  useColumnAvatar ? 54 : 13,
                  0,
                  13,
                  10,
                ),
                child: bottomWidget!,
              ),
          ],
        ),
      ),
    );

    return cardChild;
  }

  /// 构建楼主头像 — 正式接线 `config.animatedAvatar`。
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
              color: cs.surface.withValues(alpha: 0.42),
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

  Widget _buildReplyOrUnread(
    BuildContext context, {
    bool showReplies = true,
    bool dimmed = false,
  }) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    if (topic.unread > 0) {
      return Container(
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
        decoration: BoxDecoration(
          color: cs.primary,
          borderRadius: BorderRadius.circular(10),
        ),
        child: Text(
          '${topic.unread}',
          style: theme.textTheme.labelSmall?.copyWith(
            color: cs.onPrimary,
            fontWeight: FontWeight.w600,
          ),
        ),
      );
    }
    if (!showReplies) return const SizedBox.shrink();
    final replies = (topic.postsCount - 1).clamp(0, 999999);
    if (replies <= 0) return const SizedBox.shrink();
    final rawHeatColor = _replyHeatColor(topic);
    final effectiveColor = rawHeatColor != null
        ? rawHeatColor.withValues(alpha: dimmed ? 0.55 : 1.0)
        : cs.onSurfaceVariant.withValues(alpha: dimmed ? 0.52 : 0.82);
    return _buildStat(
      context,
      Icons.chat_bubble_outline_rounded,
      replies,
      color: effectiveColor,
      bold: rawHeatColor != null,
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
  }) {
    final theme = Theme.of(context);
    final effectiveColor = color ?? theme.colorScheme.onSurfaceVariant;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(icon, size: 13, color: effectiveColor),
        const SizedBox(width: 3),
        Text(
          NumberUtils.formatCount(count),
          style: theme.textTheme.labelSmall?.copyWith(
            color: effectiveColor,
            fontWeight: bold ? FontWeight.w700 : null,
          ),
        ),
      ],
    );
  }
}

/// 交互表面：移动端按下 250ms 触发 [onPreviewIntent] 预加载，桌面端支持中键与右键。
class _TopicCardInteractiveSurface extends StatefulWidget {
  const _TopicCardInteractiveSurface({
    required this.child,
    this.onTap,
    this.onLongPress,
    this.onPreviewIntent,
    this.onMiddleClick,
    this.onSecondaryTapDown,
  });

  final Widget child;
  final VoidCallback? onTap;
  final VoidCallback? onLongPress;
  final VoidCallback? onPreviewIntent;
  final VoidCallback? onMiddleClick;
  final GestureTapDownCallback? onSecondaryTapDown;

  @override
  State<_TopicCardInteractiveSurface> createState() =>
      _TopicCardInteractiveSurfaceState();
}

class _TopicCardInteractiveSurfaceState
    extends State<_TopicCardInteractiveSurface> {
  static const Duration _previewIntentDelay = Duration(milliseconds: 250);

  Timer? _intentTimer;
  Offset? _pointerDownPos;
  bool _intentFired = false;

  void _cancelIntent() {
    _intentTimer?.cancel();
    _intentTimer = null;
    _pointerDownPos = null;
    _intentFired = false;
  }

  @override
  void dispose() {
    _cancelIntent();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Listener(
      behavior: HitTestBehavior.translucent,
      onPointerDown: (event) {
        if (event.buttons == kMiddleMouseButton) {
          return;
        }
        if (event.buttons == kSecondaryMouseButton) {
          widget.onPreviewIntent?.call();
          return;
        }
        if (widget.onPreviewIntent != null && widget.onLongPress != null) {
          _cancelIntent();
          _pointerDownPos = event.position;
          _intentTimer = Timer(_previewIntentDelay, () {
            if (!mounted || _intentFired) return;
            _intentFired = true;
            widget.onPreviewIntent?.call();
          });
        }
      },
      onPointerMove: (event) {
        final origin = _pointerDownPos;
        if (origin != null && (event.position - origin).distance > 14.0) {
          _cancelIntent();
        }
      },
      onPointerUp: (event) {
        if (PlatformUtils.isDesktop && event.kind == PointerDeviceKind.mouse) {
          // PointerUpEvent.buttons 在松开后可能为 0，中键点击由 onPointerDown 检测更稳妥
        }
        _cancelIntent();
      },
      onPointerCancel: (_) => _cancelIntent(),
      child: _MiddleClickDetector(
        enabled: PlatformUtils.isDesktop && widget.onMiddleClick != null,
        onMiddleClick: widget.onMiddleClick,
        child: InkWell(
          onTap: widget.onTap,
          onLongPress: widget.onLongPress,
          onSecondaryTapDown: widget.onSecondaryTapDown,
          child: widget.child,
        ),
      ),
    );
  }
}

class _MiddleClickDetector extends StatefulWidget {
  const _MiddleClickDetector({
    required this.enabled,
    required this.child,
    this.onMiddleClick,
  });

  final bool enabled;
  final Widget child;
  final VoidCallback? onMiddleClick;

  @override
  State<_MiddleClickDetector> createState() => _MiddleClickDetectorState();
}

class _MiddleClickDetectorState extends State<_MiddleClickDetector> {
  bool _middlePressed = false;

  @override
  Widget build(BuildContext context) {
    if (!widget.enabled) return widget.child;
    return Listener(
      behavior: HitTestBehavior.translucent,
      onPointerDown: (event) {
        _middlePressed =
            event.kind == PointerDeviceKind.mouse &&
            (event.buttons & kMiddleMouseButton) != 0;
      },
      onPointerUp: (_) {
        if (_middlePressed) {
          _middlePressed = false;
          widget.onMiddleClick?.call();
        }
      },
      onPointerCancel: (_) => _middlePressed = false,
      child: widget.child,
    );
  }
}

/// 分类 + 轻文本 `#tag` 行。
class _CategoryTagsLine extends StatelessWidget {
  const _CategoryTagsLine({
    this.category,
    this.faIcon,
    this.logoUrl,
    this.tags = const [],
    this.dimmed = false,
    this.onCategoryTap,
    this.onTagTap,
  });

  final Category? category;
  final IconData? faIcon;
  final String? logoUrl;
  final List<Tag> tags;
  final bool dimmed;
  final ValueChanged<Category>? onCategoryTap;
  final ValueChanged<String>? onTagTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final tagColor = theme.colorScheme.onSurfaceVariant.withValues(
      alpha: dimmed ? 0.45 : 0.78,
    );

    return Wrap(
      spacing: 6,
      runSpacing: 3,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        if (category != null)
          GestureDetector(
            onTap: onCategoryTap != null ? () => onCategoryTap!(category!) : null,
            child: dimmed
                ? _DimmedCategoryBadge(
                    category: category!,
                    faIcon: faIcon,
                    logoUrl: logoUrl,
                  )
                : CategoryBadge(
                    category: category!,
                    faIcon: faIcon,
                    logoUrl: logoUrl,
                    size: BadgeSize.compact,
                  ),
          ),
        for (final tag in tags)
          GestureDetector(
            onTap: onTagTap != null ? () => onTagTap!(tag.name) : null,
            child: Text(
              '#${tag.name}',
              style: theme.textTheme.labelSmall?.copyWith(
                color: tagColor,
                fontSize: 11,
                fontWeight: FontWeight.w400,
              ),
            ),
          ),
      ],
    );
  }
}

/// 已读态分类徽章：直接预乘 alpha 色彩，避免 `Opacity` 分配离屏 `saveLayer`。
class _DimmedCategoryBadge extends StatelessWidget {
  const _DimmedCategoryBadge({
    required this.category,
    this.faIcon,
    this.logoUrl,
  });

  final Category category;
  final IconData? faIcon;
  final String? logoUrl;

  static const double _dimAlpha = 0.6;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    const size = BadgeSize.compact;
    final rawColor = _parseCategoryHexColor(category.color);
    final dimmedCategoryColor = rawColor.withValues(alpha: rawColor.a * _dimAlpha);
    final baseBg = Color.alphaBlend(
      rawColor.withValues(alpha: 0.12),
      cs.surfaceContainerHighest,
    );
    final dimmedBg = baseBg.withValues(alpha: baseBg.a * _dimAlpha);
    final dimmedTextStyle = theme.textTheme.labelSmall?.copyWith(
      fontSize: size.fontSize,
      fontWeight: FontWeight.w600,
      color: cs.onSurface.withValues(alpha: cs.onSurface.a * _dimAlpha),
    );

    return Container(
      padding: size.padding,
      decoration: BoxDecoration(
        color: dimmedBg,
        borderRadius: BorderRadius.circular(size.radius),
        border: Border.all(
          color: rawColor.withValues(alpha: 0.35 * _dimAlpha),
          width: 1,
        ),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (faIcon != null)
            Padding(
              padding: const EdgeInsets.only(right: 4),
              child: Icon(
                faIcon,
                size: size.iconSize,
                color: dimmedCategoryColor,
              ),
            )
          else if (logoUrl != null && logoUrl!.isNotEmpty)
            Image(
              image: appImageProvider(UrlHelper.resolveUrlWithCdn(logoUrl!)),
              width: size.iconSize,
              height: size.iconSize,
              fit: BoxFit.contain,
              color: Colors.white.withValues(alpha: _dimAlpha),
              colorBlendMode: BlendMode.modulate,
              errorBuilder: (_, _, _) => _buildDot(dimmedCategoryColor),
            )
          else if (category.readRestricted)
            Icon(Icons.lock, size: size.iconSize, color: dimmedCategoryColor)
          else
            _buildDot(dimmedCategoryColor),
          const SizedBox(width: 4),
          Text(category.name, style: dimmedTextStyle),
        ],
      ),
    );
  }

  Widget _buildDot(Color color) {
    const dotSize = 6.0;
    return Container(
      width: dotSize,
      height: dotSize,
      decoration: BoxDecoration(color: color, shape: BoxShape.circle),
    );
  }

  static Color _parseCategoryHexColor(String hex) {
    final cleaned = hex.replaceAll('#', '');
    if (cleaned.length == 6) {
      final parsed = int.tryParse('0xFF$cleaned');
      if (parsed != null) return Color(parsed);
    }
    return Colors.grey;
  }
}

/// 紧凑型话题卡片 - 用于置顶话题
class CompactTopicCard extends ConsumerWidget {
  final Topic topic;
  final VoidCallback? onTap;
  final VoidCallback? onLongPress;
  final ValueChanged<Rect?>? onLongPressWithRect;
  final VoidCallback? onPreviewIntent;
  final VoidCallback? onMiddleClick;
  final bool isSelected;
  final Color? highlightColor;
  final Map<int, Category>? categoryMap;

  const CompactTopicCard({
    super.key,
    required this.topic,
    this.onTap,
    this.onLongPress,
    this.onLongPressWithRect,
    this.onPreviewIntent,
    this.onMiddleClick,
    this.isSelected = false,
    this.highlightColor,
    this.categoryMap,
  });

  Rect? _resolveRect(BuildContext context) {
    final box = context.findRenderObject() as RenderBox?;
    if (box == null || !box.hasSize) return null;
    final topLeft = box.localToGlobal(Offset.zero);
    return topLeft & box.size;
  }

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

    return Card(
      margin: const EdgeInsets.only(bottom: 6),
      clipBehavior: Clip.antiAlias,
      color: isSelected
          ? theme.colorScheme.primaryContainer.withValues(alpha: 0.4)
          : highlightColor ?? theme.colorScheme.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(10),
        side: isSelected
            ? BorderSide(
                color: theme.colorScheme.primary.withValues(alpha: 0.5),
              )
            : BorderSide.none,
      ),
      child: _TopicCardInteractiveSurface(
        onTap: onTap,
        onLongPress: (onLongPress != null || onLongPressWithRect != null)
            ? () {
                if (onLongPressWithRect != null) {
                  onLongPressWithRect!(_resolveRect(context));
                } else {
                  onLongPress?.call();
                }
              }
            : null,
        onPreviewIntent: onPreviewIntent,
        onMiddleClick: onMiddleClick ?? onTap,
        onSecondaryTapDown: PlatformUtils.isDesktop
            ? (_) {
                onPreviewIntent?.call();
                if (onLongPressWithRect != null) {
                  onLongPressWithRect!(_resolveRect(context));
                } else {
                  onLongPress?.call();
                }
              }
            : null,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
          child: Row(
            children: [
              Icon(
                Icons.push_pin_rounded,
                size: 13,
                color: theme.colorScheme.primary,
              ),
              const SizedBox(width: 8),
              if (category != null) ...[
                if (faIcon != null)
                  Icon(faIcon, size: 12, color: _parseColor(category.color))
                else if (logoUrl != null && logoUrl.isNotEmpty)
                  Image(
                    image: appImageProvider(
                      UrlHelper.resolveUrlWithCdn(logoUrl),
                    ),
                    width: 12,
                    height: 12,
                    fit: BoxFit.contain,
                    errorBuilder: (context, error, stackTrace) {
                      return _buildCategoryDot(category);
                    },
                  )
                else
                  _buildCategoryDot(category),
                const SizedBox(width: 7),
              ],
              Expanded(
                child: Text.rich(
                  TextSpan(
                    style: theme.textTheme.labelMedium?.copyWith(
                      fontWeight: isUnread ? FontWeight.w600 : FontWeight.w400,
                      color: isUnread
                          ? theme.colorScheme.onSurface
                          : theme.colorScheme.onSurfaceVariant,
                    ),
                    children: [
                      if (topic.closed)
                        WidgetSpan(
                          alignment: PlaceholderAlignment.middle,
                          child: Padding(
                            padding: const EdgeInsets.only(right: 3),
                            child: Icon(
                              Icons.lock_outline,
                              size: 12,
                              color: isUnread
                                  ? theme.colorScheme.onSurface
                                  : theme.colorScheme.onSurfaceVariant,
                            ),
                          ),
                        ),
                      if (topic.hasAcceptedAnswer)
                        WidgetSpan(
                          alignment: PlaceholderAlignment.middle,
                          child: Padding(
                            padding: const EdgeInsets.only(right: 3),
                            child: const Icon(
                              Icons.check_box,
                              size: 12,
                              color: Colors.green,
                            ),
                          ),
                        )
                      else if (topic.canHaveAnswer)
                        WidgetSpan(
                          alignment: PlaceholderAlignment.middle,
                          child: Padding(
                            padding: const EdgeInsets.only(right: 3),
                            child: Icon(
                              Icons.check_box_outline_blank,
                              size: 12,
                              color: theme.colorScheme.outline,
                            ),
                          ),
                        ),
                      ...EmojiText.buildEmojiSpans(
                        context,
                        topic.title,
                        theme.textTheme.labelMedium?.copyWith(
                          fontWeight: isUnread
                              ? FontWeight.w600
                              : FontWeight.w400,
                          color: isUnread
                              ? theme.colorScheme.onSurface
                              : theme.colorScheme.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ),
                  maxLines: 1,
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
                  decoration: BoxDecoration(
                    color: theme.colorScheme.primaryContainer.withValues(
                      alpha: 0.75,
                    ),
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Text(
                    '${topic.unread}',
                    style: theme.textTheme.labelSmall?.copyWith(
                      color: theme.colorScheme.onPrimaryContainer,
                      fontWeight: FontWeight.w600,
                      fontSize: 9,
                    ),
                  ),
                )
              else if (topic.postsCount > 1)
                Row(
                  children: [
                    Icon(
                      Icons.chat_bubble_outline_rounded,
                      size: 12,
                      color: theme.colorScheme.outline.withValues(alpha: 0.7),
                    ),
                    const SizedBox(width: 2),
                    Text(
                      '${topic.postsCount - 1}',
                      style: theme.textTheme.labelSmall?.copyWith(
                        color: theme.colorScheme.outline.withValues(alpha: 0.7),
                        fontSize: 10,
                      ),
                    ),
                  ],
                ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildCategoryDot(Category category) {
    return Container(
      width: 6,
      height: 6,
      decoration: BoxDecoration(
        color: _parseColor(category.color),
        shape: BoxShape.circle,
      ),
    );
  }

  Color _parseColor(String hex) {
    final cleaned = hex.replaceAll('#', '');
    if (cleaned.length == 6) {
      final parsed = int.tryParse('0xFF$cleaned');
      if (parsed != null) return Color(parsed);
    }
    return Colors.grey;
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
