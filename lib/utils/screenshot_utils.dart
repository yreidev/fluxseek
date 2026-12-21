import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:file_selector/file_selector.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';
import 'package:gal/gal.dart';
import 'package:mime/mime.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import 'platform_utils.dart';
import 'share_utils.dart';

/// 单个分块截图的逻辑坐标矩形与目标像素高度。
class ScreenshotChunkPlan {
  const ScreenshotChunkPlan({
    required this.index,
    required this.logicalBounds,
    required this.expectedPixelHeight,
  });

  final int index;
  final Rect logicalBounds;
  final int expectedPixelHeight;
}

/// Widget 截图工具类
class ScreenshotUtils {
  ScreenshotUtils._();

  /// GPU 最大纹理尺寸安全上限（保守值，兼容低端设备）
  static const int maxTextureSize = 4096;

  /// 单块 RGBA 像素预算上限（防止超宽图单块占满内存）
  static const int maxChunkPixels = 4096 * 1024;

  /// 根据逻辑尺寸与像素比规划分块截图区间（纯函数，便于单元测试）。
  static List<ScreenshotChunkPlan> planCaptureChunks({
    required double widgetWidth,
    required double widgetHeight,
    required double pixelRatio,
    int textureLimit = maxTextureSize,
    int chunkPixelBudget = maxChunkPixels,
  }) {
    if (widgetWidth <= 0 || widgetHeight <= 0 || pixelRatio <= 0) {
      return const [];
    }
    final totalPixelWidth = math.max(1, (widgetWidth * pixelRatio).ceil());
    final maxHeightByTexture = (textureLimit / pixelRatio).floorToDouble();
    final maxHeightByBudget =
        (chunkPixelBudget / totalPixelWidth / pixelRatio).floorToDouble();
    final rawChunkLogicalHeight = math.min(
      maxHeightByTexture,
      maxHeightByBudget,
    );
    final chunkLogicalHeight = math.max(1.0, rawChunkLogicalHeight);

    final chunks = <ScreenshotChunkPlan>[];
    var top = 0.0;
    var index = 0;
    while (top < widgetHeight) {
      final height = math.min(chunkLogicalHeight, widgetHeight - top);
      final isLast = top + height >= widgetHeight - 1e-6;
      final expectedPxH = isLast
          ? math.max(1, (widgetHeight * pixelRatio).ceil() - (top * pixelRatio).round())
          : math.max(1, (height * pixelRatio).ceil());
      chunks.add(
        ScreenshotChunkPlan(
          index: index++,
          logicalBounds: Rect.fromLTWH(0, top, widgetWidth, height),
          expectedPixelHeight: expectedPxH,
        ),
      );
      top += height;
    }
    return chunks;
  }

  /// 截取 Widget 为图片字节
  /// [key] - Widget 的 GlobalKey（需要包裹在 RepaintBoundary 中）
  /// [pixelRatio] - 像素比率，默认 2.0
  ///
  /// 内部自动判断：纹理尺寸未超限时直接截图；超限时走分块渲染 + 后台 isolate
  /// 流式分块 PNG 编码（仅在内存中保留单块 RGBA 数据，显著降低峰值内存与主线程掉帧），
  /// 始终保持原始 pixelRatio。
  static Future<Uint8List?> captureWidget(
    GlobalKey key, {
    double pixelRatio = 2.0,
  }) async {
    try {
      final boundary =
          key.currentContext?.findRenderObject() as RenderRepaintBoundary?;
      if (boundary == null) {
        debugPrint('[ScreenshotUtils] RenderRepaintBoundary not found');
        return null;
      }

      final widgetWidth = boundary.size.width;
      final widgetHeight = boundary.size.height;
      if (widgetWidth <= 0 || widgetHeight <= 0) {
        debugPrint('[ScreenshotUtils] boundary has empty size');
        return null;
      }

      final textureWidth = widgetWidth * pixelRatio;
      final textureHeight = widgetHeight * pixelRatio;

      if (textureWidth <= maxTextureSize && textureHeight <= maxTextureSize) {
        debugPrint(
          '[ScreenshotUtils] 直接截图 (${widgetWidth}x$widgetHeight @ $pixelRatio)',
        );
        return await _captureDirectly(boundary, pixelRatio);
      }

      debugPrint(
        '[ScreenshotUtils] 分块截图+流式编码 (${widgetWidth}x$widgetHeight @ $pixelRatio)',
      );
      return await _captureInChunks(boundary, pixelRatio);
    } catch (e) {
      debugPrint('[ScreenshotUtils] captureWidget error: $e');
      return null;
    }
  }

