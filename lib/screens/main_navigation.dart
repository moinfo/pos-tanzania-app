import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../providers/auth_provider.dart';
import '../providers/theme_provider.dart';
import '../providers/permission_provider.dart';
import '../providers/location_provider.dart';
import '../models/permission_model.dart';
import '../services/api_service.dart';
import '../models/api_response.dart';
import '../models/app_notification.dart';
import '../widgets/permission_wrapper.dart';
import '../widgets/offline_indicator.dart';
import '../widgets/christmas_hat.dart';
import '../widgets/app_update_reminder.dart';
import '../utils/constants.dart';
import 'home_screen.dart';
import 'today_summary_screen.dart';
import 'contracts_screen.dart';
import 'contracts/contracts_shell.dart';
import 'contracts/contract_payments_screen.dart';
import 'contracts/contract_services_screen.dart';
import 'contracts/contract_payment_requests_screen.dart';
import 'contracts/contract_inspections_screen.dart';
import 'contracts/contract_messages_screen.dart';
import 'contracts/contract_theme.dart';
import 'z_report/z_reports_list_screen.dart';
import 'cash_submit_screen.dart';
import 'expenses_screen.dart';
import 'customers_screen.dart';
import 'suppliers_screen.dart';
import 'items_screen.dart';
import 'item_hierarchy_screen.dart';
import 'sales_screen.dart';
import 'sales_history_screen.dart';
import 'suspended_sales_screen.dart';
import 'receivings/receivings_list_screen.dart';
import 'banking/banking_list_screen.dart';
import 'financial_banking/financial_banking_screen.dart';
import 'profit_submit/profit_submit_list_screen.dart';
import 'transactions/transactions_screen.dart';
import 'transactions/customer_transactions_screen.dart';
import 'transactions/customer_balance_screen.dart';
import 'transactions/cash_basis_screen.dart';
import 'transactions/bank_basis_screen.dart';
import 'transactions/wakala_screen.dart';
import 'transactions/wakala_expenses_screen.dart';
import 'transactions/wakala_report_screen.dart';
import 'transactions/commission_screen.dart';
import 'transactions/capital_screen.dart';
import 'transactions/lipa_namba_screen.dart';
import 'transactions/lipa_namba_transactions_screen.dart';
import 'transactions/lipa_namba_fees_screen.dart';
import 'transactions/transactions_shell.dart';
import 'transactions/wakala_theme.dart';
import 'reports/reports_screen.dart';
import 'business_intelligence_screen.dart';
import 'stock_tracking/stock_tracking_screen.dart';
import 'reorder_levels/reorder_dashboard_screen.dart';
import 'stock_tracking/physical_stock_screen.dart';
import 'positions/positions_screen.dart';
import 'seller_report_screen.dart';
import 'login_screen.dart';
import 'settings_screen.dart';
import 'business_settings_screen.dart';
import 'linked_accounts_screen.dart';
import 'nfc_cards_screen.dart';
import 'nfc_confirmations_screen.dart';
import 'nfc_card_lookup_screen.dart';
import 'credits_screen.dart';
import 'suppliers_credits_screen.dart';
import 'tra/tra_main_screen.dart';
import 'shops_screen.dart';
import 'transfer_screen.dart';
import 'discount_requests_screen.dart';
import 'item_approvals_screen.dart';
import 'credit_sale_approvals_screen.dart';
import 'receiving_approvals_screen.dart';
import 'debt_payment_approvals_screen.dart';
import 'transfer_approvals_screen.dart';
import 'notifications_screen.dart';
import '../main.dart' show handlePushTap;
import 'cash_movements_screen.dart';
import 'production/production_shell.dart';
import 'lodge/lodge_shell.dart';
import 'lodge/lodge_menu_items.dart';

class MainNavigation extends StatefulWidget {
  final int initialIndex;

  const MainNavigation({super.key, this.initialIndex = 0});

  @override
  State<MainNavigation> createState() => _MainNavigationState();
}

class _MainNavigationState extends State<MainNavigation> with WidgetsBindingObserver {
  late int _selectedIndex;

  // Item change requests waiting for this user to approve. Drives the menu
  // badge; 0 means "nothing waiting" AND "not an approver" — both should
  // render nothing, so a single int is enough.
  int _pendingApprovals = 0;

  // Stock transfer requests waiting for this user to approve. Same
  // "0 means nothing to show" contract as _pendingApprovals, kept as a
  // separate counter since it is a distinct grant (transfers_approve) and
  // menu section from item approvals.
  int _pendingTransferApprovals = 0;

  // Credit sales queued by the tenant's opt-in "require approval for credit
  // sales" setting, waiting for this user to approve. Same "0 means nothing
  // to show" contract as _pendingApprovals, own counter since it is a
  // distinct grant (sales_approve_credit) and menu section.
  int _pendingCreditSaleApprovals = 0;

  // Customer debt/credit payments queued by the tenant's opt-in "require
  // approval for debt payments" setting, waiting for this user to approve.
  // Same "0 means nothing to show" contract as the others, own counter
  // since it is a distinct grant (credits_approve_payment) and menu section.
  int _pendingDebtPaymentApprovals = 0;

  // Receivings queued by the tenant's opt-in "require approval for
  // receivings" setting, waiting for this user to approve. Same "0 means
  // nothing to show" contract as the others, own counter since it is a
  // distinct grant (receivings_approve) and menu section.
  int _pendingReceivingApprovals = 0;

  /// Unread notifications, shown on the bell in the app bar.
  int _unreadNotifications = 0;

