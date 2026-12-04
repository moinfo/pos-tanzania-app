import 'dart:async';
import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';
import '../../services/api_service.dart';
import '../../models/production_report.dart';
import '../../providers/theme_provider.dart';
import '../../providers/location_provider.dart';
import '../../providers/connectivity_provider.dart';
import '../../providers/offline_provider.dart';
import '../../utils/constants.dart';

const _kProductionRawMaterialsCacheKey = 'production_raw_materials';

/// Round-trips back into the server's original single-entry-map shape
/// ({field: label[, sorter: 'number_sorter']}) so ReportColumn.fromJson can
/// re-parse it unchanged.
Map<String, dynamic> _columnToJson(ReportColumn c) => {
      c.field: c.label,
      if (c.isNumeric) 'sorter': 'number_sorter',
    };

Map<String, dynamic> _productionReportToJson(ProductionReport r) => {
      'columns': r.columns.map(_columnToJson).toList(),
      'data': r.rows,
      'summary': r.summary,
    };

List<Map<String, dynamic>> _rawMaterialsToJson(List<RawMaterial> materials) =>
    materials.map((m) => {'item_id': m.itemId, 'name': m.name}).toList();

/// Menu of the production reports. Each entry opens the same generic viewer --
/// they all return {data, summary, columns}, so the only thing that differs is
/// the endpoint key and whether a raw material has to be picked first.
class ProductionReportsScreen extends StatelessWidget {
  const ProductionReportsScreen({super.key});

  static const List<_ReportEntry> _reports = [
    _ReportEntry(
        'batches',
        'Production Batches',
        'Expected vs actual output, efficiency and cost per unit',
        Icons.inventory_2_outlined),
    _ReportEntry('products', 'Production by Product',
        'Totals grouped by the item produced', Icons.category_outlined),
    _ReportEntry('operators', 'Efficiency by Operator',
        'Which operators hit the expected yield', Icons.people_outline),
    _ReportEntry(
        'variance',
        'Standard vs Actual Cost',
        'Where entered expenses differ from the costing rates',
        Icons.compare_arrows),
    _ReportEntry(
        'expenses',
        'Expense Reconciliation',
        'Every shilling: linked to batches, overhead, or unaccounted',
        Icons.receipt_long_outlined),
    _ReportEntry('lots', 'Sand Lot History',
        'Cost per bag and yield of each lot', Icons.layers_outlined),
    _ReportEntry(
        'material_journey',
        'Material Journey',
        'Purchased vs sold vs used, against actual stock',
        Icons.route_outlined),
  ];

  @override
  Widget build(BuildContext context) {
    final isDark = context.watch<ThemeProvider>().isDarkMode;

    return Scaffold(
      backgroundColor:
          isDark ? AppColors.darkBackground : AppColors.lightBackground,
      appBar: AppBar(
        title: const Text('Production Reports'),
        backgroundColor: AppColors.primary,
        foregroundColor: Colors.white,
      ),
      body: ListView.builder(
        padding: const EdgeInsets.all(12),
        itemCount: _reports.length,
        itemBuilder: (context, i) {
          final r = _reports[i];
          return Card(
            margin: const EdgeInsets.only(bottom: 10),
            color: isDark ? AppColors.darkCard : Colors.white,
            elevation: 1,
            shape:
                RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
            child: ListTile(
              leading: Container(
                padding: const EdgeInsets.all(9),
                decoration: BoxDecoration(
                  color: AppColors.primary.withValues(alpha: 0.12),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Icon(r.icon, color: AppColors.primary, size: 21),
              ),
              title: Text(r.title,
                  style: TextStyle(
                      fontWeight: FontWeight.w600,
                      color:
                          isDark ? AppColors.darkText : AppColors.lightText)),
              subtitle: Text(r.subtitle,
                  style: TextStyle(
                      fontSize: 12.5,
                      color:
                          isDark ? AppColors.darkTextLight : Colors.grey[600])),
              trailing: const Icon(Icons.chevron_right, size: 20),
              onTap: () => Navigator.push(
                context,
                MaterialPageRoute(
                  builder: (_) => ProductionReportViewScreen(
                    reportKey: r.key,
                    title: r.title,
                  ),
                ),
              ),
            ),
          );
        },
      ),
    );
  }
}

class _ReportEntry {
  final String key;
  final String title;
  final String subtitle;
  final IconData icon;

  const _ReportEntry(this.key, this.title, this.subtitle, this.icon);
}

/// Generic viewer: date range, optional material picker, table, summary.
class ProductionReportViewScreen extends StatefulWidget {
  final String reportKey;
  final String title;

  const ProductionReportViewScreen({
    super.key,
    required this.reportKey,
    required this.title,
  });

