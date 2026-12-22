import 'dart:collection' show LinkedHashMap;
import 'dart:math' as math;
import 'dart:ui' show ImageFilter;

import 'package:app_icons/app_icons.dart';
import 'package:common_ui/common_ui.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../l10n/s.dart';
import '../../models/user.dart';
import '../../services/toast_service.dart';
import '../../utils/number_utils.dart';
import '../../utils/time_utils.dart';
import '../common/emoji_text.dart';
import '../common/relative_time_text.dart';
import '../content/collapsed_html_content.dart';
import 'user_profile_cover.dart';

export 'user_profile_cover.dart';

/// 用户资料页宽版排版契约（页面与骨架屏共用，避免加载完成瞬间版式跳变）。
class UserProfileWideLayout {
  UserProfileWideLayout._();

  /// 启用宽版资料与操作横排的最小实际可用宽度。
  static const double minWidth = 900;

  /// 宽屏总览的最大宽度，动态正文仍使用通用阅读宽度。
  static const double maxWidth = 1120;
}

typedef _ProfileTextMeasureKey = ({
  String text,
  TextStyle? style,
  double maxWidth,
  TextScaler textScaler,
  TextDirection textDirection,
  int? maxLines,
});

/// 个人主页高频单行文本测量结果的有界 LRU 缓存。
///
/// 仅缓存纯数值 [Size]，每次缓存未命中时在局部创建 [TextPainter] 并在 `finally` 中
/// 立即调用 [TextPainter.dispose] 释放底层原生 `Paragraph`，消除滚动/下拉期间重复
/// 排版开销的同时确保零原生排版对象泄漏。
class ProfileTextMeasureCache {
  ProfileTextMeasureCache._();

  static const int maxEntries = 64;
  static final LinkedHashMap<_ProfileTextMeasureKey, Size> _cache =
      LinkedHashMap<_ProfileTextMeasureKey, Size>();

  static int _hits = 0;
  static int _misses = 0;
  static int _undisposedPainters = 0;

  @visibleForTesting
  static int get debugCacheHits => _hits;

  @visibleForTesting
  static int get debugCacheMisses => _misses;

  @visibleForTesting
  static int get debugCacheLength => _cache.length;

  @visibleForTesting
  static int get debugUndisposedPainterCount => _undisposedPainters;

  @visibleForTesting
  static void debugReset() {
    _cache.clear();
    _hits = 0;
    _misses = 0;
    _undisposedPainters = 0;
  }

  static Size measure({
    required String text,
    required TextStyle? style,
    required double maxWidth,
    required TextScaler textScaler,
    required TextDirection textDirection,
    int? maxLines = 1,
  }) {
    final normalizedMaxWidth = maxWidth.isFinite
        ? math.max(0.0, maxWidth)
        : double.infinity;
    final key = (
      text: text,
      style: style,
      maxWidth: normalizedMaxWidth,
      textScaler: textScaler,
      textDirection: textDirection,
      maxLines: maxLines,
    );
    final cached = _cache.remove(key);
    if (cached != null) {
      _cache[key] = cached;
      assert(() {
        _hits++;
        return true;
      }());
      return cached;
    }

    assert(() {
      _misses++;
      return true;
    }());
    final painter = TextPainter(
      text: TextSpan(text: text, style: style),
      textDirection: textDirection,
      textScaler: textScaler,
      maxLines: maxLines,
    );
    assert(() {
      _undisposedPainters++;
      return true;
    }());
    final Size size;
    try {
      painter.layout(maxWidth: normalizedMaxWidth);
      size = painter.size;
    } finally {
      painter.dispose();
      assert(() {
        _undisposedPainters--;
        return true;
      }());
    }

    _cache[key] = size;
    while (_cache.length > maxEntries) {
      _cache.remove(_cache.keys.first);
    }
    return size;
  }
}

/// 复制用户名到剪贴板并给出轻触与 Toast 反馈。
void copyUsernameToClipboard(String username) {
  Clipboard.setData(ClipboardData(text: username));
  HapticFeedback.selectionClick();
  ToastService.showSuccess(S.current.feedSocialUx_usernameCopied(username));
}

/// 资料内容沿同一滚动轴上移，封面连续收起并成为模糊顶栏。
class UserProfileHeader extends StatelessWidget {
  const UserProfileHeader({
    super.key,
    required this.user,
    required this.avatar,
    required this.trailing,
    required this.onBackground,
    this.wide = false,
  });

