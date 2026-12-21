import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:furpa_merkez_terminal/core/network/api_client.dart';
import 'package:furpa_merkez_terminal/core/network/api_exception.dart';
import 'package:furpa_merkez_terminal/core/storage/token_storage.dart';
import 'package:furpa_merkez_terminal/features/acceptance_operations/offline_company_acceptances/data/models/offline_company_acceptance_models.dart';
import 'package:furpa_merkez_terminal/features/acceptance_operations/offline_company_acceptances/data/offline_company_acceptances_repository.dart';
import 'package:furpa_merkez_terminal/features/auth/data/auth_repository.dart';
import 'package:furpa_merkez_terminal/features/auth/data/models/auth_models.dart';
import 'package:furpa_merkez_terminal/features/shell/domain/menu_entry.dart';
import 'package:furpa_merkez_terminal/features/shell/presentation/routing/shell_module_registry.dart';
import 'package:furpa_merkez_terminal/features/shell/presentation/view_models/app_session_controller.dart';
import 'package:furpa_merkez_terminal/features/shell/presentation/views/home_shell_page.dart';
import 'package:furpa_merkez_terminal/features/shell/presentation/widgets/home_dashboard.dart';
import 'package:furpa_merkez_terminal/features/stock_operations/inventory_counts/data/inventory_counts_repository.dart';
import 'package:furpa_merkez_terminal/features/stock_operations/offline_inventory_counts/data/models/offline_inventory_count_models.dart';
import 'package:furpa_merkez_terminal/features/stock_operations/offline_inventory_counts/data/offline_inventory_counts_repository.dart';
import 'package:furpa_merkez_terminal/features/stock_operations/offline_inventory_counts/presentation/views/offline_inventory_counts_page.dart';
import 'package:furpa_merkez_terminal/shared/drafts/create_draft_repository.dart';
import 'package:furpa_merkez_terminal/shared/offline/mobile_customer_catalog_repository.dart';
import 'package:furpa_merkez_terminal/shared/offline/mobile_product_catalog_repository.dart';
import 'package:furpa_merkez_terminal/shared/offline/mobile_warehouse_catalog_repository.dart';
import 'package:furpa_merkez_terminal/shared/offline/offline_record_status.dart';
import 'package:furpa_merkez_terminal/shared/offline/offline_sync_service.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';

import '../../support/memory_local_database.dart';

