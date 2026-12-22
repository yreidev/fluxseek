import 'package:app_icons/app_icons.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fluxseek/services/toast_service.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  tearDown(ToastService.resetForTest);

  Future<OverlayState> pumpOverlayHost(WidgetTester tester) async {
    late OverlayState overlayState;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) {
              overlayState = Overlay.of(context);
              return const SizedBox.expand();
            },
          ),
        ),
      ),
    );
    ToastService.debugOverlayProvider = () => overlayState;
    return overlayState;
  }

  group('ToastService', () {
    testWidgets('dual-slot keeps normal toast while download toast is active', (
      tester,
    ) async {
      await pumpOverlayHost(tester);

      final handle = ToastService.showDownload('archive.zip');
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));

      ToastService.showSuccess('已复制链接');
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));

      expect(ToastService.hasActiveDownloadToast, isTrue);
      expect(ToastService.hasActiveNormalToast, isTrue);
      expect(find.text('archive.zip'), findsOneWidget);
      expect(find.text('已复制链接'), findsOneWidget);

      handle.dismiss();
      await tester.pumpAndSettle();
      expect(ToastService.hasActiveDownloadToast, isFalse);
      expect(ToastService.hasActiveNormalToast, isTrue);

      ToastService.resetForTest();
    });

    testWidgets('DownloadToastHandle.complete morphs in-place and dismisses', (
      tester,
    ) async {
      await pumpOverlayHost(tester);

      final handle = ToastService.showDownload('bundle.apk');
      handle.updateProgress(0.42);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.text('42%'), findsOneWidget);

      handle.complete(success: true, message: 'bundle.apk 下载完成');
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 350));

      expect(handle.isCompleted, isTrue);
      expect(find.text('bundle.apk 下载完成'), findsOneWidget);
      expect(find.text('42%'), findsNothing);
      expect(find.byIcon(Symbols.check_circle_rounded), findsOneWidget);

      await tester.pump(ToastService.downloadCompleteSuccessDuration);
      await tester.pumpAndSettle();
      expect(ToastService.hasActiveDownloadToast, isFalse);
    });

    testWidgets('duplicate toast within debounce window pulses instead of recreating', (
      tester,
    ) async {
      var now = DateTime(2026, 1, 1, 12, 0, 0);
      ToastService.debugClock = () => now;
      await pumpOverlayHost(tester);

      ToastService.showInfo('已复制');
      await tester.pump();
      expect(ToastService.pulseCount, 0);

      now = now.add(const Duration(milliseconds: 500));
      ToastService.showInfo('已复制');
      await tester.pump();
      expect(ToastService.pulseCount, 1);

      now = now.add(const Duration(milliseconds: 400));
      ToastService.showInfo('已复制');
      await tester.pump();
      expect(ToastService.pulseCount, 2);

      // 超过防抖窗或换消息后正常重建
      now = now.add(const Duration(seconds: 3));
      ToastService.showInfo('已复制');
      await tester.pump();
      expect(ToastService.pulseCount, 2);

      ToastService.resetForTest();
    });

    testWidgets('error toast defaults to 5s duration', (tester) async {
      await pumpOverlayHost(tester);

      ToastService.showError('请求失败');
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      expect(ToastService.hasActiveNormalToast, isTrue);

      // 3 秒后仍保持可见（区别于 3s 的 info/success）
      await tester.pump(const Duration(seconds: 3));
      expect(ToastService.hasActiveNormalToast, isTrue);

      // 5 秒后自动收起
      await tester.pump(const Duration(seconds: 2));
      await tester.pumpAndSettle();
      expect(ToastService.hasActiveNormalToast, isFalse);
    });
  });
}
