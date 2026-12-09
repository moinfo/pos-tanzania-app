class Permission {
  final String permissionId;
  final String moduleId;
  final String? menuGroup;
  final int? locationId;

  Permission({
    required this.permissionId,
    required this.moduleId,
    this.menuGroup,
    this.locationId,
  });

  factory Permission.fromJson(Map<String, dynamic> json) {
    // Handle location_id which can be a string or int from API
    int? parsedLocationId;
    if (json['location_id'] != null) {
      if (json['location_id'] is int) {
        parsedLocationId = json['location_id'];
      } else if (json['location_id'] is String) {
        parsedLocationId = int.tryParse(json['location_id']);
      }
    }

    return Permission(
      permissionId: json['permission_id'] as String,
      moduleId: json['module_id'] as String,
      menuGroup: json['menu_group'] as String?,
      locationId: parsedLocationId,
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'permission_id': permissionId,
      'module_id': moduleId,
      'menu_group': menuGroup,
      'location_id': locationId,
    };
  }

  @override
  String toString() {
    return 'Permission(permissionId: $permissionId, moduleId: $moduleId, menuGroup: $menuGroup)';
  }

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    return other is Permission && other.permissionId == permissionId;
  }

  @override
  int get hashCode => permissionId.hashCode;
}

/// User permissions response from API
class UserPermissionsResponse {
  final List<Permission> permissions;

  UserPermissionsResponse({required this.permissions});

  factory UserPermissionsResponse.fromJson(Map<String, dynamic> json) {
    final permissionsJson = json['permissions'] as List<dynamic>? ?? [];
    return UserPermissionsResponse(
      permissions: permissionsJson
          .map((p) => Permission.fromJson(p as Map<String, dynamic>))
          .toList(),
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'permissions': permissions.map((p) => p.toJson()).toList(),
    };
  }
}

/// Permission groups for easy reference
class PermissionIds {
  // Module-level permissions (from ospos_permissions table)
  static const String home = 'home';
  static const String sales = 'sales';
  static const String receivings = 'receivings';
  static const String items = 'items';
  static const String itemKits = 'item_kits';
  static const String customers = 'customers';
  static const String suppliers = 'suppliers';
  static const String reports = 'reports';
  static const String bi = 'bi';
  static const String employees = 'employees';
  static const String giftcards = 'giftcards';
  static const String messages = 'messages';
  static const String taxes = 'taxes';
  static const String config = 'config';
  static const String office = 'office';
  static const String contracts = 'contracts';
  static const String contractsAdd = 'contracts_add';
  // Full contract edit (name/dates/terms/guarantors/asset) -- distinct from
  // contractsAdd (create/renew) and updateAssetInfo's narrower grant.
  static const String contractsEdit = 'contracts_edit';
  // Admin-only by default, same rollout as contractsTerminate -- not yet
  // exposed in the app (no delete UI on the contracts list).
  static const String contractsDelete = 'contracts_delete';
  // Marking a contract defaulted/repossessed -- admin-only by default.
  static const String contractsTerminate = 'contracts_terminate';

  // Tenant-wide Payments tab (all contracts' payments, not just one's
  // statement) -- viewing is its own grant, separate from add/edit/delete.
  static const String contractsPayments = 'contracts_payments';
  // Recording a payment is a separate grant from just viewing contracts,
  // same rollout convention as itemsApprove/transfersApprove.
  static const String contractsPaymentsAdd = 'contracts_payments_add';
  static const String contractsPaymentsEdit = 'contracts_payments_edit';
  static const String contractsPaymentsDelete = 'contracts_payments_delete';
  // Approving/rejecting a customer-submitted payment request -- split out
  // from contractsPaymentsAdd so a tenant can grant the two separately.
  static const String contractsPaymentsApprove = 'contracts_payments_approve';

  // Services tab (maintenance costs per contract, reduce profit).
  static const String contractsServices = 'contracts_services';
  static const String contractsServicesAdd = 'contracts_services_add';
  static const String contractsServicesEdit = 'contracts_services_edit';
  static const String contractsServicesDelete = 'contracts_services_delete';

  // Inspections tab -- viewing the due/overdue report is a separate grant
  // from logging that one happened (contractsInspectionsMark).
  static const String contractsInspections = 'contracts_inspections';
  static const String contractsInspectionsMark = 'contracts_inspections_mark';

  // Messages tab -- the sent log plus the live "Upcoming" preview.
  static const String contractsMessages = 'contracts_messages';
  static const String expenses = 'expenses';
  static const String withdrawal = 'withdrawal';
  static const String cashSubmit = 'cash_submit';
  static const String clients = 'clients';
  static const String credits = 'credits';

  // Module aliases for features
  static const String zreports = cashSubmitZReport;
  static const String profitSubmit = office;

