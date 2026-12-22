import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fluxseek/constants.dart';
import 'package:fluxseek/models/user.dart';
import 'package:fluxseek/providers/message_bus/message_bus_service_provider.dart';
import 'package:fluxseek/providers/message_bus/notification_providers.dart';
import 'package:fluxseek/providers/nodeseek_providers.dart';
import 'package:fluxseek/services/fonts/font_catalog.dart';
import 'package:fluxseek/services/fonts/font_download_service.dart';
import 'package:fluxseek/services/log/logger_utils.dart';
import 'package:fluxseek/services/message_bus_service.dart';
import 'package:fluxseek/services/migration_service.dart';
import 'package:fluxseek/services/network/cookie/csrf_token_service.dart';
import 'package:fluxseek/services/network/doh/network_settings_service.dart';
import 'package:fluxseek/widgets/preheat_gate.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';

class _SpyMessageBusService implements MessageBusService {
  final List<String> subscribedChannels = [];
  final List<String> subscribedWithMessageIdChannels = [];
  bool _polling = false;

  @override
  bool get isPolling => _polling;

  @override
  String get clientId => 'test-client-id';

  @override
  Stream<MessageBusMessage> get messageStream => const Stream.empty();

  @override
  void configure({String? baseUrl, String? sharedSessionKey}) {}

  @override
  void subscribe(
    String channel,
    MessageBusCallback callback, {
    int lastMessageId = -1,
  }) {
    subscribedChannels.add(channel);
    _polling = true;
  }

  @override
  void subscribeWithMessageId(
    String channel,
    MessageBusCallback callback,
    int messageId,
  ) {
    subscribedWithMessageIdChannels.add(channel);
    _polling = true;
  }

  @override
  void unsubscribe(String channel, [MessageBusCallback? callback]) {}

  @override
  void enterBackgroundMode() {}

  @override
  void exitBackgroundMode() {}

  @override
  void stopAll() {
    _polling = false;
  }

  @override
  void dispose() {
    _polling = false;
  }
}

class _FakeCurrentUserNotifier extends CurrentUserNotifier {
  _FakeCurrentUserNotifier(this._user);

  final User? _user;

  @override
  FutureOr<User?> build() => _user;
}

class _TrackingSharedPreferences implements SharedPreferences {
  _TrackingSharedPreferences(this._delegate);

  final SharedPreferences _delegate;
  final List<String> removedKeys = [];

  @override
  Future<bool> remove(String key) {
    removedKeys.add(key);
    return _delegate.remove(key);
  }

  @override
  bool containsKey(String key) => _delegate.containsKey(key);

  @override
  String? getString(String key) => _delegate.getString(key);

  @override
  Future<bool> setString(String key, String value) =>
      _delegate.setString(key, value);

  @override
  bool? getBool(String key) => _delegate.getBool(key);

