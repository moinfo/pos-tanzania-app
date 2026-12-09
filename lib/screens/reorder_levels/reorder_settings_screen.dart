import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../../models/reorder_level.dart';
import '../../providers/theme_provider.dart';
import '../../services/api_service.dart';
import '../../utils/constants.dart';

/// Stock Planner settings + history (only reachable with the
/// items_hierarchy_reorder_level grant -- see STOCK_PLANNER_API.md section 1).
class ReorderSettingsScreen extends StatefulWidget {
  const ReorderSettingsScreen({super.key});

  @override
  State<ReorderSettingsScreen> createState() => _ReorderSettingsScreenState();
}

class _ReorderSettingsScreenState extends State<ReorderSettingsScreen> {
  final ApiService _apiService = ApiService();

  final _leadController = TextEditingController();
  final _safetyController = TextEditingController();
  final _orderController = TextEditingController();
  bool _autoUpdate = false;

  List<ReorderHistoryEntry> _history = [];
  bool _isLoading = true;
  bool _isSaving = false;
  String? _errorMessage;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _leadController.dispose();
    _safetyController.dispose();
    _orderController.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    setState(() {
      _isLoading = true;
      _errorMessage = null;
    });

    final settingsResponse = await _apiService.getReorderSettings();
    final historyResponse = await _apiService.getReorderHistory();

    if (!mounted) return;
    setState(() {
      _isLoading = false;
      if (settingsResponse.isSuccess && settingsResponse.data != null) {
        final s = settingsResponse.data!;
        _leadController.text = s.leadDays.toString();
        _safetyController.text = s.safetyDays.toString();
        _orderController.text = s.orderDays.toString();
        _autoUpdate = s.autoUpdate;
      } else {
        _errorMessage = settingsResponse.message;
      }
      if (historyResponse.isSuccess && historyResponse.data != null) {
        _history = historyResponse.data!;
      }
    });
  }

  Future<void> _save() async {
    final lead = int.tryParse(_leadController.text);
    final safety = int.tryParse(_safetyController.text);
    final order = int.tryParse(_orderController.text);
    if (lead == null || safety == null || order == null) {
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('Enter valid whole numbers')));
      return;
    }

    setState(() => _isSaving = true);
    final response = await _apiService.postReorderSettings(ReorderSettings(
      leadDays: lead,
      safetyDays: safety,
      orderDays: order,
      autoUpdate: _autoUpdate,
    ));
    if (!mounted) return;
    setState(() => _isSaving = false);

    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(response.isSuccess ? 'Settings saved' : (response.message ?? 'Failed to save')),
        backgroundColor: response.isSuccess ? AppColors.success : AppColors.error,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final isDark = context.watch<ThemeProvider>().isDarkMode;

    return Scaffold(
      backgroundColor: isDark ? AppColors.darkBackground : AppColors.lightBackground,
      appBar: AppBar(
        title: const Text('Stock Planner Settings'),
        backgroundColor: AppColors.primary,
        foregroundColor: Colors.white,
      ),
      body: _isLoading
          ? const Center(child: CircularProgressIndicator())
          : _errorMessage != null
              ? Center(child: Text(_errorMessage!))
              : ListView(
                  padding: const EdgeInsets.all(16),
                  children: [
                    _numberField('Lead time (days)',
                        'How many days a supplier takes to deliver', _leadController),
                    const SizedBox(height: 12),
                    _numberField('Safety stock (days)',
                        'Extra buffer days on top of lead time', _safetyController),
                    const SizedBox(height: 12),
                    _numberField('Order cover (days)',
                        'How many days of sales a purchase should cover', _orderController),
                    const SizedBox(height: 12),
                    Card(
                      child: SwitchListTile(
                        title: const Text('Auto-update levels nightly'),
                        subtitle: const Text(
                            'A 03:30 job sets each item\'s reorder level from sales when it differs by 20% or more. Bypasses item approvals; every change is logged below.'),
                        value: _autoUpdate,
                        onChanged: (v) => setState(() => _autoUpdate = v),
                      ),
                    ),
                    const SizedBox(height: 16),
                    ElevatedButton(
                      onPressed: _isSaving ? null : _save,
                      style: ElevatedButton.styleFrom(minimumSize: const Size.fromHeight(48)),
                      child: _isSaving
                          ? const SizedBox(
                              width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2))
                          : const Text('Save settings'),
                    ),
                    const SizedBox(height: 24),
                    const Text('History', style: TextStyle(fontWeight: FontWeight.w600, fontSize: 16)),
                    const SizedBox(height: 8),
                    if (_history.isEmpty)
                      Text('No changes yet',
                          style: TextStyle(color: isDark ? AppColors.darkTextLight : Colors.grey[600]))
                    else
                      for (final entry in _history)
                        Card(
                          child: ListTile(
                            dense: true,
                            title: Text(entry.name),
                            subtitle: Text(
                                '${entry.oldLevel.toStringAsFixed(0)} → ${entry.newLevel.toStringAsFixed(0)} · ${entry.source} · ${entry.createdAt}'),
                          ),
                        ),
                  ],
                ),
    );
  }

  Widget _numberField(String label, String helper, TextEditingController controller) {
    return TextField(
      controller: controller,
      keyboardType: TextInputType.number,
      decoration: InputDecoration(
        labelText: label,
        helperText: helper,
        border: const OutlineInputBorder(),
      ),
    );
  }
}