  // Banking module permissions
  static const String banking = 'banking';
  static const String bankingAddDeposit = 'banking_add_deposit';
  static const String bankingEditDeposit = 'banking_edit_deposit';
  static const String bankingDeleteDeposit = 'banking_delete_deposit';
  static const String bankingDateRangeFilter = 'banking_date_range_filter';
  static const String bankingDate =
      'banking_date'; // Permission to change date when adding/editing
  static const String bankingSelectAllEfds =
      'banking_select_all_efds'; // Can see all EFDs
  static const String bankingMismatchReport =
      'banking_mismatch_report'; // View mismatch report

  // Items sub-permissions
  static const String itemsAdd = 'items_add';
  static const String itemsEdit = 'items_edit';
  static const String itemsDelete = 'items_delete';
  static const String itemsView = 'items_view';
  static const String itemsCategories = 'items_categories';
  static const String itemsCostPrice = 'items_cost_price';
  static const String itemsQuantity = 'items_quantity';
  static const String itemsStock = 'items_stock';
  static const String itemsInventory = 'items_inventory';
  // Approver for staged item add/edit/inventory changes. Employees WITHOUT
  // this grant get their saves staged instead of applied (HTTP 202).
  static const String itemsApprove = 'items_approve';

  // Separate from itemsApprove on purpose: deciding one pending item
  // change at a time doesn't imply being trusted to clear a whole queue
  // in one tap. Enforced server-side on the bulk endpoints, not just a
  // client-side button hide -- see api/Item_approvals::approve_bulk.
  //
  // NOT "items_approve_bulk": the backend's Employee::has_subpermissions()
  // treats any "<base>_<suffix>" permission_id as a sub-permission of
  // "<base>" via a LIKE '<base>_%' check, so that name broke itemsApprove
  // for every existing holder the moment it was declared. Word order
  // swapped so it doesn't extend itemsApprove's own string.
  static const String itemsApproveBulk = 'items_bulk_approve';

  // "Add has child": register a new item as the child of an existing one
  // (web: the + icon per row and the "+ Add another level" rows on the new
  // item form), and the cascading-cost prompt a parent cost edit triggers
  // for every child down the chain. See APPROVALS_MODULE.md-adjacent
  // Item_change_lib::validate_new_children/create_children on the backend.
  static const String itemsAddChild = 'items_add_child';

  // Approver for staged transfer requests. Staging only happens when the
  // tenant has "Require approval for stock transfers" on (per-tenant, not
  // per-employee) -- this grant just decides who can act on one, same
  // rollout as itemsApprove.
  static const String transfersApprove = 'transfers_approve';

  // Separate from transfersApprove on purpose: deciding one pending
  // transfer at a time doesn't imply being trusted to clear a whole queue
  // in one tap. Enforced server-side on the bulk endpoints, not just a
  // client-side button hide -- see api/Transfer_approvals::approve_bulk.
  //
  // NOT "transfers_approve_bulk" -- same naming trap as itemsApproveBulk
  // above (broke transfersApprove for every existing holder). Word order
  // swapped for the same reason.
  static const String transfersApproveBulk = 'transfers_bulk_approve';

  // Direct Deposit / Direct Withdraw (ospos_cash_movements). Both the view
  // and the write grants are per-type, so they are built from the type at
  // the call site rather than enumerated here for every combination.
  static String cashMovementView(String type) =>
      'cash_submit_direct_${type}_amount';
  static String cashMovementAdd(String type) => 'cash_submit_add_direct_$type';
  static String cashMovementEdit(String type) =>
      'cash_submit_edit_direct_$type';
  static String cashMovementDelete(String type) =>
      'cash_submit_delete_direct_$type';

  // Production module (batches, recipes, lots, cost map) -- tenant-specific,
  // so the grant is the gate rather than a per-client feature flag.
  static const String production = 'production';
  static const String productionBatch = 'production_batch';
  static const String productionRecipe = 'production_recipe';
  static const String productionLot = 'production_lot';
  static const String productionVoid = 'production_void';
  static const String productionCostmap = 'production_costmap';
  static const String productionReports = 'production_reports';
  static const String itemsDormantInactive = 'items_dormant_inactive_items';
  static const String itemsMakeDormantActive = 'items_make_item_dormant_active';
  static const String itemAllowOthersFillable = 'item_allow_others_fillable';
  static const String itemsBagamoyo = 'items_BAGAMOYO';
  static const String itemsKiwangwa = 'items_KIWANGWA';