  @override
  Future<bool> setBool(String key, bool value) => _delegate.setBool(key, value);

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _ParallelBarrierSecureStorage implements FlutterSecureStorage {
  _ParallelBarrierSecureStorage(this._values, {required this.expectedReads});

  final Map<String, String> _values;
  final int expectedReads;
  final List<String> startedKeys = [];
  final Completer<void> _allReadsStarted = Completer<void>();

  @override
  Future<String?> read({
    required String key,
    AppleOptions? iOptions,
    AndroidOptions? aOptions,
    LinuxOptions? lOptions,
    WebOptions? webOptions,
    AppleOptions? mOptions,
    WindowsOptions? wOptions,
  }) async {
    startedKeys.add(key);
    if (startedKeys.length >= expectedReads && !_allReadsStarted.isCompleted) {
      _allReadsStarted.complete();
    }
    // 如果调用方串行 await，此处会超时失败；Future.wait 并行触发所有读操作后会立即放行。
    await _allReadsStarted.future.timeout(const Duration(seconds: 2));
    return _values[key];
  }

  @override
  Future<void> write({
    required String key,
    required String? value,
    AppleOptions? iOptions,
    AndroidOptions? aOptions,
    LinuxOptions? lOptions,
    WebOptions? webOptions,
    AppleOptions? mOptions,
    WindowsOptions? wOptions,
  }) async {
    if (value == null) {
      _values.remove(key);
    } else {
      _values[key] = value;
    }
  }

  @override
  Future<void> delete({
    required String key,
    AppleOptions? iOptions,
    AndroidOptions? aOptions,
    LinuxOptions? lOptions,
    WebOptions? webOptions,
    AppleOptions? mOptions,
    WindowsOptions? wOptions,
  }) async {
    _values.remove(key);
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('NetworkSettingsService one-time legacy cleanup migration', () {
    test('cleans existing legacy DoH keys once and gates subsequent cold starts', () async {
      SharedPreferences.setMockInitialValues({
        'doh_enabled': true,
        'doh_proxy_port': 8080,
        'vpn_auto_toggle_enabled': true,
        'unrelated_user_pref': 'keep-me',
      });
      final rawPrefs = await SharedPreferences.getInstance();
      final prefs = _TrackingSharedPreferences(rawPrefs);

      await NetworkSettingsService.instance.initialize(prefs);

      expect(prefs.getBool(NetworkSettingsService.legacyCleanupDoneKey), isTrue);
      expect(prefs.containsKey('doh_enabled'), isFalse);
      expect(prefs.containsKey('doh_proxy_port'), isFalse);
      expect(prefs.containsKey('vpn_auto_toggle_enabled'), isFalse);
      expect(prefs.getString('unrelated_user_pref'), 'keep-me');
      // 仅删除实际存在的 3 个遗留键，而不是无条件调用 14 次 remove
      expect(
        prefs.removedKeys,
        unorderedEquals([
          'doh_enabled',
          'doh_proxy_port',
          'vpn_auto_toggle_enabled',
        ]),
      );

      // 模拟再次冷启动：由于迁移标记已为 true，不再触发任何 prefs.remove
      prefs.removedKeys.clear();
      await rawPrefs.setBool('doh_enabled', true);
      await NetworkSettingsService.instance.initialize(prefs);

      expect(prefs.removedKeys, isEmpty);
      expect(rawPrefs.containsKey('doh_enabled'), isTrue);
    });

    test('fresh install writes single migration flag with zero removes', () async {
      SharedPreferences.setMockInitialValues({});
      final rawPrefs = await SharedPreferences.getInstance();
      final prefs = _TrackingSharedPreferences(rawPrefs);

      await NetworkSettingsService.instance.initialize(prefs);

      expect(prefs.removedKeys, isEmpty);
      expect(prefs.getBool(NetworkSettingsService.legacyCleanupDoneKey), isTrue);
    });
  });

  group('NotificationChannelNotifier official-host MessageBus guard', () {
    test('identifies official NodeSeek host accurately', () {
      expect(isOfficialNodeSeekBaseUrl('https://www.nodeseek.com'), isTrue);
      expect(isOfficialNodeSeekBaseUrl('https://www.nodeseek.com/'), isTrue);
      expect(isOfficialNodeSeekBaseUrl('https://forum.example.com'), isFalse);
      expect(isOfficialNodeSeekBaseUrl(''), isFalse);
    });

    test(
      'skips MessageBus subscriptions and polling on www.nodeseek.com even when logged in',
      () {
        final spyBus = _SpyMessageBusService();
        final loggedInUser = User(
          id: 42,
          username: 'perf_tester',
          trustLevel: 2,
          notificationChannelPosition: 100,
        );

        final container = ProviderContainer(
          overrides: [
            messageBusServiceProvider.overrideWithValue(spyBus),
            currentUserProvider.overrideWith(
              () => _FakeCurrentUserNotifier(loggedInUser),
            ),
          ],
        );
        addTearDown(container.dispose);

        container.read(notificationChannelProvider);
        container.read(notificationAlertChannelProvider);

        expect(spyBus.subscribedChannels, isEmpty);
        expect(spyBus.subscribedWithMessageIdChannels, isEmpty);
        expect(spyBus.isPolling, isFalse);
      },
    );
  });

  group('FontDownloadService non-blocking init vs loadActiveFonts', () {
    const bodyEntry = FontCatalogEntry(
      id: 'lxgw-wenkai',
      family: 'LXGW WenKai',
      slot: FontSlot.body,
      names: {'zh': '霞鹜文楷', 'en': 'LXGW WenKai'},
      license: 'OFL-1.1',
      packageName: '@fontpkg/lxgw-wen-kai',
      version: '1.520.0',
      file: 'LXGWWenKai-Regular.ttf',
      size: 24744500,
      sha256: 'dummy',
    );
    const unselectedBodyEntry = FontCatalogEntry(
      id: 'source-han-serif',
      family: 'Source Han Serif SC',
      slot: FontSlot.body,
      names: {'zh': '思源宋体', 'en': 'Source Han Serif'},
      license: 'OFL-1.1',
      packageName: '@fontpkg/source-han-serif-sc-vf',
      version: '2.3.3',
      file: 'SourceHanSerifSC-VF.ttf',
      size: 59925144,
      sha256: 'dummy',
    );
    const monoEntry = FontCatalogEntry(
      id: 'firacode',
      family: 'FiraCode',
      slot: FontSlot.mono,
      names: {'zh': 'Fira Code', 'en': 'Fira Code'},
      license: 'OFL-1.1',
      packageName: 'firacode',
      version: '6.2.0',
      file: 'distr/variable_ttf/FiraCode-VF.ttf',
      size: 286320,
      sha256: 'dummy',
    );
    const testCatalog = [bodyEntry, unselectedBodyEntry, monoEntry];

    test(
      'init(prefs) reads metadata only with zero catalog/disk/font loading, and loadActiveFonts loads selected fonts lazily',
      () async {
        final tempDir = await Directory.systemTemp.createTemp(
          'fluxseek_font_perf_',
        );
        addTearDown(() async {
          if (await tempDir.exists()) {
            await tempDir.delete(recursive: true);
          }
        });

        // 在磁盘上放置 3 个字体文件（其中 source-han-serif 未被选中，不应被读取）
        for (final entry in testCatalog) {
          final file = File(
            p.join(tempDir.path, 'fonts', entry.id, entry.localFileName),
          );
          await file.parent.create(recursive: true);
          await file.writeAsBytes([1, 2, 3, 4]);
        }

        SharedPreferences.setMockInitialValues({
          'app_font_body_id': bodyEntry.id,
          'app_font_mono_id': monoEntry.id,
        });
        final prefs = await SharedPreferences.getInstance();

        var baseDirCalls = 0;
        var catalogCalls = 0;
        final loadedFamilies = <String>[];

        final service = FontDownloadService(
          baseDirProvider: () async {
            baseDirCalls++;
            return tempDir;
          },
          catalogLoader: () async {
            catalogCalls++;
            return testCatalog;
          },
          fontLoader: (family, bytes) async {
            loadedFamilies.add(family);
          },
        );

        var notifyCount = 0;
        service.addListener(() => notifyCount++);

        // 1. 冷启动 init(prefs)：纯元数据读取，零磁盘/catalog/TTF 加载
        await service.init(prefs: prefs);

        expect(service.isInitialized, isTrue);
        expect(service.selectedBodyId, bodyEntry.id);
        expect(service.selectedMonoId, monoEntry.id);
        expect(service.activeBodyFontFamily, isNull);
        expect(service.activeMonoFontFamily, isNull);
        expect(service.activeFontsLoaded, isFalse);
        expect(baseDirCalls, 0);
        expect(catalogCalls, 0);
        expect(loadedFamilies, isEmpty);

        // 2. 首帧后 loadActiveFonts()：仅加载已选中的字体并缓存 rootDir
        await service.loadActiveFonts();

        expect(service.activeFontsLoaded, isTrue);
        expect(baseDirCalls, 1);
        expect(catalogCalls, 1);
        expect(
          loadedFamilies,
          unorderedEquals([bodyEntry.family, monoEntry.family]),
        );
        expect(service.activeBodyFontFamily, bodyEntry.family);
        expect(service.activeMonoFontFamily, monoEntry.family);
        expect(service.isInstalled(bodyEntry.id), isTrue);
        expect(service.isInstalled(monoEntry.id), isTrue);
        expect(notifyCount, greaterThanOrEqualTo(2));

        // 3. 切回跟随系统应立即清空 activeBodyFontFamily
        await service.selectFont(FontSlot.body, null);
        expect(service.activeBodyFontFamily, isNull);
        expect(service.activeMonoFontFamily, monoEntry.family);
      },
    );

    test(
      'loadActiveFonts short-circuits with zero disk or catalog I/O when no font is selected',
      () async {
        SharedPreferences.setMockInitialValues({});
        final prefs = await SharedPreferences.getInstance();

        var baseDirCalls = 0;
        var catalogCalls = 0;
        var fontLoaderCalls = 0;

        final service = FontDownloadService(
          baseDirProvider: () async {
            baseDirCalls++;
            return Directory.systemTemp;
          },
          catalogLoader: () async {
            catalogCalls++;
            return testCatalog;
          },
          fontLoader: (family, bytes) async {
            fontLoaderCalls++;
          },
        );

        await service.init(prefs: prefs);
        await service.loadActiveFonts();

        expect(service.activeFontsLoaded, isTrue);
        expect(service.activeBodyFontFamily, isNull);
        expect(service.activeMonoFontFamily, isNull);
        expect(baseDirCalls, 0);
        expect(catalogCalls, 0);
        expect(fontLoaderCalls, 0);
      },
    );
  });

  group('AppConstants non-blocking cached User-Agent init', () {
    setUp(AppConstants.resetUserAgentCacheForTest);
    tearDown(AppConstants.resetUserAgentCacheForTest);

    test('reads cached UA synchronously on cold start when platform matches', () async {
      const cachedUa = 'Mozilla/5.0 CachedTestBrowser/159.0';
      SharedPreferences.setMockInitialValues({
        AppConstants.uaCacheKey: cachedUa,
        AppConstants.uaCachePlatformKey: Platform.operatingSystem,
      });
      final prefs = await SharedPreferences.getInstance();

      await AppConstants.initUserAgent(prefs: prefs);

      expect(AppConstants.userAgent, cachedUa);
      expect(await AppConstants.getUserAgent(), cachedUa);
    });

    test('falls back to default UA immediately when cache is empty', () async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();

      await AppConstants.initUserAgent(prefs: prefs);

      expect(AppConstants.userAgent, isNotEmpty);
      expect(await AppConstants.getUserAgent(), AppConstants.userAgent);
    });
  });

  group('CsrfTokenService parallel secure storage & zero redundant SP removes', () {
    test('reads both tokens concurrently via Future.wait without redundant prefs.remove', () async {
      SharedPreferences.setMockInitialValues({});
      final rawPrefs = await SharedPreferences.getInstance();
      final trackingPrefs = _TrackingSharedPreferences(rawPrefs);
      final fakeStorage = _ParallelBarrierSecureStorage(
        {
          'linux_do_csrf_token': 'csrf_parallel_1',
          'nodeseek_security_token': 'sec_parallel_2',
        },
        expectedReads: 2,
      );

      final service = CsrfTokenService.forTesting(
        secureStorage: fakeStorage,
        prefs: trackingPrefs,
      );

      await service.init();

      expect(
        fakeStorage.startedKeys,
        unorderedEquals(['linux_do_csrf_token', 'nodeseek_security_token']),
      );
      expect(service.csrfToken, 'csrf_parallel_1');
      expect(service.securityToken, 'sec_parallel_2');
      // 无降级键时绝不触发 SharedPreferences.remove
      expect(trackingPrefs.removedKeys, isEmpty);
    });
  });

  group('LoggerUtils.cleanExpiredLogs isolate offload & daily/size gating', () {
    test('offloads expired log filtering to Isolate.run and skips duplicate runs same day', () async {
      final tempDir = await Directory.systemTemp.createTemp(
        'fluxseek_log_perf_',
      );
      addTearDown(() async {
        if (await tempDir.exists()) {
          await tempDir.delete(recursive: true);
        }
      });

      final logFile = File(p.join(tempDir.path, 'app_log.jsonl'));
      final now = DateTime.now();
      final expiredLine = jsonEncode({
        'timestamp': now.subtract(const Duration(days: 20)).toIso8601String(),
        'message': 'old',
      });
      final freshLine = jsonEncode({
        'timestamp': now.subtract(const Duration(days: 1)).toIso8601String(),
        'message': 'fresh',
      });
      await logFile.writeAsString('$expiredLine\nnot-json\n$freshLine\n');

      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();

      await LoggerUtils.cleanExpiredLogs(
        prefs: prefs,
        logFile: logFile,
        minBytesThreshold: 0,
      );

      final afterFirst = await logFile.readAsString();
      expect(afterFirst, contains('"message":"fresh"'));
      expect(afterFirst, isNot(contains('"message":"old"')));
      expect(afterFirst, isNot(contains('not-json')));
      expect(prefs.getString(LoggerUtils.lastCleanedDateKey), isNotNull);

      // 同一天再次调用应直接跳过（除非 force: true）
      await logFile.writeAsString('$expiredLine\n$freshLine\n');
      await LoggerUtils.cleanExpiredLogs(
        prefs: prefs,
        logFile: logFile,
        minBytesThreshold: 0,
      );
      expect(await logFile.readAsString(), contains('"message":"old"'));

      // force: true 应强制清理
      await LoggerUtils.cleanExpiredLogs(
        prefs: prefs,
        logFile: logFile,
        force: true,
        minBytesThreshold: 0,
      );
      expect(await logFile.readAsString(), isNot(contains('"message":"old"')));
    });

    test('skips tiny log files below minBytesThreshold', () async {
      final tempDir = await Directory.systemTemp.createTemp(
        'fluxseek_log_tiny_',
      );
      addTearDown(() async {
        if (await tempDir.exists()) {
          await tempDir.delete(recursive: true);
        }
      });

      final logFile = File(p.join(tempDir.path, 'app_log.jsonl'));
      final expiredLine = jsonEncode({
        'timestamp': DateTime.now()
            .subtract(const Duration(days: 30))
            .toIso8601String(),
        'message': 'tiny-expired',
      });
      await logFile.writeAsString('$expiredLine\n');

      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();

      await LoggerUtils.cleanExpiredLogs(prefs: prefs, logFile: logFile);

      // 小文件跳过重写，原内容保留
      expect(await logFile.readAsString(), contains('tiny-expired'));
    });
  });

  group('PreheatGate official-host zero-delay frame-1 render', () {
    testWidgets(
      'renders child directly on frame 1 without 480ms exit overlay on official host',
      (tester) async {
        MigrationService.requiresRelogin = false;

        await tester.pumpWidget(
          const MaterialApp(
            home: PreheatGate(
              child: Scaffold(body: Text('HOME_FRAME_1')),
            ),
          ),
        );

        // 无需等待任何动画或 Timer，首帧即直接渲染首页子组件
        expect(find.text('HOME_FRAME_1'), findsOneWidget);
        expect(find.text(AppConstants.appName), findsNothing);
      },
    );
  });
}
