import 'package:app_icons/app_icons.dart';
import 'package:common_ui/common_ui.dart' show InteractionPageRoute;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../l10n/s.dart';
import '../../pages/topic_detail_page/topic_detail_page.dart';
import '../../providers/topic_search_provider.dart';
import '../common/loading_spinner.dart';
import 'search_post_card.dart';

/// 话题内搜索结果视图（支持非空结果增量加载指示与清晰的跳转提示）。
class TopicSearchView extends ConsumerStatefulWidget {
  /// 话题 ID
  final int topicId;

  /// 跳转到指定帖子的回调（用于话题内跳转）
  final void Function(int postNumber)? onJumpToPost;

  const TopicSearchView({super.key, required this.topicId, this.onJumpToPost});

  @override
  ConsumerState<TopicSearchView> createState() => _TopicSearchViewState();
}

class _TopicSearchViewState extends ConsumerState<TopicSearchView> {
  final ScrollController _scrollController = ScrollController();

  @override
  void initState() {
    super.initState();
    _scrollController.addListener(_onScroll);
  }

  @override
  void dispose() {
    _scrollController.dispose();
    super.dispose();
  }

  void _onScroll() {
    if (_scrollController.position.pixels >=
        _scrollController.position.maxScrollExtent - 200) {
      ref.read(topicSearchProvider(widget.topicId).notifier).loadMore();
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final searchState = ref.watch(topicSearchProvider(widget.topicId));

    // 未搜索状态
    if (searchState.query.isEmpty && searchState.results.isEmpty) {
      return Center(
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(Symbols.search_rounded, size: 64, color: cs.outline),
            const SizedBox(height: 16),
            Text(
              context.l10n.search_topicSearchHint,
              style: theme.textTheme.bodyLarge?.copyWith(
                color: cs.onSurfaceVariant,
              ),
            ),
          ],
        ),
      );
    }

    // 加载中（首次搜索）
    if (searchState.isLoading && searchState.results.isEmpty) {
      return const Center(child: LoadingSpinner());
    }

    // 错误状态
    if (searchState.error != null && searchState.results.isEmpty) {
      return Center(
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(Symbols.error_rounded, size: 48, color: cs.error),
            const SizedBox(height: 16),
            Text(context.l10n.search_error, style: theme.textTheme.titleMedium),
            const SizedBox(height: 8),
            Text(
              searchState.error!,
              style: theme.textTheme.bodySmall?.copyWith(
                color: cs.onSurfaceVariant,
              ),
              textAlign: TextAlign.center,
            ),
          ],
        ),
      );
    }

    // 无结果
    if (searchState.results.isEmpty) {
      return Center(
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(Symbols.search_off_rounded, size: 64, color: cs.outline),
            const SizedBox(height: 16),
            Text(
              context.l10n.search_noResults,
              style: theme.textTheme.bodyLarge?.copyWith(
                color: cs.onSurfaceVariant,
              ),
            ),
            const SizedBox(height: 8),
            Text(
              context.l10n.search_tryOtherKeywords,
              style: theme.textTheme.bodySmall?.copyWith(color: cs.outline),
            ),
          ],
        ),
      );
    }

    final isIncrementalLoading =
        searchState.isLoading && searchState.results.isNotEmpty;

    return Column(
      children: [
        // 结果数量 + 增量加载顶部细指示条
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
          child: Row(
            children: [
              Text(
                context.l10n.search_resultCount(
                  searchState.results.length,
                  searchState.hasMore ? '+' : '',
                ),
                style: theme.textTheme.bodySmall?.copyWith(color: cs.outline),
              ),
              const Spacer(),
              if (isIncrementalLoading)
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const LoadingSpinner(size: 14),
                    const SizedBox(width: 6),
                    Text(
                      context.l10n.feedSocialUx_loadingMoreResults,
                      style: theme.textTheme.labelSmall?.copyWith(
                        color: cs.primary,
                      ),
                    ),
                  ],
                ),
            ],
          ),
        ),
        if (isIncrementalLoading) const LinearProgressIndicator(minHeight: 2),
        Expanded(
          child: ListView.builder(
            controller: _scrollController,
            padding: const EdgeInsets.all(16),
            itemCount:
                searchState.results.length + (isIncrementalLoading ? 1 : 0),
            itemBuilder: (context, index) {
              if (index == searchState.results.length) {
                return Padding(
                  padding: const EdgeInsets.all(16),
                  child: Center(
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const LoadingSpinner(size: 18),
                        const SizedBox(width: 10),
                        Text(
                          context.l10n.feedSocialUx_loadingMoreResults,
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: cs.onSurfaceVariant,
                          ),
                        ),
                      ],
                    ),
                  ),
                );
              }

              final post = searchState.results[index];
              return Stack(
                children: [
                  SearchPostCard(
                    post: post,
                    onTap: () {
                      if (widget.onJumpToPost != null) {
                        widget.onJumpToPost!(post.postNumber);
                      } else {
                        final topic = post.topic;
                        if (topic != null) {
                          Navigator.push(
                            context,
                            InteractionPageRoute(
                              builder: (_) => TopicDetailPage(
                                topicId: topic.id,
                                scrollToPostNumber: post.postNumber,
                              ),
                            ),
                          );
                        }
                      }
                    },
                  ),
                  if (widget.onJumpToPost != null && post.postNumber > 0)
                    Positioned(
                      right: 12,
                      bottom: 16,
                      child: IgnorePointer(
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 7,
                            vertical: 2,
                          ),
                          decoration: BoxDecoration(
                            color: cs.primaryContainer.withValues(alpha: 0.72),
                            borderRadius: BorderRadius.circular(10),
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(
                                Symbols.subdirectory_arrow_right_rounded,
                                size: 12,
                                color: cs.onPrimaryContainer,
                              ),
                              const SizedBox(width: 2),
                              Text(
                                '#${post.postNumber} ${context.l10n.feedSocialUx_jumpToPost}',
                                style: theme.textTheme.labelSmall?.copyWith(
                                  fontSize: 10,
                                  color: cs.onPrimaryContainer,
                                  fontWeight: FontWeight.w500,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                ],
              );
            },
          ),
        ),
      ],
    );
  }
}
