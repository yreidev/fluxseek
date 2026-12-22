import 'dart:collection';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../l10n/s.dart';
import '../../models/user.dart';
import '../../pages/user_profile_page.dart';
import '../../providers/nodeseek_providers.dart';
import '../../services/nodeseek/node_seek_service.dart';
import '../../services/toast_service.dart';
import '../../utils/dialog_utils.dart';
import '../../utils/number_utils.dart';
import '../../utils/platform_utils.dart';
import '../common/skeleton.dart';
import '../common/smart_avatar.dart';
import '../content/collapsed_html_content.dart';

class _CachedUserCardData {
  _CachedUserCardData({
    required this.user,
    required this.summary,
    required this.cachedAt,
  });

  final User user;
  final UserSummary summary;
  final DateTime cachedAt;
}

/// 顶层便捷入口：弹出用户资料卡（桌面端锚定浮层，移动端贴底 Sheet）。
Future<void> showUserCard(
  BuildContext context, {
  required String username,
  int? uid,
  Rect? anchorRect,
  User? initialUser,
  VoidCallback? onOpenProfile,
}) {
  return UserCard.show(
    context,
    username: username,
    uid: uid,
    anchorRect: anchorRect,
    initialUser: initialUser,
    onOpenProfile: onOpenProfile,
  );
}

/// 适配 NodeSeek 字段的用户资料卡片（桌面锚定浮层 / 移动底部弹层双形态）。
///
/// 展示：头像、显示名、`@username`（点击复制）、等级、鸡腿、主题/评论、加入天数、简介与关注操作。
class UserCard extends ConsumerStatefulWidget {
  const UserCard({
    super.key,
    required this.username,
    this.uid,
    this.initialUser,
    this.onClose,
    this.onOpenProfile,
    this.embedded = false,
  });

  final String username;
  final int? uid;
  final User? initialUser;
  final VoidCallback? onClose;
  final VoidCallback? onOpenProfile;
  final bool embedded;

  static const Duration _cacheTtl = Duration(seconds: 30);
  static const int _maxCacheEntries = 24;
  static final LinkedHashMap<String, _CachedUserCardData> _cache =
      LinkedHashMap<String, _CachedUserCardData>();

  static String _cacheKey(String username, int? uid) =>
      uid != null && uid > 0 ? 'uid:$uid' : 'u:${username.toLowerCase()}';

  static _CachedUserCardData? _getCached(String username, int? uid) {
    final key = _cacheKey(username, uid);
    final entry = _cache[key];
    if (entry == null) return null;
    if (DateTime.now().difference(entry.cachedAt) > _cacheTtl) {
      _cache.remove(key);
      return null;
    }
    return entry;
  }

  static void _putCache(String username, int? uid, User user, UserSummary sum) {
    final key = _cacheKey(username, uid);
    _cache[key] = _CachedUserCardData(
      user: user,
      summary: sum,
      cachedAt: DateTime.now(),
    );
    while (_cache.length > _maxCacheEntries) {
      _cache.remove(_cache.keys.first);
    }
  }

