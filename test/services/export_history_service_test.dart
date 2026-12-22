import 'package:flutter_test/flutter_test.dart';
import 'package:fluxseek/services/export_history_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  test('persists, filters by format, detects content URIs, and deletes records', () async {
    final prefs = await SharedPreferences.getInstance();
    var tick = 0;
    final service = ExportHistoryService(
      prefs: prefs,
      clock: () => DateTime.utc(2026, 12, 22, 10, 0, tick++),
    );

    final md = await service.record(
      topicId: 101,
      topicTitle: 'Markdown Post',
      format: ExportHistoryFormat.markdown,
      destination: 'save',
      postCount: 5,
      filePath: 'content://media/external/downloads/101.md',
      sourceUrl: 'https://www.nodeseek.com/post-101-1',
    );
    final html = await service.record(
      topicId: 102,
      topicTitle: 'HTML Post',
      format: ExportHistoryFormat.html,
      destination: 'share',
      postCount: 12,
      filePath: '/tmp/outbox/102.html',
    );
    await service.record(
      topicId: 103,
      topicTitle: 'Notion Post',
      format: ExportHistoryFormat.notion,
      destination: 'notion',
      postCount: 1,
      filePath: 'https://www.notion.so/example-page',
    );

    expect(md.isContentUri, isTrue);
    expect(html.isContentUri, isFalse);

    final all = await service.list();
    expect(all.length, 3);
    expect(all.first.topicId, 103); // newest first

    final onlyMd = await service.list(format: ExportHistoryFormat.markdown);
    expect(onlyMd.length, 1);
    expect(onlyMd.first.id, md.id);

    // Reload from fresh service instance to verify persistence
    final reloaded = ExportHistoryService(prefs: prefs);
    expect((await reloaded.list()).length, 3);

    await service.deleteById(html.id);
    expect((await service.list()).length, 2);

    await service.clearAll();
    expect(await service.list(), isEmpty);
  });
}
