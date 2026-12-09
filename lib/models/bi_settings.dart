/// Thresholds the 4 BI reports (top items, period comparison, slow-moving,
/// stock suggestions) fall back to -- tenant-wide, stored server-side in
/// app_config (see api/reports/bi/settings on the backend), editable by
/// admins only.
class BiSettings {
  final int topItemsCount;
  final String topItemsSort; // revenue | quantity | profit | margin
  final int periodComparisonCount;
  final int slowMovingDays;
  final int slowMovingCount;
  final int stockSuggestionsCount;

  const BiSettings({
    required this.topItemsCount,
    required this.topItemsSort,
    required this.periodComparisonCount,
    required this.slowMovingDays,
    required this.slowMovingCount,
    required this.stockSuggestionsCount,
  });

  factory BiSettings.fromJson(Map<String, dynamic> json) => BiSettings(
        topItemsCount: (json['top_items_count'] as num?)?.toInt() ?? 15,
        topItemsSort: json['top_items_sort']?.toString() ?? 'revenue',
        periodComparisonCount: (json['period_comparison_count'] as num?)?.toInt() ?? 10,
        slowMovingDays: (json['slow_moving_days'] as num?)?.toInt() ?? 30,
        slowMovingCount: (json['slow_moving_count'] as num?)?.toInt() ?? 50,
        stockSuggestionsCount: (json['stock_suggestions_count'] as num?)?.toInt() ?? 50,
      );

  Map<String, dynamic> toJson() => {
        'top_items_count': topItemsCount,
        'top_items_sort': topItemsSort,
        'period_comparison_count': periodComparisonCount,
        'slow_moving_days': slowMovingDays,
        'slow_moving_count': slowMovingCount,
        'stock_suggestions_count': stockSuggestionsCount,
      };

  BiSettings copyWith({
    int? topItemsCount,
    String? topItemsSort,
    int? periodComparisonCount,
    int? slowMovingDays,
    int? slowMovingCount,
    int? stockSuggestionsCount,
  }) =>
      BiSettings(
        topItemsCount: topItemsCount ?? this.topItemsCount,
        topItemsSort: topItemsSort ?? this.topItemsSort,
        periodComparisonCount: periodComparisonCount ?? this.periodComparisonCount,
        slowMovingDays: slowMovingDays ?? this.slowMovingDays,
        slowMovingCount: slowMovingCount ?? this.slowMovingCount,
        stockSuggestionsCount: stockSuggestionsCount ?? this.stockSuggestionsCount,
      );

  static const BiSettings fallback = BiSettings(
    topItemsCount: 15,
    topItemsSort: 'revenue',
    periodComparisonCount: 10,
    slowMovingDays: 30,
    slowMovingCount: 50,
    stockSuggestionsCount: 50,
  );
}
