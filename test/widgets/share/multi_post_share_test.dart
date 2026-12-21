import 'package:flutter_test/flutter_test.dart';
import 'package:fluxseek/l10n/s.dart';
import 'package:fluxseek/models/topic.dart';
import 'package:fluxseek/services/local_notification_service.dart';
import 'package:fluxseek/widgets/share/share_image_preview.dart';
import 'package:fluxseek/widgets/share/share_image_widget.dart';
import 'package:material_ui/material_ui.dart';

Post _buildPost({
  required int id,
  required int postNumber,
  required String username,
  String cooked = '<p>sample content</p>',
}) {
  final ts = DateTime.utc(2026, 12, 20, 10, postNumber % 60);
  return Post(
    id: id,
    username: username,
    avatarTemplate: '',
    cooked: cooked,
    postNumber: postNumber,
    postType: 1,
    updatedAt: ts,
    createdAt: ts,
    likeCount: 0,
    replyCount: 0,
  );
}

TopicDetail _buildDetail(List<Post> posts) {
  return TopicDetail(
    id: 9001,
    title: 'NodeSeek 多楼层分享测试',
    slug: 'multi-share-test',
    postsCount: posts.length,
    postStream: PostStream(
      posts: posts,
      stream: posts.map((p) => p.id).toList(),
    ),
    categoryId: 1,
    closed: false,
    archived: false,
    createdBy: TopicUser(id: 1, username: 'alice', avatarTemplate: ''),
  );
}

void main() {
  setUpAll(() async {
    await LocaleSettings.setLocaleRaw('zh');
  });

  group('ShareImageLayoutHelper', () {
    test('deduplicates, sorts by floor number, and enforces cap', () {
      final posts = [
        _buildPost(id: 5, postNumber: 5, username: 'u5'),
        _buildPost(id: 1, postNumber: 1, username: 'alice'),
        _buildPost(id: 5, postNumber: 5, username: 'u5_dup'),
        _buildPost(id: 3, postNumber: 3, username: 'u3'),
      ];

      final normalized = ShareImageLayoutHelper.normalizePosts(posts);
      expect(normalized.map((p) => p.postNumber).toList(), [1, 3, 5]);
      expect(normalized.last.username, 'u5');

      final many = [
        for (var i = 1; i <= 25; i++)
          _buildPost(id: i, postNumber: i, username: 'u$i'),
      ];
      final capped = ShareImageLayoutHelper.normalizePosts(many);
      expect(capped.length, ShareImageLayoutHelper.maxSelectedPosts);
    });

    test('formats floor summary for single, contiguous, sparse, and large lists', () {
      expect(
        ShareImageLayoutHelper.formatFloorSummary([
          _buildPost(id: 1, postNumber: 1, username: 'a'),
        ]),
        '#1',
      );
      expect(
        ShareImageLayoutHelper.formatFloorSummary([
          _buildPost(id: 1, postNumber: 1, username: 'a'),
          _buildPost(id: 2, postNumber: 2, username: 'b'),
          _buildPost(id: 3, postNumber: 3, username: 'c'),
        ]),
        '#1–#3',
      );
      expect(
        ShareImageLayoutHelper.formatFloorSummary([
          _buildPost(id: 1, postNumber: 1, username: 'a'),
          _buildPost(id: 3, postNumber: 3, username: 'c'),
          _buildPost(id: 7, postNumber: 7, username: 'g'),
        ]),
        '#1 · #3 · #7',
      );
      expect(
        ShareImageLayoutHelper.formatFloorSummary([
          _buildPost(id: 1, postNumber: 1, username: 'a'),
          _buildPost(id: 3, postNumber: 3, username: 'c'),
          _buildPost(id: 5, postNumber: 5, username: 'e'),
          _buildPost(id: 8, postNumber: 8, username: 'h'),
          _buildPost(id: 12, postNumber: 12, username: 'l'),
        ]),
        '#1 · #3 · #5 … #12',
      );
    });

    test('picks OP post and extracts plain preview safely', () {
      final p2 = _buildPost(id: 2, postNumber: 2, username: 'bob');
      final p1 = _buildPost(id: 1, postNumber: 1, username: 'alice');
      expect(ShareImageLayoutHelper.pickOpPost(_buildDetail([p2, p1]))?.id, 1);

      expect(
        ShareImageLayoutHelper.extractPlainPreview(
          '<style>a{}</style><p>Hello <b>NodeSeek</b></p>',
        ),
        'Hello NodeSeek',
      );
    });
  });

  group('ShareImageWidget', () {
    Widget wrap(Widget child) {
      return TranslationProvider(
        child: MaterialApp(
          navigatorKey: navigatorKey,
          locale: const Locale('zh'),
          home: Scaffold(body: SingleChildScrollView(child: child)),
        ),
      );
    }

    testWidgets('renders multi-post share card with floor badges & authors', (
      tester,
    ) async {
      final p1 = _buildPost(
        id: 1,
        postNumber: 1,
        username: 'alice',
        cooked: '<p>OP content</p>',
      );
      final p3 = _buildPost(
        id: 3,
        postNumber: 3,
        username: 'charlie',
        cooked: '<p>Third floor reply</p>',
      );
      final p5 = _buildPost(
        id: 5,
        postNumber: 5,
        username: 'dave',
        cooked: '<p>Fifth floor reply</p>',
      );
      final detail = _buildDetail([p1, p3, p5]);
      final key = GlobalKey();

      await tester.pumpWidget(
        wrap(
          ShareImageWidget(
            detail: detail,
            posts: [p5, p1, p3],
            repaintBoundaryKey: key,
            shareTheme: ShareImageTheme.classic,
            contentBuilder: (_, post, style) => Text(
              ShareImageLayoutHelper.extractPlainPreview(post.cooked),
              style: style,
            ),
          ),
        ),
      );
      await tester.pump();

      expect(find.text('NodeSeek 多楼层分享测试'), findsOneWidget);
      expect(find.text('#1'), findsOneWidget);
      expect(find.text('#3'), findsOneWidget);
      expect(find.text('#5'), findsOneWidget);
      expect(find.text('#1 · #3 · #5'), findsOneWidget);
      expect(find.text('OP content'), findsOneWidget);
      expect(find.text('Third floor reply'), findsOneWidget);
      expect(find.text('Fifth floor reply'), findsOneWidget);
      expect(find.text('楼主'), findsOneWidget);
      expect(find.text('共 3 楼'), findsOneWidget);
    });

    testWidgets('renders single OP card and empty fallback cleanly', (
      tester,
    ) async {
      final p1 = _buildPost(
        id: 1,
        postNumber: 1,
        username: 'alice',
        cooked: '<p>Only OP</p>',
      );
      final key = GlobalKey();

      await tester.pumpWidget(
        wrap(
          ShareImageWidget(
            detail: _buildDetail([p1]),
            repaintBoundaryKey: key,
            shareTheme: ShareImageTheme.dark,
            contentBuilder: (_, post, style) => Text(
              ShareImageLayoutHelper.extractPlainPreview(post.cooked),
              style: style,
            ),
          ),
        ),
      );
      await tester.pump();

      expect(find.text('Only OP'), findsOneWidget);
      expect(find.text('共 1 楼'), findsNothing);

      await tester.pumpWidget(
        wrap(
          ShareImageWidget(
            detail: _buildDetail(const []),
            repaintBoundaryKey: GlobalKey(),
            shareTheme: ShareImageTheme.light,
          ),
        ),
      );
      await tester.pump();

      expect(find.text('暂无内容'), findsOneWidget);
    });
  });
}
