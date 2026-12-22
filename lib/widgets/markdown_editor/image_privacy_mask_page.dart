import 'package:common_ui/common_ui.dart' show InteractionPageRoute;
import 'package:app_icons/app_icons.dart';
import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:dio/dio.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../l10n/s.dart';
import '../../services/app_logger.dart';
import '../../services/ocr/image_mask_renderer.dart';
import '../../services/ocr/local_ocr_service.dart';
import '../../services/ocr/ocr_model_store.dart';
import '../../services/ocr/privacy_detector.dart';
import '../../services/toast_service.dart';
import '../../utils/screenshot_utils.dart';
import '../common/loading_spinner.dart';

/// 隐私打码页返回结果（支持「应用并插入/上传」与「仅保存打码图到相册/本地」）
sealed class ImagePrivacyMaskResult {
  const ImagePrivacyMaskResult();
}

final class ImagePrivacyMaskApplied extends ImagePrivacyMaskResult {
  final Uint8List bytes;
  const ImagePrivacyMaskApplied(this.bytes);
}

final class ImagePrivacyMaskSaved extends ImagePrivacyMaskResult {
  final String filename;
  const ImagePrivacyMaskSaved(this.filename);
}

/// 打开全屏交互式隐私打码页，返回已应用打码的图片字节（取消或仅保存则返回 null）。
///
/// 若当前平台未下载离线 OCR 模型或原生库不可用，不会阻断用户进行二维码自动检测、
/// 手动框选打码或返回直接发图。
Future<Uint8List?> showImagePrivacyMaskPage(
  BuildContext context, {
  required Uint8List bytes,
  bool encodePng = true,
  bool saveOnlyMode = false,
}) async {
  final result = await showImagePrivacyMaskPageWithResult(
    context,
    bytes: bytes,
    encodePng: encodePng,
    saveOnlyMode: saveOnlyMode,
  );
  if (result is ImagePrivacyMaskApplied) return result.bytes;
  return null;
}

/// 打开全屏交互式隐私打码页并返回结构化结果（区分应用字节与仅保存本地）。
Future<ImagePrivacyMaskResult?> showImagePrivacyMaskPageWithResult(
  BuildContext context, {
  required Uint8List bytes,
  bool encodePng = true,
  bool saveOnlyMode = false,
  String? suggestedFilename,
}) => Navigator.of(context).push<ImagePrivacyMaskResult>(
  InteractionPageRoute(
    builder: (_) => ImagePrivacyMaskPage(
      bytes: bytes,
      encodePng: encodePng,
      saveOnlyMode: saveOnlyMode,
      suggestedFilename: suggestedFilename,
    ),
  ),
);

enum _MaskToolMode { auto, manual }

/// 手动框选模式下立即赢得手势竞技场的拖动手势识别器，避免被边缘/页面返回手势抢占。
class _EagerPanGestureRecognizer extends PanGestureRecognizer {
  _EagerPanGestureRecognizer({super.debugOwner});

  @override
  void addAllowedPointer(PointerDownEvent event) {
    super.addAllowedPointer(event);
    resolve(GestureDisposition.accepted);
  }
}

/// 全屏隐私打码页：自动定位文字隐私（IPv4/IPv6、邮箱、手机号、身份证、银行卡、
/// API Key / Token / Secret、账号/地址）与二维码，支持点选切换、点击任意文字行补充打码、
/// 手动拖动框选区域，并实时预览马赛克 / 模糊 / 纯色三种遮挡样式。
class ImagePrivacyMaskPage extends StatefulWidget {
  const ImagePrivacyMaskPage({
    super.key,
    required this.bytes,
    this.encodePng = true,
    this.saveOnlyMode = false,
    this.suggestedFilename,
    this.modelStore,
    this.ocrService,
  });

  final Uint8List bytes;
  final bool encodePng;

  /// 当站点禁用直接上传（如 NodeSeek 官方站）时，将主操作切为「保存打码图到相册/本地」。
  final bool saveOnlyMode;

  /// 保存打码图时的建议文件名（不含扩展名亦可）
  final String? suggestedFilename;

  final OcrModelStore? modelStore;
  final LocalOcrService? ocrService;

  static OcrModelStore? _sharedModelStore;
  static LocalOcrService? _sharedOcrService;

  /// 进程级共享 [OcrModelStore]，保留模型文件 SHA-256 校验缓存，避免每次打开重算 15.7 MiB 哈希。
  static OcrModelStore get sharedModelStore =>
      _sharedModelStore ??= OcrModelStore();

  /// 进程级共享 [LocalOcrService]，保留其 45 秒温热后台 Isolate worker、字典与 8 条结果 LRU 缓存。
  static LocalOcrService get sharedOcrService =>
      _sharedOcrService ??= LocalOcrService();

  /// 系统内存压力回调：立即清理 OCR 结果缓存并关闭空闲 worker（不销毁单例，后续打开可无缝复用）。
  static void clearSharedOcrCache() {
    _sharedOcrService?.clearCache();
  }

