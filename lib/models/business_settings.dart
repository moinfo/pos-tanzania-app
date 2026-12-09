/// Admin-only business settings -- the mobile equivalent of web's My
/// Subscription page (minus Contract Rules, which already has its own
/// screen/model: see ContractSettings). Backed by api/Business_settings.php,
/// gated on the 'employees' module grant on both ends.
library;

class BusinessInfo {
  final String tenantName;
  final String company;
  final String address;
  final String phone;
  final String receiptTin;
  final String receiptAuthorizedName;
  final bool cashSubmitSupplierCashInFormula;

  const BusinessInfo({
    required this.tenantName,
    required this.company,
    required this.address,
    required this.phone,
    required this.receiptTin,
    required this.receiptAuthorizedName,
    required this.cashSubmitSupplierCashInFormula,
  });

  factory BusinessInfo.fromJson(Map<String, dynamic> json) {
    return BusinessInfo(
      tenantName: '${json['tenant_name'] ?? ''}',
      company: '${json['company'] ?? ''}',
      address: '${json['address'] ?? ''}',
      phone: '${json['phone'] ?? ''}',
      receiptTin: '${json['receipt_tin'] ?? ''}',
      receiptAuthorizedName: '${json['receipt_authorized_name'] ?? ''}',
      cashSubmitSupplierCashInFormula:
          json['cash_submit_supplier_cash_in_formula'] == true,
    );
  }

  Map<String, dynamic> toJson() => {
        'tenant_name': tenantName,
        'company': company,
        'address': address,
        'phone': phone,
        'receipt_tin': receiptTin,
        'receipt_authorized_name': receiptAuthorizedName,
        'cash_submit_supplier_cash_in_formula':
            cashSubmitSupplierCashInFormula,
      };

  BusinessInfo copyWith({
    String? tenantName,
    String? company,
    String? address,
    String? phone,
    String? receiptTin,
    String? receiptAuthorizedName,
    bool? cashSubmitSupplierCashInFormula,
  }) {
    return BusinessInfo(
      tenantName: tenantName ?? this.tenantName,
      company: company ?? this.company,
      address: address ?? this.address,
      phone: phone ?? this.phone,
      receiptTin: receiptTin ?? this.receiptTin,
      receiptAuthorizedName:
          receiptAuthorizedName ?? this.receiptAuthorizedName,
      cashSubmitSupplierCashInFormula: cashSubmitSupplierCashInFormula ??
          this.cashSubmitSupplierCashInFormula,
    );
  }
}

class ApprovalSettings {
  final bool itemApprovalEnabled;
  final bool itemApprovalApprovers;
  final bool transferApprovalEnabled;
  final bool receivingApprovalEnabled;
  final bool profitIncludesExpenses;

  const ApprovalSettings({
    required this.itemApprovalEnabled,
    required this.itemApprovalApprovers,
    required this.transferApprovalEnabled,
    required this.receivingApprovalEnabled,
    required this.profitIncludesExpenses,
  });

  factory ApprovalSettings.fromJson(Map<String, dynamic> json) {
    return ApprovalSettings(
      itemApprovalEnabled: json['item_approval_enabled'] == true,
      itemApprovalApprovers: json['item_approval_approvers'] == true,
      transferApprovalEnabled: json['transfer_approval_enabled'] == true,
      receivingApprovalEnabled: json['receiving_approval_enabled'] == true,
      profitIncludesExpenses: json['profit_includes_expenses'] == true,
    );
  }

  Map<String, dynamic> toJson() => {
        'item_approval_enabled': itemApprovalEnabled,
        'item_approval_approvers': itemApprovalApprovers,
        'transfer_approval_enabled': transferApprovalEnabled,
        'receiving_approval_enabled': receivingApprovalEnabled,
        'profit_includes_expenses': profitIncludesExpenses,
      };

  ApprovalSettings copyWith({
    bool? itemApprovalEnabled,
    bool? itemApprovalApprovers,
    bool? transferApprovalEnabled,
    bool? receivingApprovalEnabled,
    bool? profitIncludesExpenses,
  }) {
    return ApprovalSettings(
      itemApprovalEnabled: itemApprovalEnabled ?? this.itemApprovalEnabled,
      itemApprovalApprovers:
          itemApprovalApprovers ?? this.itemApprovalApprovers,
      transferApprovalEnabled:
          transferApprovalEnabled ?? this.transferApprovalEnabled,
      receivingApprovalEnabled:
          receivingApprovalEnabled ?? this.receivingApprovalEnabled,
      profitIncludesExpenses:
          profitIncludesExpenses ?? this.profitIncludesExpenses,
    );
  }
}

