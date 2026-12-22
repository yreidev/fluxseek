import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fluxseek/l10n/s.dart';
import 'package:fluxseek/models/topic.dart';
import 'package:fluxseek/models/user.dart';
import 'package:fluxseek/modules/ldc_reward/providers/ldc_reward_provider.dart';
import 'package:fluxseek/providers/nodeseek_providers.dart';
import 'package:fluxseek/providers/theme_provider.dart';
import 'package:fluxseek/services/nodeseek/node_seek_client.dart';
import 'package:fluxseek/services/nodeseek/node_seek_service.dart';
import 'package:fluxseek/widgets/post/post_item/widgets/post_action_bar.dart';
import 'package:fluxseek/widgets/post/post_item/widgets/post_footer_section/post_footer_section.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

Post _buildPost({
  required int id,
  required int postNumber,
  int replyCount = 0,
  String username = 'alice',
  String cooked = '<p>sample post</p>',
}) {
  final ts = DateTime.utc(2026, 12, 22, 1, postNumber);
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
    replyCount: replyCount,
  );
}

class _FixedCurrentUserNotifier extends CurrentUserNotifier {
  final User? _user;

  _FixedCurrentUserNotifier(this._user);

  @override
  FutureOr<User?> build() => _user;
}

class _NullLdcRewardCredentialsNotifier extends LdcRewardCredentialsNotifier {
  @override
  Future<LdcRewardCredentials?> build() async => null;
}

class _SpyNodeSeekClient implements NodeSeekClient {
  _SpyNodeSeekClient({this.repliesToReturn = const []});

  final List<Post> repliesToReturn;
  final List<({int postId, int after})> getPostRepliesCalls = [];

