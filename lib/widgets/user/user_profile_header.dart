import 'dart:collection';
import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../l10n/s.dart';
import '../../models/user.dart';
import '../../services/app_cache_manager.dart';
import '../../services/toast_service.dart';
import '../../utils/number_utils.dart';
import '../../utils/time_utils.dart';
import '../../utils/url_helper.dart';
import '../common/flair_badge.dart';
import '../common/grain_gradient_background.dart';
import '../common/relative_time_text.dart';
import '../common/smart_avatar.dart';
import '../content/collapsed_html_content.dart';

/// 文本测量缓存：避免个人主页在折叠/滚动过程中反复创建 TextPainter 造成抖动。
class ProfileTextMeasureCache {
  ProfileTextMeasureCache({this.maxEntries = 64});

  final int maxEntries;
  final LinkedHashMap<String, double> _heights = LinkedHashMap<String, double>();

  double measureHeight({
    required String text,
    required TextStyle style,
    required double maxWidth,
    required TextDirection textDirection,
    int? maxLines,
  }) {
    final roundedWidth = (maxWidth * 2).round() / 2.0;
    final key =
        '$roundedWidth|${maxLines ?? -1}|${style.fontSize}|${style.height}|$text';
    final cached = _heights.remove(key);
    if (cached != null) {
      _heights[key] = cached;
      return cached;
    }

    final painter = TextPainter(
      text: TextSpan(text: text, style: style),
      maxLines: maxLines,
      textDirection: textDirection,
    )..layout(maxWidth: maxWidth);
    final height = painter.size.height;
    painter.dispose();

    _heights[key] = height;
    while (_heights.length > maxEntries) {
      _heights.remove(_heights.keys.first);
    }
    return height;
  }

  void clear() => _heights.clear();
}

/// 可点击复制的 `@username` 标签。
class CopyableUsername extends StatelessWidget {
  const CopyableUsername({
    super.key,
    required this.username,
    this.style,
    this.iconColor,
  });

  final String username;
  final TextStyle? style;
  final Color? iconColor;

  void _copy() {
    Clipboard.setData(ClipboardData(text: username));
    HapticFeedback.selectionClick();
    ToastService.showSuccess(S.current.feedSocialUx_usernameCopied(username));
  }

  @override
  Widget build(BuildContext context) {
    final effectiveColor =
        iconColor ?? Colors.white.withValues(alpha: 0.72);
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: _copy,
      onLongPress: _copy,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Flexible(
            child: Text(
              '@$username',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style:
                  style ??
                  TextStyle(
                    color: Colors.white.withValues(alpha: 0.85),
                    fontSize: 13,
                  ),
            ),
          ),
          const SizedBox(width: 4),
          Icon(Icons.copy_rounded, size: 12, color: effectiveColor),
        ],
      ),
    );
  }
}

/// 程序化纹理封面：基于用户名/UID 生成确定性几何点阵/光弧，
/// 叠加现有 [GrainGradientBackground] 与可选自定义背景图。
class UserProfileCover extends StatelessWidget {
  const UserProfileCover({
    super.key,
    required this.seed,
    required this.expandedHeight,
    required this.collapseProgress,
    this.backgroundUrl,
  });

  final String seed;
  final double expandedHeight;

  /// 展开度：1.0 = 完全展开，0.0 = 完全收起。
  final double collapseProgress;
  final String? backgroundUrl;

