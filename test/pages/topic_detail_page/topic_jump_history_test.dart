import 'package:flutter_test/flutter_test.dart';
import 'package:fluxseek/pages/topic_detail_page/widgets/topic_jump_history.dart';

void main() {
  group('TopicJumpHistory', () {
    test('records multi-level jumps and pops LIFO', () {
      final history = TopicJumpHistory();
      expect(history.canGoBack, isFalse);
      expect(history.targetPostNumber, isNull);

      expect(history.recordJump(fromPostNumber: 2, toPostNumber: 15), isTrue);
      expect(history.recordJump(fromPostNumber: 15, toPostNumber: 42), isTrue);
      expect(history.depth, 2);
      expect(history.targetPostNumber, 15);

      expect(history.pop(), 15);
      expect(history.depth, 1);
      expect(history.targetPostNumber, 2);

      expect(history.pop(), 2);
      expect(history.canGoBack, isFalse);
      expect(history.pop(), isNull);
    });

    test('ignores invalid, same-floor, and short adjacent jumps', () {
      final history = TopicJumpHistory();
      expect(history.recordJump(fromPostNumber: null, toPostNumber: 10), isFalse);
      expect(history.recordJump(fromPostNumber: 0, toPostNumber: 10), isFalse);
      expect(history.recordJump(fromPostNumber: 5, toPostNumber: 0), isFalse);
      expect(history.recordJump(fromPostNumber: 5, toPostNumber: 5), isFalse);
      expect(history.recordJump(fromPostNumber: 5, toPostNumber: 6), isFalse);
      expect(history.recordJump(fromPostNumber: 6, toPostNumber: 5), isFalse);
      expect(history.depth, 0);
    });

    test('deduplicates consecutive identical origins by updating target', () {
      final history = TopicJumpHistory();
      history.recordJump(fromPostNumber: 3, toPostNumber: 20);
      history.recordJump(fromPostNumber: 3, toPostNumber: 35);
      expect(history.depth, 1);
      expect(history.current?.postNumber, 3);
      expect(history.current?.targetPostNumber, 35);
    });

    test('caps stack at maxDepth and notifies listeners on clear', () {
      final history = TopicJumpHistory(maxDepth: 3);
      var notifications = 0;
      history.addListener(() => notifications++);

      history.recordJump(fromPostNumber: 1, toPostNumber: 10);
      history.recordJump(fromPostNumber: 10, toPostNumber: 20);
      history.recordJump(fromPostNumber: 20, toPostNumber: 30);
      history.recordJump(fromPostNumber: 30, toPostNumber: 40);

      expect(history.depth, 3);
      expect(history.entries.map((e) => e.postNumber).toList(), [10, 20, 30]);

      history.clear();
      expect(history.canGoBack, isFalse);
      expect(notifications, 5);

      // Clearing when already empty does not notify again
      history.clear();
      expect(notifications, 5);
    });
  });
}
