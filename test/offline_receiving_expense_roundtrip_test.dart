import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:pos_tanzania_mobile/services/database_service.dart';

/// Same reasoning as offline_sale_roundtrip_test.dart: the write side
/// (OfflineProvider.createOfflineReceivingFromModel/createOfflineExpenseFromModel)
/// and the read side (SyncService._syncReceivings/_syncExpenses) live in
/// different files with no compiler-checked link between their column
/// names. This builds the exact maps those write methods build, saves
/// them, and reads them back the way sync does.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  sqfliteFfiInit();
  databaseFactory = databaseFactoryFfi;

  late DatabaseService db;

  setUp(() async {
    db = DatabaseService.instance;
    await db.initDatabase('offline_re_test_${DateTime.now().microsecondsSinceEpoch}');
  });

  tearDown(() async {
    await db.closeDatabase();
  });

  test('a locally-saved receiving round-trips with every field SyncService reads back', () async {
    // Same shape OfflineProvider.createOfflineReceivingFromModel() builds.
    final receivingMap = <String, dynamic>{
      'supplier_id': 171,
      'employee_id': 42,
      'receiving_time': '2026-12-01 09:00:00',
      'payment_type': 'Cash',
      'reference': 'INV-123',
      'comment': 'offline test receiving',
      'stock_location_id': 8,
      'total': 7000.0,
    };
    final itemMaps = [
      {
        'item_id': 555,
        'item_name': 'Crost',
        'quantity_purchased': 2.0,
        'item_cost_price': 3500.0,
        'item_unit_price': 5000.0,
        'item_location': 8,
      }
    ];

    final localId = await db.createLocalReceiving(receivingMap, itemMaps);
    expect(localId, greaterThan(0));

    // Same reads SyncService._syncReceivings() does before converting.
    final receivings = await db.query('receivings', where: 'id = ?', whereArgs: [localId]);
    expect(receivings, hasLength(1));
    final receiving = receivings.first;
    expect(receiving['supplier_id'], 171);
    expect(receiving['employee_id'], 42);
    expect(receiving['payment_type'], 'Cash');
    expect(receiving['reference'], 'INV-123');
    expect(receiving['comment'], 'offline test receiving');
    expect(receiving['stock_location_id'], 8);
    expect(receiving['sync_status'], DatabaseService.syncStatusPending);

    final localItems = await db.query('receiving_items', where: 'receiving_id = ?', whereArgs: [localId]);
    expect(localItems, hasLength(1));
    final item = localItems.first;
    expect(item['item_id'], 555);
    expect(item['item_name'], 'Crost');
    expect((item['quantity_purchased'] as num).toDouble(), 2.0);
    expect((item['item_cost_price'] as num).toDouble(), 3500.0);
    expect((item['item_unit_price'] as num).toDouble(), 5000.0);
    expect(item['item_location'], 8);

    final pending = await db.getPendingSyncItems(entityType: 'receiving');
    expect(pending.any((q) => q['entity_id'] == localId), isTrue);
  });

  test('a locally-saved expense round-trips with every field SyncService reads back', () async {
    // Same shape OfflineProvider.createOfflineExpenseFromModel() builds.
    final expenseMap = <String, dynamic>{
      'amount': 15000.0,
      'tax_amount': 0.0,
      'description': 'offline test expense',
      'date': '2026-12-01',
      'employee_id': 42,
      'expense_category_id': 3,
      'payment_type': 'Cash',
      'stock_location_id': 8,
    };

    final localId = await db.createLocalExpense(expenseMap);
    expect(localId, greaterThan(0));

    // Same read SyncService._syncExpenses() does before building ExpenseFormData.
    final expenses = await db.query('expenses', where: 'id = ?', whereArgs: [localId]);
    expect(expenses, hasLength(1));
    final expense = expenses.first;
    expect((expense['amount'] as num).toDouble(), 15000.0);
    expect(expense['description'], 'offline test expense');
    expect(expense['date'], '2026-12-01');
    expect(expense['expense_category_id'], 3);
    expect(expense['payment_type'], 'Cash');
    expect(expense['stock_location_id'], 8);
    expect(expense['sync_status'], DatabaseService.syncStatusPending);

    final pending = await db.getPendingSyncItems(entityType: 'expense');
    expect(pending.any((q) => q['entity_id'] == localId), isTrue);
  });
}
