class Contract {
  final int id;
  final String name;
  final String phone;

  /// Separate WhatsApp number, if the customer uses a different line for
  /// WhatsApp than the phone above -- null/empty falls back to [phone].
  final String? whatsappPhone;
  final String date;
  final String endDate;
  final String contractDescription;
  final int contractTime;
  final double contractCost;
  final double returnAmount;
  final double contractAmount;
  final String guarantor1;
  final String guarantor2;
  final String phoneGuarantor1;
  final String phoneGuarantor2;
  final double payments;
  final double services;
  final double balance;
  final double profit;
  final int days;
  final int weeks;
  final double daysPaid;
  final double daysUnpaid;
  final double currentUnpaid;

  /// Already folded into currentUnpaid -- broken out separately so the UI
  /// can show it as its own line rather than leaving it invisible inside
  /// one number. Zero unless the tenant has set a late fee (My Subscription
  /// -> Contract Rules) and this contract is past the grace period.
  final double penalty;

  /// Server-computed (Contract::compute_metrics on the backend) rather than
  /// derived client-side from balance alone: 'terminated' (defaulted/
  /// repossessed -- overrides everything else), 'completed' (paid in
  /// full), 'on_track', 'behind' (<=7 days), or 'overdue' (>7 days). A
  /// contract stops accruing new "unpaid" days once its term ends, the
  /// balance is paid off, or it's terminated -- see isExpired/isCompleted/
  /// isTerminated.
  final String status;
  final bool isExpired;
  final bool isCompleted;
  final bool isTerminated;
  final String? terminationReason;

  final String? assetPlateNumber;
  final String? assetChassisNumber;
  final String? assetInsuranceProvider;
  final String? assetInsuranceExpiry;

  /// One-time fee frozen onto the contract when it was terminated (My
  /// Subscription -> Contract Rules -> repossession fee). Already folded
  /// into balance -- broken out so the UI can show it as its own line.
  final double repossessionFeeCharged;

  /// Which collection-escalation tier a delinquent contract is in right
  /// now: null (not behind), 'reminder', 'warning', or 'final_notice' --
  /// see Contract::compute_metrics() on the backend. Purely informational;
  /// termination itself is still driven by status/isTerminated.
  final String? collectionStage;

  Contract({
    required this.id,
    required this.name,
    required this.phone,
    this.whatsappPhone,
    required this.date,
    required this.endDate,
    required this.contractDescription,
    required this.contractTime,
    required this.contractCost,
    required this.returnAmount,
    required this.contractAmount,
    required this.guarantor1,
    required this.guarantor2,
    required this.phoneGuarantor1,
    required this.phoneGuarantor2,
    required this.payments,
    required this.services,
    required this.balance,
    required this.profit,
    required this.days,
    required this.weeks,
    required this.daysPaid,
    required this.daysUnpaid,
    required this.currentUnpaid,
    this.penalty = 0,
    this.status = 'on_track',
    this.isExpired = false,
    this.isCompleted = false,
    this.isTerminated = false,
    this.terminationReason,
    this.assetPlateNumber,
    this.assetChassisNumber,
    this.assetInsuranceProvider,
    this.assetInsuranceExpiry,
    this.repossessionFeeCharged = 0,
    this.collectionStage,
  });

