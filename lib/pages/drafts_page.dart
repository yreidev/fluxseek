import 'package:app_icons/app_icons.dart';
import 'package:common_ui/common_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:m3e_ui/m3e_ui.dart';
import 'package:material_ui/material_ui.dart';

import '../l10n/s.dart';
import '../models/draft.dart';
import '../navigation/nav_action_bus.dart';
import '../providers/shortcut_provider.dart';
import '../services/draft_controller.dart';
import '../services/toast_service.dart';
import '../utils/dialog_utils.dart';
import '../utils/platform_utils.dart';
import '../widgets/common/emoji_text.dart';
import '../widgets/common/error_view.dart';
import '../widgets/common/relative_time_text.dart';
import '../widgets/common/skeleton.dart';
import '../widgets/layout/master_detail_layout.dart';
import '../widgets/post/reply_sheet.dart';
import 'create_topic_page.dart';
import 'topic_detail_page/topic_detail_page.dart';

/// 草稿列表结果（NodeSeek 仅保存本机持久化草稿）
class DraftListLoadResult {
  final List<Draft> drafts;
  final Set<String> localKeys;
  final bool isLocalOnlyHost;

  const DraftListLoadResult({
    required this.drafts,
    required this.localKeys,
    this.isLocalOnlyHost = true,
  });
}

/// 草稿列表 Provider（纯 NodeSeek 本机草稿读取）
final draftsProvider = FutureProvider.autoDispose<DraftListLoadResult>((
  ref,
) async {
  final localDrafts = await DraftController.listAllLocalDrafts();
  final localKeys = localDrafts.map((d) => d.draftKey).toSet();

  return DraftListLoadResult(
    drafts: localDrafts,
    localKeys: localKeys,
    isLocalOnlyHost: true,
  );
});

/// 草稿箱页面（宽屏支持 Master-Detail 双栏预览 + 本机草稿诚实标注 + `initialDraft` 秒开编辑器）
class DraftsPage extends ConsumerStatefulWidget {
  const DraftsPage({super.key, this.isActive = true});

  /// 是否为当前活跃的 tab（嵌入底栏时用于决定是否响应 NavActionBus）
  final bool isActive;

  @override
  ConsumerState<DraftsPage> createState() => _DraftsPageState();
}

class _DraftsPageState extends ConsumerState<DraftsPage> {
  final ScrollController _scrollController = ScrollController();
  final GlobalKey<M3eRefreshIndicatorState> _refreshKey =
      GlobalKey<M3eRefreshIndicatorState>();
  Draft? _selectedDraft;

  @override
  void initState() {
    super.initState();
    _scrollController.addListener(_publishScrollProgress);
    if (PlatformUtils.isDesktop) {
      desktopRefreshNotifier.addListener(_onDesktopRefresh);
    }
  }

  @override
  void dispose() {
    if (PlatformUtils.isDesktop) {
      desktopRefreshNotifier.removeListener(_onDesktopRefresh);
    }
    _scrollController.dispose();
    super.dispose();
  }

  void _onDesktopRefresh() {
    if (!mounted || !widget.isActive) return;
    _refreshKey.currentState?.show();
  }

  void _publishScrollProgress() {
    if (!_scrollController.hasClients) return;
    final raw = _scrollController.offset;
    final progress = raw < 0 ? 0.0 : raw;
    final current = ref.read(navScrollProgressProvider(NavEntryIds.drafts));
    final atZero = progress == 0 && current != 0;
    final crossed =
        (progress >= navScrollIconThreshold) !=
        (current >= navScrollIconThreshold);
    if (!atZero && !crossed && (progress - current).abs() < 4.0) return;
    ref.read(navScrollProgressProvider(NavEntryIds.drafts).notifier).state =
        progress;
  }

  Future<void> _onRefresh() async {
    ref.invalidate(draftsProvider);
    await ref.read(draftsProvider.future);
  }

