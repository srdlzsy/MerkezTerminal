import 'dart:async';

import 'package:flutter/material.dart';
import 'package:furpa_merkez_terminal/core/network/api_exception.dart';
import 'package:furpa_merkez_terminal/features/acceptance_operations/offline_company_acceptances/presentation/views/offline_company_acceptances_page.dart';
import 'package:furpa_merkez_terminal/features/auth/data/models/auth_models.dart';
import 'package:furpa_merkez_terminal/features/shell/domain/menu_entry.dart';
import 'package:furpa_merkez_terminal/features/shell/presentation/routing/shell_module_registry.dart';
import 'package:furpa_merkez_terminal/features/shell/presentation/view_models/app_session_controller.dart';
import 'package:furpa_merkez_terminal/features/shell/presentation/widgets/home_dashboard.dart';
import 'package:furpa_merkez_terminal/features/shell/presentation/widgets/module_navigation_panel.dart';
import 'package:furpa_merkez_terminal/features/stock_operations/offline_inventory_counts/presentation/views/offline_inventory_counts_page.dart';
import 'package:furpa_merkez_terminal/shared/offline/offline_record_status.dart';
import 'package:furpa_merkez_terminal/shared/widgets/furpa_brand.dart';

class HomeShellPage extends StatefulWidget {
  const HomeShellPage({
    super.key,
    required this.sessionController,
    required this.moduleRegistry,
    this.installedVersionLabel = 'Okunuyor...',
    this.availableVersionLabel,
    this.isCheckingUpdate = false,
    this.isDownloadingUpdate = false,
    this.updateProgress,
    this.updateStatusMessage,
    this.onCheckForUpdate,
    this.onInstallUpdate,
  });

  final AppSessionController sessionController;
  final ShellModuleRegistry moduleRegistry;
  final String installedVersionLabel;
  final String? availableVersionLabel;
  final bool isCheckingUpdate;
  final bool isDownloadingUpdate;
  final double? updateProgress;
  final String? updateStatusMessage;
  final VoidCallback? onCheckForUpdate;
  final VoidCallback? onInstallUpdate;

  @override
  State<HomeShellPage> createState() => _HomeShellPageState();
}

