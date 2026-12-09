import 'package:flutter/material.dart';
import '../services/pin_service.dart';
import '../utils/constants.dart';
import '../widgets/numeric_keypad.dart';

/// Lets the user set up a quick-login PIN right after a full-credential
/// login, mirroring the biometric enrollment flow: the username/password
/// just used to log in are cached for [PinService] exactly like
/// BiometricService caches them, so a correct PIN later drives the same
/// real `AuthProvider.login()` call.
///
/// Flow: enter a 4-digit PIN, then enter it again to confirm. On success,
/// pops `true`; the caller (LoginScreen) shows its own confirmation.
class PinSetupScreen extends StatefulWidget {
  final String username;
  final String password;
  final PinService pinService;

  const PinSetupScreen({
    super.key,
    required this.username,
    required this.password,
    required this.pinService,
  });

  @override
  State<PinSetupScreen> createState() => _PinSetupScreenState();
}

class _PinSetupScreenState extends State<PinSetupScreen> {
  String _firstPin = '';
  String _enteredPin = '';
  bool _isConfirmStep = false;
  String? _errorText;
  bool _isSaving = false;

  void _onDigitTap(String digit) {
    if (_isSaving || _enteredPin.length >= PinService.pinLength) return;

    setState(() {
      _errorText = null;
      _enteredPin += digit;
    });

    if (_enteredPin.length == PinService.pinLength) {
      _handlePinComplete();
    }
  }

  void _onBackspaceTap() {
    if (_isSaving || _enteredPin.isEmpty) return;
    setState(() {
      _errorText = null;
      _enteredPin = _enteredPin.substring(0, _enteredPin.length - 1);
    });
  }

  Future<void> _handlePinComplete() async {
    if (!_isConfirmStep) {
      // Move to the confirm step.
      setState(() {
        _firstPin = _enteredPin;
        _enteredPin = '';
        _isConfirmStep = true;
      });
      return;
    }

    // Confirm step -- the two entries must match.
    if (_enteredPin != _firstPin) {
      setState(() {
        _errorText = 'PIN hazifanani. Jaribu tena.';
        _firstPin = '';
        _enteredPin = '';
        _isConfirmStep = false;
      });
      return;
    }

    setState(() => _isSaving = true);
    try {
      await widget.pinService.enablePin(
        username: widget.username,
        password: widget.password,
        pin: _enteredPin,
      );
      if (mounted) Navigator.of(context).pop(true);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _isSaving = false;
        _errorText = 'Imeshindikana kuweka PIN. Jaribu tena.';
        _firstPin = '';
        _enteredPin = '';
        _isConfirmStep = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;

    return Scaffold(
      backgroundColor: isDark ? AppColors.darkBackground : AppColors.lightBackground,
      appBar: AppBar(
        title: const Text('Weka PIN ya Haraka'),
        backgroundColor: isDark ? AppColors.darkCard : AppColors.primary,
        foregroundColor: Colors.white,
        elevation: 0,
        leading: IconButton(
          icon: const Icon(Icons.close),
          onPressed: () => Navigator.of(context).pop(false),
        ),
      ),
      body: SafeArea(
        child: Column(
          children: [
            const SizedBox(height: 32),
            Text(
              _isConfirmStep ? 'Rudia PIN yako' : 'Weka PIN ya tarakimu 4',
              style: TextStyle(
                fontSize: 18,
                fontWeight: FontWeight.w600,
                color: isDark ? AppColors.darkText : AppColors.text,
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
              height: 20,
              child: _errorText != null
                  ? Text(
                      _errorText!,
                      style: const TextStyle(color: AppColors.error, fontSize: 13),
                    )
                  : (_isSaving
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
            const SizedBox(height: 32),
          ],
        ),
      ),
    );
  }
}
