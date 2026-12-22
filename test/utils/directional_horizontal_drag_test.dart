import 'package:flutter_test/flutter_test.dart';
import 'package:fluxseek/utils/directional_horizontal_drag.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  group('evaluateDirectionalHorizontalDrag', () {
    test('stays pending below 20dp minimum slop', () {
      expect(
        evaluateDirectionalHorizontalDrag(delta: const Offset(19, 0)),
        DirectionalDragDecision.pending,
      );
      expect(
        evaluateDirectionalHorizontalDrag(delta: const Offset(12, 2)),
        DirectionalDragDecision.pending,
      );
    });

    test('clamps touch slop to [20, 24] range', () {
      // 小于 20 时抬升至 20
      expect(
        evaluateDirectionalHorizontalDrag(
          delta: const Offset(18, 0),
          touchSlop: 8,
        ),
        DirectionalDragDecision.pending,
      );
      expect(
        evaluateDirectionalHorizontalDrag(
          delta: const Offset(20, 0),
          touchSlop: 8,
        ),
        DirectionalDragDecision.accept,
      );

      // 大于 24 时封顶至 24
      expect(
        evaluateDirectionalHorizontalDrag(
          delta: const Offset(23, 0),
          touchSlop: 40,
        ),
        DirectionalDragDecision.pending,
      );
      expect(
        evaluateDirectionalHorizontalDrag(
          delta: const Offset(24, 0),
          touchSlop: 40,
        ),
        DirectionalDragDecision.accept,
      );
    });

    test('enforces 2.5x horizontal-to-vertical direction ratio', () {
      expect(
        evaluateDirectionalHorizontalDrag(delta: const Offset(25, 10)),
        DirectionalDragDecision.accept,
      );
      expect(
        evaluateDirectionalHorizontalDrag(delta: const Offset(24, 10)),
        DirectionalDragDecision.reject,
      );
      expect(
        evaluateDirectionalHorizontalDrag(delta: const Offset(5, 22)),
        DirectionalDragDecision.reject,
      );
    });

    test('rejects leftward drags when requirePositiveDx is true', () {
      expect(
        evaluateDirectionalHorizontalDrag(
          delta: const Offset(-22, 0),
          requirePositiveDx: true,
        ),
        DirectionalDragDecision.reject,
      );
      expect(
        evaluateDirectionalHorizontalDrag(
          delta: const Offset(22, 0),
          requirePositiveDx: true,
        ),
        DirectionalDragDecision.accept,
      );
    });
  });

  group('DirectionalHorizontalDragGestureRecognizer', () {
    test('uses onlyAcceptDragOnThreshold and 365 minFlingVelocity defaults', () {
      final recognizer = DirectionalHorizontalDragGestureRecognizer();
      addTearDown(recognizer.dispose);

      expect(recognizer.onlyAcceptDragOnThreshold, isTrue);
      expect(recognizer.minTouchHorizontalSlop, 20.0);
      expect(recognizer.maxTouchHorizontalSlop, 24.0);
      expect(recognizer.directionRatio, 2.5);
      expect(recognizer.minFlingVelocity, 365.0);
    });

    testWidgets('accepts clear horizontal swipe and rejects diagonal vertical scroll', (
      tester,
    ) async {
      var dragUpdates = 0;

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: RawGestureDetector(
              behavior: HitTestBehavior.opaque,
              gestures: <Type, GestureRecognizerFactory>{
                DirectionalHorizontalDragGestureRecognizer:
                    GestureRecognizerFactoryWithHandlers<
                      DirectionalHorizontalDragGestureRecognizer
                    >(
                      () => DirectionalHorizontalDragGestureRecognizer(
                        requirePositiveDx: true,
                      ),
                      (instance) {
                        instance.onUpdate = (_) => dragUpdates++;
                      },
                    ),
              },
              child: const SizedBox(width: 400, height: 400),
            ),
          ),
        ),
      );

      // 偏斜拖动（20, 12 -> 比率 < 2.5x）应被拒绝
      final rejectedGesture = await tester.startGesture(const Offset(50, 100));
      await rejectedGesture.moveBy(const Offset(24, 12));
      await rejectedGesture.moveBy(const Offset(40, 0));
      await rejectedGesture.up();
      await tester.pump();
      expect(dragUpdates, 0);

      // 清晰向右拖动（30, 4 -> 比率 7.5x）应被接受
      final acceptedGesture = await tester.startGesture(const Offset(50, 100));
      await acceptedGesture.moveBy(const Offset(30, 4));
      await acceptedGesture.moveBy(const Offset(20, 0));
      await acceptedGesture.up();
      await tester.pump();
      expect(dragUpdates, greaterThan(0));
    });
  });

  group('DirectionalPagingScrollPhysics', () {
    test('exposes minFlingVelocity 365.0', () {
      const physics = DirectionalPagingScrollPhysics();
      expect(physics.minFlingVelocity, 365.0);
      expect(physics.applyTo(null).minFlingVelocity, 365.0);
    });
  });
}
