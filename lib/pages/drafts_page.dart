import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../l10n/s.dart';
import '../models/draft.dart';
import '../navigation/nav_action_bus.dart';
import '../providers/nodeseek_providers.dart';
import '../services/draft_controller.dart';
import '../services/nodeseek/node_seek_client.dart';
import '../services/nodeseek/node_seek_service.dart';
import '../services/toast_service.dart';
import '../utils/dialog_utils.dart';
import '../widgets/common/error_view.dart';
import '../widgets/common/relative_time_text.dart';
import '../widgets/common/skeleton.dart';
import '../widgets/desktop_refresh_indicator.dart';
import '../widgets/layout/master_detail_layout.dart';
import '../widgets/post/reply_sheet.dart';
import 'create_topic_page.dart';
import 'topic_detail_page/topic_detail_page.dart';

/// 草稿列表结果（融合本机持久化草稿与远端草稿，诚实标明站点模式）
class DraftListLoadResult {
  final List<Draft> drafts;
  final Set<String> localKeys;
  final bool isLocalOnlyHost;

  const DraftListLoadResult({
    required this.drafts,
    required this.localKeys,
    required this.isLocalOnlyHost,
  });
}

/// 草稿列表 Provider
///
/// NodeSeek 官方站无服务端草稿 API：直接读取本机草稿。
/// 非官方 Discourse 兼容站：融合本地与远端，仅在 `local.isEmpty` 时抛出远端异常。
final draftsProvider = FutureProvider.autoDispose<DraftListLoadResult>((
  ref,
) async {
  final service = ref.watch(nodeSeekClientProvider);
  final localDrafts = await DraftController.listAllLocalDrafts();
  final localKeys = localDrafts.map((d) => d.draftKey).toSet();

  if (NodeSeekService.isOfficialHost || !service.supportsRemoteDrafts) {
    return DraftListLoadResult(
      drafts: localDrafts,
      localKeys: localKeys,
      isLocalOnlyHost: true,
    );
  }

  try {
    final response = await service.getDrafts();
    final merged = <String, Draft>{
      for (final d in response.drafts) d.draftKey: d,
    };
    for (final local in localDrafts) {
      final remote = merged[local.draftKey];
      if (remote == null) {
        merged[local.draftKey] = local;
      } else {
        final lt = local.updatedAt;
        final rt = remote.updatedAt;
        if (lt != null && (rt == null || !rt.isAfter(lt))) {
          merged[local.draftKey] = local;
        }
      }
    }
    final list = merged.values.toList()
      ..sort((a, b) {
        final at = a.updatedAt ?? DateTime.fromMillisecondsSinceEpoch(0);
        final bt = b.updatedAt ?? DateTime.fromMillisecondsSinceEpoch(0);
        return bt.compareTo(at);
      });
    return DraftListLoadResult(
      drafts: list,
      localKeys: localKeys,
      isLocalOnlyHost: false,
    );
  } on DraftLocalOnlyException {
    return DraftListLoadResult(
      drafts: localDrafts,
      localKeys: localKeys,
      isLocalOnlyHost: true,
    );
  } catch (_) {
    if (localDrafts.isEmpty) rethrow;
    return DraftListLoadResult(
      drafts: localDrafts,
      localKeys: localKeys,
      isLocalOnlyHost: false,
    );
  }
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
  Draft? _selectedDraft;

  @override
  void initState() {
    super.initState();
    _scrollController.addListener(_publishScrollProgress);
  }

  @override
  void dispose() {
    _scrollController.dispose();
    super.dispose();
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

    final master = DesktopRefreshIndicator(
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

    return Column(
      children: [
        if (result.isLocalOnlyHost)
          Container(
            width: double.infinity,
            margin: const EdgeInsets.fromLTRB(12, 10, 12, 2),
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            decoration: BoxDecoration(
              color: cs.secondaryContainer.withValues(alpha: 0.55),
              borderRadius: BorderRadius.circular(10),
            ),
            child: Row(
              children: [
                Icon(
                  Icons.phone_android_outlined,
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
              ? Center(
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      const Icon(
                        Icons.drafts_outlined,
                        size: 64,
                        color: Colors.grey,
                      ),
                      const SizedBox(height: 16),
                      Text(
                        context.l10n.drafts_empty,
                        style: const TextStyle(color: Colors.grey),
                      ),
                    ],
                  ),
                )
              : ListView.builder(
                  controller: _scrollController,
                  padding: const EdgeInsets.all(12),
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
        MaterialPageRoute(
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
          MaterialPageRoute(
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

  /// 删除草稿（先删本地存储；非官方站点同步删远端）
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
                          if (!NodeSeekService.isOfficialHost) {
                            try {
                              await NodeSeekClient().deleteDraft(
                                draft.draftKey,
                                sequence: draft.sequence,
                              );
                            } on DraftLocalOnlyException {
                              // 忽略官方站无远端草稿
                            }
                          }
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
                        child: CircularProgressIndicator(strokeWidth: 2),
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

/// 宽屏双栏空状态占位（匹配 MasterDetailEmptyState 视觉风格）
class _DraftMasterDetailEmptyState extends StatelessWidget {
  const _DraftMasterDetailEmptyState();

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Center(
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Icon(
            Icons.drafts_outlined,
            size: 64,
            color: theme.colorScheme.outlineVariant,
          ),
          const SizedBox(height: 16),
          Text(
            context.l10n.readerEditorUx_draftEmptyDetail,
            style: theme.textTheme.bodyLarge?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
        ],
      ),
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
                  decoration: BoxDecoration(
                    color: cs.secondaryContainer,
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        Icons.phone_android_outlined,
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
                icon: Icon(Icons.delete_outline, size: 18, color: cs.error),
                label: Text(
                  context.l10n.common_delete,
                  style: TextStyle(color: cs.error),
                ),
              ),
              const SizedBox(width: 8),
              FilledButton.icon(
                onPressed: onContinueEdit,
                icon: const Icon(Icons.edit_outlined, size: 18),
                label: Text(context.l10n.common_edit),
              ),
            ],
          ),
          const SizedBox(height: 16),
          Text(
            draft.displayTitle,
            style: theme.textTheme.headlineSmall?.copyWith(
              fontWeight: FontWeight.w800,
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

    String typeLabel;
    IconData typeIcon;

    if (draft.draftKey == Draft.newTopicKey) {
      typeLabel = context.l10n.drafts_newTopic;
      typeIcon = Icons.add_circle_outline;
    } else if (draft.draftKey == Draft.newPrivateMessageKey) {
      typeLabel = context.l10n.drafts_privateMessage;
      typeIcon = Icons.mail_outline;
    } else if (draft.draftKey.startsWith('topic_')) {
      if (data.replyToPostNumber != null && data.replyToPostNumber! > 0) {
        typeLabel = context.l10n.drafts_replyToPost(data.replyToPostNumber!);
      } else {
        typeLabel = context.l10n.common_reply;
      }
      typeIcon = Icons.reply_outlined;
    } else {
      typeLabel = context.l10n.drafts_draft;
      typeIcon = Icons.drafts_outlined;
    }

    final title = draft.displayTitle;
    final content = data.reply;

    return Card(
      margin: const EdgeInsets.only(bottom: 8),
      clipBehavior: Clip.antiAlias,
      color: selected ? cs.secondaryContainer.withValues(alpha: 0.45) : null,
      shape: selected
          ? RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(12),
              side: BorderSide(color: cs.primary.withValues(alpha: 0.5)),
            )
          : null,
      child: InkWell(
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
                    decoration: BoxDecoration(
                      color: cs.primaryContainer,
                      borderRadius: BorderRadius.circular(6),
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
                            fontWeight: FontWeight.w600,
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
                      decoration: BoxDecoration(
                        color: cs.surfaceContainerHighest,
                        borderRadius: BorderRadius.circular(6),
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
                      Icons.delete_outline,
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
              Text(
                title,
                style: theme.textTheme.titleMedium?.copyWith(
                  fontWeight: FontWeight.w600,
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
      margin: const EdgeInsets.only(bottom: 8),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                SkeletonBox(width: 60, height: 22, borderRadius: 6),
                const SizedBox(width: 8),
                SkeletonBox(width: 50, height: 14),
                const Spacer(),
                SkeletonBox(width: 24, height: 24, borderRadius: 12),
              ],
            ),
            const SizedBox(height: 12),
            SkeletonBox(width: double.infinity, height: 18),
            const SizedBox(height: 8),
            SkeletonBox(width: double.infinity, height: 14),
            const SizedBox(height: 4),
            SkeletonBox(width: 200, height: 14),
          ],
        ),
      ),
    );
  }
}
