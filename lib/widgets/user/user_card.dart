import 'dart:async';
import 'dart:collection';
import 'dart:math' as math;

import 'package:app_icons/app_icons.dart';
import 'package:common_ui/common_ui.dart';
import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../l10n/s.dart';
import '../../models/user.dart';
import '../../pages/user_profile_page.dart';
import '../../providers/nodeseek_providers.dart';
import '../../providers/preferences_provider.dart';
import '../../services/app_cache_manager.dart';
import '../../services/app_error_handler.dart';
import '../../services/toast_service.dart';
import '../../theme/app_colors.dart';
import '../../utils/blocked_user_filter.dart';
import '../../utils/dialog_utils.dart';
import '../../utils/number_utils.dart';
import '../../utils/platform_utils.dart';
import '../../utils/time_utils.dart';
import '../../utils/url_helper.dart';
import '../common/skeleton.dart';
import '../common/smart_avatar.dart';
import '../content/collapsed_html_content.dart';
import 'user_profile_header.dart' show copyUsernameToClipboard;

/// 卡片与锚点之间的间隙
const double _kGap = 10.0;

/// 距屏幕边缘的最小留白
const double _kScreenMargin = 12.0;

/// 桌面端浮层宽度（对齐 FluxDO 桌面卡片）
const double _kFloatingWidth = 420.0;

/// 移动端停靠卡最大宽度
const double _kDockedMaxWidth = 480.0;

/// 头像半径（戳出卡片顶边的大头像）
const double _kAvatarRadius = 38.0;

/// 头像戳出卡片顶边的高度
const double _kAvatarOverflow = 24.0;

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

/// 顶层便捷入口：弹出用户资料卡（桌面端非模态锚定浮层，移动端顶部停靠玻璃卡）。
Future<void> showUserCard(
  BuildContext context, {
  required String username,
  int? uid,
  Rect? anchorRect,
  User? initialUser,
  VoidCallback? onOpenProfile,
  LayerLink? layerLink,
}) {
  return UserCard.show(
    context,
    username: username,
    uid: uid,
    anchorRect: anchorRect,
    initialUser: initialUser,
    onOpenProfile: onOpenProfile,
    layerLink: layerLink,
  );
}

/// 适配 NodeSeek 字段的用户资料卡片（1:1 对齐 FluxDO 悬浮卡 + 戳顶头像 + 玻璃表面）。
///
/// 展示：戳出顶边大头像、显示名、`@username`（点击复制）、Lv 等级、鸡腿、主题/评论、
/// 加入天数、简介、关注与本地屏蔽/取消屏蔽操作。
class UserCard extends ConsumerStatefulWidget {
  const UserCard({
    super.key,
    required this.username,
    this.uid,
    this.initialUser,
    this.onClose,
    this.onOpenProfile,
    this.anchorContext,
    this.embedded = false,
  });

  final String username;
  final int? uid;
  final User? initialUser;
  final VoidCallback? onClose;
  final VoidCallback? onOpenProfile;
  final BuildContext? anchorContext;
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

