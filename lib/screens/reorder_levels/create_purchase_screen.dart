import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../../models/reorder_level.dart';
import '../../models/receiving.dart';
import '../../models/supplier.dart';
import '../../models/stock_location.dart';
import '../../providers/theme_provider.dart';
import '../../providers/connectivity_provider.dart';
import '../../providers/offline_provider.dart';
import '../../providers/location_provider.dart';
import '../../services/api_service.dart';
import '../../utils/constants.dart';

class _PurchaseLine {
  final int itemId;
  final String name;
  final double? piecesPerCarton;
  final double costPerCarton;
  final TextEditingController quantityController;
  bool included;

  _PurchaseLine({
    required this.itemId,
    required this.name,
    required this.piecesPerCarton,
    required this.costPerCarton,
    required int initialCartons,
  })  : quantityController = TextEditingController(text: initialCartons.toString()),
        included = initialCartons > 0;
}

/// Lightweight confirm-and-send screen for turning a Stock Planner buying
/// list into a purchase: pick supplier + location, adjust quantities, then
/// POST /api/receivings/create directly (no reuse of the full manual-entry
/// NewReceivingScreen -- this is pre-filled from computed buy quantities).
class CreatePurchaseScreen extends StatefulWidget {
  final BuyingListResponse buyingList;

  const CreatePurchaseScreen({super.key, required this.buyingList});

  @override
  State<CreatePurchaseScreen> createState() => _CreatePurchaseScreenState();
}

class _CreatePurchaseScreenState extends State<CreatePurchaseScreen> {
  final ApiService _apiService = ApiService();

  late List<_PurchaseLine> _lines;
  Supplier? _supplier;
  StockLocation? _location;
  bool _isSubmitting = false;

  @override
  void initState() {
    super.initState();
    _lines = widget.buyingList.lines
        .map((l) => _PurchaseLine(
              itemId: l.itemId,
              name: l.name,
              piecesPerCarton: l.piecesPerCarton,
              costPerCarton: l.costPerCarton,
              initialCartons: l.cartons,
            ))
        .toList();
    _location = context.read<LocationProvider>().selectedLocation;
  }

  @override
  void dispose() {
    for (final line in _lines) {
      line.quantityController.dispose();
    }
    super.dispose();
  }

