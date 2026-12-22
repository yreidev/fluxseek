part of '../post_footer_section.dart';

extension _PostFooterMenuActions on _PostFooterSectionState {
  Future<void> _sharePost() async {
    final url = ShareUtils.topicUrl(
      widget.topicId,
      postNumber: widget.post.postNumber,
    );
    await SharePlus.instance.share(ShareParams(text: url));
  }

  void _showDeleteConfirmDialog(BuildContext context, ThemeData theme) {
    showAppDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(context.l10n.post_deleteReplyTitle),
        content: Text(context.l10n.post_deleteReplyConfirm),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: Text(context.l10n.common_cancel),
          ),
          FilledButton(
            onPressed: () {
              Navigator.pop(ctx);
              _deletePost();
            },
            style: FilledButton.styleFrom(
              backgroundColor: theme.colorScheme.error,
            ),
            child: Text(context.l10n.common_delete),
          ),
        ],
      ),
    );
  }

  void _showMoreMenu(BuildContext context, ThemeData theme) {
    final isGuest = ref.read(currentUserProvider).value == null;

    showAppBottomSheet(
      context: context,
      backgroundColor: Colors.transparent,
      isScrollControlled: true,
      builder: (ctx) {
        final green = ctx.appColors.green;
        final accent = ctx.emphasis.accent;
        return AppSheetScaffold(
          showCloseButton: false,
          maxHeightFactor: 0.7,
          contentPadding: EdgeInsets.zero,
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (widget.onShowPostDetail != null)
                  ListTile(
                    leading: Icon(
                      widget.postDetailLabel != null
                          ? Symbols.open_in_new_rounded
                          : Symbols.article_rounded,
                      color: theme.colorScheme.onSurface,
                    ),
                    title: Text(
                      widget.postDetailLabel ?? context.l10n.post_detail,
                    ),
                    onTap: () {
                      Navigator.pop(ctx);
                      widget.onShowPostDetail!();
                    },
                  ),
                if (widget.onReply != null)
                  ListTile(
                    leading: Icon(
                      Symbols.reply_rounded,
                      color: theme.colorScheme.onSurface,
                    ),
                    title: Text(context.l10n.common_reply),
                    onTap: () {
                      Navigator.pop(ctx);
                      widget.onReply!();
                    },
                  ),
                if (widget.post.canEdit && widget.onEdit != null)
                  ListTile(
                    leading: Icon(Symbols.edit_rounded, color: accent),
                    title: Text(
                      context.l10n.common_edit,
                      style: TextStyle(color: accent),
                    ),
                    onTap: () {
                      Navigator.pop(ctx);
                      widget.onEdit!();
                    },
                  ),
                ListTile(
                  leading: Icon(
                    Symbols.share_rounded,
                    color: theme.colorScheme.onSurface,
                  ),
                  title: Text(context.l10n.common_shareLink),
                  onTap: () {
                    Navigator.pop(ctx);
                    _sharePost();
                  },
                ),
                if (widget.onShareAsImage != null)
                  ListTile(
                    leading: Icon(
                      Symbols.image_rounded,
                      color: theme.colorScheme.onSurface,
                    ),
                    title: Text(context.l10n.post_generateShareImage),
                    onTap: () {
                      Navigator.pop(ctx);
                      widget.onShareAsImage!();
                    },
                  ),
                if (!isGuest &&
                    (widget.post.canAcceptAnswer ||
                        widget.post.canUnacceptAnswer))
                  ListTile(
                    leading: Icon(
                      _isAcceptedAnswer
                          ? Symbols.check_box_rounded
                          : Symbols.check_box_outline_blank_rounded,
                      fill: _isAcceptedAnswer ? 1 : 0,
                      color: _isAcceptedAnswer
                          ? green
                          : theme.colorScheme.onSurface,
                    ),
                    title: Text(
                      _isAcceptedAnswer
                          ? context.l10n.post_unacceptSolution
                          : context.l10n.post_acceptSolution,
                      style: TextStyle(
                        color: _isAcceptedAnswer
                            ? green
                            : theme.colorScheme.onSurface,
                      ),
                    ),
                    onTap: _isTogglingAnswer
                        ? null
                        : () {
                            Navigator.pop(ctx);
                            _toggleSolution();
                          },
                  ),
                if (!isGuest)
                  ListTile(
                    leading: Icon(
                      Symbols.bookmark_rounded,
                      fill: _isBookmarked ? 1 : 0,
                      color: _isBookmarked
                          ? accent
                          : theme.colorScheme.onSurface,
                    ),
                    title: Text(
                      _isBookmarked
                          ? context.l10n.bookmark_editBookmark
                          : context.l10n.common_addBookmark,
                    ),
                    onTap: () {
                      Navigator.pop(ctx);
                      if (_isBookmarked) {
                        _editBookmark();
                      } else {
                        _addBookmark();
                      }
                    },
                  ),
                if (!isGuest && widget.post.canRecover)
                  ListTile(
                    leading: Icon(Symbols.restore_rounded, color: accent),
                    title: Text(
                      context.l10n.common_restore,
                      style: TextStyle(color: accent),
                    ),
                    onTap: _isDeleting
                        ? null
                        : () {
                            Navigator.pop(ctx);
                            _recoverPost();
                          },
                  ),
                if (!isGuest && widget.post.canDelete && !widget.post.isDeleted)
                  ListTile(
                    leading: Icon(
                      Symbols.delete_rounded,
                      color: theme.colorScheme.error,
                    ),
                    title: Text(
                      context.l10n.common_delete,
                      style: TextStyle(color: theme.colorScheme.error),
                    ),
                    onTap: _isDeleting
                        ? null
                        : () {
                            Navigator.pop(ctx);
                            _showDeleteConfirmDialog(context, theme);
                          },
                  ),
                const SizedBox(height: 8),
                ListTile(
                  title: Text(
                    context.l10n.common_cancel,
                    textAlign: TextAlign.center,
                    style: TextStyle(color: theme.colorScheme.onSurfaceVariant),
                  ),
                  onTap: () => Navigator.pop(ctx),
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}
