import 'dart:collection';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:material_ui/material_ui.dart';

import '../../theme/app_background.dart';
import 'paper_texture.dart';

class _BakedBlurCacheKey {
  const _BakedBlurCacheKey({
    required this.path,
    required this.width,
    required this.height,
    required this.sigmaTenth,
  });

  final String path;
  final int width;
  final int height;
  final int sigmaTenth;

  @override
  bool operator ==(Object other) =>
      other is _BakedBlurCacheKey &&
      other.path == path &&
      other.width == width &&
      other.height == height &&
      other.sigmaTenth == sigmaTenth;

  @override
  int get hashCode => Object.hash(path, width, height, sigmaTenth);
}

/// 按尺寸与模糊半径索引的离线烘焙 `ui.Image` LRU 缓存（严格释放 GPU 纹理）。
class _BakedBlurLruCache {
  _BakedBlurLruCache();

  static const int maxEntries = 4;
  final LinkedHashMap<_BakedBlurCacheKey, ui.Image> _entries =
      LinkedHashMap<_BakedBlurCacheKey, ui.Image>();

  ui.Image? get(_BakedBlurCacheKey key) {
    final existing = _entries.remove(key);
    if (existing != null) {
      _entries[key] = existing;
    }
    return existing;
  }

  void put(_BakedBlurCacheKey key, ui.Image image) {
    final previous = _entries.remove(key);
    if (previous != null && !identical(previous, image)) {
      previous.dispose();
    }
    _entries[key] = image;
    while (_entries.length > maxEntries) {
      final oldestKey = _entries.keys.first;
      final oldest = _entries.remove(oldestKey);
      oldest?.dispose();
    }
  }

  void clear() {
    for (final image in _entries.values) {
      image.dispose();
    }
    _entries.clear();
  }
}

/// 应用背景渲染层（接线现有 [AppBackground] 数据模型）。
///
/// 特性：
/// - 拖动模糊滑块（[isAdjusting] = true）时使用实时 `ImageFiltered` 响应；
/// - 静止后对静态图按目标尺寸离线烘焙到 LRU 缓存（严格 `ui.Image.dispose()`），降低常驻 GPU 开销；
/// - GIF 动图始终保持实时绘制不断播；
/// - 自动叠加明暗独立的 `scrimFor(brightness)` 遮罩，保证正文对比度；
/// - 可选叠加 [PaperBackground] 纸张纹理。
class AppBackgroundLayer extends StatefulWidget {
  const AppBackgroundLayer({
    super.key,
    required this.background,
    required this.child,
    this.isAdjusting = false,
    this.enablePaperTexture = false,
    this.paperOpacity = 0.55,
  });

  final AppBackground background;
  final Widget child;

  /// 用户正在拖动模糊/遮罩滑块时设为 `true`，切换为实时模糊预览。
  final bool isAdjusting;

  /// 是否额外叠加 256×256 程序化纸张纹理。
  final bool enablePaperTexture;

  final double paperOpacity;

  /// 清理进程级离线烘焙缓存（如更换或删除背景图后调用）。
  static void clearCache() {
    _sharedCache.clear();
  }

  static final _BakedBlurLruCache _sharedCache = _BakedBlurLruCache();

  @override
  State<AppBackgroundLayer> createState() => _AppBackgroundLayerState();
}

class _AppBackgroundLayerState extends State<AppBackgroundLayer> {
  ui.Image? _bakedImage;
  _BakedBlurCacheKey? _activeKey;
  Size _lastSize = Size.zero;

  bool _isGif(String path) => path.toLowerCase().endsWith('.gif');

  void _scheduleBake(Size size, double dpr) {
    final bg = widget.background;
    final path = bg.imagePath;
    if (path == null ||
        widget.isAdjusting ||
        bg.blurSigma <= 0.1 ||
        _isGif(path) ||
        size.isEmpty) {
      return;
    }

    final targetWidth = (size.width * dpr).round().clamp(1, 2048);
    final targetHeight = (size.height * dpr).round().clamp(1, 2048);
    final sigmaTenth = (bg.blurSigma.clamp(0.0, AppBackground.maxBlurSigma) * 10)
        .round();
    final key = _BakedBlurCacheKey(
      path: path,
      width: targetWidth,
      height: targetHeight,
      sigmaTenth: sigmaTenth,
    );

    if (_activeKey == key && _bakedImage != null) return;

    final cached = AppBackgroundLayer._sharedCache.get(key);
    if (cached != null) {
      _activeKey = key;
      _bakedImage = cached;
      return;
    }

    _activeKey = key;
    _bakeBlurredImage(
      path: path,
      targetWidth: targetWidth,
      targetHeight: targetHeight,
      sigma: (sigmaTenth / 10.0) * dpr,
      key: key,
    );
  }

