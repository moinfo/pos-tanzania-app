import 'dart:convert';
import 'package:crypto/crypto.dart';
import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../models/user.dart';
import '../services/api_service.dart';
import '../services/push_service.dart';
import 'permission_provider.dart';
import 'location_provider.dart';
import 'connectivity_provider.dart';

class AuthProvider with ChangeNotifier {
  final ApiService _apiService = ApiService();
  PermissionProvider? _permissionProvider;
  LocationProvider? _locationProvider;
  ConnectivityProvider? _connectivityProvider;

  User? _user;
  bool _isLoading = false;
  String? _error;
  bool _isAuthenticated = false;

  User? get user => _user;
  bool get isLoading => _isLoading;
  String? get error => _error;
  bool get isAuthenticated => _isAuthenticated;

  // Keys for offline credential storage
  static const String _offlineCredentialsKey = 'offline_credentials';
  static const String _offlineUserKey = 'offline_user';

  /// The startup check, kept so callers can await it instead of racing it.
  Future<void>? _authCheck;

  /// Completes once the constructor's auth check has finished.
  ///
  /// Anything that routes on isAuthenticated must await this first, or it
  /// reads the pre-check default of false and sends a logged-in user to the
  /// login screen.
  Future<void> ensureAuthChecked() => _authCheck ?? Future<void>.value();

  AuthProvider() {
    _authCheck = _checkAuth();
  }

  /// Set permission provider (called from main.dart after providers are set up)
  void setPermissionProvider(PermissionProvider provider) {
    _permissionProvider = provider;
  }

  /// Set location provider (called from main.dart after providers are set up)
  void setLocationProvider(LocationProvider provider) {
    _locationProvider = provider;
  }

  /// Set connectivity provider (called from main.dart after providers are set up)
  void setConnectivityProvider(ConnectivityProvider provider) {
    _connectivityProvider = provider;
  }

  /// Check if user is already authenticated
  ///
  /// Holds isLoading for the whole check. Screens decide where to send the
  /// user with `!isAuthenticated && !isLoading`, and this runs from the
  /// constructor: without the flag the provider spends the storage read and
  /// the /auth/verify round trip reporting "not logged in, not busy", and
  /// MainNavigation redirects to the login screen before the answer arrives.
  ///
  /// A cold start never showed it because the app opens on the login route
  /// anyway. A hot restart rebuilds the tree with MainNavigation already
  /// current, so it fired every time -- pressing R looked like a logout.
  ///
  /// Set directly rather than through a notify: there are no listeners yet
  /// when the constructor runs.
  Future<void> _checkAuth() async {
    _isLoading = true;

    try {
      await _resolveAuth();
    } finally {
      _isLoading = false;
      notifyListeners();
    }
  }

  Future<void> _resolveAuth() async {
    final token = await _apiService.getToken();
    if (token != null) {
      // Verify token is still valid
      final result = await _apiService.verifyToken();
      if (result.isSuccess && result.data != null) {
        _user = result.data;
        _isAuthenticated = true;

        // Re-register this device: the token addresses the handset, so it
        // has to be moved to whoever just signed in.
        PushService.instance.registerForCurrentUser();

        // Load cached permissions first for instant UI, then ALWAYS refresh
        // from the server. The cache is only a fast-render fallback — if we
        // skipped the fetch whenever a cache existed, server-side permission
        // changes (tightened subscription, revoked grants) would never reach
        // an already-logged-in user until they manually logged out.
        // fetchPermissions falls back to the cached list if the refresh fails.
        if (_permissionProvider != null) {
          await _permissionProvider!.loadPermissionsFromLocal();
          await _permissionProvider!.fetchPermissions();
        }

        notifyListeners();
      } else if (result.statusCode == 401) {
        // The server explicitly rejected this token -- genuinely invalid
        // (expired/revoked), not a reachability problem. Clear the whole
        // local session, including the cached permission set, which is
        // keyed per-client (not per-user) and would otherwise be served to
        // the next user on an offline fallback.
        await _apiService.clearToken();
        if (_permissionProvider != null) {
          await _permissionProvider!.clearPermissions();
        }
      } else {
        // verifyToken() never got a real answer from the server (network
        // error/timeout -- statusCode is null, see verifyToken()'s catch
        // block) -- NOT the same as the server saying the token is invalid.
        // Treating this like a 401 used to delete a perfectly good token on
        // every hot restart whenever the check merely couldn't complete,
        // which is exactly the scenario offline mode exists for. Resume the
        // session from the locally cached user instead of logging out.
        final client = await ApiService.getCurrentClient();
        final prefs = await SharedPreferences.getInstance();
        final userJson = prefs.getString('${_offlineUserKey}_${client.id}');
        if (userJson != null) {
          _user = User.fromJson(jsonDecode(userJson) as Map<String, dynamic>);
          _isAuthenticated = true;
          if (_permissionProvider != null) {
            await _permissionProvider!.loadPermissionsFromLocal();
          }
          debugPrint('⚠️ Could not verify token (${result.message}) -- resumed session from cache');
          notifyListeners();
        }
      }
    }
  }

