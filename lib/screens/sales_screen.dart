import 'dart:async';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../providers/sale_provider.dart';
import '../providers/permission_provider.dart';
import '../providers/location_provider.dart';
import '../providers/theme_provider.dart';
import '../providers/offline_provider.dart';
import '../providers/connectivity_provider.dart';
import '../services/api_service.dart';
import '../services/pdf_service.dart';
import '../models/item.dart';
import '../models/customer.dart';
import '../models/sale.dart';
import '../models/permission_model.dart';
import '../models/stock_location.dart';
import '../utils/constants.dart';
import '../widgets/app_bottom_navigation.dart';
import '../widgets/permission_wrapper.dart';
import '../widgets/skeleton_loader.dart';
import '../widgets/offline_indicator.dart';
import 'sales_history_screen.dart';
import 'suspended_sheet_screen.dart';
import 'suspended_sheet2_screen.dart';
import 'suspended_sheet3_screen.dart';
import 'customer_care_screen.dart';
import 'map_route_screen.dart';
import 'suspended_summary_screen.dart';
import 'package:intl/intl.dart';
import '../widgets/nfc_scan_dialog.dart';
import '../services/nfc_service.dart';
import '../models/nfc_wallet.dart';

class SalesScreen extends StatefulWidget {
  const SalesScreen({super.key});

  @override
  State<SalesScreen> createState() => _SalesScreenState();
}

class _SalesScreenState extends State<SalesScreen> {
  final ApiService _apiService = ApiService();
  final TextEditingController _searchController = TextEditingController();
  final NumberFormat _currencyFormat = NumberFormat('#,##0', 'en_US');

  List<Item> _items = [];
  List<Item> _filteredItems = [];
  bool _isLoading = false;
  bool _isProcessing = false;

