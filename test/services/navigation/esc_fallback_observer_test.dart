import 'package:flutter_test/flutter_test.dart';
import 'package:fluxseek/widgets/esc_fallback_observer.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  setUp(EscFallbackObserver.resetForTest);
  tearDown(EscFallbackObserver.resetForTest);

  group('EscFallbackObserver', () {
    testWidgets('pops pushed page on handleEscape and respects PopScope', (
      tester,
    ) async {
      final observer = EscFallbackObserver();
      addTearDown(observer.dispose);
      var blockedCount = 0;

      await tester.pumpWidget(
        MaterialApp(
          navigatorObservers: [observer],
          home: Scaffold(
            body: Builder(
              builder: (context) => ElevatedButton(
                onPressed: () => Navigator.of(context).push(
                  MaterialPageRoute<void>(
                    builder: (_) => PopScope(
                      canPop: false,
                      onPopInvokedWithResult: (didPop, _) {
                        if (!didPop) blockedCount++;
                      },
                      child: const Scaffold(body: Text('BlockedPage')),
                    ),
                  ),
                ),
                child: const Text('Push'),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('Push'));
      await tester.pumpAndSettle();
      expect(find.text('BlockedPage'), findsOneWidget);

      expect(EscFallbackObserver.handleEscape(), isTrue);
      await tester.pumpAndSettle();

      // PopScope 阻止了弹出，但回调被正确触发
      expect(blockedCount, 1);
      expect(find.text('BlockedPage'), findsOneWidget);
    });

    testWidgets(
      'pops nested navigator popup before outer navigator route (LIFO)',
      (tester) async {
        final outerObserver = EscFallbackObserver();
        final innerObserver = EscFallbackObserver();
        addTearDown(outerObserver.dispose);
        addTearDown(innerObserver.dispose);

        await tester.pumpWidget(
          MaterialApp(
            navigatorObservers: [outerObserver],
            home: Scaffold(
              body: Navigator(
                observers: [innerObserver],
                onGenerateRoute: (_) => MaterialPageRoute<void>(
                  builder: (nestedCtx) => Scaffold(
                    body: ElevatedButton(
                      onPressed: () => showDialog<void>(
                        context: nestedCtx,
                        useRootNavigator: false,
                        builder: (_) => const AlertDialog(
                          title: Text('NestedDialog'),
                        ),
                      ),
                      child: const Text('OpenNestedDialog'),
                    ),
                  ),
                ),
              ),
            ),
          ),
        );

        await tester.tap(find.text('OpenNestedDialog'));
        await tester.pumpAndSettle();
        expect(find.text('NestedDialog'), findsOneWidget);

        expect(EscFallbackObserver.handleEscape(), isTrue);
        await tester.pumpAndSettle();

        expect(find.text('NestedDialog'), findsNothing);
        expect(find.text('OpenNestedDialog'), findsOneWidget);
        expect(EscFallbackObserver.handleEscape(), isFalse);
      },
    );
  });
}
