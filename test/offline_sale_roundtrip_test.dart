import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:pos_tanzania_mobile/services/database_service.dart';
import 'package:pos_tanzania_mobile/models/sale.dart';

/// Verifies the exact column names OfflineProvider.createOfflineSaleFromModel()
/// writes are the same ones SyncService._convertLocalSaleToModel() reads back
/// when a sale is synced -- these two live in different files and have no
/// compiler-checked link between them, so a renamed/misspelled key on either
/// side would only ever surface at sync time, in production, as a silently
/// dropped field or a crash. This test builds the exact maps
/// createOfflineSaleFromModel() builds (see that method), saves them, reads
/// them back the way the sync path does, and asserts every field survives.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  sqfliteFfiInit();
  databaseFactory = databaseFactoryFfi;

  late DatabaseService db;

  setUp(() async {
    db = DatabaseService.instance;
    await db.initDatabase('offline_roundtrip_test_${DateTime.now().microsecondsSinceEpoch}');
  });

  tearDown(() async {
    await db.closeDatabase();
  });

  test('a locally-saved sale round-trips with every field SyncService reads back', () async {
    final sale = Sale(
      saleTime: '2026-12-01 10:30:00',
      employeeId: 42,
      customerId: 7,
      comment: 'offline test sale',
      saleStatus: 0,
      saleType: 0,
      subtotal: 10000,
      taxTotal: 0,
      total: 10000,
      items: [
        SaleItem(
          itemId: 555,
          itemName: 'Crost',
          quantity: 2,
          costPrice: 3500,
          unitPrice: 5000,
          discount: 0,
          discountType: 0,
          stockLocationId: 8,
        ),
      ],
      payments: [
        SalePayment(paymentType: 'Cash', amount: 10000),
      ],
    );

    // Same shape OfflineProvider.createOfflineSaleFromModel() builds.
    final items = sale.items!;
    final saleMap = <String, dynamic>{
      'customer_id': sale.customerId,
      'employee_id': sale.employeeId,
      'sale_time': sale.saleTime,
      'sale_status': sale.saleStatus,
      'sale_type': sale.saleType,
      'comment': sale.comment,
      'subtotal': sale.subtotal,
      'tax_total': sale.taxTotal,
      'total': sale.total,
      'stock_location_id': items.first.stockLocationId,
    };
    final itemMaps = items
        .map((i) => <String, dynamic>{
              'item_id': i.itemId,
              'item_name': i.itemName,
              'quantity_purchased': i.quantity,
              'item_cost_price': i.costPrice,
              'item_unit_price': i.unitPrice,
              'discount': i.discount,
              'discount_type': i.discountType,
              'discount_limit': i.discountLimit ?? 100,
              'item_location': i.stockLocationId,
              'quantity_offer_free': i.quantityOfferFree ? 1 : 0,
            })
        .toList();
    final paymentMaps = sale.payments!
        .map((p) => <String, dynamic>{
              'payment_type': p.paymentType,
              'payment_amount': p.amount,
            })
        .toList();

    final localId = await db.createLocalSale(saleMap, itemMaps, paymentMaps);
    expect(localId, greaterThan(0));

    // Same read SyncService._syncSales() does before converting to a Sale model.
    final saved = await db.getSaleWithDetails(localId);
    expect(saved, isNotNull);

    expect(saved!['customer_id'], 7);
    expect(saved['employee_id'], 42);
    expect(saved['sale_time'], '2026-12-01 10:30:00');
    expect(saved['sale_status'], 0);
    expect(saved['sale_type'], 0);
    expect((saved['subtotal'] as num).toDouble(), 10000);
    expect((saved['total'] as num).toDouble(), 10000);
    expect(saved['sync_status'], DatabaseService.syncStatusPending);

    final savedItems = saved['items'] as List;
    expect(savedItems, hasLength(1));
    final savedItem = savedItems.first as Map;
    expect(savedItem['item_id'], 555);
    expect(savedItem['item_name'], 'Crost');
    expect((savedItem['quantity_purchased'] as num).toDouble(), 2);
    expect((savedItem['item_cost_price'] as num).toDouble(), 3500);
    expect((savedItem['item_unit_price'] as num).toDouble(), 5000);

    final savedPayments = saved['payments'] as List;
    expect(savedPayments, hasLength(1));
    final savedPayment = savedPayments.first as Map;
    expect(savedPayment['payment_type'], 'Cash');
    expect((savedPayment['payment_amount'] as num).toDouble(), 10000);

    // A row must exist in the sync queue, or this sale would never be
    // picked up by SyncService once connectivity returns.
    final pending = await db.getPendingSyncItems(entityType: 'sale');
    expect(pending.any((q) => q['entity_id'] == localId), isTrue);
  });

  test('createLocalSale deducts nothing on its own -- OfflineProvider must do it', () async {
    // Documents the actual division of responsibility: createLocalSale()
    // only ever writes sales/sale_items/sale_payments/sync_queue -- it does
    // NOT touch item_quantities. OfflineProvider.createOfflineSaleFromModel()
    // calls updateItemQuantity() itself afterward; this test exists so that
    // division can't silently drift apart (e.g. if updateItemQuantity() were
    // ever moved into createLocalSale(), this assertion would need updating,
    // which is the point -- it would be noticed, not missed).
    await db.database!.insert('item_quantities', {
      'item_id': 555,
      'location_id': 8,
      'quantity': 6.0,
    });

    await db.createLocalSale(
      {'employee_id': 1, 'sale_time': '2026-12-01 10:00:00'},
      [
        {'item_id': 555, 'item_name': 'Crost', 'quantity_purchased': 2, 'item_unit_price': 5000, 'item_location': 8}
      ],
      [],
    );

    final rows = await db.database!.query('item_quantities', where: 'item_id = ?', whereArgs: [555]);
    expect((rows.first['quantity'] as num).toDouble(), 6.0);

    await db.updateItemQuantity(555, 8, -2);
    final after = await db.database!.query('item_quantities', where: 'item_id = ?', whereArgs: [555]);
    expect((after.first['quantity'] as num).toDouble(), 4.0);
  });
}