  @override
  State<ImagePrivacyMaskPage> createState() => _ImagePrivacyMaskPageState();
}

class _ImagePrivacyMaskPageState extends State<ImagePrivacyMaskPage> {
  final _token = CancelToken();
  final _transformController = TransformationController();
  late final OcrModelStore _modelStore;
  late final LocalOcrService _ocrService;

  Uint8List? _normalizedPng;
  ui.Image? _decodedImage;
  ui.Image? _mosaicPreviewImage;
  OcrResult? _ocrResult;

  final List<PrivacyRegion> _regions = [];
  final List<List<PrivacyRegion>> _undoStack = [];
  int _manualCounter = 0;

  _MaskToolMode _toolMode = _MaskToolMode.auto;
  PrivacyMaskStyle _maskStyle = PrivacyMaskStyle.mosaic;

  bool _initializing = true;
  bool _scanningQr = false;
  bool _scanningOcr = false;
  bool _ocrModelMissing = false;
  bool _ocrNativeUnavailable = false;
  bool _downloadingOcr = false;
  double? _downloadProgress;
  OcrProgress? _ocrProgress;
  bool _applying = false;

  /// 手动框选拖动状态（原图像素坐标）。
  Offset? _dragStartImage;
  Rect? _draftImageRect;

  bool get _isDrawingManualBox => _dragStartImage != null;

  @override
  void initState() {
    super.initState();
    _modelStore = widget.modelStore ?? ImagePrivacyMaskPage.sharedModelStore;
    _ocrService = widget.ocrService ?? ImagePrivacyMaskPage.sharedOcrService;
    _prepareAndScan();
  }

  @override
  void dispose() {
    _token.cancel();
    _transformController.dispose();
    _decodedImage?.dispose();
    _mosaicPreviewImage?.dispose();
    // 共享或外部注入的 OcrModelStore / LocalOcrService 不随页面销毁，
    // 依赖 LocalOcrService 内置的 45 秒空闲回收机制复用温热 worker。
    super.dispose();
  }

  Future<ui.Image> _decodeRgbaImage(Uint8List rgba, int width, int height) {
    final completer = Completer<ui.Image>();
    ui.decodeImageFromPixels(
      rgba,
      width,
      height,
      ui.PixelFormat.rgba8888,
      completer.complete,
    );
    return completer.future;
  }

  Future<void> _buildMosaicPreview(Uint8List png) async {
    try {
      final grid = await ImageMaskRenderer.buildMosaicPreviewGrid(png);
      if (grid == null || !mounted || _token.isCancelled) return;
      final preview = await _decodeRgbaImage(
        grid.rgba,
        grid.width,
        grid.height,
      );
      if (!mounted || _token.isCancelled) {
        preview.dispose();
        return;
      }
      setState(() {
        _mosaicPreviewImage?.dispose();
        _mosaicPreviewImage = preview;
      });
    } catch (error) {
      AppLogger.warning('生成马赛克预览纹理失败: $error', tag: 'PrivacyMask');
    }
  }

  Future<void> _prepareAndScan() async {
    try {
      final png = await ImageMaskRenderer.normalizeToPng(widget.bytes);
      if (!mounted || _token.isCancelled) return;
      final decoded = await decodeImageFromList(png);
      if (!mounted || _token.isCancelled) {
        decoded.dispose();
        return;
      }
      setState(() {
        _normalizedPng = png;
        _decodedImage = decoded;
        _initializing = false;
      });

      await Future.wait([
        _buildMosaicPreview(png),
        _scanQrCodes(png),
        _scanOcrIfReady(png),
      ]);
    } catch (error, stackTrace) {
      if (!mounted) return;
      AppLogger.error(
        '隐私打码图片初始化失败',
        tag: 'PrivacyMask',
        error: error,
        stackTrace: stackTrace,
      );
      setState(() => _initializing = false);
      ToastService.showError(S.current.imageMask_applyFailed);
    }
  }

  Future<void> _scanQrCodes(Uint8List png) async {
    setState(() => _scanningQr = true);
    try {
      final qrRegions = await PrivacyDetector.detectQrCodes(png);
      if (!mounted || _token.isCancelled) return;
      if (qrRegions.isNotEmpty) {
        setState(() {
          _regions.removeWhere((r) => r.category == PrivacyCategory.qrCode);
          _regions.addAll(qrRegions);
        });
      }
    } catch (error) {
      // 二维码检测失败不阻断文本检测和手动打码。
      AppLogger.warning('隐私打码二维码检测失败: $error', tag: 'PrivacyMask');
    } finally {
      if (mounted) setState(() => _scanningQr = false);
    }
  }

  Future<void> _scanOcrIfReady(Uint8List png) async {
    final useSystemEngine = await shouldUseSystemOcrEngine(
      availabilityCheck: _ocrService.isSystemEngineAvailable,
    );
    if (!mounted || _token.isCancelled) return;
    if (useSystemEngine) {
      await _runOcrScan(png, useSystemEngine: true);
      return;
    }
    final ready = await _modelStore.isReady();
    if (!mounted || _token.isCancelled) return;
    if (!ready) {
      setState(() => _ocrModelMissing = true);
      return;
    }
    await _runOcrScan(png);
  }

