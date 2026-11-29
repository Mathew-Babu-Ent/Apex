import 'package:flutter/material.dart';

import '../network/api_client.dart';
import 'apex_store.dart';
import 'auth_service.dart';
import 'hardware_service.dart';
import 'update_service.dart';

/// Dependency-injection InheritedWidget providing shared live backend services
/// across every screen without requiring static global `MockData`.
class ApexScope extends InheritedWidget {
  final ApiClient apiClient;
  final AuthService authService;
  final UpdateService updateService;
  final ApexStore apexStore;
  final HardwareService hardwareService;

  ApexScope({
    super.key,
    required this.apiClient,
    required this.authService,
    required this.updateService,
    required this.apexStore,
    HardwareService? hardwareService,
    required super.child,
  }) : hardwareService = hardwareService ?? HardwareService(tokenStore: authService.tokenStore);

  static ApexScope of(BuildContext context) {
    final scope = context.dependOnInheritedWidgetOfExactType<ApexScope>();
    assert(scope != null, 'ApexScope not found in widget tree.');
    return scope!;
  }

  @override
  bool updateShouldNotify(ApexScope oldWidget) =>
      apiClient != oldWidget.apiClient ||
      authService != oldWidget.authService ||
      updateService != oldWidget.updateService ||
      apexStore != oldWidget.apexStore ||
      hardwareService != oldWidget.hardwareService;
}
