import 'package:material_ui/material_ui.dart';

import '../../l10n/s.dart';

/// 可折叠置顶话题分组容器。
///
/// 折叠态展示置顶数量、未读角标与一键已读按钮；
/// 展开态将置顶卡片收纳在轻量的分段圆角卡片组中，降低首屏噪音。
class PinnedTopicsHeader extends StatefulWidget {
  const PinnedTopicsHeader({
    super.key,
    required this.pinnedCount,
    this.unreadCount = 0,
    this.initiallyExpanded = false,
    this.expanded,
    this.onToggle,
    this.onMarkAllRead,
    required this.children,
  });

  final int pinnedCount;
  final int unreadCount;
  final bool initiallyExpanded;
  final bool? expanded;
  final ValueChanged<bool>? onToggle;
  final VoidCallback? onMarkAllRead;
  final List<Widget> children;

  @override
  State<PinnedTopicsHeader> createState() => _PinnedTopicsHeaderState();
}

class _PinnedTopicsHeaderState extends State<PinnedTopicsHeader> {
  late bool _localExpanded;

  bool get _isExpanded => widget.expanded ?? _localExpanded;

  @override
  void initState() {
    super.initState();
    _localExpanded = widget.initiallyExpanded;
  }

  void _handleToggle() {
    final next = !_isExpanded;
    if (widget.expanded == null) {
      setState(() => _localExpanded = next);
    }
    widget.onToggle?.call(next);
  }

  @override
  Widget build(BuildContext context) {
    if (widget.pinnedCount <= 0) return const SizedBox.shrink();

    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final expanded = _isExpanded;

    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Material(
        color: cs.surfaceContainerLow,
        borderRadius: BorderRadius.circular(14),
        clipBehavior: Clip.antiAlias,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            InkWell(
              onTap: _handleToggle,
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 9,
                ),
                child: Row(
                  children: [
                    Icon(
                      Icons.push_pin_rounded,
                      size: 16,
                      color: cs.primary,
                    ),
                    const SizedBox(width: 8),
                    Text(
                      context.l10n.feedSocialUx_pinnedTopics,
                      style: theme.textTheme.labelLarge?.copyWith(
                        fontWeight: FontWeight.w600,
                        color: cs.onSurface,
                      ),
                    ),
                    const SizedBox(width: 6),
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 7,
                        vertical: 1,
                      ),
                      decoration: BoxDecoration(
                        color: cs.surfaceContainerHighest,
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: Text(
                        context.l10n.feedSocialUx_pinnedCount(
                          widget.pinnedCount,
                        ),
                        style: theme.textTheme.labelSmall?.copyWith(
                          color: cs.onSurfaceVariant,
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                    ),
                    if (widget.unreadCount > 0) ...[
                      const SizedBox(width: 6),
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 6,
                          vertical: 1,
                        ),
                        decoration: BoxDecoration(
                          color: cs.primary,
                          borderRadius: BorderRadius.circular(10),
                        ),
                        child: Text(
                          widget.unreadCount > 99
                              ? '99+'
                              : '${widget.unreadCount}',
                          style: theme.textTheme.labelSmall?.copyWith(
                            color: cs.onPrimary,
                            fontWeight: FontWeight.w600,
                            fontSize: 10,
                          ),
                        ),
                      ),
                    ],
                    const Spacer(),
                    if (widget.onMarkAllRead != null && widget.unreadCount > 0)
                      Padding(
                        padding: const EdgeInsets.only(right: 4),
                        child: TextButton(
                          onPressed: widget.onMarkAllRead,
                          style: TextButton.styleFrom(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 8,
                              vertical: 2,
                            ),
                            minimumSize: const Size(0, 28),
                            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                          ),
                          child: Text(
                            context.l10n.feedSocialUx_markPinnedRead,
                            style: theme.textTheme.labelSmall?.copyWith(
                              color: cs.primary,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                      ),
                    Tooltip(
                      message: expanded
                          ? context.l10n.feedSocialUx_collapsePinned
                          : context.l10n.feedSocialUx_expandPinned,
                      child: AnimatedRotation(
                        turns: expanded ? 0.5 : 0.0,
                        duration: const Duration(milliseconds: 220),
                        curve: Curves.easeOutCubic,
                        child: Icon(
                          Icons.keyboard_arrow_down_rounded,
                          size: 20,
                          color: cs.onSurfaceVariant,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
            AnimatedSize(
              duration: const Duration(milliseconds: 240),
              curve: Curves.easeOutCubic,
              alignment: Alignment.topCenter,
              child: expanded
                  ? Padding(
                      padding: const EdgeInsets.fromLTRB(6, 0, 6, 4),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: widget.children,
                      ),
                    )
                  : const SizedBox.shrink(),
            ),
          ],
        ),
      ),
    );
  }
}
