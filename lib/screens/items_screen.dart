import 'dart:io';
import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';
import '../models/api_response.dart';
import '../models/item.dart';
import '../models/permission_model.dart';
import '../models/stock_location.dart';
import '../providers/connectivity_provider.dart';
import '../providers/location_provider.dart';
import '../providers/offline_provider.dart';
import '../providers/permission_provider.dart';
import '../providers/theme_provider.dart';
import '../services/api_service.dart';
import '../utils/constants.dart';
import '../widgets/app_bottom_navigation.dart';
import '../widgets/permission_wrapper.dart';
import 'item_categories_screen.dart';

class ItemsScreen extends StatefulWidget {
  const ItemsScreen({super.key});

  @override
  State<ItemsScreen> createState() => _ItemsScreenState();
}

class _ItemsScreenState extends State<ItemsScreen> {
  final ApiService _apiService = ApiService();
  final TextEditingController _searchController = TextEditingController();

  List<Item> _items = [];
  bool _isLoading = false;
  String? _errorMessage;

  @override
  void initState() {
    super.initState();
    // Initialize location after build is complete
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _initializeLocation();
    });
    _loadItems();
    // Auto-search while typing
    _searchController.addListener(() {
      _loadItems();
    });
  }

  Future<void> _initializeLocation() async {
    if (!mounted) return;
    final locationProvider = context.read<LocationProvider>();
    // Initialize if not already done
    if (locationProvider.allowedLocations.isEmpty) {
      await locationProvider.initialize();
    }
  }

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  Future<void> _loadItems() async {
    setState(() {
      _isLoading = true;
      _errorMessage = null;
    });

    // Get selected location for filtering (especially for days calculation)
    final locationProvider = context.read<LocationProvider>();
    final selectedLocationId = locationProvider.selectedLocation?.locationId;
    final search =
        _searchController.text.isEmpty ? null : _searchController.text;

    final connectivityProvider = context.read<ConnectivityProvider>();
    final offlineProvider = context.read<OfflineProvider>();

    if (!connectivityProvider.isOnline && offlineProvider.isInitialized) {
      final offlineItems = await offlineProvider.getOfflineItems(
        locationId: selectedLocationId,
        search: search,
        limit: 100,
      );
      setState(() {
        _isLoading = false;
        _items = offlineItems.map((data) => Item.fromJson(data)).toList();
        _errorMessage = null;
      });
      return;
    }

    final response = await _apiService.getItems(
      search: search,
      limit: 100,
      locationId: selectedLocationId,
    );

    if (response.isSuccess) {
      setState(() {
        _isLoading = false;
        _items = response.data ?? [];
      });
    } else {
      // API failed -- try the offline cache before surfacing an error.
      final offlineItems = await offlineProvider.getOfflineItems(
        locationId: selectedLocationId,
        search: search,
        limit: 100,
      );
      setState(() {
        _isLoading = false;
        if (offlineItems.isNotEmpty) {
          _items = offlineItems.map((data) => Item.fromJson(data)).toList();
        } else {
          _errorMessage = response.message;
        }
      });
    }
  }

  void _showItemForm({Item? item, Item? parentItem}) {
    // Get current location for location-specific pricing
    final locationProvider = context.read<LocationProvider>();
    final currentLocationId = locationProvider.selectedLocation?.locationId;

    showDialog(
      context: context,
      builder: (context) => ItemFormDialog(
        item: item,
        parentItem: parentItem,
        currentLocationId: currentLocationId,
        onSaved: () {
          Navigator.pop(context);
          _loadItems();
        },
      ),
    );
  }

  Future<void> _deleteItem(Item item) async {
    final confirm = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Delete Item'),
        content: Text('Are you sure you want to delete "${item.name}"?'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(context, true),
            style: TextButton.styleFrom(foregroundColor: AppColors.error),
            child: const Text('Delete'),
          ),
        ],
      ),
    );

    if (confirm == true && mounted) {
      final response = await _apiService.deleteItem(item.itemId);
      if (mounted) {
        if (response.isSuccess) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('Item deleted successfully')),
          );
          _loadItems();
        } else {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text('Error: ${response.message}')),
          );
        }
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final themeProvider = context.watch<ThemeProvider>();
    final locationProvider = context.watch<LocationProvider>();
    final isDark = themeProvider.isDarkMode;

    return Scaffold(
      appBar: AppBar(
        title: const Text('Items'),
        backgroundColor: isDark ? AppColors.darkSurface : AppColors.primary,
        foregroundColor: Colors.white,
        actions: [
          // Categories menu (mopos only, needs items_categories permission)
          if (ApiService.currentClient?.features.hasItemCategories ?? false)
            Consumer<PermissionProvider>(
              builder: (context, permissionProvider, _) {
                if (!permissionProvider.hasPermission(PermissionIds.itemsCategories)) {
                  return const SizedBox.shrink();
                }
                return PopupMenuButton<String>(
                  icon: const Icon(Icons.more_vert, color: Colors.white),
                  onSelected: (value) {
                    if (value == 'categories') {
                      Navigator.push(
                        context,
                        MaterialPageRoute(
                          builder: (_) => const ItemCategoriesScreen(),
                        ),
                      );
                    }
                  },
                  itemBuilder: (_) => [
                    const PopupMenuItem(
                      value: 'categories',
                      child: Row(children: [
                        Icon(Icons.category, size: 20),
                        SizedBox(width: 8),
                        Text('Categories'),
                      ]),
                    ),
                  ],
                );
              },
            ),
          // Location selector - show if user has locations
          if (locationProvider.allowedLocations.isNotEmpty && locationProvider.selectedLocation != null)
            Center(
              child: Container(
                margin: const EdgeInsets.only(right: 16),
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                decoration: BoxDecoration(
                  color: Colors.white.withOpacity(0.2),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: PopupMenuButton<StockLocation>(
                  offset: const Offset(0, 40),
                  color: Colors.white,
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Icon(Icons.location_on, size: 18, color: Colors.white),
                      const SizedBox(width: 6),
                      Text(
                        locationProvider.selectedLocation!.locationName,
                        style: const TextStyle(fontSize: 14, color: Colors.white, fontWeight: FontWeight.w500),
                      ),
                      const SizedBox(width: 4),
                      const Icon(Icons.arrow_drop_down, size: 20, color: Colors.white),
                    ],
                  ),
                  onSelected: (location) async {
                    await locationProvider.selectLocation(location);
                    _loadItems(); // Reload items for new location
                  },
                  itemBuilder: (context) => locationProvider.allowedLocations
                      .map((location) => PopupMenuItem<StockLocation>(
                            value: location,
                            child: Row(
                              children: [
                                Icon(
                                  location.locationId == locationProvider.selectedLocation?.locationId
                                      ? Icons.check_circle
                                      : Icons.radio_button_unchecked,
                                  size: 20,
                                  color: location.locationId == locationProvider.selectedLocation?.locationId
                                      ? AppColors.primary
                                      : Colors.grey,
                                ),
                                const SizedBox(width: 12),
                                Flexible(
                                  child: Text(
                                    location.locationName,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      color: location.locationId == locationProvider.selectedLocation?.locationId
                                          ? AppColors.primary
                                          : Colors.black87,
                                      fontWeight: location.locationId == locationProvider.selectedLocation?.locationId
                                          ? FontWeight.bold
                                          : FontWeight.normal,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ))
                      .toList(),
                ),
              ),
            ),
        ],
      ),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.all(16.0),
            child: TextField(
              controller: _searchController,
              decoration: InputDecoration(
                hintText: 'Search items...',
                prefixIcon: const Icon(Icons.search),
                suffixIcon: _searchController.text.isNotEmpty
                    ? IconButton(
                        icon: const Icon(Icons.clear),
                        onPressed: () {
                          _searchController.clear();
                        },
                      )
                    : null,
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(8),
                ),
              ),
            ),
          ),
          Expanded(
            child: _isLoading
                ? _buildSkeletonList(isDark)
                : _errorMessage != null
                    ? Center(
                        child: Column(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            Text(_errorMessage!,
                                style: TextStyle(color: isDark ? AppColors.darkText : AppColors.error)),
                            const SizedBox(height: 16),
                            ElevatedButton(
                              onPressed: _loadItems,
                              child: const Text('Retry'),
                            ),
                          ],
                        ),
                      )
                    : _items.isEmpty
                        ? Center(child: Text('No items found', style: TextStyle(color: isDark ? AppColors.darkText : AppColors.text)))
                        : RefreshIndicator(
                            onRefresh: _loadItems,
                            child: ListView.builder(
                              itemCount: _items.length,
                              itemBuilder: (context, index) {
                                final item = _items[index];
                                return _buildItemCard(item, isDark);
                              },
                            ),
                          ),
          ),
        ],
      ),
      floatingActionButton: PermissionFAB(
        permissionId: PermissionIds.itemsAdd,
        onPressed: () => _showItemForm(),
        backgroundColor: AppColors.primary,
        child: const Icon(Icons.add, color: Colors.white),
      ),
      bottomNavigationBar: const AppBottomNavigation(currentIndex: -1),
    );
  }

  // Skeleton loading placeholder list
  Widget _buildSkeletonList(bool isDark) {
    return ListView.builder(
      itemCount: 8, // Show 8 skeleton cards
      itemBuilder: (context, index) => _buildSkeletonCard(isDark),
    );
  }

  // Skeleton loading placeholder card
  Widget _buildSkeletonCard(bool isDark) {
    final baseColor = isDark ? Colors.grey[800]! : Colors.grey[300]!;
    final highlightColor = isDark ? Colors.grey[700]! : Colors.grey[100]!;

    return Card(
      margin: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
      child: Padding(
        padding: const EdgeInsets.all(16.0),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // Title skeleton
            _SkeletonBox(
              width: 200,
              height: 20,
              baseColor: baseColor,
              highlightColor: highlightColor,
            ),
            const SizedBox(height: 12),
            // Category skeleton
            _SkeletonBox(
              width: 150,
              height: 14,
              baseColor: baseColor,
              highlightColor: highlightColor,
            ),
            const SizedBox(height: 8),
            // Price skeleton
            _SkeletonBox(
              width: 120,
              height: 14,
              baseColor: baseColor,
              highlightColor: highlightColor,
            ),
            const SizedBox(height: 8),
            // Discount skeleton
            _SkeletonBox(
              width: 160,
              height: 14,
              baseColor: baseColor,
              highlightColor: highlightColor,
            ),
            const SizedBox(height: 8),
            // Stock skeleton
            _SkeletonBox(
              width: 180,
              height: 14,
              baseColor: baseColor,
              highlightColor: highlightColor,
            ),
          ],
        ),
      ),
    );
  }

  /// Parent/Child relation badge, mirroring the web items list column:
  /// blue "Parent" -> its retail (PC) children, green "Child" of its
  /// wholesale (CTN) parents.
  Widget _buildParentChildBadge(Item item, bool isDark) {
    final isParent = item.isParent;
    final color = isParent ? Colors.blue : Colors.green;
    final label = isParent ? 'Parent' : 'Child';
    final refs = isParent ? item.children : item.parents;
    final names = refs.map((r) => '${r.name} #${r.itemId}').join(', ');
    final relation = isParent ? '→ $names' : 'of $names';

    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
          decoration: BoxDecoration(
            color: color.withOpacity(0.2),
            borderRadius: BorderRadius.circular(4),
          ),
          child: Text(label,
              style: TextStyle(
                fontSize: 11,
                fontWeight: FontWeight.bold,
                color: color,
              )),
        ),
        const SizedBox(width: 6),
        Expanded(
          child: Text(relation,
              style: TextStyle(
                fontSize: 12,
                color: isDark ? AppColors.darkTextLight : AppColors.textLight,
              )),
        ),
      ],
    );
  }

  /// Small tinted pill used for category / stock / variation facts.
  Widget _infoChip(String label, Color color, {IconData? icon}) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2.5),
      decoration: BoxDecoration(
        color: color.withOpacity(0.13),
        borderRadius: BorderRadius.circular(5),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (icon != null) ...[
            Icon(icon, size: 12, color: color),
            const SizedBox(width: 3),
          ],
          Text(label,
              style: TextStyle(
                  fontSize: 11, fontWeight: FontWeight.w700, color: color)),
        ],
      ),
    );
  }

  Widget _buildItemCard(Item item, bool isDark) {
    final locationProvider = context.watch<LocationProvider>();
    final selectedLocation = locationProvider.selectedLocation;
    // Check if client has extended item info feature (Leruma only)
    final isLeruma = ApiService.currentClient?.id == 'leruma';

    // Get quantity for selected location (the location itself is shown in
    // the app bar selector, so it isn't repeated on every card)
    double displayQuantity = 0;
    if (selectedLocation != null && item.quantityByLocation != null) {
      displayQuantity =
          item.quantityByLocation![selectedLocation.locationId] ?? 0;
    }
    final outOfStock = displayQuantity <= 0;

    return Card(
      margin: const EdgeInsets.symmetric(horizontal: 16, vertical: 5),
      child: ListTile(
        contentPadding: const EdgeInsets.fromLTRB(14, 6, 4, 8),
        title: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (item.isVerified) ...[
                    const Padding(
                      padding: EdgeInsets.only(top: 2, right: 4),
                      child: Icon(Icons.verified,
                          size: 15, color: AppColors.success),
                    ),
                  ],
                  Expanded(
                    child: Text(
                      item.name,
                      style: TextStyle(
                        fontSize: 14.5,
                        fontWeight: FontWeight.w700,
                        color: isDark ? AppColors.darkText : AppColors.text,
                      ),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 8),
            // Price is what a seller scans for — the card's right-hand anchor
            Column(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                Text(
                  NumberFormat('#,###').format(item.unitPrice),
                  style: TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.w800,
                    color: isDark ? AppColors.primaryLight : AppColors.primary,
                  ),
                ),
                Text(
                  'TSh',
                  style: TextStyle(
                    fontSize: 10,
                    fontWeight: FontWeight.w600,
                    color:
                        isDark ? AppColors.darkTextLight : AppColors.textLight,
                  ),
                ),
              ],
            ),
          ],
        ),
        subtitle: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const SizedBox(height: 7),
            Wrap(
              spacing: 6,
              runSpacing: 4,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                _infoChip(
                  outOfStock
                      ? 'Out of stock'
                      : 'Stock ${NumberFormat('#,###.##').format(displayQuantity)}',
                  outOfStock ? AppColors.error : AppColors.success,
                  icon: outOfStock
                      ? Icons.remove_shopping_cart_outlined
                      : Icons.inventory_2_outlined,
                ),
                if (item.category.isNotEmpty)
                  _infoChip(item.category, Colors.blueGrey),
                if (isLeruma)
                  _infoChip(
                    item.variation,
                    item.variation == 'CTN'
                        ? Colors.blue
                        : item.variation == 'BUNDLE'
                            ? Colors.orange
                            : Colors.green,
                  ),
              ],
            ),
            // Leruma-only: days since last sale + mainstore quantity
            if (isLeruma) ...[
              const SizedBox(height: 5),
              Row(
                children: [
                  Expanded(
                    child: Text('Days: ${item.days ?? '-'}',
                        style: TextStyle(
                          fontSize: 12,
                          color: (item.days != null && item.days! > 30)
                              ? AppColors.error
                              : (isDark
                                  ? AppColors.darkTextLight
                                  : AppColors.textLight),
                          fontWeight: (item.days != null && item.days! > 30)
                              ? FontWeight.bold
                              : FontWeight.normal,
                        )),
                  ),
                  Text(
                      'Mainstore: ${item.mainstore != null ? NumberFormat('#,###.##').format(item.mainstore) : '-'}',
                      style: TextStyle(
                          fontSize: 12,
                          color: isDark
                              ? AppColors.darkTextLight
                              : AppColors.textLight)),
                ],
              ),
            ],
            if (item.isParent || item.isChild) ...[
              const SizedBox(height: 6),
              _buildParentChildBadge(item, isDark),
            ],
          ],
        ),
        trailing: Consumer<PermissionProvider>(
          builder: (context, permissionProvider, child) {
            final hasEdit = permissionProvider.hasPermission(PermissionIds.itemsEdit);
            final hasDelete = permissionProvider.hasPermission(PermissionIds.itemsDelete);
            final hasAddChild = permissionProvider.hasPermission(PermissionIds.itemsAddChild);

            if (!hasEdit && !hasDelete && !hasAddChild) return const SizedBox.shrink();

            return PopupMenuButton(
              itemBuilder: (context) => [
                if (hasEdit)
                  const PopupMenuItem(
                    value: 'edit',
                    child: Row(
                      children: [
                        Icon(Icons.edit, size: 20),
                        SizedBox(width: 8),
                        Text('Edit'),
                      ],
                    ),
                  ),
                if (hasAddChild)
                  const PopupMenuItem(
                    value: 'add_child',
                    child: Row(
                      children: [
                        Icon(Icons.add_circle_outline, size: 20, color: AppColors.primary),
                        SizedBox(width: 8),
                        Text('Add Has Child'),
                      ],
                    ),
                  ),
                if (hasDelete)
                  const PopupMenuItem(
                    value: 'delete',
                    child: Row(
                      children: [
                        Icon(Icons.delete, size: 20, color: AppColors.error),
                        SizedBox(width: 8),
                        Text('Delete', style: TextStyle(color: AppColors.error)),
                      ],
                    ),
                  ),
              ],
              onSelected: (value) {
                if (value == 'edit') {
                  _showItemForm(item: item);
                } else if (value == 'add_child') {
                  _showItemForm(parentItem: item);
                } else if (value == 'delete') {
                  _deleteItem(item);
                }
              },
            );
          },
        ),
      ),
    );
  }
}

