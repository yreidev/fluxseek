import 'dart:async';

import 'package:app_icons/app_icons.dart';
import 'package:common_ui/common_ui.dart' show InteractionPageRoute;
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../l10n/s.dart';
import '../../pages/user_profile_page.dart';
import '../../providers/nodeseek_providers.dart';
import '../../providers/preferences_provider.dart';
import '../../services/toast_service.dart';
import '../../utils/blocked_user_filter.dart';
import '../common/radial_long_press_menu.dart';

/// 复制用户名到剪贴板并 toast + 轻触觉（长按菜单/用户卡片/用户主页共用）
void copyUsernameToClipboard(String username, {String? copiedMessage}) {
  Clipboard.setData(ClipboardData(text: username));
  HapticFeedback.selectionClick();
  ToastService.showSuccess(
    copiedMessage ?? S.current.readerEditorUx_avatarCopied(username),
  );
}

String _resolveBlockLabel(
  BuildContext context, {
  required String snakeKey,
  required String fallbackZh,
  required String fallbackEn,
}) {
  final dynamic raw = context.l10n['topic_reader.$snakeKey'];
  if (raw is String && raw.isNotEmpty) return raw;
  return Localizations.localeOf(context).languageCode == 'en'
      ? fallbackEn
      : fallbackZh;
}

String _resolveBlockToast(
  BuildContext context, {
  required String snakeKey,
  required String username,
  required String fallbackZh,
  required String fallbackEn,
}) {
  final dynamic raw = context.l10n['topic_reader.$snakeKey'];
  if (raw is String && raw.isNotEmpty) {
    return raw.replaceAll('{username}', username);
  }
  if (raw is Function) {
    try {
      final result = Function.apply(raw, const [], {#username: username});
      if (result is String && result.isNotEmpty) return result;
    } catch (_) {}
  }
  final template = Localizations.localeOf(context).languageCode == 'en'
      ? fallbackEn
      : fallbackZh;
  return template.replaceAll('{username}', username);
}

/// 构建纯 NodeSeek 头像长按径向菜单项（长按触发瞬间调用）。
///
/// - 查看主页：跳转 [UserProfilePage]
/// - `@用户`：[onMentionUser] 非空且非自己时显示
/// - 屏蔽此人 / 取消屏蔽：本地持久化至 [preferencesProvider] 屏蔽名单（非自己时显示）
/// - 复制用户名：复制并轻触觉提示
List<RadialMenuItem> buildAvatarMenuItems(
  BuildContext context, {
  required String username,
  int? uid,
  int? topicId,
  int? postNumber,
  void Function(String username)? onMentionUser,
}) {
  ProviderContainer? container;
  try {
    container = ProviderScope.containerOf(context, listen: false);
  } catch (_) {
    container = null;
  }

  final currentUser = container?.read(currentUserProvider).value;
  final isSelf =
      currentUser != null &&
      BlockedUserFilter.normalizeUsername(currentUser.username) ==
          BlockedUserFilter.normalizeUsername(username);

  final blockedUsernames = container != null
      ? BlockedUserFilter.normalizedUsernames(
          container.read(preferencesProvider).blockedUsernames,
        )
      : const <String>{};
  final isBlocked = BlockedUserFilter.isBlockedUsername(
    username,
    blockedUsernames,
  );

  final blockLabel = isBlocked
      ? _resolveBlockLabel(
          context,
          snakeKey: 'topic_reader_unblock_user',
          fallbackZh: '取消屏蔽',
          fallbackEn: 'Unblock user',
        )
      : _resolveBlockLabel(
          context,
          snakeKey: 'topic_reader_block_user',
          fallbackZh: '屏蔽此人',
          fallbackEn: 'Block user',
        );

  final blockedToast = _resolveBlockToast(
    context,
    snakeKey: 'topic_reader_user_blocked',
    username: username,
    fallbackZh: '已屏蔽 @{username}',
    fallbackEn: 'Blocked @{username}',
  );
  final unblockedToast = _resolveBlockToast(
    context,
    snakeKey: 'topic_reader_user_unblocked',
    username: username,
    fallbackZh: '已取消屏蔽 @{username}',
    fallbackEn: 'Unblocked @{username}',
  );

  return [
    RadialMenuItem(
      icon: Symbols.account_circle_rounded,
      label: context.l10n.readerEditorUx_avatarViewProfile,
      onSelected: () {
        Navigator.of(context).push(
          InteractionPageRoute(
            builder: (_) => UserProfilePage(
              username: username,
              uid: (uid != null && uid > 0) ? uid : null,
            ),
          ),
        );
      },
    ),
    if (onMentionUser != null && !isSelf)
      RadialMenuItem(
        icon: Symbols.alternate_email_rounded,
        label: context.l10n.readerEditorUx_avatarMention(username),
        onSelected: () => onMentionUser(username),
      ),
    if (container != null && !isSelf)
      RadialMenuItem(
        icon: isBlocked ? Symbols.person_add_rounded : Symbols.block_rounded,
        label: blockLabel,
        onSelected: () {
          final notifier = container!.read(preferencesProvider.notifier);
          if (isBlocked) {
            unawaited(notifier.removeBlockedUsername(username));
            ToastService.showSuccess(unblockedToast);
          } else {
            unawaited(notifier.addBlockedUsername(username));
            ToastService.showSuccess(blockedToast);
          }
        },
      ),
    RadialMenuItem(
      icon: Symbols.content_copy_rounded,
      label: context.l10n.readerEditorUx_avatarCopyUsername,
      onSelected: () => copyUsernameToClipboard(
        username,
        copiedMessage: context.l10n.readerEditorUx_avatarCopied(username),
      ),
    ),
  ];
}
