import 'package:flutter/material.dart';
import '../../utils/constants.dart';

import 'package:provider/provider.dart';
import 'package:intl/intl.dart';
import '../../models/item.dart';
import '../../models/receiving.dart';
import '../../models/supplier.dart';
import '../../providers/location_provider.dart';
import '../../providers/receiving_provider.dart';
import '../../providers/theme_provider.dart';
import '../../providers/auth_provider.dart';
import '../../providers/connectivity_provider.dart';
import '../../providers/offline_provider.dart';
import '../../services/api_service.dart';
import '../../widgets/app_bottom_navigation.dart';

class NewReceivingScreen extends StatefulWidget {
  /// Optional list of items to preload into the cart (from Main Store)
  final List<ReceivingItem>? preloadedItems;

  const NewReceivingScreen({super.key, this.preloadedItems});

  @override
  State<NewReceivingScreen> createState() => _NewReceivingScreenState();
}

class _NewReceivingScreenState extends State<NewReceivingScreen> {
  final ApiService _apiService = ApiService();
  final TextEditingController _searchController = TextEditingController();
  final TextEditingController _referenceController = TextEditingController();
  final TextEditingController _commentController = TextEditingController();

  List<Item> _searchResults = [];
  bool _isSearching = false;
  bool _isProcessing = false;