  @override
  State<ProductionReportViewScreen> createState() =>
      _ProductionReportViewScreenState();
}

class _ProductionReportViewScreenState
    extends State<ProductionReportViewScreen> {
  final ApiService _apiService = ApiService();
  final _number = NumberFormat('#,##0.##');
  final _dateApi = DateFormat('yyyy-MM-dd');
  final _dateLabel = DateFormat('dd MMM yyyy');

  late DateTimeRange _range;
  ProductionReport? _report;
  List<RawMaterial> _materials = [];
  int? _materialId;
  bool _isLoading = false;
  String? _errorMessage;

  bool get _needsMaterial => widget.reportKey == 'material_journey';

  @override
  void initState() {
    super.initState();
    // Matches the web default (commit af9565e41: last 30 days, not today only).
    final now = DateTime.now();
    _range = DateTimeRange(
      start: now.subtract(const Duration(days: 29)),
      end: now,
    );

    WidgetsBinding.instance.addPostFrameCallback((_) => _initializeLocation());
  }

  /// Same idiom as the Home dashboard and the generic report viewer: reports
  /// don't have their own location permission, so this reuses 'sales'
  /// (web's date_input() dropdown is also Stock_location->get_allowed_locations
  /// ('sales') for every summary_* report, production included). Self-hides
  /// for single-location tenants via hasMultipleLocations.
  Future<void> _initializeLocation() async {
    if (!mounted) return;
    await context.read<LocationProvider>().initialize(moduleId: 'sales');
    if (!mounted) return;

    if (_needsMaterial) {
      _loadMaterials();
    } else {
      _load();
    }
  }

  Future<void> _loadMaterials() async {
    setState(() => _isLoading = true);
    final connectivityProvider = context.read<ConnectivityProvider>();
    final offlineProvider = context.read<OfflineProvider>();

    if (!connectivityProvider.isOnline) {
      final hadCache = await _loadMaterialsFromCache(offlineProvider);
      if (!hadCache && mounted) {
        setState(() {
          _isLoading = false;
          _errorMessage = 'No internet connection. Connect to load materials.';
        });
      }
      if (_materialId != null) _load();
      return;
    }

    final response = await _apiService.getProductionRawMaterials();
    if (!mounted) return;

    if (response.isSuccess && response.data != null) {
      unawaited(offlineProvider.cacheSnapshot(_kProductionRawMaterialsCacheKey,
          jsonEncode(_rawMaterialsToJson(response.data!))));
      setState(() {
        _isLoading = false;
        _materials = response.data!;
        // Auto-select so the report shows something immediately rather than
        // an empty screen with a picker the user has to discover.
        if (_materials.isNotEmpty) _materialId = _materials.first.itemId;
      });
    } else {
      final hadCache = await _loadMaterialsFromCache(offlineProvider);
      if (!hadCache && mounted) {
        setState(() {
          _isLoading = false;
          _errorMessage = response.message;
        });
      }
    }

    if (_materialId != null) _load();
  }

  /// Returns true if a cached materials list existed and was loaded.
  Future<bool> _loadMaterialsFromCache(OfflineProvider offlineProvider) async {
    final cachedJson =
        await offlineProvider.getSnapshot(_kProductionRawMaterialsCacheKey);
    if (cachedJson == null) return false;

    final materials = (jsonDecode(cachedJson) as List)
        .map((m) => RawMaterial.fromJson(m as Map<String, dynamic>))
        .toList();
    if (mounted) {
      setState(() {
        _isLoading = false;
        _materials = materials;
        if (_materials.isNotEmpty) _materialId = _materials.first.itemId;
      });
    }
    return true;
  }

  Future<void> _load() async {
    if (_needsMaterial && _materialId == null) return;

    setState(() {
      _isLoading = true;
      _errorMessage = null;
    });

    // material_journey's model (Production_material_journey) has no
    // location dimension on the backend yet, unlike the other six
    // Summary_production_* reports -- don't pass a location for it so the
    // UI doesn't imply a filter that would silently do nothing.
    final locationId = _needsMaterial
        ? null
        : context.read<LocationProvider>().selectedLocation?.locationId;
    final startDateStr = _dateApi.format(_range.start);
    final endDateStr = _dateApi.format(_range.end);
    final cacheKey = 'production_report_${widget.reportKey}_${startDateStr}_'
        '${endDateStr}_mat${_needsMaterial ? _materialId : 'none'}_'
        'loc${locationId ?? 'all'}';
    final connectivityProvider = context.read<ConnectivityProvider>();
    final offlineProvider = context.read<OfflineProvider>();

    if (!connectivityProvider.isOnline) {
      final hadCache = await _loadReportFromCache(offlineProvider, cacheKey);
      if (!hadCache && mounted) {
        setState(() {
          _isLoading = false;
          _errorMessage = 'No internet connection. Connect to load the report.';
        });
      }
      return;
    }

    final response = await _apiService.getProductionReport(
      widget.reportKey,
      startDate: startDateStr,
      endDate: endDateStr,
      itemId: _needsMaterial ? _materialId : null,
      locationId: locationId,
    );

    if (!mounted) return;

    if (response.isSuccess && response.data != null) {
      unawaited(offlineProvider.cacheSnapshot(
          cacheKey, jsonEncode(_productionReportToJson(response.data!))));
      setState(() {
        _isLoading = false;
        _report = response.data;
      });
    } else {
      final hadCache = await _loadReportFromCache(offlineProvider, cacheKey);
      if (!hadCache && mounted) {
        setState(() {
          _isLoading = false;
          _errorMessage = response.message;
        });
      }
    }
  }

  /// Returns true if a cached report snapshot existed and was loaded.
  Future<bool> _loadReportFromCache(
      OfflineProvider offlineProvider, String cacheKey) async {
    final cachedJson = await offlineProvider.getSnapshot(cacheKey);
    if (cachedJson == null) return false;

    final report =
        ProductionReport.fromJson(jsonDecode(cachedJson) as Map<String, dynamic>);
    if (mounted) {
      setState(() {
        _isLoading = false;
        _report = report;
      });
    }
    return true;
  }

  Future<void> _pickRange() async {
    final picked = await showDateRangePicker(
      context: context,
      firstDate: DateTime(2020),
      lastDate: DateTime.now().add(const Duration(days: 1)),
      initialDateRange: _range,
    );
    if (picked != null) {
      setState(() => _range = picked);
      _load();
    }
  }

  /// Column labels arrive already localised from the server; only the values
  /// need formatting, and only when the column declares itself numeric.
  String _cell(Map<String, dynamic> row, ReportColumn column) {
    final value = row[column.field];
    if (value == null || value.toString().isEmpty) return '—';
    if (column.isNumeric) {
      final parsed =
          value is num ? value.toDouble() : double.tryParse(value.toString());
      if (parsed != null) return _number.format(parsed);
    }
    return value.toString();
  }

  String _humanize(String key) => key
      .split('_')
      .where((w) => w.isNotEmpty)
      .map((w) => '${w[0].toUpperCase()}${w.substring(1)}')
      .join(' ');

  String _summaryValue(dynamic value) {
    if (value == null) return '—';
    final parsed =
        value is num ? value.toDouble() : double.tryParse(value.toString());
    return parsed != null ? _number.format(parsed) : value.toString();
  }

  @override
  Widget build(BuildContext context) {
    final isDark = context.watch<ThemeProvider>().isDarkMode;

    return Scaffold(
      backgroundColor:
          isDark ? AppColors.darkBackground : AppColors.lightBackground,
      appBar: AppBar(
        title: Text(widget.title),
        backgroundColor: AppColors.primary,
        foregroundColor: Colors.white,
        actions: [
          IconButton(
            icon: const Icon(Icons.refresh),
            onPressed: _isLoading ? null : _load,
          ),
        ],
      ),
      body: Column(
        children: [
          _buildControls(isDark),
          Expanded(child: _buildBody(isDark)),
        ],
      ),
    );
  }

  Widget _buildControls(bool isDark) {
    final locationProvider = context.watch<LocationProvider>();

    return Container(
      color: isDark ? AppColors.darkSurface : Colors.white,
      padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
      child: Column(
        children: [
          // Not shown for material_journey: see _load()'s comment -- its
          // backend model doesn't filter by location yet, so a visible
          // selector there would silently do nothing.
          if (!_needsMaterial && locationProvider.hasMultipleLocations) ...[
            DropdownButtonFormField<int>(
              initialValue: locationProvider.selectedLocation?.locationId,
              isExpanded: true,
              decoration: const InputDecoration(
                labelText: 'Stock location',
                border: OutlineInputBorder(),
                isDense: true,
              ),
              items: locationProvider.allowedLocations
                  .map((loc) => DropdownMenuItem(
                        value: loc.locationId,
                        child: Text(loc.locationName,
                            overflow: TextOverflow.ellipsis),
                      ))
                  .toList(),
              onChanged: (value) async {
                if (value == null) return;
                final newLocation = locationProvider.allowedLocations
                    .firstWhere((loc) => loc.locationId == value);
                await locationProvider.selectLocation(newLocation);
                _load();
              },
            ),
            const SizedBox(height: 10),
          ],
          InkWell(
            onTap: _pickRange,
            borderRadius: BorderRadius.circular(8),
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
              decoration: BoxDecoration(
                border: Border.all(
                    color: isDark
                        ? AppColors.darkDivider
                        : AppColors.lightDivider),
                borderRadius: BorderRadius.circular(8),
              ),
              child: Row(
                children: [
                  const Icon(Icons.date_range,
                      size: 18, color: AppColors.primary),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      '${_dateLabel.format(_range.start)}  -  ${_dateLabel.format(_range.end)}',
                      style: TextStyle(
                          fontSize: 13.5,
                          color: isDark
                              ? AppColors.darkText
                              : AppColors.lightText),
                    ),
                  ),
                  Icon(Icons.expand_more,
                      size: 18,
                      color:
                          isDark ? AppColors.darkTextLight : Colors.grey[600]),
                ],
              ),
            ),
          ),
          if (_needsMaterial && _materials.isNotEmpty) ...[
            const SizedBox(height: 10),
            DropdownButtonFormField<int>(
              initialValue: _materialId,
              isExpanded: true,
              decoration: const InputDecoration(
                labelText: 'Raw material',
                border: OutlineInputBorder(),
                isDense: true,
              ),
              items: _materials
                  .map((m) => DropdownMenuItem(
                        value: m.itemId,
                        child: Text(m.name, overflow: TextOverflow.ellipsis),
                      ))
                  .toList(),
              onChanged: (value) {
                setState(() => _materialId = value);
                _load();
              },
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildBody(bool isDark) {
    if (_isLoading) return const Center(child: CircularProgressIndicator());

    if (_errorMessage != null) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(Icons.error_outline, size: 44, color: AppColors.error),
              const SizedBox(height: 12),
              Text(_errorMessage!,
                  textAlign: TextAlign.center,
                  style: TextStyle(
                      color:
                          isDark ? AppColors.darkTextLight : Colors.grey[600])),
              const SizedBox(height: 14),
              ElevatedButton(onPressed: _load, child: const Text('Retry')),
            ],
          ),
        ),
      );
    }

