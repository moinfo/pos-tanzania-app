import 'dart:async';
import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';
import '../../models/report.dart';
import '../../models/stock_location.dart';
import '../../services/api_service.dart';
import '../../services/report_export_service.dart';
import '../../providers/theme_provider.dart';
import '../../providers/location_provider.dart';
import '../../providers/connectivity_provider.dart';
import '../../providers/offline_provider.dart';
import '../../utils/constants.dart';
import '../../utils/formatters.dart';
import '../../widgets/glassmorphic_card.dart';
import '../../widgets/skeleton_loader.dart';

/// Snapshot cache key for one (report type + date range + location)
/// combination -- each distinct filter combo gets its own cached snapshot,
/// so switching dates/location offline just shows "nothing cached for this
/// yet" instead of a stale result for the wrong filter.
String _reportCacheKey({
  required String kind,
  required String id,
  String? startDate,
  String? endDate,
  int? locationId,
}) =>
    'report_${kind}_${id}_${startDate ?? 'all'}_${endDate ?? 'all'}_loc${locationId ?? 'all'}';

Map<String, dynamic> _reportDataToJson(ReportData d) => {
      'report_type': d.reportType,
      'filters': d.filters,
      'columns': d.columns
          .map((c) => {'key': c.key, 'label': c.label, 'type': c.type})
          .toList(),
      'rows': d.rows,
      'summary': d.totals,
    };

Map<String, dynamic> _graphicalReportDataToJson(GraphicalReportData d) => {
      'report_type': d.reportType,
      'chart_type': d.chartType,
      'chart_data': {
        'labels': d.chartData.labels,
        'datasets': d.chartData.datasets
            .map((ds) => {
                  'label': ds.label,
                  'data': ds.data,
                  'color': ds.color,
                })
            .toList(),
      },
      'summary': d.summary,
    };

class ReportViewScreen extends StatefulWidget {
  final ReportType reportType;

  const ReportViewScreen({
    super.key,
    required this.reportType,
  });

  @override
  State<ReportViewScreen> createState() => _ReportViewScreenState();
}

class _ReportViewScreenState extends State<ReportViewScreen> {
  final _apiService = ApiService();
  bool _isLoading = true;
  String? _error;
  ReportData? _reportData;
  GraphicalReportData? _graphicalData;

  // Filter state - defaults to today only, matching the web reports' default.
  DateTime _startDate = DateTime(DateTime.now().year, DateTime.now().month, DateTime.now().day);
  DateTime _endDate = DateTime(DateTime.now().year, DateTime.now().month, DateTime.now().day);

  @override
  void initState() {
    super.initState();

    // Yearly/Monthly reports are grouped server-side by month/week
    // (api/Reports.php's summary_sales_yearly/profit_yearly force month
    // granularity, summary_sales_monthly/profit_monthly force week) -- a
    // one-day default range would only ever show a single bucket, so these
    // default to the whole current year/month instead.
    if (_isYearlyReport(widget.reportType)) {
      final year = DateTime.now().year;
      _startDate = DateTime(year, 1, 1);
      _endDate = DateTime(year, 12, 31);
    } else if (_isMonthlyReport(widget.reportType)) {
      final now = DateTime.now();
      _startDate = DateTime(now.year, now.month, 1);
      _endDate = DateTime(now.year, now.month + 1, 0);
    }

    WidgetsBinding.instance.addPostFrameCallback((_) {
      _initializeLocation();
    });
  }

  bool _isYearlyReport(ReportType type) {
    return type == ReportType.summarySalesYearly ||
        type == ReportType.summaryProfitYearly ||
        type == ReportType.graphicalSalesYearly ||
        type == ReportType.graphicalProfitYearly;
  }

  bool _isMonthlyReport(ReportType type) {
    return type == ReportType.summarySalesMonthly ||
        type == ReportType.summaryProfitMonthly ||
        type == ReportType.graphicalSalesMonthly ||
        type == ReportType.graphicalProfitMonthly;
  }

  /// Inventory reports are a snapshot of CURRENT stock, not a date-ranged
  /// transactional report -- api/Reports.php's inventory_summary()/
  /// inventory_low() never read start_date/end_date at all (web's own
  /// "all/all" URL for this report makes the same point). Showing a date
  /// picker that silently does nothing would be misleading, so these two
  /// skip the date UI entirely rather than defaulting to some range.
  bool _isDateless(ReportType type) {
    return type == ReportType.inventorySummary || type == ReportType.inventoryLow;
  }

  Future<void> _initializeLocation() async {
    if (!mounted) return;
    final locationProvider = context.read<LocationProvider>();
    print('📍 [Reports] Before initialize - locations: ${locationProvider.allowedLocations.length}, selected: ${locationProvider.selectedLocation?.locationName}');
    // Initialize with sales permissions (reports don't have their own location permission)
    await locationProvider.initialize(moduleId: 'sales');
    print('📍 [Reports] After initialize - locations: ${locationProvider.allowedLocations.length}, selected: ${locationProvider.selectedLocation?.locationName}');
    // Load report after location is initialized
    _loadReport();
  }

