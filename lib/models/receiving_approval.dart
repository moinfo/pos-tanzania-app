// A receiving staged by the tenant's opt-in "require approval for
// receivings" setting, waiting for an approver. Unlike credit sale/debt
// payment approvals, stock has NOT moved yet for these -- approving is what
// actually applies the receiving (see Receiving_change_lib on the backend).
// Backend: application/controllers/api/Receiving_approvals.php::index().

class ReceivingApprovalLine {
  final int itemId;
  final String? itemName;
  final double quantity;
  final double costPrice;
  final double total;

  ReceivingApprovalLine({
    required this.itemId,
    this.itemName,
    required this.quantity,
    required this.costPrice,
    required this.total,
  });

  factory ReceivingApprovalLine.fromJson(Map<String, dynamic> json) {
    return ReceivingApprovalLine(
      itemId: _toInt(json['item_id']),
      itemName: json['item_name']?.toString(),
      quantity: _toDouble(json['quantity']),
      costPrice: _toDouble(json['cost_price']),
      total: _toDouble(json['total']),
    );
  }
}

class ReceivingApproval {
  final int requestId;
  final String source; // 'api' or the web source value
  final String status;
  final String mode;
  final int supplierId;
  final String supplierName;
  final String? paymentType;
  final String? reference;
  final String? comment;
  final List<ReceivingApprovalLine> items;
  final double total;
  final String requestedBy;
  final String createdAt;

  ReceivingApproval({
    required this.requestId,
    required this.source,
    required this.status,
    required this.mode,
    required this.supplierId,
    required this.supplierName,
    this.paymentType,
    this.reference,
    this.comment,
    required this.items,
    required this.total,
    required this.requestedBy,
    required this.createdAt,
  });

  factory ReceivingApproval.fromJson(Map<String, dynamic> json) {
    return ReceivingApproval(
      requestId: _toInt(json['request_id']),
      source: json['source']?.toString() ?? '',
      status: json['status']?.toString() ?? '',
      mode: json['mode']?.toString() ?? 'receive',
      supplierId: _toInt(json['supplier_id']),
      supplierName: json['supplier_name']?.toString() ?? '',
      paymentType: json['payment_type']?.toString(),
      reference: json['reference']?.toString(),
      comment: json['comment']?.toString(),
      items: ((json['items'] as List?) ?? [])
          .map((r) => ReceivingApprovalLine.fromJson(r as Map<String, dynamic>))
          .toList(),
      total: _toDouble(json['total']),
      requestedBy: json['requested_by']?.toString() ?? '',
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
