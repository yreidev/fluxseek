import 'package:app_icons/app_icons.dart';
import 'package:common_ui/common_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../l10n/s.dart';
import '../../pages/preferences_page.dart';

/// 话题列表顶部的「本地内容过滤」提示。
///
/// 仅在有话题被隐藏时显示。整行可点击，跳转到偏好设置中的对应过滤管理项。
/// 使用 surfaceVariant 系次要层级样式，避免抢占正文主视觉焦点。
class KeywordFilterHintBar extends ConsumerWidget {
  final int hiddenCount;

  /// [hiddenCount] 中因本地屏蔽名单隐藏的数量（其余为关键词命中）
  final int hiddenByBlocked;

  const KeywordFilterHintBar({
    super.key,
    required this.hiddenCount,
    this.hiddenByBlocked = 0,
  });

  String _hiddenCountLabel(BuildContext context) {
    final raw =
        context.l10n['feed_social_ux.feed_social_ux_filter_hidden_count'];
    if (raw is String Function({required int count})) {
      return raw(count: hiddenCount);
    }
    if (raw is String && raw.isNotEmpty) {
      return raw.replaceAll('{count}', '$hiddenCount');
    }
    final locale = Localizations.localeOf(context);
    if (locale.languageCode == 'en') return '$hiddenCount topics hidden';
    if (locale.countryCode == 'TW') return '已隱藏 $hiddenCount 則話題';
    if (locale.countryCode == 'HK') return '已隱藏 $hiddenCount 條話題';
    return '已隐藏 $hiddenCount 条话题';
  }

  String _manageLabel(BuildContext context) {
    final raw = context.l10n['feed_social_ux.feed_social_ux_filter_manage'];
    if (raw is String && raw.isNotEmpty) return raw;
    return Localizations.localeOf(context).languageCode == 'en'
        ? 'Manage'
        : '管理';
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (hiddenCount <= 0) return const SizedBox.shrink();
    final theme = Theme.of(context);
    final mutedColor = theme.colorScheme.onSurfaceVariant;
    final onlyBlocked = hiddenByBlocked >= hiddenCount && hiddenByBlocked > 0;

    return Container(
      margin: const EdgeInsets.only(bottom: 12),
      child: Material(
        color: theme.colorScheme.surfaceContainerHighest.withValues(alpha: 0.4),
        shape: RoundedSuperellipseBorder(
          borderRadius: context.shapes.borderRadius(8),
        ),
        child: InkWell(
          customBorder: RoundedSuperellipseBorder(
            borderRadius: context.shapes.borderRadius(8),
          ),
          onTap: () {
            Navigator.of(context).push(
              InteractionPageRoute(
                builder: (_) => PreferencesPage(
                  highlightId: onlyBlocked
                      ? 'blockedUsernames'
                      : 'topicFilterKeywords',
                ),
              ),
            );
          },
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 6),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  Symbols.visibility_off_rounded,
                  size: 14,
                  color: mutedColor,
                ),
                const SizedBox(width: 6),
                Text(
                  _hiddenCountLabel(context),
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: mutedColor,
                    fontSize: 12,
                  ),
                ),
                Text(
                  '  ·  ',
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: mutedColor.withValues(alpha: 0.5),
                    fontSize: 12,
                  ),
                ),
                Text(
                  _manageLabel(context),
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: theme.colorScheme.primary,
                    fontSize: 12,
                    fontWeight: FontWeight.w500,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