  Future<void> _loadReport() async {
    setState(() {
      _isLoading = true;
      _error = null;
    });

    try {
      final startDateStr = DateFormat('yyyy-MM-dd').format(_startDate);
      final endDateStr = DateFormat('yyyy-MM-dd').format(_endDate);

      // Check if this is a graphical report
      if (_isGraphicalReport(widget.reportType)) {
        await _loadGraphicalReport(startDateStr, endDateStr);
      } else {
        await _loadTableReport(startDateStr, endDateStr);
      }
    } catch (e) {
      setState(() {
        _error = 'Failed to load report: ${e.toString()}';
        _isLoading = false;
      });
    }
  }

  bool _isGraphicalReport(ReportType type) {
    return type.apiPath.startsWith('reports/graphical/');
  }

  Future<void> _loadTableReport(String startDate, String endDate) async {
    final locationProvider = context.read<LocationProvider>();
    final selectedLocationId = locationProvider.selectedLocation?.locationId;
    final dateless = _isDateless(widget.reportType);
    final connectivityProvider = context.read<ConnectivityProvider>();
    final offlineProvider = context.read<OfflineProvider>();
    final cacheKey = _reportCacheKey(
      kind: 'table',
      id: widget.reportType.apiPath,
      startDate: dateless ? null : startDate,
      endDate: dateless ? null : endDate,
      locationId: selectedLocationId,
    );

    if (!connectivityProvider.isOnline) {
      final hadCache = await _loadTableFromCache(cacheKey);
      if (!hadCache && mounted) {
        setState(() {
          _error = 'No internet connection. Connect to load the report.';
          _isLoading = false;
        });
      }
      return;
    }

    final response = await _apiService.getReport(
      widget.reportType,
      startDate: dateless ? null : startDate,
      endDate: dateless ? null : endDate,
      locationId: selectedLocationId,
    );

    if (response.isSuccess && response.data != null) {
      unawaited(offlineProvider.cacheSnapshot(
        cacheKey, jsonEncode(_reportDataToJson(response.data!))));
      if (mounted) {
        setState(() {
          _reportData = response.data;
          _isLoading = false;
        });
      }
    } else {
      final hadCache = await _loadTableFromCache(cacheKey);
      if (!hadCache && mounted) {
        setState(() {
          _error = response.message ?? 'Failed to load report';
          _isLoading = false;
        });
      }
    }
  }

  /// Returns true if a cached snapshot existed and was loaded.
  Future<bool> _loadTableFromCache(String cacheKey) async {
    final offlineProvider = context.read<OfflineProvider>();
    final cachedJson = await offlineProvider.getSnapshot(cacheKey);
    if (cachedJson == null) return false;

    final data = ReportData.fromJson(jsonDecode(cachedJson) as Map<String, dynamic>);
    if (mounted) {
      setState(() {
        _reportData = data;
        _isLoading = false;
      });
    }
    return true;
  }

  Future<void> _loadGraphicalReport(String startDate, String endDate) async {
    final locationProvider = context.read<LocationProvider>();
    final selectedLocationId = locationProvider.selectedLocation?.locationId;

    // apiPath is always 'reports/graphical/<graphType>' for every graphical
    // ReportType -- see the apiPath getter -- so this never needs its own
    // per-type list to stay in sync with.
    final graphType = widget.reportType.apiPath.replaceFirst('reports/graphical/', '');
    final connectivityProvider = context.read<ConnectivityProvider>();
    final offlineProvider = context.read<OfflineProvider>();
    final cacheKey = _reportCacheKey(
      kind: 'graph',
      id: graphType,
      startDate: startDate,
      endDate: endDate,
      locationId: selectedLocationId,
    );

    if (!connectivityProvider.isOnline) {
      final hadCache = await _loadGraphicalFromCache(cacheKey);
      if (!hadCache && mounted) {
        setState(() {
          _error = 'No internet connection. Connect to load the graphical report.';
          _isLoading = false;
        });
      }
      return;
    }

    final response = await _apiService.getGraphicalReport(
      graphType,
      startDate: startDate,
      endDate: endDate,
      locationId: selectedLocationId,
    );

    if (response.isSuccess && response.data != null) {
      unawaited(offlineProvider.cacheSnapshot(
        cacheKey, jsonEncode(_graphicalReportDataToJson(response.data!))));
      if (mounted) {
        setState(() {
          _graphicalData = response.data;
          _isLoading = false;
        });
      }
    } else {
      final hadCache = await _loadGraphicalFromCache(cacheKey);
      if (!hadCache && mounted) {
        setState(() {
          _error = response.message ?? 'Failed to load graphical report';
          _isLoading = false;
        });
      }
    }
  }

  /// Returns true if a cached snapshot existed and was loaded.
  Future<bool> _loadGraphicalFromCache(String cacheKey) async {
    final offlineProvider = context.read<OfflineProvider>();
    final cachedJson = await offlineProvider.getSnapshot(cacheKey);
    if (cachedJson == null) return false;

    final data = GraphicalReportData.fromJson(
        jsonDecode(cachedJson) as Map<String, dynamic>);
    if (mounted) {
      setState(() {
        _graphicalData = data;
        _isLoading = false;
      });
    }
    return true;
  }

