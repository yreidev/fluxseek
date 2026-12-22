import 'package:material_ui/material_ui.dart';

import '../../../widgets/common/smart_avatar.dart';

/// 话题参与者摘要（从已加载楼层聚合，纯 NodeSeek）
@immutable
class TopicParticipant {
  const TopicParticipant({
    this.uid,
    required this.username,
    this.name,
    required this.avatarUrl,
    required this.postCount,
  });

  final int? uid;
  final String username;
  final String? name;
  final String avatarUrl;
  final int postCount;

  String get displayName =>
      (name != null && name!.isNotEmpty) ? name! : username;
}

/// 话题统计区共用的叠放头像，名单顺序从起始边读起。
class TopicParticipantAvatars extends StatelessWidget {
  const TopicParticipantAvatars({
    super.key,
    required this.users,
    this.size = 21,
    this.backgroundColor,
    this.foregroundColor,
  });

  final Iterable<TopicParticipant> users;
  final double size;
  final Color? backgroundColor;
  final Color? foregroundColor;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final ring = Border.all(color: scheme.surface, width: 1.5);
    final avatars = [
      for (final user in users)
        SmartAvatar(
          imageUrl: user.avatarUrl.isNotEmpty ? user.avatarUrl : null,
          radius: size / 2,
          fallbackText: user.username,
          backgroundColor: backgroundColor,
          foregroundColor: foregroundColor,
          border: ring,
        ),
    ];
    if (avatars.isEmpty) return const SizedBox.shrink();
    final step = size - 8;
    return ExcludeSemantics(
      child: SizedBox(
        width: size + (avatars.length - 1) * step,
        height: size,
        child: Stack(
          children: [
            for (var i = 0; i < avatars.length; i++)
              PositionedDirectional(
                start: i * step,
                width: size,
                height: size,
                child: avatars[i],
              ),
          ],
        ),
      ),
    );
  }
}
