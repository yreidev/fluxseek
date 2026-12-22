import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fluxseek/l10n/s.dart';
import 'package:fluxseek/models/user.dart';
import 'package:fluxseek/pages/invite_links_page.dart';
import 'package:fluxseek/providers/nodeseek_providers.dart';
import 'package:fluxseek/services/local_notification_service.dart';
import 'package:fluxseek/services/nodeseek/node_seek_client.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  setUpAll(() async {
    await LocaleSettings.setLocaleRaw('zh');
  });

  testWidgets(
    'loads dynamic config, supports stardust purchase with string balance, reloads list without invite_code, and avoids ?invite_code= links',
    (tester) async {
      final inviteListCalls = <int>[];
      String? lastPayment;
      final fakeClient = _FakeNodeSeekClient(
        dio: _createMockDio((options) {
          if (options.path == '/api/account/getInfo/42') {
            return {
              'success': true,
              'detail': {
                'member_id': 42,
                'member_name': 'tester',
                'coin': '1500',
                'stardust': '120',
                'rank': 3,
              },
            };
          }
          return {'success': true};
        }),
        onGetInviteConfig: () async => {
          'success': true,
          'payment': {
            'coin': {'cost': 800, 'enabled': true},
            'stardust': {'cost': 100, 'enabled': true},
          },
        },
        onGetMyInvites: (page) async {
          inviteListCalls.add(page);
          if (inviteListCalls.length == 1) {
            return {
              'success': true,
              'total': 2,
              'data': [
                {
                  'code': 'NS-USED-001',
                  'applied': true,
                  'created_at': '2026-12-20T08:00:00.000Z',
                },
                {
                  'code': 'NS-OPEN-002',
                  'applied': 0,
                  'created_at': '2026-12-21T08:00:00.000Z',
                },
              ],
            };
          }
          return {
            'success': true,
            'total': 3,
            'data': [
              {
                'code': 'NS-NEW-003',
                'applied': false,
                'created_at': '2026-12-21T12:00:00.000Z',
              },
              {
                'code': 'NS-USED-001',
                'applied': 1,
                'created_at': '2026-12-20T08:00:00.000Z',
              },
              {
                'invite_code': 'NS-LEGACY-002',
                'applied': false,
                'created_at': '2026-12-19T08:00:00.000Z',
              },
            ],
          };
        },
        onBuyInviteCode: ({required String payment}) async {
          lastPayment = payment;
          // 真实接口不保证返回 invite_code，且余额可能为字符串
          return {'success': true, 'stardust': '20'};
        },
      );

      final user = User(
        id: 42,
        username: 'tester',
        trustLevel: 3,
        gamificationScore: 1500,
      );

      await tester.pumpWidget(
        _buildTestApp(client: fakeClient, user: user),
      );
      await tester.pumpAndSettle();

      // 动态成本（非写死 1000）与列表项解析
      expect(find.text('鸡腿 (800)'), findsOneWidget);
      expect(find.text('星辰 (100)'), findsOneWidget);
      expect(find.text('NS-USED-001'), findsOneWidget);
      expect(find.text('已使用'), findsOneWidget);
      expect(find.text('NS-OPEN-002'), findsOneWidget);
      expect(find.text('未使用'), findsOneWidget);
      expect(find.textContaining('?invite_code='), findsNothing);

      // 切换为星辰支付
      await tester.tap(find.text('星辰 (100)'));
      await tester.pumpAndSettle();

      expect(find.textContaining('LV3'), findsOneWidget);
      expect(find.textContaining('7 天'), findsOneWidget);
      expect(find.text('120'), findsOneWidget);

      // 点击购买 -> 弹出二次确认框
      await tester.tap(find.text('购买（-100 星辰）'));
      await tester.pumpAndSettle();

      expect(find.text('确认购买邀请码'), findsOneWidget);
      expect(find.text('120 星辰'), findsOneWidget);
      expect(find.text('-100 星辰'), findsOneWidget);
      expect(find.text('20 星辰'), findsOneWidget);
      expect(find.textContaining('LV3'), findsWidgets);

      // 确认购买
      await tester.tap(find.text('确认购买'));
      await tester.pumpAndSettle();

      expect(lastPayment, 'stardust');
      // 购买后刷新第 1 页并更新星辰余额为 20
      expect(inviteListCalls, [1, 1]);
      expect(find.text('20'), findsOneWidget);
      expect(find.text('NS-NEW-003'), findsOneWidget);
      await tester.scrollUntilVisible(
        find.text('NS-LEGACY-002'),
        200,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.pumpAndSettle();
      expect(find.text('NS-LEGACY-002'), findsOneWidget);
      expect(find.textContaining('?invite_code='), findsNothing);

      // 等待 Toast 定时器自然结束
      await tester.pump(const Duration(seconds: 4));
      await tester.pumpAndSettle();
    },
  );

  testWidgets('supports invite list pagination (50 items per page)', (
    tester,
  ) async {
    final inviteListCalls = <int>[];
    final fakeClient = _FakeNodeSeekClient(
      dio: _createMockDio((options) {
        return {
          'success': true,
          'detail': {
            'member_id': 42,
            'member_name': 'tester',
            'coin': 2000,
            'stardust': 50,
            'rank': 4,
          },
        };
      }),
      onGetInviteConfig: () async => {
        'success': true,
        'payment': {
          'coin': {'cost': 900, 'enabled': true},
          'stardust': {'cost': 100, 'enabled': false},
        },
      },
      onGetMyInvites: (page) async {
        inviteListCalls.add(page);
        if (page == 1) {
          return {
            'success': true,
            'total': 52,
            'data': [
              for (var i = 1; i <= 50; i++)
                {
                  'code': 'CODE-$i',
                  'applied': i.isEven,
                  'created_at': '2026-12-20T08:00:00.000Z',
                },
            ],
          };
        }
        return {
          'success': true,
          'total': 52,
          'data': [
            {
              'code': 'CODE-50', // 重复项应去重
              'applied': true,
              'created_at': '2026-12-20T08:00:00.000Z',
            },
            {
              'code': 'CODE-51',
              'applied': false,
              'created_at': '2026-12-19T08:00:00.000Z',
            },
            {
              'code': 'CODE-52',
              'applied': false,
              'created_at': '2026-12-18T08:00:00.000Z',
            },
          ],
        };
      },
      onBuyInviteCode: ({required String payment}) async => {'success': true},
    );

    final user = User(
      id: 42,
      username: 'tester',
      trustLevel: 4,
      gamificationScore: 2000,
    );

    await tester.pumpWidget(_buildTestApp(client: fakeClient, user: user));
    await tester.pumpAndSettle();

    final mainScrollable = find.byType(Scrollable).first;
    final loadMoreFinder = find.text('加载更多（50 / 52）');
    await tester.scrollUntilVisible(
      loadMoreFinder,
      500,
      scrollable: mainScrollable,
    );
    await tester.pumpAndSettle();
    expect(loadMoreFinder, findsOneWidget);

    await tester.tap(loadMoreFinder);
    await tester.pumpAndSettle();

    expect(inviteListCalls, [1, 2]);
    await tester.scrollUntilVisible(
      find.text('已显示全部 52 条记录'),
      500,
      scrollable: mainScrollable,
    );
    await tester.pumpAndSettle();
    expect(find.text('CODE-51'), findsOneWidget);
    expect(find.text('CODE-52'), findsOneWidget);
    expect(find.text('已显示全部 52 条记录'), findsOneWidget);
    expect(find.textContaining('加载更多'), findsNothing);
  });

  testWidgets(
    'does not silently assume coin=1000 when config request fails',
    (tester) async {
      final fakeClient = _FakeNodeSeekClient(
        dio: _createMockDio((_) => {'success': true}),
        onGetInviteConfig: () async => throw Exception('配置接口暂时不可用'),
        onGetMyInvites: (_) async => {'success': true, 'total': 0, 'data': []},
        onBuyInviteCode: ({required String payment}) async => {'success': true},
      );

      final user = User(
        id: 42,
        username: 'tester',
        trustLevel: 3,
        gamificationScore: 1500,
      );

      await tester.pumpWidget(_buildTestApp(client: fakeClient, user: user));
      await tester.pumpAndSettle();

      expect(find.text('配置接口暂时不可用'), findsOneWidget);
      expect(find.text('重试'), findsOneWidget);
      expect(find.textContaining('1000'), findsNothing);
    },
  );
}

