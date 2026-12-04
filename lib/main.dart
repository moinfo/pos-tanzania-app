import 'dart:async';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'providers/auth_provider.dart';
import 'providers/sale_provider.dart';
import 'providers/receiving_provider.dart';
import 'providers/theme_provider.dart';
import 'providers/permission_provider.dart';
import 'providers/location_provider.dart';
import 'providers/connectivity_provider.dart';
import 'providers/offline_provider.dart';
import 'providers/landing_provider.dart';
import 'screens/login_screen.dart';
import 'screens/main_navigation.dart';
import 'screens/client_selector_screen.dart';
import 'screens/landing/landing_screen.dart';
import 'services/api_service.dart';
import 'services/push_service.dart';
import 'screens/item_approvals_screen.dart';
import 'screens/transfer_approvals_screen.dart';
import 'screens/items_screen.dart';
import 'screens/production/production_shell.dart';
import 'config/clients_config.dart';
import 'utils/constants.dart';
import 'widgets/offline_lockout_screen.dart';

/// Lets a notification tap route without a BuildContext -- the tap can
/// arrive before any screen is mounted, when it launched the app.
final GlobalKey<NavigatorState> navigatorKey = GlobalKey<NavigatorState>();

/// Where each notification type sends the user.
///
/// The `type` values are set by the backend senders (Item_change_lib and the
/// Cron_jobs push methods). An unknown type opens nothing rather than
/// guessing -- a future backend release can add one before the app knows it.
void handlePushTap(Map<String, dynamic> data) {
  final type = data['type']?.toString();
  if (type == null) return;

  // The tap can land before the tree exists. Defer to the next frame so the
  // navigator is mounted, and do nothing if it still is not.
  WidgetsBinding.instance.addPostFrameCallback((_) {
    final navigator = navigatorKey.currentState;
    if (navigator == null) return;

    switch (type) {
      case 'item_approval':
        navigator.push(MaterialPageRoute(
            builder: (_) => const ItemApprovalsScreen()));
        break;
      case 'transfer_approval':
        navigator.push(MaterialPageRoute(
            builder: (_) => const TransferApprovalsScreen()));
        break;
      case 'production_ready':
      case 'lot_low':
        navigator.push(MaterialPageRoute(
            builder: (_) => const ProductionShell()));
        break;
      case 'low_stock':
        navigator.push(MaterialPageRoute(builder: (_) => const ItemsScreen()));
        break;
      case 'daily_report':
      case 'subscription_expiring':
        // Both are about the dashboard the user already lands on.
        break;
    }
  });
}

void main() async {
  WidgetsFlutterBinding.ensureInitialized();
  // Initialize currentClient before any providers are created so that
  // getToken()'s client-ID check works correctly on app restart.
  await ApiService.getCurrentClient();
  runApp(const MyApp());
  // Firebase + local-notification setup (Firebase.initializeApp(), channel
  // creation, ...) can take a visible beat on a slow device or first-ever
  // launch -- blocking runApp() on it made every ordinary icon-tap open
  // wait behind it just to cover the rarer case of a cold start triggered
  // by tapping a notification. handlePushTap() already defers via
  // addPostFrameCallback and no-ops if the navigator isn't mounted yet, so
  // running this after runApp() instead only delays that one case by
  // however long this takes, instead of delaying every launch by it.
  unawaited(PushService.instance.initialise(onTap: handlePushTap));
}