  @override
  Widget build(BuildContext context) {
    final hasBackground = backgroundUrl != null && backgroundUrl!.isNotEmpty;
    final cs = Theme.of(context).colorScheme;

    return Stack(
      fit: StackFit.expand,
      children: [
        Positioned.fill(
          child: ClipRect(
            child: OverflowBox(
              alignment: Alignment.topCenter,
              maxHeight: expandedHeight,
              child: SizedBox(
                height: expandedHeight,
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    const GrainGradientBackground(),
                    RepaintBoundary(
                      child: CustomPaint(
                        painter: _ProceduralCoverPatternPainter(
                          seed: seed,
                          accentColor: cs.primaryContainer,
                          secondaryColor: cs.tertiaryContainer,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
        if (hasBackground)
          Image(
            image: appImageProvider(UrlHelper.resolveUrlWithCdn(backgroundUrl!)),
            fit: BoxFit.cover,
            alignment: Alignment.center,
            frameBuilder: (context, child, frame, wasSynchronouslyLoaded) {
              if (wasSynchronouslyLoaded || frame != null) {
                return AnimatedOpacity(
                  opacity: frame != null ? 1.0 : 0.0,
                  duration: const Duration(milliseconds: 300),
                  child: child,
                );
              }
              return const SizedBox.shrink();
            },
            errorBuilder: (_, _, _) => const SizedBox.shrink(),
          ),
        ColoredBox(
          color: Color.lerp(
            Colors.black.withValues(alpha: 0.56),
            Colors.black.withValues(alpha: 0.84),
            Curves.easeOut.transform(1.0 - collapseProgress),
          )!,
        ),
      ],
    );
  }
}

class _ProceduralCoverPatternPainter extends CustomPainter {
  const _ProceduralCoverPatternPainter({
    required this.seed,
    required this.accentColor,
    required this.secondaryColor,
  });

  final String seed;
  final Color accentColor;
  final Color secondaryColor;

  int _stableHash(String value) {
    var hash = 0x811c9dc5;
    for (final unit in value.codeUnits) {
      hash ^= unit;
      hash = (hash * 0x01000193) & 0x7fffffff;
    }
    return hash;
  }

  @override
  void paint(Canvas canvas, Size size) {
    final rng = math.Random(_stableHash(seed));
    // 柔光几何圆弧
    for (var i = 0; i < 3; i++) {
      final cx = size.width * (0.15 + rng.nextDouble() * 0.78);
      final cy = size.height * (0.1 + rng.nextDouble() * 0.65);
      final radius = size.shortestSide * (0.24 + rng.nextDouble() * 0.34);
      final paint = Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.2
        ..color = (i.isEven ? accentColor : secondaryColor).withValues(
          alpha: 0.14,
        );
      canvas.drawCircle(Offset(cx, cy), radius, paint);
    }

    // 稀疏点阵纹理
    final dotPaint = Paint()..color = Colors.white.withValues(alpha: 0.08);
    final step = 28.0;
    final offsetX = (rng.nextDouble() * step);
    final offsetY = (rng.nextDouble() * step);
    for (var x = offsetX; x < size.width; x += step) {
      for (var y = offsetY; y < size.height; y += step) {
        if (rng.nextDouble() > 0.62) {
          canvas.drawCircle(Offset(x, y), 1.3, dotPaint);
        }
      }
    }
  }

  @override
  bool shouldRepaint(covariant _ProceduralCoverPatternPainter oldDelegate) =>
      oldDelegate.seed != seed ||
      oldDelegate.accentColor != accentColor ||
      oldDelegate.secondaryColor != secondaryColor;
}

/// 模块化用户主页展开头部。
class UserProfileHeader extends StatelessWidget {
  const UserProfileHeader({
    super.key,
    required this.user,
    required this.summary,
    required this.isOwnProfile,
    required this.hasInfo,
    required this.followButton,
    required this.onAvatarTap,
    required this.onShowUserInfo,
    required this.statusEmojiBuilder,
    this.onTapFollowing,
    this.onTapFollowers,
    this.measureCache,
  });

  final User? user;
  final UserSummary? summary;
  final bool isOwnProfile;
  final bool hasInfo;
  final Widget followButton;
  final VoidCallback onAvatarTap;
  final VoidCallback onShowUserInfo;
  final Widget Function(UserStatus status) statusEmojiBuilder;
  final VoidCallback? onTapFollowing;
  final VoidCallback? onTapFollowers;
  final ProfileTextMeasureCache? measureCache;

  @override
  Widget build(BuildContext context) {
    final currentUser = user;
    final hasBio = currentUser?.bio != null && currentUser!.bio!.isNotEmpty;
    final bioHeight = _resolveBioHeight(context, hasBio ? currentUser.bio! : '');

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        // 头像 + 显示名 + @username（可点击复制）+ 关注按钮
        Row(
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            GestureDetector(
              onTap: onAvatarTap,
              child: Container(
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  border: Border.all(color: Colors.white, width: 2),
                ),
                child: AvatarWithFlair(
                  flairSize: 30,
                  flairRight: -7,
                  flairBottom: -4,
                  flairUrl: currentUser?.flairUrl,
                  flairName: currentUser?.flairName,
                  flairBgColor: currentUser?.flairBgColor,
                  flairColor: currentUser?.flairColor,
                  avatar: Hero(
                    tag: 'user_avatar_${currentUser?.username ?? ''}',
                    child: SmartAvatar(
                      imageUrl: currentUser?.getAvatarUrl() != null
                          ? currentUser!.getAvatarUrl(size: 144)
                          : null,
                      radius: 36,
                      fallbackText: currentUser?.username,
                    ),
                  ),
                ),
              ),
            ),
            const SizedBox(width: 16),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Row(
                    children: [
                      Flexible(
                        child: Text(
                          currentUser?.name?.isNotEmpty == true
                              ? currentUser!.name!
                              : (currentUser?.username ?? ''),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 22,
                            fontWeight: FontWeight.bold,
                            shadows: [
                              Shadow(
                                color: Colors.black45,
                                offset: Offset(0, 1),
                                blurRadius: 2,
                              ),
                            ],
                          ),
                        ),
                      ),
                      if (currentUser?.status != null) ...[
                        const SizedBox(width: 8),
                        Padding(
                          padding: const EdgeInsets.only(top: 4),
                          child: statusEmojiBuilder(currentUser!.status!),
                        ),
                      ],
                    ],
                  ),
                  if (currentUser?.username != null)
                    Padding(
                      padding: const EdgeInsets.only(top: 2, bottom: 6),
                      child: CopyableUsername(username: currentUser!.username),
                    )
                  else
                    const SizedBox(height: 6),
                ],
              ),
            ),
            if (currentUser != null && !isOwnProfile) ...[
              const SizedBox(width: 12),
              followButton,
            ],
          ],
        ),
        const SizedBox(height: 16),

        // 封禁/禁言 与 简介互斥
        if (currentUser != null &&
            (currentUser.isSuspended || currentUser.isSilenced))
          GestureDetector(
            onTap: onShowUserInfo,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (currentUser.isSuspended) ...[
                  _RestrictionBanner(
                    icon: Icons.block_rounded,
                    label: currentUser.isSuspendedForever
                        ? context.l10n.userProfile_suspendedBannerForever
                        : context.l10n.userProfile_suspendedBannerUntil(
                            TimeUtils.formatFullDate(currentUser.suspendedTill),
                          ),
                    reason: currentUser.suspendReason,
                    color: Colors.redAccent,
                  ),
                  if (currentUser.isSilenced) const SizedBox(height: 8),
                ],
                if (currentUser.isSilenced)
                  _RestrictionBanner(
                    icon: Icons.mic_off_rounded,
                    label: currentUser.isSilencedForever
                        ? context.l10n.userProfile_silencedBannerForever
                        : context.l10n.userProfile_silencedBannerUntil(
                            TimeUtils.formatFullDate(currentUser.silencedTill),
                          ),
                    reason: currentUser.silenceReason,
                    color: Colors.orangeAccent,
                  ),
              ],
            ),
          )
        else ...[
          const SizedBox(height: 8),
          GestureDetector(
            onTap: hasInfo ? onShowUserInfo : null,
            child: Container(
              constraints: BoxConstraints(minHeight: bioHeight.clamp(48.0, 56.0)),
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              decoration: BoxDecoration(
                color: Colors.white.withValues(alpha: 0.1),
                borderRadius: BorderRadius.circular(10),
              ),
              child: Row(
                children: [
                  Expanded(
                    child: hasBio
                        ? CollapsedHtmlContent(
                            html: currentUser.bio!,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            textStyle: TextStyle(
                              color: Colors.white.withValues(alpha: 0.9),
                              fontSize: 14,
                              height: 1.3,
                            ),
                          )
                        : Text(
                            context.l10n.userProfile_noBio,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              color: Colors.white.withValues(alpha: 0.5),
                              fontSize: 14,
                              height: 1.3,
                              fontStyle: FontStyle.italic,
                            ),
                          ),
                  ),
                  if (hasInfo) ...[
                    const SizedBox(width: 8),
                    Icon(
                      Icons.chevron_right,
                      size: 16,
                      color: Colors.white.withValues(alpha: 0.6),
                    ),
                  ],
                ],
              ),
            ),
          ),
        ],

        const SizedBox(height: 14),
        if (summary != null && currentUser != null)
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (currentUser.totalFollowing != null ||
                  currentUser.totalFollowers != null)
                Wrap(
                  spacing: 16,
                  children: [
                    if (currentUser.totalFollowing != null)
                      GestureDetector(
                        onTap: onTapFollowing,
                        child: _ProfileStatSlot(
                          value: NumberUtils.formatCount(
                            currentUser.totalFollowing!,
                          ),
                          label: context.l10n.userProfile_following,
                          rawValue: currentUser.totalFollowing!,
                        ),
                      ),
                    if (currentUser.totalFollowers != null)
                      GestureDetector(
                        onTap: onTapFollowers,
                        child: _ProfileStatSlot(
                          value: NumberUtils.formatCount(
                            currentUser.totalFollowers!,
                          ),
                          label: context.l10n.userProfile_followers,
                          rawValue: currentUser.totalFollowers!,
                        ),
                      ),
                  ],
                ),
              if (currentUser.totalFollowing != null ||
                  currentUser.totalFollowers != null)
                const SizedBox(height: 8),
              Wrap(
                spacing: 16,
                runSpacing: 6,
                children: [
                  _ProfileStatSlot(
                    value: summary!.daysVisited.toString(),
                    label: context.l10n.feedSocialUx_userCardDaysJoined,
                    rawValue: summary!.daysVisited,
                  ),
                  _ProfileStatSlot(
                    value: NumberUtils.formatCount(currentUser.trustLevel),
                    label: context.l10n.feedSocialUx_userCardLevel,
                    rawValue: currentUser.trustLevel,
                  ),
                  _ProfileStatSlot(
                    value:
                        (currentUser.gamificationScore ??
                                summary!.likesReceived)
                            .toString(),
                    label: context.l10n.feedSocialUx_userCardChickens,
                    rawValue:
                        currentUser.gamificationScore ?? summary!.likesReceived,
                  ),
                  _ProfileStatSlot(
                    value: NumberUtils.formatCount(summary!.topicCount),
                    label: context.l10n.feedSocialUx_userCardTopics,
                    rawValue: summary!.topicCount,
                  ),
                  _ProfileStatSlot(
                    value: NumberUtils.formatCount(summary!.postCount),
                    label: context.l10n.feedSocialUx_userCardComments,
                    rawValue: summary!.postCount,
                  ),
                ],
              ),
            ],
          ),

        if (currentUser?.lastPostedAt != null ||
            currentUser?.lastSeenAt != null) ...[
          const SizedBox(height: 12),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
            decoration: BoxDecoration(
              color: Colors.white.withValues(alpha: 0.15),
              borderRadius: BorderRadius.circular(12),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Icon(
                  Icons.flash_on_rounded,
                  size: 12,
                  color: Colors.white70,
                ),
                const SizedBox(width: 4),
                RelativeTimeText(
                  dateTime:
                      currentUser?.lastSeenAt ?? currentUser!.lastPostedAt!,
                  style: const TextStyle(color: Colors.white70, fontSize: 11),
                ),
              ],
            ),
          ),
        ],
      ],
    );
  }

  double _resolveBioHeight(BuildContext context, String rawHtml) {
    final plain = rawHtml.replaceAll(RegExp(r'<[^>]*>'), ' ').trim();
    if (plain.isEmpty || measureCache == null) return 52.0;
    final maxWidth = (MediaQuery.sizeOf(context).width - 88).clamp(
      120.0,
      760.0,
    );
    final measured = measureCache!.measureHeight(
      text: plain,
      style: const TextStyle(fontSize: 14, height: 1.3),
      maxWidth: maxWidth,
      textDirection: Directionality.of(context),
      maxLines: 2,
    );
    return measured + 16;
  }
}