  // Sales sub-permissions
  static const String salesAdd = 'sales_add';
  static const String salesAddPayment = 'sales_add_payment';
  static const String salesEdit = 'sales_edit';
  static const String salesDelete = 'sales_delete';
  static const String salesView = 'sales_view';
  static const String salesStock = 'sales_stock';
  static const String salesChangeModeReturn = 'sales_change_mode_return';
  static const String salesSuspended = 'sales_suspended';
  // Dedicated permission for the Sales History screen, separate from the
  // bare `sales` grant (New Sales/checkout) -- see
  // migrations/sqlscripts/sales_history_permission.sql on the backend.
  static const String salesHistory = 'sales_history';
  static const String salesUnsuspended = 'sales_unsuspended';
  static const String salesUnsuspendPrint = 'sales_unsuspend_print';
  static const String salesPrintedLogs = 'sales_printed_logs';
  static const String salesTransactionDate = 'sales_transaction_date';
  static const String salesKiwangwa = 'sales_KIWANGWA';
  static const String salesBagamoyo = 'sales_BAGAMOYO';
  // Approver for credit sales queued by the tenant's opt-in "require
  // approval for credit sales" setting (see APPROVALS_MODULE.md on the
  // backend). Employees without this grant just see their credit sale sit
  // as pending_approval=true instead of posting normally.
  static const String salesApproveCredit = 'sales_approve_credit';

  // Receivings sub-permissions
  static const String receivingsAdd = 'receivings_add';
  static const String receivingsEdit = 'receivings_edit';
  static const String receivingsDelete = 'receivings_delete';
  static const String receivingsView = 'receivings_view';
  static const String receivingsStock = 'receivings_stock';
  static const String receivingsKiwangwa = 'receivings_KIWANGWA';
  static const String receivingsBagamoyo = 'receivings_BAGAMOYO';
  // Approver for receivings queued by the tenant's opt-in "require approval
  // for receivings" setting. Employees without this grant just see their
  // receiving sit as pending_approval=true instead of touching stock.
  static const String receivingsApprove = 'receivings_approve';
  // Needed in addition to receivingsApprove to approve/reject more than one
  // receiving at a time (application/controllers/api/Receiving_approvals.php).
  static const String receivingsBulkApprove = 'receivings_bulk_approve';

  // Customers sub-permissions
  static const String customersView = 'customers_view';
  static const String customersAdd = 'customers_add';
  static const String customersEdit = 'customers_edit';
  static const String customersDelete = 'customers_delete';
  static const String customersAddPayment = 'customers_add_payment';
  static const String customersViewCredit = 'customers_view_credit';
  static const String customersDormantInactive =
      'customers_dormant_inactive_customers';
  static const String customersMakeDormantActive =
      'customers_make_customer_dormant_active';

  // Suppliers sub-permissions
  static const String suppliersAdd = 'suppliers_add';
  static const String suppliersEdit = 'suppliers_edit';
  static const String suppliersDelete = 'suppliers_delete';
  static const String suppliersView = 'suppliers_view';
  static const String suppliersCreditors = 'suppliers_creditors';
  static const String suppliersCreditorsAdd = 'suppliers_creditors_add';
  static const String suppliersCreditorsEdit = 'suppliers_creditors_edit';
  static const String suppliersCreditorsDelete = 'suppliers_creditors_delete';
  static const String suppliersCreditorsView = 'suppliers_creditors_view';
  static const String suppliersCreditorsPayment =
      'suppliers_creditors_make_payment';
  static const String suppliersCreditorsDate = 'suppliers_creditors_date';
  static const String suppliersCreditorsEditDate =
      'suppliers_creditors_edit_date';

  // Clients sub-permissions
  static const String clientsEdit = 'clients_edit';
  static const String clientsDelete = 'clients_delete';
  static const String clientsCanAllowCredit = 'clients_can_allow_credit';

  // Credits sub-permissions
  static const String creditsEdit = 'credits_edit';
  static const String creditsDelete = 'credits_delete';
  static const String creditsPay = 'credits_pay';
  static const String creditsTransfer = 'credits_transfer';
  static const String creditsDate = 'credits_date';
  static const String creditsEditDate = 'credits_edit_date';
  // Approver for debt/credit payments queued by the tenant's opt-in
  // "require approval for debt payments" setting (see APPROVALS_MODULE.md
  // on the backend, Credit::submit_customer_payment). Employees without
  // this grant just see their payment sit as pending_approval=true instead
  // of dropping the customer's balance right away.
  static const String creditsApprovePayment = 'credits_approve_payment';

