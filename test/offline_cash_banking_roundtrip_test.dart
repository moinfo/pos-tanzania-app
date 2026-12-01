import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:pos_tanzania_mobile/services/database_service.dart';

/// Same reasoning as the other offline round-trip tests: the write side
/// (OfflineProvider.createOfflineCashSubmissionFromModel/
/// createOfflineBankingFromModel) and the read side
/// (SyncService._syncCashSubmissions/_syncBanking) live in different files
/// with no compiler-checked link. Builds the exact maps the write side
/// produces, saves them, reads them back the way sync does.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  sqfliteFfiInit();
  databaseFactory = databaseFactoryFfi;

  late DatabaseService db;

  setUp(() async {
    db = DatabaseService.instance;
    await db.initDatabase('offline_cb_test_${DateTime.now().microsecondsSinceEpoch}');
  });

  tearDown(() async {
    await db.closeDatabase();
  });

  test('a locally-saved cash submission round-trips with every field SyncService reads back', () async {
    final submissionMap = <String, dynamic>{
      'submission_date': '2026-12-01',
      'employee_id': 42,
      'supervisor_id': 7,
      'location_id': 8,
      'amount': 50000.0,
    };

    final localId = await db.createLocalCashSubmission(submissionMap);
    expect(localId, greaterThan(0));

    final rows = await db.query('cash_submissions', where: 'id = ?', whereArgs: [localId]);
    expect(rows, hasLength(1));
    final row = rows.first;
    expect(row['submission_date'], '2026-12-01');
    expect(row['employee_id'], 42);
    expect(row['supervisor_id'], 7);
    expect(row['location_id'], 8);
    expect((row['amount'] as num).toDouble(), 50000.0);
    expect(row['sync_status'], DatabaseService.syncStatusPending);

    // Same transform SyncService._syncCashSubmissions() applies before
    // calling the API -- the date substring must still be a plain
    // yyyy-MM-dd, not thrown off by anything the write side stored.
    final apiDate = (row['submission_date'] as String).substring(0, 10);
    expect(apiDate, '2026-12-01');

    final pending = await db.getPendingSyncItems(entityType: 'cash_submission');
    expect(pending.any((q) => q['entity_id'] == localId), isTrue);
  });

  test('a locally-saved banking deposit round-trips with every field SyncService reads back', () async {
    final bankingMap = <String, dynamic>{
      'date': '2026-12-01',
      'amount': 120000.0,
      'bank_name': 'CRDB',
      'depositor': 'John Doe',
      'supervisor_id': 7,
      'stock_location_id': 8,
      'pic_file': 'base64-stub',
      'employee_id': 42,
    };

    final localId = await db.createLocalBanking(bankingMap);
    expect(localId, greaterThan(0));

    final rows = await db.query('banking', where: 'id = ?', whereArgs: [localId]);
    expect(rows, hasLength(1));
    final row = rows.first;
    expect(row['date'], '2026-12-01');
    expect((row['amount'] as num).toDouble(), 120000.0);
    // These three are the ones the pre-existing _syncBanking() read but
    // that had no column to come from until this migration -- the whole
    // point of this test is confirming they now actually survive.
    expect(row['bank_name'], 'CRDB');
    expect(row['depositor'], 'John Doe');
    expect(row['supervisor_id'], 7);
    expect(row['pic_file'], 'base64-stub');
    expect(row['stock_location_id'], 8);
    expect(row['sync_status'], DatabaseService.syncStatusPending);

    final pending = await db.getPendingSyncItems(entityType: 'banking');
    expect(pending.any((q) => q['entity_id'] == localId), isTrue);
  });
}
