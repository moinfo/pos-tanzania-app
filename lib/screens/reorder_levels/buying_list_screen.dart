import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:intl/intl.dart';
import '../../models/reorder_level.dart';
import '../../models/report.dart';
import '../../models/permission_model.dart';
import '../../providers/theme_provider.dart';
import '../../providers/permission_provider.dart';
import '../../services/api_service.dart';
import '../../services/report_export_service.dart';
import '../../utils/constants.dart';
import '../../widgets/skeleton_loader.dart';
import 'create_purchase_screen.dart';

/// Buying list (mirrors web /reorder_levels buying list tab): parents only,
/// ready to export or turn into a purchase. Nothing is bought by loading it.
class BuyingListScreen extends StatefulWidget {
  const BuyingListScreen({super.key});

  @override
  State<BuyingListScreen> createState() => _BuyingListScreenState();
}

class _BuyingListScreenState extends State<BuyingListScreen> {
  final ApiService _apiService = ApiService();
  final _costFormat = NumberFormat('#,##0.##', 'en_US');
  final _qtyFormat = NumberFormat('#,##0.##', 'en_US');

  BuyingListResponse? _data;
  bool _isLoading = true;
  String? _errorMessage;

  static final List<ReportColumn> _columns = [
    ReportColumn(key: 'name', label: 'Item', type: 'string'),
    ReportColumn(key: 'cartons', label: 'Cartons', type: 'number'),
    ReportColumn(key: 'pieces', label: 'Pieces', type: 'number'),
    ReportColumn(key: 'cost_per_carton', label: 'Cost/ctn', type: 'currency'),
    ReportColumn(key: 'cost', label: 'Cost', type: 'currency'),
    ReportColumn(key: 'stock', label: 'Stock', type: 'number'),
    ReportColumn(key: 'days_of_stock', label: 'Days left', type: 'number'),
  ];

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() {
      _isLoading = true;
      _errorMessage = null;
    });
    final response = await _apiService.getReorderBuyingList();
    if (mounted) {
      setState(() {
        _isLoading = false;
        if (response.isSuccess && response.data != null) {
          _data = response.data;
        } else {
          _errorMessage = response.message;
        }
      });
    }
  }

  List<Map<String, dynamic>> get _rows =>
      (_data?.lines ?? []).map((l) => l.toJson()).toList();

  Future<void> _exportExcel() async {
    await ReportExportService.shareExcel(
      title: 'Stock Planner Buying List',
      columns: _columns,
      rows: _rows,
      totals: _data?.totals,
    );
  }

  Future<void> _print() async {
    await ReportExportService.printPdf(
      title: 'Stock Planner Buying List',
      columns: _columns,
      rows: _rows,
      totals: _data?.totals,
    );
  }

  @override
  Widget build(BuildContext context) {
    final isDark = context.watch<ThemeProvider>().isDarkMode;
    final canReceive =
        context.watch<PermissionProvider>().hasModulePermission(PermissionIds.receivings);

    return Scaffold(
      backgroundColor: isDark ? AppColors.darkBackground : AppColors.lightBackground,
      appBar: AppBar(
        title: const Text('Buying List'),
        backgroundColor: AppColors.primary,
        foregroundColor: Colors.white,
        actions: [
          IconButton(icon: const Icon(Icons.refresh), onPressed: _load),
        ],
      ),
      body: _isLoading
          ? _buildSkeleton(isDark)
          : _errorMessage != null
              ? _buildError(isDark)
              : _buildContent(isDark),
      bottomNavigationBar: _data != null && _data!.lines.isNotEmpty
          ? SafeArea(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 10, 16, 12),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: OutlinedButton(
                            onPressed: () => Navigator.pop(context),
                            child: const Text('Close'),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: OutlinedButton(
                            onPressed: _exportExcel,
                            child: const Text('Export (CSV)'),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: OutlinedButton(
                            onPressed: _print,
                            child: const Text('Print'),
                          ),
                        ),
                      ],
                    ),
                    if (canReceive) ...[
                      const SizedBox(height: 10),
                      ElevatedButton.icon(
                        onPressed: () => Navigator.push(
                          context,
                          MaterialPageRoute(
                            builder: (_) => CreatePurchaseScreen(buyingList: _data!),
                          ),
                        ),
                        icon: const Icon(Icons.shopping_cart_checkout),
                        label: const Text('Add to purchase (receivings)'),
                        style: ElevatedButton.styleFrom(
                          minimumSize: const Size.fromHeight(48),
                          backgroundColor: AppColors.warning,
                          foregroundColor: Colors.white,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            )
          : null,
    );
  }

  Widget _buildSkeleton(bool isDark) {
    return ListView.builder(
      padding: const EdgeInsets.all(12),
      itemCount: 6,
      itemBuilder: (_, __) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 6),
        child: SkeletonLoader(width: double.infinity, height: 56, borderRadius: 12, isDark: isDark),
      ),
    );
  }

  Widget _buildError(bool isDark) {
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(Icons.wifi_off, size: 64, color: isDark ? AppColors.darkTextLight : Colors.grey),
          const SizedBox(height: 16),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 32),
            child: Text(_errorMessage ?? 'Failed to load', textAlign: TextAlign.center),
          ),
          const SizedBox(height: 16),
          ElevatedButton.icon(onPressed: _load, icon: const Icon(Icons.refresh), label: const Text('Retry')),
        ],
      ),
    );
  }

  Widget _buildContent(bool isDark) {
    final data = _data!;
    if (data.lines.isEmpty) {
      return Center(
        child: Text('Nothing to buy right now',
            style: TextStyle(color: isDark ? AppColors.darkTextLight : Colors.grey[600])),
      );
    }

    final missing = (data.totals['items_without_cost'] as num?)?.toInt() ?? 0;
    final headerColor = isDark ? AppColors.darkTextLight : Colors.grey[700];
    final dividerColor = isDark ? AppColors.darkDivider : AppColors.lightDivider;
    final textColor = isDark ? AppColors.darkText : AppColors.text;

    TextStyle headStyle(bool bold) => TextStyle(
          fontSize: 12.5,
          fontWeight: bold ? FontWeight.w700 : FontWeight.w600,
          color: headerColor,
        );
    TextStyle cellStyle({bool bold = false}) => TextStyle(
          fontSize: 13,
          fontWeight: bold ? FontWeight.w700 : FontWeight.normal,
          color: textColor,
        );

    DataRow row(List<Widget> cells, {Color? background}) => DataRow(
          color: background != null ? WidgetStateProperty.all(background) : null,
          cells: cells.map((w) => DataCell(w)).toList(),
        );

    return Column(
      children: [
        if (missing > 0)
          Container(
            width: double.infinity,
            padding: const EdgeInsets.all(12),
            color: AppColors.warning.withValues(alpha: 0.12),
            child: Text(
              '$missing item(s) have no cost price set -- left out of the cost total.',
              style: const TextStyle(fontSize: 12, color: AppColors.warning),
            ),
          ),
        Expanded(
          child: SingleChildScrollView(
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Padding(
                padding: const EdgeInsets.all(12),
                child: DataTable(
                  headingRowColor: WidgetStateProperty.all(
                      isDark ? AppColors.darkCard : Colors.grey[50]),
                  dividerThickness: 1,
                  columnSpacing: 20,
                  horizontalMargin: 10,
                  columns: [
                    DataColumn(label: Text('#', style: headStyle(false))),
                    DataColumn(label: Text('Item', style: headStyle(false))),
                    DataColumn(label: Text('Pcs/ctn', style: headStyle(false)), numeric: true),
                    DataColumn(label: Text('Cartons', style: headStyle(false)), numeric: true),
                    DataColumn(label: Text('Pieces', style: headStyle(false)), numeric: true),
                    DataColumn(label: Text('Cost/ctn', style: headStyle(false)), numeric: true),
                    DataColumn(label: Text('Cost', style: headStyle(false)), numeric: true),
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
                            data.lines[i].pieces == null
                                ? '-'
                                : _qtyFormat.format(data.lines[i].pieces),
                            style: cellStyle()),
                        Text(_costFormat.format(data.lines[i].costPerCarton), style: cellStyle()),
                        Text(_costFormat.format(data.lines[i].cost), style: cellStyle()),
                      ]),
                    row(
                      [
                        const SizedBox.shrink(),
                        Text('${data.totals['items'] ?? data.lines.length} items',
                            style: cellStyle(bold: true)),
                        const SizedBox.shrink(),
                        Text('${data.totals['cartons'] ?? 0}', style: cellStyle(bold: true)),
                        const SizedBox.shrink(),
                        const SizedBox.shrink(),
                        Text(
                            _costFormat.format((data.totals['cost'] as num?) ?? 0),
                            style: cellStyle(bold: true)),
                      ],
                      background: AppColors.primary.withValues(alpha: isDark ? 0.14 : 0.06),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
        Container(
          width: double.infinity,
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
          decoration: BoxDecoration(border: Border(top: BorderSide(color: dividerColor))),
          child: Text(
            'Cost uses each item\'s cost price per carton. Nothing is bought until '
            'you press "Add to purchase".',
            style: TextStyle(fontSize: 11.5, color: headerColor),
          ),
        ),
      ],
    );
  }
}
