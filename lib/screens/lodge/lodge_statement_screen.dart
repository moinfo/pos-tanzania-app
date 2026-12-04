import 'dart:async';
import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../../models/lodge.dart';
import '../../providers/connectivity_provider.dart';
import '../../providers/offline_provider.dart';
import '../../providers/theme_provider.dart';
import '../../services/api_service.dart';
import '../../utils/constants.dart';
import '../../utils/formatters.dart';
import 'lodge_theme.dart';

/// `GET lodge/bookings/{id}/statement` -- README 3.6: charges/payments in
/// date order with a running balance; future (paid-ahead) nights render
/// greyed out, credit rows render amber.
class LodgeStatementScreen extends StatefulWidget {
  final int bookingId;

  const LodgeStatementScreen({super.key, required this.bookingId});

  @override
  State<LodgeStatementScreen> createState() => _LodgeStatementScreenState();
}

class _LodgeStatementScreenState extends State<LodgeStatementScreen> {
  final ApiService _apiService = ApiService();
  LodgeStatement? _statement;
  LodgeMeta? _meta;
  bool _isLoading = true;
  String? _errorMessage;

  @override
  void initState() {
    super.initState();
    _load();
  }

  String get _cacheKey => 'lodge_statement_${widget.bookingId}';

  Future<void> _load() async {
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
          _errorMessage = 'No internet connection. Connect to load the statement.';
        });
      }
      return;
    }

    final results = await Future.wait([
      _apiService.getLodgeStatement(widget.bookingId),
      _apiService.getLodgeMeta(),
    ]);
    if (!mounted) return;

    final statementResponse = results[0];
    final metaResponse = results[1];

    if (statementResponse.isSuccess && statementResponse.data != null) {
      final statement = statementResponse.data as LodgeStatement;
      unawaited(offlineProvider.cacheSnapshot(_cacheKey, jsonEncode(statement.toJson())));
      setState(() {
        _isLoading = false;
        _statement = statement;
        if (metaResponse.isSuccess) _meta = metaResponse.data as LodgeMeta;
      });
    } else {
      final hadCache = await _loadFromCache(offlineProvider);
      if (!hadCache && mounted) {
        setState(() {
          _isLoading = false;
          _errorMessage = statementResponse.message;
          if (metaResponse.isSuccess) _meta = metaResponse.data as LodgeMeta;
        });
      }
    }
  }

  /// Returns true if a cached snapshot existed and was loaded.
  Future<bool> _loadFromCache(OfflineProvider offlineProvider) async {
    final cachedJson = await offlineProvider.getSnapshot(_cacheKey);
    if (cachedJson == null) return false;

    if (mounted) {
      setState(() {
        _isLoading = false;
        _statement = LodgeStatement.fromJson(jsonDecode(cachedJson));
        _errorMessage = null;
      });
    }
    return true;
  }

  @override
  Widget build(BuildContext context) {
    final isDark = context.watch<ThemeProvider>().isDarkMode;
    final cs = _meta?.currencySymbol ?? '';

    return Scaffold(
      backgroundColor: isDark ? AppColors.darkBackground : AppColors.lightBackground,
      appBar: LodgeTheme.appBar(isDark: isDark, eyebrow: 'Ledger', title: 'Statement'),
      body: _isLoading
          ? const Center(child: CircularProgressIndicator())
          : _errorMessage != null || _statement == null
              ? Center(
                  child: Padding(
                    padding: const EdgeInsets.all(24),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(_errorMessage ?? 'Not found', textAlign: TextAlign.center),
                        const SizedBox(height: 16),
                        ElevatedButton(onPressed: _load, child: const Text('Try again')),
                      ],
                    ),
                  ),
                )
              : ListView(
                  padding: const EdgeInsets.all(14),
                  children: [
                    Container(
                      padding: const EdgeInsets.all(14),
                      decoration: BoxDecoration(
                        color: isDark ? AppColors.darkCard : Colors.white,
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(color: isDark ? AppColors.darkDivider : AppColors.lightDivider),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(_statement!.booking.guestName,
                              style: TextStyle(
                                  fontWeight: FontWeight.bold,
                                  fontSize: 15,
                                  color: isDark ? AppColors.darkText : AppColors.lightText)),
                          const SizedBox(height: 4),
                          Text('Room ${_statement!.booking.roomNumber ?? '-'}',
                              style: TextStyle(
                                  fontSize: 12.5,
                                  color: isDark ? AppColors.darkTextLight : AppColors.lightTextLight)),
                          const Divider(height: 20),
                          Text('Owing today: $cs ${Formatters.formatCurrency(_statement!.ledger.balanceNow)}',
                              style: TextStyle(
                                  fontWeight: FontWeight.w600,
                                  color: _statement!.ledger.balanceNow > 0
                                      ? AppColors.error
                                      : AppColors.success)),
                        ],
                      ),
                    ),
                    const SizedBox(height: 14),
                    ..._statement!.rows.map((row) => _buildRow(row, isDark, cs)),
                  ],
                ),
    );
  }

  Widget _buildRow(LodgeStatementRow row, bool isDark, String cs) {
    final isCredit = row.type == 'credit';
    final textColor = row.future
        ? (isDark ? AppColors.darkTextLight : Colors.grey)
        : isCredit
            ? AppColors.warning
            : (isDark ? AppColors.darkText : AppColors.lightText);

    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Row(
        children: [
          SizedBox(
            width: 80,
            child: Text(Formatters.formatDate(row.date),
                style: TextStyle(fontSize: 12, color: textColor)),
          ),
          Expanded(
            child: Text(
              row.charge != null ? 'Accommodation' : (isCredit ? 'On credit' : 'Payment'),
              style: TextStyle(fontSize: 13, color: textColor, fontWeight: FontWeight.w500),
            ),
          ),
          if (row.charge != null)
            Text('+$cs ${Formatters.formatCurrency(row.charge!)}',
                style: TextStyle(fontSize: 12.5, color: textColor)),
          if (row.payment != null)
            Text('-$cs ${Formatters.formatCurrency(row.payment!)}',
                style: TextStyle(fontSize: 12.5, color: textColor)),
          const SizedBox(width: 10),
          SizedBox(
            width: 70,
            child: Text('$cs ${Formatters.formatCurrency(row.balance)}',
                textAlign: TextAlign.right,
                style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, color: textColor)),
          ),
        ],
      ),
    );
  }
}
