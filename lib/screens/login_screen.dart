import 'dart:async';
import 'dart:ui';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:local_auth/local_auth.dart';
import 'package:package_info_plus/package_info_plus.dart';
import '../providers/auth_provider.dart';
import '../providers/location_provider.dart';
import '../providers/offline_provider.dart';
import '../providers/receiving_provider.dart';
import '../providers/sale_provider.dart';
import '../providers/theme_provider.dart';
import '../services/biometric_service.dart';
import '../services/pin_service.dart';
import '../services/api_service.dart';
import '../utils/platform_rules.dart';
import '../utils/constants.dart';
import '../widgets/glassmorphic_card.dart';
import '../widgets/offline_indicator.dart';
import '../widgets/christmas_hat.dart';
import '../widgets/falling_confetti.dart';
import '../config/clients_config.dart';
import 'main_navigation.dart';
import 'client_selector_screen.dart';
import 'landing/landing_screen.dart';
import 'register_screen.dart';
import 'portal/portal_dashboard_screen.dart';
import 'pin_setup_screen.dart';
import 'pin_login_screen.dart';
import '../services/customer_api_service.dart';

class LoginScreen extends StatefulWidget {
  const LoginScreen({super.key});

  @override
  State<LoginScreen> createState() => _LoginScreenState();
}

class _LoginScreenState extends State<LoginScreen> {
  final _formKey = GlobalKey<FormState>();
  final _usernameController = TextEditingController();
  final _passwordController = TextEditingController();
  final BiometricService _biometricService = BiometricService();
  final PinService _pinService = PinService();

  bool _obscurePassword = true;
  bool _isBiometricAvailable = false;
  bool _isBiometricEnabled = false;
  String _biometricType = 'Biometric';
  bool _isPinEnabled = false;
  String? _pinUsername;
  String _appVersion = '';

  @override
  void initState() {
    super.initState();
    _initializeScreen();
  }

  @override
  void dispose() {
    _usernameController.dispose();
    _passwordController.dispose();
    super.dispose();
  }