  /// 显示用户卡：桌面端有 [anchorRect] 使用非模态锚定浮层，移动端使用顶部全宽停靠卡 + 模糊遮罩。
  static Future<void> show(
    BuildContext context, {
    required String username,
    int? uid,
    Rect? anchorRect,
    User? initialUser,
    VoidCallback? onOpenProfile,
    LayerLink? layerLink,
  }) {
    final anchorContext = context;

    Widget buildCard(VoidCallback onClose) => UserCard(
      username: username,
      uid: uid,
      initialUser: initialUser,
      anchorContext: anchorContext,
      embedded: true,
      onClose: onClose,
      onOpenProfile: onOpenProfile,
    );

    if (PlatformUtils.isDesktop && anchorRect != null) {
      final overlay = Overlay.of(context, rootOverlay: true);
      final anchorBox = context.findRenderObject();
      final anchorOffset = anchorBox is RenderBox && anchorBox.hasSize
          ? anchorBox.globalToLocal(anchorRect.topLeft)
          : null;
      final completer = Completer<void>();
      OverlayEntry? entry;
      var removed = false;
      void close() {
        if (removed) return;
        removed = true;
        entry?.remove();
        if (!completer.isCompleted) completer.complete();
      }

      entry = OverlayEntry(
        builder: (ctx) {
          final animatedCard = _CardEntryAnimation(child: buildCard(close));
          final positioned = LayoutBuilder(
            builder: (_, _) {
              final currentAnchorRect =
                  anchorBox is RenderBox &&
                      anchorBox.attached &&
                      anchorBox.hasSize &&
                      anchorOffset != null
                  ? anchorBox.localToGlobal(anchorOffset) & anchorRect.size
                  : anchorRect;
              final floatingLayer = _FloatingLayer(
                anchorRect: currentAnchorRect,
                child: animatedCard,
              );
              return layerLink != null
                  ? CompositedTransformFollower(
                      link: layerLink,
                      showWhenUnlinked: false,
                      offset: -currentAnchorRect.topLeft,
                      child: floatingLayer,
                    )
                  : floatingLayer;
            },
          );

          return Stack(
            children: [
              Positioned.fill(
                child: Listener(
                  behavior: HitTestBehavior.translucent,
                  onPointerDown: (_) => close(),
                  child: const SizedBox.expand(),
                ),
              ),
              positioned,
            ],
          );
        },
      );
      overlay.insert(entry);
      return completer.future;
    }

    // 移动端（或无锚点坐标）：顶部全宽停靠卡 + 模糊遮罩（对齐 FluxDO _DockedLayer）
    return showAppGeneralDialog<void>(
      context: context,
      barrierDismissible: true,
      barrierLabel: MaterialLocalizations.of(context).modalBarrierDismissLabel,
      transitionDuration: const Duration(milliseconds: 200),
      pageBuilder: (dialogContext, _, _) => _DockedLayer(
        child: buildCard(() => Navigator.of(dialogContext).pop()),
      ),
      transitionBuilder: (context, animation, secondaryAnimation, child) {
        final curved = CurvedAnimation(
          parent: animation,
          curve: Curves.easeOutCubic,
        );
        return FadeTransition(
          opacity: curved,
          child: ScaleTransition(
            scale: Tween<double>(begin: 0.96, end: 1.0).animate(curved),
            alignment: Alignment.topCenter,
            child: child,
          ),
        );
      },
    );
  }

  @override
  ConsumerState<UserCard> createState() => _UserCardState();
}

class _UserCardState extends ConsumerState<UserCard> {
  User? _user;
  UserSummary? _summary;
  bool _loading = true;
  String? _error;