Widget _buildTestApp({required NodeSeekClient client, required User user}) {
  return ProviderScope(
    overrides: [
      nodeSeekClientProvider.overrideWithValue(client),
      currentUserProvider.overrideWith(() => _FixedCurrentUserNotifier(user)),
    ],
    child: TranslationProvider(
      child: MaterialApp(
        navigatorKey: navigatorKey,
        locale: const Locale('zh'),
        home: const InviteLinksPage(),
      ),
    ),
  );
}

class _FixedCurrentUserNotifier extends CurrentUserNotifier {
  final User? _user;

  _FixedCurrentUserNotifier(this._user);

  @override
  FutureOr<User?> build() => _user;
}

class _FakeNodeSeekClient implements NodeSeekClient {
  _FakeNodeSeekClient({
    required this.dio,
    required this.onGetInviteConfig,
    required this.onGetMyInvites,
    required this.onBuyInviteCode,
  });

  @override
  final Dio dio;

  @override
  final ValueNotifier<User?> currentUserNotifier = ValueNotifier<User?>(null);

  final Future<Map<String, dynamic>> Function() onGetInviteConfig;
  final Future<Map<String, dynamic>> Function(int page) onGetMyInvites;
  final Future<Map<String, dynamic>> Function({required String payment})
  onBuyInviteCode;

  @override
  Future<Map<String, dynamic>> getInviteConfig() => onGetInviteConfig();

  @override
  Future<Map<String, dynamic>> getMyInvites({int page = 1}) =>
      onGetMyInvites(page);

  @override
  Future<Map<String, dynamic>> buyInviteCode({String payment = 'coin'}) =>
      onBuyInviteCode(payment: payment);

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

Dio _createMockDio(Map<String, dynamic> Function(RequestOptions options) fn) {
  final dio = Dio(BaseOptions(baseUrl: 'https://www.nodeseek.com'));
  dio.httpClientAdapter = _JsonAdapter(fn);
  return dio;
}

class _JsonAdapter implements HttpClientAdapter {
  _JsonAdapter(this._handler);

  final Map<String, dynamic> Function(RequestOptions options) _handler;

  @override
  void close({bool force = false}) {}

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    final payload = _handler(options);
    return ResponseBody.fromString(
      jsonEncode(payload),
      200,
      headers: {
        Headers.contentTypeHeader: ['application/json; charset=utf-8'],
      },
    );
  }
}
