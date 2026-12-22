import 'dart:math';
import 'package:material_ui/material_ui.dart';

/// 粒子数据
class SpoilerParticle {
  double x, y, vx, vy;
  double life, maxLife;
  int alphaType; // 0=0.3, 1=0.6, 2=1.0
  Rect? boundingRect; // 所属区域（用于多行 spoiler）

  SpoilerParticle({
    required this.x,
    required this.y,
    required this.vx,
    required this.vy,
    required this.life,
    required this.maxLife,
    required this.alphaType,
    this.boundingRect,
  });
}

/// Spoiler 粒子系统（管理粒子生成、更新和绘制）
class SpoilerParticleSystem {
  /// 粒子数量下限与上限（按面积缩放并封顶，避免 2000 粒子掉帧）
  static const int minParticles = 32;
  static const int maxParticles = 300;
  static const double _pixelsPerParticle = 80.0;

  final List<SpoilerParticle> particles = [];
  final Random _random = Random();
  int _maxParticles = minParticles;
  List<Rect> _rects = [];
  double _totalArea = 0;

  int get maxParticleCount => _maxParticles;

  static int _budgetForArea(double totalArea) {
    if (totalArea <= 0) return minParticles;
    return (totalArea / _pixelsPerParticle)
        .clamp(minParticles, maxParticles)
        .toInt();
  }

  /// 根据区域初始化粒子
  void initForRects(List<Rect> rects) {
    _rects = rects;
    if (rects.isEmpty) {
      _totalArea = 0;
      particles.clear();
      return;
    }

    double totalArea = 0;
    for (final rect in rects) {
      totalArea += rect.width * rect.height;
    }
    _totalArea = totalArea;
    _maxParticles = _budgetForArea(totalArea);

    // 初始填充粒子
    particles.clear();
    for (int i = 0; i < _maxParticles; i++) {
      _spawnParticle();
    }
  }

  /// 更新区域位置，复用已有粒子（避免布局变化时粒子闪烁重建）
  void updateRects(List<Rect> newRects) {
    if (newRects.isEmpty) {
      clear();
      return;
    }

    final oldRects = _rects;
    _rects = newRects;

    double totalArea = 0;
    for (final rect in newRects) {
      totalArea += rect.width * rect.height;
    }
    _totalArea = totalArea;
    _maxParticles = _budgetForArea(totalArea);

    // 建立旧区域索引到新区域的映射（按顺序一一对应）
    // 并将已有粒子的 boundingRect 迁移到新区域
    for (final p in particles) {
      final oldIdx = p.boundingRect == null
          ? -1
          : oldRects.indexOf(p.boundingRect!);
      if (oldIdx >= 0 && oldIdx < newRects.length) {
        final oldRect = oldRects[oldIdx];
        final newRect = newRects[oldIdx];
        final relX = oldRect.width > 0
            ? (p.x - oldRect.left) / oldRect.width
            : 0.5;
        final relY = oldRect.height > 0
            ? (p.y - oldRect.top) / oldRect.height
            : 0.5;
        p.x = newRect.left + relX * newRect.width;
        p.y = newRect.top + relY * newRect.height;
        p.boundingRect = newRect;
      } else {
        p.life = 0;
      }
    }

    particles.removeWhere((p) => p.life <= 0);

    while (particles.length < _maxParticles) {
      _spawnParticle();
    }
    if (particles.length > _maxParticles) {
      particles.removeRange(_maxParticles, particles.length);
    }
  }

  /// 根据尺寸初始化粒子（用于块级 spoiler）
  void initForSize(Size size) {
    initForRects([Rect.fromLTWH(0, 0, size.width, size.height)]);
  }

  Rect _pickRectByArea() {
    if (_rects.length == 1) return _rects.first;
    double r = _random.nextDouble() * _totalArea;
    for (final rect in _rects) {
      r -= rect.width * rect.height;
      if (r <= 0) return rect;
    }
    return _rects.last;
  }

  void _respawnParticle(SpoilerParticle p) {
    final selectedRect = _pickRectByArea();
    final angle = _random.nextDouble() * 2 * pi;
    final velocity = 4 + _random.nextDouble() * 6;
    p.x = selectedRect.left + _random.nextDouble() * selectedRect.width;
    p.y = selectedRect.top + _random.nextDouble() * selectedRect.height;
    p.vx = cos(angle) * velocity;
    p.vy = sin(angle) * velocity;
    p.life = 1.0;
    p.maxLife = 1.0 + _random.nextDouble() * 2.0;
    p.alphaType = _random.nextInt(3);
    p.boundingRect = selectedRect;
  }