  // Cash submission sub-permissions (comprehensive list)
  // Note: Location permissions use sales_ prefix (sales_KIWANGWA, sales_BAGAMOYO)
  static const String cashSubmitView = 'cash_submit_view';
  static const String cashSubmitAdd = 'cash_submit_add';
  static const String cashSubmitEdit = 'cash_submit_edit';
  static const String cashSubmitDelete = 'cash_submit_delete';
  static const String cashSubmitDate = 'cash_submit_date';
  static const String cashSubmitAddBanking = 'cash_submit_add_banking';
  static const String cashSubmitBanking = 'cash_submit_banking';
  static const String cashSubmitDeleteBanking = 'cash_submit_delete_banking';
  static const String cashSubmitEditBanking = 'cash_submit_edit_banking';
  static const String cashSubmitBankingDate = 'cash_submit_banking_date';
  static const String cashSubmitAddZReport = 'cash_submit_add_z_report';
  static const String cashSubmitDeleteZReport = 'cash_submit_delete_z_report';
  static const String cashSubmitEditZReport = 'cash_submit_edit_z_report';
  static const String cashSubmitZReport = 'cash_submit_z_report';
  static const String cashSubmitZReportDate = 'cash_submit_z_report_date';
  static const String cashSubmitSupervisor = 'cash_submit_supervisor';
  static const String cashSubmitAdmin = 'cash_submit_admin';
  static const String cashSubmitUser = 'cash_submit_user';
  static const String cashSubmitAudit = 'cash_submit_audit';
  static const String cashSubmitOpenCash = 'cash_submit_open_cash';
  static const String cashSubmitOpening = 'cash_submit_opening';
  static const String cashSubmitAllSales = 'cash_submit_all_sales';
  static const String cashSubmitCashSales = 'cash_submit_cash_sales';
  static const String cashSubmitBongeSales = 'cash_submit_bonge_sales';
  static const String cashSubmitCashAmount = 'cash_submit_cash_amount';
  static const String cashSubmitAmountTendered = 'cash_submit_amount_tendered';
  static const String cashSubmitAmountDue = 'cash_submit_amount_due';
  static const String cashSubmitSalesReturn = 'cash_submit_sales_return';
  static const String cashSubmitReceivingReturn =
      'cash_submit_receiving_return';
  static const String cashSubmitSalesDiscount = 'cash_submit_sales_discount';
  static const String cashSubmitExpenses = 'cash_submit_expenses';
  static const String cashSubmitSupplierCash = 'cash_submit_supplier_cash';
  static const String cashSubmitSupplierCredit = 'cash_submit_supplier_credit';
  static const String cashSubmitCustomerCredit = 'cash_submit_customer_credit';
  static const String cashSubmitDebitCustomer = 'cash_submit_debit_customer';
  static const String cashSubmitDebitSupplierCash =
      'cash_submit_debit_supplier_cash';
  static const String cashSubmitDebitSupplierBank =
      'cash_submit_debit_supplier_bank';
  static const String cashSubmitTransportCost = 'cash_submit_transport_cost';
  static const String cashSubmitDamage = 'cash_submit_damage';
  static const String cashSubmitGainLoss = 'cash_submit_gain_loss';
  static const String cashSubmitTurnover = 'cash_submit_turnover';
  static const String cashSubmitProfit = 'cash_submit_profit';
  static const String cashSubmitAddProfit = 'cash_submit_add_profit';
  static const String cashSubmitEditProfit = 'cash_submit_edit_profit';
  static const String cashSubmitDeleteProfit = 'cash_submit_delete_profit';
  static const String cashSubmitProfitDate = 'cash_submit_profit_date';
  static const String cashSubmitCashSubmitted = 'cash_submit_cash_submitted';
  static const String cashSubmitBankingAmount = 'cash_submit_banking_amount';
  static const String cashSubmitProfitSubmitted =
      'cash_submit_profit_submitted';
  static const String cashSubmitFinancialBanking =
      'cash_submit_financial_banking';
  static const String cashSubmitDifference = 'cash_submit_difference';
  static const String cashSubmitDifferenceMrBs = 'cash_submit_difference_mr_bs';
  static const String cashSubmitMainStoreReceiving =
      'cash_submit_main_store_receiving';
  // Leruma-specific permissions
  static const String cashSubmitChipDeposited = 'cash_submit_chip_deposited';
  static const String cashSubmitChipUsed = 'cash_submit_chip_used';
  static const String cashSubmitManualEditing = 'cash_submit_manual_editing';
  static const String cashSubmitManualEditingWorkout =
      'cash_submit_manual_editing_workout';
  static const String cashSubmitChangeDue = 'cash_submit_change_due';
  static const String cashSubmitDifferenceManualEditing =
      'cash_submit_difference_manual_editing';
  static const String cashSubmitDoubleSalesItems =
      'cash_submit_double_sales_items';
  static const String cashSubmitSellerReport = 'cash_submit_seller_report';

  // Transactions module (base permission)
  static const String transactions = 'transactions';

  // Transactions module sub-permissions
  // Main menu permissions
  static const String transactionsDepositsAndWithdraws =
      'transactions_deposits_and_withdraws';
  static const String transactionsWakalaReport = 'transactions_wakala_report';

  // Transactions admin. On web this grant does two things (see
  // views/transactions/header.php:330 and footer.php): it reveals the Settings
  // menu (Cash Basis Types / Bank Basis Types / SIM Cards) and it decides
  // whether the Date field on every add/edit form is an editable datepicker or
  // a readonly input pinned to today. Mobile mirrors both behaviours.
  static const String transactionsAdmin = 'transactions_admin';

