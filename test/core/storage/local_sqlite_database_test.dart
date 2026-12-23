import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:furpa_merkez_terminal/core/storage/local_sqlite_database.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

const _marker = 'local_sqlite_database.legacy_shared_preferences_migration.v1';
const _counts = 'offline_inventory_count_drafts_v1';
const _acceptances = 'offline_company_acceptance_drafts_v1';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  sqfliteFfiInit();
  late Directory directory;
  late List<Database> opened;

  setUp(() async {
    SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.empty();
    directory = await Directory.systemTemp.createTemp('furpa_sqlite_test_');
    opened = [];
  });
  tearDown(() async {
    for (final database in opened) {
      if (database.isOpen) await database.close();
    }
    await directory.delete(recursive: true);
    SharedPreferencesAsyncPlatform.instance = null;
  });

  LocalSqliteDatabase create(SharedPreferencesAsync preferences) =>
      LocalSqliteDatabase(
        legacyPreferences: preferences,
        databasesPathProvider: () async => directory.path,
        openDatabaseProvider: (path) async {
          final database = await databaseFactoryFfi.openDatabase(path);
          opened.add(database);
          return database;
        },
      );

  test(
    'failed legacy read rolls back and the same instance can retry migration',
    () async {
      var failReads = true;
      final preferences = _FailingPreferences(() => failReads);
      await preferences.setString(
        _counts,
        jsonEncode([
          {'id': 'count-1'},
        ]),
      );
      await preferences.setString(
        _acceptances,
        jsonEncode([
          {'id': 'acceptance-1'},
        ]),
      );
      final local = create(preferences);
      await expectLater(local.readTable(_counts), throwsStateError);
      expect(opened.single.isOpen, isFalse);

      failReads = false;
      expect(await local.readTable(_counts), [
        {'id': 'count-1'},
      ]);
      expect(await local.readTable(_acceptances), [
        {'id': 'acceptance-1'},
      ]);
      expect(await local.readDocument(_marker), contains('completedAt'));

      await local.writeTable(_counts, [
        {'id': 'new-count'},
      ]);
      await opened.last.close();
      final reopened = create(preferences);
      expect(await reopened.readTable(_counts), [
        {'id': 'new-count'},
      ]);
    },
  );

  test(
    'old failure marker is retried without replacing newer SQLite records',
    () async {
      final preferences = SharedPreferencesAsync();
      final local = create(preferences);
      await local.writeTable(_counts, [
        {'id': 'new-count'},
      ]);
      await local.writeDocument(_marker, {'legacyPreferencesAvailable': false});
      await preferences.setString(
        _counts,
        jsonEncode([
          {'id': 'old-count'},
        ]),
      );
      await preferences.setString(
        _acceptances,
        jsonEncode([
          {'id': 'old-acceptance'},
        ]),
      );
      await opened.last.close();

      final reopened = create(preferences);
      expect(await reopened.readTable(_counts), [
        {'id': 'new-count'},
      ]);
      expect(await reopened.readTable(_acceptances), [
        {'id': 'old-acceptance'},
      ]);
      expect(
        (await reopened.readDocument(_marker))?['legacyPreferencesAvailable'],
        isNull,
      );
    },
  );
}

class _FailingPreferences extends SharedPreferencesAsync {
  _FailingPreferences(this.shouldFail);
  final bool Function() shouldFail;

  @override
  Future<String?> getString(String key) async {
    if (shouldFail() && key == _acceptances) {
      throw StateError('Temporary legacy read error');
    }
    return super.getString(key);
  }
}