  bool _isFollowed = false;
  bool _followLoading = false;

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
      _loading = false;
    } else {
      _loadUserData();
    }
  }

  String _uxLabel(String snakeKey, String fallback) {
    final value = context.l10n['reader_editor_ux.reader_editor_ux_$snakeKey'];
    return value is String && value.isNotEmpty ? value : fallback;
  }

  Future<void> _loadUserData() async {
    final uid = widget.uid ?? widget.initialUser?.id;
    if (uid == null || uid <= 0) {
      final current = ref.read(currentUserProvider).value;
      if (current != null &&
          current.username.toLowerCase() == widget.username.toLowerCase() &&
          current.id > 0) {
        return _fetchByUid(current.id);
      }
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = S.current.feedSocialUx_userCardUidRequired;
      });
      return;
    }

    await _fetchByUid(uid);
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
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = e.toString();
      });
    }
  }

  Future<void> _toggleFollow() async {
    final user = _user;
    if (user == null || _followLoading) return;
    final previous = _isFollowed;
    setState(() {
      _followLoading = true;
      _isFollowed = !previous;
    });
    try {
      final client = ref.read(nodeSeekClientProvider);
      if (previous) {
        await client.unfollowUser(user.username);
      } else {
        await client.followUser(user.username);
      }
    } on DioException catch (_) {
      if (mounted) setState(() => _isFollowed = previous);
    } catch (e, s) {
      if (mounted) {
        setState(() => _isFollowed = previous);
        ToastService.showError(S.current.feedSocialUx_userCardFollowFailed);
      }
      AppErrorHandler.handleUnexpected(e, s);
    } finally {
      if (mounted) setState(() => _followLoading = false);
    }
  }

  Future<void> _toggleBlock(bool isBlocked) async {
    final name = _user?.username.isNotEmpty == true
        ? _user!.username
        : widget.username;
    final notifier = ref.read(preferencesProvider.notifier);
    if (isBlocked) {
      await notifier.removeBlockedUsername(name);
      if (mounted) {
        ToastService.showSuccess(
          _uxLabel('user_unblocked_success', '已取消屏蔽该用户'),
        );
      }
    } else {
      await notifier.addBlockedUsername(name);
      if (mounted) {
        ToastService.showSuccess(_uxLabel('user_blocked_success', '已本地屏蔽该用户'));
      }
    }
  }

  void _openProfile() {
    widget.onClose?.call();
    if (widget.onOpenProfile != null) {
      widget.onOpenProfile!();
      return;
    }
    final navContext =
        (widget.anchorContext != null && widget.anchorContext!.mounted)
        ? widget.anchorContext!
        : context;
    Navigator.of(navContext, rootNavigator: true).push(
      InteractionPageRoute(
        builder: (_) => UserProfilePage(
          username: _user?.username.isNotEmpty == true
              ? _user!.username
              : widget.username,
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
    final scheme = theme.colorScheme;
    final currentUser = ref.watch(currentUserProvider).value;
    final blockedSet = ref.watch(
      preferencesProvider.select(
        (p) => BlockedUserFilter.normalizedUsernames(p.blockedUsernames),
      ),
    );
    final user = _user;
    final effectiveUsername = user?.username.isNotEmpty == true
        ? user!.username
        : widget.username;
    final isOwnProfile =
        currentUser != null &&
        currentUser.username.toLowerCase() == effectiveUsername.toLowerCase();
    final isBlocked =
        !isOwnProfile &&
        BlockedUserFilter.isBlockedUsername(effectiveUsername, blockedSet);
    final bg = user?.backgroundUrl;
    final hasBg = bg != null && bg.isNotEmpty;
    final surface = scheme.surface;

    final body = SingleChildScrollView(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            // 第一行：名称排在戳出头像右侧（对齐 FluxDO）
            Padding(
              padding: const EdgeInsets.only(left: _kAvatarRadius * 2 + 8),
              child: _buildIdentity(
                theme,
                user,
                effectiveUsername: effectiveUsername,
                hasBg: hasBg,
                isBlocked: isBlocked,
              ),
            ),
            if (user != null) ...[
              if (user.isSuspended || user.isSilenced)
                _buildRestrictionBanner(theme, user),
              if (user.bio != null && user.bio!.trim().isNotEmpty)
                _buildBio(theme, user),
              _buildLocationWebsite(theme, user),
              _buildFacts(theme, user),
              _buildStatsRow(theme, user),
            ] else if (_loading)
              _buildBodySkeleton(theme)
            else if (_error != null)
              Padding(
                padding: const EdgeInsets.only(top: 12),
                child: Text(
                  _error!,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: scheme.onSurfaceVariant,
                  ),
                ),
              ),
            const SizedBox(height: 16),
            _buildActions(
              theme,
              user,
              isOwnProfile: isOwnProfile,
              isBlocked: isBlocked,
            ),
          ],
        ),
      ),
    );

    final shape = RoundedSuperellipseBorder(
      borderRadius: context.shapes.borderRadius(20),
      side: BorderSide(
        color: scheme.outlineVariant.withValues(alpha: 0.35),
        width: 0.6,
      ),
    );

    final cardContent = hasBg
        ? LayoutBuilder(
            builder: (context, constraints) {
              final mediaSize = MediaQuery.sizeOf(context);
              final fallbackWidth = math.min(
                PlatformUtils.isDesktop ? _kFloatingWidth : _kDockedMaxWidth,
                math.max(0.0, mediaSize.width - _kScreenMargin * 2),
              );
              final logicalWidth =
                  constraints.maxWidth.isFinite && constraints.maxWidth > 0
                  ? constraints.maxWidth
                  : fallbackWidth;
              final dpr = MediaQuery.devicePixelRatioOf(context);
              final maxPx = (logicalWidth * dpr).ceil();
              final bgProvider = appImageProvider(
                UrlHelper.resolveUrlWithCdn(bg),
                maxWidth: maxPx > 0 ? maxPx : null,
                maxHeight: maxPx > 0 ? maxPx : null,
              );
              return DecoratedBox(
                key: const ValueKey('user-card-bg'),
                decoration: BoxDecoration(
                  image: DecorationImage(image: bgProvider, fit: BoxFit.cover),
                ),
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.topCenter,
                      end: Alignment.bottomCenter,
                      colors: [
                        surface.withValues(alpha: 0.45),
                        surface.withValues(alpha: 0.92),
                      ],
                    ),
                  ),
                  child: body,
                ),
              );
            },
          )
        : GlassSurface(
            recipe: GlassRecipe.sheet,
            shape: shape,
            child: body,
          );

    final card = Container(
      decoration: ShapeDecoration(
        color: hasBg ? surface : Colors.transparent,
        shadows: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.28),
            blurRadius: 32,
            spreadRadius: 1,
            offset: const Offset(0, 12),
          ),
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.14),
            blurRadius: 6,
            offset: const Offset(0, 2),
          ),
        ],
        shape: shape,
      ),
      clipBehavior: Clip.antiAlias,
      child: cardContent,
    );

    return Material(
      color: Colors.transparent,
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          card,
          // 大头像：戳出卡片顶边（对齐 FluxDO），上半在卡外、下半压在卡内
          Positioned(
            left: 16,
            top: -_kAvatarOverflow,
            child: _buildAvatar(theme, user, effectiveUsername),
          ),
        ],
      ),
    );
  }

  Widget _buildAvatar(ThemeData theme, User? user, String effectiveUsername) {
    final avatarUrl = user?.getAvatarUrl(size: 144);
    return GestureDetector(
      onTap: _openProfile,
      child: SmartAvatar(
        imageUrl: (avatarUrl?.isNotEmpty ?? false) ? avatarUrl : null,
        radius: _kAvatarRadius,
        fallbackText: effectiveUsername,
        backgroundColor: theme.colorScheme.secondaryContainer,
        foregroundColor: theme.colorScheme.onSecondaryContainer,
        border: Border.all(color: theme.colorScheme.surface, width: 3),
      ),
    );
  }

  Widget _buildIdentity(
    ThemeData theme,
    User? user, {
    required String effectiveUsername,
    required bool hasBg,
    required bool isBlocked,
  }) {
    final displayName = (user?.name?.isNotEmpty ?? false)
        ? user!.name!
        : effectiveUsername;
    final shadows = hasBg
        ? <Shadow>[
            Shadow(color: Colors.black.withValues(alpha: 0.5), blurRadius: 6),
          ]
        : null;

    return Padding(
      padding: const EdgeInsets.only(top: 4),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          GestureDetector(
            onTap: _openProfile,
            onLongPress: () => copyUsernameToClipboard(effectiveUsername),
            child: Text(
              displayName,
              style: theme.textTheme.titleLarge?.copyWith(
                fontWeight: FontWeight.w700,
                shadows: shadows,
              ),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ),
          const SizedBox(height: 2),
          Wrap(
            spacing: 6,
            runSpacing: 4,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: () => copyUsernameToClipboard(effectiveUsername),
                onLongPress: () => copyUsernameToClipboard(effectiveUsername),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      '@$effectiveUsername',
                      style: theme.textTheme.bodyMedium?.copyWith(
                        color: hasBg
                            ? theme.colorScheme.onSurface.withValues(alpha: 0.9)
                            : theme.colorScheme.onSurfaceVariant,
                        shadows: shadows,
                      ),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    const SizedBox(width: 4),
                    Icon(
                      Symbols.content_copy_rounded,
                      size: 12,
                      color: theme.colorScheme.onSurfaceVariant.withValues(
                        alpha: 0.72,
                      ),
                    ),
                  ],
                ),
              ),
              if (user != null)
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 6,
                    vertical: 1,
                  ),
                  decoration: ShapeDecoration(
                    color: theme.colorScheme.primaryContainer,
                    shape: RoundedSuperellipseBorder(
                      borderRadius: context.shapes.borderRadius(4),
                    ),
                  ),
                  child: Text(
                    'Lv.${user.trustLevel}',
                    style: theme.textTheme.labelSmall?.copyWith(
                      color: theme.colorScheme.onPrimaryContainer,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
              if (isBlocked)
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 6,
                    vertical: 1,
                  ),
                  decoration: ShapeDecoration(
                    color: theme.colorScheme.errorContainer,
                    shape: RoundedSuperellipseBorder(
                      borderRadius: context.shapes.borderRadius(4),
                    ),
                  ),
                  child: Text(
                    _uxLabel('user_blocked_badge', '已屏蔽'),
                    style: theme.textTheme.labelSmall?.copyWith(
                      color: theme.colorScheme.onErrorContainer,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildBio(ThemeData theme, User user) {
    return Padding(
      padding: const EdgeInsets.only(top: 12),
      child: _ClampedFadeBox(
        maxHeight: 66,
        child: CollapsedHtmlContent(
          html: user.bio!,
          maxLines: 3,
          textStyle: theme.textTheme.bodyMedium?.copyWith(height: 1.4),
        ),
      ),
    );
  }

  Widget _buildRestrictionBanner(ThemeData theme, User user) {
    final isSuspended = user.isSuspended;
    final color = isSuspended
        ? theme.colorScheme.error
        : context.appColors.orange;
    final label = isSuspended
        ? (user.isSuspendedForever
              ? S.current.userProfile_permanentlySuspended
              : S.current.userProfile_suspendedUntil(
                  TimeUtils.formatFullDate(user.suspendedTill),
                ))
        : (user.isSilencedForever
              ? S.current.userProfile_permanentlySilenced
              : S.current.userProfile_silencedUntil(
                  TimeUtils.formatFullDate(user.silencedTill),
                ));
    return Container(
      margin: const EdgeInsets.only(top: 12),
      padding: const EdgeInsets.all(10),
      decoration: ShapeDecoration(
        color: color.withValues(alpha: 0.08),
        shape: RoundedSuperellipseBorder(
          borderRadius: context.shapes.borderRadius(10),
          side: BorderSide(color: color.withValues(alpha: 0.2)),
        ),
      ),
      child: Row(
        children: [
          Icon(
            isSuspended ? Symbols.block_rounded : Symbols.mic_off_rounded,
            size: 16,
            color: color,
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              label,
              style: theme.textTheme.bodySmall?.copyWith(
                color: color,
                fontWeight: FontWeight.w500,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildLocationWebsite(ThemeData theme, User user) {
    final items = <Widget>[];
    void add(IconData icon, String text) {
      items.add(
        Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 14, color: theme.colorScheme.onSurfaceVariant),
            const SizedBox(width: 4),
            ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 220),
              child: Text(
                text,
                style: theme.textTheme.bodySmall?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ),
          ],
        ),
      );
    }

    if (user.location?.isNotEmpty ?? false) {
      add(Symbols.location_on_rounded, user.location!);
    }
    final site = (user.websiteName?.isNotEmpty ?? false)
        ? user.websiteName!
        : (user.website?.isNotEmpty ?? false)
        ? user.website!
        : null;
    if (site != null) add(Symbols.link_rounded, site);

    if (items.isEmpty) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(top: 12),
      child: Wrap(spacing: 16, runSpacing: 6, children: items),
    );
  }

  Widget _buildFacts(ThemeData theme, User user) {
    final items = <Widget>[];
    if (user.createdAt != null) {
      items.add(
        _metaItem(
          theme,
          S.current.userProfile_joinDate,
          TimeUtils.formatFullDate(user.createdAt),
        ),
      );
    }
    if (_summary != null && _summary!.daysVisited > 0) {
      items.add(
        _metaItem(
          theme,
          S.current.feedSocialUx_userCardDaysJoined,
          '${_summary!.daysVisited}',
        ),
      );
    }
    if (user.lastSeenAt != null) {
      items.add(
        _metaItem(
          theme,
          S.current.userProfile_tabActivity,
          TimeUtils.formatRelativeTime(user.lastSeenAt!),
        ),
      );
    }

    if (items.isEmpty) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(top: 12),
      child: Wrap(spacing: 14, runSpacing: 4, children: items),
    );
  }

  /// NodeSeek 核心统计（鸡腿 / 主题 / 评论 / 关注 / 粉丝）
  Widget _buildStatsRow(ThemeData theme, User user) {
    final items = <Widget>[];
    final chickens = user.gamificationScore ?? _summary?.likesReceived;
    if (chickens != null) {
      items.add(
        _metaItem(
          theme,
          S.current.feedSocialUx_userCardChickens,
          NumberUtils.formatCount(chickens),
          bold: true,
          valueColor: context.emphasis.accent,
        ),
      );
    }
    if (_summary != null) {
      items.add(
        _metaItem(
          theme,
          S.current.feedSocialUx_userCardTopics,
          NumberUtils.formatCount(_summary!.topicCount),
          bold: true,
        ),
      );
      items.add(
        _metaItem(
          theme,
          S.current.feedSocialUx_userCardComments,
          NumberUtils.formatCount(_summary!.postCount),
          bold: true,
        ),
      );
    }
    if (user.totalFollowing != null) {
      items.add(
        _metaItem(
          theme,
          S.current.userProfile_following,
          NumberUtils.formatCount(user.totalFollowing!),
          bold: true,
        ),
      );
    }
    if (user.totalFollowers != null) {
      items.add(
        _metaItem(
          theme,
          S.current.userProfile_followers,
          NumberUtils.formatCount(user.totalFollowers!),
          bold: true,
        ),
      );
    }

    if (items.isEmpty) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(top: 10),
      child: Wrap(spacing: 14, runSpacing: 4, children: items),
    );
  }

  Widget _metaItem(
    ThemeData theme,
    String label,
    String value, {
    bool bold = false,
    Color? valueColor,
  }) {
    return Text.rich(
      TextSpan(
        children: [
          TextSpan(
            text: '$label ',
            style: theme.textTheme.bodySmall?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
          TextSpan(
            text: value,
            style: theme.textTheme.bodySmall?.copyWith(
              color: valueColor ?? theme.colorScheme.onSurface,
              fontWeight: bold ? FontWeight.w700 : FontWeight.w500,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildBodySkeleton(ThemeData theme) {
    return const Skeleton(
      child: Padding(
        padding: EdgeInsets.only(top: 12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SkeletonBox(width: double.infinity, height: 13),
            SizedBox(height: 8),
            SkeletonBox(width: 230, height: 13),
            SizedBox(height: 16),
            SkeletonBox(width: 150, height: 12),
            SizedBox(height: 10),
            SkeletonBox(width: 190, height: 12),
          ],
        ),
      ),
    );
  }

  Widget _buildActions(
    ThemeData theme,
    User? user, {
    required bool isOwnProfile,
    required bool isBlocked,
  }) {
    final isLoggedIn = ref.watch(
      currentUserProvider.select((value) => value.value != null),
    );
    final canFollow = isLoggedIn && !isOwnProfile && user?.canFollow == true;

    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (canFollow) ...[
          SizedBox(
            width: double.infinity,
            child: _isFollowed
                ? OutlinedButton.icon(
                    onPressed: _followLoading ? null : _toggleFollow,
                    icon: const Icon(Symbols.how_to_reg_rounded, size: 18),
                    label: Text(S.current.userProfile_followed),
                  )
                : FilledButton.tonalIcon(
                    onPressed: _followLoading ? null : _toggleFollow,
                    icon: const Icon(Symbols.person_add_alt_rounded, size: 18),
                    label: Text(S.current.userProfile_follow),
                  ),
          ),
          const SizedBox(height: 8),
        ],
        Row(
          children: [
            Expanded(
              child: FilledButton.icon(
                onPressed: _openProfile,
                icon: const Icon(Symbols.account_circle_rounded, size: 18),
                label: Text(
                  S.current.feedSocialUx_userCardViewProfile,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            ),
            if (!isOwnProfile) ...[
              const SizedBox(width: 8),
              OutlinedButton.icon(
                onPressed: () => _toggleBlock(isBlocked),
                style: OutlinedButton.styleFrom(
                  foregroundColor: isBlocked
                      ? theme.colorScheme.primary
                      : theme.colorScheme.error,
                  side: BorderSide(
                    color:
                        (isBlocked
                                ? theme.colorScheme.primary
                                : theme.colorScheme.error)
                            .withValues(alpha: 0.45),
                  ),
                ),
                icon: Icon(
                  isBlocked
                      ? Symbols.check_circle_rounded
                      : Symbols.block_rounded,
                  size: 18,
                ),
                label: Text(
                  isBlocked
                      ? _uxLabel('unblock_user', '取消屏蔽')
                      : _uxLabel('block_user', '屏蔽用户'),
                ),
              ),
            ],
          ],
        ),
      ],
    );
  }
}

/// 桌面端浮层入场动画（淡入 + 轻微缩放）
class _CardEntryAnimation extends StatefulWidget {
  final Widget child;
  const _CardEntryAnimation({required this.child});

  @override
  State<_CardEntryAnimation> createState() => _CardEntryAnimationState();
}

class _CardEntryAnimationState extends State<_CardEntryAnimation>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(
    duration: const Duration(milliseconds: 180),
    vsync: this,
  )..forward();
  late final Animation<double> _anim = CurvedAnimation(
    parent: _controller,
    curve: Curves.easeOutCubic,
  );

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return FadeTransition(
      opacity: _anim,
      child: ScaleTransition(
        scale: Tween<double>(begin: 0.96, end: 1.0).animate(_anim),
        alignment: Alignment.topLeft,
        child: widget.child,
      ),
    );
  }
}

/// 移动端：顶部全宽停靠卡
class _DockedLayer extends StatelessWidget {
  final Widget child;
  const _DockedLayer({required this.child});

  @override
  Widget build(BuildContext context) {
    final media = MediaQuery.of(context);
    final maxHeight = media.size.height * 0.82;
    return SafeArea(
      child: Align(
        alignment: Alignment.topCenter,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(
            _kScreenMargin,
            _kAvatarOverflow + 6,
            _kScreenMargin,
            _kScreenMargin,
          ),
          child: ConstrainedBox(
            constraints: BoxConstraints(
              maxWidth: _kDockedMaxWidth,
              maxHeight: maxHeight,
            ),
            child: child,
          ),
        ),
      ),
    );
  }
}

/// 桌面端：锚定头像旁的浮层
class _FloatingLayer extends StatelessWidget {
  final Rect anchorRect;
  final Widget child;

  const _FloatingLayer({required this.anchorRect, required this.child});

  @override
  Widget build(BuildContext context) {
    return CustomSingleChildLayout(
      delegate: _FloatingLayoutDelegate(
        anchorRect: anchorRect,
        safeInsets: MediaQuery.of(context).padding,
      ),
      child: child,
    );
  }
}

/// 桌面端浮层定位：优先放在锚点右侧，其次左侧，再次下方/上方，并 clamp 在屏幕内。
class _FloatingLayoutDelegate extends SingleChildLayoutDelegate {
  final Rect anchorRect;
  final EdgeInsets safeInsets;

  _FloatingLayoutDelegate({required this.anchorRect, required this.safeInsets});

  @override
  BoxConstraints getConstraintsForChild(BoxConstraints constraints) {
    final maxWidth = math.min(
      _kFloatingWidth,
      math.max(
        0.0,
        constraints.maxWidth - safeInsets.horizontal - _kScreenMargin * 2,
      ),
    );
    final maxHeight =
        constraints.maxHeight -
        safeInsets.vertical -
        _kScreenMargin * 2 -
        _kAvatarOverflow;
    return BoxConstraints(
      minWidth: 0,
      maxWidth: maxWidth,
      minHeight: 0,
      maxHeight: math.max(0.0, maxHeight),
    );
  }

  @override
  Offset getPositionForChild(Size size, Size childSize) {
    final topLimit = safeInsets.top + _kScreenMargin + _kAvatarOverflow;
    final bottomLimit = size.height - safeInsets.bottom - _kScreenMargin;
    final leftLimit = safeInsets.left + _kScreenMargin;
    final rightLimit = size.width - safeInsets.right - _kScreenMargin;

    double clampY(double y) =>
        y.clamp(topLimit, math.max(topLimit, bottomLimit - childSize.height));

    final rightX = anchorRect.right + _kGap;
    if (rightX + childSize.width <= rightLimit) {
      return Offset(rightX, clampY(anchorRect.top));
    }
    final leftX = anchorRect.left - _kGap - childSize.width;
    if (leftX >= leftLimit) {
      return Offset(leftX, clampY(anchorRect.top));
    }
    final dx = (anchorRect.center.dx - childSize.width / 2)
        .clamp(leftLimit, math.max(leftLimit, rightLimit - childSize.width))
        .toDouble();
    final belowTop = anchorRect.bottom + _kGap;
    if (belowTop + childSize.height <= bottomLimit) {
      return Offset(dx, clampY(belowTop));
    }
    final aboveTop = anchorRect.top - _kGap - childSize.height;
    return Offset(dx, clampY(aboveTop));
  }

  @override
  bool shouldRelayout(_FloatingLayoutDelegate oldDelegate) =>
      anchorRect != oldDelegate.anchorRect ||
      safeInsets != oldDelegate.safeInsets;
}

/// 封顶裁剪 + 溢出时底部渐隐的容器
class _ClampedFadeBox extends StatelessWidget {
  final double maxHeight;
  final Widget child;

  const _ClampedFadeBox({required this.maxHeight, required this.child});

  @override
  Widget build(BuildContext context) {
    return ConstrainedBox(
      constraints: BoxConstraints(maxHeight: maxHeight),
      child: SingleChildScrollView(
        physics: const NeverScrollableScrollPhysics(),
        child: _OverflowFade(maxHeight: maxHeight, child: child),
      ),
    );
  }
}

class _OverflowFade extends StatefulWidget {
  final double maxHeight;
  final Widget child;

  const _OverflowFade({required this.maxHeight, required this.child});

  @override
  State<_OverflowFade> createState() => _OverflowFadeState();
}

class _OverflowFadeState extends State<_OverflowFade> {
  final GlobalKey _contentKey = GlobalKey();
  bool _overflowing = false;

  @override
  Widget build(BuildContext context) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final box = _contentKey.currentContext?.findRenderObject() as RenderBox?;
      if (box == null || !box.hasSize || !mounted) return;
      final overflowing = box.size.height > widget.maxHeight + 0.5;
      if (overflowing != _overflowing) {
        setState(() => _overflowing = overflowing);
      }
    });
    final content = KeyedSubtree(key: _contentKey, child: widget.child);
    if (!_overflowing) return content;
    return ShaderMask(
      shaderCallback: (rect) => LinearGradient(
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
        colors: const [Colors.white, Colors.white, Colors.transparent],
        stops: [
          0,
          ((widget.maxHeight - 18) / rect.height).clamp(0.0, 1.0),
          (widget.maxHeight / rect.height).clamp(0.0, 1.0),
        ],
      ).createShader(rect),
      blendMode: BlendMode.dstIn,
      child: content,
    );
  }
}
