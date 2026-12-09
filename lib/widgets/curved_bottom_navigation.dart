import 'package:flutter/material.dart';
import '../utils/constants.dart';

/// A navigation item for the bottom navigation bar
class CurvedNavItem {
  final IconData icon;
  final String label;

  const CurvedNavItem({
    required this.icon,
    required this.label,
  });
}

/// Standard Material bottom navigation. Used to be a curved bar with a
/// rotating carousel and a raised center icon (Transform.translate inside a
/// custom-painted notch) -- that hit-test geometry proved unreliable to tap
/// on some devices (reported on Samsung phones), so this now wraps a plain
/// BottomNavigationBar, which gives every item a predictable, full-height
/// Material tap target everywhere. Kept as its own widget (name included)
/// so callers like AppBottomNavigation don't need to change.
class CurvedBottomNavigation extends StatelessWidget {
  final List<CurvedNavItem> items;
  final int currentIndex;
  final ValueChanged<int> onTap;
  final Color? backgroundColor;
  final Color? selectedItemColor;
  final Color? unselectedItemColor;

  const CurvedBottomNavigation({
    super.key,
    required this.items,
    required this.currentIndex,
    required this.onTap,
    this.backgroundColor,
    this.selectedItemColor,
    this.unselectedItemColor,
  });

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;

    return BottomNavigationBar(
      currentIndex: currentIndex,
      onTap: onTap,
      backgroundColor: backgroundColor ?? (isDark ? AppColors.darkCard : Colors.white),
      selectedItemColor: selectedItemColor ?? AppColors.primary,
      unselectedItemColor: unselectedItemColor ?? AppColors.textLight,
      type: BottomNavigationBarType.fixed,
      selectedFontSize: 12,
      unselectedFontSize: 11,
      items: items
          .map((item) => BottomNavigationBarItem(
                icon: Icon(item.icon),
                label: item.label,
              ))
          .toList(),
    );
  }
}