  @override
  void initState() {
    super.initState();
    // Set stock location from LocationProvider after build
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      final locationProvider = context.read<LocationProvider>();
      // Refresh allowedLocations for 'receivings' -- this screen can be
      // reached without passing through the list screen first, which is
      // the only other place that initializes this module's locations.
      await locationProvider.initialize(moduleId: 'receivings');
      if (!mounted) return;
      final receivingProvider = context.read<ReceivingProvider>();
      if (locationProvider.selectedLocation != null) {
        receivingProvider
            .setStockLocation(locationProvider.selectedLocation!.locationId);
      }
      // For Leruma: Set Credit Card as default payment type
      if (_hasCreditCardOnlyFeature()) {
        receivingProvider.setPaymentType('Credit Card');
      }
      // Load preloaded items if provided (from Main Store)
      if (widget.preloadedItems != null && widget.preloadedItems!.isNotEmpty) {
        _loadPreloadedItems();
      }
    });
  }

  /// Load preloaded items into the cart
  void _loadPreloadedItems() {
    final receivingProvider = context.read<ReceivingProvider>();
    // Clear existing items first
    receivingProvider.clearCart();
    // Add each preloaded item using addReceivingItem method
    for (final item in widget.preloadedItems!) {
      receivingProvider.addReceivingItem(item);
    }
  }

  /// Helper method to safely check if supplier filtering by location is enabled
  /// This is a Leruma-specific feature
  bool _hasSuppliersByLocationFeature() {
    try {
      return ApiService.currentClient?.features.hasSuppliersByLocation ?? false;
    } catch (e) {
      return false;
    }
  }

  /// Helper method to check if only Credit Card payment is allowed (Leruma-specific)
  bool _hasCreditCardOnlyFeature() {
    try {
      return ApiService.currentClient?.features.hasReceivingCreditCardOnly ??
          false;
    } catch (e) {
      return false;
    }
  }

  @override
  void dispose() {
    _searchController.dispose();
    _referenceController.dispose();
    _commentController.dispose();
    super.dispose();
  }

  Future<void> _searchItems(String query) async {
    if (query.isEmpty) {
      setState(() {
        _searchResults = [];
      });
      return;
    }

    setState(() {
      _isSearching = true;
    });

    final connectivityProvider = context.read<ConnectivityProvider>();
    final offlineProvider = context.read<OfflineProvider>();

    Future<void> searchOffline() async {
      final offlineItems = await offlineProvider.getOfflineItems(
        search: query,
        limit: 20,
      );
      setState(() {
        _searchResults = offlineItems
            .map((data) => Item.fromJson(data))
            .where((item) => item.dormant == 'ACTIVE')
            .toList();
        _isSearching = false;
      });
    }

    if (!connectivityProvider.isOnline && offlineProvider.isInitialized) {
      await searchOffline();
      return;
    }

    try {
      final response = await _apiService.getItems(
        search: query,
        limit: 20,
      );

      if (response.isSuccess && response.data != null) {
        setState(() {
          // Filter to show only active (non-dormant) items
          _searchResults =
              response.data!.where((item) => item.dormant == 'ACTIVE').toList();
          _isSearching = false;
        });
      } else if (offlineProvider.isInitialized) {
        await searchOffline();
      } else {
        setState(() {
          _searchResults = [];
          _isSearching = false;
        });
      }
    } catch (e) {
      if (offlineProvider.isInitialized) {
        await searchOffline();
      } else {
        setState(() {
          _searchResults = [];
          _isSearching = false;
        });
      }
    }
  }

  void _addItemToCart(Item item) {
    final receivingProvider = context.read<ReceivingProvider>();

    // Show dialog to enter quantity and cost price
    showDialog(
      context: context,
      builder: (context) => _AddItemDialog(
        item: item,
        onAdd: (quantity, costPrice) {
          receivingProvider.addItem(item,
              quantity: quantity, costPrice: costPrice);
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text('${item.name} added to cart'),
              backgroundColor: AppColors.success,
              duration: const Duration(seconds: 1),
            ),
          );
          setState(() {
            _searchResults = [];
            _searchController.clear();
          });
        },
      ),
    );
  }

  Future<void> _selectSupplier() async {
    // Check if we should filter suppliers by location (Leruma-specific feature)
    final bool filterByLocation = _hasSuppliersByLocationFeature();
    final locationProvider = context.read<LocationProvider>();
    final selectedLocation = locationProvider.selectedLocation;

    // If filtering by location, we need a selected location
    if (filterByLocation && selectedLocation == null) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Please select a stock location first'),
            backgroundColor: AppColors.error,
          ),
        );
      }
      return;
    }

    final connectivityProvider = context.read<ConnectivityProvider>();
    final offlineProvider = context.read<OfflineProvider>();

    // The offline cache has no location-scoped supplier list -- fall back to
    // the full cached list rather than failing outright; still correct, just
    // not location-filtered.
    Future<List<Supplier>> loadOfflineSuppliers() async {
      final offlineSuppliers = await offlineProvider.getOfflineSuppliers();
      return offlineSuppliers
          .map((data) => Supplier.fromJson({
                ...data,
                'supplier_id': data['person_id'],
              }))
          .toList();
    }

    List<Supplier> suppliers;

    if (!connectivityProvider.isOnline && offlineProvider.isInitialized) {
      suppliers = await loadOfflineSuppliers();
    } else {
      // Call the appropriate API based on feature flag
      final response = filterByLocation && selectedLocation != null
          ? await _apiService
              .getSuppliersByLocation(selectedLocation.locationId)
          : await _apiService.getSuppliers();

      if (response.isSuccess && response.data != null) {
        suppliers = response.data!;
      } else if (offlineProvider.isInitialized) {
        suppliers = await loadOfflineSuppliers();
      } else {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text(response.message ?? 'Failed to load suppliers'),
              backgroundColor: AppColors.error,
            ),
          );
        }
        return;
      }
    }

    if (!mounted) return;

    final selected = await showDialog<Supplier>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Select Supplier'),
        content: SizedBox(
          width: double.maxFinite,
          child: ListView.builder(
            shrinkWrap: true,
            itemCount: suppliers.length,
            itemBuilder: (context, index) {
              final supplier = suppliers[index];
              return ListTile(
                leading: CircleAvatar(
                  child: Text(supplier.companyName[0].toUpperCase()),
                ),
                title: Text(supplier.companyName),
                subtitle:
                    Text('Balance: ${supplier.balance.toStringAsFixed(0)} TSh'),
                onTap: () => Navigator.pop(context, supplier),
              );
            },
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Cancel'),
          ),
        ],
      ),
    );

    if (selected != null) {
      context.read<ReceivingProvider>().setSupplier(selected);
    }
  }

  Future<void> _selectDestination(ReceivingProvider receivingProvider) async {
    final locationProvider = context.read<LocationProvider>();
    final otherLocations = locationProvider.allowedLocations
        .where((l) => l.locationId != receivingProvider.stockLocation)
        .toList();

    final selected = await showDialog<int>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Select Destination Location'),
        content: SizedBox(
          width: double.maxFinite,
          child: ListView.builder(
            shrinkWrap: true,
            itemCount: otherLocations.length,
            itemBuilder: (context, index) {
              final location = otherLocations[index];
              return ListTile(
                leading: const Icon(Icons.store, color: AppColors.primary),
                title: Text(location.locationName),
                onTap: () => Navigator.pop(context, location.locationId),
              );
            },
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Cancel'),
          ),
        ],
      ),
    );

    if (selected != null) {
      receivingProvider.setStockDestination(selected);
    }
  }

  Future<void> _completeReceiving() async {
    final receivingProvider = context.read<ReceivingProvider>();

    // Validate
    final validationError = receivingProvider.validateCart();
    if (validationError != null) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(validationError),
          backgroundColor: AppColors.error,
        ),
      );
      return;
    }

    final mode = receivingProvider.mode;
    final String stockEffectText;
    switch (mode) {
      case 'return':
        stockEffectText = 'This will decrease stock quantities.';
        break;
      case 'requisition':
        final destinationName = context
            .read<LocationProvider>()
            .allowedLocations
            .firstWhere(
                (l) => l.locationId == receivingProvider.stockDestination)
            .locationName;
        stockEffectText = 'This will move stock to $destinationName.';
        break;
      default:
        stockEffectText = 'This will increase stock quantities.';
    }

    // Show confirmation dialog
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('Complete ${_modeTitle(mode)}'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (mode != 'requisition')
              Text(
                  'Supplier: ${receivingProvider.selectedSupplier?.companyName ?? 'None'}'),
            if (mode != 'requisition') const SizedBox(height: 8),
            Text('Items: ${receivingProvider.itemCount}'),
            Text(
                'Total Quantity: ${receivingProvider.totalQuantity.toStringAsFixed(0)}'),
            if (mode != 'requisition')
              Text('Total Cost: ${_formatCurrency(receivingProvider.total)}'),
            const SizedBox(height: 16),
            Text(
              stockEffectText,
              style: const TextStyle(fontWeight: FontWeight.w500),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          ElevatedButton(
            onPressed: () => Navigator.pop(context, true),
            style: ElevatedButton.styleFrom(
              backgroundColor: AppColors.success,
            ),
            child: const Text('Complete'),
          ),
        ],
      ),
    );

    if (confirmed != true) return;

    setState(() => _isProcessing = true);

    try {
      // Set reference and comment
      if (_referenceController.text.isNotEmpty) {
        receivingProvider.setReference(_referenceController.text);
      }
      if (_commentController.text.isNotEmpty) {
        receivingProvider.setComment(_commentController.text);
      }

      final receiving = receivingProvider.createReceiving();

      final offlineProvider = context.read<OfflineProvider>();
      if (!context.read<ConnectivityProvider>().isOnline &&
          offlineProvider.canQueueOffline) {
        final employeeId =
            int.tryParse(context.read<AuthProvider>().user?.id ?? '') ?? 0;
        final localId = await offlineProvider.createOfflineReceivingFromModel(
            receiving, employeeId);
        if (!mounted) return;

        if (localId != null) {
          receivingProvider.clearCart();
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: const Text(
                  'Receiving saved offline. It will be sent automatically once you\'re back online.'),
              backgroundColor: Colors.orange.shade800,
              duration: const Duration(seconds: 5),
            ),
          );
          Navigator.pop(context, true);
        } else {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
              content: Text('Could not save the receiving offline.'),
              backgroundColor: AppColors.error,
              duration: Duration(seconds: 4),
            ),
          );
        }
        return;
      }

      final response = await _apiService.createReceiving(receiving);

      if (response.isSuccess) {
        if (mounted) {
          receivingProvider.clearCart();
          // Tenant's "require approval for receivings" setting may have
          // staged this instead of applying it -- stock is still what it
          // was until an approver acts, so say so rather than claiming the
          // receiving is already posted (api/Receivings.php sends this on a
          // normal 2xx/202 body, not as a bare pending echo, so it's read
          // here rather than via ApiResponse.isPending -- see api_service's
          // _handleResponse for why).
          final pendingApproval = response.data?['pending_approval'] == true;
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text(pendingApproval
                  ? response.message
                  : 'Receiving created successfully!'),
              backgroundColor:
                  pendingApproval ? Colors.orange.shade800 : AppColors.success,
              duration: Duration(seconds: pendingApproval ? 5 : 4),
            ),
          );
          Navigator.pop(context, true);
        }
      } else {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text(response.message ?? 'Failed to create receiving'),
              backgroundColor: AppColors.error,
              duration: const Duration(seconds: 4),
            ),
          );
        }
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Error: $e'),
            backgroundColor: AppColors.error,
            duration: const Duration(seconds: 4),
          ),
        );
      }
    } finally {
      if (mounted) {
        setState(() => _isProcessing = false);
      }
    }
  }

  String _formatCurrency(double amount) {
    final formatter = NumberFormat('#,##0', 'en_US');
    return '${formatter.format(amount)} TSh';
  }

  // The three modes read as what they do to stock, not as generic tab
  // names -- the app bar title mirrors this so it stays meaningful once
  // the mode selector has scrolled out of view.
  String _modeTitle(String mode) {
    switch (mode) {
      case 'return':
        return 'Return';
      case 'requisition':
        return 'Requisition';
      default:
        return 'Receive';
    }
  }

  Color _modeColor(String mode) {
    switch (mode) {
      case 'return':
        return AppColors.error; // stock leaving, worth a second look
      case 'requisition':
        return AppColors.primary; // lateral move, neither gain nor loss
      default:
        return AppColors.success; // stock coming in
    }
  }

  @override
  Widget build(BuildContext context) {
    final themeProvider = context.watch<ThemeProvider>();
    final isDark = themeProvider.isDarkMode;

    return Scaffold(
      backgroundColor: isDark ? AppColors.darkBackground : Colors.grey.shade50,
      appBar: AppBar(
        title: Consumer<ReceivingProvider>(
          builder: (context, receivingProvider, child) =>
              Text(_modeTitle(receivingProvider.mode)),
        ),
        backgroundColor: isDark ? AppColors.darkSurface : AppColors.primary,
        foregroundColor: Colors.white,
        actions: [
          // Location selector
          Consumer<LocationProvider>(
            builder: (context, locationProvider, child) {
              if (locationProvider.selectedLocation == null) {
                return const SizedBox.shrink();
              }

              return Center(
                child: Container(
                  margin: const EdgeInsets.only(right: 8),
                  constraints: const BoxConstraints(maxWidth: 130),
                  padding:
                      const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                  decoration: BoxDecoration(
                    color: Colors.white.withOpacity(0.2),
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Icon(Icons.location_on,
                          size: 15, color: Colors.white),
                      const SizedBox(width: 4),
                      Flexible(
                        child: Text(
                          locationProvider.selectedLocation!.locationName,
                          overflow: TextOverflow.ellipsis,
                          maxLines: 1,
                          style: const TextStyle(
                            fontSize: 12,
                            color: Colors.white,
                            fontWeight: FontWeight.w500,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              );
            },
          ),
          IconButton(
            icon: const Icon(Icons.info_outline),
            onPressed: () {
              showDialog(
                context: context,
                builder: (context) => AlertDialog(
                  title: const Text('About Receivings'),
                  content: const Text(
                    'Receive records inventory purchased from suppliers and increases stock.\n\n'
                    'Return sends items back (to a supplier, or just out of stock) and decreases stock.\n\n'
                    'Requisition moves items from this location to another one -- only shown when you '
                    'have more than one stock location.',
                  ),
                  actions: [
                    TextButton(
                      onPressed: () => Navigator.pop(context),
                      child: const Text('Got it'),
                    ),
                  ],
                ),
              );
            },
          ),
        ],
      ),
      body: Consumer<ReceivingProvider>(
        builder: (context, receivingProvider, child) {
          return Column(
            children: [
              // Mode selector: Receive / Return / Requisition, each an equal-
              // width fixed cell so a long label (or a future Swahili
              // translation of one) can never wrap mid-word the way the
              // previous SegmentedButton did. Color follows what the mode
              // does to stock -- green in, red out, blue sideways -- so
              // that meaning carries past this row, not just at the moment
              // of picking it.
              Consumer<LocationProvider>(
                builder: (context, locationProvider, child) {
                  final canRequisition =
                      locationProvider.allowedLocations.length > 1;
                  return Container(
                    padding: const EdgeInsets.fromLTRB(12, 12, 12, 12),
                    color: isDark ? AppColors.darkSurface : AppColors.primary,
                    child: Row(
                      children: [
                        Expanded(
                          child: _ModeCell(
                            icon: Icons.call_received,
                            label: 'Receive',
                            color: _modeColor('receive'),
                            selected: receivingProvider.mode == 'receive',
                            isDark: isDark,
                            onTap: () => receivingProvider.setMode('receive'),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: _ModeCell(
                            icon: Icons.undo,
                            label: 'Return',
                            color: _modeColor('return'),
                            selected: receivingProvider.mode == 'return',
                            isDark: isDark,
                            onTap: () => receivingProvider.setMode('return'),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: _ModeCell(
                            icon: Icons.compare_arrows,
                            label: 'Requisition',
                            color: _modeColor('requisition'),
                            selected: receivingProvider.mode == 'requisition',
                            isDark: isDark,
                            enabled: canRequisition,
                            onTap: canRequisition
                                ? () => receivingProvider.setMode('requisition')
                                : null,
                          ),
                        ),
                      ],
                    ),
                  );
                },
              ),

              // Supplier selection (receive/return) or destination location (requisition)
              if (receivingProvider.mode == 'requisition')
                Container(
                  padding: const EdgeInsets.all(12),
                  color: isDark ? AppColors.darkSurface : AppColors.primary,
                  child: InkWell(
                    onTap: () => _selectDestination(receivingProvider),
                    child: Container(
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(
                        border: Border.all(
                          color: isDark
                              ? AppColors.darkDivider
                              : AppColors.primary,
                        ),
                        borderRadius: BorderRadius.circular(8),
                        color: isDark ? AppColors.darkCard : Colors.white,
                      ),
                      child: Row(
                        children: [
                          Icon(Icons.compare_arrows, color: AppColors.primary),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  receivingProvider.stockDestination != null
                                      ? context
                                          .read<LocationProvider>()
                                          .allowedLocations
                                          .firstWhere((l) =>
                                              l.locationId ==
                                              receivingProvider
                                                  .stockDestination)
                                          .locationName
                                      : 'Select Destination Location',
                                  style: TextStyle(
                                    fontSize: 16,
                                    fontWeight: FontWeight.w600,
                                    color: receivingProvider.stockDestination !=
                                            null
                                        ? (isDark
                                            ? AppColors.darkText
                                            : Colors.black87)
                                        : (isDark
                                            ? AppColors.darkTextLight
                                            : Colors.grey.shade600),
                                  ),
                                ),
                                Text(
                                  'Items move from here to this location',
                                  style: TextStyle(
                                    fontSize: 12,
                                    color: isDark
                                        ? AppColors.darkTextLight
                                        : Colors.grey.shade500,
                                  ),
                                ),
                              ],
                            ),
                          ),
                          Icon(
                            Icons.arrow_forward_ios,
                            size: 16,
                            color: isDark
                                ? AppColors.darkTextLight
                                : Colors.grey.shade400,
                          ),
                        ],
                      ),
                    ),
                  ),
                )
              else
                Container(
                  padding: const EdgeInsets.all(12),
                  color: isDark ? AppColors.darkSurface : AppColors.primary,
                  child: InkWell(
                    onTap: _selectSupplier,
                    child: Container(
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(
                        border: Border.all(
                          color: isDark
                              ? AppColors.darkDivider
                              : AppColors.primary,
                        ),
                        borderRadius: BorderRadius.circular(8),
                        color: isDark ? AppColors.darkCard : Colors.white,
                      ),
                      child: Row(
                        children: [
                          Icon(
                            Icons.business,
                            color: AppColors.primary,
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  receivingProvider.selectedSupplier != null
                                      ? receivingProvider
                                          .selectedSupplier!.companyName
                                      : (receivingProvider.mode == 'return'
                                          ? 'Select Supplier (Optional)'
                                          : 'Select Supplier'),
                                  style: TextStyle(
                                    fontSize: 16,
                                    fontWeight: FontWeight.w600,
                                    color: receivingProvider.selectedSupplier !=
                                            null
                                        ? (isDark
                                            ? AppColors.darkText
                                            : Colors.black87)
                                        : (isDark
                                            ? AppColors.darkTextLight
                                            : Colors.grey.shade600),
                                  ),
                                ),
                                if (receivingProvider.selectedSupplier == null)
                                  Text(
                                    'Tap to select',
                                    style: TextStyle(
                                      fontSize: 12,
                                      color: isDark
                                          ? AppColors.darkTextLight
                                          : Colors.grey.shade500,
                                    ),
                                  ),
                              ],
                            ),
                          ),
                          Icon(
                            Icons.arrow_forward_ios,
                            size: 16,
                            color: isDark
                                ? AppColors.darkTextLight
                                : Colors.grey.shade400,
                          ),
                        ],
                      ),
                    ),
                  ),
                ),

              // Search bar
              Padding(
                padding: const EdgeInsets.all(12.0),
                child: TextField(
                  controller: _searchController,
                  style: TextStyle(
                      color: isDark ? AppColors.darkText : Colors.black87),
                  decoration: InputDecoration(
                    hintText: 'Search items to receive...',
                    hintStyle: TextStyle(
                      color: isDark
                          ? AppColors.darkTextLight
                          : Colors.grey.shade600,
                    ),
                    prefixIcon: Icon(
                      Icons.search,
                      color: isDark
                          ? AppColors.darkTextLight
                          : Colors.grey.shade600,
                    ),
                    suffixIcon: _isSearching
                        ? Padding(
                            padding: const EdgeInsets.all(12.0),
                            child: SizedBox(
                              width: 20,
                              height: 20,
                              child: CircularProgressIndicator(
                                strokeWidth: 2,
                                color: AppColors.primary,
                              ),
                            ),
                          )
                        : null,
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(8),
                      borderSide: BorderSide(
                        color: isDark
                            ? AppColors.darkDivider
                            : Colors.grey.shade300,
                      ),
                    ),
                    enabledBorder: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(8),
                      borderSide: BorderSide(
                        color: isDark
                            ? AppColors.darkDivider
                            : Colors.grey.shade300,
                      ),
                    ),
                    focusedBorder: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(8),
                      borderSide: const BorderSide(
                        color: AppColors.primary,
                        width: 2,
                      ),
                    ),
                    filled: true,
                    fillColor:
                        isDark ? AppColors.darkCard : Colors.grey.shade100,
                  ),
                  onChanged: _searchItems,
                ),
              ),

              // Search results
              if (_searchResults.isNotEmpty)
                Consumer<LocationProvider>(
                  builder: (context, locationProvider, child) {
                    return Container(
                      constraints: const BoxConstraints(maxHeight: 200),
                      child: ListView.builder(
                        shrinkWrap: true,
                        itemCount: _searchResults.length,
                        itemBuilder: (context, index) {
                          final item = _searchResults[index];

                          // Get stock quantity for selected location
                          final selectedLocation =
                              locationProvider.selectedLocation;
                          double stockQty = 0;
                          String locationName = '';

                          if (selectedLocation != null &&
                              item.quantityByLocation != null) {
                            stockQty = item.quantityByLocation![
                                    selectedLocation.locationId] ??
                                0;
                            locationName = selectedLocation.locationName;
                          }

                          return ListTile(
                            tileColor:
                                isDark ? AppColors.darkCard : Colors.white,
                            leading: const Icon(
                              Icons.inventory_2_outlined,
                              color: AppColors.primary,
                            ),
                            title: Row(
                              children: [
                                if (item.isVerified) ...[
                                  const Icon(Icons.verified,
                                      size: 15, color: AppColors.success),
                                  const SizedBox(width: 4),
                                ],
                                Expanded(
                                  child: Text(
                                    item.name,
                                    style: TextStyle(
                                      color: isDark
                                          ? AppColors.darkText
                                          : Colors.black87,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                            subtitle: Text(
                              'Stock: ${stockQty.toStringAsFixed(0)} ($locationName)',
                              style: TextStyle(
                                color: isDark
                                    ? AppColors.darkTextLight
                                    : Colors.grey.shade600,
                              ),
                            ),
                            trailing: Text(
                              _formatCurrency(item.costPrice),
                              style: TextStyle(
                                fontWeight: FontWeight.w600,
                                color: isDark
                                    ? AppColors.darkText
                                    : Colors.black87,
                              ),
                            ),
                            onTap: () => _addItemToCart(item),
                          );
                        },
                      ),
                    );
                  },
                ),

              // Cart
              Expanded(
                child: receivingProvider.hasItems
                    ? ListView.builder(
                        itemCount: receivingProvider.cartItems.length,
                        itemBuilder: (context, index) {
                          final item = receivingProvider.cartItems[index];
                          return Card(
                            margin: const EdgeInsets.symmetric(
                              horizontal: 12,
                              vertical: 4,
                            ),
                            color: isDark ? AppColors.darkCard : Colors.white,
                            child: Padding(
                              padding: const EdgeInsets.all(12.0),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Row(
                                    children: [
                                      Expanded(
                                        child: Text(
                                          item.itemName,
                                          style: TextStyle(
                                            fontSize: 16,
                                            fontWeight: FontWeight.w600,
                                            color: isDark
                                                ? AppColors.darkText
                                                : Colors.black87,
                                          ),
                                        ),
                                      ),
                                      IconButton(
                                        icon: const Icon(Icons.delete_outline,
                                            color: AppColors.error),
                                        onPressed: () =>
                                            receivingProvider.removeItem(index),
                                      ),
                                    ],
                                  ),
                                  const SizedBox(height: 8),
                                  Row(
                                    children: [
                                      // Quantity controls
                                      Container(
                                        decoration: BoxDecoration(
                                          border: Border.all(
                                            color: isDark
                                                ? AppColors.darkDivider
                                                : Colors.grey.shade300,
                                          ),
                                          borderRadius:
                                              BorderRadius.circular(4),
                                          color: isDark
                                              ? AppColors.darkBackground
                                              : Colors.white,
                                        ),
                                        child: Row(
                                          children: [
                                            IconButton(
                                              icon: Icon(
                                                Icons.remove,
                                                size: 18,
                                                color: isDark
                                                    ? AppColors.darkText
                                                    : Colors.black87,
                                              ),
                                              onPressed: () => receivingProvider
                                                  .decrementQuantity(index),
                                              padding: const EdgeInsets.all(4),
                                              constraints:
                                                  const BoxConstraints(),
                                            ),
                                            Container(
                                              padding:
                                                  const EdgeInsets.symmetric(
                                                      horizontal: 12),
                                              child: Text(
                                                item.quantity
                                                    .toStringAsFixed(0),
                                                style: TextStyle(
                                                  fontSize: 16,
                                                  fontWeight: FontWeight.w600,
                                                  color: isDark
                                                      ? AppColors.darkText
                                                      : Colors.black87,
                                                ),
                                              ),
                                            ),
                                            IconButton(
                                              icon: Icon(
                                                Icons.add,
                                                size: 18,
                                                color: isDark
                                                    ? AppColors.darkText
                                                    : Colors.black87,
                                              ),
                                              onPressed: () => receivingProvider
                                                  .incrementQuantity(index),
                                              padding: const EdgeInsets.all(4),
                                              constraints:
                                                  const BoxConstraints(),
                                            ),
                                          ],
                                        ),
                                      ),
                                      const SizedBox(width: 16),
                                      // Cost price
                                      Expanded(
                                        child: Column(
                                          crossAxisAlignment:
                                              CrossAxisAlignment.start,
                                          children: [
                                            Text(
                                              'Cost: ${_formatCurrency(item.costPrice)}',
                                              style: TextStyle(
                                                fontSize: 14,
                                                color: isDark
                                                    ? AppColors.darkTextLight
                                                    : Colors.grey.shade700,
                                              ),
                                            ),
                                            Text(
                                              'Total: ${_formatCurrency(item.calculateTotal())}',
                                              style: const TextStyle(
                                                fontSize: 16,
                                                fontWeight: FontWeight.bold,
                                                color: AppColors.primary,
                                              ),
                                            ),
                                          ],
                                        ),
                                      ),
                                    ],
                                  ),
                                ],
                              ),
                            ),
                          );
                        },
                      )
                    : Center(
                        child: Column(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            Icon(
                              Icons.inventory_2_outlined,
                              size: 64,
                              color: isDark
                                  ? AppColors.darkTextLight
                                  : Colors.grey.shade400,
                            ),
                            const SizedBox(height: 16),
                            Text(
                              'No items in cart',
                              style: TextStyle(
                                fontSize: 18,
                                color: isDark
                                    ? AppColors.darkText
                                    : Colors.grey.shade600,
                              ),
                            ),
                            const SizedBox(height: 8),
                            Text(
                              'Search and add items to receive',
                              style: TextStyle(
                                fontSize: 14,
                                color: isDark
                                    ? AppColors.darkTextLight
                                    : Colors.grey.shade500,
                              ),
                            ),
                          ],
                        ),
                      ),
              ),

              // Bottom summary and action
              if (receivingProvider.hasItems)
                Container(
                  padding: const EdgeInsets.all(16),
                  decoration: BoxDecoration(
                    color: isDark ? AppColors.darkCard : Colors.white,
                    boxShadow: [
                      BoxShadow(
                        color: isDark
                            ? Colors.black.withOpacity(0.3)
                            : Colors.grey.shade300,
                        blurRadius: 4,
                        offset: const Offset(0, -2),
                      ),
                    ],
                  ),
                  child: Column(
                    children: [
                      // Payment Type dropdown -- meaningless for a requisition
                      // (no money changes hands, it's just moving stock)
                      // For Leruma: Only show Credit Card option
                      if (receivingProvider.mode != 'requisition')
                        DropdownButtonFormField<String>(
                          value: receivingProvider.paymentType,
                          dropdownColor:
                              isDark ? AppColors.darkCard : Colors.white,
                          style: TextStyle(
                            color: isDark ? AppColors.darkText : Colors.black87,
                          ),
                          decoration: InputDecoration(
                            labelText: 'Payment Type',
                            labelStyle: TextStyle(
                              color: isDark
                                  ? AppColors.darkTextLight
                                  : Colors.grey.shade700,
                            ),
                            border: OutlineInputBorder(
                              borderRadius: BorderRadius.circular(8),
                            ),
                            filled: true,
                            fillColor: isDark
                                ? AppColors.darkBackground
                                : Colors.grey.shade50,
                            contentPadding: const EdgeInsets.symmetric(
                              horizontal: 12,
                              vertical: 8,
                            ),
                          ),
                          items: _hasCreditCardOnlyFeature()
                              ? [
                                  // Leruma: Only Credit Card
                                  DropdownMenuItem(
                                    value: 'Credit Card',
                                    child: Text(
                                      'Credit Card',
                                      style: TextStyle(
                                        color: isDark
                                            ? AppColors.darkText
                                            : Colors.black87,
                                      ),
                                    ),
                                  ),
                                ]
                              : [
                                  // Other clients: Cash and Credit Card
                                  DropdownMenuItem(
                                    value: 'Cash',
                                    child: Text(
                                      'Cash',
                                      style: TextStyle(
                                        color: isDark
                                            ? AppColors.darkText
                                            : Colors.black87,
                                      ),
                                    ),
                                  ),
                                  DropdownMenuItem(
                                    value: 'Credit Card',
                                    child: Text(
                                      'Credit Card',
                                      style: TextStyle(
                                        color: isDark
                                            ? AppColors.darkText
                                            : Colors.black87,
                                      ),
                                    ),
                                  ),
                                ],
                          onChanged: _hasCreditCardOnlyFeature()
                              ? null // Disable changing for Leruma (only one option)
                              : (value) {
                                  if (value != null) {
                                    receivingProvider.setPaymentType(value);
                                  }
                                },
                        ),
                      // Reference and Comment fields hidden per user request
                      // const SizedBox(height: 8),
                      // // Reference field
                      // TextField(
                      //   controller: _referenceController,
                      //   style: TextStyle(
                      //     color: isDark ? AppColors.darkText : Colors.black87,
                      //   ),
                      //   decoration: InputDecoration(
                      //     labelText: 'Reference (Optional)',
                      //     labelStyle: TextStyle(
                      //       color: isDark ? AppColors.darkTextLight : Colors.grey.shade700,
                      //     ),
                      //     hintText: 'PO number, invoice...',
                      //     hintStyle: TextStyle(
                      //       color: isDark ? AppColors.darkTextLight : Colors.grey.shade500,
                      //     ),
                      //     border: OutlineInputBorder(
                      //       borderRadius: BorderRadius.circular(8),
                      //     ),
                      //     filled: true,
                      //     fillColor: isDark ? AppColors.darkBackground : Colors.grey.shade50,
                      //     contentPadding: const EdgeInsets.symmetric(
                      //       horizontal: 12,
                      //       vertical: 8,
                      //     ),
                      //   ),
                      // ),
                      // const SizedBox(height: 8),
                      // TextField(
                      //   controller: _commentController,
                      //   style: TextStyle(
                      //     color: isDark ? AppColors.darkText : Colors.black87,
                      //   ),
                      //   decoration: InputDecoration(
                      //     labelText: 'Comment (Optional)',
                      //     labelStyle: TextStyle(
                      //       color: isDark ? AppColors.darkTextLight : Colors.grey.shade700,
                      //     ),
                      //     hintText: 'Additional notes...',
                      //     hintStyle: TextStyle(
                      //       color: isDark ? AppColors.darkTextLight : Colors.grey.shade500,
                      //     ),
                      //     border: OutlineInputBorder(
                      //       borderRadius: BorderRadius.circular(8),
                      //     ),
                      //     filled: true,
                      //     fillColor: isDark ? AppColors.darkBackground : Colors.grey.shade50,
                      //     contentPadding: const EdgeInsets.symmetric(
                      //       horizontal: 12,
                      //       vertical: 8,
                      //     ),
                      //   ),
                      // ),
                      const SizedBox(height: 12),
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                '${receivingProvider.itemCount} items',
                                style: TextStyle(
                                  fontSize: 14,
                                  color: isDark
                                      ? AppColors.darkTextLight
                                      : Colors.grey,
                                ),
                              ),
                              Text(
                                _formatCurrency(receivingProvider.total),
                                style: const TextStyle(
                                  fontSize: 24,
                                  fontWeight: FontWeight.bold,
                                  color: AppColors.primary,
                                ),
                              ),
                            ],
                          ),
                          ElevatedButton.icon(
                            onPressed:
                                _isProcessing ? null : _completeReceiving,
                            style: ElevatedButton.styleFrom(
                              backgroundColor: AppColors.success,
                              padding: const EdgeInsets.symmetric(
                                horizontal: 24,
                                vertical: 16,
                              ),
                            ),
                            icon: _isProcessing
                                ? const SizedBox(
                                    width: 20,
                                    height: 20,
                                    child: CircularProgressIndicator(
                                      strokeWidth: 2,
                                      valueColor: AlwaysStoppedAnimation<Color>(
                                          Colors.white),
                                    ),
                                  )
                                : const Icon(Icons.check_circle),
                            label: Text(
                              _isProcessing ? 'Processing...' : 'Complete',
                              style: const TextStyle(fontSize: 16),
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
            ],
          );
        },
      ),
      bottomNavigationBar: const AppBottomNavigation(currentIndex: -1),
    );
  }
}

