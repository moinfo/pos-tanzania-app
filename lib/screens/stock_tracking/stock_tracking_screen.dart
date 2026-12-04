import 'dart:async';
import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:intl/intl.dart';
import '../../models/stock_tracking.dart';
import '../../models/stock_location.dart';
import '../../providers/theme_provider.dart';
import '../../providers/connectivity_provider.dart';
import '../../providers/offline_provider.dart';
import '../../services/api_service.dart';
import '../../services/database_service.dart';
import '../../utils/constants.dart';
import '../../widgets/glassmorphic_card.dart';
import '../../widgets/skeleton_loader.dart';
import 'item_tracking_screen.dart';

Map<String, dynamic> _stockTrackingItemToJson(StockTrackingItem i) => {
      'item_id': i.itemId,
      'name': i.name,
      'is_verified': i.isVerified,
      'opening': i.opening,
      'purchased': i.purchased,
      'total': i.total,
      'sold': i.sold,
      'closing': i.closing,
      'actual': i.actual,
      'is_balanced': i.isBalanced,
      'unit_price': i.unitPrice,
      'cost_price': i.costPrice,
      'stock_value': i.stockValue,
      'sales': i.sales,
      'discount': i.discount,
      'net_sales': i.netSales,
    };

Map<String, dynamic> _stockTrackingTotalsToJson(StockTrackingTotals t) => {
      'stock_value': t.stockValue,
      'total_sales': t.totalSales,
      'total_discount': t.totalDiscount,
      'total_net_sales': t.totalNetSales,
    };

Map<String, dynamic> _cashFlowSummaryToJson(CashFlowSummary c) => {
      'net_sales': c.netSales,
      'customer_credit': c.customerCredit,
      'cash_sales': c.cashSales,
      'customer_payments': c.customerPayments,
      'total_cash': c.totalCash,
      'expenses': c.expenses,
      'cash_after_expenses': c.cashAfterExpenses,
      'bank_deposits': c.bankDeposits,
      'net_cash': c.netCash,
    };

Map<String, dynamic> _customerCreditEntryToJson(CustomerCreditEntry e) => {
      'sale_id': e.saleId,
      'customer_name': e.customerName,
      'items': e.items,
      'amount': e.amount,
    };

Map<String, dynamic> _customerPaymentEntryToJson(CustomerPaymentEntry e) => {
      'customer_name': e.customerName,
      'amount': e.amount,
    };

Map<String, dynamic> _supplierBankPaymentEntryToJson(
        SupplierBankPaymentEntry e) =>
    {
      'supplier_name': e.supplierName,
      'amount': e.amount,
    };

Map<String, dynamic> _stockTrackingReportToJson(StockTrackingReport r) => {
      'date': r.date,
      'stock_location_id': r.stockLocationId,
      'items': r.items.map(_stockTrackingItemToJson).toList(),
      'totals': _stockTrackingTotalsToJson(r.totals),
      'cash_flow': _cashFlowSummaryToJson(r.cashFlow),
      'customer_credits': {
        'total': r.customerCreditsTotal,
        'list': r.customerCreditsList.map(_customerCreditEntryToJson).toList(),
      },
      'customer_payments': {
        'total': r.customerPaymentsTotal,
        'list':
            r.customerPaymentsList.map(_customerPaymentEntryToJson).toList(),
      },
      'supplier_bank_payments': {
        'total': r.supplierBankPaymentsTotal,
        'list': r.supplierBankPaymentsList
            .map(_supplierBankPaymentEntryToJson)
            .toList(),
      },
    };

class StockTrackingScreen extends StatefulWidget {
  const StockTrackingScreen({super.key});

  @override
  State<StockTrackingScreen> createState() => _StockTrackingScreenState();
}

class _StockTrackingScreenState extends State<StockTrackingScreen> {
  final ApiService _apiService = ApiService();
  final _currencyFormat = NumberFormat('#,##0.00', 'en_US');

  StockTrackingReport? _report;
  List<StockLocation> _locations = [];
  StockLocation? _selectedLocation;
  DateTime _selectedDate = DateTime.now();
  bool _isLoading = false;
  String? _errorMessage;

  @override
  void initState() {
    super.initState();
    _loadLocations();
  }

