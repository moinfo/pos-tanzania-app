// Report models for the Reports API

/// Column definition for dynamic table rendering
class ReportColumn {
  final String key;
  final String label;
  final String type; // 'string', 'number', 'currency', 'date', 'percent'

  ReportColumn({
    required this.key,
    required this.label,
    required this.type,
  });

  factory ReportColumn.fromJson(Map<String, dynamic> json) {
    return ReportColumn(
      key: json['key'] as String,
      label: json['label'] as String,
      type: json['type'] as String? ?? 'string',
    );
  }
}

/// Generic report data structure
class ReportData {
  final String reportType;
  final Map<String, dynamic> filters;
  final List<ReportColumn> columns;
  final List<Map<String, dynamic>> rows;
  final Map<String, dynamic>? totals;

  ReportData({
    required this.reportType,
    required this.filters,
    required this.columns,
    required this.rows,
    this.totals,
  });

  factory ReportData.fromJson(Map<String, dynamic> json) {
    return ReportData(
      reportType: json['report_type'] as String? ?? '',
      filters: json['filters'] as Map<String, dynamic>? ?? {},
      columns: (json['columns'] as List?)
              ?.map((c) => ReportColumn.fromJson(c as Map<String, dynamic>))
              .toList() ??
          [],
      rows: (json['rows'] as List?)
              ?.map((r) => r as Map<String, dynamic>)
              .toList() ??
          [],
      // api/Reports.php sends this under 'summary', not 'totals' -- every
      // non-graphical report uses that key (see _send_report_response()),
      // so this was silently always null and the table footer fell back to
      // summing only the current page of rows instead of the true total
      // across every matching row.
      totals: json['summary'] as Map<String, dynamic>?,
    );
  }
}

/// Graphical report data for charts
class GraphicalReportData {
  final String reportType;
  final String chartType; // 'line', 'bar', 'pie'
  final ChartData chartData;
  final Map<String, dynamic> summary;

  GraphicalReportData({
    required this.reportType,
    required this.chartType,
    required this.chartData,
    required this.summary,
  });

  factory GraphicalReportData.fromJson(Map<String, dynamic> json) {
    return GraphicalReportData(
      reportType: json['report_type'] as String? ?? '',
      chartType: json['chart_type'] as String? ?? 'line',
      chartData: ChartData.fromJson(json['chart_data'] as Map<String, dynamic>? ?? {}),
      summary: json['summary'] as Map<String, dynamic>? ?? {},
    );
  }
}

/// Chart data structure
class ChartData {
  final List<String> labels;
  final List<ChartDataset> datasets;

  ChartData({
    required this.labels,
    required this.datasets,
  });

  factory ChartData.fromJson(Map<String, dynamic> json) {
    return ChartData(
      labels: (json['labels'] as List?)?.map((l) => l.toString()).toList() ?? [],
      datasets: (json['datasets'] as List?)
              ?.map((d) => ChartDataset.fromJson(d as Map<String, dynamic>))
              .toList() ??
          [],
    );
  }
}

/// Chart dataset
class ChartDataset {
  final String label;
  final List<double> data;
  final String color;

  ChartDataset({
    required this.label,
    required this.data,
    required this.color,
  });

  factory ChartDataset.fromJson(Map<String, dynamic> json) {
    return ChartDataset(
      label: json['label'] as String? ?? '',
      data: (json['data'] as List?)?.map((d) => (d as num).toDouble()).toList() ?? [],
      color: json['color'] as String? ?? '#000000',
    );
  }
}

/// Inventory report item
class InventoryReportItem {
  final int itemId;
  final String itemName;
  final String? itemNumber;
  final String? category;
  final double quantity;
  final double? reorderLevel;
  final double? costPrice;
  final double? unitPrice;
  final double? totalCost;
  final double? totalValue;

  InventoryReportItem({
    required this.itemId,
    required this.itemName,
    this.itemNumber,
    this.category,
    required this.quantity,
    this.reorderLevel,
    this.costPrice,
    this.unitPrice,
    this.totalCost,
    this.totalValue,
  });

  factory InventoryReportItem.fromJson(Map<String, dynamic> json) {
    return InventoryReportItem(
      itemId: json['item_id'] as int? ?? 0,
      itemName: json['item_name'] as String? ?? '',
      itemNumber: json['item_number'] as String?,
      category: json['category'] as String?,
      quantity: (json['quantity'] as num?)?.toDouble() ?? 0,
      reorderLevel: (json['reorder_level'] as num?)?.toDouble(),
      costPrice: (json['cost_price'] as num?)?.toDouble(),
      unitPrice: (json['unit_price'] as num?)?.toDouble(),
      totalCost: (json['total_cost'] as num?)?.toDouble(),
      totalValue: (json['total_value'] as num?)?.toDouble(),
    );
  }
}

