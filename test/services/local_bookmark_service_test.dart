import 'package:flutter_test/flutter_test.dart';
import 'package:fluxseek/models/local_bookmark.dart';
import 'package:fluxseek/models/topic.dart';
import 'package:fluxseek/services/local_bookmark_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  Topic makeTopic({
    required int id,
    required String title,
    int views = 100,
    String? bookmarkName,
    DateTime? createdAt,
  }) {
    return Topic(
      id: id,
      title: title,
      slug: 'topic-$id',
      postsCount: 5,
      replyCount: 4,
      views: views,
      likeCount: 2,
      categoryId: 'tech',
      categoryName: 'Tech',
      createdAt: createdAt ?? DateTime.utc(2026, 1, id),
      bookmarkName: bookmarkName,
      tags: const [Tag(name: 'linux')],
      excerpt: '<p>Hello <b>NodeSeek</b>&hellip;</p>',
    );
  }

  test('imports online bookmarks preserving user metadata on re-import', () async {
    final prefs = await SharedPreferences.getInstance();
    var tick = 1;
    final service = LocalBookmarkService(
      prefs: prefs,
      articleStore: MemoryBookmarkArticleStore(),
      initialAccountKey: 'user:1',
      clock: () => DateTime.utc(2026, 5, 1, 10, tick++),
    );

    final first = await service.importFromTopics([
      makeTopic(id: 101, title: 'Alpha Guide', views: 50, bookmarkName: 'orig'),
      makeTopic(id: 102, title: 'Beta Notes', views: 300),
    ]);
    expect(first.added, 2);
    expect(first.updated, 0);

    await service.updateMetadata(
      '101:0',
      category: 'VPS',
      tags: ['docker', 'nginx'],
      note: 'My personal note',
      pinned: true,
    );

    final second = await service.importFromTopics([
      makeTopic(id: 101, title: 'Alpha Guide Updated', views: 500),
    ]);
    expect(second.added, 0);
    expect(second.updated, 1);

    final item = await service.getByKey('101:0');
    expect(item, isNotNull);
    expect(item!.title, 'Alpha Guide Updated');
    expect(item.url, 'https://www.nodeseek.com/post-101-1');
    expect(item.viewCount, 500);
    expect(item.category, 'VPS');
    expect(item.tags, ['docker', 'nginx']);
    expect(item.note, 'My personal note');
    expect(item.pinned, isTrue);
    expect(item.excerpt, 'Hello NodeSeek...');
  });

  test('LocalBookmark.fromTopic always builds NodeSeek /post-<id>-1 URL', () {
    final withSlug = LocalBookmark.fromTopic(
      Topic(
        id: 12345,
        title: 'NodeSeek Post',
        slug: 'post-12345',
        postsCount: 3,
        replyCount: 2,
        views: 42,
        likeCount: 1,
        categoryId: 'tech',
      ),
    );
    expect(withSlug.url, 'https://www.nodeseek.com/post-12345-1');

    final emptySlug = LocalBookmark.fromTopic(
      Topic(
        id: 67890,
        title: 'No Slug Post',
        slug: '',
        postsCount: 1,
        replyCount: 0,
        views: 10,
        likeCount: 0,
        categoryId: 'daily',
      ),
      baseUrl: 'https://www.nodeseek.com/',
    );
    expect(emptySlug.url, 'https://www.nodeseek.com/post-67890-1');
  });

  test('supports category/tag filter, pin-first ordering, and all 4 sort criteria', () async {
    final prefs = await SharedPreferences.getInstance();
    final service = LocalBookmarkService(
      prefs: prefs,
      articleStore: MemoryBookmarkArticleStore(),
      initialAccountKey: 'user:2',
    );

    await service.upsert(
      LocalBookmark(
        topicId: 1,
        title: 'Zebra',
        url: 'https://www.nodeseek.com/post-1-1',
        category: 'Ops',
        tags: const ['k8s'],
        viewCount: 50,
        createdAt: DateTime.utc(2026, 1, 1),
        updatedAt: DateTime.utc(2026, 3, 1),
      ),
    );
    await service.upsert(
      LocalBookmark(
        topicId: 2,
        title: 'Alpha',
        url: 'https://www.nodeseek.com/post-2-1',
        category: 'Ops',
        tags: const ['k8s', 'linux'],
        viewCount: 999,
        createdAt: DateTime.utc(2026, 2, 1),
        updatedAt: DateTime.utc(2026, 2, 10),
      ),
    );
    await service.upsert(
      LocalBookmark(
        topicId: 3,
        title: 'Middle',
        url: 'https://www.nodeseek.com/post-3-1',
        category: 'Dev',
        tags: const ['dart'],
        viewCount: 200,
        pinned: true,
        pinnedAt: DateTime.utc(2026, 4, 1),
        createdAt: DateTime.utc(2026, 1, 15),
        updatedAt: DateTime.utc(2026, 1, 20),
      ),
    );

    // Pinned item always sorts first regardless of sort mode.
    final byTitle = await service.query(sortBy: LocalBookmarkSortBy.title);
    expect(byTitle.map((e) => e.topicId).toList(), [3, 2, 1]);

    final byViews = await service.query(sortBy: LocalBookmarkSortBy.mostViewed);
    expect(byViews.map((e) => e.topicId).toList(), [3, 2, 1]);

    final byLatest = await service.query(sortBy: LocalBookmarkSortBy.latest);
    expect(byLatest.map((e) => e.topicId).toList(), [3, 1, 2]);

    final byOldest = await service.query(sortBy: LocalBookmarkSortBy.oldest);
    expect(byOldest.map((e) => e.topicId).toList(), [3, 1, 2]);

    final opsOnly = await service.query(category: 'Ops', tag: 'linux');
    expect(opsOnly.map((e) => e.topicId).toList(), [2]);
  });

  test('exports and imports JSON backup with soft-delete tombstones', () async {
    final prefs = await SharedPreferences.getInstance();
    final source = LocalBookmarkService(
      prefs: prefs,
      articleStore: MemoryBookmarkArticleStore(),
      initialAccountKey: 'user:10',
    );
    await source.importFromTopics([makeTopic(id: 50, title: 'Backup Post')]);
    await source.saveOfflineSnapshot(
      '50:0',
      contentHtml: '<p>Snapshot</p>',
      contentText: 'Snapshot',
      markdown: '# Snapshot',
    );

    final backupJson = await source.exportJson();

    final target = LocalBookmarkService(
      prefs: prefs,
      articleStore: MemoryBookmarkArticleStore(),
      initialAccountKey: 'user:11',
    );
    final result = await target.importJson(backupJson);
    expect(result.added, 1);

    final restored = await target.getByKey('50:0');
    expect(restored?.hasOfflineContent, isTrue);

    await target.softDelete('50:0');
    expect(await target.getAll(), isEmpty);
    expect((await target.getAll(includeDeleted: true)).single.isDeleted, isTrue);

    expect(
      () => target.importJson('{"schemaVersion": 999, "items": []}'),
      throwsA(isA<FormatException>()),
    );
  });

  test('enforces strict account isolation and cleanup on account switch', () async {
    final prefs = await SharedPreferences.getInstance();
    final articles = MemoryBookmarkArticleStore();
    final service = LocalBookmarkService(
      prefs: prefs,
      articleStore: articles,
      initialAccountKey: 'user:alpha',
    );

    await service.importFromTopics([makeTopic(id: 1, title: 'Alpha Secret')]);
    await service.saveArticleMarkdown(1, '# Alpha MD');

    // Switch to beta -> alpha data must not be visible.
    await service.switchAccount('user:beta');
    expect(await service.getAll(), isEmpty);
    expect(
      await service.readArticleMarkdown(
        LocalBookmark(
          topicId: 1,
          title: 'Alpha Secret',
          url: '',
          createdAt: DateTime.utc(2026),
          updatedAt: DateTime.utc(2026),
        ),
      ),
      isNull,
    );

    await service.importFromTopics([makeTopic(id: 2, title: 'Beta Item')]);

    // Wipe alpha completely without affecting beta.
    await service.clearAccountData('user:alpha');
    expect((await service.getAll()).map((e) => e.topicId), [2]);

    await service.switchAccount('user:alpha');
    expect(await service.getAll(), isEmpty);
    expect(await articles.read('user:alpha', 1), isNull);
  });
}