class MyApp extends StatelessWidget {
  const MyApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MultiProvider(
      providers: [
        ChangeNotifierProvider(create: (_) => PermissionProvider()),
        ChangeNotifierProvider(create: (_) => LocationProvider()),
        ChangeNotifierProvider(create: (_) => ConnectivityProvider()),
        ChangeNotifierProxyProvider3<PermissionProvider, LocationProvider, ConnectivityProvider, AuthProvider>(
          create: (context) => AuthProvider()
            ..setPermissionProvider(
              Provider.of<PermissionProvider>(context, listen: false),
            )
            ..setLocationProvider(
              Provider.of<LocationProvider>(context, listen: false),
            )
            ..setConnectivityProvider(
              Provider.of<ConnectivityProvider>(context, listen: false),
            ),
          update: (context, permissionProvider, locationProvider, connectivityProvider, authProvider) {
            authProvider!.setPermissionProvider(permissionProvider);
            authProvider.setLocationProvider(locationProvider);
            authProvider.setConnectivityProvider(connectivityProvider);
            return authProvider;
          },
        ),
        ChangeNotifierProxyProvider<ConnectivityProvider, OfflineProvider>(
          create: (context) => OfflineProvider(
            connectivityProvider: Provider.of<ConnectivityProvider>(context, listen: false),
            apiService: ApiService(),
          ),
          update: (context, connectivityProvider, offlineProvider) => offlineProvider!,
        ),
        ChangeNotifierProvider(create: (_) => SaleProvider()),
        ChangeNotifierProvider(create: (_) => ReceivingProvider()),
        ChangeNotifierProvider(create: (_) => ThemeProvider()),
        ChangeNotifierProvider(create: (_) => LandingProvider()),
      ],
      child: Consumer<ThemeProvider>(
        builder: (context, themeProvider, child) => MaterialApp(
          navigatorKey: navigatorKey,
          title: AppConstants.appName,
          debugShowCheckedModeBanner: false,
          themeMode: themeProvider.themeMode,
          theme: ThemeData(
          useMaterial3: true,
          colorScheme: ColorScheme.fromSeed(
            seedColor: AppColors.primary,
            primary: AppColors.primary,
            secondary: AppColors.secondary,
            error: AppColors.error,
            background: AppColors.background,
          ),
          scaffoldBackgroundColor: AppColors.background,
          appBarTheme: AppBarTheme(
            elevation: 0,
            centerTitle: true,
            backgroundColor: AppColors.primary,
            foregroundColor: Colors.white,
            iconTheme: const IconThemeData(color: Colors.white),
          ),
          cardTheme: CardThemeData(
            elevation: 2,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(12),
            ),
          ),
          elevatedButtonTheme: ElevatedButtonThemeData(
            style: ElevatedButton.styleFrom(
              backgroundColor: AppColors.primary,
              foregroundColor: Colors.white,
              padding: const EdgeInsets.symmetric(vertical: 14, horizontal: 24),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(12),
              ),
              elevation: 2,
            ),
          ),
          floatingActionButtonTheme: FloatingActionButtonThemeData(
            backgroundColor: AppColors.primary,
            foregroundColor: Colors.white,
            elevation: 4,
          ),
          inputDecorationTheme: InputDecorationTheme(
            border: OutlineInputBorder(
              borderRadius: BorderRadius.circular(12),
            ),
            focusedBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(12),
              borderSide: const BorderSide(color: AppColors.primary, width: 2),
            ),
            contentPadding: const EdgeInsets.symmetric(
              horizontal: 16,
              vertical: 14,
            ),
          ),
          textTheme: const TextTheme(
            bodyLarge: TextStyle(color: AppColors.lightText),
            bodyMedium: TextStyle(color: AppColors.lightText),
            titleLarge: TextStyle(color: AppColors.lightText, fontWeight: FontWeight.bold),
          ),
        ),
        darkTheme: ThemeData(
          useMaterial3: true,
          colorScheme: ColorScheme.dark(
            primary: AppColors.primary,
            secondary: AppColors.secondary,
            error: AppColors.error,
            background: AppColors.darkBackground,
            surface: AppColors.darkSurface,
          ),
          scaffoldBackgroundColor: AppColors.darkBackground,
          appBarTheme: AppBarTheme(
            elevation: 0,
            centerTitle: true,
            backgroundColor: AppColors.darkSurface,
            foregroundColor: Colors.white,
            iconTheme: const IconThemeData(color: Colors.white),
          ),
          cardTheme: CardThemeData(
            elevation: 2,
            color: AppColors.darkCard,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(12),
            ),
          ),
          elevatedButtonTheme: ElevatedButtonThemeData(
            style: ElevatedButton.styleFrom(
              backgroundColor: AppColors.primary,
              foregroundColor: Colors.white,
              padding: const EdgeInsets.symmetric(vertical: 14, horizontal: 24),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(12),
              ),
              elevation: 2,
            ),
          ),
          floatingActionButtonTheme: FloatingActionButtonThemeData(
            backgroundColor: AppColors.primary,
            foregroundColor: Colors.white,
            elevation: 4,
          ),
          inputDecorationTheme: InputDecorationTheme(
            border: OutlineInputBorder(
              borderRadius: BorderRadius.circular(12),
            ),
            focusedBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(12),
              borderSide: const BorderSide(color: AppColors.primary, width: 2),
            ),
            contentPadding: const EdgeInsets.symmetric(
              horizontal: 16,
              vertical: 14,
            ),
          ),
          textTheme: const TextTheme(
            bodyLarge: TextStyle(color: AppColors.darkText),
            bodyMedium: TextStyle(color: AppColors.darkText),
            titleLarge: TextStyle(color: AppColors.darkText, fontWeight: FontWeight.bold),
          ),
        ),
        home: const SplashScreen(),
        // Runs on top of whatever screen is active, for every route --
        // the one enforcement point for the offline lockout that can't be
        // navigated around. Self-hides via hasOfflineMode the same way
        // OfflineIndicator does: a client without offline mode on never
        // has anything queued, so isLockedOut can never be true for it.
        builder: (context, child) {
          return Consumer<OfflineProvider>(
            builder: (context, offlineProvider, _) {
              if (offlineProvider.isLockedOut) {
                return const OfflineLockoutScreen();
              }
              return child!;
            },
          );
        },
        ),
      ),
    );
  }
}

