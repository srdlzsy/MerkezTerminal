import 'package:flutter_test/flutter_test.dart';
import 'package:furpa_merkez_terminal/shared/drafts/create_draft.dart';
import 'package:furpa_merkez_terminal/shared/drafts/create_draft_repository.dart';
import 'package:furpa_merkez_terminal/shared/drafts/create_draft_session.dart';
import 'package:furpa_merkez_terminal/shared/utils/client_request_id.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('keeps one client request id when a draft is reopened', () {
    const savedId = '2a97af50-cc41-49a2-9579-7c02e613906c';
    expect(
      resolveDraftClientRequestId(const <String, dynamic>{
        'clientRequestId': savedId,
      }),
      savedId,
    );
    expect(resolveDraftClientRequestId(const <String, dynamic>{}), isNotEmpty);
  });

  test('failed submit resumes draft persistence', () async {
    final repository = _MemoryDraftRepository();
    var payloadValue = 'ilk';
    final session = CreateDraftSession(
      draft: _draft(),
      repository: repository,
      hasContent: () => true,
      buildPayload: () => <String, dynamic>{'value': payloadValue},
      buildTitle: () => 'Taslak',
    );

    await session.complete();
    session.resumeAfterFailedSubmit();
    payloadValue = 'hata-sonrasi';
    await session.flush();
    session.dispose();

    expect(repository.saved.single.payload['value'], 'hata-sonrasi');
    expect(repository.deletedIds, isEmpty);
  });

  test('closing without save keeps a meaningful draft', () async {
    final repository = _MemoryDraftRepository();
    final session = CreateDraftSession(
      draft: _draft(),
      repository: repository,
      hasContent: () => true,
      buildPayload: () => const <String, dynamic>{'lineCount': 2},
      buildTitle: () => 'Taslak',
    );

    await session.flush();
    session.dispose();

    expect(repository.saved.single.payload['lineCount'], 2);
    expect(repository.deletedIds, isEmpty);
  });

  test('coalesces rapid draft changes into one storage write', () async {
    final repository = _MemoryDraftRepository();
    var payloadValue = 'ilk';
    final session = CreateDraftSession(
      draft: _draft(),
      repository: repository,
      hasContent: () => true,
      buildPayload: () => <String, dynamic>{'value': payloadValue},
      buildTitle: () => 'Taslak',
    );

    session.scheduleSave();
    payloadValue = 'ikinci';
    session.scheduleSave();
    payloadValue = 'son';
    session.scheduleSave();
    await Future<void>.delayed(const Duration(milliseconds: 350));
    await session.flush();
    session.dispose();

    expect(repository.saveCount, 1);
    expect(repository.saved.single.payload['value'], 'son');
  });

  test(
    'autosave failure is reported once and successful retry clears it',
    () async {
      final repository = _MemoryDraftRepository()..failWrites = true;
      final errors = <Object?>[];
      final session = CreateDraftSession(
        draft: _draft(),
        repository: repository,
        hasContent: () => true,
        buildPayload: () => const {'lineCount': 2},
        buildTitle: () => 'Taslak',
        onPersistenceChanged: errors.add,
      );
      await expectLater(session.flush(), throwsStateError);
      await expectLater(session.flush(), throwsStateError);
      expect(errors, hasLength(1));
      expect(errors.single, isA<StateError>());
      repository.failWrites = false;
      await session.flush();
      expect(errors, hasLength(2));
      expect(errors.last, isNull);
      expect(repository.saved.single.payload['lineCount'], 2);
      session.dispose();
    },
  );

  test(
    'confirmed submit does not recreate a draft deleted by its owner',
    () async {
      final repository = _MemoryDraftRepository();
      final session = CreateDraftSession(
        draft: _draft(),
        repository: repository,
        hasContent: () => true,
        buildPayload: () => const <String, dynamic>{'lineCount': 2},
        buildTitle: () => 'Taslak',
      );

      session.scheduleSave();
      session.markSubmittedWithoutFlush();
      await Future<void>.delayed(const Duration(milliseconds: 350));
      session.dispose();

      expect(repository.saveCount, 0);
      expect(repository.deletedIds, isEmpty);
    },
  );
}

CreateDraft _draft() {
  final now = DateTime(2026, 10, 30);
  return CreateDraft(
    id: 'draft-1',
    moduleKey: 'test',
    userId: 'user-1',
    warehouseNo: '157',
    title: 'Taslak',
    createdAt: now,
    updatedAt: now,
    payload: const <String, dynamic>{},
  );
}

class _MemoryDraftRepository implements CreateDraftRepository {
  final List<CreateDraft> saved = <CreateDraft>[];
  final List<String> deletedIds = <String>[];
  int saveCount = 0;
  bool failWrites = false;

  @override
  Future<void> deleteDraft(String id) async {
    deletedIds.add(id);
  }

  @override
  Future<void> deleteDrafts({
    required String moduleKey,
    required String userId,
    required String warehouseNo,
  }) async {}

  @override
  Future<List<CreateDraft>> fetchDrafts({
    required String moduleKey,
    required String userId,
    required String warehouseNo,
  }) async => saved;

  @override
  Future<void> saveDraft(CreateDraft draft) async {
    if (failWrites) throw StateError('Device storage unavailable');
    saveCount += 1;
    saved
      ..clear()
      ..add(draft);
  }
}