  Future<void> _loadLocations() async {
    final connectivityProvider = context.read<ConnectivityProvider>();

    if (!connectivityProvider.isOnline) {
      final hadCache = await _loadLocationsFromCache();
      if (!hadCache && mounted) {
        setState(() {
          _errorMessage = 'No internet connection. Connect to load locations.';
        });
      }
      return;
    }

    final response = await _apiService.getStockTrackingLocations();

    if (response.isSuccess && response.data != null) {
      setState(() {
        _locations = response.data!;
        if (_locations.isNotEmpty) {
          _selectedLocation = _locations.first;
          _loadReport();
        }
      });
    } else {
      final hadCache = await _loadLocationsFromCache();
      if (!hadCache && mounted) {
        setState(() {
          _errorMessage = response.message ?? 'Failed to load locations';
        });
      }
    }
  }

  /// Falls back to the tenant-wide stock_locations table OfflineProvider
  /// keeps synced for other screens (e.g. LocationProvider) rather than a
  /// bespoke cache of its own -- same list, different endpoint. Returns
  /// true if that cache had anything to show.
  Future<bool> _loadLocationsFromCache() async {
    try {
      final rows = await DatabaseService.instance.getStockLocations();
      if (rows.isEmpty) return false;

      final locations = rows.map((row) => StockLocation.fromJson(row)).toList();
      if (mounted) {
        setState(() {
          _locations = locations;
          if (_locations.isNotEmpty) {
            _selectedLocation = _locations.first;
            _loadReport();
          }
        });
      }
      return true;
    } catch (e) {
      return false;
    }
  }

  Future<void> _loadReport() async {
    if (_selectedLocation == null) {
      return;
    }

    setState(() {
      _isLoading = true;
      _errorMessage = null;
    });

    final dateStr = DateFormat('yyyy-MM-dd').format(_selectedDate);
    final cacheKey = 'stock_tracking_${dateStr}_loc${_selectedLocation!.locationId}';
    final connectivityProvider = context.read<ConnectivityProvider>();
    final offlineProvider = context.read<OfflineProvider>();

    if (!connectivityProvider.isOnline) {
      final hadCache = await _loadReportFromCache(offlineProvider, cacheKey);
      if (!hadCache && mounted) {
        setState(() {
          _errorMessage = 'No internet connection. Connect to load stock tracking.';
          _isLoading = false;
        });
      }
      return;
    }

    final response = await _apiService.getStockTracking(
      date: dateStr,
      stockLocationId: _selectedLocation!.locationId,
    );

    if (response.isSuccess && response.data != null) {
      unawaited(offlineProvider.cacheSnapshot(
          cacheKey, jsonEncode(_stockTrackingReportToJson(response.data!))));
      setState(() {
        _report = response.data;
        _isLoading = false;
      });
    } else {
      final hadCache = await _loadReportFromCache(offlineProvider, cacheKey);
      if (!hadCache && mounted) {
        setState(() {
          _errorMessage = response.message ?? 'Failed to load stock tracking';
          _isLoading = false;
        });
      }
    }
  }

  /// Returns true if a cached report snapshot existed and was loaded.
  Future<bool> _loadReportFromCache(
      OfflineProvider offlineProvider, String cacheKey) async {
    final cachedJson = await offlineProvider.getSnapshot(cacheKey);
    if (cachedJson == null) return false;

    final report = StockTrackingReport.fromJson(
        jsonDecode(cachedJson) as Map<String, dynamic>);
    if (mounted) {
      setState(() {
        _report = report;
        _isLoading = false;
      });
    }
    return true;
  }

