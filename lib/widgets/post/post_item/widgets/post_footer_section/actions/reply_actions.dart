part of '../post_footer_section.dart';

extension _PostFooterReplyActions on _PostFooterSectionState {
  void _toggleReplies() {
    if (widget.post.postNumber == 1) {
      widget.onJumpToPost?.call(2);
    }
  }
}