  Future<void> _selectDate() async {
    if (_isYearlyReport(widget.reportType)) {
      await _selectYear();
    } else if (_isMonthlyReport(widget.reportType)) {
      await _selectMonth();
    } else {
      await _selectDateRange();
    }
  }

  Future<void> _selectYear() async {
    final isDark = context.read<ThemeProvider>().isDarkMode;
    final currentYear = DateTime.now().year;
    final years = List<int>.generate(11, (i) => currentYear - i); // this year back 10

    final picked = await showDialog<int>(
      context: context,
      builder: (context) => SimpleDialog(
        backgroundColor: isDark ? AppColors.darkSurface : Colors.white,
        title: Text('Select Year',
            style: TextStyle(color: isDark ? AppColors.darkText : AppColors.text)),
        children: years.map((year) {
          final selected = year == _startDate.year;
          return SimpleDialogOption(
            onPressed: () => Navigator.pop(context, year),
            child: Row(
              children: [
                if (selected)
                  const Icon(Icons.check, size: 18, color: AppColors.primary)
                else
                  const SizedBox(width: 18),
                const SizedBox(width: 8),
                Text(
                  year.toString(),
                  style: TextStyle(
                    color: selected
                        ? AppColors.primary
                        : (isDark ? AppColors.darkText : AppColors.text),
                    fontWeight: selected ? FontWeight.bold : FontWeight.normal,
                  ),
                ),
              ],
            ),
          );
        }).toList(),
      ),
    );

    if (picked != null) {
      setState(() {
        _startDate = DateTime(picked, 1, 1);
        _endDate = DateTime(picked, 12, 31);
      });
      _loadReport();
    }
  }

