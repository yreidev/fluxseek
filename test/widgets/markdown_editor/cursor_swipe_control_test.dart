import 'package:flutter_test/flutter_test.dart';
import 'package:fluxseek/widgets/markdown_editor/cursor_swipe_control.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('computeNextCursorSelection', () {
    test('moves collapsed cursor and clamps to bounds', () {
      expect(
        computeNextCursorSelection(
          const TextSelection.collapsed(offset: 3),
          10,
          2,
          expandSelection: false,
        ),
        const TextSelection.collapsed(offset: 5),
      );
      expect(
        computeNextCursorSelection(
          const TextSelection.collapsed(offset: 1),
          10,
          -5,
          expandSelection: false,
        ),
        const TextSelection.collapsed(offset: 0),
      );
      expect(
        computeNextCursorSelection(
          const TextSelection.collapsed(offset: 8),
          10,
          9,
          expandSelection: false,
        ),
        const TextSelection.collapsed(offset: 10),
      );
    });

    test('anchors baseOffset when expandSelection is true', () {
      expect(
        computeNextCursorSelection(
          const TextSelection(baseOffset: 4, extentOffset: 4),
          10,
          3,
          expandSelection: true,
        ),
        const TextSelection(baseOffset: 4, extentOffset: 7),
      );
      expect(
        computeNextCursorSelection(
          const TextSelection(baseOffset: 4, extentOffset: 7),
          10,
          -5,
          expandSelection: true,
        ),
        const TextSelection(baseOffset: 4, extentOffset: 2),
      );
    });

    test('handles invalid selection gracefully', () {
      expect(
        computeNextCursorSelection(
          const TextSelection.collapsed(offset: -1),
          6,
          -2,
          expandSelection: false,
        ),
        const TextSelection.collapsed(offset: 4),
      );
    });
  });

  group('CursorSwipeControl widget', () {
    testWidgets('drags cursor in 12px steps and toggles selection mode on tap',
        (tester) async {
      SharedPreferences.setMockInitialValues({});
      final controller = TextEditingController(text: 'abcdefghij')
        ..selection = const TextSelection.collapsed(offset: 2);
      bool? expanded;

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Center(
              child: CursorSwipeControl(
                controller: controller,
                stepWidth: 12,
                showHintOverride: false,
                onExpandSelectionChanged: (v) => expanded = v,
              ),
            ),
          ),
        ),
      );

      final center = tester.getCenter(find.byType(CursorSwipeControl));
      // Drag right by 36px -> 3 steps (2 -> 5)
      final gesture = await tester.startGesture(center);
      await gesture.moveBy(const Offset(36, 0));
      await gesture.up();
      await tester.pump();
      expect(controller.selection, const TextSelection.collapsed(offset: 5));

      // Tap toggles expand selection mode
      await tester.tap(find.byType(CursorSwipeControl));
      await tester.pump();
      expect(expanded, isTrue);

      // Drag left by 24px -> extends selection backward (base=5, extent=3)
      final gesture2 = await tester.startGesture(center);
      await gesture2.moveBy(const Offset(-24, 0));
      await gesture2.up();
      await tester.pump();
      expect(
        controller.selection,
        const TextSelection(baseOffset: 5, extentOffset: 3),
      );

      controller.dispose();
    });
  });
}
