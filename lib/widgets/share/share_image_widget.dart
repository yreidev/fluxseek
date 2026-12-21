import 'package:html/parser.dart' as html_parser;
import 'package:material_ui/material_ui.dart';

import '../../constants.dart';
import '../../l10n/s.dart';
import '../../models/topic.dart';
import '../../utils/share_utils.dart';
import '../../utils/time_utils.dart';
import '../common/emoji_text.dart';
import '../common/flair_badge.dart';
import '../common/smart_avatar.dart';
import '../content/html_content/html_content_widget.dart';
import 'share_image_preview.dart';

/// 多楼层分享图布局与校验辅助函数（便于单元测试）
class ShareImageLayoutHelper {
  ShareImageLayoutHelper._();

  /// 单次长图最多允许合并的楼层数，避免 GPU/CPU 内存峰值过高
  static const int maxSelectedPosts = 20;

  /// 超过此楼层数提示用户渲染可能耗时数秒
  static const int heavySelectionThreshold = 10;

  /// 去重、按楼层号升序排序，并限制最大数量
  static List<Post> normalizePosts(
    Iterable<Post> posts, {
    int maxCount = maxSelectedPosts,
  }) {
    final seenIds = <int>{};
    final result = <Post>[];
    for (final post in posts) {
      if (seenIds.add(post.id)) {
        result.add(post);
      }
    }
    result.sort((a, b) {
      final byNumber = a.postNumber.compareTo(b.postNumber);
      if (byNumber != 0) return byNumber;
      return a.id.compareTo(b.id);
    });
    if (result.length > maxCount) {
      return result.sublist(0, maxCount);
    }
    return result;
  }

  /// 快速选取首帖（postNumber == 1），找不到则取第一条可用帖子
  static Post? pickOpPost(TopicDetail detail) {
    return detail.postStream.posts
            .where((p) => p.postNumber == 1)
            .firstOrNull ??
        detail.postStream.posts.firstOrNull;
  }

  /// 生成楼层范围摘要（如 "#1"、"#1 · #3 · #5" 或 "#1–#4"）
  static String formatFloorSummary(List<Post> normalizedPosts) {
    if (normalizedPosts.isEmpty) return '';
    if (normalizedPosts.length == 1) {
      return '#${normalizedPosts.first.postNumber}';
    }
    final nums = normalizedPosts.map((p) => p.postNumber).toList();
    bool contiguous = true;
    for (int i = 1; i < nums.length; i++) {
      if (nums[i] != nums[i - 1] + 1) {
        contiguous = false;
        break;
      }
    }
    if (contiguous) {
      return '#${nums.first}–#${nums.last}';
    }
    if (nums.length <= 4) {
      return nums.map((n) => '#$n').join(' · ');
    }
    return '${nums.take(3).map((n) => '#$n').join(' · ')} … #${nums.last}';
  }

  /// 提取楼层简短纯文本预览（供选择器列表展示）
  static String extractPlainPreview(String html, {int maxChars = 64}) {
    if (html.trim().isEmpty) return '';
    final doc = html_parser.parseFragment(html);
    for (final node in doc.querySelectorAll('script, style')) {
      node.remove();
    }
    final normalized = (doc.text ?? '').replaceAll(RegExp(r'\s+'), ' ').trim();
    if (normalized.length <= maxChars) return normalized;
    return '${normalized.substring(0, maxChars).trimRight()}…';
  }
}

/// 分享图片 Widget
///
/// 支持两种模式：
/// - 单帖分享（向后兼容传入单个 [post]，为空时自动取 OP）
/// - 多楼层合并长图（传入 [posts]，按楼层升序渲染，附楼层徽章与汇总页眉）
class ShareImageWidget extends StatelessWidget {
  /// 话题详情
  final TopicDetail detail;

  /// 单帖模式下的目标帖子（当 [posts] 为空时生效）
  final Post? post;

  /// 多楼层模式下的目标帖子列表（优先于 [post]）
  final List<Post>? posts;

  /// 用于截图的 key
  final GlobalKey repaintBoundaryKey;

  /// 分享图片主题
  final ShareImageTheme shareTheme;

  /// 自定义正文构建器（便于纯 widget 测试注入轻量替身，避免触发网络/WebView）
  final Widget Function(BuildContext context, Post post, TextStyle style)?
  contentBuilder;

  const ShareImageWidget({
    super.key,
    required this.detail,
    this.post,
    this.posts,
    required this.repaintBoundaryKey,
    required this.shareTheme,
    this.contentBuilder,
  });

  List<Post> _resolveTargetPosts() {
    if (posts != null) {
      return ShareImageLayoutHelper.normalizePosts(posts!);
    }
    final single = post ?? ShareImageLayoutHelper.pickOpPost(detail);
    return single != null ? [single] : const [];
  }

