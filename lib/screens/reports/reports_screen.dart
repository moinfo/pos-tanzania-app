import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../../models/report.dart';
import '../../models/permission_model.dart';
import '../../providers/theme_provider.dart';
import '../../providers/permission_provider.dart';
import '../../utils/constants.dart';
import '../../widgets/glassmorphic_card.dart';
import '../../widgets/app_bottom_navigation.dart';
import 'report_view_screen.dart';

class ReportsScreen extends StatefulWidget {
  const ReportsScreen({super.key});

  @override
  State<ReportsScreen> createState() => _ReportsScreenState();
}

class _ReportsScreenState extends State<ReportsScreen> {
  final _searchController = TextEditingController();
  String _query = '';

  @override
  void initState() {
    super.initState();
    _searchController.addListener(() {
      setState(() => _query = _searchController.text.trim().toLowerCase());
    });
  }

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  // Reset each build and accumulated by _buildSection as it filters each
  // section's cards -- read back at the end of the same children list (list
  // literals evaluate in order, so every section has already run by then)
  // to decide whether to show the "no matches" placeholder.
  int _visibleCount = 0;

  @override
  Widget build(BuildContext context) {
    final isDark = context.watch<ThemeProvider>().isDarkMode;
    _visibleCount = 0;

    return Scaffold(
      backgroundColor: Colors.transparent,
      appBar: AppBar(
        title: const Text('Reports'),
        backgroundColor: AppColors.primary,
        foregroundColor: Colors.white,
      ),
      bottomNavigationBar: const AppBottomNavigation(currentIndex: -1),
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
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(16.0),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _buildSearchField(isDark),
              const SizedBox(height: 16),

              // Summary Reports Section
              _buildSection(
                context: context,
                title: 'Summary Reports',
                icon: Icons.summarize,
                isDark: isDark,
                reports: [
                  _ReportItem(
                    type: ReportType.summaryRevenues,
                    permission: PermissionIds.reportsSummaryRevenues,
                  ),
                  _ReportItem(
                    type: ReportType.summaryProfits,
                    permission: PermissionIds.reportsSummaryProfits,
                  ),
                  _ReportItem(
                    type: ReportType.summarySales,
                    permission: PermissionIds.reportsSummarySales,
                  ),
                  _ReportItem(
                    type: ReportType.summaryItems,
                    permission: PermissionIds.reportsSummaryItems,
                  ),
                  _ReportItem(
                    type: ReportType.summaryTurnovers,
                    permission: PermissionIds.reportsSummaryTurnovers,
                  ),
                  _ReportItem(
                    type: ReportType.summaryMargins,
                    permission: PermissionIds.reportsSummaryMargins,
                  ),
                  _ReportItem(
                    type: ReportType.summaryCategories,
                    permission: PermissionIds.reportsSummaryCategories,
                  ),
                  _ReportItem(
                    type: ReportType.summaryTakings,
                    permission: PermissionIds.reportsSummaryTakings,
                  ),
                  _ReportItem(
                    type: ReportType.summaryGains,
                    permission: PermissionIds.reportsSummaryGains,
                  ),
                  _ReportItem(
                    type: ReportType.summaryCustomers,
                    permission: PermissionIds.reportsSummaryCustomers,
                  ),
                  _ReportItem(
                    type: ReportType.summaryEmployees,
                    permission: PermissionIds.reportsSummaryEmployees,
                  ),
                  _ReportItem(
                    type: ReportType.summaryPayments,
                    permission: PermissionIds.reportsSummaryPayments,
                  ),
                  _ReportItem(
                    type: ReportType.summaryExpenses,
                    permission: PermissionIds.reportsSummaryExpenses,
                  ),
                  _ReportItem(
                    type: ReportType.summaryDiscounts,
                    permission: PermissionIds.reportsSummaryDiscounts,
                  ),
                  _ReportItem(
                    type: ReportType.summaryTaxes,
                    permission: PermissionIds.reportsSummaryTaxes,
                  ),
                  _ReportItem(
                    type: ReportType.summarySalesTaxes,
                    permission: PermissionIds.reportsSummarySalesTaxes,
                  ),
                  _ReportItem(
                    type: ReportType.summarySuppliers,
                    permission: PermissionIds.reportsSummarySuppliers,
                  ),
                  _ReportItem(
                    type: ReportType.summarySalesMonthly,
                    permission: PermissionIds.reportsSummaryMonthly,
                  ),
                  _ReportItem(
                    type: ReportType.summaryProfitMonthly,
                    permission: PermissionIds.reportsSummaryMonths,
                  ),
                  _ReportItem(
                    type: ReportType.summarySalesYearly,
                    permission: PermissionIds.reportsSummaryYearly,
                  ),
                  _ReportItem(
                    type: ReportType.summaryProfitYearly,
                    permission: PermissionIds.reportsSummaryAnnuals,
                  ),
                ],
              ),
              const SizedBox(height: 24),

              // Detailed Reports Section
              _buildSection(
                context: context,
                title: 'Detailed Reports',
                icon: Icons.list_alt,
                isDark: isDark,
                reports: [
                  _ReportItem(
                    type: ReportType.detailedSales,
                    permission: PermissionIds.reportsDetailedSales,
                  ),
                  _ReportItem(
                    type: ReportType.detailedReceivings,
                    permission: PermissionIds.reportsDetailedReceivings,
                  ),
                  _ReportItem(
                    type: ReportType.detailedCustomers,
                    permission: PermissionIds.reportsSpecificCustomers,
                  ),
                  _ReportItem(
                    type: ReportType.detailedEmployees,
                    permission: PermissionIds.reportsSpecificEmployees,
                  ),
                  _ReportItem(
                    type: ReportType.detailedDiscounts,
                    permission: PermissionIds.reportsSpecificDiscounts,
                  ),
                ],
              ),
              const SizedBox(height: 24),

              // Inventory Reports Section
              _buildSection(
                context: context,
                title: 'Inventory Reports',
                icon: Icons.inventory,
                isDark: isDark,
                reports: [
                  _ReportItem(
                    type: ReportType.inventorySummary,
                    permission: PermissionIds.reportsInventorySummary,
                  ),
                  _ReportItem(
                    type: ReportType.inventoryLow,
                    permission: PermissionIds.reportsInventoryLow,
                  ),
                ],
              ),
              const SizedBox(height: 24),

              // Graphical Reports Section
              _buildSection(
                context: context,
                title: 'Graphical Reports',
                icon: Icons.bar_chart,
                isDark: isDark,
                reports: [
                  _ReportItem(
                    type: ReportType.graphicalRevenues,
                    permission: PermissionIds.reportsGraphicalRevenues,
                  ),
                  _ReportItem(
                    type: ReportType.graphicalProfits,
                    permission: PermissionIds.reportsGraphicalProfits,
                  ),
                  _ReportItem(
                    type: ReportType.graphicalSales,
                    permission: PermissionIds.reportsGraphicalSales,
                  ),
                  _ReportItem(
                    type: ReportType.graphicalItems,
                    permission: PermissionIds.reportsGraphicalItems,
                  ),
                  _ReportItem(
                    type: ReportType.graphicalTurnovers,
                    permission: PermissionIds.reportsGraphicalTurnovers,
                  ),
                  _ReportItem(
                    type: ReportType.graphicalMargins,
                    permission: PermissionIds.reportsGraphicalMargins,
                  ),
                  _ReportItem(
                    type: ReportType.graphicalCategories,
                    permission: PermissionIds.reportsGraphicalCategories,
                  ),
                  _ReportItem(
                    type: ReportType.graphicalTakings,
                    permission: PermissionIds.reportsGraphicalTakings,
                  ),
                  _ReportItem(
                    type: ReportType.graphicalGains,
                    permission: PermissionIds.reportsGraphicalGains,
                  ),
                  _ReportItem(
                    type: ReportType.graphicalCustomers,
                    permission: PermissionIds.reportsGraphicalCustomers,
                  ),
                  _ReportItem(
                    type: ReportType.graphicalEmployees,
                    permission: PermissionIds.reportsGraphicalEmployees,
                  ),
                  _ReportItem(
                    type: ReportType.graphicalPayments,
                    permission: PermissionIds.reportsGraphicalPayments,
                  ),
                  _ReportItem(
                    type: ReportType.graphicalExpenses,
                    permission: PermissionIds.reportsGraphicalExpenses,
                  ),
                  _ReportItem(
                    type: ReportType.graphicalDiscounts,
                    permission: PermissionIds.reportsGraphicalDiscounts,
                  ),
                  _ReportItem(
                    type: ReportType.graphicalTaxes,
                    permission: PermissionIds.reportsGraphicalTaxes,
                  ),
                  _ReportItem(
                    type: ReportType.graphicalSalesTaxes,
                    permission: PermissionIds.reportsGraphicalSalesTaxes,
                  ),
                  _ReportItem(
                    type: ReportType.graphicalSuppliers,
                    permission: PermissionIds.reportsGraphicalSuppliers,
                  ),
                  _ReportItem(
                    type: ReportType.graphicalSalesMonthly,
                    permission: PermissionIds.reportsGraphicalMonthly,
                  ),
                  _ReportItem(
                    type: ReportType.graphicalProfitMonthly,
                    permission: PermissionIds.reportsGraphicalMonths,
                  ),
                  _ReportItem(
                    type: ReportType.graphicalSalesYearly,
                    permission: PermissionIds.reportsGraphicalYearly,
                  ),
                  _ReportItem(
                    type: ReportType.graphicalProfitYearly,
                    permission: PermissionIds.reportsGraphicalAnnuals,
                  ),
                ],
              ),
              const SizedBox(height: 24),
              if (_query.isNotEmpty && _visibleCount == 0)
                _buildNoResults(isDark),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildSearchField(bool isDark) {
    return TextField(
      controller: _searchController,
      decoration: InputDecoration(
        hintText: 'Search reports',
        prefixIcon: const Icon(Icons.search, size: 20),
        suffixIcon: _query.isEmpty
            ? null
            : IconButton(
                icon: const Icon(Icons.close, size: 18),
                onPressed: () => _searchController.clear(),
              ),
        filled: true,
        fillColor: isDark ? AppColors.darkSurface : Colors.white,
        contentPadding: const EdgeInsets.symmetric(vertical: 0, horizontal: 16),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: BorderSide.none,
        ),
      ),
    );
  }

  Widget _buildNoResults(bool isDark) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 32),
      child: Center(
        child: Column(
          children: [
            Icon(Icons.search_off,
                size: 40,
                color: isDark ? AppColors.darkTextLight : Colors.grey[400]),
            const SizedBox(height: 8),
            Text(
              'No reports match "${_searchController.text.trim()}"',
              textAlign: TextAlign.center,
              style: TextStyle(
                color: isDark ? AppColors.darkTextLight : Colors.grey[600],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildSection({
    required BuildContext context,
    required String title,
    required IconData icon,
    required bool isDark,
    required List<_ReportItem> reports,
  }) {
    final permissionProvider = context.read<PermissionProvider>();

    // Filter reports based on permissions, then by the search query.
    final availableReports = reports.where((report) {
      final hasPermission =
          permissionProvider.hasPermission(report.permission) ||
              permissionProvider.hasModulePermission(report.permission);
      if (!hasPermission) return false;
      return _query.isEmpty ||
          report.type.displayName.toLowerCase().contains(_query);
    }).toList();

    if (availableReports.isEmpty) {
      return const SizedBox.shrink();
    }

    _visibleCount += availableReports.length;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        // Section Header
        Row(
          children: [
            Container(
              padding: const EdgeInsets.all(8),
              decoration: BoxDecoration(
                color: AppColors.primary.withOpacity(0.1),
                borderRadius: BorderRadius.circular(8),
              ),
              child: Icon(
                icon,
                color: AppColors.primary,
                size: 20,
              ),
            ),
            const SizedBox(width: 12),
            Text(
              title,
              style: TextStyle(
                fontSize: 18,
                fontWeight: FontWeight.bold,
                color: isDark ? AppColors.darkText : AppColors.text,
              ),
            ),
          ],
        ),
        const SizedBox(height: 12),

        // Report Cards Grid
        GridView.builder(
          shrinkWrap: true,
          physics: const NeverScrollableScrollPhysics(),
          gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
            crossAxisCount: 2,
            crossAxisSpacing: 12,
            mainAxisSpacing: 12,
            childAspectRatio: 1.5,
          ),
          itemCount: availableReports.length,
          itemBuilder: (context, index) {
            final report = availableReports[index];
            return _buildReportCard(
              context: context,
              reportType: report.type,
              isDark: isDark,
            );
          },
        ),
      ],
    );
  }

  Widget _buildReportCard({
    required BuildContext context,
    required ReportType reportType,
    required bool isDark,
  }) {
    return GlassmorphicCard(
      isDark: isDark,
      child: InkWell(
        onTap: () {
          Navigator.push(
            context,
            MaterialPageRoute(
              builder: (_) => ReportViewScreen(reportType: reportType),
            ),
          );
        },
        borderRadius: BorderRadius.circular(16),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 10.0, vertical: 8.0),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                padding: const EdgeInsets.all(8),
                decoration: BoxDecoration(
                  color: AppColors.primary.withOpacity(0.1),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Icon(
                  _getReportIcon(reportType),
                  color: AppColors.primary,
                  size: 20,
                ),
              ),
              const SizedBox(height: 6),
              Text(
                reportType.displayName,
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                  color: isDark ? AppColors.darkText : AppColors.text,
                ),
                textAlign: TextAlign.center,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
              ),
            ],
          ),
        ),
      ),
    );
  }

  IconData _getReportIcon(ReportType type) {
    switch (type.iconName) {
      case 'shopping_cart':
        return Icons.shopping_cart;
      case 'inventory_2':
        return Icons.inventory_2;
      case 'category':
        return Icons.category;
      case 'people':
        return Icons.people;
      case 'badge':
        return Icons.badge;
      case 'payments':
        return Icons.payments;
      case 'receipt_long':
        return Icons.receipt_long;
      case 'local_offer':
        return Icons.local_offer;
      case 'account_balance':
        return Icons.account_balance;
      case 'local_shipping':
        return Icons.local_shipping;
      case 'move_to_inbox':
        return Icons.move_to_inbox;
      case 'inventory':
        return Icons.inventory;
      case 'warning':
        return Icons.warning;
      case 'trending_up':
        return Icons.trending_up;
      default:
        return Icons.assessment;
    }
  }
}

class _ReportItem {
  final ReportType type;
  final String permission;

  _ReportItem({
    required this.type,
    required this.permission,
  });
}
