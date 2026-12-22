import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fluxseek/models/notification.dart';
import 'package:fluxseek/services/nodeseek/node_seek_client.dart';
import 'package:fluxseek/services/nodeseek/node_seek_service.dart';
import 'package:fluxseek/services/sticker_handler.dart';

void main() {
  group('NodeSeek USER NOT FOUND detection', () {
    test('matches HTTP 500 with status 404 and USER NOT FOUND message', () {
      expect(
        isNodeSeekUserNotFoundResponse(
          statusCode: 500,
          data: const {
            'message': 'USER NOT FOUND',
            'status': 404,
            'success': false,
          },
        ),
        isTrue,
      );
      expect(
        isNodeSeekUserNotFoundResponse(
          statusCode: 500,
          data: const {
            'message': ' user not found ',
            'status': 404,
            'success': false,
          },
        ),
        isTrue,
      );
    });

    test('rejects non-matching status codes or payloads', () {
      expect(
        isNodeSeekUserNotFoundResponse(
          statusCode: 404,
          data: const {
            'message': 'USER NOT FOUND',
            'status': 404,
            'success': false,
          },
        ),
        isFalse,
      );
      expect(
        isNodeSeekUserNotFoundResponse(
          statusCode: 500,
          data: const {
            'message': 'INTERNAL ERROR',
            'status': 500,
            'success': false,
          },
        ),
        isFalse,
      );
      expect(
        isNodeSeekUserNotFoundResponse(
          statusCode: 500,
          data: const {
            'message': 'USER NOT FOUND',
            'status': 404,
            'success': true,
          },
        ),
        isFalse,
      );
      expect(
        isNodeSeekUserNotFoundResponse(
          statusCode: 500,
          data: 'USER NOT FOUND',
        ),
        isFalse,
      );
    });

    test('excludes /api/account/getInfo/ from auth-invalid signals', () {
      expect(
        canTreatUserNotFoundAsAuthInvalid(
          Uri.parse('https://www.nodeseek.com/api/account/getInfo/9?signature=1'),
        ),
        isFalse,
      );
      expect(
        canTreatUserNotFoundAsAuthInvalid(
          Uri.parse('https://www.nodeseek.com/api/notification/unread-count'),
        ),
        isTrue,
      );
      expect(
        canTreatUserNotFoundAsAuthInvalid(
          Uri.parse('https://www.nodeseek.com/api/invite/config'),
        ),
        isTrue,
      );
    });
  });

  group('NodeSeekService.searchMembers', () {
    test(
      'uses /api/account/find/:keyword with URL encoding and filters invalid rows',
      () async {
        final adapter = _MockAdapter((_) => {
              'success': true,
              'memberList': [
                {'member_id': 1, 'member_name': 'Lloyd', 'rank': 6},
                {'member_id': 0, 'member_name': 'invalid-id'},
                {'member_id': 2, 'member_name': ''},
                {'member_id': 26942, 'member_name': 'lloydmore'},
              ],
            });
        final dio = Dio(BaseOptions(baseUrl: 'https://www.nodeseek.com'))
          ..httpClientAdapter = adapter;

        final users = await NodeSeekService(dio).searchMembers('酒神 test');

        expect(
          adapter.requests.single.path,
          '/api/account/find/${Uri.encodeComponent('酒神 test')}',
        );
        expect(users, hasLength(2));
        expect(users[0].id, 1);
        expect(users[0].username, 'Lloyd');
        expect(users[0].avatarTemplate, '/avatar/1.png');
        expect(users[1].id, 26942);
        expect(users[1].username, 'lloydmore');
      },
    );

    test('returns empty list when API responds success false', () async {
      final adapter = _MockAdapter((_) => {
            'success': false,
            'message': '用户名过长',
          });
      final dio = Dio(BaseOptions(baseUrl: 'https://www.nodeseek.com'))
        ..httpClientAdapter = adapter;

      final users = await NodeSeekService(dio).searchMembers('zzzznoexist99999');

      expect(users, isEmpty);
      expect(adapter.requests, hasLength(1));
    });

    test('searches numeric usernames via account/find before getInfo', () async {
      final adapter = _MockAdapter((_) => {
            'success': true,
            'memberList': [
              {'member_id': 12345, 'member_name': '9'},
            ],
          });
      final dio = Dio(BaseOptions(baseUrl: 'https://www.nodeseek.com'))
        ..httpClientAdapter = adapter;

      final users = await NodeSeekService(dio).searchMembers('9');

      expect(adapter.requests, hasLength(1));
      expect(adapter.requests.single.path, '/api/account/find/9');
      expect(users, hasLength(1));
      expect(users.first.id, 12345);
      expect(users.first.username, '9');
    });

    test('falls back to getInfo with readme=1 only when numeric find is empty',
        () async {
      final adapter = _MockAdapter((options) {
        if (options.path == '/api/account/find/9') {
          return {'success': true, 'memberList': []};
        }
        return {
          'success': true,
          'detail': {
            'member_id': 9,
            'member_name': '酒神',
            'rank': 6,
            'coin': 1000,
            'isAdmin': 1,
          },
        };
      });
      final dio = Dio(BaseOptions(baseUrl: 'https://www.nodeseek.com'))
        ..httpClientAdapter = adapter;

      final users = await NodeSeekService(dio).searchMembers('9');

      expect(adapter.requests.map((r) => r.path), [
        '/api/account/find/9',
        '/api/account/getInfo/9',
      ]);
      expect(adapter.requests.last.queryParameters, {'readme': 1});
      expect(
        adapter.requests.last.queryParameters.containsKey('signature'),
        isFalse,
      );
      expect(users, hasLength(1));
      expect(users.first.id, 9);
      expect(users.first.username, '酒神');
    });
  });

  group('NodeSeekService pagination and contracts', () {
    test('uses page size 15 for bookmarks, discussions, and comments', () async {
      final adapter = _MockAdapter((options) {
        if (options.path == '/api/statistics/list-collection') {
          return {
            'success': true,
            'collections': List.generate(
              15,
              (i) => {'post_id': 100 + i, 'rank': 0, 'title': 't$i'},
            ),
          };
        }
        if (options.path == '/api/content/list-discussions') {
          return {
            'success': true,
            'discussions': List.generate(
              15,
              (i) => {'post_id': 200 + i, 'rank': 0, 'title': 'd$i'},
            ),
          };
        }
        if (options.path == '/api/content/list-comments') {
          return {'success': true, 'comments': []};
        }
        return {
          'success': true,
          'detail': {'member_id': 42, 'member_name': 'tester', 'rank': 1},
        };
      });
      final dio = Dio(BaseOptions(baseUrl: 'https://www.nodeseek.com'))
        ..httpClientAdapter = adapter;
      final service = NodeSeekService(dio);

      final bookmarks = await service.getBookmarks(page: 0);
      expect(bookmarks.topics, hasLength(15));
      expect(
        bookmarks.moreTopicsUrl,
        '/api/statistics/list-collection?page=2',
      );

      final created = await service.getUserCreatedTopicsByUid(42, page: 0);
      expect(created.topics, hasLength(15));
      expect(
        created.moreTopicsUrl,
        '/api/content/list-discussions?uid=42&page=2',
      );

      await service.getUserActionsByUid(42, filter: '5', offset: 15);
      final commentReq = adapter.requests.last;
      expect(commentReq.path, '/api/content/list-comments');
      expect(commentReq.queryParameters, {'uid': 42, 'page': 2});
    });

    test('uses commmentPerPage for topic paging and caches topic rank',
        () async {
      final configJson = jsonEncode({
        'commmentPerPage': 8,
        'allCategory': [
          {'key': 'tech', 'cn_text': '技术', 'icon': 'formula'},
        ],
        'postData': {
          'postId': 555,
          'postPage': 1,
          'postPageCount': 2,
          'rank': 3,
          'title': 'test',
          'views': 10,
          'category': 'tech',
          'op': {'uid': 1, 'name': 'op'},
          'comments': List.generate(
            12,
            (i) => {
              'commentId': 1000 + i,
              'floorIndex': i,
              'hot': i > 0 && i <= 4,
              'poster': {'uid': 1, 'name': 'op'},
              'markdown': 'm$i',
            },
          ),
        },
      });
      final html =
          '<script id="temp-script" type="application/json">$configJson</script>';
      final adapter = _MockAdapter((_) => html, isPlain: true);
      final dio = Dio(BaseOptions(baseUrl: 'https://www.nodeseek.com'))
        ..httpClientAdapter = adapter;
      final service = NodeSeekService(dio);

      final detail = await service.getTopicDetail(555, page: 1);

      expect(detail, isNotNull);
      expect(service.cachedTopicRank(555), 3);
      // commmentPerPage=8 (not posts.length=12) => floor 9 is on page 2
      expect(service.pageForPostNumber(555, 9), 2);
    });

    test('routes markNotificationRead by notificationType', () async {
      final adapter = _MockAdapter((_) => {'success': true});
      final dio = Dio(BaseOptions(baseUrl: 'https://www.nodeseek.com'))
        ..httpClientAdapter = adapter;
      final service = NodeSeekService(dio);

      await service.markNotificationRead(
        77,
        notificationType: NotificationType.mentioned,
      );
      expect(adapter.requests.last.path, '/api/notification/at-me/markViewed');
      expect(adapter.requests.last.data, {
        'atMe': [77],
      });

      await service.markNotificationRead(
        88,
        notificationType: NotificationType.replied,
      );
      expect(
        adapter.requests.last.path,
        '/api/notification/reply-to-me/markViewed',
      );
      expect(adapter.requests.last.data, {
        'replys': [88],
      });
    });

    test('decodes JSON string responses in getRecentNotifications', () async {
      final adapter = _MockAdapter((options) {
        if (options.path == '/api/notification/reply-to-me/list') {
          return jsonEncode({
            'success': true,
            'data': [
              {
                'id': 1,
                'post_id': 10,
                'comment_id': 100,
                'floor_id': 2,
                'title': 'reply',
                'commenter_id': 5,
                'commenter_name': 'alice',
                'viewed': 0,
                'created_at': '2026-12-21T00:00:00.000Z',
              },
            ],
          });
        }
        return jsonEncode({
          'success': true,
          'data': [
            {
              'id': 2,
              'post_id': 11,
              'comment_id': 101,
              'floor_id': 3,
              'title': 'at-me',
              'commenter_id': 6,
              'commenter_name': 'bob',
              'viewed': 1,
              'created_at': '2026-12-21T01:00:00.000Z',
            },
          ],
        });
      });
      final dio = Dio(BaseOptions(baseUrl: 'https://www.nodeseek.com'))
        ..httpClientAdapter = adapter;

      final res = await NodeSeekService(dio).getRecentNotifications();

      expect(res.notifications, hasLength(2));
      expect(res.notifications.first.id, 2);
      expect(
        res.notifications.first.notificationType,
        NotificationType.mentioned,
      );
      expect(res.notifications.last.id, 1);
      expect(
        res.notifications.last.notificationType,
        NotificationType.replied,
      );
    });
  });

  group('StickerHandler app group', () {
    test('includes app stickers and ac count', () {
      expect(StickerHandler.groupLabels['app'], 'App');
      expect(StickerHandler.shortcodesOf('app'), ['appvote', 'appstardust']);
      expect(StickerHandler.shortcodesOf('ac'), hasLength(149));
    });
  });
}

class _MockAdapter implements HttpClientAdapter {
  _MockAdapter(this.handler, {this.isPlain = false});

  final Object Function(RequestOptions options) handler;
  final bool isPlain;
  final List<RequestOptions> requests = [];

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    requests.add(options);
    final payload = handler(options);
    final body = payload is String ? payload : jsonEncode(payload);
    return ResponseBody.fromString(
      body,
      200,
      headers: {
        Headers.contentTypeHeader: [
          isPlain ? 'text/html; charset=utf-8' : Headers.jsonContentType,
        ],
      },
    );
  }

  @override
  void close({bool force = false}) {}
}
