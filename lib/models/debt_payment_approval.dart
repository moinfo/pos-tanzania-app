// A customer debt/credit payment queued by the tenant's opt-in "require
// approval for debt payments" setting. Same shape as CreditSaleApproval --
// the list endpoint already returns everything there is to show, no
// separate before/after diff to fetch per row.
// Backend: application/controllers/api/Credit_approvals.php::payments().

class DebtPaymentApproval {
  final int id;
  final int customerId;
  final String customerName;
  final String? customerPhone;
  final double amount;
  final String paymentDate;
  final String? description;
  final String receivedBy;
  final String? source;
  final String createdAt;

  DebtPaymentApproval({
    required this.id,
    required this.customerId,
    required this.customerName,
    this.customerPhone,
    required this.amount,
    required this.paymentDate,
    this.description,
    required this.receivedBy,
    this.source,
    required this.createdAt,
  });

  factory DebtPaymentApproval.fromJson(Map<String, dynamic> json) {
    return DebtPaymentApproval(
      id: _toInt(json['id']),
      customerId: _toInt(json['customer_id']),
      customerName: json['customer_name']?.toString() ?? '',
      customerPhone: json['customer_phone']?.toString(),
      amount: _toDouble(json['amount']),
      paymentDate: json['payment_date']?.toString() ?? '',
      description: json['description']?.toString(),
      receivedBy: json['received_by']?.toString() ?? '',
      source: json['source']?.toString(),
      createdAt: json['created_at']?.toString() ?? '',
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