  /// 显示用户卡：桌面端有 [anchorRect]（或宽屏）使用锚定浮层，移动端使用贴底弹层。
  static Future<void> show(
    BuildContext context, {
    required String username,
    int? uid,
    Rect? anchorRect,
    User? initialUser,
    VoidCallback? onOpenProfile,
  }) {
    final usePopup =
        (PlatformUtils.isDesktop || MediaQuery.sizeOf(context).width >= 720) &&
        anchorRect != null;

    if (usePopup) {
      return showAppGeneralDialog<void>(
        context: context,
        barrierDismissible: true,
        barrierLabel: S.current.common_close,
        barrierColor: Colors.black26,
        transitionDuration: const Duration(milliseconds: 180),
        pageBuilder: (dialogContext, animation, secondaryAnimation) {
          final screen = MediaQuery.sizeOf(dialogContext);
          const cardWidth = 340.0;
          const estimatedHeight = 320.0;
          final padding = MediaQuery.paddingOf(dialogContext);

          double left = anchorRect.left;
          if (left + cardWidth > screen.width - 12 - padding.right) {
            left = anchorRect.right - cardWidth;
          }
          left = left.clamp(
            12.0 + padding.left,
            (screen.width - cardWidth - 12 - padding.right).clamp(
              12.0,
              double.infinity,
            ),
          );

          double top = anchorRect.bottom + 8;
          if (top + estimatedHeight > screen.height - 12 - padding.bottom) {
            top = anchorRect.top - estimatedHeight - 8;
          }
          top = top.clamp(
            12.0 + padding.top,
            (screen.height - estimatedHeight - 12 - padding.bottom).clamp(
              12.0,
              double.infinity,
            ),
          );

          return Stack(
            children: [
              Positioned(
                left: left,
                top: top,
                width: cardWidth,
                child: Material(
                  color: Theme.of(dialogContext).colorScheme.surface,
                  elevation: 10,
                  borderRadius: BorderRadius.circular(20),
                  clipBehavior: Clip.antiAlias,
                  child: UserCard(
                    username: username,
                    uid: uid,
                    initialUser: initialUser,
                    embedded: true,
                    onClose: () => Navigator.of(dialogContext).pop(),
                    onOpenProfile: onOpenProfile,
                  ),
                ),
              ),
            ],
          );
        },
        transitionBuilder: (context, animation, _, child) {
          final curved = CurvedAnimation(
            parent: animation,
            curve: Curves.easeOutCubic,
          );
          return FadeTransition(
            opacity: curved,
            child: ScaleTransition(
              scale: Tween<double>(begin: 0.94, end: 1.0).animate(curved),
              child: child,
            ),
          );
        },
      );
    }

    return showAppBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (sheetContext) => SafeArea(
        top: false,
        child: Container(
          decoration: BoxDecoration(
            color: Theme.of(sheetContext).colorScheme.surface,
            borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
          ),
          clipBehavior: Clip.antiAlias,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                margin: const EdgeInsets.symmetric(vertical: 10),
                width: 34,
                height: 4,
                decoration: BoxDecoration(
                  color: Theme.of(
                    sheetContext,
                  ).colorScheme.outlineVariant.withValues(alpha: 0.6),
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
              UserCard(
                username: username,
                uid: uid,
                initialUser: initialUser,
                embedded: true,
                onClose: () => Navigator.of(sheetContext).pop(),
                onOpenProfile: onOpenProfile,
              ),
            ],
          ),
        ),
      ),
    );
  }

  @override
  ConsumerState<UserCard> createState() => _UserCardState();
}

class _UserCardState extends ConsumerState<UserCard> {
  User? _user;
  UserSummary? _summary;
  bool _isLoading = true;
  String? _error;
  bool _isFollowed = false;
  bool _isFollowLoading = false;

  @override
  void initState() {
    super.initState();
    _user = widget.initialUser;
    _isFollowed = widget.initialUser?.isFollowed ?? false;
    final cached = UserCard._getCached(widget.username, widget.uid);
    if (cached != null) {
      _user = cached.user;
      _summary = cached.summary;
      _isFollowed = cached.user.isFollowed ?? false;
      _isLoading = false;
    } else {
      _loadUserData();
    }
  }

  Future<void> _loadUserData() async {
    final uid = widget.uid ?? widget.initialUser?.id;
    if ((uid == null || uid <= 0) && NodeSeekService.isOfficialHost) {
      final current = ref.read(currentUserProvider).value;
      if (current != null && current.username == widget.username && current.id > 0) {
        return _fetchByUid(current.id);
      }
      if (!mounted) return;
      setState(() {
        _isLoading = false;
        _error = S.current.feedSocialUx_userCardUidRequired;
      });
      return;
    }

    if (uid != null && uid > 0) {
      await _fetchByUid(uid);
      return;
    }

    try {
      final client = ref.read(nodeSeekClientProvider);
      final results = await Future.wait([
        client.getUser(widget.username),
        client.getUserSummary(widget.username),
      ]);
      final user = results[0] as User;
      final summary = results[1] as UserSummary;
      UserCard._putCache(widget.username, uid, user, summary);
      if (!mounted) return;
      setState(() {
        _user = user;
        _summary = summary;
        _isFollowed = user.isFollowed ?? false;
        _isLoading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _isLoading = false;
        _error = e.toString();
      });
    }
  }