  @override
  Future<List<Post>> getPostReplies(int postId, {int after = 1}) async {
    getPostRepliesCalls.add((postId: postId, after: after));
    return repliesToReturn;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

Future<Widget> _buildTestApp({
  required Post post,
  required NodeSeekClient client,
  void Function(int postNumber)? onJumpToPost,
  bool? isOfficialHostOverride,
  bool hideRepliesButton = false,
}) async {
  SharedPreferences.setMockInitialValues({});
  final prefs = await SharedPreferences.getInstance();

  return ProviderScope(
    overrides: [
      sharedPreferencesProvider.overrideWithValue(prefs),
      nodeSeekClientProvider.overrideWithValue(client),
      currentUserProvider.overrideWith(() => _FixedCurrentUserNotifier(null)),
      ldcRewardCredentialsProvider.overrideWith(
        _NullLdcRewardCredentialsNotifier.new,
      ),
    ],
    child: TranslationProvider(
      child: MaterialApp(
        locale: const Locale('zh'),
        home: Scaffold(
          body: SingleChildScrollView(
            child: PostFooterSection(
              post: post,
              topicId: 1001,
              topicHasAcceptedAnswer: false,
              acceptedAnswerPostNumber: null,
              padding: const EdgeInsets.all(12),
              onReply: null,
              onEdit: null,
              onShareAsImage: null,
              onRefreshPost: null,
              onJumpToPost: onJumpToPost,
              onSolutionChanged: null,
              hideRepliesButton: hideRepliesButton,
              isOfficialHostOverride: isOfficialHostOverride,
            ),
          ),
        ),
      ),
    ),
  );
}

void main() {
  setUpAll(() async {
    await LocaleSettings.setLocaleRaw('zh');
  });

  group('PostFooterSection reply count button', () {
    testWidgets(
      'official NodeSeek host OP hides chevron, jumps to #2, and never calls getPostReplies',
      (tester) async {
        expect(NodeSeekService.isOfficialHost, isTrue);

        final client = _SpyNodeSeekClient();
        final jumpedTo = <int>[];
        final opPost = _buildPost(id: 5001, postNumber: 1, replyCount: 6);

        await tester.pumpWidget(
          await _buildTestApp(
            post: opPost,
            client: client,
            onJumpToPost: jumpedTo.add,
          ),
        );
        await tester.pumpAndSettle();

        expect(find.byIcon(Icons.chat_bubble_outline_rounded), findsOneWidget);
        expect(find.text('6'), findsOneWidget);
        expect(find.byIcon(Icons.keyboard_arrow_down), findsNothing);
        expect(find.byIcon(Icons.keyboard_arrow_up), findsNothing);
        expect(find.byIcon(Icons.expand_more), findsNothing);

        await tester.tap(find.text('6'));
        await tester.pumpAndSettle();

        expect(jumpedTo, [2]);
        expect(client.getPostRepliesCalls, isEmpty);
      },
    );

    testWidgets(
      'official NodeSeek host OP with null onJumpToPost renders non-interactive pill',
      (tester) async {
        final client = _SpyNodeSeekClient();
        final opPost = _buildPost(id: 5002, postNumber: 1, replyCount: 6);

        await tester.pumpWidget(
          await _buildTestApp(
            post: opPost,
            client: client,
            onJumpToPost: null,
            isOfficialHostOverride: true,
          ),
        );
        await tester.pumpAndSettle();

        expect(find.byIcon(Icons.chat_bubble_outline_rounded), findsOneWidget);
        expect(find.text('6'), findsOneWidget);
        expect(find.byIcon(Icons.keyboard_arrow_down), findsNothing);

        final chipTapDetector = find.ancestor(
          of: find.text('6'),
          matching: find.descendant(
            of: find.byType(PostActionBar),
            matching: find.byType(GestureDetector),
          ),
        );
        expect(chipTapDetector, findsNothing);

        await tester.tap(find.text('6'));
        await tester.pumpAndSettle();
        expect(client.getPostRepliesCalls, isEmpty);
      },
    );

    testWidgets(
      'official NodeSeek host hides reply expand button on non-OP posts',
      (tester) async {
        final client = _SpyNodeSeekClient();
        final replyPost = _buildPost(id: 5003, postNumber: 2, replyCount: 3);

        await tester.pumpWidget(
          await _buildTestApp(
            post: replyPost,
            client: client,
            onJumpToPost: (_) {},
            isOfficialHostOverride: true,
          ),
        );
        await tester.pumpAndSettle();

        expect(find.byIcon(Icons.chat_bubble_outline_rounded), findsNothing);
        expect(find.text('3'), findsNothing);
        expect(find.byIcon(Icons.keyboard_arrow_down), findsNothing);
        expect(client.getPostRepliesCalls, isEmpty);
      },
    );

    testWidgets(
      'non-official host preserves chevron and Discourse inline expand toggle',
      (tester) async {
        final inlineReply = _buildPost(
          id: 6002,
          postNumber: 2,
          username: 'bob',
          cooked: '<p>inline reply body</p>',
        );
        final client = _SpyNodeSeekClient(repliesToReturn: [inlineReply]);
        final jumpedTo = <int>[];
        final opPost = _buildPost(id: 6001, postNumber: 1, replyCount: 6);

        await tester.pumpWidget(
          await _buildTestApp(
            post: opPost,
            client: client,
            onJumpToPost: jumpedTo.add,
            isOfficialHostOverride: false,
          ),
        );
        await tester.pumpAndSettle();

        expect(find.byIcon(Icons.chat_bubble_outline_rounded), findsOneWidget);
        expect(find.text('6'), findsOneWidget);
        expect(find.byIcon(Icons.keyboard_arrow_down), findsOneWidget);
        expect(find.byIcon(Icons.keyboard_arrow_up), findsNothing);

        // Tap to expand replies via getPostReplies
        await tester.tap(find.text('6'));
        await tester.pumpAndSettle();

        expect(jumpedTo, isEmpty);
        expect(client.getPostRepliesCalls, [(postId: 6001, after: 1)]);
        expect(find.byIcon(Icons.keyboard_arrow_up), findsOneWidget);
        expect(find.byIcon(Icons.keyboard_arrow_down), findsNothing);
        expect(find.text('bob'), findsOneWidget);

        // Tap again to collapse without re-fetching
        await tester.tap(find.text('6'));
        await tester.pumpAndSettle();

        expect(client.getPostRepliesCalls.length, 1);
        expect(find.byIcon(Icons.keyboard_arrow_down), findsOneWidget);
        expect(find.byIcon(Icons.keyboard_arrow_up), findsNothing);
        expect(find.text('bob'), findsNothing);
      },
    );
  });
}