class ItemFormDialog extends StatefulWidget {
  final Item? item;
  final VoidCallback onSaved;
  final int? currentLocationId; // Current location for location-specific pricing

  // "Add has child" on an EXISTING item (web's per-row + icon): the form
  // opens pre-filled as a new item that becomes parentItem's child. Only
  // meaningful when item is null -- editing never links a parent this way.
  final Item? parentItem;

  const ItemFormDialog({
    super.key,
    this.item,
    required this.onSaved,
    this.currentLocationId,
    this.parentItem,
  });

  @override
  State<ItemFormDialog> createState() => _ItemFormDialogState();
}

class _ItemFormDialogState extends State<ItemFormDialog> with SingleTickerProviderStateMixin {
  final _formKey = GlobalKey<FormState>();
  final ApiService _apiService = ApiService();

  late TabController _tabController;
  late TextEditingController _nameController;
  late TextEditingController _categoryController;
  late TextEditingController _descriptionController;
  late TextEditingController _itemNumberController;
  late TextEditingController _costPriceController;
  late TextEditingController _unitPriceController;
  late TextEditingController _reorderLevelController;
  late TextEditingController _receivingQuantityController;
  late TextEditingController _qtyPerPackController;
  late TextEditingController _packNameController;
  late TextEditingController _hsnCodeController;
  late TextEditingController _arrangeController;
  late TextEditingController _discountLimitController;
  late TextEditingController _wholesalePriceController;

