import 'dart:async';
import 'dart:collection';

import 'package:app_icons/app_icons.dart';
import 'package:common_ui/common_ui.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../l10n/s.dart';
import '../../pages/image_viewer_page.dart';
import '../../services/app_cache_manager.dart';
import '../../services/toast_service.dart';
import '../../utils/url_helper.dart';
import '../common/emoji_text.dart';

/// 限流器：防止信息流滚动期间对 NodeSeek 发起并发图片/正文抓取风暴。
class _ExcerptImageFetchLimiter {
  _ExcerptImageFetchLimiter._();

  static const int maxCacheEntries = 64;
  static const Duration minInterval = Duration(milliseconds: 900);

  static final LinkedHashMap<int, List<String>> _cache =
      LinkedHashMap<int, List<String>>();
  static final Map<int, Future<List<String>>> _inFlight = {};
  static DateTime _lastFetchAt = DateTime.fromMillisecondsSinceEpoch(0);
  static bool _busy = false;

  static List<String>? getCached(int topicId) => _cache[topicId];

  static Future<List<String>> run(
    int topicId,
    Future<List<String>> Function() loader,
  ) async {
    final cached = _cache[topicId];
    if (cached != null) return cached;
    final pending = _inFlight[topicId];
    if (pending != null) return pending;
    if (_busy) return const [];
    final elapsed = DateTime.now().difference(_lastFetchAt);
    if (elapsed < minInterval) return const [];

    _busy = true;
    _lastFetchAt = DateTime.now();
    final future = loader()
        .then((urls) {
          final normalized = urls
              .map((u) => u.trim())
              .where((u) => u.isNotEmpty)
              .map(UrlHelper.resolveUrlWithCdn)
              .toList(growable: false);
          _cache[topicId] = normalized;
          while (_cache.length > maxCacheEntries) {
            _cache.remove(_cache.keys.first);
          }
          return normalized;
        })
        .catchError((_) => const <String>[])
        .whenComplete(() {
          _inFlight.remove(topicId);
          _busy = false;
        });
    _inFlight[topicId] = future;
    return future;
  }

  @visibleForTesting
  static void clear() {
    _cache.clear();
    _inFlight.clear();
    _busy = false;
    _lastFetchAt = DateTime.fromMillisecondsSinceEpoch(0);
  }
}

class _ExcerptOverflowKey {
  const _ExcerptOverflowKey({
    required this.text,
    required this.maxWidthHalfPx,
    required this.maxLines,
    required this.scaledFontSizeTenth,
    required this.fontFamily,
    required this.textDirection,
  });

  final String text;
  final int maxWidthHalfPx;
  final int maxLines;
  final int scaledFontSizeTenth;
  final String? fontFamily;
  final TextDirection textDirection;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is _ExcerptOverflowKey &&
          other.text == text &&
          other.maxWidthHalfPx == maxWidthHalfPx &&
          other.maxLines == maxLines &&
          other.scaledFontSizeTenth == scaledFontSizeTenth &&
          other.fontFamily == fontFamily &&
          other.textDirection == textDirection;

  @override
  int get hashCode => Object.hash(
    text,
    maxWidthHalfPx,
    maxLines,
    scaledFontSizeTenth,
    fontFamily,
    textDirection,
  );
}

class _ExcerptOverflowCache {
  _ExcerptOverflowCache._();

  static const int _maxEntries = 256;
  static final LinkedHashMap<_ExcerptOverflowKey, bool> _entries =
      LinkedHashMap<_ExcerptOverflowKey, bool>();

  static bool? get(_ExcerptOverflowKey key) {
    final existing = _entries.remove(key);
    if (existing != null) {
      _entries[key] = existing;
    }
    return existing;
  }

  static void put(_ExcerptOverflowKey key, bool value) {
    _entries.remove(key);
    _entries[key] = value;
    while (_entries.length > _maxEntries) {
      _entries.remove(_entries.keys.first);
    }
  }

  static void clear() => _entries.clear();
}

/// 可展开话题摘要 + 可选限流首楼缩略图条。
///
/// 针对 NodeSeek 站点保护策略：
/// - [enableImageStrip] 默认 `false`
/// - [allowFetch] 默认 `false`（仅在调用方显式开启且传入 [onFetchImages] 时才会单并发限流拉取）
class TopicExpandableExcerpt extends StatefulWidget {
  const TopicExpandableExcerpt({
    super.key,
    required this.text,
    this.topicId,
    this.maxCollapsedLines = 3,
    this.style,
    this.dimmed = false,
    this.imageUrls = const [],
    this.enableImageStrip = false,
    this.allowFetch = false,
    this.onFetchImages,
    this.thumbnailHeight = 68,
    this.maxThumbnails = 3,
    this.onToggleExpanded,
  });

