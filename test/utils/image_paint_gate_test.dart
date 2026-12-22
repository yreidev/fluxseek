import 'dart:async';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fluxseek/services/image_decode_spec_memo.dart';
import 'package:fluxseek/services/media_geometry_memo.dart';
import 'package:fluxseek/utils/image_decode_gate.dart';
import 'package:fluxseek/utils/image_paint_gate.dart';
import 'package:fluxseek/utils/scroll_busy_signal.dart';
import 'package:fluxseek/widgets/content/html_content/lazy_image.dart';
import 'package:fluxseek/widgets/content/lazy_load_scope.dart';
import 'package:material_ui/material_ui.dart';
import 'package:native_animated_image/native_animated_image.dart';
import 'package:visibility_detector/visibility_detector.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    VisibilityDetectorController.instance.updateInterval = Duration.zero;
    ImagePaintGate.resetForTesting();
    ImageDecodeGate.instance.resetForTesting();
    ScrollBusySignal.reset();
    ImageDecodeSpecMemo.resetForTesting();
    MediaGeometryMemo.resetForTesting();
    LazyImage.debugClearKnownAspectRatios();
    NativeAnimatedImageProvider.firstFrameGate = null;
  });

  tearDown(() {
    ImagePaintGate.resetForTesting();
    ImageDecodeGate.instance.resetForTesting();
    ScrollBusySignal.reset();
    ImageDecodeSpecMemo.resetForTesting();
    MediaGeometryMemo.resetForTesting();
    LazyImage.debugClearKnownAspectRatios();
    NativeAnimatedImageProvider.firstFrameGate = null;
  });

  group('ImagePaintGate', () {
    testWidgets('admits 1 per frame and wakes waiters in FIFO order', (
      tester,
    ) async {
      final order = <String>[];

      expect(ImagePaintGate.admit(() => order.add('a')), isTrue);
      expect(ImagePaintGate.admit(() => order.add('b')), isFalse);
      expect(ImagePaintGate.admit(() => order.add('c')), isFalse);
      expect(ImagePaintGate.debugAdmittedCount, 1);
      expect(ImagePaintGate.debugWaiterCount, 2);

      // New applicant in the same cycle must queue behind 'c'
      expect(ImagePaintGate.admit(() => order.add('d')), isFalse);
      expect(ImagePaintGate.debugWaiterCount, 3);

      // Frame 1 end -> wakes 'b' (counts toward next cycle quota = 1)
      tester.binding.scheduleFrame();
      await tester.pump();
      expect(order, ['b']);
      expect(ImagePaintGate.debugAdmittedCount, 1);
      expect(ImagePaintGate.debugWaiterCount, 2);

      // Frame 2 end -> wakes 'c'
      tester.binding.scheduleFrame();
      await tester.pump();
      expect(order, ['b', 'c']);
      expect(ImagePaintGate.debugAdmittedCount, 1);
      expect(ImagePaintGate.debugWaiterCount, 1);

      // Frame 3 end -> wakes 'd'
      tester.binding.scheduleFrame();
      await tester.pump();
      expect(order, ['b', 'c', 'd']);
      expect(ImagePaintGate.debugAdmittedCount, 1);
      expect(ImagePaintGate.debugWaiterCount, 0);

      // Frame 4 end -> quota resets to 0
      tester.binding.scheduleFrame();
      await tester.pump();
      expect(ImagePaintGate.debugAdmittedCount, 0);
      expect(ImagePaintGate.admit(() => order.add('e')), isTrue);
    });

    testWidgets('cancel removes waiter by identity without invoking it', (
      tester,
    ) async {
      final order = <String>[];
      void waiterB() => order.add('b');
      void waiterC() => order.add('c');

      expect(ImagePaintGate.admit(() {}), isTrue);
      expect(ImagePaintGate.admit(waiterB), isFalse);
      expect(ImagePaintGate.admit(waiterC), isFalse);
      expect(ImagePaintGate.debugWaiterCount, 2);

      ImagePaintGate.cancel(waiterB);
      expect(ImagePaintGate.debugWaiterCount, 1);

      // Cancelling twice is a safe no-op
      ImagePaintGate.cancel(waiterB);
      expect(ImagePaintGate.debugWaiterCount, 1);

      tester.binding.scheduleFrame();
      await tester.pump();
      expect(order, ['c']);
      expect(ImagePaintGate.debugWaiterCount, 0);
    });

    testWidgets('resetForTesting ignores stale post-frame callbacks', (
      tester,
    ) async {
      var fired = false;
      expect(ImagePaintGate.admit(() {}), isTrue);
      expect(ImagePaintGate.admit(() => fired = true), isFalse);

      ImagePaintGate.resetForTesting();
      await tester.pump();
      expect(fired, isFalse);
      expect(ImagePaintGate.debugWaiterCount, 0);
      expect(ImagePaintGate.debugAdmittedCount, 0);
    });
  });

  group('ImageDecodeGate.run', () {
    test(
      'assigns cleanly to NativeAnimatedImageProvider.firstFrameGate and caps concurrency at 2',
      () async {
        NativeAnimatedImageProvider.firstFrameGate = ImageDecodeGate.run;
        final gateHook = NativeAnimatedImageProvider.firstFrameGate!;

        final c1 = Completer<int>();
        final c2 = Completer<int>();
        final c3 = Completer<int>();
        var started3 = false;

        final f1 = gateHook(() => c1.future);
        final f2 = gateHook(() => c2.future);
        final f3 = gateHook(() {
          started3 = true;
          return c3.future;
        });

        await Future<void>.delayed(Duration.zero);
        expect(ImageDecodeGate.instance.activeCount, 2);
        expect(ImageDecodeGate.instance.queuedCount, 1);
        expect(started3, isFalse);

        // Error in task 1 must still release slot so task 3 starts
        c1.completeError(StateError('decode boom'));
        await expectLater(f1, throwsA(isA<StateError>()));
        await Future<void>.delayed(Duration.zero);
        expect(started3, isTrue);
        expect(ImageDecodeGate.instance.activeCount, 2);
        expect(ImageDecodeGate.instance.queuedCount, 0);

        c2.complete(2);
        c3.complete(3);
        expect(await f2, 2);
        expect(await f3, 3);
        expect(ImageDecodeGate.instance.activeCount, 0);
        expect(ImageDecodeGate.instance.activePixelBytes, 0);
      },
    );

    test(
      'respects ScrollBusySignal deferral and estimatedBytes pixel budget',
      () async {
        ScrollBusySignal.markBusy(
          busyDuration: const Duration(seconds: 5),
          freezeDuration: const Duration(seconds: 5),
        );

        var startedDuringScroll = false;
        final scrollTask = ImageDecodeGate.run(() async {
          startedDuringScroll = true;
          return 42;
        });

        await Future<void>.delayed(Duration.zero);
        expect(startedDuringScroll, isFalse);
        expect(ImageDecodeGate.instance.queuedCount, 1);

        ScrollBusySignal.reset();
        expect(await scrollTask, 42);
        expect(startedDuringScroll, isTrue);

        // Pixel budget: 24 MiB + 24 MiB > 32 MiB -> serialised
        final first = Completer<void>();
        final second = Completer<void>();
        var secondStarted = false;

        final r1 = ImageDecodeGate.run(
          () => first.future,
          estimatedBytes: 24 << 20,
        );
        final r2 = ImageDecodeGate.run(() {
          secondStarted = true;
          return second.future;
        }, estimatedBytes: 24 << 20);

        await Future<void>.delayed(Duration.zero);
        expect(secondStarted, isFalse);
        expect(ImageDecodeGate.instance.queuedCount, 1);

        first.complete();
        await r1;
        await Future<void>.delayed(Duration.zero);
        expect(secondStarted, isTrue);

        second.complete();
        await r2;
        expect(ImageDecodeGate.instance.activeCount, 0);
        expect(ImageDecodeGate.instance.activePixelBytes, 0);
      },
    );
  });

  group('ImageDecodeSpecMemo', () {
    test('ignores empty URL, preserves exact instance, and evicts LRU at 512', () {
      final p0 = MemoryImage(_kStubBytes);
      ImageDecodeSpecMemo.remember('', p0);
      expect(ImageDecodeSpecMemo.peek(''), isNull);
      expect(ImageDecodeSpecMemo.debugLength, 0);

      for (var i = 0; i < ImageDecodeSpecMemo.maxEntries; i++) {
        ImageDecodeSpecMemo.remember('https://img/$i', MemoryImage(_kStubBytes));
      }
      expect(ImageDecodeSpecMemo.debugLength, 512);

      // Touch entry 0 so entry 1 becomes least recently used
      final zero = ImageDecodeSpecMemo.peek('https://img/0');
      expect(zero, isNotNull);

      final extra = MemoryImage(_kStubBytes);
      ImageDecodeSpecMemo.remember('https://img/extra', extra);
      expect(ImageDecodeSpecMemo.debugLength, 512);
      expect(ImageDecodeSpecMemo.peek('https://img/1'), isNull);
      expect(identical(ImageDecodeSpecMemo.peek('https://img/0'), zero), isTrue);
      expect(
        identical(ImageDecodeSpecMemo.peek('https://img/extra'), extra),
        isTrue,
      );
    });
  });

  group('MediaGeometryMemo', () {
    test('validates input, skips <0.5 deltas, and evicts LRU at 256', () {
      MediaGeometryMemo.remember('', 100, 100);
      MediaGeometryMemo.remember('https://img/bad', 0, 100);
      MediaGeometryMemo.remember('https://img/bad2', 100, -5);
      expect(MediaGeometryMemo.debugLength, 0);

      MediaGeometryMemo.remember('https://img/stable', 100, 200);
      MediaGeometryMemo.remember('https://img/stable', 100.3, 200.2);
      expect(MediaGeometryMemo.peek('https://img/stable'), (100.0, 200.0));

      for (var i = 0; i < MediaGeometryMemo.maxEntries; i++) {
        MediaGeometryMemo.remember('https://img/$i', 200 + i.toDouble(), 100);
      }
      expect(MediaGeometryMemo.debugLength, 256);

      // Touch entry 0 so entry 1 is evicted next
      expect(MediaGeometryMemo.peek('https://img/0'), (200.0, 100.0));
      MediaGeometryMemo.remember('https://img/overflow', 320, 180);

      expect(MediaGeometryMemo.debugLength, 256);
      expect(MediaGeometryMemo.peek('https://img/1'), isNull);
      expect(MediaGeometryMemo.peek('https://img/0'), (200.0, 100.0));
      expect(MediaGeometryMemo.peek('https://img/overflow'), (320.0, 180.0));
    });
  });

  group('LazyImage aspect-ratio memo, spec memo, and ImagePaintGate', () {
    test('LazyImage static aspect-ratio LRU caps at 512 and touches on lookup', () {
      for (var i = 0; i < LazyImage.maxKnownAspectRatios; i++) {
        LazyImage.debugRememberAspectRatio('k$i', 1.5);
      }
      expect(LazyImage.debugKnownAspectRatioCount, 512);
      expect(LazyImage.debugLookupAspectRatio('k0'), 1.5);

      LazyImage.debugRememberAspectRatio('k512', 2.0);
      expect(LazyImage.debugKnownAspectRatioCount, 512);
      expect(LazyImage.debugLookupAspectRatio('k1'), isNull);
      expect(LazyImage.debugLookupAspectRatio('k0'), 1.5);
      expect(LazyImage.debugLookupAspectRatio('k512'), 2.0);
    });

    testWidgets(
      'unsized LazyImage synchronously peeks MediaGeometryMemo before load',
      (tester) async {
        const url = 'https://cdn.example.com/known-geom.png';
        MediaGeometryMemo.remember(url, 800, 400); // ratio 2.0

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: LazyLoadScope(
                child: SizedBox(
                  width: 300,
                  child: LazyImage(
                    imageProvider: _DeferredTestImageProvider(
                      id: 'geom-1',
                      width: 800,
                      height: 400,
                    ),
                    heroTag: 'hero-geom-1',
                    cacheKey: url,
                  ),
                ),
              ),
            ),
          ),
        );

        final aspectFinder = find.byType(AspectRatio);
        expect(aspectFinder, findsOneWidget);
        expect(tester.widget<AspectRatio>(aspectFinder).aspectRatio, 2.0);
        expect(tester.getSize(aspectFinder).height, closeTo(150.0, 0.1));
        MediaGeometryMemo.resetForTesting();
      },
    );

    testWidgets(
      'records measured ratio into LRU & MediaGeometryMemo, records ImageDecodeSpecMemo, and wraps in RepaintBoundary',
      (tester) async {
        const url = 'https://cdn.example.com/measured.png';
        final provider = _DeferredTestImageProvider(
          id: 'measured-1',
          width: 400,
          height: 200,
        );

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: LazyLoadScope(
                child: SizedBox(
                  width: 300,
                  child: LazyImage(
                    imageProvider: provider,
                    heroTag: 'hero-measured-1',
                    cacheKey: url,
                  ),
                ),
              ),
            ),
          ),
        );

        // VisibilityDetector triggers load -> Image mounts and subscribes
        await tester.pump();
        await tester.pump();
        provider.complete(await _createTestImage(400, 200));
        await tester.pump();
        await tester.pump();

        expect(LazyImage.debugLookupAspectRatio(url), closeTo(2.0, 0.01));
        expect(MediaGeometryMemo.peek(url), (400.0, 200.0));

        final remembered = ImageDecodeSpecMemo.peek(url);
        expect(remembered, isA<GatedImageProvider>());
        final gated = remembered! as GatedImageProvider;
        expect(gated.imageProvider, isA<ResizeImage>());

        expect(
          find.descendant(
            of: find.byType(LazyImage),
            matching: find.byType(RepaintBoundary),
          ),
          findsOneWidget,
        );
        MediaGeometryMemo.resetForTesting();
      },
    );

    testWidgets(
      'throttles simultaneous first paints across multiple LazyImage widgets to 1 per frame',
      (tester) async {
        final p1 = _DeferredTestImageProvider(id: 'gate-1', width: 100, height: 100);
        final p2 = _DeferredTestImageProvider(id: 'gate-2', width: 100, height: 100);
        final p3 = _DeferredTestImageProvider(id: 'gate-3', width: 100, height: 100);

        final img1 = await _createTestImage(100, 100);
        final img2 = await _createTestImage(100, 100);
        final img3 = await _createTestImage(100, 100);

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: LazyLoadScope(
                child: Row(
                  children: [
                    SizedBox(
                      width: 80,
                      height: 80,
                      child: LazyImage(
                        imageProvider: p1,
                        width: 80,
                        height: 80,
                        heroTag: 'h1',
                        cacheKey: 'https://cdn.example.com/1.png',
                      ),
                    ),
                    SizedBox(
                      width: 80,
                      height: 80,
                      child: LazyImage(
                        imageProvider: p2,
                        width: 80,
                        height: 80,
                        heroTag: 'h2',
                        cacheKey: 'https://cdn.example.com/2.png',
                      ),
                    ),
                    SizedBox(
                      width: 80,
                      height: 80,
                      child: LazyImage(
                        imageProvider: p3,
                        width: 80,
                        height: 80,
                        heroTag: 'h3',
                        cacheKey: 'https://cdn.example.com/3.png',
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        );

        // VisibilityDetector triggers load -> Images mount and subscribe
        await tester.pump();
        await tester.pump();
        expect(find.byType(Image), findsNWidgets(3));

        // Complete all three images and flush microtasks so all 3 become ready before next frame build
        p1.complete(img1);
        p2.complete(img2);
        p3.complete(img3);
        await tester.pump(); // flushes microtasks -> setImage marks all 3 dirty

        // First frame with decoded images: only 1 RawImage admitted; 2 queued during build,
        // and the post-frame callback wakes the 2nd for the next frame leaving 1 queued.
        await tester.pump();
        expect(find.byType(RawImage), findsOneWidget);
        expect(ImagePaintGate.debugWaiterCount, 1);

        // Following frame: 2nd admitted; post-frame wakes the 3rd leaving 0 queued.
        await tester.pump();
        expect(find.byType(RawImage), findsNWidgets(2));
        expect(ImagePaintGate.debugWaiterCount, 0);

        // Following frame: 3rd admitted.
        await tester.pump();
        expect(find.byType(RawImage), findsNWidgets(3));
        expect(ImagePaintGate.debugWaiterCount, 0);
      },
    );

    testWidgets('disposing queued LazyImage cancels its ImagePaintGate waiter', (
      tester,
    ) async {
      final p1 = _DeferredTestImageProvider(id: 'disp-1', width: 100, height: 100);
      final p2 = _DeferredTestImageProvider(id: 'disp-2', width: 100, height: 100);
      final p3 = _DeferredTestImageProvider(id: 'disp-3', width: 100, height: 100);
      final img1 = await _createTestImage(100, 100);
      final img2 = await _createTestImage(100, 100);
      final img3 = await _createTestImage(100, 100);

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: LazyLoadScope(
              child: Row(
                children: [
                  SizedBox(
                    width: 80,
                    height: 80,
                    child: LazyImage(
                      imageProvider: p1,
                      width: 80,
                      height: 80,
                      heroTag: 'd1',
                    ),
                  ),
                  SizedBox(
                    width: 80,
                    height: 80,
                    child: LazyImage(
                      imageProvider: p2,
                      width: 80,
                      height: 80,
                      heroTag: 'd2',
                    ),
                  ),
                  SizedBox(
                    width: 80,
                    height: 80,
                    child: LazyImage(
                      imageProvider: p3,
                      width: 80,
                      height: 80,
                      heroTag: 'd3',
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      );

      await tester.pump();
      await tester.pump();
      expect(find.byType(Image), findsNWidgets(3));

      p1.complete(img1);
      p2.complete(img2);
      p3.complete(img3);
      await tester.pump(); // flush microtasks -> setImage marks all 3 dirty
      await tester.pump(); // frame admits 1st, wakes 2nd post-frame, keeps 3rd queued
      expect(find.byType(RawImage), findsOneWidget);
      expect(ImagePaintGate.debugWaiterCount, 1);

      // Remove widget tree while 3rd image is still queued
      await tester.pumpWidget(const MaterialApp(home: SizedBox.shrink()));
      expect(ImagePaintGate.debugWaiterCount, 0);
    });
  });
}

final Uint8List _kStubBytes = Uint8List.fromList(const [0, 1, 2, 3]);

Future<ui.Image> _createTestImage(int width, int height) async {
  final recorder = ui.PictureRecorder();
  final canvas = ui.Canvas(recorder);
  canvas.drawRect(
    ui.Rect.fromLTWH(0, 0, width.toDouble(), height.toDouble()),
    ui.Paint()..color = const ui.Color(0xFF336699),
  );
  final picture = recorder.endRecording();
  final image = await picture.toImage(width, height);
  picture.dispose();
  return image;
}

class _DeferredTestImageProvider
    extends ImageProvider<_DeferredTestImageProvider> {
  _DeferredTestImageProvider({
    required this.id,
    required this.width,
    required this.height,
  });

  final String id;
  final int width;
  final int height;
  final Completer<ui.Image> _completer = Completer<ui.Image>();

  void complete(ui.Image image) {
    if (!_completer.isCompleted) {
      _completer.complete(image);
    }
  }

  @override
  Future<_DeferredTestImageProvider> obtainKey(
    ImageConfiguration configuration,
  ) => SynchronousFuture<_DeferredTestImageProvider>(this);

  @override
  ImageStreamCompleter loadImage(
    _DeferredTestImageProvider key,
    ImageDecoderCallback decode,
  ) => OneFrameImageStreamCompleter(
    _completer.future.then((image) => ImageInfo(image: image, scale: 1.0)),
  );

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is _DeferredTestImageProvider && other.id == id);

  @override
  int get hashCode => id.hashCode;
}
