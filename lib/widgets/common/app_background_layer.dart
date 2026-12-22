import 'dart:async';
import 'dart:collection';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:common_ui/common_ui.dart' show PageBackgroundScope;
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
/// - 拖动模糊滑块（[isAdjusting] = true 或 [adjustingNotifier] = true）时使用实时
///   `ImageFiltered` 轻量预览，绝不逐帧读盘/离线烘焙；
/// - 松手防抖稳定后，对静态图按目标尺寸离线烘焙一次到 LRU 缓存（严格 `ui.Image.dispose()`），
///   降低常驻 GPU 开销；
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

  /// 全局背景滑块拖动协调状态（外观设置页拖动滑块期间置 `true`，
  /// 无需改写根部 `MainApp` 即可通知根部 `AppBackgroundLayer` 进入轻量实时预览）。
  static final ValueNotifier<bool> adjustingNotifier = ValueNotifier<bool>(
    false,
  );

  /// 拖动期间的实时模糊预览值（不写 SharedPreferences、不触发 MainApp 重建）。
  static final ValueNotifier<double?> previewBlurSigmaNotifier =
      ValueNotifier<double?>(null);

  /// 拖动期间的浅色遮罩实时预览值。
  static final ValueNotifier<double?> previewScrimLightNotifier =
      ValueNotifier<double?>(null);

  /// 拖动期间的深色遮罩实时预览值。
  static final ValueNotifier<double?> previewScrimDarkNotifier =
      ValueNotifier<double?>(null);

  /// 清理进程级离线烘焙缓存（如更换或删除背景图后调用）。
  static void clearCache() {
    _sharedCache.clear();
  }

  static final _BakedBlurLruCache _sharedCache = _BakedBlurLruCache();

  static int _debugBakeCount = 0;

  @visibleForTesting
  static int get debugBakeCount => _debugBakeCount;

  @visibleForTesting
  static void resetDebugState() {
    _debugBakeCount = 0;
    adjustingNotifier.value = false;
    previewBlurSigmaNotifier.value = null;
    previewScrimLightNotifier.value = null;
    previewScrimDarkNotifier.value = null;
  }

  @override
  State<AppBackgroundLayer> createState() => _AppBackgroundLayerState();
}

class _AppBackgroundLayerState extends State<AppBackgroundLayer> {
  static const Duration _defaultBakeDebounce = Duration(milliseconds: 120);

  ui.Image? _bakedImage;
  _BakedBlurCacheKey? _activeKey;
  Size _lastSize = Size.zero;
  Timer? _bakeDebounceTimer;
  int _bakeGeneration = 0;
  bool _lastEffectiveAdjusting = false;
  String? _cachedFilePath;
  FileImage? _cachedFileImage;

  bool get _effectiveAdjusting =>
      widget.isAdjusting || AppBackgroundLayer.adjustingNotifier.value;

  double get _effectiveSigma =>
      (AppBackgroundLayer.previewBlurSigmaNotifier.value ??
              widget.background.blurSigma)
          .clamp(0.0, AppBackground.maxBlurSigma);

  double _effectiveScrimFor(Brightness brightness) {
    final override = brightness == Brightness.light
        ? AppBackgroundLayer.previewScrimLightNotifier.value
        : AppBackgroundLayer.previewScrimDarkNotifier.value;
    return (override ?? widget.background.scrimFor(brightness)).clamp(0.0, 1.0);
  }

  FileImage _resolveFileImage(String path) {
    if (_cachedFilePath != path || _cachedFileImage == null) {
      _cachedFilePath = path;
      _cachedFileImage = FileImage(File(path));
    }
    return _cachedFileImage!;
  }

  bool _isGif(String path) => path.toLowerCase().endsWith('.gif');

  @override
  void initState() {
    super.initState();
    _lastEffectiveAdjusting = _effectiveAdjusting;
    AppBackgroundLayer.adjustingNotifier.addListener(_onGlobalAdjustingChanged);
    AppBackgroundLayer.previewBlurSigmaNotifier.addListener(_onPreviewChanged);
    AppBackgroundLayer.previewScrimLightNotifier.addListener(_onPreviewChanged);
    AppBackgroundLayer.previewScrimDarkNotifier.addListener(_onPreviewChanged);
  }

