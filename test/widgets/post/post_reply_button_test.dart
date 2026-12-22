import 'dart:async';

import 'package:app_icons/app_icons.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fluxseek/l10n/s.dart';
import 'package:fluxseek/models/topic.dart';
import 'package:fluxseek/models/user.dart';
import 'package:fluxseek/providers/nodeseek_providers.dart';
import 'package:fluxseek/providers/theme_provider.dart';
import 'package:fluxseek/services/nodeseek/node_seek_client.dart';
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

class _SpyNodeSeekClient implements NodeSeekClient {
  final List<Symbol> invocations = [];

  @override
  dynamic noSuchMethod(Invocation invocation) {
    invocations.add(invocation.memberName);
    return super.noSuchMethod(invocation);
  }
}

Future<Widget> _buildTestApp({
  required Post post,
  required NodeSeekClient client,
  void Function(int postNumber)? onJumpToPost,
  bool hideRepliesButton = false,
}) async {
  SharedPreferences.setMockInitialValues({});
  final prefs = await SharedPreferences.getInstance();

  return ProviderScope(
    overrides: [
      sharedPreferencesProvider.overrideWithValue(prefs),
      nodeSeekClientProvider.overrideWithValue(client),
      currentUserProvider.overrideWith(() => _FixedCurrentUserNotifier(null)),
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
      'OP hides chevron, jumps to #2, and never calls getPostReplies',
      (tester) async {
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

        expect(find.byIcon(Symbols.chat_bubble_rounded), findsOneWidget);
        expect(find.text('6'), findsOneWidget);
        expect(find.byIcon(Symbols.keyboard_arrow_down_rounded), findsNothing);
        expect(find.byIcon(Symbols.keyboard_arrow_up_rounded), findsNothing);
        expect(find.byIcon(Symbols.expand_more_rounded), findsNothing);

        await tester.tap(find.text('6'));
        await tester.pumpAndSettle();

        expect(jumpedTo, [2]);
        expect(client.invocations, isEmpty);
      },
    );

    testWidgets(
      'OP with null onJumpToPost renders non-interactive pill',
      (tester) async {
        final client = _SpyNodeSeekClient();
        final opPost = _buildPost(id: 5002, postNumber: 1, replyCount: 6);

        await tester.pumpWidget(
          await _buildTestApp(
            post: opPost,
            client: client,
            onJumpToPost: null,
          ),
        );
        await tester.pumpAndSettle();

        expect(find.byIcon(Symbols.chat_bubble_rounded), findsOneWidget);
        expect(find.text('6'), findsOneWidget);
        expect(find.byIcon(Symbols.keyboard_arrow_down_rounded), findsNothing);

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
        expect(client.invocations, isEmpty);
      },
    );

    testWidgets(
      'hides reply count button on non-OP posts',
      (tester) async {
        final client = _SpyNodeSeekClient();
        final replyPost = _buildPost(id: 5003, postNumber: 2, replyCount: 3);

        await tester.pumpWidget(
          await _buildTestApp(
            post: replyPost,
            client: client,
            onJumpToPost: (_) {},
          ),
        );
        await tester.pumpAndSettle();

        expect(find.byIcon(Symbols.chat_bubble_rounded), findsNothing);
        expect(find.text('3'), findsNothing);
        expect(find.byIcon(Symbols.keyboard_arrow_down_rounded), findsNothing);
        expect(client.invocations, isEmpty);
      },
    );

    testWidgets(
      'hides OP reply count button when hideRepliesButton is true',
      (tester) async {
        final client = _SpyNodeSeekClient();
        final opPost = _buildPost(id: 5004, postNumber: 1, replyCount: 6);

        await tester.pumpWidget(
          await _buildTestApp(
            post: opPost,
            client: client,
            onJumpToPost: (_) {},
            hideRepliesButton: true,
          ),
        );
        await tester.pumpAndSettle();

        expect(find.byIcon(Symbols.chat_bubble_rounded), findsNothing);
        expect(find.text('6'), findsNothing);
        expect(client.invocations, isEmpty);
      },
    );
  });
}