  Future<void> _downloadAndScanOcr() async {
    final png = _normalizedPng;
    if (png == null || _downloadingOcr) return;
    setState(() {
      _downloadingOcr = true;
      _downloadProgress = null;
    });
    try {
      await _modelStore.download(
        cancelToken: _token,
        onProgress: (p) {
          if (mounted) setState(() => _downloadProgress = p);
        },
      );
      if (!mounted || _token.isCancelled) return;
      setState(() {
        _downloadingOcr = false;
        _downloadProgress = null;
        _ocrModelMissing = false;
      });
      await _runOcrScan(png);
    } catch (error, stackTrace) {
      if (!mounted || _token.isCancelled) return;
      AppLogger.error(
        '隐私打码下载 OCR 模型失败',
        tag: 'PrivacyMask',
        error: error,
        stackTrace: stackTrace,
      );
      setState(() {
        _downloadingOcr = false;
        _downloadProgress = null;
      });
      ToastService.showError(S.current.imageMask_ocrDownloadFailed);
    }
  }

  Future<void> _runOcrScan(Uint8List png, {bool useSystemEngine = false}) async {
    setState(() {
      _scanningOcr = true;
      _ocrProgress = null;
    });
    try {
      final paths = useSystemEngine
          ? (await _modelStore.isReady() ? await _modelStore.paths() : null)
          : await _modelStore.paths();
      final paragraphModelPath = await _modelStore.paragraphModelPathIfReady();
      if (!mounted || _token.isCancelled) return;
      final ocr = await _ocrService.recognizeDetailed(
        png,
        paths,
        useSystemEngine: useSystemEngine,
        paragraphModelPath: paragraphModelPath,
        cancelToken: _token,
        onProgress: (progress) {
          if (mounted) setState(() => _ocrProgress = progress);
        },
      );
      if (!mounted || _token.isCancelled) return;
      final detected = PrivacyDetector.detectText(ocr);
      setState(() {
        _ocrResult = ocr;
        _regions.removeWhere(
          (r) =>
              r.category != PrivacyCategory.qrCode &&
              r.category != PrivacyCategory.manual,
        );
        _regions.insertAll(0, detected);
      });
    } catch (error, stackTrace) {
      if (!mounted || _token.isCancelled) return;
      if (LocalOcrService.isNativeUnavailableError(error)) {
        AppLogger.warning('本地 OCR 原生库不可用，降级为二维码+手动打码: $error', tag: 'PrivacyMask');
        setState(() {
          _ocrNativeUnavailable = true;
          _ocrModelMissing = false;
        });
        return;
      }
      AppLogger.error(
        '隐私打码 OCR 扫描失败',
        tag: 'PrivacyMask',
        error: error,
        stackTrace: stackTrace,
      );
      ToastService.showError(S.current.imageMask_ocrFailed);
    } finally {
      if (mounted) {
        setState(() {
          _scanningOcr = false;
          _ocrProgress = null;
        });
      }
    }
  }

  void _pushUndo() {
    _undoStack.add(List<PrivacyRegion>.of(_regions));
    if (_undoStack.length > 30) {
      _undoStack.removeAt(0);
    }
  }

  void _undo() {
    if (_undoStack.isEmpty) return;
    HapticFeedback.selectionClick();
    setState(() {
      _regions
        ..clear()
        ..addAll(_undoStack.removeLast());
    });
  }

  void _toggleAllDetected() {
    if (_regions.isEmpty) return;
    _pushUndo();
    HapticFeedback.selectionClick();
    final hasAnyEnabled = _regions.any((r) => r.enabled);
    setState(() {
      for (var i = 0; i < _regions.length; i++) {
        _regions[i] = _regions[i].copyWith(enabled: !hasAnyEnabled);
      }
    });
  }

  void _toggleCategory(PrivacyCategory category) {
    final indices = <int>[
      for (var i = 0; i < _regions.length; i++)
        if (_regions[i].category == category) i,
    ];
    if (indices.isEmpty) return;
    _pushUndo();
    HapticFeedback.selectionClick();
    final anyEnabled = indices.any((i) => _regions[i].enabled);
    setState(() {
      for (final i in indices) {
        _regions[i] = _regions[i].copyWith(enabled: !anyEnabled);
      }
    });
  }