  final User user;
  final Widget avatar;
  final Widget trailing;
  final VoidCallback onBackground;
  final bool wide;

  _ProfileHeaderLayout _layout(
    BuildContext context,
    double width,
    double topInset,
  ) {
    final style = Theme.of(
      context,
    ).textTheme.titleLarge!.copyWith(fontWeight: FontWeight.w700);
    final displayName = user.name?.trim().isNotEmpty == true
        ? user.name!
        : user.username;
    final titleHeight = ProfileTextMeasureCache.measure(
      text: displayName,
      style: style,
      maxWidth: width - 32,
      textScaler: MediaQuery.textScalerOf(context),
      textDirection: Directionality.of(context),
      maxLines: 1,
    ).height;
    final coverHeight = math.max(
      topInset + kToolbarHeight + 32,
      (width / 3).clamp(112.0, 224.0),
    );
    return _ProfileHeaderLayout(
      coverHeight: coverHeight,
      titleTop: coverHeight + (wide ? 12 : 80),
      titleHeight: titleHeight,
      titleStyle: style,
      wide: wide,
    );
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) =>
        _buildHeader(context, _layout(context, constraints.maxWidth, 0)),
  );

  Widget _buildHeader(
    BuildContext context,
    _ProfileHeaderLayout layout, {
    double shrinkOffset = 0,
    double topInset = 0,
    double pullExtent = 0,
    Widget Function(double titleOpacity, bool shareCollapsed)? toolbarBuilder,
  }) {
    final scheme = Theme.of(context).colorScheme;
    final toolbarHeight = toolbarBuilder == null
        ? 0.0
        : topInset + kToolbarHeight;
    final height = math.max(
      toolbarHeight,
      layout.height + pullExtent - shrinkOffset,
    );
    final collapsedOffset = math.max(0.0, shrinkOffset - pullExtent);
    final remainingPull = math.max(0.0, pullExtent - shrinkOffset);
    final collapseRange = math.max(1.0, layout.height - toolbarHeight);
    final collapseProgress = (collapsedOffset / collapseRange).clamp(0.0, 1.0);
    final coverHeight =
        toolbarHeight +
        remainingPull +
        (layout.coverHeight - toolbarHeight) * (1 - collapseProgress);
    final avatarProgress = (1 - collapsedOffset / 64).clamp(0.0, 1.0);
    final blurProgress = ((shrinkOffset + pullExtent) / 80).clamp(0.0, 1.0);
    final titleOpacity = layout.titleHeight <= 0
        ? 0.0
        : ((coverHeight - layout.titleTop + shrinkOffset - pullExtent) /
                  layout.titleHeight)
              .clamp(0.0, 1.0);

    return ClipRect(
      child: SizedBox(
        height: height,
        child: Stack(
          children: [
            const Positioned.fill(child: PageBackdrop()),
            Positioned(
              top: 0,
              left: 0,
              right: 0,
              height: coverHeight,
              child: ClipRect(
                key: const ValueKey('profile-header-cover'),
                child: IgnorePointer(
                  ignoring: shrinkOffset > 0 || pullExtent > 0,
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      ImageFiltered(
                        imageFilter: ImageFilter.blur(
                          sigmaX: 12 * blurProgress,
                          sigmaY: 12 * blurProgress,
                        ),
                        enabled: blurProgress > 0,
                        child: UserProfileCover(
                          imageUrl: user.backgroundUrl,
                          heroTag: 'user_cover_${user.username}',
                          onTap: onBackground,
                        ),
                      ),
                      IgnorePointer(
                        child: ColoredBox(
                          color: scheme.surface.withValues(
                            alpha: 0.28 * blurProgress,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
            // 头像跨越封面下缘独立淡出，其他资料在封面下方裁切。
            Positioned(
              left: wide ? 24 : 16,
              top: layout.coverHeight + pullExtent - 16 - shrinkOffset,
              width: 80,
              height: 80,
              child: KeyedSubtree(
                key: const ValueKey('profile-avatar'),
                child: IgnorePointer(
                  ignoring: avatarProgress == 0,
                  child: Opacity(
                    key: const ValueKey('profile-avatar-opacity'),
                    opacity: avatarProgress * avatarProgress,
                    child: Transform.scale(
                      scale: 0.5 + 0.5 * avatarProgress,
                      child: avatar,
                    ),
                  ),
                ),
              ),
            ),
            Positioned.fill(
              top: coverHeight,
              child: ClipRect(
                key: const ValueKey('profile-header-content-clip'),
                child: Stack(
                  children: [
                    Positioned(
                      right: 16,
                      top:
                          layout.coverHeight +
                          pullExtent +
                          8 -
                          shrinkOffset -
                          coverHeight,
                      child: trailing,
                    ),
                    Positioned(
                      left: wide ? 128 : 16,
                      right: wide ? 80 : 16,
                      top:
                          layout.titleTop +
                          pullExtent -
                          shrinkOffset -
                          coverHeight,
                      child: _CopyableUsername(
                        username: user.username,
                        tapToCopy: false,
                        child: Text(
                          user.name?.trim().isNotEmpty == true
                              ? user.name!
                              : user.username,
                          key: const ValueKey('profile-display-name'),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: layout.titleStyle,
                        ),
                      ),
                    ),
                    if (wide)
                      Positioned(
                        left: 128,
                        right: 80,
                        top:
                            layout.titleTop +
                            layout.titleHeight +
                            4 +
                            pullExtent -
                            shrinkOffset -
                            coverHeight,
                        child: _CopyableUsername(
                          username: user.username,
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Flexible(
                                child: Text(
                                  '@${user.username}',
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: Theme.of(context).textTheme.bodyMedium
                                      ?.copyWith(
                                        color: scheme.onSurfaceVariant,
                                      ),
                                ),
                              ),
                              const SizedBox(width: 4),
                              Icon(
                                Symbols.content_copy_rounded,
                                size: 13,
                                color: scheme.onSurfaceVariant.withValues(
                                  alpha: 0.72,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            ),
            if (toolbarBuilder != null)
              Positioned(
                top: remainingPull,
                left: 0,
                right: 0,
                height: toolbarHeight,
                child: IconButtonTheme(
                  data: IconButtonThemeData(
                    style:
                        (Theme.of(context).iconButtonTheme.style ??
                                const ButtonStyle())
                            .copyWith(
                              fixedSize: const WidgetStatePropertyAll(
                                Size.square(40),
                              ),
                              shape: WidgetStatePropertyAll(
                                context.shapes.circle() as OutlinedBorder,
                              ),
                              foregroundColor: WidgetStatePropertyAll(
                                scheme.onSurface,
                              ),
                              backgroundColor: WidgetStatePropertyAll(
                                scheme.surface.withValues(alpha: 0.72),
                              ),
                            ),
                  ),
                  child: toolbarBuilder(
                    titleOpacity,
                    layout.coverHeight + 8 + pullExtent - shrinkOffset <=
                        coverHeight,
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class UserProfileHeaderDelegate extends SliverPersistentHeaderDelegate {
  UserProfileHeaderDelegate({
    required BuildContext context,
    required double width,
    required this.header,
    required this.toolbarBuilder,
    required this.topInset,
    this.pullExtent = 0,
  }) : _layout = header._layout(context, width, topInset);

  final UserProfileHeader header;
  final Widget Function(double titleOpacity, bool shareCollapsed)
  toolbarBuilder;
  final double topInset;
  final double pullExtent;
  final _ProfileHeaderLayout _layout;

  @override
  double get minExtent => topInset + kToolbarHeight;
  @override
  double get maxExtent => _layout.height + pullExtent;

  @override
  Widget build(
    BuildContext context,
    double shrinkOffset,
    bool overlapsContent,
  ) => header._buildHeader(
    context,
    _layout,
    shrinkOffset: shrinkOffset.clamp(0.0, maxExtent - minExtent),
    topInset: topInset,
    pullExtent: pullExtent,
    toolbarBuilder: toolbarBuilder,
  );

  @override
  bool shouldRebuild(UserProfileHeaderDelegate oldDelegate) => true;
}

class _ProfileHeaderLayout {
  const _ProfileHeaderLayout({
    required this.coverHeight,
    required this.titleTop,
    required this.titleHeight,
    required this.titleStyle,
    required this.wide,
  });
  final double coverHeight;
  final double titleTop;
  final double titleHeight;
  final TextStyle titleStyle;
  final bool wide;
  double get height => wide
      ? math.max(coverHeight + 80, titleTop + titleHeight + 32)
      : titleTop + titleHeight + 2;
}

/// 复制交互只覆盖文字本身，保留原有排版和辅助功能提示。
class _CopyableUsername extends StatelessWidget {
  const _CopyableUsername({
    required this.username,
    required this.child,
    this.tapToCopy = true,
  });

  final String username;
  final Widget child;
  final bool tapToCopy;

  @override
  Widget build(BuildContext context) => Align(
    alignment: AlignmentDirectional.centerStart,
    widthFactor: 1,
    child: Semantics(
      onLongPressHint: context.l10n.feedSocialUx_userCardCopyUsername,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: tapToCopy ? () => copyUsernameToClipboard(username) : null,
        onLongPress: () => copyUsernameToClipboard(username),
        child: child,
      ),
    ),
  );
}

/// 身份、NodeSeek 核心统计胶囊、关注数据和简介按阅读顺序排列，长内容保持自然高度。
class UserProfileDetails extends StatelessWidget {
  const UserProfileDetails({
    super.key,
    required this.user,
    this.summary,
    required this.onAbout,
    required this.onFollowing,
    required this.onFollowers,
    this.statusIcon,
    this.restriction,
    this.showUsername = true,
    this.isBlocked = false,
  });

  final User user;
  final UserSummary? summary;
  final VoidCallback onAbout;
  final VoidCallback onFollowing;
  final VoidCallback onFollowers;
  final Widget? statusIcon;
  final Widget? restriction;
  final bool showUsername;
  final bool isBlocked;

  String _blockedBadgeLabel(BuildContext context) {
    final v = context.l10n['reader_editor_ux.reader_editor_ux_user_blocked_badge'];
    return v is String && v.isNotEmpty ? v : '已屏蔽';
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final muted = theme.textTheme.bodyMedium?.copyWith(
      color: scheme.onSurfaceVariant,
    );
    final description = user.status?.description?.trim();
    final chickens = user.gamificationScore ?? summary?.likesReceived;

    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 0),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (showUsername)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: Wrap(
                spacing: 8,
                runSpacing: 6,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  _CopyableUsername(
                    username: user.username,
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text('@${user.username}', style: muted),
                        const SizedBox(width: 4),
                        Icon(
                          Symbols.content_copy_rounded,
                          size: 13,
                          color: scheme.onSurfaceVariant.withValues(alpha: 0.72),
                        ),
                      ],
                    ),
                  ),
                  if (isBlocked)
                    _statPill(
                      context,
                      icon: Symbols.block_rounded,
                      text: _blockedBadgeLabel(context),
                      background: scheme.errorContainer.withValues(alpha: 0.72),
                      foreground: scheme.onErrorContainer,
                    ),
                ],
              ),
            )
          else if (isBlocked)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: _statPill(
                context,
                icon: Symbols.block_rounded,
                text: _blockedBadgeLabel(context),
                background: scheme.errorContainer.withValues(alpha: 0.72),
                foreground: scheme.onErrorContainer,
              ),
            ),

          // NodeSeek 核心统计胶囊：Lv 等级 / 鸡腿 / 主题 / 评论 / 加入天数
          Wrap(
            spacing: 8,
            runSpacing: 6,
            children: [
              _statPill(
                context,
                icon: Symbols.diamond_rounded,
                text: 'Lv.${user.trustLevel}',
                background: scheme.primaryContainer.withValues(alpha: 0.72),
                foreground: scheme.onPrimaryContainer,
                bold: true,
              ),
              if (chickens != null)
                _statPill(
                  context,
                  icon: Symbols.restaurant_menu_rounded,
                  text:
                      '${NumberUtils.formatCount(chickens)} ${context.l10n.feedSocialUx_userCardChickens}',
                ),
              if (summary != null) ...[
                _statPill(
                  context,
                  icon: Symbols.article_rounded,
                  text:
                      '${NumberUtils.formatCount(summary!.topicCount)} ${context.l10n.feedSocialUx_userCardTopics}',
                ),
                _statPill(
                  context,
                  icon: Symbols.chat_bubble_rounded,
                  text:
                      '${NumberUtils.formatCount(summary!.postCount)} ${context.l10n.feedSocialUx_userCardComments}',
                ),
                if (summary!.daysVisited > 0)
                  _statPill(
                    context,
                    icon: Symbols.timer_rounded,
                    text:
                        '${summary!.daysVisited} ${context.l10n.feedSocialUx_userCardDaysJoined}',
                  ),
              ],
            ],
          ),

          if (description != null && description.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (statusIcon != null) ...[
                    statusIcon!,
                    const SizedBox(width: 8),
                  ],
                  Expanded(child: EmojiText(description)),
                ],
              ),
            ),

          if (restriction != null)
            Padding(
              padding: const EdgeInsets.only(top: 12),
              child: restriction!,
            ),

          if (user.bio?.isNotEmpty == true)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: InkWell(
                onTap: onAbout,
                borderRadius: context.shapes.borderRadius(8),
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 4),
                  child: CollapsedHtmlContent(
                    html: user.bio!,
                    maxLines: 3,
                    textStyle: theme.textTheme.bodyMedium,
                  ),
                ),
              ),
            ),

          if (user.location?.isNotEmpty == true ||
              user.createdAt != null ||
              user.lastSeenAt != null)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Wrap(
                spacing: 14,
                runSpacing: 6,
                children: [
                  if (user.location?.isNotEmpty == true)
                    _metadata(
                      context,
                      Symbols.location_on_rounded,
                      Text(user.location!, style: muted),
                    ),
                  if (user.createdAt != null)
                    _metadata(
                      context,
                      Symbols.calendar_month_rounded,
                      Text(
                        '${context.l10n.userProfile_joinDate} ${TimeUtils.formatFullDate(user.createdAt)}',
                        style: muted,
                      ),
                    ),
                  if (user.lastSeenAt != null)
                    _metadata(
                      context,
                      Symbols.schedule_rounded,
                      RelativeTimeText(dateTime: user.lastSeenAt!, style: muted),
                    ),
                ],
              ),
            ),

          if (user.totalFollowing != null || user.totalFollowers != null)
            Wrap(
              spacing: 20,
              children: [
                if (user.totalFollowing != null)
                  _followCount(
                    context,
                    user.totalFollowing!,
                    context.l10n.userProfile_following,
                    onFollowing,
                  ),
                if (user.totalFollowers != null)
                  _followCount(
                    context,
                    user.totalFollowers!,
                    context.l10n.userProfile_followers,
                    onFollowers,
                  ),
              ],
            ),
        ],
      ),
    );
  }

  Widget _statPill(
    BuildContext context, {
    required IconData icon,
    required String text,
    Color? background,
    Color? foreground,
    bool bold = false,
  }) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final fg = foreground ?? scheme.onSurfaceVariant;
    final bg =
        background ?? scheme.surfaceContainerHighest.withValues(alpha: 0.55);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      decoration: ShapeDecoration(
        color: bg,
        shape: RoundedSuperellipseBorder(
          borderRadius: context.shapes.borderRadius(8),
        ),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          ExcludeSemantics(child: Icon(icon, size: 13, color: fg)),
          const SizedBox(width: 4),
          Text(
            text,
            style: theme.textTheme.labelSmall?.copyWith(
              color: fg,
              fontWeight: bold ? FontWeight.w700 : FontWeight.w600,
            ),
          ),
        ],
      ),
    );
  }

  Widget _metadata(BuildContext context, IconData icon, Widget child) => Row(
    mainAxisSize: MainAxisSize.min,
    children: [
      ExcludeSemantics(
        child: Icon(
          icon,
          size: 16,
          color: Theme.of(context).colorScheme.onSurfaceVariant,
        ),
      ),
      const SizedBox(width: 4),
      Flexible(child: child),
    ],
  );

  Widget _followCount(
    BuildContext context,
    int count,
    String label,
    VoidCallback onTap,
  ) {
    final theme = Theme.of(context);
    return TextButton(
      onPressed: onTap,
      style: TextButton.styleFrom(
        padding: EdgeInsets.zero,
        foregroundColor: theme.colorScheme.onSurface,
        minimumSize: const Size(48, 48),
      ),
      child: Text.rich(
        TextSpan(
          children: [
            TextSpan(
              text: NumberUtils.formatCount(count),
              style: const TextStyle(fontWeight: FontWeight.w600),
            ),
            TextSpan(
              text: ' $label',
              style: TextStyle(color: theme.colorScheme.onSurfaceVariant),
            ),
          ],
        ),
        style: theme.textTheme.bodyMedium,
      ),
    );
  }
}