  @override
  void dispose() {
    _bakeDebounceTimer?.cancel();
    AppBackgroundLayer.adjustingNotifier.removeListener(
      _onGlobalAdjustingChanged,
    );
    AppBackgroundLayer.previewBlurSigmaNotifier.removeListener(
      _onPreviewChanged,
    );
    AppBackgroundLayer.previewScrimLightNotifier.removeListener(
      _onPreviewChanged,
    );
    AppBackgroundLayer.previewScrimDarkNotifier.removeListener(
      _onPreviewChanged,
    );
    super.dispose();
  }

  void _onPreviewChanged() {
    if (!mounted || !widget.background.hasImage) return;
    setState(() {});
  }

  void _onGlobalAdjustingChanged() {
    if (!mounted) return;
    final adjusting = _effectiveAdjusting;
    final wasAdjusting = _lastEffectiveAdjusting;
    _lastEffectiveAdjusting = adjusting;

    if (adjusting) {
      _bakeDebounceTimer?.cancel();
      _bakeGeneration++;
      setState(() {});
      return;
    }

    if (wasAdjusting && !_lastSize.isEmpty) {
      _activeKey = null;
      _bakedImage = null;
      _bakeGeneration++;
      final dpr = MediaQuery.devicePixelRatioOf(context);
      _scheduleBakeDebounced(
        _lastSize,
        dpr,
        delay: const Duration(milliseconds: 80),
      );
      setState(() {});
    }
  }

  void _scheduleBakeDebounced(
    Size size,
    double dpr, {
    Duration delay = _defaultBakeDebounce,
  }) {
    _bakeDebounceTimer?.cancel();
    if (_effectiveAdjusting) return;

    final key = _buildCacheKey(size, dpr);
    if (key == null) return;

    if (_activeKey == key && _bakedImage != null) return;
    final cached = AppBackgroundLayer._sharedCache.get(key);
    if (cached != null) {
      _activeKey = key;
      _bakedImage = cached;
      return;
    }

    _bakeDebounceTimer = Timer(delay, () {
      if (!mounted || _effectiveAdjusting) return;
      _scheduleBake(size, dpr);
    });
  }

  _BakedBlurCacheKey? _buildCacheKey(Size size, double dpr) {
    final bg = widget.background;
    final path = bg.imagePath;
    final sigma = _effectiveSigma;
    if (path == null ||
        _effectiveAdjusting ||
        sigma <= 0.1 ||
        _isGif(path) ||
        size.isEmpty) {
      return null;
    }
    final targetWidth = (size.width * dpr).round().clamp(1, 2048);
    final targetHeight = (size.height * dpr).round().clamp(1, 2048);
    final sigmaTenth = (sigma * 10).round();
    return _BakedBlurCacheKey(
      path: path,
      width: targetWidth,
      height: targetHeight,
      sigmaTenth: sigmaTenth,
    );
  }

  void _scheduleBake(Size size, double dpr) {
    final path = widget.background.imagePath;
    final key = _buildCacheKey(size, dpr);
    if (path == null || key == null) return;

    if (_activeKey == key && _bakedImage != null) return;

    final cached = AppBackgroundLayer._sharedCache.get(key);
    if (cached != null) {
      _activeKey = key;
      _bakedImage = cached;
      return;
    }

    _activeKey = key;
    final generation = ++_bakeGeneration;
    _bakeBlurredImage(
      path: path,
      targetWidth: key.width,
      targetHeight: key.height,
      sigma: (key.sigmaTenth / 10.0) * dpr,
      key: key,
      generation: generation,
    );
  }

