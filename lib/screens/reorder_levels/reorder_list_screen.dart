import 'dart:async';
import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:intl/intl.dart';
import '../../models/reorder_level.dart';
import '../../models/permission_model.dart';
import '../../providers/theme_provider.dart';
import '../../providers/connectivity_provider.dart';
import '../../providers/offline_provider.dart';
import '../../providers/permission_provider.dart';
import '../../services/api_service.dart';
import '../../utils/constants.dart';
import '../../widgets/skeleton_loader.dart';
import 'buying_list_screen.dart';

/// Stock Planner list (mirrors web /reorder_levels table). Groups a product's
/// whole family (parent then children) together, same order the API returns.
/// See STOCK_PLANNER_API.md section 2 for the colour/badge rules below.
class ReorderListScreen extends StatefulWidget {
  final String? initialFilter;
  final String title;

  const ReorderListScreen({super.key, this.initialFilter, this.title = 'Stock Planner'});

  @override
  State<ReorderListScreen> createState() => _ReorderListScreenState();
}

class _ReorderListScreenState extends State<ReorderListScreen> {
  final ApiService _apiService = ApiService();
  final _currencyFormat = NumberFormat('#,##0', 'en_US');
  final _searchController = TextEditingController();

  String? _filter;
  String _sort = 'days';
  String _search = '';
  bool _showSearch = false;

  List<ReorderItem> _items = [];
  int _total = 0;
  int _offset = 0;
  static const int _limit = 100;
  int _lead = 3;
  int _safety = 2;

  bool _isLoading = true;
  bool _isLoadingMore = false;
  String? _errorMessage;
  final Set<int> _applying = {};

  @override
  void initState() {
    super.initState();
    _filter = widget.initialFilter;
    _load();
  }

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  String get _cacheKey => 'reorder_list_${_filter ?? 'all'}_${_sort}_${_search}_$_offset';