  final String text;
  final int? topicId;
  final int maxCollapsedLines;
  final TextStyle? style;
  final bool dimmed;
  final List<String> imageUrls;
  final bool enableImageStrip;
  final bool allowFetch;
  final Future<List<String>> Function(int topicId)? onFetchImages;
  final double thumbnailHeight;
  final int maxThumbnails;
  final ValueChanged<bool>? onToggleExpanded;

  @visibleForTesting
  static void clearFetchCache() {
    _ExcerptImageFetchLimiter.clear();
    _ExcerptOverflowCache.clear();
  }

  @override
  State<TopicExpandableExcerpt> createState() => _TopicExpandableExcerptState();
}

class _TopicExpandableExcerptState extends State<TopicExpandableExcerpt> {
  bool _expanded = false;
  List<String> _fetchedImages = const [];
  bool _fetchAttempted = false;

  @override
  void initState() {
    super.initState();
    _maybeFetchImages();
  }

  @override
  void didUpdateWidget(covariant TopicExpandableExcerpt oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.topicId != widget.topicId) {
      _expanded = false;
    }
    if (oldWidget.topicId != widget.topicId ||
        oldWidget.allowFetch != widget.allowFetch ||
        oldWidget.enableImageStrip != widget.enableImageStrip) {
      _fetchedImages = const [];
      _fetchAttempted = false;
      _maybeFetchImages();
    }
  }

  void _maybeFetchImages() {
    if (!widget.enableImageStrip || !widget.allowFetch) return;
    if (widget.imageUrls.isNotEmpty) return;
    final topicId = widget.topicId;
    final fetcher = widget.onFetchImages;
    if (topicId == null || fetcher == null || _fetchAttempted) return;

    final cached = _ExcerptImageFetchLimiter.getCached(topicId);
    if (cached != null) {
      _fetchedImages = cached;
      _fetchAttempted = true;
      return;
    }

    _fetchAttempted = true;
    unawaited(
      _ExcerptImageFetchLimiter.run(topicId, () => fetcher(topicId)).then((
        urls,
      ) {
        if (!mounted || urls.isEmpty) return;
        setState(() => _fetchedImages = urls);
      }),
    );
  }

  void _copyExcerpt() {
    final trimmed = widget.text.trim();
    if (trimmed.isEmpty) return;
    Clipboard.setData(ClipboardData(text: trimmed));
    HapticFeedback.lightImpact();
    ToastService.showSuccess(S.current.feedSocialUx_excerptCopied);
  }

  void _toggleExpanded() {
    setState(() => _expanded = !_expanded);
    widget.onToggleExpanded?.call(_expanded);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final baseColor = theme.colorScheme.onSurfaceVariant;
    final effectiveStyle =
        (widget.style ?? theme.textTheme.bodyMedium?.copyWith(fontSize: 13))
            ?.copyWith(
              color: widget.dimmed
                  ? baseColor.withValues(alpha: 0.7)
                  : baseColor,
              height: 1.45,
            );
    final images = widget.imageUrls.isNotEmpty
        ? widget.imageUrls.map(UrlHelper.resolveUrlWithCdn).toList()
        : _fetchedImages;
    final reducedMotion =
        MediaQuery.disableAnimationsOf(context) ||
        MediaQuery.reduceMotionOf(context);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        if (widget.text.trim().isNotEmpty)
          LayoutBuilder(
            builder: (context, constraints) {
              final hasOverflow = _measureOverflow(
                context,
                text: widget.text,
                style: effectiveStyle,
                maxLines: widget.maxCollapsedLines,
                maxWidth: constraints.maxWidth,
              );

              final excerptWidget = EmojiText(
                widget.text,
                style: effectiveStyle,
                maxLines: _expanded ? null : widget.maxCollapsedLines,
                overflow: _expanded
                    ? TextOverflow.visible
                    : TextOverflow.ellipsis,
              );

              final content = GestureDetector(
                behavior: HitTestBehavior.opaque,
                onLongPress: _copyExcerpt,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    excerptWidget,
                    if (hasOverflow || _expanded)
                      Padding(
                        padding: const EdgeInsets.only(top: 3),
                        child: GestureDetector(
                          behavior: HitTestBehavior.opaque,
                          onTap: _toggleExpanded,
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Text(
                                _expanded
                                    ? context.l10n.feedSocialUx_collapseExcerpt
                                    : context.l10n.feedSocialUx_expandExcerpt,
                                style: theme.textTheme.labelMedium?.copyWith(
                                  color: widget.dimmed
                                      ? theme.colorScheme.primary.withValues(
                                          alpha: 0.65,
                                        )
                                      : theme.colorScheme.primary,
                                  fontWeight: FontWeight.w500,
                                ),
                              ),
                              const SizedBox(width: 2),
                              Icon(
                                _expanded
                                    ? Symbols.expand_less_rounded
                                    : Symbols.expand_more_rounded,
                                size: 16,
                                color: widget.dimmed
                                    ? theme.colorScheme.primary.withValues(
                                        alpha: 0.65,
                                      )
                                    : theme.colorScheme.primary,
                              ),
                            ],
                          ),
                        ),
                      ),
                  ],
                ),
              );

              if ((hasOverflow || _expanded) && !reducedMotion) {
                return AnimatedSize(
                  duration: const Duration(milliseconds: 220),
                  curve: Curves.easeInOut,
                  alignment: Alignment.topLeft,
                  child: content,
                );
              }
              return content;
            },
          ),
        if (widget.enableImageStrip && images.isNotEmpty) ...[
          const SizedBox(height: 6),
          _ThumbnailStrip(
            images: images,
            height: widget.thumbnailHeight,
            maxThumbnails: widget.maxThumbnails,
            dimmed: widget.dimmed,
          ),
        ],
      ],
    );
  }

  bool _measureOverflow(
    BuildContext context, {
    required String text,
    required TextStyle? style,
    required int maxLines,
    required double maxWidth,
  }) {
    if (!maxWidth.isFinite || maxWidth <= 0) return false;
    final textScaler = MediaQuery.textScalerOf(context);
    final baseFontSize = style?.fontSize ?? 13.0;
    final scaledFontSize = textScaler.scale(baseFontSize);

    if (!text.contains('\n') &&
        text.length * scaledFontSize * 1.15 <= maxWidth * 0.9) {
      return false;
    }

    final textDirection = Directionality.of(context);
    final cacheKey = _ExcerptOverflowKey(
      text: text,
      maxWidthHalfPx: (maxWidth * 2).round(),
      maxLines: maxLines,
      scaledFontSizeTenth: (scaledFontSize * 10).round(),
      fontFamily: style?.fontFamily,
      textDirection: textDirection,
    );
    final cached = _ExcerptOverflowCache.get(cacheKey);
    if (cached != null) return cached;

    final painter = TextPainter(
      text: TextSpan(text: text, style: style),
      maxLines: maxLines,
      textDirection: textDirection,
      textScaler: textScaler,
    )..layout(maxWidth: maxWidth);
    final exceeded = painter.didExceedMaxLines;
    painter.dispose();
    _ExcerptOverflowCache.put(cacheKey, exceeded);
    return exceeded;
  }
}