// One cell of the Receive/Return/Requisition mode selector. A plain Row of
// equal Expanded cells with the icon stacked above the label -- rather than
// Material's SegmentedButton, whose intrinsic per-segment width left no room
// for "Requisition" next to an icon and wrapped it mid-word.
class _ModeCell extends StatelessWidget {
  final IconData icon;
  final String label;
  final Color color;
  final bool selected;
  final bool isDark;
  final bool enabled;
  final VoidCallback? onTap;

  const _ModeCell({
    required this.icon,
    required this.label,
    required this.color,
    required this.selected,
    required this.isDark,
    this.enabled = true,
    this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final mutedColor = isDark ? AppColors.darkTextLight : Colors.grey.shade400;
    final foreground = selected ? Colors.white : (enabled ? color : mutedColor);

    return Material(
      color: selected ? color : (isDark ? AppColors.darkCard : Colors.white),
      borderRadius: BorderRadius.circular(10),
      child: InkWell(
        borderRadius: BorderRadius.circular(10),
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 4),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(10),
            border: Border.all(
              color: selected
                  ? color
                  : (isDark ? AppColors.darkDivider : Colors.grey.shade300),
            ),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, size: 18, color: foreground),
              const SizedBox(height: 4),
              FittedBox(
                fit: BoxFit.scaleDown,
                child: Text(
                  label,
                  maxLines: 1,
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: selected ? FontWeight.w700 : FontWeight.w600,
                    color: foreground,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

// Dialog to add item with quantity and cost price
class _AddItemDialog extends StatefulWidget {
  final Item item;
  final Function(double quantity, double costPrice) onAdd;

  const _AddItemDialog({
    required this.item,
    required this.onAdd,
  });

  @override
  State<_AddItemDialog> createState() => _AddItemDialogState();
}

class _AddItemDialogState extends State<_AddItemDialog> {
  late TextEditingController _quantityController;
  late TextEditingController _costPriceController;

  @override
  void initState() {
    super.initState();
    _quantityController = TextEditingController(text: '1');
    _costPriceController = TextEditingController(
      text: widget.item.costPrice.toStringAsFixed(0),
    );
  }

  @override
  void dispose() {
    _quantityController.dispose();
    _costPriceController.dispose();
    super.dispose();
  }

  void _submit() {
    final quantity = double.tryParse(_quantityController.text) ?? 0;
    final costPrice = double.tryParse(_costPriceController.text) ?? 0;

    if (quantity <= 0) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Please enter a valid quantity'),
          backgroundColor: AppColors.error,
        ),
      );
      return;
    }

    if (costPrice < 0) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Please enter a valid cost price'),
          backgroundColor: AppColors.error,
        ),
      );
      return;
    }

    widget.onAdd(quantity, costPrice);
    Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text(widget.item.name),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          TextField(
            controller: _quantityController,
            decoration: const InputDecoration(
              labelText: 'Quantity',
              border: OutlineInputBorder(),
            ),
            keyboardType: TextInputType.number,
            autofocus: true,
          ),
          const SizedBox(height: 16),
          TextField(
            controller: _costPriceController,
            decoration: const InputDecoration(
              labelText: 'Cost Price (TSh)',
              border: OutlineInputBorder(),
            ),
            keyboardType: TextInputType.number,
          ),
          const SizedBox(height: 8),
          Text(
            'Current stock: ${widget.item.quantity.toStringAsFixed(0)}',
            style: TextStyle(
              fontSize: 12,
              color: Colors.grey.shade600,
            ),
          ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
        ElevatedButton(
          onPressed: _submit,
          style: ElevatedButton.styleFrom(
            backgroundColor: AppColors.primary,
          ),
          child: const Text('Add'),
        ),
      ],
    );
  }
}