  /// 直接截图（用于纹理尺寸不超限的情况）
  static Future<Uint8List?> _captureDirectly(
    RenderRepaintBoundary boundary,
    double pixelRatio,
  ) async {
    final image = await boundary.toImage(pixelRatio: pixelRatio);
    try {
      final byteData = await image.toByteData(format: ui.ImageByteFormat.png);
      if (byteData == null) {
        debugPrint('[ScreenshotUtils] Failed to get byte data');
        return null;
      }
      return byteData.buffer.asUint8List();
    } finally {
      image.dispose();
    }
  }

  /// 分块截图并流式发送给后台 isolate 做 zlib PNG 编码。
  ///
  /// 相比旧版一次性创建整张 `img.Image` 并在主线程 `encodePng`：
  /// - 任意时刻仅持有单个分块纹理与 RGBA 字节，峰值内存大幅下降；
  /// - zlib 压缩与 PNG 封包全部在后台 isolate 执行，避免长图导出卡死 UI。
  static Future<Uint8List?> _captureInChunks(
    RenderRepaintBoundary boundary,
    double pixelRatio,
  ) async {
    // ignore: invalid_use_of_protected_member
    final layer = boundary.layer;
    if (layer is! OffsetLayer) {
      debugPrint('[ScreenshotUtils] layer is not OffsetLayer');
      return null;
    }

    final widgetWidth = boundary.size.width;
    final widgetHeight = boundary.size.height;
    final chunks = planCaptureChunks(
      widgetWidth: widgetWidth,
      widgetHeight: widgetHeight,
      pixelRatio: pixelRatio,
    );
    if (chunks.isEmpty) return null;

    final totalPixelWidth = (widgetWidth * pixelRatio).ceil();
    final totalPixelHeight = (widgetHeight * pixelRatio).ceil();

    debugPrint('[ScreenshotUtils] 分块流式编码: ${chunks.length} 块 (${totalPixelWidth}x$totalPixelHeight)');

    final encoder = await _StreamingPngIsolate.start(
      width: totalPixelWidth,
      height: totalPixelHeight,
    );
    try {
      for (final chunk in chunks) {
        final chunkImage = await layer.toImage(
          chunk.logicalBounds,
          pixelRatio: pixelRatio,
        );
        try {
          final byteData = await chunkImage.toByteData(
            format: ui.ImageByteFormat.rawRgba,
          );
          if (byteData == null) continue;
          final rgbaBytes = byteData.buffer.asUint8List(
            byteData.offsetInBytes,
            byteData.lengthInBytes,
          );
          await encoder.addChunk(
            rgba: rgbaBytes,
            chunkWidth: chunkImage.width,
            chunkHeight: chunkImage.height,
          );
        } finally {
          chunkImage.dispose();
        }
      }
      return await encoder.finish();
    } catch (_) {
      encoder.abort();
      rethrow;
    }
  }

  /// 将多块 RGBA 像素数据按顺序流式编码为合法 PNG（纯 Dart，供单元测试与后台 isolate 共用）。
  static Uint8List encodeRgbaChunksToPng({
    required int width,
    required int height,
    required Iterable<({Uint8List rgba, int chunkWidth, int chunkHeight})> chunks,
    int compressionLevel = 6,
  }) {
    final encoder = _StreamingPngEncoder(
      width: width,
      height: height,
      compressionLevel: compressionLevel,
    );
    for (final chunk in chunks) {
      encoder.addChunk(
        rgba: chunk.rgba,
        chunkWidth: chunk.chunkWidth,
        chunkHeight: chunk.chunkHeight,
      );
    }
    return encoder.finish();
  }

  /// 跨平台保存图片字节（移动端走系统相册 `gal`，桌面端走 `file_selector` 另存为）。
  static Future<bool> saveToGallery(Uint8List bytes, {String? filename}) async {
    if (bytes.isEmpty) return false;
    final baseName =
        filename ?? 'fluxseek_share_${DateTime.now().millisecondsSinceEpoch}';
    final ext = detectImageExtension(bytes) ?? 'png';
    final fullName = baseName.contains('.') ? baseName : '$baseName.$ext';

    if (PlatformUtils.isDesktop) {
      return _saveDesktopFile(bytes, fullName, ext);
    }
    return _saveMobileGallery(bytes, fullName);
  }

