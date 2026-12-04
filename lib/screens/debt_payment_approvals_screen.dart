import 'dart:async';
import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';
import '../services/api_service.dart';
import '../models/debt_payment_approval.dart';
import '../providers/theme_provider.dart';
import '../providers/connectivity_provider.dart';
import '../providers/offline_provider.dart';
import '../utils/constants.dart';

const _kDebtPaymentApprovalsCacheKey = 'debt_payment_approvals';

List<Map<String, dynamic>> _debtPaymentApprovalsToJson(
        List<DebtPaymentApproval> payments) =>
    payments
        .map((p) => {
              'id': p.id,
              'customer_id': p.customerId,
              'customer_name': p.customerName,
              'customer_phone': p.customerPhone,
              'amount': p.amount,
              'payment_date': p.paymentDate,
              'description': p.description,
              'received_by': p.receivedBy,
              'source': p.source,
              'created_at': p.createdAt,
            })
        .toList();

/// Review queue for customer debt/credit payments queued by the tenant's
/// opt-in "require approval for debt payments" setting. Same pattern as
/// CreditSaleApprovalsScreen -- a row already carries everything there is
/// to show, and credits_approve_payment covers both single and bulk acts
/// (Credit_approvals has no dedicated bulk permission here either).
class DebtPaymentApprovalsScreen extends StatefulWidget {
  const DebtPaymentApprovalsScreen({super.key});

  @override
  State<DebtPaymentApprovalsScreen> createState() =>
      _DebtPaymentApprovalsScreenState();
}

