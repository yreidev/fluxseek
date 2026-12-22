import 'package:flutter_test/flutter_test.dart';
import 'package:fluxseek/models/draft.dart';
import 'package:fluxseek/services/draft_controller.dart';
import 'package:fluxseek/services/nodeseek/node_seek_client.dart';

class _InMemoryLocalDraftStore implements LocalDraftStore {
  final Map<String, Draft> _items = <String, Draft>{};
  bool failOnSave = false;

  @override
  Future<void> deleteDraft(String draftKey) async {
    _items.remove(draftKey);
  }

  @override
  Future<Draft?> getDraft(String draftKey) async => _items[draftKey];

  @override
  Future<List<Draft>> listDrafts() async => _items.values.toList();

  @override
  Future<void> saveDraft(Draft draft) async {
    if (failOnSave) {
      throw StateError('disk full');
    }
    _items[draft.draftKey] = draft;
  }
}

void main() {
  group('DraftController local-only honesty', () {
    test('marks localOnly (NOT saved) and persists locally when forceLocalOnly', () async {
      final store = _InMemoryLocalDraftStore();
      final controller = DraftController(
        draftKey: Draft.newTopicKey,
        localStore: store,
        forceLocalOnly: true,
      );
      addTearDown(controller.dispose);

      expect(controller.isLocalOnly, isTrue);
      expect(controller.status, DraftSaveStatus.idle);

      await controller.saveNow(
        const DraftData(title: 'NodeSeek 草稿', reply: '本机保存内容'),
      );

      expect(controller.status, DraftSaveStatus.localOnly);
      expect(controller.status, isNot(DraftSaveStatus.saved));

      final loaded = await store.getDraft(Draft.newTopicKey);
      expect(loaded, isNotNull);
      expect(loaded!.data.title, 'NodeSeek 草稿');
      expect(loaded.data.reply, '本机保存内容');
    });

    test('restores local draft and keeps localOnly status', () async {
      final store = _InMemoryLocalDraftStore();
      await store.saveDraft(
        Draft(
          draftKey: Draft.newTopicKey,
          data: const DraftData(title: '旧草稿', reply: '正文内容'),
          updatedAt: DateTime.utc(2026, 5, 1),
        ),
      );

      final controller = DraftController(
        draftKey: Draft.newTopicKey,
        localStore: store,
        forceLocalOnly: true,
      );
      addTearDown(controller.dispose);

      final restored = await controller.loadDraft();
      expect(restored, isNotNull);
      expect(restored!.data.title, '旧草稿');
      expect(controller.status, DraftSaveStatus.localOnly);
    });

    test('reports error honestly when local persistence fails', () async {
      final store = _InMemoryLocalDraftStore()..failOnSave = true;
      final controller = DraftController(
        draftKey: Draft.newTopicKey,
        localStore: store,
        forceLocalOnly: true,
      );
      addTearDown(controller.dispose);

      await controller.saveNow(
        const DraftData(title: '失败测试', reply: '应触发 error 状态'),
      );

      expect(controller.status, DraftSaveStatus.error);
      expect(controller.lastError, isNotNull);
    });

    test('deleteDraft removes local draft and resets status to idle', () async {
      final store = _InMemoryLocalDraftStore();
      final controller = DraftController(
        draftKey: Draft.newTopicKey,
        localStore: store,
        forceLocalOnly: true,
      );
      addTearDown(controller.dispose);

      await controller.saveNow(const DraftData(title: '待删除', reply: '内容'));
      expect(controller.status, DraftSaveStatus.localOnly);

      await controller.deleteDraft();
      expect(await store.getDraft(Draft.newTopicKey), isNull);
      expect(controller.status, DraftSaveStatus.idle);
    });

    test('DraftLocalOnlyException formats clear message', () {
      const ex = DraftLocalOnlyException('saveDraft');
      expect(ex.toString(), contains('saveDraft'));
      expect(ex.toString(), contains('NodeSeek'));
    });
  });
}