  Future<void> _fetchByUid(int uid) async {
    try {
      final client = ref.read(nodeSeekClientProvider);
      final results = await Future.wait([
        client.getUserByUid(uid),
        client.getUserSummaryByUid(uid),
      ]);
      final user = results[0] as User;
      final summary = results[1] as UserSummary;
      UserCard._putCache(widget.username, uid, user, summary);
      if (!mounted) return;
      setState(() {
        _user = user;
        _summary = summary;
        _isFollowed = user.isFollowed ?? false;
        _isLoading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _isLoading = false;
        _error = e.toString();
      });
    }
  }

  Future<void> _toggleFollow() async {
    final user = _user;
    if (user == null || _isFollowLoading) return;
    final previous = _isFollowed;
    setState(() {
      _isFollowLoading = true;
      _isFollowed = !previous;
    });
    try {
      final client = ref.read(nodeSeekClientProvider);
      if (previous) {
        await client.unfollowUser(user.username);
      } else {
        await client.followUser(user.username);
      }
    } catch (_) {
      if (mounted) {
        setState(() => _isFollowed = previous);
        ToastService.showError(S.current.feedSocialUx_userCardFollowFailed);
      }
    } finally {
      if (mounted) setState(() => _isFollowLoading = false);
    }
  }

  void _copyUsername() {
    final name = _user?.username ?? widget.username;
    Clipboard.setData(ClipboardData(text: name));
    HapticFeedback.selectionClick();
    ToastService.showSuccess(S.current.feedSocialUx_usernameCopied(name));
  }