  Future<void> _bakeBlurredImage({
    required String path,
    required int targetWidth,
    required int targetHeight,
    required double sigma,
    required _BakedBlurCacheKey key,
  }) async {
    try {
      final file = File(path);
      if (!await file.exists()) return;
      final bytes = await file.readAsBytes();
      final codec = await ui.instantiateImageCodec(
        bytes,
        targetWidth: targetWidth,
      );
      final ui.Image source;
      try {
        final frame = await codec.getNextFrame();
        source = frame.image;
      } finally {
        codec.dispose();
      }

      try {
        final recorder = ui.PictureRecorder();
        final canvas = Canvas(recorder);
        final dst = Rect.fromLTWH(
          0,
          0,
          targetWidth.toDouble(),
          targetHeight.toDouble(),
        );
        final srcSize = Size(source.width.toDouble(), source.height.toDouble());
        final fitted = applyBoxFit(BoxFit.cover, srcSize, dst.size);
        final srcRect = Alignment.center.inscribe(
          fitted.source,
          Offset.zero & srcSize,
        );
        final paint = Paint()
          ..filterQuality = FilterQuality.medium
          ..imageFilter = ui.ImageFilter.blur(
            sigmaX: sigma,
            sigmaY: sigma,
            tileMode: TileMode.mirror,
          );
        canvas.drawImageRect(source, srcRect, dst, paint);
        final picture = recorder.endRecording();
        final baked = await picture.toImage(targetWidth, targetHeight);
        picture.dispose();

        if (!mounted || _activeKey != key) {
          AppBackgroundLayer._sharedCache.put(key, baked);
          return;
        }
        AppBackgroundLayer._sharedCache.put(key, baked);
        setState(() => _bakedImage = baked);
      } finally {
        source.dispose();
      }
    } catch (_) {
      // 文件损坏或不可读时保持回退实时/纯色背景，不阻塞页面
    }
  }

  @override
  void didUpdateWidget(covariant AppBackgroundLayer oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.background.imagePath != widget.background.imagePath ||
        oldWidget.background.blurSigma != widget.background.blurSigma ||
        (oldWidget.isAdjusting && !widget.isAdjusting)) {
      _activeKey = null;
      _bakedImage = null;
      if (!_lastSize.isEmpty) {
        final dpr = MediaQuery.devicePixelRatioOf(context);
        _scheduleBake(_lastSize, dpr);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final bg = widget.background;
    final brightness = Theme.of(context).brightness;
    final scrimColor = brightness == Brightness.light
        ? Colors.white.withValues(alpha: bg.scrimFor(brightness).clamp(0.0, 1.0))
        : Colors.black.withValues(
            alpha: bg.scrimFor(brightness).clamp(0.0, 1.0),
          );

    Widget content = widget.child;
    if (widget.enablePaperTexture) {
      content = PaperBackground(
        enabled: true,
        opacity: widget.paperOpacity,
        child: content,
      );
    }

    if (!bg.hasImage) {
      return content;
    }

    final path = bg.imagePath!;
    final isGif = _isGif(path);
    final sigma = bg.blurSigma.clamp(0.0, AppBackground.maxBlurSigma);

    return LayoutBuilder(
      builder: (context, constraints) {
        final size = constraints.biggest;
        if (size.isFinite && !size.isEmpty && size != _lastSize) {
          _lastSize = size;
          final dpr = MediaQuery.devicePixelRatioOf(context);
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (mounted) _scheduleBake(size, dpr);
          });
        }

        final useBaked =
            !widget.isAdjusting && !isGif && sigma > 0.1 && _bakedImage != null;

        Widget backdrop;
        if (useBaked) {
          backdrop = RawImage(
            image: _bakedImage,
            fit: BoxFit.cover,
            width: size.isFinite ? size.width : null,
            height: size.isFinite ? size.height : null,
          );
        } else {
          final liveImage = Image.file(
            File(path),
            fit: BoxFit.cover,
            gaplessPlayback: true,
            errorBuilder: (_, _, _) => const SizedBox.shrink(),
          );
          backdrop = sigma > 0.1
              ? ImageFiltered(
                  imageFilter: ui.ImageFilter.blur(
                    sigmaX: sigma,
                    sigmaY: sigma,
                    tileMode: TileMode.mirror,
                  ),
                  child: liveImage,
                )
              : liveImage;
        }

        return Stack(
          fit: StackFit.passthrough,
          children: [
            Positioned.fill(child: RepaintBoundary(child: backdrop)),
            Positioned.fill(
              child: IgnorePointer(child: ColoredBox(color: scrimColor)),
            ),
            content,
          ],
        );
      },
    );
  }
}