class SplashScreen extends StatefulWidget {
  const SplashScreen({super.key});

  @override
  State<SplashScreen> createState() => _SplashScreenState();
}

class _SplashScreenState extends State<SplashScreen> {
  @override
  void initState() {
    super.initState();
    _checkAuth();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: Center(
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(
              Icons.storefront,
              size: 80,
              color: Theme.of(context).primaryColor,
            ),
            const SizedBox(height: 24),
            const CircularProgressIndicator(),
          ],
        ),
      ),
    );
  }

  Future<void> _checkAuth() async {
    // Wait for initialization
    await Future.delayed(const Duration(seconds: 1));

    if (mounted) {
      // Initialize connectivity provider
      final connectivityProvider = context.read<ConnectivityProvider>();
      await connectivityProvider.initialize();

      // Check if client is selected
      final prefs = await SharedPreferences.getInstance();
      final selectedClientId = prefs.getString('selected_client_id');

      // If no client selected and client switching is enabled (DEBUG mode), show client selector
      if (selectedClientId == null && ClientsConfig.isClientSwitchingEnabled) {
        Navigator.of(context).pushReplacement(
          MaterialPageRoute(
            builder: (_) => const ClientSelectorScreen(),
          ),
        );
        return;
      }

      // In RELEASE mode or if client is already selected, initialize API service with client
      final client = await ApiService.getCurrentClient();

      // Initialize offline provider only if offline mode is enabled for this client
      if (client.features.hasOfflineMode) {
        final offlineProvider = context.read<OfflineProvider>();
        await offlineProvider.initialize(client.id);
        debugPrint('Offline mode enabled for ${client.displayName}');
      } else {
        debugPrint('Offline mode disabled for ${client.displayName}');
      }

      final authProvider = context.read<AuthProvider>();
      // The provider checks the stored session in its constructor. Reading
      // isAuthenticated before that finishes gets the default of false, which
      // routes a logged-in user to the login screen -- what a hot restart did
      // every time, since it reruns this splash with a fresh provider.
      await authProvider.ensureAuthChecked();
      final isAuthenticated = authProvider.isAuthenticated;

      // Initialize location provider if user is already authenticated
      if (isAuthenticated) {
        final locationProvider = context.read<LocationProvider>();
        await locationProvider.initialize();
      }

      if (mounted) {
        // Check if client has landing page feature enabled
        if (client.features.hasLandingPage) {
          // Show landing page first, users can access admin from there
          Navigator.of(context).pushReplacement(
            MaterialPageRoute(
              builder: (_) => const LandingWrapper(),
            ),
          );
        } else {
          // No landing page - go directly to login or main navigation
          if (isAuthenticated) {
            Navigator.of(context).pushReplacement(
              MaterialPageRoute(builder: (_) => const MainNavigation()),
            );
          } else {
            Navigator.of(context).pushReplacement(
              MaterialPageRoute(builder: (_) => const LoginScreen()),
            );
          }
        }
      }
    }
  }
}

/// Wrapper that shows landing page with option to access admin login
class LandingWrapper extends StatelessWidget {
  const LandingWrapper({super.key});

  @override
  Widget build(BuildContext context) {
    return const LandingScreen();
  }

  void _goToAdminLogin(BuildContext context) {
    final authProvider = context.read<AuthProvider>();

    if (authProvider.isAuthenticated) {
      // Already logged in, go to main navigation
      Navigator.push(
        context,
        MaterialPageRoute(builder: (_) => const MainNavigation()),
      );
    } else {
      // Show login screen
      Navigator.push(
        context,
        MaterialPageRoute(builder: (_) => const LoginScreen()),
      );
    }
  }
}
