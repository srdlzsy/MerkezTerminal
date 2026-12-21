abstract class LocalDatabase {
  Future<List<Map<String, dynamic>>> readTable(String key);

  Future<void> writeTable(String key, List<Map<String, dynamic>> rows);

  Future<Map<String, dynamic>?> readDocument(String key);

  Future<void> writeDocument(String key, Map<String, dynamic> document);

  Future<void> remove(String key);
}

abstract class AtomicLocalDatabase implements LocalDatabase {
  Future<void> mutateTable(
    String key,
    List<Map<String, dynamic>> Function(List<Map<String, dynamic>> rows) mutate,
  );
}

final _localTableOperations = Expando<Map<String, Future<void>>>();

// Keep multi-step repository changes ordered across instances sharing a store.
Future<T> runLocalTableOperation<T>(
  LocalDatabase database,
  String key,
  Future<T> Function() action,
) {
  final operations = _localTableOperations[database] ??= {};
  final previous = operations[key] ?? Future<void>.value();
  final result = previous.then((_) => action());
  final settled = result.then<void>(
    (_) {},
    onError: (Object _, StackTrace _) {},
  );
  operations[key] = settled;
  settled.then((_) {
    if (identical(operations[key], settled)) operations.remove(key);
  });
  return result;
}

class LocalIndexedRow {
  const LocalIndexedRow({
    required this.rowKey,
    required this.document,
    this.partitionKey,
    this.lookupKey,
    this.searchKey,
  });

  final String rowKey;
  final String? partitionKey;
  final String? lookupKey;
  final String? searchKey;
  final Map<String, dynamic> document;
}

abstract class IndexedLocalDatabase implements AtomicLocalDatabase {
  Future<List<Map<String, dynamic>>> searchIndexedTable(
    String key, {
    String? partitionKey,
    String? normalizedQuery,
    int limit = 50,
  });

  Future<Map<String, dynamic>?> findIndexedTableRow(
    String key, {
    String? partitionKey,
    required String lookupKey,
  });

  Future<int> countIndexedRows(String key, {String? partitionKey});

  Future<void> upsertIndexedRows(String key, List<LocalIndexedRow> rows);

  Future<void> replaceIndexedRows(
    String key, {
    required List<LocalIndexedRow> rows,
    String? partitionKey,
  });

  Future<void> deleteIndexedRows(String key, List<String> rowKeys);
}