  Future<void> _pickSupplier() async {
    final connectivityProvider = context.read<ConnectivityProvider>();
    final offlineProvider = context.read<OfflineProvider>();

    List<Supplier> suppliers;
    if (!connectivityProvider.isOnline && offlineProvider.isInitialized) {
      final offlineSuppliers = await offlineProvider.getOfflineSuppliers();
      suppliers = offlineSuppliers
          .map((data) => Supplier.fromJson({...data, 'supplier_id': data['person_id']}))
          .toList();
    } else {
      final response = await _apiService.getSuppliers();
      if (response.isSuccess && response.data != null) {
        suppliers = response.data!;
      } else if (offlineProvider.isInitialized) {
        final offlineSuppliers = await offlineProvider.getOfflineSuppliers();
        suppliers = offlineSuppliers
            .map((data) => Supplier.fromJson({...data, 'supplier_id': data['person_id']}))
            .toList();
      } else {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text(response.message ?? 'Failed to load suppliers')),
          );
        }
        return;
      }
    }

    if (!mounted) return;
    final chosen = await showModalBottomSheet<Supplier>(
      context: context,
      isScrollControlled: true,
      builder: (context) => DraggableScrollableSheet(
        initialChildSize: 0.6,
        expand: false,
        builder: (context, controller) => ListView.builder(
          controller: controller,
          itemCount: suppliers.length,
          itemBuilder: (context, index) {
            final supplier = suppliers[index];
            return ListTile(
              title: Text(supplier.companyName),
              subtitle: Text('Balance: ${supplier.balance.toStringAsFixed(0)} TSh'),
              onTap: () => Navigator.pop(context, supplier),
            );
          },
        ),
      ),
    );
    if (chosen != null && mounted) setState(() => _supplier = chosen);
  }

  Future<void> _submit() async {
    if (_supplier == null) {
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('Choose a supplier first')));
      return;
    }
    if (_location == null) {
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('Choose a stock location first')));
      return;
    }

    final items = <ReceivingItem>[];
    var line = 0;
    for (final l in _lines) {
      if (!l.included) continue;
      final qty = double.tryParse(l.quantityController.text) ?? 0;
      if (qty <= 0) continue;
      line++;
      items.add(ReceivingItem(
        itemId: l.itemId,
        itemName: l.name,
        line: line,
        quantity: qty,
        costPrice: l.costPerCarton,
        unitPrice: l.costPerCarton,
        itemLocation: _location!.locationId,
      ));
    }

    if (items.isEmpty) {
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('Add at least one item with a quantity')));
      return;
    }

    setState(() => _isSubmitting = true);
    final response = await _apiService.createReceiving(Receiving(
      supplierId: _supplier!.supplierId,
      stockLocation: _location!.locationId,
      mode: 'receive',
      items: items,
    ));
    if (!mounted) return;
    setState(() => _isSubmitting = false);

    if (response.isSuccess) {
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('Purchase recorded'), backgroundColor: AppColors.success));
      Navigator.pop(context);
    } else {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(response.message ?? 'Failed to create purchase'), backgroundColor: AppColors.error),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final isDark = context.watch<ThemeProvider>().isDarkMode;
    final locations = context.watch<LocationProvider>().allowedLocations;

    return Scaffold(
      backgroundColor: isDark ? AppColors.darkBackground : AppColors.lightBackground,
      appBar: AppBar(
        title: const Text('Create Purchase'),
        backgroundColor: AppColors.primary,
        foregroundColor: Colors.white,
      ),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Card(
            child: ListTile(
              leading: const Icon(Icons.local_shipping_outlined),
              title: Text(_supplier?.companyName ?? 'Choose supplier'),
              trailing: const Icon(Icons.chevron_right),
              onTap: _pickSupplier,
            ),
          ),
          Card(
            child: DropdownButtonFormField<StockLocation>(
              decoration: const InputDecoration(
                  prefixIcon: Icon(Icons.store_outlined), border: InputBorder.none, contentPadding: EdgeInsets.all(12)),
              initialValue: locations.any((l) => l.locationId == _location?.locationId) ? _location : null,
              hint: const Text('Choose stock location'),
              items: locations
                  .map((l) => DropdownMenuItem(value: l, child: Text(l.locationName)))
                  .toList(),
              onChanged: (v) => setState(() => _location = v),
            ),
          ),
          const SizedBox(height: 16),
          Text('Items (${_lines.where((l) => l.included).length})',
              style: const TextStyle(fontWeight: FontWeight.w600)),
          const SizedBox(height: 8),
          for (final line in _lines)
            Card(
              child: CheckboxListTile(
                value: line.included,
                onChanged: (v) => setState(() => line.included = v ?? false),
                title: Text(line.name),
                subtitle: Row(
                  children: [
                    const Text('Cartons: '),
                    SizedBox(
                      width: 60,
                      child: TextField(
                        controller: line.quantityController,
                        enabled: line.included,
                        keyboardType: TextInputType.number,
                        decoration: const InputDecoration(isDense: true, border: OutlineInputBorder()),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Text('@ ${line.costPerCarton.toStringAsFixed(0)} TSh'),
                  ],
                ),
              ),
            ),
        ],
      ),
      bottomNavigationBar: SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: ElevatedButton(
            onPressed: _isSubmitting ? null : _submit,
            style: ElevatedButton.styleFrom(
                minimumSize: const Size.fromHeight(48),
                backgroundColor: AppColors.success,
                foregroundColor: Colors.white),
            child: _isSubmitting
                ? const SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                : const Text('Confirm purchase'),
          ),
        ),
      ),
    );
  }
}