  // Cash Basis
  static const String transactionsCashBasis = 'transactions_cash_basis';
  static const String transactionsCashBasisAdd = 'transactions_cash_basis_add';
  static const String transactionsCashBasisEdit =
      'transactions_cash_basis_edit';
  static const String transactionsCashBasisDelete =
      'transactions_cash_basis_delete';
  static const String transactionsCashBasisSettingAdd =
      'transactions_cash_basis_setting_add';
  static const String transactionsCashBasisSettingEdit =
      'transactions_cash_basis_setting_edit';
  static const String transactionsCashBasisSettingDelete =
      'transactions_cash_basis_setting_delete';
  static const String transactionsCashBasisDate =
      'transactions_cash_basis_date';
  static const String transactionsCashBasisDateRange =
      'transactions_cash_basis_date_range';

  // Bank Basis
  static const String transactionsBankBasis = 'transactions_bank_basis';
  static const String transactionsBankBasisAdd = 'transactions_bank_basis_add';
  static const String transactionsBankBasisEdit =
      'transactions_bank_basis_edit';
  static const String transactionsBankBasisDelete =
      'transactions_bank_basis_delete';
  static const String transactionsBankBasisSettingAdd =
      'transactions_bank_basis_setting_add';
  static const String transactionsBankBasisSettingEdit =
      'transactions_bank_basis_setting_edit';
  static const String transactionsBankBasisSettingDelete =
      'transactions_bank_basis_setting_delete';
  static const String transactionsBankBasisDate =
      'transactions_bank_basis_date';
  static const String transactionsBankBasisDateRange =
      'transactions_bank_basis_date_range';

  // Customer Transactions (Deposits & Withdrawals)
  static const String transactionsCustomer = 'transactions_customer';
  static const String transactionsDepositAdd = 'transactions_deposit_add';
  static const String transactionsDepositEdit = 'transactions_deposit_edit';
  static const String transactionsDepositDelete = 'transactions_deposit_delete';
  static const String transactionsWithdrawAdd = 'transactions_withdraw_add';
  static const String transactionsWithdrawEdit = 'transactions_withdraw_edit';
  static const String transactionsWithdrawDelete =
      'transactions_withdraw_delete';
  // Finer-grained than web, which controls date editing with the single
  // transactions_admin grant (views/transactions/footer.php). Registered on the
  // web side by migration 20260725000001_transactions_missing_permissions.
  static const String transactionsDepositDateRange =
      'transactions_deposit_date_range';
  static const String transactionsDepositDate = 'transactions_deposit_date';
  static const String transactionsWithdrawDateRange =
      'transactions_withdraw_date_range';
  static const String transactionsWithdrawDate = 'transactions_withdraw_date';

  // Wakala
  static const String transactionsWakala = 'transactions_wakala';
  static const String transactionsWakalaAdd = 'transactions_wakala_add';
  static const String transactionsWakalaEdit = 'transactions_wakala_edit';
  static const String transactionsWakalaDelete = 'transactions_wakala_delete';
  static const String transactionsWakalaSettingAdd =
      'transactions_wakala_setting_add';
  static const String transactionsWakalaSettingEdit =
      'transactions_wakala_setting_edit';
  static const String transactionsWakalaSettingDelete =
      'transactions_wakala_setting_delete';
  static const String transactionsWakalaDate = 'transactions_wakala_date';
  static const String transactionsWakalaDateRange =
      'transactions_wakala_date_range';
  static const String transactionsWakalaReportDateRange =
      'transactions_wakala_report_date_range';

  // Wakala Expenses.
  // The four base ids below are NOT registered in ospos_permissions — web reuses
  // the plain wakala grants for expenses (Transactions.php:319/325/335/346 check
  // transactions_wakala, _add, _edit, _delete). Gate expense screens on the
  // transactionsWakala* family; only the two date ids here are real.
  static const String transactionsWakalaExpenses =
      'transactions_wakala_expenses';
  static const String transactionsWakalaExpensesAdd =
      'transactions_wakala_expenses_add';
  static const String transactionsWakalaExpensesEdit =
      'transactions_wakala_expenses_edit';
  static const String transactionsWakalaExpensesDelete =
      'transactions_wakala_expenses_delete';
  static const String transactionsWakalaExpensesDate =
      'transactions_wakala_expenses_date';
  static const String transactionsWakalaExpensesDateRange =
      'transactions_wakala_expenses_date_range';

  // Customer balance screen (web: Transactions/customerBalance).
  static const String transactionsCustomerBalance =
      'transactions_customer_balance';
  static const String transactionsCustomerBalanceDateRange =
      'transactions_customer_balance_date_range';

  // General transactions report (web: Transactions/report).
  static const String transactionsReport = 'transactions_report';
  static const String transactionsReportDateRange =
      'transactions_report_date_range';

  // Commission — permissions registered, API PENDING.
  // Migration 20260725000001_transactions_missing_permissions registers these in
  // ospos_permissions and adds them to the e-Wakala package, so the cards can
  // now render. The endpoints they drive still do not exist:
  // /api/transactions/commissions, /add_commission, /update_commission and
  // /delete_commission are absent from api/Transactions.php, so
  // commission_screen.dart will 404 until the web side ships a commission table
  // and those four endpoints.
  static const String transactionsCommission = 'transactions_commission';
  static const String transactionsCommissionAdd = 'transactions_commission_add';
  static const String transactionsCommissionEdit =
      'transactions_commission_edit';
  static const String transactionsCommissionDelete =
      'transactions_commission_delete';
  static const String transactionsCommissionDate =
      'transactions_commission_date';
  static const String transactionsCommissionDateRange =
      'transactions_commission_date_range';

