import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:pos_tanzania_mobile/providers/offline_provider.dart';
import 'package:pos_tanzania_mobile/providers/connectivity_provider.dart';
import 'package:pos_tanzania_mobile/services/api_service.dart';
import 'package:pos_tanzania_mobile/services/database_service.dart';

/// Verifies the Settings-screen toggle (OfflineProvider.setUserOfflineModeEnabled/
/// userOfflineModeEnabled/canQueueOffline) actually persists across a fresh
/// provider instance -- the whole point of storing it in SharedPreferences
/// instead of just an in-memory field is that it survives an app restart,
/// so that's the one thing worth proving here rather than trusting by
/// inspection.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  sqfliteFfiInit();
  databaseFactory = databaseFactoryFfi;

  tearDown(() async {
    await DatabaseService.instance.closeDatabase();
  });

  test('defaults to enabled when nothing has been saved yet', () async {
    SharedPreferences.setMockInitialValues({});
    final provider = OfflineProvider(
      connectivityProvider: ConnectivityProvider(),
      apiService: ApiService(),
    );

    await provider.initialize('offline_toggle_test_${DateTime.now().microsecondsSinceEpoch}');

    expect(provider.userOfflineModeEnabled, isTrue);
    expect(provider.canQueueOffline, isTrue);
  });

  test('turning it off persists and a fresh provider instance loads that back', () async {
    SharedPreferences.setMockInitialValues({});
    final clientId = 'offline_toggle_test_${DateTime.now().microsecondsSinceEpoch}';

    final first = OfflineProvider(
      connectivityProvider: ConnectivityProvider(),
      apiService: ApiService(),
    );
    await first.initialize(clientId);
    await first.setUserOfflineModeEnabled(false);
    expect(first.userOfflineModeEnabled, isFalse);
    expect(first.canQueueOffline, isFalse);
    await first.close();

    // A brand new instance (what a real app restart gives you) must load
    // the same choice back from SharedPreferences, not reset to the default.
    final second = OfflineProvider(
      connectivityProvider: ConnectivityProvider(),
      apiService: ApiService(),
    );
    await second.initialize(clientId);
    expect(second.userOfflineModeEnabled, isFalse);
    expect(second.canQueueOffline, isFalse);
  });

  test('canQueueOffline is false when not initialized, even if the saved choice is enabled', () {
    final provider = OfflineProvider(
      connectivityProvider: ConnectivityProvider(),
      apiService: ApiService(),
    );
    // Never initialize()'d -- e.g. a client flavor with hasOfflineMode off,
    // where main.dart never calls initialize() at all.
    expect(provider.canQueueOffline, isFalse);
  });
}
