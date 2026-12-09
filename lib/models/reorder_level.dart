/// Models for the Stock Planner (reorder levels) feature, mirroring
/// `STOCK_PLANNER_API.md` / `application/controllers/api/Reorder_levels.php`
/// in the backend one-to-one.
library;

double? _toDoubleOrNull(dynamic v) {
  if (v == null) return null;
  if (v is num) return v.toDouble();
  return double.tryParse(v.toString());
}

double _toDouble(dynamic v, [double fallback = 0]) => _toDoubleOrNull(v) ?? fallback;

int _toInt(dynamic v, [int fallback = 0]) {
  if (v == null) return fallback;
  if (v is int) return v;
  if (v is num) return v.toInt();
  return int.tryParse(v.toString()) ?? fallback;
}

class ReorderSettings {
  final int leadDays;
  final int safetyDays;
  final int orderDays;
  final bool autoUpdate;

  ReorderSettings({
    required this.leadDays,
    required this.safetyDays,
    required this.orderDays,
    required this.autoUpdate,
  });

  factory ReorderSettings.fromJson(Map<String, dynamic> json) {
    return ReorderSettings(
      leadDays: _toInt(json['lead_days'], 3),
      safetyDays: _toInt(json['safety_days'], 2),
      orderDays: _toInt(json['order_days'], 14),
      autoUpdate: json['auto_update'] == true || json['auto_update'] == 'true',
    );
  }

  Map<String, dynamic> toJson() => {
        'lead_days': leadDays,
        'safety_days': safetyDays,
        'order_days': orderDays,
        'auto_update': autoUpdate,
      };
}

class ReorderDashboardCard {
  final int parents;
  final int children;
  final String listFilter;

  ReorderDashboardCard({required this.parents, required this.children, required this.listFilter});

  factory ReorderDashboardCard.fromJson(Map<String, dynamic> json) => ReorderDashboardCard(
        parents: _toInt(json['parents']),
        children: _toInt(json['children']),
        listFilter: json['list_filter']?.toString() ?? '',
      );
}

class ReorderDashboard {
  final Map<String, ReorderDashboardCard> cards;
  final double estimatedBuyCost;
  final int buyNowDaysUnder;
  final ReorderSettings settings;

  ReorderDashboard({
    required this.cards,
    required this.estimatedBuyCost,
    required this.buyNowDaysUnder,
    required this.settings,
  });

  factory ReorderDashboard.fromJson(Map<String, dynamic> json) {
    final cardsJson = (json['cards'] as Map<String, dynamic>?) ?? {};
    return ReorderDashboard(
      cards: cardsJson.map((key, value) =>
          MapEntry(key, ReorderDashboardCard.fromJson(value as Map<String, dynamic>))),
      estimatedBuyCost: _toDouble(json['estimated_buy_cost']),
      buyNowDaysUnder: _toInt(json['buy_now_days_under'], 5),
      settings: ReorderSettings.fromJson(
          (json['settings'] as Map<String, dynamic>?) ?? const {}),
    );
  }
}

class ReorderItem {
  final int itemId;
  final String name;
  final int productId;
  final String productName;
  final bool isChild;
  final double stock;
  final double? daysOfStock;
  final double currentLevel;
  final double? suggestedLevel;
  final double soldPerDay;
  final double last7DaysPerDay;
  final double? trendPct;
  final List<double> weeks;
  final bool thinData;
  final bool atReorder;
  final double? piecesPerCarton;
  final int buyCartons;
  final double costPrice;

  ReorderItem({
    required this.itemId,
    required this.name,
    required this.productId,
    required this.productName,
    required this.isChild,
    required this.stock,
    required this.daysOfStock,
    required this.currentLevel,
    required this.suggestedLevel,
    required this.soldPerDay,
    required this.last7DaysPerDay,
    required this.trendPct,
    required this.weeks,
    required this.thinData,
    required this.atReorder,
    required this.piecesPerCarton,
    required this.buyCartons,
    required this.costPrice,
  });

  factory ReorderItem.fromJson(Map<String, dynamic> json) => ReorderItem(
        itemId: _toInt(json['item_id']),
        name: json['name']?.toString() ?? '',
        productId: _toInt(json['product_id']),
        productName: json['product_name']?.toString() ?? '',
        isChild: json['is_child'] == true,
        stock: _toDouble(json['stock']),
        daysOfStock: _toDoubleOrNull(json['days_of_stock']),
        currentLevel: _toDouble(json['current_level']),
        suggestedLevel: _toDoubleOrNull(json['suggested_level']),
        soldPerDay: _toDouble(json['sold_per_day']),
        last7DaysPerDay: _toDouble(json['last_7_days_per_day']),
        trendPct: _toDoubleOrNull(json['trend_pct']),
        weeks: ((json['weeks'] as List<dynamic>?) ?? const [])
            .map((w) => _toDouble(w))
            .toList(),
        thinData: json['thin_data'] == true,
        atReorder: json['at_reorder'] == true,
        piecesPerCarton: _toDoubleOrNull(json['pieces_per_carton']),
        buyCartons: _toInt(json['buy_cartons']),
        costPrice: _toDouble(json['cost_price']),
      );