  @override
  Widget build(BuildContext context) {
    final draftsAsync = ref.watch(draftsProvider);
    final showSplit = MasterDetailLayout.canShowBothPanesFor(context);

    // 嵌入底栏时响应快捷动作（仅活跃 tab 响应）
    ref.listen(navActionBusProvider, (_, event) {
      if (event == null || event.targetId != NavEntryIds.drafts) return;
      if (!widget.isActive) return;
      switch (event.action) {
        case NavAction.scrollToTop:
          if (_scrollController.hasClients) {
            _scrollController.animateTo(
              0,
              duration: const Duration(milliseconds: 300),
              curve: Curves.easeOut,
            );
          }
        case NavAction.refresh:
          if (_scrollController.hasClients) {
            _scrollController.animateTo(
              0,
              duration: const Duration(milliseconds: 300),
              curve: Curves.easeOut,
            );
          }
          _onRefresh();
          ref.resetNavScrollProgress(NavEntryIds.drafts);
      }
    });

    final master = M3eRefreshIndicator(
      key: _refreshKey,
      onRefresh: _onRefresh,
      child: draftsAsync.when(
        data: (result) => _buildDraftListBody(context, result, showSplit),
        loading: () => const _DraftsListSkeleton(),
        error: (error, stack) => ErrorView(
          error: error,
          stackTrace: stack,
          onRetry: () => ref.invalidate(draftsProvider),
        ),
      ),
    );

    final selected = _selectedDraft;
    final resultData = draftsAsync.value;
    final detailWidget = selected != null
        ? _DraftDetailPane(
            draft: selected,
            isLocalOnly:
                (resultData?.isLocalOnlyHost ?? false) ||
                (resultData?.localKeys.contains(selected.draftKey) ?? false),
            onContinueEdit: () => _openDraftEditor(selected),
            onDelete: () => _onDraftDelete(selected),
          )
        : null;

    return Scaffold(
      appBar: AppBar(title: Text(context.l10n.drafts_title)),
      body: showSplit
          ? MasterDetailLayout(
              master: master,
              detail: detailWidget,
              emptyDetail: const _DraftMasterDetailEmptyState(),
            )
          : master,
    );
  }

  Widget _buildDraftListBody(
    BuildContext context,
    DraftListLoadResult result,
    bool showSplit,
  ) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final bottomPadding = MediaQuery.paddingOf(context).bottom;

