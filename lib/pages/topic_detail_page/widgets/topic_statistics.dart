import 'dart:math' as math;

import 'package:app_icons/app_icons.dart';
import 'package:flutter/rendering.dart';
import 'package:m3e_ui/m3e_ui.dart';
import 'package:material_ui/material_ui.dart';

import '../../../l10n/s.dart';
import '../../../models/topic.dart';
import '../../../utils/number_utils.dart';
import '../../../widgets/common/app_bottom_sheet.dart';
import '../../../widgets/common/smart_avatar.dart';
import '../../../widgets/user/user_card.dart';
import 'topic_participant_avatars.dart';

/// 与数字同行的行内图标，图标中心落在基线以上固定比例处（1:1 对齐 FluxDO）。
const double _kIconCenterAboveBaseline = 0.28;

InlineSpan topicInlineIconSpan(
  IconData icon, {
  required double size,
  Color? color,
  double? fill,
  required TextStyle textStyle,
}) {
  final fontSize = textStyle.fontSize ?? 14;
  return WidgetSpan(
    alignment: PlaceholderAlignment.baseline,
    baseline: TextBaseline.alphabetic,
    child: _BaselineAt(
      baseline: size / 2 + fontSize * _kIconCenterAboveBaseline,
      child: Icon(icon, size: size, color: color, fill: fill),
    ),
  );
}

class _BaselineAt extends SingleChildRenderObjectWidget {
  const _BaselineAt({required this.baseline, super.child});

  final double baseline;

  @override
  RenderObject createRenderObject(BuildContext context) =>
      _RenderBaselineAt(baseline);

  @override
  void updateRenderObject(
    BuildContext context,
    _RenderBaselineAt renderObject,
  ) {
    renderObject.baseline = baseline;
  }
}

class _RenderBaselineAt extends RenderProxyBox {
  _RenderBaselineAt(this._baseline);

  double _baseline;
  set baseline(double value) {
    if (value == _baseline) return;
    _baseline = value;
    markNeedsLayout();
  }

  @override
  double? computeDistanceToActualBaseline(TextBaseline baseline) => _baseline;

  @override
  double? computeDryBaseline(
    BoxConstraints constraints,
    TextBaseline baseline,
  ) => _baseline;
}

/// 话题统计行（1:1 对齐 FluxDO `TopicStatistics`，纯 NodeSeek 数据聚合）。
///
/// 展示：
/// - 叠放参与者头像 + 参与人数（从已加载楼层聚合，点击弹出 [AppSheetScaffold] 参与者名单）
/// - 鸡腿数（`detail.likeCount > 0` 时展示）
/// - 估算阅读时长（基于已加载正文字符/词数与总楼层估算）
class TopicStatistics extends StatelessWidget {
  const TopicStatistics({
    super.key,
    required this.detail,
  });

  final TopicDetail detail;

  /// 头像堆叠最多显示的人数
  static const int _maxStackedAvatars = 5;

  static final RegExp _htmlTagRegExp = RegExp(r'<[^>]+>');
  static final RegExp _cjkRegExp = RegExp(r'[\u4e00-\u9fff]');
  static final RegExp _latinWordRegExp = RegExp(r'[A-Za-z0-9_]+');

  /// 从已加载楼层聚合参与者列表（楼主置顶，其余按发帖数降序、首次出现顺序稳定）。
  static List<TopicParticipant> extractParticipants(TopicDetail detail) {
    final map = <String, _MutableParticipant>{};
    final order = <String>[];
    final opKey = detail.createdBy?.username.toLowerCase();

    for (final post in detail.postStream.posts) {
      final username = post.username.trim();
      if (username.isEmpty) continue;
      final key = username.toLowerCase();
      final existing = map[key];
      if (existing == null) {
        order.add(key);
        map[key] = _MutableParticipant(
          uid: post.userId,
          username: username,
          name: post.name,
          avatarUrl: post.getAvatarUrl(size: 96),
          postCount: 1,
        );
      } else {
        existing.postCount++;
        if ((existing.uid == null || existing.uid! <= 0) &&
            post.userId != null &&
            post.userId! > 0) {
          existing.uid = post.userId;
        }
        if (existing.avatarUrl.isEmpty) {
          existing.avatarUrl = post.getAvatarUrl(size: 96);
        }
      }
    }

    final createdBy = detail.createdBy;
    if (createdBy != null && createdBy.username.trim().isNotEmpty) {
      final key = createdBy.username.trim().toLowerCase();
      if (!map.containsKey(key)) {
        order.insert(0, key);
        map[key] = _MutableParticipant(
          uid: createdBy.id > 0 ? createdBy.id : null,
          username: createdBy.username.trim(),
          name: null,
          avatarUrl: createdBy.getAvatarUrl(size: 96),
          postCount: 1,
        );
      }
    }

    final result = [
      for (final key in order)
        TopicParticipant(
          uid: map[key]!.uid,
          username: map[key]!.username,
          name: map[key]!.name,
          avatarUrl: map[key]!.avatarUrl,
          postCount: map[key]!.postCount,
        ),
    ];

    result.sort((a, b) {
      final aIsOp = opKey != null && a.username.toLowerCase() == opKey;
      final bIsOp = opKey != null && b.username.toLowerCase() == opKey;
      if (aIsOp != bIsOp) return aIsOp ? -1 : 1;
      return b.postCount.compareTo(a.postCount);
    });

    return result;
  }