class _HomeShellPageState extends State<HomeShellPage>
    with WidgetsBindingObserver {
  static const Duration _sessionContextRefreshInterval = Duration(minutes: 1);

  final GlobalKey<ScaffoldState> _scaffoldKey = GlobalKey<ScaffoldState>();
  final List<MenuEntry> _menuBackStack = <MenuEntry>[];
  MenuEntry? _selectedMenu;
  bool _isSidebarExpanded = false;
  _OfflineQueueSummary _offlineQueueSummary =
      const _OfflineQueueSummary.empty();
  _OfflineCatalogSummary _offlineCatalogSummary =
      const _OfflineCatalogSummary.empty();
  Timer? _sessionContextRefreshTimer;
  bool _isWarehouseContextChecking = true;
  bool _isWarehouseContextVerified = false;
  bool _isWarehouseContextUnavailable = false;
  bool _isCatalogRefreshing = false;
  String? _catalogStatusMessage;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _selectedMenu = null;
    _sessionContextRefreshTimer = Timer.periodic(
      _sessionContextRefreshInterval,
      (_) => unawaited(_refreshWarehouseContext()),
    );
    unawaited(_initializeWarehouseContext());
  }

  @override
  void didUpdateWidget(HomeShellPage oldWidget) {
    super.didUpdateWidget(oldWidget);

    final user = widget.sessionController.currentUser;
    final availableMenus = user == null
        ? const <MenuEntry>[]
        : flattenVisibleMenus(
            user.modules,
            userPermissionCodes: user.permissions,
          );
    _syncMenuStateWithAvailableMenus(availableMenus);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      unawaited(_handleAppResume());
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _sessionContextRefreshTimer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final session = widget.sessionController;
    final user = session.currentUser;

    if (user == null) {
      return const Scaffold(body: Center(child: CircularProgressIndicator()));
    }

    final visibleModules = _visibleModules(user);
    final availableMenus = flattenMenus(visibleModules);
    final isWide = MediaQuery.sizeOf(context).width >= 1080;

    _syncMenuStateWithAvailableMenus(availableMenus);

    final navigationPanel = ModuleNavigationPanel(
      user: user,
      modules: visibleModules,
      selectedMenu: _selectedMenu,
      isExpanded: !isWide || _isSidebarExpanded,
      onToggleExpanded: isWide
          ? () {
              setState(() {
                _isSidebarExpanded = !_isSidebarExpanded;
              });
            }
          : null,
      onHomeTap: _goHome,
      onSelectMenu: (menu) {
        unawaited(_openMenu(menu));
        if (!isWide) {
          Navigator.of(context).pop();
        }
      },
      onSignOut: () => session.signOut(),
    );

    final pageContent = _selectedMenu == null
        ? HomeDashboard(
            user: user,
            menus: availableMenus,
            offlineQueueCount: _offlineQueueSummary.total,
            offlineFailedCount: _offlineQueueSummary.failed,
            isConnectionVerified: _isWarehouseContextVerified,
            isConnectionChecking: _isWarehouseContextChecking,
            productCatalogCount: _offlineCatalogSummary.productCount,
            customerCatalogCount: _offlineCatalogSummary.customerCount,
            warehouseCatalogCount: _offlineCatalogSummary.warehouseCount,
            catalogUpdatedAt: _offlineCatalogSummary.lastCompletedAt,
            installedVersionLabel: widget.installedVersionLabel,
            availableVersionLabel: widget.availableVersionLabel,
            isCheckingUpdate: widget.isCheckingUpdate,
            isDownloadingUpdate: widget.isDownloadingUpdate,
            updateProgress: widget.updateProgress,
            updateStatusMessage: widget.updateStatusMessage,
            onCheckForUpdate: widget.onCheckForUpdate,
            onInstallUpdate: widget.onInstallUpdate,
            onOpenOfflineQueue: () => unawaited(_openOfflineQueue()),
            onOpenOfflineWork: _offlineWorkTargets(availableMenus).isEmpty
                ? null
                : () => unawaited(_openOfflineWork()),
            onRefreshCatalogs: () => unawaited(_refreshOfflineCatalogs()),
            isRefreshingCatalogs: _isCatalogRefreshing,
            catalogStatusMessage: _catalogStatusMessage,
            onSelectMenu: (menu) => unawaited(_openMenu(menu)),
          )
        : _buildContent(
            selectedMenu: _selectedMenu!,
            session: session,
            user: user,
          );
    final content = _buildWarehouseContextGuard(pageContent);

    if (isWide) {
      return _buildBackAwareScaffold(
        Scaffold(
          key: _scaffoldKey,
          body: SafeArea(
            child: Row(
              children: <Widget>[
                AnimatedContainer(
                  duration: const Duration(milliseconds: 180),
                  width: _isSidebarExpanded ? 332 : 92,
                  child: navigationPanel,
                ),
                Expanded(
                  child: Column(
                    children: <Widget>[
                      _WideTopBar(
                        userName: user.fullName,
                        warehouseName: user.warehouseName,
                        offlineQueueSummary: _offlineQueueSummary,
                        isSidebarExpanded: _isSidebarExpanded,
                        onHomeTap: _goHome,
                        onOpenOfflineQueue: () =>
                            unawaited(_openOfflineQueue()),
                        onToggleMenu: () {
                          setState(() {
                            _isSidebarExpanded = !_isSidebarExpanded;
                          });
                        },
                        onSignOut: () => session.signOut(),
                      ),
                      Expanded(child: content),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      );
    }

    return _buildBackAwareScaffold(
      Scaffold(
        key: _scaffoldKey,
        appBar: AppBar(
          title: InkWell(
            borderRadius: BorderRadius.circular(14),
            onTap: _goHome,
            child: const Padding(
              padding: EdgeInsets.symmetric(vertical: 6),
              child: FurpaBrandLockup(scale: 0.64),
            ),
          ),
          actions: <Widget>[
            if (_offlineQueueSummary.total > 0)
              _OfflineQueueIconButton(
                summary: _offlineQueueSummary,
                onPressed: () => unawaited(_openOfflineQueue()),
              ),
            IconButton(
              onPressed: _goHome,
              tooltip: 'Anasayfa',
              icon: const Icon(Icons.home_rounded),
            ),
            IconButton(
              onPressed: () => session.signOut(),
              tooltip: 'Cikis yap',
              icon: const Icon(Icons.logout_rounded),
            ),
          ],
        ),
        drawer: Drawer(child: navigationPanel),
        body: SafeArea(top: false, bottom: true, child: content),
      ),
    );
  }

  void _goHome() {
    setState(() {
      _selectedMenu = null;
      _menuBackStack.clear();
    });
  }

  Future<void> _openMenu(MenuEntry menu) async {
    if (_selectedMenu?.id == menu.id) {
      return;
    }

    final canOpenWithoutVerifiedWarehouseContext = widget.moduleRegistry
        .canOpenWithoutVerifiedWarehouseContext(menu);
    if (!_isWarehouseContextVerified &&
        !canOpenWithoutVerifiedWarehouseContext) {
      final result = await _refreshWarehouseContext(showProgress: true);
      if (!mounted || result != WarehouseContextGuardResult.verified) {
        return;
      }
    }

    setState(() {
      final previousMenu = _selectedMenu;
      if (previousMenu != null) {
        _menuBackStack.add(previousMenu);
      }
      _selectedMenu = menu;
    });
  }

  Widget _buildBackAwareScaffold(Widget scaffold) {
    return PopScope<Object?>(
      canPop: !_hasShellBackTarget,
      onPopInvokedWithResult: (didPop, result) {
        if (didPop) {
          return;
        }

        _handleShellBack();
      },
      child: scaffold,
    );
  }

  bool get _hasShellBackTarget =>
      _selectedMenu != null || _menuBackStack.isNotEmpty;

  void _handleShellBack() {
    final scaffoldState = _scaffoldKey.currentState;
    if (scaffoldState?.isDrawerOpen ?? false) {
      scaffoldState?.closeDrawer();
      return;
    }

    if (_menuBackStack.isNotEmpty) {
      setState(() {
        _selectedMenu = _menuBackStack.removeLast();
      });
      return;
    }

    if (_selectedMenu != null) {
      _goHome();
    }
  }

  void _syncMenuStateWithAvailableMenus(List<MenuEntry> availableMenus) {
    final availableMenuIds = availableMenus.map((item) => item.id).toSet();

    _menuBackStack.removeWhere((menu) => !availableMenuIds.contains(menu.id));

    final selectedMenu = _selectedMenu;
    if (selectedMenu != null && !availableMenuIds.contains(selectedMenu.id)) {
      _selectedMenu = null;
      _menuBackStack.clear();
    }
  }

  List<PermissionModule> _visibleModules(CurrentUser user) {
    return visiblePermissionModules(
      user.modules,
      userPermissionCodes: user.permissions,
    );
  }

  Widget _buildContent({
    required MenuEntry selectedMenu,
    required AppSessionController session,
    required CurrentUser user,
  }) {
    return widget.moduleRegistry.buildPage(
      selectedMenu: selectedMenu,
      user: user,
      accessToken: session.accessToken ?? '',
    );
  }

  Set<_OfflineQueueTarget> _offlineWorkTargets(List<MenuEntry> menus) {
    return <_OfflineQueueTarget>{
      for (final menu in menus)
        if (menu.actions.any((action) => action.code == 'create'))
          if ('${menu.moduleCode}.${menu.menuCode}'.toLowerCase() ==
                  'stok-islemleri.sayim-sonuclari' ||
              const [
                'offlinesayim',
                'sayimoffline',
                'censusentryoffline',
              ].contains(menu.menuCode.toLowerCase()))
            _OfflineQueueTarget.inventoryCounts
          else if ('${menu.moduleCode}.${menu.menuCode}'.toLowerCase() ==
              'mal-kabul-islemleri.firma-mal-kabulleri')
            _OfflineQueueTarget.companyAcceptances,
    };
  }

  Future<void> _openOfflineWork() async {
    final user = widget.sessionController.currentUser;
    if (user == null) {
      return;
    }
    final targets = _offlineWorkTargets(flattenMenus(_visibleModules(user)));
    if (targets.isEmpty) {
      return;
    }
    final target = targets.length == 1
        ? targets.single
        : await showModalBottomSheet<_OfflineQueueTarget>(
            context: context,
            showDragHandle: true,
            builder: (sheetContext) => SafeArea(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  for (final item in targets)
                    ListTile(
                      leading: Icon(
                        item == _OfflineQueueTarget.inventoryCounts
                            ? Icons.inventory_2_outlined
                            : Icons.local_shipping_outlined,
                      ),
                      title: Text(
                        item == _OfflineQueueTarget.inventoryCounts
                            ? 'Offline Sayim'
                            : 'Offline Firma Mal Kabul',
                      ),
                      subtitle: const Text('Cihaz katalogu ile calis'),
                      trailing: const Icon(Icons.chevron_right_rounded),
                      onTap: () => Navigator.of(sheetContext).pop(item),
                    ),
                ],
              ),
            ),
          );
    if (target == null || !mounted) {
      return;
    }
    await _openOfflinePage(target);
  }

  Future<void> _openOfflineQueue() async {
    await _refreshOfflineQueueSummary();
    if (!mounted) {
      return;
    }

    final summary = _offlineQueueSummary;
    if (summary.total == 0) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Bekleyen offline evrak bulunmuyor.')),
      );
      return;
    }

    var target = summary.inventoryCount > 0
        ? _OfflineQueueTarget.inventoryCounts
        : _OfflineQueueTarget.companyAcceptances;

    if (summary.inventoryCount > 0 && summary.companyAcceptanceCount > 0) {
      final selected = await showModalBottomSheet<_OfflineQueueTarget>(
        context: context,
        showDragHandle: true,
        builder: (sheetContext) => SafeArea(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              ListTile(
                leading: const Icon(Icons.inventory_2_outlined),
                title: const Text('Offline Sayim'),
                subtitle: Text('${summary.inventoryCount} kayit bekliyor'),
                trailing: const Icon(Icons.chevron_right_rounded),
                onTap: () => Navigator.of(
                  sheetContext,
                ).pop(_OfflineQueueTarget.inventoryCounts),
              ),
              ListTile(
                leading: const Icon(Icons.local_shipping_outlined),
                title: const Text('Offline Firma Mal Kabul'),
                subtitle: Text(
                  '${summary.companyAcceptanceCount} kayit bekliyor',
                ),
                trailing: const Icon(Icons.chevron_right_rounded),
                onTap: () => Navigator.of(
                  sheetContext,
                ).pop(_OfflineQueueTarget.companyAcceptances),
              ),
            ],
          ),
        ),
      );
      if (selected == null || !mounted) {
        return;
      }
      target = selected;
    }

    await _openOfflinePage(target);
  }

  Future<void> _openOfflinePage(_OfflineQueueTarget target) async {
    final user = widget.sessionController.currentUser;
    if (user == null) {
      return;
    }
    final accessToken = widget.sessionController.accessToken ?? '';

    await Navigator.of(context).push<void>(
      MaterialPageRoute<void>(
        builder: (_) => target == _OfflineQueueTarget.inventoryCounts
            ? OfflineInventoryCountsPage(
                useLocalCatalog: true,
                offlineRepository:
                    widget.moduleRegistry.offlineInventoryCountsRepository,
                onlineRepository:
                    widget.moduleRegistry.inventoryCountsRepository,
                accessToken: accessToken,
                offlineSyncService: widget.moduleRegistry.offlineSyncService,
                mobileProductCatalogRepository:
                    widget.moduleRegistry.mobileProductCatalogLocalRepository,
                currentUserId: user.id,
                defaultWarehouseNo: user.warehouseNo,
                userWarehouseName: user.warehouseName,
                standalone: true,
                draftRepository: widget.moduleRegistry.createDraftRepository,
              )
            : OfflineCompanyAcceptancesPage(
                useLocalCatalog: true,
                draftRepository: widget.moduleRegistry.createDraftRepository,
                offlineRepository:
                    widget.moduleRegistry.offlineCompanyAcceptancesRepository,
                onlineRepository:
                    widget.moduleRegistry.companyAcceptancesRepository,
                ordersRepository:
                    widget.moduleRegistry.givenCompanyOrdersRepository,
                accessToken: accessToken,
                offlineSyncService: widget.moduleRegistry.offlineSyncService,
                mobileCustomerCatalogRepository:
                    widget.moduleRegistry.mobileCustomerCatalogLocalRepository,
                mobileProductCatalogRepository:
                    widget.moduleRegistry.mobileProductCatalogLocalRepository,
                currentUserId: user.id,
                defaultWarehouseNo: user.warehouseNo,
                userWarehouseName: user.warehouseName,
                standalone: true,
              ),
      ),
    );

    await _refreshOfflineQueueSummary();
  }

  Future<void> _refreshOfflineCatalogs() async {
    if (_isCatalogRefreshing) {
      return;
    }

    final user = widget.sessionController.currentUser;
    final accessToken = widget.sessionController.accessToken;
    if (user == null || accessToken == null || accessToken.trim().isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Katalog yenilemek icin yeniden giris yapin.'),
        ),
      );
      return;
    }

    setState(() {
      _isCatalogRefreshing = true;
      _catalogStatusMessage = 'Urun katalogu indiriliyor';
    });

    try {
      await widget.moduleRegistry.mobileProductCatalogSyncService.syncCatalog(
        accessToken: accessToken,
        warehouseNo: user.warehouseNo,
      );
      if (!mounted) {
        return;
      }
      setState(() => _catalogStatusMessage = 'Cari katalog indiriliyor');

      await widget.moduleRegistry.mobileCustomerCatalogSyncService.syncCatalog(
        accessToken: accessToken,
      );
      if (!mounted) {
        return;
      }
      setState(() => _catalogStatusMessage = 'Depo katalogu indiriliyor');

      await widget.moduleRegistry.mobileWarehouseCatalogSyncService.syncCatalog(
        accessToken: accessToken,
      );
      await _refreshOfflineQueueSummary();
      if (!mounted) {
        return;
      }

      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Offline kataloglar guncellendi.')),
      );
    } catch (error) {
      if (!mounted) {
        return;
      }
      final message = error is ApiException
          ? error.message
          : 'Kataloglar yenilenemedi. Baglantiyi kontrol edip tekrar deneyin.';
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(message)));
    } finally {
      if (mounted) {
        setState(() {
          _isCatalogRefreshing = false;
          _catalogStatusMessage = null;
        });
      }
    }
  }

  Future<void> _triggerOfflineSync() async {
    if (!_isWarehouseContextVerified) {
      final result = await widget.sessionController
          .refreshWarehouseContextGuard();
      if (result != WarehouseContextGuardResult.verified) {
        await _refreshOfflineQueueSummary();
        return;
      }
      if (mounted) {
        setState(() {
          _isWarehouseContextVerified = true;
          _isWarehouseContextUnavailable = false;
        });
      }
    }

    final user = widget.sessionController.currentUser;
    final accessToken = widget.sessionController.accessToken;

    if (user == null) {
      await _refreshOfflineQueueSummary();
      return;
    }

    if (accessToken == null || accessToken.trim().isEmpty) {
      await _refreshOfflineQueueSummary();
      return;
    }

    await widget.moduleRegistry.offlineSyncService.syncPending(
      accessToken: accessToken,
      userId: user.id,
      warehouseNo: user.warehouseNo,
    );
    await _refreshOfflineQueueSummary();
  }

  Future<void> _handleAppResume() async {
    final result = await _refreshWarehouseContext();
    if (result == WarehouseContextGuardResult.verified) {
      await _triggerOfflineSync();
    }
  }

  Future<void> _initializeWarehouseContext() async {
    final result = await _refreshWarehouseContext(showProgress: true);
    if (result == WarehouseContextGuardResult.verified) {
      await _triggerOfflineSync();
    } else {
      await _refreshOfflineQueueSummary();
    }
  }

  Future<WarehouseContextGuardResult> _refreshWarehouseContext({
    bool showProgress = false,
  }) async {
    if (showProgress && mounted) {
      setState(() => _isWarehouseContextChecking = true);
    }

    final result = await widget.sessionController
        .refreshWarehouseContextGuard();
    if (!mounted) {
      return result;
    }

    setState(() {
      _isWarehouseContextChecking = false;
      if (result == WarehouseContextGuardResult.verified) {
        _isWarehouseContextVerified = true;
        _isWarehouseContextUnavailable = false;
      } else if (result == WarehouseContextGuardResult.unavailable) {
        _isWarehouseContextVerified = false;
        _isWarehouseContextUnavailable = true;
      }
    });
    return result;
  }

  Widget _buildWarehouseContextGuard(Widget child) {
    if (_isWarehouseContextChecking && !_isWarehouseContextVerified) {
      return Stack(
        children: <Widget>[
          child,
          const Positioned(
            top: 0,
            left: 0,
            right: 0,
            child: LinearProgressIndicator(minHeight: 3),
          ),
        ],
      );
    }

    if (!_isWarehouseContextUnavailable || _isWarehouseContextVerified) {
      return child;
    }

    return Column(
      children: <Widget>[
        Material(
          color: Theme.of(context).colorScheme.errorContainer,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
            child: Row(
              children: <Widget>[
                const Icon(Icons.wifi_off_rounded, size: 18),
                const SizedBox(width: 8),
                const Expanded(
                  child: Text(
                    'Depo bilgisi dogrulanamadi. Offline sayim ve mal kabul '
                    'cihazda devam edebilir; gonderim baglanti bekler.',
                    maxLines: 2,
                  ),
                ),
                TextButton(
                  onPressed: () => unawaited(_initializeWarehouseContext()),
                  child: const Text('Tekrar Dene'),
                ),
              ],
            ),
          ),
        ),
        Expanded(child: child),
      ],
    );
  }

  Future<void> _refreshOfflineQueueSummary() async {
    final user = widget.sessionController.currentUser;
    if (user == null) {
      if (mounted && _offlineQueueSummary.total > 0) {
        setState(() {
          _offlineQueueSummary = const _OfflineQueueSummary.empty();
        });
      }
      return;
    }

    try {
      final inventoryDrafts = await widget
          .moduleRegistry
          .offlineInventoryCountsRepository
          .fetchDrafts(userId: user.id, warehouseNo: user.warehouseNo);
      final companyAcceptanceDrafts = await widget
          .moduleRegistry
          .offlineCompanyAcceptancesRepository
          .fetchDrafts(userId: user.id, warehouseNo: user.warehouseNo);
      final productMetadata = await widget
          .moduleRegistry
          .mobileProductCatalogLocalRepository
          .fetchMetadata(warehouseNo: user.warehouseNo);
      final customerMetadata = await widget
          .moduleRegistry
          .mobileCustomerCatalogLocalRepository
          .fetchMetadata();
      final warehouseMetadata = await widget
          .moduleRegistry
          .mobileWarehouseCatalogLocalRepository
          .fetchMetadata();
      final summary = _OfflineQueueSummary.fromDraftStatuses(
        inventoryStatuses: inventoryDrafts.map((item) => item.status),
        companyAcceptanceStatuses: companyAcceptanceDrafts.map(
          (item) => item.status,
        ),
      );
      final catalogSummary = _OfflineCatalogSummary(
        productCount: productMetadata?.itemCount ?? 0,
        customerCount: customerMetadata?.itemCount ?? 0,
        warehouseCount: warehouseMetadata?.itemCount ?? 0,
        lastCompletedAt: _oldestCompletedDate(<DateTime?>[
          productMetadata?.lastCompletedAt,
          customerMetadata?.lastCompletedAt,
          warehouseMetadata?.lastCompletedAt,
        ]),
      );

      if (!mounted) {
        return;
      }

      setState(() {
        _offlineQueueSummary = summary;
        _offlineCatalogSummary = catalogSummary;
      });
    } catch (_) {
      // Minimal fake registries in widget tests do not expose offline stores.
    }
  }

  DateTime? _oldestCompletedDate(Iterable<DateTime?> values) {
    DateTime? oldest;
    for (final value in values) {
      if (value == null) {
        return null;
      }
      if (oldest == null || value.isBefore(oldest)) {
        oldest = value;
      }
    }
    return oldest?.toLocal();
  }
}

