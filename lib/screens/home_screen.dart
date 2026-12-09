import 'dart:async';
import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';
import '../providers/auth_provider.dart';
import '../providers/theme_provider.dart';
import '../providers/location_provider.dart';
import '../providers/permission_provider.dart';
import '../providers/connectivity_provider.dart';
import '../providers/offline_provider.dart';
import '../models/permission_model.dart';
import '../models/transaction.dart';
import '../services/api_service.dart';
import '../utils/constants.dart';
import '../utils/formatters.dart';
import '../widgets/glassmorphic_card.dart';
import 'subscription_screen.dart';
import 'reorder_levels/reorder_dashboard_screen.dart';

class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key});

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  /// Time-of-day greeting for the welcome card.
  String get _greeting {
    final hour = DateTime.now().hour;
    if (hour < 12) return 'Good morning';
    if (hour < 17) return 'Good afternoon';
    return 'Good evening';
  }

  final _apiService = ApiService();
  bool _isLoading = true;
  String? _error;
  DateTime _selectedDate = DateTime.now();

  // Dashboard data
  double _totalSales = 0;
  double _expenses = 0;
  double _gainLoss = 0;
  double _profit = 0;
  double _cashProfit = 0;
  double _creditProfit = 0;
  double _cashSubmitted = 0;
  double _bankingAmount = 0;
  double _reorderBuyCost = 0;
  double _totalUnpaid = 0;
  // Come & Save specific - sales breakdown
  double _cashSales = 0;
  double _customerCredit = 0;
  double _lipaNamba = 0;

  // Leruma Commission Dashboard data
  Map<String, dynamic>? _commissionData;
  Map<String, dynamic>? _salesSummary;
  List<Map<String, dynamic>> _recentActivity = [];
  Map<String, dynamic>? _quickStats;

  // Enhanced Leruma data (new)
  Map<String, dynamic>? _topStats;
  Map<String, dynamic>? _progressCommission;
  Map<String, dynamic>? _progressCustomers;
  Map<String, dynamic>? _myCommissions; // User's individual commission data

  // Transactions Dashboard data (Come & Save)
  WakalaReport? _transactionsDashboardData;

  // Subscription info (multi-tenant clients only, e.g. mopos)
  Map<String, dynamic>? _subscriptionInfo;

  @override
  void initState() {
    super.initState();
    // Use addPostFrameCallback to avoid setState during build
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _initializeDashboard();
    });
  }

  Future<void> _selectDate(BuildContext context) async {
    final DateTime? picked = await showDatePicker(
      context: context,
      initialDate: _selectedDate,
      firstDate: DateTime(2020),
      lastDate: DateTime.now(),
      builder: (context, child) {
        final themeProvider = context.read<ThemeProvider>();
        final isDark = themeProvider.isDarkMode;

        return Theme(
          data: Theme.of(context).copyWith(
            colorScheme: isDark
                ? ColorScheme.dark(
                    primary: AppColors.brandPrimary,
                    onPrimary: Colors.white,
                    surface: AppColors.darkSurface,
                    onSurface: AppColors.darkText,
                  )
                : ColorScheme.light(
                    primary: AppColors.brandPrimary,
                    onPrimary: Colors.white,
                    surface: Colors.white,
                    onSurface: AppColors.text,
                  ),
          ),
          child: child!,
        );
      },
    );

    if (picked != null && picked != _selectedDate) {
      setState(() {
        _selectedDate = picked;
      });
      await _loadDashboardData();
    }
  }

  Future<void> _initializeDashboard() async {
    // Initialize location provider for every client -- it already self-hides
    // (hasMultipleLocations) for tenants with a single stock location, so
    // this is safe to always load rather than gating by client id.
    if (mounted) {
      final authProvider = context.read<AuthProvider>();
      final locationProvider = context.read<LocationProvider>();
      // Pass user's location_id to use as default
      final userLocationId = authProvider.user?.locationId;
      await locationProvider.initialize(
        moduleId: 'sales',
        userLocationId: userLocationId,
      );
    }

    await _loadDashboardData();
  }

  Future<void> _loadDashboardData() async {
    if (!mounted) return;
    setState(() {
      _isLoading = true;
      _error = null;
    });

    try {
      final currentClient = ApiService.currentClient;
      final clientId = currentClient?.id ?? 'sada';

      print('📊 Loading dashboard for client: $clientId');

      // Load dashboard based on client type
      final hasCommissionDashboard =
          currentClient?.features.hasCommissionDashboard ?? false;

      // Load subscription info in parallel for multi-tenant clients
      if (currentClient?.features.hasMultiTenant == true) {
        _apiService.getSubscriptionInfo().then((result) {
          if (mounted && result.isSuccess) {
            setState(() => _subscriptionInfo =
                result.data?.isNotEmpty == true ? result.data : null);
          }
        });
      }

      if (hasCommissionDashboard) {
        await _loadLerumaDashboard();
      } else if (clientId == 'come_and_save') {
        await _loadComeAndSaveDashboard();
      } else {
        await _loadSadaDashboard();
      }
    } catch (e) {
      print('❌ Dashboard error: $e');
      setState(() {
        _error = 'Failed to load dashboard data: ${e.toString()}';
        _isLoading = false;
      });
    }
  }

  /// Load dashboard for SADA (with contracts and full features)
  Future<void> _loadSadaDashboard() async {
    // Format selected date for API
    final dateString = DateFormat('yyyy-MM-dd').format(_selectedDate);

    // Scope the summary to the selected location, same as Come & Save --
    // null (no location, or a single-location tenant) means tenant-wide,
    // unchanged from before this filter existed.
    final locationProvider = context.read<LocationProvider>();
    final selectedLocationId = locationProvider.selectedLocation?.locationId;

    // Transactions-only tenants (Demo Wakala and similar) have no stock
    // location, so the sales cards below never render (gated on
    // hasLocation) -- without this, the Home tab is just a blank page
    // under the "Dashboard" header. Same hasTransactionsPermission check
    // and _transactionsDashboardData field _loadComeAndSaveDashboard()
    // already uses, reusing the existing _buildTransactionsDashboard().
    final permissionProvider = context.read<PermissionProvider>();
    final hasTransactionsPermission =
        permissionProvider.hasPermission(PermissionIds.transactions) ||
            permissionProvider.hasModulePermission(PermissionIds.transactions);

    if (hasTransactionsPermission) {
      final transactionsResponse = await _apiService.getWakalaReport(
        startDate: dateString,
        endDate: dateString,
      );
      _transactionsDashboardData =
          transactionsResponse.isSuccess ? transactionsResponse.data : null;
    } else {
      _transactionsDashboardData = null;
    }

    // Get contracts for unpaid calculation
    final hasContracts =
        ApiService.currentClient?.features.hasContracts ?? false;
    double totalUnpaid = 0;

    if (hasContracts) {
      final contractsResponse = await _apiService.getContracts();
      if (contractsResponse.isSuccess) {
        final contracts = contractsResponse.data ?? [];
        for (var contract in contracts) {
          // Server-computed (Contract::compute_metrics), not recomputed
          // here -- this used to hardcode *10000 regardless of the
          // contract's own daily rate, a second site with the same bug
          // just fixed in the backend and API model.
          totalUnpaid += contract.currentUnpaid;
        }
      }
    }

    // Stock Planner's estimated buy cost, for the "To Reorder" card --
    // skipped entirely (not just hidden) when the user lacks the module
    // permission, same reasoning as the hasContracts check above.
    double reorderBuyCost = 0;
    if (permissionProvider.hasModulePermission(PermissionIds.reorderLevels)) {
      final reorderResponse = await _apiService.getReorderDashboard();
      if (reorderResponse.isSuccess && reorderResponse.data != null) {
        reorderBuyCost = reorderResponse.data!.estimatedBuyCost;
      }
    }

    final cacheKey =
        'home_dashboard_summary_${dateString}_loc${selectedLocationId ?? 'all'}';
    final connectivityProvider = context.read<ConnectivityProvider>();
    final offlineProvider = context.read<OfflineProvider>();

    if (!connectivityProvider.isOnline) {
      final hadCache = await _applySadaSummaryCache(
          offlineProvider, cacheKey, totalUnpaid, reorderBuyCost);
      if (!hadCache && mounted) {
        setState(() {
          _error = 'No internet connection. Connect to load the dashboard.';
          _isLoading = false;
        });
      }
      return;
    }

    // Get summary for selected date
    final summaryResponse = await _apiService.getCashSubmitTodaySummary(
      date: dateString,
      locationId: selectedLocationId,
    );

    if (summaryResponse.isSuccess && summaryResponse.data != null) {
      final summaryData = summaryResponse.data!;
      unawaited(offlineProvider.cacheSnapshot(cacheKey, jsonEncode(summaryData)));

      setState(() {
        _totalSales = (summaryData['all_sales'] ?? 0).toDouble();
        _expenses = (summaryData['expenses'] ?? 0).toDouble();
        _gainLoss = (summaryData['gain_loss'] ?? 0).toDouble();
        _profit = (summaryData['profit'] ?? 0).toDouble();
        _cashProfit = (summaryData['cash_profit'] ?? 0).toDouble();
        _creditProfit = (summaryData['credit_profit'] ?? 0).toDouble();
        _cashSubmitted = (summaryData['cash_submitted'] ?? 0).toDouble();
        _bankingAmount = (summaryData['banking_amount'] ?? 0).toDouble();

        _totalUnpaid = totalUnpaid;
        _reorderBuyCost = reorderBuyCost;
        _isLoading = false;
      });
    } else {
      final hadCache = await _applySadaSummaryCache(
          offlineProvider, cacheKey, totalUnpaid, reorderBuyCost);
      if (!hadCache) {
        setState(() {
          _error = summaryResponse.message;
          _isLoading = false;
        });
      }
    }
  }

  /// Returns true if a cached snapshot existed and was applied.
  Future<bool> _applySadaSummaryCache(OfflineProvider offlineProvider,
      String cacheKey, double totalUnpaid, double reorderBuyCost) async {
    final cachedJson = await offlineProvider.getSnapshot(cacheKey);
    if (cachedJson == null) return false;

    final summaryData = jsonDecode(cachedJson) as Map<String, dynamic>;
    if (mounted) {
      setState(() {
        _totalSales = (summaryData['all_sales'] ?? 0).toDouble();
        _expenses = (summaryData['expenses'] ?? 0).toDouble();
        _gainLoss = (summaryData['gain_loss'] ?? 0).toDouble();
        _profit = (summaryData['profit'] ?? 0).toDouble();
        _cashProfit = (summaryData['cash_profit'] ?? 0).toDouble();
        _creditProfit = (summaryData['credit_profit'] ?? 0).toDouble();
        _cashSubmitted = (summaryData['cash_submitted'] ?? 0).toDouble();
        _bankingAmount = (summaryData['banking_amount'] ?? 0).toDouble();

        _totalUnpaid = totalUnpaid;
        _reorderBuyCost = reorderBuyCost;
        _isLoading = false;
      });
    }
    return true;
  }

  /// Load dashboard for Come & Save (filtered by selected location)
  Future<void> _loadComeAndSaveDashboard() async {
    // Get selected location from provider
    final locationProvider = context.read<LocationProvider>();
    final permissionProvider = context.read<PermissionProvider>();
    final selectedLocationId = locationProvider.selectedLocation?.locationId;

    // Format selected date for API
    final dateString = DateFormat('yyyy-MM-dd').format(_selectedDate);

    // Check permissions
    final hasTransactionsPermission =
        permissionProvider.hasPermission(PermissionIds.transactions) ||
            permissionProvider.hasModulePermission(PermissionIds.transactions);
    final hasLocation = selectedLocationId != null;

    print(
        '📍 Come & Save dashboard - location: $selectedLocationId, hasTransactions: $hasTransactionsPermission');

    // If user has neither location nor transactions permission, show error
    if (!hasLocation && !hasTransactionsPermission) {
      setState(() {
        _error = 'Please select a stock location';
        _isLoading = false;
      });
      return;
    }

    // Load Transactions Dashboard if user has transactions permission (no location required)
    if (hasTransactionsPermission) {
      print(
          '📊 User has transactions permission, loading transactions dashboard');
      final transactionsResponse = await _apiService.getWakalaReport(
        startDate: dateString,
        endDate: dateString,
      );

      if (transactionsResponse.isSuccess && transactionsResponse.data != null) {
        _transactionsDashboardData = transactionsResponse.data;
        print('✅ Transactions dashboard data loaded successfully');
      } else {
        print(
            '⚠️ Failed to load transactions dashboard: ${transactionsResponse.message}');
        _transactionsDashboardData = null;
      }
    } else {
      _transactionsDashboardData = null;
    }

    // Load Sales Dashboard only if user has a location
    if (hasLocation) {
      print(
          '📍 Loading sales dashboard for location: $selectedLocationId on $dateString');

      final cacheKey =
          'home_dashboard_summary_${dateString}_loc$selectedLocationId';
      final connectivityProvider = context.read<ConnectivityProvider>();
      final offlineProvider = context.read<OfflineProvider>();

      if (!connectivityProvider.isOnline) {
        final hadCache =
            await _applyComeAndSaveSummaryCache(offlineProvider, cacheKey);
        if (!hadCache && mounted) {
          setState(() {
            _error = 'No internet connection. Connect to load the dashboard.';
            _isLoading = false;
          });
        }
        return;
      }

      final summaryResponse = await _apiService.getCashSubmitTodaySummary(
        date: dateString,
        locationId: selectedLocationId,
      );

      if (summaryResponse.isSuccess && summaryResponse.data != null) {
        final summaryData = summaryResponse.data!;
        unawaited(
            offlineProvider.cacheSnapshot(cacheKey, jsonEncode(summaryData)));

        setState(() {
          // Come & Save specific - sales breakdown
          _cashSales = (summaryData['cash_sales'] ?? 0).toDouble();
          _customerCredit = (summaryData['customer_credit'] ?? 0).toDouble();
          _lipaNamba = (summaryData['lipa_namba'] ?? 0).toDouble();

          // Total Sales = Cash + Credit + LIPA NAMBA (all payment types)
          _totalSales = _cashSales + _customerCredit + _lipaNamba;

          _expenses = (summaryData['expenses'] ?? 0).toDouble();
          _gainLoss = (summaryData['gain_loss'] ?? 0).toDouble();
          _profit = (summaryData['profit'] ?? 0).toDouble();
          _cashProfit = (summaryData['cash_profit'] ?? 0).toDouble();
          _creditProfit = (summaryData['credit_profit'] ?? 0).toDouble();

          _totalUnpaid = 0; // Come & Save doesn't have contracts
          _isLoading = false;
        });
      } else {
        final hadCache =
            await _applyComeAndSaveSummaryCache(offlineProvider, cacheKey);
        if (!hadCache) {
          setState(() {
            _error = summaryResponse.message;
            _isLoading = false;
          });
        }
      }
    } else {
      // No location - just finish loading (transactions dashboard will show if available)
      setState(() {
        _isLoading = false;
      });
    }
  }

  /// Returns true if a cached snapshot existed and was applied.
  Future<bool> _applyComeAndSaveSummaryCache(
      OfflineProvider offlineProvider, String cacheKey) async {
    final cachedJson = await offlineProvider.getSnapshot(cacheKey);
    if (cachedJson == null) return false;

    final summaryData = jsonDecode(cachedJson) as Map<String, dynamic>;
    if (mounted) {
      setState(() {
        _cashSales = (summaryData['cash_sales'] ?? 0).toDouble();
        _customerCredit = (summaryData['customer_credit'] ?? 0).toDouble();
        _lipaNamba = (summaryData['lipa_namba'] ?? 0).toDouble();
        _totalSales = _cashSales + _customerCredit + _lipaNamba;
        _expenses = (summaryData['expenses'] ?? 0).toDouble();
        _gainLoss = (summaryData['gain_loss'] ?? 0).toDouble();
        _profit = (summaryData['profit'] ?? 0).toDouble();
        _cashProfit = (summaryData['cash_profit'] ?? 0).toDouble();
        _creditProfit = (summaryData['credit_profit'] ?? 0).toDouble();
        _totalUnpaid = 0;
        _isLoading = false;
      });
    }
    return true;
  }

  /// Load dashboard for Leruma (commission tracking focused)
  Future<void> _loadLerumaDashboard() async {
    // Get selected location from provider
    final locationProvider = context.read<LocationProvider>();
    final selectedLocationId = locationProvider.selectedLocation?.locationId;

    // Format dates for API
    final startDate = DateFormat('yyyy-MM-dd')
        .format(DateTime(_selectedDate.year, _selectedDate.month, 1));
    final endDate = DateFormat('yyyy-MM-dd').format(_selectedDate);

    print(
        '📊 Loading Leruma dashboard: $startDate to $endDate, location: $selectedLocationId');

    // Clear cache when location changes
    ApiService.clearDashboardCache();

    // Get full dashboard data
    final dashboardResponse = await _apiService.getCommissionDashboard(
      startDate: startDate,
      endDate: endDate,
      locationId: selectedLocationId,
    );

    if (dashboardResponse.isSuccess && dashboardResponse.data != null) {
      final data = dashboardResponse.data!;

      setState(() {
        _commissionData = data['commission_progress'] as Map<String, dynamic>?;
        _salesSummary = data['sales_summary'] as Map<String, dynamic>?;
        _quickStats = data['quick_stats'] as Map<String, dynamic>?;

        // New enhanced data
        _topStats = data['top_stats'] as Map<String, dynamic>?;
        _progressCommission =
            data['progress_commission'] as Map<String, dynamic>?;
        _progressCustomers =
            data['progress_customers'] as Map<String, dynamic>?;
        _myCommissions = data['my_commissions'] as Map<String, dynamic>?;

        // Debug: Print commission data
        print('📊 === COMMISSION DEBUG ===');
        print('📊 Progress Commission: $_progressCommission');
        print('📊 My Commissions user_name: ${_myCommissions?['user_name']}');
        print('📊 My Commissions debug: ${_myCommissions?['debug']}');
        print('📊 My Commissions levels: ${_myCommissions?['levels']}');
        print('📊 =========================');

        // Parse recent activity
        final activityList = data['recent_activity'] as List<dynamic>?;
        if (activityList != null) {
          _recentActivity = activityList
              .map((e) => Map<String, dynamic>.from(e as Map))
              .toList();
        }

        // Also update the standard fields from sales summary
        final todaySummary = _salesSummary?['today'] as Map<String, dynamic>?;
        if (todaySummary != null) {
          _totalSales = (todaySummary['total_sales'] ?? 0).toDouble();
          _expenses = (todaySummary['expenses'] ?? 0).toDouble();
          _profit = (todaySummary['profit'] ?? 0).toDouble();
        }

        _isLoading = false;
      });
    } else {
      setState(() {
        _error = dashboardResponse.message ?? 'Failed to load dashboard';
        _isLoading = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final authProvider = context.watch<AuthProvider>();
    final themeProvider = context.watch<ThemeProvider>();
    final user = authProvider.user;
    final isDark = themeProvider.isDarkMode;

    return Container(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          colors: isDark
              ? [AppColors.darkBackground, AppColors.darkSurface]
              : [AppColors.lightBackground, Colors.white],
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
        ),
      ),
      child: RefreshIndicator(
        onRefresh: _loadDashboardData,
        child: SingleChildScrollView(
          physics: const AlwaysScrollableScrollPhysics(),
          // Extra bottom padding so the last cards clear the 80px curved
          // bottom nav (Scaffold uses extendBody: true).
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 96),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // Welcome Card with Glassmorphism
              GlassmorphicCard(
                isDark: isDark,
                padding: const EdgeInsets.all(20.0),
                child: Row(
                  children: [
                    // Profile picture (Leruma feature) or default icon
                    _buildProfileAvatar(user, 60),
                    const SizedBox(width: 16),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            _greeting,
                            style: TextStyle(
                              fontSize: 14,
                              color: isDark
                                  ? AppColors.darkTextLight
                                  : AppColors.textLight,
                              fontWeight: FontWeight.w500,
                            ),
                          ),
                          const SizedBox(height: 4),
                          Text(
                            user?.displayName ?? 'User',
                            style: TextStyle(
                              fontSize: 22,
                              fontWeight: FontWeight.bold,
                              color:
                                  isDark ? AppColors.darkText : AppColors.text,
                            ),
                          ),
                          if (user?.email != null &&
                              user!.email!.isNotEmpty) ...[
                            const SizedBox(height: 2),
                            Text(
                              user.email!,
                              style: TextStyle(
                                fontSize: 13,
                                color: isDark
                                    ? AppColors.darkTextLight
                                    : AppColors.textLight,
                              ),
                            ),
                          ],
                        ],
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 24),

              // Subscription banner (only for multi-tenant clients like mopos)
              if (ApiService.currentClient?.features.hasMultiTenant == true &&
                  _subscriptionInfo != null)
                _buildSubscriptionBanner(isDark),

              // Dashboard Title and Date Selector
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Text(
                    'Dashboard',
                    style: TextStyle(
                      fontSize: 18,
                      fontWeight: FontWeight.bold,
                      color: isDark ? AppColors.darkText : AppColors.text,
                    ),
                  ),
                  GestureDetector(
                    onTap: () => _selectDate(context),
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 12, vertical: 8),
                      decoration: BoxDecoration(
                        color: isDark
                            ? AppColors.brandPrimary.withOpacity(0.15)
                            : AppColors.brandPrimary.withOpacity(0.1),
                        borderRadius: BorderRadius.circular(10),
                        border: Border.all(
                          color: AppColors.brandPrimary
                              .withOpacity(isDark ? 0.3 : 0.2),
                          width: 1,
                        ),
                      ),
                      child: Row(
                        children: [
                          Icon(
                            Icons.calendar_today,
                            size: 16,
                            color: AppColors.brandPrimary,
                          ),
                          const SizedBox(width: 8),
                          Text(
                            DateFormat('dd MMM yyyy').format(_selectedDate),
                            style: TextStyle(
                              fontSize: 14,
                              fontWeight: FontWeight.w600,
                              color:
                                  isDark ? AppColors.darkText : AppColors.text,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 16),

              // Location Selector -- any client, shown only for users with
              // multiple stock locations (hasMultipleLocations below).
              Consumer<LocationProvider>(
                builder: (context, locationProvider, child) {
                  // Only show if user has multiple locations
                  if (!locationProvider.hasMultipleLocations) {
                    return const SizedBox.shrink();
                  }

                  return Column(
                    children: [
                      GlassmorphicCard(
                        isDark: isDark,
                        padding: const EdgeInsets.symmetric(
                            horizontal: 16, vertical: 12),
                        child: Row(
                          children: [
                            Icon(
                              Icons.store,
                              color: isDark
                                  ? AppColors.brandPrimary
                                  : AppColors.brandPrimary,
                              size: 20,
                            ),
                            const SizedBox(width: 12),
                            Expanded(
                              child: DropdownButtonHideUnderline(
                                child: DropdownButton<int>(
                                  value: locationProvider
                                      .selectedLocation?.locationId,
                                  isExpanded: true,
                                  hint: Text(
                                    'Select Location',
                                    style: TextStyle(
                                      color: isDark
                                          ? AppColors.darkTextLight
                                          : AppColors.textLight,
                                    ),
                                  ),
                                  style: TextStyle(
                                    color: isDark
                                        ? AppColors.darkText
                                        : AppColors.text,
                                    fontSize: 15,
                                    fontWeight: FontWeight.w500,
                                  ),
                                  dropdownColor: isDark
                                      ? AppColors.darkSurface
                                      : Colors.white,
                                  icon: Icon(
                                    Icons.arrow_drop_down,
                                    color: isDark
                                        ? AppColors.darkTextLight
                                        : AppColors.textLight,
                                  ),
                                  items: locationProvider.allowedLocations
                                      .map((location) {
                                    return DropdownMenuItem<int>(
                                      value: location.locationId,
                                      child: Text(location.locationName),
                                    );
                                  }).toList(),
                                  onChanged: (newLocationId) async {
                                    if (newLocationId != null) {
                                      final newLocation = locationProvider
                                          .allowedLocations
                                          .firstWhere((loc) =>
                                              loc.locationId == newLocationId);
                                      await locationProvider
                                          .selectLocation(newLocation);
                                      // Reload dashboard with new location
                                      await _loadDashboardData();
                                    }
                                  },
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 16),
                    ],
                  );
                },
              ),

              // Dashboard Content
              if (_isLoading)
                // Show skeleton placeholders while loading
                _buildDashboardSkeleton(isDark)
              else if (_error != null)
                Center(
                  child: Padding(
                    padding: const EdgeInsets.all(32.0),
                    child: Column(
                      children: [
                        const Icon(
                          Icons.error_outline,
                          size: 48,
                          color: AppColors.error,
                        ),
                        const SizedBox(height: 16),
                        Text(
                          _error!,
                          style: const TextStyle(color: AppColors.error),
                          textAlign: TextAlign.center,
                        ),
                        const SizedBox(height: 16),
                        ElevatedButton(
                          onPressed: _loadDashboardData,
                          child: const Text('Retry'),
                        ),
                      ],
                    ),
                  ),
                )
              else if (ApiService
                      .currentClient?.features.hasCommissionDashboard ??
                  false)
                // Leruma Commission Dashboard
                _buildLerumaDashboard(isDark)
              else
                // Come & Save / SADA Dashboard
                Consumer<LocationProvider>(
                  builder: (context, locationProvider, child) {
                    final hasLocation =
                        locationProvider.selectedLocation != null;

                    return Column(
                      children: [
                        // Sales Dashboard (only show if user has a location)
                        if (hasLocation) ...[
                          // Row 1: Total Sales & Expenses -- each gated on its
                          // own cash_submit_* grant (see _buildPermissionedRow).
                          _buildPermissionedRow([
                            MapEntry(
                              PermissionIds.cashSubmitAllSales,
                              _buildDashboardCard(
                                title: 'Total Sales',
                                amount: _totalSales,
                                icon: Icons.shopping_cart,
                                color: AppColors.success,
                                isDark: isDark,
                              ),
                            ),
                            MapEntry(
                              PermissionIds.cashSubmitExpenses,
                              _buildDashboardCard(
                                title: 'Expenses',
                                amount: _expenses,
                                icon: Icons.money_off,
                                color: AppColors.error,
                                isDark: isDark,
                              ),
                            ),
                          ]),
                          const SizedBox(height: 12),

                          // SADA: owner-requested card order -- Total Sales,
                          // Expenses, Cash Submit, Banking, Profit, Credit
                          // Profit, Gain/Loss, To Reorder.
                          if (ApiService.currentClient?.features.hasContracts ??
                              false) ...[
                            // Row 2: Cash Submitted & Banking Amount -- each
                            // gated on its own cash_submit_* grant, same as
                            // Row 1.
                            _buildPermissionedRow([
                              MapEntry(
                                PermissionIds.cashSubmitCashSubmitted,
                                _buildDashboardCard(
                                  title: 'Cash Submit',
                                  amount: _cashSubmitted,
                                  icon: Icons.point_of_sale,
                                  color: AppColors.success,
                                  isDark: isDark,
                                ),
                              ),
                              MapEntry(
                                PermissionIds.cashSubmitBankingAmount,
                                _buildDashboardCard(
                                  title: 'Banking',
                                  amount: _bankingAmount,
                                  icon: Icons.account_balance,
                                  color: AppColors.info,
                                  isDark: isDark,
                                ),
                              ),
                            ]),
                            const SizedBox(height: 12),
                            // Row 3: Profit & Credit Profit
                            _buildPermissionedRow([
                              MapEntry(
                                PermissionIds.cashSubmitProfit,
                                _buildDashboardCard(
                                  title: 'Profit',
                                  amount: _cashProfit,
                                  icon: Icons.trending_up,
                                  color: AppColors.brandPrimary,
                                  isDark: isDark,
                                ),
                              ),
                              MapEntry(
                                PermissionIds.cashSubmitDifference,
                                _buildDashboardCard(
                                  title: 'Credit Profit',
                                  amount: _creditProfit,
                                  icon: Icons.credit_card,
                                  color: AppColors.info,
                                  isDark: isDark,
                                ),
                              ),
                            ]),
                            const SizedBox(height: 12),
                            // Row 4: Gain/Loss & To Reorder -- the latter uses
                            // the Stock Planner module grant itself
                            // (PermissionIds.reorderLevels), not a
                            // cash_submit_* one, since its data comes from
                            // getReorderDashboard() rather than the
                            // cash-submit summary.
                            _buildPermissionedRow([
                              MapEntry(
                                PermissionIds.cashSubmitGainLoss,
                                _buildDashboardCard(
                                  title: 'Gain/Loss',
                                  amount: _gainLoss,
                                  icon: _gainLoss >= 0
                                      ? Icons.arrow_upward
                                      : Icons.arrow_downward,
                                  color: _gainLoss >= 0
                                      ? AppColors.success
                                      : AppColors.error,
                                  isDark: isDark,
                                  colorAmount: true,
                                ),
                              ),
                              MapEntry(
                                PermissionIds.reorderLevels,
                                _buildDashboardCard(
                                  title: 'To Reorder',
                                  amount: _reorderBuyCost,
                                  icon: Icons.shopping_cart_checkout,
                                  color: AppColors.warning,
                                  isDark: isDark,
                                  onTap: () => Navigator.push(
                                    context,
                                    MaterialPageRoute(
                                      builder: (_) =>
                                          const ReorderDashboardScreen(),
                                    ),
                                  ),
                                ),
                              ),
                            ]),
                          ] else ...[
                            // Come & Save: Show Sales Breakdown first, then Profit, then Gain/Loss alone
                            // Row 2: Cash Sales & Credit Sales
                            Row(
                              children: [
                                Expanded(
                                  child: _buildDashboardCard(
                                    title: 'Cash Sales',
                                    amount: _cashSales,
                                    icon: Icons.money,
                                    color: AppColors.success,
                                    isDark: isDark,
                                  ),
                                ),
                                const SizedBox(width: 12),
                                Expanded(
                                  child: _buildDashboardCard(
                                    title: 'Credit Sales',
                                    amount: _customerCredit,
                                    icon: Icons.credit_card,
                                    color: AppColors.warning,
                                    isDark: isDark,
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: 12),
                            // Row 3: LIPA NAMBA & Profit
                            Row(
                              children: [
                                Expanded(
                                  child: _buildDashboardCard(
                                    title: 'LIPA NAMBA',
                                    amount: _lipaNamba,
                                    icon: Icons.phone_android,
                                    color: AppColors.info,
                                    isDark: isDark,
                                  ),
                                ),
                                const SizedBox(width: 12),
                                Expanded(
                                  child: _buildDashboardCard(
                                    title: 'Profit',
                                    amount: _profit,
                                    icon: Icons.trending_up,
                                    color: AppColors.brandPrimary,
                                    isDark: isDark,
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: 12),
                            // Row 4: Gain/Loss (centered alone)
                            Center(
                              child: SizedBox(
                                width:
                                    (MediaQuery.of(context).size.width - 44) /
                                        2,
                                child: _buildDashboardCard(
                                  title: 'Gain/Loss',
                                  amount: _gainLoss,
                                  icon: _gainLoss >= 0
                                      ? Icons.arrow_upward
                                      : Icons.arrow_downward,
                                  color: _gainLoss >= 0
                                      ? AppColors.success
                                      : AppColors.error,
                                  isDark: isDark,
                                  colorAmount: true,
                                ),
                              ),
                            ),
                          ],
                        ],

                        // Transactions Dashboard (Come & Save) is hidden on
                        // the Home screen per request -- data is still
                        // fetched below but no longer rendered here.
                      ],
                    );
                  },
                ),
            ],
          ),
        ),
      ),
    );
  }

  /// Build Transactions Dashboard for Come & Save
  Widget _buildTransactionsDashboard(bool isDark) {
    final data = _transactionsDashboardData!;

    // Calculate totals
    final totalFloat = data.sims.total + data.bankBasis.total;
    final totalFloatPlusCashBasis = totalFloat + data.cashBasis.total;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        // Section Title
        Text(
          'Transactions Dashboard',
          style: TextStyle(
            fontSize: 18,
            fontWeight: FontWeight.bold,
            color: isDark ? AppColors.darkText : AppColors.text,
          ),
        ),
        const SizedBox(height: 16),

        // Row 1: Opening & Total SIMs
        Row(
          children: [
            Expanded(
              child: _buildTransactionStatCard(
                title: 'Opening',
                amount: data.openingBalance,
                icon: Icons.account_balance_wallet,
                color: AppColors.info,
                isDark: isDark,
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: _buildTransactionStatCard(
                title: 'Total SIMs',
                amount: data.sims.total,
                icon: Icons.sim_card,
                color: AppColors.brandPrimary,
                isDark: isDark,
              ),
            ),
          ],
        ),
        const SizedBox(height: 12),

        // Row 2: Bank Basis & Float
        Row(
          children: [
            Expanded(
              child: _buildTransactionStatCard(
                title: 'Bank Basis',
                amount: data.bankBasis.total,
                icon: Icons.account_balance,
                color: const Color(0xFF2563EB),
                isDark: isDark,
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: _buildTransactionStatCard(
                title: 'Float',
                amount: totalFloat,
                icon: Icons.trending_up,
                color: const Color(0xFF10B981),
                isDark: isDark,
              ),
            ),
          ],
        ),
        const SizedBox(height: 12),

        // Row 3: Cash Basis & Total (Float + Cash Basis)
        Row(
          children: [
            Expanded(
              child: _buildTransactionStatCard(
                title: 'Cash Basis',
                amount: data.cashBasis.total,
                icon: Icons.payments,
                color: const Color(0xFFF59E0B),
                isDark: isDark,
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: _buildTransactionStatCard(
                title: 'Float + Cash',
                amount: totalFloatPlusCashBasis,
                icon: Icons.calculate,
                color: const Color(0xFF8B5CF6),
                isDark: isDark,
              ),
            ),
          ],
        ),
        const SizedBox(height: 12),

        // Row 4: Total Deposited & Total Net
        Row(
          children: [
            Expanded(
              child: _buildTransactionStatCard(
                title: 'Total Deposited',
                amount: data.totalDeposited,
                icon: Icons.arrow_downward,
                color: AppColors.success,
                isDark: isDark,
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: _buildTransactionStatCard(
                title: 'Total Net',
                amount: data.netTotal,
                icon: Icons.summarize,
                color: const Color(0xFF06B6D4),
                isDark: isDark,
              ),
            ),
          ],
        ),
        const SizedBox(height: 12),

        // Row 5: Total Withdrawn & Capital Calculated
        Row(
          children: [
            Expanded(
              child: _buildTransactionStatCard(
                title: 'Total Withdrawn',
                amount: data.totalWithdrawn,
                icon: Icons.arrow_upward,
                color: AppColors.error,
                isDark: isDark,
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: _buildTransactionStatCard(
                title: 'Capital Calc.',
                amount: data.calculatedCapital,
                icon: Icons.functions,
                color: const Color(0xFF7C3AED),
                isDark: isDark,
              ),
            ),
          ],
        ),
        const SizedBox(height: 12),

        // Row 6: Actual Capital & Wakala Expenses
        Row(
          children: [
            Expanded(
              child: _buildTransactionStatCard(
                title: 'Actual Capital',
                amount: data.actualCapital,
                icon: Icons.account_box,
                color: const Color(0xFF0EA5E9),
                isDark: isDark,
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: _buildTransactionStatCard(
                title: 'Wakala Exp.',
                amount: data.wakalaExpenses.total,
                icon: Icons.receipt_long,
                color: const Color(0xFFEF4444),
                isDark: isDark,
              ),
            ),
          ],
        ),
      ],
    );
  }

  /// Build individual stat card for Transactions Dashboard.
  /// Same compact horizontal layout as _buildDashboardCard so every stat
  /// tile on the home screen shares one visual language.
  Widget _buildTransactionStatCard({
    required String title,
    required double amount,
    required IconData icon,
    required Color color,
    required bool isDark,
  }) {
    return _buildDashboardCard(
      title: title,
      amount: amount,
      icon: icon,
      color: color,
      isDark: isDark,
    );
  }

  /// Lays out up to two dashboard cards side by side, each gated on its own
  /// permission -- a card the viewer lacks the matching cash_submit_* (or
  /// other) grant for is dropped rather than shown, same convention as
  /// PermissionWrapper elsewhere in the app. Unlike PermissionWrapper's
  /// SizedBox.shrink() (fine for a single widget), a bare missing card here
  /// would leave a half-empty row, so the remaining card is stretched to
  /// full width instead when only one survives, and the whole row collapses
  /// when neither does.
  Widget _buildPermissionedRow(List<MapEntry<String, Widget>> cards) {
    final permissions = context.watch<PermissionProvider>();
    final visible = cards
        .where((c) => permissions.hasPermission(c.key))
        .map((c) => c.value)
        .toList();

    if (visible.isEmpty) return const SizedBox.shrink();
    if (visible.length == 1) {
      return SizedBox(width: double.infinity, child: visible.first);
    }
    return Row(
      children: [
        Expanded(child: visible[0]),
        const SizedBox(width: 12),
        Expanded(child: visible[1]),
      ],
    );
  }

  Widget _buildDashboardCard({
    required String title,
    required double amount,
    required IconData icon,
    required Color color,
    required bool isDark,
    bool colorAmount = false,
    VoidCallback? onTap,
  }) {
    final card = GlassmorphicCard(
      isDark: isDark,
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
      child: Row(
        children: [
          // Flat tinted icon square — the tint, not a gradient block,
          // carries the metric's color identity.
          Container(
            width: 40,
            height: 40,
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(11),
              color: color.withOpacity(isDark ? 0.22 : 0.12),
            ),
            child: Icon(icon, size: 21, color: color),
          ),
          const SizedBox(width: 11),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: TextStyle(
                    fontSize: 11,
                    color:
                        isDark ? AppColors.darkTextLight : AppColors.textLight,
                    fontWeight: FontWeight.w600,
                    letterSpacing: 0.3,
                  ),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                const SizedBox(height: 3),
                // Long amounts (e.g. -1,566,349) shrink to fit instead of
                // truncating to an ellipsis.
                FittedBox(
                  fit: BoxFit.scaleDown,
                  alignment: Alignment.centerLeft,
                  child: Text(
                    Formatters.formatCurrency(amount),
                    style: TextStyle(
                      fontSize: 18,
                      fontWeight: FontWeight.w800,
                      color: colorAmount
                          ? color
                          : (isDark ? AppColors.darkText : AppColors.text),
                    ),
                    maxLines: 1,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );

    if (onTap == null) return card;
    return InkWell(
      borderRadius: BorderRadius.circular(16),
      onTap: onTap,
      child: card,
    );
  }

  /// Subscription banner for multi-tenant clients (mopos)
  Widget _buildSubscriptionBanner(bool isDark) {
    final sub = _subscriptionInfo!;
    final packageName = sub['package_name'] as String? ?? 'Unknown';
    final daysRemaining = sub['days_remaining'] as int? ?? 0;
    final isExpired = sub['is_expired'] as bool? ?? false;
    final isExpiringSoon = sub['is_expiring_soon'] as bool? ?? false;
    final expiresAt = sub['expires_at'] as String? ?? '';

    // Color coding: red = expired/≤3d, orange = ≤7d, green = healthy
    final Color statusColor;
    final IconData statusIcon;
    final String statusLabel;

    if (isExpired) {
      statusColor = AppColors.error;
      statusIcon = Icons.warning_rounded;
      statusLabel = 'Expired';
    } else if (daysRemaining <= 3) {
      statusColor = AppColors.error;
      statusIcon = Icons.warning_rounded;
      statusLabel = '$daysRemaining day${daysRemaining == 1 ? '' : 's'} left';
    } else if (isExpiringSoon) {
      statusColor = Colors.orange;
      statusIcon = Icons.schedule_rounded;
      statusLabel = '$daysRemaining days left';
    } else {
      statusColor = AppColors.success;
      statusIcon = Icons.verified_rounded;
      statusLabel = '$daysRemaining days left';
    }

    return Padding(
      padding: const EdgeInsets.only(bottom: 16),
      child: GestureDetector(
        onTap: () => Navigator.push(
          context,
          MaterialPageRoute(
            builder: (_) =>
                SubscriptionScreen(currentSubscription: _subscriptionInfo),
          ),
        ),
        child: Container(
          decoration: BoxDecoration(
            color: isDark ? AppColors.darkCard : Colors.white,
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: statusColor.withOpacity(0.4), width: 1.5),
            boxShadow: [
              BoxShadow(
                color: statusColor.withOpacity(0.08),
                blurRadius: 8,
                offset: const Offset(0, 2),
              ),
            ],
          ),
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
          child: Row(
            children: [
              Container(
                width: 40,
                height: 40,
                decoration: BoxDecoration(
                  color: statusColor.withOpacity(0.12),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Icon(statusIcon, color: statusColor, size: 22),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Text(
                          packageName,
                          style: TextStyle(
                            fontSize: 14,
                            fontWeight: FontWeight.bold,
                            color: isDark ? AppColors.darkText : AppColors.text,
                          ),
                        ),
                        const SizedBox(width: 6),
                        Text(
                          'Plan',
                          style: TextStyle(
                            fontSize: 12,
                            color: isDark
                                ? AppColors.darkTextLight
                                : AppColors.textLight,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 2),
                    Text(
                      isExpired
                          ? 'Expired on ${expiresAt.substring(0, 10)}'
                          : 'Expires ${expiresAt.substring(0, 10)}',
                      style: TextStyle(
                        fontSize: 12,
                        color: isDark
                            ? AppColors.darkTextLight
                            : AppColors.textLight,
                      ),
                    ),
                  ],
                ),
              ),
              Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                decoration: BoxDecoration(
                  color: statusColor.withOpacity(0.12),
                  borderRadius: BorderRadius.circular(20),
                ),
                child: Text(
                  statusLabel,
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                    color: statusColor,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  /// Build Leruma Commission Dashboard
  Widget _buildLerumaDashboard(bool isDark) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        // Top Stats Cards (like web dashboard)
        if (_topStats != null) ...[
          // Row 1: Total Customers & Total Credits
          Row(
            children: [
              Expanded(
                child: _buildTopStatCard(
                  title: 'Total Customers',
                  value: _topStats!['total_customers'] ?? 0,
                  icon: Icons.people,
                  color: const Color(0xFF2563EB), // Blue
                  isDark: isDark,
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: _buildTopStatCard(
                  title: 'Total Credits',
                  value: _topStats!['total_credits'] ?? 0,
                  icon: Icons.credit_card,
                  color: const Color(0xFF10B981), // Green
                  isDark: isDark,
                  isCurrency: true,
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),

          // Row 2: Disciplinary & Shop Serves
          Row(
            children: [
              Expanded(
                child: _buildTopStatCard(
                  title: 'Disciplinary',
                  value: _topStats!['total_disciplinary'] ?? 0,
                  icon: Icons.warning_amber,
                  color: const Color(0xFFF59E0B), // Orange
                  isDark: isDark,
                  isCurrency: true,
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: _buildTopStatCard(
                  title: 'Shop Serves',
                  value: _topStats!['total_shop_serves'] ?? 0,
                  icon: Icons.store,
                  color: const Color(0xFFEF4444), // Red
                  isDark: isDark,
                ),
              ),
            ],
          ),
          const SizedBox(height: 20),
        ],

        // Progress Commission & Progress Customers
        if (_progressCommission != null || _progressCustomers != null) ...[
          Row(
            children: [
              if (_progressCommission != null)
                Expanded(
                  child: _buildProgressCard(
                    title: _progressCommission!['user_name'] != null &&
                            _progressCommission!['user_name']
                                .toString()
                                .isNotEmpty
                        ? 'Progress Commission'
                        : 'Progress Commission',
                    icon: Icons.shopping_cart,
                    current: (_progressCommission!['average'] ?? 0).toDouble(),
                    target: (_progressCommission!['target'] ?? 0).toDouble(),
                    percentage:
                        (_progressCommission!['percentage'] ?? 0).toDouble(),
                    isDark: isDark,
                  ),
                ),
              if (_progressCommission != null && _progressCustomers != null)
                const SizedBox(width: 12),
              if (_progressCustomers != null)
                Expanded(
                  child: _buildProgressCard(
                    title: 'Customers Served',
                    icon: Icons.people,
                    current: (_progressCustomers!['served'] ?? 0).toDouble(),
                    target: (_progressCustomers!['total'] ?? 0).toDouble(),
                    percentage:
                        (_progressCustomers!['percentage'] ?? 0).toDouble(),
                    isDark: isDark,
                    isCount: true,
                  ),
                ),
            ],
          ),
          const SizedBox(height: 24),
        ],

        // Commission Progress Section - Show the user name whose commission is displayed
        Text(
          _myCommissions != null &&
                  _myCommissions!['user_name'] != null &&
                  _myCommissions!['user_name'].toString().isNotEmpty
              ? '${_myCommissions!['user_name']} Commissions'
              : 'My Commissions',
          style: TextStyle(
            fontSize: 16,
            fontWeight: FontWeight.bold,
            color: isDark ? AppColors.darkText : AppColors.text,
          ),
        ),
        const SizedBox(height: 12),

        // Commission Level Cards - Use my_commissions.levels (user's individual data)
        if (_myCommissions != null && _myCommissions!['levels'] != null) ...[
          _buildMyCommissionLevelCard(
            level: 'I',
            data: (_myCommissions!['levels'] as Map<String, dynamic>)['level_i']
                as Map<String, dynamic>?,
            color: AppColors.success,
            isDark: isDark,
          ),
          const SizedBox(height: 12),
          _buildMyCommissionLevelCard(
            level: 'II',
            data: (_myCommissions!['levels']
                as Map<String, dynamic>)['level_ii'] as Map<String, dynamic>?,
            color: AppColors.warning,
            isDark: isDark,
          ),
          const SizedBox(height: 12),
          _buildMyCommissionLevelCard(
            level: 'III',
            data: (_myCommissions!['levels']
                as Map<String, dynamic>)['level_iii'] as Map<String, dynamic>?,
            color: AppColors.brandPrimary,
            isDark: isDark,
          ),
        ] else
          GlassmorphicCard(
            isDark: isDark,
            padding: const EdgeInsets.all(16),
            child: Center(
              child: Text(
                'No commission data available',
                style: TextStyle(
                  color: isDark ? AppColors.darkTextLight : AppColors.textLight,
                ),
              ),
            ),
          ),

        const SizedBox(height: 24),

        // Quick Stats
        if (_quickStats != null) ...[
          Text(
            'Quick Stats',
            style: TextStyle(
              fontSize: 16,
              fontWeight: FontWeight.bold,
              color: isDark ? AppColors.darkText : AppColors.text,
            ),
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              Expanded(
                child: _buildQuickStatCard(
                  title: 'Sales Today',
                  value: '${_quickStats!['sales_today_count'] ?? 0}',
                  icon: Icons.receipt_long,
                  color: AppColors.info,
                  isDark: isDark,
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: _buildQuickStatCard(
                  title: 'Active Customers',
                  value: '${_quickStats!['active_customers'] ?? 0}',
                  icon: Icons.people,
                  color: AppColors.success,
                  isDark: isDark,
                ),
              ),
            ],
          ),
        ],

        const SizedBox(height: 24),

        // Recent Activity
        if (_recentActivity.isNotEmpty) ...[
          Text(
            'Recent Activity',
            style: TextStyle(
              fontSize: 16,
              fontWeight: FontWeight.bold,
              color: isDark ? AppColors.darkText : AppColors.text,
            ),
          ),
          const SizedBox(height: 12),
          GlassmorphicCard(
            isDark: isDark,
            padding: const EdgeInsets.all(12),
            child: Column(
              children: _recentActivity.take(5).map((activity) {
                return _buildActivityItem(activity, isDark);
              }).toList(),
            ),
          ),
        ],
      ],
    );
  }

  /// Build Top Stat Card (colorful cards like web dashboard)
  Widget _buildTopStatCard({
    required String title,
    required dynamic value,
    required IconData icon,
    required Color color,
    required bool isDark,
    bool isCurrency = false,
  }) {
    // Format value - use compact format for large numbers
    String displayValue;
    if (isCurrency) {
      final numValue = (value ?? 0).toDouble();
      displayValue = _formatCompact(numValue);
    } else {
      displayValue = '${value ?? 0}';
    }

    // For dark mode: use muted/darker versions of colors
    final cardColor = isDark
        ? HSLColor.fromColor(color)
            .withSaturation(0.4)
            .withLightness(0.25)
            .toColor()
        : color;
    final accentColor = isDark ? color : Colors.white;

    return Container(
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(16),
        gradient: LinearGradient(
          colors: isDark
              ? [cardColor, cardColor.withOpacity(0.85)]
              : [color.withOpacity(0.9), color],
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
        ),
        border: Border.all(
          color: isDark ? color.withOpacity(0.3) : Colors.transparent,
          width: 1,
        ),
        boxShadow: [
          BoxShadow(
            color: isDark
                ? Colors.black.withOpacity(0.4)
                : color.withOpacity(0.35),
            blurRadius: isDark ? 10 : 8,
            offset: const Offset(0, 4),
          ),
        ],
      ),
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: Text(
                  displayValue,
                  style: TextStyle(
                    fontSize: 24,
                    fontWeight: FontWeight.bold,
                    color: isDark ? accentColor : Colors.white,
                  ),
                ),
              ),
              Container(
                padding: const EdgeInsets.all(6),
                decoration: BoxDecoration(
                  color: isDark
                      ? color.withOpacity(0.2)
                      : Colors.white.withOpacity(0.15),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Icon(
                  icon,
                  color: isDark
                      ? color.withOpacity(0.8)
                      : Colors.white.withOpacity(0.9),
                  size: 22,
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Text(
            title,
            style: TextStyle(
              fontSize: 13,
              color: isDark
                  ? AppColors.darkTextLight
                  : Colors.white.withOpacity(0.95),
              fontWeight: FontWeight.w600,
              letterSpacing: 0.3,
            ),
          ),
        ],
      ),
    );
  }

  /// Build Progress Card (Progress Commission / Customers Served)
  Widget _buildProgressCard({
    required String title,
    required IconData icon,
    required double current,
    required double target,
    required double percentage,
    required bool isDark,
    bool isCount = false,
  }) {
    // Determine color based on percentage
    final baseColor = percentage >= 100
        ? AppColors.success
        : percentage >= 50
            ? AppColors.brandPrimary
            : AppColors.warning;

    // Muted colors for dark mode
    final iconColor = isDark
        ? HSLColor.fromColor(AppColors.brandPrimary)
            .withSaturation(0.5)
            .withLightness(0.55)
            .toColor()
        : AppColors.brandPrimary;
    final progressColor = isDark
        ? HSLColor.fromColor(baseColor)
            .withSaturation(0.6)
            .withLightness(0.45)
            .toColor()
        : baseColor;
    final badgeTextColor = isDark
        ? HSLColor.fromColor(baseColor)
            .withSaturation(0.5)
            .withLightness(0.6)
            .toColor()
        : baseColor;

    return GlassmorphicCard(
      isDark: isDark,
      padding: const EdgeInsets.all(14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Header with icon and percentage badge
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Container(
                padding: const EdgeInsets.all(8),
                decoration: BoxDecoration(
                  color: isDark
                      ? HSLColor.fromColor(AppColors.brandPrimary)
                          .withSaturation(0.4)
                          .withLightness(0.2)
                          .toColor()
                      : AppColors.brandPrimary.withOpacity(0.1),
                  borderRadius: BorderRadius.circular(8),
                  border: isDark
                      ? Border.all(
                          color: AppColors.brandPrimary.withOpacity(0.2),
                          width: 1)
                      : null,
                ),
                child: Icon(icon, size: 18, color: iconColor),
              ),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                decoration: BoxDecoration(
                  color: isDark
                      ? HSLColor.fromColor(baseColor)
                          .withSaturation(0.4)
                          .withLightness(0.2)
                          .toColor()
                      : progressColor.withOpacity(0.15),
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(
                    color: isDark
                        ? baseColor.withOpacity(0.25)
                        : progressColor.withOpacity(0.3),
                    width: 1,
                  ),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      '${percentage.toStringAsFixed(1)}%',
                      style: TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.bold,
                        color: badgeTextColor,
                      ),
                    ),
                    Icon(Icons.arrow_upward, size: 10, color: badgeTextColor),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          // Title on its own line
          Text(
            title,
            style: TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w500,
              color: isDark ? AppColors.darkTextLight : AppColors.textLight,
            ),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
          const SizedBox(height: 6),
          // Value
          Text(
            isCount
                ? '${current.toInt()}'
                : '${_formatCompact(current)} / ${_formatCompact(target)}',
            style: TextStyle(
              fontSize: isCount ? 26 : 16,
              fontWeight: FontWeight.bold,
              color: isDark ? AppColors.darkText : AppColors.text,
            ),
          ),
          const SizedBox(height: 10),
          // Progress bar with gradient effect
          Container(
            height: 6,
            decoration: BoxDecoration(
              color: isDark ? AppColors.darkDivider : AppColors.lightDivider,
              borderRadius: BorderRadius.circular(3),
            ),
            child: FractionallySizedBox(
              alignment: Alignment.centerLeft,
              widthFactor: (percentage / 100).clamp(0.0, 1.0),
              child: Container(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    colors: [
                      progressColor.withOpacity(0.8),
                      progressColor,
                    ],
                  ),
                  borderRadius: BorderRadius.circular(3),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  /// Format large numbers to compact form (e.g., 15.50M)
  String _formatCompact(double value) {
    if (value >= 1000000) {
      return '${(value / 1000000).toStringAsFixed(2)}M';
    } else if (value >= 1000) {
      return '${(value / 1000).toStringAsFixed(1)}K';
    }
    return value.toStringAsFixed(0);
  }

  /// Build Commission Level Card with progress bar
  Widget _buildCommissionLevelCard({
    required String level,
    required Map<String, dynamic>? data,
    required Color color,
    required bool isDark,
  }) {
    if (data == null) {
      return const SizedBox.shrink();
    }

    final progressPercent = (data['progress_percent'] ?? 0).toDouble();
    final totalCommission = (data['total_commission'] ?? 0).toDouble();
    final actualCommission = (data['actual_commission'] ?? 0).toDouble();
    final achievedCount = data['achieved_count'] ?? 0;
    final totalCustomers = data['total_customers'] ?? 0;
    final status = data['status'] ?? 'in_progress';
    final isAchieved = status == 'achieved';

    return GlassmorphicCard(
      isDark: isDark,
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Header Row
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Row(
                children: [
                  Container(
                    width: 40,
                    height: 40,
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(10),
                      gradient: LinearGradient(
                        colors: [color.withOpacity(0.8), color],
                        begin: Alignment.topLeft,
                        end: Alignment.bottomRight,
                      ),
                    ),
                    child: Center(
                      child: Text(
                        level,
                        style: const TextStyle(
                          color: Colors.white,
                          fontWeight: FontWeight.bold,
                          fontSize: 16,
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Level $level',
                        style: TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.bold,
                          color: isDark ? AppColors.darkText : AppColors.text,
                        ),
                      ),
                      Text(
                        '$achievedCount / $totalCustomers customers',
                        style: TextStyle(
                          fontSize: 12,
                          color: isDark
                              ? AppColors.darkTextLight
                              : AppColors.textLight,
                        ),
                      ),
                    ],
                  ),
                ],
              ),
              Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                decoration: BoxDecoration(
                  color: isAchieved
                      ? AppColors.success.withOpacity(0.2)
                      : color.withOpacity(0.2),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Text(
                  isAchieved ? 'Achieved' : 'In Progress',
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                    color: isAchieved ? AppColors.success : color,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 16),

          // Progress Bar
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Text(
                    'Progress',
                    style: TextStyle(
                      fontSize: 12,
                      color: isDark
                          ? AppColors.darkTextLight
                          : AppColors.textLight,
                    ),
                  ),
                  Text(
                    '${progressPercent.toStringAsFixed(1)}%',
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.bold,
                      color: isDark ? AppColors.darkText : AppColors.text,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              ClipRRect(
                borderRadius: BorderRadius.circular(4),
                child: LinearProgressIndicator(
                  value: (progressPercent / 100).clamp(0.0, 1.0),
                  backgroundColor:
                      isDark ? AppColors.darkDivider : AppColors.lightDivider,
                  valueColor: AlwaysStoppedAnimation<Color>(color),
                  minHeight: 8,
                ),
              ),
            ],
          ),
          const SizedBox(height: 16),

          // Commission Amount Row
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Commission',
                    style: TextStyle(
                      fontSize: 11,
                      color: isDark
                          ? AppColors.darkTextLight
                          : AppColors.textLight,
                    ),
                  ),
                  Text(
                    Formatters.formatCurrency(totalCommission),
                    style: TextStyle(
                      fontSize: 14,
                      fontWeight: FontWeight.bold,
                      color: isDark ? AppColors.darkText : AppColors.text,
                    ),
                  ),
                ],
              ),
              Column(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  Text(
                    'Net Commission',
                    style: TextStyle(
                      fontSize: 11,
                      color: isDark
                          ? AppColors.darkTextLight
                          : AppColors.textLight,
                    ),
                  ),
                  Text(
                    Formatters.formatCurrency(actualCommission),
                    style: TextStyle(
                      fontSize: 14,
                      fontWeight: FontWeight.bold,
                      color: actualCommission >= 0
                          ? AppColors.success
                          : AppColors.error,
                    ),
                  ),
                ],
              ),
            ],
          ),
        ],
      ),
    );
  }

  /// Build My Commission Level Card (user's individual data, clickable)
  Widget _buildMyCommissionLevelCard({
    required String level,
    required Map<String, dynamic>? data,
    required Color color,
    required bool isDark,
  }) {
    if (data == null) {
      return const SizedBox.shrink();
    }

    final purchases = (data['purchases'] ?? 0).toDouble();
    final average = (data['average'] ?? 0).toDouble();
    final target = (data['target'] ?? 0).toDouble();
    final days = data['days'] ?? 0;
    final commission = (data['commission'] ?? 0).toDouble();
    final disciplinary = (data['disciplinary'] ?? 0).toDouble();
    final actual = (data['actual'] ?? 0).toDouble();
    final status = data['status'] ?? 'not_achieved';
    final isAchieved = status == 'achieved';
    final items = data['items'] as List<dynamic>? ?? [];
    final totalWithItems = (data['total_with_items'] ?? 0).toDouble();

    // Calculate progress percentage
    final progressPercent =
        target > 0 ? (average / target * 100).clamp(0.0, 100.0) : 0.0;

    // Muted colors for dark mode
    final badgeColor = isDark
        ? HSLColor.fromColor(color)
            .withSaturation(0.5)
            .withLightness(0.35)
            .toColor()
        : color;
    final statusColor = isAchieved ? AppColors.success : color;
    final mutedStatusColor = isDark
        ? HSLColor.fromColor(statusColor)
            .withSaturation(0.5)
            .withLightness(0.35)
            .toColor()
        : statusColor;
    final progressBarColor = isDark
        ? HSLColor.fromColor(color)
            .withSaturation(0.6)
            .withLightness(0.45)
            .toColor()
        : color;

    return GestureDetector(
      onTap: () => _showCommissionDetail(level, data, color, isDark),
      child: GlassmorphicCard(
        isDark: isDark,
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // Header Row
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Row(
                  children: [
                    Container(
                      width: 40,
                      height: 40,
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(10),
                        gradient: LinearGradient(
                          colors: [badgeColor.withOpacity(0.9), badgeColor],
                          begin: Alignment.topLeft,
                          end: Alignment.bottomRight,
                        ),
                        border: isDark
                            ? Border.all(
                                color: color.withOpacity(0.3), width: 1)
                            : null,
                      ),
                      child: Center(
                        child: Text(
                          level,
                          style: TextStyle(
                            color:
                                isDark ? color.withOpacity(0.9) : Colors.white,
                            fontWeight: FontWeight.bold,
                            fontSize: 16,
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Level $level',
                          style: TextStyle(
                            fontSize: 16,
                            fontWeight: FontWeight.bold,
                            color: isDark ? AppColors.darkText : AppColors.text,
                          ),
                        ),
                        Text(
                          'Target: ${_formatCompact(target)}',
                          style: TextStyle(
                            fontSize: 12,
                            color: isDark
                                ? AppColors.darkTextLight
                                : AppColors.textLight,
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
                Row(
                  children: [
                    Container(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 10, vertical: 4),
                      decoration: BoxDecoration(
                        color: mutedStatusColor.withOpacity(isDark ? 0.3 : 0.2),
                        borderRadius: BorderRadius.circular(12),
                        border: isDark
                            ? Border.all(
                                color: statusColor.withOpacity(0.3), width: 1)
                            : null,
                      ),
                      child: Text(
                        isAchieved ? 'Achieved' : 'In Progress',
                        style: TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                          color: isDark
                              ? statusColor.withOpacity(0.85)
                              : statusColor,
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Icon(
                      Icons.chevron_right,
                      color: isDark
                          ? AppColors.darkTextLight
                          : AppColors.textLight,
                      size: 20,
                    ),
                  ],
                ),
              ],
            ),
            const SizedBox(height: 16),

            // Progress Bar
            Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Text(
                      'Average: ${_formatCompact(average)}',
                      style: TextStyle(
                        fontSize: 12,
                        color: isDark
                            ? AppColors.darkTextLight
                            : AppColors.textLight,
                      ),
                    ),
                    Text(
                      '${progressPercent.toStringAsFixed(1)}%',
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.bold,
                        color: isDark ? AppColors.darkText : AppColors.text,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                Container(
                  height: 8,
                  decoration: BoxDecoration(
                    color:
                        isDark ? AppColors.darkDivider : AppColors.lightDivider,
                    borderRadius: BorderRadius.circular(4),
                  ),
                  child: FractionallySizedBox(
                    alignment: Alignment.centerLeft,
                    widthFactor: (progressPercent / 100).clamp(0.0, 1.0),
                    child: Container(
                      decoration: BoxDecoration(
                        gradient: LinearGradient(
                          colors: [
                            progressBarColor.withOpacity(0.8),
                            progressBarColor
                          ],
                        ),
                        borderRadius: BorderRadius.circular(4),
                      ),
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 16),

            // Commission Amount Row
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Commission',
                      style: TextStyle(
                        fontSize: 11,
                        color: isDark
                            ? AppColors.darkTextLight
                            : AppColors.textLight,
                      ),
                    ),
                    Text(
                      Formatters.formatCurrency(commission),
                      style: TextStyle(
                        fontSize: 14,
                        fontWeight: FontWeight.bold,
                        color: isDark ? AppColors.darkText : AppColors.text,
                      ),
                    ),
                  ],
                ),
                Column(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    Text(
                      'Total (Base + Items)',
                      style: TextStyle(
                        fontSize: 11,
                        color: isDark
                            ? AppColors.darkTextLight
                            : AppColors.textLight,
                      ),
                    ),
                    Text(
                      Formatters.formatCurrency(totalWithItems),
                      style: TextStyle(
                        fontSize: 14,
                        fontWeight: FontWeight.bold,
                        color: isDark
                            ? (totalWithItems >= 0
                                ? AppColors.success.withOpacity(0.85)
                                : AppColors.error.withOpacity(0.85))
                            : (totalWithItems >= 0
                                ? AppColors.success
                                : AppColors.error),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  /// Show commission detail bottom sheet
  void _showCommissionDetail(
      String level, Map<String, dynamic> data, Color color, bool isDark) {
    final purchases = (data['purchases'] ?? 0).toDouble();
    final average = (data['average'] ?? 0).toDouble();
    final target = (data['target'] ?? 0).toDouble();
    final days = data['days'] ?? 0;
    final commission = (data['commission'] ?? 0).toDouble();
    final disciplinary = (data['disciplinary'] ?? 0).toDouble();
    final actual = (data['actual'] ?? 0).toDouble();
    final status = data['status'] ?? 'not_achieved';
    final isAchieved = status == 'achieved';
    final name = data['name'] ?? '';
    final items = data['items'] as List<dynamic>? ?? [];
    final itemSubtotal = (data['item_subtotal'] ?? 0).toDouble();
    final totalWithItems = (data['total_with_items'] ?? 0).toDouble();

    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (context) => DraggableScrollableSheet(
        initialChildSize: 0.85,
        minChildSize: 0.5,
        maxChildSize: 0.95,
        builder: (_, scrollController) => Container(
          decoration: BoxDecoration(
            color: isDark ? AppColors.darkSurface : Colors.white,
            borderRadius: const BorderRadius.vertical(top: Radius.circular(20)),
          ),
          child: Column(
            children: [
              // Handle bar
              Container(
                margin: const EdgeInsets.only(top: 12),
                width: 40,
                height: 4,
                decoration: BoxDecoration(
                  color:
                      isDark ? AppColors.darkDivider : AppColors.lightDivider,
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
              // Header
              Padding(
                padding: const EdgeInsets.all(16),
                child: Row(
                  children: [
                    Container(
                      width: 48,
                      height: 48,
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(12),
                        gradient: LinearGradient(
                          colors: [color.withOpacity(0.8), color],
                          begin: Alignment.topLeft,
                          end: Alignment.bottomRight,
                        ),
                      ),
                      child: Center(
                        child: Text(
                          level,
                          style: const TextStyle(
                            color: Colors.white,
                            fontWeight: FontWeight.bold,
                            fontSize: 20,
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(width: 16),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'My Commission Level $level',
                            style: TextStyle(
                              fontSize: 18,
                              fontWeight: FontWeight.bold,
                              color:
                                  isDark ? AppColors.darkText : AppColors.text,
                            ),
                          ),
                          if (name.isNotEmpty)
                            Text(
                              name,
                              style: TextStyle(
                                fontSize: 14,
                                color: isDark
                                    ? AppColors.darkTextLight
                                    : AppColors.textLight,
                              ),
                            ),
                        ],
                      ),
                    ),
                    Container(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 12, vertical: 6),
                      decoration: BoxDecoration(
                        color: isAchieved
                            ? AppColors.success.withOpacity(0.2)
                            : color.withOpacity(0.2),
                        borderRadius: BorderRadius.circular(16),
                      ),
                      child: Text(
                        isAchieved ? 'ACHIEVED' : 'NOT ACHIEVED',
                        style: TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.bold,
                          color: isAchieved ? AppColors.success : color,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              Divider(
                  color:
                      isDark ? AppColors.darkDivider : AppColors.lightDivider),
              // Content
              Expanded(
                child: ListView(
                  controller: scrollController,
                  padding: const EdgeInsets.all(16),
                  children: [
                    // Summary Card
                    Container(
                      padding: const EdgeInsets.all(16),
                      decoration: BoxDecoration(
                        color: isDark
                            ? AppColors.darkBackground
                            : AppColors.lightBackground,
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: Column(
                        children: [
                          _buildDetailRow('Purchases',
                              Formatters.formatCurrency(purchases), isDark),
                          _buildDetailRow('Average',
                              Formatters.formatCurrency(average), isDark),
                          _buildDetailRow('Target',
                              Formatters.formatCurrency(target), isDark),
                          _buildDetailRow('Days', '$days', isDark),
                          const Divider(height: 24),
                          _buildDetailRow('Commission',
                              Formatters.formatCurrency(commission), isDark,
                              valueColor: AppColors.success),
                          _buildDetailRow('Disciplinary',
                              Formatters.formatCurrency(disciplinary), isDark,
                              valueColor: AppColors.error),
                          _buildDetailRow('Actual',
                              Formatters.formatCurrency(actual), isDark,
                              valueColor: AppColors.success, isBold: true),
                        ],
                      ),
                    ),
                    const SizedBox(height: 20),

                    // Items Section
                    if (items.isNotEmpty) ...[
                      Text(
                        'Item Commissions',
                        style: TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.bold,
                          color: isDark ? AppColors.darkText : AppColors.text,
                        ),
                      ),
                      const SizedBox(height: 12),
                      ...items.map((item) {
                        final itemData = item as Map<String, dynamic>;
                        final itemName =
                            itemData['item_name'] ?? 'Unknown Item';
                        final qtyPurchased =
                            (itemData['qty_purchased'] ?? 0).toDouble();
                        final qtyTarget =
                            (itemData['qty_target'] ?? 0).toDouble();
                        final ratePerUnit =
                            (itemData['rate_per_unit'] ?? 0).toDouble();
                        final itemStatus = itemData['status'] ?? 'not_achieved';
                        final itemCommission =
                            (itemData['commission'] ?? 0).toDouble();
                        final itemAchieved = itemStatus == 'achieved';

                        return Container(
                          margin: const EdgeInsets.only(bottom: 12),
                          padding: const EdgeInsets.all(12),
                          decoration: BoxDecoration(
                            color: isDark
                                ? AppColors.darkBackground
                                : AppColors.lightBackground,
                            borderRadius: BorderRadius.circular(12),
                            border: Border.all(
                              color: itemAchieved
                                  ? AppColors.success.withOpacity(0.3)
                                  : (isDark
                                      ? AppColors.darkDivider
                                      : AppColors.lightDivider),
                            ),
                          ),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Row(
                                mainAxisAlignment:
                                    MainAxisAlignment.spaceBetween,
                                children: [
                                  Expanded(
                                    child: Text(
                                      itemName,
                                      style: TextStyle(
                                        fontSize: 14,
                                        fontWeight: FontWeight.w600,
                                        color: isDark
                                            ? AppColors.darkText
                                            : AppColors.text,
                                      ),
                                    ),
                                  ),
                                  Container(
                                    padding: const EdgeInsets.symmetric(
                                        horizontal: 8, vertical: 2),
                                    decoration: BoxDecoration(
                                      color: itemAchieved
                                          ? AppColors.success.withOpacity(0.2)
                                          : AppColors.error.withOpacity(0.2),
                                      borderRadius: BorderRadius.circular(8),
                                    ),
                                    child: Text(
                                      itemAchieved
                                          ? 'ACHIEVED'
                                          : 'NOT ACHIEVED',
                                      style: TextStyle(
                                        fontSize: 10,
                                        fontWeight: FontWeight.bold,
                                        color: itemAchieved
                                            ? AppColors.success
                                            : AppColors.error,
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                              const SizedBox(height: 8),
                              Row(
                                children: [
                                  Expanded(
                                    child: _buildMiniStat('Qty Purchased',
                                        '${qtyPurchased.toInt()}', isDark),
                                  ),
                                  Expanded(
                                    child: _buildMiniStat('Qty Target',
                                        '${qtyTarget.toInt()}', isDark),
                                  ),
                                  Expanded(
                                    child: _buildMiniStat('Rate/Unit',
                                        '${ratePerUnit.toInt()}', isDark),
                                  ),
                                  Expanded(
                                    child: _buildMiniStat(
                                        'Commission',
                                        Formatters.formatCurrency(
                                            itemCommission),
                                        isDark,
                                        valueColor: itemCommission > 0
                                            ? AppColors.success
                                            : null),
                                  ),
                                ],
                              ),
                            ],
                          ),
                        );
                      }),
                      const SizedBox(height: 12),
                      Container(
                        padding: const EdgeInsets.all(16),
                        decoration: BoxDecoration(
                          color: isDark
                              ? AppColors.darkBackground
                              : AppColors.lightBackground,
                          borderRadius: BorderRadius.circular(12),
                        ),
                        child: Column(
                          children: [
                            _buildDetailRow(
                                'Item Subtotal',
                                Formatters.formatCurrency(itemSubtotal),
                                isDark),
                            const Divider(height: 16),
                            _buildDetailRow(
                                'Total (Base + Items)',
                                Formatters.formatCurrency(totalWithItems),
                                isDark,
                                valueColor: AppColors.success,
                                isBold: true),
                          ],
                        ),
                      ),
                    ] else
                      Container(
                        padding: const EdgeInsets.all(24),
                        decoration: BoxDecoration(
                          color: isDark
                              ? AppColors.darkBackground
                              : AppColors.lightBackground,
                          borderRadius: BorderRadius.circular(12),
                        ),
                        child: Center(
                          child: Text(
                            'No item commissions for this level',
                            style: TextStyle(
                              color: isDark
                                  ? AppColors.darkTextLight
                                  : AppColors.textLight,
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  /// Build detail row for bottom sheet
  Widget _buildDetailRow(String label, String value, bool isDark,
      {Color? valueColor, bool isBold = false}) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Text(
            label,
            style: TextStyle(
              fontSize: 14,
              color: isDark ? AppColors.darkTextLight : AppColors.textLight,
            ),
          ),
          Text(
            value,
            style: TextStyle(
              fontSize: 14,
              fontWeight: isBold ? FontWeight.bold : FontWeight.w600,
              color:
                  valueColor ?? (isDark ? AppColors.darkText : AppColors.text),
            ),
          ),
        ],
      ),
    );
  }

  /// Build mini stat widget for item details
  Widget _buildMiniStat(String label, String value, bool isDark,
      {Color? valueColor}) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          label,
          style: TextStyle(
            fontSize: 10,
            color: isDark ? AppColors.darkTextLight : AppColors.textLight,
          ),
        ),
        Text(
          value,
          style: TextStyle(
            fontSize: 12,
            fontWeight: FontWeight.w600,
            color: valueColor ?? (isDark ? AppColors.darkText : AppColors.text),
          ),
        ),
      ],
    );
  }

  /// Build Quick Stat Card
  Widget _buildQuickStatCard({
    required String title,
    required String value,
    required IconData icon,
    required Color color,
    required bool isDark,
  }) {
    return GlassmorphicCard(
      isDark: isDark,
      padding: const EdgeInsets.all(16),
      child: Row(
        children: [
          Container(
            width: 44,
            height: 44,
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(12),
              gradient: LinearGradient(
                colors: [
                  color.withOpacity(isDark ? 0.3 : 0.2),
                  color.withOpacity(isDark ? 0.2 : 0.1),
                ],
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
              ),
              border: Border.all(
                color: color.withOpacity(isDark ? 0.4 : 0.2),
                width: 1,
              ),
            ),
            child: Icon(icon, color: color, size: 22),
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  value,
                  style: TextStyle(
                    fontSize: 20,
                    fontWeight: FontWeight.bold,
                    color: isDark ? AppColors.darkText : AppColors.text,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  title,
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w500,
                    color:
                        isDark ? AppColors.darkTextLight : AppColors.textLight,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  /// Build Activity Item
  Widget _buildActivityItem(Map<String, dynamic> activity, bool isDark) {
    final type = activity['type'] ?? 'sale';
    final description = activity['description'] ?? '';
    final amount = (activity['amount'] ?? 0).toDouble();
    final timestamp = activity['timestamp'] ?? '';

    final isSale = type == 'sale';
    final color = isSale ? AppColors.success : AppColors.error;
    final icon = isSale ? Icons.shopping_cart : Icons.money_off;

    // Format timestamp
    String formattedTime = '';
    try {
      final dateTime = DateTime.parse(timestamp);
      formattedTime = DateFormat('HH:mm').format(dateTime);
    } catch (e) {
      formattedTime = timestamp;
    }

    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: Row(
        children: [
          Container(
            width: 36,
            height: 36,
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(8),
              color: color.withOpacity(0.15),
            ),
            child: Icon(icon, color: color, size: 18),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  description,
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w500,
                    color: isDark ? AppColors.darkText : AppColors.text,
                  ),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                Text(
                  formattedTime,
                  style: TextStyle(
                    fontSize: 11,
                    color:
                        isDark ? AppColors.darkTextLight : AppColors.textLight,
                  ),
                ),
              ],
            ),
          ),
          Text(
            '${isSale ? '+' : '-'}${Formatters.formatCurrency(amount)}',
            style: TextStyle(
              fontSize: 13,
              fontWeight: FontWeight.bold,
              color: color,
            ),
          ),
        ],
      ),
    );
  }

  /// Build profile avatar with profile picture (Leruma feature) or default icon
  Widget _buildProfileAvatar(dynamic user, double size) {
    final hasCommissionDashboard =
        ApiService.currentClient?.features.hasCommissionDashboard ?? false;
    final profilePicture = user?.profilePicture;

    // Show profile picture only for Leruma (hasCommissionDashboard) and if picture exists
    if (hasCommissionDashboard &&
        profilePicture != null &&
        profilePicture.isNotEmpty) {
      return Container(
        width: size,
        height: size,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          boxShadow: [
            BoxShadow(
              color: AppColors.brandPrimary.withOpacity(0.3),
              blurRadius: 10,
              offset: const Offset(0, 4),
            ),
          ],
        ),
        child: ClipOval(
          child: Image.network(
            profilePicture,
            width: size,
            height: size,
            fit: BoxFit.cover,
            loadingBuilder: (context, child, loadingProgress) {
              if (loadingProgress == null) return child;
              // Skeleton/shimmer placeholder while loading
              return _buildSkeletonAvatar(size);
            },
            errorBuilder: (context, error, stackTrace) {
              // Fallback to default icon on error
              return _buildDefaultAvatar(size);
            },
          ),
        ),
      );
    }

    // Default avatar with icon
    return _buildDefaultAvatar(size);
  }

  /// Build skeleton/shimmer placeholder for loading avatar
  Widget _buildSkeletonAvatar(double size) {
    return _ShimmerBox(
      width: size,
      height: size,
      borderRadius: size / 2,
      child: Icon(
        Icons.person,
        size: size * 0.5,
        color: Colors.grey.withOpacity(0.3),
      ),
    );
  }

  /// Build skeleton placeholders for dashboard loading
  Widget _buildDashboardSkeleton(bool isDark) {
    final hasCommissionDashboard =
        ApiService.currentClient?.features.hasCommissionDashboard ?? false;

    if (hasCommissionDashboard) {
      return _buildLerumaDashboardSkeleton(isDark);
    } else {
      return _buildStandardDashboardSkeleton(isDark);
    }
  }

  /// Build Leruma dashboard skeleton with shimmer effect
  Widget _buildLerumaDashboardSkeleton(bool isDark) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        // Top Stats Row (4 cards)
        Row(
          children: [
            Expanded(child: _buildStatCardSkeleton(isDark)),
            const SizedBox(width: 8),
            Expanded(child: _buildStatCardSkeleton(isDark)),
          ],
        ),
        const SizedBox(height: 8),
        Row(
          children: [
            Expanded(child: _buildStatCardSkeleton(isDark)),
            const SizedBox(width: 8),
            Expanded(child: _buildStatCardSkeleton(isDark)),
          ],
        ),
        const SizedBox(height: 16),

        // Progress Cards Row
        Row(
          children: [
            Expanded(child: _buildProgressCardSkeleton(isDark)),
            const SizedBox(width: 12),
            Expanded(child: _buildProgressCardSkeleton(isDark)),
          ],
        ),
        const SizedBox(height: 20),

        // My Commissions Section Title
        _ShimmerBox(
          width: 140,
          height: 20,
          borderRadius: 4,
        ),
        const SizedBox(height: 12),

        // Commission Level Cards
        _buildCommissionCardSkeleton(isDark),
        const SizedBox(height: 12),
        _buildCommissionCardSkeleton(isDark),
        const SizedBox(height: 12),
        _buildCommissionCardSkeleton(isDark),
      ],
    );
  }

  /// Build standard dashboard skeleton
  Widget _buildStandardDashboardSkeleton(bool isDark) {
    return Column(
      children: [
        Row(
          children: [
            Expanded(child: _buildDashboardCardSkeleton(isDark)),
            const SizedBox(width: 12),
            Expanded(child: _buildDashboardCardSkeleton(isDark)),
          ],
        ),
        const SizedBox(height: 12),
        Row(
          children: [
            Expanded(child: _buildDashboardCardSkeleton(isDark)),
            const SizedBox(width: 12),
            Expanded(child: _buildDashboardCardSkeleton(isDark)),
          ],
        ),
        const SizedBox(height: 12),
        Row(
          children: [
            Expanded(child: _buildDashboardCardSkeleton(isDark)),
            const SizedBox(width: 12),
            Expanded(child: _buildDashboardCardSkeleton(isDark)),
          ],
        ),
      ],
    );
  }

  /// Build stat card skeleton (small cards for top stats)
  Widget _buildStatCardSkeleton(bool isDark) {
    return GlassmorphicCard(
      isDark: isDark,
      padding: const EdgeInsets.all(12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              _ShimmerBox(width: 28, height: 28, borderRadius: 6),
              const SizedBox(width: 8),
              Expanded(
                child: _ShimmerBox(
                    width: double.infinity, height: 12, borderRadius: 4),
              ),
            ],
          ),
          const SizedBox(height: 8),
          _ShimmerBox(width: 80, height: 20, borderRadius: 4),
        ],
      ),
    );
  }

  /// Build progress card skeleton
  Widget _buildProgressCardSkeleton(bool isDark) {
    return GlassmorphicCard(
      isDark: isDark,
      padding: const EdgeInsets.all(12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              _ShimmerBox(width: 32, height: 32, borderRadius: 8),
              _ShimmerBox(width: 50, height: 18, borderRadius: 4),
            ],
          ),
          const SizedBox(height: 8),
          _ShimmerBox(width: 100, height: 14, borderRadius: 4),
          const SizedBox(height: 8),
          _ShimmerBox(width: double.infinity, height: 6, borderRadius: 3),
        ],
      ),
    );
  }

  /// Build commission level card skeleton
  Widget _buildCommissionCardSkeleton(bool isDark) {
    return GlassmorphicCard(
      isDark: isDark,
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Row(
                children: [
                  _ShimmerBox(width: 40, height: 40, borderRadius: 10),
                  const SizedBox(width: 12),
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      _ShimmerBox(width: 70, height: 16, borderRadius: 4),
                      const SizedBox(height: 4),
                      _ShimmerBox(width: 90, height: 12, borderRadius: 4),
                    ],
                  ),
                ],
              ),
              _ShimmerBox(width: 70, height: 24, borderRadius: 12),
            ],
          ),
          const SizedBox(height: 16),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              _ShimmerBox(width: 100, height: 12, borderRadius: 4),
              _ShimmerBox(width: 50, height: 12, borderRadius: 4),
            ],
          ),
          const SizedBox(height: 8),
          _ShimmerBox(width: double.infinity, height: 8, borderRadius: 4),
          const SizedBox(height: 16),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  _ShimmerBox(width: 70, height: 11, borderRadius: 4),
                  const SizedBox(height: 4),
                  _ShimmerBox(width: 80, height: 14, borderRadius: 4),
                ],
              ),
              Column(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  _ShimmerBox(width: 90, height: 11, borderRadius: 4),
                  const SizedBox(height: 4),
                  _ShimmerBox(width: 80, height: 14, borderRadius: 4),
                ],
              ),
            ],
          ),
        ],
      ),
    );
  }

  /// Build dashboard card skeleton (for standard dashboard)
  Widget _buildDashboardCardSkeleton(bool isDark) {
    return GlassmorphicCard(
      isDark: isDark,
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              _ShimmerBox(width: 44, height: 44, borderRadius: 10),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    _ShimmerBox(width: 80, height: 12, borderRadius: 4),
                    const SizedBox(height: 6),
                    _ShimmerBox(width: 100, height: 18, borderRadius: 4),
                  ],
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  /// Build default avatar with person icon
  Widget _buildDefaultAvatar(double size) {
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        gradient: LinearGradient(
          colors: [
            AppColors.brandPrimary.withOpacity(0.8),
            AppColors.brandPrimary,
          ],
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
        ),
        boxShadow: [
          BoxShadow(
            color: AppColors.brandPrimary.withOpacity(0.3),
            blurRadius: 10,
            offset: const Offset(0, 4),
          ),
        ],
      ),
      child: Icon(
        Icons.person,
        size: size * 0.53,
        color: Colors.white,
      ),
    );
  }
}

/// Shimmer box widget for skeleton loading effect
class _ShimmerBox extends StatefulWidget {
  final double width;
  final double height;
  final double borderRadius;
  final Widget? child;

  const _ShimmerBox({
    required this.width,
    required this.height,
    this.borderRadius = 4,
    this.child,
  });

  @override
  State<_ShimmerBox> createState() => _ShimmerBoxState();
}

class _ShimmerBoxState extends State<_ShimmerBox>
    with SingleTickerProviderStateMixin {
  late AnimationController _controller;
  late Animation<double> _animation;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      duration: const Duration(milliseconds: 1500),
      vsync: this,
    )..repeat();

    _animation = Tween<double>(begin: -1.0, end: 2.0).animate(
      CurvedAnimation(parent: _controller, curve: Curves.easeInOutSine),
    );
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: _animation,
      builder: (context, child) {
        return Container(
          width: widget.width,
          height: widget.height,
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(widget.borderRadius),
            gradient: LinearGradient(
              begin: Alignment(-1.0 + _animation.value, 0),
              end: Alignment(_animation.value, 0),
              colors: [
                Colors.grey.withOpacity(0.2),
                Colors.grey.withOpacity(0.4),
                Colors.grey.withOpacity(0.2),
              ],
              stops: const [0.0, 0.5, 1.0],
            ),
          ),
          child: widget.child != null ? Center(child: widget.child) : null,
        );
      },
    );
  }
}