  /// 基于已加载内容与总楼数估算阅读时长（分钟）。
  static int estimateReadingMinutes(TopicDetail detail) {
    final posts = detail.postStream.posts;
    var cjkCount = 0;
    var latinCount = 0;
    for (final post in posts) {
      final plain = post.cooked.replaceAll(_htmlTagRegExp, ' ');
      cjkCount += _cjkRegExp.allMatches(plain).length;
      latinCount += _latinWordRegExp.allMatches(plain).length;
    }
    // 中文约 320 字/分，英文约 200 词/分
    var loadedMinutes = cjkCount / 320.0 + latinCount / 200.0;
    // 若仅有部分楼层已加载，结合总楼数做保守下限估算
    if (detail.postsCount > posts.length && posts.isNotEmpty) {
      final floorEstimate = detail.postsCount / 15.0;
      loadedMinutes = math.max(loadedMinutes, floorEstimate);
    }
    if (loadedMinutes <= 0) return 0;
    return math.max(1, loadedMinutes.ceil());
  }

  void _showParticipantsSheet(
    BuildContext context,
    List<TopicParticipant> participants,
  ) {
    final l10n = context.l10n;
    final hasUnloaded = detail.postsCount > detail.postStream.posts.length;
    AppBottomSheet.show<void>(
      context: context,
      title: l10n.readerEditorUx_statsParticipantsTitle,
      subtitle: hasUnloaded ? l10n.readerEditorUx_statsLoadedNote : null,
      contentPadding: const EdgeInsets.only(bottom: 16),
      builder: (sheetContext) => _TopicParticipantList(
        participants: participants,
        onTap: (participant) {
          Navigator.of(sheetContext).pop();
          _openUserCard(context, participant);
        },
      ),
    );
  }

  void _openUserCard(BuildContext context, TopicParticipant participant) {
    if (!context.mounted) return;
    final box = context.findRenderObject() as RenderBox?;
    final anchorRect = (box != null && box.hasSize)
        ? (box.localToGlobal(Offset.zero) & box.size)
        : null;
    showUserCard(
      context,
      username: participant.username,
      uid: participant.uid,
      anchorRect: anchorRect,
    );
  }

  @override
  Widget build(BuildContext context) {
    if (detail.isPrivateMessage) return const SizedBox.shrink();

    final l10n = context.l10n;
    final participants = extractParticipants(detail);
    final minutes = estimateReadingMinutes(detail);
    final showAvatars = participants.length >= 2;

    final stats = <Widget>[
      if (participants.isNotEmpty)
        _StatItem(
          leading: showAvatars
              ? TopicParticipantAvatars(
                  users: participants.take(_maxStackedAvatars),
                )
              : null,
          icon: Symbols.group_rounded,
          value: NumberUtils.formatCount(participants.length),
          label: l10n.topic_participants,
          semanticLabel: l10n.readerEditorUx_statsParticipants(
            participants.length,
          ),
          onTap: () => _showParticipantsSheet(context, participants),
        ),
      if (detail.likeCount > 0)
        _StatItem(
          icon: Symbols.favorite_rounded,
          value: NumberUtils.formatCount(detail.likeCount),
          label: l10n.feedSocialUx_userCardChickens,
          semanticLabel: l10n.topic_likeCount(
            NumberUtils.formatCount(detail.likeCount),
          ),
        ),
      if (minutes > 0)
        _StatItem(
          icon: Symbols.menu_book_rounded,
          value: l10n.readerEditorUx_statsReadTime(minutes),
          semanticLabel: l10n.readerEditorUx_statsReadTime(minutes),
        ),
    ];

    if (stats.isEmpty) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(top: 6),
      child: Wrap(
        spacing: 12,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: stats,
      ),
    );
  }
}

class _MutableParticipant {
  _MutableParticipant({
    required this.uid,
    required this.username,
    required this.name,
    required this.avatarUrl,
    required this.postCount,
  });

