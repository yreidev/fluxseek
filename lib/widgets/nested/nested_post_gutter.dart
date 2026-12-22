import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../l10n/s.dart';
import '../../pages/user_profile_page.dart';
import '../../services/app_cache_manager.dart';
import '../../services/toast_service.dart';
import '../../utils/dialog_utils.dart';
import '../../utils/url_helper.dart';

/// 嵌套帖子头像点击回调（`integrator` 可注入 `feed-social` 的 `showUserCard`）
typedef NestedAvatarTapCallback = void Function(
  BuildContext context,
  String username,
  int? userId,
);

/// 嵌套帖子左侧头像
///
/// - 短按：默认跳转 `UserProfilePage`，可通过 [onTap] 替换为浮层 `UserCard`。
/// - 长按：弹出按 NodeSeek 能力裁剪的操作菜单（查看主页 / @提及 / 复制用户名）。
class NestedPostAvatar extends StatelessWidget {
  final String avatarTemplate;
  final String username;
  final int? userId;
  final double avatarSize;
  final NestedAvatarTapCallback? onTap;
  final ValueChanged<String>? onMention;

  static const double size = 24.0;

  static String resolveUrl(String avatarTemplate) {
    return UrlHelper.resolveUrlWithCdn(
      avatarTemplate.replaceAll('{size}', '48'),
    );
  }

  const NestedPostAvatar({
    super.key,
    required this.avatarTemplate,
    required this.username,
    this.userId,
    this.avatarSize = size,
    this.onTap,
    this.onMention,
  });

  void _openProfile(BuildContext context) {
    if (onTap != null) {
      onTap!(context, username, userId);
      return;
    }
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => UserProfilePage(username: username, uid: userId),
      ),
    );
  }

  Future<void> _showLongPressMenu(BuildContext context) async {
    if (username.isEmpty) return;
    HapticFeedback.mediumImpact();
    await showAppBottomSheet<void>(
      context: context,
      useSafeArea: true,
      builder: (sheetCtx) {
        final l10n = sheetCtx.l10n;
        return SafeArea(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              ListTile(
                leading: const Icon(Icons.person_outline_rounded),
                title: Text(l10n.readerEditorUx_avatarViewProfile),
                subtitle: Text('@$username'),
                onTap: () {
                  Navigator.pop(sheetCtx);
                  Navigator.push(
                    context,
                    MaterialPageRoute(
                      builder: (_) =>
                          UserProfilePage(username: username, uid: userId),
                    ),
                  );
                },
              ),
              if (onMention != null)
                ListTile(
                  leading: const Icon(Icons.alternate_email_rounded),
                  title: Text(l10n.readerEditorUx_avatarMention(username)),
                  onTap: () {
                    Navigator.pop(sheetCtx);
                    onMention!(username);
                  },
                ),
              ListTile(
                leading: const Icon(Icons.copy_rounded),
                title: Text(l10n.readerEditorUx_avatarCopyUsername),
                onTap: () {
                  Navigator.pop(sheetCtx);
                  Clipboard.setData(ClipboardData(text: username));
                  ToastService.showSuccess(
                    S.current.readerEditorUx_avatarCopied(username),
                  );
                },
              ),
            ],
          ),
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final hasAvatar = avatarTemplate.isNotEmpty;

    return Semantics(
      button: true,
      label: username,
      child: GestureDetector(
        onTap: () => _openProfile(context),
        onLongPress: () => _showLongPressMenu(context),
        child: CircleAvatar(
          radius: avatarSize / 2,
          backgroundColor: cs.surfaceContainerHighest,
          backgroundImage: hasAvatar
              ? appImageProvider(resolveUrl(avatarTemplate))
              : null,
          onBackgroundImageError: hasAvatar ? (_, _) {} : null,
          child: !hasAvatar
              ? Icon(
                  Icons.person_outline,
                  size: avatarSize * 0.6,
                  color: cs.onSurfaceVariant,
                )
              : null,
        ),
      ),
    );
  }
}

/// 根楼层 `#N` 粘性胶囊角标（遮挡下方贯穿竖线，保持树形阅读层级清晰）
class NestedRootFloorBadge extends StatelessWidget {
  final int postNumber;
  final bool highlighted;

  const NestedRootFloorBadge({
    super.key,
    required this.postNumber,
    this.highlighted = false,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;

    return DecoratedBox(
      decoration: BoxDecoration(
        color: highlighted ? cs.primaryContainer : cs.surface,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(
          color: highlighted
              ? cs.primary.withValues(alpha: 0.6)
              : cs.outlineVariant.withValues(alpha: 0.6),
          width: 0.75,
        ),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1.5),
        child: Text(
          context.l10n.readerEditorUx_floorLabel(postNumber),
          style: theme.textTheme.labelSmall?.copyWith(
            fontSize: 9.5,
            height: 1.1,
            fontWeight: FontWeight.w700,
            color: highlighted ? cs.primary : cs.onSurfaceVariant,
            fontFeatures: const [FontFeature.tabularFigures()],
          ),
        ),
      ),
    );
  }
}

/// 沿竖线对齐停靠的粘性槽位徽章容器（背景实色遮挡连接线）
class NestedStickyGutterBadge extends StatelessWidget {
  final double gutterWidth;
  final Widget avatar;
  final int? postNumber;
  final bool showFloorBadge;
  final bool highlighted;

  const NestedStickyGutterBadge({
    super.key,
    required this.gutterWidth,
    required this.avatar,
    this.postNumber,
    this.showFloorBadge = false,
    this.highlighted = false,
  });

  @override
  Widget build(BuildContext context) {
    final surface = Theme.of(context).colorScheme.surface;

    return SizedBox(
      width: gutterWidth,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          DecoratedBox(
            decoration: BoxDecoration(color: surface, shape: BoxShape.circle),
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 1),
              child: avatar,
            ),
          ),
          if (showFloorBadge && postNumber != null && postNumber! > 0) ...[
            const SizedBox(height: 3),
            NestedRootFloorBadge(
              postNumber: postNumber!,
              highlighted: highlighted,
            ),
          ],
        ],
      ),
    );
  }
}
