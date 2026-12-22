import 'dart:async';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/painting.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fluxseek/services/avif_image_provider.dart';
import 'package:fluxseek/utils/scroll_busy_signal.dart';

Future<ui.Image> _createSolidImage({int width = 16, int height = 16}) async {
  final recorder = ui.PictureRecorder();
  final canvas = ui.Canvas(recorder);
  canvas.drawRect(
    ui.Rect.fromLTWH(0, 0, width.toDouble(), height.toDouble()),
    ui.Paint()..color = const ui.Color(0xFF3366FF),
  );
  final picture = recorder.endRecording();
  try {
    return await picture.toImage(width, height);
  } finally {
    picture.dispose();
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  tearDown(() {
    ScrollBusySignal.reset();
  });

  group('AvifAnimatedImageStreamCompleter GPU texture disposal', () {
    test('disposes all retained multi-frame ui.Images on onDisposed()', () async {
      final frame0 = await _createSolidImage(width: 24, height: 24);
      final frame1 = await _createSolidImage(width: 24, height: 24);
      final frame2 = await _createSolidImage(width: 24, height: 24);

      final completer = AvifAnimatedImageStreamCompleter(
        framesLoader: Future<List<AvifDecodedFrame>>.value([
          AvifDecodedFrame(
            image: frame0,
            duration: const Duration(milliseconds: 500),
          ),
          AvifDecodedFrame(
            image: frame1,
            duration: const Duration(milliseconds: 500),
          ),
          AvifDecodedFrame(
            image: frame2,
            duration: const Duration(milliseconds: 500),
          ),
        ]),
        scale: 1.0,
      );

      final received = <ImageInfo>[];
      final listener = ImageStreamListener((info, _) => received.add(info));
      completer.addListener(listener);

      await Future<void>.delayed(const Duration(milliseconds: 10));
      expect(received, isNotEmpty);
      expect(frame0.debugDisposed, isFalse);
      expect(frame1.debugDisposed, isFalse);
      expect(frame2.debugDisposed, isFalse);

      // 消费者释放自己持有的 clone 后移除最后一个监听者 -> 触发 onDisposed()
      for (final info in received) {
        info.dispose();
      }
      completer.removeListener(listener);

      expect(frame0.debugDisposed, isTrue);
      expect(frame1.debugDisposed, isTrue);
      expect(frame2.debugDisposed, isTrue);
    });

    test('disposes decoded frames immediately when completer was already disposed before load completed', () async {
      final loader = Completer<List<AvifDecodedFrame>>();
      final completer = AvifAnimatedImageStreamCompleter(
        framesLoader: loader.future,
        scale: 1.0,
      );

      final listener = ImageStreamListener((_, _) {});
      completer.addListener(listener);
      // 在异步解码完成之前就移除最后一个监听者，触发 onDisposed()
      completer.removeListener(listener);

      final lateFrame0 = await _createSolidImage(width: 20, height: 20);
      final lateFrame1 = await _createSolidImage(width: 20, height: 20);
      loader.complete([
        AvifDecodedFrame(
          image: lateFrame0,
          duration: const Duration(milliseconds: 100),
        ),
        AvifDecodedFrame(
          image: lateFrame1,
          duration: const Duration(milliseconds: 100),
        ),
      ]);

      await Future<void>.delayed(const Duration(milliseconds: 10));
      expect(lateFrame0.debugDisposed, isTrue);
      expect(lateFrame1.debugDisposed, isTrue);
    });

    test('disposes single-frame ui.Image when stream is disposed', () async {
      final frame0 = await _createSolidImage(width: 32, height: 32);
      final completer = AvifAnimatedImageStreamCompleter(
        framesLoader: Future<List<AvifDecodedFrame>>.value([
          AvifDecodedFrame(
            image: frame0,
            duration: const Duration(milliseconds: 100),
          ),
        ]),
        scale: 1.0,
      );

      ImageInfo? received;
      final listener = ImageStreamListener((info, _) => received = info);
      completer.addListener(listener);

      await Future<void>.delayed(const Duration(milliseconds: 10));
      expect(received, isNotNull);

      received!.dispose();
      completer.removeListener(listener);

      expect(frame0.debugDisposed, isTrue);
    });
  });

  group('AvifImageProvider.decodeAvifFrames singleFrame optimization', () {
    test('decodes ONLY frame 0 when singleFrame == true on multi-frame AVIF', () async {
      late _RecordingAvifCodecSession session;
      final frames = await AvifImageProvider.decodeAvifFrames(
        Uint8List.fromList([0, 1, 2, 3]),
        singleFrame: true,
        targetWidth: 120,
        targetHeight: 120,
        codecFactory: (_) {
          session = _RecordingAvifCodecSession(totalFrames: 12);
          return session;
        },
      );

      expect(frames, hasLength(1));
      expect(session.getNextFrameCalls, 1);
      expect(session.lastTargetWidth, 120);
      expect(session.lastTargetHeight, 120);
      expect(session.disposed, isTrue);

      for (final f in frames) {
        f.image.dispose();
      }
    });

    test('decodes all frames when singleFrame == false and disposes codec', () async {
      late _RecordingAvifCodecSession session;
      final frames = await AvifImageProvider.decodeAvifFrames(
        Uint8List.fromList([0, 1, 2, 3]),
        singleFrame: false,
        codecFactory: (_) {
          session = _RecordingAvifCodecSession(totalFrames: 4);
          return session;
        },
      );

      expect(frames, hasLength(4));
      expect(session.getNextFrameCalls, 4);
      expect(session.disposed, isTrue);

      for (final f in frames) {
        f.image.dispose();
      }
    });

    test('disposes already-decoded frames if a later frame throws', () async {
      late _RecordingAvifCodecSession session;
      await expectLater(
        AvifImageProvider.decodeAvifFrames(
          Uint8List.fromList([0, 1, 2, 3]),
          singleFrame: false,
          codecFactory: (_) {
            session = _RecordingAvifCodecSession(
              totalFrames: 5,
              failAtFrame: 2,
            );
            return session;
          },
        ),
        throwsA(isA<StateError>()),
      );

      expect(session.disposed, isTrue);
      expect(session.createdImages, hasLength(2));
      for (final img in session.createdImages) {
        expect(img.debugDisposed, isTrue);
      }
    });
  });

  group('AvifImageProvider downscaling & thumbnail buffer cleanup', () {
    test('computeFitTargetSize preserves aspect ratio and never upscales', () {
      // 4000x2000 限宽 1000 -> 1000x500
      final fitW = AvifImageProvider.computeFitTargetSize(
        srcWidth: 4000,
        srcHeight: 2000,
        targetWidth: 1000,
      );
      expect(fitW.width, 1000);
      expect(fitW.height, 500);

      // 1000x2000 限盒 500x500 -> 250x500
      final fitBox = AvifImageProvider.computeFitTargetSize(
        srcWidth: 1000,
        srcHeight: 2000,
        targetWidth: 500,
        targetHeight: 500,
      );
      expect(fitBox.width, 250);
      expect(fitBox.height, 500);

      // 小于目标尺寸时不放大
      final noUpscale = AvifImageProvider.computeFitTargetSize(
        srcWidth: 200,
        srcHeight: 150,
        targetWidth: 500,
        targetHeight: 500,
      );
      expect(noUpscale.width, isNull);
      expect(noUpscale.height, isNull);
    });

    test('decodeThumbnailBytesForTesting decodes PNG, downscales cleanly, and disposes buffer without double-dispose', () async {
      final src = await _createSolidImage(width: 64, height: 32);
      final byteData = await src.toByteData(format: ui.ImageByteFormat.png);
      src.dispose();

      final pngBytes = byteData!.buffer.asUint8List();
      final info = await AvifImageProvider.decodeThumbnailBytesForTesting(
        pngBytes,
        1.0,
        targetWidth: 32,
        targetHeight: 32,
      );
      expect(info.image.width, 32);
      expect(info.image.height, 16);
      info.dispose();
    });

    test('equality and hashCode distinguish targetWidth and targetHeight', () {
      const a = AvifImageProvider(
        'https://example.com/a.avif',
        targetWidth: 400,
        targetHeight: 300,
      );
      const b = AvifImageProvider(
        'https://example.com/a.avif',
        targetWidth: 400,
        targetHeight: 300,
      );
      const c = AvifImageProvider(
        'https://example.com/a.avif',
        targetWidth: 800,
        targetHeight: 300,
      );

      expect(a, equals(b));
      expect(a.hashCode, equals(b.hashCode));
      expect(a, isNot(equals(c)));
    });
  });
}

class _RecordingAvifCodecSession implements AvifCodecSession {
  _RecordingAvifCodecSession({required this.totalFrames, this.failAtFrame});

  final int totalFrames;
  final int? failAtFrame;

  int getNextFrameCalls = 0;
  int? lastTargetWidth;
  int? lastTargetHeight;
  bool disposed = false;
  final List<ui.Image> createdImages = [];

  @override
  int get frameCount => totalFrames;

  @override
  Future<void> ready() async {}

  @override
  Future<AvifDecodedFrame> getNextFrame({
    int? targetWidth,
    int? targetHeight,
    int? targetSize,
  }) async {
    if (failAtFrame != null && getNextFrameCalls == failAtFrame) {
      throw StateError('Simulated AVIF decode failure');
    }
    getNextFrameCalls++;
    lastTargetWidth = targetWidth;
    lastTargetHeight = targetHeight;
    final img = await _createSolidImage(width: 16, height: 16);
    createdImages.add(img);
    return AvifDecodedFrame(
      image: img,
      duration: const Duration(milliseconds: 100),
    );
  }

  @override
  void dispose() {
    disposed = true;
  }
}
