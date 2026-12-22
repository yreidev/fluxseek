import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:fluxseek/utils/share_utils.dart';
import 'package:path/path.dart' as p;

void main() {
  late Directory tempRoot;

  setUp(() async {
    tempRoot = await Directory.systemTemp.createTemp('fluxseek_outbox_test_');
  });

  tearDown(() async {
    if (await tempRoot.exists()) {
      await tempRoot.delete(recursive: true);
    }
  });

  test('createOutboxFile places files inside tempDir/outbox/', () async {
    final file = await ShareUtils.createOutboxFile(
      'backup:report?.json',
      baseTempDir: tempRoot,
    );

    expect(p.basename(p.dirname(file.path)), ShareUtils.outboxDirName);
    expect(p.dirname(p.dirname(file.path)), tempRoot.path);
    expect(p.basename(file.path), 'backup_report_.json');
  });

  test('pruneOutboxDirectory removes only entries older than TTL', () async {
    final outboxDir = Directory(p.join(tempRoot.path, ShareUtils.outboxDirName));
    await outboxDir.create(recursive: true);

    final now = DateTime.now();
    final staleFile = File(p.join(outboxDir.path, 'stale.md'))
      ..writeAsStringSync('old');
    final freshFile = File(p.join(outboxDir.path, 'fresh.md'))
      ..writeAsStringSync('new');

    await staleFile.setLastModified(now.subtract(const Duration(hours: 26)));
    await freshFile.setLastModified(now.subtract(const Duration(hours: 2)));

    final removed = await ShareUtils.pruneOutboxDirectory(
      outboxDir,
      ttl: const Duration(days: 1),
      now: now,
    );

    expect(removed, 1);
    expect(await staleFile.exists(), isFalse);
    expect(await freshFile.exists(), isTrue);
  });

  test('createOutboxFile prunes stale files automatically before returning', () async {
    final outboxDir = Directory(p.join(tempRoot.path, ShareUtils.outboxDirName));
    await outboxDir.create(recursive: true);
    final staleFile = File(p.join(outboxDir.path, 'expired.html'))
      ..writeAsStringSync('<p>expired</p>');
    final now = DateTime.now();
    await staleFile.setLastModified(now.subtract(const Duration(days: 3)));

    final nextFile = await ShareUtils.createOutboxFile(
      'latest.html',
      baseTempDir: tempRoot,
      now: now,
    );

    expect(await staleFile.exists(), isFalse);
    expect(p.basename(nextFile.path), 'latest.html');
  });
}