  bool _isSubmitting = false;
  bool _allowAltDescription = false;
  bool _isSerialized = false;
  bool _showOnLanding = false;
  int _stockType = 0;

  // Item category dropdown state (mopos only)
  List<Map<String, dynamic>> _itemCategories = [];
  String? _selectedCategoryName;

  // Child item picker state
  String? _childId;          // item_id of selected child (retail PC)
  String _childName = '';    // display name
  List<Item> _childItems = [];

  // New children registered together with this item ("+ Add another level"),
  // only offered when creating a brand-new item outside parent mode. Each
  // row is the next level down from the one above it.
  final List<_NewChildRowControllers> _newChildRows = [];

  // When a cost edit ripples to children down the chain, api/Items::update
  // 422s and lists exactly what's needed -- held here only transiently
  // while _saveItem prompts for and resubmits with their new prices.

  // Image picker state (landing clients only)
  final ImagePicker _imagePicker = ImagePicker();
  File? _mainImage;
  List<File> _galleryImages = [];
  List<File> _portfolioImages = [];
  int _itemType = 0;
  int? _taxCategoryId;
  int? _supplierId;
  String _dormant = 'ACTIVE';

  List<StockLocation> _stockLocations = [];
  Map<int, TextEditingController> _quantityControllers = {};

  @override
  void initState() {
    super.initState();
    _tabController = TabController(length: 2, vsync: this);

    _nameController = TextEditingController(text: widget.item?.name);
    _categoryController = TextEditingController(text: widget.item?.category);
    _descriptionController = TextEditingController(text: widget.item?.description);
    _itemNumberController = TextEditingController(text: widget.item?.itemNumber);
    _costPriceController = TextEditingController(
      text: widget.item?.costPrice.toString() ?? '0',
    );
    _unitPriceController = TextEditingController(
      text: widget.item?.unitPrice.toString() ?? '0',
    );
    _reorderLevelController = TextEditingController(
      text: widget.item?.reorderLevel.toString() ?? '0',
    );
    _receivingQuantityController = TextEditingController(
      text: widget.item?.receivingQuantity.toString() ?? '1',
    );
    _qtyPerPackController = TextEditingController(
      text: widget.item?.qtyPerPack.toString() ?? '1',
    );
    _packNameController = TextEditingController(
      text: widget.item?.packName ?? 'Each',
    );
    _hsnCodeController = TextEditingController(
      text: widget.item?.hsnCode ?? '',
    );
    _arrangeController = TextEditingController(
      text: widget.item?.arrange.toString() ?? '0',
    );
    _discountLimitController = TextEditingController(
      text: widget.item?.discountLimit.toString() ?? '0',
    );
    _wholesalePriceController = TextEditingController(
      text: widget.item?.wholesalePrice.toString() ?? '0',
    );

    // Initialize state variables
    _allowAltDescription = widget.item?.allowAltDescription ?? false;
    _isSerialized = widget.item?.isSerialized ?? false;
    _showOnLanding = widget.item?.showOnLanding ?? false;
    _stockType = widget.item?.stockType ?? 0;
    _childId = widget.item?.child;
    _itemType = widget.item?.itemType ?? 0;
    _taxCategoryId = widget.item?.taxCategoryId;
    _supplierId = widget.item?.supplierId;
    _dormant = widget.item?.dormant ?? 'ACTIVE';
    _selectedCategoryName = widget.item?.category.isNotEmpty == true ? widget.item?.category : null;

    // "Add has child": start as a copy of the parent (mirrors web
    // Items::view()'s parent_id prefill), minus barcode/cost/price -- the
    // child must be named differently and the cost is computed from the
    // parent's, never copied.
    final p = widget.parentItem;
    if (p != null) {
      _nameController.text = '${p.name} PC';
      _categoryController.text = p.category;
      _selectedCategoryName = p.category.isNotEmpty ? p.category : null;
      _descriptionController.text = p.description;
      _costPriceController.text = '0';
      _unitPriceController.text = '0';
      _receivingQuantityController.text = '';
      _qtyPerPackController.text = p.qtyPerPack.toString();
      _packNameController.text = p.packName;
      _hsnCodeController.text = p.hsnCode;
      _arrangeController.text = p.arrange.toString();
      _discountLimitController.text = p.discountLimit.toString();
      _allowAltDescription = p.allowAltDescription;
      _isSerialized = p.isSerialized;
      _stockType = p.stockType;
      _itemType = p.itemType;
      _taxCategoryId = p.taxCategoryId;
      _supplierId = p.supplierId;
      // Cost shown live as parent cost / receiving quantity -- rebuild on
      // every keystroke rather than only on submit.
      _receivingQuantityController.addListener(() => setState(() {}));
    }

    _loadStockLocations();
  }

  @override
  void dispose() {
    _tabController.dispose();
    _nameController.dispose();
    _categoryController.dispose();
    _descriptionController.dispose();
    _itemNumberController.dispose();
    _costPriceController.dispose();
    _unitPriceController.dispose();
    _reorderLevelController.dispose();
    _receivingQuantityController.dispose();
    _qtyPerPackController.dispose();
    _packNameController.dispose();
    _hsnCodeController.dispose();
    _arrangeController.dispose();
    _discountLimitController.dispose();
    _wholesalePriceController.dispose();
    for (var controller in _quantityControllers.values) {
      controller.dispose();
    }
    for (var row in _newChildRows) {
      row.dispose();
    }
    super.dispose();
  }

  Future<void> _loadStockLocations() async {
    final hasItemCategories =
        ApiService.currentClient?.features.hasItemCategories ?? false;

    final futures = [
      _apiService.getAllowedStockLocations(moduleId: 'items'),
      _apiService.getItems(limit: 500),
      if (hasItemCategories) _apiService.getItemCategories(),
    ];

    final results = await Future.wait(futures);

    if (!mounted) return;

    final locResponse  = results[0] as ApiResponse<List<StockLocation>>;
    final itemResponse = results[1] as ApiResponse<List<Item>>;

    setState(() {
      if (locResponse.isSuccess) {
        _stockLocations = locResponse.data ?? [];
        for (var location in _stockLocations) {
          double quantity = 0;
          if (widget.item?.quantityByLocation != null) {
            quantity = widget.item!.quantityByLocation![location.locationId] ?? 0;
          }
          _quantityControllers[location.locationId] = TextEditingController(
            text: quantity.toString(),
          );
        }
      }

      if (itemResponse.isSuccess) {
        _childItems = itemResponse.data ?? [];
        // Resolve display name for pre-existing child
        if (_childId != null) {
          final match = _childItems.where(
              (i) => i.itemId.toString() == _childId).firstOrNull;
          if (match != null) _childName = match.name;
        }
      }

      if (hasItemCategories && results.length > 2) {
        final catResponse =
            results[2] as ApiResponse<List<Map<String, dynamic>>>;
        if (catResponse.isSuccess) {
          _itemCategories = catResponse.data ?? [];
          // Validate that the pre-existing category still exists in the list
          if (_selectedCategoryName != null &&
              !_itemCategories.any((c) => c['name'] == _selectedCategoryName)) {
            _selectedCategoryName = null;
          }
        }
      }
    });
  }

  // Image picker methods (used only for landing-page clients)
  Future<void> _pickMainImage() async {
    final XFile? image = await _imagePicker.pickImage(
      source: ImageSource.gallery,
      maxWidth: 1280,
      maxHeight: 1280,
      imageQuality: 85,
    );
    if (image != null) setState(() => _mainImage = File(image.path));
  }

  Future<void> _pickGalleryImages() async {
    final List<XFile> images = await _imagePicker.pickMultiImage(
      maxWidth: 1280,
      maxHeight: 1280,
      imageQuality: 85,
    );
    if (images.isNotEmpty) {
      setState(() => _galleryImages.addAll(images.map((img) => File(img.path))));
    }
  }

