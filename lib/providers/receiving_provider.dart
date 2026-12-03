import 'package:flutter/foundation.dart';
import '../models/receiving.dart';
import '../models/item.dart';
import '../models/supplier.dart';

class ReceivingProvider with ChangeNotifier {
  // Cart items
  List<ReceivingItem> _cartItems = [];

  // Selected supplier
  Supplier? _selectedSupplier;

  // Payment type
  String _paymentType = 'Cash'; // Cash, Credit Card, Due

  // Reference/comment
  String? _reference;
  String? _comment;

  // Stock location (will be set from LocationProvider)
  int? _stockLocation;

  // Receiving mode: 'receive' (default), 'return', or 'requisition'.
  // Requisition moves the same items from _stockLocation (the source) to
  // _stockDestination instead of bringing new stock in from a supplier.
  String _mode = 'receive';
  int? _stockDestination;

  // Getters
  List<ReceivingItem> get cartItems => _cartItems;
  Supplier? get selectedSupplier => _selectedSupplier;
  String get paymentType => _paymentType;
  String? get reference => _reference;
  String? get comment => _comment;
  int? get stockLocation => _stockLocation;
  String get mode => _mode;
  int? get stockDestination => _stockDestination;

  // Cart metrics
  int get itemCount => _cartItems.length;

  double get total {
    return _cartItems.fold(0.0, (sum, item) => sum + item.calculateTotal());
  }

  double get totalQuantity {
    return _cartItems.fold(0.0, (sum, item) => sum + item.quantity);
  }

  bool get hasItems => _cartItems.isNotEmpty;

  // Add item to cart
  void addItem(Item item, {double quantity = 1, double? costPrice}) {
    // Ensure stock location is set before adding items
    if (_stockLocation == null) {
      throw Exception('Stock location must be set before adding items');
    }

    // Check if item already exists in cart
    final existingIndex = _cartItems.indexWhere((i) => i.itemId == item.itemId);

    if (existingIndex >= 0) {
      // Update quantity if item exists
      final existingItem = _cartItems[existingIndex];
      _cartItems[existingIndex] = existingItem.copyWith(
        quantity: existingItem.quantity + quantity,
      );
    } else {
      // Get stock for selected location
      double locationStock = 0;
      if (item.quantityByLocation != null &&
          item.quantityByLocation!.containsKey(_stockLocation)) {
        locationStock = item.quantityByLocation![_stockLocation!] ?? 0;
      }

      // Add new item
      final receivingItem = ReceivingItem(
        itemId: item.itemId,
        itemName: item.name,
        itemNumber: item.itemNumber,
        line: _cartItems.length + 1,
        quantity: quantity,
        costPrice: costPrice ?? item.costPrice,
        unitPrice: item.unitPrice,
        itemLocation: _stockLocation!,
        availableStock: locationStock, // Store location-specific stock
      );
      _cartItems.add(receivingItem);
    }

    notifyListeners();
  }

  // Add ReceivingItem directly to cart
  void addReceivingItem(ReceivingItem item) {
    final receivingItem = item.copyWith(line: _cartItems.length + 1);
    _cartItems.add(receivingItem);
    notifyListeners();
  }

  // Update item quantity
  void updateQuantity(int index, double quantity) {
    if (index >= 0 && index < _cartItems.length) {
      if (quantity <= 0) {
        removeItem(index);
      } else {
        _cartItems[index] = _cartItems[index].copyWith(quantity: quantity);
        notifyListeners();
      }
    }
  }

  // Update item cost price
  void updateCostPrice(int index, double costPrice) {
    if (index >= 0 && index < _cartItems.length) {
      _cartItems[index] = _cartItems[index].copyWith(costPrice: costPrice);
      notifyListeners();
    }
  }

  // Update item unit price (selling price)
  void updateUnitPrice(int index, double unitPrice) {
    if (index >= 0 && index < _cartItems.length) {
      _cartItems[index] = _cartItems[index].copyWith(unitPrice: unitPrice);
      notifyListeners();
    }
  }

  // Remove item from cart
  void removeItem(int index) {
    if (index >= 0 && index < _cartItems.length) {
      _cartItems.removeAt(index);
      // Update line numbers
      for (int i = 0; i < _cartItems.length; i++) {
        _cartItems[i] = _cartItems[i].copyWith(line: i + 1);
      }
      notifyListeners();
    }
  }

  // Clear cart
  void clearCart() {
    _cartItems.clear();
    _selectedSupplier = null;
    _reference = null;
    _comment = null;
    _mode = 'receive';
    _stockDestination = null;
    notifyListeners();
  }

  /// Full reset between user sessions (provider is app-root-scoped).
  void resetForNewSession() {
    clearCart();
    _stockLocation = null;
    _paymentType = 'Cash';
  }

  // Set receiving mode ('receive', 'return', or 'requisition')
  void setMode(String mode) {
    _mode = mode;
    if (mode != 'requisition') {
      _stockDestination = null;
    }
    notifyListeners();
  }

