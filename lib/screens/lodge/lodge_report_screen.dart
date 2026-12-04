import 'dart:async';
import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../../models/lodge.dart';
import '../../models/permission_model.dart';
import '../../models/stock_location.dart';
import '../../providers/connectivity_provider.dart';
import '../../providers/location_provider.dart';
import '../../providers/offline_provider.dart';
import '../../providers/permission_provider.dart';
import '../../providers/theme_provider.dart';
import '../../services/api_service.dart';
import '../../utils/constants.dart';
import '../../utils/formatters.dart';
import 'lodge_theme.dart';

/// `GET lodge/report` -- README 3.14: period summary + per-room breakdown +
/// guest list. Date range only when the user holds
/// lodge_reports_date_range_filter; otherwise the server forces this month.
class LodgeReportScreen extends StatefulWidget {
  const LodgeReportScreen({super.key});

  @override
  State<LodgeReportScreen> createState() => _LodgeReportScreenState();
}

class _LodgeReportScreenState extends State<LodgeReportScreen> {
  final ApiService _apiService = ApiService();

  DateTime _startDate = DateTime(DateTime.now().year, DateTime.now().month, 1);
  DateTime _endDate = DateTime.now();
  LodgeReport? _report;
  bool _isLoading = true;
  String? _errorMessage;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _initializeLocation());
  }

  /// Lodge rooms do have a stock location (ospos_lodge_rooms.location_id),
  /// and api/lodge/report already accepts location_id -- it defaults to -1
  /// (all locations) server-side, same as omitting it here did before this
  /// filter existed. 'sales' matches Lodge.php's own _locations() helper
  /// (Stock_location->get_allowed_locations('sales')), same module key the
  /// other reports screens use since lodge has no permission of its own.
  Future<void> _initializeLocation() async {
    if (!mounted) return;
    await context.read<LocationProvider>().initialize(moduleId: 'sales');
    if (!mounted) return;
    _load();
  }

  String _cacheKey(int? locationId) =>
      'lodge_report_${Formatters.formatDateForApi(_startDate)}_'
      '${Formatters.formatDateForApi(_endDate)}_${locationId ?? 'all'}';

  Future<void> _load() async {
    setState(() {
      _isLoading = true;
      _errorMessage = null;
    });

    final connectivityProvider = context.read<ConnectivityProvider>();
    final offlineProvider = context.read<OfflineProvider>();
    final selectedLocationId =
        context.read<LocationProvider>().selectedLocation?.locationId;

    if (!connectivityProvider.isOnline) {
      final hadCache = await _loadFromCache(offlineProvider, selectedLocationId);
      if (!hadCache && mounted) {
        setState(() {
          _isLoading = false;
          _errorMessage = 'No internet connection. Connect to load the report.';
        });
      }
      return;
    }

    final response = await _apiService.getLodgeReport(
      startDate: Formatters.formatDateForApi(_startDate),
      endDate: Formatters.formatDateForApi(_endDate),
      locationId: selectedLocationId,
    );
    if (!mounted) return;

    if (response.isSuccess && response.data != null) {
      unawaited(offlineProvider.cacheSnapshot(
          _cacheKey(selectedLocationId), jsonEncode(response.data!.toJson())));
      setState(() {
        _isLoading = false;
        _report = response.data;
      });
    } else {
      final hadCache = await _loadFromCache(offlineProvider, selectedLocationId);
      if (!hadCache && mounted) {
        setState(() {
          _isLoading = false;
          _errorMessage = response.message;
        });
      }
    }
  }

  /// Returns true if a cached snapshot existed and was loaded.
  Future<bool> _loadFromCache(OfflineProvider offlineProvider, int? locationId) async {
    final cachedJson = await offlineProvider.getSnapshot(_cacheKey(locationId));
    if (cachedJson == null) return false;

    if (mounted) {
      setState(() {
        _isLoading = false;
        _report = LodgeReport.fromJson(jsonDecode(cachedJson));
        _errorMessage = null;
      });
    }
    return true;
  }

  Future<void> _pickRange() async {
    final picked = await showDateRangePicker(
      context: context,
      firstDate: DateTime(DateTime.now().year - 3),
      lastDate: DateTime.now(),
      initialDateRange: DateTimeRange(start: _startDate, end: _endDate),
    );
    if (picked == null) return;
    setState(() {
      _startDate = picked.start;
      _endDate = picked.end;
    });
    _load();
  }

  @override
  Widget build(BuildContext context) {
    final isDark = context.watch<ThemeProvider>().isDarkMode;
    final permissions = context.watch<PermissionProvider>();

    return Scaffold(
      backgroundColor:
          isDark ? AppColors.darkBackground : AppColors.lightBackground,
      appBar: LodgeTheme.appBar(
        isDark: isDark,
        eyebrow: 'Performance',
        title: 'Report',
        actions: [
          if (permissions
              .hasPermission(PermissionIds.lodgeReportsDateRangeFilter))
            IconButton(
                icon: const Icon(Icons.date_range, size: 20),
                onPressed: _pickRange),
        ],
      ),
      body: _buildBody(isDark),
    );
  }

  Widget _buildBody(bool isDark) {
    if (_isLoading) return const Center(child: CircularProgressIndicator());
    if (_errorMessage != null || _report == null) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(_errorMessage ?? 'Not found'),
            const SizedBox(height: 12),
            ElevatedButton(onPressed: _load, child: const Text('Try again')),
          ],
        ),
      );
    }

    final t = _report!.totals;
    final locationProvider = context.watch<LocationProvider>();

    return RefreshIndicator(
      onRefresh: _load,
      child: ListView(
        padding: const EdgeInsets.all(14),
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  '${Formatters.formatDateForApi(_startDate)} to ${Formatters.formatDateForApi(_endDate)}',
                  style: TextStyle(
                      fontSize: 12.5,
                      color: isDark
                          ? AppColors.darkTextLight
                          : AppColors.lightTextLight),
                ),
              ),
              if (locationProvider.hasMultipleLocations &&
                  locationProvider.selectedLocation != null)
                PopupMenuButton<StockLocation>(
                  offset: const Offset(0, 30),
                  color: isDark ? AppColors.darkCard : Colors.white,
                  onSelected: (location) async {
                    await locationProvider.selectLocation(location);
                    _load();
                  },
                  itemBuilder: (context) => locationProvider.allowedLocations
                      .map((location) => PopupMenuItem<StockLocation>(
                            value: location,
                            child: Row(
                              children: [
                                Icon(
                                  location.locationId ==
                                          locationProvider
                                              .selectedLocation?.locationId
                                      ? Icons.check_circle
                                      : Icons.radio_button_unchecked,
                                  size: 18,
                                  color: location.locationId ==
                                          locationProvider
                                              .selectedLocation?.locationId
                                      ? AppColors.primary
                                      : Colors.grey,
                                ),
                                const SizedBox(width: 8),
                                Text(location.locationName),
                              ],
                            ),
                          ))
                      .toList(),
                  child: Container(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                    decoration: BoxDecoration(
                      color: AppColors.primary.withValues(alpha: 0.2),
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const Icon(Icons.location_on,
                            size: 14, color: AppColors.primary),
                        const SizedBox(width: 4),
                        Text(
                          locationProvider.selectedLocation!.locationName,
                          style: const TextStyle(
                              fontSize: 12,
                              color: AppColors.primary,
                              fontWeight: FontWeight.w500),
                        ),
                        const Icon(Icons.arrow_drop_down,
                            size: 16, color: AppColors.primary),
                      ],
                    ),
                  ),
                ),
            ],
          ),
          const SizedBox(height: 10),
          _netResultPanel(t),
          const SizedBox(height: 14),
          _collectedVsBalanceCard(t, isDark),
          const SizedBox(height: 14),
          Row(
            children: [
              Expanded(
                  child: _kpiTile('Occupancy',
                      '${t.occupancyPct.toStringAsFixed(0)}%', isDark)),
              const SizedBox(width: 10),
              Expanded(child: _kpiTile('Bookings', '${t.bookings}', isDark)),
              const SizedBox(width: 10),
              Expanded(
                  child: _kpiTile('Nights sold', '${t.nightsSold}', isDark)),
            ],
          ),
          const SizedBox(height: 20),
          Text('Rooms',
              style: LodgeTheme.display(
                  weight: FontWeight.w700,
                  size: 15,
                  color: isDark ? AppColors.darkText : AppColors.lightText)),
          const SizedBox(height: 8),
          ..._report!.rooms.map((r) => Card(
                color: isDark ? AppColors.darkCard : Colors.white,
                margin: const EdgeInsets.only(bottom: 6),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(16),
                  side: BorderSide(
                      color: isDark
                          ? AppColors.darkDivider
                          : AppColors.lightDivider),
                ),
                elevation: 0,
                child: ListTile(
                  leading: const LodgeArchIcon(),
                  title: Text(r.roomNumber,
                      style:
                          LodgeTheme.body(size: 15, weight: FontWeight.w600)),
                  subtitle: Text(
                      '${r.bookings} booking(s) · ${r.nightsSold} night(s) · '
                      '${r.occupancyPct.toStringAsFixed(0)}% occupancy'
                      '${r.maintenanceCost > 0 ? ' · Maintenance ${Formatters.formatCompactCurrency(r.maintenanceCost)}' : ''}'),
                  trailing: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    crossAxisAlignment: CrossAxisAlignment.end,
                    children: [
                      Text(Formatters.formatCompactCurrency(r.revenue),
                          style: LodgeTheme.display(
                              size: 17, weight: FontWeight.w700)),
                      if (r.balance > 0)
                        Padding(
                          padding: const EdgeInsets.only(top: 4),
                          child: Container(
                            padding: const EdgeInsets.symmetric(
                                horizontal: 8, vertical: 3),
                            decoration: BoxDecoration(
                                color: const Color(0xFFFEE2E2),
                                borderRadius: BorderRadius.circular(999)),
                            child: Text(
                                '${Formatters.formatCompactCurrency(r.balance)} due',
                                style: LodgeTheme.body(
                                    size: 11,
                                    weight: FontWeight.w600,
                                    color: const Color(0xFFB91C1C))),
                          ),
                        ),
                    ],
                  ),
                ),
              )),
          if (_report!.guests.isNotEmpty) ...[
            const SizedBox(height: 20),
            Text('Guest list',
                style: LodgeTheme.display(
                    weight: FontWeight.w700,
                    size: 15,
                    color: isDark ? AppColors.darkText : AppColors.lightText)),
            const SizedBox(height: 8),
            ..._report!.guests.map((g) => Card(
                  color: isDark ? AppColors.darkCard : Colors.white,
                  margin: const EdgeInsets.only(bottom: 6),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(16),
                    side: BorderSide(
                        color: isDark
                            ? AppColors.darkDivider
                            : AppColors.lightDivider),
                  ),
                  elevation: 0,
                  child: ListTile(
                    title: Text(g.guestName,
                        style: LodgeTheme.display(
                            size: 18, weight: FontWeight.w700)),
                    subtitle: Text([
                      if (g.roomNumber != null) 'Room ${g.roomNumber}',
                      if (g.checkInDate != null)
                        '${Formatters.formatDate(g.checkInDate)} → ${Formatters.formatDate(g.checkOutDate)}',
                      '${g.nights} night(s)',
                    ].join(' · ')),
                    trailing: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      crossAxisAlignment: CrossAxisAlignment.end,
                      children: [
                        Text(Formatters.formatCompactCurrency(g.total),
                            style: LodgeTheme.display(
                                size: 18, weight: FontWeight.w700)),
                        if (g.status == 'checked_in')
                          const Padding(
                              padding: EdgeInsets.only(top: 4),
                              child: LodgeStatusBadge(label: 'Checked in'))
                        else if (g.status != null)
                          Text(g.status!,
                              style: const TextStyle(
                                  fontSize: 11, color: Colors.grey)),
                      ],
                    ),
                  ),
                )),
          ],
        ],
      ),
    );
  }

  Widget _netResultPanel(LodgeReportTotals t) {
    return Container(
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
          color: AppColors.primaryDark,
          borderRadius: BorderRadius.circular(24)),
      padding: const EdgeInsets.fromLTRB(18, 20, 18, 16),
      child: Stack(
        children: [
          const Positioned(
            right: 0,
            top: 0,
            child: LodgeSkyline(width: 130, showBuildings: false),
          ),
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text('Net result',
                  style: TextStyle(fontSize: 13, color: Color(0xFFE9ECEF))),
              Text('TZS ${Formatters.formatCurrency(t.net)}',
                  style: LodgeTheme.display(
                      size: 36,
                      weight: FontWeight.w800,
                      color: Colors.white,
                      letterSpacing: -1)),
              const SizedBox(height: 10),
              Divider(color: AppColors.brandPrimary, height: 1),
              const SizedBox(height: 8),
              _heroRow('Revenue', Formatters.formatCurrency(t.revenue)),
              _heroRow('Expenses', '−${Formatters.formatCurrency(t.expenses)}'),
              _heroRow('Maintenance cost',
                  Formatters.formatCurrency(t.maintenanceCost)),
            ],
          ),
        ],
      ),
    );
  }

  Widget _heroRow(String label, String value) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 2),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Text(label,
              style: const TextStyle(fontSize: 14, color: Color(0xFFE9ECEF))),
          Text(value,
              style: const TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.w600,
                  color: Colors.white)),
        ],
      ),
    );
  }

  Widget _collectedVsBalanceCard(LodgeReportTotals t, bool isDark) {
    final pct = t.paid + t.balance > 0 ? t.paid / (t.paid + t.balance) : 1.0;
    return Container(
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        color: isDark ? AppColors.darkCard : Colors.white,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(
            color: isDark ? AppColors.darkDivider : AppColors.lightDivider),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('Collected vs balance',
              style: LodgeTheme.display(
                  size: 17,
                  weight: FontWeight.w700,
                  color: isDark ? AppColors.darkText : AppColors.lightText)),
          const SizedBox(height: 12),
          ClipRRect(
            borderRadius: BorderRadius.circular(999),
            child: SizedBox(
              height: 12,
              child: Row(
                children: [
                  Expanded(
                      flex: (pct * 1000).round().clamp(1, 1000),
                      child: Container(color: AppColors.brandPrimary)),
                  Expanded(
                      flex: ((1 - pct) * 1000).round().clamp(1, 1000),
                      child: Container(color: AppColors.error)),
                ],
              ),
            ),
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              Expanded(
                  child: _legendValue(
                      'Paid',
                      Formatters.formatCompactCurrency(t.paid),
                      AppColors.brandPrimary,
                      isDark ? AppColors.darkText : AppColors.lightText)),
              Expanded(
                  child: _legendValue(
                      'Balance',
                      Formatters.formatCompactCurrency(t.balance),
                      AppColors.error,
                      const Color(0xFFB91C1C))),
            ],
          ),
        ],
      ),
    );
  }

  Widget _legendValue(String label, String value, Color dot, Color valueColor) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
                width: 8,
                height: 8,
                decoration: BoxDecoration(color: dot, shape: BoxShape.circle)),
            const SizedBox(width: 6),
            Text(label, style: LodgeTheme.body(size: 12, color: Colors.grey)),
          ],
        ),
        Text(value,
            style: LodgeTheme.display(
                size: 22, weight: FontWeight.w700, color: valueColor)),
      ],
    );
  }

  Widget _kpiTile(String label, String value, bool isDark) {
    return Container(
      padding: const EdgeInsets.symmetric(vertical: 14, horizontal: 10),
      decoration: BoxDecoration(
        color: isDark ? AppColors.darkCard : Colors.white,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(
            color: isDark ? AppColors.darkDivider : AppColors.lightDivider),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(label,
              style: LodgeTheme.body(
                  size: 12,
                  color: isDark
                      ? AppColors.darkTextLight
                      : AppColors.lightTextLight)),
          Text(value,
              style: LodgeTheme.display(
                  size: 22,
                  weight: FontWeight.w700,
                  color: isDark ? AppColors.darkText : AppColors.lightText)),
        ],
      ),
    );
  }
}
