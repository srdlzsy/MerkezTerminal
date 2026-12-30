import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:furpa_merkez_terminal/features/stock_operations/label_documents/data/label_documents_repository.dart';
import 'package:furpa_merkez_terminal/features/stock_operations/label_documents/data/models/label_document_models.dart';
import 'package:furpa_merkez_terminal/features/stock_operations/label_documents/presentation/views/label_documents_page.dart';
import 'package:furpa_merkez_terminal/shared/data/search_lookup_models.dart';
import 'package:furpa_merkez_terminal/shared/drafts/create_draft_repository.dart';
import 'package:furpa_merkez_terminal/shared/product_entry/product_entry_widgets.dart';

import '../../support/memory_local_database.dart';
import '../../support/pda_create_screen_contract.dart';

void main() {
  testWidgets('passes pda create screen contract with keyboard inset', (
    tester,
  ) async {
    await expectPdaCreateScreenContract(
      tester,
      buildSubject: () => LabelDocumentCreateSheet(
        repository: _FakeLabelDocumentsRepository(),
        accessToken: 'token',
        defaultWarehouseNo: '110',
      ),
      entryRowFinder: find.text('Giris satiri'),
      saveButtonFinder: find.widgetWithText(FilledButton, 'Kaydet'),
    );
  });

  testWidgets('repeated scans keep their order and a new form gets a new ID', (
    tester,
  ) async {
    final repository = _FakeLabelDocumentsRepository();
    await _showPage(tester, repository);

    for (var document = 1; document <= 2; document++) {
      await _tap(tester, 'Yeni Etiket Belgesi');
      await _scan(tester, '101');
      await _scan(tester, '101');
      await _scan(tester, '202');
      await _tap(tester, 'Kaydet');
      await confirmDocumentSave(tester);
      await tester.pumpAndSettle();

      expect(repository.requests, hasLength(document));
      final json = repository.requests.last.toJson();
      expect(json['lines'], [
        {'productCode': '101'},
        {'productCode': '101'},
        {'productCode': '202'},
      ]);
      expect(
        json['clientRequestId'],
        matches(
          RegExp(
            r'^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$',
          ),
        ),
      );
      await tester.pump(const Duration(seconds: 5));
      await tester.pumpAndSettle();
    }
    expect(
      repository.requests.last.clientRequestId,
      isNot(repository.requests.first.clientRequestId),
    );
  });

  testWidgets('double save, timeout, retry and draft resume keep one request', (
    tester,
  ) async {
    final drafts = LocalCreateDraftRepository(database: MemoryLocalDatabase());
    final pending = Completer<void>();
    final repository = _FakeLabelDocumentsRepository()
      ..beforeCreate = pending.future;
    await _showPage(tester, repository, drafts: drafts);
    await _tap(tester, 'Yeni Etiket Belgesi');
    await _scan(tester, '101');
    await _scan(tester, '101');
    await tester.pump(const Duration(milliseconds: 350));
    final saved = await drafts.fetchDrafts(
      moduleKey: 'kasa-islemleri.etiket-belgeleri',
      userId: 'user',
      warehouseNo: '110',
    );
    final id = saved.single.payload['clientRequestId'];
    expect(id, isNotEmpty);

    // Both taps arrive before the submitting overlay is drawn.
    await tester.tap(find.text('Kaydet'));
    await tester.tap(find.text('Kaydet'));
    await confirmDocumentSave(tester);
    await tester.pump();
    final first = repository.requests.single;
    expect(first.clientRequestId, id);
    pending.completeError(TimeoutException('No response'));
    await tester.pumpAndSettle();
    await _tap(tester, 'Kaydet');
    await confirmDocumentSave(tester);
    await tester.pumpAndSettle();
    expect(repository.requests, hasLength(2));
    expect(repository.requests.last.toJson(), first.toJson());

    await _tap(tester, 'Vazgec');
    await _tap(tester, 'Yeni Etiket Belgesi');
    await _tap(tester, 'Devam Et');
    repository.beforeCreate = null;
    await _tap(tester, 'Kaydet');
    await confirmDocumentSave(tester);
    await tester.pumpAndSettle();
    expect(repository.requests, hasLength(3));
    expect(repository.requests.last.toJson(), first.toJson());
    expect(find.byType(LabelDocumentCreateSheet), findsNothing);
  });
}

Future<void> _showPage(
  WidgetTester tester,
  LabelDocumentsRepository repository, {
  CreateDraftRepository? drafts,
}) async {
  await tester.pumpWidget(
    MaterialApp(
      home: Scaffold(
        body: LabelDocumentsPage(
          repository: repository,
          accessToken: 'token',
          canCreate: true,
          defaultWarehouseNo: '110',
          userWarehouseName: 'Depo',
          currentUserId: 'user',
          draftRepository: drafts,
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

Future<void> _tap(WidgetTester tester, String label) async {
  await tester.tap(find.text(label));
  await tester.pumpAndSettle();
}

Future<void> _scan(WidgetTester tester, String code) async {
  await tester.enterText(find.byType(ProductLookupField), code);
  await _tap(tester, 'Urun');
}

class _FakeLabelDocumentsRepository implements LabelDocumentsRepository {
  final requests = <CreateLabelDocumentRequest>[];
  Future<void>? beforeCreate;

  @override
  Future<CreateLabelDocumentResult> createDocument({
    required String accessToken,
    required CreateLabelDocumentRequest request,
  }) async {
    requests.add(request);
    await beforeCreate;
    return CreateLabelDocumentResult(
      documentId: 1,
      createDate: null,
      warehouseNo: 110,
      lineCount: request.lines.length,
    );
  }

  @override
  Future<List<LabelDocumentListItem>> fetchAllDocuments({
    required String accessToken,
    required String warehouseNo,
  }) async => const <LabelDocumentListItem>[];

  @override
  Future<List<LabelDocumentProduct>> fetchDocumentProducts({
    required String accessToken,
    required int documentId,
    required String warehouseNo,
  }) async => const <LabelDocumentProduct>[];

  @override
  Future<List<LabelPriceChangedProduct>> fetchPriceChangedProducts({
    required String accessToken,
    required DateTime dateTimeFilter,
  }) async => const <LabelPriceChangedProduct>[];

  @override
  Future<List<LabelDocumentListItem>> fetchRecentDocuments({
    required String accessToken,
    required String warehouseNo,
    int take = 10,
  }) async => const <LabelDocumentListItem>[];

  @override
  Future<List<LabelTag>> fetchTags({
    required String accessToken,
    required DateTime dateToGet,
  }) async => const <LabelTag>[];

  @override
  Future<List<SearchProductLookupItem>> searchProducts({
    required String accessToken,
    required String warehouseNo,
    required String query,
    bool includeDelisted = true,
  }) async => [
    SearchProductLookupItem.fromJson({'stockCode': query, 'stockName': query}),
  ];
}
