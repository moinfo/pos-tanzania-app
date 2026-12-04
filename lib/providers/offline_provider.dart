import 'dart:async';
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../services/database_service.dart';
import '../services/sync_service.dart';
import '../services/api_service.dart';
import '../models/sale.dart';
import '../models/receiving.dart';
import '../models/expense.dart';
import '../models/banking.dart';
import '../models/credit.dart';
import '../models/customer_card.dart';
import 'connectivity_provider.dart';

/// Provider to manage offline functionality and data synchronization
class OfflineProvider extends ChangeNotifier {
  final ConnectivityProvider _connectivityProvider;
  final ApiService _apiService;

  DatabaseService? _databaseService;
  SyncService? _syncService;

  // State
  bool _isInitialized = false;
  bool _isSyncing = false;
  int _pendingSyncCount = 0;
  int _failedSyncCount = 0;
  String? _currentClientId;
  String? _lastSyncError;
  DateTime? _lastSyncTime;

  // Master data sync state
  bool _isSyncingMasterData = false;
  double _masterDataSyncProgress = 0.0;
  String? _masterDataSyncStatus;

  // Offline lockout: how long unsynced data is allowed to sit before the
  // whole app is blocked (see MyApp's MaterialApp.builder in main.dart,
  // the enforcement point). A tenant choosing to work offline for a while
  // is fine; a device that hasn't reached the server in a day means sales/
  // stock are drifting from reality badly enough that continuing to add
  // to the pile is worse than stopping and forcing a connection.
  static const Duration lockoutThreshold = Duration(hours: 24);
  DateTime? _oldestPendingSyncTime;
  Timer? _lockoutCheckTimer;

  // Per-device admin choice, layered on TOP of the client flavor's
  // hasOfflineMode (see clients_config.dart) -- hasOfflineMode says this
  // client flavor has been built and tested for offline use at all; this
  // is the admin's own on/off switch for actually using it on THIS phone
  // (Settings screen). Defaults on so existing behaviour is unchanged
  // until an admin deliberately turns it off. Already-queued sales/
  // receivings/expenses keep trying to sync and still count toward the
  // 24h lockout either way -- this only gates whether a NEW one gets
  // queued while there's no connection.
  static const String _userEnabledPrefsKey = 'offline_mode_user_enabled';
  bool _userOfflineModeEnabled = true;

  /// Whether offline mode is initialized
  bool get isInitialized => _isInitialized;

  /// Whether currently syncing
  bool get isSyncing => _isSyncing;

  /// Number of pending sync items
  int get pendingSyncCount => _pendingSyncCount;

  /// Number of failed sync items
  int get failedSyncCount => _failedSyncCount;

  /// Current client ID
  String? get currentClientId => _currentClientId;

  /// Last sync error message
  String? get lastSyncError => _lastSyncError;

  /// Last successful sync time
  DateTime? get lastSyncTime => _lastSyncTime;

  /// Whether syncing master data
  bool get isSyncingMasterData => _isSyncingMasterData;

  /// Master data sync progress (0.0 - 1.0)
  double get masterDataSyncProgress => _masterDataSyncProgress;

  /// Current master data sync status message
  String? get masterDataSyncStatus => _masterDataSyncStatus;

  /// Whether there are pending items to sync
  bool get hasPendingSync => _pendingSyncCount > 0;

  /// Whether there are failed sync items
  bool get hasFailedSync => _failedSyncCount > 0;

  /// Get database service
  DatabaseService? get database => _databaseService;

  /// Get sync service
  SyncService? get syncService => _syncService;

  /// Whether the app is in offline mode
  bool get isOfflineMode => _connectivityProvider.isOffline;

  /// Whether the app is online
  bool get isOnline => _connectivityProvider.isOnline;

  /// How long the oldest unsynced record has been waiting, or null when
  /// nothing is queued. Shown on the lockout screen so it reads as "22h
  /// unsynced" rather than just a bare item count.
  Duration? get oldestPendingAge => _oldestPendingSyncTime == null
      ? null
      : DateTime.now().difference(_oldestPendingSyncTime!);

  /// True once something has sat unsynced past lockoutThreshold -- see
  /// MyApp's MaterialApp.builder, which is what actually blocks the UI on
  /// this. A live computation off oldestPendingAge rather than a cached
  /// bool, so it flips the instant the clock crosses the threshold even if
  /// nothing else about the sync state has changed since the last check.
  bool get isLockedOut {
    final age = oldestPendingAge;
    return age != null && age >= lockoutThreshold;
  }

  /// The admin's own choice on this device (Settings screen), independent
  /// of whether hasOfflineMode let the feature initialize at all.
  bool get userOfflineModeEnabled => _userOfflineModeEnabled;

  /// Whether a new sale/receiving/expense should actually be queued
  /// locally when there's no connection. False either because this client
  /// flavor was never initialized for offline use (_isInitialized is only
  /// ever true when hasOfflineMode let initialize() run -- see main.dart),
  /// or because the admin switched it off here. Screens check this one
  /// getter rather than hasOfflineMode and the toggle separately.
  bool get canQueueOffline => _isInitialized && _userOfflineModeEnabled;

