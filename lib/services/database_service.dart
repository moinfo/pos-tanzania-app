import 'dart:io' show Platform;
import 'package:sqflite/sqflite.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:path/path.dart';
import 'package:flutter/foundation.dart';

/// Database service for offline data storage
/// Handles all SQLite operations for the POS Tanzania mobile app
class DatabaseService {
  static DatabaseService? _instance;
  static Database? _database;

  // Database version - increment when schema changes
  static const int _databaseVersion = 8;

  // Private constructor for singleton
  DatabaseService._() {
    // sqflite only ships Android/iOS/macOS native backends; Windows and
    // Linux need the FFI (sqlite3-backed) factory instead, or every
    // openDatabase/getDatabasesPath call throws MissingPluginException.
    if (Platform.isWindows || Platform.isLinux) {
      sqfliteFfiInit();
      databaseFactory = databaseFactoryFfi;
    }
  }

  /// Get singleton instance
  static DatabaseService get instance {
    _instance ??= DatabaseService._();
    return _instance!;
  }

  /// Get database name based on client ID
  static String getDatabaseName(String clientId) {
    return 'pos_${clientId.toLowerCase().replaceAll(' ', '_')}_offline.db';
  }

  /// Initialize database for a specific client
  Future<Database> initDatabase(String clientId) async {
    if (_database != null) {
      return _database!;
    }

    final dbPath = await getDatabasesPath();
    final path = join(dbPath, getDatabaseName(clientId));

    debugPrint('DatabaseService: Initializing database at $path');

    _database = await openDatabase(
      path,
      version: _databaseVersion,
      onCreate: _onCreate,
      onUpgrade: _onUpgrade,
    );

    return _database!;
  }

  /// Get current database instance
  Database? get database => _database;

  /// Check if database is initialized
  bool get isInitialized => _database != null;

  /// Close database (call when switching clients)
  Future<void> closeDatabase() async {
    if (_database != null) {
      await _database!.close();
      _database = null;
      debugPrint('DatabaseService: Database closed');
    }
  }

