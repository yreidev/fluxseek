import 'package:flutter_test/flutter_test.dart';
import 'package:fluxseek/utils/node_seek_url_parser.dart';

void main() {
  group('NodeSeekUrlParser NodeSeek routes', () {
    test('parses NodeSeek post links', () {
      final topic = NodeSeekUrlParser.parseTopic('/post-12345');

      expect(topic?.topicId, 12345);
      expect(topic?.postNumber, isNull);
    });

    test('parses NodeSeek post links with page number', () {
      final topic = NodeSeekUrlParser.parseTopic('/post-12345-2');

      expect(topic?.topicId, 12345);
      expect(topic?.postNumber, 11);
    });

    test('parses /user links as profile links', () {
      final user = NodeSeekUrlParser.parseUser('/user/example');

      expect(user?.username, 'example');
    });

    test('parses /space links as uid profile links', () {
      final user = NodeSeekUrlParser.parseUser('/space/6380');

      expect(user?.username, 'user6380');
      expect(user?.uid, 6380);
    });

    test('parses /member?q=<username> relative and absolute mention links', () {
      final relative = NodeSeekUrlParser.parseUser('/member?q=alice');
      expect(relative?.username, 'alice');
      expect(relative?.uid, isNull);
      expect(NodeSeekUrlParser.isUserLink('/member?q=alice'), isTrue);

      final absolute = NodeSeekUrlParser.parseUser(
        'https://www.nodeseek.com/member?q=bob_42&tab=posts',
      );
      expect(absolute?.username, 'bob_42');
      expect(absolute?.uid, isNull);
      expect(
        NodeSeekUrlParser.isUserLink('https://www.nodeseek.com/member?q=bob_42'),
        isTrue,
      );

      final encoded = NodeSeekUrlParser.parseUser(
        'https://www.nodeseek.com/member?q=%E6%B5%8B%E8%AF%95%E7%94%A8%E6%88%B7',
      );
      expect(encoded?.username, '测试用户');
    });

    test('ignores /member links without a non-empty q parameter', () {
      expect(NodeSeekUrlParser.parseUser('/member'), isNull);
      expect(NodeSeekUrlParser.parseUser('/member?q='), isNull);
      expect(NodeSeekUrlParser.parseUser('/member?q=%20%20'), isNull);
      expect(NodeSeekUrlParser.parseUser('/member?other=alice'), isNull);
      expect(NodeSeekUrlParser.isUserLink('/member'), isFalse);
      expect(NodeSeekUrlParser.isUserLink('/member?q='), isFalse);
    });
  });
}
