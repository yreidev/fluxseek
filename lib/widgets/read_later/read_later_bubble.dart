import 'package:app_icons/app_icons.dart';
import 'package:common_ui/common_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../l10n/s.dart';
import '../../providers/preferences_provider.dart';
import '../../providers/read_later_provider.dart';
import '../../theme/theme_style.dart';
import '../floating_widget_mixin.dart';
import 'read_later_sheet.dart';

/// 稍后阅读浮窗气泡（当 `readLaterInFeed` 开启时自动隐藏，由首页顶部卡片接管）。
class ReadLaterBubble extends ConsumerStatefulWidget {
  const ReadLaterBubble({super.key});

  @override
  ConsumerState<ReadLaterBubble> createState() => _ReadLaterBubbleState();
}

class _ReadLaterBubbleState extends ConsumerState<ReadLaterBubble>
    with TickerProviderStateMixin, FloatingWidgetMixin {
  static const double _bubbleSize = 48.0;

  bool _isSheetOpen = false;

  @override
  double get floatingOverlap => 0;

  @override
  double get floatingBottomMargin => 80.0;

  @override
  double get initialRelativeY => 0.7;

  @override
  void initState() {
    super.initState();
    initFloating();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    updateFloatingDependencies();
  }

  @override
  void dispose() {
    disposeFloating();
    super.dispose();
  }

  Future<void> _handleTap() async {
    setState(() => _isSheetOpen = true);
    await ReadLaterSheet.show();
    if (mounted) {
      setState(() => _isSheetOpen = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    if (ref.watch(preferencesProvider.select((p) => p.readLaterInFeed))) {
      return const SizedBox.shrink();
    }
    final appReady = ref.watch(appReadyProvider);
    final count = ref.watch(readLaterProvider.select((items) => items.length));

    // 应用未就绪或列表为空时不显示
    if (!appReady || count == 0) {
      return const SizedBox.shrink();
    }

    final pos = floatingPosition();
    final visible = floatingIsInitialized && !_isSheetOpen;
    final reducedMotion =
        MediaQuery.disableAnimationsOf(context) ||
        MediaQuery.reduceMotionOf(context);
    final duration = reducedMotion
        ? Duration.zero
        : const Duration(milliseconds: 180);
    final colors = Theme.of(context).colorScheme;
    final radius = context.shapes.radius(_bubbleSize / 2);
    final shape = RoundedRectangleBorder(
      borderRadius: BorderRadius.horizontal(
        left: floatingIsAdsorbed && !floatingIsRight ? Radius.zero : radius,
        right: floatingIsAdsorbed && floatingIsRight ? Radius.zero : radius,
      ),
    );

    return Positioned(
      left: pos.left,
      top: pos.top,
      right: pos.right,
      child: Material(
        type: MaterialType.transparency,
        child: IgnorePointer(
          ignoring: !visible,
          child: AnimatedScale(
            scale: visible ? 1 : 0,
            duration: duration,
            curve: Curves.easeOutCubic,
            child: AnimatedOpacity(
              opacity: visible ? 1 : 0,
              duration: duration,
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onPanStart: onFloatingPanStart,
                onPanUpdate: onFloatingPanUpdate,
                onPanEnd: onFloatingPanEnd,
                onTap: _handleTap,
                child: Semantics(
                  button: true,
                  label: context.l10n.readLater_title,
                  value: '$count',
                  excludeSemantics: true,
                  child: SizedBox.square(
                    dimension: _bubbleSize,
                    child: Stack(
                      clipBehavior: Clip.none,
                      children: [
                        Positioned.fill(
                          child: Material(
                            shape: shape,
                            color: colors.inverseSurface,
                            elevation: context.themeStyle.shadows ? 3 : 0,
                            shadowColor: colors.shadow,
                            child: Center(
                              child: Icon(
                                Symbols.book_ribbon_rounded,
                                size: 24,
                                color: colors.onInverseSurface,
                              ),
                            ),
                          ),
                        ),
                        Positioned(
                          left: floatingIsRight ? -3 : null,
                          right: floatingIsRight ? null : -3,
                          top: -4,
                          child: MediaQuery.withClampedTextScaling(
                            maxScaleFactor: 1.2,
                            child: Badge(
                              backgroundColor: colors.primaryContainer,
                              textColor: colors.onPrimaryContainer,
                              largeSize: 19,
                              label: Text('$count'),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
