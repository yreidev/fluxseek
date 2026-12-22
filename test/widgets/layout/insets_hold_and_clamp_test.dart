import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fluxseek/widgets/layout/android_hyper_os_insets_clamp.dart';
import 'package:fluxseek/widgets/layout/immersive_insets_hold.dart';

void main() {
  group('ImmersiveInsetsHoldScope', () {
    const portraitSize = Size(400, 800);
    const landscapeSize = Size(800, 400);
    const initialPadding = EdgeInsets.only(top: 48, bottom: 34);

    Future<MediaQueryData?> pumpScope(
      WidgetTester tester,
      MediaQueryData data,
    ) async {
      MediaQueryData? captured;
      await tester.pumpWidget(
        Directionality(
          textDirection: TextDirection.ltr,
          child: MediaQuery(
            data: data,
            child: ImmersiveInsetsHoldScope(
              child: Builder(
                builder: (context) {
                  captured = MediaQuery.of(context);
                  return const SizedBox.shrink();
                },
              ),
            ),
          ),
        ),
      );
      return captured;
    }

    tearDown(() async {
      // 确保每个用例结束后静态状态与释放定时器均已清空，避免用例间串扰
      ImmersiveInsetsHold.release();
    });

    testWidgets('freezes viewPadding and derives padding minus viewInsets', (
      tester,
    ) async {
      const initial = MediaQueryData(
        size: portraitSize,
        viewPadding: initialPadding,
        padding: initialPadding,
      );
      await pumpScope(tester, initial);

      ImmersiveInsetsHold.begin(initial);
      final held = await pumpScope(
        tester,
        const MediaQueryData(
          size: portraitSize,
          viewPadding: EdgeInsets.zero,
          padding: EdgeInsets.zero,
        ),
      );
      expect(held?.viewPadding, initialPadding);
      expect(held?.padding, initialPadding);

      // 键盘弹出时 viewPadding 维持冻结值，padding 扣除 viewInsets
      final withKeyboard = await pumpScope(
        tester,
        const MediaQueryData(
          size: portraitSize,
          viewPadding: EdgeInsets.zero,
          padding: EdgeInsets.zero,
          viewInsets: EdgeInsets.only(bottom: 20),
        ),
      );
      expect(withKeyboard?.viewPadding, initialPadding);
      expect(withKeyboard?.padding, const EdgeInsets.only(top: 48, bottom: 14));

      // 重复 begin 沿用最初记录值
      ImmersiveInsetsHold.begin(
        const MediaQueryData(
          size: portraitSize,
          viewPadding: EdgeInsets.zero,
          padding: EdgeInsets.zero,
        ),
      );
      final stillHeld = await pumpScope(
        tester,
        const MediaQueryData(
          size: portraitSize,
          viewPadding: EdgeInsets.zero,
          padding: EdgeInsets.zero,
        ),
      );
      expect(stillHeld?.viewPadding, initialPadding);

      // 清理：释放并等恢复解除
      ImmersiveInsetsHold.release();
      await pumpScope(tester, initial);
      await tester.pump();
    });

    testWidgets('clears hold when window size changes (rotation)', (
      tester,
    ) async {
      const initial = MediaQueryData(
        size: portraitSize,
        viewPadding: initialPadding,
        padding: initialPadding,
      );
      await pumpScope(tester, initial);
      ImmersiveInsetsHold.begin(initial);

      const rotated = MediaQueryData(
        size: landscapeSize,
        viewPadding: EdgeInsets.only(top: 24),
        padding: EdgeInsets.only(top: 24),
      );
      final afterRotate = await pumpScope(tester, rotated);
      expect(afterRotate?.viewPadding, const EdgeInsets.only(top: 24));
      expect(afterRotate?.padding, const EdgeInsets.only(top: 24));

      // post-frame 回调清空记录后，再切回竖屏且安全区归零也不再被旧记录顶替
      await tester.pump();
      final backToPortrait = await pumpScope(
        tester,
        const MediaQueryData(
          size: portraitSize,
          viewPadding: EdgeInsets.zero,
          padding: EdgeInsets.zero,
        ),
      );
      expect(backToPortrait?.viewPadding, EdgeInsets.zero);
    });

    testWidgets('keeps holding after release until real viewPadding recovers', (
      tester,
    ) async {
      const initial = MediaQueryData(
        size: portraitSize,
        viewPadding: initialPadding,
        padding: initialPadding,
      );
      await pumpScope(tester, initial);
      ImmersiveInsetsHold.begin(initial);

      // 进入沉浸，安全区归零
      await pumpScope(
        tester,
        const MediaQueryData(
          size: portraitSize,
          viewPadding: EdgeInsets.zero,
          padding: EdgeInsets.zero,
        ),
      );

      // release 后真实安全区尚未恢复，继续冻结
      ImmersiveInsetsHold.release();
      final releasing = await pumpScope(
        tester,
        const MediaQueryData(
          size: portraitSize,
          viewPadding: EdgeInsets.zero,
          padding: EdgeInsets.zero,
        ),
      );
      expect(releasing?.viewPadding, initialPadding);

      // 仅恢复顶部时仍需等待底部恢复
      final partial = await pumpScope(
        tester,
        const MediaQueryData(
          size: portraitSize,
          viewPadding: EdgeInsets.only(top: 48),
          padding: EdgeInsets.only(top: 48),
        ),
      );
      expect(partial?.viewPadding, initialPadding);

      // 全部恢复后解除冻结
      final recovered = await pumpScope(tester, initial);
      expect(recovered?.viewPadding, initialPadding);
      await tester.pump();

      final afterClear = await pumpScope(
        tester,
        const MediaQueryData(
          size: portraitSize,
          viewPadding: EdgeInsets.zero,
          padding: EdgeInsets.zero,
        ),
      );
      expect(afterClear?.viewPadding, EdgeInsets.zero);
    });

    testWidgets('re-begin while releasing cancels release timer and holds', (
      tester,
    ) async {
      const initial = MediaQueryData(
        size: portraitSize,
        viewPadding: initialPadding,
        padding: initialPadding,
      );
      await pumpScope(tester, initial);
      ImmersiveInsetsHold.begin(initial);
      ImmersiveInsetsHold.release();

      // 释放途中重新进入沉浸（例如取消预测返回手势）
      ImmersiveInsetsHold.begin(
        const MediaQueryData(
          size: portraitSize,
          viewPadding: EdgeInsets.zero,
          padding: EdgeInsets.zero,
        ),
      );
      await tester.pump(const Duration(seconds: 2));

      final stillHeld = await pumpScope(
        tester,
        const MediaQueryData(
          size: portraitSize,
          viewPadding: EdgeInsets.zero,
          padding: EdgeInsets.zero,
        ),
      );
      expect(stillHeld?.viewPadding, initialPadding);

      ImmersiveInsetsHold.release();
      await pumpScope(tester, initial);
      await tester.pump();
    });

    testWidgets('force-clears hold after release timeout fallback', (
      tester,
    ) async {
      const initial = MediaQueryData(
        size: portraitSize,
        viewPadding: initialPadding,
        padding: initialPadding,
      );
      await pumpScope(tester, initial);
      ImmersiveInsetsHold.begin(initial);
      await pumpScope(
        tester,
        const MediaQueryData(
          size: portraitSize,
          viewPadding: EdgeInsets.zero,
          padding: EdgeInsets.zero,
        ),
      );

      ImmersiveInsetsHold.release();
      await tester.pump(const Duration(milliseconds: 900));
      final beforeTimeout = await pumpScope(
        tester,
        const MediaQueryData(
          size: portraitSize,
          viewPadding: EdgeInsets.zero,
          padding: EdgeInsets.zero,
        ),
      );
      expect(beforeTimeout?.viewPadding, initialPadding);

      await tester.pump(const Duration(milliseconds: 200));
      final afterTimeout = await pumpScope(
        tester,
        const MediaQueryData(
          size: portraitSize,
          viewPadding: EdgeInsets.zero,
          padding: EdgeInsets.zero,
        ),
      );
      expect(afterTimeout?.viewPadding, EdgeInsets.zero);
    });
  });

  group('AndroidHyperOsInsetsClamp', () {
    Future<MediaQueryData?> pumpClamp(
      WidgetTester tester,
      MediaQueryData data,
    ) async {
      MediaQueryData? captured;
      await tester.pumpWidget(
        Directionality(
          textDirection: TextDirection.ltr,
          child: MediaQuery(
            data: data,
            child: AndroidHyperOsInsetsClamp(
              child: Builder(
                builder: (context) {
                  captured = MediaQuery.of(context);
                  return const SizedBox.shrink();
                },
              ),
            ),
          ),
        ),
      );
      return captured;
    }

    testWidgets('passes child through with zero extra MediaQuery when normal', (
      tester,
    ) async {
      const normal = MediaQueryData(
        size: Size(400, 800),
        padding: EdgeInsets.only(top: 44, bottom: 20),
        viewPadding: EdgeInsets.only(top: 44, bottom: 34),
      );
      final captured = await pumpClamp(tester, normal);
      expect(
        find.descendant(
          of: find.byType(AndroidHyperOsInsetsClamp),
          matching: find.byType(MediaQuery),
        ),
        findsNothing,
      );
      expect(captured?.padding, normal.padding);
      expect(captured?.viewPadding, normal.viewPadding);

      // 恰好等于阈值 height * 0.3 (240.0) 仍视为正常态透传
      const atThreshold = MediaQueryData(
        size: Size(400, 800),
        padding: EdgeInsets.only(top: 240, bottom: 20),
        viewPadding: EdgeInsets.only(top: 240, bottom: 34),
      );
      final capturedThreshold = await pumpClamp(tester, atThreshold);
      expect(
        find.descendant(
          of: find.byType(AndroidHyperOsInsetsClamp),
          matching: find.byType(MediaQuery),
        ),
        findsNothing,
      );
      expect(capturedThreshold?.padding.top, 240);
      expect(capturedThreshold?.viewPadding.top, 240);
    });

    testWidgets('clamps abnormal padding.top and viewPadding.top to 20.0', (
      tester,
    ) async {
      const abnormal = MediaQueryData(
        size: Size(400, 800),
        padding: EdgeInsets.only(top: 600, bottom: 20),
        viewPadding: EdgeInsets.only(top: 620, bottom: 34),
      );
      final captured = await pumpClamp(tester, abnormal);
      expect(
        find.descendant(
          of: find.byType(AndroidHyperOsInsetsClamp),
          matching: find.byType(MediaQuery),
        ),
        findsOneWidget,
      );
      expect(captured?.padding, const EdgeInsets.only(top: 20.0, bottom: 20));
      expect(
        captured?.viewPadding,
        const EdgeInsets.only(top: 20.0, bottom: 34),
      );
    });

    testWidgets('clamps only the side exceeding threshold', (tester) async {
      const onlyViewPaddingAbnormal = MediaQueryData(
        size: Size(400, 800),
        padding: EdgeInsets.only(top: 44, bottom: 20),
        viewPadding: EdgeInsets.only(top: 620, bottom: 34),
      );
      final captured = await pumpClamp(tester, onlyViewPaddingAbnormal);
      expect(
        find.descendant(
          of: find.byType(AndroidHyperOsInsetsClamp),
          matching: find.byType(MediaQuery),
        ),
        findsOneWidget,
      );
      expect(captured?.padding, const EdgeInsets.only(top: 44, bottom: 20));
      expect(
        captured?.viewPadding,
        const EdgeInsets.only(top: 20.0, bottom: 34),
      );

      // 恢复正常后不再挂载额外 MediaQuery
      const recovered = MediaQueryData(
        size: Size(400, 800),
        padding: EdgeInsets.only(top: 44, bottom: 20),
        viewPadding: EdgeInsets.only(top: 44, bottom: 34),
      );
      final afterRecover = await pumpClamp(tester, recovered);
      expect(
        find.descendant(
          of: find.byType(AndroidHyperOsInsetsClamp),
          matching: find.byType(MediaQuery),
        ),
        findsNothing,
      );
      expect(afterRecover?.viewPadding.top, 44);
    });
  });
}
