import 'package:flutter_test/flutter_test.dart';
import 'package:fluxseek/services/clipboard_topic_link_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    ClipboardTopicLinkService.resetMemoryCache();
  });

  group('ClipboardTopicLinkService.extractTopicLink', () {
    test('parses official NodeSeek /post-<id>-<page> links', () {
      final match = ClipboardTopicLinkService.extractTopicLink(
        'https://www.nodeseek.com/post-12345-2',
      );
      expect(match, isNotNull);
      expect(match!.topicInfo.topicId, 12345);
      expect(match.topicInfo.postNumber, 11);
      expect(match.normalizedUrl, 'https://www.nodeseek.com/post-12345-2');
    });

    test('normalizes bare apex domain and page 1', () {
      final matchA = ClipboardTopicLinkService.extractTopicLink(
        'https://nodeseek.com/post-999-1',
      );
      final matchB = ClipboardTopicLinkService.extractTopicLink(
        'http://www.nodeseek.com/post-999',
      );
      expect(matchA, isNotNull);
      expect(matchB, isNotNull);
      expect(matchA!.normalizedUrl, 'https://www.nodeseek.com/post-999-1');
      expect(matchB!.normalizedUrl, 'https://www.nodeseek.com/post-999-1');
      expect(matchA.hash, matchB.hash);
    });

    test('strips trailing Chinese and English punctuation', () {
      final match = ClipboardTopicLinkService.extractTopicLink(
        '快看这个帖子：https://www.nodeseek.com/post-45678-3）。',
      );
      expect(match, isNotNull);
      expect(match!.topicInfo.topicId, 45678);
      expect(match.topicInfo.postNumber, 21);
      expect(match.normalizedUrl, 'https://www.nodeseek.com/post-45678-3');
    });

    test('normalizes legacy /t/ links to NodeSeek /post-<id>-<page> URLs', () {
      final legacyRoot = ClipboardTopicLinkService.extractTopicLink(
        'https://www.nodeseek.com/t/12345',
      );
      final legacyWithSlug = ClipboardTopicLinkService.extractTopicLink(
        'https://www.nodeseek.com/t/post-12345/12345',
      );
      final legacyWithFloor = ClipboardTopicLinkService.extractTopicLink(
        'https://www.nodeseek.com/t/12345/15',
      );
      final canonical = ClipboardTopicLinkService.extractTopicLink(
        'https://www.nodeseek.com/post-12345-1',
      );

      expect(legacyRoot, isNotNull);
      expect(legacyWithSlug, isNotNull);
      expect(legacyWithFloor, isNotNull);
      expect(canonical, isNotNull);

      expect(legacyRoot!.normalizedUrl, 'https://www.nodeseek.com/post-12345-1');
      expect(
        legacyWithSlug!.normalizedUrl,
        'https://www.nodeseek.com/post-12345-1',
      );
      expect(
        legacyWithFloor!.normalizedUrl,
        'https://www.nodeseek.com/post-12345-2',
      );
      expect(legacyRoot.hash, canonical!.hash);
      expect(legacyWithSlug.hash, canonical.hash);
    });

    test('ignores non-NodeSeek hosts and embedded query links', () {
      expect(
        ClipboardTopicLinkService.extractTopicLink(
          'https://example.com/post-12345-1',
        ),
        isNull,
      );
      expect(
        ClipboardTopicLinkService.extractTopicLink(
          'https://example.com/?url=https://www.nodeseek.com/post-12345-1',
        ),
        isNull,
      );
      expect(
        ClipboardTopicLinkService.extractTopicLink(
          'mailto:https://www.nodeseek.com/post-12345-1',
        ),
        isNull,
      );
      expect(
        ClipboardTopicLinkService.extractTopicLink('https://www.nodeseek.com/'),
        isNull,
      );
    });
  });

  group('ClipboardTopicLinkService FNV-1a dedup', () {
    test('fnv1aHash is deterministic and distinct', () {
      final h1 = ClipboardTopicLinkService.fnv1aHash(
        'https://www.nodeseek.com/post-1-1',
      );
      final h2 = ClipboardTopicLinkService.fnv1aHash(
        'https://www.nodeseek.com/post-1-1',
      );
      final h3 = ClipboardTopicLinkService.fnv1aHash(
        'https://www.nodeseek.com/post-2-1',
      );
      expect(h1, h2);
      expect(h1, isNot(h3));
    });

    test('deduplicates repeated clipboard content in memory and prefs', () async {
      final prefs = await SharedPreferences.getInstance();
      final first = await ClipboardTopicLinkService.checkClipboard(
        prefs: prefs,
        readClipboard: () async => 'https://www.nodeseek.com/post-777-1',
      );
      expect(first, isNotNull);

      final second = await ClipboardTopicLinkService.checkClipboard(
        prefs: prefs,
        readClipboard: () async => 'https://www.nodeseek.com/post-777-1',
      );
      expect(second, isNull);

      // 重置内存缓存后，SharedPreferences 仍能拦截上一次已提示过的链接
      ClipboardTopicLinkService.resetMemoryCache();
      final afterRestart = await ClipboardTopicLinkService.checkClipboard(
        prefs: prefs,
        readClipboard: () async => 'https://nodeseek.com/post-777',
      );
      expect(afterRestart, isNull);

      // 新链接正常放行
      final newer = await ClipboardTopicLinkService.checkClipboard(
        prefs: prefs,
        readClipboard: () async => 'https://www.nodeseek.com/post-888-1',
      );
      expect(newer, isNotNull);
      expect(newer!.topicInfo.topicId, 888);
    });
  });
}