    return Column(
      children: [
        if (result.isLocalOnlyHost)
          Container(
            width: double.infinity,
            margin: const EdgeInsets.fromLTRB(12, 10, 12, 2),
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            decoration: ShapeDecoration(
              color: cs.secondaryContainer.withValues(alpha: 0.55),
              shape: RoundedSuperellipseBorder(
                borderRadius: context.shapes.borderRadius(10),
              ),
            ),
            child: Row(
              children: [
                Icon(
                  Symbols.phone_android_rounded,
                  size: 16,
                  color: cs.onSecondaryContainer,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    context.l10n.readerEditorUx_draftLocalOnlyBanner,
                    style: theme.textTheme.labelSmall?.copyWith(
                      color: cs.onSecondaryContainer,
                    ),
                  ),
                ),
              ],
            ),
          ),
        Expanded(
          child: result.drafts.isEmpty
              ? LayoutBuilder(
                  builder: (context, constraints) => SingleChildScrollView(
                    physics: const AlwaysScrollableScrollPhysics(),
                    child: ConstrainedBox(
                      constraints: BoxConstraints(
                        minHeight: constraints.maxHeight,
                      ),
                      child: AppEmptyState(
                        icon: const Icon(Symbols.drafts_rounded),
                        title: context.l10n.drafts_empty,
                      ),
                    ),
                  ),
                )
              : ListView.builder(
                  controller: _scrollController,
                  padding: EdgeInsets.fromLTRB(12, 12, 12, 12 + bottomPadding),
                  itemCount: result.drafts.length,
                  itemBuilder: (context, index) {
                    final draft = result.drafts[index];
                    final isLocal =
                        result.isLocalOnlyHost ||
                        result.localKeys.contains(draft.draftKey);
                    final isSelected =
                        showSplit && _selectedDraft?.draftKey == draft.draftKey;
                    return _DraftCard(
                      draft: draft,
                      isLocalOnly: isLocal,
                      selected: isSelected,
                      onTap: () {
                        if (showSplit) {
                          setState(() => _selectedDraft = draft);
                        } else {
                          _openDraftEditor(draft);
                        }
                      },
                      onDelete: () => _onDraftDelete(draft),
                    );
                  },
                ),
        ),
      ],
    );
  }

  /// 打开对应草稿编辑器（新话题直接传入 `initialDraft` 秒开并同步预填）
  Future<void> _openDraftEditor(Draft draft) async {
    final draftKey = draft.draftKey;

    if (draftKey == Draft.newTopicKey) {
      await Navigator.push(
        context,
        InteractionPageRoute(
          builder: (_) => CreateTopicPage(initialDraft: draft),
        ),
      );
    } else if (draftKey == Draft.newPrivateMessageKey) {
      final recipients = draft.data.recipients;
      if (recipients != null && recipients.isNotEmpty) {
        await showReplySheet(
          context: context,
          targetUsername: recipients.first,
          initialTitle: draft.data.title,
          initialContent: draft.data.reply,
        );
      } else {
        ToastService.showInfo(S.current.drafts_pmIncomplete);
        return;
      }
    } else if (draftKey.startsWith('topic_')) {
      int? topicId;
      int? replyToPostNumber;

      if (draft.isPostReply) {
        final match = RegExp(r'^topic_(\d+)_post_(\d+)$').firstMatch(draftKey);
        if (match != null) {
          topicId = int.tryParse(match.group(1)!);
          replyToPostNumber = int.tryParse(match.group(2)!);
        }
      } else {
        topicId =
            draft.topicId ?? int.tryParse(draftKey.replaceFirst('topic_', ''));
      }

      if (topicId != null) {
        await Navigator.push(
          context,
          InteractionPageRoute(
            builder: (_) => TopicDetailPage(
              topicId: topicId!,
              scrollToPostNumber: replyToPostNumber,
              autoOpenReply: true,
              autoReplyToPostNumber: replyToPostNumber,
            ),
          ),
        );
      } else {
        return;
      }
    } else {
      return;
    }

    if (mounted) {
      ref.invalidate(draftsProvider);
      if (_selectedDraft?.draftKey == draftKey) {
        setState(() => _selectedDraft = null);
      }
    }
  }

  /// 删除本机草稿
  Future<void> _onDraftDelete(Draft draft) async {
    final confirm = await showAppDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (dialogContext) {
        bool isDeleting = false;
        return StatefulBuilder(
          builder: (dialogContext, setState) => AlertDialog(
            title: Text(dialogContext.l10n.drafts_deleteTitle),
            content: Text(dialogContext.l10n.drafts_deleteContent),
            actions: [
              TextButton(
                onPressed: isDeleting
                    ? null
                    : () => Navigator.pop(dialogContext, false),
                child: Text(dialogContext.l10n.common_cancel),
              ),
              FilledButton(
                onPressed: isDeleting
                    ? null
                    : () async {
                        setState(() => isDeleting = true);
                        try {
                          await DraftController.deleteLocalDraft(
                            draft.draftKey,
                          );
                          if (dialogContext.mounted) {
                            Navigator.pop(dialogContext, true);
                          }
                        } catch (e) {
                          if (dialogContext.mounted) {
                            setState(() => isDeleting = false);
                            ToastService.showError(
                              S.current.drafts_deleteFailed(e.toString()),
                            );
                          }
                        }
                      },
                child: isDeleting
                    ? const SizedBox(
                        width: 16,
                        height: 16,
                        child: LoadingSpinner(size: 16),
                      )
                    : Text(dialogContext.l10n.common_delete),
              ),
            ],
          ),
        );
      },
    );

    if (confirm == true && mounted) {
      if (_selectedDraft?.draftKey == draft.draftKey) {
        setState(() => _selectedDraft = null);
      }
      ref.invalidate(draftsProvider);
      ToastService.showSuccess(S.current.drafts_deleted);
    }
  }
}

/// 宽屏双栏空状态占位
class _DraftMasterDetailEmptyState extends StatelessWidget {
  const _DraftMasterDetailEmptyState();

