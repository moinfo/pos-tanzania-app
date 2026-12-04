import 'dart:async';
import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../providers/theme_provider.dart';
import '../providers/permission_provider.dart';
import '../providers/location_provider.dart';
import '../providers/connectivity_provider.dart';
import '../providers/offline_provider.dart';
import '../services/api_service.dart';
import '../models/permission_model.dart';
import '../utils/constants.dart';
import '../utils/formatters.dart';
import '../widgets/glassmorphic_card.dart';
import '../widgets/skeleton_loader.dart';

class TodaySummaryScreen extends StatefulWidget {
  const TodaySummaryScreen({super.key});

  @override
  State<TodaySummaryScreen> createState() => _TodaySummaryScreenState();
}

class _TodaySummaryScreenState extends State<TodaySummaryScreen> {
  final ApiService _apiService = ApiService();
  Map<String, dynamic>? _summaryData;
  bool _isLoading = false;
  String? _errorMessage;
  DateTime _selectedDate = DateTime.now();

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _initializeLocation();
    });
  }

  Future<void> _initializeLocation() async {
    if (!mounted) return;

    final currentClient = ApiService.currentClient;
    final clientId = currentClient?.id ?? 'sada';

    // Initialize location provider for Come & Save and Leruma
    if (clientId == 'come_and_save' || clientId == 'leruma') {
      final locationProvider = context.read<LocationProvider>();
      await locationProvider.initialize(moduleId: 'sales');
    }

    _loadSummary();
  }

  Future<void> _loadSummary() async {
    setState(() {
      _isLoading = true;
      _errorMessage = null;
    });

    final dateStr = Formatters.formatDateForApi(_selectedDate);

    // Get location for Come & Save and Leruma clients
    final currentClient = ApiService.currentClient;
    final clientId = currentClient?.id ?? 'sada';

    int? selectedLocationId;
    if ((clientId == 'come_and_save' || clientId == 'leruma') && mounted) {
      final locationProvider = context.read<LocationProvider>();
      selectedLocationId = locationProvider.selectedLocation?.locationId;
    }

    final cacheKey =
        'today_summary_${dateStr}_loc${selectedLocationId ?? 'all'}';
    final connectivityProvider = context.read<ConnectivityProvider>();
    final offlineProvider = context.read<OfflineProvider>();

    if (!connectivityProvider.isOnline) {
      final hadCache = await _loadFromCache(offlineProvider, cacheKey);
      if (!hadCache && mounted) {
        setState(() {
          _summaryData = null;
          _errorMessage = 'No internet connection. Connect to load summary.';
          _isLoading = false;
        });
      }
      return;
    }

    final result = await _apiService.getCashSubmitTodaySummary(
      date: dateStr,
      locationId: selectedLocationId, // null for SADA, specific location for Come & Save
    );

    if (result.isSuccess && result.data != null) {
      unawaited(offlineProvider.cacheSnapshot(cacheKey, jsonEncode(result.data)));
      setState(() {
        _summaryData = result.data!;
        _errorMessage = null;
        _isLoading = false;
      });
    } else {
      final hadCache = await _loadFromCache(offlineProvider, cacheKey);
      if (!hadCache && mounted) {
        setState(() {
          _summaryData = null;
          _errorMessage = result.message ?? 'Failed to load summary';
          _isLoading = false;
        });
      }
    }
  }

  /// Returns true if a cached snapshot existed and was loaded.
  Future<bool> _loadFromCache(
      OfflineProvider offlineProvider, String cacheKey) async {
    final cachedJson = await offlineProvider.getSnapshot(cacheKey);
    if (cachedJson == null) return false;

    final data = jsonDecode(cachedJson) as Map<String, dynamic>;
    if (mounted) {
      setState(() {
        _summaryData = data;
        _errorMessage = null;
        _isLoading = false;
      });
    }
    return true;
  }

  Future<void> _selectDate() async {
    final date = await showDatePicker(
      context: context,
      initialDate: _selectedDate,
      firstDate: DateTime(2020),
      lastDate: DateTime.now(),
    );
    if (date != null) {
      setState(() => _selectedDate = date);
      _loadSummary();
    }
  }

  @override
  Widget build(BuildContext context) {
    final themeProvider = context.watch<ThemeProvider>();
    final isDark = themeProvider.isDarkMode;
    final locationProvider = context.watch<LocationProvider>();
    final selectedLocation = locationProvider.selectedLocation;
    final locations = locationProvider.allowedLocations;

    return Scaffold(
      appBar: AppBar(
        title: const Text('Today Summary'),
        backgroundColor: isDark ? AppColors.darkSurface : AppColors.primary,
        foregroundColor: Colors.white,
        actions: [
          // Location selector (Come & Save and Leruma)
          if ((ApiService.currentClient?.id == 'come_and_save' || ApiService.currentClient?.id == 'leruma') && locations.isNotEmpty)
            PopupMenuButton<int>(
              icon: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Icon(Icons.location_on, color: Colors.white, size: 20),
                  const SizedBox(width: 4),
                  Text(
                    selectedLocation?.locationName ?? 'Location',
                    style: const TextStyle(color: Colors.white, fontSize: 14),
                  ),
                  const Icon(Icons.arrow_drop_down, color: Colors.white),
                ],
              ),
              color: isDark ? AppColors.darkCard : Colors.white,
              offset: const Offset(0, 50),
              onSelected: (locationId) {
                final location = locations.firstWhere((loc) => loc.locationId == locationId);
                locationProvider.selectLocation(location);
                _loadSummary();
              },
              itemBuilder: (context) {
                return locations.map((location) {
                  return PopupMenuItem<int>(
                    value: location.locationId,
                    child: Row(
                      children: [
                        Icon(
                          Icons.location_on,
                          size: 18,
                          color: selectedLocation?.locationId == location.locationId
                              ? AppColors.primary
                              : (isDark ? Colors.white70 : AppColors.textLight),
                        ),
                        const SizedBox(width: 8),
                        Text(
                          location.locationName,
                          style: TextStyle(
                            color: selectedLocation?.locationId == location.locationId
                                ? AppColors.primary
                                : (isDark ? Colors.white : AppColors.text),
                            fontWeight: selectedLocation?.locationId == location.locationId
                                ? FontWeight.bold
                                : FontWeight.normal,
                          ),
                        ),
                      ],
                    ),
                  );
                }).toList();
              },
            ),
          IconButton(
            icon: const Icon(Icons.calendar_today),
            onPressed: _selectDate,
          ),
        ],
      ),
      body: _isLoading
          ? _buildSkeletonContent(isDark)
          : _errorMessage != null
              ? Center(
                  child: Padding(
                    padding: const EdgeInsets.all(16.0),
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        const Icon(
                          Icons.error_outline,
                          color: AppColors.error,
                          size: 64,
                        ),
                        const SizedBox(height: 16),
                        Text(
                          _errorMessage!,
                          textAlign: TextAlign.center,
                          style: TextStyle(
                            fontSize: 16,
                            color: isDark ? AppColors.darkText : AppColors.text,
                          ),
                        ),
                        const SizedBox(height: 24),
                        ElevatedButton.icon(
                          onPressed: _loadSummary,
                          icon: const Icon(Icons.refresh),
                          label: const Text('Retry'),
                          style: ElevatedButton.styleFrom(
                            backgroundColor: AppColors.primary,
                            foregroundColor: Colors.white,
                          ),
                        ),
                      ],
                    ),
                  ),
                )
              : _summaryData == null
                  ? Center(
                      child: Text(
                        'No data available',
                        style: TextStyle(
                          color: isDark ? AppColors.darkTextLight : AppColors.textLight,
                        ),
                      ),
                    )
                  : Container(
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
                        onRefresh: _loadSummary,
                        child: SingleChildScrollView(
                          physics: const AlwaysScrollableScrollPhysics(),
                          // Extra bottom padding so the last cards clear the
                          // 80px curved bottom nav (Scaffold uses extendBody:
                          // true, so the body draws behind it).
                          padding: const EdgeInsets.fromLTRB(16, 16, 16, 96),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              // Compact date banner — tap anywhere to change day
                              GlassmorphicCard(
                                isDark: isDark,
                                padding: EdgeInsets.zero,
                                child: InkWell(
                                  borderRadius: BorderRadius.circular(16),
                                  onTap: _selectDate,
                                  child: Padding(
                                    padding: const EdgeInsets.symmetric(
                                        horizontal: 16, vertical: 13),
                                    child: Row(
                                      children: [
                                        Container(
                                          width: 40,
                                          height: 40,
                                          decoration: BoxDecoration(
                                            borderRadius:
                                                BorderRadius.circular(11),
                                            color: AppColors.primary
                                                .withOpacity(
                                                    isDark ? 0.25 : 0.1),
                                          ),
                                          child: Icon(
                                            Icons.calendar_today,
                                            size: 20,
                                            color: isDark
                                                ? AppColors.primaryLight
                                                : AppColors.primary,
                                          ),
                                        ),
                                        const SizedBox(width: 12),
                                        Column(
                                          crossAxisAlignment:
                                              CrossAxisAlignment.start,
                                          children: [
                                            Text(
                                              'Summary Date',
                                              style: TextStyle(
                                                color: isDark
                                                    ? AppColors.darkTextLight
                                                    : AppColors.textLight,
                                                fontSize: 11,
                                                fontWeight: FontWeight.w600,
                                                letterSpacing: 0.3,
                                              ),
                                            ),
                                            const SizedBox(height: 2),
                                            Text(
                                              Formatters.formatDate(
                                                  _summaryData!['date']),
                                              style: TextStyle(
                                                color: isDark
                                                    ? AppColors.darkText
                                                    : AppColors.text,
                                                fontSize: 18,
                                                fontWeight: FontWeight.w800,
                                              ),
                                            ),
                                          ],
                                        ),
                                        const Spacer(),
                                        Icon(
                                          Icons.edit_calendar_outlined,
                                          size: 19,
                                          color: isDark
                                              ? AppColors.darkTextLight
                                              : AppColors.textLight,
                                        ),
                                      ],
                                    ),
                                  ),
                                ),
                              ),
                              const SizedBox(height: 12),

                              // Summary table with permission-based rows
                              GlassmorphicCard(
                                isDark: isDark,
                                child: Column(
                                  children: _buildPermissionFilteredRows(context, isDark),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
    );
  }

  List<Widget> _buildPermissionFilteredRows(BuildContext context, bool isDark) {
    final permissionProvider = Provider.of<PermissionProvider>(context);
    final rows = <Widget>[];

    // Check if current client
    final currentClient = ApiService.currentClient;
    final isComeAndSave = currentClient?.id == 'come_and_save';
    final isLeruma = currentClient?.id == 'leruma';

    // Helper to add row with permission check
    void addRowIfPermitted(String permission, Widget row) {
      if (permissionProvider.hasPermission(permission)) {
        rows.add(row);
      }
    }

    // Opening - requires cash_submit_opening (SADA only - Come & Save doesn't use opening)
    if (!isComeAndSave) {
      addRowIfPermitted(
        PermissionIds.cashSubmitOpening,
        _buildSummaryRow('Opening', _summaryData!['opening'], isDark: isDark),
      );
      rows.add(const Divider(height: 1));
    }

    // Turnover - requires cash_submit_turnover
    addRowIfPermitted(
      PermissionIds.cashSubmitTurnover,
      _buildSummaryRow('Turnover A', _summaryData!['turnover']['a'], isDark: isDark),
    );
    addRowIfPermitted(
      PermissionIds.cashSubmitTurnover,
      _buildSummaryRow('Turnover C', _summaryData!['turnover']['c'], isDark: isDark),
    );
    rows.add(const Divider(height: 1));

    // All Sales - requires cash_submit_all_sales
    // Calculate All Sales = Cash + Credit + LIPA NAMBA (all payment types)
    // For Leruma and SADA, exclude LIPA NAMBA from calculation
    final isSada = currentClient?.id == 'sada';
    final allSales = (_summaryData!['cash_sales'] ?? 0) +
                     (_summaryData!['customer_credit'] ?? 0) +
                     ((isLeruma || isSada) ? 0 : (_summaryData!['lipa_namba'] ?? 0));
    addRowIfPermitted(
      PermissionIds.cashSubmitAllSales,
      _buildSummaryRow('All Sales', allSales, highlight: true, isDark: isDark),
    );

    // Cash Sales - requires cash_submit_cash_sales
    addRowIfPermitted(
      PermissionIds.cashSubmitCashSales,
      _buildSummaryRow('Cash Sales', _summaryData!['cash_sales'], isDark: isDark),
    );

    // LIPA NAMBA - requires cash_submit_cash_sales (same permission as cash sales)
    // Hidden for Leruma and SADA clients
    if (!isLeruma && !isSada) {
      addRowIfPermitted(
        PermissionIds.cashSubmitCashSales,
        _buildSummaryRow('LIPA NAMBA', _summaryData!['lipa_namba'] ?? 0, isDark: isDark),
      );
    }

    // Customer Credit - requires cash_submit_customer_credit
    addRowIfPermitted(
      PermissionIds.cashSubmitCustomerCredit,
      _buildSummaryRow('Customer Credit', _summaryData!['customer_credit'], isDark: isDark),
    );

    // Sales Return - requires cash_submit_sales_return
    addRowIfPermitted(
      PermissionIds.cashSubmitSalesReturn,
      _buildSummaryRow('Sales Return', _summaryData!['sales_return'], isNegative: true, isDark: isDark),
    );
    rows.add(const Divider(height: 1));

    // Customer Debit - requires cash_submit_debit_customer
    addRowIfPermitted(
      PermissionIds.cashSubmitDebitCustomer,
      _buildSummaryRow('Customer Debit', _summaryData!['customer_debit'], isDark: isDark),
    );

    // Debit Customer Cost / Profit -- same grant as Customer Debit above
    // (web shows all three under the one cash_submit_debit_customer grant).
    // Cost-first split of today's debt collections; their sum is always
    // Customer Debit itself.
    addRowIfPermitted(
      PermissionIds.cashSubmitDebitCustomer,
      _buildSummaryRow('Debit Customer Cost', _summaryData!['customer_debit_cost'], isDark: isDark),
    );
    addRowIfPermitted(
      PermissionIds.cashSubmitDebitCustomer,
      _buildSummaryRow('Debit Customer Profit', _summaryData!['customer_debit_profit'], isDark: isDark),
    );

    // Supplier Debit Cash - requires cash_submit_debit_supplier_cash
    addRowIfPermitted(
      PermissionIds.cashSubmitDebitSupplierCash,
      _buildSummaryRow('Supplier Debit Cash', _summaryData!['supplier_debit_cash'], isDark: isDark),
    );

    // Supplier Debit Bank - requires cash_submit_debit_supplier_bank
    // Hidden for Leruma
    if (!isLeruma) {
      addRowIfPermitted(
        PermissionIds.cashSubmitDebitSupplierBank,
        _buildSummaryRow('Supplier Debit Bank', _summaryData!['supplier_debit_bank'], isDark: isDark),
      );
    }
    rows.add(const Divider(height: 1));

    // Sales Discount - requires cash_submit_sales_discount
    addRowIfPermitted(
      PermissionIds.cashSubmitSalesDiscount,
      _buildSummaryRow('Sales Discount', _summaryData!['sales_discount'], isDark: isDark),
    );

    // Supplier Credit - requires cash_submit_supplier_credit
    // Hidden for Leruma
    if (!isLeruma) {
      addRowIfPermitted(
        PermissionIds.cashSubmitSupplierCredit,
        _buildSummaryRow('Supplier Credit', _summaryData!['supplier_credit'], isDark: isDark),
      );
    }

    // Supplier Cash - requires cash_submit_supplier_cash
    addRowIfPermitted(
      PermissionIds.cashSubmitSupplierCash,
      _buildSummaryRow('Supplier Cash', _summaryData!['supplier_cash'], isDark: isDark),
    );

    // Receiving Return - requires cash_submit_receiving_return
    // Hidden for Leruma
    if (!isLeruma) {
      addRowIfPermitted(
        PermissionIds.cashSubmitReceivingReturn,
        _buildSummaryRow('Receiving Return', _summaryData!['receiving_return'], isDark: isDark),
      );
    }
    rows.add(const Divider(height: 1));

    // Expenses - requires cash_submit_expenses
    // Hidden for Leruma
    if (!isLeruma) {
      addRowIfPermitted(
        PermissionIds.cashSubmitExpenses,
        _buildSummaryRow('Expenses', _summaryData!['expenses'], isNegative: true, isDark: isDark),
      );
    }

    // Transportation Cost - requires cash_submit_transport_cost
    addRowIfPermitted(
      PermissionIds.cashSubmitTransportCost,
      _buildSummaryRow('Transportation Cost', _summaryData!['transportation_cost'], isDark: isDark),
    );
    rows.add(const Divider(height: 1));

    // Banking Amount - requires cash_submit_banking_amount
    addRowIfPermitted(
      PermissionIds.cashSubmitBankingAmount,
      _buildSummaryRow('Banking Amount', _summaryData!['banking_amount'], highlight: true, isDark: isDark),
    );

    // Direct Deposit / Withdraw. Both are in the Cash Amount formula, so
    // showing them is what makes the total below add up on screen. Each is
    // gated on the same per-type grant its Cash Movements screen uses, and
    // hidden entirely when zero so tenants that never use them see no change.
    if (_asNum(_summaryData!['direct_deposit']) != 0) {
      addRowIfPermitted(
        PermissionIds.cashMovementView('deposit'),
        _buildSummaryRow('Direct Deposit', _summaryData!['direct_deposit'], isDark: isDark),
      );
    }
    if (_asNum(_summaryData!['direct_withdraw']) != 0) {
      addRowIfPermitted(
        PermissionIds.cashMovementView('withdraw'),
        _buildSummaryRow('Direct Withdraw', _summaryData!['direct_withdraw'],
            isNegative: true, isDark: isDark),
      );
    }

    // Production cash outflows. The server only fills these for a tenant on
    // the production module, and cement is absent on purpose -- it is bought
    // through a receiving and already counted as stock.
    final productionRows = <List<dynamic>>[
      ['Production Sand', _summaryData!['production_sand']],
      ['Production WAFYATUAJI', _summaryData!['production_wafyatuaji']],
      ['Production WAPANGAJI', _summaryData!['production_wapangaji']],
      ['Production WATER & ELECTRICITY', _summaryData!['production_water_electricity']],
    ];
    final hasProductionCosts =
        productionRows.any((r) => _asNum(r[1]) != 0);

    if (hasProductionCosts &&
        permissionProvider.hasPermission(PermissionIds.production)) {
      rows.add(const Divider(height: 1));
      for (final row in productionRows) {
        rows.add(_buildSummaryRow(row[0] as String, row[1],
            isNegative: true, isDark: isDark));
      }
    }

    // Cash Amount - requires cash_submit_cash_amount
    addRowIfPermitted(
      PermissionIds.cashSubmitCashAmount,
      _buildSummaryRow('Cash Amount', _summaryData!['cash_amount'], highlight: true, isDark: isDark),
    );

    // Cash Submitted - requires cash_submit_cash_submitted
    // Hidden for Leruma
    if (!isLeruma) {
      addRowIfPermitted(
        PermissionIds.cashSubmitCashSubmitted,
        _buildSummaryRow('Cash Submitted', _summaryData!['cash_submitted'], highlight: true, isDark: isDark),
      );
    }

    // Profit Submitted - requires cash_submit_profit_submitted
    addRowIfPermitted(
      PermissionIds.cashSubmitProfitSubmitted,
      _buildSummaryRow('Profit Submitted', _summaryData!['profit_submitted'], isDark: isDark),
    );
    rows.add(const Divider(height: 1));

    // Cash Profit / Credit Profit -- same grant as Profit below (web groups
    // these two columns with the Profit totals under cash_submit_profit).
    // Either can go negative (an item sold below cost); red flags that the
    // same way Gain/Loss does below, mirroring web's red loss-items cell.
    addRowIfPermitted(
      PermissionIds.cashSubmitProfit,
      _buildSummaryRow(
        'Cash Profit',
        _summaryData!['cash_profit'],
        color: _asNum(_summaryData!['cash_profit']) < 0 ? AppColors.error : null,
        isDark: isDark,
      ),
    );
    addRowIfPermitted(
      PermissionIds.cashSubmitProfit,
      _buildSummaryRow(
        'Credit Profit',
        _summaryData!['credit_profit'],
        color: _asNum(_summaryData!['credit_profit']) < 0 ? AppColors.error : null,
        isDark: isDark,
      ),
    );

    // Profit - requires cash_submit_profit
    addRowIfPermitted(
      PermissionIds.cashSubmitProfit,
      _buildSummaryRow('Profit', _summaryData!['profit'], highlight: true, color: AppColors.success, isDark: isDark),
    );

    // Amount Due - requires cash_submit_amount_due (not in constants yet, using view permission)
    // Hidden for Leruma
    if (!isLeruma) {
      addRowIfPermitted(
        PermissionIds.cashSubmitAmountDue,
        _buildSummaryRow('Amount Due', _summaryData!['amount_due'], highlight: true, isDark: isDark),
      );
    }

    // Amount Tendered - requires cash_submit_amount_tendered (not in constants yet, using view permission)
    // Hidden for Leruma
    if (!isLeruma) {
      addRowIfPermitted(
        PermissionIds.cashSubmitAmountTendered,
        _buildSummaryRow('Amount Tendered', _summaryData!['amount_tendered'], highlight: true, isDark: isDark),
      );
    }

    // Gain/Loss - requires cash_submit_gain_loss
    addRowIfPermitted(
      PermissionIds.cashSubmitGainLoss,
      _buildSummaryRow(
        'Gain/Loss',
        _summaryData!['gain_loss'],
        highlight: true,
        color: (_summaryData!['gain_loss'] as num) >= 0 ? AppColors.success : AppColors.error,
        isDark: isDark,
      ),
    );

    // Leruma-specific fields
    if (isLeruma) {
      rows.add(const Divider(height: 1));

      // Chip Deposited - commented out for now
      // addRowIfPermitted(
      //   PermissionIds.cashSubmitChipDeposited,
      //   _buildSummaryRow('Chip Deposited', _summaryData!['chip_deposited'], isDark: isDark),
      // );

      // Chip Used - commented out for now
      // addRowIfPermitted(
      //   PermissionIds.cashSubmitChipUsed,
      //   _buildSummaryRow('Chip Used', _summaryData!['chip_used'], isNegative: true, isDark: isDark),
      // );

      // Manual Editing - commented out for now
      // addRowIfPermitted(
      //   PermissionIds.cashSubmitManualEditing,
      //   _buildSummaryRow('Manual Editing', _summaryData!['manual_editing'], isDark: isDark),
      // );

      // Manual Editing Workout - commented out for now
      // addRowIfPermitted(
      //   PermissionIds.cashSubmitManualEditingWorkout,
      //   _buildSummaryRow('Manual Editing Workout', _summaryData!['manual_editing_workout'], isDark: isDark),
      // );

      // Difference Manual Editing
      addRowIfPermitted(
        PermissionIds.cashSubmitDifferenceManualEditing,
        _buildSummaryRow(
          'Diff Manual Editing',
          _summaryData!['difference_manual_editing'],
          highlight: true,
          color: (_summaryData!['difference_manual_editing'] as num) >= 0 ? AppColors.success : AppColors.error,
          isDark: isDark,
        ),
      );

      // Change Due
      addRowIfPermitted(
        PermissionIds.cashSubmitChangeDue,
        _buildSummaryRow('Change Due', _summaryData!['change_due'], isDark: isDark),
      );

      // Bank Difference
      addRowIfPermitted(
        PermissionIds.cashSubmitDifference,
        _buildSummaryRow(
          'Bank Difference',
          _summaryData!['bank_difference'],
          highlight: true,
          color: (_summaryData!['bank_difference'] as num) >= 0 ? AppColors.success : AppColors.error,
          isDark: isDark,
        ),
      );
    }

    return rows;
  }

  /// Summary values arrive as num or null depending on the field.
  double _asNum(dynamic value) {
    if (value is num) return value.toDouble();
    return double.tryParse(value?.toString() ?? '') ?? 0;
  }

  Widget _buildSummaryRow(String label, dynamic value, {bool highlight = false, bool isNegative = false, Color? color, required bool isDark}) {
    final numValue = value is num ? value.toDouble() : 0.0;
    final displayValue = isNegative && numValue != 0 ? -numValue.abs() : numValue;

    if (highlight) {
      // Section-total rows: flat accent tint + left rail, value in accent.
      final accent =
          color ?? (isDark ? AppColors.primaryLight : AppColors.primary);
      return Container(
        margin: const EdgeInsets.symmetric(vertical: 4, horizontal: 8),
        decoration: BoxDecoration(
          color: accent.withOpacity(isDark ? 0.14 : 0.07),
          borderRadius: BorderRadius.circular(10),
        ),
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
        child: Row(
          children: [
            Container(
              width: 3.5,
              height: 18,
              decoration: BoxDecoration(
                color: accent,
                borderRadius: BorderRadius.circular(2),
              ),
            ),
            const SizedBox(width: 11),
            Expanded(
              child: Text(
                label,
                style: TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.w700,
                  color: isDark ? AppColors.darkText : AppColors.text,
                ),
              ),
            ),
            Text(
              Formatters.formatCurrency(displayValue),
              style: TextStyle(
                fontSize: 16,
                fontWeight: FontWeight.w800,
                color: accent,
              ),
            ),
          ],
        ),
      );
    }

    // Detail rows: muted label, strong value — statement style.
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 10),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Expanded(
            child: Text(
              label,
              style: TextStyle(
                fontSize: 13.5,
                fontWeight: FontWeight.w500,
                color: isDark ? AppColors.darkTextLight : AppColors.textLight,
              ),
            ),
          ),
          Text(
            Formatters.formatCurrency(displayValue),
            style: TextStyle(
              fontSize: 14,
              fontWeight: FontWeight.w700,
              color: color ??
                  (isNegative
                      ? AppColors.error
                      : (isDark ? AppColors.darkText : AppColors.text)),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildSkeletonContent(bool isDark) {
    return SingleChildScrollView(
      padding: const EdgeInsets.all(16),
      child: Column(
        children: [
          // Summary card skeleton
          GlassmorphicCard(
            isDark: isDark,
            child: Padding(
              padding: const EdgeInsets.all(20),
              child: Column(
                children: [
                  SkeletonLoader(width: 100, height: 14, isDark: isDark),
                  const SizedBox(height: 8),
                  SkeletonLoader(width: 150, height: 32, isDark: isDark),
                ],
              ),
            ),
          ),
          const SizedBox(height: 16),
          // Detail rows skeleton
          GlassmorphicCard(
            isDark: isDark,
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                children: List.generate(8, (index) => Padding(
                  padding: const EdgeInsets.symmetric(vertical: 8),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      SkeletonLoader(width: 100, height: 14, isDark: isDark),
                      SkeletonLoader(width: 80, height: 14, isDark: isDark),
                    ],
                  ),
                )),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
