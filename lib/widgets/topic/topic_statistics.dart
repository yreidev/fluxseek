import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:html/parser.dart' as html_parser;
import 'package:material_ui/material_ui.dart';

import '../../l10n/s.dart';
import '../../models/topic.dart';
import '../../pages/user_profile_page.dart';
import '../../services/app_cache_manager.dart';
import '../../services/toast_service.dart';
import '../../utils/dialog_utils.dart';
import '../../utils/link_launcher.dart';
import '../../utils/url_helper.dart';

/// 已加载楼层参与者聚合统计项
class TopicParticipantStat {
  final String username;
  final int? userId;
  final String avatarTemplate;
  final int postCount;

  const TopicParticipantStat({
    required this.username,
    this.userId,
    required this.avatarTemplate,
    required this.postCount,
  });
}

/// 已加载楼层外链聚合项
class TopicExternalLinkStat {
  final String url;
  final String host;
  final String label;
  final int count;

  const TopicExternalLinkStat({
    required this.url,
    required this.host,
    required this.label,
    required this.count,
  });
}

/// 纯数据聚合结果（仅基于已加载 NodeSeek 楼层，不调用 Discourse `order:likes`）
class TopicLoadedStatsSummary {
  final List<TopicParticipantStat> participants;
  final List<TopicExternalLinkStat> links;
  final int estimatedMinutes;

  const TopicLoadedStatsSummary({
    required this.participants,
    required this.links,
    required this.estimatedMinutes,
  });

  static TopicLoadedStatsSummary fromPosts(
    List<Post> posts, {
    String? baseHost,
  }) {
    final userCounts = <String, _MutableParticipant>{};
    final linkCounts = <String, _MutableLink>{};
    int cjkChars = 0;
    int latinWords = 0;

    for (final post in posts) {
      if (post.username.isNotEmpty) {
        final existing = userCounts[post.username];
        if (existing == null) {
          userCounts[post.username] = _MutableParticipant(
            username: post.username,
            userId: post.userId,
            avatarTemplate: post.avatarTemplate,
            count: 1,
          );
        } else {
          existing.count++;
          if (existing.avatarTemplate.isEmpty &&
              post.avatarTemplate.isNotEmpty) {
            existing.avatarTemplate = post.avatarTemplate;
          }
        }
      }

      if (post.cooked.isEmpty) continue;
      final fragment = html_parser.parseFragment(post.cooked);
      final plainText = fragment.text ?? '';
      final cjkMatches = RegExp(r'[\u4e00-\u9fff]').allMatches(plainText).length;
      cjkChars += cjkMatches;
      final nonCjk = plainText.replaceAll(RegExp(r'[\u4e00-\u9fff]'), ' ');
      latinWords += nonCjk
          .split(RegExp(r'\s+'))
          .where((w) => w.isNotEmpty)
          .length;

      for (final anchor in fragment.querySelectorAll('a[href]')) {
        final rawHref = anchor.attributes['href']?.trim();
        if (rawHref == null || rawHref.isEmpty) continue;
        final uri = Uri.tryParse(rawHref);
        if (uri == null ||
            (uri.scheme != 'http' && uri.scheme != 'https') ||
            uri.host.isEmpty) {
          continue;
        }
        if (baseHost != null &&
            baseHost.isNotEmpty &&
            uri.host.toLowerCase() == baseHost.toLowerCase()) {
          continue;
        }
        if (uri.host.endsWith('nodeseek.com') &&
            (uri.path.startsWith('/post-') || uri.path.startsWith('/space/'))) {
          continue;
        }
        final normalized = uri.toString();
        final text = anchor.text.trim();
        final existing = linkCounts[normalized];
        if (existing == null) {
          linkCounts[normalized] = _MutableLink(
            url: normalized,
            host: uri.host,
            label: text.isNotEmpty && text != normalized ? text : uri.host,
            count: 1,
          );
        } else {
          existing.count++;
        }
      }
    }

    final participants = userCounts.values
        .map(
          (p) => TopicParticipantStat(
            username: p.username,
            userId: p.userId,
            avatarTemplate: p.avatarTemplate,
            postCount: p.count,
          ),
        )
        .toList()
      ..sort((a, b) => b.postCount.compareTo(a.postCount));

    final links = linkCounts.values
        .map(
          (l) => TopicExternalLinkStat(
            url: l.url,
            host: l.host,
            label: l.label,
            count: l.count,
          ),
        )
        .toList()
      ..sort((a, b) => b.count.compareTo(a.count));

    // 中文约 420 字/分钟，英文约 220 词/分钟
    final minutes = (cjkChars / 420.0) + (latinWords / 220.0);
    final estimatedMinutes = math.max(1, minutes.ceil());

    return TopicLoadedStatsSummary(
      participants: participants,
      links: links,
      estimatedMinutes: estimatedMinutes,
    );
  }
}

