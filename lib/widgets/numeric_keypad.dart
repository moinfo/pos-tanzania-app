import 'package:flutter/material.dart';
import '../utils/constants.dart';

/// Minimal numeric keypad used for PIN entry/setup screens.
///
/// Emits '0'-'9' for digit taps, and null for the backspace key. There was
/// no existing keypad widget in lib/widgets to reuse, so this one is kept
/// deliberately small and specific to PIN entry rather than a general
/// numeric-input widget.
class NumericKeypad extends StatelessWidget {
  final ValueChanged<String> onDigitTap;
  final VoidCallback onBackspaceTap;
  final bool isDark;
  final bool onColoredBackground;

  const NumericKeypad({
    super.key,
    required this.onDigitTap,
    required this.onBackspaceTap,
    this.isDark = false,
    this.onColoredBackground = false,
  });

  Color get _keyColor =>
      onColoredBackground ? Colors.white : (isDark ? AppColors.darkText : AppColors.text);

  @override
  Widget build(BuildContext context) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        _row(['1', '2', '3']),
        const SizedBox(height: 12),
        _row(['4', '5', '6']),
        const SizedBox(height: 12),
        _row(['7', '8', '9']),
        const SizedBox(height: 12),
        _row(['', '0', 'backspace']),
      ],
    );
  }

  Widget _row(List<String> keys) {
    return Row(
      mainAxisAlignment: MainAxisAlignment.spaceEvenly,
      children: keys.map((key) => _buildKey(key)).toList(),
    );
  }

  Widget _buildKey(String key) {
    if (key.isEmpty) {
      return const SizedBox(width: 72, height: 72);
    }

    if (key == 'backspace') {
      return SizedBox(
        width: 72,
        height: 72,
        child: IconButton(
          onPressed: onBackspaceTap,
          icon: Icon(Icons.backspace_outlined, color: _keyColor, size: 24),
        ),
      );
    }

    return SizedBox(
      width: 72,
      height: 72,
      child: Material(
        color: Colors.transparent,
        shape: const CircleBorder(),
        child: InkWell(
          customBorder: const CircleBorder(),
          onTap: () => onDigitTap(key),
          child: Center(
            child: Text(
              key,
              style: TextStyle(
                fontSize: 28,
                fontWeight: FontWeight.w600,
                color: _keyColor,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Row of dot indicators showing how many PIN digits have been entered.
class PinDotsIndicator extends StatelessWidget {
  final int length;
  final int filled;
  final bool isDark;
  final bool onColoredBackground;
  final bool hasError;

  const PinDotsIndicator({
    super.key,
    required this.length,
    required this.filled,
    this.isDark = false,
    this.onColoredBackground = false,
    this.hasError = false,
  });

  @override
  Widget build(BuildContext context) {
    final filledColor = hasError
        ? AppColors.error
        : (onColoredBackground ? Colors.white : AppColors.primary);
    final emptyColor = onColoredBackground
        ? Colors.white.withOpacity(0.3)
        : (isDark ? AppColors.darkDivider : AppColors.lightDivider);

    return Row(
      mainAxisAlignment: MainAxisAlignment.center,
      children: List.generate(length, (index) {
        final isFilled = index < filled;
        return Container(
          margin: const EdgeInsets.symmetric(horizontal: 8),
          width: 16,
          height: 16,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            color: isFilled ? filledColor : Colors.transparent,
            border: Border.all(
              color: isFilled ? filledColor : emptyColor,
              width: 2,
            ),
          ),
        );
      }),
    );
  }
}