  Map<String, dynamic> toJson() => {
        'item_id': itemId,
        'name': name,
        'product_id': productId,
        'product_name': productName,
        'is_child': isChild,
        'stock': stock,
        'days_of_stock': daysOfStock,
        'current_level': currentLevel,
        'suggested_level': suggestedLevel,
        'sold_per_day': soldPerDay,
        'last_7_days_per_day': last7DaysPerDay,
        'trend_pct': trendPct,
        'weeks': weeks,
        'thin_data': thinData,
        'at_reorder': atReorder,
        'pieces_per_carton': piecesPerCarton,
        'buy_cartons': buyCartons,
        'cost_price': costPrice,
      };
}

class ReorderListResponse {
  final List<ReorderItem> items;
  final int total;
  final int limit;
  final int offset;
  final ReorderSettings settings;
  final Map<String, dynamic> summary;

  ReorderListResponse({
    required this.items,
    required this.total,
    required this.limit,
    required this.offset,
    required this.settings,
    required this.summary,
  });

  factory ReorderListResponse.fromJson(Map<String, dynamic> json) => ReorderListResponse(
        items: ((json['items'] as List<dynamic>?) ?? const [])
            .map((i) => ReorderItem.fromJson(i as Map<String, dynamic>))
            .toList(),
        total: _toInt(json['total']),
        limit: _toInt(json['limit'], 100),
        offset: _toInt(json['offset']),
        settings: ReorderSettings.fromJson(
            (json['settings'] as Map<String, dynamic>?) ?? const {}),
        summary: (json['summary'] as Map<String, dynamic>?) ?? const {},
      );

  Map<String, dynamic> toJson() => {
        'items': items.map((i) => i.toJson()).toList(),
        'total': total,
        'limit': limit,
        'offset': offset,
        'settings': settings.toJson(),
        'summary': summary,
      };
}

class BuyingListLine {
  final int itemId;
  final String name;
  final double? piecesPerCarton;
  final int cartons;
  final double? pieces;
  final double costPerCarton;
  final double cost;
  final double stock;
  final double? daysOfStock;

  BuyingListLine({
    required this.itemId,
    required this.name,
    required this.piecesPerCarton,
    required this.cartons,
    required this.pieces,
    required this.costPerCarton,
    required this.cost,
    required this.stock,
    required this.daysOfStock,
  });

  factory BuyingListLine.fromJson(Map<String, dynamic> json) => BuyingListLine(
        itemId: _toInt(json['item_id']),
        name: json['name']?.toString() ?? '',
        piecesPerCarton: _toDoubleOrNull(json['pieces_per_carton']),
        cartons: _toInt(json['cartons']),
        pieces: _toDoubleOrNull(json['pieces']),
        costPerCarton: _toDouble(json['cost_per_carton']),
        cost: _toDouble(json['cost']),
        stock: _toDouble(json['stock']),
        daysOfStock: _toDoubleOrNull(json['days_of_stock']),
      );

  Map<String, dynamic> toJson() => {
        'item_id': itemId,
        'name': name,
        'pieces_per_carton': piecesPerCarton,
        'cartons': cartons,
        'pieces': pieces,
        'cost_per_carton': costPerCarton,
        'cost': cost,
        'stock': stock,
        'days_of_stock': daysOfStock,
      };
}

class BuyingListResponse {
  final List<BuyingListLine> lines;
  final Map<String, dynamic> totals;
  final List<Map<String, dynamic>> receivingItems;

  BuyingListResponse({required this.lines, required this.totals, required this.receivingItems});

  factory BuyingListResponse.fromJson(Map<String, dynamic> json) => BuyingListResponse(
        lines: ((json['lines'] as List<dynamic>?) ?? const [])
            .map((l) => BuyingListLine.fromJson(l as Map<String, dynamic>))
            .toList(),
        totals: (json['totals'] as Map<String, dynamic>?) ?? const {},
        receivingItems: ((json['receiving_items'] as List<dynamic>?) ?? const [])
            .map((e) => e as Map<String, dynamic>)
            .toList(),
      );

  Map<String, dynamic> toJson() => {
        'lines': lines.map((l) => l.toJson()).toList(),
        'totals': totals,
        'receiving_items': receivingItems,
      };
}

class ReorderHistoryEntry {
  final String createdAt;
  final int itemId;
  final String name;
  final double oldLevel;
  final double newLevel;
  final double? avgDaily;
  final String source;

  ReorderHistoryEntry({
    required this.createdAt,
    required this.itemId,
    required this.name,
    required this.oldLevel,
    required this.newLevel,
    required this.avgDaily,
    required this.source,
  });

  factory ReorderHistoryEntry.fromJson(Map<String, dynamic> json) => ReorderHistoryEntry(
        createdAt: json['created_at']?.toString() ?? '',
        itemId: _toInt(json['item_id']),
        name: json['name']?.toString() ?? '',
        oldLevel: _toDouble(json['old_level']),
        newLevel: _toDouble(json['new_level']),
        avgDaily: _toDoubleOrNull(json['avg_daily']),
        source: json['source']?.toString() ?? '',
      );

  Map<String, dynamic> toJson() => {
        'created_at': createdAt,
        'item_id': itemId,
        'name': name,
        'old_level': oldLevel,
        'new_level': newLevel,
        'avg_daily': avgDaily,
        'source': source,
      };
}
