import 'package:furpa_merkez_terminal/core/storage/local_database.dart';
import 'package:furpa_merkez_terminal/core/storage/local_sqlite_database.dart';
import 'package:furpa_merkez_terminal/shared/drafts/create_draft.dart';

abstract class CreateDraftRepository {
  Future<List<CreateDraft>> fetchDrafts({
    required String moduleKey,
    required String userId,
    required String warehouseNo,
  });

  Future<void> saveDraft(CreateDraft draft);

  Future<void> deleteDraft(String id);

  Future<void> deleteDrafts({
    required String moduleKey,
    required String userId,
    required String warehouseNo,
  });
}

class LocalCreateDraftRepository implements CreateDraftRepository {
  LocalCreateDraftRepository({LocalDatabase? database})
    : _database = database ?? LocalSqliteDatabase();

  static const String _storageKey = 'create_form_drafts_v1';
  static const int maxDraftsPerScope = 5;
  static const Duration draftRetention = Duration(days: 30);

  final LocalDatabase _database;

  @override
  Future<List<CreateDraft>> fetchDrafts({
    required String moduleKey,
    required String userId,
    required String warehouseNo,
  }) async {
    final drafts = await _readAndPruneDrafts();
    return drafts
        .where(
          (draft) =>
              draft.moduleKey == moduleKey &&
              draft.userId == userId &&
              draft.warehouseNo == warehouseNo,
        )
        .toList(growable: false)
      ..sort((left, right) => right.updatedAt.compareTo(left.updatedAt));
  }

  @override
  Future<void> saveDraft(CreateDraft draft) async {
    await _mutateDrafts(
      (drafts) =>
          _pruneDrafts([draft, ...drafts.where((item) => item.id != draft.id)]),
    );
  }

  @override
  Future<void> deleteDraft(String id) async {
    await _mutateDrafts(
      (drafts) => drafts.where((item) => item.id != id).toList(),
    );
  }

  @override
  Future<void> deleteDrafts({
    required String moduleKey,
    required String userId,
    required String warehouseNo,
  }) async {
    await _mutateDrafts(
      (drafts) => drafts
          .where(
            (draft) =>
                draft.moduleKey != moduleKey ||
                draft.userId != userId ||
                draft.warehouseNo != warehouseNo,
          )
          .toList(growable: false),
    );
  }

  Future<List<CreateDraft>> _readAndPruneDrafts() async {
    final drafts = await _readAllDrafts();
    var prunedDrafts = _pruneDrafts(drafts);
    if (prunedDrafts.length != drafts.length) {
      await _mutateDrafts((current) => prunedDrafts = _pruneDrafts(current));
    }
    return prunedDrafts;
  }

  List<CreateDraft> _pruneDrafts(List<CreateDraft> drafts) {
    final expiryDate = DateTime.now().subtract(draftRetention);
    final activeDrafts =
        drafts
            .where((draft) => !draft.updatedAt.isBefore(expiryDate))
            .toList(growable: false)
          ..sort((left, right) => right.updatedAt.compareTo(left.updatedAt));
    final scopeCounts = <String, int>{};

    return activeDrafts
        .where((draft) {
          final scopeKey =
              '${draft.moduleKey}\u0000${draft.userId}\u0000${draft.warehouseNo}';
          final count = scopeCounts[scopeKey] ?? 0;
          if (count >= maxDraftsPerScope) {
            return false;
          }
          scopeCounts[scopeKey] = count + 1;
          return true;
        })
        .toList(growable: false);
  }

  Future<List<CreateDraft>> _readAllDrafts() async {
    final rows = await _database.readTable(_storageKey);
    return rows
        .map(CreateDraft.fromJson)
        .where((item) => item.id.isNotEmpty)
        .toList(growable: false);
  }

  Future<void> _mutateDrafts(
    List<CreateDraft> Function(List<CreateDraft>) mutate,
  ) => runLocalTableOperation(_database, _storageKey, () async {
    List<Map<String, dynamic>> change(List<Map<String, dynamic>> rows) =>
        mutate(
          rows.map(CreateDraft.fromJson).toList(),
        ).map((draft) => draft.toJson()).toList(growable: false);
    final database = _database;
    if (database is AtomicLocalDatabase) {
      await database.mutateTable(_storageKey, change);
    } else {
      await database.writeTable(
        _storageKey,
        change(await database.readTable(_storageKey)),
      );
    }
  });
}
