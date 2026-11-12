import 'package:flutter_test/flutter_test.dart';
import 'package:frontend/core/models/apex_models.dart';
import 'package:frontend/core/network/api_client.dart';
import 'package:frontend/core/services/apex_store.dart';
import 'package:frontend/core/services/auth_service.dart';
import 'package:frontend/core/services/token_store.dart';
import 'package:frontend/core/services/update_service.dart';

void main() {
  test('CompanyModel validates configurable SKU format (default PR-XXX)', () {
    final defaultCompany = CompanyModel.fromJson({'id': 'c1', 'name': 'Test Co'});
    expect(defaultCompany.skuPrefix, 'PR');
    expect(defaultCompany.isValidSku('PR-001'), isTrue);
    expect(defaultCompany.isValidSku('pr-1234'), isTrue);
    expect(defaultCompany.isValidSku('sdsdsd'), isFalse);
    expect(defaultCompany.isValidSku('PR-12'), isFalse);
    expect(defaultCompany.isValidSku('OAT-001'), isFalse);

    final customCompany = CompanyModel.fromJson({'id': 'c2', 'name': 'Custom Co', 'skuPrefix': 'ITM'});
    expect(customCompany.isValidSku('ITM-001'), isTrue);
    expect(customCompany.isValidSku('PR-001'), isFalse);
  });

  test('ApexStore.liveNotifications derives buy reminders and low stock alerts with zero demo items', () {
    final api = ApiClient(baseUrl: 'http://localhost:3000', appVersion: '1.0.1');
    final tokens = MemoryTokenStore();
    final store = ApexStore(
      apiClient: api,
      authService: AuthService(apiClient: api, tokenStore: tokens),
      updateService: UpdateService(apiClient: api, tokenStore: tokens),
    );

    expect(store.liveNotifications, isEmpty);
    expect(store.unreadNotificationCount, 0);

    final today = DateTime.now();
    store.products = [
      ProductModel(
        id: 'p1',
        name: 'Ethiopian Coffee 1kg',
        sku: 'PR-001',
        barcode: '',
        category: 'Coffee',
        purchaseCost: 4.0,
        sellingPrice: 8.0,
        stockQuantity: 3,
        reorderThreshold: 5,
        remindAt: today,
      ),
      ProductModel(
        id: 'p2',
        name: 'Future Reminder Item',
        sku: 'PR-002',
        barcode: '',
        category: 'Uncategorized',
        purchaseCost: 2.0,
        sellingPrice: 5.0,
        stockQuantity: 25,
        reorderThreshold: 5,
        remindAt: today.add(const Duration(days: 10)),
      ),
    ];

    final notifications = store.liveNotifications;
    expect(notifications.any((n) => n.kind == 'reminder' && n.title.contains('Ethiopian Coffee')), isTrue);
    expect(notifications.any((n) => n.kind == 'low_stock' && n.title.contains('Ethiopian Coffee')), isTrue);
    expect(notifications.any((n) => n.title.contains('Future Reminder Item')), isFalse);
    expect(store.unreadNotificationCount, 2);

    store.markAllNotificationsRead();
    expect(store.unreadNotificationCount, 0);
  });
}
