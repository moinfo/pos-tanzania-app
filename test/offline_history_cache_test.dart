import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:pos_tanzania_mobile/services/database_service.dart';
import 'package:pos_tanzania_mobile/models/sale.dart';
import 'package:pos_tanzania_mobile/models/receiving.dart';

/// Verifies the Sales History / Receivings List offline cache: the exact
/// row shape api/Sales.php::index()/api/Receivings.php::index() return
/// (field names read directly from the backend source, not guessed) is
/// upserted, then read back through Sale.fromJson()/ReceivingListItem.fromJson()
/// -- the same models the ONLINE path already renders with, so the cache
/// row shape has to satisfy both every required field and the rest of
/// the app's parsing, not just DatabaseService's own queries.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  sqfliteFfiInit();
  databaseFactory = databaseFactoryFfi;

  late DatabaseService db;

  setUp(() async {
    db = DatabaseService.instance;
    await db.initDatabase('offline_history_test_${DateTime.now().microsecondsSinceEpoch}');
  });

  tearDown(() async {
    await db.closeDatabase();
  });

  // Same shape as a row inside api/Sales.php::index()'s 'sales' array.
  Map<String, dynamic> sampleSaleRow({required int saleId, required String time}) => {
        'sale_id': saleId,
        'sale_time': time,
        'customer_id': 7,
        'customer_name': 'Walk-in',
        'employee_id': 42,
        'employee_name': 'Mohamed Amiry',
        'comment': null,
        'sale_status': 0,
        'sale_type': 0,
        'invoice_number': null,
        'total_amount': 15000.0,
        'payment_type': 'Cash 15000',
      };

  Map<String, dynamic> sampleReceivingRow({required int id, required String time}) => {
        'receiving_id': id,
        'receiving_time': time,
        'supplier_id': 171,
        'supplier_name': 'LERUMA',
        'employee_name': 'Mohamed Amiry',
        'payment_type': 'Cash',
        'reference': 'INV-99',
        'total_items': 3,
        'total_cost': 10500.0,
      };

  test('upserted sales history parses through Sale.fromJson with every required field', () async {
    await db.upsertSalesHistory([sampleSaleRow(saleId: 1, time: '2026-11-01 10:00:00')]);

    final rows = await db.getCachedSalesHistory(startDate: '2026-11-01', endDate: '2026-11-01');
    expect(rows, hasLength(1));

    // Sale.fromJson requires employee_id as a non-nullable int -- this is
    // exactly the field a cache missing it would throw a type-cast error
    // on, which is why it's asserted explicitly here.
    final sale = Sale.fromJson(rows.first);
    expect(sale.saleId, 1);
    expect(sale.employeeId, 42);
    expect(sale.customerName, 'Walk-in');
    expect(sale.total, 15000.0);
  });

  test('a row with no employee_id still parses -- not a thrown type error', () async {
    // Sale.fromJson() casts employee_id straight to a non-nullable int;
    // upsertSalesHistory() must default a missing one rather than pass
    // null through, or this throws and the whole offline Sales History
    // list gets stuck loading on just one bad row.
    final row = sampleSaleRow(saleId: 1, time: '2026-11-01 10:00:00')..remove('employee_id');
    await db.upsertSalesHistory([row]);

    final rows = await db.getCachedSalesHistory(startDate: '2026-11-01', endDate: '2026-11-01');
    expect(() => Sale.fromJson(rows.first), returnsNormally);
    expect(Sale.fromJson(rows.first).employeeId, 0);
  });

  test('upserting the same sale_id again overwrites rather than duplicates', () async {
    await db.upsertSalesHistory([sampleSaleRow(saleId: 1, time: '2026-11-01 10:00:00')]);
    await db.upsertSalesHistory([
      {...sampleSaleRow(saleId: 1, time: '2026-11-01 10:00:00'), 'total_amount': 99999.0}
    ]);

    final rows = await db.getCachedSalesHistory(startDate: '2026-11-01', endDate: '2026-11-01');
    expect(rows, hasLength(1));
    expect((rows.first['total_amount'] as num).toDouble(), 99999.0);
  });

  test('getLatestCachedSaleTime drives the incremental pull window', () async {
    expect(await db.getLatestCachedSaleTime(), isNull);

    await db.upsertSalesHistory([
      sampleSaleRow(saleId: 1, time: '2026-11-01 10:00:00'),
      sampleSaleRow(saleId: 2, time: '2026-11-15 09:00:00'),
    ]);

    expect(await db.getLatestCachedSaleTime(), '2026-11-15 09:00:00');
  });

  test('date range filtering on the sales cache excludes out-of-range rows', () async {
    await db.upsertSalesHistory([
      sampleSaleRow(saleId: 1, time: '2026-10-01 10:00:00'),
      sampleSaleRow(saleId: 2, time: '2026-11-15 09:00:00'),
    ]);

    final novemberOnly = await db.getCachedSalesHistory(startDate: '2026-11-01', endDate: '2026-11-30');
    expect(novemberOnly.map((r) => r['sale_id']), [2]);
  });

  test('upserted receivings history parses through ReceivingListItem.fromJson', () async {
    await db.upsertReceivingsHistory([sampleReceivingRow(id: 7295, time: '2026-11-20 08:00:00')]);

    final rows = await db.getCachedReceivingsHistory(startDate: '2026-11-20', endDate: '2026-11-20');
    expect(rows, hasLength(1));

    final item = ReceivingListItem.fromJson(rows.first);
    expect(item.receivingId, 7295);
    expect(item.supplierName, 'LERUMA');
    expect(item.totalCost, 10500.0);
  });

  test('receivings cache search matches supplier name, reference, or id', () async {
    await db.upsertReceivingsHistory([
      sampleReceivingRow(id: 1, time: '2026-11-01 08:00:00'),
      {...sampleReceivingRow(id: 2, time: '2026-11-02 08:00:00'), 'supplier_name': 'CRDB Suppliers', 'reference': 'XYZ'},
    ]);

    final bySupplier = await db.getCachedReceivingsHistory(search: 'LERUMA');
    expect(bySupplier.map((r) => r['receiving_id']), [1]);

    final byReference = await db.getCachedReceivingsHistory(search: 'XYZ');
    expect(byReference.map((r) => r['receiving_id']), [2]);
  });
}
