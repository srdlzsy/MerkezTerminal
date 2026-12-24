import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:furpa_merkez_terminal/core/network/api_client.dart';
import 'package:furpa_merkez_terminal/core/network/api_exception.dart';
import 'package:furpa_merkez_terminal/features/acceptance_operations/warehouse_acceptances/data/models/warehouse_acceptance_models.dart';
import 'package:furpa_merkez_terminal/features/acceptance_operations/warehouse_acceptances/data/warehouse_acceptances_repository.dart';
import 'package:furpa_merkez_terminal/features/acceptance_operations/warehouse_acceptances/presentation/views/warehouse_acceptance_differences_page.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

void main() {
  test(
    'report retry posts target warehouse and no caller quantities to exact route',
    () async {
      http.Request? sent;
      final client = MockClient((request) async {
        sent = request;
        return http.Response('{"differenceReturn":{"status":"pending"}}', 200);
      });
      addTearDown(client.close);
      final repository = ApiWarehouseAcceptancesRepository(
        apiClient: ApiClient(
          baseUrl: 'https://example.test',
          httpClient: client,
        ),
      );
      final result = await repository.retryDifferenceReturn(
        accessToken: 'token',
        documentSerie: 'F50',
        documentOrderNo: 42,
        warehouseNo: '120',
      );
      expect(sent!.method, 'POST');
      expect(
        sent!.url.path,
        '/api/mal-kabul-islemleri/depo-mal-kabulleri/F50/42/fark-iadesi/yeniden-dene',
      );
      expect(sent!.url.queryParameters, {'warehouseNo': '120'});
      expect(sent!.headers['Authorization'], 'Bearer token');
      expect(sent!.body, isEmpty);
      expect(result.isComplete, isFalse);
    },
  );

  testWidgets(
    'read-only report never exposes retry without receiving update permission',
    (tester) async {
      final repository = _ReportRepository();
      await _open(tester, repository, canRetry: false);
      expect(find.text('Fark iadesi bekliyor'), findsNWidgets(4));
      expect(
        find.widgetWithText(TextButton, 'Fark Iadesini Yeniden Dene'),
        findsNothing,
      );
      expect(repository.retryCalls, 0);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('retry requires own incoming target even when source is 50', (
    tester,
  ) async {
    final repository = _ReportRepository();
    await _open(tester, repository);
    expect(
      find.widgetWithText(TextButton, 'Fark Iadesini Yeniden Dene'),
      findsNWidgets(2),
    );
    expect(repository.lastFilter!.warehouseNo, '120');
    expect(
      repository.lastFilter!.scope,
      WarehouseAcceptanceDifferenceScope.accepted,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'same-document rows share retry lock then refresh with completed reference',
    (tester) async {
      final repository = _ReportRepository();
      await _open(tester, repository);
      final buttons = tester
          .widgetList<TextButton>(
            find.widgetWithText(TextButton, 'Fark Iadesini Yeniden Dene'),
          )
          .toList();
      // Even callbacks captured before the rebuild must share the document lock.
      buttons[0].onPressed!();
      buttons[1].onPressed!();
      await tester.pump();
      expect(repository.retryCalls, 1);
      expect(repository.target, '120');
      expect(repository.serie, 'F50');
      expect(repository.order, 42);
      expect(
        tester
            .widgetList<TextButton>(
              find.widgetWithText(TextButton, 'Fark iadesi deneniyor...'),
            )
            .every((button) => button.onPressed == null),
        isTrue,
      );
      repository.completed = true;
      repository.response.complete(
        WarehouseAcceptanceResult.fromJson({
          'differenceReturn': {
            'status': 'completed',
            'documentSerie': 'I120',
            'documentOrderNo': 99,
          },
        }),
      );
      await tester.pumpAndSettle();
      expect(repository.fetchCalls, 2);
      expect(
        find.text('F50.42: Fark iadesi tamamlandi I120.99.'),
        findsOneWidget,
      );
      expect(find.textContaining('Iade I120.99'), findsNWidgets(2));
      expect(
        find.widgetWithText(TextButton, 'Fark Iadesini Yeniden Dene'),
        findsNothing,
      );
      expect(tester.takeException(), isNull);
    },
  );

  for (final explicitPending in [true, false]) {
    testWidgets(
      'pending or absent server confirmation stays unresolved and refreshes: $explicitPending',
      (tester) async {
        final repository = _ReportRepository();
        await _open(tester, repository);
        await tester.tap(
          find.widgetWithText(TextButton, 'Fark Iadesini Yeniden Dene').first,
        );
        await tester.pump();
        repository.response.complete(
          WarehouseAcceptanceResult.fromJson({
            if (explicitPending)
              'differenceReturn': {
                'status': 'pending',
                'message': 'Iade bekliyor',
              },
          }),
        );
        await tester.pumpAndSettle();
        expect(repository.retryCalls, 1);
        expect(repository.fetchCalls, 2);
        expect(find.textContaining('Fark iadesi tamamlandi'), findsNothing);
        expect(
          find.textContaining(
            explicitPending
                ? 'F50.42: Iade bekliyor'
                : 'sonuc henuz dogrulanamadi',
          ),
          findsOneWidget,
        );
        expect(
          find.widgetWithText(TextButton, 'Fark Iadesini Yeniden Dene'),
          findsNWidgets(2),
        );
        expect(tester.takeException(), isNull);
      },
    );
  }

  testWidgets(
    'failed retry reports error and releases all same-document row buttons',
    (tester) async {
      final repository = _ReportRepository();
      await _open(tester, repository);
      await tester.tap(
        find.widgetWithText(TextButton, 'Fark Iadesini Yeniden Dene').first,
      );
      await tester.pump();
      repository.response.completeError(
        const ApiException(statusCode: 409, title: 'Iade islemi devam ediyor'),
      );
      await tester.pumpAndSettle();
      expect(find.textContaining('Iade islemi devam ediyor'), findsOneWidget);
      expect(
        tester
            .widgetList<TextButton>(
              find.widgetWithText(TextButton, 'Fark Iadesini Yeniden Dene'),
            )
            .where((button) => button.onPressed != null),
        hasLength(2),
      );
      expect(repository.retryCalls, 1);
      expect(tester.takeException(), isNull);
    },
  );
}

Future<void> _open(
  WidgetTester tester,
  _ReportRepository repository, {
  bool canRetry = true,
}) async {
  tester.view.physicalSize = const Size(900, 1800);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  await tester.pumpWidget(
    MaterialApp(
      home: Scaffold(
        body: WarehouseAcceptanceDifferencesPage(
          repository: repository,
          accessToken: 'token',
          defaultWarehouseNo: '120',
          userWarehouseName: 'SUBE',
          canRetryDifferenceReturn: canRetry,
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

class _ReportRepository
    implements
        WarehouseAcceptancesRepository,
        WarehouseAcceptanceDifferenceReturnRepository {
  int retryCalls = 0;
  int fetchCalls = 0;
  bool completed = false;
  String? target;
  String? serie;
  int? order;
  WarehouseAcceptanceDifferenceFilter? lastFilter;
  final response = Completer<WarehouseAcceptanceResult>();

  @override
  Future<WarehouseAcceptanceResult> retryDifferenceReturn({
    required String accessToken,
    required String documentSerie,
    required int documentOrderNo,
    required String warehouseNo,
  }) {
    retryCalls++;
    target = warehouseNo;
    serie = documentSerie;
    order = documentOrderNo;
    return response.future;
  }

  @override
  Future<List<WarehouseAcceptanceDifferenceItem>> fetchDifferences({
    required String accessToken,
    required WarehouseAcceptanceDifferenceFilter filter,
  }) async {
    fetchCalls++;
    lastFilter = filter;
    WarehouseAcceptanceDifferenceItem row(
      int line, {
      int target = 120,
      bool isReturn = false,
    }) => WarehouseAcceptanceDifferenceItem.fromJson({
      'documentSerie': 'F50',
      'documentOrderNo': 42,
      'lineNo': line,
      'movementGuid': 'row-$line',
      'sourceWarehouseNo': 50,
      'sourceWarehouse': 'DEPO 50',
      'targetWarehouseNo': target,
      'targetWarehouse': 'DEPO $target',
      'isReturn': isReturn,
      'productCode': 'P$line',
      'productName': 'Product $line',
      'quantity': 10,
      'receivedQuantity': 8,
      'differenceQuantity': -2,
      'differenceType': 'missing',
      'differenceResolutionStatus': completed && target == 120 && !isReturn
          ? 'return-created'
          : 'return-pending',
      if (completed && target == 120 && !isReturn) ...{
        'returnDocumentSerie': 'I120',
        'returnDocumentOrderNo': 99,
      },
    });
    return [row(1), row(2), row(3, target: 121), row(4, isReturn: true)];
  }

  @override
  Future<List<WarehouseAcceptanceListItem>> fetchAcceptances({
    required String accessToken,
    required WarehouseAcceptanceListFilter filter,
  }) async => [];
  @override
  Future<WarehouseAcceptanceDetail> fetchAcceptanceDetail({
    required String accessToken,
    required String documentSerie,
    required int documentOrderNo,
    required String warehouseNo,
  }) => throw UnimplementedError();
  @override
  Future<WarehouseAcceptanceResult> acceptShipment({
    required String accessToken,
    required String documentSerie,
    required int documentOrderNo,
    required WarehouseAcceptanceRequest request,
  }) => throw UnimplementedError();
}