  static Future<bool> _saveDesktopFile(
    Uint8List bytes,
    String fileName,
    String ext,
  ) async {
    try {
      final location = await getSaveLocation(
        suggestedName: fileName,
        acceptedTypeGroups: [
          XTypeGroup(
            label: 'Images',
            extensions: <String>{ext, 'png', 'jpg', 'jpeg', 'webp', 'gif', 'avif'}
                .toList(),
          ),
        ],
      );
      if (location == null) return false;
      await File(location.path).writeAsBytes(bytes);
      return true;
    } catch (e) {
      debugPrint('[ScreenshotUtils] desktop save error: $e');
      return false;
    }
  }

  static Future<bool> _saveMobileGallery(
    Uint8List bytes,
    String fileName,
  ) async {
    Directory? stagingDir;
    try {
      final hasAccess = await Gal.hasPermission();
      if (!hasAccess) {
        final granted = await Gal.requestPermission();
        if (!granted) return false;
      }

      if (defaultTargetPlatform == TargetPlatform.android) {
        // Android 走临时文件接口，避免 Commons Imaging 误判动图/AVIF 容器。
        final tempDir = await getTemporaryDirectory();
        stagingDir = await tempDir.createTemp('fluxseek_save_');
        final file = File(p.join(stagingDir.path, fileName));
        await file.writeAsBytes(bytes);
        await Gal.putImage(file.path);
      } else {
        await Gal.putImageBytes(bytes, name: fileName);
      }
      return true;
    } on GalException catch (e) {
      debugPrint(
        '[ScreenshotUtils] saveToGallery GalException: ${e.type.message}',
      );
      return false;
    } catch (e) {
      debugPrint('[ScreenshotUtils] saveToGallery error: $e');
      return false;
    } finally {
      try {
        await stagingDir?.delete(recursive: true);
      } catch (_) {}
    }
  }

  /// 根据文件头 magic bytes 识别图片真实后缀（覆盖 AVIF / avis）。
  static String? detectImageExtension(Uint8List bytes) {
    if (bytes.length >= 12 &&
        bytes[4] == 0x66 && // f
        bytes[5] == 0x74 && // t
        bytes[6] == 0x79 && // y
        bytes[7] == 0x70) {
      // p
      final brand = String.fromCharCodes(bytes.sublist(8, 12));
      if (brand == 'avif' || brand == 'avis') return 'avif';
    }
    return switch (lookupMimeType('', headerBytes: bytes)) {
      'image/gif' => 'gif',
      'image/jpeg' => 'jpg',
      'image/png' => 'png',
      'image/webp' => 'webp',
      'image/heic' => 'heic',
      'image/tiff' => 'tiff',
      _ => null,
    };
  }

  /// 计算 PNG 块校验用的标准 CRC-32。
  @visibleForTesting
  static int crc32(List<int> data) => _crc32(data);

  /// 分享图片
  static Future<void> shareImage(Uint8List bytes, {String? filename}) async {
    try {
      final tempDir = await getTemporaryDirectory();
      final name =
          filename ?? 'fluxseek_share_${DateTime.now().millisecondsSinceEpoch}';
      final file = File('${tempDir.path}/$name.png');
      await file.writeAsBytes(bytes);

      final xFile = XFile(file.path, mimeType: 'image/png');
      await ShareUtils.shareOrSaveFile(xFile);
    } catch (e) {
      debugPrint('[ScreenshotUtils] shareImage error: $e');
      rethrow;
    }
  }
}

/// 后台 isolate 中的流式 PNG 编码器会话。
class _StreamingPngIsolate {
  _StreamingPngIsolate._(this._commandPort, this._responsePort);

  final SendPort _commandPort;
  final ReceivePort _responsePort;
  final Completer<Uint8List> _resultCompleter = Completer<Uint8List>();
  Completer<void>? _ackCompleter;
  StreamSubscription<dynamic>? _sub;
  bool _closed = false;