  int? uid;
  final String username;
  final String? name;
  String avatarUrl;
  int postCount;
}

/// 与话题元数据行同排版的统计项（1:1 对齐 FluxDO `_StatItem`）。
class _StatItem extends StatelessWidget {
  const _StatItem({
    this.leading,
    required this.icon,
    required this.value,
    this.label,
    required this.semanticLabel,
    this.onTap,
  });

  final Widget? leading;
  final IconData icon;
  final String value;
  final String? label;
  final String semanticLabel;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final color = theme.colorScheme.onSurfaceVariant;
    final textStyle = theme.textTheme.bodySmall ?? const TextStyle();
    final content = Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Text.rich(
        TextSpan(
          children: [
            if (leading case final leading?)
              WidgetSpan(alignment: PlaceholderAlignment.middle, child: leading)
            else
              topicInlineIconSpan(
                icon,
                size: 14,
                color: color.withValues(alpha: 0.7),
                textStyle: textStyle,
              ),
            WidgetSpan(child: SizedBox(width: leading != null ? 6 : 4)),
            TextSpan(
              text: value,
              style: TextStyle(
                color: color.withValues(alpha: 0.8),
                fontWeight: FontWeight.w500,
              ),
            ),
            if (label != null) ...[
              const WidgetSpan(child: SizedBox(width: 2)),
              TextSpan(
                text: label,
                style: TextStyle(color: color.withValues(alpha: 0.5)),
              ),
            ],
            if (onTap != null)
              topicInlineIconSpan(
                Symbols.chevron_right_rounded,
                size: 14,
                color: color.withValues(alpha: 0.5),
                textStyle: textStyle,
              ),
          ],
        ),
        style: theme.textTheme.bodySmall,
      ),
    );
    return Semantics(
      label: semanticLabel,
      button: onTap != null,
      excludeSemantics: true,
      child: onTap == null
          ? content
          : InkWell(
              customBorder: RoundedSuperellipseBorder(
                borderRadius: context.shapes.borderRadius(8),
              ),
              onTap: onTap,
              child: content,
            ),
    );
  }
}

/// 参与者列表弹层内容（1:1 对齐 FluxDO `TopicParticipantList` 分段卡片样式）。
class _TopicParticipantList extends StatelessWidget {
  const _TopicParticipantList({
    required this.participants,
    required this.onTap,
  });

  final List<TopicParticipant> participants;
  final ValueChanged<TopicParticipant> onTap;

  static const double _itemGap = 3;
  static const EdgeInsets _listPadding = EdgeInsets.symmetric(horizontal: 16);

  @override
  Widget build(BuildContext context) {
    return ListView.builder(
      shrinkWrap: true,
      padding: _listPadding,
      itemCount: participants.length,
      itemBuilder: (_, index) {
        final participant = participants[index];
        return SegmentedCardItem(
          index: index,
          count: participants.length,
          gap: SegmentedCardItem.gapOf(context, _itemGap),
          child: InkWell(
            borderRadius: SegmentedCardItem.borderRadiusOf(
              context,
              index: index,
              count: participants.length,
            ),
            onTap: () => onTap(participant),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
              child: _ParticipantRow(participant: participant),
            ),
          ),
        );
      },
    );
  }
}

class _ParticipantRow extends StatelessWidget {
  const _ParticipantRow({required this.participant});

  final TopicParticipant participant;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final hasName = participant.displayName != participant.username;
    return Row(
      children: [
        SmartAvatar(
          imageUrl: participant.avatarUrl.isNotEmpty
              ? participant.avatarUrl
              : null,
          radius: 18,
          fallbackText: participant.username,
          backgroundColor: colorScheme.secondaryContainer,
          foregroundColor: colorScheme.onSecondaryContainer,
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                participant.displayName,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.bodyLarge?.copyWith(
                  fontWeight: FontWeight.w500,
                ),
              ),
              if (hasName)
                Text(
                  '@${participant.username}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: colorScheme.onSurfaceVariant,
                  ),
                ),
            ],
          ),
        ),
        const SizedBox(width: 12),
        DecoratedBox(
          decoration: ShapeDecoration(
            color: colorScheme.surfaceContainerHighest,
            shape: RoundedSuperellipseBorder(
              borderRadius: context.shapes.borderRadius(10),
            ),
          ),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
            child: Text(
              context.l10n.readerEditorUx_statsPostCount(participant.postCount),
              style: theme.textTheme.labelMedium?.copyWith(
                color: colorScheme.onSurfaceVariant,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
        ),
      ],
    );
  }
}
