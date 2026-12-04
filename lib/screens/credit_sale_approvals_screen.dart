import 'dart:async';
import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';
import '../services/api_service.dart';
import '../models/credit_sale_approval.dart';
import '../providers/theme_provider.dart';
import '../providers/connectivity_provider.dart';
import '../providers/offline_provider.dart';
import '../utils/constants.dart';

const _kCreditSaleApprovalsCacheKey = 'credit_sale_approvals';

List<Map<String, dynamic>> _creditSaleApprovalsToJson(
        List<CreditSaleApproval> sales) =>
    sales
        .map((s) => {
              'sale_id': s.saleId,
              'sale_time': s.saleTime,
              'customer_id': s.customerId,
              'customer_name': s.customerName,
              'customer_phone': s.customerPhone,
              'employee_name': s.employeeName,
              'credit_amount': s.creditAmount,
              'paid_now': s.paidNow,
              'items': s.items,
              'comment': s.comment,
            })
        .toList();

/// Review queue for credit sales queued by the tenant's opt-in "require
/// approval for credit sales" setting. Unlike Item Approvals, a row already
/// carries everything there is to show -- no separate detail fetch, and no
/// separate bulk permission (sales_approve_credit covers both single and
/// bulk acts here, since Credit_approvals has no dedicated bulk endpoint).
class CreditSaleApprovalsScreen extends StatefulWidget {
  const CreditSaleApprovalsScreen({super.key});

  @override
  State<CreditSaleApprovalsScreen> createState() =>
      _CreditSaleApprovalsScreenState();
}