  // Capital — permissions registered, API PENDING.
  // Same situation as Commission above. The ospos_capital table does exist and
  // Transaction.php:568 reads it for the wakala report, but there is no CRUD API
  // (/api/transactions/capital, /add_capital, /update_capital and
  // /delete_capital are all missing).
  static const String transactionsCapital = 'transactions_capital';
  static const String transactionsCapitalAdd = 'transactions_capital_add';
  static const String transactionsCapitalEdit = 'transactions_capital_edit';
  static const String transactionsCapitalDelete = 'transactions_capital_delete';
  static const String transactionsCapitalDate = 'transactions_capital_date';
  static const String transactionsCapitalDateRange =
      'transactions_capital_date_range';

  // Lipa Namba (part of the e-Wakala add-on package, module_id='lipa_namba').
  // One permission ('lipaNambaFees') covers the whole Fee tiers page
  // including its own add/edit/delete -- there are no
  // lipa_namba_fees_add/_edit/_delete siblings on the web side.
  static const String lipaNamba = 'lipa_namba';
  static const String lipaNambaAdd = 'lipa_namba_add';
  static const String lipaNambaEdit = 'lipa_namba_edit';
  static const String lipaNambaDelete = 'lipa_namba_delete';
  static const String lipaNambaDeposit = 'lipa_namba_deposit';
  static const String lipaNambaWithdraw = 'lipa_namba_withdraw';
  static const String lipaNambaDeleteTransaction =
      'lipa_namba_delete_transaction';
  static const String lipaNambaFees = 'lipa_namba_fees';

  // Reports sub-permissions -- each report has its own grant on web, named
  // reports_summary_<key> / reports_graphical_<key> (see backend's
  // report_helper.php::get_report_keys() and views/reports/listing.php).
  // A single permission per key (e.g. 'reports_revenues') was tried here
  // before, but that matches neither naming scheme, so every tile gated by
  // one of these old constants silently disappeared for any employee who
  // didn't *also* happen to hold some other permission with a matching
  // prefix -- only 'reports' (the Reports tab itself) and reports_inventory_*
  // (a lucky startsWith('reports_inventory_') module-prefix match) still
  // worked. Summary and graphical versions of the same report are distinct
  // grants on web, so they need distinct constants here too.
  static const String reportsSummaryCategories = 'reports_summary_categories';
  static const String reportsSummaryCustomers = 'reports_summary_customers';
  static const String reportsSummaryDiscounts = 'reports_summary_discounts';
  static const String reportsSummaryEmployees = 'reports_summary_employees';
  static const String reportsSummaryExpenses =
      'reports_summary_expenses_categories';
  static const String reportsSummaryGains = 'reports_summary_gains';
  static const String reportsSummaryItems = 'reports_summary_items';
  static const String reportsSummaryMargins = 'reports_summary_margins';
  static const String reportsSummaryPayments = 'reports_summary_payments';
  static const String reportsSummaryProfits = 'reports_summary_profits';
  static const String reportsSummaryRevenues = 'reports_summary_revenues';
  static const String reportsSummarySales = 'reports_summary_sales';
  static const String reportsSummarySalesTaxes = 'reports_summary_sales_taxes';
  static const String reportsSummarySuppliers = 'reports_summary_suppliers';
  static const String reportsSummaryTakings = 'reports_summary_takings';
  static const String reportsSummaryTaxes = 'reports_summary_taxes';
  static const String reportsSummaryTurnovers = 'reports_summary_turnovers';
  static const String reportsSummaryMonthly = 'reports_summary_monthly';
  static const String reportsSummaryMonths = 'reports_summary_months';
  static const String reportsSummaryYearly = 'reports_summary_yearly';
  static const String reportsSummaryAnnuals = 'reports_summary_annuals';

  static const String reportsGraphicalCategories =
      'reports_graphical_categories';
  static const String reportsGraphicalCustomers = 'reports_graphical_customers';
  static const String reportsGraphicalDiscounts = 'reports_graphical_discounts';
  static const String reportsGraphicalEmployees = 'reports_graphical_employees';
  static const String reportsGraphicalExpenses =
      'reports_graphical_expenses_categories';
  static const String reportsGraphicalGains = 'reports_graphical_gains';
  static const String reportsGraphicalItems = 'reports_graphical_items';
  static const String reportsGraphicalMargins = 'reports_graphical_margins';
  static const String reportsGraphicalPayments = 'reports_graphical_payments';
  static const String reportsGraphicalProfits = 'reports_graphical_profits';
  static const String reportsGraphicalRevenues = 'reports_graphical_revenues';
  static const String reportsGraphicalSales = 'reports_graphical_sales';
  static const String reportsGraphicalSalesTaxes =
      'reports_graphical_sales_taxes';
  static const String reportsGraphicalSuppliers = 'reports_graphical_suppliers';
  static const String reportsGraphicalTakings = 'reports_graphical_takings';
  static const String reportsGraphicalTaxes = 'reports_graphical_taxes';
  static const String reportsGraphicalTurnovers = 'reports_graphical_turnovers';
  static const String reportsGraphicalMonthly = 'reports_graphical_monthly';
  static const String reportsGraphicalMonths = 'reports_graphical_months';
  static const String reportsGraphicalYearly = 'reports_graphical_yearly';
  static const String reportsGraphicalAnnuals = 'reports_graphical_annuals';

