import 'dart:async';
import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';

import '../models/bi_settings.dart';
import '../models/permission_model.dart';
import '../providers/auth_provider.dart';
import '../providers/location_provider.dart';
import '../providers/permission_provider.dart';
import '../providers/theme_provider.dart';
import '../providers/connectivity_provider.dart';
import '../providers/offline_provider.dart';
import '../services/api_service.dart';
import '../utils/constants.dart';

/// Business Intelligence dashboard — mirrors the web /bi page:
/// Top Performers, Period Comparison, Slow-Moving Stock and Stock Suggestions,
/// all driven by the /api/reports/bi/* endpoints and scoped to the tenant.
class BusinessIntelligenceScreen extends StatefulWidget {
  const BusinessIntelligenceScreen({super.key});

  @override
  State<BusinessIntelligenceScreen> createState() =>
      _BusinessIntelligenceScreenState();
}

class _BusinessIntelligenceScreenState
    extends State<BusinessIntelligenceScreen> {
  final ApiService _api = ApiService();
  final NumberFormat _money = NumberFormat('#,##0', 'en_US');

  bool _loading = true;
  String? _error;

  late DateTime _start;
  late DateTime _end;

  Map<String, dynamic>? _topItems;
  Map<String, dynamic>? _periodCmp;
  Map<String, dynamic>? _slowMoving;
  Map<String, dynamic>? _stockSugg;

  // Report thresholds -- tenant-wide, admin-editable (see _showSettingsSheet).
  // Fetched once up front since _load() below needs them for its 4 calls.
  BiSettings _settings = BiSettings.fallback;

  @override
  void initState() {
    super.initState();
    final now = DateTime.now();
    _start =
        DateTime(now.year, now.month, 1); // month-to-date (matches web default)
    _end = now;
    _initializeLocationAndLoad();
  }

  String get _sd => DateFormat('yyyy-MM-dd').format(_start);
  String get _ed => DateFormat('yyyy-MM-dd').format(_end);

  /// Initialize the (app-wide) LocationProvider for this module -- it is a
  /// no-op if the Home dashboard already loaded locations for 'sales', and
  /// it self-hides the selector below for single-location tenants.
  Future<void> _initializeLocationAndLoad() async {
    if (mounted) {
      final authProvider = context.read<AuthProvider>();
      final locationProvider = context.read<LocationProvider>();
      final userLocationId = authProvider.user?.locationId;
      await locationProvider.initialize(
        moduleId: 'sales',
        userLocationId: userLocationId,
      );
    }
    final settingsResponse = await _api.getBiSettings();
    if (mounted && settingsResponse.isSuccess && settingsResponse.data != null) {
      _settings = settingsResponse.data!;
    }
    await _load();
  }

  // Each of the 4 BI widgets is cached under its own key, scoped to the
  // current date range + location -- a different filter combo is simply
  // "nothing cached yet" offline, never a stale result for the wrong filter.
  String _cacheKey(String section) =>
      'bi_${section}_${_sd}_${_ed}_loc${mounted ? context.read<LocationProvider>().selectedLocation?.locationId ?? 'all' : 'all'}'
      '_${_settings.topItemsCount}_${_settings.topItemsSort}_${_settings.periodComparisonCount}'
      '_${_settings.slowMovingDays}_${_settings.slowMovingCount}_${_settings.stockSuggestionsCount}';

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });

    final selectedLocationId = mounted
        ? context.read<LocationProvider>().selectedLocation?.locationId
        : null;
    final connectivityProvider = context.read<ConnectivityProvider>();
    final offlineProvider = context.read<OfflineProvider>();
    final topItemsKey = _cacheKey('top_items');
    final periodCmpKey = _cacheKey('period_cmp');
    final slowMovingKey = _cacheKey('slow_moving');
    final stockSuggKey = _cacheKey('stock_sugg');

    if (!connectivityProvider.isOnline) {
      final hadCache = await _loadFromCache(
          offlineProvider, topItemsKey, periodCmpKey, slowMovingKey, stockSuggKey);
      if (!hadCache && mounted) {
        setState(() {
          _loading = false;
          _error = 'No internet connection. Connect to load business intelligence.';
        });
      }
      return;
    }

    final results = await Future.wait([
      _api.getBiTopItems(
          startDate: _sd,
          endDate: _ed,
          sortBy: _settings.topItemsSort,
          limit: _settings.topItemsCount,
          locationId: selectedLocationId),
      _api.getBiPeriodComparison(
          startDate: _sd,
          endDate: _ed,
          limit: _settings.periodComparisonCount,
          locationId: selectedLocationId),
      _api.getBiSlowMoving(
          days: _settings.slowMovingDays,
          limit: _settings.slowMovingCount,
          locationId: selectedLocationId),
      _api.getBiStockSuggestions(
          startDate: _sd,
          endDate: _ed,
          limit: _settings.stockSuggestionsCount,
          locationId: selectedLocationId),
    ]);

    if (!mounted) return;

    if (!results[0].isSuccess) {
      // Online call failed (e.g. connectivity dropped mid-request) -- fall
      // back to the cached snapshots before showing an error.
      final hadCache = await _loadFromCache(
          offlineProvider, topItemsKey, periodCmpKey, slowMovingKey, stockSuggKey);
      if (!hadCache && mounted) {
        setState(() {
          _loading = false;
          final msg = results[0].message;
          _error = msg.isNotEmpty ? msg : 'Failed to load business intelligence';
        });
      }
      return;
    }

    if (results[0].data != null) {
      unawaited(offlineProvider.cacheSnapshot(topItemsKey, jsonEncode(results[0].data)));
    }
    if (results[1].data != null) {
      unawaited(offlineProvider.cacheSnapshot(periodCmpKey, jsonEncode(results[1].data)));
    }
    if (results[2].data != null) {
      unawaited(offlineProvider.cacheSnapshot(slowMovingKey, jsonEncode(results[2].data)));
    }
    if (results[3].data != null) {
      unawaited(offlineProvider.cacheSnapshot(stockSuggKey, jsonEncode(results[3].data)));
    }

    setState(() {
      _loading = false;
      _topItems = results[0].data;
      _periodCmp = results[1].data;
      _slowMoving = results[2].data;
      _stockSugg = results[3].data;
    });
  }

  /// Returns true if the primary (top items) snapshot existed and was
  /// loaded -- the other three are best-effort, same gating as the online
  /// path above which only treats results[0] as the make-or-break call.
  Future<bool> _loadFromCache(
    OfflineProvider offlineProvider,
    String topItemsKey,
    String periodCmpKey,
    String slowMovingKey,
    String stockSuggKey,
  ) async {
    final topItemsJson = await offlineProvider.getSnapshot(topItemsKey);
    if (topItemsJson == null) return false;

    final periodCmpJson = await offlineProvider.getSnapshot(periodCmpKey);
    final slowMovingJson = await offlineProvider.getSnapshot(slowMovingKey);
    final stockSuggJson = await offlineProvider.getSnapshot(stockSuggKey);

    if (mounted) {
      setState(() {
        _loading = false;
        _topItems = jsonDecode(topItemsJson) as Map<String, dynamic>;
        _periodCmp = periodCmpJson == null
            ? null
            : jsonDecode(periodCmpJson) as Map<String, dynamic>;
        _slowMoving = slowMovingJson == null
            ? null
            : jsonDecode(slowMovingJson) as Map<String, dynamic>;
        _stockSugg = stockSuggJson == null
            ? null
            : jsonDecode(stockSuggJson) as Map<String, dynamic>;
      });
    }
    return true;
  }

  Future<void> _pickRange() async {
    final picked = await showDateRangePicker(
      context: context,
      firstDate: DateTime(2020),
      lastDate: DateTime.now(),
      initialDateRange: DateTimeRange(start: _start, end: _end),
    );
    if (picked != null) {
      setState(() {
        _start = picked.start;
        _end = picked.end;
      });
      _load();
    }
  }

  Future<void> _showSettingsSheet() async {
    final isDark = context.read<ThemeProvider>().isDarkMode;
    final saved = await showModalBottomSheet<BiSettings>(
      context: context,
      isScrollControlled: true,
      backgroundColor: isDark ? AppColors.darkCard : Colors.white,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (_) => _BiSettingsSheet(initial: _settings, api: _api),
    );
    if (saved != null && mounted) {
      setState(() => _settings = saved);
      _load();
    }
  }

  List<Map<String, dynamic>> _rows(Map<String, dynamic>? data) {
    final raw = data?['rows'];
    if (raw is List) return raw.cast<Map<String, dynamic>>();
    return const [];
  }

  num _summary(Map<String, dynamic>? data, String key) {
    final s = data?['summary'];
    if (s is Map && s[key] is num) return s[key] as num;
    return 0;
  }

  String _fmtMoney(num v) => '${_money.format(v)} TZS';

  @override
  Widget build(BuildContext context) {
    final isDark = context.watch<ThemeProvider>().isDarkMode;
    final isAdmin =
        context.watch<PermissionProvider>().hasPermission(PermissionIds.employees);
    return Scaffold(
      backgroundColor: isDark ? AppColors.darkBackground : Colors.grey.shade100,
      appBar: AppBar(
        title: const Text('Business Intelligence'),
        actions: [
          if (isAdmin)
            IconButton(
              icon: const Icon(Icons.tune_rounded),
              tooltip: 'Report settings',
              onPressed: _loading ? null : _showSettingsSheet,
            ),
          IconButton(
            icon: const Icon(Icons.refresh_rounded),
            onPressed: _loading ? null : _load,
          ),
        ],
      ),
      body: Column(
        children: [
          _locationBar(isDark),
          _dateBar(isDark),
          Expanded(child: _body(isDark)),
        ],
      ),
    );
  }

  // ── Stock location selector ──────────────────────────────────────────────
  // Self-hides for single-location tenants, same as Home's dashboard switcher.
  Widget _locationBar(bool isDark) {
    return Consumer<LocationProvider>(
      builder: (context, locationProvider, child) {
        if (!locationProvider.hasMultipleLocations) {
          return const SizedBox.shrink();
        }

        return Container(
          width: double.infinity,
          padding: const EdgeInsets.fromLTRB(16, 10, 16, 0),
          color: isDark ? AppColors.darkCard : Colors.white,
          child: Row(
            children: [
              const Icon(Icons.store, color: AppColors.primary, size: 18),
              const SizedBox(width: 10),
              Expanded(
                child: DropdownButtonHideUnderline(
                  child: DropdownButton<int>(
                    value: locationProvider.selectedLocation?.locationId,
                    isExpanded: true,
                    hint: Text(
                      'Select Location',
                      style: TextStyle(color: _muted(isDark)),
                    ),
                    style: TextStyle(
                      color: _strong(isDark),
                      fontSize: 14,
                      fontWeight: FontWeight.w500,
                    ),
                    dropdownColor: isDark ? AppColors.darkCard : Colors.white,
                    icon: Icon(Icons.arrow_drop_down, color: _muted(isDark)),
                    items: locationProvider.allowedLocations.map((location) {
                      return DropdownMenuItem<int>(
                        value: location.locationId,
                        child: Text(location.locationName),
                      );
                    }).toList(),
                    onChanged: (newLocationId) async {
                      if (newLocationId == null) return;
                      final newLocation = locationProvider.allowedLocations
                          .firstWhere((loc) => loc.locationId == newLocationId);
                      await locationProvider.selectLocation(newLocation);
                      // Refetch BI data scoped to the newly selected location.
                      await _load();
                    },
                  ),
                ),
              ),
            ],
          ),
        );
      },
    );
  }

  Widget _dateBar(bool isDark) {
    final fmt = DateFormat('dd MMM');
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.fromLTRB(16, 10, 16, 10),
      color: isDark ? AppColors.darkCard : Colors.white,
      child: Align(
        alignment: Alignment.centerLeft,
        child: ActionChip(
          avatar: const Icon(Icons.calendar_today_rounded,
              size: 16, color: AppColors.primary),
          label: Text('${fmt.format(_start)} – ${fmt.format(_end)}'),
          onPressed: _pickRange,
        ),
      ),
    );
  }

  Widget _body(bool isDark) {
    if (_loading) return const Center(child: CircularProgressIndicator());
    if (_error != null) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(Icons.error_outline, size: 48, color: AppColors.error),
            const SizedBox(height: 12),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 24),
              child: Text(_error!,
                  textAlign: TextAlign.center,
                  style: const TextStyle(color: AppColors.error)),
            ),
            const SizedBox(height: 16),
            ElevatedButton(onPressed: _load, child: const Text('Retry')),
          ],
        ),
      );
    }

    return RefreshIndicator(
      onRefresh: _load,
      child: ListView(
        padding: const EdgeInsets.fromLTRB(12, 12, 12, 28),
        children: [
          _kpiRow(isDark),
          const SizedBox(height: 8),
          _topPerformers(isDark),
          _periodComparison(isDark),
          _slowMovingSection(isDark),
          _stockSuggestionsSection(isDark),
        ],
      ),
    );
  }

  // ── KPI summary cards ──────────────────────────────────────────────────────
  Widget _kpiRow(bool isDark) {
    final kpis = [
      _Kpi('Revenue', _fmtMoney(_summary(_topItems, 'total_revenue')),
          Icons.payments_rounded, AppColors.primary),
      _Kpi('Items Sold', '${_summary(_topItems, 'item_count').toInt()}',
          Icons.inventory_2_rounded, AppColors.success),
      _Kpi(
          'Slow-Moving',
          '${_summary(_slowMoving, 'total_idle_items').toInt()}',
          Icons.hourglass_bottom_rounded,
          AppColors.warning),
      _Kpi('To Restock', '${_summary(_stockSugg, 'items_to_restock').toInt()}',
          Icons.add_shopping_cart_rounded, AppColors.error),
    ];
    return GridView.count(
      crossAxisCount: 2,
      shrinkWrap: true,
      physics: const NeverScrollableScrollPhysics(),
      childAspectRatio: 2.4,
      mainAxisSpacing: 8,
      crossAxisSpacing: 8,
      children: kpis.map((k) => _kpiCard(k, isDark)).toList(),
    );
  }

  Widget _kpiCard(_Kpi k, bool isDark) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      decoration: BoxDecoration(
        color: isDark ? AppColors.darkCard : Colors.white,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: k.color.withValues(alpha: 0.25)),
      ),
      child: Row(
        children: [
          Container(
            padding: const EdgeInsets.all(8),
            decoration: BoxDecoration(
              color: k.color.withValues(alpha: 0.12),
              borderRadius: BorderRadius.circular(10),
            ),
            child: Icon(k.icon, color: k.color, size: 20),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(k.label,
                    style: TextStyle(
                        fontSize: 11,
                        color: isDark
                            ? AppColors.darkTextLight
                            : AppColors.textLight)),
                const SizedBox(height: 2),
                Text(k.value,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.bold,
                        color: isDark ? AppColors.darkText : AppColors.text)),
              ],
            ),
          ),
        ],
      ),
    );
  }

  // ── Section shell ──────────────────────────────────────────────────────────
  Widget _section(
      bool isDark, String title, IconData icon, List<Widget> children) {
    return Container(
      margin: const EdgeInsets.only(top: 8),
      decoration: BoxDecoration(
        color: isDark ? AppColors.darkCard : Colors.white,
        borderRadius: BorderRadius.circular(14),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 14, 16, 8),
            child: Row(
              children: [
                Icon(icon, size: 18, color: AppColors.primary),
                const SizedBox(width: 8),
                Text(title,
                    style: TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.bold,
                        color: isDark ? AppColors.darkText : AppColors.text)),
              ],
            ),
          ),
          if (children.isEmpty)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 4, 16, 16),
              child: Text('No data for this period',
                  style: TextStyle(
                      fontSize: 13,
                      color: isDark
                          ? AppColors.darkTextLight
                          : AppColors.textLight)),
            )
          else
            ...children,
          const SizedBox(height: 6),
        ],
      ),
    );
  }

  Color _muted(bool isDark) =>
      isDark ? AppColors.darkTextLight : AppColors.textLight;
  Color _strong(bool isDark) => isDark ? AppColors.darkText : AppColors.text;

  // ── Top Performers ─────────────────────────────────────────────────────────
  Widget _topPerformers(bool isDark) {
    final rows = _rows(_topItems);
    return _section(isDark, 'Top Performers', Icons.emoji_events_rounded,
        rows.map((r) => _topRow(r, isDark)).toList());
  }

  Widget _topRow(Map<String, dynamic> r, bool isDark) {
    final share = (r['revenue_share_percent'] as num?)?.toDouble() ?? 0;
    final margin = (r['margin_percent'] as num?)?.toDouble() ?? 0;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              SizedBox(
                width: 26,
                child: Text('#${r['rank']}',
                    style: TextStyle(
                        fontWeight: FontWeight.bold, color: _muted(isDark))),
              ),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('${r['item_name'] ?? ''}',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                            fontWeight: FontWeight.w600,
                            color: _strong(isDark))),
                    Text(
                        '${r['category'] ?? ''} · ${(r['quantity'] as num?)?.toInt() ?? 0} sold',
                        style: TextStyle(fontSize: 11, color: _muted(isDark))),
                  ],
                ),
              ),
              Column(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  Text(_fmtMoney((r['revenue'] as num?) ?? 0),
                      style: const TextStyle(
                          fontWeight: FontWeight.bold,
                          color: AppColors.primary)),
                  Text('Profit ${_money.format((r['profit'] as num?) ?? 0)}',
                      style: const TextStyle(
                          fontSize: 11, color: AppColors.success)),
                ],
              ),
            ],
          ),
          const SizedBox(height: 6),
          ClipRRect(
            borderRadius: BorderRadius.circular(4),
            child: LinearProgressIndicator(
              value: (share / 100).clamp(0.0, 1.0),
              minHeight: 5,
              backgroundColor: _muted(isDark).withValues(alpha: 0.15),
              valueColor: const AlwaysStoppedAnimation(AppColors.primary),
            ),
          ),
          const SizedBox(height: 3),
          Text(
              '${share.toStringAsFixed(1)}% of revenue · ${margin.toStringAsFixed(1)}% margin',
              style: TextStyle(fontSize: 10, color: _muted(isDark))),
        ],
      ),
    );
  }

  // ── Period Comparison ────────────────────────────────────────────────────────
  Widget _periodComparison(bool isDark) {
    final rows = _rows(_periodCmp);
    return _section(
        isDark,
        'Period Comparison (vs previous)',
        Icons.compare_arrows_rounded,
        rows.map((r) => _cmpRow(r, isDark)).toList());
  }

  Widget _cmpRow(Map<String, dynamic> r, bool isDark) {
    final qtyChange = (r['qty_change_percent'] as num?)?.toDouble() ?? 0;
    final profitChange = (r['profit_change_percent'] as num?)?.toDouble() ?? 0;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('${r['item_name'] ?? ''}',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                        fontWeight: FontWeight.w600, color: _strong(isDark))),
                Text(
                    'Qty ${(r['current_quantity'] as num?)?.toInt() ?? 0} vs ${(r['previous_quantity'] as num?)?.toInt() ?? 0}',
                    style: TextStyle(fontSize: 11, color: _muted(isDark))),
              ],
            ),
          ),
          _deltaChip('Qty', qtyChange),
          const SizedBox(width: 6),
          _deltaChip('Profit', profitChange),
        ],
      ),
    );
  }

  Widget _deltaChip(String label, double pct) {
    final up = pct >= 0;
    final color = up ? AppColors.success : AppColors.error;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(6),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(up ? Icons.arrow_drop_up : Icons.arrow_drop_down,
              size: 16, color: color),
          Text('$label ${pct.abs().toStringAsFixed(0)}%',
              style: TextStyle(
                  fontSize: 11, fontWeight: FontWeight.w600, color: color)),
        ],
      ),
    );
  }

  // ── Slow-Moving ──────────────────────────────────────────────────────────────
  Widget _slowMovingSection(bool isDark) {
    final rows = _rows(_slowMoving);
    return _section(isDark, 'Slow-Moving Stock', Icons.hourglass_bottom_rounded,
        rows.map((r) => _slowRow(r, isDark)).toList());
  }

  Widget _slowRow(Map<String, dynamic> r, bool isDark) {
    final days = (r['days_since_last_sale'] as num?)?.toInt();
    final badgeColor = days == null
        ? AppColors.error
        : days > 90
            ? AppColors.error
            : days > 30
                ? AppColors.warning
                : AppColors.success;
    final badgeText = days == null ? 'Never sold' : '$days days idle';
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('${r['item_name'] ?? ''}',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                        fontWeight: FontWeight.w600, color: _strong(isDark))),
                Text(
                    'Stock ${(r['stock_qty'] as num?)?.toInt() ?? 0} · ${_fmtMoney((r['stock_value'] as num?) ?? 0)}',
                    style: TextStyle(fontSize: 11, color: _muted(isDark))),
              ],
            ),
          ),
          _pill(badgeText, badgeColor),
        ],
      ),
    );
  }

  // ── Stock Suggestions ──────────────────────────────────────────────────────
  Widget _stockSuggestionsSection(bool isDark) {
    final rows = _rows(_stockSugg);
    return _section(
        isDark,
        'Stock Suggestions (reorder)',
        Icons.add_shopping_cart_rounded,
        rows.map((r) => _suggRow(r, isDark)).toList());
  }

  Widget _suggRow(Map<String, dynamic> r, bool isDark) {
    final daysLeft = (r['days_of_stock'] as num?)?.toInt();
    final urgencyColor = daysLeft == null
        ? AppColors.warning
        : daysLeft < 7
            ? AppColors.error
            : daysLeft < 14
                ? AppColors.warning
                : AppColors.success;
    final order = (r['suggested_order_qty'] as num?)?.toInt() ?? 0;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('${r['item_name'] ?? ''}',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                        fontWeight: FontWeight.w600, color: _strong(isDark))),
                Text(
                    'Stock ${(r['stock_qty'] as num?)?.toInt() ?? 0} · '
                    '${daysLeft == null ? '—' : '$daysLeft d left'} · '
                    '${((r['daily_velocity'] as num?)?.toDouble() ?? 0).toStringAsFixed(1)}/day',
                    style: TextStyle(fontSize: 11, color: _muted(isDark))),
              ],
            ),
          ),
          Column(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              _pill('Order $order', urgencyColor),
            ],
          ),
        ],
      ),
    );
  }

  Widget _pill(String text, Color color) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(8),
      ),
      child: Text(text,
          style: TextStyle(
              fontSize: 11, fontWeight: FontWeight.w600, color: color)),
    );
  }
}

