import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:material_ui/material_ui.dart';

/// 256×256 程序化无缝纸张纤维纹理生成器（进程级缓存）。
class PaperTextureCache {
  PaperTextureCache._();

  static const int tileSize = 256;
  static ui.Image? _cachedLightTile;
  static ui.Image? _cachedDarkTile;
  static Future<ui.Image>? _pendingLight;
  static Future<ui.Image>? _pendingDark;

  /// 获取对应亮度的纸张纹理瓦片。
  static Future<ui.Image> tileFor(Brightness brightness) {
    final isDark = brightness == Brightness.dark;
    if (isDark) {
      if (_cachedDarkTile != null) return Future.value(_cachedDarkTile!);
      return _pendingDark ??= _generateTile(isDark: true).then((img) {
        _cachedDarkTile = img;
        _pendingDark = null;
        return img;
      });
    } else {
      if (_cachedLightTile != null) return Future.value(_cachedLightTile!);
      return _pendingLight ??= _generateTile(isDark: false).then((img) {
        _cachedLightTile = img;
        _pendingLight = null;
        return img;
      });
    }
  }

  /// 释放缓存的纹理图像（通常在测试或内存警告时调用）。
  static void clear() {
    _cachedLightTile?.dispose();
    _cachedDarkTile?.dispose();
    _cachedLightTile = null;
    _cachedDarkTile = null;
    _pendingLight = null;
    _pendingDark = null;
  }

  static Future<ui.Image> _generateTile({required bool isDark}) async {
    final pixels = Uint8List(tileSize * tileSize * 4);
    final rng = math.Random(isDark ? 0x5A17C9 : 0x3E71B5);

    // 基础细颗粒噪声 + 轻微横向纤维方向性
    for (var y = 0; y < tileSize; y++) {
      final rowBias = math.sin(y * 0.45) * 4.0;
      for (var x = 0; x < tileSize; x++) {
        final grain = (rng.nextDouble() - 0.5) * 28.0;
        final fiber = math.sin((x + y * 0.25) * 0.35) * 3.0;
        final v = (grain + rowBias + fiber).round();
        final idx = (y * tileSize + x) * 4;
        if (isDark) {
          final tone = (255 + v).clamp(210, 255);
          pixels[idx] = tone;
          pixels[idx + 1] = tone;
          pixels[idx + 2] = tone;
          pixels[idx + 3] = (14 + v.abs() ~/ 3).clamp(6, 26);
        } else {
          final tone = (88 + v).clamp(40, 140);
          pixels[idx] = tone;
          pixels[idx + 1] = (tone - 6).clamp(32, 132);
          pixels[idx + 2] = (tone - 14).clamp(24, 124);
          pixels[idx + 3] = (12 + v.abs() ~/ 3).clamp(4, 24);
        }
      }
    }

    final buffer = await ui.ImmutableBuffer.fromUint8List(pixels);
    final descriptor = ui.ImageDescriptor.raw(
      buffer,
      width: tileSize,
      height: tileSize,
      pixelFormat: ui.PixelFormat.rgba8888,
    );
    try {
      final codec = await descriptor.instantiateCodec();
      try {
        final frame = await codec.getNextFrame();
        return frame.image;
      } finally {
        codec.dispose();
      }
    } finally {
      descriptor.dispose();
      buffer.dispose();
    }
  }
}

/// 书页/浅暖主题纸张纹理背景层。
///
/// 使用 256×256 程序化瓦片平滑平铺，通过 [RepaintBoundary] 隔离绘制。
class PaperBackground extends StatefulWidget {
  const PaperBackground({
    super.key,
    required this.child,
    this.enabled = true,
    this.opacity = 0.6,
    this.baseColor,
  });

  final Widget child;
  final bool enabled;
  final double opacity;
  final Color? baseColor;

  @override
  State<PaperBackground> createState() => _PaperBackgroundState();
}

class _PaperBackgroundState extends State<PaperBackground> {
  ui.Image? _tile;
  Brightness? _loadedBrightness;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _ensureTile();
  }

  @override
  void didUpdateWidget(covariant PaperBackground oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.enabled && !oldWidget.enabled) {
      _ensureTile();
    }
  }

  void _ensureTile() {
    if (!widget.enabled) return;
    final brightness = Theme.of(context).brightness;
    if (_loadedBrightness == brightness && _tile != null) return;
    _loadedBrightness = brightness;
    PaperTextureCache.tileFor(brightness).then((image) {
      if (!mounted || _loadedBrightness != brightness) return;
      setState(() => _tile = image);
    });
  }

  @override
  Widget build(BuildContext context) {
    final base = widget.baseColor;
    if (!widget.enabled || widget.opacity <= 0) {
      return base != null
          ? ColoredBox(color: base, child: widget.child)
          : widget.child;
    }

    return Stack(
      fit: StackFit.passthrough,
      children: [
        if (base != null)
          Positioned.fill(child: IgnorePointer(child: ColoredBox(color: base))),
        if (_tile != null)
          Positioned.fill(
            child: IgnorePointer(
              child: RepaintBoundary(
                child: CustomPaint(
                  painter: _PaperTilePainter(
                    image: _tile!,
                    opacity: widget.opacity.clamp(0.0, 1.0),
                  ),
                ),
              ),
            ),
          ),
        widget.child,
      ],
    );
  }
}

class _PaperTilePainter extends CustomPainter {
  _PaperTilePainter({required this.image, required this.opacity});

  final ui.Image image;
  final double opacity;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    final matrix = Float64List.fromList(<double>[
      1, 0, 0, 0,
      0, 1, 0, 0,
      0, 0, 1, 0,
      0, 0, 0, 1,
    ]);
    final paint = Paint()
      ..shader = ui.ImageShader(
        image,
        TileMode.repeated,
        TileMode.repeated,
        matrix,
      )
      ..color = Color.fromRGBO(255, 255, 255, opacity);
    canvas.drawRect(Offset.zero & size, paint);
  }

  @override
  bool shouldRepaint(covariant _PaperTilePainter oldDelegate) {
    return !identical(oldDelegate.image, image) ||
        oldDelegate.opacity != opacity;
  }
}