class _DebtPaymentApprovalsScreenState
    extends State<DebtPaymentApprovalsScreen> {
  final ApiService _apiService = ApiService();
  List<DebtPaymentApproval> _payments = [];
  bool _isLoading = true;
  String? _errorMessage;

  bool _selectionMode = false;
  final Set<int> _selectedIds = {};

  final _currency = NumberFormat('#,##0');

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() {
      _isLoading = true;
      _errorMessage = null;
      _selectionMode = false;
      _selectedIds.clear();
    });

    final connectivityProvider = context.read<ConnectivityProvider>();
    final offlineProvider = context.read<OfflineProvider>();

    if (!connectivityProvider.isOnline) {
      final hadCache = await _loadFromCache(offlineProvider);
      if (!hadCache && mounted) {
        setState(() {
          _isLoading = false;
          _errorMessage = 'No internet connection. Connect to load approvals.';
        });
      }
      return;
    }

    final response = await _apiService.getPendingDebtPayments();

    if (response.isSuccess && response.data != null) {
      unawaited(offlineProvider.cacheSnapshot(
        _kDebtPaymentApprovalsCacheKey,
        jsonEncode(_debtPaymentApprovalsToJson(response.data!)),
      ));
      if (mounted) {
        setState(() {
          _isLoading = false;
          _payments = response.data!;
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
    final cachedJson =
        await offlineProvider.getSnapshot(_kDebtPaymentApprovalsCacheKey);
    if (cachedJson == null) return false;

    final rows = (jsonDecode(cachedJson) as List)
        .map((r) => DebtPaymentApproval.fromJson(r as Map<String, dynamic>))
        .toList();
    if (mounted) {
      setState(() {
        _isLoading = false;
        _payments = rows;
      });
    }
    return true;
  }

  String _formatDate(String dateStr) {
    if (dateStr.isEmpty) return '';
    try {
      return DateFormat('dd MMM, HH:mm').format(DateTime.parse(dateStr));
    } catch (_) {
      return dateStr;
    }
  }

  void _enterSelectionMode([int? seedId]) {
    setState(() {
      _selectionMode = true;
      if (seedId != null) _selectedIds.add(seedId);
    });
  }

  void _toggleSelect(int id) {
    setState(() {
      if (!_selectedIds.remove(id)) {
        _selectedIds.add(id);
      }
    });
  }

  void _selectAll() {
    setState(() => _selectedIds.addAll(_payments.map((p) => p.id)));
  }

  void _exitSelectionMode() {
    setState(() {
      _selectionMode = false;
      _selectedIds.clear();
    });
  }

  Future<void> _openDetail(DebtPaymentApproval payment) async {
    final acted = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => _DebtPaymentDetailSheet(payment: payment),
    );
    if (acted == true) _load();
  }

  Future<void> _bulkApprove() async {
    final ids = _selectedIds.toList();
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title:
            Text('Approve ${ids.length} payment${ids.length == 1 ? '' : 's'}?'),
        content: const Text(
          'Each payment posts for real, one at a time -- the customer\'s '
          'balance drops and a thank-you SMS is sent.',
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Cancel')),
          ElevatedButton(
            onPressed: () => Navigator.pop(ctx, true),
            style: ElevatedButton.styleFrom(backgroundColor: AppColors.success),
            child: const Text('Approve all',
                style: TextStyle(color: Colors.white)),
          ),
        ],
      ),
    );
    if (confirmed != true) return;
    await _runBulk(ids, isApprove: true);
  }

  Future<void> _bulkReject() async {
    final ids = _selectedIds.toList();
    final controller = TextEditingController();
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title:
            Text('Reject ${ids.length} payment${ids.length == 1 ? '' : 's'}?'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Text('The customer\'s balance is left unchanged.'),
            const SizedBox(height: 12),
            TextField(
              controller: controller,
              autofocus: true,
              maxLines: 2,
              decoration: const InputDecoration(
                labelText: 'Reason (optional, applied to all)',
                border: OutlineInputBorder(),
                isDense: true,
              ),
            ),
          ],
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Cancel')),
          ElevatedButton(
            onPressed: () => Navigator.pop(ctx, true),
            style: ElevatedButton.styleFrom(backgroundColor: AppColors.error),
            child: const Text('Reject all',
                style: TextStyle(color: Colors.white)),
          ),
        ],
      ),
    );
    if (confirmed != true) {
      controller.dispose();
      return;
    }
    final reason = controller.text.trim();
    controller.dispose();
    await _runBulk(ids, isApprove: false, reason: reason);
  }

  Future<void> _runBulk(List<int> ids,
      {required bool isApprove, String? reason}) async {
    showDialog(
      context: context,
      barrierDismissible: false,
      builder: (_) => AlertDialog(
        title: Text(isApprove ? 'Approving…' : 'Rejecting…'),
        content: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            const SizedBox(
                width: 20,
                height: 20,
                child: CircularProgressIndicator(strokeWidth: 2)),
            const SizedBox(width: 16),
            Text('${ids.length} payment${ids.length == 1 ? '' : 's'}'),
          ],
        ),
      ),
    );

    final response = isApprove
        ? await _apiService.approveDebtPayments(ids)
        : await _apiService.rejectDebtPayments(ids, reason: reason);

    if (!mounted) return;
    Navigator.of(context, rootNavigator: true).pop();

    if (!response.isSuccess || response.data == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
            content: Text(response.message), backgroundColor: AppColors.error),
      );
      _load();
      return;
    }

    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(response.message),
        backgroundColor: isApprove ? AppColors.success : Colors.orange.shade800,
      ),
    );
    _load();
  }

  @override
  Widget build(BuildContext context) {
    final isDark = context.watch<ThemeProvider>().isDarkMode;

    return PopScope(
      canPop: !_selectionMode,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && _selectionMode) _exitSelectionMode();
      },
      child: Scaffold(
        backgroundColor:
            isDark ? AppColors.darkBackground : AppColors.lightBackground,
        appBar: AppBar(
          title: Text(_selectionMode
              ? '${_selectedIds.length} selected'
              : 'Debt Payment Approvals'),
          backgroundColor: AppColors.primary,
          foregroundColor: Colors.white,
          leading: _selectionMode
              ? IconButton(
                  icon: const Icon(Icons.close), onPressed: _exitSelectionMode)
              : null,
          actions: _selectionMode
              ? [
                  IconButton(
                    icon: const Icon(Icons.select_all),
                    tooltip: 'Select all',
                    onPressed: _selectedIds.length == _payments.length
                        ? null
                        : _selectAll,
                  ),
                ]
              : [
                  if (_payments.isNotEmpty)
                    IconButton(
                      icon: const Icon(Icons.checklist),
                      tooltip: 'Select multiple',
                      onPressed: () => _enterSelectionMode(),
                    ),
                  IconButton(
                    icon: const Icon(Icons.refresh),
                    onPressed: _isLoading ? null : _load,
                  ),
                ],
        ),
        bottomNavigationBar:
            _selectionMode ? _buildBulkActionBar(isDark) : null,
        body: _isLoading
            ? const Center(child: CircularProgressIndicator())
            : _errorMessage != null
                ? Center(
                    child: Padding(
                      padding: const EdgeInsets.all(24),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          const Icon(Icons.error_outline,
                              size: 48, color: AppColors.error),
                          const SizedBox(height: 12),
                          Text(
                            _errorMessage!,
                            textAlign: TextAlign.center,
                            style: TextStyle(
                              color: isDark
                                  ? AppColors.darkTextLight
                                  : Colors.grey[600],
                            ),
                          ),
                          const SizedBox(height: 16),
                          ElevatedButton(
                            onPressed: _load,
                            child: const Text('Retry'),
                          ),
                        ],
                      ),
                    ),
                  )
                : _payments.isEmpty
                    ? RefreshIndicator(
                        onRefresh: _load,
                        child: ListView(
                          children: [
                            SizedBox(
                                height:
                                    MediaQuery.of(context).size.height * 0.25),
                            Icon(Icons.inbox_outlined,
                                size: 56,
                                color: isDark
                                    ? Colors.grey[700]
                                    : Colors.grey[300]),
                            const SizedBox(height: 12),
                            Text(
                              'Nothing waiting for approval',
                              textAlign: TextAlign.center,
                              style: TextStyle(
                                color: isDark
                                    ? AppColors.darkTextLight
                                    : Colors.grey[500],
                                fontSize: 15,
                              ),
                            ),
                          ],
                        ),
                      )
                    : RefreshIndicator(
                        onRefresh: _load,
                        child: ListView.builder(
                          padding: const EdgeInsets.all(12),
                          itemCount: _payments.length,
                          itemBuilder: (_, i) =>
                              _buildCard(_payments[i], isDark),
                        ),
                      ),
      ),
    );
  }

  Widget _buildBulkActionBar(bool isDark) {
    final count = _selectedIds.length;
    return Container(
      padding: EdgeInsets.fromLTRB(
          16, 10, 16, 10 + MediaQuery.of(context).padding.bottom),
      decoration: BoxDecoration(
        color: isDark ? AppColors.darkSurface : Colors.white,
        border: Border(
          top: BorderSide(
              color: isDark ? AppColors.darkDivider : AppColors.lightDivider),
        ),
      ),
      child: Row(
        children: [
          Expanded(
            child: OutlinedButton.icon(
              onPressed: count == 0 ? null : _bulkReject,
              icon: const Icon(Icons.close, size: 18),
              label: Text('Reject ($count)'),
              style: OutlinedButton.styleFrom(
                foregroundColor: AppColors.error,
                side: const BorderSide(color: AppColors.error),
                padding: const EdgeInsets.symmetric(vertical: 13),
              ),
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: ElevatedButton.icon(
              onPressed: count == 0 ? null : _bulkApprove,
              icon: const Icon(Icons.check, size: 18),
              label: Text('Approve ($count)'),
              style: ElevatedButton.styleFrom(
                backgroundColor: AppColors.success,
                foregroundColor: Colors.white,
                padding: const EdgeInsets.symmetric(vertical: 13),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildCard(DebtPaymentApproval p, bool isDark) {
    final selected = _selectedIds.contains(p.id);

    return Card(
      margin: const EdgeInsets.only(bottom: 10),
      color: selected
          ? AppColors.primary.withValues(alpha: isDark ? 0.18 : 0.08)
          : (isDark ? AppColors.darkCard : Colors.white),
      elevation: 1,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(10),
        side: selected
            ? const BorderSide(color: AppColors.primary, width: 1.5)
            : BorderSide.none,
      ),
      child: InkWell(
        borderRadius: BorderRadius.circular(10),
        onTap: () => _selectionMode ? _toggleSelect(p.id) : _openDetail(p),
        onLongPress: () =>
            _selectionMode ? _toggleSelect(p.id) : _enterSelectionMode(p.id),
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: Row(
            children: [
              if (_selectionMode)
                Icon(
                  selected ? Icons.check_circle : Icons.radio_button_unchecked,
                  color: selected
                      ? AppColors.primary
                      : (isDark ? Colors.grey[600] : Colors.grey[400]),
                  size: 24,
                )
              else
                Container(
                  padding: const EdgeInsets.all(9),
                  decoration: BoxDecoration(
                    color: AppColors.success.withValues(alpha: 0.12),
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: const Icon(Icons.payments_outlined,
                      color: AppColors.success, size: 22),
                ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      p.customerName.isNotEmpty
                          ? p.customerName
                          : 'Payment #${p.id}',
                      style: TextStyle(
                        fontWeight: FontWeight.w600,
                        fontSize: 15,
                        color:
                            isDark ? AppColors.darkText : AppColors.lightText,
                      ),
                    ),
                    const SizedBox(height: 3),
                    Text(
                      'By ${p.receivedBy.isNotEmpty ? p.receivedBy : 'Unknown'} · ${_formatDate(p.createdAt)}',
                      style: TextStyle(
                        fontSize: 12.5,
                        color:
                            isDark ? AppColors.darkTextLight : Colors.grey[600],
                      ),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ],
                ),
              ),
              Column(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  Text(
                    '${_currency.format(p.amount)} TSh',
                    style: const TextStyle(
                      fontSize: 14.5,
                      fontWeight: FontWeight.bold,
                      color: AppColors.success,
                    ),
                  ),
                  const SizedBox(height: 4),
                  if (!_selectionMode)
                    Icon(Icons.chevron_right,
                        size: 18,
                        color: isDark ? Colors.grey[700] : Colors.grey[400]),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Detail + act for one payment. No fetch needed -- the list row already
/// has everything.
class _DebtPaymentDetailSheet extends StatefulWidget {
  final DebtPaymentApproval payment;

  const _DebtPaymentDetailSheet({required this.payment});

  @override
  State<_DebtPaymentDetailSheet> createState() =>
      _DebtPaymentDetailSheetState();
}

class _DebtPaymentDetailSheetState extends State<_DebtPaymentDetailSheet> {
  final ApiService _apiService = ApiService();
  bool _isActing = false;
  final _currency = NumberFormat('#,##0');

  String _formatDate(String dateStr) {
    if (dateStr.isEmpty) return '';
    try {
      return DateFormat('dd MMM yyyy, HH:mm').format(DateTime.parse(dateStr));
    } catch (_) {
      return dateStr;
    }
  }

  Future<void> _approve() async {
    final p = widget.payment;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Approve payment'),
        content: Text(
          'Post ${_currency.format(p.amount)} TSh paid by ${p.customerName}? '
          'The customer\'s balance drops and a thank-you SMS is sent.',
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Cancel')),
          ElevatedButton(
            onPressed: () => Navigator.pop(ctx, true),
            style: ElevatedButton.styleFrom(backgroundColor: AppColors.success),
            child: const Text('Approve', style: TextStyle(color: Colors.white)),
          ),
        ],
      ),
    );
    if (confirmed != true) return;

    setState(() => _isActing = true);
    final response = await _apiService.approveDebtPayments([p.id]);
    if (!mounted) return;
    setState(() => _isActing = false);
    _finish(response.isSuccess, response.message);
  }

  Future<void> _reject() async {
    final controller = TextEditingController();
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Reject payment'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Text('The customer\'s balance is left unchanged.'),
            const SizedBox(height: 12),
            TextField(
              controller: controller,
              autofocus: true,
              maxLines: 2,
              decoration: const InputDecoration(
                labelText: 'Reason (optional)',
                border: OutlineInputBorder(),
                isDense: true,
              ),
            ),
          ],
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Cancel')),
          ElevatedButton(
            onPressed: () => Navigator.pop(ctx, true),
            style: ElevatedButton.styleFrom(backgroundColor: AppColors.error),
            child: const Text('Reject', style: TextStyle(color: Colors.white)),
          ),
        ],
      ),
    );
    if (confirmed != true) {
      controller.dispose();
      return;
    }

    setState(() => _isActing = true);
    final reason = controller.text.trim();
    controller.dispose();
    final response =
        await _apiService.rejectDebtPayments([widget.payment.id], reason: reason);
    if (!mounted) return;
    setState(() => _isActing = false);
    _finish(response.isSuccess, response.message);
  }

  void _finish(bool success, String message) {
    final messenger = ScaffoldMessenger.of(context);
    Navigator.pop(context, success);
    messenger.showSnackBar(
      SnackBar(
        content: Text(message),
        backgroundColor: success ? AppColors.success : AppColors.error,
      ),
    );
  }

  Widget _row(String label, String value, bool isDark) {
    final textColor = isDark ? AppColors.darkText : AppColors.lightText;
    final subColor = isDark ? AppColors.darkTextLight : Colors.grey[600];
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 5),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 110,
            child: Text(label, style: TextStyle(fontSize: 13, color: subColor)),
          ),
          Expanded(
            child: Text(value.isNotEmpty ? value : '—',
                style: TextStyle(fontSize: 13.5, color: textColor)),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final isDark = context.watch<ThemeProvider>().isDarkMode;
    final p = widget.payment;
    final textColor = isDark ? AppColors.darkText : AppColors.lightText;

    return Container(
      constraints: BoxConstraints(
        maxHeight: MediaQuery.of(context).size.height * 0.85,
      ),
      decoration: BoxDecoration(
        color: isDark ? AppColors.darkSurface : Colors.white,
        borderRadius: const BorderRadius.vertical(top: Radius.circular(16)),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const SizedBox(height: 10),
          Container(
            width: 40,
            height: 4,
            decoration: BoxDecoration(
              color: isDark ? Colors.grey[700] : Colors.grey[300],
              borderRadius: BorderRadius.circular(2),
            ),
          ),
          const SizedBox(height: 14),
          Flexible(
            child: SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(18, 0, 18, 12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    p.customerName.isNotEmpty
                        ? p.customerName
                        : 'Payment #${p.id}',
                    style: TextStyle(
                        fontSize: 18,
                        fontWeight: FontWeight.bold,
                        color: textColor),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    'Payment #${p.id} · ${_formatDate(p.createdAt)}',
                    style: TextStyle(
                        fontSize: 13,
                        color: isDark
                            ? AppColors.darkTextLight
                            : Colors.grey[600]),
                  ),
                  const Divider(height: 24),
                  _row('Received by', p.receivedBy, isDark),
                  if (p.customerPhone != null && p.customerPhone!.isNotEmpty)
                    _row('Phone', p.customerPhone!, isDark),
                  _row('Payment date', p.paymentDate, isDark),
                  if (p.source != null && p.source!.isNotEmpty)
                    _row('Source', p.source!, isDark),
                  if (p.description != null && p.description!.isNotEmpty)
                    _row('Description', p.description!, isDark),
                  const SizedBox(height: 10),
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.all(14),
                    decoration: BoxDecoration(
                      color: AppColors.success.withValues(alpha: 0.1),
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(
                          color: AppColors.success.withValues(alpha: 0.3)),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text('Amount paid',
                            style: TextStyle(
                                fontSize: 12,
                                color: isDark
                                    ? AppColors.darkTextLight
                                    : Colors.grey[600])),
                        Text('${_currency.format(p.amount)} TSh',
                            style: const TextStyle(
                                fontSize: 20,
                                fontWeight: FontWeight.bold,
                                color: AppColors.success)),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
          Container(
            padding: const EdgeInsets.fromLTRB(16, 10, 16, 20),
            decoration: BoxDecoration(
              border: Border(
                top: BorderSide(
                    color:
                        isDark ? AppColors.darkDivider : AppColors.lightDivider),
              ),
            ),
            child: Row(
              children: [
                Expanded(
                  child: OutlinedButton.icon(
                    onPressed: _isActing ? null : _reject,
                    icon: const Icon(Icons.close, size: 18),
                    label: const Text('Reject'),
                    style: OutlinedButton.styleFrom(
                      foregroundColor: AppColors.error,
                      side: const BorderSide(color: AppColors.error),
                      padding: const EdgeInsets.symmetric(vertical: 13),
                    ),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: ElevatedButton.icon(
                    onPressed: _isActing ? null : _approve,
                    icon: _isActing
                        ? const SizedBox(
                            width: 16,
                            height: 16,
                            child: CircularProgressIndicator(
                                strokeWidth: 2, color: Colors.white),
                          )
                        : const Icon(Icons.check, size: 18),
                    label: const Text('Approve'),
                    style: ElevatedButton.styleFrom(
                      backgroundColor: AppColors.success,
                      foregroundColor: Colors.white,
                      padding: const EdgeInsets.symmetric(vertical: 13),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
