import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:pos_tanzania_mobile/services/database_service.dart';

/// Verifies DatabaseService.getOldestPendingSyncTime() -- the one query the
/// 24h offline lockout (OfflineProvider.isLockedOut, enforced by
/// MyApp's MaterialApp.builder in main.dart) is built on. A mistake here
/// (wrong status filter, wrong ORDER BY) either locks someone out for no
/// reason or never locks out at all, so it's tested directly against the
/// real sync_queue schema rather than trusted by inspection alone.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  sqfliteFfiInit();
  databaseFactory = databaseFactoryFfi;

  late DatabaseService db;

  setUp(() async {
    db = DatabaseService.instance;
    await db.initDatabase('offline_lockout_test_${DateTime.now().microsecondsSinceEpoch}');
  });

  tearDown(() async {
    await db.closeDatabase();
  });

  Future<void> insertQueueItem({required int status, required DateTime createdAt}) async {
    await db.database!.insert('sync_queue', {
      'entity_type': 'sale',
      'entity_id': 1,
      'action': 'create',
      'priority': 1,
      'sync_status': status,
      'created_at': createdAt.toIso8601String(),
    });
  }

  test('nothing queued -> no oldest time', () async {
    expect(await db.getOldestPendingSyncTime(), isNull);
  });

  test('picks the OLDEST pending item, not the most recently inserted one', () async {
    final older = DateTime.now().subtract(const Duration(hours: 25));
    final newer = DateTime.now().subtract(const Duration(hours: 1));

    // Insert the newer one first -- if the query just took the first row
    // it saw instead of ordering by created_at, this would catch it.
    await insertQueueItem(status: DatabaseService.syncStatusPending, createdAt: newer);
    await insertQueueItem(status: DatabaseService.syncStatusPending, createdAt: older);

    final oldest = await db.getOldestPendingSyncTime();
    expect(oldest, isNotNull);
    expect(oldest!.difference(older).inSeconds.abs(), lessThan(2));
  });

  test('a failed item counts as unsynced too', () async {
    final failedAt = DateTime.now().subtract(const Duration(hours: 30));
    await insertQueueItem(status: DatabaseService.syncStatusFailed, createdAt: failedAt);

    final oldest = await db.getOldestPendingSyncTime();
    expect(oldest, isNotNull);
    expect(oldest!.difference(failedAt).inSeconds.abs(), lessThan(2));
  });

  test('a SYNCED item is ignored even if it is the oldest row', () async {
    final syncedAt = DateTime.now().subtract(const Duration(hours: 40));
    final pendingAt = DateTime.now().subtract(const Duration(hours: 2));

    await insertQueueItem(status: DatabaseService.syncStatusSynced, createdAt: syncedAt);
    await insertQueueItem(status: DatabaseService.syncStatusPending, createdAt: pendingAt);

    final oldest = await db.getOldestPendingSyncTime();
    expect(oldest, isNotNull);
    // Must be the pending one, not the older synced one.
    expect(oldest!.difference(pendingAt).inSeconds.abs(), lessThan(2));
  });

  test('threshold arithmetic: 25h old is past a 24h lockout, 23h old is not', () {
    const lockoutThreshold = Duration(hours: 24);

    final oldEnough = DateTime.now().subtract(const Duration(hours: 25));
    final notOldEnough = DateTime.now().subtract(const Duration(hours: 23));

    expect(DateTime.now().difference(oldEnough) >= lockoutThreshold, isTrue);
    expect(DateTime.now().difference(notOldEnough) >= lockoutThreshold, isFalse);
  });
}
