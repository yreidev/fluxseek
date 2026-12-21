import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fluxseek/models/local_bookmark.dart';
import 'package:fluxseek/services/local_bookmark_service.dart';
import 'package:fluxseek/services/webdav/webdav_bookmark_sync_service.dart';
import 'package:fluxseek/services/webdav/webdav_client.dart';
import 'package:fluxseek/services/webdav/webdav_config.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _MemorySecretStore implements SecretKeyValueStore {
  final Map<String, String> data = {};

  @override
  Future<String?> read(String key) async => data[key];

  @override
  Future<void> write(String key, String value) async => data[key] = value;

  @override
  Future<void> delete(String key) async => data.remove(key);
}

class _FakeWebDavAdapter implements HttpClientAdapter {
  final Map<String, String> files = {};
  final Set<String> dirs = {};
  final List<({String method, String path, String? auth})> requests = [];

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    final path = Uri.decodeFull(options.uri.path);
    requests.add((
      method: options.method,
      path: path,
      auth: options.headers['Authorization']?.toString(),
    ));

    switch (options.method) {
      case 'PROPFIND':
      case 'OPTIONS':
        return ResponseBody.fromString('', 207);
      case 'MKCOL':
        dirs.add(path);
        return ResponseBody.fromString('', 201);
      case 'GET':
        final body = files[path];
        if (body == null) {
          return ResponseBody.fromString('Not Found', 404);
        }
        return ResponseBody.fromString(body, 200);
      case 'PUT':
        files[path] = options.data?.toString() ?? '';
        return ResponseBody.fromString('', 201);
      case 'DELETE':
        files.remove(path);
        return ResponseBody.fromString('', 204);
      default:
        return ResponseBody.fromString('Method Not Allowed', 405);
    }
  }

  @override
  void close({bool force = false}) {}
}

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  group('WebDavClient', () {
    test('builds encoded URLs without double slashes and rejects traversal', () {
      const config = WebDavConfig(
        enabled: true,
        endpointUrl: 'https://dav.example.com/dav/',
        username: 'alice',
        password: 'secret',
      );
      final client = WebDavClient(config: config);
      expect(
        client.buildUrl('/fluxseek/my folder/bookmarks.json'),
        'https://dav.example.com/dav/fluxseek/my%20folder/bookmarks.json',
      );
      expect(
        () => client.buildUrl('../escape.json'),
        throwsA(isA<WebDavException>()),
      );
    });

    test('sends Basic Auth header and returns null on 404 GET', () async {
      final adapter = _FakeWebDavAdapter();
      final dio = Dio()..httpClientAdapter = adapter;
      const config = WebDavConfig(
        enabled: true,
        endpointUrl: 'https://dav.example.com/dav',
        username: 'alice',
        password: 'pw',
      );
      final client = WebDavClient(config: config, dio: dio);
      await client.testConnection();
      expect(await client.getText('missing.json'), isNull);
      expect(
        adapter.requests.first.auth,
        'Basic ${base64Encode(utf8.encode('alice:pw'))}',
      );
    });
  });

  group('WebDavBookmarkSyncService', () {
    test('performs bidirectional sync, article upload/download, and tombstone cleanup', () async {
      final prefs = await SharedPreferences.getInstance();
      final articles = MemoryBookmarkArticleStore();
      final bookmarks = LocalBookmarkService(
        prefs: prefs,
        articleStore: articles,
        initialAccountKey: 'user:1',
      );
      final secrets = _MemorySecretStore();
      final configStore = WebDavConfigStore(prefs: prefs, secretStore: secrets);
      final adapter = _FakeWebDavAdapter();
      final dio = Dio()..httpClientAdapter = adapter;

      final t1 = DateTime.utc(2026, 5, 1, 10, 0);
      final t2 = DateTime.utc(2026, 5, 1, 11, 0);
      final t3 = DateTime.utc(2026, 5, 1, 12, 0);

      // Local item 10 has newer markdown article -> should upload.
      await bookmarks.upsert(
        LocalBookmark(
          topicId: 10,
          title: 'Local New',
          url: 'https://www.nodeseek.com/post-10-1',
          createdAt: t1,
          updatedAt: t2,
          localContentSavedAt: t2,
        ),
      );
      await bookmarks.saveArticleMarkdown(10, '# Local Article 10');

      // Local item 30 is soft-deleted tombstone -> should delete remote .md.
      await bookmarks.upsert(
        LocalBookmark(
          topicId: 30,
          title: 'Deleted Post',
          url: 'https://www.nodeseek.com/post-30-1',
          createdAt: t1,
          updatedAt: t3,
          deletedAt: t3,
        ),
      );

      // Remote has item 20 with article (should download) and old item 30.
      adapter.files['/dav/fluxseek/bookmarks/bookmarks.json'] = jsonEncode({
        'schemaVersion': 1,
        'items': [
          LocalBookmark(
            topicId: 20,
            title: 'Remote Post',
            url: 'https://www.nodeseek.com/post-20-1',
            createdAt: t1,
            updatedAt: t2,
            localContentSavedAt: t2,
          ).toJson(),
          LocalBookmark(
            topicId: 30,
            title: 'Deleted Post',
            url: 'https://www.nodeseek.com/post-30-1',
            createdAt: t1,
            updatedAt: t1,
            localContentSavedAt: t1,
          ).toJson(),
        ],
      });
      adapter.files['/dav/fluxseek/bookmarks/articles/topic_20.md'] =
          '# Remote Article 20';
      adapter.files['/dav/fluxseek/bookmarks/articles/topic_30.md'] =
          '# Stale Article 30';

      const config = WebDavConfig(
        enabled: true,
        endpointUrl: 'https://dav.example.com/dav',
        username: 'alice',
        password: 'secret',
        remotePath: 'fluxseek/bookmarks',
        syncArticles: true,
      );
      await configStore.save('user:1', config);

      // Credentials must stay in secret store, never in prefs JSON.
      expect(secrets.data.values, contains('secret'));
      expect(prefs.getString('webdav_bookmark_config_v1::user:1'), isNot(contains('secret')));

      final service = WebDavBookmarkSyncService(
        bookmarkService: bookmarks,
        configStore: configStore,
        dio: dio,
      );

      final report = await service.sync(accountKey: 'user:1');
      expect(report.hasChanges, isTrue);
      expect(report.totalActive, 2);
      expect(report.uploadedArticles, 1);
      expect(report.downloadedArticles, 1);
      expect(report.deletedArticles, 1);

      expect(
        adapter.files['/dav/fluxseek/bookmarks/articles/topic_10.md'],
        '# Local Article 10',
      );
      expect(
        adapter.files['/dav/fluxseek/bookmarks/articles/topic_30.md'],
        isNull,
      );
      expect(await articles.read('user:1', 20), '# Remote Article 20');

      // Second sync immediately after must report no changes.
      final secondReport = await service.sync(accountKey: 'user:1');
      expect(secondReport.hasChanges, isFalse);
    });
  });
}
