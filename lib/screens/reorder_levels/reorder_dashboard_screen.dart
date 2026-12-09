import 'dart:async';
import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:intl/intl.dart';
import '../../models/reorder_level.dart';
import '../../models/permission_model.dart';
import '../../providers/theme_provider.dart';
import '../../providers/connectivity_provider.dart';
import '../../providers/offline_provider.dart';
import '../../providers/permission_provider.dart';
import '../../services/api_service.dart';
import '../../utils/constants.dart';
import '../../widgets/glassmorphic_card.dart';
import '../../widgets/skeleton_loader.dart';
import 'reorder_list_screen.dart';
import 'reorder_settings_screen.dart';

/// Stock Planner home (mirrors web /reorder_levels dashboard cards).
/// See STOCK_PLANNER_API.md for the full contract.
class ReorderDashboardScreen extends StatefulWidget {
  const ReorderDashboardScreen({super.key});

  @override
  State<ReorderDashboardScreen> createState() => _ReorderDashboardScreenState();
}

class _ReorderDashboardScreenState extends State<ReorderDashboardScreen> {
  final ApiService _apiService = ApiService();
  final _currencyFormat = NumberFormat('#,##0', 'en_US');
  final _costFormat = NumberFormat('#,##0.##', 'en_US');
  final _qtyFormat = NumberFormat('#,##0.##', 'en_US');

  ReorderDashboard? _dashboard;
  BuyingListResponse? _buyingList;
  bool _isLoading = true;
  String? _errorMessage;

  static const String _cacheKey = 'reorder_dashboard';

  static const List<_CardSpec> _cardSpecs = [
    _CardSpec('buy_now', 'Buy now', Icons.priority_high, AppColors.error),
    _CardSpec('buy_soon', 'Buy soon', Icons.schedule, AppColors.warning),
    _CardSpec('at_reorder_level', 'At reorder level', Icons.rule, AppColors.info),
    _CardSpec('sales_rising', 'Sales rising', Icons.trending_up, AppColors.success),
    _CardSpec('level_needs_update', 'Level needs update', Icons.sync_problem, AppColors.secondary),
  ];

  @override
  void initState() {
    super.initState();
    _loadDashboard();
  }

  Future<void> _loadDashboard() async {
    setState(() {
      _isLoading = true;
      _errorMessage = null;
    });

    final connectivityProvider = context.read<ConnectivityProvider>();
    final offlineProvider = context.read<OfflineProvider>();

    if (!connectivityProvider.isOnline) {
      final hadCache = await _loadFromCache(offlineProvider);
      if (!hadCache && mounted) {
        setState(() {
          _isLoading = false;
          _errorMessage = 'No internet connection. Connect to load the Stock Planner dashboard.';
        });
      }
      return;
    }

    final response = await _apiService.getReorderDashboard();
    if (response.isSuccess && response.data != null) {
      unawaited(offlineProvider.cacheSnapshot(
          _cacheKey, jsonEncode(_dashboardToJson(response.data!))));
      final buyingListResponse = await _apiService.getReorderBuyingList();
      if (mounted) {
        setState(() {
          _dashboard = response.data;
          _buyingList = buyingListResponse.isSuccess ? buyingListResponse.data : null;
          _isLoading = false;
        });
      }
    } else {
      final hadCache = await _loadFromCache(offlineProvider);
      if (!hadCache && mounted) {
        setState(() {
          _isLoading = false;
          _errorMessage = response.message;
        });
      }
    }
  }

  /// Returns true if a cached snapshot existed and was loaded.
  Future<bool> _loadFromCache(OfflineProvider offlineProvider) async {
    final cachedJson = await offlineProvider.getSnapshot(_cacheKey);
    if (cachedJson == null) return false;

    try {
      final data = jsonDecode(cachedJson) as Map<String, dynamic>;
      if (mounted) {
        setState(() {
          _dashboard = ReorderDashboard.fromJson(data);
          _isLoading = false;
        });
      }
      return true;
    } catch (_) {
      return false;
    }
  }