  void _openProfile() {
    widget.onClose?.call();
    if (widget.onOpenProfile != null) {
      widget.onOpenProfile!();
      return;
    }
    Navigator.of(context, rootNavigator: true).push(
      MaterialPageRoute(
        builder: (_) => UserProfilePage(
          username: _user?.username ?? widget.username,
          uid: (_user?.id ?? widget.uid ?? 0) > 0
              ? (_user?.id ?? widget.uid)
              : null,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final currentUser = ref.watch(currentUserProvider).value;
    final user = _user;
    final isOwnProfile =
        currentUser != null &&
        user != null &&
        currentUser.username == user.username;

    final body = Padding(
      padding: const EdgeInsets.fromLTRB(18, 14, 18, 18),
      child: _isLoading && user == null
          ? _buildSkeleton()
          : Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                // 头部：头像 + 显示名 + @username + 关注按钮
                Row(
                  crossAxisAlignment: CrossAxisAlignment.center,
                  children: [
                    SmartAvatar(
                      imageUrl: user?.getAvatarUrl(size: 120),
                      radius: 28,
                      fallbackText: user?.username ?? widget.username,
                      backgroundColor: cs.secondaryContainer,
                      foregroundColor: cs.onSecondaryContainer,
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Row(
                            children: [
                              Flexible(
                                child: Text(
                                  user?.name?.isNotEmpty == true
                                      ? user!.name!
                                      : (user?.username ?? widget.username),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: theme.textTheme.titleMedium?.copyWith(
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                              ),
                              if (user != null) ...[
                                const SizedBox(width: 6),
                                Container(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 6,
                                    vertical: 1,
                                  ),
                                  decoration: BoxDecoration(
                                    color: cs.primaryContainer,
                                    borderRadius: BorderRadius.circular(8),
                                  ),
                                  child: Text(
                                    'LV${user.trustLevel}',
                                    style: theme.textTheme.labelSmall?.copyWith(
                                      color: cs.onPrimaryContainer,
                                      fontWeight: FontWeight.w700,
                                      fontSize: 10,
                                    ),
                                  ),
                                ),
                              ],
                            ],
                          ),
                          const SizedBox(height: 2),
                          InkWell(
                            onTap: _copyUsername,
                            borderRadius: BorderRadius.circular(6),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Flexible(
                                  child: Text(
                                    '@${user?.username ?? widget.username}',
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: theme.textTheme.bodySmall?.copyWith(
                                      color: cs.onSurfaceVariant,
                                    ),
                                  ),
                                ),
                                const SizedBox(width: 4),
                                Icon(
                                  Icons.copy_rounded,
                                  size: 12,
                                  color: cs.onSurfaceVariant.withValues(
                                    alpha: 0.7,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                    if (user != null &&
                        user.canFollow == true &&
                        !isOwnProfile) ...[
                      const SizedBox(width: 8),
                      FilledButton.tonal(
                        onPressed: _isFollowLoading ? null : _toggleFollow,
                        style: FilledButton.styleFrom(
                          padding: const EdgeInsets.symmetric(horizontal: 12),
                          minimumSize: const Size(0, 32),
                          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                        ),
                        child: Text(
                          _isFollowed
                              ? context.l10n.userProfile_followed
                              : context.l10n.userProfile_follow,
                          style: theme.textTheme.labelMedium?.copyWith(
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                    ],
                  ],
                ),

                if (_error != null && _summary == null) ...[
                  const SizedBox(height: 12),
                  Text(
                    _error!,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: cs.onSurfaceVariant,
                    ),
                  ),
                ],

                if (user != null && (user.isSuspended || user.isSilenced)) ...[
                  const SizedBox(height: 12),
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 7,
                    ),
                    decoration: BoxDecoration(
                      color: cs.errorContainer.withValues(alpha: 0.45),
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: Text(
                      user.isSuspended
                          ? (user.suspendReason ??
                                context.l10n.userProfile_suspendedStatus)
                          : (user.silenceReason ??
                                context.l10n.userProfile_silencedStatus),
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: cs.onErrorContainer,
                      ),
                    ),
                  ),
                ],

                if (user?.bio != null && user!.bio!.isNotEmpty) ...[
                  const SizedBox(height: 12),
                  CollapsedHtmlContent(
                    html: user.bio!,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    textStyle: theme.textTheme.bodySmall?.copyWith(
                      color: cs.onSurfaceVariant,
                      height: 1.4,
                    ),
                  ),
                ],

                // NodeSeek 统计栏
                if (_summary != null && user != null) ...[
                  const SizedBox(height: 14),
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 10,
                    ),
                    decoration: BoxDecoration(
                      color: cs.surfaceContainerLow,
                      borderRadius: BorderRadius.circular(14),
                    ),
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.spaceAround,
                      children: [
                        _CardStat(
                          value:
                              '${user.gamificationScore ?? _summary!.likesReceived}',
                          label: context.l10n.feedSocialUx_userCardChickens,
                        ),
                        _CardStat(
                          value: NumberUtils.formatCount(_summary!.topicCount),
                          label: context.l10n.feedSocialUx_userCardTopics,
                        ),
                        _CardStat(
                          value: NumberUtils.formatCount(_summary!.postCount),
                          label: context.l10n.feedSocialUx_userCardComments,
                        ),
                        _CardStat(
                          value: '${_summary!.daysVisited}',
                          label: context.l10n.feedSocialUx_userCardDaysJoined,
                        ),
                      ],
                    ),
                  ),
                ],

                const SizedBox(height: 14),
                Row(
                  children: [
                    OutlinedButton.icon(
                      onPressed: _copyUsername,
                      icon: const Icon(Icons.copy_rounded, size: 16),
                      label: Text(
                        context.l10n.feedSocialUx_userCardCopyUsername,
                      ),
                    ),
                    const Spacer(),
                    FilledButton.icon(
                      onPressed: _openProfile,
                      icon: const Icon(Icons.person_outline_rounded, size: 16),
                      label: Text(
                        context.l10n.feedSocialUx_userCardViewProfile,
                      ),
                    ),
                  ],
                ),
              ],
            ),
    );

    if (widget.embedded) return body;
    return Card(
      margin: EdgeInsets.zero,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
      child: body,
    );
  }

  Widget _buildSkeleton() {
    return const Skeleton(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              SkeletonCircle(size: 56),
              SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    SkeletonBox(width: 120, height: 18, borderRadius: 6),
                    SizedBox(height: 8),
                    SkeletonBox(width: 84, height: 12, borderRadius: 5),
                  ],
                ),
              ),
            ],
          ),
          SizedBox(height: 14),
          SkeletonBox(width: double.infinity, height: 52, borderRadius: 12),
          SizedBox(height: 14),
          Row(
            mainAxisAlignment: MainAxisAlignment.end,
            children: [
              SkeletonBox(width: 96, height: 34, borderRadius: 18),
            ],
          ),
        ],
      ),
    );
  }
}

class _CardStat extends StatelessWidget {
  const _CardStat({required this.value, required this.label});

  final String value;
  final String label;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          value,
          style: theme.textTheme.titleSmall?.copyWith(
            fontWeight: FontWeight.w700,
          ),
        ),
        const SizedBox(height: 2),
        Text(
          label,
          style: theme.textTheme.labelSmall?.copyWith(
            color: theme.colorScheme.onSurfaceVariant,
          ),
        ),
      ],
    );
  }
}