  /// Create all tables
  Future<void> _onCreate(Database db, int version) async {
    debugPrint('DatabaseService: Creating database schema (version $version)');

    // Create tables in batch for better performance
    final batch = db.batch();

    // =====================================================
    // MASTER DATA TABLES (Synced from Server - Read Only)
    // =====================================================

    // People (Base for customers, employees, suppliers)
    batch.execute('''
      CREATE TABLE people (
        person_id INTEGER PRIMARY KEY,
        first_name TEXT,
        last_name TEXT,
        phone_number TEXT,
        email TEXT,
        address1 TEXT,
        address2 TEXT,
        city TEXT,
        state TEXT,
        zip TEXT,
        country TEXT,
        comments TEXT,
        credit_limit REAL DEFAULT 0,
        one_time_credit_limit REAL DEFAULT 0,
        supervisor_id INTEGER,
        last_synced_at TEXT,
        created_at TEXT DEFAULT CURRENT_TIMESTAMP
      )
    ''');

    // Customers
    batch.execute('''
      CREATE TABLE customers (
        person_id INTEGER PRIMARY KEY,
        company_name TEXT,
        account_number TEXT,
        taxable INTEGER DEFAULT 1,
        discount_percent REAL DEFAULT 0,
        discount_type INTEGER DEFAULT 1,
        package_id INTEGER,
        points REAL DEFAULT 0,
        is_boda_boda INTEGER DEFAULT 0,
        one_time_credit INTEGER DEFAULT 0,
        dormant INTEGER DEFAULT 0,
        is_allowed_credit INTEGER DEFAULT 0,
        credit_limit REAL DEFAULT 0,
        balance REAL DEFAULT 0,
        bad_debtor INTEGER DEFAULT 0,
        last_synced_at TEXT,
        FOREIGN KEY (person_id) REFERENCES people(person_id)
      )
    ''');

    // Employees (cached for reference)
    batch.execute('''
      CREATE TABLE employees (
        person_id INTEGER PRIMARY KEY,
        username TEXT,
        language TEXT DEFAULT 'english',
        language_code TEXT DEFAULT 'en',
        deleted INTEGER DEFAULT 0,
        last_synced_at TEXT,
        FOREIGN KEY (person_id) REFERENCES people(person_id)
      )
    ''');

    // Customer Cards (NFC cards linked to customers)
    batch.execute('''
      CREATE TABLE customer_cards (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        server_card_id INTEGER,
        customer_id INTEGER NOT NULL,
        card_uid TEXT NOT NULL UNIQUE,
        card_type TEXT DEFAULT 'nfc',
        is_active INTEGER DEFAULT 1,
        last_synced_at TEXT,
        created_at TEXT DEFAULT CURRENT_TIMESTAMP,
        updated_at TEXT DEFAULT CURRENT_TIMESTAMP,
        FOREIGN KEY (customer_id) REFERENCES customers(person_id)
      )
    ''');

    // Supervisors
    batch.execute('''
      CREATE TABLE supervisors (
        supervisor_id INTEGER PRIMARY KEY,
        person_id INTEGER NOT NULL,
        last_synced_at TEXT,
        FOREIGN KEY (person_id) REFERENCES people(person_id)
      )
    ''');

    // Suppliers
    batch.execute('''
      CREATE TABLE suppliers (
        person_id INTEGER PRIMARY KEY,
        company_name TEXT,
        agency_name TEXT,
        account_number TEXT,
        deleted INTEGER DEFAULT 0,
        last_synced_at TEXT,
        FOREIGN KEY (person_id) REFERENCES people(person_id)
      )
    ''');

    // Items
    batch.execute('''
      CREATE TABLE items (
        item_id INTEGER PRIMARY KEY,
        name TEXT NOT NULL,
        category TEXT,
        supplier_id INTEGER,
        item_number TEXT,
        description TEXT,
        cost_price REAL DEFAULT 0,
        unit_price REAL DEFAULT 0,
        reorder_level REAL DEFAULT 0,
        receiving_quantity REAL DEFAULT 1,
        stock_type TEXT DEFAULT 'N/A',
        item_type INTEGER DEFAULT 0,
        is_serialized INTEGER DEFAULT 0,
        discount_limit REAL DEFAULT 100,
        tax1_name TEXT,
        tax1_percent REAL DEFAULT 0,
        tax2_name TEXT,
        tax2_percent REAL DEFAULT 0,
        custom1 TEXT,
        custom2 TEXT,
        custom3 TEXT,
        custom4 TEXT,
        custom5 TEXT,
        custom6 TEXT,
        custom7 TEXT,
        custom8 TEXT,
        custom9 TEXT,
        custom10 TEXT,
        arrange INTEGER DEFAULT 0,
        dormant INTEGER DEFAULT 0,
        is_deleted INTEGER DEFAULT 0,
        last_synced_at TEXT,
        created_at TEXT DEFAULT CURRENT_TIMESTAMP
      )
    ''');

    // Item Quantities by Location
    batch.execute('''
      CREATE TABLE item_quantities (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        item_id INTEGER NOT NULL,
        location_id INTEGER NOT NULL,
        quantity REAL DEFAULT 0,
        last_synced_at TEXT,
        UNIQUE(item_id, location_id),
        FOREIGN KEY (item_id) REFERENCES items(item_id)
      )
    ''');

    // Item Taxes
    batch.execute('''
      CREATE TABLE items_taxes (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        item_id INTEGER NOT NULL,
        name TEXT,
        percent REAL DEFAULT 0,
        tax_type INTEGER DEFAULT 0,
        cascade_tax INTEGER DEFAULT 0,
        cascade_sequence INTEGER DEFAULT 0,
        tax_category_id INTEGER,
        jurisdiction_id INTEGER,
        FOREIGN KEY (item_id) REFERENCES items(item_id)
      )
    ''');

    // Stock Locations
    batch.execute('''
      CREATE TABLE stock_locations (
        location_id INTEGER PRIMARY KEY,
        location_name TEXT NOT NULL,
        deleted INTEGER DEFAULT 0,
        last_synced_at TEXT
      )
    ''');

    // Expense Categories
    batch.execute('''
      CREATE TABLE expense_categories (
        expense_category_id INTEGER PRIMARY KEY,
        category_name TEXT NOT NULL,
        category_description TEXT,
        deleted INTEGER DEFAULT 0,
        last_synced_at TEXT
      )
    ''');

    // Tax Categories
    batch.execute('''
      CREATE TABLE tax_categories (
        tax_category_id INTEGER PRIMARY KEY,
        tax_category TEXT NOT NULL,
        tax_group_sequence INTEGER DEFAULT 0,
        deleted INTEGER DEFAULT 0,
        last_synced_at TEXT
      )
    ''');

    // Tax Codes
    batch.execute('''
      CREATE TABLE tax_codes (
        tax_code_id INTEGER PRIMARY KEY,
        tax_code TEXT,
        tax_code_name TEXT,
        city TEXT,
        state TEXT,
        deleted INTEGER DEFAULT 0,
        last_synced_at TEXT
      )
    ''');

    // =====================================================
    // TRANSACTIONAL TABLES (Created Locally, Synced to Server)
    // =====================================================

    // Sales
    batch.execute('''
      CREATE TABLE sales (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        server_sale_id INTEGER,
        customer_id INTEGER,
        employee_id INTEGER NOT NULL,
        sale_time TEXT NOT NULL,
        invoice_number TEXT,
        quote_number TEXT,
        work_order_number TEXT,
        sale_status INTEGER DEFAULT 0,
        sale_type INTEGER DEFAULT 0,
        dinner_table_id INTEGER,
        comment TEXT,
        subtotal REAL DEFAULT 0,
        tax_total REAL DEFAULT 0,
        total REAL DEFAULT 0,
        amount_tendered REAL DEFAULT 0,
        amount_change REAL DEFAULT 0,
        stock_location_id INTEGER,
        sync_status INTEGER DEFAULT 0,
        sync_error TEXT,
        sync_timestamp TEXT,
        created_at TEXT DEFAULT CURRENT_TIMESTAMP,
        updated_at TEXT DEFAULT CURRENT_TIMESTAMP
      )
    ''');

    // Sale Items
    batch.execute('''
      CREATE TABLE sale_items (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        sale_id INTEGER NOT NULL,
        item_id INTEGER NOT NULL,
        item_name TEXT,
        line INTEGER DEFAULT 0,
        quantity_purchased REAL NOT NULL,
        item_cost_price REAL DEFAULT 0,
        item_unit_price REAL NOT NULL,
        discount REAL DEFAULT 0,
        discount_type INTEGER DEFAULT 1,
        discount_limit REAL DEFAULT 100,
        item_location INTEGER,
        print_option INTEGER DEFAULT 0,
        description TEXT,
        serialnumber TEXT,
        quantity_offer_id INTEGER,
        quantity_offer_free REAL DEFAULT 0,
        parent_line INTEGER,
        one_time_discount_id INTEGER,
        FOREIGN KEY (sale_id) REFERENCES sales(id) ON DELETE CASCADE
      )
    ''');

    // Sale Item Taxes
    batch.execute('''
      CREATE TABLE sale_items_taxes (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        sale_item_id INTEGER NOT NULL,
        tax_name TEXT,
        percent REAL DEFAULT 0,
        tax_type INTEGER DEFAULT 0,
        cascade_tax INTEGER DEFAULT 0,
        cascade_sequence INTEGER DEFAULT 0,
        item_tax_amount REAL DEFAULT 0,
        tax_category_id INTEGER,
        jurisdiction_id INTEGER,
        FOREIGN KEY (sale_item_id) REFERENCES sale_items(id) ON DELETE CASCADE
      )
    ''');

    // Sale Payments
    batch.execute('''
      CREATE TABLE sale_payments (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        sale_id INTEGER NOT NULL,
        payment_type TEXT NOT NULL,
        payment_amount REAL NOT NULL,
        cash_refund REAL DEFAULT 0,
        transportation_cost REAL DEFAULT 0,
        employee_id INTEGER,
        stock_location_id INTEGER,
        payment_time TEXT,
        FOREIGN KEY (sale_id) REFERENCES sales(id) ON DELETE CASCADE
      )
    ''');

    // Sale Taxes
    batch.execute('''
      CREATE TABLE sale_taxes (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        sale_id INTEGER NOT NULL,
        tax_type TEXT,
        tax_group TEXT,
        sale_tax_basis REAL DEFAULT 0,
        sale_tax_amount REAL DEFAULT 0,
        tax_rate REAL DEFAULT 0,
        sales_tax_code TEXT,
        rounding_code INTEGER DEFAULT 0,
        FOREIGN KEY (sale_id) REFERENCES sales(id) ON DELETE CASCADE
      )
    ''');

    // Expenses
    batch.execute('''
      CREATE TABLE expenses (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        server_expense_id INTEGER,
        supplier_id INTEGER,
        amount REAL NOT NULL,
        tax_amount REAL DEFAULT 0,
        description TEXT,
        date TEXT NOT NULL,
        employee_id INTEGER NOT NULL,
        expense_category_id INTEGER,
        category_name TEXT,
        payment_type TEXT,
        stock_location_id INTEGER,
        supplier_name TEXT,
        supplier_tax_code TEXT,
        deleted INTEGER DEFAULT 0,
        sync_status INTEGER DEFAULT 0,
        sync_error TEXT,
        sync_timestamp TEXT,
        created_at TEXT DEFAULT CURRENT_TIMESTAMP
      )
    ''');

    // Receivings
    batch.execute('''
      CREATE TABLE receivings (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        server_receiving_id INTEGER,
        supplier_id INTEGER,
        employee_id INTEGER NOT NULL,
        receiving_time TEXT NOT NULL,
        payment_type TEXT,
        reference TEXT,
        comment TEXT,
        stock_location_id INTEGER,
        mode TEXT DEFAULT 'receive',
        stock_source INTEGER,
        stock_destination INTEGER,
        total REAL DEFAULT 0,
        sync_status INTEGER DEFAULT 0,
        sync_error TEXT,
        sync_timestamp TEXT,
        created_at TEXT DEFAULT CURRENT_TIMESTAMP
      )
    ''');

    // Receiving Items
    batch.execute('''
      CREATE TABLE receiving_items (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        receiving_id INTEGER NOT NULL,
        item_id INTEGER NOT NULL,
        item_name TEXT,
        quantity_purchased REAL NOT NULL,
        item_cost_price REAL NOT NULL,
        item_unit_price REAL DEFAULT 0,
        discount_percent REAL DEFAULT 0,
        item_location INTEGER,
        serialnumber TEXT,
        line_total REAL DEFAULT 0,
        FOREIGN KEY (receiving_id) REFERENCES receivings(id) ON DELETE CASCADE
      )
    ''');

    // Banking
    batch.execute('''
      CREATE TABLE banking (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        server_banking_id INTEGER,
        date TEXT NOT NULL,
        amount REAL NOT NULL,
        bank_name TEXT,
        depositor TEXT,
        supervisor_id INTEGER,
        pic_file TEXT,
        reference TEXT,
        description TEXT,
        employee_id INTEGER NOT NULL,
        stock_location_id INTEGER,
        sync_status INTEGER DEFAULT 0,
        sync_error TEXT,
        sync_timestamp TEXT,
        created_at TEXT DEFAULT CURRENT_TIMESTAMP
      )
    ''');

    // Customer Deposits/Withdrawals
    batch.execute('''
      CREATE TABLE customer_deposits (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        server_deposit_id INTEGER,
        customer_id INTEGER NOT NULL,
        amount REAL NOT NULL,
        date TEXT NOT NULL,
        type TEXT NOT NULL,
        reference TEXT,
        comment TEXT,
        employee_id INTEGER NOT NULL,
        stock_location_id INTEGER,
        sync_status INTEGER DEFAULT 0,
        sync_error TEXT,
        sync_timestamp TEXT,
        created_at TEXT DEFAULT CURRENT_TIMESTAMP
      )
    ''');

    // Debits Credits (Customer Balance Transactions)
    batch.execute('''
      CREATE TABLE debits_credits (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        server_id INTEGER,
        client_id INTEGER NOT NULL,
        payment_mode TEXT,
        payment_id INTEGER,
        balance REAL DEFAULT 0,
        dr REAL DEFAULT 0,
        cr REAL DEFAULT 0,
        is_deleted INTEGER DEFAULT 0,
        date TEXT NOT NULL,
        employee_id INTEGER,
        stock_location_id INTEGER,
        sync_status INTEGER DEFAULT 0,
        sync_error TEXT,
        sync_timestamp TEXT,
        created_at TEXT DEFAULT CURRENT_TIMESTAMP
      )
    ''');

    // =====================================================
    // DISCOUNT & OFFER TABLES
    // =====================================================

    // One Time Discounts (Cached + Local Changes)
    batch.execute('''
      CREATE TABLE one_time_discounts (
        discount_id INTEGER PRIMARY KEY,
        document_number TEXT,
        requested_by INTEGER,
        customer_id INTEGER,
        item_id INTEGER,
        stock_location_id INTEGER,
        quantity REAL,
        discount_type INTEGER DEFAULT 1,
        discount_amount REAL,
        reason TEXT,
        valid_date TEXT,
        status TEXT DEFAULT 'pending',
        used_at TEXT,
        used_sale_id INTEGER,
        approved_by INTEGER,
        expires_at TEXT,
        deleted_at TEXT,
        is_local INTEGER DEFAULT 0,
        sync_status INTEGER DEFAULT 1,
        last_synced_at TEXT
      )
    ''');

    // Item Quantity Offers (Cached)
    batch.execute('''
      CREATE TABLE item_quantity_offers (
        offer_id INTEGER PRIMARY KEY,
        item_id INTEGER NOT NULL,
        stock_location_id INTEGER,
        buy_quantity REAL NOT NULL,
        reward_type TEXT,
        reward_item_id INTEGER,
        reward_quantity REAL DEFAULT 0,
        reward_discount_percent REAL DEFAULT 0,
        valid_from TEXT,
        valid_to TEXT,
        is_active INTEGER DEFAULT 1,
        last_synced_at TEXT
      )
    ''');

    // Offer Redemptions (Local + Synced)
    batch.execute('''
      CREATE TABLE offer_redemptions (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        server_redemption_id INTEGER,
        offer_id INTEGER NOT NULL,
        sale_id INTEGER NOT NULL,
        customer_id INTEGER,
        quantity_purchased REAL,
        reward_given TEXT,
        redeemed_at TEXT,
        sync_status INTEGER DEFAULT 0,
        sync_timestamp TEXT,
        FOREIGN KEY (offer_id) REFERENCES item_quantity_offers(offer_id)
      )
    ''');

    // =====================================================
    // REWARDS & POINTS
    // =====================================================

    // Customer Packages (Cached)
    batch.execute('''
      CREATE TABLE customers_packages (
        package_id INTEGER PRIMARY KEY,
        package_name TEXT NOT NULL,
        points_percent REAL DEFAULT 0,
        deleted INTEGER DEFAULT 0,
        last_synced_at TEXT
      )
    ''');

    // Customer Points (Local + Synced)
    batch.execute('''
      CREATE TABLE customers_points (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        server_id INTEGER,
        person_id INTEGER NOT NULL,
        package_id INTEGER,
        sale_id INTEGER,
        points_earned REAL DEFAULT 0,
        sync_status INTEGER DEFAULT 0,
        sync_timestamp TEXT
      )
    ''');

    // =====================================================
    // TRANSACTIONS MODULE (Wakala/SIM/Cash/Bank Basis)
    // =====================================================

    // Cash Basis Categories
    batch.execute('''
      CREATE TABLE cash_basis_categories (
        category_id INTEGER PRIMARY KEY,
        category_name TEXT NOT NULL,
        type TEXT,
        last_synced_at TEXT
      )
    ''');

    // Cash Basis Transactions
    batch.execute('''
      CREATE TABLE cash_basis_transactions (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        server_id INTEGER,
        category_id INTEGER NOT NULL,
        amount REAL NOT NULL,
        date TEXT NOT NULL,
        description TEXT,
        employee_id INTEGER,
        location_id INTEGER,
        sync_status INTEGER DEFAULT 0,
        sync_error TEXT,
        sync_timestamp TEXT,
        created_at TEXT DEFAULT CURRENT_TIMESTAMP
      )
    ''');

    // Bank Basis Categories
    batch.execute('''
      CREATE TABLE bank_basis_categories (
        category_id INTEGER PRIMARY KEY,
        category_name TEXT NOT NULL,
        type TEXT,
        last_synced_at TEXT
      )
    ''');

    // Bank Basis Transactions
    batch.execute('''
      CREATE TABLE bank_basis_transactions (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        server_id INTEGER,
        category_id INTEGER NOT NULL,
        amount REAL NOT NULL,
        date TEXT NOT NULL,
        description TEXT,
        employee_id INTEGER,
        location_id INTEGER,
        sync_status INTEGER DEFAULT 0,
        sync_error TEXT,
        sync_timestamp TEXT,
        created_at TEXT DEFAULT CURRENT_TIMESTAMP
      )
    ''');

    // SIMs
    batch.execute('''
      CREATE TABLE sims (
        sim_id INTEGER PRIMARY KEY,
        sim_number TEXT NOT NULL,
        network TEXT,
        status TEXT DEFAULT 'active',
        location_id INTEGER,
        last_synced_at TEXT
      )
    ''');

    // Wakala Transactions
    batch.execute('''
      CREATE TABLE wakala_transactions (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        server_wakala_id INTEGER,
        sim_id INTEGER NOT NULL,
        transaction_type TEXT,
        amount REAL NOT NULL,
        float_before REAL DEFAULT 0,
        float_after REAL DEFAULT 0,
        date TEXT NOT NULL,
        employee_id INTEGER,
        sync_status INTEGER DEFAULT 0,
        sync_error TEXT,
        sync_timestamp TEXT,
        created_at TEXT DEFAULT CURRENT_TIMESTAMP
      )
    ''');

    // =====================================================
    // Z-REPORTS & CASH SUBMISSIONS
    // =====================================================

    // Z-Reports
    batch.execute('''
      CREATE TABLE zreports (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        server_zreport_id INTEGER,
        report_date TEXT NOT NULL,
        employee_id INTEGER NOT NULL,
        location_id INTEGER,
        opening_float REAL DEFAULT 0,
        closing_float REAL DEFAULT 0,
        total_sales REAL DEFAULT 0,
        total_cash REAL DEFAULT 0,
        total_card REAL DEFAULT 0,
        total_credit REAL DEFAULT 0,
        total_expenses REAL DEFAULT 0,
        total_banking REAL DEFAULT 0,
        comment TEXT,
        sync_status INTEGER DEFAULT 0,
        sync_error TEXT,
        sync_timestamp TEXT,
        created_at TEXT DEFAULT CURRENT_TIMESTAMP
      )
    ''');

    // Cash Submissions
    batch.execute('''
      CREATE TABLE cash_submissions (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        server_submission_id INTEGER,
        submission_date TEXT NOT NULL,
        employee_id INTEGER NOT NULL,
        supervisor_id INTEGER,
        location_id INTEGER,
        amount REAL NOT NULL,
        reference TEXT,
        comment TEXT,
        status TEXT DEFAULT 'pending',
        sync_status INTEGER DEFAULT 0,
        sync_error TEXT,
        sync_timestamp TEXT,
        created_at TEXT DEFAULT CURRENT_TIMESTAMP
      )
    ''');

    // Profit Submissions
    batch.execute('''
      CREATE TABLE profit_submissions (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        server_id INTEGER,
        submission_date TEXT NOT NULL,
        employee_id INTEGER NOT NULL,
        location_id INTEGER,
        amount REAL NOT NULL,
        comment TEXT,
        sync_status INTEGER DEFAULT 0,
        sync_error TEXT,
        sync_timestamp TEXT,
        created_at TEXT DEFAULT CURRENT_TIMESTAMP
      )
    ''');

    // =====================================================
    // SYNC MANAGEMENT
    // =====================================================

    // Sync Queue
    batch.execute('''
      CREATE TABLE sync_queue (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        entity_type TEXT NOT NULL,
        entity_id INTEGER NOT NULL,
        action TEXT NOT NULL,
        payload TEXT,
        priority INTEGER DEFAULT 0,
        retry_count INTEGER DEFAULT 0,
        max_retries INTEGER DEFAULT 5,
        sync_status INTEGER DEFAULT 0,
        error_message TEXT,
        created_at TEXT DEFAULT CURRENT_TIMESTAMP,
        last_attempted_at TEXT
      )
    ''');

    // Sync Log
    batch.execute('''
      CREATE TABLE sync_log (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        entity_type TEXT NOT NULL,
        entity_id INTEGER,
        server_id INTEGER,
        action TEXT NOT NULL,
        status TEXT NOT NULL,
        message TEXT,
        synced_at TEXT DEFAULT CURRENT_TIMESTAMP
      )
    ''');

    // Last Sync Timestamps (for incremental sync)
    batch.execute('''
      CREATE TABLE sync_timestamps (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        entity_type TEXT NOT NULL UNIQUE,
        last_synced_at TEXT,
        updated_at TEXT DEFAULT CURRENT_TIMESTAMP
      )
    ''');

    // =====================================================
    // HISTORY CACHE (read-only, downloaded FROM the server for offline
    // browsing -- distinct from `sales`/`receivings` above, which hold
    // records created ON this device still waiting to be pushed UP. A
    // sale/receiving can legitimately exist in both: once a locally-created
    // one syncs, the same record also arrives back here on the next history
    // pull. Keyed by the server's own id (not autoincrement) so a repeat
    // pull of an already-cached record is a plain overwrite, not a dupe.
    // Only list-level fields are cached -- the history list endpoints
    // themselves are summary-only (no line items); full detail for an
    // older sale/receiving still needs a live call, same as it always has.
    // =====================================================

    batch.execute('''
      CREATE TABLE sales_history_cache (
        sale_id INTEGER PRIMARY KEY,
        sale_time TEXT NOT NULL,
        customer_id INTEGER,
        customer_name TEXT,
        employee_id INTEGER,
        employee_name TEXT,
        comment TEXT,
        sale_status INTEGER DEFAULT 0,
        sale_type INTEGER DEFAULT 0,
        invoice_number TEXT,
        total_amount REAL DEFAULT 0,
        payment_type TEXT,
        cached_at TEXT DEFAULT CURRENT_TIMESTAMP
      )
    ''');
    batch.execute(
        'CREATE INDEX idx_sales_history_time ON sales_history_cache(sale_time)');

    batch.execute('''
      CREATE TABLE receivings_history_cache (
        receiving_id INTEGER PRIMARY KEY,
        receiving_time TEXT NOT NULL,
        supplier_id INTEGER,
        supplier_name TEXT,
        employee_name TEXT,
        payment_type TEXT,
        reference TEXT,
        total_items INTEGER DEFAULT 0,
        total_cost REAL DEFAULT 0,
        cached_at TEXT DEFAULT CURRENT_TIMESTAMP
      )
    ''');
    batch.execute(
        'CREATE INDEX idx_receivings_history_time ON receivings_history_cache(receiving_time)');

    // Supervisor Credits cache for offline browsing
    batch.execute('''
      CREATE TABLE supervisor_credits_cache (
        supervisor_id INTEGER PRIMARY KEY,
        name TEXT NOT NULL,
        phone TEXT,
        credit REAL DEFAULT 0,
        debit REAL DEFAULT 0,
        balance REAL DEFAULT 0,
        cached_at TEXT DEFAULT CURRENT_TIMESTAMP
      )
    ''');

    // Expenses History cache for offline browsing
    batch.execute('''
      CREATE TABLE expenses_history_cache (
        expense_id INTEGER PRIMARY KEY,
        date TEXT NOT NULL,
        amount REAL DEFAULT 0,
        tax_amount REAL DEFAULT 0,
        payment_type TEXT,
        description TEXT,
        category_id INTEGER,
        category_name TEXT,
        supervisor_id INTEGER,
        supervisor_name TEXT,
        stock_location_id INTEGER,
        cached_at TEXT DEFAULT CURRENT_TIMESTAMP
      )
    ''');
    batch.execute(
        'CREATE INDEX idx_expenses_history_date ON expenses_history_cache(date)');

    // NFC Cards cache for offline browsing
    batch.execute('''
      CREATE TABLE nfc_cards_cache (
        id INTEGER PRIMARY KEY,
        customer_id INTEGER,
        card_uid TEXT,
        card_type TEXT,
        is_active INTEGER DEFAULT 1,
        customer_name TEXT,
        customer_phone TEXT,
        company_name TEXT,
        balance REAL DEFAULT 0,
        total_deposited REAL DEFAULT 0,
        total_spent REAL DEFAULT 0,
        cached_at TEXT DEFAULT CURRENT_TIMESTAMP
      )
    ''');

    // Supervisor->Customers drill-down cache for offline browsing
    batch.execute('''
      CREATE TABLE supervisor_customer_credits_cache (
        supervisor_id INTEGER NOT NULL,
        customer_id INTEGER NOT NULL,
        first_name TEXT,
        last_name TEXT,
        phone TEXT,
        credit REAL DEFAULT 0,
        debit REAL DEFAULT 0,
        balance REAL DEFAULT 0,
        cached_at TEXT DEFAULT CURRENT_TIMESTAMP,
        PRIMARY KEY (supervisor_id, customer_id)
      )
    ''');

    // Generic read-only snapshot cache for Approvals queues and parametric
    // Reports/BI screens -- see the oldVersion < 8 migration block for why.
    batch.execute('''
      CREATE TABLE snapshot_cache (
        cache_key TEXT PRIMARY KEY,
        response_json TEXT NOT NULL,
        cached_at TEXT DEFAULT CURRENT_TIMESTAMP
      )
    ''');

    // =====================================================
    // APP CONFIGURATION
    // =====================================================

    // App Config (Cached from server)
    batch.execute('''
      CREATE TABLE app_config (
        key TEXT PRIMARY KEY,
        value TEXT,
        last_synced_at TEXT
      )
    ''');

    // User Session
    batch.execute('''
      CREATE TABLE user_session (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        user_id INTEGER NOT NULL,
        username TEXT,
        first_name TEXT,
        last_name TEXT,
        token TEXT,
        location_id INTEGER,
        permissions TEXT,
        logged_in_at TEXT,
        client_id TEXT
      )
    ''');

    // =====================================================
    // INDEXES FOR PERFORMANCE
    // =====================================================

    batch.execute('CREATE INDEX idx_items_name ON items(name)');
    batch.execute('CREATE INDEX idx_items_category ON items(category)');
    batch.execute('CREATE INDEX idx_items_supplier ON items(supplier_id)');
    batch.execute(
        'CREATE INDEX idx_item_quantities_location ON item_quantities(location_id)');
    batch.execute(
        'CREATE INDEX idx_item_quantities_item ON item_quantities(item_id)');
    batch.execute('CREATE INDEX idx_people_phone ON people(phone_number)');
    batch.execute(
        'CREATE INDEX idx_people_name ON people(first_name, last_name)');
    batch.execute('CREATE INDEX idx_sales_sync_status ON sales(sync_status)');
    batch.execute('CREATE INDEX idx_sales_date ON sales(sale_time)');
    batch.execute('CREATE INDEX idx_sales_customer ON sales(customer_id)');
    batch.execute('CREATE INDEX idx_sales_employee ON sales(employee_id)');
    batch
        .execute('CREATE INDEX idx_sales_location ON sales(stock_location_id)');
    batch.execute('CREATE INDEX idx_sale_items_sale ON sale_items(sale_id)');
    batch.execute('CREATE INDEX idx_sale_items_item ON sale_items(item_id)');
    batch.execute(
        'CREATE INDEX idx_expenses_sync_status ON expenses(sync_status)');
    batch.execute('CREATE INDEX idx_expenses_date ON expenses(date)');
    batch.execute(
        'CREATE INDEX idx_receivings_sync_status ON receivings(sync_status)');
    batch.execute(
        'CREATE INDEX idx_receivings_supplier ON receivings(supplier_id)');
    batch.execute(
        'CREATE INDEX idx_sync_queue_status ON sync_queue(sync_status)');
    batch.execute(
        'CREATE INDEX idx_sync_queue_entity ON sync_queue(entity_type, entity_id)');
    batch.execute(
        'CREATE INDEX idx_one_time_discounts_customer ON one_time_discounts(customer_id)');
    batch.execute(
        'CREATE INDEX idx_one_time_discounts_item ON one_time_discounts(item_id)');
    batch.execute(
        'CREATE INDEX idx_debits_credits_client ON debits_credits(client_id)');
    batch.execute(
        'CREATE INDEX idx_customer_deposits_customer ON customer_deposits(customer_id)');
    batch.execute(
        'CREATE INDEX idx_customer_cards_uid ON customer_cards(card_uid)');
    batch.execute(
        'CREATE INDEX idx_customer_cards_customer ON customer_cards(customer_id)');

    await batch.commit(noResult: true);

    debugPrint('DatabaseService: Database schema created successfully');
  }

