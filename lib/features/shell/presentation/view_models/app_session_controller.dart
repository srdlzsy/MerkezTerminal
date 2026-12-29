import 'dart:async';

import 'package:flutter/material.dart';
import 'package:furpa_merkez_terminal/core/network/api_exception.dart';
import 'package:furpa_merkez_terminal/core/telemetry/terminal_heartbeat_service.dart';
import 'package:furpa_merkez_terminal/features/auth/data/auth_repository.dart';
import 'package:furpa_merkez_terminal/features/auth/data/models/auth_models.dart';
import 'package:furpa_merkez_terminal/features/shell/domain/menu_entry.dart';

enum AppSessionStatus { booting, unauthenticated, authenticated }

enum WarehouseContextGuardResult {
  notAuthenticated,
  verified,
  unavailable,
  signedOut,
}

class AppSessionController extends ChangeNotifier {
  AppSessionController({
    required AuthRepository authRepository,
    TerminalHeartbeatService? heartbeatService,
  }) : _authRepository = authRepository,
       _heartbeatService = heartbeatService;

  static const String _sessionExpiredMessage =
      'Oturum suresi doldu. Lutfen tekrar giris yapin.';
  static const String _warehouseContextUnavailableMessage =
      'Aktif depo bilgisi dogrulanamadi. Hatali depoya kayit gitmemesi icin '
      'islem gonderilmedi. Baglantiyi kontrol edip tekrar deneyin.';

  final AuthRepository _authRepository;
  final TerminalHeartbeatService? _heartbeatService;

  AppSessionStatus _status = AppSessionStatus.booting;
  AuthSession? _session;
  String? _errorMessage;
  Future<String?>? _unauthorizedRecovery;
  Future<void>? _resumeRefresh;
  Future<WarehouseContextGuardResult>? _warehouseContextRefresh;

  AppSessionStatus get status => _status;
  String? get accessToken => _session?.accessToken;
  CurrentUser? get currentUser => _session?.user;
  String? get errorMessage => _errorMessage;
  List<MenuEntry> get menuEntries {
    final user = currentUser;
    if (user == null) {
      return const <MenuEntry>[];
    }

    return flattenVisibleMenus(
      user.modules,
      userPermissionCodes: user.permissions,
    );
  }

  bool can(String permissionCode) {
    return currentUser?.hasPermission(permissionCode) ?? false;
  }

  Future<void> restoreSession() async {
    _status = AppSessionStatus.booting;
    notifyListeners();

    try {
      _session = await _authRepository.restoreSession();
      _errorMessage = null;
      _status = _session == null
          ? AppSessionStatus.unauthenticated
          : AppSessionStatus.authenticated;
    } on ApiException catch (error) {
      await _setUnauthenticated(
        clearStoredSession: !error.isTransient,
        errorMessage: _resolveSessionErrorMessage(error),
      );
      return;
    }

    notifyListeners();
    if (_status == AppSessionStatus.authenticated) {
      _reportHeartbeat();
    }
  }

  Future<bool> signIn({
    required String usernameOrEmail,
    required String password,
  }) async {
    try {
      _session = await _authRepository.signIn(
        usernameOrEmail: usernameOrEmail,
        password: password,
      );
      _errorMessage = null;
      _status = AppSessionStatus.authenticated;
      notifyListeners();
      _reportHeartbeat(force: true);
      return true;
    } on ApiException catch (error) {
      _session = null;
      _status = AppSessionStatus.unauthenticated;
      _errorMessage = error.message;
      notifyListeners();
      return false;
    }
  }

  Future<void> refreshSessionOnResume() async {
    if (_status != AppSessionStatus.authenticated) {
      return;
    }

    final activeRefresh = _resumeRefresh;
    if (activeRefresh != null) {
      return activeRefresh;
    }

    final refreshFuture = _performResumeRefresh();
    _resumeRefresh = refreshFuture;

    try {
      await refreshFuture;
    } finally {
      if (identical(_resumeRefresh, refreshFuture)) {
        _resumeRefresh = null;
      }
    }
  }

  Future<WarehouseContextGuardResult> refreshWarehouseContextGuard() {
    final activeRefresh = _warehouseContextRefresh;
    if (activeRefresh != null) {
      return activeRefresh;
    }

    final refreshFuture = _performWarehouseContextGuard();
    _warehouseContextRefresh = refreshFuture;
    return refreshFuture.whenComplete(() {
      if (identical(_warehouseContextRefresh, refreshFuture)) {
        _warehouseContextRefresh = null;
      }
    });
  }

  Future<void> ensureWarehouseContextForMutation() async {
    final result = await refreshWarehouseContextGuard();
    switch (result) {
      case WarehouseContextGuardResult.verified:
        return;
      case WarehouseContextGuardResult.unavailable:
        throw const ApiException(
          statusCode: 0,
          title: 'Depo Bilgisi Dogrulanamadi',
          detail: _warehouseContextUnavailableMessage,
        );
      case WarehouseContextGuardResult.signedOut:
        throw ApiException(
          statusCode: 401,
          title: 'Depo Degisikligi Algilandi',
          detail: _errorMessage ?? _sessionExpiredMessage,
        );
      case WarehouseContextGuardResult.notAuthenticated:
        throw const ApiException(
          statusCode: 401,
          title: 'Oturum Gerekli',
          detail: _sessionExpiredMessage,
        );
    }
  }

