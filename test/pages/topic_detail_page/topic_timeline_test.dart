import 'package:flutter_test/flutter_test.dart';
import 'package:fluxseek/models/topic.dart';
import 'package:fluxseek/pages/topic_detail_page/widgets/inline_quick_reply_sheet.dart';
import 'package:fluxseek/pages/topic_detail_page/widgets/topic_bottom_bar.dart';
import 'package:fluxseek/pages/topic_detail_page/widgets/topic_timeline.dart';
import 'package:shared_preferences/shared_preferences.dart';

Post _makePost({
  required int id,
  required int postNumber,
  String username = 'alice',
  String cooked = '<p>hello world</p>',
  DateTime? createdAt,
}) {
  final ts = createdAt ?? DateTime.utc(2026, 12, postNumber.clamp(1, 28));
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

void main() {
  group('TopicTimelineSpeed & TopicTimelineDragState', () {
    test('maps horizontal distance to three speed tiers', () {
      expect(
        TopicTimelineSpeed.fromHorizontalDistance(0),
        TopicTimelineSpeed.normal,
      );
      expect(
        TopicTimelineSpeed.fromHorizontalDistance(56),
        TopicTimelineSpeed.normal,
      );
      expect(
        TopicTimelineSpeed.fromHorizontalDistance(57),
        TopicTimelineSpeed.fine,
      );
      expect(
        TopicTimelineSpeed.fromHorizontalDistance(128),
        TopicTimelineSpeed.fine,
      );
      expect(
        TopicTimelineSpeed.fromHorizontalDistance(129),
        TopicTimelineSpeed.ultraFine,
      );
      expect(
        TopicTimelineSpeed.fromHorizontalDistance(260),
        TopicTimelineSpeed.ultraFine,
      );
    });

    test('resets anchor on tier switch without jumping', () {
      final drag = TopicTimelineDragState();
      drag.start(localY: 50, initialFloor: 51, totalFloors: 201);
      expect(drag.speed, TopicTimelineSpeed.normal);

      // 普通速度向下拖动 50px（轨道高 200px => +0.25 => +50 楼 => 101 楼）
      final step1 = drag.update(
        localY: 100,
        deltaY: 50,
        horizontalDistanceFromTrack: 10,
        trackHeight: 200,
        totalFloors: 201,
      );
      expect(step1.floor, 101);
      expect(step1.speedChanged, isFalse);

      // 向左滑出至 fine 档（×1/4），同时仅移动 0px，不应产生楼层跳变
      final step2 = drag.update(
        localY: 100,
        deltaY: 0,
        horizontalDistanceFromTrack: 80,
        trackHeight: 200,
        totalFloors: 201,
      );
      expect(step2.speedChanged, isTrue);
      expect(drag.speed, TopicTimelineSpeed.fine);
      expect(step2.floor, 101);

      // 再向下拖动 40px，×1/4 速度下只移动约 10 楼
      final step3 = drag.update(
        localY: 140,
        deltaY: 40,
        horizontalDistanceFromTrack: 80,
        trackHeight: 200,
        totalFloors: 201,
      );
      expect(step3.floor, 111);

      // 滑至 ultraFine 档（×1/16），切换瞬间不跳变
      final step4 = drag.update(
        localY: 140,
        deltaY: 0,
        horizontalDistanceFromTrack: 180,
        trackHeight: 200,
        totalFloors: 201,
      );
      expect(step4.speedChanged, isTrue);
      expect(step4.floor, 111);

      // 继续向下拖动 16px，×1/16 速度下微调约 1 楼
      final step5 = drag.update(
        localY: 156,
        deltaY: 16,
        horizontalDistanceFromTrack: 180,
        trackHeight: 200,
        totalFloors: 201,
      );
      expect(step5.floor, 112);
    });

    test('clamps at track bounds and rebounds immediately', () {
      final drag = TopicTimelineDragState();
      drag.start(localY: 180, initialFloor: 90, totalFloors: 101);

      // 拖过底边很远，锚点应被重置
      final over = drag.update(
        localY: 500,
        deltaY: 320,
        horizontalDistanceFromTrack: 0,
        trackHeight: 200,
        totalFloors: 101,
      );
      expect(over.floor, 101);

      // 回拉 20px（10% 轨道高）应立即下降约 10 楼而不是卡在 101
      final rebound = drag.update(
        localY: 480,
        deltaY: -20,
        horizontalDistanceFromTrack: 0,
        trackHeight: 200,
        totalFloors: 101,
      );
      expect(rebound.floor, 91);
    });
  });

  group('TopicTimelineMath (NodeSeek pagination & previews)', () {
    test('computes NodeSeek 10-posts-per-page numbers', () {
      expect(TopicTimelineMath.pageForFloor(1), 1);
      expect(TopicTimelineMath.pageForFloor(10), 1);
      expect(TopicTimelineMath.pageForFloor(11), 2);
      expect(TopicTimelineMath.pageForFloor(20), 2);
      expect(TopicTimelineMath.pageForFloor(21), 3);
    });

    test('builds preview snippet for loaded floor and flags unloaded floor', () {
      final posts = [
        _makePost(
          id: 101,
          postNumber: 1,
          username: 'op_user',
          cooked: '<blockquote>quote</blockquote><p>First   post <b>body</b></p>',
        ),
      ];

      final loaded = TopicTimelineMath.previewForFloor(1, posts);
      expect(loaded.isLoaded, isTrue);
      expect(loaded.page, 1);
      expect(loaded.username, 'op_user');
      expect(loaded.snippet, 'First post body');

      final unloaded = TopicTimelineMath.previewForFloor(15, posts);
      expect(unloaded.isLoaded, isFalse);
      expect(unloaded.page, 2);
      expect(unloaded.username, isNull);
    });

    test('suppresses overlapping date markers using minGap', () {
      final markers = TopicTimelineMath.computeDateMarkers(
        totalFloors: 100,
        trackHeight: 200,
        startDate: DateTime.utc(2026, 12, 1),
        endDate: DateTime.utc(2026, 12, 20),
        loadedPosts: [
          _makePost(
            id: 2,
            postNumber: 2,
            createdAt: DateTime.utc(2026, 12, 2),
          ),
          _makePost(
            id: 50,
            postNumber: 50,
            createdAt: DateTime.utc(2026, 12, 10),
          ),
        ],
        minGap: 18,
      );

      // 首楼与 2 楼过近应跳过 2 楼，保留首/中/尾
      expect(markers.map((m) => m.floor).toList(), [1, 50, 100]);
    });
  });

  group('Persistence helpers', () {
    setUp(() {
      SharedPreferences.setMockInitialValues({});
    });

    test('persists and clears quick reply draft per topic & floor', () async {
      await QuickReplyDraftStore.save(12345, '你好 NodeSeek');
      await QuickReplyDraftStore.save(
        12345,
        '楼层回复草稿',
        replyToPostNumber: 8,
      );

      expect(await QuickReplyDraftStore.load(12345), '你好 NodeSeek');
      expect(
        await QuickReplyDraftStore.load(12345, replyToPostNumber: 8),
        '楼层回复草稿',
      );

      await QuickReplyDraftStore.clear(12345);
      expect(await QuickReplyDraftStore.load(12345), isEmpty);
      expect(
        await QuickReplyDraftStore.load(12345, replyToPostNumber: 8),
        '楼层回复草稿',
      );
    });

    test('persists bottom bar auto-hide preference', () async {
      expect(await TopicBottomBarPrefs.loadAutoHide(), isTrue);
      await TopicBottomBarPrefs.saveAutoHide(false);
      expect(await TopicBottomBarPrefs.loadAutoHide(), isFalse);
      await TopicBottomBarPrefs.saveAutoHide(true);
      expect(await TopicBottomBarPrefs.loadAutoHide(), isTrue);
    });
  });
}
