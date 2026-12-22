import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

/// 引导页与登录页复用的极光氛围背景。
///
/// 遵循系统 `reduceMotion` / `disableAnimations` 与 `TickerMode`。
class AmbientBackground extends StatefulWidget {
  const AmbientBackground({super.key});

  @override
  State<AmbientBackground> createState() => _AmbientBackgroundState();
}

class _AmbientBackgroundState extends State<AmbientBackground>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;
  bool _motionDisabled = false;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: const Duration(seconds: 20),
    );
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final disabled =
        MediaQuery.disableAnimationsOf(context) ||
        MediaQuery.reduceMotionOf(context);
    if (disabled == _motionDisabled && _controller.isAnimating == !disabled) {
      return;
    }
    _motionDisabled = disabled;
    if (disabled) {
      _controller.stop();
      _controller.value = 0.0;
    } else if (!_controller.isAnimating) {
      _controller.repeat();
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final primary = theme.colorScheme.primary;
    final secondary = theme.colorScheme.secondary;
    final surface = theme.colorScheme.surface;

    return Container(
      color: surface,
      child: Stack(
        children: [
          Positioned(
            top: -100,
            left: -100,
            child: _AnimatedBlob(
              color: primary.withValues(alpha: isDark ? 0.16 : 0.09),
              size: 400,
              controller: _controller,
              offset: 0,
            ),
          ),
          Positioned(
            bottom: -100,
            right: -100,
            child: _AnimatedBlob(
              color: secondary.withValues(alpha: isDark ? 0.16 : 0.09),
              size: 350,
              controller: _controller,
              offset: math.pi,
            ),
          ),
          if (isDark)
            Positioned.fill(
              child: ColoredBox(color: Colors.black.withValues(alpha: 0.2)),
            ),
        ],
      ),
    );
  }
}

class _AnimatedBlob extends StatelessWidget {
  final Color color;
  final double size;
  final AnimationController controller;
  final double offset;

  const _AnimatedBlob({
    required this.color,
    required this.size,
    required this.controller,
    required this.offset,
  });

  @override
  Widget build(BuildContext context) {
    return RepaintBoundary(
      child: AnimatedBuilder(
        animation: controller,
        builder: (context, child) {
          final angle = controller.value * 2 * math.pi + offset;
          final x = 30 * math.cos(angle);
          final y = 30 * math.sin(angle);
          return Transform.translate(offset: Offset(x, y), child: child);
        },
        child: Container(
          width: size,
          height: size,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            color: color,
            boxShadow: [
              BoxShadow(color: color, blurRadius: 100, spreadRadius: 50),
            ],
          ),
        ),
      ),
    );
  }
}

/// 极光背景上的半透明图标按钮（引导页、登录页复用）。
class AmbientIconButton extends StatelessWidget {
  const AmbientIconButton({
    super.key,
    required this.icon,
    required this.onPressed,
    this.tooltip,
  });

  final Widget icon;
  final VoidCallback? onPressed;
  final String? tooltip;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return IconButton(
      icon: icon,
      tooltip: tooltip,
      style: IconButton.styleFrom(
        backgroundColor: scheme.surface.withValues(alpha: 0.36),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      ),
      onPressed: onPressed,
    );
  }
}