  // Drawer menu/submenu search -- filters the hand-authored drawer tree at
  // render time (see _filterDrawerItems) rather than duplicating every
  // entry into a separate searchable list.
  final TextEditingController _drawerSearchController = TextEditingController();
  String _drawerSearchQuery = '';

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _selectedIndex = widget.initialIndex;
    _checkAuthStatus();
    // Providers are not readable during initState.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _refreshPendingApprovals();
      _refreshPendingTransferApprovals();
      _refreshPendingCreditSaleApprovals();
      _refreshPendingDebtPaymentApprovals();
      _refreshPendingReceivingApprovals();
      _refreshNotificationCount();
      AppUpdateReminder.checkAndShow(context);
    });
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _drawerSearchController.dispose();
    super.dispose();
  }

  // ─── Drawer search ───────────────────────────────────────────────────────

  Widget _buildDrawerSearchField(bool isDark) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
      child: TextField(
        controller: _drawerSearchController,
        onChanged: (v) => setState(() => _drawerSearchQuery = v.trim().toLowerCase()),
        decoration: InputDecoration(
          hintText: 'Search menu',
          prefixIcon: const Icon(Icons.search, size: 20),
          suffixIcon: _drawerSearchQuery.isEmpty
              ? null
              : IconButton(
                  icon: const Icon(Icons.clear, size: 18),
                  onPressed: () {
                    _drawerSearchController.clear();
                    setState(() => _drawerSearchQuery = '');
                  },
                ),
          isDense: true,
          contentPadding: const EdgeInsets.symmetric(vertical: 10, horizontal: 12),
          filled: true,
          fillColor: isDark ? AppColors.darkBackground : Colors.grey[100],
          border: OutlineInputBorder(
            borderRadius: BorderRadius.circular(10),
            borderSide: BorderSide.none,
          ),
        ),
      ),
    );
  }

  /// True if [widget]'s own declared title/subtitle/children -- walked
  /// without a BuildContext, straight off each widget's public constructor
  /// fields -- contain [query] (already lower-cased). Lets drawer search
  /// filter the existing hand-authored PermissionWrapper/ListTile/
  /// ExpansionTile tree without rewriting it into a separate data model.
  bool _widgetMatchesSearch(Widget widget, String query) {
    if (widget is Text) {
      return (widget.data ?? '').toLowerCase().contains(query);
    }
    if (widget is ListTile) {
      if (widget.title != null && _widgetMatchesSearch(widget.title!, query)) {
        return true;
      }
      if (widget.subtitle != null && _widgetMatchesSearch(widget.subtitle!, query)) {
        return true;
      }
      return false;
    }
    if (widget is ExpansionTile) {
      if (_widgetMatchesSearch(widget.title, query)) return true;
      return widget.children.any((c) => _widgetMatchesSearch(c, query));
    }
    if (widget is PermissionWrapper) {
      return _widgetMatchesSearch(widget.child, query);
    }
    if (widget is Row) return widget.children.any((c) => _widgetMatchesSearch(c, query));
    if (widget is Column) return widget.children.any((c) => _widgetMatchesSearch(c, query));
    if (widget is Padding) {
      return widget.child != null && _widgetMatchesSearch(widget.child!, query);
    }
    if (widget is Container) {
      return widget.child != null && _widgetMatchesSearch(widget.child!, query);
    }
    if (widget is Center) {
      return widget.child != null && _widgetMatchesSearch(widget.child!, query);
    }
    return false;
  }

  /// Rebuilds [widget] for search display: an [ExpansionTile] that matched
  /// only through a child is force-expanded (fresh key so `initiallyExpanded`
  /// re-applies) and narrowed to just its matching children; anything else
  /// is returned unchanged.
  Widget _rebuildForSearch(Widget widget, String query) {
    if (widget is PermissionWrapper) {
      return PermissionWrapper(
        permissionId: widget.permissionId,
        moduleId: widget.moduleId,
        anyPermissions: widget.anyPermissions,
        allPermissions: widget.allPermissions,
        fallback: widget.fallback,
        showFallbackForNoPermission: widget.showFallbackForNoPermission,
        child: _rebuildForSearch(widget.child, query),
      );
    }
    if (widget is ExpansionTile) {
      final ownMatches = _widgetMatchesSearch(widget.title, query);
      final children = ownMatches
          ? widget.children
          : widget.children.where((c) => _widgetMatchesSearch(c, query)).toList();
      return ExpansionTile(
        key: ValueKey('drawer-search-${widget.title.hashCode}-$query'),
        leading: widget.leading,
        title: widget.title,
        childrenPadding: widget.childrenPadding,
        initiallyExpanded: true,
        children: children,
      );
    }
    return widget;
  }

  /// Filters the drawer's existing item list down to entries matching
  /// [query] (menu or submenu title), auto-expanding any group whose match
  /// is inside it. Returns [items] unchanged when [query] is empty.
  List<Widget> _filterDrawerItems(String query, List<Widget> items) {
    if (query.isEmpty) return items;
    return items
        .where((w) => w is! Divider && _widgetMatchesSearch(w, query))
        .map((w) => _rebuildForSearch(w, query))
        .toList();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // Refresh permissions whenever the app returns to the foreground, so a
    // grant revoked while the app was backgrounded takes effect immediately
    // (the menu rebuilds and the user loses the screens they no longer have).
    if (state == AppLifecycleState.resumed) {
      _refreshPermissions();
      _refreshPendingApprovals();
      _refreshPendingTransferApprovals();
      _refreshPendingCreditSaleApprovals();
      _refreshPendingDebtPaymentApprovals();
      _refreshPendingReceivingApprovals();
      _refreshNotificationCount();
    }
  }

  /// Pull the latest permissions from the server if authenticated.
  /// PermissionWrapper listens to PermissionProvider, so a successful refresh
  /// rebuilds the drawer/menu automatically — no manual invalidation needed.
  void _refreshPermissions() {
    if (!mounted) return;
    final authProvider = context.read<AuthProvider>();
    if (authProvider.isAuthenticated) {
      context.read<PermissionProvider>().fetchPermissions();
    }
  }

  /// Unread notification count for the bell.
  ///
  /// Cheap on purpose -- its own endpoint, so the badge never pulls the
  /// whole list. Runs on the same demand-driven moments as the approvals
  /// count rather than on a timer.
  Future<void> _refreshNotificationCount() async {
    if (!mounted) return;
    if (!context.read<AuthProvider>().isAuthenticated) return;

    final apiService = ApiService();
    final results = await Future.wait([
      apiService.getUnreadNotificationCount(),
      // limit: 1 -- only total_unread is needed for the badge, not the
      // notification bodies the full list carries.
      apiService.getLinkedNotificationSummary(limit: 1),
    ]);
    if (!mounted) return;

    final response = results[0] as ApiResponse<int>;
    final linkedResponse = results[1] as ApiResponse<LinkedNotificationSummary>;

    // A failed call keeps the last known count: an absent badge means "all
    // read", and a network blip must not be able to claim that.
    if (!response.isSuccess || response.data == null) return;

    final linkedUnread = linkedResponse.isSuccess && linkedResponse.data != null
        ? linkedResponse.data!.totalUnread
        : 0;
    final total = response.data! + linkedUnread;
    if (total != _unreadNotifications) {
      setState(() => _unreadNotifications = total);
    }
  }

  /// Pull the count of item changes awaiting approval.
  ///
  /// Deliberately NOT on the 30s permission poll: approvals are a low-traffic
  /// workflow and that would be two extra requests a minute, forever. Instead
  /// this runs on the moments the number is about to be looked at — app
  /// start, resume, menu open, and returning from the approvals screen.
  ///
  /// Gated on the grant because employees WITHOUT items_approve are precisely
  /// the ones whose saves get staged; calling for them would 403 every time.
  Future<void> _refreshPendingApprovals() async {
    if (!mounted) return;
    final authProvider = context.read<AuthProvider>();
    final permissionProvider = context.read<PermissionProvider>();

    if (!authProvider.isAuthenticated ||
        !permissionProvider.hasPermission(PermissionIds.itemsApprove)) {
      if (mounted && _pendingApprovals != 0) {
        setState(() => _pendingApprovals = 0);
      }
      return;
    }

    final response = await ApiService().getItemApprovalsPendingCount();
    if (!mounted) return;

    // On failure keep the last known count rather than flashing to zero —
    // "no badge" reads as "nothing waiting", which a network blip must not fake.
    if (response.isSuccess && response.data != null && response.data != _pendingApprovals) {
      setState(() => _pendingApprovals = response.data!);
    }
  }

  /// Pull the count of transfer requests awaiting approval. Same demand-driven
  /// cadence and "keep last known count on failure" behaviour as
  /// _refreshPendingApprovals, for the same reasons — see its doc comment.
  Future<void> _refreshPendingTransferApprovals() async {
    if (!mounted) return;
    final authProvider = context.read<AuthProvider>();
    final permissionProvider = context.read<PermissionProvider>();

    if (!authProvider.isAuthenticated ||
        !permissionProvider.hasPermission(PermissionIds.transfersApprove)) {
      if (mounted && _pendingTransferApprovals != 0) {
        setState(() => _pendingTransferApprovals = 0);
      }
      return;
    }

    final response = await ApiService().getTransferApprovalsPendingCount();
    if (!mounted) return;

    if (response.isSuccess &&
        response.data != null &&
        response.data != _pendingTransferApprovals) {
      setState(() => _pendingTransferApprovals = response.data!);
    }
  }

  /// Pull the count of credit sales awaiting approval. Same demand-driven
  /// cadence and "keep last known count on failure" behaviour as
  /// _refreshPendingApprovals, for the same reasons -- see its doc comment.
  Future<void> _refreshPendingCreditSaleApprovals() async {
    if (!mounted) return;
    final authProvider = context.read<AuthProvider>();
    final permissionProvider = context.read<PermissionProvider>();

    if (!authProvider.isAuthenticated ||
        !permissionProvider.hasPermission(PermissionIds.salesApproveCredit)) {
      if (mounted && _pendingCreditSaleApprovals != 0) {
        setState(() => _pendingCreditSaleApprovals = 0);
      }
      return;
    }

    final response = await ApiService().getCreditSalesPendingCount();
    if (!mounted) return;

    if (response.isSuccess &&
        response.data != null &&
        response.data != _pendingCreditSaleApprovals) {
      setState(() => _pendingCreditSaleApprovals = response.data!);
    }
  }

  /// Pull the count of debt/credit payments awaiting approval. Same
  /// demand-driven cadence and "keep last known count on failure" behaviour
  /// as _refreshPendingApprovals, for the same reasons -- see its doc comment.
  Future<void> _refreshPendingDebtPaymentApprovals() async {
    if (!mounted) return;
    final authProvider = context.read<AuthProvider>();
    final permissionProvider = context.read<PermissionProvider>();

    if (!authProvider.isAuthenticated ||
        !permissionProvider.hasPermission(PermissionIds.creditsApprovePayment)) {
      if (mounted && _pendingDebtPaymentApprovals != 0) {
        setState(() => _pendingDebtPaymentApprovals = 0);
      }
      return;
    }

    final response = await ApiService().getDebtPaymentsPendingCount();
    if (!mounted) return;

    if (response.isSuccess &&
        response.data != null &&
        response.data != _pendingDebtPaymentApprovals) {
      setState(() => _pendingDebtPaymentApprovals = response.data!);
    }
  }

  /// Pull the count of receivings awaiting approval. Same demand-driven
  /// cadence and "keep last known count on failure" behaviour as
  /// _refreshPendingApprovals, for the same reasons -- see its doc comment.
  Future<void> _refreshPendingReceivingApprovals() async {
    if (!mounted) return;
    final authProvider = context.read<AuthProvider>();
    final permissionProvider = context.read<PermissionProvider>();

    if (!authProvider.isAuthenticated ||
        !permissionProvider.hasPermission(PermissionIds.receivingsApprove)) {
      if (mounted && _pendingReceivingApprovals != 0) {
        setState(() => _pendingReceivingApprovals = 0);
      }
      return;
    }

    final response = await ApiService().getReceivingApprovalsPendingCount();
    if (!mounted) return;

    if (response.isSuccess &&
        response.data != null &&
        response.data != _pendingReceivingApprovals) {
      setState(() => _pendingReceivingApprovals = response.data!);
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // Listen for authentication changes
    final authProvider = context.watch<AuthProvider>();

    // If user is no longer authenticated, redirect to login
    if (!authProvider.isAuthenticated && !authProvider.isLoading) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) {
          Navigator.of(context).pushReplacement(
            MaterialPageRoute(builder: (_) => const LoginScreen()),
          );
        }
      });
    }
  }

  /// Periodic check for auth token validity + permission freshness
  Future<void> _checkAuthStatus() async {
    // Check every 30 seconds if token still exists
    while (mounted) {
      await Future.delayed(const Duration(seconds: 30));
      if (mounted) {
        final authProvider = context.read<AuthProvider>();
        await authProvider.checkTokenValidity();
        if (!mounted) return;

        if (!authProvider.isAuthenticated) {
          // The token was cleared elsewhere (e.g. a 401 from any API call) --
          // checkTokenValidity() only flips the flag, nothing else was
          // watching it, so without this the user was stranded on this same
          // screen with zero permissions ("No access to any screens") rather
          // than being bounced back to the login screen.
          Navigator.of(context).pushAndRemoveUntil(
            MaterialPageRoute(builder: (_) => const LoginScreen()),
            (route) => false,
          );
          return;
        }

        // Re-pull permissions on the same cadence so a revoked grant takes
        // effect within ~30s even if the app stays in the foreground.
        await context.read<PermissionProvider>().fetchPermissions();
      }
    }
  }

  /// True when the tenant subscribed to Lodge alone, with none of the other
  /// retail modules this app knows about. Lodge is a runtime per-tenant
  /// subscription (My Subscription -> Optional Modules), not a compile-time
  /// client flavor, so this can only be decided from the live grant set --
  /// never from ApiService.currentClient.features.
  ///
  /// `home` is deliberately NOT part of the "other modules" check: it is
  /// granted to effectively every employee regardless of which modules the
  /// tenant actually subscribes to (confirmed against a real lodge-only
  /// tenant), so its presence says nothing about whether this is a retail
  /// tenant.
  bool _isLodgeOnlyTenant(PermissionProvider permissionProvider) {
    if (!permissionProvider.hasPermission(PermissionIds.lodge)) return false;

    final hasOtherModules = permissionProvider.hasPermission(PermissionIds.sales) ||
        permissionProvider.hasPermission(PermissionIds.items) ||
        permissionProvider.hasPermission(PermissionIds.receivings) ||
        permissionProvider.hasPermission(PermissionIds.cashSubmit) ||
        permissionProvider.hasPermission(PermissionIds.expenses) ||
        permissionProvider.hasPermission(PermissionIds.customers) ||
        permissionProvider.hasPermission(PermissionIds.suppliers) ||
        permissionProvider.hasPermission(PermissionIds.contracts) ||
        permissionProvider.hasPermission(PermissionIds.production) ||
        permissionProvider.hasPermission(PermissionIds.reports) ||
        permissionProvider.hasPermission(PermissionIds.transactions) ||
        permissionProvider.hasPermission(PermissionIds.banking);

    return !hasOtherModules;
  }

  /// Same pattern as [_isLodgeOnlyTenant], for a tenant that bought e-Contract
  /// alone (My Subscription -> Optional Modules -> e-Contract, or the
  /// standalone e-Contract package) with none of the other retail modules.
  /// `home` is excluded from the "other modules" check for the same reason
  /// as Lodge's: it's granted to effectively every employee regardless of
  /// subscribed modules, so its presence says nothing on its own.
  bool _isContractsOnlyTenant(PermissionProvider permissionProvider) {
    if (!permissionProvider.hasPermission(PermissionIds.contracts)) return false;

    final hasOtherModules = permissionProvider.hasPermission(PermissionIds.lodge) ||
        permissionProvider.hasPermission(PermissionIds.sales) ||
        permissionProvider.hasPermission(PermissionIds.items) ||
        permissionProvider.hasPermission(PermissionIds.receivings) ||
        permissionProvider.hasPermission(PermissionIds.cashSubmit) ||
        permissionProvider.hasPermission(PermissionIds.expenses) ||
        permissionProvider.hasPermission(PermissionIds.customers) ||
        permissionProvider.hasPermission(PermissionIds.suppliers) ||
        permissionProvider.hasPermission(PermissionIds.production) ||
        permissionProvider.hasPermission(PermissionIds.reports) ||
        permissionProvider.hasPermission(PermissionIds.transactions) ||
        permissionProvider.hasPermission(PermissionIds.banking);

    return !hasOtherModules;
  }

  /// Same pattern as [_isLodgeOnlyTenant]/[_isContractsOnlyTenant], for a
  /// tenant that bought e-Wakala alone (standalone package, or My
  /// Subscription -> Optional Modules -> e-Wakala) with none of the other
  /// retail modules. A Wakala-only admin can still end up holding
  /// location-scoped sales/items/receivings grants on a default stock
  /// location created for their tenant (a data artifact, not a real
  /// subscription) -- those don't belong to this check, which only cares
  /// about the bare module permission actually being granted.
  bool _isTransactionsOnlyTenant(PermissionProvider permissionProvider) {
    if (!permissionProvider.hasPermission(PermissionIds.transactions)) return false;

    final hasOtherModules = permissionProvider.hasPermission(PermissionIds.lodge) ||
        permissionProvider.hasPermission(PermissionIds.contracts) ||
        permissionProvider.hasPermission(PermissionIds.sales) ||
        permissionProvider.hasPermission(PermissionIds.items) ||
        permissionProvider.hasPermission(PermissionIds.receivings) ||
        permissionProvider.hasPermission(PermissionIds.cashSubmit) ||
        permissionProvider.hasPermission(PermissionIds.expenses) ||
        permissionProvider.hasPermission(PermissionIds.customers) ||
        permissionProvider.hasPermission(PermissionIds.suppliers) ||
        permissionProvider.hasPermission(PermissionIds.production) ||
        permissionProvider.hasPermission(PermissionIds.reports) ||
        permissionProvider.hasPermission(PermissionIds.banking);

    return !hasOtherModules;
  }

  // Screen configuration with permissions
  // IMPORTANT: All screens MUST have permission checks based on ospos_permissions table
  // Built dynamically to support client-specific screens
  // - SADA: Home, Sales, Expenses, Summary (or Transactions if no stock location)
  //   -- Contracts, Shops and Reports live in the drawer only, not as tabs
  // - Leruma: Home, Sales, Expenses, Summary, Seller -- Reports lives in the drawer
  // - Come & Save: Home, Sales, Expenses, Summary (or Transactions if no stock location)
  //   -- Reports lives in the drawer
  // - Lodge-only tenant: LodgeShell alone (see _isLodgeOnlyTenant) -- the
  //   module becomes this tenant's whole app (its own bottom nav: Board,
  //   Bookings, Calendar, Rooms, More) rather than a drawer add-on.
  // - Contracts-only tenant: ContractsScreen alone (see
  //   _isContractsOnlyTenant), same reasoning -- e-Contract is a runtime
  //   per-tenant subscription (standalone package, or My Subscription ->
  //   Optional Modules -> e-Contract) independent of client flavor, so this
  //   is decided from the live grant set, not from `features.hasContracts`
  //   (that flag only controls whether the *regular* multi-tab layout below
  //   adds a Contracts tab for a full-package tenant).
  List<Map<String, dynamic>> _buildScreenConfigs(PermissionProvider permissionProvider, LocationProvider locationProvider, String? userId) {
    if (_isLodgeOnlyTenant(permissionProvider)) {
      return [
        {
          'screen': LodgeShell(key: ValueKey('lodge_shell_$userId')),
          'icon': Icons.hotel,
          'label': 'Lodge',
          'permission': PermissionIds.lodge,
        },
      ];
    }

    if (_isContractsOnlyTenant(permissionProvider)) {
      return [
        {
          'screen': ContractsShell(key: ValueKey('contracts_shell_$userId')),
          'icon': Icons.assignment,
          'label': 'Contracts',
          'permission': PermissionIds.contracts,
        },
      ];
    }

    if (_isTransactionsOnlyTenant(permissionProvider)) {
      return [
        {
          'screen': TransactionsShell(key: ValueKey('transactions_shell_$userId')),
          'icon': Icons.swap_horiz,
          'label': 'Transactions',
          'permission': PermissionIds.transactions,
        },
      ];
    }

    final isLeruma = ApiService.currentClient?.id == 'leruma';
    final hasDiscountRequests = ApiService.currentClient?.features.hasDiscountRequests ?? false;

    // Check if user has a stock location assigned
    final hasStockLocation = locationProvider.selectedLocation != null ||
        locationProvider.allowedLocations.isNotEmpty;

    // Check if user has transactions permission (Come & Save)
    final hasTransactionsPermission = permissionProvider.hasPermission(PermissionIds.transactions) ||
        permissionProvider.hasModulePermission(PermissionIds.transactions);

    // Use user ID as key to force widget recreation on user change
    final userKey = ValueKey('user_$userId');

    final configs = <Map<String, dynamic>>[
      {
        'screen': HomeScreen(key: userKey),
        'icon': Icons.home,
        'label': 'Home',
        'permission': PermissionIds.home, // module: home
      },
      {
        'screen': SalesScreen(key: ValueKey('sales_$userId')),
        'icon': Icons.shopping_cart,
        'label': 'Sales',
        'permission': PermissionIds.sales, // module: sales
      },
      {
        'screen': ExpensesScreen(key: ValueKey('expenses_$userId')),
        'icon': Icons.receipt_long,
        'label': 'Expenses',
        'permission': PermissionIds.expenses, // module: expenses
      },
    ];

    // Cash Submit - hidden for Leruma (they use their own Seller flow).
    // Label shortened to "Cash" so it doesn't clip in the bottom nav.
    if (!isLeruma) {
      configs.add({
        'screen': CashSubmitScreen(key: ValueKey('cash_submit_$userId')),
        'icon': Icons.attach_money,
        'label': 'Cash',
        'permission': PermissionIds.cashSubmit, // module: cash_submit
      });
    }

    // Banking - hidden for clients using Financial Banking instead (Leruma)
    if (!(ApiService.currentClient?.features.hasFinancialBanking ?? false)) {
      configs.add({
        'screen': BankingListScreen(key: ValueKey('banking_$userId')),
        'icon': Icons.account_balance,
        'label': 'Banking',
        'permission': PermissionIds.cashSubmitBanking,
      });
    }

    // Add Transactions screen if user has NO stock location but has transactions permission
    // Available for both SADA and Come & Save clients
    if (hasTransactionsPermission && !hasStockLocation) {
      configs.add({
        'screen': TransactionsScreen(key: ValueKey('transactions_$userId')),
        'icon': Icons.swap_horiz,
        'label': 'Transactions',
        'permission': PermissionIds.transactions, // module: transactions
      });
    }

    // Add Seller screen for Leruma only
    if (isLeruma) {
      configs.add({
        'screen': SellerReportScreen(key: ValueKey('seller_$userId')),
        'icon': Icons.person_outline,
        'label': 'Seller',
        'permission': PermissionIds.cashSubmitSellerReport, // Leruma seller report
        'lerumaOnly': true, // Flag for Leruma-specific screen
      });
    }

    // Summary - kept last in the bottom nav per request.
    configs.add({
      'screen': TodaySummaryScreen(key: ValueKey('summary_$userId')),
      'icon': Icons.summarize,
      'label': 'Summary',
      'permission': PermissionIds.cashSubmit, // module: cash_submit
    });

    // Contracts, Shops and Reports moved out of the bottom nav into the
    // drawer only (too many tabs made labels clip on smaller phones) --
    // see the drawer's "Contracts", "Shops" and "Reports" entries below.

    return configs;
  }

  void _onItemTapped(int index) {
    setState(() {
      _selectedIndex = index;
    });
  }

  /// Switch to a bottom-nav tab by label, looked up in the already
  /// permission-filtered availableScreens list -- _selectedIndex indexes
  /// into that filtered list, not the raw _buildScreenConfigs() order, so a
  /// hardcoded index would drift whenever an earlier tab is filtered out.
  void _goToTab(List<Map<String, dynamic>> availableScreens, String label) {
    final index = availableScreens.indexWhere((config) => config['label'] == label);
    if (index != -1) {
      _onItemTapped(index);
    }
  }

  /// Build flat AppBar
  Widget _buildCurvedAppBar(bool isDark, ThemeProvider themeProvider) {
    final appBarColor = isDark ? AppColors.darkSurface : AppColors.brandPrimary;

    return Container(
      decoration: BoxDecoration(
        color: appBarColor,
      ),
      child: SafeArea(
        bottom: false,
        child: SizedBox(
          height: 56,
          child: Row(
            children: [
              // Menu button
              Builder(
                builder: (context) => Stack(
                  alignment: Alignment.center,
                  children: [
                    IconButton(
                      icon: const Icon(Icons.menu, color: Colors.white, size: 26),
                      onPressed: () => Scaffold.of(context).openDrawer(),
                      tooltip: 'Menu',
                    ),
                    // A dot, not a number: the drawer is closed most of the
                    // time, so this only has to say "there is something to
                    // look at". The exact count is one tap away.
                    if (_pendingApprovals > 0 || _pendingTransferApprovals > 0)
                      Positioned(
                        top: 10,
                        right: 10,
                        child: IgnorePointer(
                          child: Container(
                            width: 9,
                            height: 9,
                            decoration: BoxDecoration(
                              color: AppColors.error,
                              shape: BoxShape.circle,
                              border: Border.all(color: Colors.white, width: 1.2),
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
              // Logo + Title
              Expanded(
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    if (ApiService.currentClient?.logoUrl != null)
                      Padding(
                        padding: const EdgeInsets.only(right: 8),
                        child: Stack(
                          clipBehavior: Clip.none,
                          children: [
                            Image.asset(
                              ApiService.currentClient!.logoUrl!,
                              height: 32,
                              width: 32,
                              errorBuilder: (_, __, ___) => const SizedBox.shrink(),
                            ),
                            Positioned(
                              top: -9,
                              left: 7,
                              child: Transform.rotate(
                                angle: -0.15,
                                child: const ChristmasHat(size: 19),
                              ),
                            ),
                          ],
                        ),
                      ),
                    Text(
                      ApiService.currentClient?.displayName ?? AppConstants.appName,
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 20,
                        fontWeight: FontWeight.bold,
                        letterSpacing: 0.5,
                      ),
                    ),
                  ],
                ),
              ),
              // Switch business (linked accounts) - multi-tenant clients only
              if (ApiService.currentClient?.features.hasMultiTenant == true)
                IconButton(
                  icon: const Icon(
                    Icons.swap_horizontal_circle_outlined,
                    color: Colors.white,
                    size: 26,
                  ),
                  onPressed: () => Navigator.push(
                    context,
                    MaterialPageRoute(
                        builder: (_) => const LinkedAccountsScreen()),
                  ),
                  tooltip: 'Switch Business',
                ),
              // Offline/sync status -- self-hides via hasOfflineMode when
              // the client flavor doesn't have offline mode switched on.
              // Was only ever shown on the login screen before, so there
              // was nowhere to see "N sales pending sync" or retry a
              // failed one while actually using the app.
              const Padding(
                padding: EdgeInsets.only(right: 4),
                child: OfflineIndicator(compact: true),
              ),
              // Notifications. Everything the system has told this user, in
              // one place -- the rows exist whether or not the push arrived,
              // so this is where a missed notification is found.
              Stack(
                alignment: Alignment.center,
                children: [
                  IconButton(
                    icon: const Icon(Icons.notifications_none,
                        color: Colors.white, size: 26),
                    tooltip: 'Notifications',
                    onPressed: () async {
                      await Navigator.push(
                        context,
                        MaterialPageRoute(
                          builder: (_) => NotificationsScreen(
                            onOpen: (type, data) => handlePushTap({
                              'type': type,
                              ...data.map((k, v) => MapEntry(k, v)),
                            }),
                          ),
                        ),
                      );
                      // Reading them there changes the count here.
                      _refreshNotificationCount();
                    },
                  ),
                  if (_unreadNotifications > 0)
                    Positioned(
                      top: 8,
                      right: 6,
                      child: IgnorePointer(
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 5, vertical: 1),
                          constraints: const BoxConstraints(minWidth: 17),
                          decoration: BoxDecoration(
                            color: AppColors.error,
                            borderRadius: BorderRadius.circular(9),
                            border: Border.all(color: Colors.white, width: 1.2),
                          ),
                          child: Text(
                            _unreadNotifications > 99
                                ? '99+'
                                : '$_unreadNotifications',
                            textAlign: TextAlign.center,
                            style: const TextStyle(
                              color: Colors.white,
                              fontSize: 10,
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                        ),
                      ),
                    ),
                ],
              ),
              // Dark mode toggle
              IconButton(
                icon: Icon(
                  isDark ? Icons.light_mode : Icons.dark_mode,
                  color: Colors.white,
                  size: 26,
                ),
                onPressed: () => themeProvider.toggleTheme(),
                tooltip: isDark ? 'Light Mode' : 'Dark Mode',
              ),
            ],
          ),
        ),
      ),
    );
  }

  /// Build drawer avatar with profile picture (Leruma feature) or default icon
  /// A drawer row that opens the production shell on a given tab.
  ///
  /// The index must line up with ProductionShell's destination list, which is
  /// itself permission-filtered -- the shell clamps an out-of-range index, so
  /// a user without Reports landing on 2 still opens something sensible.
  Widget _productionEntry(
      BuildContext context, IconData icon, String label, int index) {
    return ListTile(
      leading: Icon(icon, color: AppColors.brandPrimary),
      title: Text(label),
      onTap: () {
        Navigator.pop(context);
        Navigator.push(
          context,
          MaterialPageRoute(
              builder: (_) => ProductionShell(initialIndex: index)),
        );
      },
    );
  }

  /// Small count pill for menu entries. Caps at 99+ so a long backlog cannot
  /// stretch the row and push the label out of the drawer.
  Widget _buildCountBadge(int count) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
      constraints: const BoxConstraints(minWidth: 22),
      decoration: BoxDecoration(
        color: AppColors.error,
        borderRadius: BorderRadius.circular(11),
      ),
      child: Text(
        count > 99 ? '99+' : '$count',
        textAlign: TextAlign.center,
        style: const TextStyle(
          color: Colors.white,
          fontSize: 11.5,
          fontWeight: FontWeight.bold,
        ),
      ),
    );
  }

  /// Section label for the Transactions/e-Wakala drawer group (Money,
  /// Books, Wakala, Lipa Namba) -- "Ledger chip" mode's grouped-list
  /// pattern, so setup and transactions stay easy to scan.
  Widget _drawerGroupLabel(String text) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 14, 20, 4),
      child: Text(text.toUpperCase(),
          style: WakalaTheme.body(size: 12, weight: FontWeight.w700, color: const Color(0xFF6C757D)).copyWith(letterSpacing: 1.2)),
    );
  }

  Widget _buildDrawerAvatar(dynamic user, bool isDark) {
    final hasCommissionDashboard = ApiService.currentClient?.features.hasCommissionDashboard ?? false;
    final profilePicture = user?.profilePicture;

    // Show profile picture only for Leruma (hasCommissionDashboard) and if picture exists
    if (hasCommissionDashboard && profilePicture != null && profilePicture.isNotEmpty) {
      return Container(
        width: 60,
        height: 60,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          color: isDark ? AppColors.darkCard : Colors.white,
        ),
        child: ClipOval(
          child: Image.network(
            profilePicture,
            width: 60,
            height: 60,
            fit: BoxFit.cover,
            loadingBuilder: (context, child, loadingProgress) {
              if (loadingProgress == null) return child;
              // Skeleton placeholder while loading
              return Container(
                width: 60,
                height: 60,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: Colors.grey.withOpacity(0.3),
                ),
                child: Icon(
                  Icons.person,
                  size: 30,
                  color: Colors.grey.withOpacity(0.5),
                ),
              );
            },
            errorBuilder: (context, error, stackTrace) {
              return Icon(
                Icons.person,
                size: 40,
                color: isDark ? AppColors.darkText : AppColors.brandPrimary,
              );
            },
          ),
        ),
      );
    }

    // Default avatar with icon
    return CircleAvatar(
      radius: 30,
      backgroundColor: isDark ? AppColors.darkCard : Colors.white,
      child: Icon(
        Icons.person,
        size: 40,
        color: isDark ? AppColors.darkText : AppColors.brandPrimary,
      ),
    );
  }

  /// A Contracts-only or Transactions-only tenant gets that mode's own
  /// drawer header ("Road" art / SIM-chip art, same header color as every
  /// other screen in that mode) instead of the plain DrawerHeader every
  /// other tenant type keeps. Scoped to those two tenant types only (not a
  /// shared base widget) so it stays consistent with the "ZISIINGILIANE"
  /// constraint: neither mode's styling leaks into shared chrome for a
  /// tenant that didn't buy that module.
  Widget _buildDrawerHeader(dynamic user, bool isDark, PermissionProvider permissionProvider) {
    if (_isTransactionsOnlyTenant(permissionProvider)) {
      return Container(
        height: 190,
        width: double.infinity,
        clipBehavior: Clip.antiAlias,
        decoration: BoxDecoration(color: isDark ? AppColors.darkSurface : AppColors.secondary),
        child: Stack(
          children: [
            const Positioned(right: 10, bottom: 14, child: SimChipArt(width: 104)),
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 24, 20, 18),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  Container(
                    width: 64,
                    height: 64,
                    decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(18)),
                    child: const Icon(Icons.person, color: AppColors.primary, size: 34),
                  ),
                  const SizedBox(height: 12),
                  Text(
                    user?.displayName ?? 'Wakala Admin',
                    style: WakalaTheme.display(size: 22, weight: FontWeight.w700, color: Colors.white),
                  ),
                  if (user?.email != null && user!.email!.isNotEmpty)
                    Text(
                      user.email!,
                      style: WakalaTheme.body(size: 14, color: const Color(0xFFE9ECEF)),
                    ),
                ],
              ),
            ),
            Positioned(
              left: 0,
              right: 0,
              bottom: 0,
              child: SizedBox(
                height: 4,
                child: Row(
                  children: const [
                    Expanded(child: ColoredBox(color: AppColors.primary)),
                    Expanded(child: ColoredBox(color: AppColors.warning)),
                    Expanded(child: ColoredBox(color: AppColors.success)),
                  ],
                ),
              ),
            ),
          ],
        ),
      );
    }

    if (!_isContractsOnlyTenant(permissionProvider)) {
      return DrawerHeader(
        decoration: BoxDecoration(
          color: isDark ? AppColors.darkSurface : AppColors.brandPrimary,
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisAlignment: MainAxisAlignment.end,
          children: [
            // Profile picture (Leruma feature) or default icon
            _buildDrawerAvatar(user, isDark),
            const SizedBox(height: 12),
            Text(
              user?.displayName ?? 'User',
              style: TextStyle(
                color: isDark ? AppColors.darkText : Colors.white,
                fontSize: 18,
                fontWeight: FontWeight.bold,
              ),
            ),
            if (user?.email != null && user!.email!.isNotEmpty)
              Text(
                user.email!,
                style: TextStyle(
                  color: isDark ? AppColors.darkTextLight : Colors.white70,
                  fontSize: 14,
                ),
              ),
          ],
        ),
      );
    }

    return Container(
      height: 180,
      width: double.infinity,
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(color: isDark ? AppColors.darkSurface : AppColors.primaryDark),
      child: Stack(
        children: [
          const Positioned(right: -4, bottom: 0, child: RoadArt(width: 150)),
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 20, 20, 18),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisAlignment: MainAxisAlignment.end,
              children: [
                _buildDrawerAvatar(user, isDark),
                const SizedBox(height: 12),
                Text(
                  user?.displayName ?? 'Contract Admin',
                  style: ContractTheme.display(size: 19, weight: FontWeight.w800, color: Colors.white),
                ),
                if (user?.email != null && user!.email!.isNotEmpty)
                  Text(
                    user.email!,
                    style: ContractTheme.body(size: 13.5, color: Colors.white70),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final authProvider = context.watch<AuthProvider>();
    final themeProvider = context.watch<ThemeProvider>();
    final permissionProvider = context.watch<PermissionProvider>();
    final locationProvider = context.watch<LocationProvider>();
    final user = authProvider.user;
    final isDark = themeProvider.isDarkMode;

    // Build screen configs based on permissions, location, and user ID
    // User ID is used as key to force widget recreation on user change (fixes cache issue)
    final screenConfigs = _buildScreenConfigs(permissionProvider, locationProvider, user?.id);

    // Filter screens based on permissions AND client features
    final availableScreens = <Map<String, dynamic>>[];
    final Map<int, int> indexMapping = {}; // Maps bottom nav index to screen config index

    // Get current client's features
    final currentClient = ApiService.currentClient;
    final features = currentClient?.features;

    for (int i = 0; i < screenConfigs.length; i++) {
      final config = screenConfigs[i];
      final permission = config['permission'] as String?;
      final label = config['label'] as String;

      // Skip if no permission specified (shouldn't happen but prevents crash)
      if (permission == null) continue;

      // Check if feature is enabled for this client
      // (Contracts isn't gated here -- _buildScreenConfigs already decides
      // whether to include it, either via the client's hasContracts flag
      // for the regular multi-tab layout, or purely from the tenant's own
      // `contracts` grant for a contracts-only tenant's single-tab layout;
      // gating on hasContracts again here would wrongly strip that single
      // tab out for a contracts-only tenant on a client build that doesn't
      // set hasContracts.)
      bool featureEnabled = true;
      if (features != null) {
        switch (permission) {
          case PermissionIds.zreports:
            featureEnabled = features.hasZReports;
            break;
          case PermissionIds.cashSubmit:
            featureEnabled = features.hasCashSubmit;
            break;
          case PermissionIds.banking:
            featureEnabled = features.hasBanking;
            break;
          case PermissionIds.profitSubmit:
            featureEnabled = features.hasProfitSubmit;
            break;
          case PermissionIds.expenses:
            featureEnabled = features.hasExpenses;
            break;
          case PermissionIds.customers:
            featureEnabled = features.hasCustomers;
            break;
          case PermissionIds.suppliers:
            featureEnabled = features.hasSuppliers;
            break;
          case PermissionIds.items:
            featureEnabled = features.hasItems;
            break;
          case PermissionIds.receivings:
            featureEnabled = features.hasReceivings;
            break;
          case PermissionIds.sales:
            featureEnabled = features.hasSales;
            break;
        }
      }

      // Skip if feature is not enabled for this client
      if (!featureEnabled) {
        print('🚫 $label feature is disabled for client ${currentClient?.displayName}');
        continue;
      }

      // Check if user has the required permission
      // For module permissions, also check if user has any sub-permission
      final hasPermission = permissionProvider.hasPermission(permission) ||
          permissionProvider.hasModulePermission(permission);

      if (hasPermission) {
        indexMapping[availableScreens.length] = i;
        availableScreens.add(config);
      }
    }

    // Adjust selected index if current selection is not available
    if (_selectedIndex >= availableScreens.length) {
      _selectedIndex = 0;
    }

    return Scaffold(
      extendBody: true, // Allow body to extend behind bottom nav
      // Refresh permissions the moment the menu is opened, so the entries the
      // user sees always reflect the latest server-side grants.
      onDrawerChanged: (isOpened) {
        if (isOpened) {
          _refreshPermissions();
          _refreshPendingApprovals();
          _refreshPendingTransferApprovals();
          _refreshPendingCreditSaleApprovals();
          _refreshPendingDebtPaymentApprovals();
          _refreshNotificationCount();
        }
      },
      appBar: PreferredSize(
        preferredSize: const Size.fromHeight(56),
        child: _buildCurvedAppBar(isDark, themeProvider),
      ),
      drawer: Drawer(
        width: _isContractsOnlyTenant(permissionProvider)
            ? 312
            : (_isTransactionsOnlyTenant(permissionProvider) ? 324 : null),
        shape: _isContractsOnlyTenant(permissionProvider)
            ? const RoundedRectangleBorder(
                borderRadius: BorderRadius.horizontal(right: Radius.circular(28)))
            : (_isTransactionsOnlyTenant(permissionProvider)
                ? const RoundedRectangleBorder(
                    borderRadius: BorderRadius.horizontal(right: Radius.circular(20)))
                : null),
        child: ListView(
          padding: EdgeInsets.zero,
          children: [
            _buildDrawerHeader(user, isDark, permissionProvider),
            _buildDrawerSearchField(isDark),
            ..._filterDrawerItems(_drawerSearchQuery, [
            // Quick access to the bottom-nav tabs -- same screens, same
            // permission gating as _buildScreenConfigs, reached here without
            // leaving the drawer open on a different tab first. Looked up by
            // label in availableScreens (not a hardcoded index) since
            // per-user permission filtering can shift raw positions, e.g. a
            // user without Sales would otherwise land on Expenses instead.
            PermissionWrapper(
              permissionId: PermissionIds.home,
              child: ListTile(
                leading: Icon(Icons.home, color: AppColors.brandPrimary),
                title: const Text('Home'),
                onTap: () {
                  Navigator.pop(context);
                  _goToTab(availableScreens, 'Home');
                },
              ),
            ),
            PermissionWrapper(
              permissionId: PermissionIds.sales,
              child: ListTile(
                leading: Icon(Icons.shopping_cart, color: AppColors.brandPrimary),
                title: const Text('Sales'),
                onTap: () {
                  Navigator.pop(context);
                  _goToTab(availableScreens, 'Sales');
                },
              ),
            ),
            PermissionWrapper(
              permissionId: PermissionIds.expenses,
              child: ListTile(
                leading: Icon(Icons.receipt_long, color: AppColors.brandPrimary),
                title: const Text('Expenses'),
                onTap: () {
                  Navigator.pop(context);
                  _goToTab(availableScreens, 'Expenses');
                },
              ),
            ),
            PermissionWrapper(
              permissionId: PermissionIds.cashSubmit,
              child: ListTile(
                leading: Icon(Icons.summarize, color: AppColors.brandPrimary),
                title: const Text('Summary'),
                onTap: () {
                  Navigator.pop(context);
                  _goToTab(availableScreens, 'Summary');
                },
              ),
            ),
            PermissionWrapper(
              permissionId: PermissionIds.cashSubmit,
              child: ListTile(
                leading: Icon(Icons.attach_money, color: AppColors.brandPrimary),
                title: const Text('Cash Submit'),
                onTap: () {
                  Navigator.pop(context);
                  _goToTab(availableScreens, 'Cash Submit');
                },
              ),
            ),
            PermissionWrapper(
              permissionId: PermissionIds.cashSubmitBanking,
              child: ListTile(
                leading: Icon(Icons.account_balance, color: AppColors.brandPrimary),
                title: const Text('Banking'),
                onTap: () {
                  Navigator.pop(context);
                  _goToTab(availableScreens, 'Banking');
                },
              ),
            ),
            const Divider(),
            // Standalone modules (own screen, no bottom tab) -- kept together
            // up here rather than buried lower in the module list.
            PermissionWrapper(
              permissionId: PermissionIds.bi,
              child: ListTile(
                leading: Icon(Icons.analytics_rounded, color: AppColors.brandPrimary),
                title: const Text('Business Intelligence'),
                onTap: () {
                  Navigator.pop(context);
                  Navigator.push(
                    context,
                    MaterialPageRoute(builder: (_) => const BusinessIntelligenceScreen()),
                  );
                },
              ),
            ),
            // Contracts - a menu with its own submenus, like Customers below.
            PermissionWrapper(
              anyPermissions: const [
                PermissionIds.contracts,
                PermissionIds.contractsPayments,
                PermissionIds.contractsServices,
                PermissionIds.contractsPaymentsApprove,
                PermissionIds.contractsInspections,
                PermissionIds.contractsMessages,
              ],
              child: ExpansionTile(
                leading: Icon(Icons.assignment, color: AppColors.brandPrimary),
                title: const Text('Contracts'),
                childrenPadding: const EdgeInsets.only(left: 16),
                children: [
                  PermissionWrapper(
                    permissionId: PermissionIds.contracts,
                    child: ListTile(
                      leading: Icon(Icons.dashboard_outlined, color: AppColors.brandPrimary),
                      title: const Text('Contracts'),
                      onTap: () {
                        Navigator.pop(context);
                        Navigator.push(
                          context,
                          MaterialPageRoute(builder: (_) => const ContractsScreen()),
                        );
                      },
                    ),
                  ),
                  PermissionWrapper(
                    permissionId: PermissionIds.contractsPayments,
                    child: ListTile(
                      leading: Icon(Icons.payments_outlined, color: AppColors.brandPrimary),
                      title: const Text('Contract Payments'),
                      onTap: () {
                        Navigator.pop(context);
                        Navigator.push(
                          context,
                          MaterialPageRoute(builder: (_) => const ContractPaymentsScreen()),
                        );
                      },
                    ),
                  ),
                  PermissionWrapper(
                    permissionId: PermissionIds.contractsServices,
                    child: ListTile(
                      leading: Icon(Icons.build_outlined, color: AppColors.brandPrimary),
                      title: const Text('Contract Services'),
                      onTap: () {
                        Navigator.pop(context);
                        Navigator.push(
                          context,
                          MaterialPageRoute(builder: (_) => const ContractServicesScreen()),
                        );
                      },
                    ),
                  ),
                  PermissionWrapper(
                    permissionId: PermissionIds.contractsPaymentsApprove,
                    child: ListTile(
                      leading: Icon(Icons.fact_check_outlined, color: AppColors.brandPrimary),
                      title: const Text('Contract Payment Requests'),
                      onTap: () {
                        Navigator.pop(context);
                        Navigator.push(
                          context,
                          MaterialPageRoute(builder: (_) => const ContractPaymentRequestsScreen()),
                        );
                      },
                    ),
                  ),
                  PermissionWrapper(
                    permissionId: PermissionIds.contractsInspections,
                    child: ListTile(
                      leading: Icon(Icons.search_outlined, color: AppColors.brandPrimary),
                      title: const Text('Contract Inspections'),
                      onTap: () {
                        Navigator.pop(context);
                        Navigator.push(
                          context,
                          MaterialPageRoute(builder: (_) => const ContractInspectionsScreen()),
                        );
                      },
                    ),
                  ),
                  PermissionWrapper(
                    permissionId: PermissionIds.contractsMessages,
                    child: ListTile(
                      leading: Icon(Icons.sms_outlined, color: AppColors.brandPrimary),
                      title: const Text('Contract Messages'),
                      onTap: () {
                        Navigator.pop(context);
                        Navigator.push(
                          context,
                          MaterialPageRoute(builder: (_) => const ContractMessagesScreen()),
                        );
                      },
                    ),
                  ),
                ],
              ),
            ),
            PermissionWrapper(
              permissionId: PermissionIds.reports,
              child: ListTile(
                leading: Icon(Icons.assessment, color: AppColors.brandPrimary),
                title: const Text('Reports'),
                onTap: () {
                  Navigator.pop(context);
                  Navigator.push(
                    context,
                    MaterialPageRoute(builder: (_) => const ReportsScreen()),
                  );
                },
              ),
            ),
            const Divider(),
            // 1. Customers Menu — hide the whole group when the user has none
            // of its child permissions (the ExpansionTile itself isn't gated).
            PermissionWrapper(
              anyPermissions: const [
                PermissionIds.customers,
                PermissionIds.credits,
                PermissionIds.customersShops,
                PermissionIds.creditsApprovePayment,
              ],
              child: ExpansionTile(
              leading: Icon(Icons.people, color: AppColors.brandPrimary),
              title: Row(
                children: [
                  const Text('Customers'),
                  if (_pendingDebtPaymentApprovals > 0) ...[
                    const SizedBox(width: 8),
                    _buildCountBadge(_pendingDebtPaymentApprovals),
                  ],
                ],
              ),
              childrenPadding: const EdgeInsets.only(left: 16),
              children: [
                // Customers List
                PermissionWrapper(
                  permissionId: PermissionIds.customers,
                  child: ListTile(
                    leading: Icon(Icons.people_outline, color: AppColors.brandPrimary),
                    title: const Text('Customers List'),
                    onTap: () {
                      Navigator.pop(context);
                      Navigator.push(
                        context,
                        MaterialPageRoute(builder: (_) => const CustomersScreen()),
                      );
                    },
                  ),
                ),
                // Customer Credits
                PermissionWrapper(
                  permissionId: PermissionIds.credits,
                  child: ListTile(
                    leading: const Icon(Icons.credit_card, color: AppColors.error),
                    title: const Text('Customer Credits'),
                    onTap: () {
                      Navigator.pop(context);
                      Navigator.push(
                        context,
                        MaterialPageRoute(builder: (_) => const CreditsScreen()),
                      );
                    },
                  ),
                ),
                // Debt Payment Approvals - only approvers see it (same
                // "queue would be empty and unusable for them" reasoning as
                // Credit Sale Approvals). Only shows up at all when the
                // tenant has "require approval for debt payments" switched on.
                PermissionWrapper(
                  permissionId: PermissionIds.creditsApprovePayment,
                  child: ListTile(
                    leading: const Icon(Icons.fact_check_outlined,
                        color: AppColors.success),
                    title: const Text('Debt Payment Approvals'),
                    trailing: _pendingDebtPaymentApprovals > 0
                        ? _buildCountBadge(_pendingDebtPaymentApprovals)
                        : null,
                    onTap: () async {
                      Navigator.pop(context);
                      await Navigator.push(
                        context,
                        MaterialPageRoute(
                            builder: (_) => const DebtPaymentApprovalsScreen()),
                      );
                      _refreshPendingDebtPaymentApprovals();
                    },
                  ),
                ),
                // Shops (SADA only)
                if (ApiService.currentClient?.features.hasShops ?? false)
                  PermissionWrapper(
                    permissionId: PermissionIds.customersShops,
                    child: ListTile(
                      leading: Icon(Icons.store, color: AppColors.brandPrimary),
                      title: const Text('Shops'),
                      onTap: () {
                        Navigator.pop(context);
                        Navigator.push(
                          context,
                          MaterialPageRoute(builder: (_) => const ShopsScreen()),
                        );
                      },
                    ),
                  ),
              ],
            ),
            ),
            // Discount Requests (SADA only)
            if (ApiService.currentClient?.features.hasDiscountRequests ?? false)
              PermissionWrapper(
                permissionId: PermissionIds.customerDiscountRequests,
                child: ListTile(
                  leading: Icon(Icons.discount, color: AppColors.brandPrimary),
                  title: const Text('Discount Requests'),
                  onTap: () {
                    Navigator.pop(context);
                    Navigator.push(
                      context,
                      MaterialPageRoute(builder: (_) => const DiscountRequestsScreen()),
                    );
                  },
                ),
              ),
            // 2. Items Menu — the approval queue lives with the catalogue it
            // acts on. Hidden entirely when the user holds neither permission.
            PermissionWrapper(
              anyPermissions: const [
                PermissionIds.items,
                PermissionIds.itemsApprove,
              ],
              child: ExpansionTile(
                leading: Icon(Icons.inventory_2, color: AppColors.brandPrimary),
                // The badge rides in the title rather than `trailing` so the
                // ExpansionTile keeps its own rotating chevron, and so a
                // collapsed group still shows that something is waiting.
                title: Row(
                  children: [
                    const Text('Items'),
                    if (_pendingApprovals > 0) ...[
                      const SizedBox(width: 8),
                      _buildCountBadge(_pendingApprovals),
                    ],
                  ],
                ),
                childrenPadding: const EdgeInsets.only(left: 16),
                children: [
                  // Items List
                  PermissionWrapper(
                    permissionId: PermissionIds.items,
                    child: ListTile(
                      leading: Icon(Icons.inventory_2_outlined,
                          color: AppColors.brandPrimary),
                      title: const Text('Items List'),
                      onTap: () {
                        Navigator.pop(context);
                        Navigator.push(
                          context,
                          MaterialPageRoute(builder: (_) => const ItemsScreen()),
                        );
                      },
                    ),
                  ),
                  // Item Hierarchy -- how bulk sacks/cartons break down into
                  // retail packets. Same grant as Items List (the API's
                  // hierarchy endpoint intentionally skips a stricter check,
                  // same reasoning as items/index()).
                  PermissionWrapper(
                    permissionId: PermissionIds.items,
                    child: ListTile(
                      leading: Icon(Icons.account_tree_outlined,
                          color: AppColors.brandPrimary),
                      title: const Text('Item Hierarchy'),
                      onTap: () {
                        Navigator.pop(context);
                        Navigator.push(
                          context,
                          MaterialPageRoute(
                              builder: (_) => const ItemHierarchyScreen()),
                        );
                      },
                    ),
                  ),
                  // Item Approvals - only approvers see it. Employees without
                  // this grant are the ones whose saves get staged, so the
                  // queue would be empty and unusable for them.
                  PermissionWrapper(
                    permissionId: PermissionIds.itemsApprove,
                    child: ListTile(
                      leading: Icon(Icons.fact_check_outlined,
                          color: AppColors.brandPrimary),
                      title: const Text('Item Approvals'),
                      trailing: _pendingApprovals > 0
                          ? _buildCountBadge(_pendingApprovals)
                          : null,
                      onTap: () async {
                        Navigator.pop(context);
                        await Navigator.push(
                          context,
                          MaterialPageRoute(
                              builder: (_) => const ItemApprovalsScreen()),
                        );
                        // The queue may have shrunk while the screen was open.
                        _refreshPendingApprovals();
                      },
                    ),
                  ),
                ],
              ),
            ),
            // Production Menu — each entry opens the module shell on that
            // tab, so the production bottom bar stays available on every page
            // and switching between them does not go back through the drawer.
            PermissionWrapper(
              permissionId: PermissionIds.production,
              child: ExpansionTile(
                leading: Icon(Icons.precision_manufacturing_outlined,
                    color: AppColors.brandPrimary),
                title: const Text('Production'),
                childrenPadding: const EdgeInsets.only(left: 16),
                children: [
                  _productionEntry(context, Icons.inventory_2_outlined, 'Batches', 0),
                  _productionEntry(context, Icons.layers_outlined, 'Sand Lots', 1),
                  PermissionWrapper(
                    permissionId: PermissionIds.productionReports,
                    child: _productionEntry(context, Icons.bar_chart, 'Reports', 2),
                  ),
                  _productionEntry(context, Icons.menu_book_outlined, 'Recipes', 3),
                  PermissionWrapper(
                    permissionId: PermissionIds.productionCostmap,
                    child: _productionEntry(
                        context, Icons.settings_outlined, 'Settings', 4),
                  ),
                ],
              ),
            ),
            // Lodge Menu — full destination list (same entries as LodgeShell's
            // bottom tabs, see lodge_menu_items.dart) so every section is one
            // tap from the drawer too, not just the 5 that fit the bottom
            // bar.
            //
            // Lodge-only tenants (see _isLodgeOnlyTenant) get the entries as
            // flat top-level rows, not grouped under a collapsible "Lodge"
            // header: Lodge is their whole app, so a group label with
            // nothing else to distinguish it from is just an extra tap for
            // no reason. A tenant with other modules too still gets the
            // collapsible group, same as Production's.
            if (_isLodgeOnlyTenant(permissionProvider))
              ...lodgeMenuEntries.map((entry) => PermissionWrapper(
                    permissionId: entry.permissionId,
                    child: ListTile(
                      leading: Icon(entry.icon, color: AppColors.brandPrimary),
                      title: Text(entry.label),
                      trailing: entry.builder == null
                          ? const Text('Coming soon',
                              style: TextStyle(fontSize: 11, color: Colors.grey))
                          : null,
                      onTap: () {
                        Navigator.pop(context);
                        openLodgeMenuEntry(context, entry);
                      },
                    ),
                  ))
            else
              PermissionWrapper(
                permissionId: PermissionIds.lodge,
                child: ExpansionTile(
                  leading: Icon(Icons.hotel_outlined, color: AppColors.brandPrimary),
                  title: const Text('Lodge'),
                  childrenPadding: const EdgeInsets.only(left: 16),
                  children: lodgeMenuEntries
                      .map((entry) => PermissionWrapper(
                            permissionId: entry.permissionId,
                            child: ListTile(
                              leading: Icon(entry.icon, color: AppColors.brandPrimary),
                              title: Text(entry.label),
                              trailing: entry.builder == null
                                  ? const Text('Coming soon',
                                      style: TextStyle(fontSize: 11, color: Colors.grey))
                                  : null,
                              onTap: () {
                                Navigator.pop(context);
                                openLodgeMenuEntry(context, entry);
                              },
                            ),
                          ))
                      .toList(),
                ),
              ),
            // Cash Movements Menu — split into the two entries the web uses
            // ("Direct Deposit" / "Direct Withdraw") rather than one umbrella,
            // since the grants are per-type and a user often holds only one.
            PermissionWrapper(
              anyPermissions: [
                PermissionIds.cashMovementView('deposit'),
                PermissionIds.cashMovementView('withdraw'),
              ],
              child: ExpansionTile(
                leading: Icon(Icons.swap_vert, color: AppColors.brandPrimary),
                title: const Text('Cash Movements'),
                childrenPadding: const EdgeInsets.only(left: 16),
                children: [
                  PermissionWrapper(
                    permissionId: PermissionIds.cashMovementView('deposit'),
                    child: ListTile(
                      leading: Icon(Icons.south_west, color: AppColors.brandPrimary),
                      title: const Text('Direct Deposit'),
                      onTap: () {
                        Navigator.pop(context);
                        Navigator.push(
                          context,
                          MaterialPageRoute(
                            builder: (_) =>
                                const CashMovementsScreen(initialType: 'deposit'),
                          ),
                        );
                      },
                    ),
                  ),
                  PermissionWrapper(
                    permissionId: PermissionIds.cashMovementView('withdraw'),
                    child: ListTile(
                      leading: Icon(Icons.north_east, color: AppColors.brandPrimary),
                      title: const Text('Direct Withdraw'),
                      onTap: () {
                        Navigator.pop(context);
                        Navigator.push(
                          context,
                          MaterialPageRoute(
                            builder: (_) =>
                                const CashMovementsScreen(initialType: 'withdraw'),
                          ),
                        );
                      },
                    ),
                  ),
                ],
              ),
            ),
            // 3. Sales Menu — hidden entirely when the user has no sales access.
            PermissionWrapper(
              anyPermissions: const [
                PermissionIds.sales,
                PermissionIds.salesSuspended,
                PermissionIds.salesHistory,
                PermissionIds.salesApproveCredit,
              ],
              child: ExpansionTile(
              leading: Icon(Icons.point_of_sale, color: AppColors.brandPrimary),
              title: Row(
                children: [
                  const Text('Sales'),
                  if (_pendingCreditSaleApprovals > 0) ...[
                    const SizedBox(width: 8),
                    _buildCountBadge(_pendingCreditSaleApprovals),
                  ],
                ],
              ),
              childrenPadding: const EdgeInsets.only(left: 16),
              children: [
                // New Sales
                PermissionWrapper(
                  permissionId: PermissionIds.sales,
                  child: ListTile(
                    leading: Icon(Icons.add_shopping_cart, color: AppColors.brandPrimary),
                    title: const Text('New Sales'),
                    onTap: () {
                      Navigator.pop(context);
                      // Find the Sales screen index in availableScreens
                      final salesIndex = availableScreens.indexWhere(
                        (config) => config['label'] == 'Sales'
                      );
                      if (salesIndex != -1) {
                        _onItemTapped(salesIndex);
                      }
                    },
                  ),
                ),
                // Sales History
                PermissionWrapper(
                  anyPermissions: const [
                    PermissionIds.sales,
                    PermissionIds.salesHistory,
                  ],
                  child: ListTile(
                    leading: Icon(Icons.history, color: AppColors.brandPrimary),
                    title: const Text('Sales History'),
                    onTap: () {
                      Navigator.pop(context);
                      Navigator.push(
                        context,
                        MaterialPageRoute(builder: (_) => const SalesHistoryScreen()),
                      );
                    },
                  ),
                ),
                // Suspended Sales
                PermissionWrapper(
                  permissionId: PermissionIds.salesSuspended,
                  child: ListTile(
                    leading: const Icon(Icons.pause_circle, color: AppColors.warning),
                    title: const Text('Suspended Sales'),
                    onTap: () {
                      Navigator.pop(context);
                      Navigator.push(
                        context,
                        MaterialPageRoute(builder: (_) => const SuspendedSalesScreen()),
                      );
                    },
                  ),
                ),
                // Credit Sale Approvals - only approvers see it (same
                // "queue would be empty and unusable for them" reasoning as
                // Item Approvals). Only shows up at all when the tenant has
                // "require approval for credit sales" switched on.
                PermissionWrapper(
                  permissionId: PermissionIds.salesApproveCredit,
                  child: ListTile(
                    leading: const Icon(Icons.fact_check_outlined,
                        color: AppColors.warning),
                    title: const Text('Credit Sale Approvals'),
                    trailing: _pendingCreditSaleApprovals > 0
                        ? _buildCountBadge(_pendingCreditSaleApprovals)
                        : null,
                    onTap: () async {
                      Navigator.pop(context);
                      await Navigator.push(
                        context,
                        MaterialPageRoute(
                            builder: (_) => const CreditSaleApprovalsScreen()),
                      );
                      _refreshPendingCreditSaleApprovals();
                    },
                  ),
                ),
              ],
            ),
            ),
            // 4. Suppliers Menu — hidden when the user has no supplier access.
            PermissionWrapper(
              anyPermissions: const [
                PermissionIds.suppliers,
                PermissionIds.credits,
              ],
              child: ExpansionTile(
              leading: Icon(Icons.local_shipping, color: AppColors.brandPrimary),
              title: const Text('Suppliers'),
              childrenPadding: const EdgeInsets.only(left: 16),
              children: [
                // Suppliers List
                PermissionWrapper(
                  permissionId: PermissionIds.suppliers,
                  child: ListTile(
                    leading: Icon(Icons.local_shipping_outlined, color: AppColors.brandPrimary),
                    title: const Text('Suppliers List'),
                    onTap: () {
                      Navigator.pop(context);
                      Navigator.push(
                        context,
                        MaterialPageRoute(builder: (_) => const SuppliersScreen()),
                      );
                    },
                  ),
                ),
                // Supplier Credits
                PermissionWrapper(
                  permissionId: PermissionIds.credits,
                  child: ListTile(
                    leading: const Icon(Icons.credit_card, color: AppColors.error),
                    title: const Text('Supplier Credits'),
                    onTap: () {
                      Navigator.pop(context);
                      Navigator.push(
                        context,
                        MaterialPageRoute(builder: (_) => const SuppliersCreditsScreen()),
                      );
                    },
                  ),
                ),
              ],
            ),
            ),
            // 4. Receivings — hidden entirely when the user has no
            // receivings access at all (same "hide, don't just disable"
            // reasoning as the Sales menu above).
            PermissionWrapper(
              anyPermissions: const [
                PermissionIds.receivings,
                PermissionIds.receivingsApprove,
              ],
              child: ExpansionTile(
                leading: Icon(Icons.inventory, color: AppColors.brandPrimary),
                title: Row(
                  children: [
                    const Text('Receivings'),
                    if (_pendingReceivingApprovals > 0) ...[
                      const SizedBox(width: 8),
                      _buildCountBadge(_pendingReceivingApprovals),
                    ],
                  ],
                ),
                childrenPadding: const EdgeInsets.only(left: 16),
                children: [
                  PermissionWrapper(
                    permissionId: PermissionIds.receivings,
                    child: ListTile(
                      leading: Icon(Icons.inventory, color: AppColors.brandPrimary),
                      title: const Text('Receivings'),
                      onTap: () {
                        Navigator.pop(context);
                        Navigator.push(
                          context,
                          MaterialPageRoute(builder: (_) => const ReceivingsListScreen()),
                        );
                      },
                    ),
                  ),
                  // Receiving Approvals - only approvers see it (same
                  // "queue would be empty and unusable for them" reasoning as
                  // Credit Sale Approvals). Only shows up at all when the
                  // tenant has "require approval for receivings" switched on.
                  PermissionWrapper(
                    permissionId: PermissionIds.receivingsApprove,
                    child: ListTile(
                      leading: const Icon(Icons.fact_check_outlined,
                          color: AppColors.warning),
                      title: const Text('Receiving Approvals'),
                      trailing: _pendingReceivingApprovals > 0
                          ? _buildCountBadge(_pendingReceivingApprovals)
                          : null,
                      onTap: () async {
                        Navigator.pop(context);
                        await Navigator.push(
                          context,
                          MaterialPageRoute(
                              builder: (_) => const ReceivingApprovalsScreen()),
                        );
                        _refreshPendingReceivingApprovals();
                      },
                    ),
                  ),
                ],
              ),
            ),
            // Cash Submit and Banking are now bottom-nav tabs -- see the
            // quick-access entries near the top of this drawer.
            // 6.5 Financial Banking - Leruma only (uses 'banking' permission from web)
            if (ApiService.currentClient?.features.hasFinancialBanking ?? false)
              PermissionWrapper(
                permissionId: PermissionIds.banking,
                child: ListTile(
                  leading: Icon(Icons.analytics, color: AppColors.brandPrimary),
                  title: const Text('Financial Banking'),
                  onTap: () {
                    Navigator.pop(context);
                    Navigator.push(
                      context,
                      MaterialPageRoute(builder: (_) => const FinancialBankingScreen()),
                    );
                  },
                ),
              ),
            // 7. TRADE (TRA) - requires tra permission
            if (ApiService.currentClient?.features.hasTRA ?? false)
              PermissionWrapper(
                permissionId: PermissionIds.tra,
                child: ListTile(
                  leading: Icon(Icons.receipt_long, color: AppColors.brandPrimary),
                  title: const Text('Trade'),
                  onTap: () {
                    Navigator.pop(context);
                    Navigator.push(
                      context,
                      MaterialPageRoute(builder: (_) => const TRAMainScreen()),
                    );
                  },
                ),
              ),
            // 8. NFC Menu - requires hasNfcCard feature
            if (ApiService.currentClient?.features.hasNfcCard ?? false)
              ExpansionTile(
                leading: Icon(Icons.nfc, color: AppColors.brandPrimary),
                title: const Text('NFC'),
                childrenPadding: const EdgeInsets.only(left: 16),
                children: [
                  // NFC Cards
                  PermissionWrapper(
                    permissionId: PermissionIds.nfcCardsView,
                    child: ListTile(
                      leading: Icon(Icons.credit_card, color: AppColors.brandPrimary),
                      title: const Text('NFC Cards'),
                      onTap: () {
                        Navigator.pop(context);
                        Navigator.push(
                          context,
                          MaterialPageRoute(builder: (_) => const NfcCardsScreen()),
                        );
                      },
                    ),
                  ),
                  // NFC Confirmations
                  PermissionWrapper(
                    permissionId: PermissionIds.nfcConfirmationsView,
                    child: ListTile(
                      leading: Icon(Icons.verified, color: AppColors.brandPrimary),
                      title: const Text('NFC Confirmations'),
                      onTap: () {
                        Navigator.pop(context);
                        Navigator.push(
                          context,
                          MaterialPageRoute(builder: (_) => const NfcConfirmationsScreen()),
                        );
                      },
                    ),
                  ),
                  // NFC Card Lookup
                  PermissionWrapper(
                    permissionId: PermissionIds.nfcCardsView,
                    child: ListTile(
                      leading: Icon(Icons.contactless, color: AppColors.brandPrimary),
                      title: const Text('NFC Card Lookup'),
                      onTap: () {
                        Navigator.pop(context);
                        Navigator.push(
                          context,
                          MaterialPageRoute(builder: (_) => const NfcCardLookupScreen()),
                        );
                      },
                    ),
                  ),
                ],
              ),
            // 9. Seller Report - Leruma only, requires cash_submit_seller_report permission
            if (ApiService.currentClient?.id == 'leruma')
              PermissionWrapper(
                permissionId: PermissionIds.cashSubmitSellerReport,
                child: ListTile(
                  leading: Icon(Icons.person_outline, color: AppColors.brandPrimary),
                  title: const Text('Seller Report'),
                  onTap: () {
                    Navigator.pop(context);
                    Navigator.push(
                      context,
                      MaterialPageRoute(builder: (_) => const SellerReportScreen()),
                    );
                  },
                ),
              ),
            // 10. Financial Position - requires office permission (hidden for Leruma)
            if (ApiService.currentClient?.id != 'leruma')
              PermissionWrapper(
                permissionId: PermissionIds.office,
                child: ListTile(
                  leading: Icon(Icons.analytics, color: AppColors.brandPrimary),
                  title: const Text('Financial Position'),
                  onTap: () {
                    Navigator.pop(context);
                    Navigator.push(
                      context,
                      MaterialPageRoute(builder: (_) => const PositionsScreen()),
                    );
                  },
                ),
              ),
            const Divider(),
            // Other menus
            // Z Reports - requires cash_submit_z_report permission
            PermissionWrapper(
              permissionId: PermissionIds.cashSubmitZReport,
              child: ListTile(
                leading: Icon(Icons.description, color: AppColors.brandPrimary),
                title: const Text('Z Reports'),
                onTap: () {
                  Navigator.pop(context);
                  Navigator.push(
                    context,
                    MaterialPageRoute(builder: (_) => const ZReportsListScreen()),
                  );
                },
              ),
            ),
            // Profit Submit - requires cash_submit_profit_submitted permission
            PermissionWrapper(
              permissionId: PermissionIds.cashSubmitProfitSubmitted,
              child: ListTile(
                leading: Icon(Icons.trending_up, color: AppColors.brandPrimary),
                title: const Text('Profit Submit'),
                onTap: () {
                  Navigator.pop(context);
                  Navigator.push(
                    context,
                    MaterialPageRoute(builder: (_) => const ProfitSubmitListScreen()),
                  );
                },
              ),
            ),
            // Stock Tracking - requires items_stock permission
            PermissionWrapper(
              permissionId: PermissionIds.stockTracking,
              child: ListTile(
                leading: Icon(Icons.track_changes, color: AppColors.brandPrimary),
                title: const Text('Stock Tracking'),
                onTap: () {
                  Navigator.pop(context);
                  Navigator.push(
                    context,
                    MaterialPageRoute(builder: (_) => const StockTrackingScreen()),
                  );
                },
              ),
            ),
            // Physical Stock Count - requires items_physical_stock permission
            PermissionWrapper(
              permissionId: PermissionIds.itemsPhysicalStock,
              child: ListTile(
                leading: Icon(Icons.fact_check_outlined, color: AppColors.brandPrimary),
                title: const Text('Physical Stock'),
                onTap: () {
                  Navigator.pop(context);
                  Navigator.push(
                    context,
                    MaterialPageRoute(builder: (_) => const PhysicalStockScreen()),
                  );
                },
              ),
            ),
            // Stock Planner - requires reorder_levels module permission
            PermissionWrapper(
              permissionId: PermissionIds.reorderLevels,
              child: ListTile(
                leading: Icon(Icons.shopping_cart_checkout, color: AppColors.brandPrimary),
                title: const Text('Stock Planner'),
                onTap: () {
                  Navigator.pop(context);
                  Navigator.push(
                    context,
                    MaterialPageRoute(builder: (_) => const ReorderDashboardScreen()),
                  );
                },
              ),
            ),
            // Transfer - requires credits permission (same as web Transfer controller)
            PermissionWrapper(
              permissionId: PermissionIds.credits,
              child: ListTile(
                leading: Icon(Icons.swap_horiz_rounded, color: AppColors.brandPrimary),
                title: const Text('Transfer'),
                onTap: () {
                  Navigator.pop(context);
                  Navigator.push(
                    context,
                    MaterialPageRoute(builder: (_) => const TransferScreen()),
                  );
                },
              ),
            ),
            // Transfer Approvals - only approvers see it. Whether any
            // transfer ever lands here at all depends on the tenant-level
            // "Require approval for stock transfers" toggle (My Subscription),
            // not on this grant -- transfers_approve only decides who acts on
            // one once staging is on.
            PermissionWrapper(
              permissionId: PermissionIds.transfersApprove,
              child: ListTile(
                leading: Icon(Icons.fact_check_outlined, color: AppColors.brandPrimary),
                title: const Text('Transfer Approvals'),
                trailing: _pendingTransferApprovals > 0
                    ? _buildCountBadge(_pendingTransferApprovals)
                    : null,
                onTap: () async {
                  Navigator.pop(context);
                  await Navigator.push(
                    context,
                    MaterialPageRoute(builder: (_) => const TransferApprovalsScreen()),
                  );
                  // The queue may have shrunk while the screen was open.
                  _refreshPendingTransferApprovals();
                },
              ),
            ),
            // Transactions/e-Wakala group -- "Money" in the handover's
            // drawer grouping. moduleId on the overview entry matches the
            // bottom-nav gate so a user granted only e.g. transactions_wakala
            // sees both entry points; the rest give direct access to every
            // sub-area, same "overview + one entry per sub-area" pattern as
            // Contracts' drawer entries. Icon tiles use the Ledger chip
            // module's own tint tokens regardless of tenant type -- this is
            // just the Transactions section of the drawer, not gated to
            // transactions-only tenants.
            _drawerGroupLabel('Money'),
            PermissionWrapper(
              moduleId: PermissionIds.transactions,
              child: ListTile(
                leading: const WakalaIconTile(icon: Icons.swap_horiz, size: 34),
                title: const Text('Transactions'),
                onTap: () {
                  Navigator.pop(context);
                  Navigator.push(
                    context,
                    MaterialPageRoute(builder: (_) => const TransactionsScreen()),
                  );
                },
              ),
            ),
            PermissionWrapper(
              permissionId: PermissionIds.transactionsDepositsAndWithdraws,
              child: ListTile(
                leading: const WakalaIconTile(icon: Icons.account_balance_wallet_outlined, size: 34),
                title: const Text('Deposits & Withdrawals'),
                onTap: () {
                  Navigator.pop(context);
                  Navigator.push(
                    context,
                    MaterialPageRoute(builder: (_) => const CustomerTransactionsScreen()),
                  );
                },
              ),
            ),
            PermissionWrapper(
              permissionId: PermissionIds.transactionsCustomerBalance,
              child: ListTile(
                leading: const WakalaIconTile(icon: Icons.people_outline, size: 34),
                title: const Text('Customer Balances'),
                onTap: () {
                  Navigator.pop(context);
                  Navigator.push(
                    context,
                    MaterialPageRoute(builder: (_) => const CustomerBalanceScreen()),
                  );
                },
              ),
            ),
            if (permissionProvider.hasPermission(PermissionIds.transactionsCashBasis) ||
                permissionProvider.hasPermission(PermissionIds.transactionsBankBasis))
              _drawerGroupLabel('Books'),
            PermissionWrapper(
              permissionId: PermissionIds.transactionsCashBasis,
              child: ListTile(
                leading: const WakalaIconTile(icon: Icons.money_outlined, size: 34),
                title: const Text('Cash Basis'),
                onTap: () {
                  Navigator.pop(context);
                  Navigator.push(
                    context,
                    MaterialPageRoute(builder: (_) => const CashBasisScreen()),
                  );
                },
              ),
            ),
            PermissionWrapper(
              permissionId: PermissionIds.transactionsBankBasis,
              child: ListTile(
                leading: const WakalaIconTile(icon: Icons.account_balance_outlined, size: 34),
                title: const Text('Bank Basis'),
                onTap: () {
                  Navigator.pop(context);
                  Navigator.push(
                    context,
                    MaterialPageRoute(builder: (_) => const BankBasisScreen()),
                  );
                },
              ),
            ),
            if (permissionProvider.hasPermission(PermissionIds.transactionsWakala) ||
                permissionProvider.hasPermission(PermissionIds.transactionsWakalaReport) ||
                permissionProvider.hasPermission(PermissionIds.transactionsCommission) ||
                permissionProvider.hasPermission(PermissionIds.transactionsCapital))
              _drawerGroupLabel('Wakala'),
            PermissionWrapper(
              permissionId: PermissionIds.transactionsWakala,
              child: ListTile(
                leading: const WakalaIconTile(icon: Icons.sim_card_outlined, size: 34),
                title: const Text('Wakala Float'),
                onTap: () {
                  Navigator.pop(context);
                  Navigator.push(
                    context,
                    MaterialPageRoute(builder: (_) => const WakalaScreen()),
                  );
                },
              ),
            ),
            // Wakala Expenses reuses transactions_wakala -- not a real
            // permission on web (see TransactionsScreen's own card).
            PermissionWrapper(
              permissionId: PermissionIds.transactionsWakala,
              child: ListTile(
                leading: const WakalaIconTile(icon: Icons.money_off_outlined, size: 34),
                title: const Text('Wakala Expenses'),
                onTap: () {
                  Navigator.pop(context);
                  Navigator.push(
                    context,
                    MaterialPageRoute(builder: (_) => const WakalaExpensesScreen()),
                  );
                },
              ),
            ),
            PermissionWrapper(
              permissionId: PermissionIds.transactionsWakalaReport,
              child: ListTile(
                leading: const WakalaIconTile(icon: Icons.assessment_outlined, size: 34),
                title: const Text('Wakala Report'),
                onTap: () {
                  Navigator.pop(context);
                  Navigator.push(
                    context,
                    MaterialPageRoute(builder: (_) => const WakalaReportScreen()),
                  );
                },
              ),
            ),
            PermissionWrapper(
              permissionId: PermissionIds.transactionsCommission,
              child: ListTile(
                leading: const WakalaIconTile(icon: Icons.percent, size: 34),
                title: const Text('Commission'),
                onTap: () {
                  Navigator.pop(context);
                  Navigator.push(
                    context,
                    MaterialPageRoute(builder: (_) => const CommissionScreen()),
                  );
                },
              ),
            ),
            PermissionWrapper(
              permissionId: PermissionIds.transactionsCapital,
              child: ListTile(
                leading: const WakalaIconTile(icon: Icons.account_balance_wallet, size: 34),
                title: const Text('Capital'),
                onTap: () {
                  Navigator.pop(context);
                  Navigator.push(
                    context,
                    MaterialPageRoute(builder: (_) => const CapitalScreen()),
                  );
                },
              ),
            ),
            // Lipa Namba - its own module, shown as one menu with submenus
            // (Tills / Transactions / Fee Tiers) instead of flat siblings.
            PermissionWrapper(
              anyPermissions: const [
                PermissionIds.lipaNamba,
                PermissionIds.lipaNambaFees,
              ],
              child: ExpansionTile(
                leading: const WakalaIconTile(icon: Icons.sim_card, size: 34),
                title: const Text('Lipa Namba'),
                childrenPadding: const EdgeInsets.only(left: 16),
                children: [
                  PermissionWrapper(
                    permissionId: PermissionIds.lipaNamba,
                    child: ListTile(
                      leading: const WakalaIconTile(icon: Icons.sim_card, size: 34),
                      title: const Text('Lipa Namba Tills'),
                      onTap: () {
                        Navigator.pop(context);
                        Navigator.push(
                          context,
                          MaterialPageRoute(builder: (_) => const LipaNambaScreen()),
                        );
                      },
                    ),
                  ),
                  PermissionWrapper(
                    permissionId: PermissionIds.lipaNamba,
                    child: ListTile(
                      leading: const WakalaIconTile(icon: Icons.receipt_long_outlined, size: 34),
                      title: const Text('Lipa Namba Transactions'),
                      onTap: () {
                        Navigator.pop(context);
                        Navigator.push(
                          context,
                          MaterialPageRoute(builder: (_) => const LipaNambaTransactionsScreen()),
                        );
                      },
                    ),
                  ),
                  PermissionWrapper(
                    permissionId: PermissionIds.lipaNambaFees,
                    child: ListTile(
                      leading: const WakalaIconTile(icon: Icons.percent, size: 34),
                      title: const Text('Lipa Namba Fee Tiers'),
                      onTap: () {
                        Navigator.pop(context);
                        Navigator.push(
                          context,
                          MaterialPageRoute(builder: (_) => const LipaNambaFeesScreen()),
                        );
                      },
                    ),
                  ),
                ],
              ),
            ),
            const Divider(),
            // Linked accounts / switch business - multi-tenant clients only
            if (ApiService.currentClient?.features.hasMultiTenant == true)
              ListTile(
                leading: Icon(Icons.swap_horizontal_circle_outlined,
                    color: AppColors.brandPrimary),
                title: const Text('Switch Business'),
                subtitle: const Text('Linked accounts',
                    style: TextStyle(fontSize: 11)),
                onTap: () {
                  Navigator.pop(context);
                  Navigator.push(
                    context,
                    MaterialPageRoute(
                        builder: (_) => const LinkedAccountsScreen()),
                  );
                },
              ),
            PermissionWrapper(
              permissionId: PermissionIds.employees,
              child: ListTile(
                leading: Icon(Icons.admin_panel_settings_outlined,
                    color: AppColors.brandPrimary),
                title: const Text('Business Settings'),
                subtitle: const Text('Admin only',
                    style: TextStyle(fontSize: 11)),
                onTap: () {
                  Navigator.pop(context);
                  Navigator.push(
                    context,
                    MaterialPageRoute(
                        builder: (_) => const BusinessSettingsScreen()),
                  );
                },
              ),
            ),
            ListTile(
              leading: Icon(Icons.settings, color: AppColors.brandPrimary),
              title: const Text('Settings'),
              onTap: () {
                Navigator.pop(context);
                Navigator.push(
                  context,
                  MaterialPageRoute(builder: (_) => const SettingsScreen()),
                );
              },
            ),
            ListTile(
              leading: const Icon(Icons.logout, color: AppColors.error),
              title: const Text('Logout'),
              onTap: () async {
                Navigator.pop(context);
                final confirm = await showDialog<bool>(
                  context: context,
                  builder: (context) => AlertDialog(
                    title: const Text('Logout'),
                    content: const Text('Are you sure you want to logout?'),
                    actions: [
                      TextButton(
                        onPressed: () => Navigator.pop(context, false),
                        child: const Text('Cancel'),
                      ),
                      TextButton(
                        onPressed: () => Navigator.pop(context, true),
                        child: const Text('Logout'),
                      ),
                    ],
                  ),
                );

                if (confirm == true && context.mounted) {
                  await context.read<AuthProvider>().logout();
                  if (context.mounted) {
                    Navigator.of(context).pushReplacement(
                      MaterialPageRoute(builder: (_) => const LoginScreen()),
                    );
                  }
                }
              },
            ),
            ]),
          ],
        ),
      ),
      body: availableScreens.isNotEmpty
          ? availableScreens[_selectedIndex]['screen'] as Widget
          : const Center(child: Text('No access to any screens')),
      bottomNavigationBar: availableScreens.length > 1
          ? _buildBottomNav(availableScreens, isDark)
          : null,
    );
  }

  // Standard Material bottom nav -- a previous curved/rotating-carousel
  // design (raised center icon via Transform.translate inside a custom
  // painter notch) was unreliable to tap on some devices (reported on
  // Samsung phones). Plain BottomNavigationBar gives every item a
  // predictable, full-height Material tap target on every device.
  Widget _buildBottomNav(List<Map<String, dynamic>> screens, bool isDark) {
    return BottomNavigationBar(
      currentIndex: _selectedIndex,
      onTap: _onItemTapped,
      backgroundColor: isDark ? AppColors.darkCard : Colors.white,
      selectedItemColor: AppColors.brandPrimary,
      unselectedItemColor: AppColors.textLight,
      type: BottomNavigationBarType.fixed,
      selectedFontSize: 12,
      unselectedFontSize: 11,
      items: screens.map((config) {
        return BottomNavigationBarItem(
          icon: Icon(config['icon'] as IconData),
          label: config['label'] as String,
        );
      }).toList(),
    );
  }

}