/// Specific customer/employee report data
class SpecificReportData {
  final String reportType;
  final Map<String, dynamic>? customer;
  final Map<String, dynamic>? employee;
  final Map<String, dynamic> filters;
  final List<ReportColumn> columns;
  final List<Map<String, dynamic>> rows;
  final Map<String, dynamic>? totals;

  SpecificReportData({
    required this.reportType,
    this.customer,
    this.employee,
    required this.filters,
    required this.columns,
    required this.rows,
    this.totals,
  });

  factory SpecificReportData.fromJson(Map<String, dynamic> json) {
    return SpecificReportData(
      reportType: json['report_type'] as String? ?? '',
      customer: json['customer'] as Map<String, dynamic>?,
      employee: json['employee'] as Map<String, dynamic>?,
      filters: json['filters'] as Map<String, dynamic>? ?? {},
      columns: (json['columns'] as List?)
              ?.map((c) => ReportColumn.fromJson(c as Map<String, dynamic>))
              .toList() ??
          [],
      rows: (json['rows'] as List?)
              ?.map((r) => r as Map<String, dynamic>)
              .toList() ??
          [],
      totals: json['summary'] as Map<String, dynamic>?,
    );
  }
}

/// Report types enumeration
enum ReportType {
  // Summary Reports
  // summarySales is actually web's broader "Transactions" report
  // (permission reports_sales) -- kept under its old name for backwards
  // compatibility with anything already depending on it; summaryRevenues
  // below is the real, narrower "Sales" report (Date + Total only).
  summarySales,
  summaryItems,
  summaryCategories,
  summaryCustomers,
  summaryEmployees,
  summaryPayments,
  summaryExpenses,
  summaryDiscounts,
  summaryTaxes,
  summarySalesTaxes,
  summarySuppliers,
  summaryRevenues,
  summaryProfits,
  summaryTurnovers,
  summaryMargins,
  summaryTakings,
  summaryGains,
  summarySalesMonthly,
  summarySalesYearly,
  summaryProfitMonthly,
  summaryProfitYearly,

  // Detailed Reports
  detailedSales,
  detailedReceivings,
  detailedCustomers,
  detailedEmployees,
  detailedDiscounts,

  // Inventory Reports
  inventorySummary,
  inventoryLow,

  // Specific Reports
  specificCustomer,
  specificEmployee,

  // Graphical Reports
  graphicalSales,
  graphicalItems,
  graphicalCategories,
  graphicalCustomers,
  graphicalEmployees,
  graphicalPayments,
  graphicalExpenses,
  graphicalDiscounts,
  graphicalTaxes,
  graphicalSalesTaxes,
  graphicalSuppliers,
  graphicalRevenues,
  graphicalProfits,
  graphicalTurnovers,
  graphicalMargins,
  graphicalTakings,
  graphicalGains,
  graphicalSalesMonthly,
  graphicalSalesYearly,
  graphicalProfitMonthly,
  graphicalProfitYearly,
}

