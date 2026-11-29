import 'package:flutter_test/flutter_test.dart';
import 'package:pos_tanzania_mobile/models/report.dart';
import 'package:pos_tanzania_mobile/services/report_export_service.dart';

void main() {
  final columns = [
    ReportColumn(key: 'item_name', label: 'Item Name', type: 'string'),
    ReportColumn(key: 'quantity', label: 'Quantity', type: 'number'),
    ReportColumn(key: 'total', label: 'Total', type: 'currency'),
  ];
  final rows = [
    {'item_name': 'Colgate 175g', 'quantity': 3, 'total': 10500.0},
    {'item_name': 'Crost', 'quantity': 5, 'total': 17500.0},
  ];
  final totals = {'quantity': 8.0, 'total': 28000.0};

  test('generateExcel produces a non-empty xlsx', () {
    final bytes = ReportExportService.generateExcel(
      title: 'Test Report',
      columns: columns,
      rows: rows,
      totals: totals,
    );
    expect(bytes, isNotEmpty);
    // XLSX files are zip archives -- PK magic bytes confirm a real archive
    // was produced, not an empty/garbage buffer.
    expect(bytes[0], 0x50);
    expect(bytes[1], 0x4B);
  });

  test('generatePdf produces a non-empty pdf', () async {
    final bytes = await ReportExportService.generatePdf(
      title: 'Test Report',
      subtitle: 'November 2026',
      columns: columns,
      rows: rows,
      totals: totals,
    );
    expect(bytes, isNotEmpty);
    // PDF files start with the literal "%PDF" header.
    expect(String.fromCharCodes(bytes.take(4)), '%PDF');
  });
}
