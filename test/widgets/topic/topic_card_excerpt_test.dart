import 'package:flutter_test/flutter_test.dart';
import 'package:fluxseek/providers/theme_provider.dart';
import 'package:fluxseek/widgets/topic/topic_card.dart';
import 'package:fluxseek/widgets/topic/topic_expandable_excerpt.dart';
import 'package:fluxseek/widgets/topic/topic_preview_dialog.dart';

void main() {
  setUp(() {
    TopicExpandableExcerpt.clearFetchCache();
  });

  group('TopicCard.shouldUseAnimatedAvatar', () {
    test('returns true only when config enabled and URL is animated', () {
      const enabledConfig = TopicCardDisplayConfig(animatedAvatar: true);
      const disabledConfig = TopicCardDisplayConfig(animatedAvatar: false);

      expect(
        TopicCard.shouldUseAnimatedAvatar(
          config: enabledConfig,
          imageUrl: 'https://www.nodeseek.com/avatar/1.gif',
        ),
        isTrue,
      );
      expect(
        TopicCard.shouldUseAnimatedAvatar(
          config: enabledConfig,
          imageUrl: 'https://www.nodeseek.com/avatar/1.webp?v=2',
        ),
        isTrue,
      );
      expect(
        TopicCard.shouldUseAnimatedAvatar(
          config: enabledConfig,
          imageUrl: 'https://www.nodeseek.com/avatar/1.png',
        ),
        isFalse,
      );
      expect(
        TopicCard.shouldUseAnimatedAvatar(
          config: disabledConfig,
          imageUrl: 'https://www.nodeseek.com/avatar/1.gif',
        ),
        isFalse,
      );
      expect(
        TopicCard.shouldUseAnimatedAvatar(
          config: enabledConfig,
          imageUrl: '',
        ),
        isFalse,
      );
    });
  });

  group('TopicPreviewDialog preload dedup', () {
    test('caches resolved first-post content and deduplicates concurrent loads', () async {
      var calls = 0;
      Future<String?> loader() async {
        calls++;
        await Future<void>.delayed(const Duration(milliseconds: 20));
        return '<p>hello world</p>';
      }

      final results = await Future.wait([
        TopicPreviewDialog.preloadWithLoader(90001, loader),
        TopicPreviewDialog.preloadWithLoader(90001, loader),
      ]);
      expect(results, ['<p>hello world</p>', '<p>hello world</p>']);
      expect(calls, 1);

      final cached = await TopicPreviewDialog.preloadWithLoader(90001, loader);
      expect(cached, '<p>hello world</p>');
      expect(calls, 1);
    });
  });
}