  @override
  void initState() {
    super.initState();
    // Defer location initialization until after the build phase
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _initializeLocation();
    });
  }

  Future<void> _initializeLocation() async {
    if (!mounted) return;
    final locationProvider = context.read<LocationProvider>();
    // Initialize for sales module to get sales-specific locations
    await locationProvider.initialize(moduleId: 'sales');
    // Load items after location is initialized
    _loadItems();
  }

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  Future<void> _loadItems() async {
    setState(() => _isLoading = true);

    final locationProvider = context.read<LocationProvider>();
    final connectivityProvider = context.read<ConnectivityProvider>();
    final offlineProvider = context.read<OfflineProvider>();
    final selectedLocationId = locationProvider.selectedLocation?.locationId;

    // Check if offline AND offline mode is initialized (enabled for this client)
    if (!connectivityProvider.isOnline && offlineProvider.isInitialized) {
      debugPrint('📴 Loading items from offline database');
      final offlineItems = await offlineProvider.getOfflineItems(
        locationId: selectedLocationId,
        limit: 100,
      );

      if (offlineItems.isNotEmpty) {
        setState(() {
          _items = offlineItems.map((data) => Item.fromJson(data)).toList();
          _filteredItems = [];
          _isLoading = false;
        });
        return;
      }
    }

    // Online - fetch from API
    final response = await _apiService.getItems(
      limit: 100,
      locationId: selectedLocationId,
    );

    if (response.isSuccess && response.data != null) {
      setState(() {
        _items = response.data!;
        _filteredItems =
            []; // Start with empty list - show items only when user searches
        _isLoading = false;
      });
    } else {
      // If API fails, try offline as fallback
      final offlineItems = await offlineProvider.getOfflineItems(
        locationId: selectedLocationId,
        limit: 100,
      );

      if (offlineItems.isNotEmpty) {
        setState(() {
          _items = offlineItems.map((data) => Item.fromJson(data)).toList();
          _filteredItems = [];
          _isLoading = false;
        });
        debugPrint(
            '📴 Loaded ${_items.length} items from offline (API fallback)');
      } else {
        setState(() => _isLoading = false);
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text(response.message)),
          );
        }
      }
    }
  }

  void _filterItems(String query) async {
    if (query.isEmpty) {
      setState(() {
        _filteredItems = []; // Don't show items when search is empty
      });
      return;
    }

    final locationProvider = context.read<LocationProvider>();
    final connectivityProvider = context.read<ConnectivityProvider>();
    final offlineProvider = context.read<OfflineProvider>();
    final selectedLocationId = locationProvider.selectedLocation?.locationId;

    debugPrint(
        '🔍 Search query: "$query", locationId: $selectedLocationId, online: ${connectivityProvider.isOnline}, offlineInitialized: ${offlineProvider.isInitialized}');

    // Check if offline AND offline mode is initialized (enabled for this client)
    if (!connectivityProvider.isOnline && offlineProvider.isInitialized) {
      final offlineItems = await offlineProvider.getOfflineItems(
        locationId: selectedLocationId,
        search: query,
        limit: 50,
      );

      debugPrint('📴 Offline search returned ${offlineItems.length} items');
      if (offlineItems.isNotEmpty) {
        setState(() {
          _filteredItems =
              offlineItems.map((data) => Item.fromJson(data)).toList();
        });
        return;
      }
      // Empty offline cache isn't proof there's really no network -- same
      // reasoning as _loadItems() above: connectivityProvider.isOnline is a
      // hint (interface-up check), not a guarantee of reachability, and an
      // empty local item cache is the normal state since full item catalog
      // caching was explicitly out of scope. Fall through to the real API
      // call below rather than returning a hard empty result.
    }

    // Online - search via API
    final response = await _apiService.getItems(
      search: query,
      limit: 50,
      locationId: selectedLocationId,
    );

    debugPrint(
        '📡 API response: success=${response.isSuccess}, itemCount=${response.data?.length ?? 0}, message=${response.message}');

    if (response.isSuccess && response.data != null) {
      setState(() {
        _filteredItems = response.data!;
      });
    } else {
      debugPrint('⚠️ API failed, falling back to offline search');
      // Fallback to offline search if API fails
      final offlineItems = await offlineProvider.getOfflineItems(
        locationId: selectedLocationId,
        search: query,
        limit: 50,
      );

      setState(() {
        _filteredItems =
            offlineItems.map((data) => Item.fromJson(data)).toList();
      });
    }
  }

  void _addItemToCart(Item item) {
    final locationProvider = context.read<LocationProvider>();
    final selectedLocation = locationProvider.selectedLocation;

    if (selectedLocation == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Please select a stock location first'),
          backgroundColor: AppColors.warning,
        ),
      );
      return;
    }

    // Check if client is Leruma (allows selling out of stock)
    final isLerumaClient = ApiService.currentClient?.id == 'leruma';

    // Get stock quantity for selected location
    double currentStock = 0;
    if (item.quantityByLocation != null) {
      currentStock = item.quantityByLocation![selectedLocation.locationId] ?? 0;
    } else {
      currentStock = item.quantity ?? 0;
    }

    // Only enforce stock validation for non-Leruma clients
    if (!isLerumaClient) {
      if (currentStock <= 0) {
        // Show error - out of stock
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
                '${item.name} is out of stock at ${selectedLocation.locationName}!'),
            backgroundColor: AppColors.error,
            duration: const Duration(seconds: 2),
          ),
        );
        return;
      }
    }

    final saleProvider = context.read<SaleProvider>();

    // Set stock location in provider if not already set
    if (saleProvider.stockLocation != selectedLocation.locationId) {
      saleProvider.setStockLocation(selectedLocation.locationId);
    }

    // Get current quantity in cart for this item
    final existingItemIndex = saleProvider.cartItems.indexWhere(
      (cartItem) => cartItem.itemId == item.itemId,
    );

    final currentQuantityInCart = existingItemIndex >= 0
        ? saleProvider.cartItems[existingItemIndex].quantity
        : 0;
    final totalQuantityInCart = currentQuantityInCart + 1;

    // Only enforce stock limit for non-Leruma clients
    if (!isLerumaClient && totalQuantityInCart > currentStock) {
      // Show error - insufficient stock
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            '${item.name}: Only ${currentStock.toStringAsFixed(0)} available in stock!\nAlready have ${currentQuantityInCart.toStringAsFixed(0)} in cart.',
          ),
          backgroundColor: AppColors.warning,
          duration: const Duration(seconds: 3),
        ),
      );
      return;
    }

    // Add to cart with location-specific stock
    saleProvider.addItem(item,
        quantity: 1, locationId: selectedLocation.locationId);

    // Show different messages for Leruma vs non-Leruma
    final successMessage = isLerumaClient
        ? '${item.name} added to cart (${totalQuantityInCart.toStringAsFixed(0)})'
        : '${item.name} added to cart (${totalQuantityInCart.toStringAsFixed(0)}/${currentStock.toStringAsFixed(0)})';

    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(successMessage),
        backgroundColor: AppColors.success,
        duration: const Duration(seconds: 1),
      ),
    );
  }

  Future<void> _selectCustomer() async {
    // Show customer selection dialog
    showDialog(
      context: context,
      builder: (context) => const CustomerSelectionDialog(),
    );
  }

  Future<void> _suspendSale() async {
    final saleProvider = context.read<SaleProvider>();

    // Validate cart
    final validationError = saleProvider.validateCart();
    if (validationError != null) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(validationError)),
      );
      return;
    }

    // Ask for optional comment
    String? comment;
    final commentController = TextEditingController();

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Suspend Sale'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text('Add an optional comment for this suspended sale:'),
            const SizedBox(height: 12),
            TextField(
              controller: commentController,
              decoration: const InputDecoration(
                hintText: 'e.g., Customer will return later',
                border: OutlineInputBorder(),
              ),
              maxLines: 2,
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          ElevatedButton(
            onPressed: () {
              comment = commentController.text.trim();
              Navigator.pop(context, true);
            },
            style: ElevatedButton.styleFrom(
              backgroundColor: AppColors.warning,
            ),
            child: const Text('Suspend'),
          ),
        ],
      ),
    );

    if (confirmed != true) return;

    setState(() => _isProcessing = true);

    try {
      final customerId = saleProvider.selectedCustomer?.personId;
      debugPrint(
          'Suspend sale: customer_id=$customerId, customer_name=${saleProvider.selectedCustomer?.fullName}');
      debugPrint(
          'Suspend sale: ${saleProvider.cartItems.length} items in cart');

      final response = await _apiService.suspendSale(
        items: saleProvider.cartItems,
        customerId: customerId,
        comment: comment?.isNotEmpty == true ? comment : null,
      );

      setState(() => _isProcessing = false);

      if (response.isSuccess) {
        // Clear cart
        saleProvider.clearCart();

        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
              content: Text('Sale suspended successfully!'),
              backgroundColor: AppColors.warning,
            ),
          );
        }
      } else {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text('Error: ${response.message}'),
              backgroundColor: AppColors.error,
            ),
          );
        }
      }
    } catch (e) {
      setState(() => _isProcessing = false);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Error suspending sale: $e'),
            backgroundColor: AppColors.error,
          ),
        );
      }
    }
  }

  void _showSaleSuccessDialog(
    Sale sale, {
    double? nfcAmountUsed,
    double? nfcBalanceAfter,
    String? nfcCardUid,
  }) {
    showDialog(
      context: context,
      barrierDismissible: false,
      builder: (context) => AlertDialog(
        title: Row(
          children: [
            Icon(
              sale.pendingApproval ? Icons.hourglass_top : Icons.check_circle,
              color:
                  sale.pendingApproval ? AppColors.warning : AppColors.success,
              size: 32,
            ),
            const SizedBox(width: 12),
            Text(
                sale.pendingApproval ? 'Sent for Approval' : 'Sale Completed!'),
          ],
        ),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              sale.pendingApproval
                  ? 'Sale #${sale.saleId} needs an approver before it counts as paid. Stock has already been deducted.'
                  : 'Sale #${sale.saleId} has been completed successfully.',
              style: const TextStyle(fontSize: 16),
            ),
            const SizedBox(height: 16),
            Text(
              'Total: ${NumberFormat('#,##0').format(sale.total)} TSh',
              style: const TextStyle(
                fontSize: 20,
                fontWeight: FontWeight.bold,
                color: AppColors.primary,
              ),
            ),
            // Show NFC payment info if applicable
            if (nfcAmountUsed != null && nfcAmountUsed > 0) ...[
              const SizedBox(height: 16),
              Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: Colors.orange.withValues(alpha: 0.1),
                  borderRadius: BorderRadius.circular(8),
                  border:
                      Border.all(color: Colors.orange.withValues(alpha: 0.3)),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Icon(Icons.nfc, color: Colors.orange[700], size: 20),
                        const SizedBox(width: 8),
                        Text(
                          'NFC Card Payment',
                          style: TextStyle(
                            fontWeight: FontWeight.bold,
                            color: Colors.orange[700],
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        const Text('Amount Deducted:'),
                        Text(
                          '${NumberFormat('#,##0').format(nfcAmountUsed)} TSh',
                          style: const TextStyle(fontWeight: FontWeight.bold),
                        ),
                      ],
                    ),
                    if (nfcBalanceAfter != null) ...[
                      const SizedBox(height: 4),
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          const Text('Remaining Balance:'),
                          Text(
                            '${NumberFormat('#,##0').format(nfcBalanceAfter)} TSh',
                            style: TextStyle(
                              fontWeight: FontWeight.bold,
                              color: Colors.green[700],
                            ),
                          ),
                        ],
                      ),
                    ],
                  ],
                ),
              ),
            ],
            const SizedBox(height: 16),
            const Text(
              'Would you like to print or share the receipt?',
              style: TextStyle(fontSize: 14),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('No Thanks'),
          ),
          TextButton.icon(
            onPressed: () async {
              Navigator.pop(context);
              try {
                await PdfService.shareSaleReceiptPdf(
                  sale,
                  companyName: ApiService.currentClient?.name ?? 'POS Tanzania',
                  nfcAmountUsed: nfcAmountUsed,
                  nfcBalanceAfter: nfcBalanceAfter,
                  nfcCardUid: nfcCardUid,
                );
              } catch (e) {
                if (mounted) {
                  ScaffoldMessenger.of(context).showSnackBar(
                    SnackBar(
                      content: Text('Failed to share receipt: $e'),
                      backgroundColor: AppColors.error,
                    ),
                  );
                }
              }
            },
            icon: const Icon(Icons.share),
            label: const Text('Share'),
          ),
          ElevatedButton.icon(
            onPressed: () async {
              Navigator.pop(context);
              try {
                ScaffoldMessenger.of(context).showSnackBar(
                  const SnackBar(
                    content: Row(
                      children: [
                        SizedBox(
                          width: 20,
                          height: 20,
                          child: CircularProgressIndicator(
                              strokeWidth: 2, color: Colors.white),
                        ),
                        SizedBox(width: 12),
                        Text('Preparing receipt...'),
                      ],
                    ),
                    duration: Duration(seconds: 1),
                  ),
                );
                await PdfService.printSaleReceipt(
                  sale,
                  companyName: ApiService.currentClient?.name ?? 'POS Tanzania',
                  nfcAmountUsed: nfcAmountUsed,
                  nfcBalanceAfter: nfcBalanceAfter,
                  nfcCardUid: nfcCardUid,
                );
              } catch (e) {
                if (mounted) {
                  ScaffoldMessenger.of(context).showSnackBar(
                    SnackBar(
                      content: Text('Failed to print receipt: $e'),
                      backgroundColor: AppColors.error,
                    ),
                  );
                }
              }
            },
            icon: const Icon(Icons.print),
            label: const Text('Print'),
            style: ElevatedButton.styleFrom(
              backgroundColor: AppColors.primary,
              foregroundColor: Colors.white,
            ),
          ),
        ],
      ),
    );
  }

  void _showDebugDialog(Map<String, dynamic> saleData) {
    final debug = saleData['debug'] as Map<String, dynamic>?;

    if (debug == null) return;

    showDialog(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('📊 Sale Debug Info',
            style: TextStyle(fontWeight: FontWeight.bold)),
        content: SingleChildScrollView(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              // Sale ID
              Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: AppColors.primary.withOpacity(0.1),
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(color: AppColors.primary.withOpacity(0.3)),
                ),
                child: Row(
                  children: [
                    const Icon(Icons.receipt_long, color: AppColors.success),
                    const SizedBox(width: 8),
                    Text('Sale ID: ${debug['sale_id']}',
                        style: const TextStyle(
                            fontSize: 18, fontWeight: FontWeight.bold)),
                  ],
                ),
              ),
              const SizedBox(height: 16),

              // Tables Updated
              const Text('✅ Tables Updated:',
                  style: TextStyle(fontWeight: FontWeight.bold, fontSize: 16)),
              const SizedBox(height: 8),
              if (debug['tables_updated'] != null) ...[
                for (var entry
                    in (debug['tables_updated'] as Map<String, dynamic>)
                        .entries)
                  Padding(
                    padding: const EdgeInsets.only(left: 8, bottom: 4),
                    child: Text('• ${entry.key}: ${entry.value} record(s)',
                        style: const TextStyle(fontSize: 13)),
                  ),
              ],

              const SizedBox(height: 16),
              const Divider(thickness: 2),
              const SizedBox(height: 16),

              // Inventory Logs
              Row(
                children: [
                  Icon(
                    (debug['inventory_logs_created'] ?? 0) > 0
                        ? Icons.check_circle
                        : Icons.error,
                    color: (debug['inventory_logs_created'] ?? 0) > 0
                        ? AppColors.success
                        : AppColors.error,
                  ),
                  const SizedBox(width: 8),
                  Text('Inventory Logs: ${debug['inventory_logs_created']}',
                      style: TextStyle(
                        fontWeight: FontWeight.bold,
                        fontSize: 15,
                        color: (debug['inventory_logs_created'] ?? 0) > 0
                            ? AppColors.success
                            : AppColors.error,
                      )),
                ],
              ),

              const SizedBox(height: 16),
              const Text('📦 Items with Stock Changes:',
                  style: TextStyle(fontWeight: FontWeight.bold, fontSize: 16)),
              const SizedBox(height: 8),

              // Items with Before/After Quantities
              if (debug['items_processed'] != null) ...[
                for (var item in (debug['items_processed'] as List<dynamic>))
                  Container(
                    margin: const EdgeInsets.only(bottom: 12),
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: AppColors.primary.withOpacity(0.1),
                      borderRadius: BorderRadius.circular(8),
                      border:
                          Border.all(color: AppColors.primary.withOpacity(0.3)),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text('${item['item_name']} (ID: ${item['item_id']})',
                            style: const TextStyle(
                                fontWeight: FontWeight.bold, fontSize: 14)),
                        const SizedBox(height: 12),
                        Row(
                          mainAxisAlignment: MainAxisAlignment.spaceAround,
                          children: [
                            Column(
                              children: [
                                const Text('Before',
                                    style: TextStyle(
                                        fontSize: 11, color: Colors.grey)),
                                Text('${item['quantity_before']}',
                                    style: const TextStyle(
                                        fontSize: 20,
                                        fontWeight: FontWeight.bold,
                                        color: AppColors.primary)),
                              ],
                            ),
                            const Text('−',
                                style: TextStyle(
                                    fontSize: 24, color: AppColors.warning)),
                            Column(
                              children: [
                                const Text('Sold',
                                    style: TextStyle(
                                        fontSize: 11, color: Colors.grey)),
                                Text('${item['quantity_sold']}',
                                    style: const TextStyle(
                                        fontSize: 20,
                                        fontWeight: FontWeight.bold,
                                        color: AppColors.error)),
                              ],
                            ),
                            const Text('=',
                                style: TextStyle(
                                    fontSize: 24, color: AppColors.warning)),
                            Column(
                              children: [
                                const Text('After',
                                    style: TextStyle(
                                        fontSize: 11, color: Colors.grey)),
                                Text('${item['quantity_after']}',
                                    style: const TextStyle(
                                        fontSize: 20,
                                        fontWeight: FontWeight.bold,
                                        color: AppColors.success)),
                              ],
                            ),
                          ],
                        ),
                        const SizedBox(height: 8),
                        Text('📝 Log: ${item['inventory_log']}',
                            style: const TextStyle(
                                fontSize: 11, color: Colors.grey)),
                      ],
                    ),
                  ),
              ],
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            style: TextButton.styleFrom(
              backgroundColor: AppColors.success,
              foregroundColor: Colors.white,
            ),
            child: const Text('CLOSE'),
          ),
        ],
      ),
    );
  }

  Future<void> _addPayment() async {
    final saleProvider = context.read<SaleProvider>();

    // Walk-in allowed: no customer required to add a (cash/card) payment.
    // Credit payments are gated below, after the payment type is known.

    // Validate cart
    final validationError = saleProvider.validateCart();
    if (validationError != null) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(validationError)),
      );
      return;
    }

    // Check if already fully paid
    if (saleProvider.isFullyPaid) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Sale is already fully paid'),
          backgroundColor: AppColors.warning,
        ),
      );
      return;
    }

    // Show payment dialog with remaining amount due
    final amountDue = saleProvider.amountDue;
    final payment = await showDialog<SalePayment>(
      context: context,
      builder: (context) => PaymentDialog(
        total: amountDue,
        customer: saleProvider.selectedCustomer,
        maxAmount: amountDue, // Pass max amount to prevent overpayment
      ),
    );

    if (payment == null) return;

    // Credit (on-account) payments must be tied to a customer so the debt
    // can be tracked. Cash/card/other payments are allowed for walk-ins.
    if (payment.paymentType.toLowerCase().contains('credit') &&
        saleProvider.selectedCustomer == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Select a customer for credit payments'),
          backgroundColor: AppColors.warning,
        ),
      );
      _selectCustomer();
      return;
    }

    // Validate payment doesn't exceed amount due
    if (payment.amount > amountDue) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
              'Payment amount cannot exceed amount due (${amountDue.toStringAsFixed(0)} TSh)'),
          backgroundColor: AppColors.error,
        ),
      );
      return;
    }

    // Add payment to list
    saleProvider.addPayment(payment);

    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
              'Payment added: ${payment.paymentType} - ${payment.amount.toStringAsFixed(0)} TSh'),
          backgroundColor: AppColors.success,
          duration: const Duration(seconds: 2),
        ),
      );
    }
  }

  /// One-tap "Cash, full amount, complete" shortcut for the unpaid state --
  /// records a Cash payment for the full amount due (skipping the Payment
  /// dialog entirely, since cash is the common case here) and completes the
  /// sale through the normal _completeSale() validation/offline-queue path.
  Future<void> _quickCashComplete() async {
    final saleProvider = context.read<SaleProvider>();

    final validationError = saleProvider.validateCart();
    if (validationError != null) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(validationError)),
      );
      return;
    }

    if (!saleProvider.isFullyPaid) {
      saleProvider.addPayment(
        SalePayment(paymentType: 'Cash', amount: saleProvider.amountDue),
      );
    }

    await _completeSale();
  }

  Future<void> _completeSale() async {
    final saleProvider = context.read<SaleProvider>();

    // Walk-in allowed: a customer is required only for credit (on-account) sales.
    final hasCreditPayment = saleProvider.payments.any(
      (p) => p.paymentType.toLowerCase().contains('credit'),
    );
    if (hasCreditPayment && saleProvider.selectedCustomer == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Select a customer for credit sales'),
          backgroundColor: AppColors.warning,
        ),
      );
      return;
    }

    // Validate cart
    final validationError = saleProvider.validateCart();
    if (validationError != null) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(validationError)),
      );
      return;
    }

    // Validate payments
    if (!saleProvider.hasPayments) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Please add at least one payment'),
          backgroundColor: AppColors.warning,
        ),
      );
      return;
    }

    if (!saleProvider.isFullyPaid) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'Payment incomplete. Amount due: ${saleProvider.amountDue.toStringAsFixed(0)} TSh',
          ),
          backgroundColor: AppColors.warning,
        ),
      );
      return;
    }

    // Offline: stock and prices came from a cache that may be stale, but a
    // basic cash/credit sale can still be recorded and synced once back
    // online. NFC confirmation and NFC-wallet payments genuinely cannot --
    // both need a live call to verify the card/balance -- so those are
    // blocked here rather than silently skipped, which would let a credit
    // sale through without the confirmation the tenant requires for it.
    final isOffline = !context.read<ConnectivityProvider>().isOnline &&
        context.read<OfflineProvider>().canQueueOffline;
    final customerForOfflineCheck = saleProvider.selectedCustomer;
    final hasNfcCardPaymentOffline =
        saleProvider.payments.any((p) => p.paymentType == 'NFC Card');
    final needsNfcConfirmOffline = customerForOfflineCheck != null &&
        customerForOfflineCheck.nfcConfirmRequired &&
        hasCreditPayment &&
        !hasNfcCardPaymentOffline;
    if (isOffline && (hasNfcCardPaymentOffline || needsNfcConfirmOffline)) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
              'This sale needs an internet connection (NFC confirmation/payment). Connect and try again.'),
          backgroundColor: AppColors.warning,
        ),
      );
      return;
    }

    // Check if NFC confirmation is required for credit sales
    final customer = saleProvider.selectedCustomer;
    if (!isOffline && customer != null && customer.nfcConfirmRequired) {
      // Check if there's a credit payment
      final hasCreditPayment = saleProvider.payments.any(
        (p) => p.paymentType.toLowerCase().contains('credit'),
      );

      // Skip NFC confirmation if paying with NFC Card (card already used for payment)
      final hasNfcCardPayment = saleProvider.payments.any(
        (p) => p.paymentType == 'NFC Card',
      );

      if (hasCreditPayment && !hasNfcCardPayment) {
        // Get customer's NFC card
        final cardsResponse =
            await _apiService.getCustomerCards(customer.personId);
        if (!cardsResponse.isSuccess ||
            cardsResponse.data == null ||
            cardsResponse.data!.isEmpty) {
          if (mounted) {
            ScaffoldMessenger.of(context).showSnackBar(
              const SnackBar(
                content: Text(
                    'Customer has NFC confirmation required but no NFC card linked'),
                backgroundColor: AppColors.error,
              ),
            );
          }
          return;
        }

        final card = cardsResponse.data!.first;
        final creditAmount = saleProvider.payments
            .where((p) => p.paymentType.toLowerCase().contains('credit'))
            .fold<double>(0, (sum, p) => sum + p.amount);

        // Show NFC confirmation dialog
        final scanResult = await showDialog<NfcScanResult>(
          context: context,
          barrierDismissible: false,
          builder: (context) => NfcScanDialog(
            title: 'Confirm Credit Sale',
            subtitle:
                'Customer must scan NFC card to confirm credit purchase of TZS ${_currencyFormat.format(creditAmount)}',
            expectedCardUid: card.cardUid,
            lookupCustomer: false,
          ),
        );

        // Dialog returns null if cancelled, or result when correct card scanned
        if (scanResult == null || !mounted) return;

        // Record the confirmation
        await _apiService.confirmCreditSaleWithNfc(
          cardUid: card.cardUid,
          amount: creditAmount,
        );
      }
    }

    // Check if there's an NFC Card payment - require card scan to confirm
    final hasNfcCardPayment = saleProvider.payments.any(
      (p) => p.paymentType == 'NFC Card',
    );

    String? nfcCardUid; // Store the card UID for payment processing

    if (hasNfcCardPayment && customer != null) {
      final nfcPaymentAmount = saleProvider.payments
          .where((p) => p.paymentType == 'NFC Card')
          .fold<double>(0, (sum, p) => sum + p.amount);

      // Get customer's NFC card
      final cardsResponse =
          await _apiService.getCustomerCards(customer.personId);
      if (!cardsResponse.isSuccess ||
          cardsResponse.data == null ||
          cardsResponse.data!.isEmpty) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
              content: Text('Customer has no NFC card linked'),
              backgroundColor: AppColors.error,
            ),
          );
        }
        return;
      }

      final card = cardsResponse.data!.first;
      nfcCardUid = card.cardUid;

      // Show NFC confirmation dialog for payment
      final scanResult = await showDialog<NfcScanResult>(
        context: context,
        barrierDismissible: false,
        builder: (context) => NfcScanDialog(
          title: 'Confirm NFC Payment',
          subtitle:
              'Customer must scan NFC card to pay TZS ${_currencyFormat.format(nfcPaymentAmount)}',
          expectedCardUid: card.cardUid,
          lookupCustomer: false,
        ),
      );

      // Dialog only returns result when correct card is scanned
      // Returns null if user cancelled
      if (scanResult == null || !mounted) {
        return; // User cancelled
      }
    }

    // Create sale
    setState(() => _isProcessing = true);

    try {
      final sale = saleProvider.createSale();

      if (isOffline) {
        // No sale_id/receipt to print yet -- that only exists once this
        // reaches the server, so this stops at a plain confirmation rather
        // than the receipt dialog the online path shows below. Discount/
        // offer usage marking and NFC wallet deduction are skipped: both
        // need a live call and neither applies here (NFC payments were
        // already blocked above; one-time discounts/offers simply remain
        // usable until this sale syncs, same as any other locally-cached
        // state lagging the server by one outage).
        final localId = await context
            .read<OfflineProvider>()
            .createOfflineSaleFromModel(sale);
        setState(() => _isProcessing = false);
        if (!mounted) return;

        if (localId != null) {
          saleProvider.clearCart();
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
              content: Text(
                  'Sale saved offline. It will be sent automatically once you\'re back online.'),
              backgroundColor: AppColors.warning,
              duration: Duration(seconds: 5),
            ),
          );
        } else {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
              content: Text('Could not save the sale offline.'),
              backgroundColor: AppColors.error,
            ),
          );
        }
        return;
      }

      print('DEBUG: Creating sale with data: ${sale.toCreateJson()}');

      final response = await _apiService.createSale(sale);
      print(
          'DEBUG: API Response - Success: ${response.isSuccess}, Message: ${response.message}');

      // Print debug info
      if (response.data != null &&
          response.data!.toJson().containsKey('debug')) {
        print('DEBUG: Response contains debug info');
        print('DEBUG: Debug data: ${response.data!.toJson()['debug']}');
      }

      setState(() => _isProcessing = false);

      if (response.isSuccess) {
        // Process NFC Card payment - deduct from wallet
        double? nfcAmountUsed;
        double? nfcBalanceAfter;

        if (hasNfcCardPayment && nfcCardUid != null) {
          final nfcPaymentAmount = saleProvider.payments
              .where((p) => p.paymentType == 'NFC Card')
              .fold<double>(0, (sum, p) => sum + p.amount);

          final paymentResponse = await _apiService.payWithNfcCard(
            cardUid: nfcCardUid,
            amount: nfcPaymentAmount,
            saleId: response.data?.saleId,
            description: 'Sale payment',
          );

          if (!paymentResponse.isSuccess) {
            debugPrint(
                '⚠️ NFC wallet payment failed: ${paymentResponse.message}');
            // Note: Sale is already created, so we just log the warning
            // The backend should handle this case
          } else {
            debugPrint('✅ NFC wallet payment successful');
            nfcAmountUsed = nfcPaymentAmount;
            nfcBalanceAfter = paymentResponse.data?.balanceAfter;
          }
        }

        // Mark one-time discounts as used BEFORE clearing cart
        if (response.data?.saleId != null) {
          final saleId = response.data!.saleId!;
          debugPrint(
              'Sale completed: Marking discounts as used for sale_id=$saleId');
          await saleProvider.markDiscountsAsUsed(saleId);
          await saleProvider.markOffersAsRedeemed(saleId);
        }

        // Clear cart
        saleProvider.clearCart();

        // Show success message and ask about printing
        if (mounted && response.data != null) {
          _showSaleSuccessDialog(
            response.data!,
            nfcAmountUsed: nfcAmountUsed,
            nfcBalanceAfter: nfcBalanceAfter,
            nfcCardUid: nfcCardUid,
          );
        } else if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
              content: Text('Sale completed successfully!'),
              backgroundColor: AppColors.success,
            ),
          );
        }
      } else {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text('Error: ${response.message}'),
              backgroundColor: AppColors.error,
            ),
          );
        }
      }
    } catch (e, stackTrace) {
      setState(() => _isProcessing = false);
      print('DEBUG: Exception creating sale: $e');
      print('DEBUG: Stack trace: $stackTrace');

      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Error: $e'),
            backgroundColor: AppColors.error,
          ),
        );
      }
    }
  }

  // Quick action button for app bar (compact, light colors on dark background)
  Widget _buildAppBarButton(
      String label, IconData icon, Color color, VoidCallback onTap) {
    return Material(
      color: Colors.white.withOpacity(0.15),
      borderRadius: BorderRadius.circular(4),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(4),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 3),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, color: color, size: 11),
              const SizedBox(width: 2),
              Text(
                label,
                style: TextStyle(
                  color: color,
                  fontWeight: FontWeight.w600,
                  fontSize: 9,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  // Navigation methods for quick action buttons
  void _navigateToSheet(int sheetNumber) {
    if (sheetNumber == 1) {
      Navigator.push(
        context,
        MaterialPageRoute(builder: (_) => const SuspendedSheetScreen()),
      );
    } else if (sheetNumber == 2) {
      Navigator.push(
        context,
        MaterialPageRoute(builder: (_) => const SuspendedSheet2Screen()),
      );
    } else if (sheetNumber == 3) {
      Navigator.push(
        context,
        MaterialPageRoute(builder: (_) => const SuspendedSheet3Screen()),
      );
    } else {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Sheet $sheetNumber - Coming soon'),
          duration: const Duration(seconds: 2),
        ),
      );
    }
  }

  void _navigateToCustomerCare() {
    Navigator.push(
      context,
      MaterialPageRoute(builder: (context) => const CustomerCareScreen()),
    );
  }

  void _navigateToMapRoute() {
    Navigator.push(
      context,
      MaterialPageRoute(builder: (context) => const MapRouteScreen()),
    );
  }

  void _navigateToSummary() {
    Navigator.push(
      context,
      MaterialPageRoute(builder: (context) => const SuspendedSummaryScreen()),
    );
  }

  @override
  Widget build(BuildContext context) {
    final saleProvider = context.watch<SaleProvider>();
    final themeProvider = context.watch<ThemeProvider>();
    final locationProvider = context.watch<LocationProvider>();
    final isDark = themeProvider.isDarkMode;

    return Scaffold(
      backgroundColor: isDark ? AppColors.darkBackground : Colors.grey.shade50,
      appBar: null,
      body: _isLoading
          ? _buildSkeletonGrid(isDark)
          : Column(
              children: [
                // Toolbar row - Location and Sheet only
                Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                  decoration: BoxDecoration(
                    color: isDark ? AppColors.darkSurface : Colors.white,
                    boxShadow: [
                      BoxShadow(
                        color: Colors.black.withValues(alpha: 0.05),
                        blurRadius: 4,
                        offset: const Offset(0, 2),
                      ),
                    ],
                  ),
                  child: Row(
                    children: [
                      // Location dropdown
                      if (locationProvider.allowedLocations.isNotEmpty &&
                          locationProvider.selectedLocation != null)
                        Expanded(
                          child: PopupMenuButton<StockLocation>(
                            offset: const Offset(0, 40),
                            color: isDark ? AppColors.darkCard : Colors.white,
                            child: Container(
                              padding: const EdgeInsets.symmetric(
                                  horizontal: 12, vertical: 10),
                              decoration: BoxDecoration(
                                color: isDark
                                    ? AppColors.darkCard
                                    : Colors.grey.shade100,
                                borderRadius: BorderRadius.circular(8),
                                border: Border.all(
                                    color: isDark
                                        ? Colors.grey.shade700
                                        : Colors.grey.shade300),
                              ),
                              child: Row(
                                children: [
                                  Icon(Icons.store,
                                      size: 18,
                                      color: isDark
                                          ? Colors.white70
                                          : Colors.grey.shade600),
                                  const SizedBox(width: 8),
                                  Expanded(
                                    child: Text(
                                      locationProvider
                                          .selectedLocation!.locationName,
                                      style: TextStyle(
                                        fontSize: 14,
                                        fontWeight: FontWeight.w500,
                                        color: isDark
                                            ? Colors.white
                                            : Colors.black87,
                                      ),
                                      overflow: TextOverflow.ellipsis,
                                    ),
                                  ),
                                  Icon(Icons.keyboard_arrow_down,
                                      size: 20,
                                      color: isDark
                                          ? Colors.white70
                                          : Colors.grey.shade600),
                                ],
                              ),
                            ),
                            onSelected: (location) async {
                              await locationProvider.selectLocation(location);
                              _loadItems();
                            },
                            itemBuilder: (context) => locationProvider
                                .allowedLocations
                                .map((location) => PopupMenuItem<StockLocation>(
                                      value: location,
                                      child: Row(
                                        children: [
                                          Icon(
                                            location.locationId ==
                                                    locationProvider
                                                        .selectedLocation
                                                        ?.locationId
                                                ? Icons.check_circle
                                                : Icons.radio_button_unchecked,
                                            size: 18,
                                            color: location.locationId ==
                                                    locationProvider
                                                        .selectedLocation
                                                        ?.locationId
                                                ? AppColors.primary
                                                : Colors.grey,
                                          ),
                                          const SizedBox(width: 8),
                                          Text(
                                            location.locationName,
                                            style: TextStyle(
                                                fontSize: 14,
                                                color: isDark
                                                    ? Colors.white
                                                    : Colors.black87),
                                          ),
                                        ],
                                      ),
                                    ))
                                .toList(),
                          ),
                        ),
                      // Sheet button - Leruma only
                      if (ApiService.currentClient?.id == 'leruma') ...[
                        const SizedBox(width: 8),
                        GestureDetector(
                          onTap: () => _navigateToSheet(1),
                          child: Container(
                            padding: const EdgeInsets.symmetric(
                                horizontal: 16, vertical: 10),
                            decoration: BoxDecoration(
                              color: AppColors.primary,
                              borderRadius: BorderRadius.circular(8),
                            ),
                            child: const Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Icon(Icons.description,
                                    size: 18, color: Colors.white),
                                SizedBox(width: 6),
                                Text(
                                  'Sheet',
                                  style: TextStyle(
                                      fontSize: 14,
                                      fontWeight: FontWeight.w500,
                                      color: Colors.white),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ],
                      const SizedBox(width: 8),
                      Material(
                        color:
                            isDark ? AppColors.darkCard : Colors.grey.shade100,
                        borderRadius: BorderRadius.circular(8),
                        child: InkWell(
                          borderRadius: BorderRadius.circular(8),
                          onTap: () => Navigator.of(context).push(
                            MaterialPageRoute(
                                builder: (_) => const SalesHistoryScreen()),
                          ),
                          child: Container(
                            padding: const EdgeInsets.all(10),
                            decoration: BoxDecoration(
                              borderRadius: BorderRadius.circular(8),
                              border: Border.all(
                                  color: isDark
                                      ? Colors.grey.shade700
                                      : Colors.grey.shade300),
                            ),
                            child: Icon(Icons.history,
                                size: 18,
                                color: isDark
                                    ? Colors.white70
                                    : Colors.grey.shade600),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                // Customer selector - full width above search
                Padding(
                  padding: const EdgeInsets.fromLTRB(12, 8, 12, 0),
                  child: GestureDetector(
                    onTap: _selectCustomer,
                    child: Container(
                      width: double.infinity,
                      padding: const EdgeInsets.symmetric(
                          horizontal: 14, vertical: 12),
                      decoration: BoxDecoration(
                        color: saleProvider.selectedCustomer != null
                            ? (isDark ? AppColors.darkCard : Colors.white)
                            : AppColors.warning.withValues(alpha: 0.1),
                        borderRadius: BorderRadius.circular(10),
                        border: Border.all(
                          color: saleProvider.selectedCustomer != null
                              ? (isDark
                                  ? Colors.grey.shade700
                                  : Colors.grey.shade300)
                              : AppColors.warning,
                          width:
                              saleProvider.selectedCustomer != null ? 1 : 1.5,
                        ),
                      ),
                      child: Row(
                        children: [
                          Container(
                            padding: const EdgeInsets.all(8),
                            decoration: BoxDecoration(
                              color: saleProvider.selectedCustomer != null
                                  ? AppColors.primary.withValues(alpha: 0.1)
                                  : AppColors.warning.withValues(alpha: 0.15),
                              borderRadius: BorderRadius.circular(8),
                            ),
                            child: Icon(
                              saleProvider.selectedCustomer != null
                                  ? Icons.person
                                  : Icons.person_add,
                              size: 20,
                              color: saleProvider.selectedCustomer != null
                                  ? AppColors.primary
                                  : AppColors.warning,
                            ),
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  saleProvider.selectedCustomer != null
                                      ? 'Customer'
                                      : 'No Customer Selected',
                                  style: TextStyle(
                                    fontSize: 11,
                                    color: isDark
                                        ? Colors.grey.shade400
                                        : Colors.grey.shade600,
                                  ),
                                ),
                                const SizedBox(height: 2),
                                Text(
                                  saleProvider.selectedCustomer != null
                                      ? '${saleProvider.selectedCustomer!.firstName} ${saleProvider.selectedCustomer!.lastName}'
                                      : 'Tap to select customer',
                                  style: TextStyle(
                                    fontSize: 15,
                                    fontWeight: FontWeight.w600,
                                    color: saleProvider.selectedCustomer != null
                                        ? (isDark
                                            ? Colors.white
                                            : Colors.black87)
                                        : AppColors.warning,
                                  ),
                                ),
                              ],
                            ),
                          ),
                          Icon(
                            Icons.chevron_right,
                            color: isDark
                                ? Colors.grey.shade500
                                : Colors.grey.shade400,
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
                // Inline Cart Section - Leruma only (above search)
                if (ApiService.currentClient?.id == 'leruma')
                  Consumer<SaleProvider>(
                    builder: (context, saleProvider, child) {
                      if (!saleProvider.hasItems) {
                        return const SizedBox.shrink();
                      }
                      return Container(
                        margin: const EdgeInsets.fromLTRB(12, 4, 12, 4),
                        constraints: const BoxConstraints(maxHeight: 180),
                        decoration: BoxDecoration(
                          color: AppColors.primary.withValues(alpha: 0.08),
                          borderRadius: BorderRadius.circular(10),
                          border: Border.all(
                              color: AppColors.primary.withValues(alpha: 0.3)),
                        ),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            // Cart header
                            Padding(
                              padding: const EdgeInsets.all(10),
                              child: Row(
                                mainAxisAlignment:
                                    MainAxisAlignment.spaceBetween,
                                children: [
                                  Row(
                                    children: [
                                      Icon(Icons.shopping_cart,
                                          size: 18, color: AppColors.primary),
                                      const SizedBox(width: 8),
                                      Text(
                                        'Cart (${saleProvider.itemCount})',
                                        style: TextStyle(
                                            fontSize: 14,
                                            fontWeight: FontWeight.w600,
                                            color: isDark
                                                ? Colors.white
                                                : Colors.black87),
                                      ),
                                    ],
                                  ),
                                  Row(
                                    children: [
                                      Text(
                                        '${_currencyFormat.format(saleProvider.total)} TSh',
                                        style: TextStyle(
                                            fontSize: 15,
                                            fontWeight: FontWeight.bold,
                                            color: AppColors.primary),
                                      ),
                                      const SizedBox(width: 10),
                                      InkWell(
                                        onTap: () => saleProvider.clearCart(),
                                        child: Icon(Icons.delete_outline,
                                            size: 20, color: AppColors.error),
                                      ),
                                    ],
                                  ),
                                ],
                              ),
                            ),
                            // Cart items (scrollable list)
                            Flexible(
                              child: ListView.builder(
                                shrinkWrap: true,
                                padding:
                                    const EdgeInsets.fromLTRB(10, 0, 10, 10),
                                itemCount: saleProvider.cartItems.length,
                                itemBuilder: (context, idx) {
                                  final item = saleProvider.cartItems[idx];
                                  final discountLimit = item.discountLimit ?? 0;
                                  final hasOffer = saleProvider
                                      .hasQuantityOffer(item.itemId);
                                  final hasOneTimeDiscount = saleProvider
                                      .hasOneTimeDiscount(item.itemId);
                                  final hasPendingOTC = saleProvider
                                      .hasPendingOneTimeDiscount(item.itemId);
                                  final hasApprovedDiscount = saleProvider
                                      .hasApprovedDiscountRequest(item.itemId);
                                  final hasPendingApproved = saleProvider
                                      .hasPendingApprovedDiscount(item.itemId);

                                  return Container(
                                    margin: const EdgeInsets.only(bottom: 6),
                                    padding: const EdgeInsets.all(8),
                                    decoration: BoxDecoration(
                                      color: isDark
                                          ? AppColors.darkCard
                                          : Colors.white,
                                      borderRadius: BorderRadius.circular(8),
                                      border: Border.all(
                                        color: hasOneTimeDiscount ||
                                                hasApprovedDiscount ||
                                                (hasOffer &&
                                                    saleProvider
                                                            .getQuantityOffer(
                                                                item.itemId)!
                                                            .calculateReward(
                                                                item.quantity) >
                                                        0)
                                            ? AppColors.success
                                                .withValues(alpha: 0.5)
                                            : (isDark
                                                ? Colors.grey.shade700
                                                : Colors.grey.shade300),
                                      ),
                                    ),
                                    child: Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: [
                                        // Row 1: Name, qty controls, total, delete
                                        Row(
                                          children: [
                                            Expanded(
                                              child: Column(
                                                crossAxisAlignment:
                                                    CrossAxisAlignment.start,
                                                children: [
                                                  Text(item.itemName,
                                                      style: TextStyle(
                                                          fontSize: 13,
                                                          fontWeight:
                                                              FontWeight.w600,
                                                          color: isDark
                                                              ? Colors.white
                                                              : Colors.black87),
                                                      maxLines: 1,
                                                      overflow: TextOverflow
                                                          .ellipsis),
                                                  // Tapping the price overrides it for THIS sale's line item only
                                                  // (SaleProvider.updatePrice -- a plain cart-state change, never a
                                                  // network call) -- it never touches the item's catalog price, so
                                                  // it works the same with or without a connection.
                                                  InkWell(
                                                    onTap: () {
                                                      final controller =
                                                          TextEditingController(
                                                              text: item
                                                                  .unitPrice
                                                                  .toStringAsFixed(
                                                                      0));
                                                      showDialog(
                                                        context: context,
                                                        builder: (ctx) =>
                                                            AlertDialog(
                                                          backgroundColor:
                                                              isDark
                                                                  ? AppColors
                                                                      .darkCard
                                                                  : Colors
                                                                      .white,
                                                          title: Text(
                                                              'Price (this sale only)',
                                                              style: TextStyle(
                                                                  fontSize: 16,
                                                                  color: isDark
                                                                      ? Colors
                                                                          .white
                                                                      : Colors
                                                                          .black87)),
                                                          content: TextField(
                                                            controller:
                                                                controller,
                                                            keyboardType:
                                                                const TextInputType
                                                                    .numberWithOptions(
                                                                    decimal:
                                                                        true),
                                                            autofocus: true,
                                                            style: TextStyle(
                                                                color: isDark
                                                                    ? Colors
                                                                        .white
                                                                    : Colors
                                                                        .black87),
                                                            decoration:
                                                                InputDecoration(
                                                              border: OutlineInputBorder(
                                                                  borderRadius:
                                                                      BorderRadius
                                                                          .circular(
                                                                              8)),
                                                              suffixText: 'TSh',
                                                            ),
                                                          ),
                                                          actions: [
                                                            TextButton(
                                                                onPressed: () =>
                                                                    Navigator
                                                                        .pop(
                                                                            ctx),
                                                                child: const Text(
                                                                    'Cancel')),
                                                            ElevatedButton(
                                                              onPressed: () {
                                                                final price = double.tryParse(
                                                                        controller
                                                                            .text) ??
                                                                    item.unitPrice;
                                                                if (price >= 0)
                                                                  saleProvider
                                                                      .updatePrice(
                                                                          idx,
                                                                          price);
                                                                Navigator.pop(
                                                                    ctx);
                                                              },
                                                              child: const Text(
                                                                  'OK'),
                                                            ),
                                                          ],
                                                        ),
                                                      );
                                                    },
                                                    child: Row(
                                                      mainAxisSize:
                                                          MainAxisSize.min,
                                                      children: [
                                                        Text(
                                                            '@ ${_currencyFormat.format(item.unitPrice)} TSh',
                                                            style: TextStyle(
                                                                fontSize: 11,
                                                                color: isDark
                                                                    ? Colors
                                                                        .grey
                                                                        .shade400
                                                                    : Colors
                                                                        .grey
                                                                        .shade600)),
                                                        const SizedBox(
                                                            width: 3),
                                                        Icon(Icons.edit,
                                                            size: 11,
                                                            color: isDark
                                                                ? Colors.grey
                                                                    .shade500
                                                                : Colors.grey
                                                                    .shade500),
                                                      ],
                                                    ),
                                                  ),
                                                ],
                                              ),
                                            ),
                                            InkWell(
                                              onTap: saleProvider
                                                      .isQuantityLockedByApprovedDiscount(
                                                          item.itemId)
                                                  ? () => ScaffoldMessenger.of(
                                                          context)
                                                      .showSnackBar(const SnackBar(
                                                          content: Text(
                                                              'Quantity is locked by approved discount request'),
                                                          backgroundColor:
                                                              AppColors
                                                                  .warning))
                                                  : () => saleProvider
                                                      .decrementQuantity(idx),
                                              child: Container(
                                                padding:
                                                    const EdgeInsets.all(4),
                                                decoration: BoxDecoration(
                                                    color: saleProvider
                                                            .isQuantityLockedByApprovedDiscount(
                                                                item.itemId)
                                                        ? Colors.grey
                                                            .withValues(
                                                                alpha: 0.1)
                                                        : AppColors.error
                                                            .withValues(
                                                                alpha: 0.1),
                                                    borderRadius:
                                                        BorderRadius.circular(
                                                            4)),
                                                child: Icon(Icons.remove,
                                                    size: 16,
                                                    color: saleProvider
                                                            .isQuantityLockedByApprovedDiscount(
                                                                item.itemId)
                                                        ? Colors.grey
                                                        : AppColors.error),
                                              ),
                                            ),
                                            InkWell(
                                              onTap: saleProvider
                                                      .isQuantityLockedByApprovedDiscount(
                                                          item.itemId)
                                                  ? () => ScaffoldMessenger.of(
                                                          context)
                                                      .showSnackBar(const SnackBar(
                                                          content: Text(
                                                              'Quantity is locked by approved discount request'),
                                                          backgroundColor:
                                                              AppColors
                                                                  .warning))
                                                  : () {
                                                      final controller =
                                                          TextEditingController(
                                                              text: item
                                                                  .quantity
                                                                  .toStringAsFixed(
                                                                      0));
                                                      showDialog(
                                                        context: context,
                                                        builder: (ctx) =>
                                                            AlertDialog(
                                                          backgroundColor:
                                                              isDark
                                                                  ? AppColors
                                                                      .darkCard
                                                                  : Colors
                                                                      .white,
                                                          title: Text(
                                                              'Quantity',
                                                              style: TextStyle(
                                                                  fontSize: 16,
                                                                  color: isDark
                                                                      ? Colors
                                                                          .white
                                                                      : Colors
                                                                          .black87)),
                                                          content: TextField(
                                                              controller:
                                                                  controller,
                                                              keyboardType:
                                                                  TextInputType
                                                                      .number,
                                                              autofocus: true,
                                                              style: TextStyle(
                                                                  color: isDark
                                                                      ? Colors
                                                                          .white
                                                                      : Colors
                                                                          .black87),
                                                              decoration: InputDecoration(
                                                                  border: OutlineInputBorder(
                                                                      borderRadius:
                                                                          BorderRadius.circular(
                                                                              8)))),
                                                          actions: [
                                                            TextButton(
                                                                onPressed: () =>
                                                                    Navigator
                                                                        .pop(
                                                                            ctx),
                                                                child: const Text(
                                                                    'Cancel')),
                                                            ElevatedButton(
                                                                onPressed: () {
                                                                  final qty = double.tryParse(
                                                                          controller
                                                                              .text) ??
                                                                      item.quantity;
                                                                  if (qty > 0)
                                                                    saleProvider
                                                                        .updateQuantity(
                                                                            idx,
                                                                            qty);
                                                                  Navigator.pop(
                                                                      ctx);
                                                                },
                                                                child:
                                                                    const Text(
                                                                        'OK')),
                                                          ],
                                                        ),
                                                      );
                                                    },
                                              child: Container(
                                                constraints:
                                                    const BoxConstraints(
                                                        minWidth: 40),
                                                padding:
                                                    const EdgeInsets.symmetric(
                                                        horizontal: 8,
                                                        vertical: 4),
                                                margin:
                                                    const EdgeInsets.symmetric(
                                                        horizontal: 4),
                                                decoration: BoxDecoration(
                                                  color: saleProvider
                                                          .isQuantityLockedByApprovedDiscount(
                                                              item.itemId)
                                                      ? Colors.blue.withValues(
                                                          alpha: 0.08)
                                                      : (isDark
                                                          ? Colors.grey.shade800
                                                          : Colors
                                                              .grey.shade100),
                                                  borderRadius:
                                                      BorderRadius.circular(4),
                                                  border: Border.all(
                                                      color: saleProvider
                                                              .isQuantityLockedByApprovedDiscount(
                                                                  item.itemId)
                                                          ? Colors.blue.shade300
                                                          : (isDark
                                                              ? Colors
                                                                  .grey.shade600
                                                              : Colors.grey
                                                                  .shade300)),
                                                ),
                                                child: Row(
                                                  mainAxisSize:
                                                      MainAxisSize.min,
                                                  children: [
                                                    if (saleProvider
                                                        .isQuantityLockedByApprovedDiscount(
                                                            item.itemId))
                                                      Padding(
                                                          padding:
                                                              const EdgeInsets
                                                                  .only(
                                                                  right: 3),
                                                          child: Icon(
                                                              Icons.lock,
                                                              size: 10,
                                                              color: Colors.blue
                                                                  .shade400)),
                                                    Text(
                                                        item.quantity
                                                            .toStringAsFixed(0),
                                                        textAlign:
                                                            TextAlign.center,
                                                        style: TextStyle(
                                                            fontSize: 14,
                                                            fontWeight:
                                                                FontWeight.bold,
                                                            color: isDark
                                                                ? Colors.white
                                                                : Colors
                                                                    .black87)),
                                                  ],
                                                ),
                                              ),
                                            ),
                                            InkWell(
                                              onTap: saleProvider
                                                      .isQuantityLockedByApprovedDiscount(
                                                          item.itemId)
                                                  ? () => ScaffoldMessenger.of(
                                                          context)
                                                      .showSnackBar(const SnackBar(
                                                          content: Text(
                                                              'Quantity is locked by approved discount request'),
                                                          backgroundColor:
                                                              AppColors
                                                                  .warning))
                                                  : () => saleProvider
                                                      .incrementQuantity(idx),
                                              child: Container(
                                                  padding:
                                                      const EdgeInsets.all(4),
                                                  decoration: BoxDecoration(
                                                      color: saleProvider.isQuantityLockedByApprovedDiscount(item.itemId)
                                                          ? Colors.grey
                                                              .withValues(
                                                                  alpha: 0.1)
                                                          : AppColors.success
                                                              .withValues(
                                                                  alpha: 0.1),
                                                      borderRadius:
                                                          BorderRadius.circular(
                                                              4)),
                                                  child: Icon(Icons.add,
                                                      size: 16,
                                                      color: saleProvider
                                                              .isQuantityLockedByApprovedDiscount(item.itemId)
                                                          ? Colors.grey
                                                          : AppColors.success)),
                                            ),
                                            const SizedBox(width: 8),
                                            SizedBox(
                                                width: 60,
                                                child: Text(
                                                    '${_currencyFormat.format(item.calculateTotal())}',
                                                    textAlign: TextAlign.right,
                                                    style: TextStyle(
                                                        fontSize: 12,
                                                        fontWeight:
                                                            FontWeight.w600,
                                                        color: isDark
                                                            ? Colors.white
                                                            : Colors.black87))),
                                            InkWell(
                                                onTap: () => saleProvider
                                                    .removeItem(idx),
                                                child: Padding(
                                                    padding:
                                                        const EdgeInsets.all(4),
                                                    child: Icon(Icons.close,
                                                        size: 16,
                                                        color:
                                                            AppColors.error))),
                                          ],
                                        ),
                                        // Row 2: Discount + Offer badges
                                        if (discountLimit > 0 ||
                                            hasOffer ||
                                            hasOneTimeDiscount ||
                                            hasPendingOTC ||
                                            hasApprovedDiscount ||
                                            hasPendingApproved)
                                          Padding(
                                            padding:
                                                const EdgeInsets.only(top: 6),
                                            child: Wrap(
                                              spacing: 6,
                                              runSpacing: 4,
                                              children: [
                                                if (discountLimit > 0)
                                                  InkWell(
                                                    onTap: () {
                                                      final discPerItem =
                                                          item.discount > 0
                                                              ? (item.discount /
                                                                  item.quantity)
                                                              : 0;
                                                      final controller =
                                                          TextEditingController(
                                                              text: discPerItem >
                                                                      0
                                                                  ? discPerItem
                                                                      .toStringAsFixed(
                                                                          0)
                                                                  : '');
                                                      showDialog(
                                                        context: context,
                                                        builder: (ctx) =>
                                                            AlertDialog(
                                                          backgroundColor:
                                                              isDark
                                                                  ? AppColors
                                                                      .darkCard
                                                                  : Colors
                                                                      .white,
                                                          title: Text(
                                                              'Discount per item',
                                                              style: TextStyle(
                                                                  fontSize: 16,
                                                                  color: isDark
                                                                      ? Colors
                                                                          .white
                                                                      : Colors
                                                                          .black87)),
                                                          content: Column(
                                                              mainAxisSize:
                                                                  MainAxisSize
                                                                      .min,
                                                              children: [
                                                                Text(
                                                                    'Max: ${_currencyFormat.format(discountLimit)} TSh',
                                                                    style: TextStyle(
                                                                        fontSize:
                                                                            12,
                                                                        color: AppColors
                                                                            .warning)),
                                                                const SizedBox(
                                                                    height: 8),
                                                                TextField(
                                                                    controller:
                                                                        controller,
                                                                    keyboardType:
                                                                        TextInputType
                                                                            .number,
                                                                    autofocus:
                                                                        true,
                                                                    style: TextStyle(
                                                                        color: isDark
                                                                            ? Colors
                                                                                .white
                                                                            : Colors
                                                                                .black87),
                                                                    decoration: InputDecoration(
                                                                        labelText:
                                                                            'Discount (TSh)',
                                                                        border: OutlineInputBorder(
                                                                            borderRadius:
                                                                                BorderRadius.circular(8))))
                                                              ]),
                                                          actions: [
                                                            TextButton(
                                                                onPressed: () =>
                                                                    Navigator
                                                                        .pop(
                                                                            ctx),
                                                                child: const Text(
                                                                    'Cancel')),
                                                            ElevatedButton(
                                                                onPressed: () {
                                                                  var disc =
                                                                      double.tryParse(
                                                                              controller.text) ??
                                                                          0;
                                                                  if (disc >
                                                                      discountLimit)
                                                                    disc = discountLimit
                                                                        .toDouble();
                                                                  saleProvider.updateDiscount(
                                                                      idx,
                                                                      disc *
                                                                          item
                                                                              .quantity,
                                                                      discountType:
                                                                          1);
                                                                  Navigator.pop(
                                                                      ctx);
                                                                },
                                                                child:
                                                                    const Text(
                                                                        'Apply'))
                                                          ],
                                                        ),
                                                      );
                                                    },
                                                    child: Container(
                                                      padding: const EdgeInsets
                                                          .symmetric(
                                                          horizontal: 8,
                                                          vertical: 4),
                                                      decoration: BoxDecoration(
                                                          color: item.discount > 0
                                                              ? AppColors.warning
                                                                  .withValues(
                                                                      alpha:
                                                                          0.15)
                                                              : (isDark
                                                                  ? Colors.grey
                                                                      .shade800
                                                                  : Colors.grey
                                                                      .shade200),
                                                          borderRadius:
                                                              BorderRadius
                                                                  .circular(4),
                                                          border: Border.all(
                                                              color: item.discount > 0
                                                                  ? AppColors
                                                                      .warning
                                                                  : Colors
                                                                      .transparent)),
                                                      child: Row(
                                                          mainAxisSize:
                                                              MainAxisSize.min,
                                                          children: [
                                                            Icon(Icons.discount,
                                                                size: 12,
                                                                color: item.discount >
                                                                        0
                                                                    ? AppColors
                                                                        .warning
                                                                    : Colors
                                                                        .grey),
                                                            const SizedBox(
                                                                width: 4),
                                                            Text(
                                                                item.discount > 0
                                                                    ? '-${_currencyFormat.format(item.discount)}'
                                                                    : 'Disc',
                                                                style: TextStyle(
                                                                    fontSize:
                                                                        10,
                                                                    fontWeight:
                                                                        FontWeight
                                                                            .w600,
                                                                    color: item.discount >
                                                                            0
                                                                        ? AppColors
                                                                            .warning
                                                                        : Colors
                                                                            .grey))
                                                          ]),
                                                    ),
                                                  ),
                                                if (hasOneTimeDiscount)
                                                  Container(
                                                      padding: const EdgeInsets
                                                          .symmetric(
                                                          horizontal: 8,
                                                          vertical: 4),
                                                      decoration: BoxDecoration(
                                                          color: AppColors
                                                              .success
                                                              .withValues(
                                                                  alpha: 0.15),
                                                          borderRadius:
                                                              BorderRadius
                                                                  .circular(4)),
                                                      child: Row(
                                                          mainAxisSize:
                                                              MainAxisSize.min,
                                                          children: [
                                                            Icon(
                                                                Icons
                                                                    .local_offer,
                                                                size: 12,
                                                                color: AppColors
                                                                    .success),
                                                            const SizedBox(
                                                                width: 4),
                                                            Text('OTC',
                                                                style: TextStyle(
                                                                    fontSize:
                                                                        10,
                                                                    fontWeight:
                                                                        FontWeight
                                                                            .w600,
                                                                    color: AppColors
                                                                        .success))
                                                          ])),
                                                if (hasPendingOTC &&
                                                    !hasOneTimeDiscount)
                                                  Container(
                                                      padding: const EdgeInsets
                                                          .symmetric(
                                                          horizontal: 8,
                                                          vertical: 4),
                                                      decoration: BoxDecoration(
                                                          color: AppColors
                                                              .warning
                                                              .withValues(
                                                                  alpha: 0.15),
                                                          borderRadius:
                                                              BorderRadius
                                                                  .circular(4)),
                                                      child: Row(
                                                          mainAxisSize:
                                                              MainAxisSize.min,
                                                          children: [
                                                            Icon(
                                                                Icons
                                                                    .local_offer_outlined,
                                                                size: 12,
                                                                color: AppColors
                                                                    .warning),
                                                            const SizedBox(
                                                                width: 4),
                                                            Text(
                                                                'OTC: ${saleProvider.getOneTimeDiscountRequiredQty(item.itemId)?.toStringAsFixed(0) ?? "?"}',
                                                                style: TextStyle(
                                                                    fontSize:
                                                                        10,
                                                                    fontWeight:
                                                                        FontWeight
                                                                            .w600,
                                                                    color: AppColors
                                                                        .warning))
                                                          ])),
                                                if (hasApprovedDiscount)
                                                  Container(
                                                      padding: const EdgeInsets
                                                          .symmetric(
                                                          horizontal: 8,
                                                          vertical: 4),
                                                      decoration: BoxDecoration(
                                                          color: Colors.blue
                                                              .withValues(
                                                                  alpha: 0.15),
                                                          borderRadius:
                                                              BorderRadius
                                                                  .circular(4)),
                                                      child: Row(
                                                          mainAxisSize:
                                                              MainAxisSize.min,
                                                          children: [
                                                            Icon(Icons.verified,
                                                                size: 12,
                                                                color: Colors
                                                                    .blue),
                                                            const SizedBox(
                                                                width: 4),
                                                            Text('Approved',
                                                                style: TextStyle(
                                                                    fontSize:
                                                                        10,
                                                                    fontWeight:
                                                                        FontWeight
                                                                            .w600,
                                                                    color: Colors
                                                                        .blue))
                                                          ])),
                                                if (hasPendingApproved &&
                                                    !hasApprovedDiscount)
                                                  Builder(builder: (context) {
                                                    final req = saleProvider
                                                        .getApprovedDiscountRequest(
                                                            item.itemId);
                                                    return Container(
                                                        padding:
                                                            const EdgeInsets
                                                                .symmetric(
                                                                horizontal: 8,
                                                                vertical: 4),
                                                        decoration: BoxDecoration(
                                                            color: Colors.blue
                                                                .withValues(
                                                                    alpha: 0.1),
                                                            borderRadius:
                                                                BorderRadius
                                                                    .circular(
                                                                        4)),
                                                        child: Row(
                                                            mainAxisSize:
                                                                MainAxisSize
                                                                    .min,
                                                            children: [
                                                              Icon(
                                                                  Icons
                                                                      .verified_outlined,
                                                                  size: 12,
                                                                  color: Colors
                                                                      .blue
                                                                      .shade300),
                                                              const SizedBox(
                                                                  width: 4),
                                                              Text(
                                                                  'Approved: ${req?.quantity?.toStringAsFixed(0) ?? "?"}',
                                                                  style: TextStyle(
                                                                      fontSize:
                                                                          10,
                                                                      fontWeight:
                                                                          FontWeight
                                                                              .w600,
                                                                      color: Colors
                                                                          .blue
                                                                          .shade300))
                                                            ]));
                                                  }),
                                                if (hasOffer)
                                                  Builder(builder: (context) {
                                                    final offer = saleProvider
                                                        .getQuantityOffer(
                                                            item.itemId)!;
                                                    final freeQty =
                                                        offer.calculateReward(
                                                            item.quantity);
                                                    final isEligible =
                                                        freeQty > 0;
                                                    return Container(
                                                        padding:
                                                            const EdgeInsets
                                                                .symmetric(
                                                                horizontal: 8,
                                                                vertical: 4),
                                                        decoration: BoxDecoration(
                                                            color: isEligible
                                                                ? AppColors
                                                                    .success
                                                                    .withValues(
                                                                        alpha:
                                                                            0.15)
                                                                : AppColors
                                                                    .primary
                                                                    .withValues(
                                                                        alpha:
                                                                            0.1),
                                                            borderRadius:
                                                                BorderRadius
                                                                    .circular(
                                                                        4)),
                                                        child: Row(
                                                            mainAxisSize:
                                                                MainAxisSize
                                                                    .min,
                                                            children: [
                                                              Icon(
                                                                  isEligible
                                                                      ? Icons
                                                                          .card_giftcard
                                                                      : Icons
                                                                          .card_giftcard_outlined,
                                                                  size: 12,
                                                                  color: isEligible
                                                                      ? AppColors
                                                                          .success
                                                                      : AppColors
                                                                          .primary),
                                                              const SizedBox(
                                                                  width: 4),
                                                              Text(
                                                                  isEligible
                                                                      ? '+${freeQty.toStringAsFixed(0)} FREE'
                                                                      : 'Buy ${offer.purchaseQuantity.toStringAsFixed(0)}',
                                                                  style: TextStyle(
                                                                      fontSize:
                                                                          10,
                                                                      fontWeight:
                                                                          FontWeight
                                                                              .w600,
                                                                      color: isEligible
                                                                          ? AppColors
                                                                              .success
                                                                          : AppColors
                                                                              .primary))
                                                            ]));
                                                  }),
                                              ],
                                            ),
                                          ),
                                      ],
                                    ),
                                  );
                                },
                              ),
                            ),
                          ],
                        ),
                      );
                    },
                  ),

                // Search bar - always enabled. Walk-in sales are allowed; a
                // customer is enforced only for credit payments at checkout.
                Padding(
                  padding: const EdgeInsets.fromLTRB(12, 8, 12, 8),
                  child: Container(
                    decoration: BoxDecoration(
                      color: isDark ? AppColors.darkCard : Colors.white,
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(color: AppColors.primary, width: 1.5),
                      boxShadow: [
                        BoxShadow(
                          color: AppColors.primary.withValues(alpha: 0.15),
                          blurRadius: 8,
                          offset: const Offset(0, 2),
                        ),
                      ],
                    ),
                    child: TextField(
                      controller: _searchController,
                      style: TextStyle(
                        fontSize: 16,
                        color: isDark ? Colors.white : Colors.black87,
                      ),
                      decoration: InputDecoration(
                        hintText: 'Search items by name or barcode...',
                        hintStyle: TextStyle(
                          fontSize: 15,
                          color: isDark
                              ? Colors.grey.shade400
                              : Colors.grey.shade500,
                        ),
                        prefixIcon: Container(
                          padding: const EdgeInsets.all(12),
                          child: const Icon(
                            Icons.search_rounded,
                            size: 24,
                            color: AppColors.primary,
                          ),
                        ),
                        suffixIcon: _searchController.text.isNotEmpty
                            ? IconButton(
                                icon: Icon(Icons.clear_rounded,
                                    color: isDark
                                        ? Colors.grey.shade300
                                        : Colors.grey.shade600),
                                onPressed: () {
                                  _searchController.clear();
                                  _filterItems('');
                                },
                              )
                            : Container(
                                padding: const EdgeInsets.only(right: 8),
                                child: Icon(
                                  Icons.qr_code_scanner_rounded,
                                  size: 22,
                                  color: isDark
                                      ? Colors.grey.shade400
                                      : Colors.grey.shade500,
                                ),
                              ),
                        filled: true,
                        fillColor: Colors.transparent,
                        contentPadding: const EdgeInsets.symmetric(
                            horizontal: 16, vertical: 14),
                        border: InputBorder.none,
                        enabledBorder: InputBorder.none,
                        focusedBorder: InputBorder.none,
                        disabledBorder: InputBorder.none,
                      ),
                      onChanged: _filterItems,
                    ),
                  ),
                ),

                // Search Results only
                Expanded(
                  child: Consumer<LocationProvider>(
                    builder: (context, locationProvider, child) {
                      return ListView.builder(
                        itemCount: _filteredItems.length,
                        itemBuilder: (context, index) {
                          final item = _filteredItems[index];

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
                          } else {
                            stockQty = item.quantity ?? 0;
                            locationName = 'Total';
                          }

                          // Stock reads as a plain fact at a glance, not a
                          // sentence to parse mid-sale: a quiet dot + count,
                          // tinted so "out" and "low" are obvious without
                          // reading the number.
                          final isOut = stockQty <= 0;
                          final isLow = !isOut && stockQty < 5;
                          final stockColor = isOut
                              ? AppColors.error
                              : isLow
                                  ? AppColors.warning
                                  : (isDark
                                      ? Colors.grey.shade500
                                      : Colors.grey.shade600);

                          return Card(
                            margin: const EdgeInsets.symmetric(
                                horizontal: 12, vertical: 4),
                            color: isDark ? AppColors.darkCard : Colors.white,
                            elevation: isDark ? 2 : 1,
                            clipBehavior: Clip.antiAlias,
                            child: InkWell(
                              onTap: isOut ? null : () => _addItemToCart(item),
                              child: Padding(
                                padding:
                                    const EdgeInsets.fromLTRB(14, 12, 10, 12),
                                child: Row(
                                  children: [
                                    Expanded(
                                      child: Column(
                                        crossAxisAlignment:
                                            CrossAxisAlignment.start,
                                        children: [
                                          Row(
                                            children: [
                                              if (item.isVerified) ...[
                                                const Icon(Icons.verified,
                                                    size: 14,
                                                    color: AppColors.success),
                                                const SizedBox(width: 4),
                                              ],
                                              Flexible(
                                                child: Text(
                                                  item.name,
                                                  overflow:
                                                      TextOverflow.ellipsis,
                                                  maxLines: 2,
                                                  style: TextStyle(
                                                    color: isDark
                                                        ? Colors.white
                                                        : Colors.black87,
                                                    fontWeight: FontWeight.w600,
                                                    fontSize: 15,
                                                  ),
                                                ),
                                              ),
                                            ],
                                          ),
                                          const SizedBox(height: 4),
                                          Row(
                                            children: [
                                              Container(
                                                width: 6,
                                                height: 6,
                                                decoration: BoxDecoration(
                                                    color: stockColor,
                                                    shape: BoxShape.circle),
                                              ),
                                              const SizedBox(width: 5),
                                              Text(
                                                isOut
                                                    ? 'Out of stock'
                                                    : '${stockQty.toStringAsFixed(0)} in stock · $locationName',
                                                style: TextStyle(
                                                  color: stockColor,
                                                  fontSize: 12,
                                                  fontWeight: isOut || isLow
                                                      ? FontWeight.w600
                                                      : FontWeight.normal,
                                                ),
                                              ),
                                            ],
                                          ),
                                        ],
                                      ),
                                    ),
                                    const SizedBox(width: 10),
                                    Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.end,
                                      children: [
                                        Text(
                                          _currencyFormat
                                              .format(item.unitPrice),
                                          style: TextStyle(
                                            fontSize: 17,
                                            fontWeight: FontWeight.bold,
                                            fontFeatures: const [
                                              FontFeature.tabularFigures()
                                            ],
                                            color: isDark
                                                ? AppColors.primary
                                                    .withValues(alpha: 0.9)
                                                : AppColors.primary,
                                          ),
                                        ),
                                        const SizedBox(height: 6),
                                        Container(
                                          width: 34,
                                          height: 34,
                                          decoration: BoxDecoration(
                                            color: isOut
                                                ? Colors.grey.shade400
                                                : AppColors.primary,
                                            shape: BoxShape.circle,
                                          ),
                                          child: const Icon(Icons.add,
                                              color: Colors.white, size: 20),
                                        ),
                                      ],
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          );
                        },
                      );
                    },
                  ),
                ),

                // Cart summary and payments
                Consumer<SaleProvider>(
                  builder: (context, saleProvider, child) {
                    if (!saleProvider.hasItems) {
                      return const SizedBox.shrink();
                    }

                    final isLeruma = ApiService.currentClient?.id == 'leruma';

                    return Container(
                      decoration: BoxDecoration(
                        color: isDark ? AppColors.darkCard : Colors.white,
                        boxShadow: [
                          BoxShadow(
                            color: Colors.black
                                .withValues(alpha: isDark ? 0.3 : 0.1),
                            blurRadius: 4,
                            offset: const Offset(0, -2),
                          ),
                        ],
                      ),
                      // Extra bottom padding to account for curved navigation bar
                      padding: const EdgeInsets.fromLTRB(12, 12, 12, 90),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          // Total and items count - hide for Leruma (shown in cart above)
                          if (!isLeruma)
                            Row(
                              mainAxisAlignment: MainAxisAlignment.spaceBetween,
                              children: [
                                Text(
                                  '${saleProvider.itemCount} items',
                                  style: TextStyle(
                                    fontSize: 16,
                                    fontWeight: FontWeight.w500,
                                    color:
                                        isDark ? Colors.white : Colors.black87,
                                  ),
                                ),
                                Text(
                                  '${_currencyFormat.format(saleProvider.total)} TSh',
                                  style: TextStyle(
                                    fontSize: 20,
                                    fontWeight: FontWeight.bold,
                                    color: isDark
                                        ? AppColors.primary
                                            .withValues(alpha: 0.9)
                                        : AppColors.primary,
                                  ),
                                ),
                              ],
                            ),

                          // Payment list (if any)
                          if (saleProvider.hasPayments) ...[
                            if (!isLeruma) const SizedBox(height: 12),
                            if (!isLeruma)
                              Divider(
                                  color: isDark
                                      ? Colors.grey.shade700
                                      : Colors.grey.shade300),
                            const SizedBox(height: 8),
                            Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Row(
                                  mainAxisAlignment:
                                      MainAxisAlignment.spaceBetween,
                                  children: [
                                    Text(
                                      'Payments',
                                      style: TextStyle(
                                        fontSize: 14,
                                        fontWeight: FontWeight.w600,
                                        color: isDark
                                            ? Colors.white
                                            : Colors.black87,
                                      ),
                                    ),
                                    Text(
                                      '${_currencyFormat.format(saleProvider.totalPayments)} TSh',
                                      style: const TextStyle(
                                        fontSize: 14,
                                        fontWeight: FontWeight.w600,
                                        color: AppColors.success,
                                      ),
                                    ),
                                  ],
                                ),
                                const SizedBox(height: 8),
                                ...saleProvider.payments
                                    .asMap()
                                    .entries
                                    .map((entry) {
                                  final index = entry.key;
                                  final payment = entry.value;
                                  return Padding(
                                    padding:
                                        const EdgeInsets.symmetric(vertical: 4),
                                    child: Row(
                                      mainAxisAlignment:
                                          MainAxisAlignment.spaceBetween,
                                      children: [
                                        Text(
                                          payment.paymentType,
                                          style: TextStyle(
                                            fontSize: 13,
                                            color: isDark
                                                ? Colors.grey.shade300
                                                : Colors.grey[700],
                                          ),
                                        ),
                                        Row(
                                          children: [
                                            Text(
                                              '${_currencyFormat.format(payment.amount)} TSh',
                                              style: TextStyle(
                                                fontSize: 13,
                                                color: isDark
                                                    ? Colors.grey.shade300
                                                    : Colors.grey[700],
                                              ),
                                            ),
                                            const SizedBox(width: 8),
                                            InkWell(
                                              onTap: () => saleProvider
                                                  .removePayment(index),
                                              child: const Icon(
                                                Icons.delete_outline,
                                                size: 18,
                                                color: AppColors.error,
                                              ),
                                            ),
                                          ],
                                        ),
                                      ],
                                    ),
                                  );
                                }).toList(),
                                const SizedBox(height: 8),
                                Divider(
                                    color: isDark
                                        ? Colors.grey.shade700
                                        : Colors.grey.shade300),
                                const SizedBox(height: 8),
                                Row(
                                  mainAxisAlignment:
                                      MainAxisAlignment.spaceBetween,
                                  children: [
                                    Text(
                                      'Amount Due',
                                      style: TextStyle(
                                        fontSize: 16,
                                        fontWeight: FontWeight.bold,
                                        color: isDark
                                            ? Colors.white
                                            : Colors.black87,
                                      ),
                                    ),
                                    Text(
                                      '${_currencyFormat.format(saleProvider.amountDue)} TSh',
                                      style: TextStyle(
                                        fontSize: 18,
                                        fontWeight: FontWeight.bold,
                                        color: saleProvider.isFullyPaid
                                            ? AppColors.success
                                            : AppColors.error,
                                      ),
                                    ),
                                  ],
                                ),
                              ],
                            ),
                          ],

                          if (!isLeruma) const SizedBox(height: 12),
                          // Action buttons - Compact layout
                          Column(
                            children: [
                              // Row 1: View Cart and Suspend - hide View Cart for Leruma
                              Row(
                                children: [
                                  if (!isLeruma) ...[
                                    Expanded(
                                      flex: 3,
                                      child: SizedBox(
                                        height: 44,
                                        child: OutlinedButton.icon(
                                          onPressed: () {
                                            Navigator.push(
                                              context,
                                              MaterialPageRoute(
                                                builder: (_) =>
                                                    const CartScreen(),
                                              ),
                                            );
                                          },
                                          icon: const Icon(Icons.shopping_cart,
                                              size: 18),
                                          label: const Text(
                                            'View Cart',
                                            style: TextStyle(
                                                fontSize: 14,
                                                fontWeight: FontWeight.w600),
                                          ),
                                          style: OutlinedButton.styleFrom(
                                            side: BorderSide(
                                                color: AppColors.primary,
                                                width: 1.5),
                                            foregroundColor: AppColors.primary,
                                          ),
                                        ),
                                      ),
                                    ),
                                    const SizedBox(width: 8),
                                  ],
                                  // Suspend button - requires permission
                                  Expanded(
                                    flex: isLeruma ? 1 : 2,
                                    child: PermissionWrapper(
                                      permissionId:
                                          PermissionIds.salesSuspended,
                                      child: SizedBox(
                                        height: 44,
                                        child: OutlinedButton.icon(
                                          onPressed: _isProcessing
                                              ? null
                                              : _suspendSale,
                                          icon: const Icon(
                                              Icons.pause_circle_outline,
                                              size: 18),
                                          label: const Text(
                                            'Suspend',
                                            style: TextStyle(
                                                fontSize: 13,
                                                fontWeight: FontWeight.w600),
                                          ),
                                          style: OutlinedButton.styleFrom(
                                            foregroundColor: AppColors.warning,
                                            side: BorderSide(
                                                color: AppColors.warning,
                                                width: 1.5),
                                          ),
                                        ),
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                              const SizedBox(height: 8),
                              // Row 2: Add Payment and Complete Sale
                              Row(
                                children: [
                                  // Add Payment button - disabled when fully paid
                                  Expanded(
                                    child: SizedBox(
                                      height: 48,
                                      child: ElevatedButton.icon(
                                        onPressed: (_isProcessing ||
                                                saleProvider.isFullyPaid)
                                            ? null
                                            : _addPayment,
                                        icon: const Icon(Icons.add_card,
                                            size: 20),
                                        label: const Text(
                                          'Add Payment',
                                          style: TextStyle(
                                              fontSize: 15,
                                              fontWeight: FontWeight.bold),
                                        ),
                                        style: ElevatedButton.styleFrom(
                                          backgroundColor:
                                              saleProvider.isFullyPaid
                                                  ? Colors.grey
                                                  : AppColors.primary,
                                          foregroundColor: Colors.white,
                                          elevation:
                                              saleProvider.isFullyPaid ? 0 : 2,
                                        ),
                                      ),
                                    ),
                                  ),
                                  const SizedBox(width: 8),
                                  // Complete Sale button -- while unpaid,
                                  // this slot is a one-tap "Cash, full
                                  // amount, complete" shortcut instead of a
                                  // greyed-out dead button, since most sales
                                  // here are cash and Add Payment -> Add
                                  // Payment -> Complete was one tap too many
                                  // for the common case.
                                  Expanded(
                                    child: SizedBox(
                                      height: 48,
                                      child: ElevatedButton.icon(
                                        onPressed: _isProcessing
                                            ? null
                                            : saleProvider.isFullyPaid
                                                ? _completeSale
                                                : _quickCashComplete,
                                        icon: _isProcessing
                                            ? const SizedBox(
                                                width: 18,
                                                height: 18,
                                                child:
                                                    CircularProgressIndicator(
                                                  strokeWidth: 2,
                                                  color: Colors.white,
                                                ),
                                              )
                                            : Icon(
                                                saleProvider.isFullyPaid
                                                    ? Icons.check_circle
                                                    : Icons.payments,
                                                size: 20,
                                              ),
                                        label: Text(
                                          saleProvider.isFullyPaid
                                              ? 'Complete'
                                              : 'Cash',
                                          style: const TextStyle(
                                              fontSize: 15,
                                              fontWeight: FontWeight.bold),
                                        ),
                                        style: ElevatedButton.styleFrom(
                                          backgroundColor: AppColors.success,
                                          foregroundColor: Colors.white,
                                          elevation: 2,
                                        ),
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            ],
                          ),
                        ],
                      ),
                    );
                  },
                ),
              ],
            ),
      // Bottom navigation is now handled by MainNavigation
    );
  }

  Widget _buildSkeletonGrid(bool isDark) {
    return Column(
      children: [
        // Search bar skeleton
        Padding(
          padding: const EdgeInsets.all(16.0),
          child: SkeletonLoader(
            width: double.infinity,
            height: 48,
            borderRadius: 12,
            isDark: isDark,
          ),
        ),
        // Items grid skeleton
        Expanded(
          child: GridView.builder(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
              crossAxisCount: 3,
              childAspectRatio: 0.85,
              crossAxisSpacing: 8,
              mainAxisSpacing: 8,
            ),
            itemCount: 12,
            itemBuilder: (context, index) => _buildSkeletonItemCard(isDark),
          ),
        ),
      ],
    );
  }

  Widget _buildSkeletonItemCard(bool isDark) {
    return Card(
      color: isDark ? AppColors.darkCard : Colors.white,
      child: Padding(
        padding: const EdgeInsets.all(8),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            SkeletonLoader(
                width: 50, height: 50, borderRadius: 8, isDark: isDark),
            const SizedBox(height: 8),
            SkeletonLoader(width: 60, height: 12, isDark: isDark),
            const SizedBox(height: 4),
            SkeletonLoader(width: 40, height: 14, isDark: isDark),
          ],
        ),
      ),
    );
  }
}

// Cart Screen
class CartScreen extends StatefulWidget {
  const CartScreen({super.key});

  @override
  State<CartScreen> createState() => _CartScreenState();
}

class _CartScreenState extends State<CartScreen> {
  final Map<int, TextEditingController> _discountControllers = {};
  final Map<int, TextEditingController> _quantityControllers = {};

  @override
  void dispose() {
    for (var controller in _discountControllers.values) {
      controller.dispose();
    }
    for (var controller in _quantityControllers.values) {
      controller.dispose();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final currencyFormat = NumberFormat('#,##0', 'en_US');

    final themeProvider = context.watch<ThemeProvider>();
    final isDark = themeProvider.isDarkMode;

    return Scaffold(
      backgroundColor:
          isDark ? AppColors.darkBackground : AppColors.lightBackground,
      appBar: AppBar(
        title: const Text('Shopping Cart'),
        backgroundColor: isDark ? AppColors.darkCard : AppColors.primary,
        foregroundColor: isDark ? AppColors.darkText : Colors.white,
        actions: [
          IconButton(
            icon: const Icon(Icons.delete_outline),
            onPressed: () {
              context.read<SaleProvider>().clearCart();
              Navigator.pop(context);
            },
            tooltip: 'Clear Cart',
          ),
        ],
      ),
      body: Consumer<SaleProvider>(
        builder: (context, saleProvider, child) {
          if (!saleProvider.hasItems) {
            return Center(
              child: Text(
                'Cart is empty',
                style: TextStyle(
                  color: isDark ? AppColors.darkTextLight : AppColors.textLight,
                ),
              ),
            );
          }

          return Column(
            children: [
              Expanded(
                child: ListView.builder(
                  itemCount: saleProvider.cartItems.length,
                  itemBuilder: (context, index) {
                    final item = saleProvider.cartItems[index];
                    final discountLimit = item.discountLimit ?? 0;

                    // Initialize discount controller for this item
                    if (!_discountControllers.containsKey(index)) {
                      // Show discount per item, not total
                      final discountPerItem = item.discount > 0
                          ? (item.discount / item.quantity)
                          : 0;
                      _discountControllers[index] = TextEditingController(
                        text: discountPerItem > 0
                            ? discountPerItem.toStringAsFixed(0)
                            : '',
                      );
                    }

                    return Card(
                      margin: const EdgeInsets.symmetric(
                        horizontal: 16,
                        vertical: 4,
                      ),
                      color: isDark ? AppColors.darkCard : Colors.white,
                      child: Padding(
                        padding: const EdgeInsets.all(12.0),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              mainAxisAlignment: MainAxisAlignment.spaceBetween,
                              children: [
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Text(
                                        item.itemName,
                                        style: TextStyle(
                                          fontWeight: FontWeight.bold,
                                          fontSize: 16,
                                          color: isDark
                                              ? AppColors.darkText
                                              : AppColors.text,
                                        ),
                                      ),
                                      const SizedBox(height: 4),
                                      Text(
                                        '@ ${currencyFormat.format(item.unitPrice)} TSh',
                                        style: TextStyle(
                                          fontSize: 13,
                                          color: isDark
                                              ? AppColors.darkTextLight
                                              : Colors.grey[600],
                                        ),
                                      ),
                                      if (item.availableStock != null) ...[
                                        const SizedBox(height: 2),
                                        Text(
                                          'Stock: ${item.availableStock!.toStringAsFixed(0)} available',
                                          style: TextStyle(
                                            fontSize: 12,
                                            color: item.availableStock! <
                                                    item.quantity
                                                ? AppColors.error
                                                : item.availableStock! <
                                                        item.quantity * 2
                                                    ? AppColors.warning
                                                    : AppColors.success,
                                            fontWeight: FontWeight.w500,
                                          ),
                                        ),
                                      ],
                                      // Show "Discount Applied" when quantity meets requirement
                                      if (saleProvider
                                          .hasOneTimeDiscount(item.itemId)) ...[
                                        const SizedBox(height: 2),
                                        Container(
                                          padding: const EdgeInsets.symmetric(
                                              horizontal: 6, vertical: 2),
                                          decoration: BoxDecoration(
                                            color: AppColors.success
                                                .withOpacity(0.1),
                                            borderRadius:
                                                BorderRadius.circular(4),
                                            border: Border.all(
                                              color: AppColors.success
                                                  .withOpacity(0.3),
                                              width: 1,
                                            ),
                                          ),
                                          child: Row(
                                            mainAxisSize: MainAxisSize.min,
                                            children: [
                                              Icon(
                                                Icons.local_offer,
                                                size: 12,
                                                color: AppColors.success,
                                              ),
                                              const SizedBox(width: 4),
                                              Text(
                                                'One-time Discount Applied',
                                                style: TextStyle(
                                                  fontSize: 11,
                                                  color: AppColors.success,
                                                  fontWeight: FontWeight.w600,
                                                ),
                                              ),
                                            ],
                                          ),
                                        ),
                                      ],
                                      // Show "Discount Available" when quantity NOT yet sufficient
                                      if (saleProvider
                                          .hasPendingOneTimeDiscount(
                                              item.itemId)) ...[
                                        const SizedBox(height: 2),
                                        Container(
                                          padding: const EdgeInsets.symmetric(
                                              horizontal: 6, vertical: 2),
                                          decoration: BoxDecoration(
                                            color: AppColors.warning
                                                .withOpacity(0.1),
                                            borderRadius:
                                                BorderRadius.circular(4),
                                            border: Border.all(
                                              color: AppColors.warning
                                                  .withOpacity(0.3),
                                              width: 1,
                                            ),
                                          ),
                                          child: Row(
                                            mainAxisSize: MainAxisSize.min,
                                            children: [
                                              Icon(
                                                Icons.local_offer_outlined,
                                                size: 12,
                                                color: AppColors.warning,
                                              ),
                                              const SizedBox(width: 4),
                                              Text(
                                                'Discount Available (needs ${saleProvider.getOneTimeDiscountRequiredQty(item.itemId)?.toStringAsFixed(0) ?? "?"} qty)',
                                                style: TextStyle(
                                                  fontSize: 11,
                                                  color: AppColors.warning,
                                                  fontWeight: FontWeight.w600,
                                                ),
                                              ),
                                            ],
                                          ),
                                        ),
                                      ],
                                      // Show "Approved Discount Applied" badge
                                      if (saleProvider
                                          .hasApprovedDiscountRequest(
                                              item.itemId)) ...[
                                        const SizedBox(height: 2),
                                        Container(
                                          padding: const EdgeInsets.symmetric(
                                              horizontal: 6, vertical: 2),
                                          decoration: BoxDecoration(
                                            color: Colors.blue.withOpacity(0.1),
                                            borderRadius:
                                                BorderRadius.circular(4),
                                            border: Border.all(
                                              color:
                                                  Colors.blue.withOpacity(0.3),
                                              width: 1,
                                            ),
                                          ),
                                          child: Row(
                                            mainAxisSize: MainAxisSize.min,
                                            children: [
                                              Icon(Icons.verified,
                                                  size: 12, color: Colors.blue),
                                              const SizedBox(width: 4),
                                              Text(
                                                'Approved Discount Applied',
                                                style: TextStyle(
                                                  fontSize: 11,
                                                  color: Colors.blue,
                                                  fontWeight: FontWeight.w600,
                                                ),
                                              ),
                                            ],
                                          ),
                                        ),
                                      ],
                                      // Show "Approved Discount Available" when quantity not met
                                      if (saleProvider
                                          .hasPendingApprovedDiscount(
                                              item.itemId)) ...[
                                        const SizedBox(height: 2),
                                        Container(
                                          padding: const EdgeInsets.symmetric(
                                              horizontal: 6, vertical: 2),
                                          decoration: BoxDecoration(
                                            color:
                                                Colors.blue.withOpacity(0.05),
                                            borderRadius:
                                                BorderRadius.circular(4),
                                            border: Border.all(
                                              color:
                                                  Colors.blue.withOpacity(0.2),
                                              width: 1,
                                            ),
                                          ),
                                          child: Row(
                                            mainAxisSize: MainAxisSize.min,
                                            children: [
                                              Icon(Icons.verified_outlined,
                                                  size: 12,
                                                  color: Colors.blue.shade300),
                                              const SizedBox(width: 4),
                                              Text(
                                                'Approved Discount (needs ${saleProvider.getApprovedDiscountRequest(item.itemId)?.quantity?.toStringAsFixed(0) ?? "?"} qty)',
                                                style: TextStyle(
                                                  fontSize: 11,
                                                  color: Colors.blue.shade300,
                                                  fontWeight: FontWeight.w600,
                                                ),
                                              ),
                                            ],
                                          ),
                                        ),
                                      ],
                                      if (saleProvider
                                          .hasQuantityOffer(item.itemId)) ...[
                                        const SizedBox(height: 4),
                                        Builder(
                                          builder: (context) {
                                            final offer = saleProvider
                                                .getQuantityOffer(item.itemId)!;
                                            final freeQty = offer
                                                .calculateReward(item.quantity);
                                            final isEligible = freeQty > 0;
                                            final offerColor = isEligible
                                                ? AppColors.success
                                                : AppColors.primary;

                                            return Container(
                                              padding:
                                                  const EdgeInsets.symmetric(
                                                      horizontal: 8,
                                                      vertical: 4),
                                              decoration: BoxDecoration(
                                                color:
                                                    offerColor.withOpacity(0.1),
                                                borderRadius:
                                                    BorderRadius.circular(6),
                                                border: Border.all(
                                                  color: offerColor
                                                      .withOpacity(0.4),
                                                  width: 1,
                                                ),
                                              ),
                                              child: Column(
                                                crossAxisAlignment:
                                                    CrossAxisAlignment.start,
                                                children: [
                                                  Row(
                                                    mainAxisSize:
                                                        MainAxisSize.min,
                                                    children: [
                                                      Icon(
                                                        isEligible
                                                            ? Icons.check_circle
                                                            : Icons
                                                                .card_giftcard,
                                                        size: 14,
                                                        color: offerColor,
                                                      ),
                                                      const SizedBox(width: 4),
                                                      Text(
                                                        offer.offerDescription,
                                                        style: TextStyle(
                                                          fontSize: 11,
                                                          color: offerColor,
                                                          fontWeight:
                                                              FontWeight.w600,
                                                        ),
                                                      ),
                                                    ],
                                                  ),
                                                  if (isEligible) ...[
                                                    const SizedBox(height: 2),
                                                    Text(
                                                      'You get ${freeQty.toStringAsFixed(0)} FREE!',
                                                      style: TextStyle(
                                                        fontSize: 12,
                                                        color:
                                                            AppColors.success,
                                                        fontWeight:
                                                            FontWeight.bold,
                                                      ),
                                                    ),
                                                  ] else ...[
                                                    const SizedBox(height: 2),
                                                    Text(
                                                      'Need ${(offer.purchaseQuantity - item.quantity).toStringAsFixed(0)} more to qualify',
                                                      style: TextStyle(
                                                        fontSize: 10,
                                                        color: offerColor
                                                            .withOpacity(0.8),
                                                      ),
                                                    ),
                                                  ],
                                                ],
                                              ),
                                            );
                                          },
                                        ),
                                      ],
                                    ],
                                  ),
                                ),
                                IconButton(
                                  icon: const Icon(Icons.delete,
                                      color: AppColors.error),
                                  onPressed: () =>
                                      saleProvider.removeItem(index),
                                ),
                              ],
                            ),
                            const SizedBox(height: 8),
                            Row(
                              mainAxisAlignment: MainAxisAlignment.spaceBetween,
                              children: [
                                // Quantity controls
                                Row(
                                  children: [
                                    IconButton(
                                      icon: Icon(
                                        Icons.remove_circle_outline,
                                        color: saleProvider
                                                .isQuantityLockedByApprovedDiscount(
                                                    item.itemId)
                                            ? Colors.grey.shade400
                                            : null,
                                      ),
                                      onPressed: saleProvider
                                              .isQuantityLockedByApprovedDiscount(
                                                  item.itemId)
                                          ? () => ScaffoldMessenger.of(context)
                                              .showSnackBar(const SnackBar(
                                                  content: Text(
                                                      'Quantity is locked by approved discount request'),
                                                  backgroundColor:
                                                      AppColors.warning))
                                          : () => saleProvider
                                              .decrementQuantity(index),
                                    ),
                                    InkWell(
                                      onTap: saleProvider
                                              .isQuantityLockedByApprovedDiscount(
                                                  item.itemId)
                                          ? () => ScaffoldMessenger.of(context)
                                              .showSnackBar(const SnackBar(
                                                  content: Text(
                                                      'Quantity is locked by approved discount request'),
                                                  backgroundColor:
                                                      AppColors.warning))
                                          : () {
                                              // Show dialog to edit quantity
                                              showDialog(
                                                context: context,
                                                builder: (context) {
                                                  final controller =
                                                      TextEditingController(
                                                    text: item.quantity
                                                        .toStringAsFixed(0),
                                                  );
                                                  return AlertDialog(
                                                    backgroundColor: isDark
                                                        ? AppColors.darkCard
                                                        : Colors.white,
                                                    title: Text(
                                                      'Edit Quantity',
                                                      style: TextStyle(
                                                        color: isDark
                                                            ? AppColors.darkText
                                                            : AppColors.text,
                                                      ),
                                                    ),
                                                    content: Column(
                                                      mainAxisSize:
                                                          MainAxisSize.min,
                                                      crossAxisAlignment:
                                                          CrossAxisAlignment
                                                              .start,
                                                      children: [
                                                        if (item.availableStock !=
                                                            null)
                                                          Padding(
                                                            padding:
                                                                const EdgeInsets
                                                                    .only(
                                                                    bottom: 12),
                                                            child: Text(
                                                              'Available stock: ${item.availableStock!.toStringAsFixed(0)}',
                                                              style: TextStyle(
                                                                fontSize: 13,
                                                                color: isDark
                                                                    ? AppColors
                                                                        .darkTextLight
                                                                    : Colors.grey[
                                                                        700],
                                                                fontWeight:
                                                                    FontWeight
                                                                        .w500,
                                                              ),
                                                            ),
                                                          ),
                                                        TextField(
                                                          controller:
                                                              controller,
                                                          keyboardType:
                                                              TextInputType
                                                                  .number,
                                                          autofocus: true,
                                                          decoration:
                                                              const InputDecoration(
                                                            labelText:
                                                                'Quantity',
                                                            border:
                                                                OutlineInputBorder(),
                                                          ),
                                                        ),
                                                      ],
                                                    ),
                                                    actions: [
                                                      TextButton(
                                                        onPressed: () =>
                                                            Navigator.pop(
                                                                context),
                                                        child: const Text(
                                                            'Cancel'),
                                                      ),
                                                      ElevatedButton(
                                                        onPressed: () {
                                                          final newQuantity =
                                                              double.tryParse(
                                                                      controller
                                                                          .text) ??
                                                                  1;

                                                          // Validate quantity > 0
                                                          if (newQuantity <=
                                                              0) {
                                                            ScaffoldMessenger
                                                                    .of(context)
                                                                .showSnackBar(
                                                              const SnackBar(
                                                                content: Text(
                                                                    'Quantity must be greater than 0'),
                                                                backgroundColor:
                                                                    AppColors
                                                                        .error,
                                                              ),
                                                            );
                                                            return;
                                                          }

                                                          // Check if client is Leruma (allows exceeding stock)
                                                          final isLerumaClient =
                                                              ApiService
                                                                      .currentClient
                                                                      ?.id ==
                                                                  'leruma';

                                                          // Validate against available stock (only for non-Leruma clients)
                                                          if (!isLerumaClient &&
                                                              item.availableStock !=
                                                                  null &&
                                                              newQuantity >
                                                                  item.availableStock!) {
                                                            ScaffoldMessenger
                                                                    .of(context)
                                                                .showSnackBar(
                                                              SnackBar(
                                                                content: Text(
                                                                  'Cannot exceed available stock of ${item.availableStock!.toStringAsFixed(0)}',
                                                                ),
                                                                backgroundColor:
                                                                    AppColors
                                                                        .error,
                                                                duration:
                                                                    const Duration(
                                                                        seconds:
                                                                            3),
                                                              ),
                                                            );
                                                            return;
                                                          }

                                                          // Update quantity
                                                          saleProvider
                                                              .updateQuantity(
                                                                  index,
                                                                  newQuantity);
                                                          Navigator.pop(
                                                              context);
                                                        },
                                                        child: const Text(
                                                            'Update'),
                                                      ),
                                                    ],
                                                  );
                                                },
                                              );
                                            },
                                      child: Container(
                                        padding: const EdgeInsets.symmetric(
                                          horizontal: 12,
                                          vertical: 6,
                                        ),
                                        decoration: BoxDecoration(
                                          border: Border.all(
                                            color: saleProvider
                                                    .isQuantityLockedByApprovedDiscount(
                                                        item.itemId)
                                                ? Colors.blue.shade300
                                                : (isDark
                                                    ? AppColors.darkTextLight
                                                        .withOpacity(0.3)
                                                    : Colors.grey.shade300),
                                          ),
                                          borderRadius:
                                              BorderRadius.circular(4),
                                          color: saleProvider
                                                  .isQuantityLockedByApprovedDiscount(
                                                      item.itemId)
                                              ? Colors.blue.withOpacity(0.08)
                                              : (isDark
                                                  ? AppColors.darkBackground
                                                  : Colors.grey.shade50),
                                        ),
                                        child: Row(
                                          mainAxisSize: MainAxisSize.min,
                                          children: [
                                            if (saleProvider
                                                .isQuantityLockedByApprovedDiscount(
                                                    item.itemId))
                                              Padding(
                                                padding: const EdgeInsets.only(
                                                    right: 4),
                                                child: Icon(Icons.lock,
                                                    size: 14,
                                                    color:
                                                        Colors.blue.shade400),
                                              ),
                                            Text(
                                              '${item.quantity.toStringAsFixed(0)}',
                                              style: TextStyle(
                                                fontSize: 18,
                                                fontWeight: FontWeight.bold,
                                                color: isDark
                                                    ? AppColors.darkText
                                                    : AppColors.text,
                                              ),
                                            ),
                                          ],
                                        ),
                                      ),
                                    ),
                                    IconButton(
                                      icon: Icon(
                                        Icons.add_circle_outline,
                                        color: saleProvider
                                                .isQuantityLockedByApprovedDiscount(
                                                    item.itemId)
                                            ? Colors.grey.shade400
                                            : null,
                                      ),
                                      onPressed: saleProvider
                                              .isQuantityLockedByApprovedDiscount(
                                                  item.itemId)
                                          ? () => ScaffoldMessenger.of(context)
                                              .showSnackBar(const SnackBar(
                                                  content: Text(
                                                      'Quantity is locked by approved discount request'),
                                                  backgroundColor:
                                                      AppColors.warning))
                                          : () {
                                              // Check if client is Leruma (allows exceeding stock)
                                              final isLerumaClient = ApiService
                                                      .currentClient?.id ==
                                                  'leruma';

                                              // Check if incrementing would exceed available stock (only for non-Leruma clients)
                                              if (!isLerumaClient &&
                                                  item.availableStock != null &&
                                                  item.quantity + 1 >
                                                      item.availableStock!) {
                                                ScaffoldMessenger.of(context)
                                                    .showSnackBar(
                                                  SnackBar(
                                                    content: Text(
                                                      'Cannot exceed available stock of ${item.availableStock!.toStringAsFixed(0)}',
                                                    ),
                                                    backgroundColor:
                                                        AppColors.error,
                                                    duration: const Duration(
                                                        seconds: 2),
                                                  ),
                                                );
                                              } else {
                                                saleProvider
                                                    .incrementQuantity(index);
                                              }
                                            },
                                    ),
                                  ],
                                ),
                                // Price
                                Flexible(
                                  child: Column(
                                    crossAxisAlignment: CrossAxisAlignment.end,
                                    children: [
                                      Text(
                                        '${currencyFormat.format(item.unitPrice * item.quantity)} TSh',
                                        style: TextStyle(
                                          fontSize: 16,
                                          color: isDark
                                              ? AppColors.darkTextLight
                                              : Colors.grey,
                                          decoration: item.discount > 0
                                              ? TextDecoration.lineThrough
                                              : null,
                                        ),
                                        overflow: TextOverflow.ellipsis,
                                      ),
                                      if (item.discount > 0) ...[
                                        const SizedBox(height: 2),
                                        Text(
                                          '${currencyFormat.format(item.calculateTotal())} TSh',
                                          style: const TextStyle(
                                            fontSize: 18,
                                            fontWeight: FontWeight.bold,
                                            color: AppColors.primary,
                                          ),
                                          overflow: TextOverflow.ellipsis,
                                        ),
                                      ] else
                                        Text(
                                          '${currencyFormat.format(item.calculateTotal())} TSh',
                                          style: TextStyle(
                                            fontSize: 18,
                                            fontWeight: FontWeight.bold,
                                            color: isDark
                                                ? AppColors.darkText
                                                : AppColors.primary,
                                          ),
                                          overflow: TextOverflow.ellipsis,
                                        ),
                                    ],
                                  ),
                                ),
                              ],
                            ),
                            // Only show discount field if item has discount limit
                            if (discountLimit > 0) ...[
                              const SizedBox(height: 8),
                              // Discount input
                              Row(
                                children: [
                                  Expanded(
                                    flex: 2,
                                    child: TextField(
                                      controller: _discountControllers[index],
                                      decoration: InputDecoration(
                                        labelText: 'Discount per item (TSh)',
                                        helperText:
                                            'Limit: ${currencyFormat.format(discountLimit)} TSh',
                                        helperStyle: const TextStyle(
                                          color: AppColors.warning,
                                          fontSize: 11,
                                        ),
                                        border: const OutlineInputBorder(),
                                        contentPadding:
                                            const EdgeInsets.symmetric(
                                          horizontal: 12,
                                          vertical: 8,
                                        ),
                                      ),
                                      keyboardType: TextInputType.number,
                                      onChanged: (value) {
                                        final discountPerItem =
                                            double.tryParse(value) ?? 0;

                                        // Validate against discount limit per item
                                        if (discountPerItem > discountLimit) {
                                          ScaffoldMessenger.of(context)
                                              .showSnackBar(
                                            SnackBar(
                                              content: Text(
                                                'Discount cannot exceed ${currencyFormat.format(discountLimit)} TSh per item',
                                              ),
                                              backgroundColor: AppColors.error,
                                              duration:
                                                  const Duration(seconds: 2),
                                            ),
                                          );
                                          _discountControllers[index]?.text =
                                              discountLimit.toString();
                                          // Total discount = discount per item × quantity
                                          saleProvider.updateDiscount(
                                              index,
                                              discountLimit.toDouble() *
                                                  item.quantity,
                                              discountType: 1);
                                        } else {
                                          // Total discount = discount per item × quantity
                                          saleProvider.updateDiscount(index,
                                              discountPerItem * item.quantity,
                                              discountType: 1);
                                        }
                                      },
                                    ),
                                  ),
                                ],
                              ),
                            ],
                          ],
                        ),
                      ),
                    );
                  },
                ),
              ),
              // Cart summary
              Container(
                decoration: BoxDecoration(
                  color: isDark ? AppColors.darkCard : Colors.white,
                  boxShadow: [
                    BoxShadow(
                      color: Colors.black.withOpacity(isDark ? 0.3 : 0.1),
                      blurRadius: 4,
                      offset: const Offset(0, -2),
                    ),
                  ],
                ),
                padding: const EdgeInsets.all(16),
                child: Column(
                  children: [
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Text(
                          'Subtotal:',
                          style: TextStyle(
                            color: isDark ? AppColors.darkText : AppColors.text,
                          ),
                        ),
                        Text(
                          '${currencyFormat.format(saleProvider.subtotal)} TSh',
                          style: TextStyle(
                            color: isDark ? AppColors.darkText : AppColors.text,
                          ),
                        ),
                      ],
                    ),
                    if (saleProvider.totalDiscount > 0) ...[
                      const SizedBox(height: 4),
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          const Text(
                            'Total Discount:',
                            style: TextStyle(color: AppColors.error),
                          ),
                          Text(
                            '- ${currencyFormat.format(saleProvider.totalDiscount)} TSh',
                            style: const TextStyle(color: AppColors.error),
                          ),
                        ],
                      ),
                    ],
                    Divider(
                      height: 16,
                      color: isDark
                          ? AppColors.darkTextLight.withOpacity(0.3)
                          : null,
                    ),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Text(
                          'Total:',
                          style: TextStyle(
                            fontSize: 18,
                            fontWeight: FontWeight.bold,
                            color: isDark ? AppColors.darkText : AppColors.text,
                          ),
                        ),
                        Text(
                          '${currencyFormat.format(saleProvider.total)} TSh',
                          style: const TextStyle(
                            fontSize: 20,
                            fontWeight: FontWeight.bold,
                            color: AppColors.primary,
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
    );
  }
}

// Payment Dialog
class PaymentDialog extends StatefulWidget {
  final double total;
  final Customer? customer;
  final double? maxAmount; // Maximum allowed payment amount

  const PaymentDialog({
    super.key,
    required this.total,
    this.customer,
    this.maxAmount,
  });

  @override
  State<PaymentDialog> createState() => _PaymentDialogState();
}

class _PaymentDialogState extends State<PaymentDialog> {
  String _paymentMethod = 'Cash';
  final TextEditingController _amountController = TextEditingController();
  final NumberFormat _currencyFormat = NumberFormat('#,##0', 'en_US');
  final ApiService _apiService = ApiService();

  // NFC Card wallet info
  NfcCardBalance? _nfcCardBalance;
  bool _isLoadingNfcBalance = false;
  String? _nfcError;

  @override
  void initState() {
    super.initState();
    _amountController.text = widget.total.toStringAsFixed(0);
    debugPrint('💳 PaymentDialog opened');
    debugPrint(
        '💳 Customer: ${widget.customer?.displayName ?? "NULL"} (ID: ${widget.customer?.personId})');
    debugPrint('💳 Total: ${widget.total}');
    // Check if customer has NFC card and load balance
    _checkNfcCardBalance();
  }

  @override
  void dispose() {
    _amountController.dispose();
    super.dispose();
  }

  Future<void> _checkNfcCardBalance() async {
    debugPrint('🔍 _checkNfcCardBalance: Starting...');
    debugPrint(
        '🔍 Customer: ${widget.customer?.displayName ?? "NULL"} (ID: ${widget.customer?.personId})');

    if (widget.customer == null) {
      debugPrint('🔍 _checkNfcCardBalance: No customer selected, returning');
      return;
    }

    // First get customer's cards to find linked NFC card
    debugPrint(
        '🔍 _checkNfcCardBalance: Fetching cards for customer ${widget.customer!.personId}');
    final cardsResponse =
        await _apiService.getCustomerCards(widget.customer!.personId);

    debugPrint(
        '🔍 _checkNfcCardBalance: Response success=${cardsResponse.isSuccess}, data=${cardsResponse.data?.length ?? 0} cards');

    if (!cardsResponse.isSuccess ||
        cardsResponse.data == null ||
        cardsResponse.data!.isEmpty) {
      debugPrint(
          '🔍 _checkNfcCardBalance: No cards found or error: ${cardsResponse.message}');
      return;
    }

    // Get the first active card
    final card = cardsResponse.data!.first;
    debugPrint(
        '🔍 _checkNfcCardBalance: Found card UID=${card.cardUid}, isActive=${card.isActive}');

    if (!card.isActive) {
      debugPrint('🔍 _checkNfcCardBalance: Card is not active, returning');
      return;
    }

    setState(() {
      _isLoadingNfcBalance = true;
      _nfcError = null;
    });

    debugPrint(
        '🔍 _checkNfcCardBalance: Fetching balance for card ${card.cardUid}');
    final balanceResponse = await _apiService.getNfcCardBalance(card.cardUid);

    debugPrint(
        '🔍 _checkNfcCardBalance: Balance response success=${balanceResponse.isSuccess}');

    if (mounted) {
      setState(() {
        _isLoadingNfcBalance = false;
        if (balanceResponse.isSuccess && balanceResponse.data != null) {
          _nfcCardBalance = balanceResponse.data;
          debugPrint(
              '🔍 _checkNfcCardBalance: Balance loaded = ${_nfcCardBalance?.balance}, paymentEnabled=${_nfcCardBalance?.nfcPaymentEnabled}');
        } else {
          _nfcError = balanceResponse.message;
          debugPrint(
              '🔍 _checkNfcCardBalance: Error loading balance: $_nfcError');
        }
      });
    }
  }

  Widget _buildCreditInfo() {
    if (_paymentMethod != 'Credit Card' || widget.customer == null) {
      return const SizedBox.shrink();
    }

    final customer = widget.customer!;
    final currentBalance = customer.balance;
    final creditLimit = customer.creditLimit;
    final availableCredit = creditLimit - currentBalance;
    final isAllowedCredit = customer.isAllowedCredit;
    final isDark = Theme.of(context).brightness == Brightness.dark;

    return Container(
      margin: const EdgeInsets.only(top: 16),
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: isDark
            ? AppColors.primary.withValues(alpha: 0.15)
            : AppColors.primary.withValues(alpha: 0.08),
        border: Border.all(
          color: isDark
              ? AppColors.primary.withValues(alpha: 0.4)
              : AppColors.primary.withValues(alpha: 0.3),
          width: 1.5,
        ),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                padding: const EdgeInsets.all(6),
                decoration: BoxDecoration(
                  color: AppColors.primary.withValues(alpha: 0.2),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Icon(
                  Icons.credit_card,
                  size: 20,
                  color: isDark ? Colors.white : AppColors.primary,
                ),
              ),
              const SizedBox(width: 10),
              Text(
                'Credit Information',
                style: TextStyle(
                  fontWeight: FontWeight.bold,
                  color: isDark ? Colors.white : AppColors.primary,
                  fontSize: 16,
                ),
              ),
            ],
          ),
          const SizedBox(height: 16),
          Divider(
            color: isDark
                ? Colors.white.withValues(alpha: 0.1)
                : AppColors.primary.withValues(alpha: 0.2),
            height: 1,
          ),
          const SizedBox(height: 12),
          _buildCreditInfoRow(
            'Credit Status',
            isAllowedCredit ? 'ACTIVE' : 'INACTIVE',
            isAllowedCredit ? AppColors.success : AppColors.error,
            isDark,
          ),
          const SizedBox(height: 10),
          _buildCreditInfoRow(
            'Credit Limit',
            '${_currencyFormat.format(creditLimit)} TSh',
            isDark ? Colors.white70 : Colors.grey.shade700,
            isDark,
          ),
          const SizedBox(height: 10),
          _buildCreditInfoRow(
            'Current Balance',
            '${_currencyFormat.format(currentBalance)} TSh',
            currentBalance > 0
                ? Colors.orange
                : (isDark ? Colors.white70 : Colors.grey.shade700),
            isDark,
          ),
          const SizedBox(height: 10),
          Divider(
            color: isDark
                ? Colors.white.withValues(alpha: 0.1)
                : AppColors.primary.withValues(alpha: 0.2),
            height: 1,
          ),
          const SizedBox(height: 10),
          _buildCreditInfoRow(
            'Available Credit',
            '${_currencyFormat.format(availableCredit)} TSh',
            availableCredit > 0 ? AppColors.success : AppColors.error,
            isDark,
            isHighlight: true,
          ),
        ],
      ),
    );
  }

  Widget _buildCreditInfoRow(
      String label, String value, Color valueColor, bool isDark,
      {bool isHighlight = false}) {
    return Row(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: [
        Text(
          label,
          style: TextStyle(
            fontSize: 14,
            color: isDark ? Colors.white60 : Colors.grey.shade600,
          ),
        ),
        Text(
          value,
          style: TextStyle(
            fontSize: isHighlight ? 16 : 14,
            fontWeight: isHighlight ? FontWeight.bold : FontWeight.w600,
            color: valueColor,
          ),
        ),
      ],
    );
  }

  Widget _buildNfcCardInfo() {
    if (_paymentMethod != 'NFC Card') {
      return const SizedBox.shrink();
    }

    final isDark = Theme.of(context).brightness == Brightness.dark;

    if (widget.customer == null) {
      return Container(
        margin: const EdgeInsets.only(top: 16),
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          color: AppColors.warning.withValues(alpha: isDark ? 0.2 : 0.1),
          border: Border.all(color: AppColors.warning.withValues(alpha: 0.5)),
          borderRadius: BorderRadius.circular(8),
        ),
        child: Row(
          children: [
            const Icon(Icons.warning, color: AppColors.warning, size: 20),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                'Please select a customer to use NFC Card payment',
                style: TextStyle(
                    color: isDark ? Colors.orange[300] : AppColors.warning,
                    fontSize: 13),
              ),
            ),
          ],
        ),
      );
    }

    if (_isLoadingNfcBalance) {
      return Container(
        margin: const EdgeInsets.only(top: 16),
        child: const Center(child: CircularProgressIndicator()),
      );
    }

    if (_nfcCardBalance == null) {
      return Container(
        margin: const EdgeInsets.only(top: 16),
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          color: AppColors.error.withValues(alpha: isDark ? 0.2 : 0.1),
          border: Border.all(color: AppColors.error.withValues(alpha: 0.5)),
          borderRadius: BorderRadius.circular(8),
        ),
        child: Row(
          children: [
            const Icon(Icons.error, color: AppColors.error, size: 20),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                _nfcError ?? 'Customer has no NFC card linked',
                style: TextStyle(
                    color: isDark ? Colors.red[300] : AppColors.error,
                    fontSize: 13),
              ),
            ),
          ],
        ),
      );
    }

    final balance = _nfcCardBalance!;
    final amount = double.tryParse(_amountController.text) ?? 0;
    final hasSufficientBalance = balance.balance >= amount;
    final statusColor =
        hasSufficientBalance ? AppColors.success : AppColors.error;

    return Container(
      margin: const EdgeInsets.only(top: 16),
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: statusColor.withValues(alpha: isDark ? 0.15 : 0.08),
        border: Border.all(
          color: statusColor.withValues(alpha: isDark ? 0.4 : 0.3),
          width: 1.5,
        ),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                padding: const EdgeInsets.all(6),
                decoration: BoxDecoration(
                  color: Colors.orange.withValues(alpha: 0.2),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Icon(
                  Icons.nfc,
                  size: 20,
                  color: isDark ? Colors.orange[300] : Colors.orange[700],
                ),
              ),
              const SizedBox(width: 10),
              Text(
                'NFC Wallet Balance',
                style: TextStyle(
                  fontWeight: FontWeight.bold,
                  color: isDark ? Colors.white : Colors.orange[800],
                  fontSize: 16,
                ),
              ),
            ],
          ),
          const SizedBox(height: 16),
          Divider(
            color: isDark
                ? Colors.white.withValues(alpha: 0.1)
                : statusColor.withValues(alpha: 0.2),
            height: 1,
          ),
          const SizedBox(height: 12),
          _buildCreditInfoRow(
            'Available Balance',
            '${_currencyFormat.format(balance.balance)} TSh',
            hasSufficientBalance ? AppColors.success : AppColors.error,
            isDark,
            isHighlight: true,
          ),
          const SizedBox(height: 10),
          _buildCreditInfoRow(
            'Total Deposited',
            '${_currencyFormat.format(balance.totalDeposited)} TSh',
            isDark ? Colors.white70 : Colors.grey.shade700,
            isDark,
          ),
          const SizedBox(height: 10),
          _buildCreditInfoRow(
            'Total Spent',
            '${_currencyFormat.format(balance.totalSpent)} TSh',
            isDark ? Colors.white70 : Colors.grey.shade700,
            isDark,
          ),
          if (!hasSufficientBalance) ...[
            const SizedBox(height: 12),
            Container(
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: AppColors.error.withValues(alpha: isDark ? 0.3 : 0.15),
                borderRadius: BorderRadius.circular(8),
              ),
              child: Row(
                children: [
                  const Icon(Icons.warning_amber_rounded,
                      color: AppColors.error, size: 18),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      'Insufficient balance! Need ${_currencyFormat.format(amount - balance.balance)} TSh more',
                      style: const TextStyle(
                        color: AppColors.error,
                        fontSize: 12,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }

  String? _validatePayment() {
    final amount = double.tryParse(_amountController.text) ?? 0;

    if (amount <= 0) {
      return 'Invalid amount';
    }

    // Validate amount doesn't exceed maximum (amount due)
    if (widget.maxAmount != null && amount > widget.maxAmount!) {
      return 'Amount cannot exceed ${_currencyFormat.format(widget.maxAmount)} TSh (amount due)';
    }

    // Validate credit card payment
    if (_paymentMethod == 'Credit Card' && widget.customer != null) {
      final customer = widget.customer!;

      // Check if customer is allowed credit
      if (!customer.isAllowedCredit) {
        return 'Customer is not allowed to make credit purchases.\nPlease pay with cash.';
      }

      // Check credit limit
      final currentBalance = customer.balance;
      final creditLimit = customer.creditLimit;
      final availableCredit = creditLimit - currentBalance;

      if (amount > availableCredit) {
        return 'Credit limit exceeded!\n'
            'Available credit: ${_currencyFormat.format(availableCredit)} TSh\n'
            'Requested: ${_currencyFormat.format(amount)} TSh';
      }
    }

    // Validate NFC Card payment
    if (_paymentMethod == 'NFC Card') {
      debugPrint('🔍 Validating NFC Card payment...');
      debugPrint('🔍 Customer: ${widget.customer?.displayName ?? "NULL"}');
      debugPrint('🔍 NFC Balance object: $_nfcCardBalance');
      debugPrint('🔍 NFC Error: $_nfcError');

      if (widget.customer == null) {
        debugPrint('❌ Validation failed: No customer selected');
        return 'Please select a customer to use NFC Card payment';
      }

      if (_nfcCardBalance == null) {
        debugPrint('❌ Validation failed: _nfcCardBalance is null');
        debugPrint(
            '❌ This means: No cards found OR card not active OR balance fetch failed');
        return 'Customer has no NFC card linked or wallet not enabled';
      }

      debugPrint('🔍 NFC Balance: ${_nfcCardBalance!.balance}');
      debugPrint(
          '🔍 NFC Payment Enabled: ${_nfcCardBalance!.nfcPaymentEnabled}');

      if (!_nfcCardBalance!.nfcPaymentEnabled) {
        debugPrint('❌ Validation failed: NFC payment not enabled for customer');
        return 'NFC wallet payment is not enabled for this customer';
      }

      if (_nfcCardBalance!.balance < amount) {
        debugPrint(
            '❌ Validation failed: Insufficient balance (${_nfcCardBalance!.balance} < $amount)');
        return 'Insufficient NFC wallet balance!\n'
            'Available: ${_currencyFormat.format(_nfcCardBalance!.balance)} TSh\n'
            'Requested: ${_currencyFormat.format(amount)} TSh';
      }

      debugPrint('✅ NFC Card validation passed');
    }

    return null; // Valid
  }

  /// (icon, label, value) for every payment method this tenant/customer
  /// currently qualifies for -- single-tap chips read and select faster
  /// mid-sale than opening a dropdown, picking, and closing it.
  List<(IconData, String, String)> _availableMethods({
    required bool hasNfcPaymentPermission,
    required bool hasNfcCard,
  }) {
    final clientId = ApiService.currentClient?.id;
    return [
      (Icons.payments_outlined, 'Cash', 'Cash'),
      (Icons.credit_card, 'Credit Card', 'Credit Card'),
      if (clientId != 'leruma' && clientId != 'sada')
        (Icons.phone_android, 'Lipa Namba', 'LIPA NAMBA'),
      if (clientId != 'leruma' &&
          hasNfcCard &&
          hasNfcPaymentPermission &&
          (_nfcCardBalance != null || widget.customer != null))
        (Icons.nfc, 'NFC Card', 'NFC Card'),
    ];
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final permissionProvider = context.watch<PermissionProvider>();
    final hasNfcPaymentPermission =
        permissionProvider.hasPermission(PermissionIds.nfcPayment);
    final hasNfcCard = ApiService.currentClient?.features.hasNfcCard ?? false;
    final due = widget.maxAmount ?? widget.total;

    return AlertDialog(
      title: const Text('Payment'),
      contentPadding: const EdgeInsets.fromLTRB(24, 12, 24, 0),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // The one figure a cashier needs to confirm before typing
            // anything -- large and unmissable, not buried in a form field.
            Container(
              width: double.infinity,
              padding: const EdgeInsets.symmetric(vertical: 14),
              decoration: BoxDecoration(
                color:
                    AppColors.primary.withValues(alpha: isDark ? 0.18 : 0.08),
                borderRadius: BorderRadius.circular(10),
              ),
              child: Column(
                children: [
                  Text('Amount due',
                      style: TextStyle(
                          fontSize: 12,
                          color: isDark
                              ? Colors.grey.shade400
                              : Colors.grey.shade700)),
                  const SizedBox(height: 2),
                  Text(
                    '${_currencyFormat.format(due)} TSh',
                    style: const TextStyle(
                      fontSize: 26,
                      fontWeight: FontWeight.bold,
                      fontFeatures: [FontFeature.tabularFigures()],
                      color: AppColors.primary,
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 16),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: _availableMethods(
                hasNfcPaymentPermission: hasNfcPaymentPermission,
                hasNfcCard: hasNfcCard,
              ).map((m) {
                final (icon, label, value) = m;
                final selected = _paymentMethod == value;
                return ChoiceChip(
                  selected: selected,
                  onSelected: (_) {
                    debugPrint('💳 Payment method changed to: $value');
                    setState(() => _paymentMethod = value);
                  },
                  avatar: Icon(icon,
                      size: 18,
                      color: selected ? Colors.white : AppColors.primary),
                  label: Text(label),
                  labelStyle: TextStyle(
                    fontWeight: FontWeight.w600,
                    color: selected
                        ? Colors.white
                        : (isDark ? Colors.white : Colors.black87),
                  ),
                  selectedColor: AppColors.primary,
                  backgroundColor:
                      isDark ? AppColors.darkCard : Colors.grey.shade100,
                  padding:
                      const EdgeInsets.symmetric(horizontal: 6, vertical: 6),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(20),
                    side: BorderSide(
                        color:
                            selected ? AppColors.primary : Colors.transparent),
                  ),
                );
              }).toList(),
            ),
            const SizedBox(height: 16),
            TextField(
              controller: _amountController,
              keyboardType:
                  const TextInputType.numberWithOptions(decimal: false),
              style: const TextStyle(
                fontSize: 18,
                fontWeight: FontWeight.w600,
                fontFeatures: [FontFeature.tabularFigures()],
              ),
              decoration: const InputDecoration(
                labelText: 'Amount',
                suffixText: 'TSh',
                border: OutlineInputBorder(),
              ),
              onChanged: (value) {
                // Trigger rebuild to update NFC balance display
                setState(() {});
              },
            ),
            _buildCreditInfo(),
            _buildNfcCardInfo(),
            const SizedBox(height: 8),
          ],
        ),
      ),
      actionsPadding: const EdgeInsets.fromLTRB(24, 0, 24, 16),
      actions: [
        Row(
          children: [
            Expanded(
              child: OutlinedButton(
                onPressed: () => Navigator.pop(context),
                style: OutlinedButton.styleFrom(
                  padding: const EdgeInsets.symmetric(vertical: 14),
                ),
                child: const Text('Cancel'),
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              flex: 2,
              child: ElevatedButton(
                style: ElevatedButton.styleFrom(
                  backgroundColor: AppColors.primary,
                  foregroundColor: Colors.white,
                  padding: const EdgeInsets.symmetric(vertical: 14),
                ),
                onPressed: () {
                  final validationError = _validatePayment();
                  if (validationError != null) {
                    ScaffoldMessenger.of(context).showSnackBar(
                      SnackBar(
                        content: Text(validationError),
                        backgroundColor: AppColors.error,
                        duration: const Duration(seconds: 4),
                      ),
                    );
                    return;
                  }

                  final amount = double.tryParse(_amountController.text) ?? 0;
                  Navigator.pop(
                    context,
                    SalePayment(paymentType: _paymentMethod, amount: amount),
                  );
                },
                child: const Text('Add Payment',
                    style: TextStyle(fontWeight: FontWeight.bold)),
              ),
            ),
          ],
        ),
      ],
      buttonPadding: EdgeInsets.zero,
    );
  }
}

// Customer Selection Dialog
class CustomerSelectionDialog extends StatefulWidget {
  const CustomerSelectionDialog({super.key});

  @override
  State<CustomerSelectionDialog> createState() =>
      _CustomerSelectionDialogState();
}

class _CustomerSelectionDialogState extends State<CustomerSelectionDialog> {
  final ApiService _apiService = ApiService();
  final NfcService _nfcService = NfcService();
  final TextEditingController _searchController = TextEditingController();
  List<Customer> _customers = [];
  List<Customer> _filteredCustomers = [];
  bool _isLoading = false;
  bool _nfcAvailable = false;
  Timer? _debounce;

  @override
  void initState() {
    super.initState();
    _loadCustomers();
    _checkNfcAvailability();
  }

  Future<void> _checkNfcAvailability() async {
    final isAvailable = await _nfcService.isNfcAvailable();
    if (mounted) {
      setState(() => _nfcAvailable = isAvailable);
    }
  }

  Future<void> _scanNfcCard() async {
    final result = await showDialog<NfcScanResult>(
      context: context,
      barrierDismissible: false,
      builder: (context) => const NfcScanDialog(lookupCustomer: true),
    );

    if (result != null && result.success && mounted) {
      if (result.customer != null) {
        // Customer found - select them
        context.read<SaleProvider>().setCustomer(result.customer!);
        Navigator.pop(context);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Row(
              children: [
                const Icon(Icons.nfc, color: Colors.white),
                const SizedBox(width: 8),
                Text(
                    'Customer: ${result.customer!.firstName} ${result.customer!.lastName}'),
              ],
            ),
            backgroundColor: AppColors.success,
            duration: const Duration(seconds: 2),
          ),
        );
      } else {
        // Card scanned but no customer linked
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Row(
              children: [
                const Icon(Icons.warning, color: Colors.white),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                      'Card ${result.cardUid} is not linked to any customer'),
                ),
              ],
            ),
            backgroundColor: AppColors.warning,
            duration: const Duration(seconds: 3),
            action: SnackBarAction(
              label: 'Register',
              textColor: Colors.white,
              onPressed: () => _showRegisterCardPrompt(result.cardUid!),
            ),
          ),
        );
      }
    }
  }

  void _showRegisterCardPrompt(String cardUid) {
    showDialog(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Register Card'),
        content: const Text(
            'Select a customer from the list to register this card.'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('OK'),
          ),
        ],
      ),
    );
  }

  Future<void> _registerCardToCustomer(Customer customer) async {
    final result = await showDialog<bool>(
      context: context,
      builder: (context) => NfcRegisterCardDialog(customer: customer),
    );

    if (result == true && mounted) {
      // Card registered successfully - optionally select the customer
      final shouldSelect = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: const Text('Card Registered'),
          content: Text(
              'Select ${customer.firstName} ${customer.lastName} for this sale?'),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('No'),
            ),
            ElevatedButton(
              onPressed: () => Navigator.pop(context, true),
              child: const Text('Yes'),
            ),
          ],
        ),
      );

      if (shouldSelect == true && mounted) {
        context.read<SaleProvider>().setCustomer(customer);
        Navigator.pop(context);
      }
    }
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _searchController.dispose();
    super.dispose();
  }

  // Check if customers should be filtered by location (Leruma feature)
  bool _hasCustomersByLocationFeature() {
    try {
      // Leruma clients filter customers by stock location's supervisor
      return ApiService.currentClient?.features.hasSuppliersByLocation ?? false;
    } catch (e) {
      return false;
    }
  }

  Future<void> _loadCustomers() async {
    setState(() => _isLoading = true);

    final connectivityProvider = context.read<ConnectivityProvider>();
    final offlineProvider = context.read<OfflineProvider>();

    // For Leruma: filter customers by selected location's supervisor
    int? locationId;
    if (_hasCustomersByLocationFeature()) {
      final locationProvider = context.read<LocationProvider>();
      locationId = locationProvider.selectedLocation?.locationId;
    }

    // Check if offline AND offline mode is initialized (enabled for this client)
    if (!connectivityProvider.isOnline && offlineProvider.isInitialized) {
      debugPrint('📴 Loading customers from offline database');
      final offlineCustomers =
          await offlineProvider.getOfflineCustomers(limit: 100);

      if (offlineCustomers.isNotEmpty) {
        setState(() {
          _customers =
              offlineCustomers.map((data) => Customer.fromJson(data)).toList();
          _filteredCustomers = _customers;
          _isLoading = false;
        });
        return;
      }
    }

    // Online - fetch from API
    final response = await _apiService.getCustomers(
      limit: 100,
      locationId: locationId,
    );

    if (response.isSuccess && response.data != null) {
      setState(() {
        _customers = response.data!;
        _filteredCustomers = _customers;
        _isLoading = false;
      });
    } else {
      // Fallback to offline
      final offlineCustomers =
          await offlineProvider.getOfflineCustomers(limit: 100);

      if (offlineCustomers.isNotEmpty) {
        setState(() {
          _customers =
              offlineCustomers.map((data) => Customer.fromJson(data)).toList();
          _filteredCustomers = _customers;
          _isLoading = false;
        });
        debugPrint(
            '📴 Loaded ${_customers.length} customers from offline (API fallback)');
      } else {
        setState(() => _isLoading = false);
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text(response.message)),
          );
        }
      }
    }
  }

  void _filterCustomers(String query) {
    // Immediate local filter for responsiveness
    setState(() {
      if (query.isEmpty) {
        _filteredCustomers = _customers;
      } else {
        _filteredCustomers = _customers
            .where((customer) =>
                customer.firstName
                    .toLowerCase()
                    .contains(query.toLowerCase()) ||
                customer.lastName.toLowerCase().contains(query.toLowerCase()) ||
                (customer.phoneNumber
                        ?.toLowerCase()
                        .contains(query.toLowerCase()) ??
                    false))
            .toList();
      }
    });

    // Debounced server-side search for customers beyond initial 100
    _debounce?.cancel();
    if (query.length >= 2) {
      _debounce = Timer(const Duration(milliseconds: 400), () {
        _searchCustomersFromApi(query);
      });
    }
  }

  Future<void> _searchCustomersFromApi(String query) async {
    final connectivityProvider = context.read<ConnectivityProvider>();
    if (!connectivityProvider.isOnline) return;

    final response = await _apiService.getCustomers(
      search: query,
      limit: 50,
    );

    if (response.isSuccess && response.data != null && mounted) {
      final apiResults = response.data!;
      // Merge with local results, avoiding duplicates
      final existingIds = _filteredCustomers.map((c) => c.personId).toSet();
      final newCustomers =
          apiResults.where((c) => !existingIds.contains(c.personId)).toList();

      if (newCustomers.isNotEmpty) {
        setState(() {
          _filteredCustomers = [..._filteredCustomers, ...newCustomers];
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return Dialog(
      child: Container(
        width: MediaQuery.of(context).size.width * 0.9,
        height: MediaQuery.of(context).size.height * 0.7,
        padding: const EdgeInsets.all(16),
        child: Column(
          children: [
            // Header
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                const Text(
                  'Select Customer',
                  style: TextStyle(
                    fontSize: 20,
                    fontWeight: FontWeight.bold,
                  ),
                ),
                Row(
                  children: [
                    // NFC Scan Button
                    if (_nfcAvailable)
                      IconButton(
                        icon: const Icon(Icons.nfc, color: AppColors.primary),
                        onPressed: _scanNfcCard,
                        tooltip: 'Scan NFC Card',
                      ),
                    IconButton(
                      icon: const Icon(Icons.close),
                      onPressed: () => Navigator.pop(context),
                    ),
                  ],
                ),
              ],
            ),
            const SizedBox(height: 16),

            // NFC hint for first-time users
            if (_nfcAvailable)
              Container(
                margin: const EdgeInsets.only(bottom: 12),
                padding:
                    const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                decoration: BoxDecoration(
                  color: AppColors.primary.withOpacity(0.1),
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(color: AppColors.primary.withOpacity(0.3)),
                ),
                child: Row(
                  children: [
                    Icon(Icons.nfc,
                        size: 18, color: AppColors.primary.withOpacity(0.8)),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        'Tap NFC card or search below',
                        style: TextStyle(
                          fontSize: 13,
                          color: AppColors.primary.withOpacity(0.8),
                        ),
                      ),
                    ),
                  ],
                ),
              ),

            // Search bar
            TextField(
              controller: _searchController,
              autofocus: true,
              decoration: InputDecoration(
                hintText: 'Search customers...',
                prefixIcon: const Icon(Icons.search),
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(8),
                ),
                suffixIcon: _searchController.text.isNotEmpty
                    ? IconButton(
                        icon: const Icon(Icons.clear),
                        onPressed: () {
                          setState(() {
                            _searchController.clear();
                            _filterCustomers('');
                          });
                        },
                      )
                    : null,
              ),
              onChanged: (value) {
                setState(() {
                  _filterCustomers(value);
                });
              },
            ),
            const SizedBox(height: 16),

            // Customers list
            Expanded(
              child: _isLoading
                  ? _buildCustomerSkeletonList()
                  : _filteredCustomers.isEmpty
                      ? const Center(child: Text('No customers found'))
                      : ListView.builder(
                          itemCount: _filteredCustomers.length,
                          itemBuilder: (context, index) {
                            final customer = _filteredCustomers[index];
                            return Card(
                              child: ListTile(
                                leading: CircleAvatar(
                                  backgroundColor: AppColors.primary,
                                  child: Text(
                                    customer.firstName[0].toUpperCase(),
                                    style: const TextStyle(color: Colors.white),
                                  ),
                                ),
                                title: Text(
                                  '${customer.firstName} ${customer.lastName}',
                                  style: const TextStyle(
                                      fontWeight: FontWeight.bold),
                                ),
                                subtitle: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    if (customer.phoneNumber != null)
                                      Text(customer.phoneNumber!),
                                    if (customer.balance != null &&
                                        customer.balance != 0)
                                      Text(
                                        'Balance: ${NumberFormat('#,###').format(customer.balance)} TSh',
                                        style: TextStyle(
                                          color: customer.balance! > 0
                                              ? AppColors.error
                                              : AppColors.success,
                                          fontWeight: FontWeight.bold,
                                        ),
                                      ),
                                  ],
                                ),
                                trailing: _nfcAvailable
                                    ? IconButton(
                                        icon: Icon(
                                          Icons.nfc,
                                          color: Colors.grey[400],
                                        ),
                                        onPressed: () =>
                                            _registerCardToCustomer(customer),
                                        tooltip: 'Register NFC card',
                                      )
                                    : null,
                                onTap: () {
                                  context
                                      .read<SaleProvider>()
                                      .setCustomer(customer);
                                  Navigator.pop(context);
                                  ScaffoldMessenger.of(context).showSnackBar(
                                    SnackBar(
                                      content: Text(
                                          'Customer: ${customer.firstName} ${customer.lastName}'),
                                      duration: const Duration(seconds: 2),
                                    ),
                                  );
                                },
                              ),
                            );
                          },
                        ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildCustomerSkeletonList() {
    return ListView.builder(
      itemCount: 8,
      itemBuilder: (context, index) => _buildCustomerSkeletonCard(),
    );
  }

  Widget _buildCustomerSkeletonCard() {
    return Card(
      margin: const EdgeInsets.symmetric(vertical: 4),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Row(
          children: [
            // Avatar skeleton
            const SkeletonLoader(
              width: 40,
              height: 40,
              borderRadius: 20,
              isDark: true,
            ),
            const SizedBox(width: 12),
            // Text content skeleton
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: const [
                  SkeletonLoader(
                    width: 150,
                    height: 16,
                    borderRadius: 4,
                    isDark: true,
                  ),
                  SizedBox(height: 6),
                  SkeletonLoader(
                    width: 100,
                    height: 12,
                    borderRadius: 4,
                    isDark: true,
                  ),
                  SizedBox(height: 4),
                  SkeletonLoader(
                    width: 80,
                    height: 12,
                    borderRadius: 4,
                    isDark: true,
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