void main() {
  setUp(() {
    SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.empty();
  });

  tearDown(() {
    SharedPreferencesAsyncPlatform.instance = null;
  });

  for (final canCreate in [true, false]) {
    testWidgets('offline shortcut respects create permission ($canCreate)', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(320, 533);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final session = _buildSession(
        modules: _offlineModules(canCreate: canCreate),
      );
      final verification = Completer<WarehouseContext>();
      final controller = AppSessionController(
        authRepository: _FakeAuthRepository(
          session,
          warehouseContextCompleter: verification,
        ),
      );
      await controller.signIn(usernameOrEmail: 'demo', password: '1234');
      await tester.pumpWidget(
        MaterialApp(
          home: HomeShellPage(
            sessionController: controller,
            moduleRegistry: _FakeShellModuleRegistry(),
          ),
        ),
      );
      await tester.pump(const Duration(milliseconds: 100));
      final shortcut = find.byKey(
        const ValueKey<String>('home-offline-work-action'),
      );
      expect(shortcut, canCreate ? findsOneWidget : findsNothing);
      if (canCreate) {
        expect(shortcut.hitTestable(), findsOneWidget);
        await tester.tap(shortcut);
        await tester.pump(const Duration(milliseconds: 500));
        await tester.pump(const Duration(milliseconds: 500));
        expect(find.byType(OfflineInventoryCountsPage), findsOneWidget);
        expect(
          tester
              .widget<OfflineInventoryCountsPage>(
                find.byType(OfflineInventoryCountsPage),
              )
              .useLocalCatalog,
          isTrue,
        );
      }
      verification.complete(_verifiedWarehouseContext());
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets(
    'offline shortcut offers both permitted operations with empty queues',
    (tester) async {
      final controller = AppSessionController(
        authRepository: _FakeAuthRepository(
          _buildSession(modules: _offlineModules(includeCompany: true)),
        ),
      );
      await controller.signIn(usernameOrEmail: 'demo', password: '1234');
      await tester.pumpWidget(
        MaterialApp(
          home: HomeShellPage(
            sessionController: controller,
            moduleRegistry: _FakeShellModuleRegistry(),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(
        find.byKey(const ValueKey<String>('home-offline-work-action')),
      );
      await tester.pumpAndSettle();
      expect(find.text('Offline Sayim'), findsOneWidget);
      expect(find.text('Offline Firma Mal Kabul'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('terminal back navigates menu history before leaving the shell', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1200, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final session = _buildSession();
    final sessionController = AppSessionController(
      authRepository: _FakeAuthRepository(session),
    );
    await sessionController.signIn(usernameOrEmail: 'demo', password: '1234');

    await tester.pumpWidget(
      MaterialApp(
        home: HomeShellPage(
          sessionController: sessionController,
          moduleRegistry: _FakeShellModuleRegistry(),
        ),
      ),
    );
    await tester.pump();

    await tester.tap(find.text('Birinci Menu').first);
    await tester.pump();
    expect(find.text('Content: Birinci Menu'), findsOneWidget);

    await tester.tap(find.byTooltip('Menuyu genislet'));
    await tester.pump();

    await tester.tap(find.text('Ikinci Menu').first);
    await tester.pump();
    expect(find.text('Content: Ikinci Menu'), findsOneWidget);

    final dynamic widgetsAppState = tester.state(find.byType(WidgetsApp));

    // ignore: avoid_dynamic_calls
    expect(await widgetsAppState.didPopRoute(), isTrue);
    await tester.pump();
    expect(find.text('Content: Birinci Menu'), findsOneWidget);

    // ignore: avoid_dynamic_calls
    expect(await widgetsAppState.didPopRoute(), isTrue);
    await tester.pump();
    expect(find.text('Tum Menuler'), findsOneWidget);
    expect(find.text('Content: Birinci Menu'), findsNothing);
  });

  testWidgets('shows home while warehouse verification guards offline sync', (
    tester,
  ) async {
    final session = _buildSession();
    final warehouseContextCompleter = Completer<WarehouseContext>();
    final repository = _FakeAuthRepository(
      session,
      warehouseContextCompleter: warehouseContextCompleter,
    );
    final sessionController = AppSessionController(authRepository: repository);
    final registry = _FakeShellModuleRegistry();
    await sessionController.signIn(usernameOrEmail: 'demo', password: '1234');

    await tester.pumpWidget(
      MaterialApp(
        home: HomeShellPage(
          sessionController: sessionController,
          moduleRegistry: registry,
        ),
      ),
    );
    await tester.pump();

    expect(find.text('Tum Menuler'), findsOneWidget);
    expect(find.byType(LinearProgressIndicator), findsOneWidget);
    expect(registry.syncCallCount, 0);

    warehouseContextCompleter.complete(_verifiedWarehouseContext());
    await tester.pumpAndSettle();

    expect(find.byType(LinearProgressIndicator), findsNothing);
    expect(registry.syncCallCount, 1);
  });

  testWidgets(
    'later warehouse verification failure blocks menu and shows warning',
    (tester) async {
      final session = _buildSession();
      final repository = _FakeAuthRepository(session);
      final sessionController = AppSessionController(
        authRepository: repository,
      );
      final registry = _FakeShellModuleRegistry();
      await sessionController.signIn(usernameOrEmail: 'demo', password: '1234');

      await tester.pumpWidget(
        MaterialApp(
          home: HomeShellPage(
            sessionController: sessionController,
            moduleRegistry: registry,
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(registry.syncCallCount, 1);

      repository.warehouseContextError = const ApiException(
        statusCode: 0,
        title: 'Baglanti Hatasi',
      );
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pumpAndSettle();

      expect(find.textContaining('Depo bilgisi dogrulanamadi'), findsOneWidget);

      await tester.tap(find.text('Birinci Menu').first);
      await tester.pumpAndSettle();

      expect(find.text('Content: Birinci Menu'), findsNothing);
      expect(registry.syncCallCount, 1);
    },
  );

  testWidgets(
    'offline capable menu opens when warehouse verification is unavailable',
    (tester) async {
      final session = _buildSession();
      final repository = _FakeAuthRepository(session);
      final sessionController = AppSessionController(
        authRepository: repository,
      );
      final registry = _FakeShellModuleRegistry();
      await sessionController.signIn(usernameOrEmail: 'demo', password: '1234');

      await tester.pumpWidget(
        MaterialApp(
          home: HomeShellPage(
            sessionController: sessionController,
            moduleRegistry: registry,
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(registry.syncCallCount, 1);

      repository.warehouseContextError = const ApiException(
        statusCode: 0,
        title: 'Baglanti Hatasi',
      );
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pumpAndSettle();

      await tester.tap(find.text('Offline Menu').first);
      await tester.pumpAndSettle();

      expect(find.text('Content: Offline Menu'), findsOneWidget);
      expect(find.textContaining('Depo bilgisi dogrulanamadi'), findsOneWidget);
      expect(registry.syncCallCount, 1);
    },
  );

  testWidgets('home cloud opens the related offline inventory queue', (
    tester,
  ) async {
    final session = _buildSession();
    final sessionController = AppSessionController(
      authRepository: _FakeAuthRepository(session),
    );
    final registry = _FakeShellModuleRegistry(
      inventoryDrafts: <OfflineInventoryCountDraft>[
        OfflineInventoryCountDraft(
          id: 'count-1',
          userId: 'user-1',
          warehouseNo: '110',
          name: 'Sayim 1',
          documentDate: DateTime(2026, 12, 17),
          createdAt: DateTime(2026, 12, 17),
          status: OfflineRecordStatus.pending,
          lastSyncAttemptAt: null,
          lastError: null,
          lines: const <OfflineInventoryCountLine>[],
        ),
      ],
    );
    await sessionController.signIn(usernameOrEmail: 'demo', password: '1234');

    await tester.pumpWidget(
      MaterialApp(
        home: HomeShellPage(
          sessionController: sessionController,
          moduleRegistry: registry,
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(
      find.byKey(const ValueKey<String>('home-offline-queue-action')),
      findsOneWidget,
    );

    await tester.tap(
      find.byKey(const ValueKey<String>('home-offline-queue-action')),
    );
    await tester.pumpAndSettle();

    expect(find.byType(OfflineInventoryCountsPage), findsOneWidget);
    expect(
      tester
          .widget<OfflineInventoryCountsPage>(
            find.byType(OfflineInventoryCountsPage),
          )
          .draftRepository,
      same(registry.createDraftRepository),
    );
  });

  testWidgets('home catalog row starts catalog refresh action', (tester) async {
    var refreshCount = 0;
    final user = _buildSession().user;

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: HomeDashboard(
            user: user,
            menus: const <MenuEntry>[],
            onSelectMenu: (_) {},
            onRefreshCatalogs: () => refreshCount += 1,
          ),
        ),
      ),
    );

    await tester.tap(
      find.byKey(const ValueKey<String>('home-catalog-refresh-action')),
    );
    await tester.pump();

    expect(refreshCount, 1);
  });

  testWidgets('home catalog action refreshes all offline catalogs', (
    tester,
  ) async {
    final session = _buildSession();
    final sessionController = AppSessionController(
      authRepository: _FakeAuthRepository(session),
    );
    final registry = _FakeShellModuleRegistry();
    await sessionController.signIn(usernameOrEmail: 'demo', password: '1234');

    await tester.pumpWidget(
      MaterialApp(
        home: HomeShellPage(
          sessionController: sessionController,
          moduleRegistry: registry,
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(
      find.byKey(const ValueKey<String>('home-catalog-refresh-action')),
    );
    await tester.pumpAndSettle();

    expect(registry.productCatalogSyncCount, 1);
    expect(registry.customerCatalogSyncCount, 1);
    expect(registry.warehouseCatalogSyncCount, 1);
    expect(find.text('Offline kataloglar guncellendi.'), findsOneWidget);
  });
}

class _FakeShellModuleRegistry implements ShellModuleRegistry {
  _FakeShellModuleRegistry({
    List<OfflineInventoryCountDraft> inventoryDrafts =
        const <OfflineInventoryCountDraft>[],
  }) : _offlineInventoryRepository = _FakeOfflineInventoryCountsRepository(
         inventoryDrafts,
       );

  final _NoopOfflineSyncService _offlineSyncService = _NoopOfflineSyncService();
  @override
  final CreateDraftRepository createDraftRepository =
      LocalCreateDraftRepository(database: MemoryLocalDatabase());
  final _FakeOfflineInventoryCountsRepository _offlineInventoryRepository;
  final _EmptyOfflineCompanyAcceptancesRepository _offlineCompanyRepository =
      _EmptyOfflineCompanyAcceptancesRepository();
  final _NoopInventoryCountsRepository _inventoryRepository =
      _NoopInventoryCountsRepository();
  final _EmptyMobileProductCatalogRepository _productCatalogRepository =
      _EmptyMobileProductCatalogRepository();
  final _EmptyMobileCustomerCatalogRepository _customerCatalogRepository =
      _EmptyMobileCustomerCatalogRepository();
  final _EmptyMobileWarehouseCatalogRepository _warehouseCatalogRepository =
      _EmptyMobileWarehouseCatalogRepository();
  final _CountingProductCatalogSyncService _productCatalogSyncService =
      _CountingProductCatalogSyncService();
  final _CountingCustomerCatalogSyncService _customerCatalogSyncService =
      _CountingCustomerCatalogSyncService();
  final _CountingWarehouseCatalogSyncService _warehouseCatalogSyncService =
      _CountingWarehouseCatalogSyncService();

  int get syncCallCount => _offlineSyncService.syncCallCount;
  int get productCatalogSyncCount => _productCatalogSyncService.callCount;
  int get customerCatalogSyncCount => _customerCatalogSyncService.callCount;
  int get warehouseCatalogSyncCount => _warehouseCatalogSyncService.callCount;

  @override
  OfflineSyncService get offlineSyncService => _offlineSyncService;

  @override
  OfflineInventoryCountsRepository get offlineInventoryCountsRepository =>
      _offlineInventoryRepository;

  @override
  OfflineCompanyAcceptancesRepository get offlineCompanyAcceptancesRepository =>
      _offlineCompanyRepository;

  @override
  InventoryCountsRepository get inventoryCountsRepository =>
      _inventoryRepository;

  @override
  MobileProductCatalogLocalRepository get mobileProductCatalogLocalRepository =>
      _productCatalogRepository;

  @override
  MobileCustomerCatalogLocalRepository
  get mobileCustomerCatalogLocalRepository => _customerCatalogRepository;

  @override
  MobileWarehouseCatalogLocalRepository
  get mobileWarehouseCatalogLocalRepository => _warehouseCatalogRepository;

  @override
  MobileProductCatalogSyncService get mobileProductCatalogSyncService =>
      _productCatalogSyncService;

  @override
  MobileCustomerCatalogSyncService get mobileCustomerCatalogSyncService =>
      _customerCatalogSyncService;

  @override
  MobileWarehouseCatalogSyncService get mobileWarehouseCatalogSyncService =>
      _warehouseCatalogSyncService;

  @override
  bool canOpenWithoutVerifiedWarehouseContext(MenuEntry menu) {
    return menu.menuCode == 'offline-menu';
  }

  @override
  Widget buildPage({
    required MenuEntry selectedMenu,
    required CurrentUser user,
    required String accessToken,
  }) {
    return Center(child: Text('Content: ${selectedMenu.displayMenuName}'));
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakeOfflineInventoryCountsRepository
    implements OfflineInventoryCountsRepository {
  _FakeOfflineInventoryCountsRepository(this.drafts);

  final List<OfflineInventoryCountDraft> drafts;

  @override
  Future<List<OfflineInventoryCountDraft>> fetchDrafts({
    required String userId,
    required String warehouseNo,
  }) async => drafts;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _EmptyOfflineCompanyAcceptancesRepository
    implements OfflineCompanyAcceptancesRepository {
  @override
  Future<List<OfflineCompanyAcceptanceDraft>> fetchDrafts({
    required String userId,
    required String warehouseNo,
  }) async => const <OfflineCompanyAcceptanceDraft>[];

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _NoopInventoryCountsRepository implements InventoryCountsRepository {
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _EmptyMobileProductCatalogRepository
    implements MobileProductCatalogLocalRepository {
  @override
  Future<MobileProductCatalogMetadata?> fetchMetadata({
    required String warehouseNo,
  }) async => null;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _EmptyMobileCustomerCatalogRepository
    implements MobileCustomerCatalogLocalRepository {
  @override
  Future<MobileCustomerCatalogMetadata?> fetchMetadata() async => null;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _EmptyMobileWarehouseCatalogRepository
    implements MobileWarehouseCatalogLocalRepository {
  @override
  Future<MobileWarehouseCatalogMetadata?> fetchMetadata() async => null;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _CountingProductCatalogSyncService
    implements MobileProductCatalogSyncService {
  int callCount = 0;

  @override
  Future<MobileProductCatalogSyncResult> syncCatalog({
    required String accessToken,
    required String warehouseNo,
    int pageSize = 5000,
    bool forceFull = false,
  }) async {
    callCount += 1;
    return MobileProductCatalogSyncResult(
      metadata: MobileProductCatalogMetadata(
        warehouseNo: int.parse(warehouseNo),
        syncToken: 'product-token',
        generatedAt: DateTime(2026, 12, 17),
        lastCompletedAt: DateTime(2026, 12, 17),
        itemCount: 10,
      ),
      pagesFetched: 1,
      upsertedCount: 10,
      deletedCount: 0,
      wasFullSync: true,
    );
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _CountingCustomerCatalogSyncService
    implements MobileCustomerCatalogSyncService {
  int callCount = 0;

  @override
  Future<MobileCustomerCatalogSyncResult> syncCatalog({
    required String accessToken,
    int pageSize = 5000,
    bool forceFull = false,
  }) async {
    callCount += 1;
    return MobileCustomerCatalogSyncResult(
      metadata: MobileCustomerCatalogMetadata(
        syncToken: 'customer-token',
        generatedAt: DateTime(2026, 12, 17),
        lastCompletedAt: DateTime(2026, 12, 17),
        itemCount: 5,
      ),
      pagesFetched: 1,
      upsertedCount: 5,
      deletedCount: 0,
      wasFullSync: true,
    );
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _CountingWarehouseCatalogSyncService
    implements MobileWarehouseCatalogSyncService {
  int callCount = 0;

  @override
  Future<MobileWarehouseCatalogSyncResult> syncCatalog({
    required String accessToken,
    int pageSize = 5000,
    bool forceFull = false,
  }) async {
    callCount += 1;
    return MobileWarehouseCatalogSyncResult(
      metadata: MobileWarehouseCatalogMetadata(
        syncToken: 'warehouse-token',
        generatedAt: DateTime(2026, 12, 17),
        lastCompletedAt: DateTime(2026, 12, 17),
        itemCount: 3,
      ),
      pagesFetched: 1,
      upsertedCount: 3,
      deletedCount: 0,
      wasFullSync: true,
    );
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _NoopOfflineSyncService implements OfflineSyncService {
  int syncCallCount = 0;

  @override
  Future<void> syncPending({
    required String accessToken,
    required String userId,
    required String warehouseNo,
  }) async {
    syncCallCount += 1;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakeAuthRepository extends AuthRepository {
  _FakeAuthRepository(this._session, {this.warehouseContextCompleter})
    : super(
        apiClient: ApiClient(
          baseUrl: 'http://localhost:5228',
          httpClient: MockClient((_) async => http.Response('{}', 200)),
        ),
        tokenStorage: TokenStorage(),
      );

  final AuthSession _session;
  final Completer<WarehouseContext>? warehouseContextCompleter;
  ApiException? warehouseContextError;

  @override
  Future<AuthSession> signIn({
    required String usernameOrEmail,
    required String password,
  }) async {
    return _session;
  }

  @override
  Future<WarehouseContext> fetchWarehouseContext({String? accessToken}) {
    if (warehouseContextError case final error?) {
      return Future<WarehouseContext>.error(error);
    }
    return warehouseContextCompleter?.future ??
        Future<WarehouseContext>.value(_verifiedWarehouseContext());
  }
}

List<PermissionModule> _offlineModules({
  bool canCreate = true,
  bool includeCompany = false,
}) {
  List<PermissionAction> actions(String prefix) => [
    PermissionAction(
      code: 'page',
      name: 'Ekran',
      permissionCode: '$prefix.page',
    ),
    if (canCreate)
      PermissionAction(
        code: 'create',
        name: 'Yeni',
        permissionCode: '$prefix.create',
      ),
  ];
  return [
    PermissionModule(
      code: 'stok-islemleri',
      name: 'StokIslemleri',
      menus: [
        PermissionMenu(
          code: 'sayim-sonuclari',
          name: 'SayimSonuclari',
          actions: actions('stok-islemleri.sayim-sonuclari'),
        ),
      ],
    ),
    if (includeCompany)
      PermissionModule(
        code: 'mal-kabul-islemleri',
        name: 'MalKabulIslemleri',
        menus: [
          PermissionMenu(
            code: 'firma-mal-kabulleri',
            name: 'FirmaMalKabulleri',
            actions: actions('mal-kabul-islemleri.firma-mal-kabulleri'),
          ),
        ],
      ),
  ];
}

AuthSession _buildSession({List<PermissionModule>? modules}) {
  const action = PermissionAction(
    code: 'page',
    name: 'Ekran',
    permissionCode: 'test-modulu.birinci-menu.page',
  );
  const module = PermissionModule(
    code: 'test-modulu',
    name: 'TestModulu',
    menus: <PermissionMenu>[
      PermissionMenu(
        code: 'birinci-menu',
        name: 'BirinciMenu',
        actions: <PermissionAction>[action],
      ),
      PermissionMenu(
        code: 'ikinci-menu',
        name: 'IkinciMenu',
        actions: <PermissionAction>[action],
      ),
      PermissionMenu(
        code: 'offline-menu',
        name: 'OfflineMenu',
        actions: <PermissionAction>[action],
      ),
    ],
  );

  return AuthSession(
    accessToken: 'token',
    refreshToken: 'refresh',
    expiresAtUtc: DateTime.utc(2026, 5, 22, 12),
    user: CurrentUser(
      id: 'user-1',
      username: 'demo',
      email: 'demo@example.com',
      firstName: 'Demo',
      lastName: 'User',
      warehouseNo: '110',
      warehouseName: 'KESTEL 1',
      isActive: true,
      roles: const <String>['Operator'],
      permissions: const <String>[
        'test-modulu.birinci-menu.page',
        'test-modulu.ikinci-menu.page',
        'test-modulu.offline-menu.page',
      ],
      modules: modules ?? const <PermissionModule>[module],
    ),
  );
}

WarehouseContext _verifiedWarehouseContext() {
  return const WarehouseContext(
    userId: 'user-1',
    username: 'demo',
    tokenWarehouseNo: '110',
    tokenWarehouseName: 'KESTEL 1',
    currentWarehouseNo: '110',
    currentWarehouseName: 'KESTEL 1',
    isTerminalUser: true,
    requiresRelogin: false,
    reason: '',
  );
}