  /// Login user (supports offline login if credentials are cached)
  Future<bool> login(String username, String password) async {
    _isLoading = true;
    _error = null;
    notifyListeners();

    try {
      // Clear previous user's cached data before login
      ApiService.clearDashboardCache();
      if (_locationProvider != null) {
        await _locationProvider!.clear();
      }

      final client = await ApiService.getCurrentClient();

      // NOTE: deliberately NOT pre-emptively branching to offline login based
      // on _connectivityProvider.isOnline here. That flag comes from
      // connectivity_plus's interface-level check (is WiFi/cellular up?),
      // which is a hint, not ground truth -- on iOS Simulator in particular
      // it can report "no connection" indefinitely while the device can
      // actually reach the network fine (confirmed: real 401s were coming
      // back from the live API while this flag said offline). Trusting it
      // here meant a user who was genuinely online got silently downgraded
      // to offline login (no real token, no fresh permissions) instead of
      // a normal login. The try/catch below already falls back to offline
      // login on an actual network failure -- that's the authoritative
      // signal, not the flag.

      // Online login
      final result = await _apiService.login(username, password);

      if (result.isSuccess && result.data != null) {
        _user = result.data;
        _isAuthenticated = true;
        
        // This handset now belongs to a different session -- move the
        // device registration with it.
        PushService.instance.registerForCurrentUser();
        _error = null;

        // Cache credentials for offline login (only if offline mode enabled)
        if (client.features.hasOfflineMode) {
          await _cacheOfflineCredentials(username, password, result.data!);
          debugPrint('💾 Credentials cached for offline login');
        }

        // Fetch user permissions after successful login
        if (_permissionProvider != null) {
          await _permissionProvider!.fetchPermissions();
        }

        _isLoading = false;
        notifyListeners();
        return true;
      } else {
        _error = result.message;
        _isLoading = false;
        notifyListeners();
        return false;
      }
    } catch (e) {
      // If network error and offline mode enabled, try offline login
      final client = await ApiService.getCurrentClient();
      if (client.features.hasOfflineMode) {
        debugPrint('📴 Network error, attempting offline login');
        final offlineResult = await _tryOfflineLogin(username, password);
        if (offlineResult) {
          debugPrint('✅ Offline login successful (fallback)');
          _isLoading = false;
          notifyListeners();
          return true;
        }
      }

      _error = 'Login failed: $e';
      _isLoading = false;
      notifyListeners();
      return false;
    }
  }

  /// Hash password for secure storage
  String _hashPassword(String password, String salt) {
    final bytes = utf8.encode(password + salt);
    return sha256.convert(bytes).toString();
  }

  /// Cache credentials for offline login
  Future<void> _cacheOfflineCredentials(String username, String password, User user) async {
    final prefs = await SharedPreferences.getInstance();
    final clientId = (await ApiService.getCurrentClient()).id;

    // Create a salt using username and client ID
    final salt = '$username$clientId';
    final hashedPassword = _hashPassword(password, salt);

    // Store hashed credentials
    final credentials = {
      'username': username,
      'passwordHash': hashedPassword,
      'salt': salt,
    };
    await prefs.setString('${_offlineCredentialsKey}_$clientId', jsonEncode(credentials));

    // Store user data for offline access
    await prefs.setString('${_offlineUserKey}_$clientId', jsonEncode(user.toJson()));

    debugPrint('💾 Offline credentials cached for $username (client: $clientId)');
  }

  /// Try to login using cached offline credentials
  Future<bool> _tryOfflineLogin(String username, String password) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final clientId = (await ApiService.getCurrentClient()).id;

      // Get cached credentials
      final credentialsJson = prefs.getString('${_offlineCredentialsKey}_$clientId');
      if (credentialsJson == null) {
        debugPrint('❌ No offline credentials found');
        return false;
      }

