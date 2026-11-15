import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:frontend/core/database/local_database.dart';
import 'package:frontend/core/database/outbox_repository.dart';

void main() {
  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  tearDown(() async {
    await LocalDatabase.close();
  });

  group('Apex V1.1.0 Offline Local Database & Outbox Engine', () {
    test('initializes in-memory SQLite schema tables cleanly', () async {
      final db = await LocalDatabase.init(inMemoryPath: inMemoryDatabasePath);
      expect(db.isOpen, isTrue);

      final tables = await db.rawQuery("SELECT name FROM sqlite_master WHERE type='table'");
      final tableNames = tables.map((r) => r['name'] as String).toSet();

      expect(tableNames, contains('local_products'));
      expect(tableNames, contains('local_categories'));
      expect(tableNames, contains('local_customers'));
      expect(tableNames, contains('local_sales'));
      expect(tableNames, contains('local_sale_lines'));
      expect(tableNames, contains('local_invoices'));
      expect(tableNames, contains('local_expenses'));
      expect(tableNames, contains('local_accounts'));
      expect(tableNames, contains('sync_outbox'));
      expect(tableNames, contains('sync_metadata'));
    });

    test('enqueues atomic mutations into sync_outbox and retrieves FIFO', () async {
      await LocalDatabase.init(inMemoryPath: inMemoryDatabasePath);

      // Enqueue 2 mutations
      await OutboxRepository.enqueue(
        id: '11111111-1111-1111-1111-111111111111',
        companyId: 'comp-01',
        entityType: 'SALE',
        action: 'CREATE',
        entityId: 'sale-001',
        payload: {'total': 5.250, 'receiptNumber': 'REC-R1-001'},
      );

      await OutboxRepository.enqueue(
        id: '22222222-2222-2222-2222-222222222222',
        companyId: 'comp-01',
        entityType: 'EXPENSE',
        action: 'CREATE',
        entityId: 'exp-001',
        payload: {'amount': 12.000, 'description': 'Office cleaning'},
      );

      final count = await OutboxRepository.getPendingCount();
      expect(count, equals(2));

      final pending = await OutboxRepository.getPendingMutations();
      expect(pending.length, equals(2));
      expect(pending[0].entityType, equals('SALE'));
      expect(pending[0].payload['receiptNumber'], equals('REC-R1-001'));
      expect(pending[1].entityType, equals('EXPENSE'));

      // Mark the first one synced
      await OutboxRepository.markSynced([pending[0].id]);

      final remainingCount = await OutboxRepository.getPendingCount();
      expect(remainingCount, equals(1));

      final remainingPending = await OutboxRepository.getPendingMutations();
      expect(remainingPending.length, equals(1));
      expect(remainingPending[0].id, equals('22222222-2222-2222-2222-222222222222'));
    });

    test('records mutation failures and increments attempt counter', () async {
      await LocalDatabase.init(inMemoryPath: inMemoryDatabasePath);

      await OutboxRepository.enqueue(
        id: '33333333-3333-3333-3333-333333333333',
        companyId: 'comp-01',
        entityType: 'CUSTOMER',
        action: 'CREATE',
        entityId: 'cust-001',
        payload: {'name': 'Al-Ahli Club'},
      );

      await OutboxRepository.recordFailure(
        '33333333-3333-3333-3333-333333333333',
        'HTTP 503 Service Unavailable',
      );

      final pending = await OutboxRepository.getPendingMutations();
      expect(pending.first.attempts, equals(1));
      expect(pending.first.lastError, equals('HTTP 503 Service Unavailable'));
    });
  });
}