class _ThumbnailStrip extends StatelessWidget {
  const _ThumbnailStrip({
    required this.images,
    required this.height,
    required this.maxThumbnails,
    required this.dimmed,
  });

  final List<String> images;
  final double height;
  final int maxThumbnails;
  final bool dimmed;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final visibleCount = images.length > maxThumbnails
        ? maxThumbnails
        : images.length;
    final extraCount = images.length - visibleCount;

    return SizedBox(
      height: height,
      child: Row(
        children: [
          for (var i = 0; i < visibleCount; i++) ...[
            if (i > 0) const SizedBox(width: 6),
            Expanded(
              child: GestureDetector(
                onTap: () => ImageViewerPage.open(
                  context,
                  images[i],
                  galleryImages: images,
                  initialIndex: i,
                  enableShare: true,
                ),
                child: ClipRSuperellipse(
                  borderRadius: context.shapes.borderRadius(8),
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      DecoratedBox(
                        decoration: BoxDecoration(
                          color: theme.colorScheme.surfaceContainerHighest,
                        ),
                        child: Image(
                          image: appImageProvider(images[i]),
                          fit: BoxFit.cover,
                          gaplessPlayback: true,
                          errorBuilder: (_, _, _) => Center(
                            child: Icon(
                              Symbols.broken_image_rounded,
                              size: 18,
                              color: theme.colorScheme.outline,
                            ),
                          ),
                        ),
                      ),
                      if (dimmed)
                        ColoredBox(
                          color: theme.colorScheme.surface.withValues(
                            alpha: 0.35,
                          ),
                        ),
                      if (i == visibleCount - 1 && extraCount > 0)
                        ColoredBox(
                          color: Colors.black.withValues(alpha: 0.45),
                          child: Center(
                            child: Text(
                              '+$extraCount',
                              style: theme.textTheme.labelMedium?.copyWith(
                                color: Colors.white,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }
}
