import 'dart:async';
import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../providers/connectivity_provider.dart';
import '../providers/offline_provider.dart';
import '../providers/theme_provider.dart';
import '../services/api_service.dart';
import '../models/business_settings.dart';
import '../utils/constants.dart';

/// Admin-only business settings -- the mobile equivalent of web's My
/// Subscription page (business info, approval toggles, optional modules,
/// contract deposit bank accounts). Contract rules/message templates have
/// their own screen (ContractSettingsScreen) and aren't duplicated here.
class BusinessSettingsScreen extends StatefulWidget {
  const BusinessSettingsScreen({super.key});

  @override
  State<BusinessSettingsScreen> createState() =>
      _BusinessSettingsScreenState();
}

class _BusinessSettingsScreenState extends State<BusinessSettingsScreen> {
  final ApiService _apiService = ApiService();

  BusinessSettings? _settings;
  bool _isLoading = true;
  bool _isSavingInfo = false;
  String? _errorMessage;

  late TextEditingController _tenantNameController;
  late TextEditingController _companyController;
  late TextEditingController _addressController;
  late TextEditingController _phoneController;
  late TextEditingController _receiptTinController;
  late TextEditingController _receiptAuthorizedNameController;

  late TextEditingController _creditLimitController;
  late TextEditingController _debtLimitController;

  static const String _cacheKey = 'business_settings';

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

    final response = await _apiService.getBusinessSettings();
    if (!mounted) return;