class _Kpi {
  final String label;
  final String value;
  final IconData icon;
  final Color color;
  _Kpi(this.label, this.value, this.icon, this.color);
}

/// Admin-only sheet to edit the thresholds the 4 BI reports fall back to.
/// Tenant-wide (stored in app_config server-side), so saving affects every
/// BI viewer, not just this device.
class _BiSettingsSheet extends StatefulWidget {
  final BiSettings initial;
  final ApiService api;

  const _BiSettingsSheet({required this.initial, required this.api});

  @override
  State<_BiSettingsSheet> createState() => _BiSettingsSheetState();
}

class _BiSettingsSheetState extends State<_BiSettingsSheet> {
  late final TextEditingController _topItemsCountCtrl;
  late final TextEditingController _periodComparisonCountCtrl;
  late final TextEditingController _slowMovingDaysCtrl;
  late final TextEditingController _slowMovingCountCtrl;
  late final TextEditingController _stockSuggestionsCountCtrl;
  late String _topItemsSort;
  bool _saving = false;

  static const _sortOptions = ['revenue', 'quantity', 'profit', 'margin'];

  @override
  void initState() {
    super.initState();
    final s = widget.initial;
    _topItemsCountCtrl = TextEditingController(text: '${s.topItemsCount}');
    _periodComparisonCountCtrl = TextEditingController(text: '${s.periodComparisonCount}');
    _slowMovingDaysCtrl = TextEditingController(text: '${s.slowMovingDays}');
    _slowMovingCountCtrl = TextEditingController(text: '${s.slowMovingCount}');
    _stockSuggestionsCountCtrl = TextEditingController(text: '${s.stockSuggestionsCount}');
    _topItemsSort = s.topItemsSort;
  }