  /// Handle database upgrades
  Future<void> _onUpgrade(Database db, int oldVersion, int newVersion) async {
    debugPrint(
        'DatabaseService: Upgrading database from v$oldVersion to v$newVersion');

    if (oldVersion < 2) {
      // receiving_items had no column for the sell price at all -- an
      // offline receiving could only carry cost_price, silently losing
      // unit_price once synced (SyncService._convertLocalReceivingToModel
      // already defaults it to 0 when absent, which is exactly the loss
      // this adds the column to avoid).
      await db.execute(
          'ALTER TABLE receiving_items ADD COLUMN item_unit_price REAL DEFAULT 0');
    }

    if (oldVersion < 3) {
      // SyncService._syncBanking() has always read bank_name/depositor/
      // supervisor_id off this table (and BankingCreate needs all three to
      // post), but none of the three -- nor pic_file -- existed as columns
      // here. Harmless while nothing wrote local banking rows, but would
      // have silently sent blank bank_name/depositor/supervisor_id once an
      // offline write path existed, which is exactly what's being added
      // alongside this migration.
      await db.execute('ALTER TABLE banking ADD COLUMN bank_name TEXT');
      await db.execute('ALTER TABLE banking ADD COLUMN depositor TEXT');
      await db.execute('ALTER TABLE banking ADD COLUMN supervisor_id INTEGER');
      await db.execute('ALTER TABLE banking ADD COLUMN pic_file TEXT');
    }

    if (oldVersion < 4) {
      // Read-only history cache for offline Sales History / Receivings List
      // browsing -- brand new tables, not present on any earlier version.
      await db.execute('''
        CREATE TABLE IF NOT EXISTS sales_history_cache (
          sale_id INTEGER PRIMARY KEY,
          sale_time TEXT NOT NULL,
          customer_id INTEGER,
          customer_name TEXT,
          employee_id INTEGER,
          employee_name TEXT,
          comment TEXT,
          sale_status INTEGER DEFAULT 0,
          sale_type INTEGER DEFAULT 0,
          invoice_number TEXT,
          total_amount REAL DEFAULT 0,
          payment_type TEXT,
          cached_at TEXT DEFAULT CURRENT_TIMESTAMP
        )
      ''');
      await db.execute(
          'CREATE INDEX IF NOT EXISTS idx_sales_history_time ON sales_history_cache(sale_time)');

      await db.execute('''
        CREATE TABLE IF NOT EXISTS receivings_history_cache (
          receiving_id INTEGER PRIMARY KEY,
          receiving_time TEXT NOT NULL,
          supplier_id INTEGER,
          supplier_name TEXT,
          employee_name TEXT,
          payment_type TEXT,
          reference TEXT,
          total_items INTEGER DEFAULT 0,
          total_cost REAL DEFAULT 0,
          cached_at TEXT DEFAULT CURRENT_TIMESTAMP
        )
      ''');
      await db.execute(
          'CREATE INDEX IF NOT EXISTS idx_receivings_history_time ON receivings_history_cache(receiving_time)');
    }

    if (oldVersion < 5) {
      // Return and requisition support: requisition never has a supplier
      // and a return may not either, but supplier_id was NOT NULL -- SQLite
      // can't drop a column constraint in place, so the table is rebuilt.
      // foreign_keys is never turned on for this database (see _initDatabase),
      // so recreating the parent table mid-migration doesn't disturb the
      // receiving_items rows that reference it by id.
      await db.execute('ALTER TABLE receivings RENAME TO receivings_old');
      await db.execute('''
        CREATE TABLE receivings (
          id INTEGER PRIMARY KEY AUTOINCREMENT,
          server_receiving_id INTEGER,
          supplier_id INTEGER,
          employee_id INTEGER NOT NULL,
          receiving_time TEXT NOT NULL,
          payment_type TEXT,
          reference TEXT,
          comment TEXT,
          stock_location_id INTEGER,
          mode TEXT DEFAULT 'receive',
          stock_source INTEGER,
          stock_destination INTEGER,
          total REAL DEFAULT 0,
          sync_status INTEGER DEFAULT 0,
          sync_error TEXT,
          sync_timestamp TEXT,
          created_at TEXT DEFAULT CURRENT_TIMESTAMP
        )
      ''');
      await db.execute('''
        INSERT INTO receivings (id, server_receiving_id, supplier_id, employee_id, receiving_time,
          payment_type, reference, comment, stock_location_id, total, sync_status, sync_error,
          sync_timestamp, created_at)
        SELECT id, server_receiving_id, supplier_id, employee_id, receiving_time,
          payment_type, reference, comment, stock_location_id, total, sync_status, sync_error,
          sync_timestamp, created_at
        FROM receivings_old
      ''');
      await db.execute('DROP TABLE receivings_old');
    }

    if (oldVersion < 6) {
      // Read-only cache for offline Supervisor Credits browsing, same
      // pattern as sales_history_cache/receivings_history_cache above.
      await db.execute('''
        CREATE TABLE IF NOT EXISTS supervisor_credits_cache (
          supervisor_id INTEGER PRIMARY KEY,
          name TEXT NOT NULL,
          phone TEXT,
          credit REAL DEFAULT 0,
          debit REAL DEFAULT 0,
          balance REAL DEFAULT 0,
          cached_at TEXT DEFAULT CURRENT_TIMESTAMP
        )
      ''');
    }

    if (oldVersion < 7) {
      // Read-only caches for offline Expenses History, NFC Cards, and
      // Supervisor->Customers drill-down browsing.
      await db.execute('''
        CREATE TABLE IF NOT EXISTS expenses_history_cache (
          expense_id INTEGER PRIMARY KEY,
          date TEXT NOT NULL,
          amount REAL DEFAULT 0,
          tax_amount REAL DEFAULT 0,
          payment_type TEXT,
          description TEXT,
          category_id INTEGER,
          category_name TEXT,
          supervisor_id INTEGER,
          supervisor_name TEXT,
          stock_location_id INTEGER,
          cached_at TEXT DEFAULT CURRENT_TIMESTAMP
        )
      ''');
      await db.execute(
          'CREATE INDEX IF NOT EXISTS idx_expenses_history_date ON expenses_history_cache(date)');

      await db.execute('''
        CREATE TABLE IF NOT EXISTS nfc_cards_cache (
          id INTEGER PRIMARY KEY,
          customer_id INTEGER,
          card_uid TEXT,
          card_type TEXT,
          is_active INTEGER DEFAULT 1,
          customer_name TEXT,
          customer_phone TEXT,
          company_name TEXT,
          balance REAL DEFAULT 0,
          total_deposited REAL DEFAULT 0,
          total_spent REAL DEFAULT 0,
          cached_at TEXT DEFAULT CURRENT_TIMESTAMP
        )
      ''');

      await db.execute('''
        CREATE TABLE IF NOT EXISTS supervisor_customer_credits_cache (
          supervisor_id INTEGER NOT NULL,
          customer_id INTEGER NOT NULL,
          first_name TEXT,
          last_name TEXT,
          phone TEXT,
          credit REAL DEFAULT 0,
          debit REAL DEFAULT 0,
          balance REAL DEFAULT 0,
          cached_at TEXT DEFAULT CURRENT_TIMESTAMP,
          PRIMARY KEY (supervisor_id, customer_id)
        )
      ''');
    }

    if (oldVersion < 8) {
      // Generic read-only snapshot cache, one row per named queue/report.
      // Approvals queues (credit sales/debt payments/receivings/items/
      // transfers) and parametric Reports/BI screens don't fit a single
      // typed relational shape each (nested line items, dynamic filters,
      // wrapper {requests, total} responses) -- instead of a bespoke table
      // per screen, the raw successful response is cached as JSON text
      // under a key the screen itself picks (e.g. 'credit_sale_approvals',
      // or a report type + params hash like 'report_sales_2026-01-01_2026-01-31').
      // Written on every successful online fetch (not a periodic sync), so
      // it's always exactly "the last thing this screen actually showed".
      await db.execute('''
        CREATE TABLE IF NOT EXISTS snapshot_cache (
          cache_key TEXT PRIMARY KEY,
          response_json TEXT NOT NULL,
          cached_at TEXT DEFAULT CURRENT_TIMESTAMP
        )
      ''');
    }
  }