  @override
  Widget build(BuildContext context) {
    final isDark = shareTheme.isDark;
    final bgColor = shareTheme.bgColor;
    final cardColor = shareTheme.cardColor;

    final textColor = isDark ? Colors.white : Colors.black;
    final secondaryTextColor = isDark
        ? Colors.white.withValues(alpha: 0.62)
        : Colors.black.withValues(alpha: 0.62);
    final borderColor = isDark
        ? Colors.white.withValues(alpha: 0.12)
        : Colors.black.withValues(alpha: 0.10);
    final accentColor = isDark
        ? const Color(0xFF90CAF9)
        : const Color(0xFF1565C0);

    final targetPosts = _resolveTargetPosts();
    final isMultiPost = targetPosts.length > 1;

    if (targetPosts.isEmpty) {
      return RepaintBoundary(
        key: repaintBoundaryKey,
        child: Container(
          width: 375,
          padding: const EdgeInsets.all(40),
          color: bgColor,
          child: Center(
            child: Text(
              context.l10n.common_noContent,
              style: TextStyle(color: textColor),
            ),
          ),
        ),
      );
    }

    return RepaintBoundary(
      key: repaintBoundaryKey,
      child: Container(
        width: 375,
        padding: const EdgeInsets.all(20),
        color: bgColor,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // Logo
            _buildLogo(textColor),
            const SizedBox(height: 16),

            // 标题
            _buildTitle(context, textColor),

            // 多楼层模式汇总徽章
            if (isMultiPost) ...[
              const SizedBox(height: 10),
              _buildFloorSummaryBanner(
                context,
                targetPosts,
                accentColor,
                secondaryTextColor,
                borderColor,
              ),
            ],

            const SizedBox(height: 12),

            if (isMultiPost)
              // 多楼层卡片列表
              for (int i = 0; i < targetPosts.length; i++) ...[
                _buildPostCard(
                  context,
                  targetPosts[i],
                  cardColor: cardColor,
                  textColor: textColor,
                  secondaryTextColor: secondaryTextColor,
                  borderColor: borderColor,
                  accentColor: accentColor,
                  showFloorBadge: true,
                ),
                if (i < targetPosts.length - 1) const SizedBox(height: 12),
              ]
            else ...[
              // 单帖模式（保留经典紧凑结构）
              _buildAuthorInfo(
                context,
                targetPosts.first,
                textColor: textColor,
                secondaryTextColor: secondaryTextColor,
                borderColor: borderColor,
                accentColor: accentColor,
                showFloorBadge: targetPosts.first.postNumber > 1,
              ),
              const SizedBox(height: 12),
              Container(height: 1, color: borderColor),
              const SizedBox(height: 12),
              _buildContentBox(
                context,
                targetPosts.first,
                cardColor: cardColor,
                textColor: textColor,
              ),
            ],

            const SizedBox(height: 16),
            Container(height: 1, color: borderColor),
            const SizedBox(height: 12),

            // 底部分享链接
            _buildShareLink(targetPosts.first, secondaryTextColor),
          ],
        ),
      ),
    );
  }

  Widget _buildLogo(Color textColor) {
    return Row(
      children: [
        SizedBox(
          width: 28,
          height: 28,
          child: Image.asset(
            'assets/images/nodeseek_logo.png',
            fit: BoxFit.contain,
            errorBuilder: (_, _, _) => Icon(
              Icons.forum_outlined,
              size: 22,
              color: textColor.withValues(alpha: 0.75),
            ),
          ),
        ),
        const SizedBox(width: 8),
        Text(
          AppConstants.appName,
          style: TextStyle(
            fontSize: 16,
            fontWeight: FontWeight.bold,
            color: textColor.withValues(alpha: 0.85),
          ),
        ),
      ],
    );
  }

  Widget _buildTitle(BuildContext context, Color textColor) {
    final titleStyle = TextStyle(
      fontSize: 16,
      fontWeight: FontWeight.bold,
      color: textColor.withValues(alpha: 0.92),
      height: 1.4,
    );

    return Text.rich(
      TextSpan(
        style: titleStyle,
        children: EmojiText.buildEmojiSpans(context, detail.title, titleStyle),
      ),
    );
  }

  Widget _buildFloorSummaryBanner(
    BuildContext context,
    List<Post> targetPosts,
    Color accentColor,
    Color secondaryTextColor,
    Color borderColor,
  ) {
    final summary = ShareImageLayoutHelper.formatFloorSummary(targetPosts);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
      decoration: BoxDecoration(
        color: accentColor.withValues(alpha: 0.10),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: borderColor),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(Icons.collections_outlined, size: 14, color: accentColor),
          const SizedBox(width: 6),
          Text(
            context.l10n.topicReader_shareFloorCountBadge(targetPosts.length),
            style: TextStyle(
              fontSize: 11,
              fontWeight: FontWeight.w700,
              color: accentColor,
            ),
          ),
          const SizedBox(width: 6),
          Text(
            summary,
            style: TextStyle(
              fontSize: 11,
              color: secondaryTextColor,
              fontFeatures: const [FontFeature.tabularFigures()],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildPostCard(
    BuildContext context,
    Post post, {
    required Color cardColor,
    required Color textColor,
    required Color secondaryTextColor,
    required Color borderColor,
    required Color accentColor,
    required bool showFloorBadge,
  }) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: cardColor,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: borderColor),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _buildAuthorInfo(
            context,
            post,
            textColor: textColor,
            secondaryTextColor: secondaryTextColor,
            borderColor: borderColor,
            accentColor: accentColor,
            showFloorBadge: showFloorBadge,
          ),
          const SizedBox(height: 10),
          Container(height: 0.8, color: borderColor),
          const SizedBox(height: 10),
          _buildPostBody(context, post, textColor),
        ],
      ),
    );
  }

  Widget _buildAuthorInfo(
    BuildContext context,
    Post post, {
    required Color textColor,
    required Color secondaryTextColor,
    required Color borderColor,
    required Color accentColor,
    bool showFloorBadge = false,
  }) {
    final fullAvatarUrl = post.getAvatarUrl(size: 120);
    final isOp =
        post.postNumber == 1 ||
        (detail.createdBy?.username != null &&
            post.username == detail.createdBy!.username);

    return Row(
      children: [
        AvatarWithFlair(
          flairSize: 14,
          flairRight: -3,
          flairBottom: -1,
          flairUrl: post.flairUrl,
          flairName: post.flairName,
          flairBgColor: post.flairBgColor,
          flairColor: post.flairColor,
          avatar: SmartAvatar(
            imageUrl: fullAvatarUrl,
            radius: 17,
            fallbackText: post.username,
            backgroundColor: Colors.grey.shade300,
            border: Border.all(color: borderColor, width: 1),
          ),
        ),
        const SizedBox(width: 10),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Flexible(
                    child: Text(
                      post.name?.isNotEmpty == true ? post.name! : post.username,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 13.5,
                        fontWeight: FontWeight.w600,
                        color: textColor.withValues(alpha: 0.88),
                      ),
                    ),
                  ),
                  if (isOp && showFloorBadge) ...[
                    const SizedBox(width: 5),
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 5,
                        vertical: 1,
                      ),
                      decoration: BoxDecoration(
                        color: accentColor.withValues(alpha: 0.14),
                        borderRadius: BorderRadius.circular(4),
                      ),
                      child: Text(
                        context.l10n.topicReader_shareOwnerBadge,
                        style: TextStyle(
                          fontSize: 9.5,
                          fontWeight: FontWeight.w700,
                          color: accentColor,
                        ),
                      ),
                    ),
                  ],
                ],
              ),
              Text(
                '@${post.username} · ${TimeUtils.formatRelativeTime(post.createdAt)}',
                style: TextStyle(fontSize: 11.5, color: secondaryTextColor),
              ),
            ],
          ),
        ),
        if (showFloorBadge)
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
            decoration: BoxDecoration(
              color: secondaryTextColor.withValues(alpha: 0.12),
              borderRadius: BorderRadius.circular(6),
            ),
            child: Text(
              '#${post.postNumber}',
              style: TextStyle(
                fontSize: 11,
                fontWeight: FontWeight.w700,
                color: secondaryTextColor,
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
            ),
          ),
      ],
    );
  }

  Widget _buildContentBox(
    BuildContext context,
    Post post, {
    required Color cardColor,
    required Color textColor,
  }) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: cardColor,
        borderRadius: BorderRadius.circular(8),
      ),
      child: _buildPostBody(context, post, textColor),
    );
  }

  Widget _buildPostBody(BuildContext context, Post post, Color textColor) {
    final style = TextStyle(
      fontSize: 14,
      height: 1.6,
      color: textColor.withValues(alpha: 0.88),
    );
    if (contentBuilder != null) {
      return contentBuilder!(context, post, style);
    }
    return HtmlContent(
      html: post.cooked,
      textStyle: style,
      compact: false,
      enableSelectionArea: false,
      enablePanguSpacing: false,
      screenshotMode: true,
    );
  }

  Widget _buildShareLink(Post firstPost, Color secondaryTextColor) {
    final url = ShareUtils.topicUrl(
      detail.id,
      postNumber: firstPost.postNumber,
    );

    return Row(
      children: [
        Icon(Icons.link, size: 14, color: secondaryTextColor),
        const SizedBox(width: 6),
        Expanded(
          child: Text(
            url,
            style: TextStyle(fontSize: 11, color: secondaryTextColor),
            overflow: TextOverflow.ellipsis,
          ),
        ),
      ],
    );
  }
}