  Map<String, dynamic> _dashboardToJson(ReorderDashboard d) => {
        'cards': d.cards.map((key, card) => MapEntry(key, {
              'parents': card.parents,
              'children': card.children,
              'list_filter': card.listFilter,
            })),
        'estimated_buy_cost': d.estimatedBuyCost,
        'buy_now_days_under': d.buyNowDaysUnder,
        'settings': d.settings.toJson(),
      };

  void _openCard(_CardSpec spec, ReorderDashboardCard card) {
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => ReorderListScreen(
          initialFilter: card.listFilter,
          title: spec.title,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final isDark = context.watch<ThemeProvider>().isDarkMode;
    final canEdit =
        context.watch<PermissionProvider>().hasPermission(PermissionIds.reorderLevelsEdit);

    return Scaffold(
      backgroundColor: isDark ? AppColors.darkBackground : AppColors.lightBackground,
      appBar: AppBar(
        title: const Text('Stock Planner'),
        backgroundColor: AppColors.primary,
        foregroundColor: Colors.white,
        actions: [
          IconButton(icon: const Icon(Icons.refresh), onPressed: _loadDashboard),
          if (canEdit)
            IconButton(
              icon: const Icon(Icons.settings_outlined),
              onPressed: () => Navigator.push(
                context,
                MaterialPageRoute(builder: (_) => const ReorderSettingsScreen()),
              ),
            ),
        ],
      ),
      body: RefreshIndicator(
        onRefresh: _loadDashboard,
        child: _isLoading
            ? _buildSkeleton(isDark)
            : _errorMessage != null && _dashboard == null
                ? _buildError(isDark)
                : _buildContent(isDark),
      ),
    );
  }

  Widget _buildSkeleton(bool isDark) {
    return ListView(
      padding: const EdgeInsets.all(16),
      children: List.generate(
        3,
        (_) => Padding(
          padding: const EdgeInsets.only(bottom: 12),
          child: GlassmorphicCard(
            isDark: isDark,
            padding: const EdgeInsets.all(16),
            child: Row(
              children: [
                SkeletonLoader(width: 40, height: 40, borderRadius: 8, isDark: isDark),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      SkeletonLoader(width: 140, height: 14, isDark: isDark),
                      const SizedBox(height: 8),
                      SkeletonLoader(width: 80, height: 12, isDark: isDark),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildError(bool isDark) {
    return ListView(
      children: [
        SizedBox(
          height: 400,
          child: Center(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(Icons.wifi_off, size: 64, color: isDark ? AppColors.darkTextLight : Colors.grey),
                const SizedBox(height: 16),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 32),
                  child: Text(
                    _errorMessage ?? 'Failed to load',
                    textAlign: TextAlign.center,
                    style: TextStyle(color: isDark ? AppColors.darkTextLight : Colors.grey[700]),
                  ),
                ),
                const SizedBox(height: 16),
                ElevatedButton.icon(
                  onPressed: _loadDashboard,
                  icon: const Icon(Icons.refresh),
                  label: const Text('Retry'),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildContent(bool isDark) {
    final dashboard = _dashboard!;
    final buyNow = dashboard.cards['buy_now'];
    final buySoon = dashboard.cards['buy_soon'];
    final watch = _cardSpecs
        .where((s) => s.key != 'buy_now' && s.key != 'buy_soon')
        .where((s) => dashboard.cards[s.key] != null)
        .toList();

    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        _buildCostHero(dashboard, buyNow, isDark),
        if (buyNow != null || buySoon != null) ...[
          const SizedBox(height: 20),
          _sectionLabel('Buy today', isDark),
          const SizedBox(height: 10),
          IntrinsicHeight(
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (buyNow != null)
                  Expanded(child: _buildUrgentTile(_cardSpecs[0], buyNow, isDark)),
                if (buyNow != null && buySoon != null) const SizedBox(width: 10),
                if (buySoon != null)
                  Expanded(child: _buildUrgentTile(_cardSpecs[1], buySoon, isDark)),
              ],
            ),
          ),
        ],
        if (watch.isNotEmpty) ...[
          const SizedBox(height: 24),
          _sectionLabel('Worth a look', isDark),
          const SizedBox(height: 8),
          Container(
            decoration: BoxDecoration(
              color: isDark ? AppColors.darkCard : Colors.white,
              borderRadius: BorderRadius.circular(14),
              border: Border.all(
                color: isDark ? AppColors.darkDivider : AppColors.lightDivider,
              ),
            ),
            child: Column(
              children: [
                for (var i = 0; i < watch.length; i++) ...[
                  if (i > 0)
                    Divider(
                      height: 1,
                      indent: 16,
                      color: isDark ? AppColors.darkDivider : AppColors.lightDivider,
                    ),
                  _buildStatusRow(watch[i], dashboard.cards[watch[i].key]!, isDark),
                ],
              ],
            ),
          ),
        ],
        if (_buyingList != null && _buyingList!.lines.isNotEmpty) ...[
          const SizedBox(height: 24),
          _sectionLabel('Buying list', isDark),
          const SizedBox(height: 8),
          _buildBuyingListTable(_buyingList!, isDark),
        ],
      ],
    );
  }

  Widget _buildBuyingListTable(BuyingListResponse data, bool isDark) {
    final headerColor = isDark ? AppColors.darkTextLight : Colors.grey[700];
    final textColor = isDark ? AppColors.darkText : AppColors.text;

    TextStyle headStyle() => TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600, color: headerColor);
    TextStyle cellStyle({bool bold = false}) => TextStyle(
          fontSize: 13,
          fontWeight: bold ? FontWeight.w700 : FontWeight.normal,
          color: textColor,
        );

    DataRow row(List<Widget> cells, {Color? background}) => DataRow(
          color: background != null ? WidgetStateProperty.all(background) : null,
          cells: cells.map((w) => DataCell(w)).toList(),
        );

    return Container(
      decoration: BoxDecoration(
        color: isDark ? AppColors.darkCard : Colors.white,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: isDark ? AppColors.darkDivider : AppColors.lightDivider),
      ),
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: DataTable(
          headingRowColor: WidgetStateProperty.all(isDark ? AppColors.darkCard : Colors.grey[50]),
          dividerThickness: 1,
          columnSpacing: 20,
          horizontalMargin: 14,
          columns: [
            DataColumn(label: Text('#', style: headStyle())),
            DataColumn(label: Text('Item', style: headStyle())),
            DataColumn(label: Text('Pcs/ctn', style: headStyle()), numeric: true),
            DataColumn(label: Text('Cartons', style: headStyle()), numeric: true),
            DataColumn(label: Text('Pieces', style: headStyle()), numeric: true),
            DataColumn(label: Text('Cost/ctn', style: headStyle()), numeric: true),
            DataColumn(label: Text('Cost', style: headStyle()), numeric: true),
          ],
          rows: [
            for (var i = 0; i < data.lines.length; i++)
              row([
                Text('${i + 1}', style: cellStyle()),
                Text(data.lines[i].name, style: cellStyle(bold: true)),
                Text(
                    data.lines[i].piecesPerCarton == null
                        ? '-'
                        : _qtyFormat.format(data.lines[i].piecesPerCarton),
                    style: cellStyle()),
                Text('${data.lines[i].cartons}', style: cellStyle(bold: true)),
                Text(
                    data.lines[i].pieces == null ? '-' : _qtyFormat.format(data.lines[i].pieces),
                    style: cellStyle()),
                Text(_costFormat.format(data.lines[i].costPerCarton), style: cellStyle()),
                Text(_costFormat.format(data.lines[i].cost), style: cellStyle()),
              ]),
            row(
              [
                const SizedBox.shrink(),
                Text('${data.totals['items'] ?? data.lines.length} items', style: cellStyle(bold: true)),
                const SizedBox.shrink(),
                Text('${data.totals['cartons'] ?? 0}', style: cellStyle(bold: true)),
                const SizedBox.shrink(),
                const SizedBox.shrink(),
                Text(_costFormat.format((data.totals['cost'] as num?) ?? 0), style: cellStyle(bold: true)),
              ],
              background: AppColors.primary.withValues(alpha: isDark ? 0.14 : 0.06),
            ),
          ],
        ),
      ),
    );
  }

  Widget _sectionLabel(String text, bool isDark) => Text(
        text,
        style: TextStyle(
          fontSize: 15,
          fontWeight: FontWeight.bold,
          color: isDark ? Colors.white : AppColors.primary,
        ),
      );

  Widget _buildCostHero(ReorderDashboard dashboard, ReorderDashboardCard? buyNow, bool isDark) {
    return GlassmorphicCard(
      isDark: isDark,
      customColor: AppColors.primary.withValues(alpha: 0.1),
      padding: const EdgeInsets.all(18),
      child: Row(
        children: [
          Container(
            width: 48,
            height: 48,
            decoration: BoxDecoration(
              color: AppColors.primary.withValues(alpha: 0.15),
              borderRadius: BorderRadius.circular(13),
            ),
            child: const Icon(Icons.payments_outlined, color: AppColors.primary, size: 24),
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('Estimated cost to restock',
                    style: TextStyle(
                        fontSize: 12,
                        color: isDark ? AppColors.darkTextLight : Colors.grey[600])),
                const SizedBox(height: 4),
                Text(
                  '${_currencyFormat.format(dashboard.estimatedBuyCost)} TSh',
                  style: TextStyle(
                      fontSize: 24,
                      fontWeight: FontWeight.w800,
                      color: isDark ? AppColors.darkText : AppColors.text),
                ),
                if (buyNow != null && buyNow.parents > 0) ...[
                  const SizedBox(height: 2),
                  Text(
                    '${buyNow.parents} product${buyNow.parents == 1 ? '' : 's'} need buying now',
                    style: const TextStyle(fontSize: 12, color: AppColors.error, fontWeight: FontWeight.w600),
                  ),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildUrgentTile(_CardSpec spec, ReorderDashboardCard card, bool isDark) {
    return InkWell(
      borderRadius: BorderRadius.circular(14),
      onTap: () => _openCard(spec, card),
      child: Container(
        padding: const EdgeInsets.fromLTRB(14, 14, 10, 14),
        decoration: BoxDecoration(
          color: spec.color.withValues(alpha: isDark ? 0.16 : 0.1),
          borderRadius: BorderRadius.circular(14),
          border: Border(left: BorderSide(color: spec.color, width: 4)),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Icon(spec.icon, color: spec.color, size: 20),
            const SizedBox(height: 10),
            Text(
              '${card.parents}',
              style: TextStyle(
                fontSize: 26,
                fontWeight: FontWeight.w800,
                color: isDark ? AppColors.darkText : AppColors.text,
              ),
            ),
            const SizedBox(height: 2),
            Text(
              spec.title,
              style: TextStyle(
                fontSize: 12.5,
                fontWeight: FontWeight.w600,
                color: isDark ? AppColors.darkTextLight : Colors.grey[700],
              ),
            ),
            if (card.children > 0) ...[
              const SizedBox(height: 2),
              Text(
                '+${card.children} piece-level',
                style: TextStyle(
                    fontSize: 11, color: isDark ? AppColors.darkTextLight : Colors.grey[500]),
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _buildStatusRow(_CardSpec spec, ReorderDashboardCard card, bool isDark) {
    return InkWell(
      onTap: () => _openCard(spec, card),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
        decoration: BoxDecoration(border: Border(left: BorderSide(color: spec.color, width: 3))),
        child: Row(
          children: [
            Icon(spec.icon, color: spec.color, size: 18),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                spec.title,
                style: TextStyle(
                  fontSize: 14,
                  color: isDark ? AppColors.darkText : AppColors.text,
                ),
              ),
            ),
            Text(
              '${card.parents} · ${card.children}',
              style: TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w600,
                color: isDark ? AppColors.darkTextLight : Colors.grey[600],
              ),
            ),
            const SizedBox(width: 6),
            Icon(Icons.chevron_right, size: 18, color: isDark ? AppColors.darkTextLight : Colors.grey[400]),
          ],
        ),
      ),
    );
  }
}

class _CardSpec {
  final String key;
  final String title;
  final IconData icon;
  final Color color;
  const _CardSpec(this.key, this.title, this.icon, this.color);
}