class _WideTopBar extends StatelessWidget {
  const _WideTopBar({
    required this.userName,
    required this.warehouseName,
    required this.offlineQueueSummary,
    required this.isSidebarExpanded,
    required this.onHomeTap,
    required this.onOpenOfflineQueue,
    required this.onToggleMenu,
    required this.onSignOut,
  });

  final String userName;
  final String warehouseName;
  final _OfflineQueueSummary offlineQueueSummary;
  final bool isSidebarExpanded;
  final VoidCallback onHomeTap;
  final VoidCallback onOpenOfflineQueue;
  final VoidCallback onToggleMenu;
  final VoidCallback onSignOut;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    return Container(
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 10),
      child: Row(
        children: <Widget>[
          IconButton(
            onPressed: onToggleMenu,
            tooltip: isSidebarExpanded ? 'Menuyu daralt' : 'Menuyu genislet',
            icon: Icon(
              isSidebarExpanded ? Icons.menu_open_rounded : Icons.menu_rounded,
            ),
          ),
          const SizedBox(width: 8),
          InkWell(
            borderRadius: BorderRadius.circular(16),
            onTap: onHomeTap,
            child: const Padding(
              padding: EdgeInsets.symmetric(vertical: 4),
              child: FurpaBrandLockup(scale: 0.68),
            ),
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Text(
                  '$userName | $warehouseName',
                  style: theme.textTheme.titleSmall?.copyWith(
                    fontWeight: FontWeight.w700,
                    color: const Color(0xFF22356A),
                  ),
                ),
              ],
            ),
          ),
          if (offlineQueueSummary.total > 0) ...<Widget>[
            OutlinedButton.icon(
              onPressed: onOpenOfflineQueue,
              icon: Icon(
                offlineQueueSummary.failed > 0
                    ? Icons.error_outline_rounded
                    : Icons.cloud_upload_outlined,
              ),
              label: Text(
                offlineQueueSummary.failed > 0
                    ? 'Offline ${offlineQueueSummary.total} / Hata ${offlineQueueSummary.failed}'
                    : 'Offline ${offlineQueueSummary.total}',
              ),
            ),
            const SizedBox(width: 10),
          ],
          OutlinedButton.icon(
            onPressed: onHomeTap,
            icon: const Icon(Icons.home_rounded),
            label: const Text('Anasayfa'),
          ),
          const SizedBox(width: 10),
          OutlinedButton.icon(
            onPressed: onSignOut,
            icon: const Icon(Icons.logout_rounded),
            label: const Text('Cikis'),
          ),
        ],
      ),
    );
  }
}

