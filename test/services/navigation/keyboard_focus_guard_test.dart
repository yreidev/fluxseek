import 'package:flutter_test/flutter_test.dart';
import 'package:fluxseek/services/navigation/keyboard_focus_guard.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  group('KeyboardFocusGuard', () {
    testWidgets(
      'unfocuses editable field on PopupRoute push when keyboard is hidden',
      (tester) async {
        final focusNode = FocusNode();
        addTearDown(focusNode.dispose);

        final guard = KeyboardFocusGuard(
          viewInsetsBottomProvider: () => 0.0,
        );

        await tester.pumpWidget(
          MaterialApp(
            navigatorObservers: [guard],
            home: Scaffold(
              body: Builder(
                builder: (context) => Column(
                  children: [
                    TextField(focusNode: focusNode),
                    ElevatedButton(
                      onPressed: () => showDialog<void>(
                        context: context,
                        builder: (_) => const AlertDialog(title: Text('Menu')),
                      ),
                      child: const Text('Open'),
                    ),
                  ],
                ),
              ),
            ),
          ),
        );

        focusNode.requestFocus();
        await tester.pump();
        expect(focusNode.hasFocus, isTrue);

        await tester.tap(find.text('Open'));
        await tester.pumpAndSettle();

        expect(focusNode.hasFocus, isFalse);
        expect(guard.guardedPopupCount, 1);

        Navigator.of(tester.element(find.text('Menu'))).pop();
        await tester.pumpAndSettle();

        expect(guard.guardedPopupCount, 0);
        expect(focusNode.hasFocus, isFalse);
      },
    );

    testWidgets(
      'preserves focus when EditableText is readOnly (emoji/sticker panel)',
      (tester) async {
        final focusNode = FocusNode();
        addTearDown(focusNode.dispose);

        final guard = KeyboardFocusGuard(
          viewInsetsBottomProvider: () => 0.0,
        );

        await tester.pumpWidget(
          MaterialApp(
            navigatorObservers: [guard],
            home: Scaffold(
              body: Builder(
                builder: (context) => Column(
                  children: [
                    TextField(focusNode: focusNode, readOnly: true),
                    ElevatedButton(
                      onPressed: () => showDialog<void>(
                        context: context,
                        builder: (_) => const AlertDialog(title: Text('Menu')),
                      ),
                      child: const Text('Open'),
                    ),
                  ],
                ),
              ),
            ),
          ),
        );

        focusNode.requestFocus();
        await tester.pump();
        expect(focusNode.hasFocus, isTrue);

        await tester.tap(find.text('Open'));
        await tester.pumpAndSettle();

        expect(guard.guardedPopupCount, 0);
        expect(KeyboardFocusGuard.isReadOnlyEditable(focusNode), isTrue);
      },
    );

    testWidgets(
      'does not unfocus when keyboard inset is visible',
      (tester) async {
        final focusNode = FocusNode();
        addTearDown(focusNode.dispose);

        final guard = KeyboardFocusGuard(
          viewInsetsBottomProvider: () => 300.0,
        );

        await tester.pumpWidget(
          MaterialApp(
            navigatorObservers: [guard],
            home: Scaffold(
              body: Builder(
                builder: (context) => Column(
                  children: [
                    TextField(focusNode: focusNode),
                    ElevatedButton(
                      onPressed: () => showDialog<void>(
                        context: context,
                        builder: (_) => const AlertDialog(title: Text('Menu')),
                      ),
                      child: const Text('Open'),
                    ),
                  ],
                ),
              ),
            ),
          ),
        );

        focusNode.requestFocus();
        await tester.pump();

        await tester.tap(find.text('Open'));
        await tester.pumpAndSettle();

        expect(guard.guardedPopupCount, 0);
      },
    );

    testWidgets('respects custom preserveFocusPredicate', (tester) async {
      final focusNode = FocusNode(debugLabel: 'keep-me');
      addTearDown(focusNode.dispose);

      final guard = KeyboardFocusGuard(
        viewInsetsBottomProvider: () => 0.0,
        preserveFocusPredicate: (node) => node.debugLabel == 'keep-me',
      );

      await tester.pumpWidget(
        MaterialApp(
          navigatorObservers: [guard],
          home: Scaffold(
            body: Builder(
              builder: (context) => Column(
                children: [
                  TextField(focusNode: focusNode),
                  ElevatedButton(
                    onPressed: () => showDialog<void>(
                      context: context,
                      builder: (_) => const AlertDialog(title: Text('Menu')),
                    ),
                    child: const Text('Open'),
                  ),
                ],
              ),
            ),
          ),
        ),
      );

      focusNode.requestFocus();
      await tester.pump();

      await tester.tap(find.text('Open'));
      await tester.pumpAndSettle();

      expect(guard.guardedPopupCount, 0);
    });
  });
}