  /// Delete database (for testing or reset)
  Future<void> deleteDatabase(String clientId) async {
    await closeDatabase();
    final dbPath = await getDatabasesPath();
    final path = join(dbPath, getDatabaseName(clientId));
    await databaseFactory.deleteDatabase(path);
    debugPrint('DatabaseService: Database deleted at $path');
  }

  /// Get database statistics
  Future<Map<String, int>> getDatabaseStats() async {
    if (_database == null) {
      return {};
    }

    final stats = <String, int>{};
    final tables = [
      'items',
      'customers',
      'suppliers',
      'sales',
      'expenses',
      'receivings',
      'sync_queue',
      'one_time_discounts'
    ];

    for (final table in tables) {
      try {
        final result =
            await _database!.rawQuery('SELECT COUNT(*) as count FROM $table');
        stats[table] = Sqflite.firstIntValue(result) ?? 0;
      } catch (e) {
        stats[table] = 0;
      }
    }

    return stats;
  }

  // =====================================================
  // SYNC STATUS CONSTANTS
  // =====================================================

  static const int syncStatusPending = 0;
  static const int syncStatusSynced = 1;
  static const int syncStatusFailed = 2;

  // =====================================================
  // GENERIC CRUD OPERATIONS
  // =====================================================

  /// Insert a record into a table
  Future<int> insert(String table, Map<String, dynamic> data) async {
    if (_database == null) throw Exception('Database not initialized');
    return await _database!.insert(table, data);
  }

  /// Update a record in a table
  Future<int> update(String table, Map<String, dynamic> data, String where,
      List<dynamic> whereArgs) async {
    if (_database == null) throw Exception('Database not initialized');
    return await _database!
        .update(table, data, where: where, whereArgs: whereArgs);
  }

  /// Delete a record from a table
  Future<int> delete(
      String table, String where, List<dynamic> whereArgs) async {
    if (_database == null) throw Exception('Database not initialized');
    return await _database!.delete(table, where: where, whereArgs: whereArgs);
  }

  /// Query records from a table
  Future<List<Map<String, dynamic>>> query(
    String table, {
    String? where,
    List<dynamic>? whereArgs,
    String? orderBy,
    int? limit,
    int? offset,
  }) async {
    if (_database == null) throw Exception('Database not initialized');
    return await _database!.query(
      table,
      where: where,
      whereArgs: whereArgs,
      orderBy: orderBy,
      limit: limit,
      offset: offset,
    );
  }

  /// Execute raw SQL query
  Future<List<Map<String, dynamic>>> rawQuery(String sql,
      [List<dynamic>? arguments]) async {
    if (_database == null) throw Exception('Database not initialized');
    return await _database!.rawQuery(sql, arguments);
  }

  /// Execute raw SQL statement
  Future<void> execute(String sql, [List<dynamic>? arguments]) async {
    if (_database == null) throw Exception('Database not initialized');
    await _database!.execute(sql, arguments);
  }

  /// Run in transaction
  Future<T> transaction<T>(Future<T> Function(Transaction txn) action) async {
    if (_database == null) throw Exception('Database not initialized');
    return await _database!.transaction(action);
  }

  // =====================================================
  // ITEMS OPERATIONS
  // =====================================================

  /// Save items to local database (upsert)
  Future<void> saveItems(List<Map<String, dynamic>> items) async {
    if (_database == null) throw Exception('Database not initialized');

    final batch = _database!.batch();
    final now = DateTime.now().toIso8601String();

    for (final item in items) {
      item['last_synced_at'] = now;
      batch.insert(
        'items',
        item,
        conflictAlgorithm: ConflictAlgorithm.replace,
      );
    }

    await batch.commit(noResult: true);
    debugPrint('DatabaseService: Saved ${items.length} items');
  }