class _CreditSaleApprovalsScreenState
    extends State<CreditSaleApprovalsScreen> {
  final ApiService _apiService = ApiService();
  List<CreditSaleApproval> _sales = [];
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

    final response = await _apiService.getPendingCreditSales();

    if (response.isSuccess && response.data != null) {
      unawaited(offlineProvider.cacheSnapshot(
        _kCreditSaleApprovalsCacheKey,
        jsonEncode(_creditSaleApprovalsToJson(response.data!)),
      ));
      if (mounted) {
        setState(() {
          _isLoading = false;
          _sales = response.data!;
        });
      }
    } else {
      // Online call failed (e.g. connectivity dropped mid-request) -- fall
      // back to the cached snapshot before showing an error.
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
        await offlineProvider.getSnapshot(_kCreditSaleApprovalsCacheKey);
    if (cachedJson == null) return false;

    final rows = (jsonDecode(cachedJson) as List)
        .map((r) => CreditSaleApproval.fromJson(r as Map<String, dynamic>))
        .toList();
    if (mounted) {
      setState(() {
        _isLoading = false;
        _sales = rows;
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

  void _toggleSelect(int saleId) {
    setState(() {
      if (!_selectedIds.remove(saleId)) {
        _selectedIds.add(saleId);
      }
    });
  }

  void _selectAll() {
    setState(() => _selectedIds.addAll(_sales.map((s) => s.saleId)));
  }

  void _exitSelectionMode() {
    setState(() {
      _selectionMode = false;
      _selectedIds.clear();
    });
  }

  Future<void> _openDetail(CreditSaleApproval sale) async {
    final acted = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => _CreditSaleDetailSheet(sale: sale),
    );
    if (acted == true) _load();
  }

  Future<void> _bulkApprove() async {
    final ids = _selectedIds.toList();
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('Approve ${ids.length} sale${ids.length == 1 ? '' : 's'}?'),
        content: const Text(
          'Each sale posts for real, one at a time. Stock already left when '
          'the sale was made.',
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
        title: Text('Reject ${ids.length} sale${ids.length == 1 ? '' : 's'}?'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Text('Stock deducted at sale time is returned.'),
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
            child:
                const Text('Reject all', style: TextStyle(color: Colors.white)),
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
            Text('${ids.length} sale${ids.length == 1 ? '' : 's'}'),
          ],
        ),
      ),
    );

    final response = isApprove
        ? await _apiService.approveCreditSales(ids)
        : await _apiService.rejectCreditSales(ids, reason: reason);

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
              : 'Credit Sale Approvals'),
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
                    onPressed: _selectedIds.length == _sales.length
                        ? null
                        : _selectAll,
                  ),
                ]
              : [
                  if (_sales.isNotEmpty)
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
                : _sales.isEmpty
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
                          itemCount: _sales.length,
                          itemBuilder: (_, i) =>
                              _buildCard(_sales[i], isDark),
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

  Widget _buildCard(CreditSaleApproval s, bool isDark) {
    final selected = _selectedIds.contains(s.saleId);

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
        onTap: () =>
            _selectionMode ? _toggleSelect(s.saleId) : _openDetail(s),
        onLongPress: () => _selectionMode
            ? _toggleSelect(s.saleId)
            : _enterSelectionMode(s.saleId),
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
                    color: AppColors.warning.withValues(alpha: 0.12),
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: const Icon(Icons.credit_card,
                      color: AppColors.warning, size: 22),
                ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      s.customerName.isNotEmpty ? s.customerName : 'Sale #${s.saleId}',
                      style: TextStyle(
                        fontWeight: FontWeight.w600,
                        fontSize: 15,
                        color:
                            isDark ? AppColors.darkText : AppColors.lightText,
                      ),
                    ),
                    const SizedBox(height: 3),
                    Text(
                      'By ${s.employeeName.isNotEmpty ? s.employeeName : 'Unknown'} · ${_formatDate(s.saleTime)}',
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
                    '${_currency.format(s.creditAmount)} TSh',
                    style: const TextStyle(
                      fontSize: 14.5,
                      fontWeight: FontWeight.bold,
                      color: AppColors.warning,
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

/// Detail + act for one sale. No fetch needed -- the list row already has
/// everything, unlike item approvals where the list omits the diff.
class _CreditSaleDetailSheet extends StatefulWidget {
  final CreditSaleApproval sale;

  const _CreditSaleDetailSheet({required this.sale});

  @override
  State<_CreditSaleDetailSheet> createState() =>
      _CreditSaleDetailSheetState();
}

class _CreditSaleDetailSheetState extends State<_CreditSaleDetailSheet> {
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
    final s = widget.sale;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Approve credit sale'),
        content: Text(
          'Post sale #${s.saleId} (${_currency.format(s.creditAmount)} TSh on '
          'credit) for ${s.customerName}?',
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
    final response = await _apiService.approveCreditSales([s.saleId]);
    if (!mounted) return;
    setState(() => _isActing = false);
    _finish(response.isSuccess, response.message);
  }

  Future<void> _reject() async {
    final controller = TextEditingController();
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Reject credit sale'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Text('Stock deducted at sale time is returned.'),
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
    final response = await _apiService
        .rejectCreditSales([widget.sale.saleId], reason: reason);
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
    final s = widget.sale;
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
                    s.customerName.isNotEmpty ? s.customerName : 'Sale #${s.saleId}',
                    style: TextStyle(
                        fontSize: 18,
                        fontWeight: FontWeight.bold,
                        color: textColor),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    'Sale #${s.saleId} · ${_formatDate(s.saleTime)}',
                    style: TextStyle(
                        fontSize: 13,
                        color: isDark
                            ? AppColors.darkTextLight
                            : Colors.grey[600]),
                  ),
                  const Divider(height: 24),
                  _row('Sold by', s.employeeName, isDark),
                  if (s.customerPhone != null && s.customerPhone!.isNotEmpty)
                    _row('Phone', s.customerPhone!, isDark),
                  _row('Items', s.items ?? '', isDark),
                  if (s.comment != null && s.comment!.isNotEmpty)
                    _row('Comment', s.comment!, isDark),
                  const SizedBox(height: 10),
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.all(14),
                    decoration: BoxDecoration(
                      color: AppColors.warning.withValues(alpha: 0.1),
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(
                          color: AppColors.warning.withValues(alpha: 0.3)),
                    ),
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text('On credit',
                                style: TextStyle(
                                    fontSize: 12,
                                    color: isDark
                                        ? AppColors.darkTextLight
                                        : Colors.grey[600])),
                            Text('${_currency.format(s.creditAmount)} TSh',
                                style: const TextStyle(
                                    fontSize: 20,
                                    fontWeight: FontWeight.bold,
                                    color: AppColors.warning)),
                          ],
                        ),
                        if (s.paidNow > 0)
                          Column(
                            crossAxisAlignment: CrossAxisAlignment.end,
                            children: [
                              Text('Paid now',
                                  style: TextStyle(
                                      fontSize: 12,
                                      color: isDark
                                          ? AppColors.darkTextLight
                                          : Colors.grey[600])),
                              Text('${_currency.format(s.paidNow)} TSh',
                                  style: TextStyle(
                                      fontSize: 15,
                                      fontWeight: FontWeight.w600,
                                      color: textColor)),
                            ],
                          ),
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