  @override
  Widget build(BuildContext context) {
    return AppEmptyState(
      icon: const Icon(Symbols.drafts_rounded),
      title: context.l10n.readerEditorUx_draftEmptyDetail,
    );
  }
}

/// 宽屏右侧草稿预览面板
class _DraftDetailPane extends StatelessWidget {
  final Draft draft;
  final bool isLocalOnly;
  final VoidCallback onContinueEdit;
  final VoidCallback onDelete;

  const _DraftDetailPane({
    required this.draft,
    required this.isLocalOnly,
    required this.onContinueEdit,
    required this.onDelete,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final content = draft.data.reply ?? '';

    return Padding(
      padding: const EdgeInsets.all(24),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              if (isLocalOnly)
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 8,
                    vertical: 3,
                  ),
                  decoration: ShapeDecoration(
                    color: cs.secondaryContainer,
                    shape: RoundedSuperellipseBorder(
                      borderRadius: context.shapes.borderRadius(8),
                    ),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        Symbols.phone_android_rounded,
                        size: 13,
                        color: cs.onSecondaryContainer,
                      ),
                      const SizedBox(width: 4),
                      Text(
                        context.l10n.readerEditorUx_draftLocalBadge,
                        style: theme.textTheme.labelSmall?.copyWith(
                          color: cs.onSecondaryContainer,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ],
                  ),
                ),
              const SizedBox(width: 8),
              if (draft.updatedAt != null)
                RelativeTimeText(
                  dateTime: draft.updatedAt,
                  style: theme.textTheme.labelSmall?.copyWith(
                    color: cs.onSurfaceVariant,
                  ),
                ),
              const Spacer(),
              OutlinedButton.icon(
                onPressed: onDelete,
                icon: Icon(Symbols.delete_rounded, size: 18, color: cs.error),
                label: Text(
                  context.l10n.common_delete,
                  style: TextStyle(color: cs.error),
                ),
              ),
              const SizedBox(width: 8),
              FilledButton.icon(
                onPressed: onContinueEdit,
                icon: const Icon(Symbols.edit_rounded, size: 18),
                label: Text(context.l10n.common_edit),
              ),
            ],
          ),
          const SizedBox(height: 16),
          EmojiText(
            draft.displayTitle,
            style: theme.textTheme.headlineSmall?.copyWith(
              fontWeight: FontWeight.w700,
            ),
          ),
          const Divider(height: 24),
          Expanded(
            child: SingleChildScrollView(
              child: Text(
                content.isEmpty ? context.l10n.createTopic_noContent : content,
                style: theme.textTheme.bodyLarge?.copyWith(
                  height: 1.6,
                  color: content.isEmpty ? cs.onSurfaceVariant : cs.onSurface,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// 草稿卡片
class _DraftCard extends StatelessWidget {
  final Draft draft;
  final bool isLocalOnly;
  final bool selected;
  final VoidCallback onTap;
  final VoidCallback onDelete;

  const _DraftCard({
    required this.draft,
    required this.isLocalOnly,
    this.selected = false,
    required this.onTap,
    required this.onDelete,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final data = draft.data;
    final cardRadius = context.shapes.borderRadius(10);

    String typeLabel;
    IconData typeIcon;

    if (draft.draftKey == Draft.newTopicKey) {
      typeLabel = context.l10n.drafts_newTopic;
      typeIcon = Symbols.add_circle_rounded;
    } else if (draft.draftKey == Draft.newPrivateMessageKey) {
      typeLabel = context.l10n.drafts_privateMessage;
      typeIcon = Symbols.mail_rounded;
    } else if (draft.draftKey.startsWith('topic_')) {
      if (data.replyToPostNumber != null && data.replyToPostNumber! > 0) {
        typeLabel = context.l10n.drafts_replyToPost(data.replyToPostNumber!);
      } else {
        typeLabel = context.l10n.common_reply;
      }
      typeIcon = Symbols.reply_rounded;
    } else {
      typeLabel = context.l10n.drafts_draft;
      typeIcon = Symbols.drafts_rounded;
    }

    final title = draft.displayTitle;
    final content = data.reply;

    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: DecoratedBox(
        decoration: ShapeDecoration(
          color: selected
              ? cs.surfaceContainerHighest
              : PageBackgroundScope.contentColor(
                  context,
                  theme.cardTheme.color ?? cs.surfaceContainerLow,
                ),
          shape: RoundedSuperellipseBorder(
            borderRadius: cardRadius,
            side: selected
                ? BorderSide(color: cs.primary.withValues(alpha: 0.5))
                : BorderSide.none,
          ),
        ),
        child: Material(
          type: MaterialType.transparency,
          child: InkWell(
            customBorder: RoundedSuperellipseBorder(borderRadius: cardRadius),
            onTap: onTap,
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 8,
                          vertical: 4,
                        ),
                        decoration: ShapeDecoration(
                          color: cs.primaryContainer,
                          shape: RoundedSuperellipseBorder(
                            borderRadius: context.shapes.borderRadius(6),
                          ),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(
                              typeIcon,
                              size: 14,
                              color: cs.onPrimaryContainer,
                            ),
                            const SizedBox(width: 4),
                            Text(
                              typeLabel,
                              style: theme.textTheme.labelSmall?.copyWith(
                                color: cs.onPrimaryContainer,
                                fontWeight: FontWeight.w500,
                              ),
                            ),
                          ],
                        ),
                      ),
                      if (isLocalOnly) ...[
                        const SizedBox(width: 6),
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 6,
                            vertical: 3,
                          ),
                          decoration: ShapeDecoration(
                            color: cs.surfaceContainerHighest,
                            shape: RoundedSuperellipseBorder(
                              borderRadius: context.shapes.borderRadius(6),
                            ),
                          ),
                          child: Text(
                            context.l10n.readerEditorUx_draftLocalBadge,
                            style: theme.textTheme.labelSmall?.copyWith(
                              fontSize: 10.5,
                              color: cs.onSurfaceVariant,
                            ),
                          ),
                        ),
                      ],
                      const SizedBox(width: 8),
                      if (draft.updatedAt != null)
                        RelativeTimeText(
                          dateTime: draft.updatedAt,
                          style: theme.textTheme.labelSmall?.copyWith(
                            color: cs.onSurfaceVariant,
                          ),
                        ),
                      const Spacer(),
                      IconButton(
                        icon: Icon(
                          Symbols.delete_rounded,
                          size: 20,
                          color: cs.error,
                        ),
                        onPressed: onDelete,
                        visualDensity: VisualDensity.compact,
                        tooltip: context.l10n.drafts_deleteDraft,
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  EmojiText(
                    title,
                    style: theme.textTheme.titleMedium?.copyWith(
                      fontWeight: FontWeight.w500,
                    ),
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                  ),
                  if (content != null && content.isNotEmpty) ...[
                    const SizedBox(height: 8),
                    Text(
                      content,
                      style: theme.textTheme.bodyMedium?.copyWith(
                        color: cs.onSurfaceVariant,
                      ),
                      maxLines: 3,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// 草稿列表骨架屏
class _DraftsListSkeleton extends StatelessWidget {
  const _DraftsListSkeleton();

  @override
  Widget build(BuildContext context) {
    return Skeleton(
      child: ListView.builder(
        padding: const EdgeInsets.all(12),
        itemCount: 5,
        itemBuilder: (context, index) => const _DraftCardSkeleton(),
      ),
    );
  }
}

/// 单个草稿卡片骨架屏
class _DraftCardSkeleton extends StatelessWidget {
  const _DraftCardSkeleton();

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
        padding: EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                SkeletonBox(width: 60, height: 22, borderRadius: 6),
                SizedBox(width: 8),
                SkeletonBox(width: 50, height: 14),
                Spacer(),
                SkeletonBox(width: 24, height: 24, borderRadius: 12),
              ],
            ),
            SizedBox(height: 12),
            SkeletonBox(width: double.infinity, height: 18),
            SizedBox(height: 8),
            SkeletonBox(width: double.infinity, height: 14),
            SizedBox(height: 4),
            SkeletonBox(width: 200, height: 14),
          ],
        ),
      ),
    );
  }
}