extension ReportTypeExtension on ReportType {
  String get apiPath {
    switch (this) {
      case ReportType.summarySales:
        return 'reports/summary/sales';
      case ReportType.summaryItems:
        return 'reports/summary/items';
      case ReportType.summaryCategories:
        return 'reports/summary/categories';
      case ReportType.summaryCustomers:
        return 'reports/summary/customers';
      case ReportType.summaryEmployees:
        return 'reports/summary/employees';
      case ReportType.summaryPayments:
        return 'reports/summary/payments';
      case ReportType.summaryExpenses:
        return 'reports/summary/expenses';
      case ReportType.summaryDiscounts:
        return 'reports/summary/discounts';
      case ReportType.summaryTaxes:
        return 'reports/summary/taxes';
      case ReportType.summarySalesTaxes:
        return 'reports/summary/sales_taxes';
      case ReportType.summarySuppliers:
        return 'reports/summary/suppliers';
      case ReportType.summaryRevenues:
        return 'reports/summary/revenues';
      case ReportType.summaryProfits:
        return 'reports/summary/profits';
      case ReportType.summaryTurnovers:
        return 'reports/summary/turnovers';
      case ReportType.summaryMargins:
        return 'reports/summary/margins';
      case ReportType.summaryTakings:
        return 'reports/summary/takings';
      case ReportType.summaryGains:
        return 'reports/summary/gains';
      case ReportType.summarySalesMonthly:
        return 'reports/summary/sales_monthly';
      case ReportType.summarySalesYearly:
        return 'reports/summary/sales_yearly';
      case ReportType.summaryProfitMonthly:
        return 'reports/summary/profit_monthly';
      case ReportType.summaryProfitYearly:
        return 'reports/summary/profit_yearly';
      case ReportType.detailedSales:
        return 'reports/detailed/sales';
      case ReportType.detailedReceivings:
        return 'reports/detailed/receivings';
      case ReportType.detailedCustomers:
        return 'reports/detailed/customers';
      case ReportType.detailedEmployees:
        return 'reports/detailed/employees';
      case ReportType.detailedDiscounts:
        return 'reports/detailed/discounts';
      case ReportType.inventorySummary:
        return 'reports/inventory/summary';
      case ReportType.inventoryLow:
        return 'reports/inventory/low';
      case ReportType.specificCustomer:
        return 'reports/specific/customer';
      case ReportType.specificEmployee:
        return 'reports/specific/employee';
      case ReportType.graphicalSales:
        return 'reports/graphical/sales';
      case ReportType.graphicalItems:
        return 'reports/graphical/items';
      case ReportType.graphicalCategories:
        return 'reports/graphical/categories';
      case ReportType.graphicalCustomers:
        return 'reports/graphical/customers';
      case ReportType.graphicalEmployees:
        return 'reports/graphical/employees';
      case ReportType.graphicalPayments:
        return 'reports/graphical/payments';
      case ReportType.graphicalExpenses:
        return 'reports/graphical/expenses';
      case ReportType.graphicalDiscounts:
        return 'reports/graphical/discounts';
      case ReportType.graphicalTaxes:
        return 'reports/graphical/taxes';
      case ReportType.graphicalSalesTaxes:
        return 'reports/graphical/sales_taxes';
      case ReportType.graphicalSuppliers:
        return 'reports/graphical/suppliers';
      case ReportType.graphicalRevenues:
        return 'reports/graphical/revenues';
      case ReportType.graphicalProfits:
        return 'reports/graphical/profits';
      case ReportType.graphicalTurnovers:
        return 'reports/graphical/turnovers';
      case ReportType.graphicalMargins:
        return 'reports/graphical/margins';
      case ReportType.graphicalTakings:
        return 'reports/graphical/takings';
      case ReportType.graphicalGains:
        return 'reports/graphical/gains';
      case ReportType.graphicalSalesMonthly:
        return 'reports/graphical/sales_monthly';
      case ReportType.graphicalSalesYearly:
        return 'reports/graphical/sales_yearly';
      case ReportType.graphicalProfitMonthly:
        return 'reports/graphical/profit_monthly';
      case ReportType.graphicalProfitYearly:
        return 'reports/graphical/profit_yearly';
    }
  }

