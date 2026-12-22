import 'package:common_ui/common_ui.dart';
import 'package:material_ui/material_ui.dart';

import '../common/skeleton.dart';

/// 话题列表骨架屏
class TopicListSkeleton extends StatelessWidget {
  final EdgeInsetsGeometry padding;

  /// Gmail 式私信卡骨架（发件人置顶、主题次行）
  final bool messageStyle;

  const TopicListSkeleton({
    super.key,
    this.padding = const EdgeInsets.all(12),
    this.messageStyle = false,
  });

  @override
  Widget build(BuildContext context) {
    return Skeleton(
      child: ListView.builder(
        padding: padding,
        itemCount: 8,
        itemBuilder: (context, index) => messageStyle
            ? const _MessageCardSkeleton()
            : const _TopicCardSkeleton(),
      ),
    );
  }
}

/// 单个话题卡片的骨架屏 — 匹配标题置顶布局：
/// 标题两行 / 头像 32 跨两行 + 昵称·时间 / 分类·统计
class _TopicCardSkeleton extends StatelessWidget {
  const _TopicCardSkeleton();

  @override
  Widget build(BuildContext context) {
    return Card(
      color: PageBackgroundScope.isActive(context) ? Colors.transparent : null,
      margin: const EdgeInsets.only(bottom: 8),
      clipBehavior: Clip.antiAlias,
      shape: RoundedSuperellipseBorder(
        borderRadius: context.shapes.borderRadius(10),
      ),
      child: const Padding(
        padding: EdgeInsets.fromLTRB(12, 10, 12, 10),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SkeletonBox(width: double.infinity, height: 16),
            SizedBox(height: 4),
            SkeletonBox(width: 180, height: 16),
            SizedBox(height: 8),
            Row(
              children: [
                SkeletonCircle(size: 32),
                SizedBox(width: 8),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          SkeletonBox(width: 72, height: 11),
                          Spacer(),
                          SkeletonBox(width: 44, height: 11),
                        ],
                      ),
                      SizedBox(height: 6),
                      Row(
                        children: [
                          SkeletonBox(width: 110, height: 11),
                          Spacer(),
                          SkeletonBox(width: 32, height: 11),
                        ],
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

/// 私信卡骨架 — Gmail 式：头像 40 + 发件人·时间 / 主题
class _MessageCardSkeleton extends StatelessWidget {
  const _MessageCardSkeleton();

  @override
  Widget build(BuildContext context) {
    return Card(
      color: PageBackgroundScope.isActive(context) ? Colors.transparent : null,
      margin: const EdgeInsets.only(bottom: 8),
      clipBehavior: Clip.antiAlias,
      shape: RoundedSuperellipseBorder(
        borderRadius: context.shapes.borderRadius(10),
      ),
      child: const Padding(
        padding: EdgeInsets.fromLTRB(12, 10, 12, 10),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SkeletonCircle(size: 40),
            SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      SkeletonBox(width: 96, height: 14),
                      Spacer(),
                      SkeletonBox(width: 44, height: 11),
                    ],
                  ),
                  SizedBox(height: 6),
                  SkeletonBox(width: double.infinity, height: 14),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