  void _handleCanvasTap(Offset imagePoint) {
    for (var i = _regions.length - 1; i >= 0; i--) {
      final region = _regions[i];
      if (region.bounds.inflate(8).contains(imagePoint)) {
        _pushUndo();
        HapticFeedback.selectionClick();
        setState(() {
          if (region.category == PrivacyCategory.manual && region.enabled) {
            _regions.removeAt(i);
          } else {
            _regions[i] = region.copyWith(enabled: !region.enabled);
          }
        });
        return;
      }
    }

    if (_toolMode == _MaskToolMode.auto && _ocrResult != null) {
      for (final line in _ocrResult!.lines) {
        if (line.bounds.inflate(6).contains(imagePoint)) {
          _pushUndo();
          HapticFeedback.selectionClick();
          final limit = Rect.fromLTWH(
            0,
            0,
            _ocrResult!.imageWidth.toDouble(),
            _ocrResult!.imageHeight.toDouble(),
          );
          final pad = math.max(2.0, line.bounds.height * 0.1);
          final padded = Rect.fromLTRB(
            (line.bounds.left - pad).clamp(limit.left, limit.right),
            (line.bounds.top - pad).clamp(limit.top, limit.bottom),
            (line.bounds.right + pad).clamp(limit.left, limit.right),
            (line.bounds.bottom + pad).clamp(limit.top, limit.bottom),
          );
          setState(() {
            _regions.add(
              PrivacyRegion(
                id: 'manual_${_manualCounter++}',
                category: PrivacyCategory.manual,
                bounds: padded,
                preview: line.text,
              ),
            );
          });
          return;
        }
      }
    }
  }

  void _handleManualPanStart(Offset imagePoint) {
    setState(() {
      _dragStartImage = imagePoint;
      _draftImageRect = Rect.fromPoints(imagePoint, imagePoint);
    });
  }

  void _handleManualPanUpdate(Offset imagePoint, Size imageSize) {
    final start = _dragStartImage;
    if (start == null) return;
    final clamped = Offset(
      imagePoint.dx.clamp(0.0, imageSize.width),
      imagePoint.dy.clamp(0.0, imageSize.height),
    );
    setState(() {
      _draftImageRect = Rect.fromPoints(start, clamped);
    });
  }

  void _handleManualPanEnd() {
    final draft = _draftImageRect;
    setState(() {
      _dragStartImage = null;
      _draftImageRect = null;
    });
    if (draft == null || draft.width < 8 || draft.height < 8) return;
    _pushUndo();
    HapticFeedback.selectionClick();
    setState(() {
      _regions.add(
        PrivacyRegion(
          id: 'manual_${_manualCounter++}',
          category: PrivacyCategory.manual,
          bounds: draft,
        ),
      );
    });
  }

  void _cancelDraftBox() {
    if (!_isDrawingManualBox) return;
    setState(() {
      _dragStartImage = null;
      _draftImageRect = null;
    });
  }

  Future<void> _applyMask() async {
    final png = _normalizedPng;
    if (png == null || _applying) return;
    final activeRects = [
      for (final r in _regions)
        if (r.enabled) r.bounds,
    ];
    if (activeRects.isEmpty) return;

    setState(() => _applying = true);
    try {
      final rendered = await ImageMaskRenderer.render(
        imageBytes: png,
        rects: activeRects,
        style: _maskStyle,
        encodePng: widget.encodePng,
      );
      if (!mounted) return;
      Navigator.of(context).pop(ImagePrivacyMaskApplied(rendered));
    } catch (error, stackTrace) {
      if (!mounted) return;
      AppLogger.error(
        '应用隐私打码渲染失败',
        tag: 'PrivacyMask',
        error: error,
        stackTrace: stackTrace,
      );
      setState(() => _applying = false);
      ToastService.showError(S.current.imageMask_applyFailed);
    }
  }

  /// 仅将打码后的图片保存到相册 / 本地文件系统（NodeSeek 官方站禁用文件上传时的诚实回退）
  Future<void> _saveMaskedToGallery() async {
    final png = _normalizedPng;
    if (png == null || _applying) return;
    final activeRects = [
      for (final r in _regions)
        if (r.enabled) r.bounds,
    ];
    if (activeRects.isEmpty) return;

    setState(() => _applying = true);
    try {
      final rendered = await ImageMaskRenderer.render(
        imageBytes: png,
        rects: activeRects,
        style: _maskStyle,
        encodePng: widget.encodePng,
      );
      final base =
          widget.suggestedFilename ??
          'fluxseek_masked_${DateTime.now().millisecondsSinceEpoch}';
      final saved = await ScreenshotUtils.saveToGallery(
        rendered,
        filename: base,
      );
      if (!mounted) return;
      if (saved) {
        ToastService.showSuccess(
          S.current.readerEditorUx_imageMaskSavedToGallery,
        );
        if (widget.saveOnlyMode) {
          Navigator.of(context).pop(ImagePrivacyMaskSaved(base));
          return;
        }
      } else {
        ToastService.showError(S.current.readerEditorUx_imageMaskSaveFailed);
      }
      setState(() => _applying = false);
    } catch (error, stackTrace) {
      if (!mounted) return;
      AppLogger.error(
        '保存隐私打码图失败',
        tag: 'PrivacyMask',
        error: error,
        stackTrace: stackTrace,
      );
      setState(() => _applying = false);
      ToastService.showError(S.current.readerEditorUx_imageMaskSaveFailed);
    }
  }