  static Future<_StreamingPngIsolate> start({
    required int width,
    required int height,
  }) async {
    final handshake = ReceivePort();
    final responsePort = ReceivePort();
    await Isolate.spawn(
      _isolateEntry,
      _PngIsolateInit(
        width: width,
        height: height,
        handshakePort: handshake.sendPort,
        replyPort: responsePort.sendPort,
      ),
      debugName: 'fluxseek-png-encoder',
    );
    final commandPort = await handshake.first as SendPort;
    handshake.close();

    final session = _StreamingPngIsolate._(commandPort, responsePort);
    session._sub = responsePort.listen((message) {
      if (message is _PngAck) {
        session._ackCompleter?.complete();
        session._ackCompleter = null;
      } else if (message is TransferableTypedData) {
        if (!session._resultCompleter.isCompleted) {
          session._resultCompleter.complete(
            message.materialize().asUint8List(),
          );
        }
        session._cleanup();
      } else if (message is _PngError) {
        final error = StateError(message.message);
        session._ackCompleter?.completeError(error);
        session._ackCompleter = null;
        if (!session._resultCompleter.isCompleted) {
          session._resultCompleter.completeError(error);
        }
        session._cleanup();
      }
    });
    return session;
  }

  Future<void> addChunk({
    required Uint8List rgba,
    required int chunkWidth,
    required int chunkHeight,
  }) async {
    if (_closed) return;
    final ack = Completer<void>();
    _ackCompleter = ack;
    _commandPort.send(
      _PngChunkMsg(
        data: TransferableTypedData.fromList([rgba]),
        chunkWidth: chunkWidth,
        chunkHeight: chunkHeight,
      ),
    );
    // 等待当前块处理完成再继续抓下一块，严格控制峰值内存。
    await ack.future;
  }

  Future<Uint8List> finish() async {
    if (!_closed) {
      _commandPort.send(const _PngFinishMsg());
    }
    return _resultCompleter.future;
  }

  void abort() {
    if (!_closed) {
      _commandPort.send(const _PngAbortMsg());
      _cleanup();
    }
  }

  void _cleanup() {
    if (_closed) return;
    _closed = true;
    _sub?.cancel();
    _responsePort.close();
  }

  static void _isolateEntry(_PngIsolateInit init) {
    final inbox = ReceivePort();
    init.handshakePort.send(inbox.sendPort);
    final encoder = _StreamingPngEncoder(
      width: init.width,
      height: init.height,
    );

    inbox.listen((message) {
      try {
        if (message is _PngChunkMsg) {
          final bytes = message.data.materialize().asUint8List();
          encoder.addChunk(
            rgba: bytes,
            chunkWidth: message.chunkWidth,
            chunkHeight: message.chunkHeight,
          );
          init.replyPort.send(const _PngAck());
        } else if (message is _PngFinishMsg) {
          final png = encoder.finish();
          init.replyPort.send(TransferableTypedData.fromList([png]));
          inbox.close();
        } else if (message is _PngAbortMsg) {
          encoder.abort();
          inbox.close();
        }
      } catch (e) {
        init.replyPort.send(_PngError(e.toString()));
        inbox.close();
      }
    });
  }
}

class _PngIsolateInit {
  const _PngIsolateInit({
    required this.width,
    required this.height,
    required this.handshakePort,
    required this.replyPort,
  });

  final int width;
  final int height;
  final SendPort handshakePort;
  final SendPort replyPort;
}

class _PngChunkMsg {
  const _PngChunkMsg({
    required this.data,
    required this.chunkWidth,
    required this.chunkHeight,
  });

  final TransferableTypedData data;
  final int chunkWidth;
  final int chunkHeight;
}

class _PngFinishMsg {
  const _PngFinishMsg();
}

class _PngAbortMsg {
  const _PngAbortMsg();
}

class _PngAck {
  const _PngAck();
}

class _PngError {
  const _PngError(this.message);
  final String message;
}

/// 纯 Dart 分块流式 RGBA8888 → PNG 编码器（单遍 zlib 压缩，无需整图 RGBA 画布）。
class _StreamingPngEncoder {
  _StreamingPngEncoder({
    required this.width,
    required this.height,
    int compressionLevel = 6,
  }) : assert(width > 0 && height > 0) {
    final zlibCodec = ZLibCodec(level: compressionLevel);
    _zlibSink = zlibCodec.encoder.startChunkedConversion(
      _BytesSink(_compressedData),
    );
    _rowBuffer = Uint8List(1 + width * 4);
  }

  final int width;
  final int height;
  final BytesBuilder _compressedData = BytesBuilder(copy: false);
  late final ByteConversionSink _zlibSink;
  late final Uint8List _rowBuffer;
  int _rowsWritten = 0;
  bool _closed = false;