  Future<WarehouseContextGuardResult> _performWarehouseContextGuard() async {
    if (_status != AppSessionStatus.authenticated) {
      return WarehouseContextGuardResult.notAuthenticated;
    }

    final session = _session;
    if (session == null) {
      return WarehouseContextGuardResult.notAuthenticated;
    }

    try {
      final context = await _authRepository.fetchWarehouseContext(
        accessToken: session.accessToken,
      );

      if (!context.requiresRelogin) {
        _reportHeartbeat();
        return WarehouseContextGuardResult.verified;
      }

      await _setUnauthenticated(
        clearStoredSession: true,
        errorMessage: _warehouseContextChangedMessage(context),
      );
      return WarehouseContextGuardResult.signedOut;
    } on ApiException catch (error) {
      if (error.isTransient) {
        return WarehouseContextGuardResult.unavailable;
      }

      if (error.statusCode == 401) {
        await _setUnauthenticated(
          clearStoredSession: true,
          errorMessage: _sessionExpiredMessage,
        );
        return WarehouseContextGuardResult.signedOut;
      }
      return WarehouseContextGuardResult.unavailable;
    }
  }

  Future<String?> handleUnauthorized() async {
    if (_status != AppSessionStatus.authenticated) {
      return null;
    }

    final activeRecovery = _unauthorizedRecovery;
    if (activeRecovery != null) {
      return activeRecovery;
    }

    final recoveryFuture = _performUnauthorizedRecovery();
    _unauthorizedRecovery = recoveryFuture;

    try {
      return await recoveryFuture;
    } finally {
      if (identical(_unauthorizedRecovery, recoveryFuture)) {
        _unauthorizedRecovery = null;
      }
    }
  }

  Future<void> signOut({String? message}) async {
    await _setUnauthenticated(clearStoredSession: true, errorMessage: message);
  }

  Future<void> _performResumeRefresh() async {
    try {
      final refreshedSession = await _authRepository.refreshSession();
      if (refreshedSession == null) {
        await _setUnauthenticated(
          clearStoredSession: true,
          errorMessage: _sessionExpiredMessage,
        );
        return;
      }

      _session = refreshedSession;
      _errorMessage = null;
      _status = AppSessionStatus.authenticated;
      notifyListeners();
      _reportHeartbeat();
    } on ApiException catch (error) {
      if (error.isTransient) {
        return;
      }

      await _setUnauthenticated(
        clearStoredSession: true,
        errorMessage: _resolveSessionErrorMessage(error),
      );
    }
  }

  Future<String?> _performUnauthorizedRecovery() async {
    try {
      final refreshedSession = await _authRepository
          .recoverSessionAfterUnauthorized();
      if (refreshedSession == null) {
        await _setUnauthenticated(
          clearStoredSession: true,
          errorMessage: _sessionExpiredMessage,
        );
        return null;
      }

      _session = refreshedSession;
      _errorMessage = null;
      _status = AppSessionStatus.authenticated;
      notifyListeners();
      _reportHeartbeat();
      return refreshedSession.accessToken;
    } on ApiException catch (error) {
      if (error.isTransient) rethrow;
      await _setUnauthenticated(
        clearStoredSession: true,
        errorMessage: _resolveSessionErrorMessage(error),
      );
      return null;
    }
  }

  Future<void> _setUnauthenticated({
    required bool clearStoredSession,
    String? errorMessage,
  }) async {
    if (clearStoredSession) {
      await _authRepository.clearSession();
    }

    _session = null;
    _errorMessage = errorMessage;
    _status = AppSessionStatus.unauthenticated;
    notifyListeners();
  }

  String _resolveSessionErrorMessage(ApiException error) {
    if (error.statusCode == 401) {
      return _sessionExpiredMessage;
    }

    return error.message;
  }

  String _warehouseContextChangedMessage(WarehouseContext context) {
    final previousWarehouse = _warehouseLabel(
      context.tokenWarehouseNo,
      context.tokenWarehouseName,
    );
    final currentWarehouse = _warehouseLabel(
      context.currentWarehouseNo,
      context.currentWarehouseName,
    );
    final transition = currentWarehouse.isEmpty
        ? previousWarehouse
        : '$previousWarehouse -> $currentWarehouse';

    return 'Depo/IP bilginiz degisti ($transition). Hatali depoya kayit '
        'olusmamasi icin oturum kapatildi. Lutfen tekrar giris yapin.';
  }

  String _warehouseLabel(String? warehouseNo, String? warehouseName) {
    final no = warehouseNo?.trim() ?? '';
    final name = warehouseName?.trim() ?? '';
    if (no.isEmpty) {
      return name;
    }
    if (name.isEmpty || name == no) {
      return no;
    }
    return '$no $name';
  }

  void reportHeartbeatAfterUpdate() => _reportHeartbeat(force: true);

  void _reportHeartbeat({bool force = false}) {
    final heartbeatService = _heartbeatService;
    if (heartbeatService != null && _status == AppSessionStatus.authenticated) {
      unawaited(heartbeatService.sendIfDue(force: force));
    }
  }
}