    final report = _report;
    if (report == null) {
      return Center(
        child: Text('Pick a range to run this report',
            style: TextStyle(
                color: isDark ? AppColors.darkTextLight : Colors.grey[600])),
      );
    }

    return ListView(
      padding: const EdgeInsets.all(12),
      children: [
        if (report.summary.isNotEmpty) _buildSummary(report, isDark),
        const SizedBox(height: 12),
        if (report.isEmpty)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 40),
            child: Column(
              children: [
                Icon(Icons.bar_chart,
                    size: 48,
                    color: isDark ? Colors.grey[700] : Colors.grey[300]),
                const SizedBox(height: 10),
                Text('No rows in this period',
                    style: TextStyle(
                        color: isDark
                            ? AppColors.darkTextLight
                            : Colors.grey[500])),
              ],
            ),
          )
        else
          _buildTable(report, isDark),
      ],
    );
  }

  Widget _buildSummary(ProductionReport report, bool isDark) {
    return Card(
      color: isDark ? AppColors.darkCard : Colors.white,
      elevation: 1,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: report.summary.entries.map((entry) {
            return Padding(
              padding: const EdgeInsets.symmetric(vertical: 3),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Expanded(
                    child: Text(_humanize(entry.key),
                        style: TextStyle(
                            fontSize: 13,
                            color: isDark
                                ? AppColors.darkTextLight
                                : Colors.grey[600])),
                  ),
                  Text(
                    _summaryValue(entry.value),
                    style: TextStyle(
                      fontSize: 14,
                      fontWeight: FontWeight.bold,
                      color: isDark ? AppColors.darkText : AppColors.lightText,
                    ),
                  ),
                ],
              ),
            );
          }).toList(),
        ),
      ),
    );
  }

  /// Horizontally scrollable: these reports carry up to 13 columns, which no
  /// phone fits. The table scrolls inside itself; the page does not.
  Widget _buildTable(ProductionReport report, bool isDark) {
    return Card(
      color: isDark ? AppColors.darkCard : Colors.white,
      elevation: 1,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: DataTable(
          headingRowHeight: 42,
          dataRowMinHeight: 38,
          dataRowMaxHeight: 48,
          columnSpacing: 22,
          columns: report.columns
              .map((c) => DataColumn(
                    numeric: c.isNumeric,
                    label: Text(
                      c.label,
                      style: const TextStyle(
                          fontWeight: FontWeight.bold, fontSize: 12.5),
                    ),
                  ))
              .toList(),
          rows: report.rows
              .map((row) => DataRow(
                    cells: report.columns
                        .map((c) => DataCell(Text(
                              _cell(row, c),
                              style: const TextStyle(fontSize: 12.5),
                            )))
                        .toList(),
                  ))
              .toList(),
        ),
      ),
    );
  }
}