  String get displayName {
    switch (this) {
      case ReportType.summarySales:
        return 'Transactions Summary';
      case ReportType.summaryItems:
        return 'Items Summary';
      case ReportType.summaryCategories:
        return 'Categories Summary';
      case ReportType.summaryCustomers:
        return 'Customers Summary';
      case ReportType.summaryEmployees:
        return 'Employees Summary';
      case ReportType.summaryPayments:
        return 'Payments Summary';
      case ReportType.summaryExpenses:
        return 'Expenses Summary';
      case ReportType.summaryDiscounts:
        return 'Discounts Summary';
      case ReportType.summaryTaxes:
        return 'Taxes Summary';
      case ReportType.summarySalesTaxes:
        return 'Sales Taxes Summary';
      case ReportType.summarySuppliers:
        return 'Suppliers Summary';
      case ReportType.summaryRevenues:
        return 'Sales Summary';
      case ReportType.summaryProfits:
        return 'Profit Summary';
      case ReportType.summaryTurnovers:
        return 'Item Sales Summary';
      case ReportType.summaryMargins:
        return 'Item Profit Summary';
      case ReportType.summaryTakings:
        return 'Category Sales Summary';
      case ReportType.summaryGains:
        return 'Category Profit Summary';
      case ReportType.summarySalesMonthly:
        return 'Sales - Monthly';
      case ReportType.summarySalesYearly:
        return 'Sales - Yearly';
      case ReportType.summaryProfitMonthly:
        return 'Profit - Monthly';
      case ReportType.summaryProfitYearly:
        return 'Profit - Yearly';
      case ReportType.detailedSales:
        return 'Detailed Transactions';
      case ReportType.detailedReceivings:
        return 'Detailed Receivings';
      case ReportType.detailedCustomers:
        return 'Detailed Customers';
      case ReportType.detailedEmployees:
        return 'Detailed Employees';
      case ReportType.detailedDiscounts:
        return 'Detailed Discounts';
      case ReportType.inventorySummary:
        return 'Inventory Summary';
      case ReportType.inventoryLow:
        return 'Low Stock Items';
      case ReportType.specificCustomer:
        return 'Customer Report';
      case ReportType.specificEmployee:
        return 'Employee Report';
      case ReportType.graphicalSales:
        return 'Transactions Chart';
      case ReportType.graphicalItems:
        return 'Items Chart';
      case ReportType.graphicalCategories:
        return 'Categories Chart';
      case ReportType.graphicalCustomers:
        return 'Customers Chart';
      case ReportType.graphicalEmployees:
        return 'Employees Chart';
      case ReportType.graphicalPayments:
        return 'Payments Chart';
      case ReportType.graphicalExpenses:
        return 'Expenses Chart';
      case ReportType.graphicalDiscounts:
        return 'Discounts Chart';
      case ReportType.graphicalTaxes:
        return 'Taxes Chart';
      case ReportType.graphicalSalesTaxes:
        return 'Sales Taxes Chart';
      case ReportType.graphicalSuppliers:
        return 'Suppliers Chart';
      case ReportType.graphicalRevenues:
        return 'Sales Chart';
      case ReportType.graphicalProfits:
        return 'Profit Chart';
      case ReportType.graphicalTurnovers:
        return 'Item Sales Chart';
      case ReportType.graphicalMargins:
        return 'Item Profit Chart';
      case ReportType.graphicalTakings:
        return 'Category Sales Chart';
      case ReportType.graphicalGains:
        return 'Category Profit Chart';
      case ReportType.graphicalSalesMonthly:
        return 'Sales - Monthly Chart';
      case ReportType.graphicalSalesYearly:
        return 'Sales - Yearly Chart';
      case ReportType.graphicalProfitMonthly:
        return 'Profit - Monthly Chart';
      case ReportType.graphicalProfitYearly:
        return 'Profit - Yearly Chart';
    }
  }

  String get iconName {
    switch (this) {
      case ReportType.summarySales:
      case ReportType.detailedSales:
      case ReportType.graphicalSales:
        return 'shopping_cart';
      case ReportType.summaryItems:
      case ReportType.graphicalItems:
        return 'inventory_2';
      case ReportType.summaryCategories:
      case ReportType.graphicalCategories:
        return 'category';
      case ReportType.summaryCustomers:
      case ReportType.detailedCustomers:
      case ReportType.specificCustomer:
      case ReportType.graphicalCustomers:
        return 'people';
      case ReportType.summaryEmployees:
      case ReportType.detailedEmployees:
      case ReportType.specificEmployee:
      case ReportType.graphicalEmployees:
        return 'badge';
      case ReportType.summaryPayments:
      case ReportType.graphicalPayments:
        return 'payments';
      case ReportType.summaryExpenses:
      case ReportType.graphicalExpenses:
        return 'receipt_long';
      case ReportType.summaryDiscounts:
      case ReportType.detailedDiscounts:
      case ReportType.graphicalDiscounts:
        return 'local_offer';
      case ReportType.summaryTaxes:
      case ReportType.summarySalesTaxes:
      case ReportType.graphicalTaxes:
      case ReportType.graphicalSalesTaxes:
        return 'account_balance';
      case ReportType.summarySuppliers:
      case ReportType.graphicalSuppliers:
        return 'local_shipping';
      case ReportType.detailedReceivings:
        return 'move_to_inbox';
      case ReportType.inventorySummary:
        return 'inventory';
      case ReportType.inventoryLow:
        return 'warning';
      case ReportType.summaryRevenues:
      case ReportType.graphicalRevenues:
      case ReportType.summarySalesMonthly:
      case ReportType.summarySalesYearly:
      case ReportType.graphicalSalesMonthly:
      case ReportType.graphicalSalesYearly:
        return 'shopping_cart';
      case ReportType.summaryProfits:
      case ReportType.graphicalProfits:
      case ReportType.summaryProfitMonthly:
      case ReportType.summaryProfitYearly:
      case ReportType.graphicalProfitMonthly:
      case ReportType.graphicalProfitYearly:
        return 'trending_up';
      case ReportType.summaryTurnovers:
      case ReportType.graphicalTurnovers:
        return 'inventory_2';
      case ReportType.summaryMargins:
      case ReportType.graphicalMargins:
        return 'trending_up';
      case ReportType.summaryTakings:
      case ReportType.graphicalTakings:
        return 'category';
      case ReportType.summaryGains:
      case ReportType.graphicalGains:
        return 'trending_up';
    }
  }
}