      final credentials = jsonDecode(credentialsJson) as Map<String, dynamic>;
      final storedUsername = credentials['username'] as String;
      final storedPasswordHash = credentials['passwordHash'] as String;
      final salt = credentials['salt'] as String;

      // Verify username
      if (storedUsername.toLowerCase() != username.toLowerCase()) {
        debugPrint('❌ Username mismatch');
        return false;
      }

      // Verify password
      final inputHash = _hashPassword(password, salt);
      if (inputHash != storedPasswordHash) {
        debugPrint('❌ Password mismatch');
        return false;
      }

      // Load cached user data
      final userJson = prefs.getString('${_offlineUserKey}_$clientId');
      if (userJson == null) {
        debugPrint('❌ No offline user data found');
        return false;
      }

      final userData = jsonDecode(userJson) as Map<String, dynamic>;
      _user = User.fromJson(userData);
      _isAuthenticated = true;
      _error = null;

      // Load permissions from local storage
      if (_permissionProvider != null) {
        await _permissionProvider!.loadPermissionsFromLocal();
      }

      debugPrint('✅ Offline login verified for $username');
      return true;
    } catch (e) {
      debugPrint('❌ Offline login error: $e');
      return false;
    }
  }

  /// Check if token is still valid (called periodically)
  Future<void> checkTokenValidity() async {
    final token = await _apiService.getToken();

    // If token was cleared (by 401 handler), log out user
    if (token == null && _isAuthenticated) {
      debugPrint('Token no longer exists - logging out user');
      _user = null;
      _isAuthenticated = false;

      // Deliberately NOT calling _permissionProvider.clearPermissions() here:
      // that also deletes the on-disk permission cache, which is exactly
      // what a later offline login for this same user depends on. A lapsed
      // token (401, expired session) isn't a real logout/user-switch -- it
      // only needs the in-memory permission list to stop driving the UI,
      // which happens anyway once the screen below navigates to login.
      // clearPermissions() still runs on an explicit logout() and on a
      // genuinely invalid token at app start (_resolveAuth), where wiping
      // the cache is correct because a different user may log in next.

      notifyListeners();
    }
  }

  /// Logout user
  Future<void> logout() async {
    _isLoading = true;
    notifyListeners();

    // Before the token is cleared -- unregistering is an authenticated call,
    // and afterwards it would be rejected, leaving this handset receiving
    // the previous user's notifications.
    await PushService.instance.unregister();

    await _apiService.logout();

    // Clear permissions on logout
    if (_permissionProvider != null) {
      await _permissionProvider!.clearPermissions();
    }

    // Clear location data on logout
    if (_locationProvider != null) {
      await _locationProvider!.clear();
    }

    // Clear dashboard cache
    ApiService.clearDashboardCache();

    _user = null;
    _isAuthenticated = false;
    _error = null;
    _isLoading = false;
    notifyListeners();
  }

  /// Switch to a linked account (other tenant) without a password.
  /// Performs the same session swap as logout+login: new token/tenant are
  /// saved by ApiService.switchAccount; here we replace the user and reset
  /// every per-session cache so nothing leaks between tenants.
  Future<bool> switchAccount(int personId) async {
    _isLoading = true;
    _error = null;
    notifyListeners();

    final result = await _apiService.switchAccount(personId);

    if (result.isSuccess && result.data != null) {
      _user = result.data;
      _isAuthenticated = true;
      
      // This handset now belongs to a different session -- move the
      // device registration with it.
      PushService.instance.registerForCurrentUser();

      // Same cache resets as login()
      ApiService.clearDashboardCache();
      if (_permissionProvider != null) {
        await _permissionProvider!.clearPermissions();
        await _permissionProvider!.fetchPermissions();
      }
      // Clear AND re-initialize locations for the new tenant — the home
      // dashboard hides all stat cards until a location is selected, so a
      // cleared-but-not-reloaded LocationProvider leaves it empty (the
      // login screen does the same initialize() after a normal login).
      if (_locationProvider != null) {
        await _locationProvider!.clear();
        await _locationProvider!.initialize();
      }

      _isLoading = false;
      notifyListeners();
      return true;
    }

    _error = result.message;
    _isLoading = false;
    notifyListeners();
    return false;
  }

  /// Refresh token
  Future<void> refreshToken() async {
    try {
      final result = await _apiService.refreshToken();
      if (!result.isSuccess) {
        // Token refresh failed, logout user
        await logout();
      }
    } catch (e) {
      await logout();
    }
  }

  /// Clear error
  void clearError() {
    _error = null;
    notifyListeners();
  }
}
