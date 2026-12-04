import 'dart:async';
import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../../services/api_service.dart';
import '../../models/production.dart';
import '../../providers/connectivity_provider.dart';
import '../../providers/offline_provider.dart';
import '../../providers/theme_provider.dart';
import '../../utils/constants.dart';
import '../../utils/production_messages.dart';

const String _settingsCacheKey = 'production_settings';

/// Mirrors ProductionSettings.fromJson()'s keys.
Map<String, dynamic> _settingsToJson(ProductionSettings s) => {
      'setting_id': s.settingId,
      'production_location_id': s.productionLocationId,
      'curing_location_id': s.curingLocationId,
      'default_curing_days': s.defaultCuringDays,
      'raw_valuation': s.rawValuation,
      'block_on_short_stock': s.blockOnShortStock,
      'reserve_for_sale': s.reserveForSale,
      'tolerance_pct': s.tolerancePct,
      'auto_release_cured': s.autoReleaseCured,
    };

/// Read-only view of the tenant's production configuration.
///
/// Editing is intentionally left on the web: settings/save updates the whole
/// row and a partial write from a phone form is how NOT NULL columns get
/// nulled out -- the very bug the endpoint's own comment describes.
class ProductionSettingsScreen extends StatefulWidget {
  const ProductionSettingsScreen({super.key});

  @override
  State<ProductionSettingsScreen> createState() => _ProductionSettingsScreenState();
}

class _ProductionSettingsScreenState extends State<ProductionSettingsScreen> {
  final ApiService _apiService = ApiService();
  ProductionSettings? _settings;
  bool _isLoading = true;
  String? _errorMessage;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final connectivityProvider = context.read<ConnectivityProvider>();
    final offlineProvider = context.read<OfflineProvider>();

    if (!connectivityProvider.isOnline) {
      final hadCache = await _loadFromCache(offlineProvider);
      if (!hadCache && mounted) {
        setState(() {
          _isLoading = false;
          _errorMessage = 'No internet connection. Connect to load settings.';
        });
      }
      return;
    }

    final response = await _apiService.getProductionSettings();
    if (!mounted) return;

    if (response.isSuccess && response.data != null) {
      final settings = response.data!;
      unawaited(offlineProvider.cacheSnapshot(
          _settingsCacheKey, jsonEncode(_settingsToJson(settings))));
      setState(() {
        _isLoading = false;
        _settings = settings;
      });
    } else {
      final hadCache = await _loadFromCache(offlineProvider);
      if (!hadCache && mounted) {
        setState(() {
          _isLoading = false;
          _errorMessage = productionErrorMessage(response.message);
        });
      }
    }
  }

  /// Returns true if a cached snapshot existed and was loaded.
  Future<bool> _loadFromCache(OfflineProvider offlineProvider) async {
    final cachedJson = await offlineProvider.getSnapshot(_settingsCacheKey);
    if (cachedJson == null) return false;

    final data = jsonDecode(cachedJson) as Map<String, dynamic>;
    if (mounted) {
      setState(() {
        _isLoading = false;
        _settings = ProductionSettings.fromJson(data);
        _errorMessage = null;
      });
    }
    return true;
  }

  @override
  Widget build(BuildContext context) {
    final isDark = context.watch<ThemeProvider>().isDarkMode;
    final s = _settings;

    return Scaffold(
      backgroundColor: isDark ? AppColors.darkBackground : AppColors.lightBackground,
      appBar: AppBar(
        title: const Text('Production Settings'),
        backgroundColor: AppColors.primary,
        foregroundColor: Colors.white,
      ),
      body: _isLoading
          ? const Center(child: CircularProgressIndicator())
          : _errorMessage != null
              ? Center(
                  child: Padding(
                    padding: const EdgeInsets.all(24),
                    child: Text(_errorMessage!,
                        textAlign: TextAlign.center,
                        style: const TextStyle(color: AppColors.error)),
                  ),
                )
              : s == null
                  ? const Center(child: Text('Not configured'))
                  : ListView(
                      padding: const EdgeInsets.all(12),
                      children: [
                        _row('Production location', '#${s.productionLocationId}', isDark),
                        _row(
                            'Curing location',
                            s.curingLocationId == null
                                ? 'None - straight to sales'
                                : '#${s.curingLocationId}',
                            isDark),
                        _row('Default curing days', '${s.defaultCuringDays}', isDark),
                        _row(
                            'Raw valuation',
                            s.rawValuation == 'AVG'
                                ? 'Purchase average'
                                : 'Static cost price',
                            isDark),
                        _row('Efficiency tolerance', '${s.tolerancePct}%', isDark),
                        _row('Block on short stock',
                            s.blockOnShortStock ? 'Yes' : 'No', isDark),
                        _row('Reserve raw stock for sale',
                            s.reserveForSale ? 'Yes' : 'No', isDark),
                        _row('Auto-release cured',
                            s.autoReleaseCured ? 'Yes (nightly)' : 'No', isDark),
                        const SizedBox(height: 16),
                        Text(
                          'Settings are edited on the web.',
                          textAlign: TextAlign.center,
                          style: TextStyle(
                              fontSize: 12.5,
                              fontStyle: FontStyle.italic,
                              color: isDark
                                  ? AppColors.darkTextLight
                                  : Colors.grey[600]),
                        ),
                      ],
                    ),
    );
  }

  Widget _row(String label, String value, bool isDark) {
    return Card(
      margin: const EdgeInsets.only(bottom: 8),
      color: isDark ? AppColors.darkCard : Colors.white,
      elevation: 0,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Expanded(
              child: Text(label,
                  style: TextStyle(
                      fontSize: 13,
                      color: isDark ? AppColors.darkTextLight : Colors.grey[600])),
            ),
            Text(value,
                style: TextStyle(
                    fontSize: 13.5,
                    fontWeight: FontWeight.w600,
                    color: isDark ? AppColors.darkText : AppColors.lightText)),
          ],
        ),
      ),
    );
  }
}
