import 'package:material_ui/material_ui.dart';

import '../../l10n/s.dart';
import '../../models/category.dart';
import '../../models/topic.dart';
import '../../providers/theme_provider.dart';
import '../topic/topic_card.dart';

/// 话题卡片显示配置的实时预览组件。
///
/// 假数据缓存在 State 中保持对象身份稳定；仅离散开关纳入 [AnimatedSwitcher]
/// key，拖动连续标题字号滑块时实时重排且不闪烁。
class TopicCardPreview extends StatefulWidget {
  final TopicCardDisplayConfig config;

  const TopicCardPreview({super.key, required this.config});

  @override
  State<TopicCardPreview> createState() => _TopicCardPreviewState();
}

class _TopicCardPreviewState extends State<TopicCardPreview> {
  late final DateTime _anchorTime = DateTime.now().subtract(
    const Duration(minutes: 12),
  );
  Topic? _cachedTopic;
  Map<int, Category>? _cachedCategoryMap;
  String? _cachedSignature;

  (Topic, Map<int, Category>) _previewData(BuildContext context) {
    final l10n = context.l10n;
    final signature = [
      l10n.themeGallery_previewTitle,
      l10n.themeGallery_previewExcerpt,
      l10n.themeGallery_previewCategory,
      l10n.themeGallery_previewTagA,
      l10n.themeGallery_previewTagB,
    ].join('|');

    if (_cachedTopic == null || _cachedSignature != signature) {
      _cachedSignature = signature;
      const previewCategoryId = 1;
      _cachedCategoryMap = {
        previewCategoryId: Category(
          id: previewCategoryId,
          name: l10n.themeGallery_previewCategory,
          color: '25AAE2',
          textColor: 'FFFFFF',
          slug: 'tech',
        ),
      };
      _cachedTopic = Topic(
        id: -1,
        title: l10n.themeGallery_previewTitle,
        slug: 'theme-preview',
        postsCount: 25,
        replyCount: 24,
        views: 1280,
        likeCount: 42,
        excerpt: l10n.themeGallery_previewExcerpt,
        createdAt: _anchorTime,
        lastPostedAt: _anchorTime,
        lastPosterUsername: 'FluxSeek',
        categoryId: '$previewCategoryId',
        categorySlug: 'tech',
        categoryName: l10n.themeGallery_previewCategory,
        tags: [
          Tag(name: l10n.themeGallery_previewTagA),
          Tag(name: l10n.themeGallery_previewTagB),
        ],
        posters: [
          TopicPoster(
            userId: 0,
            description: 'OP',
            extras: '',
            // 空 avatarTemplate 确保零网络依赖，回退本地首字母头像
            user: TopicUser(id: 0, username: 'FluxSeek', avatarTemplate: ''),
          ),
        ],
        unseen: true,
      );
    }
    return (_cachedTopic!, _cachedCategoryMap!);
  }

  @override
  Widget build(BuildContext context) {
    final (topic, categoryMap) = _previewData(context);
    return IgnorePointer(
      child: AnimatedSize(
        duration: const Duration(milliseconds: 260),
        curve: Curves.easeOutCubic,
        alignment: Alignment.topCenter,
        child: AnimatedSwitcher(
          duration: const Duration(milliseconds: 180),
          switchInCurve: Curves.easeOutCubic,
          switchOutCurve: Curves.easeInCubic,
          child: KeyedSubtree(
            key: ValueKey(widget.config.discreteKey),
            child: TopicCard(
              topic: topic,
              displayConfig: widget.config,
              categoryMap: categoryMap,
              // 预览卡传入充裕可用宽度，确保在设置页开关点赞/浏览量时立刻所见即所得
              statsAvailableWidth: 500,
            ),
          ),
        ),
      ),
    );
  }
}
