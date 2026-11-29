import 'package:flutter/material.dart';

import 'core/network/api_client.dart';
import 'core/services/apex_scope.dart';
import 'core/services/apex_store.dart';
import 'core/services/auth_service.dart';
import 'core/services/hardware_service.dart';
import 'core/services/token_store.dart';
import 'core/services/update_service.dart';
import 'core/shell/app_shell.dart';
import 'core/database/local_database.dart';
import 'core/theme/app_theme.dart';
import 'core/widgets/apex_splash_screen.dart';
import 'core/widgets/terms_acceptance_modal.dart';
import 'core/widgets/update_lock_overlay.dart';
import 'modules/auth/auth_screen.dart';

void main() async {
  WidgetsFlutterBinding.ensureInitialized();
  try {
    await LocalDatabase.init();
  } catch (e) {
    debugPrint('LocalDatabase initialization note: $e');
  }
  runApp(const ApexApp());
}

/// Root Apex Financial OS & POS application.
/// Accepts optional injected dependencies so integration tests run with `MockClient` + `MemoryTokenStore`.
class ApexApp extends StatefulWidget {
  final ApiClient? apiClient;
  final TokenStore? tokenStore;
  final AuthService? authService;
  final UpdateService? updateService;
  final ApexStore? apexStore;
  final HardwareService? hardwareService;

  const ApexApp({
    super.key,
    this.apiClient,
    this.tokenStore,
    this.authService,
    this.updateService,
    this.apexStore,
    this.hardwareService,
  });

  @override
  State<ApexApp> createState() => _ApexAppState();
}

class _ApexAppState extends State<ApexApp> {
  late final TokenStore _tokenStore;
  late final ApiClient _apiClient;
  late final AuthService _authService;
  late final UpdateService _updateService;
  late final ApexStore _apexStore;
  late final HardwareService _hardwareService;
  String? _loadedCompanyId;

  @override
  void initState() {
    super.initState();
    _tokenStore = widget.tokenStore ?? SecureTokenStore();
    _apiClient = widget.apiClient ?? ApiClient();
    _authService = widget.authService ??
        AuthService(apiClient: _apiClient, tokenStore: _tokenStore);
    _updateService = widget.updateService ??
        UpdateService(apiClient: _apiClient, tokenStore: _tokenStore);
    _apexStore = widget.apexStore ??
        ApexStore(
          apiClient: _apiClient,
          authService: _authService,
          updateService: _updateService,
        );
    _hardwareService = widget.hardwareService ??
        HardwareService(tokenStore: _tokenStore);

    _apiClient.onUnauthorized = (msg) {
      _authService.handleSessionExpired(msg);
    };

    _bootstrap();
  }

  Future<void> _bootstrap() async {
    await Future.wait([
      _authService.initialize(),
      _updateService.initialize(),
    ]);
    final savedInterval = await _tokenStore.readSyncIntervalMinutes();
    _apexStore.syncEngine.setSyncIntervalMinutes(savedInterval);
    if (_authService.isAuthenticated) {
      _apexStore.syncEngine.start();
      await _syncWorkspaceIfNeeded();
    }
  }

  @override
  void dispose() {
    _apexStore.syncEngine.dispose();
    super.dispose();
  }

  Future<void> _syncWorkspaceIfNeeded() async {
    final compId = _authService.currentCompany?.id;
    if (compId != null && compId.isNotEmpty && _loadedCompanyId != compId) {
      _loadedCompanyId = compId;
      await _apexStore.refreshAll();
    } else if (!_authService.isAuthenticated && _loadedCompanyId != null) {
      _loadedCompanyId = null;
      _apexStore.clearWorkspace();
    }
  }

  @override
  Widget build(BuildContext context) {
    return ApexScope(
      apiClient: _apiClient,
      authService: _authService,
      updateService: _updateService,
      apexStore: _apexStore,
      hardwareService: _hardwareService,
      child: MaterialApp(
        title: 'Apex Financial OS & POS',
        debugShowCheckedModeBanner: false,
        theme: AppTheme.lightTheme,
        home: ListenableBuilder(
          listenable: Listenable.merge([_authService, _updateService, _apexStore]),
          builder: (context, _) {
            if (!_authService.isInitialized) {
              return const ApexSplashScreen();
            }

            if (_updateService.isLockedAtBoundary) {
              return UpdateLockOverlay(
                updateService: _updateService,
                apexStore: _apexStore,
              );
            }

            if (_authService.isAuthenticated) {
              final user = _authService.currentUser;
              if (user != null && !user.hasAcceptedCurrentTerms) {
                return const TermsAcceptanceModal();
              }
              final compId = _authService.currentCompany?.id;
              if (compId != null && compId != _loadedCompanyId && !_apexStore.isLoading) {
                WidgetsBinding.instance.addPostFrameCallback((_) => _syncWorkspaceIfNeeded());
              }
              return AppShell(key: ValueKey('shell-${compId ?? ''}'));
            }

            return const AuthScreen();
          },
        ),
      ),
    );
  }
}
