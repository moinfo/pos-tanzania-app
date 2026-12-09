import 'dart:io';
import 'dart:typed_data';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:printing/printing.dart';
import 'package:excel/excel.dart' as xl;
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';
import 'package:intl/intl.dart';
import '../models/report.dart';
import '../utils/formatters.dart';

/// PDF/Excel export for any Reports-screen table (see ReportViewScreen).
/// Generic over ReportColumn/rows rather than any one report type, the same
/// way report_view_screen.dart itself renders any report from its columns
/// JSON -- a graphical report is first turned into the same column/row
/// shape (see ReportViewScreen's chart-to-table conversion) before reaching
/// this service, so there is only one export path to maintain.
class ReportExportService {
  static final NumberFormat _numberFormat = NumberFormat('#,##0.##');
  static const _brandHex = '#1565C0';

  static pw.Font? _regularFont;
  static pw.Font? _boldFont;

  static Future<void> _loadFonts() async {
    if (_regularFont == null || _boldFont == null) {
      try {
        _regularFont = await PdfGoogleFonts.robotoRegular();
        _boldFont = await PdfGoogleFonts.robotoBold();
      } catch (e) {
        // Fetches over the network on first use -- offline, fall back to
        // the font bundled in the pdf package itself (see PdfService's
        // matching catch) so exporting a report to PDF still works.
        _regularFont = pw.Font.helvetica();
        _boldFont = pw.Font.helveticaBold();
      }
    }
  }

  static String _formatValue(dynamic value, String type) {
    if (value == null) return '-';
    switch (type) {
      case 'currency':
        final n = value is num ? value.toDouble() : double.tryParse(value.toString()) ?? 0;
        return Formatters.formatCurrency(n);
      case 'number':
        final n = value is num ? value : num.tryParse(value.toString()) ?? 0;
        return _numberFormat.format(n);
      case 'percent':
        final n = value is num ? value.toDouble() : double.tryParse(value.toString()) ?? 0;
        return '${n.toStringAsFixed(2)}%';
      case 'date':
        return Formatters.formatDate(value.toString());
      default:
        return value.toString();
    }
  }

  static String _slug(String title) => title
      .toLowerCase()
      .replaceAll(RegExp(r'[^a-z0-9]+'), '_')
      .replaceAll(RegExp(r'^_+|_+$'), '');

  // ---------------------------------------------------------------------
  // PDF
  // ---------------------------------------------------------------------

  static Future<Uint8List> generatePdf({
    required String title,
    String? subtitle,
    required List<ReportColumn> columns,
    required List<Map<String, dynamic>> rows,
    Map<String, dynamic>? totals,
  }) async {
    await _loadFonts();
    final theme = pw.ThemeData.withFont(base: _regularFont!, bold: _boldFont!);
    final brand = PdfColor.fromHex(_brandHex);

    final pdf = pw.Document();
    pdf.addPage(
      pw.MultiPage(
        pageFormat: PdfPageFormat.a4.landscape,
        margin: const pw.EdgeInsets.all(28),
        theme: theme,
        header: (context) => pw.Column(
          crossAxisAlignment: pw.CrossAxisAlignment.start,
          children: [
            pw.Text(title,
                style: pw.TextStyle(fontSize: 18, fontWeight: pw.FontWeight.bold, color: brand)),
            if (subtitle != null) ...[
              pw.SizedBox(height: 2),
              pw.Text(subtitle, style: const pw.TextStyle(fontSize: 11, color: PdfColors.grey700)),
            ],
            pw.SizedBox(height: 10),
            pw.Divider(color: brand, thickness: 1.5),
            pw.SizedBox(height: 6),
          ],
        ),
        footer: (context) => pw.Align(
          alignment: pw.Alignment.centerRight,
          child: pw.Text(
            'Page ${context.pageNumber} of ${context.pagesCount}',
            style: const pw.TextStyle(fontSize: 9, color: PdfColors.grey600),
          ),
        ),
        build: (context) => [
          pw.TableHelper.fromTextArray(
            headers: columns.map((c) => c.label).toList(),
            data: rows
                .map((row) => columns.map((c) => _formatValue(row[c.key], c.type)).toList())
                .toList(),
            headerStyle: pw.TextStyle(fontWeight: pw.FontWeight.bold, color: PdfColors.white, fontSize: 10),
            headerDecoration: pw.BoxDecoration(color: brand),
            cellStyle: const pw.TextStyle(fontSize: 9.5),
            cellAlignments: {
              for (var i = 0; i < columns.length; i++)
                i: columns[i].type == 'string' ? pw.Alignment.centerLeft : pw.Alignment.centerRight,
            },
            cellPadding: const pw.EdgeInsets.symmetric(horizontal: 6, vertical: 5),
            border: pw.TableBorder.all(color: PdfColors.grey300, width: 0.5),
            rowDecoration: const pw.BoxDecoration(border: pw.Border(bottom: pw.BorderSide(color: PdfColors.grey200))),
          ),
          if (totals != null && totals.isNotEmpty) ...[
            pw.SizedBox(height: 14),
            pw.Container(
              padding: const pw.EdgeInsets.all(10),
              decoration: pw.BoxDecoration(
                color: PdfColor.fromHex('#EEF4FB'),
                borderRadius: pw.BorderRadius.circular(4),
              ),
              child: pw.Wrap(
                spacing: 18,
                runSpacing: 6,
                children: totals.entries
                    .where((e) => columns.any((c) => c.key == e.key))
                    .map((e) {
                  final column = columns.firstWhere((c) => c.key == e.key);
                  return pw.Text(
                    '${column.label}: ${_formatValue(e.value, column.type)}',
                    style: pw.TextStyle(fontSize: 10.5, fontWeight: pw.FontWeight.bold, color: brand),
                  );
                }).toList(),
              ),
            ),
          ],
        ],
      ),
    );

    return pdf.save();
  }

