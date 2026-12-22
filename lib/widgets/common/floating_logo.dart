import 'package:material_ui/material_ui.dart';

/// 引导页与登录页复用的浮动品牌 Logo（使用 `nodeseek_logo.png`）。
///
/// 遵循系统 `reduceMotion` / `disableAnimations` 与 `TickerMode`。
class FloatingLogo extends StatefulWidget {
  const FloatingLogo({
    super.key,
    this.size = 120,
    this.glowSize = 100,
    this.floatOffset = 10.0,
  });

  final double size;
  final double glowSize;
  final double floatOffset;

  @override
  State<FloatingLogo> createState() => _FloatingLogoState();
}

class _FloatingLogoState extends State<FloatingLogo>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;
  late Animation<double> _animation;
  bool _motionDisabled = false;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      duration: const Duration(seconds: 4),
      vsync: this,
    );
    _updateAnimation();
  }

  void _updateAnimation() {
    _animation = Tween<double>(
      begin: -widget.floatOffset,
      end: widget.floatOffset,
    ).animate(CurvedAnimation(parent: _controller, curve: Curves.easeInOutSine));
  }

  @override
  void didUpdateWidget(FloatingLogo oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.floatOffset != widget.floatOffset) {
      _updateAnimation();
    }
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
      _controller.value = 0.5;
    } else if (!_controller.isAnimating) {
      _controller.repeat(reverse: true);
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

    return RepaintBoundary(
      child: AnimatedBuilder(
        animation: _animation,
        builder: (context, child) {
          return Transform.translate(
            offset: Offset(0, _animation.value),
            child: child,
          );
        },
        child: Stack(
          alignment: Alignment.center,
          children: [
            Container(
              width: widget.glowSize,
              height: widget.glowSize,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                boxShadow: [
                  BoxShadow(
                    color: theme.colorScheme.primary.withValues(
                      alpha: isDark ? 0.30 : 0.20,
                    ),
                    blurRadius: widget.glowSize * 0.6,
                    spreadRadius: widget.glowSize * 0.2,
                  ),
                ],
              ),
            ),
            SizedBox(
              width: widget.size,
              height: widget.size,
              child: Image.asset(
                'assets/images/nodeseek_logo.png',
                fit: BoxFit.contain,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