class _MutableParticipant {
  final String username;
  final int? userId;
  String avatarTemplate;
  int count;

  _MutableParticipant({
    required this.username,
    this.userId,
    required this.avatarTemplate,
    required this.count,
  });
}

class _MutableLink {
  final String url;
  final String host;
  final String label;
  int count;

  _MutableLink({
    required this.url,
    required this.host,
    required this.label,
    required this.count,
  });
}

/// 话题单行统计摘要条（参与者堆叠头像 / 外链数 / 估算阅读时长）
///
/// 仅聚合当前已加载 NodeSeek 楼层数据；跳过 Discourse 专有 `order:likes` 高赞弹层。
class TopicStatistics extends StatelessWidget {
  final TopicDetail detail;
  final void Function(String username, int? userId)? onParticipantTap;
  final EdgeInsetsGeometry padding;

  const TopicStatistics({
    super.key,
    required this.detail,
    this.onParticipantTap,
    this.padding = const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
  });

  @override
  Widget build(BuildContext context) {
    final posts = detail.postStream.posts;
    if (posts.isEmpty) return const SizedBox.shrink();

    final summary = TopicLoadedStatsSummary.fromPosts(posts);
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final l10n = context.l10n;
    final topAvatars = summary.participants.take(4).toList();

    return Padding(
      padding: padding,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
        decoration: BoxDecoration(
          color: cs.surfaceContainerLow,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(
            color: cs.outlineVariant.withValues(alpha: 0.4),
            width: 0.5,
          ),
        ),
        child: SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: Row(
            children: [
              // 参与者（可点击弹层）
              InkWell(
                borderRadius: BorderRadius.circular(10),
                onTap: () => _showParticipantsSheet(context, summary),
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 6,
                    vertical: 3,
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (topAvatars.isNotEmpty) ...[
                        _StackedAvatars(participants: topAvatars),
                        const SizedBox(width: 6),
                      ],
                      Text(
                        l10n.readerEditorUx_statsParticipants(
                          summary.participants.length,
                        ),
                        style: theme.textTheme.labelSmall?.copyWith(
                          color: cs.onSurfaceVariant,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              _dotDivider(cs),
              // 外链数（可点击弹层）
              InkWell(
                borderRadius: BorderRadius.circular(10),
                onTap: () => _showLinksSheet(context, summary),
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 6,
                    vertical: 3,
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        Icons.link_rounded,
                        size: 14,
                        color: cs.onSurfaceVariant,
                      ),
                      const SizedBox(width: 4),
                      Text(
                        l10n.readerEditorUx_statsLinks(summary.links.length),
                        style: theme.textTheme.labelSmall?.copyWith(
                          color: cs.onSurfaceVariant,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              _dotDivider(cs),
              // 估算阅读时长
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 3),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      Icons.schedule_rounded,
                      size: 14,
                      color: cs.onSurfaceVariant,
                    ),
                    const SizedBox(width: 4),
                    Text(
                      l10n.readerEditorUx_statsReadTime(
                        summary.estimatedMinutes,
                      ),
                      style: theme.textTheme.labelSmall?.copyWith(
                        color: cs.onSurfaceVariant,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _dotDivider(ColorScheme cs) {
    return Container(
      margin: const EdgeInsets.symmetric(horizontal: 6),
      width: 3,
      height: 3,
      decoration: BoxDecoration(
        color: cs.outlineVariant,
        shape: BoxShape.circle,
      ),
    );
  }

  void _showParticipantsSheet(
    BuildContext context,
    TopicLoadedStatsSummary summary,
  ) {
    showAppBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (sheetContext) {
        final theme = Theme.of(sheetContext);
        final l10n = sheetContext.l10n;
        return ConstrainedBox(
          constraints: BoxConstraints(
            maxHeight: MediaQuery.sizeOf(sheetContext).height * 0.65,
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
                child: Row(
                  children: [
                    Text(
                      l10n.readerEditorUx_statsParticipantsTitle,
                      style: theme.textTheme.titleMedium?.copyWith(
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    const Spacer(),
                    Text(
                      '${summary.participants.length}',
                      style: theme.textTheme.labelMedium?.copyWith(
                        color: theme.colorScheme.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: Text(
                    l10n.readerEditorUx_statsLoadedNote,
                    style: theme.textTheme.labelSmall?.copyWith(
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                  ),
                ),
              ),
              const Divider(height: 1),
              Flexible(
                child: ListView.builder(
                  shrinkWrap: true,
                  itemCount: summary.participants.length,
                  itemBuilder: (ctx, index) {
                    final item = summary.participants[index];
                    final avatarUrl = item.avatarTemplate.isNotEmpty
                        ? UrlHelper.resolveUrlWithCdn(
                            item.avatarTemplate.replaceAll('{size}', '48'),
                          )
                        : null;
                    return ListTile(
                      leading: CircleAvatar(
                        radius: 16,
                        backgroundImage: avatarUrl != null
                            ? appImageProvider(avatarUrl)
                            : null,
                        onBackgroundImageError: (_, _) {},
                        child: avatarUrl == null
                            ? const Icon(Icons.person_outline, size: 16)
                            : null,
                      ),
                      title: Text(item.username),
                      trailing: Text(
                        l10n.readerEditorUx_statsPostCount(item.postCount),
                        style: theme.textTheme.labelSmall?.copyWith(
                          color: theme.colorScheme.onSurfaceVariant,
                        ),
                      ),
                      onTap: () {
                        Navigator.pop(sheetContext);
                        if (onParticipantTap != null) {
                          onParticipantTap!(item.username, item.userId);
                        } else {
                          Navigator.push(
                            context,
                            MaterialPageRoute(
                              builder: (_) => UserProfilePage(
                                username: item.username,
                                uid: item.userId,
                              ),
                            ),
                          );
                        }
                      },
                    );
                  },
                ),
              ),
            ],
          ),
        );
      },
    );
  }

  void _showLinksSheet(BuildContext context, TopicLoadedStatsSummary summary) {
    showAppBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (sheetContext) {
        final theme = Theme.of(sheetContext);
        final l10n = sheetContext.l10n;
        return ConstrainedBox(
          constraints: BoxConstraints(
            maxHeight: MediaQuery.sizeOf(sheetContext).height * 0.65,
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
                child: Row(
                  children: [
                    Text(
                      l10n.readerEditorUx_statsLinksTitle,
                      style: theme.textTheme.titleMedium?.copyWith(
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    const Spacer(),
                    Text(
                      '${summary.links.length}',
                      style: theme.textTheme.labelMedium?.copyWith(
                        color: theme.colorScheme.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
              ),
              const Divider(height: 1),
              if (summary.links.isEmpty)
                Padding(
                  padding: const EdgeInsets.all(24),
                  child: Text(
                    l10n.readerEditorUx_statsNoLinks,
                    style: theme.textTheme.bodyMedium?.copyWith(
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                  ),
                )
              else
                Flexible(
                  child: ListView.builder(
                    shrinkWrap: true,
                    itemCount: summary.links.length,
                    itemBuilder: (ctx, index) {
                      final link = summary.links[index];
                      return ListTile(
                        leading: const Icon(Icons.public_rounded, size: 18),
                        title: Text(
                          link.label,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                        subtitle: Text(
                          link.url,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                        trailing: IconButton(
                          tooltip: l10n.readerEditorUx_statsCopyLink,
                          icon: const Icon(Icons.copy_rounded, size: 18),
                          onPressed: () {
                            Clipboard.setData(ClipboardData(text: link.url));
                            ToastService.showSuccess(
                              S.current.readerEditorUx_statsLinkCopied,
                            );
                          },
                        ),
                        onTap: () {
                          Navigator.pop(sheetContext);
                          launchExternalLink(context, link.url);
                        },
                      );
                    },
                  ),
                ),
            ],
          ),
        );
      },
    );
  }
}

class _StackedAvatars extends StatelessWidget {
  final List<TopicParticipantStat> participants;

  const _StackedAvatars({required this.participants});

  @override
  Widget build(BuildContext context) {
    final surfaceColor = Theme.of(context).colorScheme.surfaceContainerLow;
    const size = 18.0;
    const step = 12.0;
    final width = size + (participants.length - 1) * step;

    return SizedBox(
      width: width,
      height: size,
      child: Stack(
        children: [
          for (int i = 0; i < participants.length; i++)
            Positioned(
              left: i * step,
              child: Container(
                width: size,
                height: size,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  border: Border.all(color: surfaceColor, width: 1.5),
                ),
                child: CircleAvatar(
                  radius: (size - 3) / 2,
                  backgroundImage: participants[i].avatarTemplate.isNotEmpty
                      ? appImageProvider(
                          UrlHelper.resolveUrlWithCdn(
                            participants[i].avatarTemplate.replaceAll(
                              '{size}',
                              '48',
                            ),
                          ),
                        )
                      : null,
                  onBackgroundImageError: (_, _) {},
                ),
              ),
            ),
        ],
      ),
    );
  }
}