/// 收起态标题栏组件。
class UserProfileCollapsedTitle extends StatelessWidget {
  const UserProfileCollapsedTitle({
    super.key,
    required this.user,
    required this.opacity,
    required this.onTap,
  });

  final User? user;
  final double opacity;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: opacity > 0.5 ? onTap : null,
      behavior: HitTestBehavior.opaque,
      child: Opacity(
        opacity: opacity,
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            AvatarWithFlair(
              flairSize: 14,
              flairRight: -3,
              flairBottom: -1,
              flairUrl: user?.flairUrl,
              flairName: user?.flairName,
              flairBgColor: user?.flairBgColor,
              flairColor: user?.flairColor,
              avatar: SmartAvatar(
                imageUrl: user?.getAvatarUrl() != null
                    ? user!.getAvatarUrl(size: 64)
                    : null,
                radius: 16,
                fallbackText: user?.username,
                border: Border.all(color: Colors.white70, width: 1),
              ),
            ),
            const SizedBox(width: 12),
            Flexible(
              child: Text(
                user?.name?.isNotEmpty == true
                    ? user!.name!
                    : (user?.username ?? ''),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 16,
                  fontWeight: FontWeight.bold,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _ProfileStatSlot extends StatelessWidget {
  const _ProfileStatSlot({
    required this.value,
    required this.label,
    required this.rawValue,
  });

  final String value;
  final String label;
  final int rawValue;

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: '$rawValue',
      child: Row(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.baseline,
        textBaseline: TextBaseline.alphabetic,
        children: [
          Text(
            value,
            style: const TextStyle(
              color: Colors.white,
              fontSize: 17,
              fontWeight: FontWeight.bold,
            ),
          ),
          const SizedBox(width: 4),
          Text(
            label,
            style: TextStyle(
              color: Colors.white.withValues(alpha: 0.7),
              fontSize: 12,
            ),
          ),
        ],
      ),
    );
  }
}

class _RestrictionBanner extends StatelessWidget {
  const _RestrictionBanner({
    required this.icon,
    required this.label,
    required this.reason,
    required this.color,
  });

  final IconData icon;
  final String label;
  final String? reason;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.15),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: color.withValues(alpha: 0.3)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(icon, size: 16, color: color),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  label,
                  style: TextStyle(
                    color: color,
                    fontSize: 13,
                    fontWeight: FontWeight.bold,
                  ),
                ),
              ),
            ],
          ),
          if (reason != null && reason!.isNotEmpty) ...[
            const SizedBox(height: 6),
            Text(
              reason!,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                color: Colors.white.withValues(alpha: 0.8),
                fontSize: 12,
                height: 1.4,
              ),
            ),
          ],
        ],
      ),
    );
  }
}