  void addChunk({
    required Uint8List rgba,
    required int chunkWidth,
    required int chunkHeight,
  }) {
    if (_closed || _rowsWritten >= height) return;
    final srcRowBytes = chunkWidth * 4;
    final copyBytes = math.min(chunkWidth, width) * 4;
    final needPad = copyBytes < width * 4;
    final rowsToWrite = math.min(chunkHeight, height - _rowsWritten);

    for (var y = 0; y < rowsToWrite; y++) {
      final srcOffset = y * srcRowBytes;
      if (srcOffset + copyBytes > rgba.length) break;
      _rowBuffer[0] = 0; // PNG Filter type 0 (None)
      _rowBuffer.setRange(1, 1 + copyBytes, rgba, srcOffset);
      if (needPad) {
        _rowBuffer.fillRange(1 + copyBytes, _rowBuffer.length, 0);
      }
      // 拷贝单行送入 zlib 流，允许 _rowBuffer 在下一行立即复用。
      _zlibSink.add(Uint8List.fromList(_rowBuffer));
      _rowsWritten++;
    }
  }

  Uint8List finish() {
    if (!_closed) {
      // 若由于浮点舍入导致写入行数少于声明高度，补透明空行确保 PNG 结构严格合法。
      if (_rowsWritten < height) {
        _rowBuffer.fillRange(0, _rowBuffer.length, 0);
        final emptyRow = Uint8List.fromList(_rowBuffer);
        while (_rowsWritten < height) {
          _zlibSink.add(emptyRow);
          _rowsWritten++;
        }
      }
      _zlibSink.close();
      _closed = true;
    }

    final idat = _compressedData.takeBytes();
    final out = BytesBuilder(copy: false);
    // PNG 文件签名
    out.add(const [137, 80, 78, 71, 13, 10, 26, 10]);

    // IHDR 块
    final ihdr = ByteData(13)
      ..setUint32(0, width, Endian.big)
      ..setUint32(4, height, Endian.big)
      ..setUint8(8, 8) // bit depth
      ..setUint8(9, 6) // RGBA
      ..setUint8(10, 0) // compression
      ..setUint8(11, 0) // filter
      ..setUint8(12, 0); // interlace
    _writeChunk(out, const [0x49, 0x48, 0x44, 0x52], ihdr.buffer.asUint8List());

    // IDAT 块（按 64 KiB 切分，兼容严格解析器）
    const idatType = [0x49, 0x44, 0x41, 0x54];
    const maxChunkSize = 65536;
    for (var offset = 0; offset < idat.length; offset += maxChunkSize) {
      final end = math.min(offset + maxChunkSize, idat.length);
      _writeChunk(
        out,
        idatType,
        Uint8List.sublistView(idat, offset, end),
      );
    }

    // IEND 块
    _writeChunk(out, const [0x49, 0x45, 0x4E, 0x44], const []);
    return out.takeBytes();
  }

  void abort() {
    if (_closed) return;
    _zlibSink.close();
    _closed = true;
  }

  static void _writeChunk(
    BytesBuilder out,
    List<int> type,
    List<int> data,
  ) {
    final len = ByteData(4)..setUint32(0, data.length, Endian.big);
    out.add(len.buffer.asUint8List());
    out.add(type);
    if (data.isNotEmpty) out.add(data);

    final crc = _crc32Parts(type, data);
    final crcBytes = ByteData(4)..setUint32(0, crc, Endian.big);
    out.add(crcBytes.buffer.asUint8List());
  }
}

class _BytesSink implements Sink<List<int>> {
  _BytesSink(this._builder);
  final BytesBuilder _builder;

  @override
  void add(List<int> data) => _builder.add(data);

  @override
  void close() {}
}

final Uint32List _crcTable = () {
  final table = Uint32List(256);
  for (var n = 0; n < 256; n++) {
    var c = n;
    for (var k = 0; k < 8; k++) {
      c = (c & 1) != 0 ? (0xEDB88320 ^ (c >>> 1)) : (c >>> 1);
    }
    table[n] = c;
  }
  return table;
}();

int _crc32(List<int> data) => _crc32Parts(data, const []);

int _crc32Parts(List<int> type, List<int> data) {
  var c = 0xFFFFFFFF;
  for (var i = 0; i < type.length; i++) {
    c = _crcTable[(c ^ type[i]) & 0xFF] ^ (c >>> 8);
  }
  for (var i = 0; i < data.length; i++) {
    c = _crcTable[(c ^ data[i]) & 0xFF] ^ (c >>> 8);
  }
  return (c ^ 0xFFFFFFFF) & 0xFFFFFFFF;
}
