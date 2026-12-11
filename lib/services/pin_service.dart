import 'dart:convert';
import 'package:crypto/crypto.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

/// Result of checking an entered PIN against the stored hash.
enum PinVerifyResult {
  success,
  wrongPin,
  /// Too many wrong PINs in a row -- the PIN has been disabled and the user
  /// must fall back to a full username/password login (same recovery the
  /// biometric flow offers when it has no saved credentials).
  lockedOut,
}

/// Service for quick PIN login.
///
/// This is deliberately the *same mechanism* [BiometricService] already
/// uses, not a parallel auth path: the username/password from the last full
/// login are cached securely on this device (flutter_secure_storage), and a
/// correct PIN only authorizes retrieving them to drive a normal
/// `AuthProvider.login()` call -- which itself goes online-first with an
/// automatic offline fallback, exactly like typing the password would.
///
/// The PIN digits themselves are never stored. Only a salted SHA-256 hash is
/// kept, mirroring the salted-hash pattern `AuthProvider._hashPassword`
/// already uses for its own offline-credential cache.
///
/// This cache is independent from [BiometricService]'s -- many of the phones
/// this feature targets have no fingerprint sensor at all, so biometric is
/// never enabled on them and its credential cache would simply be empty.
class PinService {
  // Same recovery behavior as BiometricService/ApiService: reset
  // undecryptable storage (post-restore Keystore mismatch) instead of
  // failing every read.
  final FlutterSecureStorage _secureStorage = const FlutterSecureStorage(
    aOptions: AndroidOptions(resetOnError: true),
    // The default Data Protection Keychain requires a real Apple Developer
    // Team-signed build (see macos/Runner/*.entitlements); this desktop
    // build isn't, so it falls back to the legacy keychain instead.
    mOptions: MacOsOptions(useDataProtectionKeyChain: false),
  );

  static const String _keyPinEnabled = 'pin_login_enabled';
  static const String _keyPinUsername = 'pin_login_username';
  static const String _keyPinPassword = 'pin_login_password';
  static const String _keyPinHash = 'pin_login_hash';
  static const String _keyPinSalt = 'pin_login_salt';
  static const String _keyPinFailedAttempts = 'pin_login_failed_attempts';

  /// PIN length -- short on purpose, this is for speed not high security;
  /// the underlying session/token security is unchanged from a normal login.
  static const int pinLength = 4;

  /// Wrong PINs allowed before falling back to a full password login.
  static const int maxAttempts = 5;

  String _hashPin(String pin, String salt) {
    final bytes = utf8.encode(pin + salt);
    return sha256.convert(bytes).toString();
  }

  /// Whether a PIN has been set up for this device.
  Future<bool> isPinEnabled() async {
    try {
      final enabled = await _secureStorage.read(key: _keyPinEnabled);
      return enabled == 'true';
    } catch (e) {
      print('❌ Error checking PIN enabled status: $e');
      return false;
    }
  }

  /// The account the PIN was set up for, so the login screen can offer
  /// "Ingia na PIN" scoped to the last-logged-in account on this device --
  /// the same scope biometric already has.
  Future<String?> getUsername() async {
    try {
      return await _secureStorage.read(key: _keyPinUsername);
    } catch (e) {
      print('❌ Error reading PIN username: $e');
      return null;
    }
  }

  /// Enable PIN login: hash+salt the PIN and cache the username/password the
  /// same way [BiometricService.enableBiometric] does, so a verified PIN can
  /// drive the exact same `AuthProvider.login()` call biometric success does.
  Future<void> enablePin({
    required String username,
    required String password,
    required String pin,
  }) async {
    try {
      final salt = '$username${DateTime.now().millisecondsSinceEpoch}';
      final hash = _hashPin(pin, salt);

      await _secureStorage.write(key: _keyPinEnabled, value: 'true');
      await _secureStorage.write(key: _keyPinUsername, value: username);
      await _secureStorage.write(key: _keyPinPassword, value: password);
      await _secureStorage.write(key: _keyPinHash, value: hash);
      await _secureStorage.write(key: _keyPinSalt, value: salt);
      await _secureStorage.write(key: _keyPinFailedAttempts, value: '0');

      print('✅ PIN login credentials saved successfully');
    } catch (e) {
      print('❌ Failed to save PIN credentials: $e');
      rethrow;
    }
  }

  /// Disable PIN login and clear everything cached for it.
  Future<void> disablePin() async {
    try {
      await _secureStorage.delete(key: _keyPinEnabled);
      await _secureStorage.delete(key: _keyPinUsername);
      await _secureStorage.delete(key: _keyPinPassword);
      await _secureStorage.delete(key: _keyPinHash);
      await _secureStorage.delete(key: _keyPinSalt);
      await _secureStorage.delete(key: _keyPinFailedAttempts);

      print('✅ PIN login credentials cleared');
    } catch (e) {
      print('❌ Failed to clear PIN credentials: $e');
      rethrow;
    }
  }

  /// Credentials cached for the quick-unlock login call -- same shape as
  /// [BiometricService.getSavedCredentials].
  Future<Map<String, String?>> getSavedCredentials() async {
    try {
      final username = await _secureStorage.read(key: _keyPinUsername);
      final password = await _secureStorage.read(key: _keyPinPassword);
      return {'username': username, 'password': password};
    } catch (e) {
      print('❌ Error retrieving PIN-saved credentials: $e');
      return {'username': null, 'password': null};
    }
  }

  /// Verify an entered PIN against the stored salted hash. Tracks failed
  /// attempts and disables the PIN (forcing a full password login) once
  /// [maxAttempts] is reached.
  Future<PinVerifyResult> verifyPin(String pin) async {
    try {
      final storedHash = await _secureStorage.read(key: _keyPinHash);
      final salt = await _secureStorage.read(key: _keyPinSalt);
      if (storedHash == null || salt == null) {
        return PinVerifyResult.wrongPin;
      }

      if (_hashPin(pin, salt) == storedHash) {
        await _secureStorage.write(key: _keyPinFailedAttempts, value: '0');
        return PinVerifyResult.success;
      }

      final attemptsStr = await _secureStorage.read(key: _keyPinFailedAttempts);
      final attempts = (int.tryParse(attemptsStr ?? '0') ?? 0) + 1;

      if (attempts >= maxAttempts) {
        await disablePin();
        return PinVerifyResult.lockedOut;
      }

      await _secureStorage.write(
        key: _keyPinFailedAttempts,
        value: attempts.toString(),
      );
      return PinVerifyResult.wrongPin;
    } catch (e) {
      print('❌ Error verifying PIN: $e');
      return PinVerifyResult.wrongPin;
    }
  }

  /// Attempts left before the PIN is disabled -- used to tell the user how
  /// many more tries they have after a wrong entry.
  Future<int> getRemainingAttempts() async {
    try {
      final attemptsStr = await _secureStorage.read(key: _keyPinFailedAttempts);
      final attempts = int.tryParse(attemptsStr ?? '0') ?? 0;
      return maxAttempts - attempts;
    } catch (e) {
      return maxAttempts;
    }
  }
}