  @override
  void dispose() {
    _topItemsCountCtrl.dispose();
    _periodComparisonCountCtrl.dispose();
    _slowMovingDaysCtrl.dispose();
    _slowMovingCountCtrl.dispose();
    _stockSuggestionsCountCtrl.dispose();
    super.dispose();
  }

  int _parse(TextEditingController c, int fallback) => int.tryParse(c.text.trim()) ?? fallback;

  Future<void> _save() async {
    setState(() => _saving = true);
    final settings = BiSettings(
      topItemsCount: _parse(_topItemsCountCtrl, widget.initial.topItemsCount),
      topItemsSort: _topItemsSort,
      periodComparisonCount:
          _parse(_periodComparisonCountCtrl, widget.initial.periodComparisonCount),
      slowMovingDays: _parse(_slowMovingDaysCtrl, widget.initial.slowMovingDays),
      slowMovingCount: _parse(_slowMovingCountCtrl, widget.initial.slowMovingCount),
      stockSuggestionsCount:
          _parse(_stockSuggestionsCountCtrl, widget.initial.stockSuggestionsCount),
    );
    final result = await widget.api.saveBiSettings(settings);
    if (!mounted) return;
    setState(() => _saving = false);
    if (result.isSuccess && result.data != null) {
      Navigator.pop(context, result.data);
    } else {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(result.message), backgroundColor: AppColors.error),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final isDark = context.watch<ThemeProvider>().isDarkMode;
    final textColor = isDark ? AppColors.darkText : AppColors.text;

    return Padding(
      padding: EdgeInsets.fromLTRB(
          20, 16, 20, 16 + MediaQuery.of(context).viewInsets.bottom),
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Center(
              child: Container(
                width: 40,
                height: 4,
                margin: const EdgeInsets.only(bottom: 16),
                decoration: BoxDecoration(
                  color: isDark ? AppColors.darkDivider : AppColors.lightDivider,
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
            ),
            Text('Report Settings',
                style: TextStyle(
                    fontSize: 17, fontWeight: FontWeight.bold, color: textColor)),
            const SizedBox(height: 4),
            Text(
              'Applies to every Business Intelligence viewer in this business.',
              style: TextStyle(
                  fontSize: 12,
                  color: isDark ? AppColors.darkTextLight : AppColors.textLight),
            ),
            const SizedBox(height: 16),
            Row(
              children: [
                Expanded(
                  flex: 2,
                  child: _numberField('Top items to show', _topItemsCountCtrl),
                ),
                const SizedBox(width: 10),
                Expanded(
                  flex: 3,
                  child: DropdownButtonFormField<String>(
                    initialValue: _topItemsSort,
                    decoration: const InputDecoration(
                      labelText: 'Sort by',
                      border: OutlineInputBorder(),
                      isDense: true,
                    ),
                    items: _sortOptions
                        .map((o) => DropdownMenuItem(
                            value: o, child: Text(o[0].toUpperCase() + o.substring(1))))
                        .toList(),
                    onChanged: (v) {
                      if (v != null) setState(() => _topItemsSort = v);
                    },
                  ),
                ),
              ],
            ),
            const SizedBox(height: 14),
            _numberField('Period comparison items', _periodComparisonCountCtrl),
            const SizedBox(height: 14),
            Row(
              children: [
                Expanded(child: _numberField('Slow-moving: idle days', _slowMovingDaysCtrl)),
                const SizedBox(width: 10),
                Expanded(child: _numberField('Slow-moving: max items', _slowMovingCountCtrl)),
              ],
            ),
            const SizedBox(height: 14),
            _numberField('Stock suggestions: max items', _stockSuggestionsCountCtrl),
            const SizedBox(height: 20),
            SizedBox(
              width: double.infinity,
              child: ElevatedButton(
                onPressed: _saving ? null : _save,
                style: ElevatedButton.styleFrom(
                  backgroundColor: AppColors.primary,
                  foregroundColor: Colors.white,
                  padding: const EdgeInsets.symmetric(vertical: 14),
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                ),
                child: _saving
                    ? const SizedBox(
                        width: 18,
                        height: 18,
                        child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white),
                      )
                    : const Text('Save Settings'),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _numberField(String label, TextEditingController controller) {
    return TextFormField(
      controller: controller,
      keyboardType: TextInputType.number,
      decoration: InputDecoration(
        labelText: label,
        border: const OutlineInputBorder(),
        isDense: true,
      ),
    );
  }
}