    if (response.isSuccess && response.data != null) {
      unawaited(offlineProvider.cacheSnapshot(
          _cacheKey, jsonEncode(_settingsToCache(response.data!))));
      _applySettings(response.data!);
      setState(() => _isLoading = false);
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

  Map<String, dynamic> _settingsToCache(BusinessSettings s) => {
        'business_info': s.businessInfo.toJson(),
        'approvals': s.approvals.toJson(),
        'credit_approval': {
          'enabled': s.creditApproval.enabled,
          'limit': s.creditApproval.limit
        },
        'debt_approval': {
          'enabled': s.debtApproval.enabled,
          'limit': s.debtApproval.limit
        },
        'optional_modules': s.optionalModules
            .map((m) => {
                  'module_id': m.moduleId,
                  'name': m.name,
                  'description': m.description,
                  'enabled': m.enabled,
                })
            .toList(),
        'bank_accounts': s.bankAccounts
            .map((a) => {
                  'id': a.id,
                  'bank_name': a.bankName,
                  'account_name': a.accountName,
                  'account_number': a.accountNumber,
                  'is_active': a.isActive,
                })
            .toList(),
      };

  /// Returns true if a cached snapshot existed and was loaded. Edits that
  /// change server state (save/toggle) still need connectivity.
  Future<bool> _loadFromCache(OfflineProvider offlineProvider) async {
    final cachedJson = await offlineProvider.getSnapshot(_cacheKey);
    if (cachedJson == null) return false;

    _applySettings(BusinessSettings.fromJson(jsonDecode(cachedJson)));
    if (mounted) {
      setState(() {
        _isLoading = false;
        _errorMessage = null;
      });
    }
    return true;
  }

  void _applySettings(BusinessSettings s) {
    _settings = s;
    _tenantNameController =
        TextEditingController(text: s.businessInfo.tenantName);
    _companyController = TextEditingController(text: s.businessInfo.company);
    _addressController = TextEditingController(text: s.businessInfo.address);
    _phoneController = TextEditingController(text: s.businessInfo.phone);
    _receiptTinController =
        TextEditingController(text: s.businessInfo.receiptTin);
    _receiptAuthorizedNameController =
        TextEditingController(text: s.businessInfo.receiptAuthorizedName);
    _creditLimitController = TextEditingController(
        text: s.creditApproval.limit == 0
            ? ''
            : s.creditApproval.limit.toStringAsFixed(0));
    _debtLimitController = TextEditingController(
        text: s.debtApproval.limit == 0
            ? ''
            : s.debtApproval.limit.toStringAsFixed(0));
  }

  @override
  void dispose() {
    if (_settings != null) {
      _tenantNameController.dispose();
      _companyController.dispose();
      _addressController.dispose();
      _phoneController.dispose();
      _receiptTinController.dispose();
      _receiptAuthorizedNameController.dispose();
      _creditLimitController.dispose();
      _debtLimitController.dispose();
    }
    super.dispose();
  }

  Future<void> _saveInfo() async {
    if (_settings == null) return;
    setState(() => _isSavingInfo = true);

    final info = _settings!.businessInfo.copyWith(
      tenantName: _tenantNameController.text.trim(),
      company: _companyController.text.trim(),
      address: _addressController.text.trim(),
      phone: _phoneController.text.trim(),
      receiptTin: _receiptTinController.text.trim(),
      receiptAuthorizedName: _receiptAuthorizedNameController.text.trim(),
    );

    final response =
        await _apiService.saveBusinessSettings(info, _settings!.approvals);
    if (!mounted) return;
    setState(() => _isSavingInfo = false);

    if (response.isSuccess && response.data != null) {
      setState(() => _applySettings(response.data!));
      _showSnack('Business settings saved', AppColors.success);
    } else {
      _showSnack(response.message, AppColors.error);
    }
  }

  Future<void> _toggleApproval(ApprovalSettings Function() apply) async {
    if (_settings == null) return;
    final previous = _settings!.approvals;
    setState(() => _settings = _settings!.copyWith(approvals: apply()));

    final response = await _apiService.saveBusinessSettings(
        _settings!.businessInfo, _settings!.approvals);
    if (!mounted) return;

    if (!(response.isSuccess && response.data != null)) {
      setState(() => _settings = _settings!.copyWith(approvals: previous));
      _showSnack(response.message, AppColors.error);
    }
  }

  Future<void> _toggleCredit(bool enable) async {
    final limit = double.tryParse(_creditLimitController.text.trim()) ?? 0;
    final response = await _apiService.toggleCreditApproval(enable, limit);
    if (!mounted) return;
    if (response.isSuccess && response.data != null) {
      setState(() =>
          _settings = _settings!.copyWith(creditApproval: response.data!));
      _showSnack(
          enable ? 'Credit sale approval is now ON' : 'Credit sale approval is now OFF',
          AppColors.success);
    } else {
      _showSnack(response.message, AppColors.error);
    }
  }

  Future<void> _toggleDebt(bool enable) async {
    final limit = double.tryParse(_debtLimitController.text.trim()) ?? 0;
    final response = await _apiService.toggleDebtApproval(enable, limit);
    if (!mounted) return;
    if (response.isSuccess && response.data != null) {
      setState(() =>
          _settings = _settings!.copyWith(debtApproval: response.data!));
      _showSnack(
          enable ? 'Debt payment approval is now ON' : 'Debt payment approval is now OFF',
          AppColors.success);
    } else {
      _showSnack(response.message, AppColors.error);
    }
  }

  Future<void> _toggleModule(String moduleId, bool enable) async {
    final response = await _apiService.toggleOptionalModule(moduleId, enable);
    if (!mounted) return;
    if (response.isSuccess && response.data != null) {
      setState(() =>
          _settings = _settings!.copyWith(optionalModules: response.data!));
      _showSnack(enable ? 'Module switched on' : 'Module switched off',
          AppColors.success);
    } else {
      _showSnack(response.message, AppColors.error);
    }
  }

  Future<void> _addBankAccount() async {
    final bankNameController = TextEditingController();
    final accountNameController = TextEditingController();
    final accountNumberController = TextEditingController();

    final added = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Add bank account'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              controller: bankNameController,
              decoration: const InputDecoration(labelText: 'Bank name'),
            ),
            TextField(
              controller: accountNameController,
              decoration: const InputDecoration(labelText: 'Account name'),
            ),
            TextField(
              controller: accountNumberController,
              decoration: const InputDecoration(labelText: 'Account number'),
              keyboardType: TextInputType.number,
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          ElevatedButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Add'),
          ),
        ],
      ),
    );

    if (added != true || !mounted) return;

    final response = await _apiService.addBusinessBankAccount(
      bankNameController.text.trim(),
      accountNameController.text.trim(),
      accountNumberController.text.trim(),
    );
    if (!mounted) return;

    if (response.isSuccess && response.data != null) {
      setState(() =>
          _settings = _settings!.copyWith(bankAccounts: response.data!));
      _showSnack('Bank account added', AppColors.success);
    } else {
      _showSnack(response.message, AppColors.error);
    }
  }

  Future<void> _deactivateBankAccount(BusinessBankAccount account) async {
    final confirm = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Remove bank account?'),
        content: Text('${account.bankName} - ${account.accountNumber}'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          ElevatedButton(
            onPressed: () => Navigator.pop(context, true),
            style: ElevatedButton.styleFrom(backgroundColor: AppColors.error),
            child: const Text('Remove'),
          ),
        ],
      ),
    );

    if (confirm != true || !mounted) return;

    final response =
        await _apiService.deactivateBusinessBankAccount(account.id);
    if (!mounted) return;

    if (response.isSuccess && response.data != null) {
      setState(() =>
          _settings = _settings!.copyWith(bankAccounts: response.data!));
      _showSnack('Bank account removed', AppColors.success);
    } else {
      _showSnack(response.message, AppColors.error);
    }
  }

  void _showSnack(String message, Color color) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(message), backgroundColor: color),
    );
  }

  @override
  Widget build(BuildContext context) {
    final isDark = context.watch<ThemeProvider>().isDarkMode;

    return Scaffold(
      appBar: AppBar(
        title: const Text('Business Settings'),
        backgroundColor: isDark ? AppColors.darkSurface : AppColors.primary,
        foregroundColor: Colors.white,
      ),
      body: _isLoading
          ? const Center(child: CircularProgressIndicator())
          : _errorMessage != null
              ? Center(
                  child: Padding(
                    padding: const EdgeInsets.all(16),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(_errorMessage!,
                            textAlign: TextAlign.center,
                            style: const TextStyle(color: AppColors.error)),
                        const SizedBox(height: 12),
                        ElevatedButton(
                            onPressed: _load, child: const Text('Retry')),
                      ],
                    ),
                  ),
                )
              : _buildBody(isDark),
    );
  }

  Widget _buildBody(bool isDark) {
    final s = _settings!;
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        _sectionLabel('Business information', isDark),
        _textField(_tenantNameController, 'Business/tenant name'),
        _textField(_companyController, 'Company'),
        _textField(_addressController, 'Address'),
        _textField(_phoneController, 'Phone', isPhone: true),
        _textField(_receiptTinController, 'Receipt TIN'),
        _textField(_receiptAuthorizedNameController,
            'Receipt authorized name'),
        const SizedBox(height: 8),
        ElevatedButton.icon(
          onPressed: _isSavingInfo ? null : _saveInfo,
          icon: _isSavingInfo
              ? const SizedBox(
                  width: 16,
                  height: 16,
                  child: CircularProgressIndicator(strokeWidth: 2))
              : const Icon(Icons.save),
          label: Text(_isSavingInfo ? 'Saving...' : 'Save Business Info'),
          style: ElevatedButton.styleFrom(
            backgroundColor: AppColors.primary,
            foregroundColor: Colors.white,
            minimumSize: const Size.fromHeight(44),
          ),
        ),
        const Divider(height: 32),
        _sectionLabel('Approval workflow', isDark),
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: const Text('Item change approval'),
          subtitle: const Text('New/edited items wait for an approver'),
          value: s.approvals.itemApprovalEnabled,
          onChanged: (v) => _toggleApproval(() =>
              s.approvals.copyWith(itemApprovalEnabled: v)),
        ),
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: const Text('Approvers also need approval'),
          subtitle: const Text('Off exempts approvers from their own rule'),
          value: s.approvals.itemApprovalApprovers,
          onChanged: (v) => _toggleApproval(() =>
              s.approvals.copyWith(itemApprovalApprovers: v)),
        ),
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: const Text('Transfer approval'),
          subtitle: const Text('Stock transfers wait for an approver'),
          value: s.approvals.transferApprovalEnabled,
          onChanged: (v) => _toggleApproval(() =>
              s.approvals.copyWith(transferApprovalEnabled: v)),
        ),
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: const Text('Receiving approval'),
          subtitle: const Text('New stock receivings wait for an approver'),
          value: s.approvals.receivingApprovalEnabled,
          onChanged: (v) => _toggleApproval(() =>
              s.approvals.copyWith(receivingApprovalEnabled: v)),
        ),
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: const Text('Profit includes expenses'),
          subtitle: const Text('Deduct expenses when calculating profit'),
          value: s.approvals.profitIncludesExpenses,
          onChanged: (v) => _toggleApproval(() =>
              s.approvals.copyWith(profitIncludesExpenses: v)),
        ),
        const Divider(height: 32),
        _sectionLabel('Credit sale approval', isDark),
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: const Text('Require approval for credit sales'),
          subtitle: const Text(
              'Credit sales above the limit wait in Sales > Credit approvals'),
          value: s.creditApproval.enabled,
          onChanged: _toggleCredit,
        ),
        _numberField(_creditLimitController,
            'Auto-approve credit sales up to (TSh, 0 = always wait)'),
        const SizedBox(height: 8),
        OutlinedButton(
          onPressed: () => _toggleCredit(s.creditApproval.enabled),
          child: const Text('Save limit'),
        ),
        const Divider(height: 32),
        _sectionLabel('Debt payment approval', isDark),
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: const Text('Require approval for debt payments'),
          subtitle: const Text(
              'Payments above the limit wait in Credits > Debt payment approvals'),
          value: s.debtApproval.enabled,
          onChanged: _toggleDebt,
        ),
        _numberField(_debtLimitController,
            'Auto-approve debt payments up to (TSh, 0 = always wait)'),
        const SizedBox(height: 8),
        OutlinedButton(
          onPressed: () => _toggleDebt(s.debtApproval.enabled),
          child: const Text('Save limit'),
        ),
        const Divider(height: 32),
        _sectionLabel('Optional modules', isDark),
        for (final m in s.optionalModules)
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: Text(m.name),
            subtitle: Text(m.description,
                style: const TextStyle(fontSize: 12)),
            value: m.enabled,
            onChanged: (v) => _toggleModule(m.moduleId, v),
          ),
        const Divider(height: 32),
        Row(
          children: [
            Expanded(child: _sectionLabel('Contract bank accounts', isDark)),
            TextButton.icon(
              onPressed: _addBankAccount,
              icon: const Icon(Icons.add, size: 18),
              label: const Text('Add'),
            ),
          ],
        ),
        if (s.bankAccounts.isEmpty)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 8),
            child: Text(
              'No bank accounts yet.',
              style: TextStyle(
                  color: isDark ? Colors.white54 : Colors.black45),
            ),
          )
        else
          for (final account in s.bankAccounts)
            ListTile(
              contentPadding: EdgeInsets.zero,
              leading: const Icon(Icons.account_balance),
              title: Text(account.bankName),
              subtitle: Text(
                  '${account.accountName} • ${account.accountNumber}'),
              trailing: IconButton(
                icon: const Icon(Icons.delete_outline,
                    color: AppColors.error),
                onPressed: () => _deactivateBankAccount(account),
              ),
            ),
        const SizedBox(height: 16),
      ],
    );
  }

  Widget _sectionLabel(String text, bool isDark) => Padding(
        padding: const EdgeInsets.only(bottom: 8),
        child: Text(
          text,
          style: TextStyle(
            fontSize: 15,
            fontWeight: FontWeight.bold,
            color: isDark ? Colors.white : AppColors.primary,
          ),
        ),
      );

  Widget _textField(TextEditingController controller, String label,
      {bool isPhone = false}) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: TextFormField(
        controller: controller,
        keyboardType: isPhone ? TextInputType.phone : TextInputType.text,
        decoration: InputDecoration(
          labelText: label,
          border: const OutlineInputBorder(),
          isDense: true,
        ),
      ),
    );
  }

  Widget _numberField(TextEditingController controller, String label) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: TextFormField(
        controller: controller,
        keyboardType: TextInputType.number,
        decoration: InputDecoration(
          labelText: label,
          border: const OutlineInputBorder(),
          isDense: true,
        ),
      ),
    );
  }
}