  Future<void> _selectMonth() async {
    final isDark = context.read<ThemeProvider>().isDarkMode;
    int selectedMonth = _startDate.month;
    int selectedYear = _startDate.year;
    final currentYear = DateTime.now().year;
    final years = List<int>.generate(6, (i) => currentYear - i);
    const monthNames = [
      'January', 'February', 'March', 'April', 'May', 'June',
      'July', 'August', 'September', 'October', 'November', 'December'
    ];

    final picked = await showDialog<DateTime>(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, setDialogState) => AlertDialog(
          backgroundColor: isDark ? AppColors.darkSurface : Colors.white,
          title: Text('Select Month',
              style: TextStyle(color: isDark ? AppColors.darkText : AppColors.text)),
          content: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Expanded(
                child: DropdownButton<int>(
                  isExpanded: true,
                  value: selectedMonth,
                  dropdownColor: isDark ? AppColors.darkSurface : Colors.white,
                  items: List.generate(12, (i) => i + 1)
                      .map((m) => DropdownMenuItem(
                            value: m,
                            child: Text(monthNames[m - 1],
                                style: TextStyle(
                                    color: isDark ? AppColors.darkText : AppColors.text)),
                          ))
                      .toList(),
                  onChanged: (value) {
                    if (value != null) setDialogState(() => selectedMonth = value);
                  },
                ),
              ),
              const SizedBox(width: 12),
              DropdownButton<int>(
                value: selectedYear,
                dropdownColor: isDark ? AppColors.darkSurface : Colors.white,
                items: years
                    .map((y) => DropdownMenuItem(
                          value: y,
                          child: Text(y.toString(),
                              style: TextStyle(
                                  color: isDark ? AppColors.darkText : AppColors.text)),
                        ))
                    .toList(),
                onChanged: (value) {
                  if (value != null) setDialogState(() => selectedYear = value);
                },
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('Cancel'),
            ),
            ElevatedButton(
              onPressed: () =>
                  Navigator.pop(context, DateTime(selectedYear, selectedMonth, 1)),
              child: const Text('Select'),
            ),
          ],
        ),
      ),
    );

    if (picked != null) {
      setState(() {
        _startDate = DateTime(picked.year, picked.month, 1);
        _endDate = DateTime(picked.year, picked.month + 1, 0);
      });
      _loadReport();
    }
  }

  Future<void> _selectDateRange() async {
    final isDark = context.read<ThemeProvider>().isDarkMode;

    final DateTimeRange? picked = await showDateRangePicker(
      context: context,
      firstDate: DateTime(2020),
      lastDate: DateTime.now().add(const Duration(days: 365)),
      initialDateRange: DateTimeRange(start: _startDate, end: _endDate),
      builder: (context, child) {
        return Theme(
          data: Theme.of(context).copyWith(
            colorScheme: isDark
                ? ColorScheme.dark(
                    primary: AppColors.primary,
                    onPrimary: Colors.white,
                    surface: AppColors.darkSurface,
                    onSurface: AppColors.darkText,
                  )
                : ColorScheme.light(
                    primary: AppColors.primary,
                    onPrimary: Colors.white,
                    surface: Colors.white,
                    onSurface: AppColors.text,
                  ),
          ),
          child: child!,
        );
      },
    );

    if (picked != null) {
      setState(() {
        _startDate = picked.start;
        _endDate = picked.end;
      });
      _loadReport();
    }
  }

  @override
  Widget build(BuildContext context) {
    final isDark = context.watch<ThemeProvider>().isDarkMode;
    final locationProvider = context.watch<LocationProvider>();

    return Scaffold(
      appBar: AppBar(
        title: Text(widget.reportType.displayName),
        backgroundColor: isDark ? AppColors.darkSurface : AppColors.primary,
        foregroundColor: Colors.white,
        actions: [
          // Date/month/year selector, depending on the report's granularity
          // -- omitted entirely for inventory reports, which ignore dates.
          if (!_isDateless(widget.reportType))
            IconButton(
              icon: const Icon(Icons.date_range),
              onPressed: _selectDate,
              tooltip: _isYearlyReport(widget.reportType)
                  ? 'Select Year'
                  : _isMonthlyReport(widget.reportType)
                      ? 'Select Month'
                      : 'Select Date Range',
            ),
          // Export -- only once there is something to export; hidden rather
          // than disabled while loading/empty/errored, same reasoning as the
          // date picker being omitted entirely for dateless report types.
          if (_reportData != null || _graphicalData != null)
            IconButton(
              icon: const Icon(Icons.ios_share),
              onPressed: _showExportSheet,
              tooltip: 'Export',
            ),
          // Refresh
          IconButton(
            icon: const Icon(Icons.refresh),
            onPressed: _loadReport,
            tooltip: 'Refresh',
          ),
        ],
      ),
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
        child: Column(
          children: [
            // Date range display
            _buildDateRangeHeader(isDark),

            // Report content
            Expanded(
              child: _isLoading
                  ? _buildSkeletonList(isDark)
                  : _error != null
                      ? _buildErrorView(isDark)
                      : _isGraphicalReport(widget.reportType)
                          ? _buildGraphicalReport(isDark)
                          : _buildTableReport(isDark),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildDateRangeHeader(bool isDark) {
    final locationProvider = context.watch<LocationProvider>();

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
      color: isDark
          ? AppColors.darkSurface
          : AppColors.primary.withOpacity(0.1),
      child: Row(
        children: [
          Icon(
            _isDateless(widget.reportType) ? Icons.inventory_2_outlined : Icons.calendar_today,
            size: 18,
            color: AppColors.primary,
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              _isDateless(widget.reportType)
                  ? 'Current stock'
                  : _isYearlyReport(widget.reportType)
                      ? 'Year ${_startDate.year}'
                      : _isMonthlyReport(widget.reportType)
                          ? DateFormat('MMMM yyyy').format(_startDate)
                          : _startDate == _endDate
                              ? DateFormat('MMMM dd, yyyy').format(_startDate)
                              : '${DateFormat('MMM dd, yyyy').format(_startDate)} - ${DateFormat('MMM dd, yyyy').format(_endDate)}',
              style: TextStyle(
                fontWeight: FontWeight.w600,
                fontSize: 14,
                color: isDark ? Colors.white : AppColors.text,
              ),
            ),
          ),
          if (locationProvider.selectedLocation != null)
            PopupMenuButton<StockLocation>(
              offset: const Offset(0, 30),
              color: isDark ? AppColors.darkCard : Colors.white,
              onSelected: (location) async {
                await locationProvider.selectLocation(location);
                _loadReport();
              },
              itemBuilder: (context) => locationProvider.allowedLocations
                  .map((location) => PopupMenuItem<StockLocation>(
                        value: location,
                        child: Row(
                          children: [
                            Icon(
                              location.locationId == locationProvider.selectedLocation?.locationId
                                  ? Icons.check_circle
                                  : Icons.radio_button_unchecked,
                              size: 18,
                              color: location.locationId == locationProvider.selectedLocation?.locationId
                                  ? AppColors.primary
                                  : Colors.grey,
                            ),
                            const SizedBox(width: 8),
                            Text(
                              location.locationName,
                              style: TextStyle(
                                color: location.locationId == locationProvider.selectedLocation?.locationId
                                    ? AppColors.primary
                                    : (isDark ? AppColors.darkText : Colors.black87),
                                fontWeight: location.locationId == locationProvider.selectedLocation?.locationId
                                    ? FontWeight.bold
                                    : FontWeight.normal,
                              ),
                            ),
                          ],
                        ),
                      ))
                  .toList(),
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                decoration: BoxDecoration(
                  color: AppColors.primary.withOpacity(0.2),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(Icons.location_on, size: 14, color: AppColors.primary),
                    const SizedBox(width: 4),
                    Text(
                      locationProvider.selectedLocation!.locationName,
                      style: TextStyle(
                        fontSize: 12,
                        color: AppColors.primary,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                    const SizedBox(width: 2),
                    Icon(Icons.arrow_drop_down, size: 16, color: AppColors.primary),
                  ],
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildErrorView(bool isDark) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32.0),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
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
              onPressed: _loadReport,
              child: const Text('Retry'),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildTableReport(bool isDark) {
    if (_reportData == null || _reportData!.rows.isEmpty) {
      return _buildEmptyView(isDark);
    }

    return Column(
      children: [
        // Totals summary (if available)
        if (_reportData!.totals != null && _reportData!.totals!.isNotEmpty)
          _buildTotalsSummary(isDark),

        // Data table
        Expanded(
          child: SingleChildScrollView(
            scrollDirection: Axis.vertical,
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Padding(
                padding: const EdgeInsets.all(16.0),
                child: _buildDataTable(isDark),
              ),
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildTotalsSummary(bool isDark) {
    final totals = _reportData!.totals!;
    final columns = _reportData!.columns;

    // Get totals that match column keys
    final displayTotals = <String, dynamic>{};
    for (var column in columns) {
      if (totals.containsKey(column.key)) {
        displayTotals[column.label] = totals[column.key];
      }
    }

    // Retail value isn't a per-row column on either web or mobile (it's a
    // backend-only aggregate: sum of unit_price * quantity across every
    // item), so it never surfaces through the column-matching loop above --
    // show it explicitly for the one report type that provides it.
    if (widget.reportType == ReportType.inventorySummary &&
        totals['total_retail_value'] != null) {
      displayTotals['Retail Value'] = totals['total_retail_value'];
    }

    if (displayTotals.isEmpty) return const SizedBox.shrink();

    return Container(
      margin: const EdgeInsets.all(16.0),
      child: GlassmorphicCard(
        isDark: isDark,
        padding: const EdgeInsets.all(16.0),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(
                  Icons.summarize,
                  color: AppColors.primary,
                  size: 20,
                ),
                const SizedBox(width: 8),
                Text(
                  'Summary',
                  style: TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.bold,
                    color: isDark ? AppColors.darkText : AppColors.text,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),
            Wrap(
              spacing: 16,
              runSpacing: 12,
              children: displayTotals.entries.map((entry) {
                return Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 8,
                  ),
                  decoration: BoxDecoration(
                    color: AppColors.primary.withOpacity(0.1),
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(
                      color: AppColors.primary.withOpacity(0.3),
                    ),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        entry.key,
                        style: TextStyle(
                          fontSize: 11,
                          color: isDark
                              ? AppColors.darkTextLight
                              : AppColors.textLight,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        _formatValue(entry.value, 'currency'),
                        style: TextStyle(
                          fontSize: 14,
                          fontWeight: FontWeight.bold,
                          color: AppColors.primary,
                        ),
                      ),
                    ],
                  ),
                );
              }).toList(),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildDataTable(bool isDark) {
    final columns = _reportData!.columns;
    final rows = _reportData!.rows;

    // Check if this is a suppliers report (has receiving_id column)
    final isSupplierReport = widget.reportType == ReportType.summarySuppliers;

    // Totals for currency/number columns: ONLY the backend's own summary
    // figure for that column -- it's computed over every matching row, not
    // just the page that fit under the API's row limit (this report's rows
    // are routinely a fraction of the true total -- see ReportData.totals'
    // doc comment). Summing just the loaded rows looked like a real total
    // but was quietly wrong whenever there was more than one page, and for
    // a per-unit column like cost/unit price, summing rows was never a
    // meaningful figure to begin with. No matching backend total -> no
    // total shown for that column (a plain '-' below), rather than a
    // number that reads as authoritative but isn't.
    final backendTotals = _reportData!.totals;
    final Map<String, double> totals = {};
    for (var column in columns) {
      if (column.type == 'currency' || column.type == 'number') {
        final backendValue = backendTotals?[column.key];
        if (backendValue != null) {
          totals[column.key] = backendValue is num
              ? backendValue.toDouble()
              : (double.tryParse(backendValue.toString()) ?? 0);
        }
      }
    }

    // Build data rows including footer total row
    final dataRows = <DataRow>[
      // Regular data rows
      ...rows.map((row) {
        final receivingId = row['receiving_id'];
        return DataRow(
          // Make row tappable for supplier reports
          onSelectChanged: isSupplierReport && receivingId != null
              ? (_) => _showReceivingItems(receivingId, isDark)
              : null,
          cells: columns.map((column) {
            final value = row[column.key];
            return DataCell(
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    _formatValue(value, column.type),
                    style: TextStyle(
                      color: isDark ? AppColors.darkText : AppColors.text,
                      fontWeight: column.type == 'currency'
                          ? FontWeight.w500
                          : FontWeight.normal,
                    ),
                  ),
                  // Add view icon for first column in supplier report
                  if (isSupplierReport && column.key == 'receiving_id')
                    Padding(
                      padding: const EdgeInsets.only(left: 8),
                      child: Icon(
                        Icons.visibility,
                        size: 16,
                        color: AppColors.primary,
                      ),
                    ),
                ],
              ),
            );
          }).toList(),
        );
      }),
      // Footer total row
      DataRow(
        color: WidgetStateProperty.all(
          isDark ? AppColors.darkCard : AppColors.primary.withOpacity(0.15),
        ),
        cells: columns.asMap().entries.map((entry) {
          final index = entry.key;
          final column = entry.value;

          // First column shows "Total" label
          if (index == 0) {
            return DataCell(
              Text(
                'Total',
                style: TextStyle(
                  fontWeight: FontWeight.bold,
                  color: isDark ? AppColors.darkText : AppColors.text,
                ),
              ),
            );
          }

          // Show total for currency/number columns
          if (totals.containsKey(column.key)) {
            return DataCell(
              Text(
                _formatValue(totals[column.key], column.type),
                style: TextStyle(
                  fontWeight: FontWeight.bold,
                  color: AppColors.primary,
                ),
              ),
            );
          }

          // Empty cell for non-numeric columns
          return DataCell(
            Text(
              '-',
              style: TextStyle(
                color: isDark ? AppColors.darkTextLight : AppColors.textLight,
              ),
            ),
          );
        }).toList(),
      ),
    ];

    return DataTable(
      showCheckboxColumn: false, // Hide checkboxes for selectable rows
      headingRowColor: WidgetStateProperty.all(
        isDark ? AppColors.darkCard : AppColors.primary.withOpacity(0.1),
      ),
      dataRowColor: WidgetStateProperty.all(
        isDark ? AppColors.darkSurface : Colors.white,
      ),
      border: TableBorder.all(
        color: isDark ? AppColors.darkDivider : AppColors.lightDivider,
        width: 1,
        borderRadius: BorderRadius.circular(8),
      ),
      columns: columns.map((column) {
        return DataColumn(
          label: Text(
            column.label,
            style: TextStyle(
              fontWeight: FontWeight.bold,
              color: isDark ? AppColors.darkText : AppColors.text,
            ),
          ),
        );
      }).toList(),
      rows: dataRows,
    );
  }

  /// Show receiving items in a dialog
  Future<void> _showReceivingItems(dynamic receivingId, bool isDark) async {
    final id = receivingId is int ? receivingId : int.tryParse(receivingId.toString()) ?? 0;
    if (id == 0) return;

    showDialog(
      context: context,
      barrierDismissible: false,
      builder: (context) => const Center(child: CircularProgressIndicator()),
    );

    final response = await _apiService.getReceivingItems(id);

    Navigator.of(context).pop(); // Close loading dialog

    if (!mounted) return;

    if (response.isSuccess && response.data != null) {
      final items = response.data!;
      showDialog(
        context: context,
        builder: (context) => AlertDialog(
          backgroundColor: isDark ? AppColors.darkCard : Colors.white,
          title: Row(
            children: [
              Icon(Icons.inventory, color: AppColors.primary),
              const SizedBox(width: 8),
              Text(
                'Receiving #$id Items',
                style: TextStyle(
                  color: isDark ? AppColors.darkText : AppColors.text,
                ),
              ),
            ],
          ),
          content: SizedBox(
            width: double.maxFinite,
            child: items.isEmpty
                ? Text(
                    'No items found',
                    style: TextStyle(
                      color: isDark ? AppColors.darkTextLight : AppColors.textLight,
                    ),
                  )
                : ListView.builder(
                    shrinkWrap: true,
                    itemCount: items.length,
                    itemBuilder: (context, index) {
                      final item = items[index];
                      return Card(
                        color: isDark ? AppColors.darkSurface : Colors.grey[50],
                        margin: const EdgeInsets.only(bottom: 8),
                        child: Padding(
                          padding: const EdgeInsets.all(12),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                item['item_name']?.toString() ?? 'Unknown Item',
                                style: TextStyle(
                                  fontWeight: FontWeight.bold,
                                  fontSize: 14,
                                  color: isDark ? AppColors.darkText : AppColors.text,
                                ),
                              ),
                              const SizedBox(height: 4),
                              if (item['category'] != null)
                                Text(
                                  'Category: ${item['category']}',
                                  style: TextStyle(
                                    fontSize: 12,
                                    color: isDark ? AppColors.darkTextLight : AppColors.textLight,
                                  ),
                                ),
                              const SizedBox(height: 4),
                              Row(
                                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                                children: [
                                  Text(
                                    'Qty: ${item['quantity'] ?? item['quantity_purchased'] ?? 0}',
                                    style: TextStyle(
                                      fontSize: 13,
                                      color: isDark ? AppColors.darkText : AppColors.text,
                                    ),
                                  ),
                                  Text(
                                    'Price: ${Formatters.formatCurrency(_parseDouble(item['unit_price'] ?? item['item_unit_price']))}',
                                    style: TextStyle(
                                      fontSize: 13,
                                      fontWeight: FontWeight.w600,
                                      color: AppColors.primary,
                                    ),
                                  ),
                                ],
                              ),
                              if (item['subtotal'] != null)
                                Padding(
                                  padding: const EdgeInsets.only(top: 4),
                                  child: Text(
                                    'Subtotal: ${Formatters.formatCurrency(_parseDouble(item['subtotal']))}',
                                    style: TextStyle(
                                      fontSize: 13,
                                      fontWeight: FontWeight.bold,
                                      color: AppColors.success,
                                    ),
                                  ),
                                ),
                            ],
                          ),
                        ),
                      );
                    },
                  ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(context).pop(),
              child: const Text('Close'),
            ),
          ],
        ),
      );
    } else {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(response.message ?? 'Failed to load items'),
          backgroundColor: AppColors.error,
        ),
      );
    }
  }

  double _parseDouble(dynamic value) {
    if (value == null) return 0;
    return value is num ? value.toDouble() : double.tryParse(value.toString()) ?? 0;
  }

  String _formatValue(dynamic value, String type) {
    if (value == null) return '-';

    switch (type) {
      case 'currency':
        final numValue = value is num ? value.toDouble() : double.tryParse(value.toString()) ?? 0;
        return Formatters.formatCurrency(numValue);
      case 'number':
        final numValue = value is num ? value : num.tryParse(value.toString()) ?? 0;
        return NumberFormat('#,##0.##').format(numValue);
      case 'percent':
        final numValue = value is num ? value.toDouble() : double.tryParse(value.toString()) ?? 0;
        return '${numValue.toStringAsFixed(2)}%';
      case 'date':
        return Formatters.formatDate(value.toString());
      default:
        return value.toString();
    }
  }

  /// A graphical report has no table of its own (chart_data.labels/datasets
  /// instead of columns/rows) -- turning it into the same column/key shape
  /// a table report already has means ReportExportService only needs to
  /// know about one export path, not two.
  (List<ReportColumn>, List<Map<String, dynamic>>, Map<String, dynamic>)
      _graphicalAsTable() {
    final chart = _graphicalData!.chartData;
    final columns = <ReportColumn>[
      ReportColumn(key: 'period', label: 'Period', type: 'string'),
      for (final ds in chart.datasets) ReportColumn(key: ds.label, label: ds.label, type: 'currency'),
    ];
    final rows = <Map<String, dynamic>>[
      for (var i = 0; i < chart.labels.length; i++)
        {
          'period': chart.labels[i],
          for (final ds in chart.datasets) ds.label: i < ds.data.length ? ds.data[i] : 0,
        },
    ];
    final totals = <String, dynamic>{
      for (final ds in chart.datasets) ds.label: ds.data.fold<double>(0, (a, b) => a + b),
    };
    return (columns, rows, totals);
  }

  /// Same date-range wording as _buildDateRangeHeader(), as a plain string
  /// for the export's subtitle rather than a Text widget.
  String _exportSubtitle() {
    if (_isDateless(widget.reportType)) return 'Current stock';
    if (_isYearlyReport(widget.reportType)) return 'Year ${_startDate.year}';
    if (_isMonthlyReport(widget.reportType)) return DateFormat('MMMM yyyy').format(_startDate);
    return _startDate == _endDate
        ? DateFormat('MMMM dd, yyyy').format(_startDate)
        : '${DateFormat('MMM dd, yyyy').format(_startDate)} - ${DateFormat('MMM dd, yyyy').format(_endDate)}';
  }

  void _showExportSheet() {
    final isDark = context.read<ThemeProvider>().isDarkMode;
    showModalBottomSheet(
      context: context,
      backgroundColor: isDark ? AppColors.darkSurface : Colors.white,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(16)),
      ),
      builder: (sheetContext) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const SizedBox(height: 8),
            Container(
              width: 40,
              height: 4,
              decoration: BoxDecoration(
                color: isDark ? Colors.grey[700] : Colors.grey[300],
                borderRadius: BorderRadius.circular(2),
              ),
            ),
            ListTile(
              leading: const Icon(Icons.picture_as_pdf_outlined, color: AppColors.error),
              title: const Text('Export as PDF'),
              onTap: () {
                Navigator.pop(sheetContext);
                _exportReport(asPdf: true);
              },
            ),
            ListTile(
              leading: const Icon(Icons.grid_on, color: AppColors.success),
              title: const Text('Export as Excel'),
              onTap: () {
                Navigator.pop(sheetContext);
                _exportReport(asPdf: false);
              },
            ),
            const SizedBox(height: 8),
          ],
        ),
      ),
    );
  }

  Future<void> _exportReport({required bool asPdf}) async {
    final messenger = ScaffoldMessenger.of(context);

    List<ReportColumn> columns;
    List<Map<String, dynamic>> rows;
    Map<String, dynamic>? totals;
    if (_reportData != null) {
      columns = _reportData!.columns;
      rows = _reportData!.rows;
      totals = _reportData!.totals;
    } else if (_graphicalData != null) {
      final (c, r, t) = _graphicalAsTable();
      columns = c;
      rows = r;
      totals = t;
    } else {
      return;
    }

    try {
      if (asPdf) {
        await ReportExportService.sharePdf(
          title: widget.reportType.displayName,
          subtitle: _exportSubtitle(),
          columns: columns,
          rows: rows,
          totals: totals,
        );
      } else {
        await ReportExportService.shareExcel(
          title: widget.reportType.displayName,
          columns: columns,
          rows: rows,
          totals: totals,
        );
      }
    } catch (e) {
      if (!mounted) return;
      messenger.showSnackBar(
        SnackBar(
          content: Text('Could not export report: $e'),
          backgroundColor: AppColors.error,
        ),
      );
    }
  }

  Widget _buildGraphicalReport(bool isDark) {
    if (_graphicalData == null) {
      return _buildEmptyView(isDark);
    }

    final chartData = _graphicalData!.chartData;
    final summary = _graphicalData!.summary;

    return SingleChildScrollView(
      padding: const EdgeInsets.all(16.0),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Summary cards
          if (summary.isNotEmpty)
            _buildGraphicalSummary(isDark, summary),

          const SizedBox(height: 16),

          // Chart placeholder (charts would need fl_chart package)
          GlassmorphicCard(
            isDark: isDark,
            padding: const EdgeInsets.all(16.0),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Icon(
                      Icons.bar_chart,
                      color: AppColors.primary,
                      size: 20,
                    ),
                    const SizedBox(width: 8),
                    Text(
                      'Chart Data',
                      style: TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.bold,
                        color: isDark ? AppColors.darkText : AppColors.text,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 16),

                // Simple bar representation (for now)
                if (chartData.datasets.isNotEmpty)
                  ...chartData.datasets.first.data.asMap().entries.map((entry) {
                    final index = entry.key;
                    final value = entry.value;
                    final label = index < chartData.labels.length
                        ? chartData.labels[index]
                        : 'Item ${index + 1}';
                    final maxValue = chartData.datasets.first.data
                        .reduce((a, b) => a > b ? a : b);
                    final percentage = maxValue > 0 ? (value / maxValue) : 0.0;

                    return Padding(
                      padding: const EdgeInsets.only(bottom: 12.0),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            mainAxisAlignment: MainAxisAlignment.spaceBetween,
                            children: [
                              Expanded(
                                child: Text(
                                  label,
                                  style: TextStyle(
                                    fontSize: 13,
                                    color: isDark
                                        ? AppColors.darkText
                                        : AppColors.text,
                                  ),
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ),
                              Text(
                                Formatters.formatCurrency(value),
                                style: TextStyle(
                                  fontSize: 13,
                                  fontWeight: FontWeight.bold,
                                  color: AppColors.primary,
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 4),
                          LinearProgressIndicator(
                            value: percentage,
                            backgroundColor: isDark
                                ? AppColors.darkDivider
                                : AppColors.lightDivider,
                            valueColor: AlwaysStoppedAnimation(AppColors.primary),
                          ),
                        ],
                      ),
                    );
                  }),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildGraphicalSummary(bool isDark, Map<String, dynamic> summary) {
    return GlassmorphicCard(
      isDark: isDark,
      padding: const EdgeInsets.all(16.0),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(
                Icons.analytics,
                color: AppColors.primary,
                size: 20,
              ),
              const SizedBox(width: 8),
              Text(
                'Summary',
                style: TextStyle(
                  fontSize: 16,
                  fontWeight: FontWeight.bold,
                  color: isDark ? AppColors.darkText : AppColors.text,
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Wrap(
            spacing: 12,
            runSpacing: 12,
            children: summary.entries.map((entry) {
              return Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 8,
                ),
                decoration: BoxDecoration(
                  color: AppColors.primary.withOpacity(0.1),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      _formatSummaryKey(entry.key),
                      style: TextStyle(
                        fontSize: 11,
                        color: isDark
                            ? AppColors.darkTextLight
                            : AppColors.textLight,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      entry.value is num
                          ? Formatters.formatCurrency(entry.value.toDouble())
                          : entry.value.toString(),
                      style: TextStyle(
                        fontSize: 14,
                        fontWeight: FontWeight.bold,
                        color: AppColors.primary,
                      ),
                    ),
                  ],
                ),
              );
            }).toList(),
          ),
        ],
      ),
    );
  }

  String _formatSummaryKey(String key) {
    // Convert snake_case to Title Case
    return key
        .split('_')
        .map((word) => word.isEmpty
            ? ''
            : '${word[0].toUpperCase()}${word.substring(1)}')
        .join(' ');
  }

  Widget _buildEmptyView(bool isDark) {
    return Center(
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Icon(
            Icons.assessment_outlined,
            size: 64,
            color: isDark ? AppColors.darkTextLight : AppColors.textLight,
          ),
          const SizedBox(height: 16),
          Text(
            'No data available',
            style: TextStyle(
              fontSize: 18,
              color: isDark ? AppColors.darkTextLight : AppColors.textLight,
            ),
          ),
          const SizedBox(height: 8),
          Text(
            'Try adjusting the date range or filters',
            style: TextStyle(
              fontSize: 14,
              color: isDark ? AppColors.darkTextLight : AppColors.textLight,
            ),
          ),
          const SizedBox(height: 24),
          ElevatedButton.icon(
            onPressed: _selectDate,
            icon: const Icon(Icons.date_range),
            label: Text(_isYearlyReport(widget.reportType)
                ? 'Change Year'
                : _isMonthlyReport(widget.reportType)
                    ? 'Change Month'
                    : 'Change Date Range'),
          ),
        ],
      ),
    );
  }

  Widget _buildSkeletonList(bool isDark) {
    return SingleChildScrollView(
      padding: const EdgeInsets.all(16),
      child: Column(
        children: [
          // Summary section skeleton
          GlassmorphicCard(
            isDark: isDark,
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                children: [
                  SkeletonLoader(width: 100, height: 12, isDark: isDark),
                  const SizedBox(height: 8),
                  SkeletonLoader(width: 150, height: 28, isDark: isDark),
                ],
              ),
            ),
          ),
          const SizedBox(height: 16),
          // Table/List skeleton
          GlassmorphicCard(
            isDark: isDark,
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                children: List.generate(8, (index) => Padding(
                  padding: const EdgeInsets.only(bottom: 12),
                  child: Row(
                    children: [
                      SkeletonLoader(width: 36, height: 36, borderRadius: 8, isDark: isDark),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            SkeletonLoader(width: 120, height: 14, isDark: isDark),
                            const SizedBox(height: 6),
                            SkeletonLoader(width: 80, height: 10, isDark: isDark),
                          ],
                        ),
                      ),
                      SkeletonLoader(width: 70, height: 16, isDark: isDark),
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