  /// Initialize screen - check biometric availability and status
  Future<void> _initializeScreen() async {
    // Every logout path (explicit, 401, startup) lands here, so this is the
    // choke point to wipe the previous user's in-progress cart state before
    // the next user logs in — the providers are app-root-scoped and would
    // otherwise carry it across sessions. Deferred to after the first frame:
    // the resets call notifyListeners(), which is illegal mid-build.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      context.read<SaleProvider>().resetForNewSession();
      context.read<ReceivingProvider>().resetForNewSession();
    });
    // Load current client to ensure API calls use correct URL
    await ApiService.getCurrentClient();
    await _checkBiometricAvailability();
    await _checkIfBiometricEnabled();
    await _checkIfPinEnabled();
    await _loadAppVersion();
  }

  /// Load app version from package info
  Future<void> _loadAppVersion() async {
    final packageInfo = await PackageInfo.fromPlatform();
    setState(() {
      _appVersion = 'Version ${packageInfo.version}+${packageInfo.buildNumber}';
    });
  }

  /// Check if device supports biometric authentication
  Future<void> _checkBiometricAvailability() async {
    final isAvailable = await _biometricService.isBiometricAvailable();
    if (isAvailable) {
      final types = await _biometricService.getAvailableBiometrics();
      setState(() {
        _isBiometricAvailable = true;
        _biometricType = _biometricService.getBiometricTypeName(types);
      });
    }
  }

  /// Check if user has biometric enabled
  Future<void> _checkIfBiometricEnabled() async {
    final isEnabled = await _biometricService.isBiometricEnabled();
    setState(() {
      _isBiometricEnabled = isEnabled;
    });
  }

  /// Check if a quick-login PIN has been set up on this device
  Future<void> _checkIfPinEnabled() async {
    final isEnabled = await _pinService.isPinEnabled();
    final username = isEnabled ? await _pinService.getUsername() : null;
    if (!mounted) return;
    setState(() {
      _isPinEnabled = isEnabled;
      _pinUsername = username;
    });
  }

  /// Handle password login
  Future<void> _handleLogin() async {
    if (!_formKey.currentState!.validate()) return;

    final authProvider = context.read<AuthProvider>();
    final success = await authProvider.login(
      _usernameController.text.trim(),
      _passwordController.text,
    );

    if (success && mounted) {
      // Offer biometric enrollment if available and not already enabled
      if (_isBiometricAvailable && !_isBiometricEnabled) {
        await _offerBiometricEnrollment();
      }

      // Offer quick-PIN enrollment if not already set up on this device --
      // same idea as biometric enrollment above, just a different unlock
      // gesture (PIN instead of fingerprint/Face ID), so it's offered to
      // everyone regardless of whether this device even has biometric
      // hardware.
      if (mounted && !_isPinEnabled) {
        await _offerPinEnrollment();
      }

      if (mounted) await _completeSuccessfulLogin();
    } else if (mounted) {
      // Not a staff account -- try the customer self-service portal before
      // giving up, so there's one login form rather than staff needing a
      // separate "are you a customer?" screen. Only worth trying where
      // Contracts exists at all; mirrors Login::login_check() on the web.
      final hasContracts =
          ApiService.currentClient?.features.hasContracts ?? false;
      if (hasContracts && await _tryCustomerLogin()) return;

      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(authProvider.error ?? 'Login failed'),
          backgroundColor: AppColors.error,
        ),
      );
    }
  }

  /// Returns true (and navigates) if [_usernameController]/[_passwordController]
  /// matched a customer portal account instead of a staff one.
  Future<bool> _tryCustomerLogin() async {
    final response = await CustomerApiService().login(
      phone: _usernameController.text.trim(),
      password: _passwordController.text,
    );
    if (!response.isSuccess) return false;
    if (!mounted) return true;
    Navigator.of(context).pushReplacement(
      MaterialPageRoute(builder: (_) => const PortalDashboardScreen()),
    );
    return true;
  }

  /// Shared post-login tail: everything that happens after a login call
  /// (password, biometric, or PIN) succeeds. Pulled out of _handleLogin so
  /// biometric and PIN quick-unlock drive the exact same navigation/provider
  /// initialization instead of duplicating it.
  Future<void> _completeSuccessfulLogin() async {
    // Retry the offline master-data sync (items/customers/...) now that
    // we have a fresh token -- if OfflineProvider's own sync at app
    // launch ran before login (no token yet, or a stale one), it failed
    // silently and never recorded a timestamp, so this re-attempt is the
    // only thing that actually populates the cache for this session.
    unawaited(context.read<OfflineProvider>().syncMasterData());

    // Initialize location provider after successful login
    final locationProvider = context.read<LocationProvider>();
    await locationProvider.initialize();

    if (mounted) {
      Navigator.of(context).pushReplacement(
        MaterialPageRoute(builder: (_) => const MainNavigation()),
      );
    }
  }

  /// Runs the real login using a username/password cached for quick unlock
  /// (biometric or PIN) -- the same `AuthProvider.login()` call a typed
  /// password uses, with its own online-first/offline-fallback behavior.
  /// Returns whether the login succeeded.
  Future<bool> _loginWithCachedCredentials(
    Map<String, String?> credentials,
  ) async {
    final username = credentials['username'];
    final password = credentials['password'];
    if (username == null || password == null) return false;

    final authProvider = context.read<AuthProvider>();
    final success = await authProvider.login(username, password);

    if (success && mounted) {
      await _completeSuccessfulLogin();
      return true;
    }
    return success;
  }

  /// Handle biometric login
  Future<void> _loginWithBiometric() async {
    try {
      // 1. Authenticate with biometric
      final authenticated = await _biometricService.authenticate(
        localizedReason: 'Authenticate to login to POS Tanzania',
      );

      if (!authenticated) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
              content: Text('Biometric authentication failed'),
              backgroundColor: AppColors.error,
            ),
          );
        }
        return;
      }

      // 2. Get saved credentials
      final credentials = await _biometricService.getSavedCredentials();
      if (credentials['username'] == null || credentials['password'] == null) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
              content: Text(
                  'No saved credentials found. Please login with password.'),
              backgroundColor: AppColors.error,
            ),
          );
        }
        return;
      }

      // 3. Login with saved credentials
      final success = await _loginWithCachedCredentials(credentials);

      if (!success && mounted) {
        final authProvider = context.read<AuthProvider>();
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(authProvider.error ?? 'Login failed'),
            backgroundColor: AppColors.error,
          ),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Biometric login error: $e'),
            backgroundColor: AppColors.error,
          ),
        );
      }
    }
  }

  /// Handle PIN login -- called by [PinLoginScreen] once the entered PIN's
  /// hash has already matched. Mirrors _loginWithBiometric's step 2-3
  /// exactly, just with PIN-cached credentials instead of biometric-cached
  /// ones.
  Future<bool> _loginWithPin() async {
    final credentials = await _pinService.getSavedCredentials();
    return _loginWithCachedCredentials(credentials);
  }

  /// Push the PIN entry screen for quick login.
  Future<void> _showPinLogin() async {
    final username = _pinUsername ?? await _pinService.getUsername();
    if (!mounted || username == null) return;

    await Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => PinLoginScreen(
          username: username,
          pinService: _pinService,
          onPinVerified: _loginWithPin,
        ),
      ),
    );

    // The PIN may have been disabled by a lockout while that screen was
    // open, or the user may have come back to use the password fields --
    // refresh so the "Ingia na PIN" button disappears if it's gone.
    if (mounted) await _checkIfPinEnabled();
  }

  /// Offer quick-PIN setup after a successful full-credential login --
  /// same tone/weight as _offerBiometricEnrollment, just a different
  /// unlock gesture.
  Future<void> _offerPinEnrollment() async {
    final result = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Weka PIN ya Haraka?'),
        content: const Text(
          'Unaweza kuingia haraka ukitumia PIN ya tarakimu 4 badala ya '
          'kuandika password yako kila mara. Itahifadhiwa kwa usalama '
          'kwenye kifaa hiki.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('Sivyo Sasa'),
          ),
          ElevatedButton(
            onPressed: () => Navigator.of(context).pop(true),
            style: ElevatedButton.styleFrom(
              backgroundColor: AppColors.primary,
              foregroundColor: Colors.white,
            ),
            child: const Text('Weka PIN'),
          ),
        ],
      ),
    );

    if (result != true || !mounted) return;

    final setupResult = await Navigator.of(context).push<bool>(
      MaterialPageRoute(
        builder: (_) => PinSetupScreen(
          username: _usernameController.text.trim(),
          password: _passwordController.text,
          pinService: _pinService,
        ),
      ),
    );

    if (setupResult == true && mounted) {
      await _checkIfPinEnabled();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('PIN ya haraka imewekwa kwa mafanikio'),
            backgroundColor: AppColors.success,
          ),
        );
      }
    }
  }

  /// Offer biometric enrollment after successful password login
  Future<void> _offerBiometricEnrollment() async {
    final result = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Enable Biometric Login?'),
        content: Text(
          'Would you like to use $_biometricType for quick and secure login? '
          'Your credentials will be stored securely on this device.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('Not Now'),
          ),
          ElevatedButton(
            onPressed: () => Navigator.of(context).pop(true),
            style: ElevatedButton.styleFrom(
              backgroundColor: AppColors.primary,
              foregroundColor: Colors.white,
            ),
            child: const Text('Enable'),
          ),
        ],
      ),
    );

    if (result == true) {
      try {
        await _biometricService.enableBiometric(
          username: _usernameController.text.trim(),
          password: _passwordController.text,
        );

        setState(() {
          _isBiometricEnabled = true;
        });

        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text('$_biometricType login enabled successfully'),
              backgroundColor: AppColors.success,
            ),
          );
        }
      } catch (e) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text('Failed to enable biometric: $e'),
              backgroundColor: AppColors.error,
            ),
          );
        }
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final themeProvider = context.watch<ThemeProvider>();
    final isDark = themeProvider.isDarkMode;
    final client = ApiService.currentClient;
    final branding = client?.branding;
    final brandPrimary =
        branding != null ? Color(branding.primaryColor) : AppColors.primary;

    return Scaffold(
      backgroundColor: isDark ? AppColors.darkBackground : brandPrimary,
      body: SafeArea(
        child: Stack(
          children: [
            const Positioned.fill(child: FallingConfetti()),
            Center(
              child: SingleChildScrollView(
                padding: const EdgeInsets.all(24.0),
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    // App Logo
                    Stack(
                      clipBehavior: Clip.none,
                      children: [
                        Container(
                          width: 120,
                          height: 120,
                          padding: const EdgeInsets.all(16),
                          decoration: BoxDecoration(
                            color: isDark ? AppColors.darkCard : Colors.white,
                            borderRadius: BorderRadius.circular(20),
                            boxShadow: [
                              BoxShadow(
                                color: Colors.black.withOpacity(isDark ? 0.3 : 0.1),
                                blurRadius: 10,
                                offset: const Offset(0, 5),
                              ),
                            ],
                          ),
                          child: Image.asset(
                            client?.logoUrl ?? 'logo.png',
                            fit: BoxFit.contain,
                          ),
                        ),
                        Positioned(
                          top: -26,
                          left: 30,
                          child: Transform.rotate(
                            angle: -0.15,
                            child: const ChristmasHat(size: 46),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 24),

                    // App Title
                    Text(
                      branding?.appTitle ?? AppConstants.appName,
                      style: TextStyle(
                        fontSize: 32,
                        fontWeight: FontWeight.bold,
                        color: isDark ? AppColors.darkText : Colors.white,
                      ),
                    ),
                    const SizedBox(height: 8),
                    Text(
                      branding?.tagline ?? 'Making technology work for you',
                      style: TextStyle(
                        fontSize: 16,
                        color:
                            isDark ? AppColors.darkTextLight : Colors.white70,
                      ),
                    ),
                    const SizedBox(height: 48),

                    // Login Form Card with Glassmorphism
                    GlassmorphicCard(
                      isDark: isDark,
                      onColoredBackground:
                          !isDark, // Use glass style on colored background in light mode
                      borderRadius: 20,
                      padding: const EdgeInsets.all(24.0),
                      child: Form(
                        key: _formKey,
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            Text(
                              'Login',
                              style: TextStyle(
                                fontSize: 24,
                                fontWeight: FontWeight.bold,
                                color:
                                    isDark ? AppColors.darkText : Colors.white,
                              ),
                              textAlign: TextAlign.center,
                            ),
                            const SizedBox(height: 24),

                            // Username Field
                            TextFormField(
                              controller: _usernameController,
                              style: TextStyle(
                                color:
                                    isDark ? AppColors.darkText : Colors.white,
                              ),
                              decoration: InputDecoration(
                                labelText: 'Username',
                                labelStyle: TextStyle(
                                  color: isDark
                                      ? AppColors.darkTextLight
                                      : Colors.white70,
                                ),
                                prefixIcon: Icon(
                                  Icons.person,
                                  color: isDark
                                      ? AppColors.darkTextLight
                                      : Colors.white70,
                                ),
                                filled: true,
                                fillColor: isDark
                                    ? Colors.white.withOpacity(0.1)
                                    : Colors.white.withOpacity(0.2),
                                border: OutlineInputBorder(
                                  borderRadius: BorderRadius.circular(12),
                                  borderSide: BorderSide(
                                    color: Colors.white.withOpacity(0.3),
                                  ),
                                ),
                                enabledBorder: OutlineInputBorder(
                                  borderRadius: BorderRadius.circular(12),
                                  borderSide: BorderSide(
                                    color: Colors.white.withOpacity(0.3),
                                  ),
                                ),
                                focusedBorder: OutlineInputBorder(
                                  borderRadius: BorderRadius.circular(12),
                                  borderSide: BorderSide(
                                    color: Colors.white.withOpacity(0.6),
                                    width: 2,
                                  ),
                                ),
                              ),
                              validator: (value) {
                                if (value == null || value.isEmpty) {
                                  return 'Please enter your username';
                                }
                                return null;
                              },
                              textInputAction: TextInputAction.next,
                            ),
                            const SizedBox(height: 16),

                            // Password Field
                            TextFormField(
                              controller: _passwordController,
                              obscureText: _obscurePassword,
                              style: TextStyle(
                                color:
                                    isDark ? AppColors.darkText : Colors.white,
                              ),
                              decoration: InputDecoration(
                                labelText: 'Password',
                                labelStyle: TextStyle(
                                  color: isDark
                                      ? AppColors.darkTextLight
                                      : Colors.white70,
                                ),
                                prefixIcon: Icon(
                                  Icons.lock,
                                  color: isDark
                                      ? AppColors.darkTextLight
                                      : Colors.white70,
                                ),
                                suffixIcon: IconButton(
                                  icon: Icon(
                                    _obscurePassword
                                        ? Icons.visibility
                                        : Icons.visibility_off,
                                    color: isDark
                                        ? AppColors.darkTextLight
                                        : Colors.white70,
                                  ),
                                  onPressed: () {
                                    setState(() {
                                      _obscurePassword = !_obscurePassword;
                                    });
                                  },
                                ),
                                filled: true,
                                fillColor: isDark
                                    ? Colors.white.withOpacity(0.1)
                                    : Colors.white.withOpacity(0.2),
                                border: OutlineInputBorder(
                                  borderRadius: BorderRadius.circular(12),
                                  borderSide: BorderSide(
                                    color: Colors.white.withOpacity(0.3),
                                  ),
                                ),
                                enabledBorder: OutlineInputBorder(
                                  borderRadius: BorderRadius.circular(12),
                                  borderSide: BorderSide(
                                    color: Colors.white.withOpacity(0.3),
                                  ),
                                ),
                                focusedBorder: OutlineInputBorder(
                                  borderRadius: BorderRadius.circular(12),
                                  borderSide: BorderSide(
                                    color: Colors.white.withOpacity(0.6),
                                    width: 2,
                                  ),
                                ),
                              ),
                              validator: (value) {
                                if (value == null || value.isEmpty) {
                                  return 'Please enter your password';
                                }
                                return null;
                              },
                              textInputAction: TextInputAction.done,
                              onFieldSubmitted: (_) => _handleLogin(),
                            ),
                            const SizedBox(height: 24),

                            // Login Button
                            Consumer<AuthProvider>(
                              builder: (context, authProvider, child) {
                                return ElevatedButton(
                                  onPressed: authProvider.isLoading
                                      ? null
                                      : _handleLogin,
                                  style: ElevatedButton.styleFrom(
                                    backgroundColor:
                                        isDark ? brandPrimary : Colors.white,
                                    foregroundColor:
                                        isDark ? Colors.white : brandPrimary,
                                    padding: const EdgeInsets.symmetric(
                                      vertical: 16,
                                    ),
                                    shape: RoundedRectangleBorder(
                                      borderRadius: BorderRadius.circular(12),
                                    ),
                                    elevation: 2,
                                  ),
                                  child: authProvider.isLoading
                                      ? SizedBox(
                                          height: 20,
                                          width: 20,
                                          child: CircularProgressIndicator(
                                            color: isDark
                                                ? Colors.white
                                                : brandPrimary,
                                            strokeWidth: 2,
                                          ),
                                        )
                                      : const Text(
                                          'Login',
                                          style: TextStyle(
                                            fontSize: 16,
                                            fontWeight: FontWeight.bold,
                                          ),
                                        ),
                                );
                              },
                            ),

                            // Create Account (only for clients with self-service
                            // registration, and never on iOS -- App Review
                            // rejected 1.0.2 under 3.1.1 for exactly this).
                            if ((ApiService.currentClient?.features
                                        .hasRegistration ??
                                    false) &&
                                PlatformRules.allowsSelfSignup) ...[
                              const SizedBox(height: 12),
                              TextButton(
                                onPressed: () {
                                  Navigator.push(
                                    context,
                                    MaterialPageRoute(
                                      builder: (_) => const RegisterScreen(),
                                    ),
                                  );
                                },
                                child: Text(
                                  "Don't have an account? Create one",
                                  style: TextStyle(
                                    color: isDark
                                        ? AppColors.darkTextLight
                                        : Colors.white,
                                    fontSize: 14,
                                    decoration: TextDecoration.underline,
                                    decorationColor: isDark
                                        ? AppColors.darkTextLight
                                        : Colors.white,
                                  ),
                                ),
                              ),
                            ],

                            // Quick-login options (biometric and/or PIN)
                            if ((_isBiometricAvailable &&
                                    _isBiometricEnabled) ||
                                _isPinEnabled) ...[
                              const SizedBox(height: 16),
                              const Row(
                                children: [
                                  Expanded(
                                      child: Divider(color: Colors.white38)),
                                  Padding(
                                    padding:
                                        EdgeInsets.symmetric(horizontal: 16),
                                    child: Text(
                                      'OR',
                                      style: TextStyle(
                                        color: Colors.white60,
                                        fontSize: 12,
                                      ),
                                    ),
                                  ),
                                  Expanded(
                                      child: Divider(color: Colors.white38)),
                                ],
                              ),
                            ],

                            // Biometric Login Button (if enabled)
                            if (_isBiometricAvailable &&
                                _isBiometricEnabled) ...[
                              const SizedBox(height: 16),
                              OutlinedButton.icon(
                                onPressed: _loginWithBiometric,
                                icon: Icon(
                                  _biometricType == 'Face ID'
                                      ? Icons.face
                                      : Icons.fingerprint,
                                  size: 24,
                                ),
                                label: Text('Login with $_biometricType'),
                                style: OutlinedButton.styleFrom(
                                  foregroundColor: isDark
                                      ? AppColors.darkText
                                      : Colors.white,
                                  side: BorderSide(
                                    color: isDark
                                        ? AppColors.darkText.withOpacity(0.5)
                                        : Colors.white.withOpacity(0.5),
                                    width: 2,
                                  ),
                                  padding:
                                      const EdgeInsets.symmetric(vertical: 16),
                                  shape: RoundedRectangleBorder(
                                    borderRadius: BorderRadius.circular(12),
                                  ),
                                ),
                              ),
                            ],

                            // PIN Login Button (if a PIN is set up on this
                            // device)
                            if (_isPinEnabled) ...[
                              const SizedBox(height: 16),
                              OutlinedButton.icon(
                                onPressed: _showPinLogin,
                                icon: const Icon(Icons.dialpad, size: 24),
                                label: const Text('Ingia na PIN'),
                                style: OutlinedButton.styleFrom(
                                  foregroundColor: isDark
                                      ? AppColors.darkText
                                      : Colors.white,
                                  side: BorderSide(
                                    color: isDark
                                        ? AppColors.darkText.withOpacity(0.5)
                                        : Colors.white.withOpacity(0.5),
                                    width: 2,
                                  ),
                                  padding:
                                      const EdgeInsets.symmetric(vertical: 16),
                                  shape: RoundedRectangleBorder(
                                    borderRadius: BorderRadius.circular(12),
                                  ),
                                ),
                              ),
                            ],
                          ],
                        ),
                      ),
                    ),
                    const SizedBox(height: 16),

                    // Browse Shop Button (only for clients with landing page enabled)
                    if (ApiService.currentClient?.features.hasLandingPage ??
                        ClientsConfig.getDefaultClient()
                            .features
                            .hasLandingPage)
                      OutlinedButton.icon(
                        onPressed: () {
                          Navigator.of(context).pushReplacement(
                            MaterialPageRoute(
                              builder: (_) => const LandingScreen(),
                            ),
                          );
                        },
                        icon: Icon(
                          Icons.storefront,
                          color: isDark ? AppColors.darkText : Colors.white,
                        ),
                        label: Text(
                          'Browse Shop',
                          style: TextStyle(
                            color: isDark ? AppColors.darkText : Colors.white,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        style: OutlinedButton.styleFrom(
                          side: BorderSide(
                            color: isDark ? AppColors.darkText : Colors.white,
                            width: 2,
                          ),
                          padding: const EdgeInsets.symmetric(
                              vertical: 14, horizontal: 24),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(12),
                          ),
                        ),
                      ),

                    const SizedBox(height: 12),

                    // Customer accounts are created by staff, not
                    // self-registered -- removed the "New customer?
                    // Register" entry point that used to link to
                    // PortalRegisterScreen here.

                    // Change Client Button (only in debug mode)
                    if (ClientsConfig.isClientSwitchingEnabled)
                      TextButton.icon(
                        onPressed: () async {
                          await ApiService.clearCurrentClient();
                          if (mounted) {
                            Navigator.of(context).pushReplacement(
                              MaterialPageRoute(
                                builder: (_) => const ClientSelectorScreen(),
                              ),
                            );
                          }
                        },
                        icon: Icon(
                          Icons.swap_horiz,
                          color:
                              isDark ? AppColors.darkTextLight : Colors.white70,
                          size: 18,
                        ),
                        label: Text(
                          'Change Client (${ApiService.currentClient?.displayName ?? "Not Set"})',
                          style: TextStyle(
                            color: isDark
                                ? AppColors.darkTextLight
                                : Colors.white70,
                            fontSize: 13,
                          ),
                        ),
                      ),

                    const SizedBox(height: 16),

                    // Powered By Footer
                    Column(
                      children: [
                        Text(
                          'Powered by',
                          style: TextStyle(
                            color: isDark
                                ? AppColors.darkTextLight
                                : Colors.white70,
                            fontSize: 12,
                            fontWeight: FontWeight.w300,
                          ),
                        ),
                        const SizedBox(height: 4),
                        Text(
                          'Moinfotech',
                          style: TextStyle(
                            color: isDark ? AppColors.darkText : Colors.white,
                            fontSize: 14,
                            fontWeight: FontWeight.w600,
                            letterSpacing: 0.5,
                          ),
                        ),
                        const SizedBox(height: 12),
                        Text(
                          _appVersion,
                          style: TextStyle(
                            color: isDark
                                ? AppColors.darkTextLight
                                : Colors.white70,
                            fontSize: 11,
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
            // Offline Indicator
            Positioned(
              top: 12,
              left: 12,
              child: OfflineIndicator(compact: true),
            ),
            // Theme Toggle Button
            Positioned(
              top: 8,
              right: 8,
              child: Consumer<ThemeProvider>(
                builder: (context, themeProvider, child) => IconButton(
                  icon: Icon(
                    themeProvider.isDarkMode
                        ? Icons.light_mode
                        : Icons.dark_mode,
                    color: themeProvider.isDarkMode
                        ? AppColors.darkText
                        : Colors.white,
                  ),
                  onPressed: () {
                    themeProvider.toggleTheme();
                  },
                  tooltip:
                      themeProvider.isDarkMode ? 'Light Mode' : 'Dark Mode',
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