  factory Contract.fromJson(Map<String, dynamic> json) {
    return Contract(
      id: json['id'] as int,
      name: json['name'] as String,
      phone: json['phone'] as String? ?? '',
      whatsappPhone: json['whatsapp_phone'] as String?,
      date: json['date'] as String,
      endDate: json['end_date'] as String,
      contractDescription: json['contract_description'] as String? ?? '',
      contractTime: json['contract_time'] as int,
      contractCost: (json['contract_cost'] as num).toDouble(),
      returnAmount: (json['return_amount'] as num).toDouble(),
      contractAmount: (json['contract_amount'] as num).toDouble(),
      guarantor1: json['guarantor1'] as String? ?? '',
      guarantor2: json['guarantor2'] as String? ?? '',
      phoneGuarantor1: json['phone_guarantor1'] as String? ?? '',
      phoneGuarantor2: json['phone_guarantor2'] as String? ?? '',
      payments: (json['payments'] as num).toDouble(),
      services: (json['services'] as num).toDouble(),
      balance: (json['balance'] as num).toDouble(),
      profit: (json['profit'] as num).toDouble(),
      days: json['days'] as int,
      weeks: json['weeks'] as int,
      daysPaid: (json['days_paid'] as num).toDouble(),
      daysUnpaid: (json['days_unpaid'] as num).toDouble(),
      currentUnpaid: (json['current_unpaid'] as num).toDouble(),
      penalty: (json['penalty'] as num?)?.toDouble() ?? 0,
      status: json['status'] as String? ?? 'on_track',
      isExpired: json['is_expired'] as bool? ?? false,
      isCompleted: json['is_completed'] as bool? ?? false,
      isTerminated: json['is_terminated'] as bool? ?? false,
      terminationReason: json['termination_reason'] as String?,
      assetPlateNumber: json['asset_plate_number'] as String?,
      assetChassisNumber: json['asset_chassis_number'] as String?,
      assetInsuranceProvider: json['asset_insurance_provider'] as String?,
      assetInsuranceExpiry: json['asset_insurance_expiry'] as String?,
      repossessionFeeCharged:
          (json['repossession_fee_charged'] as num?)?.toDouble() ?? 0,
      collectionStage: json['collection_stage'] as String?,
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'id': id,
      'name': name,
      'phone': phone,
      'whatsapp_phone': whatsappPhone,
      'date': date,
      'end_date': endDate,
      'contract_description': contractDescription,
      'contract_time': contractTime,
      'contract_cost': contractCost,
      'return_amount': returnAmount,
      'contract_amount': contractAmount,
      'guarantor1': guarantor1,
      'guarantor2': guarantor2,
      'phone_guarantor1': phoneGuarantor1,
      'phone_guarantor2': phoneGuarantor2,
      'payments': payments,
      'services': services,
      'balance': balance,
      'profit': profit,
      'days': days,
      'weeks': weeks,
      'days_paid': daysPaid,
      'days_unpaid': daysUnpaid,
      'current_unpaid': currentUnpaid,
      'penalty': penalty,
      'status': status,
      'is_expired': isExpired,
      'is_completed': isCompleted,
      'is_terminated': isTerminated,
      'termination_reason': terminationReason,
      'asset_plate_number': assetPlateNumber,
      'asset_chassis_number': assetChassisNumber,
      'asset_insurance_provider': assetInsuranceProvider,
      'asset_insurance_expiry': assetInsuranceExpiry,
      'repossession_fee_charged': repossessionFeeCharged,
      'collection_stage': collectionStage,
    };
  }
}

class StatementEntry {
  final int id;
  final String date;
  final String description;
  final double credit;
  final double debit;
  final double balance;
  final String type; // 'opening', 'transaction', 'closing'

  StatementEntry({
    required this.id,
    required this.date,
    required this.description,
    required this.credit,
    required this.debit,
    required this.balance,
    required this.type,
  });

  factory StatementEntry.fromJson(Map<String, dynamic> json) {
    return StatementEntry(
      id: json['id'] as int,
      date: json['date'] as String,
      description: json['description'] as String,
      credit: (json['credit'] as num).toDouble(),
      debit: (json['debit'] as num).toDouble(),
      balance: (json['balance'] as num).toDouble(),
      type: json['type'] as String,
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'id': id,
      'date': date,
      'description': description,
      'credit': credit,
      'debit': debit,
      'balance': balance,
      'type': type,
    };
  }
}

class ContractStatement {
  final Contract contract;
  final List<StatementEntry> statement;
  final String startDate;
  final String endDate;

  ContractStatement({
    required this.contract,
    required this.statement,
    required this.startDate,
    required this.endDate,
  });

  factory ContractStatement.fromJson(Map<String, dynamic> json) {
    return ContractStatement(
      contract: Contract.fromJson(json['contract'] as Map<String, dynamic>),
      statement: (json['statement'] as List<dynamic>? ?? const [])
          .map((e) => StatementEntry.fromJson(e as Map<String, dynamic>))
          .toList(),
      startDate: json['start_date'] as String? ?? '',
      endDate: json['end_date'] as String? ?? '',
    );
  }

  Map<String, dynamic> toJson() => {
        'contract': contract.toJson(),
        'statement': statement.map((e) => e.toJson()).toList(),
        'start_date': startDate,
        'end_date': endDate,
      };
}