  Future<void> _load({bool reset = true}) async {
    if (reset) {
      setState(() {
        _isLoading = true;
        _errorMessage = null;
        _offset = 0;
      });
    }

    final connectivityProvider = context.read<ConnectivityProvider>();
    final offlineProvider = context.read<OfflineProvider>();

    if (!connectivityProvider.isOnline) {
      final hadCache = await _loadFromCache(offlineProvider);
      if (!hadCache && mounted) {
        setState(() {
          _isLoading = false;
          _errorMessage = 'No internet connection. Connect to load the list.';
        });
      }
      return;
    }

    final response = await _apiService.getReorderList(
      filter: _filter,
      search: _search.isEmpty ? null : _search,
      sort: _sort,
      limit: _limit,
      offset: 0,
    );

    if (response.isSuccess && response.data != null) {
      final data = response.data!;
      unawaited(offlineProvider.cacheSnapshot(_cacheKey, jsonEncode(data.toJson())));
      if (mounted) {
        setState(() {
          _items = data.items;
          _total = data.total;
          _offset = data.items.length;
          _lead = data.settings.leadDays;
          _safety = data.settings.safetyDays;
          _isLoading = false;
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

  Future<bool> _loadFromCache(OfflineProvider offlineProvider) async {
    final cachedJson = await offlineProvider.getSnapshot(_cacheKey);
    if (cachedJson == null) return false;
    try {
      final data = ReorderListResponse.fromJson(jsonDecode(cachedJson) as Map<String, dynamic>);
      if (mounted) {
        setState(() {
          _items = data.items;
          _total = data.total;
          _offset = data.items.length;
          _lead = data.settings.leadDays;
          _safety = data.settings.safetyDays;
          _isLoading = false;
        });
      }
      return true;
    } catch (_) {
      return false;
    }
  }

  Future<void> _loadMore() async {
    if (_isLoadingMore || _offset >= _total) return;
    setState(() => _isLoadingMore = true);

    final response = await _apiService.getReorderList(
      filter: _filter,
      search: _search.isEmpty ? null : _search,
      sort: _sort,
      limit: _limit,
      offset: _offset,
    );

    if (mounted) {
      setState(() {
        _isLoadingMore = false;
        if (response.isSuccess && response.data != null) {
          _items = [..._items, ...response.data!.items];
          _offset += response.data!.items.length;
        } else if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text(response.message ?? 'Failed to load more')),
          );
        }
      });
    }
  }

  Future<void> _applyOne(ReorderItem item) async {
    setState(() => _applying.add(item.itemId));
    final response = await _apiService.postReorderApply(ids: [item.itemId]);
    if (mounted) {
      setState(() => _applying.remove(item.itemId));
      if (response.isSuccess) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(response.message ?? 'Level updated')),
        );
        _load();
      } else {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(response.message ?? 'Failed to apply')),
        );
      }
    }
  }

  Future<void> _applyAll() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Apply all suggested levels?'),
        content: const Text(
            'This writes every item\'s suggested level as its new reorder level. This cannot be undone automatically.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
          ElevatedButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Apply all')),
        ],
      ),
    );
    if (confirmed != true) return;

    final response = await _apiService.postReorderApply(all: true);
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(response.message ?? (response.isSuccess ? 'Applied' : 'Failed'))),
      );
      if (response.isSuccess) _load();
    }
  }

  String? _badge(ReorderItem item) {
    if (item.buyCartons > 0) {
      final cover = _lead + _safety;
      if (item.daysOfStock != null && item.daysOfStock! < cover) return 'Buy now';
      return 'Buy soon';
    }
    if (item.atReorder) return 'Reorder now';
    return null;
  }

  Color _badgeColor(String badge) {
    switch (badge) {
      case 'Buy now':
        return AppColors.error;
      case 'Buy soon':
        return AppColors.warning;
      default:
        return AppColors.info;
    }
  }

  @override
  Widget build(BuildContext context) {
    final isDark = context.watch<ThemeProvider>().isDarkMode;
    final canEdit =
        context.watch<PermissionProvider>().hasPermission(PermissionIds.reorderLevelsEdit);

    return Scaffold(
      backgroundColor: isDark ? AppColors.darkBackground : AppColors.lightBackground,
      appBar: AppBar(
        title: _showSearch
            ? TextField(
                controller: _searchController,
                autofocus: true,
                style: const TextStyle(color: Colors.white),
                decoration: const InputDecoration(
                  hintText: 'Search items...',
                  hintStyle: TextStyle(color: Colors.white70),
                  border: InputBorder.none,
                ),
                onSubmitted: (v) {
                  setState(() => _search = v.trim());
                  _load();
                },
              )
            : Text(widget.title),
        backgroundColor: AppColors.primary,
        foregroundColor: Colors.white,
        actions: [
          IconButton(
            icon: Icon(_showSearch ? Icons.close : Icons.search),
            onPressed: () {
              setState(() {
                if (_showSearch) {
                  _searchController.clear();
                  _search = '';
                  _load();
                }
                _showSearch = !_showSearch;
              });
            },
          ),
          PopupMenuButton<String>(
            icon: const Icon(Icons.sort),
            onSelected: (value) {
              setState(() => _sort = value);
              _load();
            },
            itemBuilder: (_) => const [
              PopupMenuItem(value: 'days', child: Text('Sort: Least stock first')),
              PopupMenuItem(value: 'buy', child: Text('Sort: Most to buy')),
              PopupMenuItem(value: 'sold', child: Text('Sort: Best selling')),
              PopupMenuItem(value: 'change', child: Text('Sort: Biggest level change')),
              PopupMenuItem(value: 'name', child: Text('Sort: Name')),
            ],
          ),
          IconButton(
            icon: const Icon(Icons.shopping_cart_outlined),
            tooltip: 'Buying list',
            onPressed: () => Navigator.push(
              context,
              MaterialPageRoute(builder: (_) => const BuyingListScreen()),
            ),
          ),
          if (canEdit)
            PopupMenuButton<String>(
              onSelected: (v) {
                if (v == 'apply_all') _applyAll();
              },
              itemBuilder: (_) => const [
                PopupMenuItem(value: 'apply_all', child: Text('Apply all suggested levels')),
              ],
            ),
        ],
      ),
      body: _isLoading
          ? _buildSkeleton(isDark)
          : _errorMessage != null && _items.isEmpty
              ? _buildError(isDark)
              : RefreshIndicator(onRefresh: _load, child: _buildList(isDark, canEdit)),
    );
  }

  Widget _buildSkeleton(bool isDark) {
    return ListView.builder(
      padding: const EdgeInsets.all(12),
      itemCount: 8,
      itemBuilder: (_, __) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 6),
        child: SkeletonLoader(width: double.infinity, height: 64, borderRadius: 12, isDark: isDark),
      ),
    );
  }

  Widget _buildError(bool isDark) {
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(Icons.wifi_off, size: 64, color: isDark ? AppColors.darkTextLight : Colors.grey),
          const SizedBox(height: 16),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 32),
            child: Text(_errorMessage ?? 'Failed to load', textAlign: TextAlign.center),
          ),
          const SizedBox(height: 16),
          ElevatedButton.icon(
            onPressed: _load,
            icon: const Icon(Icons.refresh),
            label: const Text('Retry'),
          ),
        ],
      ),
    );
  }

  Widget _buildList(bool isDark, bool canEdit) {
    if (_items.isEmpty) {
      return ListView(
        children: [
          SizedBox(
            height: 400,
            child: Center(
              child: Text('No items match this filter',
                  style: TextStyle(color: isDark ? AppColors.darkTextLight : Colors.grey[600])),
            ),
          ),
        ],
      );
    }

    return NotificationListener<ScrollNotification>(
      onNotification: (n) {
        if (n.metrics.pixels >= n.metrics.maxScrollExtent - 200) _loadMore();
        return false;
      },
      child: ListView.builder(
        padding: const EdgeInsets.symmetric(vertical: 8),
        itemCount: _items.length + 1,
        itemBuilder: (context, index) {
          if (index == _items.length) {
            if (_offset >= _total) return const SizedBox(height: 24);
            return Padding(
              padding: const EdgeInsets.all(16),
              child: Center(
                child: _isLoadingMore
                    ? const CircularProgressIndicator()
                    : Text('$_offset of $_total'),
              ),
            );
          }
          final item = _items[index];
          return _buildRow(item, isDark, canEdit);
        },
      ),
    );
  }

  Widget _buildRow(ReorderItem item, bool isDark, bool canEdit) {
    final badge = _badge(item);
    final trend = item.trendPct;
    final needsUpdate = item.suggestedLevel != null && item.suggestedLevel != item.currentLevel;
    final applying = _applying.contains(item.itemId);

    return Container(
      margin: EdgeInsets.fromLTRB(item.isChild ? 32 : 12, 4, 12, 4),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: isDark ? AppColors.darkCard : AppColors.lightCard,
        borderRadius: BorderRadius.circular(12),
        border: item.isChild
            ? Border(left: BorderSide(color: isDark ? AppColors.darkDivider : AppColors.lightDivider, width: 3))
            : null,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  item.name,
                  style: TextStyle(
                    fontWeight: item.isChild ? FontWeight.normal : FontWeight.w600,
                    color: isDark ? AppColors.darkText : AppColors.text,
                  ),
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              if (trend != null) ...[
                Icon(
                  trend >= 15
                      ? Icons.arrow_upward
                      : trend <= -15
                          ? Icons.arrow_downward
                          : Icons.remove,
                  size: 16,
                  color: trend >= 15
                      ? AppColors.success
                      : trend <= -15
                          ? AppColors.error
                          : Colors.grey,
                ),
                const SizedBox(width: 4),
              ],
            ],
          ),
          const SizedBox(height: 6),
          Wrap(
            spacing: 8,
            runSpacing: 4,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              if (badge != null)
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                  decoration: BoxDecoration(
                    color: _badgeColor(badge).withValues(alpha: 0.15),
                    borderRadius: BorderRadius.circular(6),
                  ),
                  child: Text(badge,
                      style: TextStyle(
                          fontSize: 11, fontWeight: FontWeight.w600, color: _badgeColor(badge))),
                ),
              if (item.thinData)
                Icon(Icons.info_outline, size: 14, color: isDark ? AppColors.darkTextLight : Colors.grey),
              Text(
                item.daysOfStock == null
                    ? 'Stock: ${item.stock.toStringAsFixed(1)}'
                    : 'Stock: ${item.stock.toStringAsFixed(1)} · ${item.daysOfStock!.toStringAsFixed(1)}d left',
                style: TextStyle(fontSize: 12, color: isDark ? AppColors.darkTextLight : Colors.grey[600]),
              ),
              if (!item.isChild && item.buyCartons > 0)
                Text(
                  'Buy ${item.buyCartons} ctn'
                  '${item.piecesPerCarton != null ? ' = ${(item.buyCartons * item.piecesPerCarton!).toStringAsFixed(0)} pcs' : ''}',
                  style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: AppColors.primary),
                )
              else if (item.isChild)
                Text('via parent', style: TextStyle(fontSize: 12, color: isDark ? AppColors.darkTextLight : Colors.grey[500])),
            ],
          ),
          const SizedBox(height: 6),
          Row(
            children: [
              Expanded(child: _MiniBarChart(weeks: item.weeks, isDark: isDark)),
              const SizedBox(width: 8),
              Text(
                'Level ${item.currentLevel.toStringAsFixed(0)}'
                '${needsUpdate ? ' → ${item.suggestedLevel!.toStringAsFixed(0)}' : ''}',
                style: TextStyle(fontSize: 11, color: isDark ? AppColors.darkTextLight : Colors.grey[600]),
              ),
              if (needsUpdate && canEdit) ...[
                const SizedBox(width: 6),
                applying
                    ? const SizedBox(
                        width: 16,
                        height: 16,
                        child: CircularProgressIndicator(strokeWidth: 2))
                    : IconButton(
                        visualDensity: VisualDensity.compact,
                        icon: const Icon(Icons.check_circle_outline, size: 20, color: AppColors.success),
                        tooltip: 'Apply suggested level',
                        onPressed: () => _applyOne(item),
                      ),
              ],
            ],
          ),
        ],
      ),
    );
  }
}

/// 8-week sales bar chart, oldest to newest (API gives newest first).
class _MiniBarChart extends StatelessWidget {
  final List<double> weeks;
  final bool isDark;

  const _MiniBarChart({required this.weeks, required this.isDark});

  @override
  Widget build(BuildContext context) {
    if (weeks.isEmpty) return const SizedBox(height: 20);
    final ordered = weeks.reversed.toList();
    final maxVal = ordered.fold<double>(0, (m, v) => v > m ? v : m);

    return SizedBox(
      height: 20,
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.end,
        children: ordered
            .map((v) => Expanded(
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 1),
                    child: Container(
                      height: maxVal > 0 ? (v / maxVal) * 18 + 2 : 2,
                      decoration: BoxDecoration(
                        color: (isDark ? AppColors.primaryLight : AppColors.primary).withValues(alpha: 0.6),
                        borderRadius: BorderRadius.circular(2),
                      ),
                    ),
                  ),
                ))
            .toList(),
      ),
    );
  }
}
