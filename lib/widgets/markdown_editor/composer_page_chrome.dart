import 'package:app_icons/app_icons.dart';
import 'package:material_ui/material_ui.dart';

import '../../l10n/s.dart';

/// 编辑器顶栏胶囊（滚动后浮起并显式描边）
class ComposerBarCapsule extends StatelessWidget {
  final Widget child;
  final bool elevated;
  final EdgeInsetsGeometry padding;

  const ComposerBarCapsule({
    super.key,
    required this.child,
    this.elevated = false,
    this.padding = const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
  });

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return AnimatedContainer(
      duration: const Duration(milliseconds: 180),
      curve: Curves.easeOutCubic,
      padding: padding,
      decoration: BoxDecoration(
        color: elevated
            ? cs.surfaceContainerHigh
            : cs.surfaceContainerLow.withValues(alpha: 0.92),
        borderRadius: BorderRadius.circular(24),
        border: Border.all(
          color: cs.outlineVariant.withValues(alpha: elevated ? 0.7 : 0.35),
          width: 0.75,
        ),
        boxShadow: elevated
            ? [
                BoxShadow(
                  color: Colors.black.withValues(alpha: 0.08),
                  blurRadius: 10,
                  offset: const Offset(0, 2),
                ),
              ]
            : null,
      ),
      child: child,
    );
  }
}

/// 编辑器顶栏：支持随滚动淡入底色与底部分隔线
class ComposerAutoHideAppBar extends StatelessWidget
    implements PreferredSizeWidget {
  final Widget? leading;
  final Widget title;
  final List<Widget> actions;
  final bool scrolled;
  final double height;

  const ComposerAutoHideAppBar({
    super.key,
    this.leading,
    required this.title,
    this.actions = const [],
    this.scrolled = false,
    this.height = kToolbarHeight,
  });

  @override
  Size get preferredSize => Size.fromHeight(height);

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return AnimatedContainer(
      duration: const Duration(milliseconds: 180),
      curve: Curves.easeOut,
      decoration: BoxDecoration(
        color: scrolled
            ? cs.surface.withValues(alpha: 0.96)
            : cs.surface.withValues(alpha: 0.0),
        border: Border(
          bottom: BorderSide(
            color: cs.outlineVariant.withValues(alpha: scrolled ? 0.4 : 0.0),
            width: 0.5,
          ),
        ),
      ),
      child: AppBar(
        toolbarHeight: height,
        backgroundColor: Colors.transparent,
        surfaceTintColor: Colors.transparent,
        scrolledUnderElevation: 0,
        elevation: 0,
        leading: leading,
        titleSpacing: 8,
        title: title,
        actions: actions,
      ),
    );
  }
}

/// 非阻塞式草稿恢复横幅（替代打开编辑器时的阻塞式 AlertDialog）
class ComposerDraftRestoreBanner extends StatelessWidget {
  final String? previewText;
  final bool isLocalOnly;
  final VoidCallback onRestore;
  final VoidCallback onDiscard;

  const ComposerDraftRestoreBanner({
    super.key,
    this.previewText,
    this.isLocalOnly = true,
    required this.onRestore,
    required this.onDiscard,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final l10n = context.l10n;
    final snippet = previewText?.trim() ?? '';

    return Container(
      margin: const EdgeInsets.fromLTRB(16, 8, 16, 4),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: cs.secondaryContainer.withValues(alpha: 0.72),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(
          color: cs.outlineVariant.withValues(alpha: 0.45),
          width: 0.75,
        ),
      ),
      child: Row(
        children: [
          Icon(
            isLocalOnly ? Symbols.phone_android_rounded : Symbols.restore_rounded,
            size: 18,
            color: cs.onSecondaryContainer,
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  l10n.readerEditorUx_draftRestoreBannerTitle,
                  style: theme.textTheme.labelMedium?.copyWith(
                    color: cs.onSecondaryContainer,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                if (snippet.isNotEmpty)
                  Text(
                    snippet,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: cs.onSecondaryContainer.withValues(alpha: 0.8),
                    ),
                  ),
              ],
            ),
          ),
          TextButton(
            onPressed: onDiscard,
            style: TextButton.styleFrom(
              visualDensity: VisualDensity.compact,
              foregroundColor: cs.onSecondaryContainer,
            ),
            child: Text(l10n.common_discard),
          ),
          const SizedBox(width: 4),
          FilledButton.tonal(
            onPressed: onRestore,
            style: FilledButton.styleFrom(
              visualDensity: VisualDensity.compact,
              padding: const EdgeInsets.symmetric(horizontal: 12),
            ),
            child: Text(l10n.common_restore),
          ),
        ],
      ),
    );
  }
}

/// 响应式发帖页元数据网格：宽屏将分类与标签紧凑内联，窄屏横向滚动节省竖向空间。
class ComposerPageGrid extends StatelessWidget {
  final Widget categorySlot;
  final Widget? tagsSlot;
  final bool isWide;

  const ComposerPageGrid({
    super.key,
    required this.categorySlot,
    this.tagsSlot,
    required this.isWide,
  });

  @override
  Widget build(BuildContext context) {
    if (isWide) {
      return Row(
        children: [
          categorySlot,
          if (tagsSlot != null) ...[
            const SizedBox(width: 10),
            Expanded(child: tagsSlot!),
          ],
        ],
      );
    }
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          categorySlot,
          if (tagsSlot != null) ...[
            const SizedBox(width: 8),
            tagsSlot!,
          ],
        ],
      ),
    );
  }
}
