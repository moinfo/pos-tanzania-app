import 'package:flutter/material.dart';
import '../services/pin_service.dart';
import '../utils/constants.dart';
import '../widgets/numeric_keypad.dart';

/// Quick-login PIN entry, pushed on top of LoginScreen.
///
/// PIN verification itself is just a local hash comparison ([PinService]).
/// Once the PIN matches, [onPinVerified] is called -- that's where
/// LoginScreen actually logs in, using the username/password cached for PIN
/// unlock, through the exact same `AuthProvider.login()` call (and the same
/// online-first/offline-fallback behavior) a biometric or typed-password
/// login uses. [onPinVerified] returns whether that login succeeded, so a
/// connectivity failure can be shown here without touching the PIN itself.
///
/// On a locked-out PIN (too many wrong attempts) or on giving up, this
/// screen just pops -- LoginScreen's username/password fields underneath
/// are the fallback, so no separate "switch to password" plumbing is needed.
class PinLoginScreen extends StatefulWidget {
  final String username;
  final PinService pinService;
  final Future<bool> Function() onPinVerified;

  const PinLoginScreen({
    super.key,
    required this.username,
    required this.pinService,
    required this.onPinVerified,
  });

  @override
  State<PinLoginScreen> createState() => _PinLoginScreenState();
}

class _PinLoginScreenState extends State<PinLoginScreen> {
  String _enteredPin = '';
  String? _errorText;
  bool _isBusy = false;

  void _onDigitTap(String digit) {
    if (_isBusy || _enteredPin.length >= PinService.pinLength) return;

    setState(() {
      _errorText = null;
      _enteredPin += digit;
    });

    if (_enteredPin.length == PinService.pinLength) {
      _handlePinComplete();
    }
  }

  void _onBackspaceTap() {
    if (_isBusy || _enteredPin.isEmpty) return;
    setState(() {
      _errorText = null;
      _enteredPin = _enteredPin.substring(0, _enteredPin.length - 1);
    });
  }

  Future<void> _handlePinComplete() async {
    setState(() => _isBusy = true);

    final result = await widget.pinService.verifyPin(_enteredPin);

    switch (result) {
      case PinVerifyResult.success:
        final loginSucceeded = await widget.onPinVerified();
        if (!mounted) return;
        if (!loginSucceeded) {
          setState(() {
            _isBusy = false;
            _enteredPin = '';
            _errorText = 'Imeshindikana kuingia. Angalia mtandao na ujaribu tena.';
          });
        }
        // On success, onPinVerified() has already navigated away.
        break;

      case PinVerifyResult.wrongPin:
        final remaining = await widget.pinService.getRemainingAttempts();
        if (!mounted) return;
        setState(() {
          _isBusy = false;
          _enteredPin = '';
          _errorText = 'PIN si sahihi. Majaribio yaliyobaki: $remaining.';
        });
        break;

      case PinVerifyResult.lockedOut:
        if (!mounted) return;
        await showDialog<void>(
          context: context,
          builder: (context) => AlertDialog(
            title: const Text('Majaribio Yamezidi'),
            content: const Text(
              'Umejaribu PIN isiyo sahihi mara nyingi. Tafadhali ingia kwa '
              'kutumia username na password yako.',
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.of(context).pop(),
                child: const Text('Sawa'),
              ),
            ],
          ),
        );
        if (mounted) Navigator.of(context).pop();
        break;
    }
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;

    return Scaffold(
      backgroundColor: isDark ? AppColors.darkBackground : AppColors.lightBackground,
      appBar: AppBar(
        title: const Text('Ingia na PIN'),
        backgroundColor: isDark ? AppColors.darkCard : AppColors.primary,
        foregroundColor: Colors.white,
        elevation: 0,
        leading: IconButton(
          icon: const Icon(Icons.close),
          onPressed: () => Navigator.of(context).pop(),
        ),
      ),
      body: SafeArea(
        child: Column(
          children: [
            const SizedBox(height: 32),
            Text(
              widget.username,
              style: TextStyle(
                fontSize: 18,
                fontWeight: FontWeight.w600,
                color: isDark ? AppColors.darkText : AppColors.text,
              ),
            ),
            const SizedBox(height: 4),
            Text(
              'Weka PIN yako',
              style: TextStyle(
                fontSize: 14,
                color: isDark ? AppColors.darkTextLight : AppColors.textLight,
              ),
            ),
            const SizedBox(height: 24),
            PinDotsIndicator(
              length: PinService.pinLength,
              filled: _enteredPin.length,
              isDark: isDark,
              hasError: _errorText != null,
            ),
            const SizedBox(height: 16),
            SizedBox(
              height: 36,
              child: _errorText != null
                  ? Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 24),
                      child: Text(
                        _errorText!,
                        textAlign: TextAlign.center,
                        style: const TextStyle(color: AppColors.error, fontSize: 13),
                      ),
                    )
                  : (_isBusy
                      ? const SizedBox(
                          width: 20,
                          height: 20,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : null),
            ),
            const Spacer(),
            NumericKeypad(
              isDark: isDark,
              onDigitTap: _onDigitTap,
              onBackspaceTap: _onBackspaceTap,
            ),
            const SizedBox(height: 16),
            TextButton(
              onPressed: _isBusy ? null : () => Navigator.of(context).pop(),
              child: Text(
                'Tumia Password Badala Yake',
                style: TextStyle(
                  color: isDark ? AppColors.darkTextLight : AppColors.textLight,
                ),
              ),
            ),
            const SizedBox(height: 16),
          ],
        ),
      ),
    );
  }
}
