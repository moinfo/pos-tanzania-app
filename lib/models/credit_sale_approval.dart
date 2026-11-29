// A credit sale queued by the tenant's opt-in "require approval for credit
// sales" setting (sale_status = PENDING_APPROVAL). Unlike item/transfer
// approvals, the list endpoint already returns everything there is to show --
// there is no separate before/after diff to fetch per row.
// Backend: application/controllers/api/Credit_approvals.php::sales().

class CreditSaleApproval {
  final int saleId;
  final String saleTime;
  final int? customerId;
  final String customerName;
  final String? customerPhone;
  final String employeeName;
  final double creditAmount;
  final double paidNow;
  final String? items;
  final String? comment;

  CreditSaleApproval({
    required this.saleId,
    required this.saleTime,
    this.customerId,
    required this.customerName,
    this.customerPhone,
    required this.employeeName,
    required this.creditAmount,
    required this.paidNow,
    this.items,
    this.comment,
  });

  factory CreditSaleApproval.fromJson(Map<String, dynamic> json) {
    return CreditSaleApproval(
      saleId: _toInt(json['sale_id']),
      saleTime: json['sale_time']?.toString() ?? '',
      customerId: json['customer_id'] == null ? null : _toInt(json['customer_id']),
      customerName: json['customer_name']?.toString() ?? '',
      customerPhone: json['customer_phone']?.toString(),
      employeeName: json['employee_name']?.toString() ?? '',
      creditAmount: _toDouble(json['credit_amount']),
      paidNow: _toDouble(json['paid_now']),
      items: json['items']?.toString(),
      comment: json['comment']?.toString(),
    );
  }
}

int _toInt(dynamic value, {int fallback = 0}) {
  if (value is int) return value;
  return int.tryParse(value?.toString() ?? '') ?? fallback;
}

double _toDouble(dynamic value, {double fallback = 0}) {
  if (value is num) return value.toDouble();
  return double.tryParse(value?.toString() ?? '') ?? fallback;
}