  static Future<void> sharePdf({
    required String title,
    String? subtitle,
    required List<ReportColumn> columns,
    required List<Map<String, dynamic>> rows,
    Map<String, dynamic>? totals,
  }) async {
    final bytes = await generatePdf(
      title: title,
      subtitle: subtitle,
      columns: columns,
      rows: rows,
      totals: totals,
    );
    await Printing.sharePdf(bytes: bytes, filename: '${_slug(title)}.pdf');
  }

  /// Opens the device's print dialog directly, instead of the share sheet.
  static Future<void> printPdf({
    required String title,
    String? subtitle,
    required List<ReportColumn> columns,
    required List<Map<String, dynamic>> rows,
    Map<String, dynamic>? totals,
  }) async {
    await Printing.layoutPdf(
      onLayout: (format) => generatePdf(
        title: title,
        subtitle: subtitle,
        columns: columns,
        rows: rows,
        totals: totals,
      ),
      name: _slug(title),
    );
  }

  // ---------------------------------------------------------------------
  // Excel
  // ---------------------------------------------------------------------

  static Uint8List generateExcel({
    required String title,
    required List<ReportColumn> columns,
    required List<Map<String, dynamic>> rows,
    Map<String, dynamic>? totals,
  }) {
    final excel = xl.Excel.createExcel();
    final sheetName = title.length > 31 ? title.substring(0, 31) : title;
    final sheet = excel[sheetName];
    excel.setDefaultSheet(sheetName);
    // createExcel() ships its own blank default sheet alongside the one just
    // created above -- drop it so the file opens straight on the report.
    if (excel.sheets.containsKey('Sheet1') && sheetName != 'Sheet1') {
      excel.delete('Sheet1');
    }

    final headerStyle = xl.CellStyle(
      bold: true,
      fontColorHex: xl.ExcelColor.white,
      backgroundColorHex: xl.ExcelColor.fromHexString(_brandHex),
    );

    sheet.appendRow(columns.map((c) => xl.TextCellValue(c.label)).toList());
    for (final cell in sheet.row(0)) {
      cell?.cellStyle = headerStyle;
    }

    for (final row in rows) {
      sheet.appendRow(columns.map((c) => _cellValueFor(row[c.key], c.type)).toList());
    }

    if (totals != null && totals.isNotEmpty) {
      sheet.appendRow(List.filled(columns.length, null));
      final totalsStyle = xl.CellStyle(bold: true);
      for (var i = 0; i < columns.length; i++) {
        final column = columns[i];
        if (!totals.containsKey(column.key)) continue;
        final rowIndex = sheet.maxRows - 1;
        final cell = sheet.cell(xl.CellIndex.indexByColumnRow(columnIndex: i, rowIndex: rowIndex));
        cell.value = _cellValueFor(totals[column.key], column.type);
        cell.cellStyle = totalsStyle;
      }
    }

    for (var i = 0; i < columns.length; i++) {
      sheet.setColumnAutoFit(i);
    }

    return Uint8List.fromList(excel.encode()!);
  }

  static xl.CellValue? _cellValueFor(dynamic value, String type) {
    if (value == null) return null;
    switch (type) {
      case 'currency':
      case 'number':
      case 'percent':
        final n = value is num ? value.toDouble() : double.tryParse(value.toString());
        return n == null ? xl.TextCellValue(value.toString()) : xl.DoubleCellValue(n);
      default:
        return xl.TextCellValue(value.toString());
    }
  }

  static Future<void> shareExcel({
    required String title,
    required List<ReportColumn> columns,
    required List<Map<String, dynamic>> rows,
    Map<String, dynamic>? totals,
  }) async {
    final bytes = generateExcel(title: title, columns: columns, rows: rows, totals: totals);
    final dir = await getTemporaryDirectory();
    final path = '${dir.path}/${_slug(title)}.xlsx';
    final file = File(path);
    await file.writeAsBytes(bytes, flush: true);
    await Share.shareXFiles([XFile(path)], subject: title);
  }
}