  Future<void> _bakeBlurredImage({
    required String path,
    required int targetWidth,
    required int targetHeight,
    required double sigma,
    required _BakedBlurCacheKey key,
    required int generation,
  }) async {
    AppBackgroundLayer._debugBakeCount++;
    try {
      final file = File(path);
      if (!await file.exists()) return;
      final bytes = await file.readAsBytes();
      if (!mounted || _bakeGeneration != generation || _effectiveAdjusting) {
        return;
      }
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

        if (!mounted ||
            _activeKey != key ||
            _bakeGeneration != generation ||
            _effectiveAdjusting) {
          baked.dispose();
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
    final pathChanged =
        oldWidget.background.imagePath != widget.background.imagePath;
    final sigmaChanged =
        oldWidget.background.blurSigma != widget.background.blurSigma;
    final releasedAdjusting = oldWidget.isAdjusting && !widget.isAdjusting;
    final adjusting = _effectiveAdjusting;
    _lastEffectiveAdjusting = adjusting;

    if (pathChanged) {
      _cachedFilePath = null;
      _cachedFileImage = null;
      _activeKey = null;
      _bakedImage = null;
      _bakeGeneration++;
      _bakeDebounceTimer?.cancel();
      if (!adjusting && !_lastSize.isEmpty) {
        final dpr = MediaQuery.devicePixelRatioOf(context);
        _scheduleBake(_lastSize, dpr);
      }
      return;
    }

    if (adjusting) {
      // 拖动调节期间仅做轻量实时预览，不触发离线烘焙
      _bakeDebounceTimer?.cancel();
      _bakeGeneration++;
      if (sigmaChanged) {
        _activeKey = null;
        _bakedImage = null;
      }
      return;
    }

    if (sigmaChanged || releasedAdjusting) {
      _activeKey = null;
      _bakedImage = null;
      _bakeGeneration++;
      if (!_lastSize.isEmpty) {
        final dpr = MediaQuery.devicePixelRatioOf(context);
        _scheduleBakeDebounced(
          _lastSize,
          dpr,
          delay: releasedAdjusting
              ? const Duration(milliseconds: 80)
              : _defaultBakeDebounce,
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final bg = widget.background;
    final brightness = Theme.of(context).brightness;
    final scrimAlpha = _effectiveScrimFor(brightness);
    final scrimColor = brightness == Brightness.light
        ? Colors.white.withValues(alpha: scrimAlpha)
        : Colors.black.withValues(alpha: scrimAlpha);

    Widget content = widget.child;
    if (widget.enablePaperTexture) {
      content = PaperBackground(
        enabled: true,
        opacity: widget.paperOpacity,
        child: content,
      );
    }

    if (!bg.hasImage) {
      return PageBackgroundScope(
        backgroundBuilder: widget.enablePaperTexture
            ? (_) => PaperBackground(
                enabled: true,
                opacity: widget.paperOpacity,
                child: const SizedBox.expand(),
              )
            : null,
        child: content,
      );
    }

    final path = bg.imagePath!;
    final isGif = _isGif(path);
    final adjusting = _effectiveAdjusting;
    final sigma = _effectiveSigma;

    return LayoutBuilder(
      builder: (context, constraints) {
        final size = constraints.biggest;
        if (size.isFinite && !size.isEmpty && size != _lastSize) {
          _lastSize = size;
          final dpr = MediaQuery.devicePixelRatioOf(context);
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (mounted && !_effectiveAdjusting) {
              _scheduleBake(size, dpr);
            }
          });
        }

        final useBaked =
            !adjusting && !isGif && sigma > 0.1 && _bakedImage != null;

        Widget backdrop;
        if (useBaked) {
          backdrop = RawImage(
            image: _bakedImage,
            fit: BoxFit.cover,
            width: size.isFinite ? size.width : null,
            height: size.isFinite ? size.height : null,
          );
        } else {
          final liveImage = Image(
            image: _resolveFileImage(path),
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
            PageBackgroundScope(
              backgroundBuilder: (_) => Stack(
                fit: StackFit.expand,
                children: [
                  RepaintBoundary(child: backdrop),
                  IgnorePointer(child: ColoredBox(color: scrimColor)),
                ],
              ),
              child: content,
            ),
          ],
        );
      },
    );
  }
}