  static const String reportsDetailedSales = 'reports_detailed_sales';
  static const String reportsDetailedReceivings = 'reports_detailed_receivings';
  static const String reportsSpecificCustomers = 'reports_specific_customers';
  static const String reportsSpecificEmployees = 'reports_specific_employees';
  static const String reportsSpecificDiscounts = 'reports_specific_discounts';

  static const String reportsInventorySummary = 'reports_inventory_summary';
  static const String reportsInventoryLow = 'reports_inventory_low';

  // Stock Tracking sub-permissions (uses items_stock permission)
  static const String stockTracking = 'items_stock';

  // Physical stock count (weekly counts vs system qty, mirrors web /items/physical_stock)
  static const String itemsPhysicalStock = 'items_physical_stock';
  static const String itemsPhysicalStockReport = 'items_physical_stock_report';

  // Stock Planner (mirrors web /reorder_levels): module gates every endpoint,
  // the grant gates only POST settings/apply.
  static const String reorderLevels = 'reorder_levels';
  static const String reorderLevelsEdit = 'items_hierarchy_reorder_level';

  // Giftcards sub-permissions
  static const String giftcardsAdd = 'giftcards_add';
  static const String giftcardsDelete = 'giftcards_delete';

  // Expenses sub-permissions
  static const String expensesAdd = 'expenses_add';
  static const String expensesEdit = 'expenses_edit';
  static const String expensesDelete = 'expenses_delete';
  static const String expensesView = 'expenses_view';
  static const String expensesDate = 'expenses_date';
  static const String expensesApprove = 'expenses_approve';
  static const String expensesGivenExpenses = 'expenses_given_expenses';
  static const String expensesAddDriverBudget = 'expenses_add_driver_budget';
  static const String expensesEditDriverBudget = 'expenses_edit_driver_budget';
  static const String expensesDeleteDriverBudget =
      'expenses_delete_driver_budget';
  static const String expensesCategoriesAdd = 'expenses_categories_add';
  static const String expensesCategoriesEdit = 'expenses_categories_edit';
  static const String expensesCategoriesDelete = 'expenses_categories_delete';
  static const String expensesCategoriesView = 'expenses_categories_view';

  // Estimations sub-permissions
  static const String estimationsAdd = 'estimations_add';
  static const String estimationsDelete = 'estimations_delete';

  // Transfers sub-permissions
  static const String transfersDelete = 'transfers_delete';

  // Withdrawal sub-permissions
  static const String withdrawalAdd = 'withdrawal_add';
  static const String withdrawalDelete = 'withdrawal_delete';

  // Issues sub-permissions
  static const String issuesAdd = 'issues_add';
  static const String issuesDelete = 'issues_delete';

  // Employee management sub-permissions
  static const String manageEmployeeAdd = 'manage_employee_add';
  static const String manageEmployeeEdit = 'manage_employee_edit';
  static const String manageEmployeePay = 'manage_employee_pay';

  // Supervisors sub-permissions
  static const String supervisorsAdd = 'supervisors_add';
  static const String supervisorsDelete = 'supervisors_delete';

  // NFC Cards sub-permissions
  static const String nfcCardsView = 'nfc_cards_view';
  static const String nfcCardsRegister = 'nfc_cards_register';
  static const String nfcCardsUnregister = 'nfc_cards_unregister';
  static const String nfcCardsDeposit = 'nfc_cards_deposit';
  static const String nfcCardsStatement = 'nfc_cards_statement';
  static const String nfcCardsSettings = 'nfc_cards_settings';
  static const String nfcConfirmationsView = 'nfc_confirmations_view';
  static const String nfcPayment = 'nfc_payment';

