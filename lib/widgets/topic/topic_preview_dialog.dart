import 'dart:collection';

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
import '../../services/app_cache_manager.dart';
import '../../services/toast_service.dart';
import '../../utils/dialog_utils.dart';
import '../../utils/font_awesome_helper.dart';
import '../../utils/number_utils.dart';
import '../../utils/share_utils.dart';
import '../../utils/url_helper.dart';
import '../common/emoji_text.dart';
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

  const TopicPreviewDialog({
    super.key,
    required this.topic,
    this.onOpen,
    this.actions,
  });

  static const int _maxCacheEntries = 16;
  static const Duration _cacheTtl = Duration(seconds: 60);

  static final LinkedHashMap<int, _CachedPreview> _previewCache =
      LinkedHashMap<int, _CachedPreview>();
  static final Map<int, Future<String?>> _inFlightLoads = {};

  /// 预加载首帖 HTML（在长按 250ms 意图或桌面右键按下时调用）。
  static Future<String?> preload(WidgetRef ref, int topicId) {
    return preloadWithLoader(
      topicId,
      () => ref.read(nodeSeekClientProvider).getTopicFirstPostCooked(topicId),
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

  /// 一镜到底预览弹窗入口；当提供 [sourceRect] 时从卡片位置展开。
  static Future<void> show(
    BuildContext context, {
    required Topic topic,
    VoidCallback? onOpen,
    List<PreviewAction>? actions,
    Rect? sourceRect,
  }) {
    return showMorphingPreviewDialog(
      context,
      topic: topic,
      onOpen: onOpen,
      actions: actions,
      sourceRect: sourceRect,
    );
  }

  /// 从 [sourceRect] 平滑形变至居中预览卡片。
  static Future<void> showMorphingPreviewDialog(
    BuildContext context, {
    required Topic topic,
    VoidCallback? onOpen,
    List<PreviewAction>? actions,
    Rect? sourceRect,
  }) {
    HapticFeedback.mediumImpact();

    return showAppGeneralDialog(
      context: context,
      barrierDismissible: true,
      barrierLabel: S.current.common_closePreview,
      barrierColor: Colors.black54,
      transitionDuration: const Duration(milliseconds: 240),
      pageBuilder: (context, animation, secondaryAnimation) {
        return TopicPreviewDialog(
          topic: topic,
          onOpen: onOpen,
          actions: actions,
        );
      },
      transitionBuilder: (context, animation, secondaryAnimation, child) {
        final curved = CurvedAnimation(
          parent: animation,
          curve: Curves.easeOutCubic,
          reverseCurve: Curves.easeInCubic,
        );
        if (sourceRect == null) {
          return ScaleTransition(
            scale: Tween<double>(begin: 0.92, end: 1.0).animate(curved),
            child: FadeTransition(opacity: curved, child: child),
          );
        }

        final screenSize = MediaQuery.sizeOf(context);
        final targetWidth = (screenSize.width * 0.9).clamp(300.0, 500.0);
        final targetHeight = (screenSize.height * 0.68).clamp(240.0, 620.0);
        final targetRect = Rect.fromCenter(
          center: Offset(screenSize.width / 2, screenSize.height / 2),
          width: targetWidth,
          height: targetHeight,
        );
        return FadeTransition(
          opacity: curved,
          child: AnimatedBuilder(
            animation: curved,
            child: RepaintBoundary(child: child),
            builder: (context, cachedChild) {
              final t = curved.value;
              final current = Rect.lerp(sourceRect, targetRect, t)!;
              final scaleX = (current.width / targetWidth).clamp(0.45, 1.0);
              final scaleY = (current.height / targetHeight).clamp(0.45, 1.0);
              final offset = current.center - targetRect.center;

              return Transform.translate(
                offset: offset,
                child: Transform.scale(
                  scaleX: scaleX,
                  scaleY: scaleY,
                  child: cachedChild,
                ),
              );
            },
          ),
        );
      },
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
  bool _transitionSettled = false;
  Animation<double>? _routeAnimation;

  Topic get topic => widget.topic;

  @override
  void initState() {
    super.initState();
    _loadFirstPost();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_transitionSettled) return;
    final animation = ModalRoute.of(context)?.animation;
    if (animation == null ||
        animation.status == AnimationStatus.completed ||
        animation.value >= 0.99) {
      _transitionSettled = true;
      return;
    }
    if (!identical(_routeAnimation, animation)) {
      _routeAnimation?.removeStatusListener(_onRouteAnimationStatus);
      _routeAnimation = animation;
      _routeAnimation!.addStatusListener(_onRouteAnimationStatus);
    }
  }

  void _onRouteAnimationStatus(AnimationStatus status) {
    if (status == AnimationStatus.completed && mounted && !_transitionSettled) {
      _routeAnimation?.removeStatusListener(_onRouteAnimationStatus);
      _routeAnimation = null;
      setState(() => _transitionSettled = true);
    }
  }

  @override
  void dispose() {
    _routeAnimation?.removeStatusListener(_onRouteAnimationStatus);
    _routeAnimation = null;
    super.dispose();
  }

  Future<void> _loadFirstPost() async {
    final cached = TopicPreviewDialog._getCached(topic.id);
    if (cached != null) {
      _firstPostCooked = cached.cooked;
      _isLoading = false;
      return;
    }

    try {
      final cooked = await TopicPreviewDialog.preload(ref, topic.id);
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
    final cs = theme.colorScheme;
    final screenSize = MediaQuery.sizeOf(context);
    final maxWidth = screenSize.width * 0.9;
    final maxHeight = screenSize.height * 0.7;

    final categoryMap = ref.watch(categoryMapProvider).value;
    final categoryId = int.tryParse(topic.categoryId);
    final category = _resolvePreviewCategory(topic, categoryMap?[categoryId]);

    IconData? faIcon = FontAwesomeHelper.getIcon(category?.icon);
    String? logoUrl = category?.uploadedLogo;
    if (faIcon == null &&
        (logoUrl == null || logoUrl.isEmpty) &&
        category?.parentCategoryId != null) {
      final parent = categoryMap?[category!.parentCategoryId];
      faIcon = FontAwesomeHelper.getIcon(parent?.icon);
      logoUrl = parent?.uploadedLogo;
    }

    final hasActions = widget.actions != null && widget.actions!.isNotEmpty;

    return Center(
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxWidth: maxWidth.clamp(300, 500),
          maxHeight: maxHeight,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Flexible(
              child: Material(
                color: cs.surface,
                borderRadius: BorderRadius.circular(20),
                clipBehavior: Clip.antiAlias,
                elevation: 8,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Flexible(
                      child: SingleChildScrollView(
                        padding: const EdgeInsets.fromLTRB(20, 18, 20, 14),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            _buildTitle(context, theme),
                            const SizedBox(height: 10),
                            _buildAuthorInfo(context, theme),
                            if (category != null || topic.tags.isNotEmpty) ...[
                              const SizedBox(height: 10),
                              _buildCategoryAndTags(
                                context,
                                theme,
                                category,
                                faIcon,
                                logoUrl,
                              ),
                            ],
                            const SizedBox(height: 14),
                            _buildPostContent(context, theme),
                            const SizedBox(height: 14),
                            if (topic.posters.length > 1)
                              _buildParticipants(context, theme),
                            _buildCompactStats(context, theme),
                          ],
                        ),
                      ),
                    ),
                    _buildActions(context, theme),
                  ],
                ),
              ),
            ),
            if (hasActions) ...[
              const SizedBox(height: 8),
              _buildCustomActions(context, theme),
            ],
          ],
        ),
      ),
    );
  }

  Widget _buildBodySkeleton() {
    return const Skeleton(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SkeletonBox(width: double.infinity, height: 14, borderRadius: 6),
          SizedBox(height: 8),
          SkeletonBox(width: double.infinity, height: 14, borderRadius: 6),
          SizedBox(height: 8),
          SkeletonBox(width: 220, height: 14, borderRadius: 6),
          SizedBox(height: 12),
          SkeletonBox(width: 150, height: 14, borderRadius: 6),
        ],
      ),
    );
  }

  Widget _buildPostContent(BuildContext context, ThemeData theme) {
    if (_isLoading || !_transitionSettled) {
      return _buildBodySkeleton();
    }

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
          height: 1.55,
          fontSize:
              (theme.textTheme.bodyMedium?.fontSize ?? 14) * contentFontScale,
        ),
        onInternalLinkTap: (topicId, topicSlug, postNumber) {
          Navigator.of(context).pop();
          Navigator.of(context).push(
            MaterialPageRoute(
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

  /// 无色块轻风格 3 行降级摘要。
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
        height: 1.55,
        fontSize:
            (theme.textTheme.bodyMedium?.fontSize ?? 14) * contentFontScale,
      ),
      maxLines: 3,
      overflow: TextOverflow.ellipsis,
    );
  }

  Widget _buildTitle(BuildContext context, ThemeData theme) {
    final titleStyle = theme.textTheme.titleMedium?.copyWith(
      fontSize: 18,
      fontWeight: FontWeight.bold,
      height: 1.32,
    );
    return Text.rich(
      TextSpan(
        style: titleStyle,
        children: [
          if (topic.closed)
            WidgetSpan(
              alignment: PlaceholderAlignment.middle,
              child: Padding(
                padding: const EdgeInsets.only(right: 6),
                child: Icon(
                  Icons.lock_outline,
                  size: 18,
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
            ),
          if (topic.pinned)
            WidgetSpan(
              alignment: PlaceholderAlignment.middle,
              child: Padding(
                padding: const EdgeInsets.only(right: 6),
                child: Icon(
                  Icons.push_pin_rounded,
                  size: 18,
                  color: theme.colorScheme.primary,
                ),
              ),
            ),
          if (topic.hasAcceptedAnswer)
            const WidgetSpan(
              alignment: PlaceholderAlignment.middle,
              child: Padding(
                padding: EdgeInsets.only(right: 6),
                child: Icon(Icons.check_box, size: 18, color: Colors.green),
              ),
            ),
          ...EmojiText.buildEmojiSpans(context, topic.title, titleStyle),
        ],
      ),
    );
  }

  Widget _buildAuthorInfo(BuildContext context, ThemeData theme) {
    String? avatarUrl;
    String username;

    if (topic.posters.isNotEmpty && topic.posters.first.user != null) {
      final op = topic.posters.first.user!;
      avatarUrl = op.getAvatarUrl(size: 56);
      username = op.username;
    } else {
      username = topic.lastPosterUsername ?? '';
    }

    return Row(
      children: [
        SmartAvatar(imageUrl: avatarUrl, radius: 13, fallbackText: username),
        const SizedBox(width: 8),
        Flexible(
          child: Text(
            username,
            style: theme.textTheme.bodyMedium?.copyWith(
              fontWeight: FontWeight.w500,
              color: theme.colorScheme.onSurface,
            ),
            overflow: TextOverflow.ellipsis,
          ),
        ),
        if (topic.createdAt != null) ...[
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 6),
            child: Text(
              '·',
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
          ),
          RelativeTimeText(
            dateTime: topic.createdAt,
            displayStyle: TimeDisplayStyle.prefixed,
            prefix: S.current.topic_createdAt,
            style: theme.textTheme.bodySmall?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
        ],
      ],
    );
  }

  Widget _buildCategoryAndTags(
    BuildContext context,
    ThemeData theme,
    Category? category,
    IconData? faIcon,
    String? logoUrl,
  ) {
    return Wrap(
      spacing: 8,
      runSpacing: 6,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        if (category != null)
          InkWell(
            borderRadius: BorderRadius.circular(8),
            onTap: () {
              Navigator.of(context).pop();
              Navigator.of(context).push(
                MaterialPageRoute(
                  builder: (_) => CategoryTopicsPage(category: category),
                ),
              );
            },
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
              decoration: BoxDecoration(
                color: _parseColor(category.color).withValues(alpha: 0.1),
                borderRadius: BorderRadius.circular(8),
                border: Border.all(
                  color: _parseColor(category.color).withValues(alpha: 0.28),
                ),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (faIcon != null)
                    Padding(
                      padding: const EdgeInsets.only(right: 5),
                      child: Icon(
                        faIcon,
                        size: 12,
                        color: _parseColor(category.color),
                      ),
                    )
                  else if (logoUrl != null && logoUrl.isNotEmpty)
                    Padding(
                      padding: const EdgeInsets.only(right: 5),
                      child: Image(
                        image: appImageProvider(
                          UrlHelper.resolveUrlWithCdn(logoUrl),
                        ),
                        width: 12,
                        height: 12,
                        fit: BoxFit.contain,
                        errorBuilder: (_, _, _) => _buildCategoryDot(category),
                      ),
                    )
                  else
                    Padding(
                      padding: const EdgeInsets.only(right: 5),
                      child: _buildCategoryDot(category),
                    ),
                  Text(
                    category.name,
                    style: theme.textTheme.labelMedium?.copyWith(
                      fontWeight: FontWeight.w500,
                      color: theme.colorScheme.onSurface,
                    ),
                  ),
                ],
              ),
            ),
          ),
        // 轻文本可点击 #tag 样式
        for (final tag in topic.tags)
          InkWell(
            borderRadius: BorderRadius.circular(6),
            onTap: () {
              Navigator.of(context).pop();
              Navigator.of(context).push(
                MaterialPageRoute(
                  builder: (_) => TagTopicsPage(tagName: tag.name),
                ),
              );
            },
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 2),
              child: Text(
                '#${tag.name}',
                style: theme.textTheme.labelMedium?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                  fontWeight: FontWeight.w400,
                ),
              ),
            ),
          ),
      ],
    );
  }

  Widget _buildParticipants(BuildContext context, ThemeData theme) {
    final participants = topic.posters.take(5).toList();
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Row(
        children: [
          Text(
            S.current.topic_participants,
            style: theme.textTheme.bodySmall?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: SizedBox(
              height: 26,
              child: Stack(
                children: List.generate(participants.length, (index) {
                  final poster = participants[index];
                  String? avatarUrl;
                  String fallback = '';
                  if (poster.user != null) {
                    avatarUrl = poster.user!.getAvatarUrl(size: 52);
                    fallback = poster.user!.username;
                  }
                  return Positioned(
                    left: index * 18.0,
                    child: SmartAvatar(
                      imageUrl: avatarUrl,
                      radius: 13,
                      fallbackText: fallback,
                      border: Border.all(
                        color: theme.colorScheme.surface,
                        width: 1.5,
                      ),
                    ),
                  );
                }),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildCompactStats(BuildContext context, ThemeData theme) {
    final cs = theme.colorScheme;
    final style = theme.textTheme.bodySmall?.copyWith(
      color: cs.onSurfaceVariant,
    );
    return Wrap(
      spacing: 14,
      runSpacing: 6,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        _buildStatItem(
          Icons.chat_bubble_outline_rounded,
          '${(topic.postsCount - 1).clamp(0, 999999)}',
          cs,
          style,
        ),
        _buildStatItem(
          Icons.favorite_border_rounded,
          NumberUtils.formatCount(topic.likeCount),
          cs,
          style,
        ),
        _buildStatItem(
          Icons.visibility_outlined,
          NumberUtils.formatCount(topic.views),
          cs,
          style,
        ),
        Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.access_time, size: 14, color: cs.onSurfaceVariant),
            const SizedBox(width: 4),
            RelativeTimeText(
              dateTime: topic.lastPostedAt,
              displayStyle: TimeDisplayStyle.prefixed,
              prefix: S.current.topic_lastReply,
              style: style,
            ),
          ],
        ),
      ],
    );
  }

  Widget _buildStatItem(
    IconData icon,
    String text,
    ColorScheme cs,
    TextStyle? style,
  ) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(icon, size: 14, color: cs.onSurfaceVariant),
        const SizedBox(width: 4),
        Text(text, style: style),
      ],
    );
  }

  Widget _buildActions(BuildContext context, ThemeData theme) {
    final isInReadLater = ref.watch(
      readLaterProvider.select((list) => list.any((e) => e.topicId == topic.id)),
    );

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      decoration: BoxDecoration(
        color: theme.colorScheme.surfaceContainerLow,
        border: Border(
          top: BorderSide(
            color: theme.colorScheme.outlineVariant.withValues(alpha: 0.45),
          ),
        ),
      ),
      child: Row(
        children: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: Text(S.current.common_close),
          ),
          const Spacer(),
          IconButton(
            onPressed: () {
              final notifier = ref.read(readLaterProvider.notifier);
              if (isInReadLater) {
                notifier.remove(topic.id);
                ToastService.showSuccess(
                  S.current.feedSocialUx_readLaterRemoved,
                );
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
              }
            },
            icon: Icon(
              isInReadLater
                  ? Icons.bookmark_added_rounded
                  : Icons.bookmark_add_outlined,
              size: 20,
              color: isInReadLater ? theme.colorScheme.primary : null,
            ),
            tooltip: context.l10n.feedSocialUx_readLater,
          ),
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
            icon: const Icon(Icons.share_outlined, size: 20),
            tooltip: S.current.common_share,
          ),
          const SizedBox(width: 6),
          FilledButton.icon(
            onPressed: () {
              Navigator.of(context).pop();
              widget.onOpen?.call();
            },
            icon: const Icon(Icons.open_in_new, size: 17),
            label: Text(S.current.common_viewDetails),
          ),
        ],
      ),
    );
  }

  Widget _buildCustomActions(BuildContext context, ThemeData theme) {
    return Material(
      color: theme.colorScheme.surface,
      borderRadius: BorderRadius.circular(14),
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

  Widget _buildCategoryDot(Category category) {
    return Container(
      width: 8,
      height: 8,
      decoration: BoxDecoration(
        color: _parseColor(category.color),
        shape: BoxShape.circle,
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

  Color _parseColor(String hex) {
    final cleaned = hex.replaceAll('#', '');
    if (cleaned.length == 6) {
      final parsed = int.tryParse('0xFF$cleaned');
      if (parsed != null) return Color(parsed);
    }
    return Colors.grey;
  }
}