/// Shared shape for credit-sale and debt-payment approval -- each is an
/// on/off switch plus an auto-approve-below-this-amount limit.
class LimitApproval {
  final bool enabled;
  final double limit;

  const LimitApproval({required this.enabled, required this.limit});

  factory LimitApproval.fromJson(Map<String, dynamic> json) {
    return LimitApproval(
      enabled: json['enabled'] == true,
      limit: (json['limit'] as num?)?.toDouble() ?? 0,
    );
  }
}

class OptionalModule {
  final String moduleId;
  final String name;
  final String description;
  final bool enabled;

  const OptionalModule({
    required this.moduleId,
    required this.name,
    required this.description,
    required this.enabled,
  });

  factory OptionalModule.fromJson(Map<String, dynamic> json) {
    return OptionalModule(
      moduleId: '${json['module_id'] ?? ''}',
      name: '${json['name'] ?? ''}',
      description: '${json['description'] ?? ''}',
      enabled: json['enabled'] == true,
    );
  }
}

class BusinessBankAccount {
  final int id;
  final String bankName;
  final String accountName;
  final String accountNumber;
  final bool isActive;

  const BusinessBankAccount({
    required this.id,
    required this.bankName,
    required this.accountName,
    required this.accountNumber,
    required this.isActive,
  });

  factory BusinessBankAccount.fromJson(Map<String, dynamic> json) {
    return BusinessBankAccount(
      id: (json['id'] as num?)?.toInt() ?? 0,
      bankName: '${json['bank_name'] ?? ''}',
      accountName: '${json['account_name'] ?? ''}',
      accountNumber: '${json['account_number'] ?? ''}',
      isActive: json['is_active'] == true,
    );
  }
}

class BusinessSettings {
  final BusinessInfo businessInfo;
  final ApprovalSettings approvals;
  final LimitApproval creditApproval;
  final LimitApproval debtApproval;
  final List<OptionalModule> optionalModules;
  final List<BusinessBankAccount> bankAccounts;

  const BusinessSettings({
    required this.businessInfo,
    required this.approvals,
    required this.creditApproval,
    required this.debtApproval,
    required this.optionalModules,
    required this.bankAccounts,
  });

  factory BusinessSettings.fromJson(Map<String, dynamic> json) {
    return BusinessSettings(
      businessInfo: BusinessInfo.fromJson(
          json['business_info'] as Map<String, dynamic>? ?? {}),
      approvals: ApprovalSettings.fromJson(
          json['approvals'] as Map<String, dynamic>? ?? {}),
      creditApproval: LimitApproval.fromJson(
          json['credit_approval'] as Map<String, dynamic>? ?? {}),
      debtApproval: LimitApproval.fromJson(
          json['debt_approval'] as Map<String, dynamic>? ?? {}),
      optionalModules: (json['optional_modules'] as List<dynamic>? ?? [])
          .map((m) => OptionalModule.fromJson(m as Map<String, dynamic>))
          .toList(),
      bankAccounts: (json['bank_accounts'] as List<dynamic>? ?? [])
          .map((a) => BusinessBankAccount.fromJson(a as Map<String, dynamic>))
          .toList(),
    );
  }

  BusinessSettings copyWith({
    BusinessInfo? businessInfo,
    ApprovalSettings? approvals,
    LimitApproval? creditApproval,
    LimitApproval? debtApproval,
    List<OptionalModule>? optionalModules,
    List<BusinessBankAccount>? bankAccounts,
  }) {
    return BusinessSettings(
      businessInfo: businessInfo ?? this.businessInfo,
      approvals: approvals ?? this.approvals,
      creditApproval: creditApproval ?? this.creditApproval,
      debtApproval: debtApproval ?? this.debtApproval,
      optionalModules: optionalModules ?? this.optionalModules,
      bankAccounts: bankAccounts ?? this.bankAccounts,
    );
  }
}