  // TRA (TRADE) module permissions
  static const String tra = 'TRA';
  static const String traDateFilter = 'tra_date_filter';
  static const String traFilterAllEfd = 'tra_filter_all_efd';
  static const String traEditZNumbers = 'tra_edit_z_numbers';
  // Sales
  static const String traViewSales = 'tra_view_sales';
  static const String traAddSales = 'tra_add_sales';
  static const String traEditSales = 'tra_edit_sales';
  static const String traDeleteSales = 'tra_delete_sales';
  // Purchases
  static const String traViewPurchases = 'tra_view_purchases';
  static const String traAddPurchases = 'tra_add_purchases';
  static const String traEditPurchases = 'tra_edit_purchases';
  static const String traDeletePurchases = 'tra_delete_purchases';
  // Expenses
  static const String traViewExpenses = 'tra_view_expenses';
  static const String traAddExpenses = 'tra_add_expenses';
  static const String traEditExpenses = 'tra_edit_expenses';
  static const String traDeleteExpenses = 'tra_delete_expenses';
  // Reports
  static const String traViewReports = 'tra_view_reports';
  static const String traViewExpensesReports = 'tra_view_expenses_reports';
  static const String traViewSalesReports = 'tra_view_sales_reports';
  static const String traViewPurchasesReports = 'tra_view_purchases_reports';

  // Customer Discount Requests permissions (SADA only)
  static const String customerDiscountRequests = 'customer_discount_requests';
  static const String customerDiscountRequestsAdd =
      'customer_discount_requests_add';
  static const String customerDiscountRequestsEdit =
      'customer_discount_requests_edit';
  static const String customerDiscountRequestsDelete =
      'customer_discount_requests_delete';
  static const String customerDiscountRequestsApprove =
      'customer_discount_requests_approve';
  static const String customerDiscountRequestsReject =
      'customer_discount_requests_reject';

  // Shops permissions (under customers module, SADA only)
  static const String customersShops = 'customers_shops';
  static const String customersShopsView = 'customers_shops_view';
  static const String customersShopsAdd = 'customers_shops_add';
  static const String customersShopsEdit = 'customers_shops_edit';
  static const String customersShopsDelete = 'customers_shops_delete';

  // Lodge/Guesthouse module -- opt-in per tenant (My Subscription -> Optional
  // Modules), NOT part of any client's compile-time feature flags since it's
  // a runtime subscription, not a flavor. See LODGE_MODULE.md/LODGE_API.md
  // on the backend for the full permission -> capability mapping.
  static const String lodge = 'lodge';
  static const String lodgeBookings = 'lodge_bookings';
  static const String lodgeBookingsAdd = 'lodge_bookings_add';
  static const String lodgeBookingsEdit = 'lodge_bookings_edit';
  static const String lodgeBookingsCancel = 'lodge_bookings_cancel';
  // Backdating a check-in date; server also enforces this (403).
  static const String lodgeBookingsDate = 'lodge_bookings_date';
  static const String lodgeBookingsDateRangeFilter =
      'lodge_bookings_date_range_filter';
  static const String lodgeCheckin = 'lodge_checkin';
  static const String lodgeCheckout = 'lodge_checkout';
  // Check-out with the remaining balance put on the guest's customer credit.
  static const String lodgeCredit = 'lodge_credit';
  static const String lodgePaymentsAdd = 'lodge_payments_add';
  static const String lodgePayments = 'lodge_payments';
  static const String lodgePaymentsEdit = 'lodge_payments_edit';
  static const String lodgePaymentsDelete = 'lodge_payments_delete';
  static const String lodgePaymentsDateRangeFilter =
      'lodge_payments_date_range_filter';
  static const String lodgeStatement = 'lodge_statement';
  static const String lodgeExtend = 'lodge_extend';
  static const String lodgeMove = 'lodge_move';
  static const String lodgeCalendar = 'lodge_calendar';
  static const String lodgeRooms = 'lodge_rooms';
  static const String lodgeRoomsAdd = 'lodge_rooms_add';
  static const String lodgeRoomsEdit = 'lodge_rooms_edit';
  static const String lodgeRoomsDelete = 'lodge_rooms_delete';
  static const String lodgeRoomsStatus = 'lodge_rooms_status';
  static const String lodgeMaintenance = 'lodge_maintenance';
  static const String lodgeMaintenanceAdd = 'lodge_maintenance_add';
  static const String lodgeMaintenanceDate = 'lodge_maintenance_date';
  static const String lodgeMaintenanceDelete = 'lodge_maintenance_delete';
  static const String lodgeExpenses = 'lodge_expenses';
  static const String lodgeExpensesAdd = 'lodge_expenses_add';
  static const String lodgeExpensesDate = 'lodge_expenses_date';
  static const String lodgeExpensesDelete = 'lodge_expenses_delete';
  static const String lodgeExpensesDateRangeFilter =
      'lodge_expenses_date_range_filter';
  static const String lodgeReports = 'lodge_reports';
  static const String lodgeReportsDateRangeFilter =
      'lodge_reports_date_range_filter';
  static const String lodgeDayClose = 'lodge_day_close';
  static const String lodgeDayCloseDate = 'lodge_day_close_date';
  static const String lodgeDayCloseEdit = 'lodge_day_close_edit';
  static const String lodgeGuests = 'lodge_guests';
  static const String lodgeForecast = 'lodge_forecast';
  static const String lodgeMessages = 'lodge_messages';
  static const String lodgeMessagesEdit = 'lodge_messages_edit';
}
