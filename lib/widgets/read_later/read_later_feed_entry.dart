import 'package:app_icons/app_icons.dart';
import 'package:common_ui/common_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:m3e_ui/m3e_ui.dart';
import 'package:material_ui/material_ui.dart';

import '../../l10n/s.dart';
import '../../models/read_later_item.dart';
import '../../pages/topic_detail_page/topic_detail_page.dart';
import '../../providers/read_later_provider.dart';
import '../../providers/selected_topic_provider.dart';
import '../../utils/responsive.dart';
import '../common/emoji_text.dart';
import '../layout/master_detail_layout.dart';
import 'read_later_sheet.dart';

/// 信息流顶部的稍后阅读入口卡片：最近加入的话题可直接续读，右侧独立打开完整清单。
class ReadLaterFeedEntry extends ConsumerWidget {
  const ReadLaterFeedEntry({super.key});

  String _readAtLabel(BuildContext context, int postNumber) {
    final raw =
        context.l10n['feed_social_ux.feed_social_ux_read_later_read_at'];
    if (raw is String Function({required int postNumber})) {
      return raw(postNumber: postNumber);
    }
    if (raw is String && raw.isNotEmpty) {
      return raw.replaceAll('{postNumber}', '$postNumber');
    }
    final locale = Localizations.localeOf(context);
    if (locale.languageCode == 'en') return 'At #$postNumber';
    if (locale.countryCode == 'TW' || locale.countryCode == 'HK') {
      return '讀到 #$postNumber';
    }
    return '读到 #$postNumber';
  }

  void _openTopic(BuildContext context, WidgetRef ref, ReadLaterItem item) {
    if (MasterDetailLayout.canShowBothPanesFor(context)) {
      ref
          .read(selectedTopicProvider.notifier)
          .select(
            topicId: item.topicId,
            initialTitle: item.title,
            scrollToPostNumber: item.scrollToPostNumber,
          );
      return;
    }
    Navigator.of(context).push(
      InteractionPageRoute(
        builder: (_) => TopicDetailPage(
          topicId: item.topicId,
          initialTitle: item.title,
          scrollToPostNumber: item.scrollToPostNumber,
          autoSwitchToMasterDetail: true,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final items = ref.watch(readLaterProvider);
    if (items.isEmpty) return const SizedBox.shrink();
    final item = items.first;
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final accent = context.emphasis.accent;
    final l10n = context.l10n;
    final title = item.title.trim().isEmpty
        ? l10n.userProfile_topicHash('${item.topicId}')
        : item.title;
    final number = item.scrollToPostNumber;
    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(
          maxWidth: Breakpoints.maxContentWidth,
        ),
        child: Padding(
          padding: const EdgeInsets.only(bottom: 8),
          child: SegmentedCardItem(
            index: 0,
            count: 1,
            outerRadius: 16,
            color: PageBackgroundScope.contentColor(
              context,
              colors.surfaceContainerLow,
            ),
            child: Row(
              children: [
                Expanded(
                  child: InkWell(
                    key: const ValueKey('read-later-resume'),
                    onTap: () => _openTopic(context, ref, item),
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(14, 10, 8, 10),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Wrap(
                            spacing: 8,
                            crossAxisAlignment: WrapCrossAlignment.center,
                            children: [
                              Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Icon(
                                    Symbols.book_ribbon_rounded,
                                    color: accent,
                                    size: 17,
                                  ),
                                  const SizedBox(width: 5),
                                  Flexible(
                                    child: Text(
                                      l10n.readLater_title,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: theme.textTheme.labelLarge
                                          ?.copyWith(color: accent),
                                    ),
                                  ),
                                ],
                              ),
                              if (number != null)
                                Text(
                                  _readAtLabel(context, number),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: theme.textTheme.labelMedium?.copyWith(
                                    color: colors.onSurfaceVariant,
                                  ),
                                ),
                            ],
                          ),
                          const SizedBox(height: 3),
                          EmojiText(
                            title,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: theme.textTheme.titleSmall?.copyWith(
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
                SizedBox(
                  height: 24,
                  child: VerticalDivider(
                    width: 1,
                    color: colors.outlineVariant,
                  ),
                ),
                TextButton(
                  key: const ValueKey('read-later-all'),
                  onPressed: () => ReadLaterSheet.show(),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(l10n.common_all),
                      const SizedBox(width: 5),
                      Text('${items.length}'),
                      const Icon(Symbols.chevron_right_rounded, size: 18),
                    ],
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
