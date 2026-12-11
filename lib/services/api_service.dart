import 'dart:convert';
import 'dart:io';
import 'package:http/http.dart' as http;
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../models/api_response.dart';
import '../models/user.dart';
import '../models/zreport.dart';
import '../models/cash_submit.dart';
import '../models/supervisor.dart';
import '../models/banking.dart';
import '../models/financial_banking.dart';
import '../models/profit_submit.dart';
import '../models/contract.dart';
import '../models/contract_settings.dart';
import '../models/bi_settings.dart';
import '../models/business_settings.dart';
import '../models/contract_extras.dart';
import '../models/discount_request.dart';
import '../models/item_approval.dart';
import '../models/transfer_approval.dart';
import '../models/credit_sale_approval.dart';
import '../models/receiving_approval.dart';
import '../models/debt_payment_approval.dart';
import '../models/bulk_result.dart';
import '../models/cash_movement.dart';
import '../models/app_notification.dart';
import '../models/production_report.dart';
import '../models/production.dart';
import '../models/lodge.dart';
import '../models/expense.dart';
import '../models/customer.dart';
import '../models/item.dart';
import '../models/item_hierarchy_node.dart';
import '../models/credit.dart'
    hide SaleItem; // Hide SaleItem from credit to avoid conflict
import '../models/supplier_credit.dart';
import '../models/supplier.dart';
import '../models/receiving.dart';
import '../models/sale.dart'; // Use SaleItem from sale.dart
import '../models/stock_location.dart';
import '../models/client_config.dart';
import '../models/transaction.dart';
import '../models/report.dart';
import '../models/stock_tracking.dart';
import '../models/position.dart';
import '../models/suspended_sheet.dart';
import '../models/suspended_sheet2.dart';
import '../models/suspended_sheet3.dart';
import '../models/customer_care.dart';
import '../models/map_route.dart';
import '../models/suspended_summary.dart';
import '../models/item_comment.dart';
import '../models/one_time_discount.dart';
import '../models/item_quantity_offer.dart';
import '../models/customer_card.dart';
import '../models/nfc_wallet.dart';
import '../models/shop.dart';
import '../models/lipa_namba.dart';
import '../models/reorder_level.dart';
import '../config/clients_config.dart';

class ApiService {
  // resetOnError: if the Keystore key can no longer decrypt the stored data
  // (e.g. after a backup restore or OS transfer), wipe and recreate the store
  // instead of throwing BadPaddingException on every read — the user falls
  // back to the login screen instead of being stuck on a crash screen.
  static const _storage = FlutterSecureStorage(
    aOptions: AndroidOptions(resetOnError: true),
    // See pin_service.dart: no Apple Developer Team signing on this desktop
    // build, so the Data Protection Keychain default isn't usable.
    mOptions: MacOsOptions(useDataProtectionKeyChain: false),
  );
  // Static so every ApiService instance shares one cached token — providers
  // hold long-lived instances, and a per-instance cache would keep serving a
  // logged-out user's token until app restart.
  static String? _token;

  // Make currentClient public so it can be accessed from main_navigation
  static ClientConfig? currentClient;

  // In-memory cache for dashboard data (with 60 second TTL)
  static Map<String, dynamic>? _dashboardCache;
  static DateTime? _dashboardCacheTime;
  static const int _cacheTTLSeconds = 60; // Cache for 60 seconds

  // Get current client configuration
  static Future<ClientConfig> getCurrentClient() async {
    // If FLAVOR is explicitly set (via --dart-define=FLAVOR=xxx), use it in both modes
    if (ClientsConfig.isFlavoredBuild) {
      currentClient = ClientsConfig.getDefaultClient();
      print(
          '🎯 FLAVOR BUILD: Using client: ${currentClient?.displayName} (${currentClient?.id})');
      print('🎯 Build flavor: "${ClientsConfig.buildFlavor}"');
      return currentClient!;
    }

    // In RELEASE mode without explicit flavor: Use PRODUCTION_CLIENT_ID
    if (kReleaseMode) {
      currentClient = ClientsConfig.getDefaultClient();
      print(
          '🏭 RELEASE MODE: Using client: ${currentClient?.displayName} (${currentClient?.id})');
      return currentClient!;
    }

    // In DEBUG mode without flavor: Use SharedPreferences if available
    final prefs = await SharedPreferences.getInstance();
    final clientId = prefs.getString('selected_client_id');

    print('🔄 DEBUG MODE: Loading client from preferences: $clientId');

    if (clientId != null) {
      currentClient = ClientsConfig.getClientById(clientId);
      print(
          '✅ Loaded client: ${currentClient?.displayName} (${currentClient?.id})');
    } else {
      currentClient = ClientsConfig.getDefaultClient();
      print('⚠️ No saved client, using default: ${currentClient?.displayName}');
    }

    return currentClient!;
  }

  // Set current client
  static Future<void> setCurrentClient(String clientId) async {
    print('💾 Setting client to: $clientId');
    currentClient = ClientsConfig.getClientById(clientId);
    print('💾 Client object: ${currentClient?.displayName}');
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('selected_client_id', clientId);
    print('💾 Saved to SharedPreferences: $clientId');

    // Verify it was saved
    final saved = prefs.getString('selected_client_id');
    print('💾 Verification read: $saved');
  }

  // Clear current client (for switching clients)
  static Future<void> clearCurrentClient() async {
    print('🗑️ Clearing current client');
    currentClient = null;
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove('selected_client_id');
    print('🗑️ Client cleared from cache and preferences');
  }

  // Get base URL based on current client and build mode
  static Future<String> get baseUrl async {
    final client = await getCurrentClient();
    if (kReleaseMode) {
      return client.prodApiUrl;
    } else {
      return client.devApiUrl;
    }
  }

  // Synchronous version for backwards compatibility (uses cached client)
  static String get baseUrlSync {
    // If no client is cached, load it synchronously
    if (currentClient == null) {
      // Try to load from SharedPreferences synchronously
      // This is a fallback - getCurrentClient should be called during app init
      return ClientsConfig.getDefaultClient().devApiUrl;
    }

    print(
        '📍 Current Client: ${currentClient!.displayName} (${currentClient!.id})');

    if (kReleaseMode) {
      return currentClient!.prodApiUrl;
    } else {
      return currentClient!.devApiUrl;
    }
  }

  // Get stored token
  Future<String?> getToken() async {
    if (_token != null) {
      return _token;
    }

    // Read token and client ID from storage
    final storedToken = await _storage.read(key: 'auth_token');
    final storedClientId = await _storage.read(key: 'auth_token_client_id');

    // Validate token belongs to current client
    if (storedToken != null && storedClientId != null) {
      // currentClient is a static cache, so it is null on a fresh Dart
      // isolate -- which is exactly what a hot restart (R) creates while the
      // Keychain keeps the token. Falling back to 'sada' meant every
      // non-sada build compared 'mopos' against 'sada', decided the token
      // belonged to another client, and deleted a perfectly good session.
      // Resolve the real client instead; getCurrentClient() reads the build
      // flavor and never guesses.
      final currentClientId = (currentClient ?? await getCurrentClient()).id;

      if (storedClientId != currentClientId) {
        print(
            '⚠️ Token client mismatch: stored=$storedClientId, current=$currentClientId');
        print('🗑️ Clearing mismatched token');
        await clearToken();
        return null;
      }

      _token = storedToken;
    }

    return _token;
  }

  // Save token with client ID (and tenant_id for multi-tenant clients)
  Future<void> saveToken(String token, {int? tenantId}) async {
    // Never guess here either: stamping 'sada' onto a mopos token would make
    // the next getToken() read a mismatch and throw the session away.
    final clientId = (currentClient ?? await getCurrentClient()).id;

    _token = token;
    await _storage.write(key: 'auth_token', value: token);
    await _storage.write(key: 'auth_token_client_id', value: clientId);

    if (tenantId != null) {
      await _storage.write(key: 'auth_tenant_id', value: tenantId.toString());
      print('💾 Saved tenant_id: $tenantId for client: $clientId');
    } else {
      // No tenant in this login response — drop any tenant left over from a
      // previous session so requests aren't scoped to the wrong tenant.
      await _storage.delete(key: 'auth_tenant_id');
    }

    print('💾 Saved token for client: $clientId');
  }

  // Clear token and client ID
  Future<void> clearToken() async {
    _token = null;
    await _storage.delete(key: 'auth_token');
    await _storage.delete(key: 'auth_token_client_id');
    await _storage.delete(key: 'auth_tenant_id');
  }

  // Get headers with authentication (and X-Tenant-ID for multi-tenant clients)
  Future<Map<String, String>> _getHeaders({bool includeAuth = true}) async {
    final headers = {
      'Content-Type': 'application/json',
      'Accept': 'application/json',
    };

    // Always inject X-Tenant-ID for multi-tenant clients when available,
    // regardless of auth (backend needs it even on some unauthenticated calls).
    if (currentClient?.features.hasMultiTenant == true) {
      final tenantId = await _storage.read(key: 'auth_tenant_id');
      if (tenantId != null) {
        headers['X-Tenant-ID'] = tenantId;
      }
    }

    if (includeAuth) {
      final token = await getToken();
      if (token != null) {
        headers['Authorization'] = 'Bearer $token';
      }
    }

    return headers;
  }

  // Get headers for multipart requests
  Future<Map<String, String>> _getMultipartHeaders() async {
    final token = await getToken();
    final headers = <String, String>{
      'Accept': 'application/json',
      if (token != null) 'Authorization': 'Bearer $token',
    };

    // Inject X-Tenant-ID for multi-tenant clients (e.g. mopos)
    if (currentClient?.features.hasMultiTenant == true) {
      final tenantId = await _storage.read(key: 'auth_tenant_id');
      if (tenantId != null) {
        headers['X-Tenant-ID'] = tenantId;
      }
    }

    return headers;
  }

  /// Handle unauthorized access - clear the full session to trigger logout.
  /// Must clear tenant/client ids too: a leftover auth_tenant_id would make
  /// the next login tenant-scoped to the previous user's tenant.
  void _handleUnauthorized() {
    // Clear token immediately to prevent further API calls
    _token = null;
    // Delete from storage asynchronously (fire and forget)
    _storage.delete(key: 'auth_token');
    _storage.delete(key: 'auth_token_client_id');
    _storage.delete(key: 'auth_tenant_id');
    debugPrint('401 Unauthorized: Session cleared, user will be logged out');
  }

  // Handle API response
  ApiResponse<T> _handleResponse<T>(
    http.Response response,
    T Function(Map<String, dynamic>)? fromJson,
  ) {
    final statusCode = response.statusCode;

    try {
      final jsonResponse = json.decode(response.body);

      if (statusCode >= 200 && statusCode < 300) {
        final data = jsonResponse['data'];

        // 202 = accepted but NOT applied: the write was staged for approval
        // (items add/edit when the employee lacks 'items_approve'). The body
        // echoes back what was submitted rather than a saved record, so
        // parsing it as the real object would hand callers a hollow model
        // and report a change that never happened.
        //
        // NOTE: only 'pending' is handled generically here. Credits.php and
        // Receivings.php instead send 'pending_approval' alongside a normal
        // 2xx/data body (not a bare echo) -- those callers (customer_credit_
        // screen.dart, new_receiving_screen.dart) read data['pending_approval']
        // themselves from a successful response rather than relying on this
        // generic branch, so adding 'pending_approval' here would wrongly
        // turn their already-successful, data-bearing response into an
        // isSuccess:false/data:null one.
        if (data is Map && data['pending'] == true) {
          return ApiResponse<T>.pending(
            message: jsonResponse['message'] ?? 'Submitted for approval',
            requestId: data['request_id'] is int
                ? data['request_id']
                : int.tryParse('${data['request_id']}'),
            statusCode: statusCode,
          );
        }

        // Success
        return ApiResponse<T>.success(
          data: fromJson != null && data != null ? fromJson(data) : data,
          message: jsonResponse['message'] ?? 'Success',
        );
      } else {
        // Handle 401 Unauthorized - trigger automatic logout
        if (statusCode == 401) {
          _handleUnauthorized();
        }

        // Error
        return ApiResponse<T>.error(
          message: jsonResponse['message'] ?? 'An error occurred',
          statusCode: statusCode,
          errors: jsonResponse['errors'] is Map
              ? Map<String, dynamic>.from(jsonResponse['errors'])
              : null,
        );
      }
    } catch (e) {
      // Print first 500 chars of body for debugging
      final bodyPreview = response.body.length > 500
          ? '${response.body.substring(0, 500)}...'
          : response.body;
      print('Failed to parse JSON. Status: $statusCode, Body: $bodyPreview');

      return ApiResponse<T>.error(
        message: 'Failed to parse response: $e',
        statusCode: statusCode,
      );
    }
  }

  // ============ AUTH ENDPOINTS ============

  /// Login user
  Future<ApiResponse<User>> login(String username, String password) async {
    try {
      final loginUrl = '$baseUrlSync/auth/login';
      print(
          '🔐 LOGIN URL: $loginUrl'); // Debug: Show which API URL is being used
      // Never send X-Tenant-ID on login: the tenant must be determined by the
      // credentials (backend does a cross-tenant search), not by whichever
      // tenant the previous user of this device belonged to. A stale header
      // scopes the login to the old tenant and rejects valid credentials.
      final loginHeaders = await _getHeaders(includeAuth: false)
        ..remove('X-Tenant-ID');
      final response = await http
          .post(
        Uri.parse(loginUrl),
        headers: loginHeaders,
        body: json.encode({
          'username': username,
          'password': password,
        }),
      )
          .timeout(
        const Duration(seconds: 30),
        onTimeout: () {
          throw Exception(
              'Connection timeout - please check your internet connection');
        },
      );

      final result = _handleResponse<User>(
        response,
        (data) => User.fromJson(data),
      );

      // Save token if login successful.
      // Extract tenant_id directly from raw response body — more reliable than
      // going through User.fromJson which may lose numeric types.
      if (result.isSuccess && result.data?.token != null) {
        int? tenantId;
        try {
          final raw = json.decode(response.body);
          final tid = raw['data']?['tenant_id'];
          if (tid != null) {
            tenantId = tid is int
                ? tid
                : (tid is double ? tid.toInt() : int.tryParse(tid.toString()));
          }
        } catch (_) {}

        await saveToken(result.data!.token!, tenantId: tenantId);
      }

      return result;
    } on SocketException catch (e) {
      return ApiResponse.error(
        message:
            'Network error: Unable to connect to server. Please check your internet connection.',
      );
    } on HttpException catch (e) {
      return ApiResponse.error(
        message: 'HTTP error: ${e.message}',
      );
    } on FormatException catch (e) {
      return ApiResponse.error(
        message: 'Invalid response format from server',
      );
    } catch (e) {
      return ApiResponse.error(message: 'Connection error: $e');
    }
  }

  /// Latest published version + "what's new" message, for the update-
  /// reminder dialog. Public (no auth) so it can also be checked from the
  /// login screen, not just once the user is already signed in.
  Future<ApiResponse<Map<String, dynamic>>> getAppVersionInfo() async {
    try {
      final response = await http
          .get(
            Uri.parse('$baseUrlSync/app/version'),
            headers: await _getHeaders(includeAuth: false),
          )
          .timeout(const Duration(seconds: 10));

      return _handleResponse<Map<String, dynamic>>(
        response,
        (data) => data,
      );
    } catch (e) {
      return ApiResponse.error(message: 'Connection error: $e');
    }
  }

  /// Fetch subscription plans publicly (no auth) — for the registration screen.
  Future<ApiResponse<List<Map<String, dynamic>>>> getPublicPlans() async {
    try {
      final response = await http
          .get(
            Uri.parse('$baseUrlSync/auth/plans'),
            headers: await _getHeaders(includeAuth: false),
          )
          .timeout(const Duration(seconds: 15));

      return _handleResponse<List<Map<String, dynamic>>>(
        response,
        (data) =>
            (data['packages'] as List<dynamic>?)
                ?.cast<Map<String, dynamic>>() ??
            [],
      );
    } catch (e) {
      return ApiResponse.error(message: 'Connection error: $e');
    }
  }

  /// Register a new business/tenant (Mopos self-service sign-up).
  /// Returns redirect_url + merchant_reference to open Pesapal payment.
  Future<ApiResponse<Map<String, dynamic>>> registerTenant({
    required String businessName,
    required String ownerName,
    required String phone,
    required String email,
    required String password,
    required String passwordConfirmation,
    required int packageId,
  }) async {
    try {
      final response = await http
          .post(
            Uri.parse('$baseUrlSync/auth/register'),
            headers: await _getHeaders(includeAuth: false),
            body: json.encode({
              'business_name': businessName,
              'owner_name': ownerName,
              'phone': phone,
              'email': email,
              'password': password,
              'password_confirmation': passwordConfirmation,
              'package_id': packageId,
            }),
          )
          .timeout(const Duration(seconds: 30));

      return _handleResponse<Map<String, dynamic>>(
        response,
        (data) => {
          'registration_id': data['registration_id'],
          'merchant_reference': data['merchant_reference'],
          'redirect_url': data['redirect_url'],
          'username': data['username'],
          'amount': data['amount'],
          'package_name': data['package_name'],
        },
      );
    } on SocketException {
      return ApiResponse.error(
          message: 'Network error: Unable to connect to server.');
    } catch (e) {
      return ApiResponse.error(message: 'Connection error: $e');
    }
  }

  /// Poll registration payment status (no auth required).
  /// Returns status: pending | completed | failed, plus username on completion.
  Future<ApiResponse<Map<String, dynamic>>> checkRegistrationStatus(
      String merchantRef) async {
    try {
      final response = await http
          .get(
            Uri.parse(
                '$baseUrlSync/auth/register_status?ref=${Uri.encodeComponent(merchantRef)}'),
            headers: await _getHeaders(includeAuth: false),
          )
          .timeout(const Duration(seconds: 15));

      return _handleResponse<Map<String, dynamic>>(
        response,
        (data) => {
          'status': data['status'],
          'username': data['username'],
          if (data['tenant_id'] != null) 'tenant_id': data['tenant_id'],
        },
      );
    } catch (e) {
      return ApiResponse.error(message: 'Connection error: $e');
    }
  }

  /// Get subscription info for the current tenant (mopos / multi-tenant clients)
  Future<ApiResponse<Map<String, dynamic>>> getSubscriptionInfo() async {
    try {
      final response = await http
          .get(
            Uri.parse('$baseUrlSync/auth/subscription'),
            headers: await _getHeaders(),
          )
          .timeout(const Duration(seconds: 15));

      return _handleResponse<Map<String, dynamic>>(
        response,
        (data) => (data['subscription'] as Map<String, dynamic>?) ?? {},
      );
    } catch (e) {
      return ApiResponse.error(message: 'Connection error: $e');
    }
  }

  /// Get available subscription packages and add-ons (for renew/upgrade screen).
  /// Returns a map with keys 'packages' (core plans) and 'addons' (optional modules).
  Future<ApiResponse<Map<String, dynamic>>> getSubscriptionPackages() async {
    try {
      final response = await http
          .get(
            Uri.parse('$baseUrlSync/auth/packages'),
            headers: await _getHeaders(),
          )
          .timeout(const Duration(seconds: 15));

      return _handleResponse<Map<String, dynamic>>(
        response,
        (data) => {
          'packages': (data['packages'] as List<dynamic>?)
                  ?.map((e) => e as Map<String, dynamic>)
                  .toList() ??
              [],
          'addons': (data['addons'] as List<dynamic>?)
                  ?.map((e) => e as Map<String, dynamic>)
                  .toList() ??
              [],
        },
      );
    } catch (e) {
      return ApiResponse.error(message: 'Connection error: $e');
    }
  }

  // ─── Linked Accounts (cross-tenant switching) ───────────────────────────

  /// Link another account (other tenant) to the current session's account.
  /// Requires the other account's password once; afterwards switchAccount()
  /// works with no password.
  Future<ApiResponse<Map<String, dynamic>>> linkAccount(
      String username, String password) async {
    try {
      final response = await http
          .post(
            Uri.parse('$baseUrlSync/auth/link'),
            headers: await _getHeaders(),
            body: json.encode({'username': username, 'password': password}),
          )
          .timeout(const Duration(seconds: 30));
      return _handleResponse<Map<String, dynamic>>(response, (data) => data);
    } catch (e) {
      return ApiResponse.error(message: 'Connection error: $e');
    }
  }

  /// Accounts linked to the current one.
  Future<ApiResponse<List<Map<String, dynamic>>>> getLinkedAccounts() async {
    try {
      final response = await http
          .get(
            Uri.parse('$baseUrlSync/auth/linked'),
            headers: await _getHeaders(),
          )
          .timeout(const Duration(seconds: 30));
      return _handleResponse<List<Map<String, dynamic>>>(
        response,
        (data) => (data['accounts'] as List<dynamic>? ?? [])
            .whereType<Map<String, dynamic>>()
            .toList(),
      );
    } catch (e) {
      return ApiResponse.error(message: 'Connection error: $e');
    }
  }

  /// Switch to a linked account: server issues a fresh token for it, which
  /// replaces the current session (token + tenant), exactly like a login.
  Future<ApiResponse<User>> switchAccount(int personId) async {
    try {
      final response = await http
          .post(
            Uri.parse('$baseUrlSync/auth/switch'),
            headers: await _getHeaders(),
            body: json.encode({'person_id': personId}),
          )
          .timeout(const Duration(seconds: 30));

      final result = _handleResponse<User>(
        response,
        (data) => User.fromJson(data),
      );

      if (result.isSuccess && result.data?.token != null) {
        int? tenantId;
        try {
          final raw = json.decode(response.body);
          final tid = raw['data']?['tenant_id'];
          if (tid != null) {
            tenantId = tid is int
                ? tid
                : (tid is double ? tid.toInt() : int.tryParse(tid.toString()));
          }
        } catch (_) {}
        await saveToken(result.data!.token!, tenantId: tenantId);
      }

      return result;
    } catch (e) {
      return ApiResponse.error(message: 'Connection error: $e');
    }
  }

  /// Remove an account link.
  Future<ApiResponse<void>> unlinkAccount(int linkId) async {
    try {
      final response = await http
          .delete(
            Uri.parse('$baseUrlSync/auth/unlink/$linkId'),
            headers: await _getHeaders(),
          )
          .timeout(const Duration(seconds: 30));
      return _handleResponse<void>(response, null);
    } catch (e) {
      return ApiResponse.error(message: 'Connection error: $e');
    }
  }

  // ─── Physical Stock API ─────────────────────────────────────────────────

  /// Physical stock count page data: items with system qty at the location,
  /// plus this month's counts grouped by week (1-4).
  Future<ApiResponse<Map<String, dynamic>>> getPhysicalStock({
    int? locationId,
    String? month,
  }) async {
    try {
      final params = <String, String>{
        if (locationId != null) 'location_id': locationId.toString(),
        if (month != null) 'month': month,
      };
      final uri = Uri.parse('$baseUrlSync/items/physical_stock')
          .replace(queryParameters: params.isEmpty ? null : params);
      final response = await http
          .get(uri, headers: await _getHeaders())
          .timeout(const Duration(seconds: 30));

      return _handleResponse<Map<String, dynamic>>(response, (data) => data);
    } catch (e) {
      return ApiResponse.error(message: 'Connection error: $e');
    }
  }

  /// Save physical stock counts for a location/week.
  /// entries: [{item_id, physical_qty}]
  Future<ApiResponse<Map<String, dynamic>>> savePhysicalStock({
    required int locationId,
    required int weekNumber,
    required List<Map<String, dynamic>> entries,
  }) async {
    try {
      final response = await http
          .post(
            Uri.parse('$baseUrlSync/items/physical_stock/save'),
            headers: await _getHeaders(),
            body: json.encode({
              'location_id': locationId,
              'week_number': weekNumber,
              'entries': entries,
            }),
          )
          .timeout(const Duration(seconds: 30));

      return _handleResponse<Map<String, dynamic>>(response, (data) => data);
    } catch (e) {
      return ApiResponse.error(message: 'Connection error: $e');
    }
  }

  /// Physical stock report: latest count per (week, item, location) for the
  /// month, with surplus/shortage/matched summary.
  Future<ApiResponse<Map<String, dynamic>>> getPhysicalStockReport({
    String? month,
    String? week, // '1'..'4' or null for all
    int? locationId,
  }) async {
    try {
      final params = <String, String>{
        if (month != null) 'month': month,
        if (week != null) 'week': week,
        if (locationId != null && locationId > 0)
          'location_id': locationId.toString(),
      };
      final uri = Uri.parse('$baseUrlSync/items/physical_stock/report')
          .replace(queryParameters: params.isEmpty ? null : params);
      final response = await http
          .get(uri, headers: await _getHeaders())
          .timeout(const Duration(seconds: 30));

      return _handleResponse<Map<String, dynamic>>(response, (data) => data);
    } catch (e) {
      return ApiResponse.error(message: 'Connection error: $e');
    }
  }

  /// Applies one counted row's surplus/shortage straight into stock and
  /// logs it in the inventory trail. Refused server-side if the row is
  /// already applied or already linked to a write-off sale -- see
  /// PhysicalStockCount.isResolved for the client-side mirror of that.
  Future<ApiResponse<Map<String, dynamic>>> updatePhysicalStock({
    required int countId,
    required int itemId,
    required int locationId,
  }) async {
    try {
      final response = await http
          .post(
            Uri.parse('$baseUrlSync/items/physical_stock/update_stock'),
            headers: await _getHeaders(),
            body: json.encode({
              'count_id': countId,
              'item_id': itemId,
              'location_id': locationId,
            }),
          )
          .timeout(const Duration(seconds: 30));

      return _handleResponse<Map<String, dynamic>>(response, (data) => data);
    } catch (e) {
      return ApiResponse.error(message: 'Connection error: $e');
    }
  }

  /// Bulk version of updatePhysicalStock: applies every row passed in, one
  /// at a time server-side. items: [{count_id, item_id, location_id}].
  /// A bad row (already applied, etc.) is reported back in `failed` rather
  /// than stopping the rest -- check the response body, not just isSuccess.
  Future<ApiResponse<Map<String, dynamic>>> updatePhysicalStockBulk(
    List<Map<String, dynamic>> items,
  ) async {
    try {
      final response = await http
          .post(
            Uri.parse('$baseUrlSync/items/physical_stock/update_stock_bulk'),
            headers: await _getHeaders(),
            body: json.encode({'items': items}),
          )
          .timeout(const Duration(seconds: 30));

      return _handleResponse<Map<String, dynamic>>(response, (data) => data);
    } catch (e) {
      return ApiResponse.error(message: 'Connection error: $e');
    }
  }

  /// Marks an item handled for this week without recording a real count
  /// (locked store room, in transit, etc). Fails server-side if a count
  /// already exists for this item/location/week.
  Future<ApiResponse<Map<String, dynamic>>> deferPhysicalStock({
    required int itemId,
    required int locationId,
    required int weekNumber,
    String? reason,
  }) async {
    try {
      final response = await http
          .post(
            Uri.parse('$baseUrlSync/items/physical_stock/defer'),
            headers: await _getHeaders(),
            body: json.encode({
              'item_id': itemId,
              'location_id': locationId,
              'week_number': weekNumber,
              if (reason != null && reason.isNotEmpty) 'reason': reason,
            }),
          )
          .timeout(const Duration(seconds: 30));

      return _handleResponse<Map<String, dynamic>>(response, (data) => data);
    } catch (e) {
      return ApiResponse.error(message: 'Connection error: $e');
    }
  }

  /// Loss Stock report: every shortage this month, valued at selling price.
  Future<ApiResponse<Map<String, dynamic>>> getPhysicalStockLossReport({
    String? month,
    String? week, // '1'..'4' or null for all
    int? locationId,
  }) async {
    try {
      final params = <String, String>{
        if (month != null) 'month': month,
        if (week != null) 'week': week,
        if (locationId != null && locationId > 0)
          'location_id': locationId.toString(),
      };
      final uri = Uri.parse('$baseUrlSync/items/physical_stock/loss_report')
          .replace(queryParameters: params.isEmpty ? null : params);
      final response = await http
          .get(uri, headers: await _getHeaders())
          .timeout(const Duration(seconds: 30));

      return _handleResponse<Map<String, dynamic>>(response, (data) => data);
    } catch (e) {
      return ApiResponse.error(message: 'Connection error: $e');
    }
  }

  // ─── Transfer API ───────────────────────────────────────────────────────

  Future<ApiResponse<List<Map<String, dynamic>>>> getTransfers({
    int limit = 50,
    int offset = 0,
    DateTime? dateFrom,
    DateTime? dateTo,
  }) async {
    try {
      final params = {
        'limit': '$limit',
        'offset': '$offset',
        if (dateFrom != null)
          'date_from':
              '${dateFrom.year}-${dateFrom.month.toString().padLeft(2, '0')}-${dateFrom.day.toString().padLeft(2, '0')}',
        if (dateTo != null)
          'date_to':
              '${dateTo.year}-${dateTo.month.toString().padLeft(2, '0')}-${dateTo.day.toString().padLeft(2, '0')}',
      };
      final response = await http
          .get(
            Uri.parse('$baseUrlSync/transfers')
                .replace(queryParameters: params),
            headers: await _getHeaders(),
          )
          .timeout(const Duration(seconds: 15));
      return _handleResponse<List<Map<String, dynamic>>>(
        response,
        (data) =>
            (data['transfers'] as List<dynamic>?)
                ?.cast<Map<String, dynamic>>() ??
            [],
      );
    } catch (e) {
      return ApiResponse.error(message: 'Connection error: $e');
    }
  }

  Future<ApiResponse<List<Map<String, dynamic>>>> getTransferItems() async {
    try {
      final response = await http
          .get(
            Uri.parse('$baseUrlSync/transfers/items'),
            headers: await _getHeaders(),
          )
          .timeout(const Duration(seconds: 15));
      return _handleResponse<List<Map<String, dynamic>>>(
        response,
        (data) =>
            (data['items'] as List<dynamic>?)?.cast<Map<String, dynamic>>() ??
            [],
      );
    } catch (e) {
      return ApiResponse.error(message: 'Connection error: $e');
    }
  }

  Future<ApiResponse<Map<String, dynamic>>> getTransferInventory(
      int itemId, int stockId) async {
    try {
      final response = await http
          .get(
            Uri.parse(
                '$baseUrlSync/transfers/inventory?item_id=$itemId&stock_id=$stockId'),
            headers: await _getHeaders(),
          )
          .timeout(const Duration(seconds: 15));
      return _handleResponse<Map<String, dynamic>>(
        response,
        (data) => data as Map<String, dynamic>,
      );
    } catch (e) {
      return ApiResponse.error(message: 'Connection error: $e');
    }
  }

  Future<ApiResponse<Map<String, dynamic>>> createTransfer({
    required int itemId,
    required int stockId,
    required double quantity,
  }) async {
    try {
      final response = await http
          .post(
            Uri.parse('$baseUrlSync/transfers/create'),
            headers: await _getHeaders(),
            body: json.encode({
              'item_id': itemId,
              'stock_id': stockId,
              'quantity': quantity,
            }),
          )
          .timeout(const Duration(seconds: 20));
      return _handleResponse<Map<String, dynamic>>(
        response,
        (data) => data as Map<String, dynamic>,
      );
    } catch (e) {
      return ApiResponse.error(message: 'Connection error: $e');
    }
  }

  // ─── Subscription API ───────────────────────────────────────────────────

  /// Initiate a subscription payment via Pesapal.
  /// Returns { redirect_url, merchant_reference, amount, package_name }
  Future<ApiResponse<Map<String, dynamic>>> initiateSubscriptionPayment(
      int packageId) async {
    try {
      final response = await http
          .post(
            Uri.parse('$baseUrlSync/subscription/initiate'),
            headers: await _getHeaders(),
            body: json.encode({'package_id': packageId}),
          )
          .timeout(const Duration(seconds: 20));

      return _handleResponse<Map<String, dynamic>>(
        response,
        (data) => data as Map<String, dynamic>,
      );
    } catch (e) {
      return ApiResponse.error(message: 'Connection error: $e');
    }
  }

  /// Poll payment status by merchant reference.
  /// Returns { status: 'pending'|'completed'|'failed', subscription?: {...} }
  Future<ApiResponse<Map<String, dynamic>>> checkPaymentStatus(
      String merchantRef) async {
    try {
      final response = await http
          .get(
            Uri.parse(
                '$baseUrlSync/subscription/status?ref=${Uri.encodeComponent(merchantRef)}'),
            headers: await _getHeaders(),
          )
          .timeout(const Duration(seconds: 15));

      return _handleResponse<Map<String, dynamic>>(
        response,
        (data) => data as Map<String, dynamic>,
      );
    } catch (e) {
      return ApiResponse.error(message: 'Connection error: $e');
    }
  }

  // ─── Business Intelligence API ────────────────────────────────────────────

  /// Internal helper for the BI report endpoints under /reports/bi/*.
  /// Returns the raw `data` object ({ rows, summary, filters, ... }).
  Future<ApiResponse<Map<String, dynamic>>> _getBiReport(
    String path,
    Map<String, String> params,
  ) async {
    try {
      final uri = Uri.parse('$baseUrlSync/reports/bi/$path')
          .replace(queryParameters: params.isNotEmpty ? params : null);
      final response = await http
          .get(uri, headers: await _getHeaders())
          .timeout(const Duration(seconds: 30));
      return _handleResponse<Map<String, dynamic>>(
        response,
        (data) => data,
      );
    } catch (e) {
      return ApiResponse.error(message: 'Connection error: $e');
    }
  }

  /// BI: top-performing items (revenue/quantity/profit/margin).
  Future<ApiResponse<Map<String, dynamic>>> getBiTopItems({
    required String startDate,
    required String endDate,
    String sortBy = 'revenue',
    int limit = 15,
    int? locationId,
  }) {
    final params = {
      'start_date': startDate,
      'end_date': endDate,
      'sort_by': sortBy,
      'limit': '$limit',
      if (locationId != null) 'location_id': '$locationId',
    };
    return _getBiReport('top_items', params);
  }

  /// BI: this period vs. the previous equal-length period.
  Future<ApiResponse<Map<String, dynamic>>> getBiPeriodComparison({
    required String startDate,
    required String endDate,
    int limit = 10,
    int? locationId,
  }) {
    final params = {
      'start_date': startDate,
      'end_date': endDate,
      'limit': '$limit',
      if (locationId != null) 'location_id': '$locationId',
    };
    return _getBiReport('period_comparison', params);
  }

  /// BI: items in stock not sold in [days] days.
  Future<ApiResponse<Map<String, dynamic>>> getBiSlowMoving({
    int days = 30,
    int limit = 50,
    int? locationId,
  }) {
    final params = {
      'days': '$days',
      'limit': '$limit',
      if (locationId != null) 'location_id': '$locationId',
    };
    return _getBiReport('slow_moving', params);
  }

  /// BI: fast-selling, low-stock items with a suggested reorder quantity.
  Future<ApiResponse<Map<String, dynamic>>> getBiStockSuggestions({
    required String startDate,
    required String endDate,
    int limit = 50,
    int? locationId,
  }) {
    final params = {
      'start_date': startDate,
      'end_date': endDate,
      'limit': '$limit',
      if (locationId != null) 'location_id': '$locationId',
    };
    return _getBiReport('stock_suggestions', params);
  }

  /// BI: current report thresholds (tenant-wide, admin-editable).
  Future<ApiResponse<BiSettings>> getBiSettings() async {
    try {
      final response = await http
          .get(Uri.parse('$baseUrlSync/reports/bi/settings'), headers: await _getHeaders())
          .timeout(const Duration(seconds: 30));
      return _handleResponse<BiSettings>(response, (data) => BiSettings.fromJson(data));
    } catch (e) {
      return ApiResponse.error(message: 'Connection error: $e');
    }
  }

  /// BI: save report thresholds. Admin-only on the backend (employees grant).
  Future<ApiResponse<BiSettings>> saveBiSettings(BiSettings settings) async {
    try {
      final response = await http
          .post(
            Uri.parse('$baseUrlSync/reports/bi/settings/save'),
            headers: await _getHeaders(),
            body: jsonEncode(settings.toJson()),
          )
          .timeout(const Duration(seconds: 30));
      return _handleResponse<BiSettings>(response, (data) => BiSettings.fromJson(data));
    } catch (e) {
      return ApiResponse.error(message: 'Connection error: $e');
    }
  }

  /// Get user permissions
  Future<Map<String, dynamic>> getUserPermissions() async {
    try {
      final response = await http
          .get(
        Uri.parse('$baseUrlSync/auth/permissions'),
        headers: await _getHeaders(),
      )
          .timeout(
        const Duration(seconds: 30),
        onTimeout: () {
          throw Exception('Connection timeout');
        },
      );

      return json.decode(response.body);
    } catch (e) {
      debugPrint('Error fetching permissions: $e');
      rethrow;
    }
  }

  /// Verify token
  Future<ApiResponse<User>> verifyToken() async {
    try {
      final response = await http.post(
        Uri.parse('$baseUrlSync/auth/verify'),
        headers: await _getHeaders(),
      );

      return _handleResponse<User>(
        response,
        (data) => User.fromJson(data),
      );
    } catch (e) {
      return ApiResponse.error(message: 'Connection error: $e');
    }
  }

  /// Refresh token
  Future<ApiResponse<Map<String, dynamic>>> refreshToken() async {
    try {
      final response = await http.post(
        Uri.parse('$baseUrlSync/auth/refresh'),
        headers: await _getHeaders(),
      );

      final result = _handleResponse<Map<String, dynamic>>(
        response,
        (data) => data,
      );

      // Update token if refresh successful
      if (result.isSuccess && result.data?['token'] != null) {
        await saveToken(result.data!['token']);
      }

      return result;
    } catch (e) {
      return ApiResponse.error(message: 'Connection error: $e');
    }
  }

  /// Logout
  /// NOTE: This preserves biometric credentials for convenience
  /// Only clears session data (auth_token, user_permissions)
  Future<ApiResponse<void>> logout() async {
    try {
      await http.post(
        Uri.parse('$baseUrlSync/auth/logout'),
        headers: await _getHeaders(),
      );
      return ApiResponse.success(message: 'Logged out successfully');
    } catch (e) {
      return ApiResponse.error(message: 'Connection error: $e');
    } finally {
      // Always clear the local session, even if the server call failed
      // (offline logout must not leave a usable token on the device).
      // Clear only session data - preserve biometric credentials:
      // biometric_enabled / biometric_username / biometric_password are
      // kept so the user can login with biometrics again.
      await clearToken();
    }
  }

  // ============ Z REPORTS ENDPOINTS ============

  /// Get all Z reports
  Future<ApiResponse<List<ZReportListItem>>> getZReports({
    String? startDate,
    String? endDate,
    int? locationId,
    int limit = 50,
    int offset = 0,
  }) async {
    try {
      final queryParams = {
        'limit': limit.toString(),
        'offset': offset.toString(),
        if (startDate != null) 'start_date': startDate,
        if (endDate != null) 'end_date': endDate,
        if (locationId != null) 'location_id': locationId.toString(),
      };

      final uri = Uri.parse('$baseUrlSync/zreports').replace(
        queryParameters: queryParams,
      );

      final response = await http.get(uri, headers: await _getHeaders());

      if (response.statusCode >= 200 && response.statusCode < 300) {
        final jsonResponse = json.decode(response.body);
        final data = jsonResponse['data'];
        final reports = (data['z_reports'] as List)
            .map((item) => ZReportListItem.fromJson(item))
            .toList();

        return ApiResponse.success(
          data: reports,
          message: jsonResponse['message'],
        );
      } else {
        final jsonResponse = json.decode(response.body);
        return ApiResponse.error(
          message: jsonResponse['message'] ?? 'Failed to fetch Z reports',
          statusCode: response.statusCode,
        );
      }
    } catch (e) {
      return ApiResponse.error(message: 'Connection error: $e');
    }
  }

  /// Get single Z report
  Future<ApiResponse<ZReportDetails>> getZReport(int id) async {
    try {
      final response = await http.get(
        Uri.parse('$baseUrlSync/zreports/$id'),
        headers: await _getHeaders(),
      );

      return _handleResponse<ZReportDetails>(
        response,
        (data) => ZReportDetails.fromJson(data),
      );
    } catch (e) {
      return ApiResponse.error(message: 'Connection error: $e');
    }
  }

  /// Create Z report with file
  Future<ApiResponse<ZReportDetails>> createZReport({
    required double turnover,
    required double net,
    required double tax,
    required double turnoverExSr,
    required double total,
    required double totalCharges,
    required String date,
    int? stockLocationId,
    required String picFile, // Base64 encoded file
  }) async {
    try {
      final body = <String, dynamic>{
        'turnover': turnover,
        'net': net,
        'tax': tax,
        'turnover_ex_sr': turnoverExSr,
        'total': total,
        'total_charges': totalCharges,
        'date': date,
        'pic_file': picFile,
      };

      if (stockLocationId != null) {
        body['stock_location_id'] = stockLocationId;
      }

      final response = await http.post(
        Uri.parse('$baseUrlSync/zreports/create'),
        headers: await _getHeaders(),
        body: jsonEncode(body),
      );

      return _handleResponse<ZReportDetails>(
        response,
        (data) => ZReportDetails.fromJson(data),
      );
    } catch (e) {
      return ApiResponse.error(message: 'Connection error: $e');
    }
  }

  /// Update Z report
  Future<ApiResponse<ZReportDetails>> updateZReport({
    required int id,
    required double turnover,
    required double net,
    required double tax,
    required double turnoverExSr,
    required double total,
    required double totalCharges,
    required String date,
    int? stockLocationId,
    String? picFile, // Optional base64 encoded file
  }) async {
    try {
      final body = <String, dynamic>{
        'turnover': turnover,
        'net': net,
        'tax': tax,
        'turnover_ex_sr': turnoverExSr,
        'total': total,
        'total_charges': totalCharges,
        'date': date,
      };

      if (stockLocationId != null) {
        body['stock_location_id'] = stockLocationId;
      }

      if (picFile != null) {
        body['pic_file'] = picFile;
      }

      final response = await http.put(
        Uri.parse('$baseUrlSync/zreports/update/$id'),
        headers: await _getHeaders(),
        body: jsonEncode(body),
      );

      return _handleResponse<ZReportDetails>(
        response,
        (data) => ZReportDetails.fromJson(data),
      );
    } catch (e) {
      return ApiResponse.error(message: 'Connection error: $e');
    }
  }

  /// Delete Z report
  Future<ApiResponse<void>> deleteZReport(int id) async {
    try {
      final response = await http.delete(
        Uri.parse('$baseUrlSync/zreports/delete/$id'),
        headers: await _getHeaders(),
      );

      return _handleResponse<void>(response, null);
    } catch (e) {
      return ApiResponse.error(message: 'Connection error: $e');
    }
  }

  // ============ CASH SUBMIT ENDPOINTS ============

  /// Get all cash submissions
  Future<ApiResponse<List<CashSubmitListItem>>> getCashSubmissions({
    String? startDate,
    String? endDate,
    int? supervisorId,
    int? locationId,
    int limit = 50,
    int offset = 0,
  }) async {
    try {
      final queryParams = {
        'limit': limit.toString(),
        'offset': offset.toString(),
        if (startDate != null) 'start_date': startDate,
        if (endDate != null) 'end_date': endDate,
        if (supervisorId != null) 'supervisor_id': supervisorId.toString(),
        if (locationId != null) 'location_id': locationId.toString(),
      };

      final uri = Uri.parse('$baseUrlSync/cashsubmit').replace(
        queryParameters: queryParams,
      );

      final response = await http.get(uri, headers: await _getHeaders());

      if (response.statusCode >= 200 && response.statusCode < 300) {
        final jsonResponse = json.decode(response.body);
        final data = jsonResponse['data'];
        final submissions = (data['cash_submissions'] as List)
            .map((item) => CashSubmitListItem.fromJson(item))
            .toList();

        return ApiResponse.success(
          data: submissions,
          message: jsonResponse['message'],
        );
      } else {
        final jsonResponse = json.decode(response.body);
        return ApiResponse.error(
          message:
              jsonResponse['message'] ?? 'Failed to fetch cash submissions',
          statusCode: response.statusCode,
        );
      }
    } catch (e) {
      return ApiResponse.error(message: 'Connection error: $e');
    }
  }

  /// Create cash submission
  Future<ApiResponse<CashSubmitDetails>> createCashSubmission({
    required double amount,
    required String date,
    required int supervisorId,
    int? stockLocationId,
  }) async {
    try {
      final response = await http.post(
        Uri.parse('$baseUrlSync/cashsubmit/create'),
        headers: await _getHeaders(),
        body: json.encode({
          'amount': amount,
          'date': date,
          'supervisor_id': supervisorId,
          if (stockLocationId != null) 'stock_location_id': stockLocationId,
        }),
      );

      return _handleResponse<CashSubmitDetails>(
        response,
        (data) => CashSubmitDetails.fromJson(data),
      );
    } catch (e) {
      return ApiResponse.error(message: 'Connection error: $e');
    }
  }

  /// Update cash submission
  Future<ApiResponse<CashSubmitDetails>> updateCashSubmission(
    int id, {
    required double amount,
    required String date,
    required int supervisorId,
  }) async {
    try {
      final response = await http.put(
        Uri.parse('$baseUrlSync/cashsubmit/$id'),
        headers: await _getHeaders(),
        body: json.encode({
          'amount': amount,
          'date': date,
          'supervisor_id': supervisorId,
        }),
      );

      return _handleResponse<CashSubmitDetails>(
        response,
        (data) => CashSubmitDetails.fromJson(data),
      );
    } catch (e) {
      return ApiResponse.error(message: 'Connection error: $e');
    }
  }

  /// Delete cash submission
  Future<ApiResponse<void>> deleteCashSubmission(int id) async {
    try {
      final response = await http.delete(
        Uri.parse('$baseUrlSync/cashsubmit/$id'),
        headers: await _getHeaders(),
      );

      if (response.statusCode >= 200 && response.statusCode < 300) {
        return ApiResponse.success(
            message: 'Cash submission deleted successfully');
      } else {
        final jsonResponse = json.decode(response.body);
        return ApiResponse.error(
          message:
              jsonResponse['message'] ?? 'Failed to delete cash submission',
          statusCode: response.statusCode,
        );
      }
    } catch (e) {
      return ApiResponse.error(message: 'Connection error: $e');
    }
  }

  /// Get supervisors list
  /// [locationId] - Optional location ID to filter supervisors by location
  Future<ApiResponse<List<Supervisor>>> getSupervisors(
      {int? locationId}) async {
    try {
      final queryParams = <String, String>{};
      if (locationId != null) {
        queryParams['location_id'] = locationId.toString();
      }

      final uri = Uri.parse('$baseUrlSync/cashsubmit/supervisors').replace(
          queryParameters: queryParams.isNotEmpty ? queryParams : null);

      final response = await http.get(
        uri,
        headers: await _getHeaders(),
      );

      if (response.statusCode >= 200 && response.statusCode < 300) {
        final jsonResponse = json.decode(response.body);
        final data = jsonResponse['data'];
        final supervisors = (data['supervisors'] as List)
            .map((item) => Supervisor.fromJson(item))
            .toList();

        return ApiResponse.success(
          data: supervisors,
          message: jsonResponse['message'],
        );
      } else {
        final jsonResponse = json.decode(response.body);
        return ApiResponse.error(
          message: jsonResponse['message'] ?? 'Failed to fetch supervisors',
          statusCode: response.statusCode,
        );
      }
    } catch (e) {
      return ApiResponse.error(message: 'Connection error: $e');
    }
  }

  /// Get today's cash submission summary
  Future<ApiResponse<Map<String, dynamic>>> getCashSubmitTodaySummary({
    String? date,
    int? locationId,
  }) async {
    try {
      final queryParams = <String, String>{};
      if (date != null) queryParams['date'] = date;
      if (locationId != null)
        queryParams['location_id'] = locationId.toString();

      final uri = Uri.parse('$baseUrlSync/cashsubmit/today_summary').replace(
          queryParameters: queryParams.isNotEmpty ? queryParams : null);

      print('🌐 Calling: $uri');

      final response = await http.get(
        uri,
        headers: await _getHeaders(),
      );

      print('📥 Response status: ${response.statusCode}');
      print(
          '📥 Response body (first 200 chars): ${response.body.substring(0, response.body.length > 200 ? 200 : response.body.length)}');

      if (response.statusCode >= 200 && response.statusCode < 300) {
        try {
          final jsonResponse = json.decode(response.body);
          return ApiResponse.success(
            data: jsonResponse['data'],
            message: jsonResponse['message'],
          );
        } catch (e) {
          print('❌ JSON decode error: $e');
          print('❌ Response body: ${response.body}');
          return ApiResponse.error(message: 'Invalid JSON response: $e');
        }
      } else {
        try {
          final jsonResponse = json.decode(response.body);
          return ApiResponse.error(
            message: jsonResponse['message'] ?? 'Failed to fetch today summary',
            statusCode: response.statusCode,
          );
        } catch (e) {
          return ApiResponse.error(
            message:
                'Server error (${response.statusCode}): ${response.body.substring(0, 100)}',
            statusCode: response.statusCode,
          );
        }
      }
    } catch (e) {
      print('❌ Connection error: $e');
      return ApiResponse.error(message: 'Connection error: $e');
    }
  }

  /// Get sellers report (Leruma-specific)
  Future<ApiResponse<Map<String, dynamic>>> getSellersReport({
    String? startDate,
    String? endDate,
    int? supervisorId,
    int? locationId,
  }) async {
    try {
      final queryParams = <String, String>{};
      if (startDate != null) queryParams['start_date'] = startDate;
      if (endDate != null) queryParams['end_date'] = endDate;
      if (supervisorId != null)
        queryParams['supervisor_id'] = supervisorId.toString();
      if (locationId != null)
        queryParams['location_id'] = locationId.toString();

      final uri = Uri.parse('$baseUrlSync/cashsubmit/sellers_report').replace(
          queryParameters: queryParams.isNotEmpty ? queryParams : null);

      final response = await http.get(
        uri,
        headers: await _getHeaders(),
      );

      if (response.statusCode >= 200 && response.statusCode < 300) {
        final jsonResponse = json.decode(response.body);
        return ApiResponse.success(
          data: jsonResponse['data'],
          message: jsonResponse['message'],
        );
      } else {
        final jsonResponse = json.decode(response.body);
        return ApiResponse.error(
          message: jsonResponse['message'] ?? 'Failed to fetch sellers report',
          statusCode: response.statusCode,
        );
      }
    } catch (e) {
      return ApiResponse.error(message: 'Connection error: $e');
    }
  }

  // ============ CONTRACTS ENDPOINTS ============

  /// Get all contracts
  Future<ApiResponse<List<Contract>>> getContracts() async {
    try {
      final response = await http.get(
        Uri.parse('$baseUrlSync/contracts'),
        headers: await _getHeaders(),
      );

      if (response.statusCode >= 200 && response.statusCode < 300) {
        final jsonResponse = json.decode(response.body);
        final data = jsonResponse['data'];
        final contracts = (data['contracts'] as List)
            .map((item) => Contract.fromJson(item))
            .toList();

        return ApiResponse.success(
          data: contracts,
          message: jsonResponse['message'],
        );
      } else {
        final jsonResponse = json.decode(response.body);
        return ApiResponse.error(
          message: jsonResponse['message'] ?? 'Failed to fetch contracts',
          statusCode: response.statusCode,
        );
      }
    } catch (e) {
      return ApiResponse.error(message: 'Connection error: $e');
    }
  }

  /// Get single contract
  Future<ApiResponse<Contract>> getContract(int id) async {
    try {
      final response = await http.get(
        Uri.parse('$baseUrlSync/contracts/$id'),
        headers: await _getHeaders(),
      );

      return _handleResponse<Contract>(
        response,
        (data) => Contract.fromJson(data),
      );
    } catch (e) {
      return ApiResponse.error(message: 'Connection error: $e');
    }
  }

  /// Get contract statement
  Future<ApiResponse<Map<String, dynamic>>> getContractStatement(
    int contractId, {
    String? startDate,
    String? endDate,
  }) async {
    try {
      final queryParams = {
        if (startDate != null) 'start_date': startDate,
        if (endDate != null) 'end_date': endDate,
      };

      final uri =
          Uri.parse('$baseUrlSync/contracts/$contractId/statement').replace(
        queryParameters: queryParams,
      );

      final response = await http.get(uri, headers: await _getHeaders());

      if (response.statusCode >= 200 && response.statusCode < 300) {
        final jsonResponse = json.decode(response.body);
        return ApiResponse.success(
          data: jsonResponse['data'],
          message: jsonResponse['message'],
        );
      } else {
        final jsonResponse = json.decode(response.body);
        return ApiResponse.error(
          message:
              jsonResponse['message'] ?? 'Failed to fetch contract statement',
          statusCode: response.statusCode,
        );
      }
    } catch (e) {
      return ApiResponse.error(message: 'Connection error: $e');
    }
  }

  /// Record a payment against a contract. Requires
  /// PermissionIds.contractsPaymentsAdd, a separate grant from just viewing
  /// contracts. Response carries the contract's fresh metrics (balance,
  /// days_unpaid, status, ...) so the caller can update its display without
  /// a second round trip -- see api/Contracts::add_payment on the backend.
  Future<ApiResponse<Map<String, dynamic>>> addContractPayment(
    int contractId, {
    required double amount,
    required String date,
    String? description,
    String? receiptDataUri,
  }) async {
    try {
      final response = await http.post(
        Uri.parse('$baseUrlSync/contracts/$contractId/payments'),
        headers: await _getHeaders(),
        body: json.encode({
          'amount': amount,
          'date': date,
          if (description != null && description.isNotEmpty)
            'description': description,
          if (receiptDataUri != null) 'receipt': receiptDataUri,
        }),
      );

      return _handleResponse<Map<String, dynamic>>(response, (data) => data);
    } catch (e) {
      return ApiResponse.error(message: 'Connection error: $e');
    }
  }

  /// Create a contract. Requires PermissionIds.contractsAdd. `date` can be
  /// any day, past or future -- also the entry point for "renew": the
  /// caller pre-fills these fields from an existing contract and this just
  /// creates a normal new one, same as web Contracts::addContract().
  Future<ApiResponse<Map<String, dynamic>>> createContract({
    required String name,
    required String date,
    required String endDate,
    required int contractTime,
    required double returnAmount,
    required double contractCost,
    required double contractAmount,
    String? phone,
    String? whatsappPhone,
    String? guarantor1,
    String? phoneGuarantor1,
    String? guarantor2,
    String? phoneGuarantor2,
    String? contractDescription,
    String? assetPlateNumber,
    String? assetChassisNumber,
    String? assetInsuranceProvider,
    String? assetInsuranceExpiry,
    bool isRenewal = false,
  }) async {
    try {
      final response = await http.post(
        Uri.parse('$baseUrlSync/contracts/create'),
        headers: await _getHeaders(),
        body: json.encode({
          'name': name,
          'date': date,
          'end_date': endDate,
          'contract_time': contractTime,
          'return_amount': returnAmount,
          'contract_cost': contractCost,
          'contract_amount': contractAmount,
          if (phone != null && phone.isNotEmpty) 'phone': phone,
          if (whatsappPhone != null && whatsappPhone.isNotEmpty)
            'whatsapp_phone': whatsappPhone,
          if (guarantor1 != null && guarantor1.isNotEmpty)
            'guarantor1': guarantor1,
          if (phoneGuarantor1 != null && phoneGuarantor1.isNotEmpty)
            'phone_guarantor1': phoneGuarantor1,
          if (guarantor2 != null && guarantor2.isNotEmpty)
            'guarantor2': guarantor2,
          if (phoneGuarantor2 != null && phoneGuarantor2.isNotEmpty)
            'phone_guarantor2': phoneGuarantor2,
          if (contractDescription != null && contractDescription.isNotEmpty)
            'contract_description': contractDescription,
          if (assetPlateNumber != null && assetPlateNumber.isNotEmpty)
            'asset_plate_number': assetPlateNumber,
          if (assetChassisNumber != null && assetChassisNumber.isNotEmpty)
            'asset_chassis_number': assetChassisNumber,
          if (assetInsuranceProvider != null &&
              assetInsuranceProvider.isNotEmpty)
            'asset_insurance_provider': assetInsuranceProvider,
          if (assetInsuranceExpiry != null && assetInsuranceExpiry.isNotEmpty)
            'asset_insurance_expiry': assetInsuranceExpiry,
          'is_renewal': isRenewal,
        }),
      );

      return _handleResponse<Map<String, dynamic>>(response, (data) => data);
    } catch (e) {
      return ApiResponse.error(message: 'Connection error: $e');
    }
  }

  /// Update just a contract's asset (vehicle) identity fields -- insurance
  /// renewed, a typo'd plate number fixed, etc. Requires
  /// PermissionIds.contractsAdd, same grant as create. See
  /// api/Contracts::update_asset on the backend.
  Future<ApiResponse<Map<String, dynamic>>> updateContractAsset(
    int contractId, {
    String? assetPlateNumber,
    String? assetChassisNumber,
    String? assetInsuranceProvider,
    String? assetInsuranceExpiry,
  }) async {
    try {
      final response = await http.post(
        Uri.parse('$baseUrlSync/contracts/$contractId/asset'),
        headers: await _getHeaders(),
        body: json.encode({
          'asset_plate_number': assetPlateNumber,
          'asset_chassis_number': assetChassisNumber,
          'asset_insurance_provider': assetInsuranceProvider,
          'asset_insurance_expiry': assetInsuranceExpiry,
        }),
      );

      return _handleResponse<Map<String, dynamic>>(response, (data) => data);
    } catch (e) {
      return ApiResponse.error(message: 'Connection error: $e');
    }
  }

  /// A customer's repayment history by phone number -- trust signal shown
  /// on the New Contract / Renew form. See api/Contracts::customer_history
  /// on the backend; there's no separate Customer record, so this matches
  /// by phone number across the tenant's past contracts.
  Future<ApiResponse<Map<String, dynamic>>> getCustomerHistory(
    String phone, {
    int? excludeContractId,
  }) async {
    try {
      final params = {
        'phone': phone,
        if (excludeContractId != null)
          'exclude_id': excludeContractId.toString(),
      };
      final uri = Uri.parse('$baseUrlSync/contracts/customer-history')
          .replace(queryParameters: params);
      final response = await http.get(uri, headers: await _getHeaders());

      return _handleResponse<Map<String, dynamic>>(response, (data) => data);
    } catch (e) {
      return ApiResponse.error(message: 'Connection error: $e');
    }
  }

  /// Contract Rules / Message Templates -- same tenant-wide settings web
  /// edits at My Subscription -> Contract Rules. Requires
  /// PermissionIds.contractsAdd, same as creating/renewing a contract.
  Future<ApiResponse<ContractSettings>> getContractSettings() async {
    try {
      final response = await http.get(
        Uri.parse('$baseUrlSync/contract-settings'),
        headers: await _getHeaders(),
      );
      return _handleResponse<ContractSettings>(
          response, (data) => ContractSettings.fromJson(data));
    } catch (e) {
      return ApiResponse.error(message: 'Connection error: $e');
    }
  }

  Future<ApiResponse<ContractSettings>> saveContractSettings(
      ContractSettings settings) async {
    try {
      final response = await http.post(
        Uri.parse('$baseUrlSync/contract-settings/save'),
        headers: await _getHeaders(),
        body: json.encode(settings.toJson()),
      );
      return _handleResponse<ContractSettings>(
          response, (data) => ContractSettings.fromJson(data));
    } catch (e) {
      return ApiResponse.error(message: 'Connection error: $e');
    }
  }

  /// Admin-only business settings (business info, approval toggles, optional
  /// modules, contract deposit bank accounts) -- mobile equivalent of web's
  /// My Subscription page. Requires PermissionIds.employees on both ends.
  Future<ApiResponse<BusinessSettings>> getBusinessSettings() async {
    try {
      final response = await http.get(
        Uri.parse('$baseUrlSync/business-settings'),
        headers: await _getHeaders(),
      );
      return _handleResponse<BusinessSettings>(
          response, (data) => BusinessSettings.fromJson(data));
    } catch (e) {
      return ApiResponse.error(message: 'Connection error: $e');
    }
  }

  Future<ApiResponse<BusinessSettings>> saveBusinessSettings(
      BusinessInfo businessInfo, ApprovalSettings approvals) async {
    try {
      final response = await http.post(
        Uri.parse('$baseUrlSync/business-settings/save'),
        headers: await _getHeaders(),
        body: json.encode({
          'business_info': businessInfo.toJson(),
          'approvals': approvals.toJson(),
        }),
      );
      return _handleResponse<BusinessSettings>(
          response, (data) => BusinessSettings.fromJson(data));
    } catch (e) {
      return ApiResponse.error(message: 'Connection error: $e');
    }
  }

  Future<ApiResponse<List<OptionalModule>>> toggleOptionalModule(
      String moduleId, bool enable) async {
    try {
      final response = await http.post(
        Uri.parse('$baseUrlSync/business-settings/toggle-module/$moduleId'),
        headers: await _getHeaders(),
        body: json.encode({'enable': enable}),
      );
      return _handleResponse<List<OptionalModule>>(
        response,
        (data) => (data['optional_modules'] as List<dynamic>)
            .map((m) => OptionalModule.fromJson(m as Map<String, dynamic>))
            .toList(),
      );
    } catch (e) {
      return ApiResponse.error(message: 'Connection error: $e');
    }
  }

  Future<ApiResponse<LimitApproval>> toggleCreditApproval(
      bool enable, double limit) async {
    try {
      final response = await http.post(
        Uri.parse('$baseUrlSync/business-settings/toggle-credit-approval'),
        headers: await _getHeaders(),
        body: json.encode({'enable': enable, 'limit': limit}),
      );
      return _handleResponse<LimitApproval>(
          response,
          (data) => LimitApproval.fromJson(
              data['credit_approval'] as Map<String, dynamic>));
    } catch (e) {
      return ApiResponse.error(message: 'Connection error: $e');
    }
  }

  Future<ApiResponse<LimitApproval>> toggleDebtApproval(
      bool enable, double limit) async {
    try {
      final response = await http.post(
        Uri.parse('$baseUrlSync/business-settings/toggle-debt-approval'),
        headers: await _getHeaders(),
        body: json.encode({'enable': enable, 'limit': limit}),
      );
      return _handleResponse<LimitApproval>(
          response,
          (data) => LimitApproval.fromJson(
              data['debt_approval'] as Map<String, dynamic>));
    } catch (e) {
      return ApiResponse.error(message: 'Connection error: $e');
    }
  }

  Future<ApiResponse<List<BusinessBankAccount>>> addBusinessBankAccount(
      String bankName, String accountName, String accountNumber) async {
    try {
      final response = await http.post(
        Uri.parse('$baseUrlSync/business-settings/bank-accounts'),
        headers: await _getHeaders(),
        body: json.encode({
          'bank_name': bankName,
          'account_name': accountName,
          'account_number': accountNumber,
        }),
      );
      return _handleResponse<List<BusinessBankAccount>>(
        response,
        (data) => (data['bank_accounts'] as List<dynamic>)
            .map((a) =>
                BusinessBankAccount.fromJson(a as Map<String, dynamic>))
            .toList(),
      );
    } catch (e) {
      return ApiResponse.error(message: 'Connection error: $e');
    }
  }

  Future<ApiResponse<List<BusinessBankAccount>>> deactivateBusinessBankAccount(
      int id) async {
    try {
      final response = await http.post(
        Uri.parse('$baseUrlSync/business-settings/bank-accounts/$id/deactivate'),
        headers: await _getHeaders(),
      );
      return _handleResponse<List<BusinessBankAccount>>(
        response,
        (data) => (data['bank_accounts'] as List<dynamic>)
            .map((a) =>
                BusinessBankAccount.fromJson(a as Map<String, dynamic>))
            .toList(),
      );
    } catch (e) {
      return ApiResponse.error(message: 'Connection error: $e');
    }
  }

  /// Terminate a contract (customer defaulted, asset repossessed). Requires
  /// PermissionIds.contractsTerminate, a separate, admin-only-by-default
  /// grant from viewing or paying. Refused server-side if already
  /// terminated. Response carries the contract's fresh metrics (status
  /// becomes 'terminated').
  Future<ApiResponse<Map<String, dynamic>>> terminateContract(
    int contractId, {
    String? reason,
  }) async {
    try {
      final response = await http.post(
        Uri.parse('$baseUrlSync/contracts/$contractId/terminate'),
        headers: await _getHeaders(),
        body: json.encode({
          if (reason != null && reason.isNotEmpty) 'reason': reason,
        }),
      );

      return _handleResponse<Map<String, dynamic>>(response, (data) => data);
    } catch (e) {
      return ApiResponse.error(message: 'Connection error: $e');
    }
  }

  // ---- Tenant-wide Payments (separate from the per-contract statement) ----

  Future<ApiResponse<List<ContractPaymentEntry>>> getContractPayments({
    String? startDate,
    String? endDate,
  }) async {
    try {
      final params = {
        if (startDate != null) 'start_date': startDate,
        if (endDate != null) 'end_date': endDate,
      };
      final uri = Uri.parse('$baseUrlSync/contracts/payments')
          .replace(queryParameters: params);
      final response = await http.get(uri, headers: await _getHeaders());

      return _handleResponse<List<ContractPaymentEntry>>(
        response,
        (data) => ((data['payments'] as List<dynamic>?) ?? [])
            .map(
                (e) => ContractPaymentEntry.fromJson(e as Map<String, dynamic>))
            .toList(),
      );
    } catch (e) {
      return ApiResponse.error(message: 'Connection error: $e');
    }
  }

  Future<ApiResponse<Map<String, dynamic>>> editContractPayment(
    int paymentId, {
    required int contractId,
    required double amount,
    required String date,
    String? description,
  }) async {
    try {
      final response = await http.post(
        Uri.parse('$baseUrlSync/contracts/payments/$paymentId/update'),
        headers: await _getHeaders(),
        body: json.encode({
          'contract_id': contractId,
          'amount': amount,
          'date': date,
          if (description != null) 'description': description,
        }),
      );
      return _handleResponse<Map<String, dynamic>>(response, (data) => data);
    } catch (e) {
      return ApiResponse.error(message: 'Connection error: $e');
    }
  }

  Future<ApiResponse<Map<String, dynamic>>> deleteContractPayment(
      int paymentId) async {
    try {
      final response = await http.post(
        Uri.parse('$baseUrlSync/contracts/payments/$paymentId/delete'),
        headers: await _getHeaders(),
      );
      return _handleResponse<Map<String, dynamic>>(response, (data) => data);
    } catch (e) {
      return ApiResponse.error(message: 'Connection error: $e');
    }
  }

  // ---- Tenant-wide Services (maintenance costs, reduce profit) ----

  Future<ApiResponse<List<ContractServiceEntry>>> getContractServices() async {
    try {
      final response = await http.get(
        Uri.parse('$baseUrlSync/contracts/services'),
        headers: await _getHeaders(),
      );
      return _handleResponse<List<ContractServiceEntry>>(
        response,
        (data) => ((data['services'] as List<dynamic>?) ?? [])
            .map(
                (e) => ContractServiceEntry.fromJson(e as Map<String, dynamic>))
            .toList(),
      );
    } catch (e) {
      return ApiResponse.error(message: 'Connection error: $e');
    }
  }

  Future<ApiResponse<Map<String, dynamic>>> addContractService({
    required int contractId,
    required double amount,
    required String date,
    String? description,
  }) async {
    try {
      final response = await http.post(
        Uri.parse('$baseUrlSync/contracts/services/create'),
        headers: await _getHeaders(),
        body: json.encode({
          'contract_id': contractId,
          'amount': amount,
          'date': date,
          if (description != null) 'description': description,
        }),
      );
      return _handleResponse<Map<String, dynamic>>(response, (data) => data);
    } catch (e) {
      return ApiResponse.error(message: 'Connection error: $e');
    }
  }

  Future<ApiResponse<Map<String, dynamic>>> editContractService(
    int serviceId, {
    required int contractId,
    required double amount,
    required String date,
    String? description,
  }) async {
    try {
      final response = await http.post(
        Uri.parse('$baseUrlSync/contracts/services/$serviceId/update'),
        headers: await _getHeaders(),
        body: json.encode({
          'contract_id': contractId,
          'amount': amount,
          'date': date,
          if (description != null) 'description': description,
        }),
      );
      return _handleResponse<Map<String, dynamic>>(response, (data) => data);
    } catch (e) {
      return ApiResponse.error(message: 'Connection error: $e');
    }
  }

  Future<ApiResponse<Map<String, dynamic>>> deleteContractService(
      int serviceId) async {
    try {
      final response = await http.post(
        Uri.parse('$baseUrlSync/contracts/services/$serviceId/delete'),
        headers: await _getHeaders(),
      );
      return _handleResponse<Map<String, dynamic>>(response, (data) => data);
    } catch (e) {
      return ApiResponse.error(message: 'Connection error: $e');
    }
  }

  // ---- Customer-submitted payment requests awaiting approval ----

  Future<ApiResponse<List<ContractPaymentRequest>>>
      getContractPaymentRequests() async {
    try {
      final response = await http.get(
        Uri.parse('$baseUrlSync/contracts/payment-requests'),
        headers: await _getHeaders(),
      );
      return _handleResponse<List<ContractPaymentRequest>>(
        response,
        (data) => ((data['requests'] as List<dynamic>?) ?? [])
            .map((e) =>
                ContractPaymentRequest.fromJson(e as Map<String, dynamic>))
            .toList(),
      );
    } catch (e) {
      return ApiResponse.error(message: 'Connection error: $e');
    }
  }

  Future<ApiResponse<Map<String, dynamic>>> approveContractPaymentRequest(
      int requestId) async {
    try {
      final response = await http.post(
        Uri.parse('$baseUrlSync/contracts/payment-requests/$requestId/approve'),
        headers: await _getHeaders(),
      );
      return _handleResponse<Map<String, dynamic>>(response, (data) => data);
    } catch (e) {
      return ApiResponse.error(message: 'Connection error: $e');
    }
  }

  Future<ApiResponse<Map<String, dynamic>>> rejectContractPaymentRequest(
    int requestId, {
    String? reason,
  }) async {
    try {
      final response = await http.post(
        Uri.parse('$baseUrlSync/contracts/payment-requests/$requestId/reject'),
        headers: await _getHeaders(),
        body: json.encode({
          if (reason != null && reason.isNotEmpty) 'reason': reason,
        }),
      );
      return _handleResponse<Map<String, dynamic>>(response, (data) => data);
    } catch (e) {
      return ApiResponse.error(message: 'Connection error: $e');
    }
  }

  // ---- Inspections ----

  Future<ApiResponse<List<ContractInspectionDue>>>
      getContractInspections() async {
    try {
      final response = await http.get(
        Uri.parse('$baseUrlSync/contracts/inspections'),
        headers: await _getHeaders(),
      );
      return _handleResponse<List<ContractInspectionDue>>(
        response,
        (data) => ((data['inspections'] as List<dynamic>?) ?? [])
            .map((e) =>
                ContractInspectionDue.fromJson(e as Map<String, dynamic>))
            .toList(),
      );
    } catch (e) {
      return ApiResponse.error(message: 'Connection error: $e');
    }
  }

  Future<ApiResponse<List<ContractInspectionRecord>>>
      getContractInspectionHistory(int contractId) async {
    try {
      final response = await http.get(
        Uri.parse('$baseUrlSync/contracts/$contractId/inspections'),
        headers: await _getHeaders(),
      );
      return _handleResponse<List<ContractInspectionRecord>>(
        response,
        (data) => ((data['history'] as List<dynamic>?) ?? [])
            .map((e) =>
                ContractInspectionRecord.fromJson(e as Map<String, dynamic>))
            .toList(),
      );
    } catch (e) {
      return ApiResponse.error(message: 'Connection error: $e');
    }
  }

  Future<ApiResponse<Map<String, dynamic>>> markContractInspected(
    int contractId, {
    String? notes,
  }) async {
    try {
      final response = await http.post(
        Uri.parse('$baseUrlSync/contracts/$contractId/mark-inspected'),
        headers: await _getHeaders(),
        body: json.encode({
          if (notes != null && notes.isNotEmpty) 'notes': notes,
        }),
      );
      return _handleResponse<Map<String, dynamic>>(response, (data) => data);
    } catch (e) {
      return ApiResponse.error(message: 'Connection error: $e');
    }
  }

  // ---- Messages (sent log + live "upcoming" preview) ----

  Future<ApiResponse<ContractMessagesReport>> getContractMessages({
    String? startDate,
    String? endDate,
    int? contractId,
  }) async {
    try {
      final params = {
        if (startDate != null) 'start_date': startDate,
        if (endDate != null) 'end_date': endDate,
        if (contractId != null) 'contract_id': contractId.toString(),
      };
      final uri = Uri.parse('$baseUrlSync/contracts/messages')
          .replace(queryParameters: params);
      final response = await http.get(uri, headers: await _getHeaders());

      return _handleResponse<ContractMessagesReport>(
        response,
        (data) => ContractMessagesReport.fromJson(data),
      );
    } catch (e) {
      return ApiResponse.error(message: 'Connection error: $e');
    }
  }

  // ============ EXPENSES ENDPOINTS ============

  /// Get all expenses
  Future<ApiResponse<List<Expense>>> getExpenses({
    String? startDate,
    String? endDate,
    int? categoryId,
    String? paymentType,
    int? supervisorId,
    int? locationId,
    int limit = 50,
    int offset = 0,
  }) async {
    try {
      final queryParams = {
        'limit': limit.toString(),
        'offset': offset.toString(),
        if (startDate != null) 'start_date': startDate,
        if (endDate != null) 'end_date': endDate,
        if (categoryId != null) 'category_id': categoryId.toString(),
        if (paymentType != null) 'payment_type': paymentType,
        if (supervisorId != null) 'supervisor_id': supervisorId.toString(),
        if (locationId != null) 'location_id': locationId.toString(),
      };

      final uri = Uri.parse('$baseUrlSync/expenses').replace(
        queryParameters: queryParams,
      );

      final response = await http.get(uri, headers: await _getHeaders());

      if (response.statusCode >= 200 && response.statusCode < 300) {
        final jsonResponse = json.decode(response.body);
        final data = jsonResponse['data'];
        final expenses = (data['expenses'] as List)
            .map((item) => Expense.fromJson(item))
            .toList();

        return ApiResponse.success(
          data: expenses,
          message: jsonResponse['message'],
        );
      } else {
        final jsonResponse = json.decode(response.body);
        return ApiResponse.error(
          message: jsonResponse['message'] ?? 'Failed to fetch expenses',
          statusCode: response.statusCode,
        );
      }
    } catch (e) {
      return ApiResponse.error(message: 'Connection error: $e');
    }
  }

  /// Get single expense
  Future<ApiResponse<Expense>> getExpense(int id) async {
    try {
      final response = await http.get(
        Uri.parse('$baseUrlSync/expenses/$id'),
        headers: await _getHeaders(),
      );

      return _handleResponse<Expense>(
        response,
        (data) => Expense.fromJson(data),
      );
    } catch (e) {
      return ApiResponse.error(message: 'Connection error: $e');
    }
  }

  /// Create expense
  Future<ApiResponse<Expense>> createExpense(ExpenseFormData formData) async {
    try {
      final response = await http.post(
        Uri.parse('$baseUrlSync/expenses/create'),
        headers: await _getHeaders(),
        body: json.encode(formData.toJson()),
      );

      return _handleResponse<Expense>(
        response,
        (data) => Expense.fromJson(data),
      );
    } catch (e) {
      return ApiResponse.error(message: 'Connection error: $e');
    }
  }

  /// Update expense
  Future<ApiResponse<Expense>> updateExpense(
      int id, ExpenseFormData formData) async {
    try {
      final response = await http.post(
        Uri.parse('$baseUrlSync/expenses/update/$id'),
        headers: await _getHeaders(),
        body: json.encode(formData.toJson()),
      );

      return _handleResponse<Expense>(
        response,
        (data) => Expense.fromJson(data),
      );
    } catch (e) {
      return ApiResponse.error(message: 'Connection error: $e');
    }
  }

  /// Delete expense
  Future<ApiResponse<void>> deleteExpense(int id) async {
    try {
      final response = await http.post(
        Uri.parse('$baseUrlSync/expenses/delete/$id'),
        headers: await _getHeaders(),
      );

      return _handleResponse<void>(response, null);
    } catch (e) {
      return ApiResponse.error(message: 'Connection error: $e');
    }
  }

  /// Get expense categories
  Future<ApiResponse<List<ExpenseCategory>>> getExpenseCategories() async {
    try {
      final response = await http.get(
        Uri.parse('$baseUrlSync/expenses/categories'),
        headers: await _getHeaders(),
      );

      if (response.statusCode >= 200 && response.statusCode < 300) {
        final jsonResponse = json.decode(response.body);
        final data = jsonResponse['data'];
        final categories = (data['categories'] as List)
            .map((item) => ExpenseCategory.fromJson(item))
            .toList();

        return ApiResponse.success(
          data: categories,
          message: jsonResponse['message'],
        );
      } else {
        final jsonResponse = json.decode(response.body);
        return ApiResponse.error(
          message:
              jsonResponse['message'] ?? 'Failed to fetch expense categories',
          statusCode: response.statusCode,
        );
      }
    } catch (e) {
      return ApiResponse.error(message: 'Connection error: $e');
    }
  }

  // ============ CUSTOMERS ENDPOINTS ============

  /// Get all customers
  Future<ApiResponse<List<Customer>>> getCustomers({
    String? search,
    String? supervisorId,
    int? locationId,
    bool? isBodaBoda,
    int limit = 50,
    int offset = 0,
  }) async {
    try {
      final queryParams = {
        'limit': limit.toString(),
        'offset': offset.toString(),
        if (search != null) 'search': search,
        if (supervisorId != null) 'supervisor_id': supervisorId,
        if (locationId != null) 'location_id': locationId.toString(),
        if (isBodaBoda == true) 'is_boda_boda': '1',
      };

      final uri = Uri.parse('$baseUrlSync/customers').replace(
        queryParameters: queryParams,
      );

      final response = await http.get(uri, headers: await _getHeaders());

      if (response.statusCode >= 200 && response.statusCode < 300) {
        final jsonResponse = json.decode(response.body);
        final data = jsonResponse['data'];
        final customers = (data['customers'] as List)
            .map((item) => Customer.fromJson(item))
            .toList();

        return ApiResponse.success(
          data: customers,
          message: jsonResponse['message'],
        );
      } else {
        final jsonResponse = json.decode(response.body);
        return ApiResponse.error(
          message: jsonResponse['message'] ?? 'Failed to fetch customers',
          statusCode: response.statusCode,
        );
      }
    } catch (e) {
      return ApiResponse.error(message: 'Connection error: $e');
    }
  }

  /// Get single customer
  Future<ApiResponse<Customer>> getCustomer(int id) async {
    try {
      final response = await http.get(
        Uri.parse('$baseUrlSync/customers/$id'),
        headers: await _getHeaders(),
      );

      return _handleResponse<Customer>(
        response,
        (data) => Customer.fromJson(data),
      );
    } catch (e) {
      return ApiResponse.error(message: 'Connection error: $e');
    }
  }

  /// Create customer
  Future<ApiResponse<Customer>> createCustomer(
      CustomerFormData formData) async {
    try {
      final response = await http.post(
        Uri.parse('$baseUrlSync/customers/create'),
        headers: await _getHeaders(),
        body: json.encode(formData.toJson()),
      );

      return _handleResponse<Customer>(
        response,
        (data) => Customer.fromJson(data),
      );
    } catch (e) {
      return ApiResponse.error(message: 'Connection error: $e');
    }
  }

  /// Update customer
  Future<ApiResponse<Customer>> updateCustomer(
      int id, CustomerFormData formData) async {
    try {
      final response = await http.post(
        Uri.parse('$baseUrlSync/customers/update/$id'),
        headers: await _getHeaders(),
        body: json.encode(formData.toJson()),
      );

      return _handleResponse<Customer>(
        response,
        (data) => Customer.fromJson(data),
      );
    } catch (e) {
      return ApiResponse.error(message: 'Connection error: $e');
    }
  }

  /// Delete customer
  Future<ApiResponse<void>> deleteCustomer(int id) async {
    try {
      final response = await http.post(
        Uri.parse('$baseUrlSync/customers/delete/$id'),
        headers: await _getHeaders(),
      );

      return _handleResponse<void>(response, null);
    } catch (e) {
      return ApiResponse.error(message: 'Connection error: $e');
    }
  }

  // ============ ITEMS ENDPOINTS ============

  /// Get all items
  Future<ApiResponse<List<Item>>> getItems({
    String? search,
    String? category,
    int limit = 50,
    int offset = 0,
    int? locationId,
  }) async {
    try {
      final queryParams = {
        'limit': limit.toString(),
        'offset': offset.toString(),
        if (search != null) 'search': search,
        if (category != null) 'category': category,
        if (locationId != null) 'location_id': locationId.toString(),
      };

      final uri = Uri.parse('$baseUrlSync/items').replace(
        queryParameters: queryParams,
      );

      print('🔗 Items API URL: $uri');
      final response = await http.get(uri, headers: await _getHeaders());
      print('📥 Items API status: ${response.statusCode}');

      if (response.statusCode >= 200 && response.statusCode < 300) {
        final jsonResponse = json.decode(response.body);
        final data = jsonResponse['data'];
        final items =
            (data['items'] as List).map((item) => Item.fromJson(item)).toList();
        print('✅ Items parsed: ${items.length} items found');

        return ApiResponse.success(
          data: items,
          message: jsonResponse['message'],
        );
      } else {
        final jsonResponse = json.decode(response.body);
        return ApiResponse.error(
          message: jsonResponse['message'] ?? 'Failed to fetch items',
          statusCode: response.statusCode,
        );
      }
    } catch (e) {
      return ApiResponse.error(message: 'Connection error: $e');
    }
  }

  /// Get item categories from API (mopos only)
  Future<ApiResponse<List<Map<String, dynamic>>>> getItemCategories() async {
    try {
      final response = await http.get(
        Uri.parse('$baseUrlSync/items/categories'),
        headers: await _getHeaders(),
      );

      if (response.statusCode >= 200 && response.statusCode < 300) {
        final jsonResponse = json.decode(response.body);
        final categories = List<Map<String, dynamic>>.from(
          jsonResponse['data']['categories'] ?? [],
        );
        return ApiResponse.success(
            data: categories, message: jsonResponse['message']);
      } else {
        final jsonResponse = json.decode(response.body);
        return ApiResponse.error(
          message: jsonResponse['message'] ?? 'Failed to fetch categories',
          statusCode: response.statusCode,
        );
      }
    } catch (e) {
      return ApiResponse.error(message: 'Connection error: $e');
    }
  }

  /// Parent -> child item breakdown (bulk sack/carton -> retail packets)
  /// plus the same category list the web page's inline editor offers --
  /// mirrors the web Items -> Item Hierarchy page's data exactly.
  Future<ApiResponse<ItemHierarchyResult>> getItemHierarchy() async {
    try {
      final response = await http.get(
        Uri.parse('$baseUrlSync/items/hierarchy'),
        headers: await _getHeaders(),
      );

      if (response.statusCode >= 200 && response.statusCode < 300) {
        final jsonResponse = json.decode(response.body);
        final result = ItemHierarchyResult.fromJson(
            Map<String, dynamic>.from(jsonResponse['data']));
        return ApiResponse.success(
            data: result, message: jsonResponse['message']);
      } else {
        final jsonResponse = json.decode(response.body);
        return ApiResponse.error(
          message: jsonResponse['message'] ?? 'Failed to fetch item hierarchy',
          statusCode: response.statusCode,
        );
      }
    } catch (e) {
      return ApiResponse.error(message: 'Connection error: $e');
    }
  }

  /// Create item category
  Future<ApiResponse<Map<String, dynamic>>> createItemCategory(
      String name) async {
    try {
      final response = await http.post(
        Uri.parse('$baseUrlSync/items/categories/create'),
        headers: await _getHeaders(),
        body: json.encode({'name': name}),
      );
      final jsonResponse = json.decode(response.body);
      if (response.statusCode >= 200 && response.statusCode < 300) {
        return ApiResponse.success(
            data: Map<String, dynamic>.from(jsonResponse['data']),
            message: jsonResponse['message']);
      }
      return ApiResponse.error(
          message: jsonResponse['message'] ?? 'Failed to create category');
    } catch (e) {
      return ApiResponse.error(message: 'Connection error: $e');
    }
  }

  /// Update item category
  Future<ApiResponse<Map<String, dynamic>>> updateItemCategory(
      int id, String name) async {
    try {
      final response = await http.post(
        Uri.parse('$baseUrlSync/items/categories/update/$id'),
        headers: await _getHeaders(),
        body: json.encode({'name': name}),
      );
      final jsonResponse = json.decode(response.body);
      if (response.statusCode >= 200 && response.statusCode < 300) {
        return ApiResponse.success(
            data: Map<String, dynamic>.from(jsonResponse['data']),
            message: jsonResponse['message']);
      }
      return ApiResponse.error(
          message: jsonResponse['message'] ?? 'Failed to update category');
    } catch (e) {
      return ApiResponse.error(message: 'Connection error: $e');
    }
  }

  /// Delete item category
  Future<ApiResponse<void>> deleteItemCategory(int id) async {
    try {
      final response = await http.post(
        Uri.parse('$baseUrlSync/items/categories/delete/$id'),
        headers: await _getHeaders(),
      );
      final jsonResponse = json.decode(response.body);
      if (response.statusCode >= 200 && response.statusCode < 300) {
        return ApiResponse.success(message: jsonResponse['message']);
      }
      return ApiResponse.error(
          message: jsonResponse['message'] ?? 'Failed to delete category');
    } catch (e) {
      return ApiResponse.error(message: 'Connection error: $e');
    }
  }

  /// Get single item
  Future<ApiResponse<Item>> getItem(int id) async {
    try {
      final response = await http.get(
        Uri.parse('$baseUrlSync/items/$id'),
        headers: await _getHeaders(),
      );

      return _handleResponse<Item>(
        response,
        (data) => Item.fromJson(data),
      );
    } catch (e) {
      return ApiResponse.error(message: 'Connection error: $e');
    }
  }

  /// Create item
  Future<ApiResponse<Item>> createItem(ItemFormData formData) async {
    try {
      final response = await http.post(
        Uri.parse('$baseUrlSync/items/create'),
        headers: await _getHeaders(),
        body: json.encode(formData.toJson()),
      );

      return _handleResponse<Item>(
        response,
        (data) => Item.fromJson(data),
      );
    } catch (e) {
      return ApiResponse.error(message: 'Connection error: $e');
    }
  }

  /// Update item
  Future<ApiResponse<Item>> updateItem(int id, ItemFormData formData) async {
    try {
      final response = await http.post(
        Uri.parse('$baseUrlSync/items/update/$id'),
        headers: await _getHeaders(),
        body: json.encode(formData.toJson()),
      );

      return _handleResponse<Item>(
        response,
        (data) => Item.fromJson(data),
      );
    } catch (e) {
      return ApiResponse.error(message: 'Connection error: $e');
    }
  }

  /// Lightweight field-level edit -- category / reorder level / verified
  /// only, used by the Item Hierarchy screen's inline edit actions. Pass
  /// only the field(s) being changed; stages for approval the same way a
  /// full item edit does when the employee lacks that grant (handled
  /// generically by _handleResponse's pending check).
  Future<ApiResponse<Map<String, dynamic>>> updateItemFields(
    int itemId, {
    String? category,
    double? reorderLevel,
    bool? isVerified,
  }) async {
    try {
      final body = <String, dynamic>{};
      if (category != null) body['category'] = category;
      if (reorderLevel != null) body['reorder_level'] = reorderLevel;
      if (isVerified != null) body['is_verified'] = isVerified ? 1 : 0;

      final response = await http.post(
        Uri.parse('$baseUrlSync/items/update_fields/$itemId'),
        headers: await _getHeaders(),
        body: json.encode(body),
      );

      return _handleResponse<Map<String, dynamic>>(
        response,
        (data) => Map<String, dynamic>.from(data),
      );
    } catch (e) {
      return ApiResponse.error(message: 'Connection error: $e');
    }
  }

  /// Delete item
  Future<ApiResponse<void>> deleteItem(int id) async {
    try {
      final response = await http.post(
        Uri.parse('$baseUrlSync/items/delete/$id'),
        headers: await _getHeaders(),
      );

      return _handleResponse<void>(response, null);
    } catch (e) {
      return ApiResponse.error(message: 'Connection error: $e');
    }
  }

  /// Create item with images (multipart upload)
  Future<ApiResponse<Item>> createItemWithImages(
    ItemFormData formData, {
    String? mainImagePath,
    List<String>? galleryImagePaths,
    List<String>? portfolioImagePaths,
  }) async {
    try {
      final request = http.MultipartRequest(
        'POST',
        Uri.parse('$baseUrlSync/items/create'),
      );

      // Add headers
      request.headers.addAll(await _getMultipartHeaders());

      // Add form fields
      final formJson = formData.toJson();
      formJson.forEach((key, value) {
        if (value != null) {
          if (value is Map) {
            request.fields[key] = json.encode(value);
          } else {
            request.fields[key] = value.toString();
          }
        }
      });

      // Add main image if provided
      if (mainImagePath != null) {
        request.files.add(await http.MultipartFile.fromPath(
          'item_pic',
          mainImagePath,
        ));
      }

      // Add gallery images if provided
      if (galleryImagePaths != null) {
        for (var i = 0; i < galleryImagePaths.length; i++) {
          request.files.add(await http.MultipartFile.fromPath(
            'gallery_images[]',
            galleryImagePaths[i],
          ));
        }
      }

      // Add portfolio images if provided
      if (portfolioImagePaths != null) {
        for (var i = 0; i < portfolioImagePaths.length; i++) {
          request.files.add(await http.MultipartFile.fromPath(
            'history_images[]',
            portfolioImagePaths[i],
          ));
        }
      }

      final streamedResponse = await request.send();
      final response = await http.Response.fromStream(streamedResponse);

      return _handleResponse<Item>(
        response,
        (data) => Item.fromJson(data),
      );
    } catch (e) {
      return ApiResponse.error(message: 'Connection error: $e');
    }
  }

  /// Update item with images (multipart upload)
  Future<ApiResponse<Item>> updateItemWithImages(
    int id,
    ItemFormData formData, {
    String? mainImagePath,
    List<String>? galleryImagePaths,
    List<String>? portfolioImagePaths,
  }) async {
    try {
      final request = http.MultipartRequest(
        'POST',
        Uri.parse('$baseUrlSync/items/update/$id'),
      );

      // Add headers
      request.headers.addAll(await _getMultipartHeaders());

      // Add form fields
      final formJson = formData.toJson();
      formJson.forEach((key, value) {
        if (value != null) {
          if (value is Map) {
            request.fields[key] = json.encode(value);
          } else {
            request.fields[key] = value.toString();
          }
        }
      });

      // Add main image if provided
      if (mainImagePath != null) {
        request.files.add(await http.MultipartFile.fromPath(
          'item_pic',
          mainImagePath,
        ));
      }

      // Add gallery images if provided
      if (galleryImagePaths != null) {
        for (var i = 0; i < galleryImagePaths.length; i++) {
          request.files.add(await http.MultipartFile.fromPath(
            'gallery_images[]',
            galleryImagePaths[i],
          ));
        }
      }

      // Add portfolio images if provided
      if (portfolioImagePaths != null) {
        for (var i = 0; i < portfolioImagePaths.length; i++) {
          request.files.add(await http.MultipartFile.fromPath(
            'history_images[]',
            portfolioImagePaths[i],
          ));
        }
      }

      final streamedResponse = await request.send();
      final response = await http.Response.fromStream(streamedResponse);

      return _handleResponse<Item>(
        response,
        (data) => Item.fromJson(data),
      );
    } catch (e) {
      return ApiResponse.error(message: 'Connection error: $e');
    }
  }

  // ============================================================================
  // CREDIT MANAGEMENT
  // ============================================================================

  /// Get customer credit statement
  Future<ApiResponse<CreditStatement>> getCreditStatement(
    int customerId, {
    String? startDate,
    String? endDate,
  }) async {
    try {
      final queryParams = <String, String>{};
      if (startDate != null) queryParams['start_date'] = startDate;
      if (endDate != null) queryParams['end_date'] = endDate;

      final uri = Uri.parse('$baseUrlSync/credits/statement/$customerId')
          .replace(
              queryParameters: queryParams.isNotEmpty ? queryParams : null);

      final response = await http.get(
        uri,
        headers: await _getHeaders(),
      );

      return _handleResponse<CreditStatement>(
        response,
        (data) => CreditStatement.fromJson(data),
      );
    } catch (e) {
      return ApiResponse.error(message: 'Connection error: $e');
    }
  }

  /// Get customer balance
  Future<ApiResponse<CreditBalance>> getCreditBalance(int customerId) async {
    try {
      final response = await http.get(
        Uri.parse('$baseUrlSync/credits/balance/$customerId'),
        headers: await _getHeaders(),
      );

      return _handleResponse<CreditBalance>(
        response,
        (data) => CreditBalance.fromJson(data),
      );
    } catch (e) {
      return ApiResponse.error(message: 'Connection error: $e');
    }
  }

  /// Get all supervisors with credit balances (filtered by allowed stock locations)
  Future<ApiResponse<SupervisorCreditsResponse>> getSupervisorCredits({
    List<int>? locationIds,
  }) async {
    try {
      final queryParams = <String, String>{};
      if (locationIds != null && locationIds.isNotEmpty) {
        queryParams['location_ids'] = locationIds.join(',');
      }

      final uri = Uri.parse('$baseUrlSync/credits/supervisors').replace(
          queryParameters: queryParams.isNotEmpty ? queryParams : null);

      final response = await http.get(
        uri,
        headers: await _getHeaders(),
      );

      return _handleResponse<SupervisorCreditsResponse>(
        response,
        (data) => SupervisorCreditsResponse.fromJson(data),
      );
    } catch (e) {
      return ApiResponse.error(message: 'Connection error: $e');
    }
  }

  /// Get customers under a supervisor with credit balances
  Future<ApiResponse<SupervisorCustomersResponse>> getSupervisorCustomers(
    int supervisorId,
  ) async {
    try {
      final response = await http.get(
        Uri.parse('$baseUrlSync/credits/supervisor_customers/$supervisorId'),
        headers: await _getHeaders(),
      );

      return _handleResponse<SupervisorCustomersResponse>(
        response,
        (data) => SupervisorCustomersResponse.fromJson(data),
      );
    } catch (e) {
      return ApiResponse.error(message: 'Connection error: $e');
    }
  }

  /// Get daily debt collection report (filtered by allowed stock locations)
  Future<ApiResponse<DailyDebtReportResponse>> getDailyDebtReport({
    String? startDate,
    String? endDate,
    List<int>? locationIds,
  }) async {
    try {
      final queryParams = <String, String>{};
      if (startDate != null) queryParams['start_date'] = startDate;
      if (endDate != null) queryParams['end_date'] = endDate;
      if (locationIds != null && locationIds.isNotEmpty) {
        queryParams['location_ids'] = locationIds.join(',');
      }

      final uri = Uri.parse('$baseUrlSync/credits/daily_debt_report').replace(
          queryParameters: queryParams.isNotEmpty ? queryParams : null);

      final response = await http.get(
        uri,
        headers: await _getHeaders(),
      );

      return _handleResponse<DailyDebtReportResponse>(
        response,
        (data) => DailyDebtReportResponse.fromJson(data),
      );
    } catch (e) {
      return ApiResponse.error(message: 'Connection error: $e');
    }
  }

  /// Add payment for customer credit
  Future<ApiResponse<Map<String, dynamic>>> addCreditPayment(
      PaymentFormData formData) async {
    try {
      final response = await http.post(
        Uri.parse('$baseUrlSync/credits/add_payment'),
        headers: await _getHeaders(),
        body: json.encode(formData.toJson()),
      );

      return _handleResponse<Map<String, dynamic>>(
        response,
        (data) => data as Map<String, dynamic>,
      );
    } catch (e) {
      return ApiResponse.error(message: 'Connection error: $e');
    }
  }

  /// Update payment for customer credit
  Future<ApiResponse<Map<String, dynamic>>> updateCreditPayment(
      int paymentId, Map<String, dynamic> updateData) async {
    try {
      final response = await http.post(
        Uri.parse('$baseUrlSync/credits/update_payment/$paymentId'),
        headers: await _getHeaders(),
        body: json.encode(updateData),
      );

      return _handleResponse<Map<String, dynamic>>(
        response,
        (data) => data as Map<String, dynamic>,
      );
    } catch (e) {
      return ApiResponse.error(message: 'Connection error: $e');
    }
  }

  /// Delete payment for customer credit
  Future<ApiResponse<Map<String, dynamic>>> deleteCreditPayment(
      int paymentId) async {
    try {
      final response = await http.post(
        Uri.parse('$baseUrlSync/credits/delete_payment/$paymentId'),
        headers: await _getHeaders(),
      );

      return _handleResponse<Map<String, dynamic>>(
        response,
        (data) => data as Map<String, dynamic>,
      );
    } catch (e) {
      return ApiResponse.error(message: 'Connection error: $e');
    }
  }

  /// Get sale details with items for credit statement
  Future<ApiResponse<SaleDetails>> getCreditSaleDetails(int saleId) async {
    try {
      final response = await http.get(
        Uri.parse('$baseUrlSync/credits/sale/$saleId'),
        headers: await _getHeaders(),
      );

      return _handleResponse<SaleDetails>(
        response,
        (data) => SaleDetails.fromJson(data),
      );
    } catch (e) {
      return ApiResponse.error(message: 'Connection error: $e');
    }
  }

  // ==================== SUPPLIER CREDITS API ====================

  /// Get all suppliers with balances
  Future<ApiResponse<List<Supplier>>> getSuppliers() async {
    try {
      final response = await http.get(
        Uri.parse('$baseUrlSync/supplier_credits/suppliers'),
        headers: await _getHeaders(),
      );

      if (response.statusCode >= 200 && response.statusCode < 300) {
        final jsonResponse = json.decode(response.body);
        final data = jsonResponse['data'] as List;
        final suppliers = data.map((item) => Supplier.fromJson(item)).toList();

        return ApiResponse.success(
          data: suppliers,
          message:
              jsonResponse['message'] ?? 'Suppliers retrieved successfully',
        );
      } else {
        final jsonResponse = json.decode(response.body);
        return ApiResponse.error(
          message: jsonResponse['message'] ?? 'Failed to load suppliers',
          statusCode: response.statusCode,
        );
      }
    } catch (e) {
      return ApiResponse.error(message: 'Connection error: $e');
    }
  }

  /// Get suppliers filtered by stock location (Leruma-specific feature)
  /// Returns suppliers that belong to the supervisor of the given stock location
  Future<ApiResponse<List<Supplier>>> getSuppliersByLocation(
      int locationId) async {
    try {
      final response = await http.get(
        Uri.parse('$baseUrlSync/suppliers/by_location/$locationId'),
        headers: await _getHeaders(),
      );

      if (response.statusCode >= 200 && response.statusCode < 300) {
        final jsonResponse = json.decode(response.body);
        final data = jsonResponse['data']['suppliers'] as List;
        final suppliers = data.map((item) => Supplier.fromJson(item)).toList();

        return ApiResponse.success(
          data: suppliers,
          message:
              jsonResponse['message'] ?? 'Suppliers retrieved successfully',
        );
      } else {
        final jsonResponse = json.decode(response.body);
        return ApiResponse.error(
          message: jsonResponse['message'] ?? 'Failed to load suppliers',
          statusCode: response.statusCode,
        );
      }
    } catch (e) {
      return ApiResponse.error(message: 'Connection error: $e');
    }
  }

  /// Get supplier credit statement
  Future<ApiResponse<SupplierStatement>> getSupplierStatement(
    int supplierId, {
    String? startDate,
    String? endDate,
  }) async {
    try {
      // Build query parameters
      final Map<String, String> queryParams = {};
      if (startDate != null) queryParams['start_date'] = startDate;
      if (endDate != null) queryParams['end_date'] = endDate;

      final uri =
          Uri.parse('$baseUrlSync/supplier_credits/statement/$supplierId')
              .replace(queryParameters: queryParams);

      final response = await http.get(
        uri,
        headers: await _getHeaders(),
      );

      return _handleResponse<SupplierStatement>(
        response,
        (data) => SupplierStatement.fromJson(data),
      );
    } catch (e) {
      return ApiResponse.error(message: 'Connection error: $e');
    }
  }

  /// Add supplier payment
  Future<ApiResponse<Map<String, dynamic>>> addSupplierPayment(
    SupplierPaymentFormData formData,
  ) async {
    try {
      final response = await http.post(
        Uri.parse('$baseUrlSync/supplier_credits/add_payment'),
        headers: await _getHeaders(),
        body: jsonEncode(formData.toJson()),
      );

      return _handleResponse<Map<String, dynamic>>(
        response,
        (data) => data as Map<String, dynamic>,
      );
    } catch (e) {
      return ApiResponse.error(message: 'Connection error: $e');
    }
  }

  /// Get supplier balance
  Future<ApiResponse<Map<String, dynamic>>> getSupplierBalance(
    int supplierId,
  ) async {
    try {
      final response = await http.get(
        Uri.parse('$baseUrlSync/supplier_credits/balance/$supplierId'),
        headers: await _getHeaders(),
      );

      return _handleResponse<Map<String, dynamic>>(
        response,
        (data) => data as Map<String, dynamic>,
      );
    } catch (e) {
      return ApiResponse.error(message: 'Connection error: $e');
    }
  }

  /// Update supplier payment
  Future<ApiResponse<Map<String, dynamic>>> updateSupplierPayment(
    int paymentId,
    Map<String, dynamic> paymentData,
  ) async {
    try {
      final response = await http.post(
        Uri.parse('$baseUrlSync/supplier_credits/update_payment/$paymentId'),
        headers: await _getHeaders(),
        body: json.encode(paymentData),
      );

      return _handleResponse<Map<String, dynamic>>(
        response,
        (data) => data as Map<String, dynamic>,
      );
    } catch (e) {
      return ApiResponse.error(message: 'Connection error: $e');
    }
  }

  /// Delete supplier payment
  Future<ApiResponse<Map<String, dynamic>>> deleteSupplierPayment(
      int paymentId) async {
    try {
      final response = await http.post(
        Uri.parse('$baseUrlSync/supplier_credits/delete_payment/$paymentId'),
        headers: await _getHeaders(),
      );

      return _handleResponse<Map<String, dynamic>>(
        response,
        (data) => data as Map<String, dynamic>,
      );
    } catch (e) {
      return ApiResponse.error(message: 'Connection error: $e');
    }
  }

  /// Get single supplier
  Future<ApiResponse<Supplier>> getSupplier(int supplierId) async {
    try {
      final response = await http.get(
        Uri.parse('$baseUrlSync/suppliers/show/$supplierId'),
        headers: await _getHeaders(),
      );

      return _handleResponse<Supplier>(
        response,
        (data) => Supplier.fromJson(data as Map<String, dynamic>),
      );
    } catch (e) {
      return ApiResponse.error(message: 'Connection error: $e');
    }
  }

  /// Create supplier
  Future<ApiResponse<Supplier>> createSupplier(
      Map<String, dynamic> supplierData) async {
    try {
      final response = await http.post(
        Uri.parse('$baseUrlSync/suppliers/create'),
        headers: await _getHeaders(),
        body: json.encode(supplierData),
      );

      return _handleResponse<Supplier>(
        response,
        (data) => Supplier.fromJson(data as Map<String, dynamic>),
      );
    } catch (e) {
      return ApiResponse.error(message: 'Connection error: $e');
    }
  }

  /// Update supplier
  Future<ApiResponse<Supplier>> updateSupplier(
      int supplierId, Map<String, dynamic> supplierData) async {
    try {
      final response = await http.post(
        Uri.parse('$baseUrlSync/suppliers/update/$supplierId'),
        headers: await _getHeaders(),
        body: json.encode(supplierData),
      );

      return _handleResponse<Supplier>(
        response,
        (data) => Supplier.fromJson(data as Map<String, dynamic>),
      );
    } catch (e) {
      return ApiResponse.error(message: 'Connection error: $e');
    }
  }

  /// Delete supplier
  Future<ApiResponse<void>> deleteSupplier(int supplierId) async {
    try {
      final response = await http.post(
        Uri.parse('$baseUrlSync/suppliers/delete/$supplierId'),
        headers: await _getHeaders(),
      );

      return _handleResponse<void>(response, (_) => null);
    } catch (e) {
      return ApiResponse.error(message: 'Connection error: $e');
    }
  }

  /// Get supervisors for supplier dropdown
  Future<ApiResponse<List<Map<String, dynamic>>>>
      getSupplierSupervisors() async {
    try {
      final response = await http.get(
        Uri.parse('$baseUrlSync/suppliers/supervisors'),
        headers: await _getHeaders(),
      );

      return _handleResponse<List<Map<String, dynamic>>>(
        response,
        (data) {
          final supervisors = data['supervisors'] as List;
          return supervisors.map((s) => s as Map<String, dynamic>).toList();
        },
      );
    } catch (e) {
      return ApiResponse.error(message: 'Connection error: $e');
    }
  }

  // ==================== SUPPLIERS CREDITORS API ====================

  /// Get all suppliers with credit balances
  Future<ApiResponse<SupplierCreditsResponse>> getSupplierCreditors({
    List<int>? locationIds,
  }) async {
    try {
      final queryParams = <String, String>{};
      if (locationIds != null && locationIds.isNotEmpty) {
        queryParams['location_ids'] = locationIds.join(',');
      }

      final uri = Uri.parse('$baseUrlSync/suppliers_creditors').replace(
          queryParameters: queryParams.isNotEmpty ? queryParams : null);
      final response = await http.get(uri, headers: await _getHeaders());

      return _handleResponse<SupplierCreditsResponse>(
        response,
        (data) => SupplierCreditsResponse.fromJson(data),
      );
    } catch (e) {
      return ApiResponse.error(message: 'Connection error: $e');
    }
  }

  /// Get individual supplier account with transactions
  Future<ApiResponse<SupplierAccountResponse>> getSupplierCreditorAccount(
    int supplierId, {
    String? startDate,
    String? endDate,
  }) async {
    try {
      final queryParams = <String, String>{};
      if (startDate != null) queryParams['start_date'] = startDate;
      if (endDate != null) queryParams['end_date'] = endDate;

      final uri =
          Uri.parse('$baseUrlSync/suppliers_creditors/account/$supplierId')
              .replace(
                  queryParameters: queryParams.isNotEmpty ? queryParams : null);
      final response = await http.get(uri, headers: await _getHeaders());

      return _handleResponse<SupplierAccountResponse>(
        response,
        (data) => SupplierAccountResponse.fromJson(data),
      );
    } catch (e) {
      return ApiResponse.error(message: 'Connection error: $e');
    }
  }

  /// Add payment to supplier (debt payment)
  Future<ApiResponse<Map<String, dynamic>>> addSupplierCreditorPayment(
    SupplierPaymentFormData formData,
  ) async {
    try {
      final response = await http.post(
        Uri.parse('$baseUrlSync/suppliers_creditors/add_payment'),
        headers: await _getHeaders(),
        body: json.encode(formData.toJson()),
      );

      return _handleResponse<Map<String, dynamic>>(
        response,
        (data) => data as Map<String, dynamic>,
      );
    } catch (e) {
      return ApiResponse.error(message: 'Connection error: $e');
    }
  }

  /// Get daily credit report for suppliers (credit purchases)
  Future<ApiResponse<SupplierDailyCreditResponse>>
      getSupplierDailyCreditReport({
    String? startDate,
    String? endDate,
    List<int>? locationIds,
  }) async {
    try {
      final queryParams = <String, String>{};
      if (startDate != null) queryParams['start_date'] = startDate;
      if (endDate != null) queryParams['end_date'] = endDate;
      if (locationIds != null && locationIds.isNotEmpty) {
        queryParams['location_ids'] = locationIds.join(',');
      }

      final uri =
          Uri.parse('$baseUrlSync/suppliers_creditors/daily_credit_report')
              .replace(
                  queryParameters: queryParams.isNotEmpty ? queryParams : null);
      final response = await http.get(uri, headers: await _getHeaders());

      return _handleResponse<SupplierDailyCreditResponse>(
        response,
        (data) => SupplierDailyCreditResponse.fromJson(data),
      );
    } catch (e) {
      return ApiResponse.error(message: 'Connection error: $e');
    }
  }

  /// Get daily debt report for suppliers (payments to suppliers)
  Future<ApiResponse<SupplierDailyDebtResponse>> getSupplierDailyDebtReport({
    String? startDate,
    String? endDate,
    List<int>? locationIds,
  }) async {
    try {
      final queryParams = <String, String>{};
      if (startDate != null) queryParams['start_date'] = startDate;
      if (endDate != null) queryParams['end_date'] = endDate;
      if (locationIds != null && locationIds.isNotEmpty) {
        queryParams['location_ids'] = locationIds.join(',');
      }

      final uri =
          Uri.parse('$baseUrlSync/suppliers_creditors/daily_debt_report')
              .replace(
                  queryParameters: queryParams.isNotEmpty ? queryParams : null);
      final response = await http.get(uri, headers: await _getHeaders());

      return _handleResponse<SupplierDailyDebtResponse>(
        response,
        (data) => SupplierDailyDebtResponse.fromJson(data),
      );
    } catch (e) {
      return ApiResponse.error(message: 'Connection error: $e');
    }
  }

  // ==================== RECEIVINGS API ====================

  /// Get receivings list with pagination and search
  Future<ApiResponse<Map<String, dynamic>>> getReceivings({
    int limit = 50,
    int offset = 0,
    String? search,
    String? startDate,
    String? endDate,
    int? locationId,
  }) async {
    try {
      final queryParams = <String, String>{
        'limit': limit.toString(),
        'offset': offset.toString(),
      };

      if (search != null && search.isNotEmpty) {
        queryParams['search'] = search;
      }

      if (startDate != null && startDate.isNotEmpty) {
        queryParams['start_date'] = startDate;
      }

      if (endDate != null && endDate.isNotEmpty) {
        queryParams['end_date'] = endDate;
      }

      if (locationId != null) {
        queryParams['location_id'] = locationId.toString();
      }

      final uri = Uri.parse('$baseUrlSync/receivings')
          .replace(queryParameters: queryParams);
      final response = await http.get(uri, headers: await _getHeaders());

      return _handleResponse<Map<String, dynamic>>(
        response,
        (data) => data as Map<String, dynamic>,
      );
    } catch (e) {
      return ApiResponse.error(message: 'Connection error: $e');
    }
  }

  /// Get receiving details
  Future<ApiResponse<ReceivingDetails>> getReceivingDetails(
      int receivingId) async {
    try {
      final response = await http.get(
        Uri.parse('$baseUrlSync/receivings/$receivingId'),
        headers: await _getHeaders(),
      );

      return _handleResponse<ReceivingDetails>(
        response,
        (data) => ReceivingDetails.fromJson(data),
      );
    } catch (e) {
      return ApiResponse.error(message: 'Connection error: $e');
    }
  }

  // ---------------------------------------------------------------------
  // Stock Planner (reorder levels) -- see STOCK_PLANNER_API.md
  // ---------------------------------------------------------------------

  Future<ApiResponse<ReorderDashboard>> getReorderDashboard() async {
    try {
      final response = await http.get(
        Uri.parse('$baseUrlSync/reorder_levels/dashboard'),
        headers: await _getHeaders(),
      );
      return _handleResponse<ReorderDashboard>(
        response,
        (data) => ReorderDashboard.fromJson(data as Map<String, dynamic>),
      );
    } catch (e) {
      return ApiResponse.error(message: 'Connection error: $e');
    }
  }

  Future<ApiResponse<ReorderListResponse>> getReorderList({
    String? filter,
    String? search,
    String sort = 'days',
    int limit = 100,
    int offset = 0,
  }) async {
    try {
      final queryParams = <String, String>{
        'sort': sort,
        'limit': limit.toString(),
        'offset': offset.toString(),
      };
      if (filter != null && filter.isNotEmpty) queryParams['filter'] = filter;
      if (search != null && search.isNotEmpty) queryParams['search'] = search;

      final uri = Uri.parse('$baseUrlSync/reorder_levels')
          .replace(queryParameters: queryParams);
      final response = await http.get(uri, headers: await _getHeaders());

      return _handleResponse<ReorderListResponse>(
        response,
        (data) => ReorderListResponse.fromJson(data as Map<String, dynamic>),
      );
    } catch (e) {
      return ApiResponse.error(message: 'Connection error: $e');
    }
  }

  Future<ApiResponse<BuyingListResponse>> getReorderBuyingList() async {
    try {
      final response = await http.get(
        Uri.parse('$baseUrlSync/reorder_levels/buying_list'),
        headers: await _getHeaders(),
      );
      return _handleResponse<BuyingListResponse>(
        response,
        (data) => BuyingListResponse.fromJson(data as Map<String, dynamic>),
      );
    } catch (e) {
      return ApiResponse.error(message: 'Connection error: $e');
    }
  }

  Future<ApiResponse<ReorderSettings>> getReorderSettings() async {
    try {
      final response = await http.get(
        Uri.parse('$baseUrlSync/reorder_levels/settings'),
        headers: await _getHeaders(),
      );
      return _handleResponse<ReorderSettings>(
        response,
        (data) => ReorderSettings.fromJson(data as Map<String, dynamic>),
      );
    } catch (e) {
      return ApiResponse.error(message: 'Connection error: $e');
    }
  }

  Future<ApiResponse<ReorderSettings>> postReorderSettings(
      ReorderSettings settings) async {
    try {
      final response = await http.post(
        Uri.parse('$baseUrlSync/reorder_levels/settings'),
        headers: await _getHeaders(),
        body: json.encode(settings.toJson()),
      );
      return _handleResponse<ReorderSettings>(
        response,
        (data) => ReorderSettings.fromJson(data as Map<String, dynamic>),
      );
    } catch (e) {
      return ApiResponse.error(message: 'Connection error: $e');
    }
  }

  Future<ApiResponse<Map<String, dynamic>>> postReorderApply({
    List<int>? ids,
    bool all = false,
  }) async {
    try {
      final response = await http.post(
        Uri.parse('$baseUrlSync/reorder_levels/apply'),
        headers: await _getHeaders(),
        body: json.encode(all ? {'all': true} : {'ids': ids ?? []}),
      );
      return _handleResponse<Map<String, dynamic>>(
        response,
        (data) => data as Map<String, dynamic>,
      );
    } catch (e) {
      return ApiResponse.error(message: 'Connection error: $e');
    }
  }

  Future<ApiResponse<List<ReorderHistoryEntry>>> getReorderHistory({
    int limit = 100,
  }) async {
    try {
      final uri = Uri.parse('$baseUrlSync/reorder_levels/history')
          .replace(queryParameters: {'limit': limit.toString()});
      final response = await http.get(uri, headers: await _getHeaders());

      return _handleResponse<List<ReorderHistoryEntry>>(
        response,
        (data) {
          final historyData = data as Map<String, dynamic>;
          final history = historyData['history'] as List;
          return history
              .map((json) =>
                  ReorderHistoryEntry.fromJson(json as Map<String, dynamic>))
              .toList();
        },
      );
    } catch (e) {
      return ApiResponse.error(message: 'Connection error: $e');
    }
  }

  /// Create new receiving
  Future<ApiResponse<Map<String, dynamic>>> createReceiving(
      Receiving receiving) async {
    try {
      final response = await http.post(
        Uri.parse('$baseUrlSync/receivings/create'),
        headers: await _getHeaders(),
        body: json.encode(receiving.toJson()),
      );

      return _handleResponse<Map<String, dynamic>>(
        response,
        (data) => data as Map<String, dynamic>,
      );
    } catch (e) {
      return ApiResponse.error(message: 'Connection error: $e');
    }
  }

  /// Delete receiving
  Future<ApiResponse<Map<String, dynamic>>> deleteReceiving(
      int receivingId) async {
    try {
      final response = await http.delete(
        Uri.parse('$baseUrlSync/receivings/$receivingId'),
        headers: await _getHeaders(),
      );

      return _handleResponse<Map<String, dynamic>>(
        response,
        (data) => data as Map<String, dynamic>,
      );
    } catch (e) {
      return ApiResponse.error(message: 'Connection error: $e');
    }
  }

  /// Get receiving summary comparing mainstore sales vs Leruma receivings
  /// Leruma-specific feature
  Future<ApiResponse<Map<String, dynamic>>> getReceivingSummary({
    required int locationId,
    required String startDate,
    required String endDate,
  }) async {
    try {
      final queryParams = <String, String>{
        'location_id': locationId.toString(),
        'start_date': startDate,
        'end_date': endDate,
      };

      final uri = Uri.parse('$baseUrlSync/receivings/summary')
          .replace(queryParameters: queryParams);
      final response = await http.get(uri, headers: await _getHeaders());

      return _handleResponse<Map<String, dynamic>>(
        response,
        (data) => data as Map<String, dynamic>,
      );
    } catch (e) {
      return ApiResponse.error(message: 'Connection error: $e');
    }
  }

  /// Get receiving summary2 - Leruma receivings as primary, compare with mainstore
  /// Leruma-specific feature
  Future<ApiResponse<Map<String, dynamic>>> getReceivingSummary2({
    required int locationId,
    required String startDate,
    required String endDate,
  }) async {
    try {
      final queryParams = <String, String>{
        'location_id': locationId.toString(),
        'start_date': startDate,
        'end_date': endDate,
      };

      final uri = Uri.parse('$baseUrlSync/receivings/summary2')
          .replace(queryParameters: queryParams);
      final response = await http.get(uri, headers: await _getHeaders());

      return _handleResponse<Map<String, dynamic>>(
        response,
        (data) => data as Map<String, dynamic>,
      );
    } catch (e) {
      return ApiResponse.error(message: 'Connection error: $e');
    }
  }

  /// Get main store data for today - shows items sold from mainstore
  /// Leruma-specific feature
  Future<ApiResponse<MainStoreData>> getMainStore({
    int? locationId,
    String? date,
  }) async {
    try {
      final queryParams = <String, String>{};

      if (locationId != null) {
        queryParams['location_id'] = locationId.toString();
      }

      if (date != null && date.isNotEmpty) {
        queryParams['date'] = date;
      }

      final uri = Uri.parse('$baseUrlSync/receivings/main_store').replace(
          queryParameters: queryParams.isNotEmpty ? queryParams : null);
      final response = await http.get(uri, headers: await _getHeaders());

      return _handleResponse<MainStoreData>(
        response,
        (data) => MainStoreData.fromJson(data),
      );
    } catch (e) {
      return ApiResponse.error(message: 'Connection error: $e');
    }
  }

  // ==================== SALES API ====================

  /// Get sales list with filters
  Future<ApiResponse<Map<String, dynamic>>> getSales({
    String? startDate,
    String? endDate,
    int limit = 50,
    int offset = 0,
    int? customerId,
    int? saleType,
    int? locationId,
  }) async {
    try {
      final queryParams = <String, String>{
        'limit': limit.toString(),
        'offset': offset.toString(),
      };

      if (startDate != null) queryParams['start_date'] = startDate;
      if (endDate != null) queryParams['end_date'] = endDate;
      if (customerId != null)
        queryParams['customer_id'] = customerId.toString();
      if (saleType != null) queryParams['sale_type'] = saleType.toString();
      if (locationId != null)
        queryParams['location_id'] = locationId.toString();

      final uri =
          Uri.parse('$baseUrlSync/sales').replace(queryParameters: queryParams);
      final response = await http.get(uri, headers: await _getHeaders());

      return _handleResponse<Map<String, dynamic>>(
        response,
        (data) => data as Map<String, dynamic>,
      );
    } catch (e) {
      return ApiResponse.error(message: 'Connection error: $e');
    }
  }

  /// Get single sale details
  Future<ApiResponse<Sale>> getSaleDetails(int saleId) async {
    try {
      final response = await http.get(
        Uri.parse('$baseUrlSync/sales/$saleId'),
        headers: await _getHeaders(),
      );

      return _handleResponse<Sale>(
        response,
        (data) => Sale.fromJson(data),
      );
    } catch (e) {
      return ApiResponse.error(message: 'Connection error: $e');
    }
  }

  /// Get sale items
  Future<ApiResponse<List<SaleItem>>> getSaleItems(int saleId) async {
    try {
      final response = await http.get(
        Uri.parse('$baseUrlSync/sales/$saleId/items'),
        headers: await _getHeaders(),
      );

      return _handleResponse<List<SaleItem>>(
        response,
        (data) =>
            (data as List).map((item) => SaleItem.fromJson(item)).toList(),
      );
    } catch (e) {
      return ApiResponse.error(message: 'Connection error: $e');
    }
  }

  /// Create new sale
  Future<ApiResponse<Sale>> createSale(Sale sale) async {
    try {
      final response = await http.post(
        Uri.parse('$baseUrlSync/sales/create'),
        headers: await _getHeaders(),
        body: jsonEncode(sale.toCreateJson()),
      );

      return _handleResponse<Sale>(
        response,
        (data) => Sale.fromJson(data),
      );
    } catch (e) {
      return ApiResponse.error(message: 'Connection error: $e');
    }
  }

  /// Suspend current sale
  Future<ApiResponse<Map<String, dynamic>>> suspendSale({
    required List<SaleItem> items,
    int? customerId,
    String? comment,
    int saleType = 0,
  }) async {
    try {
      final requestBody = {
        'items': items.map((i) => i.toCreateJson()).toList(),
        if (customerId != null) 'customer_id': customerId,
        if (comment != null) 'comment': comment,
        'sale_type': saleType,
      };

      final response = await http.post(
        Uri.parse('$baseUrlSync/sales/suspend'),
        headers: await _getHeaders(),
        body: jsonEncode(requestBody),
      );

      return _handleResponse<Map<String, dynamic>>(
        response,
        (data) => data as Map<String, dynamic>,
      );
    } catch (e) {
      return ApiResponse.error(message: 'Connection error: $e');
    }
  }

  /// Get suspended sales
  Future<ApiResponse<List<SuspendedSale>>> getSuspendedSales({
    int? locationId,
    String? startDate,
    String? endDate,
  }) async {
    try {
      final queryParams = <String, String>{};
      if (locationId != null) {
        queryParams['location_id'] = locationId.toString();
      }
      if (startDate != null) {
        queryParams['start_date'] = startDate;
      }
      if (endDate != null) {
        queryParams['end_date'] = endDate;
      }

      final uri = Uri.parse('$baseUrlSync/sales/suspended').replace(
        queryParameters: queryParams.isNotEmpty ? queryParams : null,
      );

      final response = await http.get(
        uri,
        headers: await _getHeaders(),
      );

      if (response.statusCode >= 200 && response.statusCode < 300) {
        final jsonResponse = json.decode(response.body);
        final data = jsonResponse['data'];

        // Check if data is a List or wrapped in another structure
        List<dynamic> salesList;
        if (data is List) {
          salesList = data;
        } else if (data is Map && data['sales'] != null) {
          salesList = data['sales'] as List;
        } else {
          salesList = [];
        }

        final suspendedSales = salesList
            .map((s) => SuspendedSale.fromJson(s as Map<String, dynamic>))
            .toList();

        return ApiResponse.success(
          data: suspendedSales,
          message: jsonResponse['message'] ?? 'Success',
        );
      } else {
        final jsonResponse = json.decode(response.body);
        return ApiResponse.error(
          message: jsonResponse['message'] ?? 'Failed to fetch suspended sales',
        );
      }
    } catch (e) {
      return ApiResponse.error(message: 'Connection error: $e');
    }
  }

  /// Get suspended sales with items for sheet display
  Future<ApiResponse<List<SuspendedSheetSale>>> getSuspendedSheet({
    required int locationId,
  }) async {
    try {
      final uri = Uri.parse('$baseUrlSync/sales/suspended_sheet').replace(
        queryParameters: {'location_id': locationId.toString()},
      );

      final response = await http.get(
        uri,
        headers: await _getHeaders(),
      );

      if (response.statusCode >= 200 && response.statusCode < 300) {
        final jsonResponse = json.decode(response.body);
        final data = jsonResponse['data'];

        List<dynamic> salesList;
        if (data is List) {
          salesList = data;
        } else {
          salesList = [];
        }

        final suspendedSheetSales = salesList
            .map((s) => SuspendedSheetSale.fromJson(s as Map<String, dynamic>))
            .toList();

        return ApiResponse.success(
          data: suspendedSheetSales,
          message: jsonResponse['message'] ?? 'Success',
        );
      } else {
        final jsonResponse = json.decode(response.body);
        return ApiResponse.error(
          message: jsonResponse['message'] ?? 'Failed to fetch suspended sheet',
        );
      }
    } catch (e) {
      return ApiResponse.error(message: 'Connection error: $e');
    }
  }

  /// Get suspended sales for delivery sheet (sheet2 format - no prices, includes free items)
  Future<ApiResponse<List<SuspendedSheet2Sale>>> getSuspendedSheet2({
    required int locationId,
  }) async {
    try {
      final uri = Uri.parse('$baseUrlSync/sales/suspended_sheet2').replace(
        queryParameters: {'location_id': locationId.toString()},
      );

      final response = await http.get(
        uri,
        headers: await _getHeaders(),
      );

      if (response.statusCode >= 200 && response.statusCode < 300) {
        final jsonResponse = json.decode(response.body);
        final data = jsonResponse['data'];

        List<dynamic> salesList;
        if (data is List) {
          salesList = data;
        } else {
          salesList = [];
        }

        final suspendedSheet2Sales = salesList
            .map((s) => SuspendedSheet2Sale.fromJson(s as Map<String, dynamic>))
            .toList();

        return ApiResponse.success(
          data: suspendedSheet2Sales,
          message: jsonResponse['message'] ?? 'Success',
        );
      } else {
        final jsonResponse = json.decode(response.body);
        return ApiResponse.error(
          message: jsonResponse['message'] ?? 'Failed to fetch delivery sheet',
        );
      }
    } catch (e) {
      return ApiResponse.error(message: 'Connection error: $e');
    }
  }

  /// Get suspended sales for full receipt sheet (sheet3 format - with prices + free items)
  Future<ApiResponse<List<SuspendedSheet3Sale>>> getSuspendedSheet3({
    required int locationId,
  }) async {
    try {
      final uri = Uri.parse('$baseUrlSync/sales/suspended_sheet3').replace(
        queryParameters: {'location_id': locationId.toString()},
      );

      final response = await http.get(
        uri,
        headers: await _getHeaders(),
      );

      if (response.statusCode >= 200 && response.statusCode < 300) {
        final jsonResponse = json.decode(response.body);
        final data = jsonResponse['data'];

        List<dynamic> salesList;
        if (data is List) {
          salesList = data;
        } else {
          salesList = [];
        }

        final suspendedSheet3Sales = salesList
            .map((s) => SuspendedSheet3Sale.fromJson(s as Map<String, dynamic>))
            .toList();

        return ApiResponse.success(
          data: suspendedSheet3Sales,
          message: jsonResponse['message'] ?? 'Success',
        );
      } else {
        final jsonResponse = json.decode(response.body);
        return ApiResponse.error(
          message: jsonResponse['message'] ?? 'Failed to fetch receipt sheet',
        );
      }
    } catch (e) {
      return ApiResponse.error(message: 'Connection error: $e');
    }
  }

  /// Get customer care data (CRM view)
  Future<ApiResponse<CustomerCareResponse>> getCustomerCare({
    required int locationId,
  }) async {
    try {
      final uri = Uri.parse('$baseUrlSync/customers/care').replace(
        queryParameters: {'location_id': locationId.toString()},
      );

      final response = await http.get(
        uri,
        headers: await _getHeaders(),
      );

      if (response.statusCode >= 200 && response.statusCode < 300) {
        final jsonResponse = json.decode(response.body);
        final data = jsonResponse['data'];

        if (data != null && data is Map<String, dynamic>) {
          final customerCareResponse = CustomerCareResponse.fromJson(data);
          return ApiResponse.success(
            data: customerCareResponse,
            message: jsonResponse['message'] ?? 'Success',
          );
        } else {
          return ApiResponse.success(
            data: CustomerCareResponse(
              customers: [],
              totals: CustomerCareTotals(
                  creditLimit: 0, balance: 0, customerCount: 0),
            ),
            message: jsonResponse['message'] ?? 'Success',
          );
        }
      } else {
        final jsonResponse = json.decode(response.body);
        return ApiResponse.error(
          message:
              jsonResponse['message'] ?? 'Failed to fetch customer care data',
        );
      }
    } catch (e) {
      return ApiResponse.error(message: 'Connection error: $e');
    }
  }

  /// Get map route data (delivery route planning)
  Future<ApiResponse<MapRouteResponse>> getMapRoute({
    required int locationId,
  }) async {
    try {
      final uri = Uri.parse('$baseUrlSync/customers/map_route').replace(
        queryParameters: {'location_id': locationId.toString()},
      );

      final response = await http.get(
        uri,
        headers: await _getHeaders(),
      );

      if (response.statusCode >= 200 && response.statusCode < 300) {
        final jsonResponse = json.decode(response.body);
        final data = jsonResponse['data'];

        if (data != null && data is Map<String, dynamic>) {
          final mapRouteResponse = MapRouteResponse.fromJson(data);
          return ApiResponse.success(
            data: mapRouteResponse,
            message: jsonResponse['message'] ?? 'Success',
          );
        } else {
          return ApiResponse.success(
            data: MapRouteResponse(customers: [], customerCount: 0),
            message: jsonResponse['message'] ?? 'Success',
          );
        }
      } else {
        final jsonResponse = json.decode(response.body);
        return ApiResponse.error(
          message: jsonResponse['message'] ?? 'Failed to fetch map route data',
        );
      }
    } catch (e) {
      return ApiResponse.error(message: 'Connection error: $e');
    }
  }

  /// Update customer order for route planning
  Future<ApiResponse<void>> updateCustomerOrder({
    required List<Map<String, int>> orders,
  }) async {
    try {
      final response = await http.post(
        Uri.parse('$baseUrlSync/customers/update_order'),
        headers: await _getHeaders(),
        body: json.encode({'orders': orders}),
      );

      if (response.statusCode >= 200 && response.statusCode < 300) {
        return ApiResponse.success(
            data: null, message: 'Order updated successfully');
      } else {
        final jsonResponse = json.decode(response.body);
        return ApiResponse.error(
          message: jsonResponse['message'] ?? 'Failed to update order',
        );
      }
    } catch (e) {
      return ApiResponse.error(message: 'Connection error: $e');
    }
  }

  /// Get suspended items summary
  Future<ApiResponse<SuspendedSummaryResponse>> getSuspendedSummary({
    required int locationId,
  }) async {
    try {
      final uri = Uri.parse('$baseUrlSync/sales/suspended_summary').replace(
        queryParameters: {'location_id': locationId.toString()},
      );

      final response = await http.get(
        uri,
        headers: await _getHeaders(),
      );

      if (response.statusCode >= 200 && response.statusCode < 300) {
        final jsonResponse = json.decode(response.body);
        final data = jsonResponse['data'];

        if (data != null && data is Map<String, dynamic>) {
          final summaryResponse = SuspendedSummaryResponse.fromJson(data);
          return ApiResponse.success(
            data: summaryResponse,
            message: jsonResponse['message'] ?? 'Success',
          );
        } else {
          return ApiResponse.success(
            data: SuspendedSummaryResponse(
              items: [],
              totals: SuspendedSummaryTotals(
                totalQuantity: 0,
                grandTotal: 0,
                totalWeight: 0,
                itemCount: 0,
              ),
            ),
            message: jsonResponse['message'] ?? 'Success',
          );
        }
      } else {
        final jsonResponse = json.decode(response.body);
        return ApiResponse.error(
          message:
              jsonResponse['message'] ?? 'Failed to fetch suspended summary',
        );
      }
    } catch (e) {
      return ApiResponse.error(message: 'Connection error: $e');
    }
  }

  /// Get item comment and history
  Future<ApiResponse<ItemCommentResponse>> getItemComment({
    required int itemId,
    required int locationId,
  }) async {
    try {
      final uri = Uri.parse('$baseUrlSync/item_comments/get').replace(
        queryParameters: {
          'item_id': itemId.toString(),
          'location_id': locationId.toString(),
        },
      );

      final response = await http.get(
        uri,
        headers: await _getHeaders(),
      );

      if (response.statusCode >= 200 && response.statusCode < 300) {
        final jsonResponse = json.decode(response.body);
        final data = jsonResponse['data'];

        if (data != null && data is Map<String, dynamic>) {
          final commentResponse = ItemCommentResponse.fromJson(data);
          return ApiResponse.success(
            data: commentResponse,
            message: jsonResponse['message'] ?? 'Success',
          );
        } else {
          return ApiResponse.success(
            data: ItemCommentResponse(comment: null, history: []),
            message: jsonResponse['message'] ?? 'Success',
          );
        }
      } else {
        final jsonResponse = json.decode(response.body);
        return ApiResponse.error(
          message: jsonResponse['message'] ?? 'Failed to fetch comment',
        );
      }
    } catch (e) {
      return ApiResponse.error(message: 'Connection error: $e');
    }
  }

  /// Save item comment
  Future<ApiResponse<ItemCommentResponse>> saveItemComment({
    required int itemId,
    required int locationId,
    required String comment,
    required String commentDate,
    int? commentId,
  }) async {
    try {
      final body = {
        'item_id': itemId,
        'location_id': locationId,
        'comment': comment,
        'comment_date': commentDate,
        if (commentId != null) 'comment_id': commentId,
      };

      final response = await http.post(
        Uri.parse('$baseUrlSync/item_comments/save'),
        headers: await _getHeaders(),
        body: json.encode(body),
      );

      if (response.statusCode >= 200 && response.statusCode < 300) {
        final jsonResponse = json.decode(response.body);
        final data = jsonResponse['data'];

        if (data != null && data is Map<String, dynamic>) {
          final commentResponse = ItemCommentResponse.fromJson(data);
          return ApiResponse.success(
            data: commentResponse,
            message: jsonResponse['message'] ?? 'Comment saved successfully',
          );
        } else {
          return ApiResponse.success(
            data: ItemCommentResponse(comment: null, history: []),
            message: jsonResponse['message'] ?? 'Comment saved',
          );
        }
      } else {
        final jsonResponse = json.decode(response.body);
        return ApiResponse.error(
          message: jsonResponse['message'] ?? 'Failed to save comment',
        );
      }
    } catch (e) {
      return ApiResponse.error(message: 'Connection error: $e');
    }
  }

  /// Delete item comment
  Future<ApiResponse<List<CommentHistoryItem>>> deleteItemComment({
    required int commentId,
  }) async {
    try {
      final response = await http.post(
        Uri.parse('$baseUrlSync/item_comments/delete'),
        headers: await _getHeaders(),
        body: json.encode({'comment_id': commentId}),
      );

      if (response.statusCode >= 200 && response.statusCode < 300) {
        final jsonResponse = json.decode(response.body);
        final data = jsonResponse['data'];
        final history = (data?['history'] as List<dynamic>?)
                ?.map((item) =>
                    CommentHistoryItem.fromJson(item as Map<String, dynamic>))
                .toList() ??
            [];

        return ApiResponse.success(
          data: history,
          message: jsonResponse['message'] ?? 'Comment deleted successfully',
        );
      } else {
        final jsonResponse = json.decode(response.body);
        return ApiResponse.error(
          message: jsonResponse['message'] ?? 'Failed to delete comment',
        );
      }
    } catch (e) {
      return ApiResponse.error(message: 'Connection error: $e');
    }
  }

  // ==================== ONE TIME DISCOUNTS API (Leruma-specific) ====================

  /// Check if one-time discount is available for item/customer/location/date
  Future<ApiResponse<CheckDiscountResponse>> checkOneTimeDiscount({
    required int customerId,
    required int itemId,
    required int locationId,
    String? date,
  }) async {
    try {
      final uri = Uri.parse('$baseUrlSync/one_time_discounts/check').replace(
        queryParameters: {
          'customer_id': customerId.toString(),
          'item_id': itemId.toString(),
          'stock_location_id': locationId.toString(),
          if (date != null) 'date': date,
        },
      );

      final response = await http.get(
        uri,
        headers: await _getHeaders(),
      );

      if (response.statusCode >= 200 && response.statusCode < 300) {
        final jsonResponse = json.decode(response.body);
        final data = jsonResponse['data'];

        if (data != null && data is Map<String, dynamic>) {
          final checkResponse = CheckDiscountResponse.fromJson(data);
          return ApiResponse.success(
            data: checkResponse,
            message: jsonResponse['message'] ?? 'Success',
          );
        } else {
          return ApiResponse.success(
            data: CheckDiscountResponse(available: false, discount: null),
            message: jsonResponse['message'] ?? 'Success',
          );
        }
      } else {
        final jsonResponse = json.decode(response.body);
        return ApiResponse.error(
          message: jsonResponse['message'] ?? 'Failed to check discount',
        );
      }
    } catch (e) {
      return ApiResponse.error(message: 'Connection error: $e');
    }
  }

  /// Get one-time discount details by ID
  Future<ApiResponse<OneTimeDiscount>> getOneTimeDiscount(
      int discountId) async {
    try {
      final response = await http.get(
        Uri.parse('$baseUrlSync/one_time_discounts/$discountId'),
        headers: await _getHeaders(),
      );

      if (response.statusCode >= 200 && response.statusCode < 300) {
        final jsonResponse = json.decode(response.body);
        final data = jsonResponse['data'];

        if (data != null && data['discount'] != null) {
          final discount = OneTimeDiscount.fromJson(data['discount']);
          return ApiResponse.success(
            data: discount,
            message: jsonResponse['message'] ?? 'Success',
          );
        } else {
          return ApiResponse.error(message: 'Discount not found');
        }
      } else {
        final jsonResponse = json.decode(response.body);
        return ApiResponse.error(
          message: jsonResponse['message'] ?? 'Failed to fetch discount',
        );
      }
    } catch (e) {
      return ApiResponse.error(message: 'Connection error: $e');
    }
  }

  /// Get all active discounts for a customer
  Future<ApiResponse<CustomerDiscountsResponse>> getCustomerDiscounts({
    required int customerId,
    int? locationId,
    String? date,
  }) async {
    try {
      final queryParams = <String, String>{};
      if (locationId != null) {
        queryParams['stock_location_id'] = locationId.toString();
      }
      if (date != null) {
        queryParams['date'] = date;
      }

      final uri =
          Uri.parse('$baseUrlSync/one_time_discounts/customer/$customerId')
              .replace(
                  queryParameters: queryParams.isNotEmpty ? queryParams : null);

      final response = await http.get(
        uri,
        headers: await _getHeaders(),
      );

      if (response.statusCode >= 200 && response.statusCode < 300) {
        final jsonResponse = json.decode(response.body);
        final data = jsonResponse['data'];

        if (data != null && data is Map<String, dynamic>) {
          final discountsResponse = CustomerDiscountsResponse.fromJson(data);
          return ApiResponse.success(
            data: discountsResponse,
            message: jsonResponse['message'] ?? 'Success',
          );
        } else {
          return ApiResponse.success(
            data: CustomerDiscountsResponse(discounts: [], count: 0),
            message: jsonResponse['message'] ?? 'Success',
          );
        }
      } else {
        final jsonResponse = json.decode(response.body);
        return ApiResponse.error(
          message: jsonResponse['message'] ?? 'Failed to fetch discounts',
        );
      }
    } catch (e) {
      return ApiResponse.error(message: 'Connection error: $e');
    }
  }

  /// Mark one-time discount as used
  Future<ApiResponse<void>> useOneTimeDiscount({
    required int discountId,
    required int saleId,
  }) async {
    try {
      final response = await http.post(
        Uri.parse('$baseUrlSync/one_time_discounts/mark_used'),
        headers: await _getHeaders(),
        body: json.encode({
          'discount_id': discountId,
          'sale_id': saleId,
        }),
      );

      if (response.statusCode >= 200 && response.statusCode < 300) {
        final jsonResponse = json.decode(response.body);
        return ApiResponse.success(
          data: null,
          message: jsonResponse['message'] ?? 'Discount marked as used',
        );
      } else {
        final jsonResponse = json.decode(response.body);
        return ApiResponse.error(
          message: jsonResponse['message'] ?? 'Failed to use discount',
        );
      }
    } catch (e) {
      return ApiResponse.error(message: 'Connection error: $e');
    }
  }

  // ==================== ITEM QUANTITY OFFERS API (Leruma-specific) ====================

  /// Check if quantity offer is available for item/customer/location/date
  Future<ApiResponse<CheckOfferResponse>> checkQuantityOffer({
    required int itemId,
    required int locationId,
    int? customerId,
    String? date,
  }) async {
    try {
      final uri = Uri.parse('$baseUrlSync/item_quantity_offers/check').replace(
        queryParameters: {
          'item_id': itemId.toString(),
          'stock_location_id': locationId.toString(),
          if (customerId != null) 'customer_id': customerId.toString(),
          if (date != null) 'date': date,
        },
      );

      final response = await http.get(
        uri,
        headers: await _getHeaders(),
      );

      if (response.statusCode >= 200 && response.statusCode < 300) {
        final jsonResponse = json.decode(response.body);
        final data = jsonResponse['data'];

        if (data != null && data is Map<String, dynamic>) {
          final checkResponse = CheckOfferResponse.fromJson(data);
          return ApiResponse.success(
            data: checkResponse,
            message: jsonResponse['message'] ?? 'Success',
          );
        } else {
          return ApiResponse.success(
            data: CheckOfferResponse(available: false, offer: null),
            message: jsonResponse['message'] ?? 'Success',
          );
        }
      } else {
        final jsonResponse = json.decode(response.body);
        return ApiResponse.error(
          message: jsonResponse['message'] ?? 'Failed to check offer',
        );
      }
    } catch (e) {
      return ApiResponse.error(message: 'Connection error: $e');
    }
  }

  /// Calculate reward quantity for a purchase
  Future<ApiResponse<RewardCalculationResponse>> calculateReward({
    required int offerId,
    required double purchasedQuantity,
  }) async {
    try {
      final response = await http.post(
        Uri.parse('$baseUrlSync/item_quantity_offers/calculate_reward'),
        headers: await _getHeaders(),
        body: json.encode({
          'offer_id': offerId,
          'purchased_quantity': purchasedQuantity,
        }),
      );

      if (response.statusCode >= 200 && response.statusCode < 300) {
        final jsonResponse = json.decode(response.body);
        final data = jsonResponse['data'];

        if (data != null && data is Map<String, dynamic>) {
          final calculation = RewardCalculationResponse.fromJson(data);
          return ApiResponse.success(
            data: calculation,
            message: jsonResponse['message'] ?? 'Success',
          );
        } else {
          return ApiResponse.error(message: 'Invalid response format');
        }
      } else {
        final jsonResponse = json.decode(response.body);
        return ApiResponse.error(
          message: jsonResponse['message'] ?? 'Failed to calculate reward',
        );
      }
    } catch (e) {
      return ApiResponse.error(message: 'Connection error: $e');
    }
  }

  /// Record offer redemption when sale completes
  Future<ApiResponse<Map<String, dynamic>>> redeemOffer({
    required int offerId,
    required int saleId,
    required int itemId,
    required int locationId,
    int? customerId,
    required double purchasedQuantity,
    required double rewardQuantity,
    int? ratioMultiplier,
    int? tierId,
    required double itemUnitPrice,
    required double totalDiscountValue,
  }) async {
    try {
      final response = await http.post(
        Uri.parse('$baseUrlSync/item_quantity_offers/redeem'),
        headers: await _getHeaders(),
        body: json.encode({
          'offer_id': offerId,
          'sale_id': saleId,
          'item_id': itemId,
          'stock_location_id': locationId,
          if (customerId != null) 'customer_id': customerId,
          'purchased_quantity': purchasedQuantity,
          'reward_quantity': rewardQuantity,
          if (ratioMultiplier != null) 'ratio_multiplier': ratioMultiplier,
          if (tierId != null) 'tier_id': tierId,
          'item_unit_price': itemUnitPrice,
          'total_discount_value': totalDiscountValue,
        }),
      );

      if (response.statusCode >= 200 && response.statusCode < 300) {
        final jsonResponse = json.decode(response.body);
        final data = jsonResponse['data'] ?? {};
        return ApiResponse.success(
          data: data as Map<String, dynamic>,
          message: jsonResponse['message'] ?? 'Offer redeemed successfully',
        );
      } else {
        final jsonResponse = json.decode(response.body);
        return ApiResponse.error(
          message: jsonResponse['message'] ?? 'Failed to redeem offer',
        );
      }
    } catch (e) {
      return ApiResponse.error(message: 'Connection error: $e');
    }
  }

  /// Get all active offers for a customer at a location
  Future<ApiResponse<ActiveOffersResponse>> getActiveOffers({
    required int locationId,
    int? customerId,
    String? date,
  }) async {
    try {
      final uri = Uri.parse('$baseUrlSync/item_quantity_offers/active').replace(
        queryParameters: {
          'stock_location_id': locationId.toString(),
          if (customerId != null) 'customer_id': customerId.toString(),
          if (date != null) 'date': date,
        },
      );

      final response = await http.get(
        uri,
        headers: await _getHeaders(),
      );

      if (response.statusCode >= 200 && response.statusCode < 300) {
        final jsonResponse = json.decode(response.body);
        final data = jsonResponse['data'];

        if (data != null && data is Map<String, dynamic>) {
          final offersResponse = ActiveOffersResponse.fromJson(data);
          return ApiResponse.success(
            data: offersResponse,
            message: jsonResponse['message'] ?? 'Success',
          );
        } else {
          return ApiResponse.success(
            data: ActiveOffersResponse(offers: [], count: 0),
            message: jsonResponse['message'] ?? 'Success',
          );
        }
      } else {
        final jsonResponse = json.decode(response.body);
        return ApiResponse.error(
          message: jsonResponse['message'] ?? 'Failed to fetch offers',
        );
      }
    } catch (e) {
      return ApiResponse.error(message: 'Connection error: $e');
    }
  }

  /// Delete suspended sale
  Future<ApiResponse<Map<String, dynamic>>> deleteSuspendedSale(
      int saleId) async {
    try {
      final response = await http.delete(
        Uri.parse('$baseUrlSync/sales/delete/$saleId'),
        headers: await _getHeaders(),
      );

      return _handleResponse<Map<String, dynamic>>(
        response,
        (data) => data as Map<String, dynamic>,
      );
    } catch (e) {
      return ApiResponse.error(message: 'Connection error: $e');
    }
  }

  /// Get today's sales summary
  Future<ApiResponse<SaleSummary>> getTodaySummary({String? date}) async {
    try {
      final queryParams = date != null ? {'date': date} : <String, String>{};
      final uri = Uri.parse('$baseUrlSync/sales/today_summary')
          .replace(queryParameters: queryParams);

      final response = await http.get(uri, headers: await _getHeaders());

      return _handleResponse<SaleSummary>(
        response,
        (data) => SaleSummary.fromJson(data),
      );
    } catch (e) {
      return ApiResponse.error(message: 'Connection error: $e');
    }
  }

  // ==================== BANKING API ====================

  /// Get Banking list
  Future<ApiResponse<List<BankingListItem>>> getBankingList({
    String? startDate,
    String? endDate,
    int? locationId,
    int limit = 50,
    int offset = 0,
  }) async {
    try {
      final queryParams = <String, String>{
        'limit': limit.toString(),
        'offset': offset.toString(),
      };

      if (startDate != null) {
        queryParams['start_date'] = startDate;
      }
      if (endDate != null) {
        queryParams['end_date'] = endDate;
      }
      if (locationId != null) {
        queryParams['location_id'] = locationId.toString();
      }

      final uri = Uri.parse('$baseUrlSync/banking')
          .replace(queryParameters: queryParams);
      final response = await http.get(uri, headers: await _getHeaders());

      return _handleResponse<List<BankingListItem>>(
        response,
        (data) {
          final bankingData = data as Map<String, dynamic>;
          final bankings = bankingData['bankings'] as List;
          return bankings
              .map((json) => BankingListItem.fromJson(json))
              .toList();
        },
      );
    } catch (e) {
      return ApiResponse.error(message: 'Connection error: $e');
    }
  }

  /// Create Banking
  Future<ApiResponse<Map<String, dynamic>>> createBanking(
      BankingCreate banking) async {
    try {
      final response = await http.post(
        Uri.parse('$baseUrlSync/banking/create'),
        headers: await _getHeaders(),
        body: json.encode(banking.toJson()),
      );

      return _handleResponse<Map<String, dynamic>>(
        response,
        (data) => data as Map<String, dynamic>,
      );
    } catch (e) {
      return ApiResponse.error(message: 'Connection error: $e');
    }
  }

  /// Update Banking
  Future<ApiResponse<BankingListItem>> updateBanking(
      int id, BankingCreate banking) async {
    try {
      final response = await http.put(
        Uri.parse('$baseUrlSync/banking/update/$id'),
        headers: await _getHeaders(),
        body: json.encode(banking.toJson()),
      );

      return _handleResponse<BankingListItem>(
        response,
        (data) => BankingListItem.fromJson(data as Map<String, dynamic>),
      );
    } catch (e) {
      return ApiResponse.error(message: 'Connection error: $e');
    }
  }

  /// Delete Banking
  Future<ApiResponse<Map<String, dynamic>>> deleteBanking(int id) async {
    try {
      final response = await http.delete(
        Uri.parse('$baseUrlSync/banking/delete/$id'),
        headers: await _getHeaders(),
      );

      return _handleResponse<Map<String, dynamic>>(
        response,
        (data) => data as Map<String, dynamic>,
      );
    } catch (e) {
      return ApiResponse.error(message: 'Connection error: $e');
    }
  }

  /// Get Financial Banking Dashboard (Leruma only)
  /// Returns summary statistics, deposit list with verification status
  Future<ApiResponse<FinancialDashboard>> getFinancialDashboard({
    String? startDate,
    String? endDate,
    int? efdId,
  }) async {
    try {
      final queryParams = <String, String>{};

      if (startDate != null) {
        queryParams['start_date'] = startDate;
      }
      if (endDate != null) {
        queryParams['end_date'] = endDate;
      }
      if (efdId != null) {
        queryParams['efd_id'] = efdId.toString();
      }

      final uri = Uri.parse('$baseUrlSync/banking/financial_dashboard').replace(
          queryParameters: queryParams.isNotEmpty ? queryParams : null);
      final response = await http.get(uri, headers: await _getHeaders());

      return _handleResponse<FinancialDashboard>(
        response,
        (data) => FinancialDashboard.fromJson(data as Map<String, dynamic>),
      );
    } catch (e) {
      return ApiResponse.error(message: 'Connection error: $e');
    }
  }

  /// Create a new banking deposit (Financial Banking - Leruma)
  Future<ApiResponse<Map<String, dynamic>>> createBankingDeposit(
      CreateDepositRequest request) async {
    try {
      final response = await http.post(
        Uri.parse('$baseUrlSync/banking/add_deposit'),
        headers: await _getHeaders(),
        body: jsonEncode(request.toJson()),
      );

      return _handleResponse<Map<String, dynamic>>(
        response,
        (data) => data as Map<String, dynamic>,
      );
    } catch (e) {
      return ApiResponse.error(message: 'Connection error: $e');
    }
  }

  /// Create a new banking deposit with attachment (Financial Banking - Leruma)
  /// Uses multipart/form-data for file upload
  Future<ApiResponse<Map<String, dynamic>>> createBankingDepositWithAttachment(
      CreateDepositRequest request, String? attachmentPath) async {
    try {
      final uri = Uri.parse('$baseUrlSync/banking/add_deposit_with_attachment');
      final multipartRequest = http.MultipartRequest('POST', uri);

      // Add headers
      final headers = await _getHeaders();
      headers
          .remove('Content-Type'); // Let the request set its own content-type
      multipartRequest.headers.addAll(headers);

      // Add form fields
      multipartRequest.fields['beneficiary_id'] =
          request.beneficiaryId.toString();
      multipartRequest.fields['supplier_id'] = request.supplierId.toString();
      multipartRequest.fields['efd_id'] = request.efdId.toString();
      multipartRequest.fields['amount'] = request.amount.toString();
      multipartRequest.fields['deposit_date'] = request.depositDate;
      if (request.invoiceDate != null) {
        multipartRequest.fields['invoice_date'] = request.invoiceDate!;
      }
      multipartRequest.fields['reference_number'] = request.referenceNumber;
      multipartRequest.fields['payment_method'] = request.paymentMethod;
      multipartRequest.fields['bank_name'] = request.bankName;
      multipartRequest.fields['account_number'] = request.accountNumber;
      multipartRequest.fields['beneficiary_account_id'] =
          request.beneficiaryAccountId.toString();
      multipartRequest.fields['bank_id'] = request.bankId.toString();
      if (request.notes != null) {
        multipartRequest.fields['notes'] = request.notes!;
      }

      // Add file if provided
      if (attachmentPath != null && attachmentPath.isNotEmpty) {
        final file =
            await http.MultipartFile.fromPath('attachment', attachmentPath);
        multipartRequest.files.add(file);
      }

      // Send request
      final streamedResponse = await multipartRequest.send();
      final response = await http.Response.fromStream(streamedResponse);

      return _handleResponse<Map<String, dynamic>>(
        response,
        (data) => data as Map<String, dynamic>,
      );
    } catch (e) {
      return ApiResponse.error(message: 'Connection error: $e');
    }
  }

  /// Update an existing banking deposit (Financial Banking - Leruma)
  Future<ApiResponse<Map<String, dynamic>>> updateBankingDeposit(
      int id, Map<String, dynamic> data) async {
    try {
      final response = await http.put(
        Uri.parse('$baseUrlSync/banking/update_deposit/$id'),
        headers: await _getHeaders(),
        body: jsonEncode(data),
      );

      return _handleResponse<Map<String, dynamic>>(
        response,
        (data) => data as Map<String, dynamic>,
      );
    } catch (e) {
      return ApiResponse.error(message: 'Connection error: $e');
    }
  }

  /// Delete a banking deposit (Financial Banking - Leruma)
  Future<ApiResponse<Map<String, dynamic>>> deleteBankingDeposit(int id) async {
    try {
      final response = await http.delete(
        Uri.parse('$baseUrlSync/banking/delete_deposit/$id'),
        headers: await _getHeaders(),
      );

      return _handleResponse<Map<String, dynamic>>(
        response,
        (data) => data as Map<String, dynamic>,
      );
    } catch (e) {
      return ApiResponse.error(message: 'Connection error: $e');
    }
  }

  /// Get EFD Analysis data (Financial Banking - Leruma)
  /// Uses the same calculation as web for consistent data
  Future<ApiResponse<List<EfdAnalysisItem>>> getEfdAnalysis({
    String? startDate,
    String? endDate,
  }) async {
    try {
      final queryParams = <String, String>{};

      if (startDate != null) {
        queryParams['start_date'] = startDate;
      }
      if (endDate != null) {
        queryParams['end_date'] = endDate;
      }

      final uri = Uri.parse('$baseUrlSync/banking/efd_analysis').replace(
          queryParameters: queryParams.isNotEmpty ? queryParams : null);
      final response = await http.get(uri, headers: await _getHeaders());

      return _handleResponse<List<EfdAnalysisItem>>(
        response,
        (data) {
          final efdList = data['efd_analysis'] as List? ?? [];
          return efdList.map((e) => EfdAnalysisItem.fromJson(e)).toList();
        },
      );
    } catch (e) {
      return ApiResponse.error(message: 'Connection error: $e');
    }
  }

  // ==================== PROFIT SUBMIT API ====================

  /// Get Profit Submissions list
  Future<ApiResponse<Map<String, dynamic>>> getProfitSubmissions({
    String? startDate,
    String? endDate,
    String? stockLocation,
    int limit = 50,
    int offset = 0,
  }) async {
    try {
      final queryParams = <String, String>{
        'limit': limit.toString(),
        'offset': offset.toString(),
      };

      if (startDate != null) queryParams['start_date'] = startDate;
      if (endDate != null) queryParams['end_date'] = endDate;
      if (stockLocation != null) queryParams['stock_location'] = stockLocation;

      final uri = Uri.parse('$baseUrlSync/profitsubmit')
          .replace(queryParameters: queryParams);
      final response = await http.get(uri, headers: await _getHeaders());

      return _handleResponse<Map<String, dynamic>>(
        response,
        (data) => data as Map<String, dynamic>,
      );
    } catch (e) {
      return ApiResponse.error(message: 'Connection error: $e');
    }
  }

  /// Get Profit Submission details
  Future<ApiResponse<ProfitSubmitDetails>> getProfitSubmissionDetails(
      int id) async {
    try {
      final response = await http.get(
        Uri.parse('$baseUrlSync/profitsubmit/$id'),
        headers: await _getHeaders(),
      );

      return _handleResponse<ProfitSubmitDetails>(
        response,
        (data) => ProfitSubmitDetails.fromJson(data),
      );
    } catch (e) {
      return ApiResponse.error(message: 'Connection error: $e');
    }
  }

  /// Create Profit Submission
  Future<ApiResponse<Map<String, dynamic>>> createProfitSubmission(
      ProfitSubmitCreate profitSubmit) async {
    try {
      final response = await http.post(
        Uri.parse('$baseUrlSync/profitsubmit/create'),
        headers: await _getHeaders(),
        body: json.encode(profitSubmit.toJson()),
      );

      return _handleResponse<Map<String, dynamic>>(
        response,
        (data) => data as Map<String, dynamic>,
      );
    } catch (e) {
      return ApiResponse.error(message: 'Connection error: $e');
    }
  }

  /// Update Profit Submission
  Future<ApiResponse<Map<String, dynamic>>> updateProfitSubmission(
      int id, ProfitSubmitCreate profitSubmit) async {
    try {
      final response = await http.put(
        Uri.parse('$baseUrlSync/profitsubmit/update/$id'),
        headers: await _getHeaders(),
        body: json.encode(profitSubmit.toJson()),
      );

      return _handleResponse<Map<String, dynamic>>(
        response,
        (data) => data as Map<String, dynamic>,
      );
    } catch (e) {
      return ApiResponse.error(message: 'Connection error: $e');
    }
  }

  /// Delete Profit Submission
  Future<ApiResponse<Map<String, dynamic>>> deleteProfitSubmission(
      int id) async {
    try {
      final response = await http.delete(
        Uri.parse('$baseUrlSync/profitsubmit/delete/$id'),
        headers: await _getHeaders(),
      );

      return _handleResponse<Map<String, dynamic>>(
        response,
        (data) => data as Map<String, dynamic>,
      );
    } catch (e) {
      return ApiResponse.error(message: 'Connection error: $e');
    }
  }

  // ==================== STOCK LOCATIONS API ====================

  /// Get allowed stock locations for current user
  Future<ApiResponse<List<StockLocation>>> getAllowedStockLocations({
    String moduleId = 'items',
  }) async {
    try {
      final uri = Uri.parse('$baseUrlSync/stock_locations/allowed')
          .replace(queryParameters: {'module_id': moduleId});

      final response = await http.get(
        uri,
        headers: await _getHeaders(),
      );

      return _handleResponse<List<StockLocation>>(
        response,
        (data) {
          final locations = data['locations'] as List;
          return locations.map((loc) => StockLocation.fromJson(loc)).toList();
        },
      );
    } catch (e) {
      return ApiResponse.error(message: 'Connection error: $e');
    }
  }

  /// Get all stock locations
  Future<ApiResponse<List<StockLocation>>> getAllStockLocations() async {
    try {
      final response = await http.get(
        Uri.parse('$baseUrlSync/stock_locations'),
        headers: await _getHeaders(),
      );

      return _handleResponse<List<StockLocation>>(
        response,
        (data) {
          final locations = data['locations'] as List;
          return locations.map((loc) => StockLocation.fromJson(loc)).toList();
        },
      );
    } catch (e) {
      return ApiResponse.error(message: 'Connection error: $e');
    }
  }

  /// Check if user has access to a location
  Future<ApiResponse<bool>> checkLocationAccess(
    int locationId, {
    String moduleId = 'items',
  }) async {
    try {
      final uri = Uri.parse('$baseUrlSync/stock_locations/check/$locationId')
          .replace(queryParameters: {'module_id': moduleId});

      final response = await http.get(
        uri,
        headers: await _getHeaders(),
      );

      return _handleResponse<bool>(
        response,
        (data) => data['is_allowed'] as bool,
      );
    } catch (e) {
      return ApiResponse.error(message: 'Connection error: $e');
    }
  }

  // ==================== TRANSACTIONS API ====================

  // ---------- CUSTOMER DEPOSITS & WITHDRAWALS ----------

  /// Get customer transaction balance
  Future<ApiResponse<CustomerTransactionBalance>> getCustomerBalance(
    int customerId, {
    String? startDate,
    String? endDate,
  }) async {
    try {
      final queryParams = <String, String>{};
      if (startDate != null) queryParams['start_date'] = startDate;
      if (endDate != null) queryParams['end_date'] = endDate;

      final uri =
          Uri.parse('$baseUrlSync/transactions/customer_balance/$customerId')
              .replace(
                  queryParameters: queryParams.isNotEmpty ? queryParams : null);

      final response = await http.get(uri, headers: await _getHeaders());

      return _handleResponse<CustomerTransactionBalance>(
        response,
        (data) => CustomerTransactionBalance.fromJson(data),
      );
    } catch (e) {
      return ApiResponse.error(message: 'Connection error: $e');
    }
  }

  /// Get customer statement
  Future<ApiResponse<TransactionStatement>> getCustomerStatement(
    int customerId, {
    String? startDate,
    String? endDate,
  }) async {
    try {
      final queryParams = <String, String>{};
      if (startDate != null) queryParams['start_date'] = startDate;
      if (endDate != null) queryParams['end_date'] = endDate;

      final uri = Uri.parse('$baseUrlSync/transactions/statement/$customerId')
          .replace(
              queryParameters: queryParams.isNotEmpty ? queryParams : null);

      final response = await http.get(uri, headers: await _getHeaders());

      return _handleResponse<TransactionStatement>(
        response,
        (data) => TransactionStatement.fromJson(data),
      );
    } catch (e) {
      return ApiResponse.error(message: 'Connection error: $e');
    }
  }

  /// Get customer deposits
  Future<ApiResponse<List<Deposit>>> getDeposits({
    int? customerId,
    String? startDate,
    String? endDate,
  }) async {
    try {
      final queryParams = <String, String>{};
      if (startDate != null) queryParams['start_date'] = startDate;
      if (endDate != null) queryParams['end_date'] = endDate;

      final endpoint = customerId != null
          ? 'transactions/deposits/$customerId'
          : 'transactions/deposits';

      final uri = Uri.parse('$baseUrlSync/$endpoint').replace(
          queryParameters: queryParams.isNotEmpty ? queryParams : null);

      final response = await http.get(uri, headers: await _getHeaders());

      if (response.statusCode >= 200 && response.statusCode < 300) {
        final jsonResponse = json.decode(response.body);
        final data = jsonResponse['data'];
        final deposits = (data['deposits'] as List)
            .map((item) => Deposit.fromJson(item))
            .toList();

        return ApiResponse.success(
          data: deposits,
          message: jsonResponse['message'],
        );
      } else {
        final jsonResponse = json.decode(response.body);
        return ApiResponse.error(
          message: jsonResponse['message'] ?? 'Failed to fetch deposits',
          statusCode: response.statusCode,
        );
      }
    } catch (e) {
      return ApiResponse.error(message: 'Connection error: $e');
    }
  }

  /// Get customer withdrawals
  Future<ApiResponse<List<Withdrawal>>> getWithdrawals({
    int? customerId,
    String? startDate,
    String? endDate,
  }) async {
    try {
      final queryParams = <String, String>{};
      if (startDate != null) queryParams['start_date'] = startDate;
      if (endDate != null) queryParams['end_date'] = endDate;

      final endpoint = customerId != null
          ? 'transactions/withdrawals/$customerId'
          : 'transactions/withdrawals';

      final uri = Uri.parse('$baseUrlSync/$endpoint').replace(
          queryParameters: queryParams.isNotEmpty ? queryParams : null);

      final response = await http.get(uri, headers: await _getHeaders());

      if (response.statusCode >= 200 && response.statusCode < 300) {
        final jsonResponse = json.decode(response.body);
        final data = jsonResponse['data'];
        final withdrawals = (data['withdrawals'] as List)
            .map((item) => Withdrawal.fromJson(item))
            .toList();

        return ApiResponse.success(
          data: withdrawals,
          message: jsonResponse['message'],
        );
      } else {
        final jsonResponse = json.decode(response.body);
        return ApiResponse.error(
          message: jsonResponse['message'] ?? 'Failed to fetch withdrawals',
          statusCode: response.statusCode,
        );
      }
    } catch (e) {
      return ApiResponse.error(message: 'Connection error: $e');
    }
  }

  /// Add deposit
  Future<ApiResponse<Map<String, dynamic>>> addDeposit(
      TransactionFormData formData) async {
    try {
      final response = await http.post(
        Uri.parse('$baseUrlSync/transactions/add_deposit'),
        headers: await _getHeaders(),
        body: json.encode(formData.toJson()),
      );

      return _handleResponse<Map<String, dynamic>>(
        response,
        (data) => data as Map<String, dynamic>,
      );
    } catch (e) {
      return ApiResponse.error(message: 'Connection error: $e');
    }
  }

  /// Update deposit
  Future<ApiResponse<Map<String, dynamic>>> updateDeposit(
      int id, TransactionFormData formData) async {
    try {
      final response = await http.post(
        Uri.parse('$baseUrlSync/transactions/update_deposit/$id'),
        headers: await _getHeaders(),
        body: json.encode(formData.toJson()),
      );

      return _handleResponse<Map<String, dynamic>>(
        response,
        (data) => data as Map<String, dynamic>,
      );
    } catch (e) {
      return ApiResponse.error(message: 'Connection error: $e');
    }
  }

  /// Delete deposit
  Future<ApiResponse<Map<String, dynamic>>> deleteDeposit(int id) async {
    try {
      final response = await http.post(
        Uri.parse('$baseUrlSync/transactions/delete_deposit/$id'),
        headers: await _getHeaders(),
      );

      return _handleResponse<Map<String, dynamic>>(
        response,
        (data) => data as Map<String, dynamic>,
      );
    } catch (e) {
      return ApiResponse.error(message: 'Connection error: $e');
    }
  }

  /// Add withdrawal
  Future<ApiResponse<Map<String, dynamic>>> addWithdrawal(
      TransactionFormData formData) async {
    try {
      final response = await http.post(
        Uri.parse('$baseUrlSync/transactions/add_withdrawal'),
        headers: await _getHeaders(),
        body: json.encode(formData.toJson()),
      );

      return _handleResponse<Map<String, dynamic>>(
        response,
        (data) => data as Map<String, dynamic>,
      );
    } catch (e) {
      return ApiResponse.error(message: 'Connection error: $e');
    }
  }

  /// Update withdrawal
  Future<ApiResponse<Map<String, dynamic>>> updateWithdrawal(
      int id, TransactionFormData formData) async {
    try {
      final response = await http.post(
        Uri.parse('$baseUrlSync/transactions/update_withdrawal/$id'),
        headers: await _getHeaders(),
        body: json.encode(formData.toJson()),
      );

      return _handleResponse<Map<String, dynamic>>(
        response,
        (data) => data as Map<String, dynamic>,
      );
    } catch (e) {
      return ApiResponse.error(message: 'Connection error: $e');
    }
  }

  /// Delete withdrawal
  Future<ApiResponse<Map<String, dynamic>>> deleteWithdrawal(int id) async {
    try {
      final response = await http.post(
        Uri.parse('$baseUrlSync/transactions/delete_withdrawal/$id'),
        headers: await _getHeaders(),
      );

      return _handleResponse<Map<String, dynamic>>(
        response,
        (data) => data as Map<String, dynamic>,
      );
    } catch (e) {
      return ApiResponse.error(message: 'Connection error: $e');
    }
  }

  /// Get all customers with balances
  Future<ApiResponse<List<CustomerTransactionBalance>>>
      getAllCustomersBalance() async {
    try {
      final response = await http.get(
        Uri.parse('$baseUrlSync/transactions/all_customers_balance'),
        headers: await _getHeaders(),
      );

      if (response.statusCode >= 200 && response.statusCode < 300) {
        final jsonResponse = json.decode(response.body);
        final data = jsonResponse['data'];
        final customers = (data['customers'] as List)
            .map((item) => CustomerTransactionBalance.fromJson(item))
            .toList();

        return ApiResponse.success(
          data: customers,
          message: jsonResponse['message'],
        );
      } else {
        final jsonResponse = json.decode(response.body);
        return ApiResponse.error(
          message:
              jsonResponse['message'] ?? 'Failed to fetch customer balances',
          statusCode: response.statusCode,
        );
      }
    } catch (e) {
      return ApiResponse.error(message: 'Connection error: $e');
    }
  }

  // ---------- CASH BASIS ----------

  /// Get cash basis categories
  Future<ApiResponse<List<CashBasisCategory>>> getCashBasisCategories() async {
    try {
      final response = await http.get(
        Uri.parse('$baseUrlSync/transactions/cash_basis_list'),
        headers: await _getHeaders(),
      );

      if (response.statusCode >= 200 && response.statusCode < 300) {
        final jsonResponse = json.decode(response.body);
        final data = jsonResponse['data'];
        final categories = (data['cash_basis'] as List)
            .map((item) => CashBasisCategory.fromJson(item))
            .toList();

        return ApiResponse.success(
          data: categories,
          message: jsonResponse['message'],
        );
      } else {
        final jsonResponse = json.decode(response.body);
        return ApiResponse.error(
          message: jsonResponse['message'] ??
              'Failed to fetch cash basis categories',
          statusCode: response.statusCode,
        );
      }
    } catch (e) {
      return ApiResponse.error(message: 'Connection error: $e');
    }
  }

  /// Add cash basis category
  Future<ApiResponse<Map<String, dynamic>>> addCashBasisCategory({
    required String name,
    String? description,
  }) async {
    try {
      final response = await http.post(
        Uri.parse('$baseUrlSync/transactions/add_cash_basis_category'),
        headers: await _getHeaders(),
        body: json.encode({
          'name': name,
          if (description != null) 'description': description,
        }),
      );

      return _handleResponse<Map<String, dynamic>>(
        response,
        (data) => data as Map<String, dynamic>,
      );
    } catch (e) {
      return ApiResponse.error(message: 'Connection error: $e');
    }
  }

  /// Update cash basis category
  Future<ApiResponse<Map<String, dynamic>>> updateCashBasisCategory(
    int id, {
    String? name,
    String? description,
  }) async {
    try {
      final response = await http.post(
        Uri.parse('$baseUrlSync/transactions/update_cash_basis_category/$id'),
        headers: await _getHeaders(),
        body: json.encode({
          if (name != null) 'name': name,
          if (description != null) 'description': description,
        }),
      );

      return _handleResponse<Map<String, dynamic>>(
        response,
        (data) => data as Map<String, dynamic>,
      );
    } catch (e) {
      return ApiResponse.error(message: 'Connection error: $e');
    }
  }

  /// Delete cash basis category
  Future<ApiResponse<Map<String, dynamic>>> deleteCashBasisCategory(
      int id) async {
    try {
      final response = await http.post(
        Uri.parse('$baseUrlSync/transactions/delete_cash_basis_category/$id'),
        headers: await _getHeaders(),
      );

      return _handleResponse<Map<String, dynamic>>(
        response,
        (data) => data as Map<String, dynamic>,
      );
    } catch (e) {
      return ApiResponse.error(message: 'Connection error: $e');
    }
  }

  /// Get cash basis transactions
  Future<ApiResponse<CashBasisResponse>> getCashBasisTransactions({
    String? startDate,
    String? endDate,
  }) async {
    try {
      final queryParams = <String, String>{};
      if (startDate != null) queryParams['start_date'] = startDate;
      if (endDate != null) queryParams['end_date'] = endDate;

      final uri = Uri.parse('$baseUrlSync/transactions/cash_basis').replace(
          queryParameters: queryParams.isNotEmpty ? queryParams : null);

      final response = await http.get(uri, headers: await _getHeaders());

      return _handleResponse<CashBasisResponse>(
        response,
        (data) => CashBasisResponse.fromJson(data),
      );
    } catch (e) {
      return ApiResponse.error(message: 'Connection error: $e');
    }
  }

  /// Add cash basis transaction
  Future<ApiResponse<Map<String, dynamic>>> addCashBasisTransaction({
    required int cashBasisId,
    required double amount,
    required String date,
  }) async {
    try {
      final response = await http.post(
        Uri.parse('$baseUrlSync/transactions/add_cash_basis'),
        headers: await _getHeaders(),
        body: json.encode({
          'cash_basis_id': cashBasisId,
          'amount': amount,
          'date': date,
        }),
      );

      return _handleResponse<Map<String, dynamic>>(
        response,
        (data) => data as Map<String, dynamic>,
      );
    } catch (e) {
      return ApiResponse.error(message: 'Connection error: $e');
    }
  }

  /// Update cash basis transaction
  Future<ApiResponse<Map<String, dynamic>>> updateCashBasisTransaction(
    int id, {
    int? cashBasisId,
    double? amount,
    String? date,
  }) async {
    try {
      final response = await http.post(
        Uri.parse('$baseUrlSync/transactions/update_cash_basis/$id'),
        headers: await _getHeaders(),
        body: json.encode({
          if (cashBasisId != null) 'cash_basis_id': cashBasisId,
          if (amount != null) 'amount': amount,
          if (date != null) 'date': date,
        }),
      );

      return _handleResponse<Map<String, dynamic>>(
        response,
        (data) => data as Map<String, dynamic>,
      );
    } catch (e) {
      return ApiResponse.error(message: 'Connection error: $e');
    }
  }

  /// Delete cash basis transaction
  Future<ApiResponse<Map<String, dynamic>>> deleteCashBasisTransaction(
      int id) async {
    try {
      final response = await http.post(
        Uri.parse('$baseUrlSync/transactions/delete_cash_basis/$id'),
        headers: await _getHeaders(),
      );

      return _handleResponse<Map<String, dynamic>>(
        response,
        (data) => data as Map<String, dynamic>,
      );
    } catch (e) {
      return ApiResponse.error(message: 'Connection error: $e');
    }
  }

  // ---------- BANK BASIS ----------

  /// Get bank basis categories
  Future<ApiResponse<List<BankBasisCategory>>> getBankBasisCategories() async {
    try {
      final response = await http.get(
        Uri.parse('$baseUrlSync/transactions/bank_basis_list'),
        headers: await _getHeaders(),
      );

      if (response.statusCode >= 200 && response.statusCode < 300) {
        final jsonResponse = json.decode(response.body);
        final data = jsonResponse['data'];
        final categories = (data['bank_basis'] as List)
            .map((item) => BankBasisCategory.fromJson(item))
            .toList();

        return ApiResponse.success(
          data: categories,
          message: jsonResponse['message'],
        );
      } else {
        final jsonResponse = json.decode(response.body);
        return ApiResponse.error(
          message: jsonResponse['message'] ??
              'Failed to fetch bank basis categories',
          statusCode: response.statusCode,
        );
      }
    } catch (e) {
      return ApiResponse.error(message: 'Connection error: $e');
    }
  }

  /// Add bank basis category
  Future<ApiResponse<Map<String, dynamic>>> addBankBasisCategory({
    required String name,
    String? description,
  }) async {
    try {
      final response = await http.post(
        Uri.parse('$baseUrlSync/transactions/add_bank_basis_category'),
        headers: await _getHeaders(),
        body: json.encode({
          'name': name,
          if (description != null) 'description': description,
        }),
      );

      return _handleResponse<Map<String, dynamic>>(
        response,
        (data) => data as Map<String, dynamic>,
      );
    } catch (e) {
      return ApiResponse.error(message: 'Connection error: $e');
    }
  }

  /// Update bank basis category
  Future<ApiResponse<Map<String, dynamic>>> updateBankBasisCategory(
    int id, {
    String? name,
    String? description,
  }) async {
    try {
      final response = await http.post(
        Uri.parse('$baseUrlSync/transactions/update_bank_basis_category/$id'),
        headers: await _getHeaders(),
        body: json.encode({
          if (name != null) 'name': name,
          if (description != null) 'description': description,
        }),
      );

      return _handleResponse<Map<String, dynamic>>(
        response,
        (data) => data as Map<String, dynamic>,
      );
    } catch (e) {
      return ApiResponse.error(message: 'Connection error: $e');
    }
  }

  /// Delete bank basis category
  Future<ApiResponse<Map<String, dynamic>>> deleteBankBasisCategory(
      int id) async {
    try {
      final response = await http.post(
        Uri.parse('$baseUrlSync/transactions/delete_bank_basis_category/$id'),
        headers: await _getHeaders(),
      );

      return _handleResponse<Map<String, dynamic>>(
        response,
        (data) => data as Map<String, dynamic>,
      );
    } catch (e) {
      return ApiResponse.error(message: 'Connection error: $e');
    }
  }

  /// Get bank basis transactions
  Future<ApiResponse<BankBasisResponse>> getBankBasisTransactions({
    String? startDate,
    String? endDate,
  }) async {
    try {
      final queryParams = <String, String>{};
      if (startDate != null) queryParams['start_date'] = startDate;
      if (endDate != null) queryParams['end_date'] = endDate;

      final uri = Uri.parse('$baseUrlSync/transactions/bank_basis').replace(
          queryParameters: queryParams.isNotEmpty ? queryParams : null);

      final response = await http.get(uri, headers: await _getHeaders());

      return _handleResponse<BankBasisResponse>(
        response,
        (data) => BankBasisResponse.fromJson(data),
      );
    } catch (e) {
      return ApiResponse.error(message: 'Connection error: $e');
    }
  }

  /// Add bank basis transaction
  Future<ApiResponse<Map<String, dynamic>>> addBankBasisTransaction({
    required int bankBasisId,
    required double amount,
    required String date,
  }) async {
    try {
      final response = await http.post(
        Uri.parse('$baseUrlSync/transactions/add_bank_basis'),
        headers: await _getHeaders(),
        body: json.encode({
          'bank_basis_id': bankBasisId,
          'amount': amount,
          'date': date,
        }),
      );

      return _handleResponse<Map<String, dynamic>>(
        response,
        (data) => data as Map<String, dynamic>,
      );
    } catch (e) {
      return ApiResponse.error(message: 'Connection error: $e');
    }
  }

  /// Update bank basis transaction
  Future<ApiResponse<Map<String, dynamic>>> updateBankBasisTransaction(
    int id, {
    int? bankBasisId,
    double? amount,
    String? date,
  }) async {
    try {
      final response = await http.post(
        Uri.parse('$baseUrlSync/transactions/update_bank_basis/$id'),
        headers: await _getHeaders(),
        body: json.encode({
          if (bankBasisId != null) 'bank_basis_id': bankBasisId,
          if (amount != null) 'amount': amount,
          if (date != null) 'date': date,
        }),
      );

      return _handleResponse<Map<String, dynamic>>(
        response,
        (data) => data as Map<String, dynamic>,
      );
    } catch (e) {
      return ApiResponse.error(message: 'Connection error: $e');
    }
  }

  /// Delete bank basis transaction
  Future<ApiResponse<Map<String, dynamic>>> deleteBankBasisTransaction(
      int id) async {
    try {
      final response = await http.post(
        Uri.parse('$baseUrlSync/transactions/delete_bank_basis/$id'),
        headers: await _getHeaders(),
      );

      return _handleResponse<Map<String, dynamic>>(
        response,
        (data) => data as Map<String, dynamic>,
      );
    } catch (e) {
      return ApiResponse.error(message: 'Connection error: $e');
    }
  }

  // ---------- WAKALA / SIMs ----------

  /// Get SIM cards
  Future<ApiResponse<List<Sim>>> getSims() async {
    try {
      final response = await http.get(
        Uri.parse('$baseUrlSync/transactions/sims'),
        headers: await _getHeaders(),
      );

      if (response.statusCode >= 200 && response.statusCode < 300) {
        final jsonResponse = json.decode(response.body);
        final data = jsonResponse['data'];
        final sims =
            (data['sims'] as List).map((item) => Sim.fromJson(item)).toList();

        return ApiResponse.success(
          data: sims,
          message: jsonResponse['message'],
        );
      } else {
        final jsonResponse = json.decode(response.body);
        return ApiResponse.error(
          message: jsonResponse['message'] ?? 'Failed to fetch SIMs',
          statusCode: response.statusCode,
        );
      }
    } catch (e) {
      return ApiResponse.error(message: 'Connection error: $e');
    }
  }

  /// Add SIM card
  Future<ApiResponse<Map<String, dynamic>>> addSim({
    required String name,
    String? description,
  }) async {
    try {
      final response = await http.post(
        Uri.parse('$baseUrlSync/transactions/add_sim'),
        headers: await _getHeaders(),
        body: json.encode({
          'name': name,
          if (description != null) 'description': description,
        }),
      );

      return _handleResponse<Map<String, dynamic>>(
        response,
        (data) => data as Map<String, dynamic>,
      );
    } catch (e) {
      return ApiResponse.error(message: 'Connection error: $e');
    }
  }

  /// Update SIM card
  Future<ApiResponse<Map<String, dynamic>>> updateSim(
    int id, {
    String? name,
    String? description,
  }) async {
    try {
      final response = await http.post(
        Uri.parse('$baseUrlSync/transactions/update_sim/$id'),
        headers: await _getHeaders(),
        body: json.encode({
          if (name != null) 'name': name,
          if (description != null) 'description': description,
        }),
      );

      return _handleResponse<Map<String, dynamic>>(
        response,
        (data) => data as Map<String, dynamic>,
      );
    } catch (e) {
      return ApiResponse.error(message: 'Connection error: $e');
    }
  }

  /// Delete SIM card
  Future<ApiResponse<Map<String, dynamic>>> deleteSim(int id) async {
    try {
      final response = await http.post(
        Uri.parse('$baseUrlSync/transactions/delete_sim/$id'),
        headers: await _getHeaders(),
      );

      return _handleResponse<Map<String, dynamic>>(
        response,
        (data) => data as Map<String, dynamic>,
      );
    } catch (e) {
      return ApiResponse.error(message: 'Connection error: $e');
    }
  }

  /// Get wakala transactions
  Future<ApiResponse<WakalaResponse>> getWakalaTransactions({
    String? startDate,
    String? endDate,
  }) async {
    try {
      final queryParams = <String, String>{};
      if (startDate != null) queryParams['start_date'] = startDate;
      if (endDate != null) queryParams['end_date'] = endDate;

      final uri = Uri.parse('$baseUrlSync/transactions/wakala').replace(
          queryParameters: queryParams.isNotEmpty ? queryParams : null);

      final response = await http.get(uri, headers: await _getHeaders());

      return _handleResponse<WakalaResponse>(
        response,
        (data) => WakalaResponse.fromJson(data),
      );
    } catch (e) {
      return ApiResponse.error(message: 'Connection error: $e');
    }
  }

  /// Add wakala transaction
  Future<ApiResponse<Map<String, dynamic>>> addWakalaTransaction({
    required int simId,
    required double amount,
    required String date,
  }) async {
    try {
      final response = await http.post(
        Uri.parse('$baseUrlSync/transactions/add_wakala'),
        headers: await _getHeaders(),
        body: json.encode({
          'sim_id': simId,
          'amount': amount,
          'date': date,
        }),
      );

      return _handleResponse<Map<String, dynamic>>(
        response,
        (data) => data as Map<String, dynamic>,
      );
    } catch (e) {
      return ApiResponse.error(message: 'Connection error: $e');
    }
  }

  /// Update wakala transaction
  Future<ApiResponse<Map<String, dynamic>>> updateWakalaTransaction(
    int id, {
    int? simId,
    double? amount,
    String? date,
  }) async {
    try {
      final response = await http.post(
        Uri.parse('$baseUrlSync/transactions/update_wakala/$id'),
        headers: await _getHeaders(),
        body: json.encode({
          if (simId != null) 'sim_id': simId,
          if (amount != null) 'amount': amount,
          if (date != null) 'date': date,
        }),
      );

      return _handleResponse<Map<String, dynamic>>(
        response,
        (data) => data as Map<String, dynamic>,
      );
    } catch (e) {
      return ApiResponse.error(message: 'Connection error: $e');
    }
  }

  /// Delete wakala transaction
  Future<ApiResponse<Map<String, dynamic>>> deleteWakalaTransaction(
      int id) async {
    try {
      final response = await http.post(
        Uri.parse('$baseUrlSync/transactions/delete_wakala/$id'),
        headers: await _getHeaders(),
      );

      return _handleResponse<Map<String, dynamic>>(
        response,
        (data) => data as Map<String, dynamic>,
      );
    } catch (e) {
      return ApiResponse.error(message: 'Connection error: $e');
    }
  }

  /// Get wakala report
  /// Money position dashboard -- float+cash position today vs yesterday,
  /// plus the day's flows (deposited/withdrawn/expenses/Lipa Namba fees).
  /// Mirrors the web Dashboard tab (views/transactions/transaction.php).
  Future<ApiResponse<WakalaDashboard>> getWakalaDashboard(
      {String? date}) async {
    try {
      final queryParams = <String, String>{};
      if (date != null) queryParams['date'] = date;

      final uri = Uri.parse('$baseUrlSync/transactions/dashboard').replace(
          queryParameters: queryParams.isNotEmpty ? queryParams : null);

      final response = await http.get(uri, headers: await _getHeaders());

      return _handleResponse<WakalaDashboard>(
        response,
        (data) => WakalaDashboard.fromJson(data),
      );
    } catch (e) {
      return ApiResponse.error(message: 'Connection error: $e');
    }
  }

  Future<ApiResponse<WakalaReport>> getWakalaReport({
    String? startDate,
    String? endDate,
  }) async {
    try {
      final queryParams = <String, String>{};
      if (startDate != null) queryParams['start_date'] = startDate;
      if (endDate != null) queryParams['end_date'] = endDate;

      final uri = Uri.parse('$baseUrlSync/transactions/wakala_report').replace(
          queryParameters: queryParams.isNotEmpty ? queryParams : null);

      final response = await http.get(uri, headers: await _getHeaders());

      return _handleResponse<WakalaReport>(
        response,
        (data) => WakalaReport.fromJson(data),
      );
    } catch (e) {
      return ApiResponse.error(message: 'Connection error: $e');
    }
  }

  /// Get wakala expenses
  Future<ApiResponse<WakalaExpenseResponse>> getWakalaExpenses({
    String? startDate,
    String? endDate,
  }) async {
    try {
      final queryParams = <String, String>{};
      if (startDate != null) queryParams['start_date'] = startDate;
      if (endDate != null) queryParams['end_date'] = endDate;

      final uri = Uri.parse('$baseUrlSync/transactions/wakala_expenses')
          .replace(
              queryParameters: queryParams.isNotEmpty ? queryParams : null);

      final response = await http.get(uri, headers: await _getHeaders());

      return _handleResponse<WakalaExpenseResponse>(
        response,
        (data) => WakalaExpenseResponse.fromJson(data),
      );
    } catch (e) {
      return ApiResponse.error(message: 'Connection error: $e');
    }
  }

  /// Add wakala expense
  Future<ApiResponse<Map<String, dynamic>>> addWakalaExpense(
    WakalaExpenseFormData formData,
  ) async {
    try {
      final response = await http.post(
        Uri.parse('$baseUrlSync/transactions/add_wakala_expense'),
        headers: await _getHeaders(),
        body: json.encode(formData.toJson()),
      );

      return _handleResponse<Map<String, dynamic>>(
        response,
        (data) => data,
      );
    } catch (e) {
      return ApiResponse.error(message: 'Connection error: $e');
    }
  }

  /// Update wakala expense
  Future<ApiResponse<Map<String, dynamic>>> updateWakalaExpense(
    int id,
    WakalaExpenseFormData formData,
  ) async {
    try {
      final response = await http.post(
        Uri.parse('$baseUrlSync/transactions/update_wakala_expense/$id'),
        headers: await _getHeaders(),
        body: json.encode(formData.toJson()),
      );

      return _handleResponse<Map<String, dynamic>>(
        response,
        (data) => data,
      );
    } catch (e) {
      return ApiResponse.error(message: 'Connection error: $e');
    }
  }

  /// Delete wakala expense
  Future<ApiResponse<Map<String, dynamic>>> deleteWakalaExpense(int id) async {
    try {
      final response = await http.post(
        Uri.parse('$baseUrlSync/transactions/delete_wakala_expense/$id'),
        headers: await _getHeaders(),
      );

      return _handleResponse<Map<String, dynamic>>(
        response,
        (data) => data,
      );
    } catch (e) {
      return ApiResponse.error(message: 'Connection error: $e');
    }
  }

  /// Get total wakala expenses
  Future<ApiResponse<Map<String, dynamic>>> getWakalaExpensesTotal({
    String? startDate,
    String? endDate,
  }) async {
    try {
      final queryParams = <String, String>{};
      if (startDate != null) queryParams['start_date'] = startDate;
      if (endDate != null) queryParams['end_date'] = endDate;

      final uri = Uri.parse('$baseUrlSync/transactions/wakala_expenses_total')
          .replace(
              queryParameters: queryParams.isNotEmpty ? queryParams : null);

      final response = await http.get(uri, headers: await _getHeaders());

      return _handleResponse<Map<String, dynamic>>(
        response,
        (data) => data,
      );
    } catch (e) {
      return ApiResponse.error(message: 'Connection error: $e');
    }
  }

  // ==================== COMMISSION API ====================

  /// Get commissions list
  Future<ApiResponse<CommissionResponse>> getCommissions({
    String? startDate,
    String? endDate,
  }) async {
    try {
      final queryParams = <String, String>{};
      if (startDate != null) queryParams['start_date'] = startDate;
      if (endDate != null) queryParams['end_date'] = endDate;

      final uri = Uri.parse('$baseUrlSync/transactions/commissions').replace(
          queryParameters: queryParams.isNotEmpty ? queryParams : null);

      final response = await http.get(uri, headers: await _getHeaders());

      return _handleResponse<CommissionResponse>(
        response,
        (data) => CommissionResponse.fromJson(data),
      );
    } catch (e) {
      return ApiResponse.error(message: 'Connection error: $e');
    }
  }

  /// Add commission
  Future<ApiResponse<Map<String, dynamic>>> addCommission(
    CommissionFormData formData,
  ) async {
    try {
      final response = await http.post(
        Uri.parse('$baseUrlSync/transactions/add_commission'),
        headers: await _getHeaders(),
        body: json.encode(formData.toJson()),
      );

      return _handleResponse<Map<String, dynamic>>(
        response,
        (data) => data,
      );
    } catch (e) {
      return ApiResponse.error(message: 'Connection error: $e');
    }
  }

  /// Update commission
  Future<ApiResponse<Map<String, dynamic>>> updateCommission(
    int id,
    CommissionFormData formData,
  ) async {
    try {
      final response = await http.post(
        Uri.parse('$baseUrlSync/transactions/update_commission/$id'),
        headers: await _getHeaders(),
        body: json.encode(formData.toJson()),
      );

      return _handleResponse<Map<String, dynamic>>(
        response,
        (data) => data,
      );
    } catch (e) {
      return ApiResponse.error(message: 'Connection error: $e');
    }
  }

  /// Delete commission
  Future<ApiResponse<Map<String, dynamic>>> deleteCommission(int id) async {
    try {
      final response = await http.post(
        Uri.parse('$baseUrlSync/transactions/delete_commission/$id'),
        headers: await _getHeaders(),
      );

      return _handleResponse<Map<String, dynamic>>(
        response,
        (data) => data,
      );
    } catch (e) {
      return ApiResponse.error(message: 'Connection error: $e');
    }
  }

  // ==================== CAPITAL API ====================

  /// Get capital entries
  Future<ApiResponse<CapitalResponse>> getCapitalEntries({
    String? startDate,
    String? endDate,
  }) async {
    try {
      final queryParams = <String, String>{};
      if (startDate != null) queryParams['start_date'] = startDate;
      if (endDate != null) queryParams['end_date'] = endDate;

      final uri = Uri.parse('$baseUrlSync/transactions/capital').replace(
          queryParameters: queryParams.isNotEmpty ? queryParams : null);

      final response = await http.get(uri, headers: await _getHeaders());

      return _handleResponse<CapitalResponse>(
        response,
        (data) => CapitalResponse.fromJson(data),
      );
    } catch (e) {
      return ApiResponse.error(message: 'Connection error: $e');
    }
  }

  /// Add capital entry
  Future<ApiResponse<Map<String, dynamic>>> addCapital(
    CapitalFormData formData,
  ) async {
    try {
      final response = await http.post(
        Uri.parse('$baseUrlSync/transactions/add_capital'),
        headers: await _getHeaders(),
        body: json.encode(formData.toJson()),
      );

      return _handleResponse<Map<String, dynamic>>(
        response,
        (data) => data,
      );
    } catch (e) {
      return ApiResponse.error(message: 'Connection error: $e');
    }
  }

  /// Update capital entry
  Future<ApiResponse<Map<String, dynamic>>> updateCapital(
    int id,
    CapitalFormData formData,
  ) async {
    try {
      final response = await http.post(
        Uri.parse('$baseUrlSync/transactions/update_capital/$id'),
        headers: await _getHeaders(),
        body: json.encode(formData.toJson()),
      );

      return _handleResponse<Map<String, dynamic>>(
        response,
        (data) => data,
      );
    } catch (e) {
      return ApiResponse.error(message: 'Connection error: $e');
    }
  }

  /// Delete capital entry
  Future<ApiResponse<Map<String, dynamic>>> deleteCapital(int id) async {
    try {
      final response = await http.post(
        Uri.parse('$baseUrlSync/transactions/delete_capital/$id'),
        headers: await _getHeaders(),
      );

      return _handleResponse<Map<String, dynamic>>(
        response,
        (data) => data,
      );
    } catch (e) {
      return ApiResponse.error(message: 'Connection error: $e');
    }
  }

  // ==================== LIPA NAMBA API ====================

  /// Get all Lipa Namba tills (accounts)
  Future<ApiResponse<List<LipaNambaAccount>>> getLipaNambaAccounts() async {
    try {
      final response = await http.get(
        Uri.parse('$baseUrlSync/lipa_namba'),
        headers: await _getHeaders(),
      );

      return _handleResponse<List<LipaNambaAccount>>(
        response,
        (data) => ((data as Map<String, dynamic>)['accounts'] as List? ?? [])
            .map((a) => LipaNambaAccount.fromJson(a))
            .toList(),
      );
    } catch (e) {
      return ApiResponse.error(message: 'Connection error: $e');
    }
  }

  /// Add a Lipa Namba till
  Future<ApiResponse<Map<String, dynamic>>> addLipaNambaAccount({
    required String name,
    required String number,
    String? description,
  }) async {
    try {
      final response = await http.post(
        Uri.parse('$baseUrlSync/lipa_namba/add'),
        headers: await _getHeaders(),
        body: json.encode({
          'name': name,
          'number': number,
          'description': description ?? '',
        }),
      );

      return _handleResponse<Map<String, dynamic>>(
        response,
        (data) => data as Map<String, dynamic>,
      );
    } catch (e) {
      return ApiResponse.error(message: 'Connection error: $e');
    }
  }

  /// Update a Lipa Namba till
  Future<ApiResponse<Map<String, dynamic>>> editLipaNambaAccount(
    int id, {
    required String name,
    required String number,
    String? description,
  }) async {
    try {
      final response = await http.post(
        Uri.parse('$baseUrlSync/lipa_namba/edit/$id'),
        headers: await _getHeaders(),
        body: json.encode({
          'name': name,
          'number': number,
          'description': description ?? '',
        }),
      );

      return _handleResponse<Map<String, dynamic>>(
        response,
        (data) => data as Map<String, dynamic>,
      );
    } catch (e) {
      return ApiResponse.error(message: 'Connection error: $e');
    }
  }

  /// Delete a Lipa Namba till
  Future<ApiResponse<Map<String, dynamic>>> deleteLipaNambaAccount(
      int id) async {
    try {
      final response = await http.post(
        Uri.parse('$baseUrlSync/lipa_namba/delete/$id'),
        headers: await _getHeaders(),
      );

      return _handleResponse<Map<String, dynamic>>(
        response,
        (data) => data as Map<String, dynamic>,
      );
    } catch (e) {
      return ApiResponse.error(message: 'Connection error: $e');
    }
  }

  /// Record a Lipa Namba deposit. The fee in the response is what the
  /// server actually applied (looked up from the configured tiers) --
  /// use it to update any fee preview shown before the call.
  Future<ApiResponse<Map<String, dynamic>>> depositLipaNamba({
    required int lipaNambaId,
    required double amount,
    String? clientName,
    String? clientPhone,
    String? notes,
    String? transactionDate,
  }) async {
    try {
      final response = await http.post(
        Uri.parse('$baseUrlSync/lipa_namba/deposit'),
        headers: await _getHeaders(),
        body: json.encode({
          'lipa_namba_id': lipaNambaId,
          'amount': amount,
          'client_name': clientName ?? '',
          'client_phone': clientPhone ?? '',
          'notes': notes ?? '',
          if (transactionDate != null) 'transaction_date': transactionDate,
        }),
      );

      return _handleResponse<Map<String, dynamic>>(
        response,
        (data) => data as Map<String, dynamic>,
      );
    } catch (e) {
      return ApiResponse.error(message: 'Connection error: $e');
    }
  }

  /// Record a Lipa Namba withdrawal
  Future<ApiResponse<Map<String, dynamic>>> withdrawLipaNamba({
    required int lipaNambaId,
    required double amount,
    String? clientName,
    String? clientPhone,
    String? notes,
    String? transactionDate,
  }) async {
    try {
      final response = await http.post(
        Uri.parse('$baseUrlSync/lipa_namba/withdraw'),
        headers: await _getHeaders(),
        body: json.encode({
          'lipa_namba_id': lipaNambaId,
          'amount': amount,
          'client_name': clientName ?? '',
          'client_phone': clientPhone ?? '',
          'notes': notes ?? '',
          if (transactionDate != null) 'transaction_date': transactionDate,
        }),
      );

      return _handleResponse<Map<String, dynamic>>(
        response,
        (data) => data as Map<String, dynamic>,
      );
    } catch (e) {
      return ApiResponse.error(message: 'Connection error: $e');
    }
  }

  /// Preview the fee that would apply to a deposit of this amount, from
  /// the configured fee tiers -- the server recalculates it again when
  /// the deposit is actually posted, this is just for the UI.
  Future<ApiResponse<double>> getLipaNambaFeeForAmount(double amount) async {
    try {
      final uri = Uri.parse('$baseUrlSync/lipa_namba/fee_for_amount')
          .replace(queryParameters: {'amount': amount.toString()});
      final response = await http.get(uri, headers: await _getHeaders());

      return _handleResponse<double>(
        response,
        (data) =>
            ((data as Map<String, dynamic>)['fee'] as num? ?? 0).toDouble(),
      );
    } catch (e) {
      return ApiResponse.error(message: 'Connection error: $e');
    }
  }

  /// Get Lipa Namba transaction history + summary for a date range,
  /// optionally filtered to one till
  Future<ApiResponse<LipaNambaTransactionsResponse>> getLipaNambaTransactions({
    String? startDate,
    String? endDate,
    int? lipaNambaId,
  }) async {
    try {
      final queryParams = <String, String>{};
      if (startDate != null) queryParams['start_date'] = startDate;
      if (endDate != null) queryParams['end_date'] = endDate;
      if (lipaNambaId != null) {
        queryParams['lipa_namba_id'] = lipaNambaId.toString();
      }

      final uri = Uri.parse('$baseUrlSync/lipa_namba/transactions').replace(
          queryParameters: queryParams.isNotEmpty ? queryParams : null);

      final response = await http.get(uri, headers: await _getHeaders());

      return _handleResponse<LipaNambaTransactionsResponse>(
        response,
        (data) => LipaNambaTransactionsResponse.fromJson(
            data as Map<String, dynamic>),
      );
    } catch (e) {
      return ApiResponse.error(message: 'Connection error: $e');
    }
  }

  /// Delete a Lipa Namba transaction
  Future<ApiResponse<Map<String, dynamic>>> deleteLipaNambaTransaction(
      int id) async {
    try {
      final response = await http.post(
        Uri.parse('$baseUrlSync/lipa_namba/delete_transaction/$id'),
        headers: await _getHeaders(),
      );

      return _handleResponse<Map<String, dynamic>>(
        response,
        (data) => data as Map<String, dynamic>,
      );
    } catch (e) {
      return ApiResponse.error(message: 'Connection error: $e');
    }
  }

  /// Get Lipa Namba fee tiers, sorted by min_amount
  Future<ApiResponse<List<LipaNambaFeeTier>>> getLipaNambaFees() async {
    try {
      final response = await http.get(
        Uri.parse('$baseUrlSync/lipa_namba/fees'),
        headers: await _getHeaders(),
      );

      return _handleResponse<List<LipaNambaFeeTier>>(
        response,
        (data) => ((data as Map<String, dynamic>)['fees'] as List? ?? [])
            .map((f) => LipaNambaFeeTier.fromJson(f))
            .toList(),
      );
    } catch (e) {
      return ApiResponse.error(message: 'Connection error: $e');
    }
  }

  /// Add a Lipa Namba fee tier
  Future<ApiResponse<Map<String, dynamic>>> addLipaNambaFee({
    required double minAmount,
    required double maxAmount,
    required double fee,
  }) async {
    try {
      final response = await http.post(
        Uri.parse('$baseUrlSync/lipa_namba/add_fee'),
        headers: await _getHeaders(),
        body: json.encode({
          'min_amount': minAmount,
          'max_amount': maxAmount,
          'fee': fee,
        }),
      );

      return _handleResponse<Map<String, dynamic>>(
        response,
        (data) => data as Map<String, dynamic>,
      );
    } catch (e) {
      return ApiResponse.error(message: 'Connection error: $e');
    }
  }

  /// Update a Lipa Namba fee tier
  Future<ApiResponse<Map<String, dynamic>>> editLipaNambaFee(
    int id, {
    required double minAmount,
    required double maxAmount,
    required double fee,
  }) async {
    try {
      final response = await http.post(
        Uri.parse('$baseUrlSync/lipa_namba/edit_fee/$id'),
        headers: await _getHeaders(),
        body: json.encode({
          'min_amount': minAmount,
          'max_amount': maxAmount,
          'fee': fee,
        }),
      );

      return _handleResponse<Map<String, dynamic>>(
        response,
        (data) => data as Map<String, dynamic>,
      );
    } catch (e) {
      return ApiResponse.error(message: 'Connection error: $e');
    }
  }

  /// Delete a Lipa Namba fee tier
  Future<ApiResponse<Map<String, dynamic>>> deleteLipaNambaFee(int id) async {
    try {
      final response = await http.post(
        Uri.parse('$baseUrlSync/lipa_namba/delete_fee/$id'),
        headers: await _getHeaders(),
      );

      return _handleResponse<Map<String, dynamic>>(
        response,
        (data) => data as Map<String, dynamic>,
      );
    } catch (e) {
      return ApiResponse.error(message: 'Connection error: $e');
    }
  }

  // ==================== REPORTS API ====================

  /// Get report data (generic method for all report types)
  Future<ApiResponse<ReportData>> getReport(
    ReportType reportType, {
    String? startDate,
    String? endDate,
    int? locationId,
    String? saleType,
  }) async {
    try {
      final queryParams = <String, String>{};
      if (startDate != null) queryParams['start_date'] = startDate;
      if (endDate != null) queryParams['end_date'] = endDate;
      if (locationId != null)
        queryParams['location_id'] = locationId.toString();
      if (saleType != null) queryParams['sale_type'] = saleType;

      final uri = Uri.parse('$baseUrlSync/${reportType.apiPath}').replace(
          queryParameters: queryParams.isNotEmpty ? queryParams : null);

      final response = await http.get(uri, headers: await _getHeaders());

      return _handleResponse<ReportData>(
        response,
        (data) => ReportData.fromJson(data),
      );
    } catch (e) {
      return ApiResponse.error(message: 'Connection error: $e');
    }
  }

  /// Get summary sales report
  Future<ApiResponse<ReportData>> getSummarySalesReport({
    required String startDate,
    required String endDate,
    int? locationId,
    String? saleType,
  }) async {
    return getReport(
      ReportType.summarySales,
      startDate: startDate,
      endDate: endDate,
      locationId: locationId,
      saleType: saleType,
    );
  }

  /// Get summary items report
  Future<ApiResponse<ReportData>> getSummaryItemsReport({
    required String startDate,
    required String endDate,
    int? locationId,
    String? saleType,
  }) async {
    return getReport(
      ReportType.summaryItems,
      startDate: startDate,
      endDate: endDate,
      locationId: locationId,
      saleType: saleType,
    );
  }

  /// Get summary categories report
  Future<ApiResponse<ReportData>> getSummaryCategoriesReport({
    required String startDate,
    required String endDate,
    int? locationId,
    String? saleType,
  }) async {
    return getReport(
      ReportType.summaryCategories,
      startDate: startDate,
      endDate: endDate,
      locationId: locationId,
      saleType: saleType,
    );
  }

  /// Get summary customers report
  Future<ApiResponse<ReportData>> getSummaryCustomersReport({
    required String startDate,
    required String endDate,
    int? locationId,
    String? saleType,
  }) async {
    return getReport(
      ReportType.summaryCustomers,
      startDate: startDate,
      endDate: endDate,
      locationId: locationId,
      saleType: saleType,
    );
  }

  /// Get summary employees report
  Future<ApiResponse<ReportData>> getSummaryEmployeesReport({
    required String startDate,
    required String endDate,
    int? locationId,
    String? saleType,
  }) async {
    return getReport(
      ReportType.summaryEmployees,
      startDate: startDate,
      endDate: endDate,
      locationId: locationId,
      saleType: saleType,
    );
  }

  /// Get summary payments report
  Future<ApiResponse<ReportData>> getSummaryPaymentsReport({
    required String startDate,
    required String endDate,
    int? locationId,
    String? saleType,
  }) async {
    return getReport(
      ReportType.summaryPayments,
      startDate: startDate,
      endDate: endDate,
      locationId: locationId,
      saleType: saleType,
    );
  }

  /// Get summary expenses report
  Future<ApiResponse<ReportData>> getSummaryExpensesReport({
    required String startDate,
    required String endDate,
    int? locationId,
  }) async {
    return getReport(
      ReportType.summaryExpenses,
      startDate: startDate,
      endDate: endDate,
      locationId: locationId,
    );
  }

  /// Get summary discounts report
  Future<ApiResponse<ReportData>> getSummaryDiscountsReport({
    required String startDate,
    required String endDate,
    int? locationId,
    String? saleType,
  }) async {
    return getReport(
      ReportType.summaryDiscounts,
      startDate: startDate,
      endDate: endDate,
      locationId: locationId,
      saleType: saleType,
    );
  }

  /// Get summary taxes report
  Future<ApiResponse<ReportData>> getSummaryTaxesReport({
    required String startDate,
    required String endDate,
    int? locationId,
    String? saleType,
  }) async {
    return getReport(
      ReportType.summaryTaxes,
      startDate: startDate,
      endDate: endDate,
      locationId: locationId,
      saleType: saleType,
    );
  }

  /// Get summary sales taxes report
  Future<ApiResponse<ReportData>> getSummarySalesTaxesReport({
    required String startDate,
    required String endDate,
    int? locationId,
    String? saleType,
  }) async {
    return getReport(
      ReportType.summarySalesTaxes,
      startDate: startDate,
      endDate: endDate,
      locationId: locationId,
      saleType: saleType,
    );
  }

  /// Get summary suppliers report
  Future<ApiResponse<ReportData>> getSummarySuppliersReport({
    required String startDate,
    required String endDate,
    int? locationId,
  }) async {
    return getReport(
      ReportType.summarySuppliers,
      startDate: startDate,
      endDate: endDate,
      locationId: locationId,
    );
  }

  /// Get detailed sales report
  Future<ApiResponse<ReportData>> getDetailedSalesReport({
    required String startDate,
    required String endDate,
    int? locationId,
    String? saleType,
  }) async {
    return getReport(
      ReportType.detailedSales,
      startDate: startDate,
      endDate: endDate,
      locationId: locationId,
      saleType: saleType,
    );
  }

  /// Get detailed receivings report
  Future<ApiResponse<ReportData>> getDetailedReceivingsReport({
    required String startDate,
    required String endDate,
    int? locationId,
  }) async {
    return getReport(
      ReportType.detailedReceivings,
      startDate: startDate,
      endDate: endDate,
      locationId: locationId,
    );
  }

  /// Get detailed customers report
  Future<ApiResponse<ReportData>> getDetailedCustomersReport({
    required String startDate,
    required String endDate,
    int? locationId,
    String? saleType,
  }) async {
    return getReport(
      ReportType.detailedCustomers,
      startDate: startDate,
      endDate: endDate,
      locationId: locationId,
      saleType: saleType,
    );
  }

  /// Get detailed employees report
  Future<ApiResponse<ReportData>> getDetailedEmployeesReport({
    required String startDate,
    required String endDate,
    int? locationId,
    String? saleType,
  }) async {
    return getReport(
      ReportType.detailedEmployees,
      startDate: startDate,
      endDate: endDate,
      locationId: locationId,
      saleType: saleType,
    );
  }

  /// Get detailed discounts report
  Future<ApiResponse<ReportData>> getDetailedDiscountsReport({
    required String startDate,
    required String endDate,
    int? locationId,
    String? saleType,
  }) async {
    return getReport(
      ReportType.detailedDiscounts,
      startDate: startDate,
      endDate: endDate,
      locationId: locationId,
      saleType: saleType,
    );
  }

  /// Get inventory summary report
  Future<ApiResponse<ReportData>> getInventorySummaryReport({
    int? locationId,
    String? search,
    String? itemCount,
  }) async {
    try {
      final queryParams = <String, String>{};
      if (locationId != null)
        queryParams['location_id'] = locationId.toString();
      if (search != null) queryParams['search'] = search;
      if (itemCount != null) queryParams['item_count'] = itemCount;

      final uri = Uri.parse('$baseUrlSync/reports/inventory/summary').replace(
          queryParameters: queryParams.isNotEmpty ? queryParams : null);

      final response = await http.get(uri, headers: await _getHeaders());

      return _handleResponse<ReportData>(
        response,
        (data) => ReportData.fromJson(data),
      );
    } catch (e) {
      return ApiResponse.error(message: 'Connection error: $e');
    }
  }

  /// Get low stock report
  Future<ApiResponse<ReportData>> getLowStockReport({
    int? locationId,
  }) async {
    try {
      final queryParams = <String, String>{};
      if (locationId != null)
        queryParams['location_id'] = locationId.toString();

      final uri = Uri.parse('$baseUrlSync/reports/inventory/low').replace(
          queryParameters: queryParams.isNotEmpty ? queryParams : null);

      final response = await http.get(uri, headers: await _getHeaders());

      return _handleResponse<ReportData>(
        response,
        (data) => ReportData.fromJson(data),
      );
    } catch (e) {
      return ApiResponse.error(message: 'Connection error: $e');
    }
  }

  /// Get specific customer report
  Future<ApiResponse<SpecificReportData>> getSpecificCustomerReport(
    int customerId, {
    required String startDate,
    required String endDate,
  }) async {
    try {
      final queryParams = <String, String>{
        'start_date': startDate,
        'end_date': endDate,
      };

      final uri =
          Uri.parse('$baseUrlSync/reports/specific/customer/$customerId')
              .replace(queryParameters: queryParams);

      final response = await http.get(uri, headers: await _getHeaders());

      return _handleResponse<SpecificReportData>(
        response,
        (data) => SpecificReportData.fromJson(data),
      );
    } catch (e) {
      return ApiResponse.error(message: 'Connection error: $e');
    }
  }

  /// Get specific employee report
  Future<ApiResponse<SpecificReportData>> getSpecificEmployeeReport(
    int employeeId, {
    required String startDate,
    required String endDate,
  }) async {
    try {
      final queryParams = <String, String>{
        'start_date': startDate,
        'end_date': endDate,
      };

      final uri =
          Uri.parse('$baseUrlSync/reports/specific/employee/$employeeId')
              .replace(queryParameters: queryParams);

      final response = await http.get(uri, headers: await _getHeaders());

      return _handleResponse<SpecificReportData>(
        response,
        (data) => SpecificReportData.fromJson(data),
      );
    } catch (e) {
      return ApiResponse.error(message: 'Connection error: $e');
    }
  }

  /// Get graphical report data
  Future<ApiResponse<GraphicalReportData>> getGraphicalReport(
    String reportType, {
    required String startDate,
    required String endDate,
    int? locationId,
  }) async {
    try {
      final queryParams = <String, String>{
        'start_date': startDate,
        'end_date': endDate,
      };
      if (locationId != null)
        queryParams['location_id'] = locationId.toString();

      final uri = Uri.parse('$baseUrlSync/reports/graphical/$reportType')
          .replace(queryParameters: queryParams);

      final response = await http.get(uri, headers: await _getHeaders());

      return _handleResponse<GraphicalReportData>(
        response,
        (data) => GraphicalReportData.fromJson(data),
      );
    } catch (e) {
      return ApiResponse.error(message: 'Connection error: $e');
    }
  }

  /// Get report locations (for dropdown)
  Future<ApiResponse<List<StockLocation>>> getReportLocations() async {
    try {
      final response = await http.get(
        Uri.parse('$baseUrlSync/reports/locations'),
        headers: await _getHeaders(),
      );

      if (response.statusCode >= 200 && response.statusCode < 300) {
        final jsonResponse = json.decode(response.body);
        final data = jsonResponse['data'] as List;
        final locations =
            data.map((loc) => StockLocation.fromJson(loc)).toList();

        return ApiResponse.success(
          data: locations,
          message: jsonResponse['message'] ?? 'Success',
        );
      } else {
        final jsonResponse = json.decode(response.body);
        return ApiResponse.error(
          message: jsonResponse['message'] ?? 'Failed to fetch locations',
          statusCode: response.statusCode,
        );
      }
    } catch (e) {
      return ApiResponse.error(message: 'Connection error: $e');
    }
  }

  /// Get receiving items for a specific receiving
  Future<ApiResponse<List<Map<String, dynamic>>>> getReceivingItems(
      int receivingId) async {
    try {
      final response = await http.get(
        Uri.parse('$baseUrlSync/reports/receiving_items/$receivingId'),
        headers: await _getHeaders(),
      );

      if (response.statusCode >= 200 && response.statusCode < 300) {
        final jsonResponse = json.decode(response.body);
        final data = jsonResponse['data'];
        final items = (data['items'] as List).cast<Map<String, dynamic>>();

        return ApiResponse.success(
          data: items,
          message: jsonResponse['message'] ?? 'Success',
        );
      } else {
        final jsonResponse = json.decode(response.body);
        return ApiResponse.error(
          message: jsonResponse['message'] ?? 'Failed to fetch receiving items',
          statusCode: response.statusCode,
        );
      }
    } catch (e) {
      return ApiResponse.error(message: 'Connection error: $e');
    }
  }

  // ========================================
  // Stock Tracking APIs
  // ========================================

  /// Get stock tracking report for a specific date and location
  Future<ApiResponse<StockTrackingReport>> getStockTracking({
    required String date,
    required int stockLocationId,
  }) async {
    final url =
        '$baseUrlSync/stock/tracking?date=$date&stock_location_id=$stockLocationId';
    print('=== API: getStockTracking ===');
    print('URL: $url');

    try {
      final headers = await _getHeaders();
      print('Headers: $headers');

      final response = await http.get(
        Uri.parse(url),
        headers: headers,
      );

      print('Status Code: ${response.statusCode}');
      print(
          'Response Body (first 500 chars): ${response.body.length > 500 ? response.body.substring(0, 500) : response.body}');

      if (response.statusCode >= 200 && response.statusCode < 300) {
        final jsonResponse = json.decode(response.body);
        final data = jsonResponse['data'];
        print('Parsing StockTrackingReport from data...');
        final report = StockTrackingReport.fromJson(data);
        print('Report parsed successfully - Items: ${report.items.length}');

        return ApiResponse.success(
          data: report,
          message: jsonResponse['message'] ?? 'Success',
        );
      } else {
        final jsonResponse = json.decode(response.body);
        print('ERROR: ${jsonResponse['message']}');
        return ApiResponse.error(
          message: jsonResponse['message'] ?? 'Failed to fetch stock tracking',
          statusCode: response.statusCode,
        );
      }
    } catch (e, stackTrace) {
      print('EXCEPTION: $e');
      print('Stack trace: $stackTrace');
      return ApiResponse.error(message: 'Connection error: $e');
    }
  }

  /// Get item tracking report for a specific item
  Future<ApiResponse<ItemTrackingReport>> getItemTracking({
    required String startDate,
    required String endDate,
    required int itemId,
    required int stockLocationId,
  }) async {
    try {
      final response = await http.get(
        Uri.parse(
            '$baseUrlSync/stock/item_tracking?start_date=$startDate&end_date=$endDate&item_id=$itemId&stock_location_id=$stockLocationId'),
        headers: await _getHeaders(),
      );

      if (response.statusCode >= 200 && response.statusCode < 300) {
        final jsonResponse = json.decode(response.body);
        final data = jsonResponse['data'];
        final report = ItemTrackingReport.fromJson(data);

        return ApiResponse.success(
          data: report,
          message: jsonResponse['message'] ?? 'Success',
        );
      } else {
        final jsonResponse = json.decode(response.body);
        return ApiResponse.error(
          message: jsonResponse['message'] ?? 'Failed to fetch item tracking',
          statusCode: response.statusCode,
        );
      }
    } catch (e) {
      return ApiResponse.error(message: 'Connection error: $e');
    }
  }

  /// Get items list for dropdown selection in stock tracking
  Future<ApiResponse<List<SimpleItem>>> getStockItems({
    String? search,
    int limit = 100,
    int offset = 0,
  }) async {
    try {
      var url = '$baseUrlSync/stock/items?limit=$limit&offset=$offset';
      if (search != null && search.isNotEmpty) {
        url += '&search=${Uri.encodeComponent(search)}';
      }

      final response = await http.get(
        Uri.parse(url),
        headers: await _getHeaders(),
      );

      if (response.statusCode >= 200 && response.statusCode < 300) {
        final jsonResponse = json.decode(response.body);
        final data = jsonResponse['data'] as List;
        final items = data.map((item) => SimpleItem.fromJson(item)).toList();

        return ApiResponse.success(
          data: items,
          message: jsonResponse['message'] ?? 'Success',
        );
      } else {
        final jsonResponse = json.decode(response.body);
        return ApiResponse.error(
          message: jsonResponse['message'] ?? 'Failed to fetch items',
          statusCode: response.statusCode,
        );
      }
    } catch (e) {
      return ApiResponse.error(message: 'Connection error: $e');
    }
  }

  /// Get stock locations for stock tracking
  Future<ApiResponse<List<StockLocation>>> getStockTrackingLocations() async {
    final url = '$baseUrlSync/stock/locations';
    print('=== API: getStockTrackingLocations ===');
    print('URL: $url');

    try {
      final headers = await _getHeaders();
      print('Headers: $headers');

      final response = await http.get(
        Uri.parse(url),
        headers: headers,
      );

      print('Status Code: ${response.statusCode}');
      print('Response Body: ${response.body}');

      if (response.statusCode >= 200 && response.statusCode < 300) {
        final jsonResponse = json.decode(response.body);
        final data = jsonResponse['data'] as List;
        final locations =
            data.map((loc) => StockLocation.fromJson(loc)).toList();

        print('Parsed ${locations.length} locations');
        return ApiResponse.success(
          data: locations,
          message: jsonResponse['message'] ?? 'Success',
        );
      } else {
        final jsonResponse = json.decode(response.body);
        print('ERROR: ${jsonResponse['message']}');
        return ApiResponse.error(
          message: jsonResponse['message'] ?? 'Failed to fetch locations',
          statusCode: response.statusCode,
        );
      }
    } catch (e, stackTrace) {
      print('EXCEPTION: $e');
      print('Stack trace: $stackTrace');
      return ApiResponse.error(message: 'Connection error: $e');
    }
  }

  // ========================================
  // Positions APIs
  // ========================================

  /// Get daily financial positions report
  Future<ApiResponse<PositionsReport>> getPositions({
    required String startDate,
    required String endDate,
    int? stockLocationId,
  }) async {
    try {
      var url =
          '$baseUrlSync/positions?start_date=$startDate&end_date=$endDate';
      if (stockLocationId != null) {
        url += '&stock_location_id=$stockLocationId';
      }

      final response = await http.get(
        Uri.parse(url),
        headers: await _getHeaders(),
      );

      if (response.statusCode >= 200 && response.statusCode < 300) {
        final jsonResponse = json.decode(response.body);
        final data = jsonResponse['data'];
        final report = PositionsReport.fromJson(data);

        return ApiResponse.success(
          data: report,
          message: jsonResponse['message'] ?? 'Success',
        );
      } else {
        final jsonResponse = json.decode(response.body);
        return ApiResponse.error(
          message: jsonResponse['message'] ?? 'Failed to fetch positions',
          statusCode: response.statusCode,
        );
      }
    } catch (e) {
      return ApiResponse.error(message: 'Connection error: $e');
    }
  }

  /// Get position summary for a specific date
  Future<ApiResponse<DailyPosition>> getPositionSummary({
    required String date,
  }) async {
    try {
      final response = await http.get(
        Uri.parse('$baseUrlSync/positions/summary?date=$date'),
        headers: await _getHeaders(),
      );

      if (response.statusCode >= 200 && response.statusCode < 300) {
        final jsonResponse = json.decode(response.body);
        final data = jsonResponse['data'];
        final position = DailyPosition.fromJson(data);

        return ApiResponse.success(
          data: position,
          message: jsonResponse['message'] ?? 'Success',
        );
      } else {
        final jsonResponse = json.decode(response.body);
        return ApiResponse.error(
          message:
              jsonResponse['message'] ?? 'Failed to fetch position summary',
          statusCode: response.statusCode,
        );
      }
    } catch (e) {
      return ApiResponse.error(message: 'Connection error: $e');
    }
  }

  // ============================================================================
  // COMMISSION DASHBOARD (Leruma-specific)
  // ============================================================================

  /// Get full commission dashboard data (Leruma only)
  /// Includes caching for improved performance (60 second TTL)
  Future<ApiResponse<Map<String, dynamic>>> getCommissionDashboard({
    String? startDate,
    String? endDate,
    int? locationId,
    bool forceRefresh = false,
  }) async {
    // Check cache first (if not force refresh)
    if (!forceRefresh &&
        _dashboardCache != null &&
        _dashboardCacheTime != null) {
      final cacheAge =
          DateTime.now().difference(_dashboardCacheTime!).inSeconds;
      if (cacheAge < _cacheTTLSeconds) {
        print('📦 Using cached dashboard data (age: ${cacheAge}s)');
        return ApiResponse.success(
          data: _dashboardCache!,
          message: 'Success (cached)',
        );
      }
    }

    try {
      final queryParams = <String, String>{};
      if (startDate != null) queryParams['start_date'] = startDate;
      if (endDate != null) queryParams['end_date'] = endDate;
      if (locationId != null)
        queryParams['location_id'] = locationId.toString();

      final uri = Uri.parse('$baseUrlSync/dashboard')
          .replace(queryParameters: queryParams.isEmpty ? null : queryParams);

      print('📊 Fetching commission dashboard: $uri');

      final response = await http.get(uri, headers: await _getHeaders());

      print('📥 Dashboard response status: ${response.statusCode}');

      if (response.statusCode >= 200 && response.statusCode < 300) {
        final jsonResponse = json.decode(response.body);
        final data = jsonResponse['data'] as Map<String, dynamic>;

        // Cache the response
        _dashboardCache = data;
        _dashboardCacheTime = DateTime.now();
        print('💾 Dashboard data cached');

        return ApiResponse.success(
          data: data,
          message: jsonResponse['message'] ?? 'Success',
        );
      } else {
        final jsonResponse = json.decode(response.body);
        return ApiResponse.error(
          message: jsonResponse['message'] ?? 'Failed to fetch dashboard',
          statusCode: response.statusCode,
        );
      }
    } catch (e) {
      print('❌ Dashboard error: $e');
      // Return cached data on network error if available
      if (_dashboardCache != null) {
        print('📦 Network error, using cached data');
        return ApiResponse.success(
          data: _dashboardCache!,
          message: 'Success (offline cache)',
        );
      }
      return ApiResponse.error(message: 'Connection error: $e');
    }
  }

  /// Clear dashboard cache (call when user logs out or switches client)
  static void clearDashboardCache() {
    _dashboardCache = null;
    _dashboardCacheTime = null;
    print('🗑️ Dashboard cache cleared');
  }

  /// Get commission progress for all levels (Leruma only)
  Future<ApiResponse<Map<String, dynamic>>> getCommissionProgress({
    String? startDate,
    String? endDate,
    int? locationId,
  }) async {
    try {
      final queryParams = <String, String>{};
      if (startDate != null) queryParams['start_date'] = startDate;
      if (endDate != null) queryParams['end_date'] = endDate;
      if (locationId != null)
        queryParams['location_id'] = locationId.toString();

      final uri = Uri.parse('$baseUrlSync/dashboard/commission')
          .replace(queryParameters: queryParams.isEmpty ? null : queryParams);

      final response = await http.get(uri, headers: await _getHeaders());

      if (response.statusCode >= 200 && response.statusCode < 300) {
        final jsonResponse = json.decode(response.body);
        return ApiResponse.success(
          data: jsonResponse['data'] as Map<String, dynamic>,
          message: jsonResponse['message'] ?? 'Success',
        );
      } else {
        final jsonResponse = json.decode(response.body);
        return ApiResponse.error(
          message:
              jsonResponse['message'] ?? 'Failed to fetch commission progress',
          statusCode: response.statusCode,
        );
      }
    } catch (e) {
      return ApiResponse.error(message: 'Connection error: $e');
    }
  }

  /// Get recent activity for dashboard (Leruma only)
  Future<ApiResponse<List<Map<String, dynamic>>>> getDashboardActivity({
    int? locationId,
    int limit = 20,
  }) async {
    try {
      final queryParams = <String, String>{
        'limit': limit.toString(),
      };
      if (locationId != null)
        queryParams['location_id'] = locationId.toString();

      final uri = Uri.parse('$baseUrlSync/dashboard/activity')
          .replace(queryParameters: queryParams);

      final response = await http.get(uri, headers: await _getHeaders());

      if (response.statusCode >= 200 && response.statusCode < 300) {
        final jsonResponse = json.decode(response.body);
        final List<dynamic> data = jsonResponse['data'] ?? [];
        return ApiResponse.success(
          data: data.map((e) => e as Map<String, dynamic>).toList(),
          message: jsonResponse['message'] ?? 'Success',
        );
      } else {
        final jsonResponse = json.decode(response.body);
        return ApiResponse.error(
          message: jsonResponse['message'] ?? 'Failed to fetch activity',
          statusCode: response.statusCode,
        );
      }
    } catch (e) {
      return ApiResponse.error(message: 'Connection error: $e');
    }
  }

  // =====================================================
  // NFC CUSTOMER CARD ENDPOINTS
  // =====================================================

  /// Get customer by NFC card UID
  Future<ApiResponse<Customer>> getCustomerByCardUid(String cardUid) async {
    try {
      debugPrint('🔍 Looking up customer by card UID: $cardUid');

      final uri = Uri.parse('$baseUrlSync/customer_cards/lookup').replace(
        queryParameters: {'card_uid': cardUid},
      );

      final response = await http.get(uri, headers: await _getHeaders());

      if (response.statusCode >= 200 && response.statusCode < 300) {
        final jsonResponse = json.decode(response.body);

        // Handle nested response: {status, data: {success, data: {...}}}
        var rawData = jsonResponse['data'];
        if (rawData is Map && rawData['data'] != null) {
          // Check if inner success is true
          if (rawData['success'] == true) {
            return ApiResponse.success(
              data: Customer.fromJson(rawData['data']),
              message: jsonResponse['message'] ?? 'Customer found',
            );
          } else {
            return ApiResponse.error(
                message: rawData['message'] ?? 'Card not registered');
          }
        } else if (rawData != null) {
          return ApiResponse.success(
            data: Customer.fromJson(rawData),
            message: jsonResponse['message'] ?? 'Customer found',
          );
        }
        return ApiResponse.error(message: 'Card not registered');
      } else {
        final jsonResponse = json.decode(response.body);
        return ApiResponse.error(
          message: jsonResponse['message'] ?? 'Customer not found',
          statusCode: response.statusCode,
        );
      }
    } catch (e) {
      debugPrint('❌ Error looking up customer by card: $e');
      return ApiResponse.error(message: 'Connection error: $e');
    }
  }

  /// Register a new NFC card for a customer
  Future<ApiResponse<CustomerCard>> registerCustomerCard({
    required int customerId,
    required String cardUid,
    String cardType = 'nfc',
  }) async {
    try {
      debugPrint('📝 Registering card $cardUid for customer $customerId');

      final response = await http.post(
        Uri.parse('$baseUrlSync/customer_cards'),
        headers: await _getHeaders(),
        body: json.encode({
          'customer_id': customerId,
          'card_uid': cardUid,
          'card_type': cardType,
        }),
      );

      if (response.statusCode >= 200 && response.statusCode < 300) {
        final jsonResponse = json.decode(response.body);
        return ApiResponse.success(
          data: CustomerCard.fromJson(jsonResponse['data']),
          message: jsonResponse['message'] ?? 'Card registered successfully',
        );
      } else {
        final jsonResponse = json.decode(response.body);
        return ApiResponse.error(
          message: jsonResponse['message'] ?? 'Failed to register card',
          statusCode: response.statusCode,
        );
      }
    } catch (e) {
      debugPrint('❌ Error registering card: $e');
      return ApiResponse.error(message: 'Connection error: $e');
    }
  }

  /// Unregister/deactivate a customer card
  Future<ApiResponse<void>> unregisterCustomerCard(int cardId) async {
    try {
      debugPrint('🗑️ Unregistering card $cardId');

      final response = await http.delete(
        Uri.parse('$baseUrlSync/customer_cards/$cardId'),
        headers: await _getHeaders(),
      );

      if (response.statusCode >= 200 && response.statusCode < 300) {
        final jsonResponse = json.decode(response.body);
        return ApiResponse.success(
          message: jsonResponse['message'] ?? 'Card unregistered successfully',
        );
      } else {
        final jsonResponse = json.decode(response.body);
        return ApiResponse.error(
          message: jsonResponse['message'] ?? 'Failed to unregister card',
          statusCode: response.statusCode,
        );
      }
    } catch (e) {
      debugPrint('❌ Error unregistering card: $e');
      return ApiResponse.error(message: 'Connection error: $e');
    }
  }

  /// Get all cards for a customer
  Future<ApiResponse<List<CustomerCard>>> getCustomerCards(
      int customerId) async {
    try {
      debugPrint('📋 Getting cards for customer $customerId');

      final uri = Uri.parse('$baseUrlSync/customer_cards').replace(
        queryParameters: {'customer_id': customerId.toString()},
      );

      final response = await http.get(uri, headers: await _getHeaders());

      if (response.statusCode >= 200 && response.statusCode < 300) {
        final jsonResponse = json.decode(response.body);

        // Handle nested response format: {status, data: {success, data: [...]}}
        var rawData = jsonResponse['data'];
        List<dynamic> data = [];

        // Check if data is nested (API_Controller wraps response)
        if (rawData is Map && rawData['data'] != null) {
          rawData = rawData['data'];
        }

        if (rawData is List) {
          data = rawData;
        } else if (rawData is Map) {
          debugPrint('⚠️ getCustomerCards: data is Map, treating as empty');
        }

        debugPrint('📋 Found ${data.length} cards for customer $customerId');

        return ApiResponse.success(
          data: data.map((e) => CustomerCard.fromJson(e)).toList(),
          message: jsonResponse['message'] ?? 'Success',
        );
      } else {
        final jsonResponse = json.decode(response.body);
        return ApiResponse.error(
          message: jsonResponse['message'] ?? 'Failed to get cards',
          statusCode: response.statusCode,
        );
      }
    } catch (e) {
      debugPrint('❌ Error getting customer cards: $e');
      return ApiResponse.error(message: 'Connection error: $e');
    }
  }

  /// Get all registered cards (admin)
  Future<ApiResponse<List<CustomerCard>>> getAllCustomerCards({
    int? locationId,
    int limit = 100,
    int offset = 0,
  }) async {
    try {
      final queryParams = <String, String>{
        'limit': limit.toString(),
        'offset': offset.toString(),
      };
      if (locationId != null)
        queryParams['location_id'] = locationId.toString();

      final uri = Uri.parse('$baseUrlSync/customer_cards/all').replace(
        queryParameters: queryParams,
      );

      final response = await http.get(uri, headers: await _getHeaders());

      if (response.statusCode >= 200 && response.statusCode < 300) {
        final jsonResponse = json.decode(response.body);

        // Handle nested response format: {status, data: {success, data: [...]}}
        var rawData = jsonResponse['data'];
        List<dynamic> data = [];

        // Check if data is nested (API_Controller wraps response)
        if (rawData is Map && rawData['data'] != null) {
          rawData = rawData['data'];
        }

        if (rawData is List) {
          data = rawData;
        } else if (rawData is Map) {
          debugPrint('⚠️ getAllCustomerCards: data is Map, treating as empty');
        }

        return ApiResponse.success(
          data: data.map((e) => CustomerCard.fromJson(e)).toList(),
          message: jsonResponse['message'] ?? 'Success',
        );
      } else {
        final jsonResponse = json.decode(response.body);
        return ApiResponse.error(
          message: jsonResponse['message'] ?? 'Failed to get cards',
          statusCode: response.statusCode,
        );
      }
    } catch (e) {
      debugPrint('❌ Error getting all cards: $e');
      return ApiResponse.error(message: 'Connection error: $e');
    }
  }

  // =====================================================
  // NFC WALLET API METHODS
  // =====================================================

  /// Get NFC card balance
  Future<ApiResponse<NfcCardBalance>> getNfcCardBalance(String cardUid) async {
    try {
      debugPrint('💳 Getting NFC card balance for: $cardUid');

      final uri = Uri.parse('$baseUrlSync/nfc_wallet/balance').replace(
        queryParameters: {'card_uid': cardUid},
      );

      final response = await http.get(uri, headers: await _getHeaders());

      if (response.statusCode >= 200 && response.statusCode < 300) {
        final jsonResponse = json.decode(response.body);
        var rawData = jsonResponse['data'];

        // Handle nested response
        if (rawData is Map &&
            rawData['data'] != null &&
            rawData['success'] == true) {
          return ApiResponse.success(
            data: NfcCardBalance.fromJson(rawData['data']),
            message: 'Success',
          );
        } else if (rawData is Map && rawData['success'] == false) {
          return ApiResponse.error(
              message: rawData['message'] ?? 'Card not found');
        }

        return ApiResponse.error(message: 'Card not found');
      } else {
        return ApiResponse.error(message: 'Failed to get card balance');
      }
    } catch (e) {
      debugPrint('❌ Error getting card balance: $e');
      return ApiResponse.error(message: 'Connection error: $e');
    }
  }

  /// Deposit money to NFC card
  Future<ApiResponse<NfcTransactionResult>> depositToNfcCard({
    required String cardUid,
    required double amount,
    String? description,
    int? locationId,
  }) async {
    try {
      debugPrint('💰 Depositing $amount to card: $cardUid');

      final response = await http.post(
        Uri.parse('$baseUrlSync/nfc_wallet/deposit'),
        headers: await _getHeaders(),
        body: json.encode({
          'card_uid': cardUid,
          'amount': amount,
          'description': description ?? 'Deposit',
          'location_id': locationId,
        }),
      );

      if (response.statusCode >= 200 && response.statusCode < 300) {
        final jsonResponse = json.decode(response.body);
        var rawData = jsonResponse['data'];

        if (rawData is Map &&
            rawData['success'] == true &&
            rawData['data'] != null) {
          return ApiResponse.success(
            data: NfcTransactionResult.fromJson(rawData['data']),
            message: rawData['message'] ?? 'Deposit successful',
          );
        }

        return ApiResponse.error(
            message: rawData?['message'] ?? 'Deposit failed');
      } else {
        final jsonResponse = json.decode(response.body);
        return ApiResponse.error(
            message: jsonResponse['message'] ?? 'Deposit failed');
      }
    } catch (e) {
      debugPrint('❌ Error depositing: $e');
      return ApiResponse.error(message: 'Connection error: $e');
    }
  }

  /// Make payment from NFC card balance
  Future<ApiResponse<NfcTransactionResult>> payWithNfcCard({
    required String cardUid,
    required double amount,
    int? saleId,
    String? description,
    int? locationId,
  }) async {
    try {
      debugPrint('💳 Paying $amount with card: $cardUid');

      final response = await http.post(
        Uri.parse('$baseUrlSync/nfc_wallet/payment'),
        headers: await _getHeaders(),
        body: json.encode({
          'card_uid': cardUid,
          'amount': amount,
          'sale_id': saleId,
          'description': description ?? 'Payment',
          'location_id': locationId,
        }),
      );

      if (response.statusCode >= 200 && response.statusCode < 300) {
        final jsonResponse = json.decode(response.body);
        var rawData = jsonResponse['data'];

        if (rawData is Map &&
            rawData['success'] == true &&
            rawData['data'] != null) {
          return ApiResponse.success(
            data: NfcTransactionResult.fromJson(rawData['data']),
            message: rawData['message'] ?? 'Payment successful',
          );
        } else if (rawData is Map && rawData['success'] == false) {
          // Check for insufficient balance
          if (rawData['data'] != null && rawData['data']['shortage'] != null) {
            final shortage = rawData['data'];
            return ApiResponse.error(
              message:
                  'Insufficient balance. Need ${shortage['required']}, have ${shortage['available']}',
            );
          }
          return ApiResponse.error(
              message: rawData['message'] ?? 'Payment failed');
        }

        return ApiResponse.error(message: 'Payment failed');
      } else {
        final jsonResponse = json.decode(response.body);
        return ApiResponse.error(
            message: jsonResponse['message'] ?? 'Payment failed');
      }
    } catch (e) {
      debugPrint('❌ Error paying: $e');
      return ApiResponse.error(message: 'Connection error: $e');
    }
  }

  /// Confirm credit sale with NFC card
  Future<ApiResponse<NfcConfirmationResult>> confirmCreditSaleWithNfc({
    required String cardUid,
    required double amount,
    int? saleId,
    int? locationId,
  }) async {
    try {
      debugPrint('✅ Confirming credit sale $amount with card: $cardUid');

      final response = await http.post(
        Uri.parse('$baseUrlSync/nfc_wallet/confirm_credit'),
        headers: await _getHeaders(),
        body: json.encode({
          'card_uid': cardUid,
          'amount': amount,
          'sale_id': saleId,
          'location_id': locationId,
        }),
      );

      if (response.statusCode >= 200 && response.statusCode < 300) {
        final jsonResponse = json.decode(response.body);
        var rawData = jsonResponse['data'];

        if (rawData is Map &&
            rawData['success'] == true &&
            rawData['data'] != null) {
          return ApiResponse.success(
            data: NfcConfirmationResult.fromJson(rawData['data']),
            message: rawData['message'] ?? 'Credit sale confirmed',
          );
        }

        return ApiResponse.error(
            message: rawData?['message'] ?? 'Confirmation failed');
      } else {
        final jsonResponse = json.decode(response.body);
        return ApiResponse.error(
            message: jsonResponse['message'] ?? 'Confirmation failed');
      }
    } catch (e) {
      debugPrint('❌ Error confirming credit: $e');
      return ApiResponse.error(message: 'Connection error: $e');
    }
  }

  /// Confirm payment with NFC card
  Future<ApiResponse<NfcConfirmationResult>> confirmPaymentWithNfc({
    required String cardUid,
    required double amount,
    int? paymentId,
    int? locationId,
  }) async {
    try {
      debugPrint('✅ Confirming payment $amount with card: $cardUid');

      final response = await http.post(
        Uri.parse('$baseUrlSync/nfc_wallet/confirm_payment'),
        headers: await _getHeaders(),
        body: json.encode({
          'card_uid': cardUid,
          'amount': amount,
          'payment_id': paymentId,
          'location_id': locationId,
        }),
      );

      if (response.statusCode >= 200 && response.statusCode < 300) {
        final jsonResponse = json.decode(response.body);
        var rawData = jsonResponse['data'];

        if (rawData is Map &&
            rawData['success'] == true &&
            rawData['data'] != null) {
          return ApiResponse.success(
            data: NfcConfirmationResult.fromJson(rawData['data']),
            message: rawData['message'] ?? 'Payment confirmed',
          );
        }

        return ApiResponse.error(
            message: rawData?['message'] ?? 'Confirmation failed');
      } else {
        final jsonResponse = json.decode(response.body);
        return ApiResponse.error(
            message: jsonResponse['message'] ?? 'Confirmation failed');
      }
    } catch (e) {
      debugPrint('❌ Error confirming payment: $e');
      return ApiResponse.error(message: 'Connection error: $e');
    }
  }

  /// Get NFC card statement
  Future<ApiResponse<NfcStatement>> getNfcStatement({
    required String cardUid,
    String? startDate,
    String? endDate,
    int limit = 100,
    int offset = 0,
  }) async {
    try {
      debugPrint('📊 Getting NFC statement for: $cardUid');

      final queryParams = <String, String>{
        'card_uid': cardUid,
        'limit': limit.toString(),
        'offset': offset.toString(),
      };
      if (startDate != null) queryParams['start_date'] = startDate;
      if (endDate != null) queryParams['end_date'] = endDate;

      final uri = Uri.parse('$baseUrlSync/nfc_wallet/statement').replace(
        queryParameters: queryParams,
      );

      final response = await http.get(uri, headers: await _getHeaders());

      if (response.statusCode >= 200 && response.statusCode < 300) {
        final jsonResponse = json.decode(response.body);
        var rawData = jsonResponse['data'];

        if (rawData is Map &&
            rawData['success'] == true &&
            rawData['data'] != null) {
          return ApiResponse.success(
            data: NfcStatement.fromJson(rawData['data']),
            message: 'Success',
          );
        }

        return ApiResponse.error(
            message: rawData?['message'] ?? 'Failed to get statement');
      } else {
        return ApiResponse.error(message: 'Failed to get statement');
      }
    } catch (e) {
      debugPrint('❌ Error getting statement: $e');
      return ApiResponse.error(message: 'Connection error: $e');
    }
  }

  /// Get NFC confirmations report
  Future<ApiResponse<List<NfcConfirmation>>> getNfcConfirmations({
    String? startDate,
    String? endDate,
    String? type,
    int? customerId,
    int? employeeId,
    int? locationId,
    int limit = 100,
    int offset = 0,
  }) async {
    try {
      debugPrint('📋 Getting NFC confirmations');

      final queryParams = <String, String>{
        'limit': limit.toString(),
        'offset': offset.toString(),
      };
      if (startDate != null) queryParams['start_date'] = startDate;
      if (endDate != null) queryParams['end_date'] = endDate;
      if (type != null) queryParams['type'] = type;
      if (customerId != null)
        queryParams['customer_id'] = customerId.toString();
      if (employeeId != null)
        queryParams['employee_id'] = employeeId.toString();
      if (locationId != null)
        queryParams['location_id'] = locationId.toString();

      final uri = Uri.parse('$baseUrlSync/nfc_wallet/confirmations').replace(
        queryParameters: queryParams,
      );

      final response = await http.get(uri, headers: await _getHeaders());

      if (response.statusCode >= 200 && response.statusCode < 300) {
        final jsonResponse = json.decode(response.body);
        var rawData = jsonResponse['data'];

        if (rawData is Map &&
            rawData['success'] == true &&
            rawData['data'] != null) {
          final confirmationsData =
              rawData['data']['confirmations'] as List<dynamic>? ?? [];
          return ApiResponse.success(
            data: confirmationsData
                .map((e) => NfcConfirmation.fromJson(e))
                .toList(),
            message: 'Success',
          );
        }

        return ApiResponse.error(message: 'Failed to get confirmations');
      } else {
        return ApiResponse.error(message: 'Failed to get confirmations');
      }
    } catch (e) {
      debugPrint('❌ Error getting confirmations: $e');
      return ApiResponse.error(message: 'Connection error: $e');
    }
  }

  /// Update customer NFC settings
  Future<ApiResponse<void>> updateCustomerNfcSettings({
    required int customerId,
    bool? nfcConfirmRequired,
    bool? nfcPaymentEnabled,
  }) async {
    try {
      debugPrint('⚙️ Updating NFC settings for customer: $customerId');

      final response = await http.post(
        Uri.parse('$baseUrlSync/nfc_wallet/customer_settings'),
        headers: await _getHeaders(),
        body: json.encode({
          'customer_id': customerId,
          if (nfcConfirmRequired != null)
            'nfc_confirm_required': nfcConfirmRequired,
          if (nfcPaymentEnabled != null)
            'nfc_payment_enabled': nfcPaymentEnabled,
        }),
      );

      if (response.statusCode >= 200 && response.statusCode < 300) {
        final jsonResponse = json.decode(response.body);
        var rawData = jsonResponse['data'];

        if (rawData is Map && rawData['success'] == true) {
          return ApiResponse.success(message: 'Settings updated');
        }

        return ApiResponse.error(
            message: rawData?['message'] ?? 'Failed to update settings');
      } else {
        final jsonResponse = json.decode(response.body);
        return ApiResponse.error(
            message: jsonResponse['message'] ?? 'Failed to update settings');
      }
    } catch (e) {
      debugPrint('❌ Error updating settings: $e');
      return ApiResponse.error(message: 'Connection error: $e');
    }
  }

  /// Get customer NFC settings
  Future<ApiResponse<NfcCustomerSettings>> getCustomerNfcSettings(
      int customerId) async {
    try {
      debugPrint('⚙️ Getting NFC settings for customer: $customerId');

      final uri =
          Uri.parse('$baseUrlSync/nfc_wallet/get_customer_settings').replace(
        queryParameters: {'customer_id': customerId.toString()},
      );

      final response = await http.get(uri, headers: await _getHeaders());

      if (response.statusCode >= 200 && response.statusCode < 300) {
        final jsonResponse = json.decode(response.body);
        var rawData = jsonResponse['data'];

        if (rawData is Map &&
            rawData['success'] == true &&
            rawData['data'] != null) {
          return ApiResponse.success(
            data: NfcCustomerSettings.fromJson(rawData['data']),
            message: 'Success',
          );
        }

        return ApiResponse.error(
            message: rawData?['message'] ?? 'Customer not found');
      } else {
        return ApiResponse.error(message: 'Failed to get settings');
      }
    } catch (e) {
      debugPrint('❌ Error getting settings: $e');
      return ApiResponse.error(message: 'Connection error: $e');
    }
  }

  // ============ SHOPS ENDPOINTS (SADA only) ============

  /// Get all shops with optional filters
  Future<ApiResponse<List<Shop>>> getShops({
    int? customerId,
    String? search,
    int limit = 50,
    int offset = 0,
  }) async {
    try {
      final queryParams = {
        'limit': limit.toString(),
        'offset': offset.toString(),
        if (customerId != null) 'customer_id': customerId.toString(),
        if (search != null) 'search': search,
      };

      final uri = Uri.parse('$baseUrlSync/shops').replace(
        queryParameters: queryParams,
      );

      final response = await http.get(uri, headers: await _getHeaders());

      if (response.statusCode >= 200 && response.statusCode < 300) {
        final jsonResponse = json.decode(response.body);
        final data = jsonResponse['data'];
        final shops =
            (data['shops'] as List).map((item) => Shop.fromJson(item)).toList();

        return ApiResponse.success(
          data: shops,
          message: jsonResponse['message'],
        );
      } else {
        final jsonResponse = json.decode(response.body);
        return ApiResponse.error(
          message: jsonResponse['message'] ?? 'Failed to fetch shops',
          statusCode: response.statusCode,
        );
      }
    } catch (e) {
      return ApiResponse.error(message: 'Connection error: $e');
    }
  }

  /// Get single shop by ID
  Future<ApiResponse<Shop>> getShop(int id) async {
    try {
      final response = await http.get(
        Uri.parse('$baseUrlSync/shops/show/$id'),
        headers: await _getHeaders(),
      );

      return _handleResponse<Shop>(
        response,
        (data) => Shop.fromJson(data),
      );
    } catch (e) {
      return ApiResponse.error(message: 'Connection error: $e');
    }
  }

  /// Get shops by customer
  Future<ApiResponse<List<Shop>>> getShopsByCustomer(int customerId) async {
    try {
      final response = await http.get(
        Uri.parse('$baseUrlSync/shops/by_customer/$customerId'),
        headers: await _getHeaders(),
      );

      if (response.statusCode >= 200 && response.statusCode < 300) {
        final jsonResponse = json.decode(response.body);
        final data = jsonResponse['data'];
        final shops =
            (data['shops'] as List).map((item) => Shop.fromJson(item)).toList();

        return ApiResponse.success(
          data: shops,
          message: jsonResponse['message'],
        );
      } else {
        final jsonResponse = json.decode(response.body);
        return ApiResponse.error(
          message: jsonResponse['message'] ?? 'Failed to fetch customer shops',
          statusCode: response.statusCode,
        );
      }
    } catch (e) {
      return ApiResponse.error(message: 'Connection error: $e');
    }
  }

  /// Create shop with GPS coordinates
  Future<ApiResponse<Shop>> createShop(ShopFormData formData) async {
    try {
      final response = await http.post(
        Uri.parse('$baseUrlSync/shops/create'),
        headers: await _getHeaders(),
        body: json.encode(formData.toJson()),
      );

      return _handleResponse<Shop>(
        response,
        (data) => Shop.fromJson(data),
      );
    } catch (e) {
      return ApiResponse.error(message: 'Connection error: $e');
    }
  }

  /// Update shop
  Future<ApiResponse<Shop>> updateShop(int id, ShopFormData formData) async {
    try {
      final response = await http.post(
        Uri.parse('$baseUrlSync/shops/update/$id'),
        headers: await _getHeaders(),
        body: json.encode(formData.toJson()),
      );

      return _handleResponse<Shop>(
        response,
        (data) => Shop.fromJson(data),
      );
    } catch (e) {
      return ApiResponse.error(message: 'Connection error: $e');
    }
  }

  /// Delete shop
  Future<ApiResponse<void>> deleteShop(int id) async {
    try {
      final response = await http.post(
        Uri.parse('$baseUrlSync/shops/delete/$id'),
        headers: await _getHeaders(),
      );

      return _handleResponse<void>(response, null);
    } catch (e) {
      return ApiResponse.error(message: 'Connection error: $e');
    }
  }

  /// Get service history for a shop
  Future<ApiResponse<List<ServiceHistory>>> getServiceHistory(int shopId,
      {int limit = 20, int offset = 0}) async {
    try {
      final response = await http.get(
        Uri.parse(
            '$baseUrlSync/shops/service_history/$shopId?limit=$limit&offset=$offset'),
        headers: await _getHeaders(),
      );

      return _handleResponse<List<ServiceHistory>>(
        response,
        (data) {
          final salesList = data['sales'] as List<dynamic>;
          return salesList
              .map((item) =>
                  ServiceHistory.fromJson(item as Map<String, dynamic>))
              .toList();
        },
      );
    } catch (e) {
      return ApiResponse.error(message: 'Connection error: $e');
    }
  }

  // ==================== CUSTOMER DISCOUNT REQUESTS API (SADA only) ====================

  /// Get list of discount requests
  Future<ApiResponse<DiscountRequestListResponse>> getDiscountRequests({
    String? status,
    int? customerId,
    String? search,
    int limit = 25,
    int offset = 0,
  }) async {
    try {
      final queryParams = <String, String>{
        'limit': limit.toString(),
        'offset': offset.toString(),
      };
      if (status != null) queryParams['status'] = status;
      if (customerId != null)
        queryParams['customer_id'] = customerId.toString();
      if (search != null && search.isNotEmpty) queryParams['search'] = search;

      final uri = Uri.parse('$baseUrlSync/discount_requests')
          .replace(queryParameters: queryParams);
      final response = await http.get(uri, headers: await _getHeaders());

      return _handleResponse<DiscountRequestListResponse>(
        response,
        (data) => DiscountRequestListResponse.fromJson(data),
      );
    } catch (e) {
      return ApiResponse.error(message: 'Connection error: $e');
    }
  }

  /// Get single discount request
  Future<ApiResponse<DiscountRequest>> getDiscountRequest(int id) async {
    try {
      final response = await http.get(
        Uri.parse('$baseUrlSync/discount_requests/$id'),
        headers: await _getHeaders(),
      );

      return _handleResponse<DiscountRequest>(
        response,
        (data) => DiscountRequest.fromJson(data),
      );
    } catch (e) {
      return ApiResponse.error(message: 'Connection error: $e');
    }
  }

  /// Get pending count for badge
  Future<ApiResponse<int>> getDiscountRequestsPendingCount() async {
    try {
      final response = await http.get(
        Uri.parse('$baseUrlSync/discount_requests/pending_count'),
        headers: await _getHeaders(),
      );

      return _handleResponse<int>(
        response,
        (data) => data['pending_count'] is int
            ? data['pending_count']
            : int.tryParse(data['pending_count']?.toString() ?? '') ?? 0,
      );
    } catch (e) {
      return ApiResponse.error(message: 'Connection error: $e');
    }
  }

  /// Get item prices for discount validation
  Future<ApiResponse<ItemPricesResponse>> getItemPrices(int itemId) async {
    try {
      final response = await http.get(
        Uri.parse('$baseUrlSync/discount_requests/item_prices/$itemId'),
        headers: await _getHeaders(),
      );

      return _handleResponse<ItemPricesResponse>(
        response,
        (data) => ItemPricesResponse.fromJson(data),
      );
    } catch (e) {
      return ApiResponse.error(message: 'Connection error: $e');
    }
  }

  /// Check if customer has approved discount for an item
  Future<ApiResponse<CheckApprovedDiscountResponse>> checkApprovedDiscount({
    required int customerId,
    required int itemId,
  }) async {
    try {
      final uri =
          Uri.parse('$baseUrlSync/discount_requests/check_approved').replace(
        queryParameters: {
          'customer_id': customerId.toString(),
          'item_id': itemId.toString(),
        },
      );

      final response = await http.get(uri, headers: await _getHeaders());

      return _handleResponse<CheckApprovedDiscountResponse>(
        response,
        (data) => CheckApprovedDiscountResponse.fromJson(data),
      );
    } catch (e) {
      return ApiResponse.error(message: 'Connection error: $e');
    }
  }

  /// Create a new discount request
  Future<ApiResponse<void>> createDiscountRequest({
    required int customerId,
    required int itemId,
    required double quantity,
    required double discount,
    int discountType = 1,
    String? notes,
  }) async {
    try {
      final response = await http.post(
        Uri.parse('$baseUrlSync/discount_requests/create'),
        headers: await _getHeaders(),
        body: json.encode({
          'customer_id': customerId,
          'item_id': itemId,
          'quantity': quantity,
          'discount': discount,
          'discount_type': discountType,
          if (notes != null) 'notes': notes,
        }),
      );

      return _handleResponse<void>(response, null);
    } catch (e) {
      return ApiResponse.error(message: 'Connection error: $e');
    }
  }

  /// Update a pending discount request
  Future<ApiResponse<void>> updateDiscountRequest({
    required int id,
    required double quantity,
    required double discount,
    String? notes,
  }) async {
    try {
      final response = await http.post(
        Uri.parse('$baseUrlSync/discount_requests/update/$id'),
        headers: await _getHeaders(),
        body: json.encode({
          'quantity': quantity,
          'discount': discount,
          if (notes != null) 'notes': notes,
        }),
      );

      return _handleResponse<void>(response, null);
    } catch (e) {
      return ApiResponse.error(message: 'Connection error: $e');
    }
  }

  /// Approve a discount request
  Future<ApiResponse<void>> approveDiscountRequest(int id) async {
    try {
      final response = await http.post(
        Uri.parse('$baseUrlSync/discount_requests/approve/$id'),
        headers: await _getHeaders(),
      );

      return _handleResponse<void>(response, null);
    } catch (e) {
      return ApiResponse.error(message: 'Connection error: $e');
    }
  }

  /// Reject a discount request
  Future<ApiResponse<void>> rejectDiscountRequest(int id) async {
    try {
      final response = await http.post(
        Uri.parse('$baseUrlSync/discount_requests/reject/$id'),
        headers: await _getHeaders(),
      );

      return _handleResponse<void>(response, null);
    } catch (e) {
      return ApiResponse.error(message: 'Connection error: $e');
    }
  }

  /// Delete a discount request
  Future<ApiResponse<void>> deleteDiscountRequest(int id) async {
    try {
      final response = await http.delete(
        Uri.parse('$baseUrlSync/discount_requests/delete/$id'),
        headers: await _getHeaders(),
      );

      return _handleResponse<void>(response, null);
    } catch (e) {
      return ApiResponse.error(message: 'Connection error: $e');
    }
  }

  // ============================================================================
  // PUSH NOTIFICATIONS
  // Backend: application/controllers/api/Notifications.php
  // ============================================================================

  /// The notification centre behind the bell.
  Future<ApiResponse<NotificationListResponse>> getNotifications({
    int limit = 50,
    int offset = 0,
  }) async {
    try {
      final uri = Uri.parse('$baseUrlSync/notifications').replace(
        queryParameters: {'limit': '$limit', 'offset': '$offset'},
      );
      final response = await http.get(uri, headers: await _getHeaders());

      return _handleResponse<NotificationListResponse>(
        response,
        (data) => NotificationListResponse.fromJson(data),
      );
    } catch (e) {
      return ApiResponse.error(message: 'Connection error: $e');
    }
  }

  /// Just the badge number -- its own endpoint so refreshing the badge does
  /// not pull the whole list.
  Future<ApiResponse<int>> getUnreadNotificationCount() async {
    try {
      final response = await http.get(
        Uri.parse('$baseUrlSync/notifications/unread_count'),
        headers: await _getHeaders(),
      );

      return _handleResponse<int>(
        response,
        (data) => data['unread_count'] is int
            ? data['unread_count']
            : int.tryParse('${data['unread_count']}') ?? 0,
      );
    } catch (e) {
      return ApiResponse.error(message: 'Connection error: $e');
    }
  }

  Future<ApiResponse<int>> markNotificationRead(int id) async {
    try {
      final response = await http.post(
        Uri.parse('$baseUrlSync/notifications/read/$id'),
        headers: await _getHeaders(),
      );

      return _handleResponse<int>(
        response,
        (data) => data['unread_count'] is int
            ? data['unread_count']
            : int.tryParse('${data['unread_count']}') ?? 0,
      );
    } catch (e) {
      return ApiResponse.error(message: 'Connection error: $e');
    }
  }

  Future<ApiResponse<void>> markAllNotificationsRead() async {
    try {
      final response = await http.post(
        Uri.parse('$baseUrlSync/notifications/read_all'),
        headers: await _getHeaders(),
      );

      return _handleResponse<void>(response, null);
    } catch (e) {
      return ApiResponse.error(message: 'Connection error: $e');
    }
  }

  /// Notifications for every account LINKED to the one currently signed in
  /// (see Linked Accounts) -- the active token only ever sees its own
  /// tenant/person, so without this a linked business's notifications (e.g.
  /// an approval request waiting there) were invisible until switching to
  /// it. Read-only aggregation; the active session is never touched.
  Future<ApiResponse<LinkedNotificationSummary>> getLinkedNotificationSummary({
    int limit = 20,
  }) async {
    try {
      final uri = Uri.parse('$baseUrlSync/notifications/linked_summary')
          .replace(queryParameters: {'limit': '$limit'});
      final response = await http.get(uri, headers: await _getHeaders());

      return _handleResponse<LinkedNotificationSummary>(
        response,
        (data) => LinkedNotificationSummary.fromJson(data),
      );
    } catch (e) {
      return ApiResponse.error(message: 'Connection error: $e');
    }
  }

  /// Mark one linked account's notification read without switching to it.
  /// The server re-verifies the link itself, so personId cannot be used to
  /// reach an unrelated account.
  Future<ApiResponse<int>> markLinkedNotificationRead(
      int id, int personId) async {
    try {
      final response = await http.post(
        Uri.parse('$baseUrlSync/notifications/linked_read/$id'),
        headers: await _getHeaders(),
        body: json.encode({'person_id': personId}),
      );

      return _handleResponse<int>(
        response,
        (data) => data['unread_count'] is int
            ? data['unread_count']
            : int.tryParse('${data['unread_count']}') ?? 0,
      );
    } catch (e) {
      return ApiResponse.error(message: 'Connection error: $e');
    }
  }

  /// Tell the server this device may receive push.
  ///
  /// The token identifies a handset, not a person, so the server moves it to
  /// whoever is signed in now -- which is why this is called after every
  /// login and not once at install.
  Future<ApiResponse<void>> registerDevice({
    required String token,
    required String platform,
    String? appVersion,
  }) async {
    try {
      final response = await http.post(
        Uri.parse('$baseUrlSync/notifications/register'),
        headers: await _getHeaders(),
        body: json.encode({
          'token': token,
          'platform': platform,
          if (appVersion != null) 'app_version': appVersion,
        }),
      );

      return _handleResponse<void>(response, null);
    } catch (e) {
      return ApiResponse.error(message: 'Connection error: $e');
    }
  }

  /// Called on logout so the next person on this handset does not receive
  /// the previous user's notifications.
  Future<ApiResponse<void>> unregisterDevice(String token) async {
    try {
      final response = await http.post(
        Uri.parse('$baseUrlSync/notifications/unregister'),
        headers: await _getHeaders(),
        body: json.encode({'token': token}),
      );

      return _handleResponse<void>(response, null);
    } catch (e) {
      return ApiResponse.error(message: 'Connection error: $e');
    }
  }

  // ============================================================================
  // ITEM APPROVALS (items add/edit/inventory awaiting an approver)
  // Backend: application/controllers/api/Item_approvals.php
  // ============================================================================

  /// Pending item change requests. The endpoint returns pending rows only
  /// (Item_change_request::get_pending), oldest first, and takes no filter or
  /// pagination params -- so there is deliberately nothing to pass here.
  Future<ApiResponse<ItemApprovalListResponse>> getItemApprovals() async {
    try {
      final response = await http.get(
        Uri.parse('$baseUrlSync/item_approvals'),
        headers: await _getHeaders(),
      );

      return _handleResponse<ItemApprovalListResponse>(
        response,
        (data) => ItemApprovalListResponse.fromJson(data),
      );
    } catch (e) {
      return ApiResponse.error(message: 'Connection error: $e');
    }
  }

  /// One request, with the before/after diffs the list response omits.
  Future<ApiResponse<ItemApproval>> getItemApproval(int id) async {
    try {
      final response = await http.get(
        Uri.parse('$baseUrlSync/item_approvals/$id'),
        headers: await _getHeaders(),
      );

      return _handleResponse<ItemApproval>(
        response,
        (data) => ItemApproval.fromJson(data),
      );
    } catch (e) {
      return ApiResponse.error(message: 'Connection error: $e');
    }
  }

  /// Pending count for the menu badge.
  Future<ApiResponse<int>> getItemApprovalsPendingCount() async {
    try {
      final response = await http.get(
        Uri.parse('$baseUrlSync/item_approvals/pending_count'),
        headers: await _getHeaders(),
      );

      return _handleResponse<int>(
        response,
        (data) => data['pending_count'] is int
            ? data['pending_count']
            : int.tryParse(data['pending_count']?.toString() ?? '') ?? 0,
      );
    } catch (e) {
      return ApiResponse.error(message: 'Connection error: $e');
    }
  }

  /// Approve a request -- replays the staged change for real.
  ///
  /// 422 when the request is no longer pending (someone else already acted on
  /// it), 500 when replaying fails because the change went stale, e.g. the
  /// item number was taken in the meantime. Both arrive as response.message.
  Future<ApiResponse<void>> approveItemApproval(int id) async {
    try {
      final response = await http.post(
        Uri.parse('$baseUrlSync/item_approvals/approve/$id'),
        headers: await _getHeaders(),
      );

      return _handleResponse<void>(response, null);
    } catch (e) {
      return ApiResponse.error(message: 'Connection error: $e');
    }
  }

  /// Reject a request. `reason` is optional server-side and stored on the row.
  Future<ApiResponse<void>> rejectItemApproval(int id, {String? reason}) async {
    try {
      final response = await http.post(
        Uri.parse('$baseUrlSync/item_approvals/reject/$id'),
        headers: await _getHeaders(),
        body: json.encode(
            {if (reason != null && reason.isNotEmpty) 'reason': reason}),
      );

      return _handleResponse<void>(response, null);
    } catch (e) {
      return ApiResponse.error(message: 'Connection error: $e');
    }
  }

  /// Approve several requests in one call. Requires items_bulk_approve --
  /// a separate grant from approveItemApproval's items_approve, see
  /// PermissionIds.itemsApproveBulk. Each id is processed independently
  /// server-side, so a 200 here can still carry per-id failures in the
  /// response -- check BulkResult.results, not just isSuccess.
  Future<ApiResponse<BulkResult>> approveItemApprovalsBulk(
      List<int> ids) async {
    try {
      final response = await http.post(
        Uri.parse('$baseUrlSync/item_approvals/approve_bulk'),
        headers: await _getHeaders(),
        body: json.encode({'ids': ids}),
      );

      return _handleResponse<BulkResult>(
        response,
        (data) => BulkResult.fromJson(data),
      );
    } catch (e) {
      return ApiResponse.error(message: 'Connection error: $e');
    }
  }

  /// Reject several requests in one call. Same items_bulk_approve gate and
  /// per-id-failure semantics as approveItemApprovalsBulk.
  Future<ApiResponse<BulkResult>> rejectItemApprovalsBulk(
    List<int> ids, {
    String? reason,
  }) async {
    try {
      final response = await http.post(
        Uri.parse('$baseUrlSync/item_approvals/reject_bulk'),
        headers: await _getHeaders(),
        body: json.encode({
          'ids': ids,
          if (reason != null && reason.isNotEmpty) 'reason': reason,
        }),
      );

      return _handleResponse<BulkResult>(
        response,
        (data) => BulkResult.fromJson(data),
      );
    } catch (e) {
      return ApiResponse.error(message: 'Connection error: $e');
    }
  }

  // ============================================================================
  // CREDIT SALE APPROVALS (credit sales awaiting an approver)
  // Backend: application/controllers/api/Credit_approvals.php
  // Opt-in per tenant ("require approval for credit sales"); sales/create
  // already returns pending_approval on the sale it just created -- these
  // endpoints are only for the approver's queue.
  // ============================================================================

  /// Pending count for the menu badge. Only non-null when this user holds
  /// sales_approve_credit -- the endpoint 403s otherwise, same contract as
  /// getItemApprovalsPendingCount.
  Future<ApiResponse<int>> getCreditSalesPendingCount() async {
    try {
      final response = await http.get(
        Uri.parse('$baseUrlSync/credit_approvals/pending_count'),
        headers: await _getHeaders(),
      );

      return _handleResponse<int>(
        response,
        (data) => data['credit_sales'] is int
            ? data['credit_sales']
            : int.tryParse(data['credit_sales']?.toString() ?? '') ?? 0,
      );
    } catch (e) {
      return ApiResponse.error(message: 'Connection error: $e');
    }
  }

  /// Credit sales waiting for approval. The response already carries
  /// everything there is to show (customer, amount, items, comment) -- no
  /// separate per-row detail call, unlike item approvals' diffs.
  Future<ApiResponse<List<CreditSaleApproval>>> getPendingCreditSales() async {
    try {
      final response = await http.get(
        Uri.parse('$baseUrlSync/credit_approvals/sales'),
        headers: await _getHeaders(),
      );

      return _handleResponse<List<CreditSaleApproval>>(
        response,
        (data) => ((data['sales'] as List?) ?? [])
            .map((r) => CreditSaleApproval.fromJson(r as Map<String, dynamic>))
            .toList(),
      );
    } catch (e) {
      return ApiResponse.error(message: 'Connection error: $e');
    }
  }

  /// Approve one or more pending credit sales -- posts them for real (stock
  /// already left at creation time, this just lifts PENDING_APPROVAL).
  Future<ApiResponse<Map<String, dynamic>>> approveCreditSales(
      List<int> saleIds) async {
    try {
      final response = await http.post(
        Uri.parse('$baseUrlSync/credit_approvals/sales_approve'),
        headers: await _getHeaders(),
        body: json.encode({'ids': saleIds}),
      );

      return _handleResponse<Map<String, dynamic>>(response, (data) => data);
    } catch (e) {
      return ApiResponse.error(message: 'Connection error: $e');
    }
  }

  /// Reject one or more pending credit sales. The server returns the stock
  /// that was deducted at creation time; `reason` is optional and applied to
  /// every id in the batch.
  Future<ApiResponse<Map<String, dynamic>>> rejectCreditSales(
    List<int> saleIds, {
    String? reason,
  }) async {
    try {
      final response = await http.post(
        Uri.parse('$baseUrlSync/credit_approvals/sales_reject'),
        headers: await _getHeaders(),
        body: json.encode({
          'ids': saleIds,
          if (reason != null && reason.isNotEmpty) 'reason': reason,
        }),
      );

      return _handleResponse<Map<String, dynamic>>(response, (data) => data);
    } catch (e) {
      return ApiResponse.error(message: 'Connection error: $e');
    }
  }

  // ============================================================================
  // DEBT PAYMENT APPROVALS (customer debt/credit payments awaiting an approver)
  // Backend: application/controllers/api/Credit_approvals.php
  // Opt-in per tenant ("require approval for debt payments");
  // credits/add_payment already returns pending_approval on the payment it
  // just queued -- these endpoints are only for the approver's queue.
  // ============================================================================

  /// Pending count for the menu badge. Only non-null when this user holds
  /// credits_approve_payment -- same contract as getCreditSalesPendingCount.
  Future<ApiResponse<int>> getDebtPaymentsPendingCount() async {
    try {
      final response = await http.get(
        Uri.parse('$baseUrlSync/credit_approvals/pending_count'),
        headers: await _getHeaders(),
      );

      return _handleResponse<int>(
        response,
        (data) => data['debt_payments'] is int
            ? data['debt_payments']
            : int.tryParse(data['debt_payments']?.toString() ?? '') ?? 0,
      );
    } catch (e) {
      return ApiResponse.error(message: 'Connection error: $e');
    }
  }

  /// Debt payments waiting for approval. Same "the row already has
  /// everything" shape as getPendingCreditSales -- no separate detail call.
  Future<ApiResponse<List<DebtPaymentApproval>>>
      getPendingDebtPayments() async {
    try {
      final response = await http.get(
        Uri.parse('$baseUrlSync/credit_approvals/payments'),
        headers: await _getHeaders(),
      );

      return _handleResponse<List<DebtPaymentApproval>>(
        response,
        (data) => ((data['payments'] as List?) ?? [])
            .map((r) => DebtPaymentApproval.fromJson(r as Map<String, dynamic>))
            .toList(),
      );
    } catch (e) {
      return ApiResponse.error(message: 'Connection error: $e');
    }
  }

  /// Approve one or more pending debt payments -- replays them for real and
  /// (server-side) sends the customer a thank-you SMS.
  Future<ApiResponse<Map<String, dynamic>>> approveDebtPayments(
      List<int> ids) async {
    try {
      final response = await http.post(
        Uri.parse('$baseUrlSync/credit_approvals/payments_approve'),
        headers: await _getHeaders(),
        body: json.encode({'ids': ids}),
      );

      return _handleResponse<Map<String, dynamic>>(response, (data) => data);
    } catch (e) {
      return ApiResponse.error(message: 'Connection error: $e');
    }
  }

  /// Reject one or more pending debt payments. `reason` is optional and
  /// applied to every id in the batch.
  Future<ApiResponse<Map<String, dynamic>>> rejectDebtPayments(
    List<int> ids, {
    String? reason,
  }) async {
    try {
      final response = await http.post(
        Uri.parse('$baseUrlSync/credit_approvals/payments_reject'),
        headers: await _getHeaders(),
        body: json.encode({
          'ids': ids,
          if (reason != null && reason.isNotEmpty) 'reason': reason,
        }),
      );

      return _handleResponse<Map<String, dynamic>>(response, (data) => data);
    } catch (e) {
      return ApiResponse.error(message: 'Connection error: $e');
    }
  }

  // ============================================================================
  // RECEIVING APPROVALS (receivings queued by the tenant's opt-in "require
  // approval for receivings" setting, awaiting an approver)
  // Backend: application/controllers/api/Receiving_approvals.php
  // Unlike credit sales/debt payments, nothing has been applied yet here --
  // stock only moves once an approver acts (see Receiving_change_lib).
  // ============================================================================

  /// Pending count for the menu badge. Only non-null when this user holds
  /// receivings_approve -- same contract as getCreditSalesPendingCount.
  Future<ApiResponse<int>> getReceivingApprovalsPendingCount() async {
    try {
      final response = await http.get(
        Uri.parse('$baseUrlSync/receiving_approvals/pending_count'),
        headers: await _getHeaders(),
      );

      return _handleResponse<int>(
        response,
        (data) => data['pending_count'] is int
            ? data['pending_count']
            : int.tryParse(data['pending_count']?.toString() ?? '') ?? 0,
      );
    } catch (e) {
      return ApiResponse.error(message: 'Connection error: $e');
    }
  }

  /// Receivings waiting for approval. The response already carries every
  /// line item -- no separate per-row detail call.
  Future<ApiResponse<List<ReceivingApproval>>>
      getPendingReceivingApprovals() async {
    try {
      final response = await http.get(
        Uri.parse('$baseUrlSync/receiving_approvals'),
        headers: await _getHeaders(),
      );

      return _handleResponse<List<ReceivingApproval>>(
        response,
        (data) => ((data['requests'] as List?) ?? [])
            .map((r) => ReceivingApproval.fromJson(r as Map<String, dynamic>))
            .toList(),
      );
    } catch (e) {
      return ApiResponse.error(message: 'Connection error: $e');
    }
  }

  /// Approve a single pending receiving -- this is what actually updates
  /// stock; nothing happened at submission time.
  Future<ApiResponse<Map<String, dynamic>>> approveReceiving(
      int requestId) async {
    try {
      final response = await http.post(
        Uri.parse('$baseUrlSync/receiving_approvals/approve/$requestId'),
        headers: await _getHeaders(),
      );

      return _handleResponse<Map<String, dynamic>>(response, (data) => data);
    } catch (e) {
      return ApiResponse.error(message: 'Connection error: $e');
    }
  }

  /// Reject a single pending receiving. `reason` is optional.
  Future<ApiResponse<Map<String, dynamic>>> rejectReceiving(
    int requestId, {
    String? reason,
  }) async {
    try {
      final response = await http.post(
        Uri.parse('$baseUrlSync/receiving_approvals/reject/$requestId'),
        headers: await _getHeaders(),
        body: json.encode({
          if (reason != null && reason.isNotEmpty) 'reason': reason,
        }),
      );

      return _handleResponse<Map<String, dynamic>>(response, (data) => data);
    } catch (e) {
      return ApiResponse.error(message: 'Connection error: $e');
    }
  }

  /// Approve several pending receivings in one call -- needs the separate
  /// receivings_bulk_approve grant on top of receivings_approve.
  Future<ApiResponse<Map<String, dynamic>>> approveReceivingsBulk(
      List<int> ids) async {
    try {
      final response = await http.post(
        Uri.parse('$baseUrlSync/receiving_approvals/approve_bulk'),
        headers: await _getHeaders(),
        body: json.encode({'ids': ids}),
      );

      return _handleResponse<Map<String, dynamic>>(response, (data) => data);
    } catch (e) {
      return ApiResponse.error(message: 'Connection error: $e');
    }
  }

  /// Reject several pending receivings in one call. `reason` is optional
  /// and applied to every id in the batch.
  Future<ApiResponse<Map<String, dynamic>>> rejectReceivingsBulk(
    List<int> ids, {
    String? reason,
  }) async {
    try {
      final response = await http.post(
        Uri.parse('$baseUrlSync/receiving_approvals/reject_bulk'),
        headers: await _getHeaders(),
        body: json.encode({
          'ids': ids,
          if (reason != null && reason.isNotEmpty) 'reason': reason,
        }),
      );

      return _handleResponse<Map<String, dynamic>>(response, (data) => data);
    } catch (e) {
      return ApiResponse.error(message: 'Connection error: $e');
    }
  }

  // ============================================================================
  // TRANSFER APPROVALS (stock transfers awaiting an approver)
  // Backend: application/controllers/api/Transfer_approvals.php
  // ============================================================================

  /// Pending transfer requests. Pending rows only (Transfer_request::get_pending),
  /// oldest first, no filter or pagination params -- same shape as item approvals.
  Future<ApiResponse<TransferApprovalListResponse>>
      getTransferApprovals() async {
    try {
      final response = await http.get(
        Uri.parse('$baseUrlSync/transfer_approvals'),
        headers: await _getHeaders(),
      );

      return _handleResponse<TransferApprovalListResponse>(
        response,
        (data) => TransferApprovalListResponse.fromJson(data),
      );
    } catch (e) {
      return ApiResponse.error(message: 'Connection error: $e');
    }
  }

  /// One request, with the from/to transfer detail the list response omits.
  Future<ApiResponse<TransferApproval>> getTransferApproval(int id) async {
    try {
      final response = await http.get(
        Uri.parse('$baseUrlSync/transfer_approvals/$id'),
        headers: await _getHeaders(),
      );

      return _handleResponse<TransferApproval>(
        response,
        (data) => TransferApproval.fromJson(data),
      );
    } catch (e) {
      return ApiResponse.error(message: 'Connection error: $e');
    }
  }

  /// Pending count for the menu badge.
  Future<ApiResponse<int>> getTransferApprovalsPendingCount() async {
    try {
      final response = await http.get(
        Uri.parse('$baseUrlSync/transfer_approvals/pending_count'),
        headers: await _getHeaders(),
      );

      return _handleResponse<int>(
        response,
        (data) => data['pending_count'] is int
            ? data['pending_count']
            : int.tryParse(data['pending_count']?.toString() ?? '') ?? 0,
      );
    } catch (e) {
      return ApiResponse.error(message: 'Connection error: $e');
    }
  }

  /// Approve a request -- replays the staged transfer (web or api variant,
  /// per the request's `source`) for real.
  ///
  /// 422 when the request is no longer pending, 500 when replaying fails
  /// because the change went stale, e.g. stock dropped below the requested
  /// quantity in the meantime. Both arrive as response.message.
  Future<ApiResponse<void>> approveTransferApproval(int id) async {
    try {
      final response = await http.post(
        Uri.parse('$baseUrlSync/transfer_approvals/approve/$id'),
        headers: await _getHeaders(),
      );

      return _handleResponse<void>(response, null);
    } catch (e) {
      return ApiResponse.error(message: 'Connection error: $e');
    }
  }

  /// Reject a request. `reason` is optional server-side and stored on the row.
  Future<ApiResponse<void>> rejectTransferApproval(int id,
      {String? reason}) async {
    try {
      final response = await http.post(
        Uri.parse('$baseUrlSync/transfer_approvals/reject/$id'),
        headers: await _getHeaders(),
        body: json.encode(
            {if (reason != null && reason.isNotEmpty) 'reason': reason}),
      );

      return _handleResponse<void>(response, null);
    } catch (e) {
      return ApiResponse.error(message: 'Connection error: $e');
    }
  }

  /// Approve several requests in one call. Requires transfers_bulk_approve --
  /// a separate grant from approveTransferApproval's transfers_approve, see
  /// PermissionIds.transfersApproveBulk. Each id is processed independently
  /// server-side, so a 200 here can still carry per-id failures in the
  /// response -- check BulkResult.results, not just isSuccess.
  Future<ApiResponse<BulkResult>> approveTransferApprovalsBulk(
      List<int> ids) async {
    try {
      final response = await http.post(
        Uri.parse('$baseUrlSync/transfer_approvals/approve_bulk'),
        headers: await _getHeaders(),
        body: json.encode({'ids': ids}),
      );

      return _handleResponse<BulkResult>(
        response,
        (data) => BulkResult.fromJson(data),
      );
    } catch (e) {
      return ApiResponse.error(message: 'Connection error: $e');
    }
  }

  /// Reject several requests in one call. Same transfers_bulk_approve gate
  /// and per-id-failure semantics as approveTransferApprovalsBulk.
  Future<ApiResponse<BulkResult>> rejectTransferApprovalsBulk(
    List<int> ids, {
    String? reason,
  }) async {
    try {
      final response = await http.post(
        Uri.parse('$baseUrlSync/transfer_approvals/reject_bulk'),
        headers: await _getHeaders(),
        body: json.encode({
          'ids': ids,
          if (reason != null && reason.isNotEmpty) 'reason': reason,
        }),
      );

      return _handleResponse<BulkResult>(
        response,
        (data) => BulkResult.fromJson(data),
      );
    } catch (e) {
      return ApiResponse.error(message: 'Connection error: $e');
    }
  }

  // ============================================================================
  // CASH MOVEMENTS (Direct Deposit / Direct Withdraw)
  // Backend: application/controllers/api/Cash_movements.php
  // `type` is 'deposit' or 'withdraw'; anything else is a 400 server-side.
  // Permissions differ per action AND per type, e.g. cash_submit_add_direct_deposit.
  // ============================================================================

  /// Omitting both dates returns every movement, which is what the web
  /// screen shows; the app passes a window so a long history does not have
  /// to come down in one response.
  Future<ApiResponse<CashMovementListResponse>> getCashMovements(
    String type, {
    String? startDate,
    String? endDate,
  }) async {
    try {
      final uri = Uri.parse('$baseUrlSync/cash_movements/$type').replace(
        queryParameters: {
          if (startDate != null) 'start_date': startDate,
          if (endDate != null) 'end_date': endDate,
        },
      );
      final response = await http.get(uri, headers: await _getHeaders());

      return _handleResponse<CashMovementListResponse>(
        response,
        (data) => CashMovementListResponse.fromJson(data),
      );
    } catch (e) {
      return ApiResponse.error(message: 'Connection error: $e');
    }
  }

  Future<ApiResponse<void>> createCashMovement({
    required String type,
    required double amount,
    required String date,
    required int supervisorId,
    String? comment,
  }) async {
    try {
      final response = await http.post(
        Uri.parse('$baseUrlSync/cash_movements/$type/create'),
        headers: await _getHeaders(),
        body: json.encode({
          'amount': amount,
          'date': date,
          'supervisor_id': supervisorId,
          if (comment != null && comment.isNotEmpty) 'comment': comment,
        }),
      );

      return _handleResponse<void>(response, null);
    } catch (e) {
      return ApiResponse.error(message: 'Connection error: $e');
    }
  }

  Future<ApiResponse<void>> updateCashMovement({
    required String type,
    required int id,
    required double amount,
    required String date,
    required int supervisorId,
    String? comment,
  }) async {
    try {
      final response = await http.post(
        Uri.parse('$baseUrlSync/cash_movements/$type/update/$id'),
        headers: await _getHeaders(),
        body: json.encode({
          'amount': amount,
          'date': date,
          'supervisor_id': supervisorId,
          if (comment != null && comment.isNotEmpty) 'comment': comment,
        }),
      );

      return _handleResponse<void>(response, null);
    } catch (e) {
      return ApiResponse.error(message: 'Connection error: $e');
    }
  }

  /// Soft delete -- the row is flagged, not removed.
  Future<ApiResponse<void>> deleteCashMovement(String type, int id) async {
    try {
      final response = await http.post(
        Uri.parse('$baseUrlSync/cash_movements/$type/delete/$id'),
        headers: await _getHeaders(),
      );

      return _handleResponse<void>(response, null);
    } catch (e) {
      return ApiResponse.error(message: 'Connection error: $e');
    }
  }

  // ============================================================================
  // PRODUCTION REPORTS
  // Backend: application/controllers/api/Production_reports.php
  // Gated by a single `production_reports` grant; every endpoint returns the
  // same {data, summary, columns} envelope, so one caller covers all of them.
  // ============================================================================

  /// Report keys accepted by [getProductionReport], in menu order.
  static const List<String> productionReportKeys = [
    'batches',
    'products',
    'operators',
    'variance',
    'expenses',
    'lots',
    'material_journey',
  ];

  /// [report] is one of [productionReportKeys]. `material_journey` also
  /// requires [itemId]; the others ignore it. Dates are required by every
  /// report except `materials` and 400 if missing.
  Future<ApiResponse<ProductionReport>> getProductionReport(
    String report, {
    required String startDate,
    required String endDate,
    int? itemId,
    int? locationId,
  }) async {
    try {
      final uri = Uri.parse('$baseUrlSync/production/reports/$report').replace(
        queryParameters: {
          'start_date': startDate,
          'end_date': endDate,
          if (itemId != null) 'item_id': itemId.toString(),
          // Omit when null (single-location tenant, or "All locations"
          // selected) -- the API defaults to 'all' itself in that case.
          if (locationId != null) 'location_id': locationId.toString(),
        },
      );
      final response = await http.get(uri, headers: await _getHeaders());

      return _handleResponse<ProductionReport>(
        response,
        (data) => ProductionReport.fromJson(data),
      );
    } catch (e) {
      return ApiResponse.error(message: 'Connection error: $e');
    }
  }

  /// Raw materials, to feed the Material Journey picker. Not a report -- it
  /// takes no date range and returns {materials: [...]}.
  Future<ApiResponse<List<RawMaterial>>> getProductionRawMaterials() async {
    try {
      final response = await http.get(
        Uri.parse('$baseUrlSync/production/reports/materials'),
        headers: await _getHeaders(),
      );

      return _handleResponse<List<RawMaterial>>(
        response,
        (data) =>
            (data['materials'] as List<dynamic>?)
                ?.whereType<Map<String, dynamic>>()
                .map(RawMaterial.fromJson)
                .toList() ??
            [],
      );
    } catch (e) {
      return ApiResponse.error(message: 'Connection error: $e');
    }
  }

  // ============================================================================
  // PRODUCTION (batches, recipes, sand lots, settings)
  // Backend: application/controllers/api/Production.php
  // The whole controller is gated by the `production` module grant; void and
  // cost-map/settings writes need production_void / production_costmap on top.
  // ============================================================================

  Future<ApiResponse<ProductionBatchListResponse>> getProductionBatches({
    String? startDate,
    String? endDate,
    String? status,
    int? itemId,
    int limit = 50,
    int offset = 0,
  }) async {
    try {
      final uri = Uri.parse('$baseUrlSync/production/batches').replace(
        queryParameters: {
          'limit': limit.toString(),
          'offset': offset.toString(),
          if (startDate != null) 'start_date': startDate,
          if (endDate != null) 'end_date': endDate,
          if (status != null) 'status': status,
          if (itemId != null) 'item_id': itemId.toString(),
        },
      );
      final response = await http.get(uri, headers: await _getHeaders());

      return _handleResponse<ProductionBatchListResponse>(
        response,
        (data) => ProductionBatchListResponse.fromJson(data),
      );
    } catch (e) {
      return ApiResponse.error(message: 'Connection error: $e');
    }
  }

  Future<ApiResponse<ProductionBatchDetail>> getProductionBatch(int id) async {
    try {
      final response = await http.get(
        Uri.parse('$baseUrlSync/production/batches/$id'),
        headers: await _getHeaders(),
      );

      return _handleResponse<ProductionBatchDetail>(
        response,
        (data) => ProductionBatchDetail.fromJson(data),
      );
    } catch (e) {
      return ApiResponse.error(message: 'Connection error: $e');
    }
  }

  /// Open a draft batch.
  ///
  /// [sand] must equal [bagsUsed] -- the lib enforces a 1:1 mirror and returns
  /// `production_sand_mismatch` otherwise. Business-rule failures come back as
  /// 422 with a lang key in `message`; see productionErrorMessage().
  /// [wafyatuaajiCost], [wapangajiCost] and [waterElectricityCost] are the
  /// labour and overhead actually paid for this batch. The controller hands
  /// the whole body to Production_lib::create_batch(), which reads exactly
  /// these keys and writes them as manual cost lines -- omit them and the
  /// batch is saved with labour_cost 0, which understates cost_per_unit and
  /// therefore COGS on every block sold from it.
  ///
  /// The spelling of `wafyatuaaji_cost` (three a's) matches the backend.
  Future<ApiResponse<Map<String, dynamic>>> createProductionBatch({
    required int itemId,
    required double bagsUsed,
    required double sand,
    String? productionDate,
    int? recipeId,
    int? lotId,
    int? operatorId,
    double wafyatuaajiCost = 0,
    double wapangajiCost = 0,
    double waterElectricityCost = 0,
  }) async {
    try {
      final response = await http.post(
        Uri.parse('$baseUrlSync/production/batches/create'),
        headers: await _getHeaders(),
        body: json.encode({
          'item_id': itemId,
          'bags_used': bagsUsed,
          'sand': sand,
          'wafyatuaaji_cost': wafyatuaajiCost,
          'wapangaji_cost': wapangajiCost,
          'water_electricity_cost': waterElectricityCost,
          if (productionDate != null) 'production_date': productionDate,
          if (recipeId != null) 'recipe_id': recipeId,
          if (lotId != null) 'lot_id': lotId,
          if (operatorId != null) 'operator_id': operatorId,
        }),
      );

      return _handleResponse<Map<String, dynamic>>(response, (data) => data);
    } catch (e) {
      return ApiResponse.error(message: 'Connection error: $e');
    }
  }

  /// Record actual output. This MOVES STOCK -- raw materials out, product in.
  Future<ApiResponse<Map<String, dynamic>>> closeProductionBatch(
    int id, {
    required double actualOutput,
    double rejects = 0,
  }) async {
    try {
      final response = await http.post(
        Uri.parse('$baseUrlSync/production/batches/close/$id'),
        headers: await _getHeaders(),
        body: json.encode({'actual_output': actualOutput, 'rejects': rejects}),
      );

      return _handleResponse<Map<String, dynamic>>(response, (data) => data);
    } catch (e) {
      return ApiResponse.error(message: 'Connection error: $e');
    }
  }

  /// Reverses every stock movement of the batch. Needs `production_void`.
  Future<ApiResponse<void>> voidProductionBatch(int id, String reason) async {
    try {
      final response = await http.post(
        Uri.parse('$baseUrlSync/production/batches/void/$id'),
        headers: await _getHeaders(),
        body: json.encode({'reason': reason}),
      );

      return _handleResponse<void>(response, null);
    } catch (e) {
      return ApiResponse.error(message: 'Connection error: $e');
    }
  }

  /// Move cured batches to the sales location now, instead of waiting for the
  /// nightly cron.
  Future<ApiResponse<Map<String, dynamic>>> releaseCuredBatches() async {
    try {
      final response = await http.post(
        Uri.parse('$baseUrlSync/production/release'),
        headers: await _getHeaders(),
      );

      return _handleResponse<Map<String, dynamic>>(response, (data) => data);
    } catch (e) {
      return ApiResponse.error(message: 'Connection error: $e');
    }
  }

  /// Active recipes by default; pass all=true to include inactive ones.
  Future<ApiResponse<List<ProductionRecipe>>> getProductionRecipes(
      {bool all = false}) async {
    try {
      final uri = Uri.parse('$baseUrlSync/production/recipes')
          .replace(queryParameters: all ? {'all': '1'} : null);
      final response = await http.get(uri, headers: await _getHeaders());

      return _handleResponse<List<ProductionRecipe>>(
        response,
        (data) =>
            (data['recipes'] as List<dynamic>?)
                ?.whereType<Map<String, dynamic>>()
                .map(ProductionRecipe.fromJson)
                .toList() ??
            [],
      );
    } catch (e) {
      return ApiResponse.error(message: 'Connection error: $e');
    }
  }

  /// Create a recipe, optionally with its single raw-material line.
  ///
  /// The endpoint accepts one raw material ([rawItemId] + [qtyPerBag]); that
  /// matches the schema's usage today, where each recipe consumes cement at a
  /// rate per bag. `is_active` is read with !empty() server-side, so it is
  /// always sent explicitly rather than omitted when false.
  Future<ApiResponse<Map<String, dynamic>>> createProductionRecipe({
    required int itemId,
    required String name,
    required double standardYieldPerBag,
    int? curingDays,
    String? effectiveFrom,
    bool isActive = true,
    int? rawItemId,
    double? qtyPerBag,
  }) async {
    return _saveProductionRecipe(
      path: 'production/recipes/create',
      itemId: itemId,
      name: name,
      standardYieldPerBag: standardYieldPerBag,
      curingDays: curingDays,
      effectiveFrom: effectiveFrom,
      isActive: isActive,
      rawItemId: rawItemId,
      qtyPerBag: qtyPerBag,
    );
  }

  Future<ApiResponse<Map<String, dynamic>>> updateProductionRecipe(
    int recipeId, {
    required int itemId,
    required String name,
    required double standardYieldPerBag,
    int? curingDays,
    String? effectiveFrom,
    bool isActive = true,
    int? rawItemId,
    double? qtyPerBag,
  }) async {
    return _saveProductionRecipe(
      path: 'production/recipes/update/$recipeId',
      itemId: itemId,
      name: name,
      standardYieldPerBag: standardYieldPerBag,
      curingDays: curingDays,
      effectiveFrom: effectiveFrom,
      isActive: isActive,
      rawItemId: rawItemId,
      qtyPerBag: qtyPerBag,
    );
  }

  /// Create and update take an identical body, so they share one builder.
  Future<ApiResponse<Map<String, dynamic>>> _saveProductionRecipe({
    required String path,
    required int itemId,
    required String name,
    required double standardYieldPerBag,
    int? curingDays,
    String? effectiveFrom,
    required bool isActive,
    int? rawItemId,
    double? qtyPerBag,
  }) async {
    try {
      final response = await http.post(
        Uri.parse('$baseUrlSync/$path'),
        headers: await _getHeaders(),
        body: json.encode({
          'item_id': itemId,
          'name': name,
          'standard_yield_per_bag': standardYieldPerBag,
          'is_active': isActive ? 1 : 0,
          // null means "fall back to settings.default_curing_days".
          if (curingDays != null) 'curing_days': curingDays,
          if (effectiveFrom != null) 'effective_from': effectiveFrom,
          if (rawItemId != null) 'raw_item_id': rawItemId,
          if (rawItemId != null) 'qty_per_bag': qtyPerBag ?? 1,
        }),
      );

      return _handleResponse<Map<String, dynamic>>(response, (data) => data);
    } catch (e) {
      return ApiResponse.error(message: 'Connection error: $e');
    }
  }

  /// Soft delete. Returns 422 when any batch references the recipe -- retire
  /// it with isActive: false instead, which keeps historical reports intact.
  Future<ApiResponse<void>> deleteProductionRecipe(int recipeId) async {
    try {
      final response = await http.post(
        Uri.parse('$baseUrlSync/production/recipes/delete/$recipeId'),
        headers: await _getHeaders(),
      );

      return _handleResponse<void>(response, null);
    } catch (e) {
      return ApiResponse.error(message: 'Connection error: $e');
    }
  }

  Future<ApiResponse<List<ProductionLot>>> getProductionLots() async {
    try {
      final response = await http.get(
        Uri.parse('$baseUrlSync/production/lots'),
        headers: await _getHeaders(),
      );

      return _handleResponse<List<ProductionLot>>(
        response,
        (data) =>
            (data['lots'] as List<dynamic>?)
                ?.whereType<Map<String, dynamic>>()
                .map(ProductionLot.fromJson)
                .toList() ??
            [],
      );
    } catch (e) {
      return ApiResponse.error(message: 'Connection error: $e');
    }
  }

  /// cost_per_bag is derived server-side as total / expected_bags.
  Future<ApiResponse<Map<String, dynamic>>> createProductionLot({
    required double materialCost,
    required double expectedBags,
    double transportCost = 0,
    double utilityCost = 0,
    String? openedOn,
    String? notes,
  }) async {
    try {
      final response = await http.post(
        Uri.parse('$baseUrlSync/production/lots/create'),
        headers: await _getHeaders(),
        body: json.encode({
          'material_cost': materialCost,
          'expected_bags': expectedBags,
          'transport_cost': transportCost,
          'utility_cost': utilityCost,
          if (openedOn != null) 'opened_on': openedOn,
          if (notes != null && notes.isNotEmpty) 'notes': notes,
        }),
      );

      return _handleResponse<Map<String, dynamic>>(response, (data) => data);
    } catch (e) {
      return ApiResponse.error(message: 'Connection error: $e');
    }
  }

  Future<ApiResponse<LotYield>> getProductionLotYield(int lotId) async {
    try {
      final response = await http.get(
        Uri.parse('$baseUrlSync/production/lots/yield/$lotId'),
        headers: await _getHeaders(),
      );

      return _handleResponse<LotYield>(
        response,
        (data) => LotYield.fromJson(
            (data['yield'] as Map<String, dynamic>?) ?? <String, dynamic>{}),
      );
    } catch (e) {
      return ApiResponse.error(message: 'Connection error: $e');
    }
  }

  /// 422 if the lot is already closed. Returns the yield as it was at close.
  Future<ApiResponse<LotYield>> closeProductionLot(int lotId) async {
    try {
      final response = await http.post(
        Uri.parse('$baseUrlSync/production/lots/close/$lotId'),
        headers: await _getHeaders(),
      );

      return _handleResponse<LotYield>(
        response,
        (data) => LotYield.fromJson(
            (data['yield'] as Map<String, dynamic>?) ?? <String, dynamic>{}),
      );
    } catch (e) {
      return ApiResponse.error(message: 'Connection error: $e');
    }
  }

  Future<ApiResponse<ProductionSettings>> getProductionSettings() async {
    try {
      final response = await http.get(
        Uri.parse('$baseUrlSync/production/settings'),
        headers: await _getHeaders(),
      );

      return _handleResponse<ProductionSettings>(
        response,
        (data) => ProductionSettings.fromJson(
            (data['settings'] as Map<String, dynamic>?) ?? <String, dynamic>{}),
      );
    } catch (e) {
      return ApiResponse.error(message: 'Connection error: $e');
    }
  }

  // ============================================================================
  // LODGE / GUESTHOUSE
  // Backend: application/controllers/api/Lodge.php, routes `api/lodge/*`.
  // Opt-in per tenant -- callers must check LodgeMeta.permissions (or catch
  // the 403 from `meta` itself when the module is off) rather than assuming
  // access. See LODGE_API.md / LODGE_MOBILE_README.md for the full contract.
  // ============================================================================

  Future<ApiResponse<LodgeMeta>> getLodgeMeta() async {
    try {
      final response = await http.get(
        Uri.parse('$baseUrlSync/lodge/meta'),
        headers: await _getHeaders(),
      );
      return _handleResponse<LodgeMeta>(
          response, (data) => LodgeMeta.fromJson(data));
    } catch (e) {
      return ApiResponse.error(message: 'Connection error: $e');
    }
  }

  Future<ApiResponse<LodgeDashboard>> getLodgeDashboard(
      {int? locationId}) async {
    try {
      final uri = Uri.parse('$baseUrlSync/lodge/dashboard').replace(
        queryParameters: {
          if (locationId != null) 'location_id': locationId.toString(),
        },
      );
      final response = await http.get(uri, headers: await _getHeaders());
      return _handleResponse<LodgeDashboard>(
          response, (data) => LodgeDashboard.fromJson(data));
    } catch (e) {
      return ApiResponse.error(message: 'Connection error: $e');
    }
  }

  /// Rooms free for `[checkInDate, checkOutDate)`. [excludeBookingId] must be
  /// passed when re-picking a room for an existing booking (edit/move) so it
  /// doesn't exclude itself.
  Future<ApiResponse<List<LodgeRoom>>> getLodgeAvailableRooms({
    required String checkInDate,
    required String checkOutDate,
    int? locationId,
    int? excludeBookingId,
  }) async {
    try {
      final uri = Uri.parse('$baseUrlSync/lodge/rooms/available').replace(
        queryParameters: {
          'check_in': checkInDate,
          'check_out': checkOutDate,
          if (locationId != null) 'location_id': locationId.toString(),
          if (excludeBookingId != null)
            'exclude_booking_id': excludeBookingId.toString(),
        },
      );
      final response = await http.get(uri, headers: await _getHeaders());
      return _handleResponse<List<LodgeRoom>>(
        response,
        (data) => (data['rooms'] as List<dynamic>? ?? [])
            .map((r) => LodgeRoom.fromJson(Map<String, dynamic>.from(r)))
            .toList(),
      );
    } catch (e) {
      return ApiResponse.error(message: 'Connection error: $e');
    }
  }

  Future<ApiResponse<List<LodgeCustomerSuggestion>>> lodgeCustomerSuggest(
      String term) async {
    try {
      final uri = Uri.parse('$baseUrlSync/lodge/customers/suggest')
          .replace(queryParameters: {'term': term});
      final response = await http.get(uri, headers: await _getHeaders());
      return _handleResponse<List<LodgeCustomerSuggestion>>(
        response,
        (data) => (data['customers'] as List<dynamic>? ?? [])
            .map((c) =>
                LodgeCustomerSuggestion.fromJson(Map<String, dynamic>.from(c)))
            .toList(),
      );
    } catch (e) {
      return ApiResponse.error(message: 'Connection error: $e');
    }
  }

  Future<ApiResponse<LodgeBooking>> getLodgeBooking(int bookingId) async {
    try {
      final response = await http.get(
        Uri.parse('$baseUrlSync/lodge/bookings/$bookingId'),
        headers: await _getHeaders(),
      );
      return _handleResponse<LodgeBooking>(
          response, (data) => _unwrapLodgeBooking(data));
    } catch (e) {
      return ApiResponse.error(message: 'Connection error: $e');
    }
  }

  /// New booking. [createCustomer] makes a customer account from
  /// [guestName]/[guestPhone] server-side instead of linking [customerId].
  Future<ApiResponse<LodgeBooking>> createLodgeBooking({
    required String guestName,
    required int roomId,
    required String checkInDate,
    required String checkOutDate,
    String? guestPhone,
    String? guestIdNumber,
    int? numGuests,
    double? ratePerNight,
    String? notes,
    int? customerId,
    bool createCustomer = false,
  }) async {
    try {
      final response = await http.post(
        Uri.parse('$baseUrlSync/lodge/bookings'),
        headers: await _getHeaders(),
        body: json.encode({
          'guest_name': guestName,
          'room_id': roomId,
          'check_in_date': checkInDate,
          'check_out_date': checkOutDate,
          if (guestPhone != null) 'guest_phone': guestPhone,
          if (guestIdNumber != null) 'guest_id_number': guestIdNumber,
          if (numGuests != null) 'num_guests': numGuests,
          if (ratePerNight != null) 'rate_per_night': ratePerNight,
          if (notes != null) 'notes': notes,
          if (customerId != null) 'customer_id': customerId,
          if (createCustomer) 'create_customer': true,
        }),
      );
      return _handleResponse<LodgeBooking>(
          response, (data) => _unwrapLodgeBooking(data));
    } catch (e) {
      return ApiResponse.error(message: 'Connection error: $e');
    }
  }

  Future<ApiResponse<LodgeBooking>> checkinLodgeBooking(int bookingId) async {
    try {
      final response = await http.post(
        Uri.parse('$baseUrlSync/lodge/bookings/$bookingId/checkin'),
        headers: await _getHeaders(),
      );
      return _handleResponse<LodgeBooking>(
          response, (data) => _unwrapLodgeBooking(data));
    } catch (e) {
      return ApiResponse.error(message: 'Connection error: $e');
    }
  }

  /// Deposit/advance payment. Exactly one of [nights] or [amount] is what the
  /// user typed; the screen fills the other side as a live preview, but the
  /// server is what actually decides the new `paid_through`.
  Future<ApiResponse<LodgeBooking>> addLodgePayment({
    required int bookingId,
    required double amount,
    required String paymentType,
    int? nights,
    String? note,
  }) async {
    try {
      final response = await http.post(
        Uri.parse('$baseUrlSync/lodge/bookings/$bookingId/payments'),
        headers: await _getHeaders(),
        body: json.encode({
          'amount': amount,
          'payment_type': paymentType,
          if (nights != null) 'nights': nights,
          if (note != null) 'note': note,
        }),
      );
      return _handleResponse<LodgeBooking>(
          response, (data) => _unwrapLodgeBooking(data));
    } catch (e) {
      return ApiResponse.error(message: 'Connection error: $e');
    }
  }

  /// Check-out = a normal POS sale under the hood. A 409 with
  /// `response.errors['owing']` means the guest still has a balance and
  /// [onCredit] was not set -- show the message, do not close the screen.
  Future<ApiResponse<LodgeCheckoutResult>> checkoutLodgeBooking({
    required int bookingId,
    int? nights,
    double? ratePerNight,
    double? amountPaidNow,
    String? paymentType,
    bool onCredit = false,
  }) async {
    try {
      final response = await http.post(
        Uri.parse('$baseUrlSync/lodge/bookings/$bookingId/checkout'),
        headers: await _getHeaders(),
        body: json.encode({
          if (nights != null) 'nights': nights,
          if (ratePerNight != null) 'rate_per_night': ratePerNight,
          if (amountPaidNow != null) 'amount_paid_now': amountPaidNow,
          if (paymentType != null) 'payment_type': paymentType,
          if (onCredit) 'on_credit': true,
        }),
      );
      return _handleResponse<LodgeCheckoutResult>(
          response, (data) => LodgeCheckoutResult.fromJson(data));
    } catch (e) {
      return ApiResponse.error(message: 'Connection error: $e');
    }
  }

  Future<ApiResponse<LodgeStatement>> getLodgeStatement(int bookingId) async {
    try {
      final response = await http.get(
        Uri.parse('$baseUrlSync/lodge/bookings/$bookingId/statement'),
        headers: await _getHeaders(),
      );
      return _handleResponse<LodgeStatement>(
          response, (data) => LodgeStatement.fromJson(data));
    } catch (e) {
      return ApiResponse.error(message: 'Connection error: $e');
    }
  }

  Future<ApiResponse<LodgeBookingsList>> getLodgeBookings({
    String? startDate,
    String? endDate,
    int? locationId,
    String? status,
    String? search,
    int limit = 50,
    int offset = 0,
  }) async {
    try {
      final uri = Uri.parse('$baseUrlSync/lodge/bookings').replace(
        queryParameters: {
          'limit': limit.toString(),
          'offset': offset.toString(),
          if (startDate != null) 'start_date': startDate,
          if (endDate != null) 'end_date': endDate,
          if (locationId != null) 'location_id': locationId.toString(),
          if (status != null) 'status': status,
          if (search != null && search.isNotEmpty) 'search': search,
        },
      );
      final response = await http.get(uri, headers: await _getHeaders());
      return _handleResponse<LodgeBookingsList>(
          response, (data) => LodgeBookingsList.fromJson(data));
    } catch (e) {
      return ApiResponse.error(message: 'Connection error: $e');
    }
  }

  Future<ApiResponse<List<LodgeRoom>>> getLodgeRooms({
    int? locationId,
    String? purpose,
  }) async {
    try {
      final uri = Uri.parse('$baseUrlSync/lodge/rooms').replace(
        queryParameters: {
          if (locationId != null) 'location_id': locationId.toString(),
          if (purpose != null) 'purpose': purpose,
        },
      );
      final response = await http.get(uri, headers: await _getHeaders());
      return _handleResponse<List<LodgeRoom>>(
        response,
        (data) => (data['rooms'] as List<dynamic>? ?? [])
            .map((r) => LodgeRoom.fromJson(Map<String, dynamic>.from(r)))
            .toList(),
      );
    } catch (e) {
      return ApiResponse.error(message: 'Connection error: $e');
    }
  }

  /// [status] is one of vacant/cleaning/maintenance -- occupied is server-
  /// driven by check-in/out, never settable from here.
  Future<ApiResponse<LodgeRoom>> setLodgeRoomStatus({
    required int roomId,
    required String status,
  }) async {
    try {
      final response = await http.post(
        Uri.parse('$baseUrlSync/lodge/rooms/$roomId/status'),
        headers: await _getHeaders(),
        body: json.encode({'status': status}),
      );
      return _handleResponse<LodgeRoom>(
          response, (data) => _unwrapLodgeRoom(data));
    } catch (e) {
      return ApiResponse.error(message: 'Connection error: $e');
    }
  }

  Future<ApiResponse<LodgeRoom>> createLodgeRoom({
    required String roomNumber,
    String? roomType,
    double? rate,
    String purpose = 'guest',
    String? occupant,
    int? locationId,
    String? description,
  }) async {
    try {
      final response = await http.post(
        Uri.parse('$baseUrlSync/lodge/rooms'),
        headers: await _getHeaders(),
        body: json.encode({
          'room_number': roomNumber,
          if (roomType != null) 'room_type': roomType,
          if (rate != null) 'rate': rate,
          'purpose': purpose,
          if (occupant != null) 'occupant': occupant,
          if (locationId != null) 'location_id': locationId,
          if (description != null) 'description': description,
        }),
      );
      return _handleResponse<LodgeRoom>(
          response, (data) => _unwrapLodgeRoom(data));
    } catch (e) {
      return ApiResponse.error(message: 'Connection error: $e');
    }
  }

  Future<ApiResponse<LodgeRoom>> editLodgeRoom({
    required int roomId,
    String? roomNumber,
    String? roomType,
    double? rate,
    String? purpose,
    String? occupant,
    String? description,
  }) async {
    try {
      final response = await http.post(
        Uri.parse('$baseUrlSync/lodge/rooms/$roomId'),
        headers: await _getHeaders(),
        body: json.encode({
          if (roomNumber != null) 'room_number': roomNumber,
          if (roomType != null) 'room_type': roomType,
          if (rate != null) 'rate': rate,
          if (purpose != null) 'purpose': purpose,
          if (occupant != null) 'occupant': occupant,
          if (description != null) 'description': description,
        }),
      );
      return _handleResponse<LodgeRoom>(
          response, (data) => _unwrapLodgeRoom(data));
    } catch (e) {
      return ApiResponse.error(message: 'Connection error: $e');
    }
  }

  /// 409 if the room has an active booking.
  Future<ApiResponse<int>> deleteLodgeRoom(int roomId) async {
    try {
      final response = await http.post(
        Uri.parse('$baseUrlSync/lodge/rooms/$roomId/delete'),
        headers: await _getHeaders(),
      );
      return _handleResponse<int>(
          response, (data) => _toLodgeInt(data['room_id']));
    } catch (e) {
      return ApiResponse.error(message: 'Connection error: $e');
    }
  }

  Future<ApiResponse<List<LodgeMaintenance>>> getLodgeRoomMaintenance(
      int roomId) async {
    try {
      final response = await http.get(
        Uri.parse('$baseUrlSync/lodge/rooms/$roomId/maintenance'),
        headers: await _getHeaders(),
      );
      return _handleResponse<List<LodgeMaintenance>>(
        response,
        (data) => (data['maintenance'] as List<dynamic>? ?? [])
            .map((m) => LodgeMaintenance.fromJson(Map<String, dynamic>.from(m)))
            .toList(),
      );
    } catch (e) {
      return ApiResponse.error(message: 'Connection error: $e');
    }
  }

  /// [postExpense] true also records [cost] as a Lodge maintenance expense.
  /// [setStatus] true puts the room into maintenance status.
  Future<ApiResponse<Map<String, dynamic>>> addLodgeMaintenance({
    required int roomId,
    required String description,
    String? doneOn,
    String? category,
    String? doneBy,
    double? cost,
    bool postExpense = false,
    String? paymentType,
    bool setStatus = false,
  }) async {
    try {
      final response = await http.post(
        Uri.parse('$baseUrlSync/lodge/rooms/$roomId/maintenance'),
        headers: await _getHeaders(),
        body: json.encode({
          'description': description,
          if (doneOn != null) 'done_on': doneOn,
          if (category != null) 'category': category,
          if (doneBy != null) 'done_by': doneBy,
          if (cost != null) 'cost': cost,
          'post_expense': postExpense,
          if (paymentType != null) 'payment_type': paymentType,
          'set_status': setStatus,
        }),
      );
      return _handleResponse<Map<String, dynamic>>(response, (data) => data);
    } catch (e) {
      return ApiResponse.error(message: 'Connection error: $e');
    }
  }

  Future<ApiResponse<int>> deleteLodgeMaintenance(int maintenanceId) async {
    try {
      final response = await http.post(
        Uri.parse('$baseUrlSync/lodge/maintenance/$maintenanceId/delete'),
        headers: await _getHeaders(),
      );
      return _handleResponse<int>(
          response, (data) => _toLodgeInt(data['maintenance_id']));
    } catch (e) {
      return ApiResponse.error(message: 'Connection error: $e');
    }
  }

  Future<ApiResponse<LodgeCalendar>> getLodgeCalendar({
    required String month,
    int? locationId,
  }) async {
    try {
      final uri = Uri.parse('$baseUrlSync/lodge/calendar').replace(
        queryParameters: {
          'month': month,
          if (locationId != null) 'location_id': locationId.toString(),
        },
      );
      final response = await http.get(uri, headers: await _getHeaders());
      return _handleResponse<LodgeCalendar>(
          response, (data) => LodgeCalendar.fromJson(data));
    } catch (e) {
      return ApiResponse.error(message: 'Connection error: $e');
    }
  }

  Future<ApiResponse<LodgePaymentsByType>> getLodgePayments({
    String? startDate,
    String? endDate,
    int? locationId,
  }) async {
    try {
      final uri = Uri.parse('$baseUrlSync/lodge/payments').replace(
        queryParameters: {
          if (startDate != null) 'start_date': startDate,
          if (endDate != null) 'end_date': endDate,
          if (locationId != null) 'location_id': locationId.toString(),
        },
      );
      final response = await http.get(uri, headers: await _getHeaders());
      return _handleResponse<LodgePaymentsByType>(
          response, (data) => LodgePaymentsByType.fromJson(data));
    } catch (e) {
      return ApiResponse.error(message: 'Connection error: $e');
    }
  }

  /// 409 if the booking has already checked out -- the payment is on the
  /// sale by then and locked (`editable: false` on the row).
  Future<ApiResponse<LodgePayment>> editLodgePayment({
    required int paymentId,
    double? amount,
    String? paymentType,
    int? nights,
    String? note,
  }) async {
    try {
      final response = await http.post(
        Uri.parse('$baseUrlSync/lodge/payments/$paymentId'),
        headers: await _getHeaders(),
        body: json.encode({
          if (amount != null) 'amount': amount,
          if (paymentType != null) 'payment_type': paymentType,
          if (nights != null) 'nights': nights,
          if (note != null) 'note': note,
        }),
      );
      return _handleResponse<LodgePayment>(
          response, (data) => _unwrapLodgePayment(data));
    } catch (e) {
      return ApiResponse.error(message: 'Connection error: $e');
    }
  }

  Future<ApiResponse<int>> deleteLodgePayment(int paymentId) async {
    try {
      final response = await http.post(
        Uri.parse('$baseUrlSync/lodge/payments/$paymentId/delete'),
        headers: await _getHeaders(),
      );
      return _handleResponse<int>(
          response, (data) => _toLodgeInt(data['payment_id']));
    } catch (e) {
      return ApiResponse.error(message: 'Connection error: $e');
    }
  }

  Future<ApiResponse<List<LodgeGuest>>> getLodgeGuests({
    String? query,
    int? locationId,
  }) async {
    try {
      final uri = Uri.parse('$baseUrlSync/lodge/guests').replace(
        queryParameters: {
          if (query != null && query.isNotEmpty) 'q': query,
          if (locationId != null) 'location_id': locationId.toString(),
        },
      );
      final response = await http.get(uri, headers: await _getHeaders());
      return _handleResponse<List<LodgeGuest>>(
        response,
        (data) => (data['guests'] as List<dynamic>? ?? [])
            .map((g) => LodgeGuest.fromJson(Map<String, dynamic>.from(g)))
            .toList(),
      );
    } catch (e) {
      return ApiResponse.error(message: 'Connection error: $e');
    }
  }

  Future<ApiResponse<List<LodgeBooking>>> getLodgeGuestHistory(
      String guestKey) async {
    try {
      final uri = Uri.parse('$baseUrlSync/lodge/guests/history')
          .replace(queryParameters: {'key': guestKey});
      final response = await http.get(uri, headers: await _getHeaders());
      return _handleResponse<List<LodgeBooking>>(
        response,
        (data) => (data['bookings'] as List<dynamic>? ?? [])
            .map((b) => LodgeBooking.fromJson(Map<String, dynamic>.from(b)))
            .toList(),
      );
    } catch (e) {
      return ApiResponse.error(message: 'Connection error: $e');
    }
  }

  Future<ApiResponse<LodgeExpensesList>> getLodgeExpenses({
    String? startDate,
    String? endDate,
    int? locationId,
  }) async {
    try {
      final uri = Uri.parse('$baseUrlSync/lodge/expenses').replace(
        queryParameters: {
          if (startDate != null) 'start_date': startDate,
          if (endDate != null) 'end_date': endDate,
          if (locationId != null) 'location_id': locationId.toString(),
        },
      );
      final response = await http.get(uri, headers: await _getHeaders());
      return _handleResponse<LodgeExpensesList>(
          response, (data) => LodgeExpensesList.fromJson(data));
    } catch (e) {
      return ApiResponse.error(message: 'Connection error: $e');
    }
  }

  Future<ApiResponse<Map<String, dynamic>>> getLodgeExpenseCategories() async {
    try {
      final response = await http.get(
        Uri.parse('$baseUrlSync/lodge/expenses/categories'),
        headers: await _getHeaders(),
      );
      return _handleResponse<Map<String, dynamic>>(response, (data) => data);
    } catch (e) {
      return ApiResponse.error(message: 'Connection error: $e');
    }
  }

  Future<ApiResponse<int>> createLodgeExpense({
    required double amount,
    required String description,
    String? date,
    String? paymentType,
    int? expenseCategoryId,
    int? roomId,
    int? locationId,
  }) async {
    try {
      final response = await http.post(
        Uri.parse('$baseUrlSync/lodge/expenses'),
        headers: await _getHeaders(),
        body: json.encode({
          'amount': amount,
          'description': description,
          if (date != null) 'date': date,
          if (paymentType != null) 'payment_type': paymentType,
          if (expenseCategoryId != null)
            'expense_category_id': expenseCategoryId,
          if (roomId != null) 'room_id': roomId,
          if (locationId != null) 'location_id': locationId,
        }),
      );
      return _handleResponse<int>(
          response, (data) => _toLodgeInt(data['expense_id']));
    } catch (e) {
      return ApiResponse.error(message: 'Connection error: $e');
    }
  }

  Future<ApiResponse<int>> deleteLodgeExpense(int expenseId) async {
    try {
      final response = await http.post(
        Uri.parse('$baseUrlSync/lodge/expenses/$expenseId/delete'),
        headers: await _getHeaders(),
      );
      return _handleResponse<int>(
          response, (data) => _toLodgeInt(data['expense_id']));
    } catch (e) {
      return ApiResponse.error(message: 'Connection error: $e');
    }
  }

  Future<ApiResponse<LodgeBooking>> extendLodgeBooking({
    required int bookingId,
    required String checkOutDate,
  }) async {
    try {
      final response = await http.post(
        Uri.parse('$baseUrlSync/lodge/bookings/$bookingId/extend'),
        headers: await _getHeaders(),
        body: json.encode({'check_out_date': checkOutDate}),
      );
      return _handleResponse<LodgeBooking>(
          response, (data) => _unwrapLodgeBooking(data));
    } catch (e) {
      return ApiResponse.error(message: 'Connection error: $e');
    }
  }

  Future<ApiResponse<LodgeBooking>> moveLodgeBooking({
    required int bookingId,
    required int roomId,
    double? ratePerNight,
    String? note,
  }) async {
    try {
      final response = await http.post(
        Uri.parse('$baseUrlSync/lodge/bookings/$bookingId/move'),
        headers: await _getHeaders(),
        body: json.encode({
          'room_id': roomId,
          if (ratePerNight != null) 'rate_per_night': ratePerNight,
          if (note != null) 'note': note,
        }),
      );
      return _handleResponse<LodgeBooking>(
          response, (data) => _unwrapLodgeBooking(data));
    } catch (e) {
      return ApiResponse.error(message: 'Connection error: $e');
    }
  }

  /// Only a `reserved` booking can be cancelled. Unlike every other
  /// booking_* action, the server's response here is just
  /// `{booking_id, status}`, not a full booking object -- callers should
  /// re-fetch (getLodgeBooking) rather than expect one back.
  Future<ApiResponse<bool>> cancelLodgeBooking(int bookingId) async {
    try {
      final response = await http.post(
        Uri.parse('$baseUrlSync/lodge/bookings/$bookingId/cancel'),
        headers: await _getHeaders(),
      );
      return _handleResponse<bool>(response, (data) => true);
    } catch (e) {
      return ApiResponse.error(message: 'Connection error: $e');
    }
  }

  /// Send a guest message right now, regardless of whether that event's
  /// switch is on -- the main SMS toggle and a linked MoSmS account still
  /// have to be ready, or the server reports it as skipped/failed.
  Future<ApiResponse<Map<String, dynamic>>> sendLodgeBookingMessage({
    required int bookingId,
    required String event,
    String? phone,
  }) async {
    try {
      final response = await http.post(
        Uri.parse('$baseUrlSync/lodge/bookings/$bookingId/message'),
        headers: await _getHeaders(),
        body: json.encode({
          'event': event,
          if (phone != null) 'phone': phone,
        }),
      );
      return _handleResponse<Map<String, dynamic>>(response, (data) => data);
    } catch (e) {
      return ApiResponse.error(message: 'Connection error: $e');
    }
  }

  Future<ApiResponse<LodgeDayClose>> getLodgeDayClose({
    String? date,
    int? locationId,
  }) async {
    try {
      final uri = Uri.parse('$baseUrlSync/lodge/day-close').replace(
        queryParameters: {
          if (date != null) 'date': date,
          if (locationId != null) 'location_id': locationId.toString(),
        },
      );
      final response = await http.get(uri, headers: await _getHeaders());
      return _handleResponse<LodgeDayClose>(
          response, (data) => LodgeDayClose.fromJson(data));
    } catch (e) {
      return ApiResponse.error(message: 'Connection error: $e');
    }
  }

  Future<ApiResponse<LodgeDayClose>> closeLodgeDay({
    required String date,
    int? locationId,
    required double banked,
    required double cashSubmitted,
    String? note,
  }) async {
    try {
      final response = await http.post(
        Uri.parse('$baseUrlSync/lodge/day-close'),
        headers: await _getHeaders(),
        body: json.encode({
          'date': date,
          if (locationId != null) 'location_id': locationId,
          'banked': banked,
          'cash_submitted': cashSubmitted,
          if (note != null) 'note': note,
        }),
      );
      return _handleResponse<LodgeDayClose>(
          response, (data) => LodgeDayClose.fromJson(data));
    } catch (e) {
      return ApiResponse.error(message: 'Connection error: $e');
    }
  }

  Future<ApiResponse<LodgeReport>> getLodgeReport({
    String? startDate,
    String? endDate,
    int? locationId,
  }) async {
    try {
      final uri = Uri.parse('$baseUrlSync/lodge/report').replace(
        queryParameters: {
          if (startDate != null) 'start_date': startDate,
          if (endDate != null) 'end_date': endDate,
          if (locationId != null) 'location_id': locationId.toString(),
        },
      );
      final response = await http.get(uri, headers: await _getHeaders());
      return _handleResponse<LodgeReport>(
          response, (data) => LodgeReport.fromJson(data));
    } catch (e) {
      return ApiResponse.error(message: 'Connection error: $e');
    }
  }

  Future<ApiResponse<LodgeForecast>> getLodgeForecast({
    double? occupancy,
    int? locationId,
  }) async {
    try {
      final uri = Uri.parse('$baseUrlSync/lodge/forecast').replace(
        queryParameters: {
          if (occupancy != null) 'occupancy': occupancy.round().toString(),
          if (locationId != null) 'location_id': locationId.toString(),
        },
      );
      final response = await http.get(uri, headers: await _getHeaders());
      return _handleResponse<LodgeForecast>(
          response, (data) => LodgeForecast.fromJson(data));
    } catch (e) {
      return ApiResponse.error(message: 'Connection error: $e');
    }
  }

  Future<ApiResponse<LodgeMessagesSettings>> getLodgeMessagesSettings() async {
    try {
      final response = await http.get(
        Uri.parse('$baseUrlSync/lodge/messages/settings'),
        headers: await _getHeaders(),
      );
      return _handleResponse<LodgeMessagesSettings>(
          response, (data) => LodgeMessagesSettings.fromJson(data));
    } catch (e) {
      return ApiResponse.error(message: 'Connection error: $e');
    }
  }

  /// All fields optional -- partial updates only touch the keys sent.
  Future<ApiResponse<LodgeMessagesSettings>> saveLodgeMessagesSettings({
    bool? enabled,
    String? channel,
    String? smsName,
    Map<String, Map<String, dynamic>>? events,
    Map<String, dynamic>? boss,
  }) async {
    try {
      final response = await http.post(
        Uri.parse('$baseUrlSync/lodge/messages/settings'),
        headers: await _getHeaders(),
        body: json.encode({
          if (enabled != null) 'enabled': enabled,
          if (channel != null) 'channel': channel,
          if (smsName != null) 'sms_name': smsName,
          if (events != null) 'events': events,
          if (boss != null) 'boss': boss,
        }),
      );
      return _handleResponse<LodgeMessagesSettings>(
          response, (data) => LodgeMessagesSettings.fromJson(data));
    } catch (e) {
      return ApiResponse.error(message: 'Connection error: $e');
    }
  }

  Future<ApiResponse<LodgeMessagesStatus>> linkLodgeMessagesAccount({
    required String email,
    required String password,
  }) async {
    try {
      final response = await http.post(
        Uri.parse('$baseUrlSync/lodge/messages/link'),
        headers: await _getHeaders(),
        body: json.encode({'email': email, 'password': password}),
      );
      return _handleResponse<LodgeMessagesStatus>(
          response, (data) => _unwrapLodgeMessagesStatus(data));
    } catch (e) {
      return ApiResponse.error(message: 'Connection error: $e');
    }
  }

  Future<ApiResponse<LodgeMessagesStatus>> registerLodgeMessagesAccount({
    required String orgName,
    required String name,
    required String email,
    required String phone,
    required String password,
  }) async {
    try {
      final response = await http.post(
        Uri.parse('$baseUrlSync/lodge/messages/register'),
        headers: await _getHeaders(),
        body: json.encode({
          'org_name': orgName,
          'name': name,
          'email': email,
          'phone': phone,
          'password': password,
        }),
      );
      return _handleResponse<LodgeMessagesStatus>(
          response, (data) => _unwrapLodgeMessagesStatus(data));
    } catch (e) {
      return ApiResponse.error(message: 'Connection error: $e');
    }
  }

  /// [preview] true returns the rendered text without sending anything;
  /// false actually sends (event `day_close` sends the boss report, and
  /// skips [bookingId]).
  Future<ApiResponse<Map<String, dynamic>>> testLodgeMessage({
    required String event,
    int? bookingId,
    String? phone,
    bool preview = false,
  }) async {
    try {
      final response = await http.post(
        Uri.parse('$baseUrlSync/lodge/messages/test'),
        headers: await _getHeaders(),
        body: json.encode({
          'event': event,
          if (bookingId != null) 'booking_id': bookingId,
          if (phone != null) 'phone': phone,
          'preview': preview,
        }),
      );
      return _handleResponse<Map<String, dynamic>>(response, (data) => data);
    } catch (e) {
      return ApiResponse.error(message: 'Connection error: $e');
    }
  }

  Future<ApiResponse<List<LodgeMessageLogEntry>>> getLodgeMessagesLog(
      {int limit = 50}) async {
    try {
      final uri = Uri.parse('$baseUrlSync/lodge/messages/log')
          .replace(queryParameters: {'limit': limit.toString()});
      final response = await http.get(uri, headers: await _getHeaders());
      return _handleResponse<List<LodgeMessageLogEntry>>(
        response,
        (data) => (data['messages'] as List<dynamic>? ?? [])
            .map((m) =>
                LodgeMessageLogEntry.fromJson(Map<String, dynamic>.from(m)))
            .toList(),
      );
    } catch (e) {
      return ApiResponse.error(message: 'Connection error: $e');
    }
  }
}

int _toLodgeInt(dynamic v) {
  if (v is int) return v;
  return int.tryParse(v?.toString() ?? '') ?? 0;
}

/// Every booking-returning Lodge endpoint wraps the object as
/// `{"booking": {...}}` rather than sending its fields at the top level of
/// `data` (confirmed against the live API and the backend controller source,
/// application/controllers/api/Lodge.php -- every booking_* action calls
/// `send_response(array('booking' => $this->_booking_out(...)), ...)`).
/// Falls back to flat for safety, but the nested case is the real one.
LodgeBooking _unwrapLodgeBooking(Map<String, dynamic> data) {
  final inner = data['booking'];
  return LodgeBooking.fromJson(
      inner is Map ? Map<String, dynamic>.from(inner) : data);
}

/// Same wrapper pattern as [_unwrapLodgeBooking], for room_save/room_status
/// (`{"room": {...}}`).
LodgeRoom _unwrapLodgeRoom(Map<String, dynamic> data) {
  final inner = data['room'];
  return LodgeRoom.fromJson(
      inner is Map ? Map<String, dynamic>.from(inner) : data);
}

/// Same wrapper pattern as [_unwrapLodgeBooking], for payment_update
/// (`{"payment": {...}}`).
LodgePayment _unwrapLodgePayment(Map<String, dynamic> data) {
  final inner = data['payment'];
  return LodgePayment.fromJson(
      inner is Map ? Map<String, dynamic>.from(inner) : data);
}

/// Same wrapper pattern as [_unwrapLodgeBooking], for messages/link and
/// messages/register (`{"status": {...}}`).
LodgeMessagesStatus _unwrapLodgeMessagesStatus(Map<String, dynamic> data) {
  final inner = data['status'];
  return LodgeMessagesStatus.fromJson(
      inner is Map ? Map<String, dynamic>.from(inner) : data);
}