  Future<void> _selectDate() async {
    final DateTime? picked = await showDatePicker(
      context: context,
      initialDate: _selectedDate,
      firstDate: DateTime(2020),
      lastDate: DateTime.now(),
      builder: (context, child) {
        return Theme(
          data: Theme.of(context).copyWith(
            colorScheme: ColorScheme.light(
              primary: AppColors.primary,
              onPrimary: Colors.white,
              surface: Colors.white,
              onSurface: Colors.black,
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
      _loadReport();
    }
  }

  void _navigateToItemTracking() {
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (context) => const ItemTrackingScreen(),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final isDark = context.watch<ThemeProvider>().isDarkMode;

    return Scaffold(
      backgroundColor: Colors.transparent,
      body: Container(
        decoration: BoxDecoration(
          gradient: LinearGradient(
            colors: isDark
                ? [AppColors.darkBackground, AppColors.darkSurface]
                : [AppColors.lightBackground, Colors.white],
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
          ),
        ),
        child: SafeArea(
          child: Column(
            children: [
              _buildHeader(isDark),
              _buildFilters(isDark),
              Expanded(
                child: _isLoading
                    ? _buildSkeletonList(isDark)
                    : _errorMessage != null
                        ? _buildError(isDark)
                        : _report == null
                            ? _buildEmpty(isDark)
                            : _buildContent(isDark),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildHeader(bool isDark) {
    return Padding(
      padding: const EdgeInsets.all(16.0),
      child: Row(
        children: [
          IconButton(
            icon: Icon(
              Icons.arrow_back,
              color: isDark ? AppColors.darkText : AppColors.text,
            ),
            onPressed: () => Navigator.pop(context),
          ),
          Expanded(
            child: Text(
              'Stock Tracking',
              style: TextStyle(
                fontSize: 20,
                fontWeight: FontWeight.bold,
                color: isDark ? AppColors.darkText : AppColors.text,
              ),
            ),
          ),
          TextButton.icon(
            onPressed: _navigateToItemTracking,
            icon: Icon(Icons.search, color: AppColors.primary),
            label: Text(
              'Item Tracking',
              style: TextStyle(color: AppColors.primary),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildFilters(bool isDark) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16.0),
      child: Row(
        children: [
          // Date Picker
          Expanded(
            child: GestureDetector(
              onTap: _selectDate,
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                decoration: BoxDecoration(
                  color: isDark
                      ? Colors.white.withOpacity(0.1)
                      : Colors.black.withOpacity(0.05),
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(
                    color: isDark
                        ? Colors.white.withOpacity(0.2)
                        : Colors.black.withOpacity(0.1),
                  ),
                ),
                child: Row(
                  children: [
                    Icon(
                      Icons.calendar_today,
                      size: 18,
                      color: isDark ? AppColors.darkTextLight : AppColors.textLight,
                    ),
                    const SizedBox(width: 8),
                    Text(
                      DateFormat('MMM dd, yyyy').format(_selectedDate),
                      style: TextStyle(
                        color: isDark ? AppColors.darkText : AppColors.text,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
          const SizedBox(width: 12),
          // Location Dropdown
          Expanded(
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 12),
              decoration: BoxDecoration(
                color: isDark
                    ? Colors.white.withOpacity(0.1)
                    : Colors.black.withOpacity(0.05),
                borderRadius: BorderRadius.circular(8),
                border: Border.all(
                  color: isDark
                      ? Colors.white.withOpacity(0.2)
                      : Colors.black.withOpacity(0.1),
                ),
              ),
              child: DropdownButtonHideUnderline(
                child: DropdownButton<StockLocation>(
                  value: _selectedLocation,
                  isExpanded: true,
                  dropdownColor: isDark ? AppColors.darkSurface : Colors.white,
                  icon: Icon(
                    Icons.arrow_drop_down,
                    color: isDark ? AppColors.darkText : AppColors.text,
                  ),
                  items: _locations.map((location) {
                    return DropdownMenuItem<StockLocation>(
                      value: location,
                      child: Text(
                        location.locationName,
                        style: TextStyle(
                          color: isDark ? AppColors.darkText : AppColors.text,
                          fontSize: 14,
                        ),
                        overflow: TextOverflow.ellipsis,
                      ),
                    );
                  }).toList(),
                  onChanged: (value) {
                    setState(() {
                      _selectedLocation = value;
                    });
                    _loadReport();
                  },
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildError(bool isDark) {
    return Center(
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Icon(
            Icons.error_outline,
            size: 48,
            color: Colors.red.withOpacity(0.7),
          ),
          const SizedBox(height: 16),
          Text(
            _errorMessage!,
            style: TextStyle(
              color: isDark ? AppColors.darkTextLight : AppColors.textLight,
            ),
            textAlign: TextAlign.center,
          ),
          const SizedBox(height: 16),
          ElevatedButton(
            onPressed: _loadReport,
            style: ElevatedButton.styleFrom(
              backgroundColor: AppColors.primary,
            ),
            child: const Text('Retry'),
          ),
        ],
      ),
    );
  }

  Widget _buildEmpty(bool isDark) {
    return Center(
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Icon(
            Icons.inventory_2_outlined,
            size: 48,
            color: isDark ? AppColors.darkTextLight : AppColors.textLight,
          ),
          const SizedBox(height: 16),
          Text(
            'Select a location to view stock tracking',
            style: TextStyle(
              color: isDark ? AppColors.darkTextLight : AppColors.textLight,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildContent(bool isDark) {
    return RefreshIndicator(
      onRefresh: _loadReport,
      child: SingleChildScrollView(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.all(16.0),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // Summary Cards
            _buildSummaryCards(isDark),
            const SizedBox(height: 16),

            // Items Table
            _buildItemsSection(isDark),
            const SizedBox(height: 16),

            // Cash Flow Section
            _buildCashFlowSection(isDark),
            const SizedBox(height: 16),

            // Customer Credits Section
            if (_report!.customerCreditsList.isNotEmpty) ...[
              _buildCustomerCreditsSection(isDark),
              const SizedBox(height: 16),
            ],

            // Customer Payments Section
            if (_report!.customerPaymentsList.isNotEmpty) ...[
              _buildCustomerPaymentsSection(isDark),
              const SizedBox(height: 16),
            ],

            // Supplier Bank Payments Section
            if (_report!.supplierBankPaymentsList.isNotEmpty) ...[
              _buildSupplierPaymentsSection(isDark),
              const SizedBox(height: 16),
            ],
          ],
        ),
      ),
    );
  }

  Widget _buildSummaryCards(bool isDark) {
    return Row(
      children: [
        Expanded(
          child: _buildSummaryCard(
            isDark: isDark,
            title: 'Net Sales',
            value: _report!.totals.totalNetSales,
            icon: Icons.point_of_sale,
            color: Colors.green,
          ),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: _buildSummaryCard(
            isDark: isDark,
            title: 'Stock Value',
            value: _report!.totals.stockValue,
            icon: Icons.inventory,
            color: Colors.blue,
          ),
        ),
      ],
    );
  }

  Widget _buildSummaryCard({
    required bool isDark,
    required String title,
    required double value,
    required IconData icon,
    required Color color,
  }) {
    return GlassmorphicCard(
      isDark: isDark,
      child: Padding(
        padding: const EdgeInsets.all(16.0),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Container(
                  padding: const EdgeInsets.all(8),
                  decoration: BoxDecoration(
                    color: color.withOpacity(0.1),
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: Icon(icon, color: color, size: 20),
                ),
                const SizedBox(width: 8),
                Text(
                  title,
                  style: TextStyle(
                    fontSize: 12,
                    color: isDark ? AppColors.darkTextLight : AppColors.textLight,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            Text(
              _currencyFormat.format(value),
              style: TextStyle(
                fontSize: 18,
                fontWeight: FontWeight.bold,
                color: isDark ? AppColors.darkText : AppColors.text,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildItemsSection(bool isDark) {
    return GlassmorphicCard(
      isDark: isDark,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.all(16.0),
            child: Row(
              children: [
                Icon(Icons.list_alt, color: AppColors.primary, size: 20),
                const SizedBox(width: 8),
                Text(
                  'Stock Items (${_report!.items.length})',
                  style: TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.bold,
                    color: isDark ? AppColors.darkText : AppColors.text,
                  ),
                ),
              ],
            ),
          ),
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: DataTable(
              columnSpacing: 16,
              horizontalMargin: 16,
              headingRowHeight: 40,
              dataRowMinHeight: 36,
              dataRowMaxHeight: 48,
              headingTextStyle: TextStyle(
                fontWeight: FontWeight.bold,
                fontSize: 12,
                color: isDark ? AppColors.darkText : AppColors.text,
              ),
              dataTextStyle: TextStyle(
                fontSize: 12,
                color: isDark ? AppColors.darkText : AppColors.text,
              ),
              columns: const [
                DataColumn(label: Text('#')),
                DataColumn(label: Text('Item')),
                DataColumn(label: Text('Opening'), numeric: true),
                DataColumn(label: Text('In'), numeric: true),
                DataColumn(label: Text('Total'), numeric: true),
                DataColumn(label: Text('Sold'), numeric: true),
                DataColumn(label: Text('Closing'), numeric: true),
                DataColumn(label: Text('Actual'), numeric: true),
                DataColumn(label: Text('Price'), numeric: true),
                DataColumn(label: Text('Net Sales'), numeric: true),
              ],
              rows: _report!.items.asMap().entries.map((entry) {
                final index = entry.key;
                final item = entry.value;
                return DataRow(
                  cells: [
                    DataCell(Text('${index + 1}')),
                    DataCell(
                      SizedBox(
                        width: 120,
                        child: Row(
                          children: [
                            Expanded(
                              child: Text(
                                item.name,
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                            if (item.isVerified) ...[
                              const SizedBox(width: 3),
                              const Icon(Icons.verified, size: 12, color: AppColors.success),
                            ],
                          ],
                        ),
                      ),
                    ),
                    DataCell(Text(_formatNumber(item.opening))),
                    DataCell(Text(_formatNumber(item.purchased))),
                    DataCell(Text(_formatNumber(item.total))),
                    DataCell(Text(_formatNumber(item.sold))),
                    DataCell(Text(_formatNumber(item.closing))),
                    DataCell(Text(
                      _formatNumber(item.actual),
                      style: TextStyle(
                        color: item.isBalanced ? Colors.green : Colors.red,
                        fontWeight: FontWeight.bold,
                      ),
                    )),
                    DataCell(Text(_currencyFormat.format(item.unitPrice))),
                    DataCell(Text(_currencyFormat.format(item.netSales))),
                  ],
                );
              }).toList(),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildCashFlowSection(bool isDark) {
    final cashFlow = _report!.cashFlow;
    return GlassmorphicCard(
      isDark: isDark,
      child: Padding(
        padding: const EdgeInsets.all(16.0),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(Icons.account_balance_wallet, color: AppColors.primary, size: 20),
                const SizedBox(width: 8),
                Text(
                  'Cash Flow',
                  style: TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.bold,
                    color: isDark ? AppColors.darkText : AppColors.text,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 16),
            _buildCashFlowRow('Net Sales', cashFlow.netSales, isDark),
            _buildCashFlowRow('Customer Credit', -cashFlow.customerCredit, isDark, isNegative: true),
            _buildCashFlowRow('Cash Sales', cashFlow.cashSales, isDark, isBold: true),
            const Divider(),
            _buildCashFlowRow('Customer Payments', cashFlow.customerPayments, isDark),
            _buildCashFlowRow('Total Cash', cashFlow.totalCash, isDark, isBold: true),
            const Divider(),
            _buildCashFlowRow('Expenses', -cashFlow.expenses, isDark, isNegative: true),
            _buildCashFlowRow('Cash After Expenses', cashFlow.cashAfterExpenses, isDark, isBold: true),
            const Divider(),
            _buildCashFlowRow('Bank Deposits', -cashFlow.bankDeposits, isDark, isNegative: true),
            _buildCashFlowRow('Net Cash', cashFlow.netCash, isDark, isBold: true, isHighlighted: true),
          ],
        ),
      ),
    );
  }

  Widget _buildCashFlowRow(String label, double value, bool isDark, {bool isBold = false, bool isNegative = false, bool isHighlighted = false}) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Text(
            label,
            style: TextStyle(
              fontWeight: isBold ? FontWeight.bold : FontWeight.normal,
              color: isDark ? AppColors.darkText : AppColors.text,
            ),
          ),
          Text(
            _currencyFormat.format(value.abs()),
            style: TextStyle(
              fontWeight: isBold ? FontWeight.bold : FontWeight.normal,
              color: isHighlighted
                  ? (value >= 0 ? Colors.green : Colors.red)
                  : (isNegative ? Colors.red : (isDark ? AppColors.darkText : AppColors.text)),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildCustomerCreditsSection(bool isDark) {
    return GlassmorphicCard(
      isDark: isDark,
      child: Padding(
        padding: const EdgeInsets.all(16.0),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Row(
                  children: [
                    Icon(Icons.credit_card, color: Colors.orange, size: 20),
                    const SizedBox(width: 8),
                    Text(
                      'Customer Credits',
                      style: TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.bold,
                        color: isDark ? AppColors.darkText : AppColors.text,
                      ),
                    ),
                  ],
                ),
                Text(
                  _currencyFormat.format(_report!.customerCreditsTotal),
                  style: TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.bold,
                    color: Colors.orange,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),
            ...(_report!.customerCreditsList.map((credit) => _buildListTile(
              isDark: isDark,
              title: credit.customerName,
              subtitle: credit.items,
              value: credit.amount,
            ))),
          ],
        ),
      ),
    );
  }

  Widget _buildCustomerPaymentsSection(bool isDark) {
    return GlassmorphicCard(
      isDark: isDark,
      child: Padding(
        padding: const EdgeInsets.all(16.0),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Row(
                  children: [
                    Icon(Icons.payments, color: Colors.green, size: 20),
                    const SizedBox(width: 8),
                    Text(
                      'Customer Payments',
                      style: TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.bold,
                        color: isDark ? AppColors.darkText : AppColors.text,
                      ),
                    ),
                  ],
                ),
                Text(
                  _currencyFormat.format(_report!.customerPaymentsTotal),
                  style: TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.bold,
                    color: Colors.green,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),
            ...(_report!.customerPaymentsList.map((payment) => _buildListTile(
              isDark: isDark,
              title: payment.customerName,
              subtitle: 'Paid',
              value: payment.amount,
            ))),
          ],
        ),
      ),
    );
  }

  Widget _buildSupplierPaymentsSection(bool isDark) {
    return GlassmorphicCard(
      isDark: isDark,
      child: Padding(
        padding: const EdgeInsets.all(16.0),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Row(
                  children: [
                    Icon(Icons.account_balance, color: Colors.blue, size: 20),
                    const SizedBox(width: 8),
                    Text(
                      'Supplier Bank Payments',
                      style: TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.bold,
                        color: isDark ? AppColors.darkText : AppColors.text,
                      ),
                    ),
                  ],
                ),
                Text(
                  _currencyFormat.format(_report!.supplierBankPaymentsTotal),
                  style: TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.bold,
                    color: Colors.blue,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),
            ...(_report!.supplierBankPaymentsList.map((payment) => _buildListTile(
              isDark: isDark,
              title: payment.supplierName,
              subtitle: 'Paid',
              value: payment.amount,
            ))),
          ],
        ),
      ),
    );
  }

  Widget _buildListTile({
    required bool isDark,
    required String title,
    required String subtitle,
    required double value,
  }) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: TextStyle(
                    fontWeight: FontWeight.w500,
                    color: isDark ? AppColors.darkText : AppColors.text,
                  ),
                ),
                Text(
                  subtitle,
                  style: TextStyle(
                    fontSize: 12,
                    color: isDark ? AppColors.darkTextLight : AppColors.textLight,
                  ),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ],
            ),
          ),
          Text(
            _currencyFormat.format(value),
            style: TextStyle(
              fontWeight: FontWeight.bold,
              color: isDark ? AppColors.darkText : AppColors.text,
            ),
          ),
        ],
      ),
    );
  }

  String _formatNumber(double value) {
    if (value == value.roundToDouble()) {
      return value.toInt().toString();
    }
    return value.toStringAsFixed(2);
  }

  Widget _buildSkeletonList(bool isDark) {
    return SingleChildScrollView(
      padding: const EdgeInsets.all(16),
      child: Column(
        children: [
          // Summary cards skeleton
          Row(
            children: [
              Expanded(child: _buildSkeletonSummaryCard(isDark)),
              const SizedBox(width: 12),
              Expanded(child: _buildSkeletonSummaryCard(isDark)),
            ],
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              Expanded(child: _buildSkeletonSummaryCard(isDark)),
              const SizedBox(width: 12),
              Expanded(child: _buildSkeletonSummaryCard(isDark)),
            ],
          ),
          const SizedBox(height: 16),
          // Category skeletons
          ...List.generate(4, (index) => Padding(
            padding: const EdgeInsets.only(bottom: 12),
            child: _buildSkeletonCategoryCard(isDark),
          )),
        ],
      ),
    );
  }

  Widget _buildSkeletonSummaryCard(bool isDark) {
    return GlassmorphicCard(
      isDark: isDark,
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                SkeletonLoader(width: 32, height: 32, borderRadius: 8, isDark: isDark),
                const SizedBox(width: 8),
                SkeletonLoader(width: 60, height: 10, isDark: isDark),
              ],
            ),
            const SizedBox(height: 8),
            SkeletonLoader(width: 80, height: 18, isDark: isDark),
          ],
        ),
      ),
    );
  }

  Widget _buildSkeletonCategoryCard(bool isDark) {
    return GlassmorphicCard(
      isDark: isDark,
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Row(
          children: [
            SkeletonLoader(width: 40, height: 40, borderRadius: 8, isDark: isDark),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  SkeletonLoader(width: 120, height: 14, isDark: isDark),
                  const SizedBox(height: 6),
                  SkeletonLoader(width: 80, height: 12, isDark: isDark),
                ],
              ),
            ),
            SkeletonLoader(width: 70, height: 16, isDark: isDark),
          ],
        ),
      ),
    );
  }
}