  Future<void> _pickPortfolioImages() async {
    final List<XFile> images = await _imagePicker.pickMultiImage(
      maxWidth: 1280,
      maxHeight: 1280,
      imageQuality: 85,
    );
    if (images.isNotEmpty) {
      setState(() => _portfolioImages.addAll(images.map((img) => File(img.path))));
    }
  }

  void _openChildPicker() {
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => _ChildItemSearchSheet(
        items: _childItems,
        selectedId: _childId,
        onSelected: (item) {
          setState(() {
            _childId   = item.itemId.toString();
            _childName = item.name;
          });
        },
        onClear: () => setState(() { _childId = null; _childName = ''; }),
      ),
    );
  }

  void _removeMainImage()              => setState(() => _mainImage = null);
  void _removeGalleryImage(int index)  => setState(() => _galleryImages.removeAt(index));
  void _removePortfolioImage(int index)=> setState(() => _portfolioImages.removeAt(index));

  /// "+ Add another level": the new row's default name is the row above it
  /// (or the item itself for the first row) plus " PC", mirroring web's
  /// btn_add_child_level -- a nudge, not a requirement, since the name must
  /// still differ from every level above it.
  void _addChildRow() {
    final aboveName = _newChildRows.isEmpty
        ? _nameController.text.trim()
        : _newChildRows.last.nameController.text.trim();
    setState(() {
      _newChildRows.add(_NewChildRowControllers(
        name: aboveName.isNotEmpty ? '$aboveName PC' : '',
      ));
    });
  }

  void _removeChildRow(int index) {
    setState(() => _newChildRows.removeAt(index).dispose());
  }

  /// The running cost for row [index]: the item's own cost for row 0,
  /// otherwise the previous row's computed cost -- each level is cost
  /// above it divided by its own receiving quantity, same as the server.
  double _childRowCost(int index) {
    double cost = double.tryParse(_costPriceController.text) ?? 0;
    for (var i = 0; i <= index; i++) {
      final rq = double.tryParse(_newChildRows[i].rqController.text) ?? 0;
      cost = rq > 1 ? cost / rq : 0;
    }
    return double.parse(cost.toStringAsFixed(2));
  }

  /// Validate profit margin to ensure no loss
  /// Returns error message if validation fails, null if valid
  String? _validateProfitMargin() {
    final costPrice = double.tryParse(_costPriceController.text) ?? 0;
    final unitPrice = double.tryParse(_unitPriceController.text) ?? 0;
    final discountLimit = double.tryParse(_discountLimitController.text) ?? 0;

    // Skip validation if prices are not set
    if (unitPrice <= 0) return null;

    // Selling price must be >= cost price
    if (costPrice > 0 && unitPrice < costPrice) {
      return 'Selling price (${NumberFormat('#,###').format(unitPrice)}) cannot be less than cost price (${NumberFormat('#,###').format(costPrice)})';
    }

    // Discount limit cannot exceed profit margin (sell - cost)
    if (costPrice > 0 && discountLimit > 0) {
      final maxDiscount = unitPrice - costPrice;
      if (discountLimit > maxDiscount) {
        return 'Discount limit (${NumberFormat('#,###').format(discountLimit)}) exceeds profit margin (${NumberFormat('#,###').format(maxDiscount)}). Maximum discount allowed is ${NumberFormat('#,###').format(maxDiscount)} TSh.';
      }
    }

    return null;
  }

  /// Mirrors the server's validate_new_children / parent_item_id checks
  /// (api/Items.php create()) so a typo is caught before the round trip,
  /// not after. The server re-validates independently either way.
  String? _validateChildAddition() {
    final names = <String>[_nameController.text.trim().toLowerCase()];

    if (widget.parentItem != null) {
      final p = widget.parentItem!;
      if (names.first == p.name.trim().toLowerCase()) {
        return 'Change the name: the child cannot have the same name as the parent. Add PC (or another word) to it.';
      }
      final rq = double.tryParse(_receivingQuantityController.text);
      if (rq == null || rq <= 1) {
        return 'Enter the receiving quantity first (it must be greater than 1): the cost is the parent cost divided by it.';
      }
      final cost = double.parse((p.costPrice / rq).toStringAsFixed(2));
      final price = double.tryParse(_unitPriceController.text) ?? 0;
      if (price <= cost) {
        return 'Enter the selling price, above its cost of ${NumberFormat('#,###').format(cost)} TSh.';
      }
    }

    for (var i = 0; i < _newChildRows.length; i++) {
      final row = _newChildRows[i];
      final label = 'Child ${i + 1}';
      final name = row.nameController.text.trim();
      if (name.isEmpty) return '$label: enter its name.';
      if (names.contains(name.toLowerCase())) {
        return '$label: the name must differ from the items above it (add PC or another word): $name';
      }
      names.add(name.toLowerCase());

      final rq = double.tryParse(row.rqController.text);
      if (rq == null || rq <= 1) {
        return '$label ($name): enter its receiving quantity (above 1): its cost is the cost above it divided by it.';
      }
      final cost = _childRowCost(i);
      final price = double.tryParse(row.priceController.text);
      if (price == null || price <= cost) {
        return '$label ($name): enter its selling price, above its cost of ${NumberFormat('#,###').format(cost)} TSh.';
      }
    }

    return null;
  }

  Future<void> _saveItem() async {
    if (!_formKey.currentState!.validate()) return;

    // Validate profit margin before saving
    final profitError = _validateProfitMargin();
    final childError = _validateChildAddition();
    final formError = profitError ?? childError;
    if (formError != null) {
      showDialog(
        context: context,
        builder: (context) => AlertDialog(
          title: const Row(
            children: [
              Icon(Icons.warning_amber_rounded, color: Colors.orange, size: 28),
              SizedBox(width: 8),
              Text('Validation Error'),
            ],
          ),
          content: Text(formError),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('OK'),
            ),
          ],
        ),
      );
      return;
    }

    setState(() => _isSubmitting = true);

    // Build quantity by location map
    Map<int, double> quantityByLocation = {};
    for (var entry in _quantityControllers.entries) {
      quantityByLocation[entry.key] = double.tryParse(entry.value.text) ?? 0;
    }

    // Build location-specific pricing if editing from a specific location
    // This ensures the price the user sees and edits is saved to the correct location
    Map<int, ItemLocationPriceFormData>? locationPrices;

    // When editing from a specific location, only update location-specific prices
    // Keep default prices unchanged (use original values from item)
    double defaultCostPrice = double.tryParse(_costPriceController.text) ?? 0;
    double defaultUnitPrice = double.tryParse(_unitPriceController.text) ?? 0;
    int defaultDiscountLimit = int.tryParse(_discountLimitController.text) ?? 0;

    // Only divert the edited price into locationPrices for clients that
    // actually price per location. Without this gate the branch ran for
    // every client: the price the user typed went into location_prices --
    // which no backend code reads anywhere in application/ -- while
    // unit_price was sent as the item's ORIGINAL value. The edit was
    // silently discarded, and the approval queue made it visible as a
    // request where "nothing changed".
    final hasLocationPricing =
        ApiService.currentClient?.features.hasLocationBasedPricing ?? false;

    if (hasLocationPricing &&
        widget.currentLocationId != null &&
        widget.item != null) {
      final unitPrice = double.tryParse(_unitPriceController.text);
      final costPrice = double.tryParse(_costPriceController.text);
      final discountLimit = int.tryParse(_discountLimitController.text);

      locationPrices = {
        widget.currentLocationId!: ItemLocationPriceFormData(
          costPrice: costPrice,
          unitPrice: unitPrice,
          discountLimit: discountLimit,
        ),
      };

      // Use original default prices (not the edited location-specific values)
      defaultCostPrice = widget.item!.defaultCostPrice ?? widget.item!.costPrice;
      defaultUnitPrice = widget.item!.defaultUnitPrice ?? widget.item!.unitPrice;
      defaultDiscountLimit = widget.item!.defaultDiscountLimit ?? widget.item!.discountLimit;
    }

    final hasItemCategories =
        ApiService.currentClient?.features.hasItemCategories ?? false;

    // A factory, not a single value: the cascading-cost retry below needs a
    // second ItemFormData carrying child_unit_prices, with everything else
    // identical to the first attempt.
    ItemFormData buildFormData({Map<int, double>? childUnitPrices}) {
      return ItemFormData(
        name: _nameController.text.trim(),
        category: hasItemCategories
            ? (_selectedCategoryName ?? '')
            : _categoryController.text.trim(),
        description: _descriptionController.text.trim(),
        itemNumber: _itemNumberController.text.trim().isEmpty
            ? null
            : _itemNumberController.text.trim(),
        costPrice: defaultCostPrice,
        unitPrice: defaultUnitPrice,
        wholesalePrice: double.tryParse(_wholesalePriceController.text) ?? 0,
        reorderLevel: double.tryParse(_reorderLevelController.text) ?? 0,
        receivingQuantity: double.tryParse(_receivingQuantityController.text) ?? 1,
        allowAltDescription: _allowAltDescription,
        isSerialized: _isSerialized,
        showOnLanding: _showOnLanding,
        stockType: _stockType,
        itemType: _itemType,
        taxCategoryId: _taxCategoryId,
        supplierId: _supplierId,
        qtyPerPack: double.tryParse(_qtyPerPackController.text) ?? 1,
        packName: _packNameController.text.trim(),
        arrange: int.tryParse(_arrangeController.text) ?? 0,
        discountLimit: defaultDiscountLimit,
        child: _childId,
        dormant: _dormant,
        quantityByLocation: quantityByLocation,
        locationPrices: locationPrices,
        linkParentId: widget.parentItem?.itemId,
        children: _newChildRows.isEmpty
            ? null
            : _newChildRows
                .asMap()
                .entries
                .map((e) => NewChildSpec(
                      name: e.value.nameController.text.trim(),
                      receivingQuantity:
                          double.tryParse(e.value.rqController.text) ?? 0,
                      unitPrice:
                          double.tryParse(e.value.priceController.text) ?? 0,
                    ))
                .toList(),
        childUnitPrices: childUnitPrices,
      );
    }

    // Use multipart image upload only for clients with landing page
    final hasLanding = ApiService.currentClient?.features.hasLandingPage ?? false;
    final hasImages = hasLanding &&
        (_mainImage != null || _galleryImages.isNotEmpty || _portfolioImages.isNotEmpty);

    Future<ApiResponse<Item>> submit(ItemFormData data) {
      return hasImages
          ? (widget.item == null
              ? _apiService.createItemWithImages(
                  data,
                  mainImagePath: _mainImage?.path,
                  galleryImagePaths: _galleryImages.map((f) => f.path).toList(),
                  portfolioImagePaths: _portfolioImages.map((f) => f.path).toList(),
                )
              : _apiService.updateItemWithImages(
                  widget.item!.itemId,
                  data,
                  mainImagePath: _mainImage?.path,
                  galleryImagePaths: _galleryImages.map((f) => f.path).toList(),
                  portfolioImagePaths: _portfolioImages.map((f) => f.path).toList(),
                ))
          : (widget.item == null
              ? _apiService.createItem(data)
              : _apiService.updateItem(widget.item!.itemId, data));
    }

    var response = await submit(buildFormData());

    // A cost change ripples to every child down the chain: the server 422s
    // and lists exactly who's affected and their new cost, rather than
    // silently moving their cost without a selling price above it.
    if (!response.isSuccess &&
        !response.isPending &&
        response.statusCode == 422 &&
        response.errors?['children'] is List) {
      if (!mounted) return;
      final affected = (response.errors!['children'] as List)
          .whereType<Map>()
          .map((m) => Map<String, dynamic>.from(m))
          .toList();
      final prices = await showDialog<Map<int, double>>(
        context: context,
        barrierDismissible: false,
        builder: (_) => _ChildCostCascadeDialog(children: affected),
      );
      if (prices == null) {
        setState(() => _isSubmitting = false);
        return;
      }
      response = await submit(buildFormData(childUnitPrices: prices));
    }

    setState(() => _isSubmitting = false);

    if (mounted) {
      // Staged for approval: the server took the change but has NOT applied
      // it, so this must not read as "saved". The form still closes — the
      // work is submitted and leaving it open invites a duplicate request.
      if (response.isPending) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            backgroundColor: Colors.orange.shade800,
            duration: const Duration(seconds: 5),
            content: Text(widget.item == null
                ? 'Sent for approval — the item is not created yet'
                : 'Sent for approval — the changes are not applied yet'),
          ),
        );
        widget.onSaved();
      } else if (response.isSuccess) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(widget.item == null
                ? 'Item created successfully'
                : 'Item updated successfully'),
          ),
        );
        widget.onSaved();
      } else {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Error: ${response.message}')),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final permissionProvider = context.watch<PermissionProvider>();
    final canSeeCostPrice = permissionProvider.hasPermission(PermissionIds.itemsCostPrice);
    final canSeeQuantity = permissionProvider.hasPermission(PermissionIds.itemsQuantity);
    final hasLanding = ApiService.currentClient?.features.hasLandingPage ?? false;

    // Rebuild tab controller if tab count changes (shouldn't happen at runtime, but safe)
    if (_tabController.length != (hasLanding ? 3 : 2)) {
      _tabController.dispose();
      _tabController = TabController(length: hasLanding ? 3 : 2, vsync: this);
    }

    return Dialog(
      child: Container(
        width: MediaQuery.of(context).size.width * 0.9,
        height: MediaQuery.of(context).size.height * 0.8,
        child: Column(
          children: [
            // Title
            Padding(
              padding: const EdgeInsets.all(16.0),
              child: Text(
                widget.item == null ? 'Add Item' : 'Edit Item',
                style: const TextStyle(fontSize: 20, fontWeight: FontWeight.bold),
              ),
            ),
            if (widget.parentItem != null)
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
                child: Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: AppColors.primary.withOpacity(0.08),
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(color: AppColors.primary.withOpacity(0.25)),
                  ),
                  child: Text(
                    'Adding a child of ${widget.parentItem!.name} '
                    '(cost ${NumberFormat('#,###').format(widget.parentItem!.costPrice)} TSh). '
                    'Everything is copied from it. Type the receiving quantity first '
                    '(how many of this item make one ${widget.parentItem!.name}, more '
                    'than 1): the cost is the parent cost divided by it. Then enter '
                    'the selling price.',
                    style: const TextStyle(fontSize: 12.5),
                  ),
                ),
              ),
            // Tab Bar
            TabBar(
              controller: _tabController,
              labelColor: AppColors.primary,
              tabs: [
                const Tab(text: 'Basic Info'),
                const Tab(text: 'Details'),
                if (hasLanding) const Tab(text: 'Images'),
              ],
            ),
            // Tab Views
            Expanded(
              child: Form(
                key: _formKey,
                child: TabBarView(
                  controller: _tabController,
                  children: [
                    _buildBasicInfoTab(canSeeCostPrice, hasLanding),
                    _buildAdditionalDetailsTab(canSeeQuantity),
                    if (hasLanding) _buildImagesTab(),
                  ],
                ),
              ),
            ),
            // Actions
            Padding(
              padding: const EdgeInsets.all(16.0),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  TextButton(
                    onPressed: _isSubmitting ? null : () => Navigator.pop(context),
                    child: const Text('Cancel'),
                  ),
                  const SizedBox(width: 8),
                  ElevatedButton(
                    onPressed: _isSubmitting ? null : _saveItem,
                    style: ElevatedButton.styleFrom(
                      backgroundColor: AppColors.primary,
                      foregroundColor: Colors.white,
                    ),
                    child: _isSubmitting
                        ? const SizedBox(
                            width: 20,
                            height: 20,
                            child: CircularProgressIndicator(
                              strokeWidth: 2,
                              valueColor: AlwaysStoppedAnimation<Color>(Colors.white),
                            ),
                          )
                        : const Text('Save'),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildBasicInfoTab(bool canSeeCostPrice, bool hasLanding) {
    return SingleChildScrollView(
      padding: const EdgeInsets.all(16.0),
      child: Column(
        children: [
          TextFormField(
            controller: _nameController,
            decoration: const InputDecoration(
              labelText: 'Item Name *',
              border: OutlineInputBorder(),
            ),
            validator: (value) {
              if (value == null || value.trim().isEmpty) {
                return 'Please enter item name';
              }
              return null;
            },
          ),
          const SizedBox(height: 16),
          TextFormField(
            controller: _itemNumberController,
            decoration: const InputDecoration(
              labelText: 'Item Number/Barcode',
              border: OutlineInputBorder(),
            ),
          ),
          const SizedBox(height: 16),
          Builder(builder: (context) {
            final hasItemCategories =
                ApiService.currentClient?.features.hasItemCategories ?? false;

            if (hasItemCategories) {
              return DropdownButtonFormField<String>(
                value: _selectedCategoryName,
                decoration: const InputDecoration(
                  labelText: 'Category',
                  border: OutlineInputBorder(),
                ),
                items: _itemCategories
                    .map((cat) => DropdownMenuItem<String>(
                          value: cat['name'] as String,
                          child: Text(cat['name'] as String),
                        ))
                    .toList(),
                onChanged: (value) =>
                    setState(() => _selectedCategoryName = value),
              );
            }

            return TextFormField(
              controller: _categoryController,
              decoration: const InputDecoration(
                labelText: 'Category',
                border: OutlineInputBorder(),
              ),
            );
          }),
          const SizedBox(height: 16),
          TextFormField(
            controller: _descriptionController,
            decoration: const InputDecoration(
              labelText: 'Description',
              border: OutlineInputBorder(),
            ),
            maxLines: 3,
          ),
          const SizedBox(height: 16),
          if (canSeeCostPrice)
            Column(
              children: [
                if (widget.parentItem != null)
                  Builder(builder: (context) {
                    final rq = double.tryParse(_receivingQuantityController.text);
                    final cost = (rq != null && rq > 1)
                        ? widget.parentItem!.costPrice / rq
                        : null;
                    return InputDecorator(
                      decoration: const InputDecoration(
                        labelText: 'Cost Price (computed)',
                        border: OutlineInputBorder(),
                        helperText: 'Parent cost ÷ receiving quantity',
                      ),
                      child: Text(
                        cost != null
                            ? '${NumberFormat('#,##0.##').format(cost)} TSh'
                            : 'Enter receiving quantity below first',
                        style: TextStyle(
                            color: cost != null ? null : Colors.grey),
                      ),
                    );
                  })
                else
                  TextFormField(
                    controller: _costPriceController,
                    decoration: const InputDecoration(
                      labelText: 'Cost Price',
                      border: OutlineInputBorder(),
                    ),
                    keyboardType: TextInputType.number,
                  ),
                const SizedBox(height: 16),
              ],
            ),
          TextFormField(
            controller: _unitPriceController,
            decoration: const InputDecoration(
              labelText: 'Unit Price *',
              border: OutlineInputBorder(),
            ),
            keyboardType: TextInputType.number,
            validator: (value) {
              if (value == null || value.isEmpty) {
                return 'Please enter unit price';
              }
              if (double.tryParse(value) == null) {
                return 'Please enter a valid number';
              }
              return null;
            },
          ),
          const SizedBox(height: 16),
          TextFormField(
            controller: _discountLimitController,
            decoration: const InputDecoration(
              labelText: 'Discount Limit',
              border: OutlineInputBorder(),
            ),
            keyboardType: TextInputType.number,
          ),
          const SizedBox(height: 16),
          // Wholesale Price
          TextFormField(
            controller: _wholesalePriceController,
            decoration: const InputDecoration(
              labelText: 'Wholesale Price',
              border: OutlineInputBorder(),
              helperText: 'Price for wholesale/bulk orders',
            ),
            keyboardType: TextInputType.number,
          ),
          if (hasLanding) ...[
            const SizedBox(height: 8),
            SwitchListTile(
              title: const Text('Show on Landing Page'),
              subtitle: const Text('Display this item on the public landing page'),
              value: _showOnLanding,
              onChanged: (value) => setState(() => _showOnLanding = value),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildAdditionalDetailsTab(bool canSeeQuantity) {
    return SingleChildScrollView(
      padding: const EdgeInsets.all(16.0),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Stock Type
          DropdownButtonFormField<int>(
            value: _stockType,
            decoration: const InputDecoration(
              labelText: 'Stock Type',
              border: OutlineInputBorder(),
            ),
            items: const [
              DropdownMenuItem(value: 0, child: Text('Stock Item')),
              DropdownMenuItem(value: 1, child: Text('Non-Stock')),
            ],
            onChanged: (value) => setState(() => _stockType = value ?? 0),
          ),
          const SizedBox(height: 16),
          // Item Type
          DropdownButtonFormField<int>(
            value: _itemType,
            decoration: const InputDecoration(
              labelText: 'Item Type',
              border: OutlineInputBorder(),
            ),
            items: const [
              DropdownMenuItem(value: 0, child: Text('Standard')),
              DropdownMenuItem(value: 1, child: Text('Kit')),
            ],
            onChanged: (value) => setState(() => _itemType = value ?? 0),
          ),
          const SizedBox(height: 16),
          // Receiving Quantity
          TextFormField(
            controller: _receivingQuantityController,
            decoration: const InputDecoration(
              labelText: 'Receiving Quantity',
              border: OutlineInputBorder(),
            ),
            keyboardType: TextInputType.number,
          ),
          const SizedBox(height: 16),
          // Child Item (retail/PC linked to this wholesale/CTN item)
          GestureDetector(
            onTap: () => _openChildPicker(),
            child: InputDecorator(
              decoration: const InputDecoration(
                labelText: 'Child Item (Retail / PC)',
                border: OutlineInputBorder(),
                suffixIcon: Icon(Icons.search_rounded),
              ),
              child: Text(
                _childName.isNotEmpty ? _childName : 'None',
                style: TextStyle(
                  color: _childName.isNotEmpty ? null : Colors.grey,
                ),
              ),
            ),
          ),
          if (_childId != null) ...[
            const SizedBox(height: 4),
            Align(
              alignment: Alignment.centerRight,
              child: TextButton(
                onPressed: () => setState(() { _childId = null; _childName = ''; }),
                child: const Text('Clear child', style: TextStyle(color: Colors.red, fontSize: 12)),
              ),
            ),
          ],
          const SizedBox(height: 16),
          // "+ Add another level": register new child item(s) together with
          // this one. Only on a brand-new item, outside parent mode -- an
          // edit or a child-of-an-existing-item form never offers this.
          if (widget.item == null &&
              widget.parentItem == null &&
              context
                  .watch<PermissionProvider>()
                  .hasPermission(PermissionIds.itemsAddChild))
            _buildNewChildrenSection(),
          const SizedBox(height: 16),
          // Reorder Level
          TextFormField(
            controller: _reorderLevelController,
            decoration: const InputDecoration(
              labelText: 'Reorder Level',
              border: OutlineInputBorder(),
            ),
            keyboardType: TextInputType.number,
          ),
          const SizedBox(height: 16),
          // Qty Per Pack
          Row(
            children: [
              Expanded(
                child: TextFormField(
                  controller: _qtyPerPackController,
                  decoration: const InputDecoration(
                    labelText: 'Qty Per Pack',
                    border: OutlineInputBorder(),
                  ),
                  keyboardType: TextInputType.number,
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: TextFormField(
                  controller: _packNameController,
                  decoration: const InputDecoration(
                    labelText: 'Pack Name',
                    border: OutlineInputBorder(),
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 16),
          // HSN Code
          TextFormField(
            controller: _hsnCodeController,
            decoration: const InputDecoration(
              labelText: 'HSN Code',
              border: OutlineInputBorder(),
            ),
          ),
          const SizedBox(height: 16),
          // Arrange/Sort
          TextFormField(
            controller: _arrangeController,
            decoration: const InputDecoration(
              labelText: 'Sort Order',
              border: OutlineInputBorder(),
            ),
            keyboardType: TextInputType.number,
          ),
          const SizedBox(height: 16),
          // Switches
          SwitchListTile(
            title: const Text('Allow Alternate Description'),
            value: _allowAltDescription,
            onChanged: (value) => setState(() => _allowAltDescription = value),
          ),
          SwitchListTile(
            title: const Text('Item has Serial Number'),
            value: _isSerialized,
            onChanged: (value) => setState(() => _isSerialized = value),
          ),
          const SizedBox(height: 16),
          // Stock Quantities by Location
          if (canSeeQuantity && _stockLocations.isNotEmpty) ...[
            const Text(
              'Stock Quantities by Location',
              style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
            ),
            const SizedBox(height: 8),
            ..._stockLocations.map((location) {
              final controller = _quantityControllers[location.locationId];
              final permissionProvider = context.watch<PermissionProvider>();
              final locationPermission = 'items_${location.locationName.toUpperCase()}';
              final hasLocationPermission = permissionProvider.hasPermission(locationPermission);

              return Padding(
                padding: const EdgeInsets.only(bottom: 8.0),
                child: TextFormField(
                  controller: controller,
                  decoration: InputDecoration(
                    labelText: location.locationName,
                    border: const OutlineInputBorder(),
                  ),
                  keyboardType: TextInputType.number,
                  enabled: hasLocationPermission,
                ),
              );
            }).toList(),
          ],
        ],
      ),
    );
  }

  /// Stacked "+ Add another level" rows -- each one the next level down the
  /// chain from the one above it (or from this item, for the first row).
  Widget _buildNewChildrenSection() {
    final currency = NumberFormat('#,##0.##');
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: Colors.amber.withOpacity(0.08),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: Colors.amber.withOpacity(0.3)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text('This item has children',
              style: TextStyle(fontWeight: FontWeight.bold)),
          const SizedBox(height: 4),
          Text(
            'Register it together with one or more child items (e.g. a '
            'carton and its retail pack). Type the receiving quantity first: '
            'the cost is the level above divided by it.',
            style: TextStyle(fontSize: 12, color: Colors.grey[700]),
          ),
          for (var i = 0; i < _newChildRows.length; i++) ...[
            const Divider(height: 24),
            Row(
              children: [
                Text('Child ${i + 1}',
                    style: const TextStyle(fontWeight: FontWeight.w600)),
                const Spacer(),
                IconButton(
                  icon: const Icon(Icons.close, size: 18),
                  color: AppColors.error,
                  visualDensity: VisualDensity.compact,
                  onPressed: () => _removeChildRow(i),
                ),
              ],
            ),
            TextFormField(
              controller: _newChildRows[i].nameController,
              decoration: const InputDecoration(
                labelText: 'Name',
                border: OutlineInputBorder(),
                isDense: true,
              ),
            ),
            const SizedBox(height: 10),
            Row(
              children: [
                Expanded(
                  child: TextFormField(
                    controller: _newChildRows[i].rqController,
                    decoration: const InputDecoration(
                      labelText: 'Receiving qty',
                      border: OutlineInputBorder(),
                      isDense: true,
                    ),
                    keyboardType: TextInputType.number,
                    onChanged: (_) => setState(() {}),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: TextFormField(
                    controller: _newChildRows[i].priceController,
                    decoration: const InputDecoration(
                      labelText: 'Selling price',
                      border: OutlineInputBorder(),
                      isDense: true,
                    ),
                    keyboardType: TextInputType.number,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 4),
            Text('Cost: ${currency.format(_childRowCost(i))} TSh',
                style: TextStyle(fontSize: 11.5, color: Colors.grey[600])),
          ],
          const SizedBox(height: 10),
          OutlinedButton.icon(
            onPressed: _addChildRow,
            icon: const Icon(Icons.add, size: 18),
            label: const Text('Add another level (child of the child)'),
          ),
        ],
      ),
    );
  }

  Widget _buildImagesTab() {
    final existingMainImage = widget.item?.picFilename;
    final existingGalleryImages = widget.item?.galleryImages ?? [];
    final existingPortfolioImages = widget.item?.portfolioImages ?? [];

    return SingleChildScrollView(
      padding: const EdgeInsets.all(16.0),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Main Item Image
          const Text(
            'Main Item Image',
            style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
          ),
          const SizedBox(height: 8),
          _mainImage != null
              ? Stack(
                  children: [
                    ClipRRect(
                      borderRadius: BorderRadius.circular(8),
                      child: Image.file(
                        _mainImage!,
                        height: 150,
                        width: 150,
                        fit: BoxFit.cover,
                      ),
                    ),
                    Positioned(
                      top: 4,
                      right: 4,
                      child: GestureDetector(
                        onTap: _removeMainImage,
                        child: Container(
                          decoration: const BoxDecoration(
                            color: Colors.red,
                            shape: BoxShape.circle,
                          ),
                          padding: const EdgeInsets.all(4),
                          child: const Icon(Icons.close, color: Colors.white, size: 16),
                        ),
                      ),
                    ),
                  ],
                )
              : existingMainImage != null && existingMainImage.isNotEmpty
                  ? Stack(
                      children: [
                        ClipRRect(
                          borderRadius: BorderRadius.circular(8),
                          child: CachedNetworkImage(
                            imageUrl: '${ApiService.baseUrlSync}/uploads/item_pics/$existingMainImage.png',
                            height: 150,
                            width: 150,
                            fit: BoxFit.cover,
                            placeholder: (context, url) => Container(
                              height: 150,
                              width: 150,
                              color: Colors.grey[200],
                              child: const Center(child: CircularProgressIndicator()),
                            ),
                            errorWidget: (context, url, error) => Container(
                              height: 150,
                              width: 150,
                              color: Colors.grey[200],
                              child: const Icon(Icons.broken_image, size: 40),
                            ),
                          ),
                        ),
                        Positioned(
                          bottom: 4,
                          right: 4,
                          child: GestureDetector(
                            onTap: _pickMainImage,
                            child: Container(
                              decoration: const BoxDecoration(
                                color: Colors.blue,
                                shape: BoxShape.circle,
                              ),
                              padding: const EdgeInsets.all(4),
                              child: const Icon(Icons.edit, color: Colors.white, size: 16),
                            ),
                          ),
                        ),
                      ],
                    )
                  : OutlinedButton.icon(
                      onPressed: _pickMainImage,
                      icon: const Icon(Icons.add_photo_alternate),
                      label: const Text('Select Main Image'),
                    ),
          const SizedBox(height: 24),

          // Gallery Images
          const Text(
            'Gallery Images',
            style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
          ),
          const SizedBox(height: 4),
          const Text(
            'Additional images for product gallery',
            style: TextStyle(fontSize: 12, color: Colors.grey),
          ),
          const SizedBox(height: 8),
          if (existingGalleryImages.isNotEmpty || _galleryImages.isNotEmpty) ...[
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                // Existing gallery images from API
                ...existingGalleryImages.map((img) {
                  return Stack(
                    children: [
                      ClipRRect(
                        borderRadius: BorderRadius.circular(8),
                        child: CachedNetworkImage(
                          imageUrl: img.url,
                          height: 80,
                          width: 80,
                          fit: BoxFit.cover,
                          placeholder: (context, url) => Container(
                            height: 80,
                            width: 80,
                            color: Colors.grey[200],
                            child: const Center(child: CircularProgressIndicator(strokeWidth: 2)),
                          ),
                          errorWidget: (context, url, error) => Container(
                            height: 80,
                            width: 80,
                            color: Colors.grey[200],
                            child: const Icon(Icons.broken_image, size: 24),
                          ),
                        ),
                      ),
                      if (img.isPrimary)
                        Positioned(
                          bottom: 2,
                          left: 2,
                          child: Container(
                            padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 1),
                            decoration: BoxDecoration(
                              color: Colors.green,
                              borderRadius: BorderRadius.circular(4),
                            ),
                            child: const Text('Primary', style: TextStyle(color: Colors.white, fontSize: 8)),
                          ),
                        ),
                    ],
                  );
                }),
                // New gallery images (local files)
                ..._galleryImages.asMap().entries.map((entry) {
                  final index = entry.key;
                  final image = entry.value;
                  return Stack(
                    children: [
                      ClipRRect(
                        borderRadius: BorderRadius.circular(8),
                        child: Image.file(
                          image,
                          height: 80,
                          width: 80,
                          fit: BoxFit.cover,
                        ),
                      ),
                      Positioned(
                        top: 2,
                        right: 2,
                        child: GestureDetector(
                          onTap: () => _removeGalleryImage(index),
                          child: Container(
                            decoration: const BoxDecoration(
                              color: Colors.red,
                              shape: BoxShape.circle,
                            ),
                            padding: const EdgeInsets.all(2),
                            child: const Icon(Icons.close, color: Colors.white, size: 12),
                          ),
                        ),
                      ),
                      Positioned(
                        bottom: 2,
                        left: 2,
                        child: Container(
                          padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 1),
                          decoration: BoxDecoration(
                            color: Colors.blue,
                            borderRadius: BorderRadius.circular(4),
                          ),
                          child: const Text('New', style: TextStyle(color: Colors.white, fontSize: 8)),
                        ),
                      ),
                    ],
                  );
                }),
              ],
            ),
            const SizedBox(height: 8),
          ],
          OutlinedButton.icon(
            onPressed: _pickGalleryImages,
            icon: const Icon(Icons.add_photo_alternate),
            label: Text(existingGalleryImages.isEmpty && _galleryImages.isEmpty ? 'Select Gallery Images' : 'Add More'),
          ),
          const SizedBox(height: 24),

          // Portfolio/History Images
          const Text(
            'Portfolio Images',
            style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
          ),
          const SizedBox(height: 4),
          const Text(
            'Product history or manufacturing images',
            style: TextStyle(fontSize: 12, color: Colors.grey),
          ),
          const SizedBox(height: 8),
          if (existingPortfolioImages.isNotEmpty || _portfolioImages.isNotEmpty) ...[
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                // Existing portfolio images from API
                ...existingPortfolioImages.map((img) {
                  return Stack(
                    children: [
                      ClipRRect(
                        borderRadius: BorderRadius.circular(8),
                        child: CachedNetworkImage(
                          imageUrl: img.url,
                          height: 80,
                          width: 80,
                          fit: BoxFit.cover,
                          placeholder: (context, url) => Container(
                            height: 80,
                            width: 80,
                            color: Colors.grey[200],
                            child: const Center(child: CircularProgressIndicator(strokeWidth: 2)),
                          ),
                          errorWidget: (context, url, error) => Container(
                            height: 80,
                            width: 80,
                            color: Colors.grey[200],
                            child: const Icon(Icons.broken_image, size: 24),
                          ),
                        ),
                      ),
                    ],
                  );
                }),
                // New portfolio images (local files)
                ..._portfolioImages.asMap().entries.map((entry) {
                  final index = entry.key;
                  final image = entry.value;
                  return Stack(
                    children: [
                      ClipRRect(
                        borderRadius: BorderRadius.circular(8),
                        child: Image.file(
                          image,
                          height: 80,
                          width: 80,
                          fit: BoxFit.cover,
                        ),
                      ),
                      Positioned(
                        top: 2,
                        right: 2,
                        child: GestureDetector(
                          onTap: () => _removePortfolioImage(index),
                          child: Container(
                            decoration: const BoxDecoration(
                              color: Colors.red,
                              shape: BoxShape.circle,
                            ),
                            padding: const EdgeInsets.all(2),
                            child: const Icon(Icons.close, color: Colors.white, size: 12),
                          ),
                        ),
                      ),
                      Positioned(
                        bottom: 2,
                        left: 2,
                        child: Container(
                          padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 1),
                          decoration: BoxDecoration(
                            color: Colors.blue,
                            borderRadius: BorderRadius.circular(4),
                          ),
                          child: const Text('New', style: TextStyle(color: Colors.white, fontSize: 8)),
                        ),
                      ),
                    ],
                  );
                }),
              ],
            ),
            const SizedBox(height: 8),
          ],
          OutlinedButton.icon(
            onPressed: _pickPortfolioImages,
            icon: const Icon(Icons.add_photo_alternate),
            label: Text(existingPortfolioImages.isEmpty && _portfolioImages.isEmpty ? 'Select Portfolio Images' : 'Add More'),
          ),
        ],
      ),
    );
  }
}

// ─── "Add has child": new child rows + the cost-cascade prompt ─────────────

/// Controllers for one stacked "+ Add another level" row. A plain holder,
/// not a widget -- ItemFormDialog owns the list so rows survive rebuilds.
class _NewChildRowControllers {
  final TextEditingController nameController;
  final TextEditingController rqController;
  final TextEditingController priceController;

  _NewChildRowControllers({String name = ''})
      : nameController = TextEditingController(text: name),
        rqController = TextEditingController(),
        priceController = TextEditingController();

  void dispose() {
    nameController.dispose();
    rqController.dispose();
    priceController.dispose();
  }
}

/// Prompts for every child's new selling price when a parent's cost edit
/// ripples down the chain (api/Items::update()'s 422 on child_cost_changes).
/// Returns {child_item_id: new price} on confirm, null on cancel.
class _ChildCostCascadeDialog extends StatefulWidget {
  final List<Map<String, dynamic>> children;

  const _ChildCostCascadeDialog({required this.children});

  @override
  State<_ChildCostCascadeDialog> createState() =>
      _ChildCostCascadeDialogState();
}

class _ChildCostCascadeDialogState extends State<_ChildCostCascadeDialog> {
  final _formKey = GlobalKey<FormState>();
  late final Map<int, TextEditingController> _controllers;
  final _currency = NumberFormat('#,###');

  @override
  void initState() {
    super.initState();
    _controllers = {
      for (final c in widget.children)
        (c['child_item_id'] as num).toInt(): TextEditingController(
          text: (c['current_child_unit_price'] as num?)?.toString() ?? '',
        ),
    };
  }

  @override
  void dispose() {
    for (final c in _controllers.values) {
      c.dispose();
    }
    super.dispose();
  }

  void _confirm() {
    if (!_formKey.currentState!.validate()) return;
    final prices = _controllers.map(
      (id, controller) => MapEntry(id, double.parse(controller.text)),
    );
    Navigator.pop(context, prices);
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('Child prices need updating'),
      content: SingleChildScrollView(
        child: Form(
          key: _formKey,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                'This cost change ripples down to the item(s) below. Enter '
                'each one\'s new selling price (above its new cost), even if '
                'it stays the same.',
              ),
              const SizedBox(height: 16),
              ...widget.children.map((c) {
                final id = (c['child_item_id'] as num).toInt();
                final newCost = (c['new_child_cost'] as num).toDouble();
                return Padding(
                  padding: const EdgeInsets.only(bottom: 14),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(c['child_name']?.toString() ?? 'Item #$id',
                          style:
                              const TextStyle(fontWeight: FontWeight.w600)),
                      Text(
                        'Cost: ${_currency.format(c['current_child_cost'])} → ${_currency.format(newCost)} TSh',
                        style: TextStyle(
                            fontSize: 12.5, color: Colors.grey[600]),
                      ),
                      const SizedBox(height: 6),
                      TextFormField(
                        controller: _controllers[id],
                        decoration: const InputDecoration(
                          labelText: 'New selling price',
                          border: OutlineInputBorder(),
                          isDense: true,
                        ),
                        keyboardType: TextInputType.number,
                        validator: (value) {
                          final price = double.tryParse(value ?? '');
                          if (price == null) return 'Enter a price';
                          if (price <= newCost) {
                            return 'Must be above the new cost (${_currency.format(newCost)})';
                          }
                          return null;
                        },
                      ),
                    ],
                  ),
                );
              }),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
        ElevatedButton(
          onPressed: _confirm,
          child: const Text('Save'),
        ),
      ],
    );
  }
}

// ─── Child item searchable picker ───────────────────────────────────────────

class _ChildItemSearchSheet extends StatefulWidget {
  final List<Item> items;
  final String? selectedId;
  final ValueChanged<Item> onSelected;
  final VoidCallback onClear;

  const _ChildItemSearchSheet({
    required this.items,
    required this.selectedId,
    required this.onSelected,
    required this.onClear,
  });

  @override
  State<_ChildItemSearchSheet> createState() => _ChildItemSearchSheetState();
}

class _ChildItemSearchSheetState extends State<_ChildItemSearchSheet> {
  final _searchController = TextEditingController();
  List<Item> _filtered = [];

  @override
  void initState() {
    super.initState();
    _filtered = widget.items;
    _searchController.addListener(() {
      final q = _searchController.text.trim().toLowerCase();
      setState(() {
        _filtered = q.isEmpty
            ? widget.items
            : widget.items
                .where((i) => i.name.toLowerCase().contains(q))
                .toList();
      });
    });
  }

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return DraggableScrollableSheet(
      initialChildSize: 0.75,
      minChildSize: 0.4,
      maxChildSize: 0.92,
      expand: false,
      builder: (_, scrollController) => Container(
        decoration: const BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
        ),
        child: Column(
          children: [
            Container(
              margin: const EdgeInsets.only(top: 10, bottom: 8),
              width: 36, height: 4,
              decoration: BoxDecoration(
                color: Colors.grey[300],
                borderRadius: BorderRadius.circular(2),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 4, 16, 12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text('Select Child Item',
                      style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
                  const SizedBox(height: 10),
                  TextField(
                    controller: _searchController,
                    autofocus: true,
                    decoration: InputDecoration(
                      hintText: 'Search items…',
                      prefixIcon: const Icon(Icons.search_rounded),
                      suffixIcon: _searchController.text.isNotEmpty
                          ? IconButton(
                              icon: const Icon(Icons.clear_rounded),
                              onPressed: _searchController.clear,
                            )
                          : null,
                      filled: true,
                      fillColor: Colors.grey[100],
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(10),
                        borderSide: BorderSide.none,
                      ),
                      contentPadding: const EdgeInsets.symmetric(
                          horizontal: 14, vertical: 10),
                    ),
                  ),
                ],
              ),
            ),
            const Divider(height: 1),
            // "None" option to clear
            ListTile(
              leading: const Icon(Icons.block_rounded, color: Colors.grey),
              title: const Text('None', style: TextStyle(color: Colors.grey)),
              onTap: () {
                Navigator.pop(context);
                widget.onClear();
              },
            ),
            const Divider(height: 1),
            _filtered.isEmpty
                ? const Expanded(
                    child: Center(child: Text('No items found',
                        style: TextStyle(color: Colors.grey))))
                : Expanded(
                    child: ListView.separated(
                      controller: scrollController,
                      itemCount: _filtered.length,
                      separatorBuilder: (_, __) =>
                          const Divider(height: 1, color: Color(0xFFEEEEEE)),
                      itemBuilder: (_, i) {
                        final item = _filtered[i];
                        final isSelected =
                            item.itemId.toString() == widget.selectedId;
                        return ListTile(
                          title: Row(
                            children: [
                              if (item.isVerified) ...[
                                const Icon(Icons.verified,
                                    size: 14, color: AppColors.success),
                                const SizedBox(width: 4),
                              ],
                              Expanded(
                                child: Text(
                                  item.name,
                                  style: TextStyle(
                                    fontSize: 14,
                                    fontWeight: isSelected
                                        ? FontWeight.w600
                                        : FontWeight.normal,
                                    color: isSelected
                                        ? AppColors.brandPrimary
                                        : null,
                                  ),
                                ),
                              ),
                            ],
                          ),
                          subtitle: item.category.isNotEmpty
                              ? Text(item.category,
                                  style: const TextStyle(fontSize: 12))
                              : null,
                          trailing: isSelected
                              ? Icon(Icons.check_rounded,
                                  color: AppColors.brandPrimary)
                              : null,
                          onTap: () {
                            Navigator.pop(context);
                            widget.onSelected(item);
                          },
                        );
                      },
                    ),
                  ),
          ],
        ),
      ),
    );
  }
}