  /// 生成一个新粒子
  void _spawnParticle() {
    if (_rects.isEmpty) return;

    final selectedRect = _pickRectByArea();
    final angle = _random.nextDouble() * 2 * pi;
    final velocity = 4 + _random.nextDouble() * 6;

    particles.add(
      SpoilerParticle(
        x: selectedRect.left + _random.nextDouble() * selectedRect.width,
        y: selectedRect.top + _random.nextDouble() * selectedRect.height,
        vx: cos(angle) * velocity,
        vy: sin(angle) * velocity,
        life: _random.nextDouble().clamp(0.1, 1.0),
        maxLife: 1.0 + _random.nextDouble() * 2.0,
        alphaType: _random.nextInt(3),
        boundingRect: selectedRect,
      ),
    );
  }

  /// 更新粒子状态（原地复用死亡粒子，O(N) 零额外内存分配）
  void update(double dtMs) {
    if (_rects.isEmpty) return;

    final dtFactor = dtMs / 500.0;
    final lifeScale = dtMs / 1000.0;

    for (int i = 0; i < particles.length; i++) {
      final p = particles[i];
      p.x += p.vx * dtFactor;
      p.y += p.vy * dtFactor;
      p.life -= lifeScale / p.maxLife;

      final bound = p.boundingRect ?? _rects.first;
      if (p.life <= 0 ||
          p.x < bound.left - 5 ||
          p.x > bound.right + 5 ||
          p.y < bound.top - 5 ||
          p.y > bound.bottom + 5) {
        _respawnParticle(p);
      }
    }

    while (particles.length < _maxParticles) {
      _spawnParticle();
    }
    if (particles.length > _maxParticles) {
      particles.removeRange(_maxParticles, particles.length);
    }
  }

  /// 清空粒子
  void clear() {
    particles.clear();
    _rects = [];
    _totalArea = 0;
  }
}

/// Spoiler 粒子绘制器
class SpoilerParticlePainter extends CustomPainter {
  final List<SpoilerParticle> particles;
  final bool isDark;
  final Color? backgroundColor;
  final List<Rect>? clipRects; // 裁剪区域（用于多行 spoiler）
  final double borderRadius;
  final bool _hasRepaintListenable;

  static const alphaLevels = [0.3, 0.6, 1.0];

  SpoilerParticlePainter({
    required this.particles,
    required this.isDark,
    this.backgroundColor,
    this.clipRects,
    this.borderRadius = 4.0,
    super.repaint,
  }) : _hasRepaintListenable = repaint != null;

  @override
  void paint(Canvas canvas, Size size) {
    final baseColor = isDark ? Colors.white : Colors.grey.shade800;
    final paint = Paint()..style = PaintingStyle.fill;

    if (clipRects != null && clipRects!.isNotEmpty) {
      // 多区域模式：每个区域单独绘制
      for (final rect in clipRects!) {
        final rrect = RRect.fromRectAndRadius(
          rect,
          Radius.circular(borderRadius),
        );

        canvas.save();
        canvas.clipRRect(rrect);

        // 绘制背景
        if (backgroundColor != null) {
          paint.color = backgroundColor!;
          canvas.drawRRect(rrect, paint);
        }

        // 绘制属于这个区域的粒子
        for (final p in particles) {
          if (p.boundingRect == rect) {
            paint.color = baseColor.withValues(
              alpha: (alphaLevels[p.alphaType] * p.life).clamp(0.0, 1.0),
            );
            final radius = p.alphaType == 0 ? 0.9 : 0.75;
            canvas.drawCircle(Offset(p.x, p.y), radius, paint);
          }
        }

        canvas.restore();
      }
    } else {
      // 单区域模式（块级 spoiler）
      final rect = Rect.fromLTWH(0, 0, size.width, size.height);
      final rrect = RRect.fromRectAndRadius(
        rect,
        Radius.circular(borderRadius),
      );

      // 绘制背景
      if (backgroundColor != null) {
        paint.color = backgroundColor!;
        canvas.drawRRect(rrect, paint);
      }

      // 绘制所有粒子
      for (final p in particles) {
        paint.color = baseColor.withValues(
          alpha: (alphaLevels[p.alphaType] * p.life).clamp(0.0, 1.0),
        );
        final radius = p.alphaType == 0 ? 0.9 : 0.75;
        canvas.drawCircle(Offset(p.x, p.y), radius, paint);
      }
    }
  }

  @override
  bool shouldRepaint(SpoilerParticlePainter oldDelegate) {
    if (!_hasRepaintListenable) return true;
    return oldDelegate.isDark != isDark ||
        oldDelegate.backgroundColor != backgroundColor ||
        oldDelegate.borderRadius != borderRadius ||
        oldDelegate.particles != particles ||
        oldDelegate.clipRects != clipRects;
  }
}