  int get _enabledCount => _regions.where((r) => r.enabled).length;

  bool get _isScanning => _scanningQr || _scanningOcr;

  String _categoryLabel(BuildContext context, PrivacyCategory category) {
    final l10n = context.l10n;
    return switch (category) {
      PrivacyCategory.phone => l10n.imageMask_catPhone,
      PrivacyCategory.email => l10n.imageMask_catEmail,
      PrivacyCategory.idCard => l10n.imageMask_catIdCard,
      PrivacyCategory.bankCard => l10n.imageMask_catBankCard,
      PrivacyCategory.secret => l10n.imageMask_catSecret,
      PrivacyCategory.ipAddress => l10n.imageMask_catIp,
      PrivacyCategory.account => l10n.imageMask_catAccount,
      PrivacyCategory.qrCode => l10n.imageMask_catQrCode,
      PrivacyCategory.manual => l10n.imageMask_catManual,
    };
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final l10n = context.l10n;
    final enabledCount = _enabledCount;

    // 手动框选模式下拦截系统边缘返回手势，防止拖框误触退出；
    // 顶部返回按钮仍可直接关闭页面，未拖框时按系统返回先切回智能模式。
    return PopScope(
      canPop: !_isDrawingManualBox && _toolMode != _MaskToolMode.manual,
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) return;
        if (_isDrawingManualBox) {
          _cancelDraftBox();
          return;
        }
        if (_toolMode == _MaskToolMode.manual) {
          setState(() => _toolMode = _MaskToolMode.auto);
        }
      },
      child: CallbackShortcuts(
        bindings: {
          const SingleActivator(LogicalKeyboardKey.escape): () {
            if (_isDrawingManualBox) {
              _cancelDraftBox();
            } else {
              Navigator.of(context).pop();
            }
          },
        },
        child: Focus(
          autofocus: true,
          child: Scaffold(
            backgroundColor: theme.colorScheme.surface,
            appBar: AppBar(
              leading: IconButton(
                icon: const Icon(Symbols.arrow_back_rounded),
                onPressed: () => Navigator.of(context).pop(),
              ),
              title: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(l10n.imageMask_title),
                  if (!_initializing)
                    Text(
                      _isScanning
                          ? _scanningStatusText(l10n)
                          : l10n.imageMask_maskedCount(enabledCount),
                      style: theme.textTheme.labelSmall?.copyWith(
                        color: theme.colorScheme.onSurfaceVariant,
                      ),
                    ),
                ],
              ),
              actions: [
                IconButton(
                  tooltip: l10n.imageMask_undo,
                  onPressed: _undoStack.isEmpty || _applying ? null : _undo,
                  icon: const Icon(Symbols.undo_rounded),
                ),
                if (_regions.isNotEmpty)
                  IconButton(
                    tooltip: enabledCount > 0
                        ? l10n.imageMask_clearAll
                        : l10n.imageMask_selectAll,
                    onPressed: _applying ? null : _toggleAllDetected,
                    icon: Icon(
                      enabledCount > 0
                          ? Symbols.deselect_rounded
                          : Symbols.select_all_rounded,
                    ),
                  ),
                if (!widget.saveOnlyMode)
                  IconButton(
                    tooltip: l10n.readerEditorUx_imageMaskSaveLocal,
                    onPressed: enabledCount == 0 || _applying || _initializing
                        ? null
                        : _saveMaskedToGallery,
                    icon: const Icon(Symbols.save_alt_rounded),
                  ),
                Padding(
                  padding: const EdgeInsets.only(right: 12, left: 4),
                  child: FilledButton(
                    onPressed: enabledCount == 0 || _applying || _initializing
                        ? null
                        : (widget.saveOnlyMode
                              ? _saveMaskedToGallery
                              : _applyMask),
                    child: _applying
                        ? const SizedBox(
                            width: 16,
                            height: 16,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : Text(
                            widget.saveOnlyMode
                                ? l10n.readerEditorUx_imageMaskSaveLocal
                                : l10n.imageMask_apply,
                          ),
                  ),
                ),
              ],
            ),
            body: Column(
              children: [
                if (widget.saveOnlyMode)
                  Container(
                    width: double.infinity,
                    color: theme.colorScheme.secondaryContainer.withValues(
                      alpha: 0.72,
                    ),
                    padding: const EdgeInsets.symmetric(
                      horizontal: 14,
                      vertical: 8,
                    ),
                    child: Row(
                      children: [
                        Icon(
                          Symbols.save_alt_rounded,
                          size: 16,
                          color: theme.colorScheme.onSecondaryContainer,
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            l10n.readerEditorUx_imageMaskSaveOnlyHint,
                            style: theme.textTheme.bodySmall?.copyWith(
                              color: theme.colorScheme.onSecondaryContainer,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                if (_ocrNativeUnavailable)
                  _buildUnavailableBanner(context)
                else if (_ocrModelMissing || _downloadingOcr)
                  _buildOcrBanner(context),
                Expanded(
                  child: Container(
                    width: double.infinity,
                    color: const Color(0xFF0E1014),
                    child: _initializing || _decodedImage == null
                        ? const Center(
                            child: LoadingSpinner(color: Colors.white),
                          )
                        : _buildInteractiveCanvas(context),
                  ),
                ),
                _buildBottomDock(context),
              ],
            ),
          ),
        ),
      ),
    );
  }

  String _scanningStatusText(AppLocalizations l10n) {
    final ocr = _ocrProgress;
    if (_scanningOcr && ocr != null) {
      if (ocr.stage == OcrStage.detecting) {
        return l10n.imageMask_detectingText;
      }
      if (ocr.stage == OcrStage.recognizing && ocr.total > 0) {
        return l10n.imageMask_recognizingProgress(ocr.completed, ocr.total);
      }
      return l10n.imageMask_scanning;
    }
    if (_scanningQr && !_scanningOcr) {
      return l10n.imageMask_scanningQr;
    }
    return l10n.imageMask_scanning;
  }

  Widget _buildUnavailableBanner(BuildContext context) {
    final theme = Theme.of(context);
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
      color: theme.colorScheme.surfaceContainerHighest,
      child: Row(
        children: [
          Icon(
            Symbols.info_rounded,
            size: 18,
            color: theme.colorScheme.onSurfaceVariant,
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              context.l10n.imageMask_ocrUnavailableHint,
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildOcrBanner(BuildContext context) {
    final theme = Theme.of(context);
    final l10n = context.l10n;
    final totalMiB = (OcrModelStore.downloadBytes / 1048576).toStringAsFixed(1);
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
      color: theme.colorScheme.secondaryContainer.withValues(alpha: 0.65),
      child: _downloadingOcr
          ? Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    const SizedBox(
                      width: 16,
                      height: 16,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        _downloadProgress == null
                            ? l10n.imageMask_downloadingOcr
                            : '${l10n.imageMask_downloadingOcr} · ${(_downloadProgress! * 100).round()}%',
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: theme.colorScheme.onSecondaryContainer,
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 6),
                LinearProgressIndicator(value: _downloadProgress),
              ],
            )
          : Row(
              children: [
                Icon(
                  Symbols.info_rounded,
                  size: 18,
                  color: theme.colorScheme.onSecondaryContainer,
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    '${l10n.imageMask_ocrNotDownloadedHint}（$totalMiB MiB）',
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: theme.colorScheme.onSecondaryContainer,
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                FilledButton.tonal(
                  onPressed: _downloadAndScanOcr,
                  style: FilledButton.styleFrom(
                    visualDensity: VisualDensity.compact,
                    padding: const EdgeInsets.symmetric(horizontal: 12),
                  ),
                  child: Text(l10n.imageMask_downloadOcrAction),
                ),
              ],
            ),
    );
  }

  Widget _buildInteractiveCanvas(BuildContext context) {
    final image = _decodedImage!;
    final imageSize = Size(image.width.toDouble(), image.height.toDouble());
    final accentColor = Theme.of(context).colorScheme.primary;

    return LayoutBuilder(
      builder: (context, constraints) {
        final fitted = applyBoxFit(
          BoxFit.contain,
          imageSize,
          constraints.biggest,
        );
        final displaySize = fitted.destination;
        final scale = displaySize.width / imageSize.width;

        Offset toImage(Offset local) => Offset(
          (local.dx / scale).clamp(0.0, imageSize.width),
          (local.dy / scale).clamp(0.0, imageSize.height),
        );

        Rect toDisplay(Rect r) => Rect.fromLTRB(
          r.left * scale,
          r.top * scale,
          r.right * scale,
          r.bottom * scale,
        );

        final canDraw = _toolMode == _MaskToolMode.manual && !_applying;

        Widget canvasContent = Stack(
          fit: StackFit.expand,
          children: [
            RawImage(
              image: image,
              fit: BoxFit.fill,
              filterQuality: FilterQuality.medium,
            ),
            if (_maskStyle == PrivacyMaskStyle.blur)
              for (final region in _regions)
                if (region.enabled) _buildBlurOverlay(toDisplay(region.bounds)),
            CustomPaint(
              painter: _PrivacyOverlayPainter(
                regions: _regions,
                ocrLines: _toolMode == _MaskToolMode.auto
                    ? (_ocrResult?.lines ?? const [])
                    : const [],
                draftRect: _draftImageRect,
                scale: scale,
                style: _maskStyle,
                accentColor: accentColor,
                mosaicImage: _mosaicPreviewImage,
              ),
            ),
          ],
        );

        if (canDraw) {
          canvasContent = RawGestureDetector(
            behavior: HitTestBehavior.opaque,
            gestures: <Type, GestureRecognizerFactory>{
              _EagerPanGestureRecognizer:
                  GestureRecognizerFactoryWithHandlers<
                    _EagerPanGestureRecognizer
                  >(
                    () => _EagerPanGestureRecognizer(debugOwner: this),
                    (instance) {
                      instance.onStart = (d) {
                        _handleManualPanStart(toImage(d.localPosition));
                      };
                      instance.onUpdate = (d) {
                        _handleManualPanUpdate(
                          toImage(d.localPosition),
                          imageSize,
                        );
                      };
                      instance.onEnd = (_) {
                        _handleManualPanEnd();
                      };
                      instance.onCancel = _cancelDraftBox;
                    },
                  ),
              TapGestureRecognizer:
                  GestureRecognizerFactoryWithHandlers<TapGestureRecognizer>(
                    () => TapGestureRecognizer(debugOwner: this),
                    (instance) {
                      instance.onTapUp = (d) =>
                          _handleCanvasTap(toImage(d.localPosition));
                    },
                  ),
            },
            child: canvasContent,
          );
        } else {
          canvasContent = GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTapUp: _applying
                ? null
                : (details) => _handleCanvasTap(toImage(details.localPosition)),
            child: canvasContent,
          );
        }

        final canvas = Center(
          child: SizedBox(
            width: displaySize.width,
            height: displaySize.height,
            child: canvasContent,
          ),
        );

        return Stack(
          fit: StackFit.expand,
          children: [
            InteractiveViewer(
              transformationController: _transformController,
              minScale: 1.0,
              maxScale: 4.0,
              panEnabled: _toolMode == _MaskToolMode.auto,
              scaleEnabled: _toolMode == _MaskToolMode.auto,
              child: canvas,
            ),
            if (_isScanning)
              Positioned(
                top: 12,
                left: 0,
                right: 0,
                child: Center(
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 14,
                      vertical: 8,
                    ),
                    decoration: BoxDecoration(
                      color: Colors.black.withValues(alpha: 0.72),
                      borderRadius: BorderRadius.circular(20),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const SizedBox(
                          width: 14,
                          height: 14,
                          child: CircularProgressIndicator(
                            strokeWidth: 2,
                            color: Colors.white,
                          ),
                        ),
                        const SizedBox(width: 8),
                        Text(
                          _scanningStatusText(context.l10n),
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 12,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
          ],
        );
      },
    );
  }

  Widget _buildBlurOverlay(Rect rect) {
    final radius = math.min(6.0, math.min(rect.width, rect.height) * 0.18);
    return Positioned.fromRect(
      rect: rect,
      child: ClipRRect(
        borderRadius: BorderRadius.circular(radius),
        child: BackdropFilter(
          filter: ui.ImageFilter.blur(sigmaX: 9, sigmaY: 9),
          child: ColoredBox(color: Colors.black.withValues(alpha: 0.08)),
        ),
      ),
    );
  }

  Widget _buildBottomDock(BuildContext context) {
    final theme = Theme.of(context);
    final l10n = context.l10n;

    final categoryCounts = <PrivacyCategory, ({int total, int enabled})>{};
    for (final r in _regions) {
      final prev = categoryCounts[r.category] ?? (total: 0, enabled: 0);
      categoryCounts[r.category] = (
        total: prev.total + 1,
        enabled: prev.enabled + (r.enabled ? 1 : 0),
      );
    }

    return Material(
      color: theme.colorScheme.surfaceContainerLow,
      child: SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (categoryCounts.isNotEmpty) ...[
                SizedBox(
                  height: 36,
                  child: ListView(
                    scrollDirection: Axis.horizontal,
                    children: [
                      for (final entry in categoryCounts.entries)
                        Padding(
                          padding: const EdgeInsets.only(right: 8),
                          child: FilterChip(
                            selected: entry.value.enabled > 0,
                            visualDensity: VisualDensity.compact,
                            label: Text(
                              '${_categoryLabel(context, entry.key)} ${entry.value.enabled}/${entry.value.total}',
                            ),
                            onSelected: _applying
                                ? null
                                : (_) => _toggleCategory(entry.key),
                          ),
                        ),
                    ],
                  ),
                ),
                const SizedBox(height: 10),
              ],
              Wrap(
                spacing: 12,
                runSpacing: 8,
                alignment: WrapAlignment.spaceBetween,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  SegmentedButton<_MaskToolMode>(
                    showSelectedIcon: false,
                    segments: [
                      ButtonSegment(
                        value: _MaskToolMode.auto,
                        icon: const Icon(Symbols.touch_app_rounded, size: 16),
                        label: Text(l10n.imageMask_modeAuto),
                      ),
                      ButtonSegment(
                        value: _MaskToolMode.manual,
                        icon: const Icon(Symbols.crop_free_rounded, size: 16),
                        label: Text(l10n.imageMask_modeManual),
                      ),
                    ],
                    selected: {_toolMode},
                    onSelectionChanged: (values) {
                      setState(() => _toolMode = values.first);
                    },
                  ),
                  SegmentedButton<PrivacyMaskStyle>(
                    showSelectedIcon: false,
                    segments: [
                      ButtonSegment(
                        value: PrivacyMaskStyle.mosaic,
                        label: Text(l10n.imageMask_styleMosaic),
                      ),
                      ButtonSegment(
                        value: PrivacyMaskStyle.blur,
                        label: Text(l10n.imageMask_styleBlur),
                      ),
                      ButtonSegment(
                        value: PrivacyMaskStyle.solid,
                        label: Text(l10n.imageMask_styleSolid),
                      ),
                    ],
                    selected: {_maskStyle},
                    onSelectionChanged: (values) {
                      setState(() => _maskStyle = values.first);
                    },
                  ),
                ],
              ),
              const SizedBox(height: 8),
              Text(
                _toolMode == _MaskToolMode.manual
                    ? l10n.imageMask_hintManual
                    : (_regions.isEmpty && !_isScanning
                          ? l10n.imageMask_noneFound
                          : l10n.imageMask_hintAuto),
                style: theme.textTheme.bodySmall?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _PrivacyOverlayPainter extends CustomPainter {
  const _PrivacyOverlayPainter({
    required this.regions,
    required this.ocrLines,
    required this.draftRect,
    required this.scale,
    required this.style,
    required this.accentColor,
    required this.mosaicImage,
  });

  final List<PrivacyRegion> regions;
  final List<OcrTextLine> ocrLines;
  final Rect? draftRect;
  final double scale;
  final PrivacyMaskStyle style;
  final Color accentColor;
  final ui.Image? mosaicImage;

  Rect _scaled(Rect r) => Rect.fromLTRB(
    r.left * scale,
    r.top * scale,
    r.right * scale,
    r.bottom * scale,
  );

  @override
  void paint(Canvas canvas, Size size) {
    if (ocrLines.isNotEmpty) {
      final linePaint = Paint()
        ..color = Colors.white.withValues(alpha: 0.16)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1;
      for (final line in ocrLines) {
        final rect = _scaled(line.bounds);
        canvas.drawRRect(
          RRect.fromRectAndRadius(rect, const Radius.circular(3)),
          linePaint,
        );
      }
    }

    for (final region in regions) {
      final rect = _scaled(region.bounds);
      final radius = math.min(6.0, math.min(rect.width, rect.height) * 0.18);
      final rrect = RRect.fromRectAndRadius(rect, Radius.circular(radius));

      if (region.enabled) {
        switch (style) {
          case PrivacyMaskStyle.mosaic:
            _paintMosaicPreview(canvas, size, rect);
          case PrivacyMaskStyle.solid:
            canvas.drawRRect(rrect, Paint()..color = const Color(0xFF1E2026));
          case PrivacyMaskStyle.blur:
            break;
        }
        final isMosaic = style == PrivacyMaskStyle.mosaic;
        canvas.drawRRect(
          rrect,
          Paint()
            ..color = accentColor.withValues(alpha: isMosaic ? 0.45 : 0.9)
            ..style = PaintingStyle.stroke
            ..strokeWidth = isMosaic ? 1.0 : 1.6,
        );
      } else {
        canvas.drawRRect(
          rrect,
          Paint()..color = accentColor.withValues(alpha: 0.12),
        );
        canvas.drawRRect(
          rrect,
          Paint()
            ..color = accentColor.withValues(alpha: 0.55)
            ..style = PaintingStyle.stroke
            ..strokeWidth = 1.2,
        );
      }
    }

    if (draftRect != null && !draftRect!.isEmpty) {
      final rect = _scaled(draftRect!);
      final rrect = RRect.fromRectAndRadius(rect, const Radius.circular(4));
      canvas.drawRRect(
        rrect,
        Paint()..color = accentColor.withValues(alpha: 0.25),
      );
      canvas.drawRRect(
        rrect,
        Paint()
          ..color = accentColor
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2,
      );
    }
  }

  void _paintMosaicPreview(Canvas canvas, Size canvasSize, Rect rect) {
    canvas.save();
    canvas.clipRect(rect);
    final mosaic = mosaicImage;
    if (mosaic != null) {
      canvas.drawImageRect(
        mosaic,
        Rect.fromLTWH(0, 0, mosaic.width.toDouble(), mosaic.height.toDouble()),
        Offset.zero & canvasSize,
        Paint()..filterQuality = FilterQuality.none,
      );
    } else {
      final cell = math
          .max(5.0, math.min(rect.width, rect.height) * 0.25)
          .clamp(5.0, 12.0);
      final lightPaint = Paint()..color = const Color(0xD9D8DCE4);
      final midPaint = Paint()..color = const Color(0xD99BA2AE);
      var row = 0;
      for (var y = rect.top; y < rect.bottom; y += cell) {
        var col = 0;
        for (var x = rect.left; x < rect.right; x += cell) {
          canvas.drawRect(
            Rect.fromLTWH(
              x,
              y,
              math.min(cell, rect.right - x),
              math.min(cell, rect.bottom - y),
            ),
            (row + col).isEven ? lightPaint : midPaint,
          );
          col++;
        }
        row++;
      }
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant _PrivacyOverlayPainter oldDelegate) => true;
}