  /// Save item quantities to local database
  Future<void> saveItemQuantities(List<Map<String, dynamic>> quantities) async {
    if (_database == null) throw Exception('Database not initialized');

    final batch = _database!.batch();
    final now = DateTime.now().toIso8601String();

    for (final qty in quantities) {
      qty['last_synced_at'] = now;
      batch.insert(
        'item_quantities',
        qty,
        conflictAlgorithm: ConflictAlgorithm.replace,
      );
    }

    await batch.commit(noResult: true);
    debugPrint('DatabaseService: Saved ${quantities.length} item quantities');
  }

  /// Get items with quantities for a location
  Future<List<Map<String, dynamic>>> getItemsWithQuantities({
    int? locationId,
    String? search,
    String? category,
    int limit = 50,
    int offset = 0,
  }) async {
    if (_database == null) throw Exception('Database not initialized');

    String sql = '''
      SELECT i.*, COALESCE(iq.quantity, 0) as quantity
      FROM items i
      LEFT JOIN item_quantities iq ON i.item_id = iq.item_id
    ''';

    final conditions = <String>[];
    final args = <dynamic>[];

    if (locationId != null) {
      conditions.add('(iq.location_id = ? OR iq.location_id IS NULL)');
      args.add(locationId);
    }

    if (search != null && search.isNotEmpty) {
      conditions.add('(i.name LIKE ? OR i.item_number LIKE ?)');
      args.add('%$search%');
      args.add('%$search%');
    }

    if (category != null && category.isNotEmpty) {
      conditions.add('i.category = ?');
      args.add(category);
    }

    conditions.add('i.is_deleted = 0');
    conditions.add('i.dormant = 0');

    if (conditions.isNotEmpty) {
      sql += ' WHERE ${conditions.join(' AND ')}';
    }

    sql += ' ORDER BY i.name ASC LIMIT ? OFFSET ?';
    args.add(limit);
    args.add(offset);

    return await _database!.rawQuery(sql, args);
  }

  /// Update item quantity locally (after sale)
  Future<void> updateItemQuantity(
      int itemId, int locationId, double quantityChange) async {
    if (_database == null) throw Exception('Database not initialized');

    await _database!.rawUpdate('''
      UPDATE item_quantities
      SET quantity = quantity + ?
      WHERE item_id = ? AND location_id = ?
    ''', [quantityChange, itemId, locationId]);
  }

  // =====================================================
  // CUSTOMERS OPERATIONS
  // =====================================================

  /// Save customers to local database
  Future<void> saveCustomers(List<Map<String, dynamic>> customers) async {
    if (_database == null) throw Exception('Database not initialized');

    final batch = _database!.batch();
    final now = DateTime.now().toIso8601String();

    for (final customer in customers) {
      // Save to people table first
      final personData = {
        'person_id': customer['person_id'],
        'first_name': customer['first_name'],
        'last_name': customer['last_name'],
        'phone_number': customer['phone_number'],
        'email': customer['email'],
        'address1': customer['address1'],
        'address2': customer['address2'],
        'city': customer['city'],
        'state': customer['state'],
        'zip': customer['zip'],
        'country': customer['country'],
        'comments': customer['comments'],
        'last_synced_at': now,
      };
      batch.insert('people', personData,
          conflictAlgorithm: ConflictAlgorithm.replace);

      // Save to customers table
      final customerData = {
        'person_id': customer['person_id'],
        'company_name': customer['company_name'],
        'account_number': customer['account_number'],
        'taxable': customer['taxable'] ?? 1,
        'discount_percent': customer['discount_percent'] ?? 0,
        'discount_type': customer['discount_type'] ?? 1,
        'package_id': customer['package_id'],
        'points': customer['points'] ?? 0,
        'is_allowed_credit': customer['is_allowed_credit'] ?? 0,
        'credit_limit': customer['credit_limit'] ?? 0,
        'balance': customer['balance'] ?? 0,
        'dormant': customer['dormant'] ?? 0,
        'bad_debtor': customer['bad_debtor'] ?? 0,
        'last_synced_at': now,
      };
      batch.insert('customers', customerData,
          conflictAlgorithm: ConflictAlgorithm.replace);
    }

    await batch.commit(noResult: true);
    debugPrint('DatabaseService: Saved ${customers.length} customers');
  }

  /// Get customers with search
  Future<List<Map<String, dynamic>>> getCustomers({
    String? search,
    int limit = 50,
    int offset = 0,
  }) async {
    if (_database == null) throw Exception('Database not initialized');

    String sql = '''
      SELECT p.*, c.*
      FROM customers c
      JOIN people p ON c.person_id = p.person_id
    ''';

    final conditions = <String>[];
    final args = <dynamic>[];

    if (search != null && search.isNotEmpty) {
      conditions.add(
          '(p.first_name LIKE ? OR p.last_name LIKE ? OR p.phone_number LIKE ? OR c.company_name LIKE ?)');
      args.add('%$search%');
      args.add('%$search%');
      args.add('%$search%');
      args.add('%$search%');
    }

    conditions.add('c.dormant = 0');

    if (conditions.isNotEmpty) {
      sql += ' WHERE ${conditions.join(' AND ')}';
    }

    sql += ' ORDER BY p.first_name ASC LIMIT ? OFFSET ?';
    args.add(limit);
    args.add(offset);

    return await _database!.rawQuery(sql, args);
  }

  // =====================================================
  // SALES OPERATIONS
  // =====================================================

  /// Create a local sale (offline)
  Future<int> createLocalSale(
      Map<String, dynamic> sale,
      List<Map<String, dynamic>> items,
      List<Map<String, dynamic>> payments) async {
    if (_database == null) throw Exception('Database not initialized');

    return await _database!.transaction((txn) async {
      // Insert sale
      sale['sync_status'] = syncStatusPending;
      sale['created_at'] = DateTime.now().toIso8601String();
      sale['updated_at'] = DateTime.now().toIso8601String();

      final saleId = await txn.insert('sales', sale);

      // Insert sale items
      for (var i = 0; i < items.length; i++) {
        final item = Map<String, dynamic>.from(items[i]);
        item['sale_id'] = saleId;
        item['line'] = i;
        await txn.insert('sale_items', item);
      }

      // Insert payments
      for (final payment in payments) {
        final paymentData = Map<String, dynamic>.from(payment);
        paymentData['sale_id'] = saleId;
        paymentData['payment_time'] = DateTime.now().toIso8601String();
        await txn.insert('sale_payments', paymentData);
      }

      // Add to sync queue
      await txn.insert('sync_queue', {
        'entity_type': 'sale',
        'entity_id': saleId,
        'action': 'create',
        'priority': 1,
        'sync_status': syncStatusPending,
        'created_at': DateTime.now().toIso8601String(),
      });

      debugPrint('DatabaseService: Created local sale with id $saleId');
      return saleId;
    });
  }

  /// Save a receiving offline -- same shape as createLocalSale(), one
  /// transaction covering the receiving row, its items, and the sync_queue
  /// entry SyncService._syncReceivings() picks up later.
  Future<int> createLocalReceiving(
      Map<String, dynamic> receiving, List<Map<String, dynamic>> items) async {
    if (_database == null) throw Exception('Database not initialized');

    return await _database!.transaction((txn) async {
      receiving['sync_status'] = syncStatusPending;
      receiving['created_at'] = DateTime.now().toIso8601String();

      final receivingId = await txn.insert('receivings', receiving);

      for (final item in items) {
        final itemData = Map<String, dynamic>.from(item);
        itemData['receiving_id'] = receivingId;
        await txn.insert('receiving_items', itemData);
      }

      await txn.insert('sync_queue', {
        'entity_type': 'receiving',
        'entity_id': receivingId,
        'action': 'create',
        'priority': 1,
        'sync_status': syncStatusPending,
        'created_at': DateTime.now().toIso8601String(),
      });

      debugPrint(
          'DatabaseService: Created local receiving with id $receivingId');
      return receivingId;
    });
  }

  /// Get pending sales (not synced)
  Future<List<Map<String, dynamic>>> getPendingSales() async {
    if (_database == null) throw Exception('Database not initialized');

    return await _database!.query(
      'sales',
      where: 'sync_status = ?',
      whereArgs: [syncStatusPending],
      orderBy: 'created_at ASC',
    );
  }

  /// Update sale sync status
  Future<void> updateSaleSyncStatus(int localSaleId, int status,
      {int? serverSaleId, String? error}) async {
    if (_database == null) throw Exception('Database not initialized');

    final data = <String, dynamic>{
      'sync_status': status,
      'sync_timestamp': DateTime.now().toIso8601String(),
    };

    if (serverSaleId != null) {
      data['server_sale_id'] = serverSaleId;
    }

    if (error != null) {
      data['sync_error'] = error;
    }

    await _database!.update(
      'sales',
      data,
      where: 'id = ?',
      whereArgs: [localSaleId],
    );
  }

  /// Get sale with items and payments
  Future<Map<String, dynamic>?> getSaleWithDetails(int saleId) async {
    if (_database == null) throw Exception('Database not initialized');

    final sales =
        await _database!.query('sales', where: 'id = ?', whereArgs: [saleId]);
    if (sales.isEmpty) return null;

    final sale = Map<String, dynamic>.from(sales.first);

    sale['items'] = await _database!
        .query('sale_items', where: 'sale_id = ?', whereArgs: [saleId]);
    sale['payments'] = await _database!
        .query('sale_payments', where: 'sale_id = ?', whereArgs: [saleId]);

    return sale;
  }

  // =====================================================
  // SYNC QUEUE OPERATIONS
  // =====================================================

  /// Get pending sync items
  Future<List<Map<String, dynamic>>> getPendingSyncItems(
      {String? entityType, int limit = 50}) async {
    if (_database == null) throw Exception('Database not initialized');

    String? where;
    List<dynamic>? whereArgs;

    if (entityType != null) {
      where = 'sync_status = ? AND entity_type = ?';
      whereArgs = [syncStatusPending, entityType];
    } else {
      where = 'sync_status = ?';
      whereArgs = [syncStatusPending];
    }

    return await _database!.query(
      'sync_queue',
      where: where,
      whereArgs: whereArgs,
      orderBy: 'priority DESC, created_at ASC',
      limit: limit,
    );
  }

  /// Oldest created_at among items still waiting to reach the server
  /// (pending or failed -- failed is still unsynced, and arguably worse).
  /// Null means nothing is waiting. Used to measure how long data has sat
  /// unsynced for the offline lockout -- a count alone can't tell "5 items
  /// queued a minute ago" from "5 items queued yesterday".
  Future<DateTime?> getOldestPendingSyncTime() async {
    if (_database == null) throw Exception('Database not initialized');

    final rows = await _database!.query(
      'sync_queue',
      columns: ['created_at'],
      where: 'sync_status IN (?, ?)',
      whereArgs: [syncStatusPending, syncStatusFailed],
      orderBy: 'created_at ASC',
      limit: 1,
    );
    if (rows.isEmpty) return null;

    final raw = rows.first['created_at'] as String?;
    if (raw == null) return null;
    return DateTime.tryParse(raw);
  }