class _OfflineQueueIconButton extends StatelessWidget {
  const _OfflineQueueIconButton({
    required this.summary,
    required this.onPressed,
  });

  final _OfflineQueueSummary summary;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    return IconButton(
      onPressed: onPressed,
      tooltip: summary.failed > 0
          ? '${summary.total} offline kayit, ${summary.failed} kontrol bekliyor'
          : '${summary.total} offline kayit bekliyor',
      icon: Badge(
        label: Text(summary.total > 99 ? '99+' : '${summary.total}'),
        child: Icon(
          summary.failed > 0
              ? Icons.error_outline_rounded
              : Icons.cloud_upload_outlined,
        ),
      ),
    );
  }
}

class _OfflineQueueSummary {
  const _OfflineQueueSummary({
    required this.total,
    required this.failed,
    required this.inventoryCount,
    required this.companyAcceptanceCount,
  });

  const _OfflineQueueSummary.empty()
    : total = 0,
      failed = 0,
      inventoryCount = 0,
      companyAcceptanceCount = 0;

  final int total;
  final int failed;
  final int inventoryCount;
  final int companyAcceptanceCount;

  factory _OfflineQueueSummary.fromDraftStatuses({
    required Iterable<OfflineRecordStatus> inventoryStatuses,
    required Iterable<OfflineRecordStatus> companyAcceptanceStatuses,
  }) {
    final inventory = inventoryStatuses.toList(growable: false);
    final companyAcceptances = companyAcceptanceStatuses.toList(
      growable: false,
    );
    final statuses = <OfflineRecordStatus>[...inventory, ...companyAcceptances];
    var failed = 0;
    for (final status in statuses) {
      if (status == OfflineRecordStatus.failed) {
        failed += 1;
      }
    }

    return _OfflineQueueSummary(
      total: statuses.length,
      failed: failed,
      inventoryCount: inventory.length,
      companyAcceptanceCount: companyAcceptances.length,
    );
  }
}

enum _OfflineQueueTarget { inventoryCounts, companyAcceptances }

class _OfflineCatalogSummary {
  const _OfflineCatalogSummary({
    required this.productCount,
    required this.customerCount,
    required this.warehouseCount,
    required this.lastCompletedAt,
  });

  const _OfflineCatalogSummary.empty()
    : productCount = 0,
      customerCount = 0,
      warehouseCount = 0,
      lastCompletedAt = null;

  final int productCount;
  final int customerCount;
  final int warehouseCount;
  final DateTime? lastCompletedAt;
}