  // Set the destination stock location for a requisition
  void setStockDestination(int? locationId) {
    _stockDestination = locationId;
    notifyListeners();
  }

  // Set supplier
  void setSupplier(Supplier? supplier) {
    _selectedSupplier = supplier;
    notifyListeners();
  }

  // Set payment type
  void setPaymentType(String type) {
    _paymentType = type;
    notifyListeners();
  }

  // Set reference
  void setReference(String? ref) {
    _reference = ref;
    notifyListeners();
  }

  // Set comment
  void setComment(String? comm) {
    _comment = comm;
    notifyListeners();
  }

  // Set stock location
  void setStockLocation(int? location) {
    _stockLocation = location;
    notifyListeners();
  }

  // Create receiving from cart. The cart itself always holds one entry per
  // item at face-value quantity, regardless of mode -- 'how many units to
  // move'. Only here, at the boundary to the wire format, does a return
  // negate that quantity and a requisition split it into two linked lines
  // (-qty at the source, +qty at the destination), mirroring how the web's
  // requisition_complete() only doubles the cart at save time.
  Receiving createReceiving({int? employeeId}) {
    if (_stockLocation == null) {
      throw Exception('Stock location must be set before creating receiving');
    }

    List<ReceivingItem> itemsToSend;
    if (_mode == 'requisition') {
      if (_stockDestination == null) {
        throw Exception(
            'Destination stock location must be set for a requisition');
      }
      itemsToSend = [];
      for (final item in _cartItems) {
        itemsToSend.add(item.copyWith(
          line: itemsToSend.length + 1,
          quantity: -item.quantity,
          itemLocation: _stockLocation!,
        ));
        itemsToSend.add(item.copyWith(
          line: itemsToSend.length + 1,
          quantity: item.quantity,
          itemLocation: _stockDestination!,
        ));
      }
    } else if (_mode == 'return') {
      itemsToSend = _cartItems
          .map((item) => item.copyWith(quantity: -item.quantity))
          .toList();
    } else {
      itemsToSend = _cartItems;
    }

    return Receiving(
      supplierId: _selectedSupplier?.supplierId,
      employeeId: employeeId,
      comment: _comment,
      reference: _reference,
      paymentType: _paymentType,
      stockLocation: _stockLocation!,
      items: itemsToSend,
      mode: _mode,
      stockSource: _mode == 'requisition' ? _stockLocation : null,
      stockDestination: _mode == 'requisition' ? _stockDestination : null,
    );
  }

  // Get item by ID from cart
  ReceivingItem? getItemById(int itemId) {
    try {
      return _cartItems.firstWhere((item) => item.itemId == itemId);
    } catch (e) {
      return null;
    }
  }

  // Check if item is in cart
  bool isInCart(int itemId) {
    return _cartItems.any((item) => item.itemId == itemId);
  }

  // Get cart item quantity for specific item
  double getItemQuantity(int itemId) {
    final item = getItemById(itemId);
    return item?.quantity ?? 0;
  }

  // Increment item quantity
  void incrementQuantity(int index) {
    if (index >= 0 && index < _cartItems.length) {
      final currentQty = _cartItems[index].quantity;
      updateQuantity(index, currentQty + 1);
    }
  }

  // Decrement item quantity
  void decrementQuantity(int index) {
    if (index >= 0 && index < _cartItems.length) {
      final currentQty = _cartItems[index].quantity;
      updateQuantity(index, currentQty - 1);
    }
  }

  // Quick add item with default quantity
  void quickAddItem(Item item) {
    addItem(item, quantity: 1);
  }

  // Validate cart before creating receiving
  String? validateCart() {
    if (_cartItems.isEmpty) {
      return 'Cart is empty. Add items to continue.';
    }

    if (_mode == 'receive' && _selectedSupplier == null) {
      return 'Please select a supplier.';
    }

    if (_stockLocation == null) {
      return 'Stock location is not set. Please go back and try again.';
    }

    if (_mode == 'requisition') {
      if (_stockDestination == null) {
        return 'Please select a destination stock location.';
      }
      if (_stockDestination == _stockLocation) {
        return 'Destination must be a different stock location from the source.';
      }
    }

    // Check for items with zero or negative quantity
    for (var item in _cartItems) {
      if (item.quantity <= 0) {
        return 'Item "${item.itemName}" has invalid quantity.';
      }
      if (item.costPrice < 0) {
        return 'Item "${item.itemName}" has invalid cost price.';
      }
    }

    return null; // Valid
  }

  // Get cart summary
  Map<String, dynamic> getCartSummary() {
    return {
      'item_count': itemCount,
      'total_quantity': totalQuantity,
      'total_cost': total,
      'supplier': _selectedSupplier?.companyName ?? 'No supplier',
      'payment_type': _paymentType,
    };
  }
}