  /// Update sync queue item status
  Future<void> updateSyncQueueStatus(int id, int status,
      {String? error}) async {
    if (_database == null) throw Exception('Database not initialized');

    final data = <String, dynamic>{
      'sync_status': status,
      'last_attempted_at': DateTime.now().toIso8601String(),
    };

    if (error != null) {
      data['error_message'] = error;
    }

    if (status == syncStatusPending) {
      // Increment retry count
      await _database!.rawUpdate(
        'UPDATE sync_queue SET retry_count = retry_count + 1, sync_status = ?, last_attempted_at = ?, error_message = ? WHERE id = ?',
        [status, data['last_attempted_at'], error, id],
      );
    } else {
      await _database!
          .update('sync_queue', data, where: 'id = ?', whereArgs: [id]);
    }
  }

  /// Remove from sync queue (after successful sync)
  Future<void> removeSyncQueueItem(int id) async {
    if (_database == null) throw Exception('Database not initialized');
    await _database!.delete('sync_queue', where: 'id = ?', whereArgs: [id]);
  }

  /// Get sync queue count by status
  Future<Map<String, int>> getSyncQueueCounts() async {
    if (_database == null) return {'pending': 0, 'failed': 0};

    final pending = Sqflite.firstIntValue(await _database!.rawQuery(
            'SELECT COUNT(*) FROM sync_queue WHERE sync_status = ?',
            [syncStatusPending])) ??
        0;

    final failed = Sqflite.firstIntValue(await _database!.rawQuery(
            'SELECT COUNT(*) FROM sync_queue WHERE sync_status = ?',
            [syncStatusFailed])) ??
        0;

    return {'pending': pending, 'failed': failed};
  }

  /// Add to sync log
  Future<void> addSyncLog(String entityType, int entityId, int? serverId,
      String action, String status,
      {String? message}) async {
    if (_database == null) throw Exception('Database not initialized');

    await _database!.insert('sync_log', {
      'entity_type': entityType,
      'entity_id': entityId,
      'server_id': serverId,
      'action': action,
      'status': status,
      'message': message,
      'synced_at': DateTime.now().toIso8601String(),
    });
  }

  // =====================================================
  // SYNC TIMESTAMPS
  // =====================================================

  /// Get last sync timestamp for an entity type
  Future<String?> getLastSyncTimestamp(String entityType) async {
    if (_database == null) return null;

    final result = await _database!.query(
      'sync_timestamps',
      where: 'entity_type = ?',
      whereArgs: [entityType],
    );

    if (result.isEmpty) return null;
    return result.first['last_synced_at'] as String?;
  }

