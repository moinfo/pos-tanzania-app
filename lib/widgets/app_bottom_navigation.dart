import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../utils/constants.dart';
import '../screens/main_navigation.dart';
import '../providers/permission_provider.dart';
import '../providers/theme_provider.dart';
import '../models/permission_model.dart';
import '../services/api_service.dart';
import 'curved_bottom_navigation.dart';

class AppBottomNavigation extends StatelessWidget {
  final int currentIndex;
  final Function(int)? onTap;

  const AppBottomNavigation({
    super.key,
    this.currentIndex = -1,
    this.onTap,
  });

  void _handleTap(BuildContext context, int index) {
    if (onTap != null) {
      onTap!(index);
      return;
    }

    // Navigate to MainNavigation with the selected index
    Navigator.of(context).pushAndRemoveUntil(
      MaterialPageRoute(
        builder: (context) => MainNavigation(initialIndex: index),
      ),
      (route) => false, // Remove all previous routes
    );
  }

  /// Build navigation items matching MainNavigation structure exactly
  /// IMPORTANT: Must match MainNavigation._screenConfigs order for correct index mapping
  /// - SADA: Home, Sales, Expenses, Cash, Banking, Summary
  /// - Leruma: Home, Sales, Expenses, Seller, Summary (own Financial Banking instead)
  List<Map<String, dynamic>> _buildNavItems() {
    final isLeruma = ApiService.currentClient?.id == 'leruma';
    final hasFinancialBanking = ApiService.currentClient?.features.hasFinancialBanking ?? false;

    final items = <Map<String, dynamic>>[
      {
        'icon': Icons.home,
        'label': 'Home',
        'permission': PermissionIds.home,
      },
      {
        'icon': Icons.point_of_sale,
        'label': 'Sales',
        'permission': PermissionIds.sales,
      },
      {
        'icon': Icons.receipt_long,
        'label': 'Expenses',
        'permission': PermissionIds.expenses,
      },
    ];

    // Cash Submit - hidden for Leruma (they use their own Seller flow).
    // Label shortened to "Cash" so it doesn't clip in the bottom nav.
    if (!isLeruma) {
      items.add({
        'icon': Icons.attach_money,
        'label': 'Cash',
        'permission': PermissionIds.cashSubmit,
      });
    }

    // Banking - hidden for clients using Financial Banking instead (Leruma)
    if (!hasFinancialBanking) {
      items.add({
        'icon': Icons.account_balance,
        'label': 'Banking',
        'permission': PermissionIds.cashSubmitBanking,
      });
    }

    // Add Seller screen for Leruma only
    if (isLeruma) {
      items.add({
        'icon': Icons.person_outline,
        'label': 'Seller',
        'permission': PermissionIds.cashSubmitSellerReport,
      });
    }

    // Summary - kept last in the bottom nav per request.
    items.add({
      'icon': Icons.summarize,
      'label': 'Summary',
      'permission': PermissionIds.cashSubmit,
    });

    // Contracts, Shops and Reports moved out of the bottom nav into the
    // drawer only -- keep this list matching MainNavigation._buildScreenConfigs.

    return items;
  }

  @override
  Widget build(BuildContext context) {
    final permissionProvider = Provider.of<PermissionProvider>(context);
    final themeProvider = Provider.of<ThemeProvider>(context);
    final isDark = themeProvider.isDarkMode;

    // Get navigation items (matches MainNavigation structure)
    final allNavItems = _buildNavItems();

    // Filter items based on permissions
    final availableItems = <CurvedNavItem>[];
    final Map<int, int> indexMapping = {}; // Maps display index to original index

    for (int i = 0; i < allNavItems.length; i++) {
      final item = allNavItems[i];
      final permission = item['permission'] as String;

      // Check if user has permission (module or any sub-permission)
      if (permissionProvider.hasPermission(permission) ||
          permissionProvider.hasModulePermission(permission)) {
        indexMapping[availableItems.length] = i;
        availableItems.add(
          CurvedNavItem(
            icon: item['icon'] as IconData,
            label: item['label'] as String,
          ),
        );
      }
    }

    // If no items available or only 1 item, don't show bottom nav
    if (availableItems.length <= 1) {
      return const SizedBox.shrink();
    }

    // Map current index to display index
    int displayIndex = 0;
    if (currentIndex >= 0) {
      for (int i = 0; i < indexMapping.length; i++) {
        if (indexMapping[i] == currentIndex) {
          displayIndex = i;
          break;
        }
      }
    }

    return CurvedBottomNavigation(
      currentIndex: displayIndex >= 0 && displayIndex < availableItems.length ? displayIndex : 0,
      onTap: (displayIndex) {
        // Map display index back to original index
        final originalIndex = indexMapping[displayIndex] ?? 0;
        _handleTap(context, originalIndex);
      },
      selectedItemColor: AppColors.primary,
      unselectedItemColor: isDark ? Colors.white54 : AppColors.textLight,
      backgroundColor: isDark ? AppColors.darkCard : Colors.white,
      items: availableItems,
    );
  }
}