// Animated skeleton box widget for loading placeholders
class _SkeletonBox extends StatefulWidget {
  final double width;
  final double height;
  final Color baseColor;
  final Color highlightColor;

  const _SkeletonBox({
    required this.width,
    required this.height,
    required this.baseColor,
    required this.highlightColor,
  });

  @override
  State<_SkeletonBox> createState() => _SkeletonBoxState();
}

class _SkeletonBoxState extends State<_SkeletonBox>
    with SingleTickerProviderStateMixin {
  late AnimationController _controller;
  late Animation<double> _animation;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      duration: const Duration(milliseconds: 1500),
      vsync: this,
    )..repeat();
    _animation = Tween<double>(begin: -1.0, end: 2.0).animate(
      CurvedAnimation(parent: _controller, curve: Curves.easeInOutSine),
    );
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: _animation,
      builder: (context, child) {
        return Container(
          width: widget.width,
          height: widget.height,
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(4),
            gradient: LinearGradient(
              begin: Alignment(-1.0 + _animation.value, 0),
              end: Alignment(_animation.value, 0),
              colors: [
                widget.baseColor,
                widget.highlightColor,
                widget.baseColor,
              ],
              stops: const [0.0, 0.5, 1.0],
            ),
          ),
        );
      },
    );
  }
}