  /// Update last sync timestamp
  Future<void> updateLastSyncTimestamp(String entityType) async {
    if (_database == null) throw Exception('Database not initialized');

    await _database!.insert(
      'sync_timestamps',
      {
        'entity_type': entityType,
        'last_synced_at': DateTime.now().toIso8601String(),
        'updated_at': DateTime.now().toIso8601String(),
      },
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  // =====================================================
  // SUPPLIERS OPERATIONS
  // =====================================================

  /// Save suppliers to local database
  Future<void> saveSuppliers(List<Map<String, dynamic>> suppliers) async {
    if (_database == null) throw Exception('Database not initialized');

    final batch = _database!.batch();
    final now = DateTime.now().toIso8601String();

    for (final supplier in suppliers) {
      // Save to people table first
      final personData = {
        'person_id': supplier['person_id'],
        'first_name': supplier['first_name'],
        'last_name': supplier['last_name'],
        'phone_number': supplier['phone_number'],
        'email': supplier['email'],
        'address1': supplier['address1'],
        'city': supplier['city'],
        'last_synced_at': now,
      };
      batch.insert('people', personData,
          conflictAlgorithm: ConflictAlgorithm.replace);

      // Save to suppliers table
      final supplierData = {
        'person_id': supplier['person_id'],
        'company_name': supplier['company_name'],
        'agency_name': supplier['agency_name'],
        'account_number': supplier['account_number'],
        'deleted': supplier['deleted'] ?? 0,
        'last_synced_at': now,
      };
      batch.insert('suppliers', supplierData,
          conflictAlgorithm: ConflictAlgorithm.replace);
    }

    await batch.commit(noResult: true);
    debugPrint('DatabaseService: Saved ${suppliers.length} suppliers');
  }

  /// Get suppliers
  Future<List<Map<String, dynamic>>> getSuppliers({String? search}) async {
    if (_database == null) throw Exception('Database not initialized');

    String sql = '''
      SELECT p.*, s.*
      FROM suppliers s
      JOIN people p ON s.person_id = p.person_id
      WHERE s.deleted = 0
    ''';

    final args = <dynamic>[];

    if (search != null && search.isNotEmpty) {
      sql += ' AND (p.first_name LIKE ? OR s.company_name LIKE ?)';
      args.add('%$search%');
      args.add('%$search%');
    }

    sql += ' ORDER BY COALESCE(s.company_name, p.first_name) ASC';

    return await _database!.rawQuery(sql, args);
  }

  // =====================================================
  // EXPENSE OPERATIONS
  // =====================================================

  /// Create a local expense (offline)
  Future<int> createLocalExpense(Map<String, dynamic> expense) async {
    if (_database == null) throw Exception('Database not initialized');

    expense['sync_status'] = syncStatusPending;
    expense['created_at'] = DateTime.now().toIso8601String();

    final expenseId = await _database!.insert('expenses', expense);

    // Add to sync queue
    await _database!.insert('sync_queue', {
      'entity_type': 'expense',
      'entity_id': expenseId,
      'action': 'create',
      'priority': 1,
      'sync_status': syncStatusPending,
      'created_at': DateTime.now().toIso8601String(),
    });

    debugPrint('DatabaseService: Created local expense with id $expenseId');
    return expenseId;
  }

  /// Save a cash submission offline -- same shape as createLocalExpense().
  Future<int> createLocalCashSubmission(Map<String, dynamic> submission) async {
    if (_database == null) throw Exception('Database not initialized');

    submission['sync_status'] = syncStatusPending;
    submission['created_at'] = DateTime.now().toIso8601String();

    final submissionId =
        await _database!.insert('cash_submissions', submission);

    await _database!.insert('sync_queue', {
      'entity_type': 'cash_submission',
      'entity_id': submissionId,
      'action': 'create',
      'priority': 1,
      'sync_status': syncStatusPending,
      'created_at': DateTime.now().toIso8601String(),
    });

    debugPrint(
        'DatabaseService: Created local cash submission with id $submissionId');
    return submissionId;
  }

  /// Save a banking deposit offline -- same shape as createLocalExpense().
  Future<int> createLocalBanking(Map<String, dynamic> banking) async {
    if (_database == null) throw Exception('Database not initialized');

    banking['sync_status'] = syncStatusPending;
    banking['created_at'] = DateTime.now().toIso8601String();

    final bankingId = await _database!.insert('banking', banking);

    await _database!.insert('sync_queue', {
      'entity_type': 'banking',
      'entity_id': bankingId,
      'action': 'create',
      'priority': 1,
      'sync_status': syncStatusPending,
      'created_at': DateTime.now().toIso8601String(),
    });

    debugPrint('DatabaseService: Created local banking with id $bankingId');
    return bankingId;
  }

  /// Expenses not yet synced (pending or failed), newest first -- so the
  /// Expenses list can show what was just entered offline instead of going
  /// blank until the real sync completes. Cash submissions and banking have
  /// the same need and the same shape (see below).
  Future<List<Map<String, dynamic>>> getLocalUnsyncedExpenses(
      {int? stockLocationId}) async {
    if (_database == null) throw Exception('Database not initialized');
    var where = 'sync_status IN (?, ?)';
    final args = <dynamic>[syncStatusPending, syncStatusFailed];
    if (stockLocationId != null) {
      where += ' AND stock_location_id = ?';
      args.add(stockLocationId);
    }
    return await _database!.query(
      'expenses',
      where: where,
      whereArgs: args,
      orderBy: 'created_at DESC',
    );
  }

  Future<List<Map<String, dynamic>>> getLocalUnsyncedCashSubmissions(
      {int? locationId}) async {
    if (_database == null) throw Exception('Database not initialized');
    var where = 'sync_status IN (?, ?)';
    final args = <dynamic>[syncStatusPending, syncStatusFailed];
    if (locationId != null) {
      where += ' AND location_id = ?';
      args.add(locationId);
    }
    return await _database!.query(
      'cash_submissions',
      where: where,
      whereArgs: args,
      orderBy: 'created_at DESC',
    );
  }

  Future<List<Map<String, dynamic>>> getLocalUnsyncedBanking(
      {int? stockLocationId}) async {
    if (_database == null) throw Exception('Database not initialized');
    var where = 'sync_status IN (?, ?)';
    final args = <dynamic>[syncStatusPending, syncStatusFailed];
    if (stockLocationId != null) {
      where += ' AND stock_location_id = ?';
      args.add(stockLocationId);
    }
    return await _database!.query(
      'banking',
      where: where,
      whereArgs: args,
      orderBy: 'created_at DESC',
    );
  }

  /// Sales/receivings created offline and not yet synced -- same reasoning
  /// as getLocalUnsyncedExpenses() above: Sales History/Receivings List only
  /// cache what the SERVER already knows about (synced via
  /// syncSalesHistory()/syncReceivingsHistory()), so a record still sitting
  /// in the local sync_queue would otherwise be invisible in those lists
  /// until it actually syncs.
  Future<List<Map<String, dynamic>>> getLocalUnsyncedSales(
      {int? stockLocationId}) async {
    if (_database == null) throw Exception('Database not initialized');
    var where = 'sync_status IN (?, ?)';
    final args = <dynamic>[syncStatusPending, syncStatusFailed];
    if (stockLocationId != null) {
      where += ' AND stock_location_id = ?';
      args.add(stockLocationId);
    }
    return await _database!.query('sales',
        where: where, whereArgs: args, orderBy: 'created_at DESC');
  }

  /// Line items for a sale still sitting in sync_queue, keyed by the LOCAL
  /// sales.id (not server_sale_id, since it doesn't have one yet) -- used to
  /// show "what did I actually sell" for a pending sale, which the normal
  /// sale-details screen can't do offline since it fetches by server ID.
  Future<List<Map<String, dynamic>>> getLocalSaleItems(int localSaleId) async {
    if (_database == null) throw Exception('Database not initialized');
    return await _database!.query('sale_items',
        where: 'sale_id = ?', whereArgs: [localSaleId], orderBy: 'line ASC');
  }

  Future<List<Map<String, dynamic>>> getLocalUnsyncedReceivings(
      {int? stockLocationId}) async {
    if (_database == null) throw Exception('Database not initialized');
    var where = 'sync_status IN (?, ?)';
    final args = <dynamic>[syncStatusPending, syncStatusFailed];
    if (stockLocationId != null) {
      where += ' AND stock_location_id = ?';
      args.add(stockLocationId);
    }
    return await _database!.query('receivings',
        where: where, whereArgs: args, orderBy: 'created_at DESC');
  }

  /// How many pending/failed sync_queue rows exist per entity type, for the
  /// "Pending Sync" breakdown (what IS all that, concretely) rather than a
  /// bare count.
  Future<Map<String, int>> getPendingSyncCountsByType(
      {bool failedOnly = false}) async {
    if (_database == null) throw Exception('Database not initialized');
    final rows = failedOnly
        ? await _database!.rawQuery(
            'SELECT entity_type, COUNT(*) as count FROM sync_queue WHERE sync_status = ? GROUP BY entity_type',
            [syncStatusFailed],
          )
        : await _database!.rawQuery(
            'SELECT entity_type, COUNT(*) as count FROM sync_queue WHERE sync_status IN (?, ?) GROUP BY entity_type',
            [syncStatusPending, syncStatusFailed],
          );
    return {
      for (final r in rows) r['entity_type'] as String: r['count'] as int
    };
  }

  // =====================================================
  // SALES / RECEIVINGS HISTORY CACHE (read-only, pulled from the server --
  // see OfflineProvider.syncSalesHistory()/syncReceivingsHistory())
  // =====================================================

  /// Upsert a page of sales-list rows (same shape api/Sales.php::index()
  /// returns) into the cache, keyed by the server's own sale_id.
  Future<void> upsertSalesHistory(List<Map<String, dynamic>> rows) async {
    if (_database == null) throw Exception('Database not initialized');
    if (rows.isEmpty) return;

    final batch = _database!.batch();
    for (final row in rows) {
      batch.insert(
        'sales_history_cache',
        {
          'sale_id': row['sale_id'],
          'sale_time': row['sale_time'],
          'customer_id': row['customer_id'],
          'customer_name': row['customer_name'],
          // Sale.fromJson() casts this straight to a non-nullable int
          // (every real sale has one) -- defaulting it here rather than
          // leaving it null means a row missing it renders as "employee
          // #0" instead of throwing and leaving the whole Sales History
          // screen stuck loading.
          'employee_id': row['employee_id'] ?? 0,
          'employee_name': row['employee_name'],
          'comment': row['comment'],
          'sale_status': row['sale_status'] ?? 0,
          'sale_type': row['sale_type'] ?? 0,
          'invoice_number': row['invoice_number'],
          'total_amount': row['total_amount'] ?? 0,
          'payment_type': row['payment_type'],
          'cached_at': DateTime.now().toIso8601String(),
        },
        conflictAlgorithm: ConflictAlgorithm.replace,
      );
    }
    await batch.commit(noResult: true);
  }

  /// Latest sale_time already cached, or null when the cache is empty --
  /// the incremental pull starts from here instead of re-downloading
  /// everything on every sync.
  Future<String?> getLatestCachedSaleTime() async {
    if (_database == null) throw Exception('Database not initialized');
    final rows = await _database!
        .rawQuery('SELECT MAX(sale_time) AS t FROM sales_history_cache');
    return rows.first['t'] as String?;
  }

  Future<List<Map<String, dynamic>>> getCachedSalesHistory({
    String? startDate,
    String? endDate,
    int limit = 50,
    int offset = 0,
  }) async {
    if (_database == null) throw Exception('Database not initialized');

    final where = <String>[];
    final whereArgs = <dynamic>[];
    if (startDate != null) {
      where.add('sale_time >= ?');
      whereArgs.add('$startDate 00:00:00');
    }
    if (endDate != null) {
      where.add('sale_time <= ?');
      whereArgs.add('$endDate 23:59:59');
    }

    return _database!.query(
      'sales_history_cache',
      where: where.isEmpty ? null : where.join(' AND '),
      whereArgs: whereArgs.isEmpty ? null : whereArgs,
      orderBy: 'sale_time DESC',
      limit: limit,
      offset: offset,
    );
  }

  /// Upsert a page of receivings-list rows (same shape api/Receivings.php's
  /// list returns) into the cache, keyed by the server's own receiving_id.
  Future<void> upsertReceivingsHistory(List<Map<String, dynamic>> rows) async {
    if (_database == null) throw Exception('Database not initialized');
    if (rows.isEmpty) return;

    final batch = _database!.batch();
    for (final row in rows) {
      batch.insert(
        'receivings_history_cache',
        {
          'receiving_id': row['receiving_id'],
          'receiving_time': row['receiving_time'],
          'supplier_id': row['supplier_id'],
          'supplier_name': row['supplier_name'],
          'employee_name': row['employee_name'],
          'payment_type': row['payment_type'],
          'reference': row['reference'],
          'total_items': row['total_items'] ?? 0,
          'total_cost': row['total_cost'] ?? 0,
          'cached_at': DateTime.now().toIso8601String(),
        },
        conflictAlgorithm: ConflictAlgorithm.replace,
      );
    }
    await batch.commit(noResult: true);
  }

  Future<String?> getLatestCachedReceivingTime() async {
    if (_database == null) throw Exception('Database not initialized');
    final rows = await _database!.rawQuery(
        'SELECT MAX(receiving_time) AS t FROM receivings_history_cache');
    return rows.first['t'] as String?;
  }

  Future<List<Map<String, dynamic>>> getCachedReceivingsHistory({
    String? startDate,
    String? endDate,
    String? search,
    int limit = 50,
    int offset = 0,
  }) async {
    if (_database == null) throw Exception('Database not initialized');

    final where = <String>[];
    final whereArgs = <dynamic>[];
    if (startDate != null) {
      where.add('receiving_time >= ?');
      whereArgs.add('$startDate 00:00:00');
    }
    if (endDate != null) {
      where.add('receiving_time <= ?');
      whereArgs.add('$endDate 23:59:59');
    }
    if (search != null && search.isNotEmpty) {
      // Same fields api/Receivings.php::index() searches -- supplier name,
      // reference, or the receiving id itself.
      where.add(
          '(supplier_name LIKE ? OR reference LIKE ? OR CAST(receiving_id AS TEXT) LIKE ?)');
      whereArgs.addAll(['%$search%', '%$search%', '%$search%']);
    }

    return _database!.query(
      'receivings_history_cache',
      where: where.isEmpty ? null : where.join(' AND '),
      whereArgs: whereArgs.isEmpty ? null : whereArgs,
      orderBy: 'receiving_time DESC',
      limit: limit,
      offset: offset,
    );
  }

  /// Replace the supervisor-credits cache wholesale -- this is the complete
  /// list every time (not an incremental page), so stale rows for a
  /// supervisor removed server-side need clearing, not just upserting.
  Future<void> replaceSupervisorCredits(
      List<Map<String, dynamic>> supervisors) async {
    if (_database == null) throw Exception('Database not initialized');

    await _database!.transaction((txn) async {
      await txn.delete('supervisor_credits_cache');
      final batch = txn.batch();
      final now = DateTime.now().toIso8601String();
      for (final row in supervisors) {
        batch.insert(
          'supervisor_credits_cache',
          {
            'supervisor_id': row['supervisor_id'],
            'name': row['name'],
            'phone': row['phone'],
            'credit': row['credit'] ?? 0,
            'debit': row['debit'] ?? 0,
            'balance': row['balance'] ?? 0,
            'cached_at': now,
          },
          conflictAlgorithm: ConflictAlgorithm.replace,
        );
      }
      await batch.commit(noResult: true);
    });
  }

  Future<List<Map<String, dynamic>>> getCachedSupervisorCredits() async {
    if (_database == null) throw Exception('Database not initialized');
    return _database!.query('supervisor_credits_cache', orderBy: 'name ASC');
  }

  /// Upsert a page of expense rows, keyed by the server's own expense_id --
  /// same incremental-pull shape as upsertSalesHistory()/upsertReceivingsHistory().
  Future<void> upsertExpensesHistory(List<Map<String, dynamic>> rows) async {
    if (_database == null) throw Exception('Database not initialized');
    if (rows.isEmpty) return;

    final batch = _database!.batch();
    final now = DateTime.now().toIso8601String();
    for (final row in rows) {
      batch.insert(
        'expenses_history_cache',
        {
          'expense_id': row['expense_id'],
          'date': row['date'],
          'amount': row['amount'] ?? 0,
          'tax_amount': row['tax_amount'] ?? 0,
          'payment_type': row['payment_type'],
          'description': row['description'],
          'category_id': row['category_id'],
          'category_name': row['category_name'],
          'supervisor_id': row['supervisor_id'],
          'supervisor_name': row['supervisor_name'],
          'stock_location_id': row['stock_location_id'],
          'cached_at': now,
        },
        conflictAlgorithm: ConflictAlgorithm.replace,
      );
    }
    await batch.commit(noResult: true);
  }

  /// Latest expense date already cached, or null when the cache is empty --
  /// mirrors getLatestCachedSaleTime()'s role in the incremental pull.
  Future<String?> getLatestCachedExpenseDate() async {
    if (_database == null) throw Exception('Database not initialized');
    final rows = await _database!
        .rawQuery('SELECT MAX(date) AS t FROM expenses_history_cache');
    return rows.first['t'] as String?;
  }

  Future<List<Map<String, dynamic>>> getCachedExpensesHistory({
    String? startDate,
    String? endDate,
    int? locationId,
  }) async {
    if (_database == null) throw Exception('Database not initialized');

    final where = <String>[];
    final whereArgs = <dynamic>[];
    if (startDate != null) {
      where.add('date >= ?');
      whereArgs.add(startDate);
    }
    if (endDate != null) {
      where.add('date <= ?');
      whereArgs.add(endDate);
    }
    if (locationId != null) {
      where.add('stock_location_id = ?');
      whereArgs.add(locationId);
    }

    return _database!.query(
      'expenses_history_cache',
      where: where.isEmpty ? null : where.join(' AND '),
      whereArgs: whereArgs.isEmpty ? null : whereArgs,
      orderBy: 'date DESC',
    );
  }

  /// Replace the NFC cards cache wholesale -- same reasoning as
  /// replaceSupervisorCredits(): this is the complete list every time.
  Future<void> replaceNfcCards(List<Map<String, dynamic>> cards) async {
    if (_database == null) throw Exception('Database not initialized');

    await _database!.transaction((txn) async {
      await txn.delete('nfc_cards_cache');
      final batch = txn.batch();
      final now = DateTime.now().toIso8601String();
      for (final row in cards) {
        // A card with no server id can't be keyed in the cache -- skip it
        // rather than let every such row collide on an auto-assigned key.
        if (row['id'] == null) continue;
        batch.insert(
          'nfc_cards_cache',
          {
            'id': row['id'],
            'customer_id': row['customer_id'],
            'card_uid': row['card_uid'],
            'card_type': row['card_type'],
            'is_active': row['is_active'] == true ? 1 : 0,
            'customer_name': row['customer_name'],
            'customer_phone': row['customer_phone'],
            'company_name': row['company_name'],
            'balance': row['balance'] ?? 0,
            'total_deposited': row['total_deposited'] ?? 0,
            'total_spent': row['total_spent'] ?? 0,
            'cached_at': now,
          },
          conflictAlgorithm: ConflictAlgorithm.replace,
        );
      }
      await batch.commit(noResult: true);
    });
  }

  Future<List<Map<String, dynamic>>> getCachedNfcCards() async {
    if (_database == null) throw Exception('Database not initialized');
    return _database!.query('nfc_cards_cache', orderBy: 'customer_name ASC');
  }

  /// Replace one supervisor's customer-credits rows -- scoped delete (not
  /// a full-table wipe) since each supervisor's drill-down is cached
  /// independently and visiting one shouldn't drop another's cache.
  Future<void> replaceSupervisorCustomerCredits(
      int supervisorId, List<Map<String, dynamic>> customers) async {
    if (_database == null) throw Exception('Database not initialized');

    await _database!.transaction((txn) async {
      await txn.delete('supervisor_customer_credits_cache',
          where: 'supervisor_id = ?', whereArgs: [supervisorId]);
      final batch = txn.batch();
      final now = DateTime.now().toIso8601String();
      for (final row in customers) {
        batch.insert(
          'supervisor_customer_credits_cache',
          {
            'supervisor_id': supervisorId,
            'customer_id': row['customer_id'],
            'first_name': row['first_name'],
            'last_name': row['last_name'],
            'phone': row['phone'],
            'credit': row['credit'] ?? 0,
            'debit': row['debit'] ?? 0,
            'balance': row['balance'] ?? 0,
            'cached_at': now,
          },
          conflictAlgorithm: ConflictAlgorithm.replace,
        );
      }
      await batch.commit(noResult: true);
    });
  }

  Future<List<Map<String, dynamic>>> getCachedSupervisorCustomerCredits(
      int supervisorId) async {
    if (_database == null) throw Exception('Database not initialized');
    return _database!.query(
      'supervisor_customer_credits_cache',
      where: 'supervisor_id = ?',
      whereArgs: [supervisorId],
      orderBy: 'first_name ASC',
    );
  }

  /// Save (or overwrite) a named read-only snapshot -- see snapshot_cache's
  /// creation comment for what this is for (Approvals queues, Reports/BI).
  Future<void> saveSnapshot(String cacheKey, String responseJson) async {
    if (_database == null) throw Exception('Database not initialized');
    await _database!.insert(
      'snapshot_cache',
      {
        'cache_key': cacheKey,
        'response_json': responseJson,
        'cached_at': DateTime.now().toIso8601String(),
      },
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  /// Raw JSON text last saved under this key, or null if nothing has been
  /// cached for it yet.
  Future<String?> getSnapshot(String cacheKey) async {
    if (_database == null) throw Exception('Database not initialized');
    final rows = await _database!.query(
      'snapshot_cache',
      where: 'cache_key = ?',
      whereArgs: [cacheKey],
      limit: 1,
    );
    return rows.isEmpty ? null : rows.first['response_json'] as String?;
  }

  /// Save expense categories
  Future<void> saveExpenseCategories(
      List<Map<String, dynamic>> categories) async {
    if (_database == null) throw Exception('Database not initialized');

    final batch = _database!.batch();
    final now = DateTime.now().toIso8601String();

    for (final category in categories) {
      category['last_synced_at'] = now;
      batch.insert('expense_categories', category,
          conflictAlgorithm: ConflictAlgorithm.replace);
    }

    await batch.commit(noResult: true);
    debugPrint(
        'DatabaseService: Saved ${categories.length} expense categories');
  }

  /// Get expense categories
  Future<List<Map<String, dynamic>>> getExpenseCategories() async {
    if (_database == null) throw Exception('Database not initialized');

    return await _database!.query(
      'expense_categories',
      where: 'deleted = 0',
      orderBy: 'category_name ASC',
    );
  }

  // =====================================================
  // STOCK LOCATIONS
  // =====================================================

  /// Save stock locations
  Future<void> saveStockLocations(List<Map<String, dynamic>> locations) async {
    if (_database == null) throw Exception('Database not initialized');

    final batch = _database!.batch();
    final now = DateTime.now().toIso8601String();

    for (final location in locations) {
      location['last_synced_at'] = now;
      batch.insert('stock_locations', location,
          conflictAlgorithm: ConflictAlgorithm.replace);
    }

    await batch.commit(noResult: true);
    debugPrint('DatabaseService: Saved ${locations.length} stock locations');
  }

  /// Get stock locations
  Future<List<Map<String, dynamic>>> getStockLocations() async {
    if (_database == null) throw Exception('Database not initialized');

    return await _database!.query(
      'stock_locations',
      where: 'deleted = 0',
      orderBy: 'location_name ASC',
    );
  }

  // =====================================================
  // ONE TIME DISCOUNTS
  // =====================================================

  /// Save one time discounts
  Future<void> saveOneTimeDiscounts(
      List<Map<String, dynamic>> discounts) async {
    if (_database == null) throw Exception('Database not initialized');

    final batch = _database!.batch();
    final now = DateTime.now().toIso8601String();

    for (final discount in discounts) {
      discount['last_synced_at'] = now;
      discount['sync_status'] = syncStatusSynced;
      batch.insert('one_time_discounts', discount,
          conflictAlgorithm: ConflictAlgorithm.replace);
    }

    await batch.commit(noResult: true);
    debugPrint('DatabaseService: Saved ${discounts.length} one-time discounts');
  }

  /// Get available one-time discounts for customer and item
  Future<List<Map<String, dynamic>>> getAvailableOneTimeDiscounts({
    required int customerId,
    required int itemId,
    required int locationId,
    required double quantity,
  }) async {
    if (_database == null) throw Exception('Database not initialized');

    return await _database!.query(
      'one_time_discounts',
      where: '''
        customer_id = ? AND item_id = ? AND stock_location_id = ?
        AND quantity <= ? AND status = 'approved'
        AND (expires_at IS NULL OR expires_at > ?)
        AND used_at IS NULL AND deleted_at IS NULL
      ''',
      whereArgs: [
        customerId,
        itemId,
        locationId,
        quantity,
        DateTime.now().toIso8601String()
      ],
    );
  }

  /// Mark one-time discount as used locally
  Future<void> markOneTimeDiscountUsed(int discountId, int saleId) async {
    if (_database == null) throw Exception('Database not initialized');

    await _database!.update(
      'one_time_discounts',
      {
        'used_at': DateTime.now().toIso8601String(),
        'used_sale_id': saleId,
        'status': 'used',
        'sync_status': syncStatusPending,
      },
      where: 'discount_id = ?',
      whereArgs: [discountId],
    );
  }

  // =====================================================
  // ITEM QUANTITY OFFERS
  // =====================================================

  /// Save item quantity offers
  Future<void> saveItemQuantityOffers(List<Map<String, dynamic>> offers) async {
    if (_database == null) throw Exception('Database not initialized');

    final batch = _database!.batch();
    final now = DateTime.now().toIso8601String();

    for (final offer in offers) {
      offer['last_synced_at'] = now;
      batch.insert('item_quantity_offers', offer,
          conflictAlgorithm: ConflictAlgorithm.replace);
    }

    await batch.commit(noResult: true);
    debugPrint('DatabaseService: Saved ${offers.length} item quantity offers');
  }

  /// Get active offers for an item
  Future<List<Map<String, dynamic>>> getActiveOffersForItem(
      int itemId, int locationId) async {
    if (_database == null) throw Exception('Database not initialized');

    final now = DateTime.now().toIso8601String();

    return await _database!.query(
      'item_quantity_offers',
      where: '''
        item_id = ? AND (stock_location_id = ? OR stock_location_id IS NULL)
        AND is_active = 1
        AND (valid_from IS NULL OR valid_from <= ?)
        AND (valid_to IS NULL OR valid_to >= ?)
      ''',
      whereArgs: [itemId, locationId, now, now],
    );
  }

  // =====================================================
  // CLEAR DATA OPERATIONS
  // =====================================================

  /// Clear all synced data (keep pending)
  Future<void> clearSyncedData() async {
    if (_database == null) throw Exception('Database not initialized');

    // Clear master data
    await _database!.delete('items');
    await _database!.delete('item_quantities');
    await _database!.delete('customers');
    await _database!.delete('people');
    await _database!.delete('suppliers');
    await _database!.delete('expense_categories');
    await _database!.delete('stock_locations');
    await _database!.delete('one_time_discounts', where: 'is_local = 0');
    await _database!.delete('item_quantity_offers');

    // Clear synced transactions (keep pending)
    await _database!.delete('sales',
        where: 'sync_status = ?', whereArgs: [syncStatusSynced]);
    await _database!.delete('expenses',
        where: 'sync_status = ?', whereArgs: [syncStatusSynced]);
    await _database!.delete('receivings',
        where: 'sync_status = ?', whereArgs: [syncStatusSynced]);

    // Clear completed sync queue items
    await _database!.delete('sync_queue',
        where: 'sync_status = ?', whereArgs: [syncStatusSynced]);

    // Reset sync timestamps
    await _database!.delete('sync_timestamps');

    debugPrint('DatabaseService: Cleared synced data');
  }

  // =====================================================
  // CUSTOMER CARDS OPERATIONS (NFC)
  // =====================================================

  /// Save customer cards from server
  Future<void> saveCustomerCards(List<Map<String, dynamic>> cards) async {
    if (_database == null) throw Exception('Database not initialized');

    final batch = _database!.batch();
    final now = DateTime.now().toIso8601String();

    for (final card in cards) {
      final cardData = {
        'server_card_id': card['id'] ?? card['card_id'],
        'customer_id': card['customer_id'] ?? card['person_id'],
        'card_uid': card['card_uid'],
        'card_type': card['card_type'] ?? 'nfc',
        'is_active':
            card['is_active'] == true || card['is_active'] == 1 ? 1 : 0,
        'last_synced_at': now,
        'created_at': card['created_at'] ?? now,
        'updated_at': card['updated_at'] ?? now,
      };
      batch.insert('customer_cards', cardData,
          conflictAlgorithm: ConflictAlgorithm.replace);
    }

    await batch.commit(noResult: true);
    debugPrint('DatabaseService: Saved ${cards.length} customer cards');
  }

  /// Get customer by card UID
  Future<Map<String, dynamic>?> getCustomerByCardUid(String cardUid) async {
    if (_database == null) throw Exception('Database not initialized');

    final result = await _database!.rawQuery('''
      SELECT p.*, c.*, cc.card_uid, cc.card_type
      FROM customer_cards cc
      JOIN customers c ON cc.customer_id = c.person_id
      JOIN people p ON c.person_id = p.person_id
      WHERE cc.card_uid = ? AND cc.is_active = 1
      LIMIT 1
    ''', [cardUid]);

    if (result.isEmpty) return null;
    return result.first;
  }

  /// Get all cards for a customer
  Future<List<Map<String, dynamic>>> getCustomerCards(int customerId) async {
    if (_database == null) throw Exception('Database not initialized');

    return await _database!.query(
      'customer_cards',
      where: 'customer_id = ? AND is_active = 1',
      whereArgs: [customerId],
      orderBy: 'created_at DESC',
    );
  }

  /// Save a new customer card locally
  Future<int> saveCustomerCard(Map<String, dynamic> card) async {
    if (_database == null) throw Exception('Database not initialized');

    final now = DateTime.now().toIso8601String();
    final cardData = {
      'server_card_id': card['id'] ?? card['server_card_id'],
      'customer_id': card['customer_id'],
      'card_uid': card['card_uid'],
      'card_type': card['card_type'] ?? 'nfc',
      'is_active': 1,
      'last_synced_at': now,
      'created_at': now,
      'updated_at': now,
    };

    return await _database!.insert(
      'customer_cards',
      cardData,
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  /// Deactivate a customer card
  Future<void> deactivateCustomerCard(String cardUid) async {
    if (_database == null) throw Exception('Database not initialized');

    await _database!.update(
      'customer_cards',
      {
        'is_active': 0,
        'updated_at': DateTime.now().toIso8601String(),
      },
      where: 'card_uid = ?',
      whereArgs: [cardUid],
    );
  }

  /// Check if card UID already exists
  Future<bool> cardUidExists(String cardUid) async {
    if (_database == null) throw Exception('Database not initialized');

    final result = await _database!.rawQuery(
      'SELECT COUNT(*) as count FROM customer_cards WHERE card_uid = ? AND is_active = 1',
      [cardUid],
    );

    return (result.first['count'] as int) > 0;
  }
}
