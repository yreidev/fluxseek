import 'dart:ui' as ui;

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fluxseek/utils/frame_jank_monitor.dart';
import 'package:fluxseek/utils/idle_task.dart';
import 'package:fluxseek/utils/image_decode_gate.dart';
import 'package:fluxseek/utils/scroll_busy_signal.dart';

void main() {
  setUp(() {
    ScrollBusySignal.reset();
    ScrollBusySignal.configureDurationsForTesting();
    IdleTask.resetForTesting();
  });

  tearDown(() {
    ScrollBusySignal.reset();
    ScrollBusySignal.configureDurationsForTesting();
    IdleTask.resetForTesting();
  });

  group('ScrollBusySignal', () {
    test('transitions busy and animationFrozen on scroll notifications', () async {
      ScrollBusySignal.configureDurationsForTesting(
        activeWatchdog: const Duration(milliseconds: 200),
        busySettleDelay: const Duration(milliseconds: 30),
        freezeWatchdog: const Duration(milliseconds: 200),
        freezeSettleDelay: const Duration(milliseconds: 20),
      );

      expect(ScrollBusySignal.isBusy, isFalse);
      expect(ScrollBusySignal.isAnimationFrozen, isFalse);

      final metrics = FixedScrollMetrics(
        minScrollExtent: 0,
        maxScrollExtent: 1000,
        pixels: 120,
        viewportDimension: 600,
        axisDirection: AxisDirection.down,
        devicePixelRatio: 2.0,
      );

      final consumed = ScrollBusySignal.handleNotification(
        ScrollUpdateNotification(metrics: metrics, context: _DummyBuildContext()),
      );
      expect(consumed, isFalse);
      expect(ScrollBusySignal.isBusy, isTrue);
      expect(ScrollBusySignal.isAnimationFrozen, isTrue);

      ScrollBusySignal.handleNotification(
        ScrollEndNotification(metrics: metrics, context: _DummyBuildContext()),
      );

      await Future<void>.delayed(const Duration(milliseconds: 50));
      expect(ScrollBusySignal.isAnimationFrozen, isFalse);
      expect(ScrollBusySignal.isBusy, isFalse);
    });
  });

  group('ImageDecodeGate', () {
    test('bypasses small images (<= 128px) even while large slots full and scrolling', () async {
      final scrollBusy = ValueNotifier<bool>(false);
      final gate = ImageDecodeGate(
        maxConcurrent: 2,
        maxPixelBytes: 32 * 1024 * 1024,
        smallImageThresholdPx: 128,
        scrollBusyListenable: scrollBusy,
      );

      final p1 = await gate.acquire(width: 1000, height: 1000);
      final p2 = await gate.acquire(width: 1000, height: 1000);
      expect(gate.activeCount, 2);

      scrollBusy.value = true;

      // <= 128px 小图（emoji / 小头像）直接旁路，不受并发与滚动阻塞
      final small64 = await gate.acquire(width: 64, height: 64);
      final small128 = await gate.acquire(width: 128, height: 128);
      expect(small64.bypassed, isTrue);
      expect(small128.bypassed, isTrue);
      expect(gate.activeCount, 2);
      expect(gate.totalBypassed, 2);

      small64.release();
      small128.release();
      p1.release();
      p2.release();
      scrollBusy.dispose();
    });

    test('caps concurrent >128px decodes at 2 and admits next on release', () async {
      final scrollBusy = ValueNotifier<bool>(false);
      final gate = ImageDecodeGate(
        maxConcurrent: 2,
        maxPixelBytes: 32 * 1024 * 1024,
        scrollBusyListenable: scrollBusy,
      );

      final p1 = await gate.acquire(width: 800, height: 600);
      final p2 = await gate.acquire(width: 800, height: 600);
      expect(gate.activeCount, 2);

      var thirdAdmitted = false;
      final p3Future = gate.acquire(width: 800, height: 600).then((permit) {
        thirdAdmitted = true;
        return permit;
      });

      await Future<void>.delayed(Duration.zero);
      expect(thirdAdmitted, isFalse);
      expect(gate.queuedCount, 1);

      p1.release();
      final p3 = await p3Future;
      expect(thirdAdmitted, isTrue);
      expect(gate.activeCount, 2);
      expect(gate.queuedCount, 0);

      p2.release();
      p3.release();
      expect(gate.activeCount, 0);
      expect(gate.activePixelBytes, 0);
      scrollBusy.dispose();
    });

    test('enforces 32 MiB pixel budget while preventing deadlock on single >32 MiB image', () async {
      final scrollBusy = ValueNotifier<bool>(false);
      final gate = ImageDecodeGate(
        maxConcurrent: 2,
        maxPixelBytes: 32 * 1024 * 1024,
        scrollBusyListenable: scrollBusy,
      );

      // 2400 x 2400 x 4 ≈ 23.04 MB；两张总计 ~46 MB > 32 MB 预算
      final p1 = await gate.acquire(width: 2400, height: 2400);
      expect(gate.activeCount, 1);

      var secondAdmitted = false;
      final p2Future = gate.acquire(width: 2400, height: 2400).then((permit) {
        secondAdmitted = true;
        return permit;
      });

      await Future<void>.delayed(Duration.zero);
      expect(secondAdmitted, isFalse);
      expect(gate.queuedCount, 1);

      // 释放第 1 张后，第 2 张立即获批
      p1.release();
      final p2 = await p2Future;
      expect(secondAdmitted, isTrue);
      p2.release();
      expect(gate.activeCount, 0);

      // 单张超大 4000x3000 (48 MB > 32 MB) 在空闲时允许准入，绝不死锁
      final huge = await gate.acquire(width: 4000, height: 3000);
      expect(huge.bypassed, isFalse);
      expect(gate.activeCount, 1);
      huge.release();
      expect(gate.activeCount, 0);
      expect(gate.activePixelBytes, 0);
      scrollBusy.dispose();
    });

    test('defers >128px decodes while scroll is busy and drains when idle', () async {
      final scrollBusy = ValueNotifier<bool>(true);
      final gate = ImageDecodeGate(
        maxConcurrent: 2,
        maxPixelBytes: 32 * 1024 * 1024,
        scrollBusyListenable: scrollBusy,
      );

      var admitted = false;
      final permitFuture = gate.acquire(width: 1024, height: 768).then((permit) {
        admitted = true;
        return permit;
      });

      await Future<void>.delayed(Duration.zero);
      expect(admitted, isFalse);
      expect(gate.activeCount, 0);
      expect(gate.queuedCount, 1);

      // 停止滚动后立刻排空队列
      scrollBusy.value = false;
      final permit = await permitFuture;
      expect(admitted, isTrue);
      expect(gate.activeCount, 1);
      expect(gate.queuedCount, 0);

      permit.release();
      expect(gate.activeCount, 0);
      scrollBusy.dispose();
    });

    test('cancelling queued decode removes waiter without leaking slots', () async {
      final scrollBusy = ValueNotifier<bool>(true);
      final gate = ImageDecodeGate(scrollBusyListenable: scrollBusy);
      final cancelToken = DecodeCancelToken();

      final pending = gate.acquire(
        width: 1000,
        height: 1000,
        cancelToken: cancelToken,
      );
      expect(gate.queuedCount, 1);

      cancelToken.cancel();
      await expectLater(pending, throwsA(isA<DecodeCancelledException>()));
      expect(gate.queuedCount, 0);
      expect(gate.activeCount, 0);
      expect(gate.totalCancelled, 1);

      scrollBusy.value = false;
      final next = await gate.acquire(width: 1000, height: 1000);
      expect(gate.activeCount, 1);
      next.release();
      expect(gate.activeCount, 0);
      scrollBusy.dispose();
    });

    test('GatedImageCodec.dispose cancels pending queued getNextFrame cleanly', () async {
      final scrollBusy = ValueNotifier<bool>(true);
      final gate = ImageDecodeGate(scrollBusyListenable: scrollBusy);
      final fakeCodec = _FakeCodec();
      final gated = GatedImageCodec(
        fakeCodec,
        width: 1200,
        height: 800,
        gate: gate,
      );

      final frameFuture = gated.getNextFrame();
      await Future<void>.delayed(Duration.zero);
      expect(gate.queuedCount, 1);

      gated.dispose();
      await expectLater(frameFuture, throwsA(isA<DecodeCancelledException>()));
      expect(fakeCodec.disposed, isTrue);
      expect(fakeCodec.getNextFrameCalls, 0);
      expect(gate.queuedCount, 0);
      expect(gate.activeCount, 0);
      scrollBusy.dispose();
    });
  });

  group('IdleTask & FrameJankMonitor', () {
    test('IdleTask defers while ScrollBusySignal is busy and supports cancel', () async {
      ScrollBusySignal.markBusy(
        busyDuration: const Duration(seconds: 5),
        freezeDuration: const Duration(seconds: 5),
      );

      var ranFirst = false;
      var ranCancelled = false;

      final handle1 = IdleTask.schedule(
        () => ranFirst = true,
        yieldDelay: const Duration(milliseconds: 5),
      );
      final handle2 = IdleTask.schedule(
        () => ranCancelled = true,
        yieldDelay: const Duration(milliseconds: 5),
      );
      handle2.cancel();

      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(ranFirst, isFalse);

      ScrollBusySignal.reset();
      await Future<void>.delayed(const Duration(milliseconds: 30));
      expect(ranFirst, isTrue);
      expect(handle1.isCompleted, isTrue);
      expect(ranCancelled, isFalse);
      expect(handle2.isCancelled, isTrue);
    });

    test('FrameJankMonitor records total, jank, severe frames and logs summary', () {
      final logs = <String>[];
      final monitor = FrameJankMonitor(
        jankThresholdUs: 16667,
        severeJankThresholdUs: 33333,
        onLog: logs.add,
      );

      monitor.recordFrameUs(buildUs: 4000, rasterUs: 4000); // 8ms normal
      monitor.recordFrameUs(buildUs: 10000, rasterUs: 10000); // 20ms jank
      monitor.recordFrameUs(buildUs: 20000, rasterUs: 25000); // 45ms severe

      final snap = monitor.snapshot;
      expect(snap.totalFrames, 3);
      expect(snap.jankFrames, 2);
      expect(snap.severeJankFrames, 1);
      expect(snap.maxTotalUs, 45000);
      expect(logs, hasLength(1));
      expect(logs.first, contains('severe frame'));
      expect(snap.formatSummary(), contains('frames=3'));
    });
  });
}

class _DummyBuildContext extends Fake implements BuildContext {}

class _FakeCodec implements ui.Codec {
  bool disposed = false;
  int getNextFrameCalls = 0;

  @override
  int get frameCount => 1;

  @override
  int get repetitionCount => 0;

  @override
  Future<ui.FrameInfo> getNextFrame() async {
    getNextFrameCalls++;
    throw UnimplementedError('Should not be invoked when cancelled');
  }

  @override
  void dispose() {
    disposed = true;
  }
}
