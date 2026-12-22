import 'package:flutter_test/flutter_test.dart';
import 'package:fluxseek/l10n/s.dart';
import 'package:fluxseek/services/local_notification_service.dart';
import 'package:fluxseek/widgets/common/relative_time_text.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() async {
    await LocaleSettings.setLocaleRaw('zh');
    RelativeTimeTicker.instance.resetStatsForTesting();
  });

  Widget wrap(Widget child, {bool tickerEnabled = true}) {
    return TranslationProvider(
      child: MaterialApp(
        navigatorKey: navigatorKey,
        home: TickerMode(
          enabled: tickerEnabled,
          child: Scaffold(body: child),
        ),
      ),
    );
  }

  group('RelativeTimeText shared global ticker', () {
    testWidgets(
      '50 mounted RelativeTimeText widgets share exactly 1 global 30s timer',
      (tester) async {
        final now = DateTime.now();
        await tester.pumpWidget(
          wrap(
            SingleChildScrollView(
              child: Column(
                children: [
                  for (var i = 0; i < 50; i++)
                    RelativeTimeText(
                      dateTime: now.subtract(Duration(minutes: i + 1)),
                    ),
                ],
              ),
            ),
          ),
        );

        expect(RelativeTimeTicker.instance.listenerCount, 50);
        expect(RelativeTimeTicker.instance.isTimerActive, isTrue);
        expect(RelativeTimeTicker.instance.debugTimerCreationCount, 1);

        final initialTick = RelativeTimeTicker.instance.value;

        // 29 秒时不触发 tick
        await tester.pump(const Duration(seconds: 29));
        expect(RelativeTimeTicker.instance.value, initialTick);

        // 满 30 秒时触发 1 次全局共享 tick
        await tester.pump(const Duration(seconds: 1));
        expect(RelativeTimeTicker.instance.value, initialTick + 1);
        expect(RelativeTimeTicker.instance.debugTimerCreationCount, 1);

        // 再过 30 秒再触发 1 次，仍然只创建过 1 个共享 Timer
        await tester.pump(RelativeTimeTicker.tickInterval);
        expect(RelativeTimeTicker.instance.value, initialTick + 2);
        expect(RelativeTimeTicker.instance.debugTimerCreationCount, 1);

        // 全部卸载后立即停止定时器，无悬挂 Timer 泄漏
        await tester.pumpWidget(const SizedBox.shrink());
        expect(RelativeTimeTicker.instance.listenerCount, 0);
        expect(RelativeTimeTicker.instance.isTimerActive, isFalse);
      },
    );

    testWidgets('null dateTime does not start or subscribe to shared timer', (
      tester,
    ) async {
      await tester.pumpWidget(
        wrap(
          const Column(
            children: [
              RelativeTimeText(dateTime: null),
              RelativeTimeText(dateTime: null),
              RelativeTimeText(dateTime: null),
            ],
          ),
        ),
      );

      expect(RelativeTimeTicker.instance.listenerCount, 0);
      expect(RelativeTimeTicker.instance.isTimerActive, isFalse);
      expect(RelativeTimeTicker.instance.debugTimerCreationCount, 0);
    });

    testWidgets(
      'TickerMode disabled unsubscribes and stops timer, re-enabling restarts it',
      (tester) async {
        final timestamp = DateTime.now().subtract(const Duration(minutes: 5));

        Widget buildTree({required bool tickerEnabled}) => wrap(
          Column(
            children: [
              for (var i = 0; i < 5; i++) RelativeTimeText(dateTime: timestamp),
            ],
          ),
          tickerEnabled: tickerEnabled,
        );

        await tester.pumpWidget(buildTree(tickerEnabled: true));
        expect(RelativeTimeTicker.instance.listenerCount, 5);
        expect(RelativeTimeTicker.instance.isTimerActive, isTrue);
        expect(RelativeTimeTicker.instance.debugTimerCreationCount, 1);

        // 页面切后台/不可见时自动退订并停表
        await tester.pumpWidget(buildTree(tickerEnabled: false));
        expect(RelativeTimeTicker.instance.listenerCount, 0);
        expect(RelativeTimeTicker.instance.isTimerActive, isFalse);

        // 切回可见时重新订阅并启动单个共享定时器
        await tester.pumpWidget(buildTree(tickerEnabled: true));
        expect(RelativeTimeTicker.instance.listenerCount, 5);
        expect(RelativeTimeTicker.instance.isTimerActive, isTrue);
        expect(RelativeTimeTicker.instance.debugTimerCreationCount, 2);

        await tester.pumpWidget(const SizedBox.shrink());
        expect(RelativeTimeTicker.instance.listenerCount, 0);
        expect(RelativeTimeTicker.instance.isTimerActive, isFalse);
      },
    );

    testWidgets(
      'timer stays active during partial unmounts and stops only when count reaches 0',
      (tester) async {
        final timestamp = DateTime.now().subtract(const Duration(hours: 2));

        Widget buildCount(int count) => wrap(
          Column(
            children: [
              for (var i = 0; i < count; i++)
                RelativeTimeText(key: ValueKey(i), dateTime: timestamp),
            ],
          ),
        );

        await tester.pumpWidget(buildCount(3));
        expect(RelativeTimeTicker.instance.listenerCount, 3);
        expect(RelativeTimeTicker.instance.isTimerActive, isTrue);
        expect(RelativeTimeTicker.instance.debugTimerCreationCount, 1);

        await tester.pumpWidget(buildCount(1));
        expect(RelativeTimeTicker.instance.listenerCount, 1);
        expect(RelativeTimeTicker.instance.isTimerActive, isTrue);
        expect(RelativeTimeTicker.instance.debugTimerCreationCount, 1);

        await tester.pumpWidget(buildCount(0));
        expect(RelativeTimeTicker.instance.listenerCount, 0);
        expect(RelativeTimeTicker.instance.isTimerActive, isFalse);
      },
    );
  });
}