  /// Load the admin's saved choice -- called from initialize(), so it's
  /// ready by the time any screen asks canQueueOffline.
  Future<void> _loadUserOfflineModeSetting() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      _userOfflineModeEnabled = prefs.getBool(_userEnabledPrefsKey) ?? true;
    } catch (e) {
      debugPrint('OfflineProvider: Could not load offline-mode setting - $e');
    }
  }

  /// Settings screen calls this. Deliberately does not touch anything
  /// already queued -- turning this off stops new items from being
  /// queued, it does not abandon or delete ones already waiting.
  Future<void> setUserOfflineModeEnabled(bool enabled) async {
    _userOfflineModeEnabled = enabled;
    notifyListeners();
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool(_userEnabledPrefsKey, enabled);
    } catch (e) {
      debugPrint('OfflineProvider: Could not save offline-mode setting - $e');
    }
  }

  OfflineProvider({
    required ConnectivityProvider connectivityProvider,
    required ApiService apiService,
  })  : _connectivityProvider = connectivityProvider,
        _apiService = apiService {
    // Listen to connectivity changes
    _connectivityProvider.addListener(_onConnectivityChanged);

    // notifyListeners() otherwise only fires on a sync event (item synced,
    // connectivity change, manual trigger) -- without this, a device sitting
    // idle and offline would never actually cross into lockout on screen
    // until something else happened to wake the provider up.
    _lockoutCheckTimer = Timer.periodic(const Duration(minutes: 1), (_) {
      if (_isInitialized) _updateSyncCounts();
    });
  }

  /// Initialize offline mode for a client
  Future<void> initialize(String clientId) async {
    if (_isInitialized && _currentClientId == clientId) {
      debugPrint('OfflineProvider: Already initialized for client $clientId');
      return;
    }

    debugPrint('OfflineProvider: Initializing for client $clientId...');

    await _loadUserOfflineModeSetting();

    // Close existing database if switching clients
    if (_currentClientId != null && _currentClientId != clientId) {
      await _databaseService?.closeDatabase();
      _syncService?.dispose();
    }

    _currentClientId = clientId;

    // Initialize database
    _databaseService = DatabaseService.instance;
    await _databaseService!.initDatabase(clientId);

    // Initialize sync service
    _syncService = SyncService.getInstance(
      dbService: _databaseService!,
      apiService: _apiService,
    );

    // Set up sync callbacks
    _syncService!.onSyncStatusChanged = _onSyncStatusChanged;
    _syncService!.onSyncCountChanged = _onSyncCountChanged;
    _syncService!.onItemSynced = _onItemSynced;

    await _syncService!.initialize();

    // Update counts
    await _updateSyncCounts();

    _isInitialized = true;
    notifyListeners();

    debugPrint('OfflineProvider: Initialized successfully');

    // Only sync master data if online AND data is stale (older than 24 hours) or first time
    if (_connectivityProvider.isOnline) {
      // Push whatever's left in the queue from a previous offline session.
      // _onConnectivityChanged() (below) is the other trigger for this, but
      // it only fires on a later transition -- if the app launches already
      // online (the common case: close it offline, reopen once back on
      // WiFi), that listener was attached after ConnectivityProvider's own
      // startup check already fired, so no transition event follows and
      // queued sales/receivings/etc. would otherwise sit untouched until a
      // manual "Sync Now" or some later real connectivity flap.
      unawaited(_syncService?.syncAll());

      final shouldSync = await _shouldSyncMasterData();
      if (shouldSync) {
        // Not awaited, same as the queue/history syncs above and below --
        // this one downloads the whole catalogue (items in pages of 100,
        // plus customers/suppliers/...), which is the slow part. Awaiting
        // it here blocked initialize() itself, which SplashScreen in turn
        // awaits before it will navigate past the splash -- so every cold
        // start sat on a plain spinner for the full download instead of
        // reaching Login/Dashboard immediately and showing real progress
        // there via OfflineIndicator's masterDataSyncProgress.
        unawaited(syncMasterData());
      } else {
        debugPrint('OfflineProvider: Master data is fresh, skipping sync');
      }

      // History cache: a full backfill the first time (empty cache), an
      // incremental catch-up on every later app start -- never re-pulls
      // what's already there, so this is cheap after the first run no
      // matter how much history exists by then.
      unawaited(syncSalesHistory());
      unawaited(syncReceivingsHistory());
      unawaited(syncExpensesHistory());
      unawaited(syncNfcCards());
    }
  }

  /// Pull every sales-list row not already cached, oldest page first, into
  /// sales_history_cache for offline Sales History browsing. Incremental:
  /// starts from the latest sale_time already cached (or the beginning of
  /// time on a first run) rather than re-downloading the whole history on
  /// every call. The history endpoints are summary-only (no line items --
  /// see api/Sales.php::index()), so this only ever caches what the Sales
  /// History list itself shows; viewing one sale's full detail still needs
  /// a live call, same as it always has.
  Future<void> syncSalesHistory() async {
    if (!_isInitialized ||
        _databaseService == null ||
        !_connectivityProvider.isOnline) return;

    try {
      final latest = await _databaseService!.getLatestCachedSaleTime();
      // A day of overlap with what's cached: upsert-by-sale_id makes
      // re-fetching the boundary day harmless, and this is cheaper than
      // tracking "has this exact second been seen" precision.
      final startDate = latest == null
          ? null
          : DateTime.parse(latest)
              .subtract(const Duration(days: 1))
              .toIso8601String()
              .substring(0, 10);
      final endDate = DateTime.now().toIso8601String().substring(0, 10);

      const pageSize = 200;
      const maxPages = 500; // 100k sales -- a safety cap, not an expected size
      var offset = 0;
      for (var page = 0; page < maxPages; page++) {
        final response = await _apiService.getSales(
          startDate: startDate ?? '2000-01-01',
          endDate: endDate,
          limit: pageSize,
          offset: offset,
        );
        if (!response.isSuccess || response.data == null) break;

        final rows = (response.data!['sales'] as List?) ?? [];
        if (rows.isEmpty) break;

        await _databaseService!
            .upsertSalesHistory(rows.cast<Map<String, dynamic>>());
        debugPrint(
            'OfflineProvider: Cached ${rows.length} sales history rows (offset $offset)');

        if (rows.length < pageSize) break;
        offset += pageSize;
      }
    } catch (e) {
      debugPrint('OfflineProvider: syncSalesHistory failed - $e');
    }
  }

  /// Same as syncSalesHistory(), for Receivings List.
  Future<void> syncReceivingsHistory() async {
    if (!_isInitialized ||
        _databaseService == null ||
        !_connectivityProvider.isOnline) return;

    try {
      final latest = await _databaseService!.getLatestCachedReceivingTime();
      // Same full-backfill-on-first-run default as syncSalesHistory() --
      // passing null here instead would make api_service.dart's
      // getReceivings() omit start_date from the request entirely, and
      // whatever default range the endpoint falls back to for an absent
      // start_date (very plausibly something narrower than "everything")
      // would silently undercut the "full history on first run" promise.
      final startDate = latest == null
          ? '2000-01-01'
          : DateTime.parse(latest)
              .subtract(const Duration(days: 1))
              .toIso8601String()
              .substring(0, 10);
      final endDate = DateTime.now().toIso8601String().substring(0, 10);

      const pageSize = 200;
      const maxPages = 500;
      var offset = 0;
      for (var page = 0; page < maxPages; page++) {
        final response = await _apiService.getReceivings(
          startDate: startDate,
          endDate: endDate,
          limit: pageSize,
          offset: offset,
        );
        if (!response.isSuccess || response.data == null) break;

        final rows = (response.data!['receivings'] as List?) ?? [];
        if (rows.isEmpty) break;

        await _databaseService!
            .upsertReceivingsHistory(rows.cast<Map<String, dynamic>>());
        debugPrint(
            'OfflineProvider: Cached ${rows.length} receivings history rows (offset $offset)');

        if (rows.length < pageSize) break;
        offset += pageSize;
      }
    } catch (e) {
      debugPrint('OfflineProvider: syncReceivingsHistory failed - $e');
    }
  }

  /// Same incremental shape as syncSalesHistory(), for Expenses History.
  /// getExpenses() returns typed Expense objects (not raw JSON), so each
  /// page is flattened to the cache's columns here rather than cast.
  Future<void> syncExpensesHistory() async {
    if (!_isInitialized ||
        _databaseService == null ||
        !_connectivityProvider.isOnline) return;

    try {
      final latest = await _databaseService!.getLatestCachedExpenseDate();
      final startDate = latest == null
          ? '2000-01-01'
          : DateTime.parse(latest)
              .subtract(const Duration(days: 1))
              .toIso8601String()
              .substring(0, 10);
      final endDate = DateTime.now().toIso8601String().substring(0, 10);

      const pageSize = 50;
      const maxPages = 500;
      var offset = 0;
      for (var page = 0; page < maxPages; page++) {
        final response = await _apiService.getExpenses(
          startDate: startDate,
          endDate: endDate,
          limit: pageSize,
          offset: offset,
        );
        if (!response.isSuccess || response.data == null) break;

        final expenses = response.data!;
        if (expenses.isEmpty) break;

        final rows = expenses
            .map((e) => {
                  'expense_id': e.expenseId,
                  'date': e.date,
                  'amount': e.amount,
                  'tax_amount': e.taxAmount,
                  'payment_type': e.paymentType,
                  'description': e.description,
                  'category_id': e.category?.id,
                  'category_name': e.category?.name,
                  'supervisor_id': e.supervisor?.id,
                  'supervisor_name': e.supervisor?.name,
                  'stock_location_id': e.location?.id,
                })
            .toList();

        await _databaseService!.upsertExpensesHistory(rows);
        debugPrint(
            'OfflineProvider: Cached ${rows.length} expenses history rows (offset $offset)');

        if (expenses.length < pageSize) break;
        offset += pageSize;
      }
    } catch (e) {
      debugPrint('OfflineProvider: syncExpensesHistory failed - $e');
    }
  }

  /// Read cached expenses back as Expense objects, same shape the live API
  /// returns -- the nested category/supervisor/location objects only carry
  /// id+name, matching what expenses_screen.dart's list view actually reads.
  Future<List<Expense>> getOfflineExpensesHistory({
    String? startDate,
    String? endDate,
    int? locationId,
  }) async {
    if (_databaseService == null) return [];

    final rows = await _databaseService!.getCachedExpensesHistory(
      startDate: startDate,
      endDate: endDate,
      locationId: locationId,
    );

    return rows.map((row) {
      return Expense(
        expenseId: row['expense_id'] as int,
        date: row['date'] as String,
        amount: (row['amount'] as num?)?.toDouble() ?? 0,
        taxAmount: (row['tax_amount'] as num?)?.toDouble() ?? 0,
        paymentType: row['payment_type'] as String? ?? '',
        description: row['description'] as String? ?? '',
        category: row['category_id'] != null
            ? ExpenseCategory.fromJson({
                'id': row['category_id'],
                'name': row['category_name'],
              })
            : null,
        supervisor: row['supervisor_id'] != null
            ? ExpenseSupervisor.fromJson({
                'id': row['supervisor_id'],
                'name': row['supervisor_name'],
              })
            : null,
      );
    }).toList();
  }

  /// Pull every NFC card (same shape nfc_cards_screen.dart's list shows)
  /// into the offline cache. Full-replace, same reasoning as syncing
  /// supervisor credits -- this is the complete list every time.
  Future<void> syncNfcCards() async {
    if (!_isInitialized ||
        _databaseService == null ||
        !_connectivityProvider.isOnline) return;

    try {
      final allCards = <CustomerCard>[];
      const pageSize = 100;
      const maxPages = 100;
      var offset = 0;
      for (var page = 0; page < maxPages; page++) {
        final response =
            await _apiService.getAllCustomerCards(limit: pageSize, offset: offset);
        if (!response.isSuccess || response.data == null) break;

        final cards = response.data!;
        if (cards.isEmpty) break;
        allCards.addAll(cards);

        if (cards.length < pageSize) break;
        offset += pageSize;
      }

      final rows = allCards
          .map((c) => {
                'id': c.id,
                'customer_id': c.customerId,
                'card_uid': c.cardUid,
                'card_type': c.cardType,
                'is_active': c.isActive,
                'customer_name': c.customerName,
                'customer_phone': c.customerPhone,
                'company_name': c.companyName,
                'balance': c.balance,
                'total_deposited': c.totalDeposited,
                'total_spent': c.totalSpent,
              })
          .toList();

      await _databaseService!.replaceNfcCards(rows);
      await _databaseService!.updateLastSyncTimestamp('nfc_cards');
    } catch (e) {
      debugPrint('OfflineProvider: syncNfcCards failed - $e');
    }
  }

  /// Read cached NFC cards back as CustomerCard objects.
  Future<List<CustomerCard>> getOfflineNfcCards() async {
    if (_databaseService == null) return [];

    final rows = await _databaseService!.getCachedNfcCards();
    return rows
        .map((row) => CustomerCard(
              id: row['id'] as int?,
              customerId: row['customer_id'] as int,
              cardUid: row['card_uid'] as String? ?? '',
              cardType: row['card_type'] as String? ?? 'nfc',
              isActive: (row['is_active'] as int?) == 1,
              customerName: row['customer_name'] as String?,
              customerPhone: row['customer_phone'] as String?,
              companyName: row['company_name'] as String?,
              balance: (row['balance'] as num?)?.toDouble() ?? 0,
              totalDeposited: (row['total_deposited'] as num?)?.toDouble() ?? 0,
              totalSpent: (row['total_spent'] as num?)?.toDouble() ?? 0,
            ))
        .toList();
  }

  /// Cache one supervisor's customer-credit rows after a successful online
  /// load -- unlike the other caches above, this one is populated on-demand
  /// by the screen itself rather than a background sync, since which
  /// supervisors get drilled into varies per user and isn't worth
  /// pre-fetching for all of them in syncMasterData().
  Future<void> cacheSupervisorCustomerCredits(
      int supervisorId, List<CustomerCredit> customers) async {
    if (_databaseService == null) return;

    final rows = customers
        .map((c) => {
              'customer_id': c.customerId,
              'first_name': c.firstName,
              'last_name': c.lastName,
              'phone': c.phone,
              'credit': c.credit,
              'debit': c.debit,
              'balance': c.balance,
            })
        .toList();

    await _databaseService!.replaceSupervisorCustomerCredits(supervisorId, rows);
  }

  /// Read one supervisor's customer-credit rows from the offline cache,
  /// rebuilding the same response shape the live API returns.
  Future<SupervisorCustomersResponse> getOfflineSupervisorCustomerCredits(
    int supervisorId, {
    required String supervisorName,
  }) async {
    if (_databaseService == null) {
      return SupervisorCustomersResponse(
        supervisorId: supervisorId,
        supervisorName: supervisorName,
        customers: [],
        summary: CustomerCreditsSummary(
            totalCredit: 0, totalDebit: 0, totalBalance: 0, customerCount: 0),
      );
    }

    final rows =
        await _databaseService!.getCachedSupervisorCustomerCredits(supervisorId);
    final customers = rows
        .map((row) => CustomerCredit(
              customerId: row['customer_id'] as int,
              firstName: row['first_name'] as String? ?? '',
              lastName: row['last_name'] as String? ?? '',
              phone: row['phone'] as String? ?? '',
              credit: (row['credit'] as num?)?.toDouble() ?? 0,
              debit: (row['debit'] as num?)?.toDouble() ?? 0,
              balance: (row['balance'] as num?)?.toDouble() ?? 0,
            ))
        .toList();

    final totalCredit = customers.fold<double>(0, (sum, c) => sum + c.credit);
    final totalDebit = customers.fold<double>(0, (sum, c) => sum + c.debit);
    final totalBalance = customers.fold<double>(0, (sum, c) => sum + c.balance);

    return SupervisorCustomersResponse(
      supervisorId: supervisorId,
      supervisorName: supervisorName,
      customers: customers,
      summary: CustomerCreditsSummary(
        totalCredit: totalCredit,
        totalDebit: totalDebit,
        totalBalance: totalBalance,
        customerCount: customers.length,
      ),
    );
  }

  /// Check if master data needs syncing (older than 24 hours or never synced)
  ///
  /// Checks 'items' and 'customers' specifically, not just one -- each
  /// _sync*() step only records its own timestamp once its API call
  /// actually succeeds, and syncMasterData() runs them in sequence, so
  /// losing connectivity partway through (a real case hit during testing:
  /// WiFi dropped right after suppliers/categories synced but before
  /// items/customers got their turn) leaves some tables fresh and others
  /// never-synced. Checking only 'items' missed that -- the one that
  /// happened to go first, or already succeeded from an earlier run,
  /// masked the others still being empty.
  Future<bool> _shouldSyncMasterData() async {
    if (_databaseService == null) return true;

    try {
      final lastSync = await _databaseService!.getLastSyncTimestamp('items');
      final lastCustomerSync =
          await _databaseService!.getLastSyncTimestamp('customers');
      if (lastSync == null || lastCustomerSync == null) {
        debugPrint('OfflineProvider: No previous sync found, will sync');
        return true; // Never synced (or only partially synced)
      }

      final lastSyncTime = DateTime.parse(lastSync);
      final hoursSinceSync = DateTime.now().difference(lastSyncTime).inHours;
      debugPrint('OfflineProvider: Last sync was $hoursSinceSync hours ago');

      // Sync if older than 24 hours
      return hoursSinceSync >= 24;
    } catch (e) {
      debugPrint('OfflineProvider: Error checking sync time - $e');
      return true; // Sync on error
    }
  }

  /// Handle connectivity changes
  void _onConnectivityChanged() {
    debugPrint(
        'OfflineProvider: Connectivity changed - Online: ${_connectivityProvider.isOnline}');

    if (_connectivityProvider.isOnline && _isInitialized) {
      // Trigger sync when coming back online
      _syncService?.syncAll();
      // Catch up on history too -- incremental from whatever's already
      // cached, not a full re-pull (see syncSalesHistory()'s own doc).
      syncSalesHistory();
      syncReceivingsHistory();
      syncExpensesHistory();
      syncNfcCards();
      // Master data (items/customers/suppliers/...) was previously only
      // ever refreshed inside initialize()'s own online check -- an app
      // that launches offline (common: no signal at open, regained later)
      // would go a full session, or until the next cold start while online,
      // without ever pulling it. _shouldSyncMasterData() keeps this cheap
      // (first-time or >24h stale only), same gate initialize() uses.
      _shouldSyncMasterData().then((shouldSync) {
        if (shouldSync) {
          syncMasterData();
        }
      });
    }

    notifyListeners();
  }

  /// Handle sync status changes
  void _onSyncStatusChanged(SyncStatus status) {
    _isSyncing = status == SyncStatus.syncing;

    if (status == SyncStatus.completed) {
      _lastSyncTime = DateTime.now();
      _lastSyncError = null;
    } else if (status == SyncStatus.failed) {
      _lastSyncError = 'Sync failed';
    }

    notifyListeners();
  }

  /// Handle sync count changes
  void _onSyncCountChanged(int pending, int failed) {
    // Goes through _updateSyncCounts() (re-deriving from the DB, including
    // oldestPendingSyncTime) rather than setting _pendingSyncCount/
    // _failedSyncCount from the callback's own params directly -- those
    // alone used to leave the 24h lockout screen showing "sync required"
    // with 0 pending/failed right after a successful sync, since nothing
    // here ever refreshed the timestamp isLockedOut is computed from. It
    // self-corrected on the next 1-minute timer tick, but there is no
    // reason to make the user wait for that when a sync just happened.
    _updateSyncCounts();
  }

  /// Handle individual item sync
  void _onItemSynced(SyncResult result) {
    debugPrint(
        'OfflineProvider: Item synced - ${result.entityType} ${result.entityId}: ${result.success}');
    _updateSyncCounts();
  }

  /// Update sync counts
  Future<void> _updateSyncCounts() async {
    if (_databaseService != null) {
      final counts = await _databaseService!.getSyncQueueCounts();
      _pendingSyncCount = counts['pending'] ?? 0;
      _failedSyncCount = counts['failed'] ?? 0;
      _oldestPendingSyncTime =
          await _databaseService!.getOldestPendingSyncTime();
      notifyListeners();
    }
  }

  /// Sync master data from server (items, customers, etc.)
  Future<void> syncMasterData({bool force = false}) async {
    if (!_isInitialized || _databaseService == null) {
      debugPrint('OfflineProvider: Cannot sync master data - not initialized');
      return;
    }

    if (!_connectivityProvider.isOnline) {
      debugPrint('OfflineProvider: Cannot sync master data - offline');
      return;
    }

    if (_isSyncingMasterData && !force) {
      debugPrint('OfflineProvider: Already syncing master data');
      return;
    }

    _isSyncingMasterData = true;
    _masterDataSyncProgress = 0.0;
    _masterDataSyncStatus = 'Starting sync...';
    notifyListeners();

    try {
      debugPrint('OfflineProvider: Starting master data sync...');

      // Sync stock locations
      _masterDataSyncStatus = 'Syncing stock locations...';
      _masterDataSyncProgress = 0.1;
      notifyListeners();
      await _syncStockLocations();

      // Sync items
      _masterDataSyncStatus = 'Syncing items...';
      _masterDataSyncProgress = 0.3;
      notifyListeners();
      await _syncItems();

      // Sync customers
      _masterDataSyncStatus = 'Syncing customers...';
      _masterDataSyncProgress = 0.5;
      notifyListeners();
      await _syncCustomers();

      // Sync suppliers
      _masterDataSyncStatus = 'Syncing suppliers...';
      _masterDataSyncProgress = 0.6;
      notifyListeners();
      await _syncSuppliers();

      // Sync expense categories
      _masterDataSyncStatus = 'Syncing expense categories...';
      _masterDataSyncProgress = 0.7;
      notifyListeners();
      await _syncExpenseCategories();

      // Sync one-time discounts
      _masterDataSyncStatus = 'Syncing discounts...';
      _masterDataSyncProgress = 0.8;
      notifyListeners();
      await _syncOneTimeDiscounts();

      // Sync quantity offers
      _masterDataSyncStatus = 'Syncing offers...';
      _masterDataSyncProgress = 0.9;
      notifyListeners();
      await _syncQuantityOffers();

      // Sync supervisor credits (Credits/Supervisor Credits screen)
      _masterDataSyncStatus = 'Syncing credits...';
      _masterDataSyncProgress = 0.95;
      notifyListeners();
      await _syncSupervisorCredits();

      _masterDataSyncStatus = 'Sync complete';
      _masterDataSyncProgress = 1.0;
      _lastSyncTime = DateTime.now();

      debugPrint('OfflineProvider: Master data sync completed');
    } catch (e) {
      debugPrint('OfflineProvider: Master data sync failed - $e');
      _masterDataSyncStatus = 'Sync failed: $e';
      _lastSyncError = e.toString();
    } finally {
      _isSyncingMasterData = false;
      notifyListeners();
    }
  }

  /// Sync stock locations
  Future<void> _syncStockLocations() async {
    try {
      final response = await _apiService.getAllStockLocations();
      if (response.isSuccess && response.data != null) {
        final locations = response.data!
            .map((l) => {
                  'location_id': l.locationId,
                  'location_name': l.locationName,
                  'deleted': l.deleted ? 1 : 0,
                })
            .toList();

        await _databaseService!.saveStockLocations(locations);
        await _databaseService!.updateLastSyncTimestamp('stock_locations');
      }
    } catch (e) {
      debugPrint('OfflineProvider: Failed to sync stock locations - $e');
    }
  }

  /// Sync items
  Future<void> _syncItems() async {
    try {
      // Get items in batches
      int offset = 0;
      const limit = 100;
      bool hasMore = true;

      while (hasMore) {
        final response = await _apiService.getItems(
          limit: limit,
          offset: offset,
        );

        if (response.isSuccess &&
            response.data != null &&
            response.data!.isNotEmpty) {
          final items = response.data!
              .map((item) => {
                    'item_id': item.itemId,
                    'name': item.name,
                    'category': item.category,
                    'supplier_id': item.supplierId,
                    'item_number': item.itemNumber,
                    'description': item.description,
                    'cost_price': item.costPrice,
                    'unit_price': item.unitPrice,
                    'reorder_level': item.reorderLevel,
                    'stock_type': item.stockType,
                    'item_type': item.itemType,
                    'is_serialized': item.isSerialized ? 1 : 0,
                    'discount_limit': item.discountLimit,
                    'tax1_name': item.tax1Name,
                    'tax1_percent': item.tax1Percent,
                    'tax2_name': item.tax2Name,
                    'tax2_percent': item.tax2Percent,
                    'dormant': 0,
                    'is_deleted': 0,
                  })
              .toList();

          await _databaseService!.saveItems(items);

          // Save quantities
          final quantities = <Map<String, dynamic>>[];
          for (final item in response.data!) {
            if (item.quantityByLocation != null) {
              for (final entry in item.quantityByLocation!.entries) {
                quantities.add({
                  'item_id': item.itemId,
                  'location_id': entry.key,
                  'quantity': entry.value,
                });
              }
            }
          }

          if (quantities.isNotEmpty) {
            await _databaseService!.saveItemQuantities(quantities);
          }

          offset += limit;
          hasMore = response.data!.length >= limit;
        } else {
          hasMore = false;
        }
      }

      await _databaseService!.updateLastSyncTimestamp('items');
    } catch (e) {
      debugPrint('OfflineProvider: Failed to sync items - $e');
    }
  }

  /// Sync customers
  Future<void> _syncCustomers() async {
    try {
      int offset = 0;
      const limit = 100;
      bool hasMore = true;

      while (hasMore) {
        final response = await _apiService.getCustomers(
          limit: limit,
          offset: offset,
        );

        if (response.isSuccess &&
            response.data != null &&
            response.data!.isNotEmpty) {
          final customers = response.data!
              .map((c) => {
                    'person_id': c.personId,
                    'first_name': c.firstName,
                    'last_name': c.lastName,
                    'phone_number': c.phoneNumber,
                    'email': c.email,
                    'address1': c.address1,
                    'address2': c.address2,
                    'city': c.city,
                    'company_name': c.companyName,
                    'discount_percent': c.discount,
                    'discount_type': c.discountType,
                    'is_allowed_credit': c.isAllowedCredit ? 1 : 0,
                    'credit_limit': c.creditLimit,
                    'balance': c.balance,
                    'taxable': c.taxable ? 1 : 0,
                    'dormant': c.dormant == 'DORMANT' ? 1 : 0,
                  })
              .toList();

          await _databaseService!.saveCustomers(customers);

          offset += limit;
          hasMore = response.data!.length >= limit;
        } else {
          hasMore = false;
        }
      }

      await _databaseService!.updateLastSyncTimestamp('customers');
    } catch (e) {
      debugPrint('OfflineProvider: Failed to sync customers - $e');
    }
  }

  /// Sync suppliers
  Future<void> _syncSuppliers() async {
    try {
      final response = await _apiService.getSuppliers();
      if (response.isSuccess && response.data != null) {
        final suppliers = response.data!
            .map((s) => {
                  'person_id': s.supplierId,
                  'first_name': s.firstName,
                  'last_name': s.lastName,
                  'phone_number': s.phoneNumber,
                  'email': s.email,
                  'company_name': s.companyName,
                  'agency_name': s.agencyName,
                  'account_number': s.accountNumber,
                  'deleted': 0,
                })
            .toList();

        await _databaseService!.saveSuppliers(suppliers);
        await _databaseService!.updateLastSyncTimestamp('suppliers');
      }
    } catch (e) {
      debugPrint('OfflineProvider: Failed to sync suppliers - $e');
    }
  }

  /// Sync supervisor credits (tenant-wide, not location-filtered -- the
  /// Credits screen itself applies the Leruma single-location filter
  /// client-side via getOfflineSupervisorCredits()).
  Future<void> _syncSupervisorCredits() async {
    try {
      final response = await _apiService.getSupervisorCredits();
      if (response.isSuccess && response.data != null) {
        final supervisors = response.data!.supervisors
            .map((s) => {
                  'supervisor_id': s.supervisorId,
                  'name': s.name,
                  'phone': s.phone,
                  'credit': s.credit,
                  'debit': s.debit,
                  'balance': s.balance,
                })
            .toList();

        await _databaseService!.replaceSupervisorCredits(supervisors);
        await _databaseService!.updateLastSyncTimestamp('supervisor_credits');
      }
    } catch (e) {
      debugPrint('OfflineProvider: Failed to sync supervisor credits - $e');
    }
  }

  /// Read supervisor credits from the offline cache, rebuilding the same
  /// response shape the live API returns (summary computed client-side
  /// from the cached rows rather than stored separately, so it can't drift).
  Future<SupervisorCreditsResponse> getOfflineSupervisorCredits() async {
    if (_databaseService == null) {
      return SupervisorCreditsResponse(
        supervisors: [],
        summary: CreditsSummary(
            totalCredit: 0, totalDebit: 0, totalBalance: 0, supervisorCount: 0),
      );
    }

    final rows = await _databaseService!.getCachedSupervisorCredits();
    final supervisors = rows
        .map((row) => SupervisorCredit(
              supervisorId: row['supervisor_id'] as int,
              name: row['name'] as String? ?? '',
              phone: row['phone'] as String? ?? '',
              credit: (row['credit'] as num?)?.toDouble() ?? 0,
              debit: (row['debit'] as num?)?.toDouble() ?? 0,
              balance: (row['balance'] as num?)?.toDouble() ?? 0,
            ))
        .toList();

    final totalCredit = supervisors.fold<double>(0, (sum, s) => sum + s.credit);
    final totalDebit = supervisors.fold<double>(0, (sum, s) => sum + s.debit);
    final totalBalance = supervisors.fold<double>(0, (sum, s) => sum + s.balance);

    return SupervisorCreditsResponse(
      supervisors: supervisors,
      summary: CreditsSummary(
        totalCredit: totalCredit,
        totalDebit: totalDebit,
        totalBalance: totalBalance,
        supervisorCount: supervisors.length,
      ),
    );
  }

  /// Cache a read-only JSON snapshot under its own key -- for Approvals
  /// queues and parametric Reports/BI screens, whose shapes vary too much
  /// (nested line items, dynamic filters, {requests, total} wrappers) for
  /// one typed table each. The caller encodes/decodes its own model; this
  /// is just where the resulting text is written, same spirit as
  /// replaceSupervisorCredits() but for the general case. Called from the
  /// screen itself right after a successful online fetch (not a periodic
  /// background sync), so the cache is always exactly what that screen
  /// last actually showed -- appropriate for data that changes far more
  /// often than items/customers/etc.
  Future<void> cacheSnapshot(String cacheKey, String responseJson) async {
    if (_databaseService == null) return;
    try {
      await _databaseService!.saveSnapshot(cacheKey, responseJson);
    } catch (e) {
      debugPrint('OfflineProvider: Failed to cache snapshot ($cacheKey) - $e');
    }
  }

  /// Raw JSON text last cached under this key, or null if there's nothing
  /// to fall back to yet (e.g. this screen has never been opened online).
  Future<String?> getSnapshot(String cacheKey) async {
    if (_databaseService == null) return null;
    try {
      return await _databaseService!.getSnapshot(cacheKey);
    } catch (e) {
      debugPrint('OfflineProvider: Failed to read snapshot ($cacheKey) - $e');
      return null;
    }
  }

  /// Sync expense categories
  Future<void> _syncExpenseCategories() async {
    try {
      final response = await _apiService.getExpenseCategories();
      if (response.isSuccess && response.data != null) {
        final categories = response.data!
            .map((c) => {
                  'expense_category_id': c.id,
                  'category_name': c.name,
                  'category_description': c.description ?? '',
                  'deleted': 0,
                })
            .toList();

        await _databaseService!.saveExpenseCategories(categories);
        await _databaseService!.updateLastSyncTimestamp('expense_categories');
      }
    } catch (e) {
      debugPrint('OfflineProvider: Failed to sync expense categories - $e');
    }
  }

  /// Sync one-time discounts
  Future<void> _syncOneTimeDiscounts() async {
    // One-time discounts are fetched on-demand per customer/item
    // This is just updating the timestamp
    await _databaseService!.updateLastSyncTimestamp('one_time_discounts');
  }

  /// Sync quantity offers
  Future<void> _syncQuantityOffers() async {
    try {
      // Get stock locations first to sync offers for all locations
      final locationsResponse = await _apiService.getAllStockLocations();
      if (!locationsResponse.isSuccess || locationsResponse.data == null) {
        debugPrint(
            'OfflineProvider: No stock locations available for syncing offers');
        return;
      }

      final allOffers = <Map<String, dynamic>>[];

      for (final location in locationsResponse.data!) {
        final response =
            await _apiService.getActiveOffers(locationId: location.locationId);
        if (response.isSuccess && response.data != null) {
          for (final o in response.data!.offers) {
            allOffers.add({
              'offer_id': o.offerId,
              'item_id': o.itemId,
              'stock_location_id': o.stockLocationId ?? location.locationId,
              'buy_quantity': o.purchaseQuantity,
              'reward_type': 'free', // Default type for quantity offers
              'reward_item_id': null,
              'reward_quantity': o.rewardQuantity,
              'reward_discount_percent': null,
              'valid_from': o.startDate,
              'valid_to': o.endDate,
              'is_active': 1,
            });
          }
        }
      }

      if (allOffers.isNotEmpty) {
        await _databaseService!.saveItemQuantityOffers(allOffers);
      }
      await _databaseService!.updateLastSyncTimestamp('item_quantity_offers');
    } catch (e) {
      debugPrint('OfflineProvider: Failed to sync quantity offers - $e');
    }
  }

  /// Trigger manual sync
  Future<bool> triggerSync() async {
    if (!_isInitialized || _syncService == null) {
      return false;
    }

    return await _syncService!.triggerSync();
  }

  /// Retry failed sync items
  Future<void> retryFailedSync() async {
    if (!_isInitialized || _syncService == null) {
      return;
    }

    await _syncService!.retryFailedItems();
  }

  /// Get database statistics
  Future<Map<String, dynamic>> getStats() async {
    if (!_isInitialized || _databaseService == null) {
      return {};
    }

    final dbStats = await _databaseService!.getDatabaseStats();
    final syncStats = await _syncService?.getSyncStats() ?? {};

    return {
      'is_online': _connectivityProvider.isOnline,
      'connection_type': _connectivityProvider.connectionTypeString,
      'pending_sync': _pendingSyncCount,
      'failed_sync': _failedSyncCount,
      'last_sync': _lastSyncTime?.toIso8601String(),
      'database': dbStats,
      'sync': syncStats,
    };
  }

  // =====================================================
  // OFFLINE DATA RETRIEVAL METHODS
  // =====================================================

  /// Expenses/cash submissions/banking entries created offline and not yet
  /// synced -- so their list screens can show what was just entered instead
  /// of appearing empty until the real sync completes (sales/receivings
  /// don't need this: they show in Sales History/Receivings List once
  /// synced, and are a bigger, already-scoped history cache).
  Future<List<Map<String, dynamic>>> getUnsyncedExpenses(
      {int? stockLocationId}) async {
    if (_databaseService == null) return [];
    try {
      return await _databaseService!
          .getLocalUnsyncedExpenses(stockLocationId: stockLocationId);
    } catch (e) {
      debugPrint('OfflineProvider: Error getting unsynced expenses - $e');
      return [];
    }
  }

  Future<List<Map<String, dynamic>>> getUnsyncedCashSubmissions(
      {int? locationId}) async {
    if (_databaseService == null) return [];
    try {
      return await _databaseService!
          .getLocalUnsyncedCashSubmissions(locationId: locationId);
    } catch (e) {
      debugPrint(
          'OfflineProvider: Error getting unsynced cash submissions - $e');
      return [];
    }
  }

  Future<List<Map<String, dynamic>>> getUnsyncedBanking(
      {int? stockLocationId}) async {
    if (_databaseService == null) return [];
    try {
      return await _databaseService!
          .getLocalUnsyncedBanking(stockLocationId: stockLocationId);
    } catch (e) {
      debugPrint('OfflineProvider: Error getting unsynced banking - $e');
      return [];
    }
  }

  Future<List<Map<String, dynamic>>> getUnsyncedSales(
      {int? stockLocationId}) async {
    if (_databaseService == null) return [];
    try {
      return await _databaseService!
          .getLocalUnsyncedSales(stockLocationId: stockLocationId);
    } catch (e) {
      debugPrint('OfflineProvider: Error getting unsynced sales - $e');
      return [];
    }
  }

  Future<List<Map<String, dynamic>>> getPendingSaleItems(
      int localSaleId) async {
    if (_databaseService == null) return [];
    try {
      return await _databaseService!.getLocalSaleItems(localSaleId);
    } catch (e) {
      debugPrint('OfflineProvider: Error getting pending sale items - $e');
      return [];
    }
  }

  Future<List<Map<String, dynamic>>> getUnsyncedReceivings(
      {int? stockLocationId}) async {
    if (_databaseService == null) return [];
    try {
      return await _databaseService!
          .getLocalUnsyncedReceivings(stockLocationId: stockLocationId);
    } catch (e) {
      debugPrint('OfflineProvider: Error getting unsynced receivings - $e');
      return [];
    }
  }

  /// Breakdown of the bare "Pending Sync" count by entity type, for the
  /// Sync Status sheet's detail view.
  Future<Map<String, int>> getPendingSyncBreakdown(
      {bool failedOnly = false}) async {
    if (_databaseService == null) return {};
    try {
      return await _databaseService!
          .getPendingSyncCountsByType(failedOnly: failedOnly);
    } catch (e) {
      debugPrint('OfflineProvider: Error getting pending sync breakdown - $e');
      return {};
    }
  }

  /// Get items from local database (for offline use)
  Future<List<Map<String, dynamic>>> getOfflineItems({
    int? locationId,
    String? search,
    int limit = 50,
  }) async {
    if (_databaseService == null) {
      debugPrint('OfflineProvider: Database not initialized');
      return [];
    }

    try {
      final items = await _databaseService!.getItemsWithQuantities(
        locationId: locationId,
        search: search,
        limit: limit,
      );
      debugPrint('📦 Loaded ${items.length} items from offline database');
      return items;
    } catch (e) {
      debugPrint('OfflineProvider: Error getting offline items - $e');
      return [];
    }
  }

  /// Get customers from local database (for offline use)
  Future<List<Map<String, dynamic>>> getOfflineCustomers({
    String? search,
    int limit = 50,
  }) async {
    if (_databaseService == null) {
      debugPrint('OfflineProvider: Database not initialized');
      return [];
    }

    try {
      final customers = await _databaseService!.getCustomers(
        search: search,
        limit: limit,
      );
      debugPrint(
          '👥 Loaded ${customers.length} customers from offline database');
      return customers;
    } catch (e) {
      debugPrint('OfflineProvider: Error getting offline customers - $e');
      return [];
    }
  }

  /// Get expense categories from local database (for offline use)
  Future<List<Map<String, dynamic>>> getOfflineExpenseCategories() async {
    if (_databaseService == null) {
      debugPrint('OfflineProvider: Database not initialized');
      return [];
    }

    try {
      final categories = await _databaseService!.getExpenseCategories();
      debugPrint(
          '🏷️ Loaded ${categories.length} expense categories from offline database');
      return categories;
    } catch (e) {
      debugPrint(
          'OfflineProvider: Error getting offline expense categories - $e');
      return [];
    }
  }

  /// Get suppliers from local database (for offline use)
  Future<List<Map<String, dynamic>>> getOfflineSuppliers({
    String? search,
  }) async {
    if (_databaseService == null) {
      debugPrint('OfflineProvider: Database not initialized');
      return [];
    }

    try {
      final suppliers = await _databaseService!.getSuppliers(search: search);
      debugPrint(
          '🚚 Loaded ${suppliers.length} suppliers from offline database');
      return suppliers;
    } catch (e) {
      debugPrint('OfflineProvider: Error getting offline suppliers - $e');
      return [];
    }
  }

  /// Save a completed checkout's Sale (the same model the online path builds
  /// via SaleProvider.createSale()) to the local database for later sync.
  /// This is the inverse of SyncService._convertLocalSaleToModel() -- the
  /// column names here must keep matching what that method reads back, or a
  /// sale saved offline will fail to sync once connectivity returns.
  Future<int?> createOfflineSaleFromModel(Sale sale) async {
    final items = sale.items ?? [];
    // Same "sale-level location = first item's location" rule
    // Sale.toCreateJson() uses for the online path, kept consistent so an
    // offline sale reports from the same location once synced.
    final stockLocationId = items
        .map((i) => i.stockLocationId)
        .firstWhere((id) => id != null, orElse: () => null);

    final saleMap = <String, dynamic>{
      if (sale.customerId != null) 'customer_id': sale.customerId,
      'employee_id': sale.employeeId,
      'sale_time': sale.saleTime,
      'sale_status': sale.saleStatus,
      'sale_type': sale.saleType,
      if (sale.comment != null && sale.comment!.isNotEmpty)
        'comment': sale.comment,
      'subtotal': sale.subtotal,
      'tax_total': sale.taxTotal,
      'total': sale.total,
      if (stockLocationId != null) 'stock_location_id': stockLocationId,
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
              if (i.stockLocationId != null) 'item_location': i.stockLocationId,
              if (i.description != null) 'description': i.description,
              if (i.serialNumber != null) 'serialnumber': i.serialNumber,
              if (i.quantityOfferId != null)
                'quantity_offer_id': i.quantityOfferId,
              'quantity_offer_free': i.quantityOfferFree ? 1 : 0,
              if (i.parentLine != null) 'parent_line': i.parentLine,
            })
        .toList();

    final paymentMaps = (sale.payments ?? [])
        .map((p) => <String, dynamic>{
              'payment_type': p.paymentType,
              'payment_amount': p.amount,
            })
        .toList();

    final localId = await createOfflineSale(saleMap, itemMaps, paymentMaps);

    // Deduct the sold quantity from the cached stock immediately -- without
    // this, a second offline sale of the same item during the same outage
    // would still see the pre-sale quantity (updateItemQuantity() existed
    // but nothing called it), risking overselling past what's actually on
    // the shelf before the first sale even reaches the server.
    if (localId != null) {
      for (final item in items) {
        final locationId = item.stockLocationId ?? stockLocationId;
        if (locationId == null) continue;
        try {
          await _databaseService!
              .updateItemQuantity(item.itemId, locationId, -item.quantity);
        } catch (e) {
          debugPrint(
              'OfflineProvider: Could not deduct local stock for item ${item.itemId} - $e');
        }
      }
    }

    return localId;
  }

  /// Create a sale offline (saves to local database for later sync)
  Future<int?> createOfflineSale(
      Map<String, dynamic> sale,
      List<Map<String, dynamic>> items,
      List<Map<String, dynamic>> payments) async {
    if (_databaseService == null) {
      debugPrint('OfflineProvider: Database not initialized');
      return null;
    }

    try {
      final saleId =
          await _databaseService!.createLocalSale(sale, items, payments);
      debugPrint('💾 Sale saved offline with local ID: $saleId');
      await _updateSyncCounts();
      notifyListeners();
      return saleId;
    } catch (e) {
      debugPrint('OfflineProvider: Error creating offline sale - $e');
      return null;
    }
  }

  /// Save a completed receiving's Receiving model (the same model the
  /// online path builds in new_receiving_screen.dart) to the local database
  /// for later sync. Inverse of SyncService._convertLocalReceivingToModel()
  /// -- column names here must keep matching what that method reads back.
  Future<int?> createOfflineReceivingFromModel(
      Receiving receiving, int employeeId) async {
    if (_databaseService == null) {
      debugPrint('OfflineProvider: Database not initialized');
      return null;
    }

    final total = receiving.items
        .fold<double>(0, (sum, i) => sum + (i.quantity * i.costPrice));

    final receivingMap = <String, dynamic>{
      'supplier_id': receiving.supplierId,
      'employee_id': receiving.employeeId ?? employeeId,
      'receiving_time': DateTime.now().toIso8601String(),
      'payment_type': receiving.paymentType,
      if (receiving.reference != null && receiving.reference!.isNotEmpty)
        'reference': receiving.reference,
      if (receiving.comment != null && receiving.comment!.isNotEmpty)
        'comment': receiving.comment,
      'stock_location_id': receiving.stockLocation,
      'mode': receiving.mode,
      if (receiving.stockSource != null) 'stock_source': receiving.stockSource,
      if (receiving.stockDestination != null)
        'stock_destination': receiving.stockDestination,
      'total': total,
    };

    final itemMaps = receiving.items
        .map((i) => <String, dynamic>{
              'item_id': i.itemId,
              'item_name': i.itemName,
              'quantity_purchased': i.quantity,
              'item_cost_price': i.costPrice,
              'item_unit_price': i.unitPrice,
              'item_location': i.itemLocation,
            })
        .toList();

    try {
      final localId =
          await _databaseService!.createLocalReceiving(receivingMap, itemMaps);
      debugPrint('💾 Receiving saved offline with local ID: $localId');

      // Add the received quantity to the cached stock immediately -- the
      // mirror of createOfflineSaleFromModel()'s deduction, for the same
      // reason: a second offline receiving/sale of the same item in one
      // outage must see this one's effect, not the pre-receiving quantity.
      for (final item in receiving.items) {
        try {
          await _databaseService!.updateItemQuantity(
              item.itemId, item.itemLocation, item.quantity);
        } catch (e) {
          debugPrint(
              'OfflineProvider: Could not add local stock for item ${item.itemId} - $e');
        }
      }

      await _updateSyncCounts();
      notifyListeners();
      return localId;
    } catch (e) {
      debugPrint('OfflineProvider: Error creating offline receiving - $e');
      return null;
    }
  }

  /// Save a new expense's ExpenseFormData (the same model the online path
  /// builds in expenses_screen.dart) to the local database for later sync.
  /// Edits to an EXISTING (server-side) expense are not covered -- there is
  /// no local copy of that record to edit against, only ever a new one to
  /// queue for creation.
  Future<int?> createOfflineExpenseFromModel(
      ExpenseFormData formData, int employeeId) async {
    if (_databaseService == null) {
      debugPrint('OfflineProvider: Database not initialized');
      return null;
    }

    final expenseMap = <String, dynamic>{
      'amount': formData.amount,
      'tax_amount': formData.taxAmount,
      if (formData.description.isNotEmpty) 'description': formData.description,
      'date': formData.date,
      'employee_id': formData.employeeId ?? employeeId,
      if (formData.categoryId != null)
        'expense_category_id': formData.categoryId,
      'payment_type': formData.paymentType,
      if (formData.stockLocationId != null)
        'stock_location_id': formData.stockLocationId,
      if (formData.supplierTaxCode != null &&
          formData.supplierTaxCode!.isNotEmpty)
        'supplier_tax_code': formData.supplierTaxCode,
    };

    try {
      final localId = await _databaseService!.createLocalExpense(expenseMap);
      debugPrint('💾 Expense saved offline with local ID: $localId');
      await _updateSyncCounts();
      notifyListeners();
      return localId;
    } catch (e) {
      debugPrint('OfflineProvider: Error creating offline expense - $e');
      return null;
    }
  }

  /// Save a new cash submission offline. Edits to an EXISTING (server-side)
  /// submission are not covered -- same reasoning as expenses: only ever a
  /// new one to queue for creation, never a local copy of one to edit.
  Future<int?> createOfflineCashSubmissionFromModel({
    required double amount,
    required String date,
    required int supervisorId,
    int? stockLocationId,
    required int employeeId,
  }) async {
    if (_databaseService == null) {
      debugPrint('OfflineProvider: Database not initialized');
      return null;
    }

    final submissionMap = <String, dynamic>{
      'submission_date': date,
      'employee_id': employeeId,
      'supervisor_id': supervisorId,
      if (stockLocationId != null) 'location_id': stockLocationId,
      'amount': amount,
    };

    try {
      final localId =
          await _databaseService!.createLocalCashSubmission(submissionMap);
      debugPrint('💾 Cash submission saved offline with local ID: $localId');
      await _updateSyncCounts();
      notifyListeners();
      return localId;
    } catch (e) {
      debugPrint(
          'OfflineProvider: Error creating offline cash submission - $e');
      return null;
    }
  }

  /// Save a new banking deposit's BankingCreate (the same model the online
  /// path builds in new_banking_screen.dart) offline. Edits to an EXISTING
  /// (server-side) deposit are not covered -- same reasoning as expenses/
  /// cash submissions: only ever a new one to queue for creation.
  Future<int?> createOfflineBankingFromModel(
      BankingCreate banking, int employeeId) async {
    if (_databaseService == null) {
      debugPrint('OfflineProvider: Database not initialized');
      return null;
    }

    final bankingMap = <String, dynamic>{
      'date': banking.date,
      'amount': banking.amount,
      'bank_name': banking.bankName,
      'depositor': banking.depositor,
      'supervisor_id': banking.supervisorId,
      if (banking.stockLocationId != null)
        'stock_location_id': banking.stockLocationId,
      if (banking.picFile != null) 'pic_file': banking.picFile,
      'employee_id': employeeId,
    };

    try {
      final localId = await _databaseService!.createLocalBanking(bankingMap);
      debugPrint('💾 Banking saved offline with local ID: $localId');
      await _updateSyncCounts();
      notifyListeners();
      return localId;
    } catch (e) {
      debugPrint('OfflineProvider: Error creating offline banking - $e');
      return null;
    }
  }

  /// Check if offline database has data
  Future<bool> hasOfflineData() async {
    if (_databaseService == null) return false;

    try {
      final items = await _databaseService!.getItemsWithQuantities(limit: 1);
      return items.isNotEmpty;
    } catch (e) {
      return false;
    }
  }

  /// Clear all offline data
  Future<void> clearOfflineData() async {
    if (_databaseService != null) {
      await _databaseService!.clearSyncedData();
      await _updateSyncCounts();
    }
  }

  /// Close and cleanup
  Future<void> close() async {
    debugPrint('OfflineProvider: Closing...');

    _syncService?.dispose();
    await _databaseService?.closeDatabase();

    _isInitialized = false;
    _currentClientId = null;
    _databaseService = null;
    _syncService = null;

    notifyListeners();
  }

  @override
  void dispose() {
    _lockoutCheckTimer?.cancel();
    _connectivityProvider.removeListener(_onConnectivityChanged);
    close();
    super.dispose();
  }
}
