import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

import '../models/local_account.dart';
import '../models/meal_record.dart';

class ApiException implements Exception {
  const ApiException(this.message, {this.statusCode});

  final String message;
  final int? statusCode;

  @override
  String toString() => message;
}

class NutriMateApi {
  NutriMateApi({
    http.Client? client,
    String? baseUrl,
    FlutterSecureStorage? secureStorage,
    this.requestTimeout = const Duration(seconds: 20),
  }) : _client = client ?? http.Client(),
       _baseUrl = _normalizeBaseUrl(baseUrl ?? _defaultApiBaseUrl()),
       _secureStorage = secureStorage ?? const FlutterSecureStorage();

  static const _accessKey = 'nutrimate.api.access';
  static const _refreshKey = 'nutrimate.api.refresh';

  final http.Client _client;
  final String _baseUrl;
  final FlutterSecureStorage _secureStorage;
  final Duration requestTimeout;
  SharedPreferences? _preferences;
  String? _accessToken;
  String? _refreshToken;

  static String _defaultApiBaseUrl() {
    const configured = String.fromEnvironment('NUTRIMATE_API_BASE_URL');
    if (configured.isNotEmpty) return configured;
    return !kIsWeb && defaultTargetPlatform == TargetPlatform.android
        ? 'http://10.0.2.2:8000/api/v1/'
        : 'http://127.0.0.1:8000/api/v1/';
  }

  static String _normalizeBaseUrl(String value) =>
      value.endsWith('/') ? value : '$value/';

  Future<void> initialize() async {
    _preferences = await SharedPreferences.getInstance();
    _accessToken = await _loadToken(_accessKey);
    _refreshToken = await _loadToken(_refreshKey);
  }

  Future<String?> _loadToken(String key) async {
    final secureValue = await _secureStorage.read(key: key);
    final legacyValue = _preferences!.getString(key);
    if (secureValue != null) {
      if (legacyValue != null) await _preferences!.remove(key);
      return secureValue;
    }
    if (legacyValue == null) return null;
    await _secureStorage.write(key: key, value: legacyValue);
    await _preferences!.remove(key);
    return legacyValue;
  }

  Future<LocalAccount?> restoreSession() async {
    if (_accessToken == null) return null;
    try {
      return await currentUser();
    } on ApiException catch (error) {
      if (error.statusCode == 401) {
        await logout();
        return null;
      }
      rethrow;
    }
  }

  Future<LocalAccount> register({
    required String name,
    required String email,
    required String password,
  }) async {
    await _request(
      'POST',
      'auth/register/',
      body: {'name': name.trim(), 'email': email.trim(), 'password': password},
      authenticated: false,
    );
    return login(email, password);
  }

  Future<LocalAccount> login(String email, String password) async {
    final result = await _request(
      'POST',
      'auth/token/',
      body: {'email': email.trim(), 'password': password},
      authenticated: false,
    );
    _accessToken = result['access'] as String?;
    _refreshToken = result['refresh'] as String?;
    if (_accessToken == null || _refreshToken == null) {
      throw const ApiException(
        'The server returned an invalid login response.',
      );
    }
    await _secureStorage.write(key: _accessKey, value: _accessToken);
    await _secureStorage.write(key: _refreshKey, value: _refreshToken);
    return currentUser();
  }

  Future<void> logout() async {
    _accessToken = null;
    _refreshToken = null;
    await _secureStorage.delete(key: _accessKey);
    await _secureStorage.delete(key: _refreshKey);
    await _preferences?.remove(_accessKey);
    await _preferences?.remove(_refreshKey);
  }

  Future<LocalAccount> currentUser() async =>
      LocalAccount.fromJson(await _request('GET', 'auth/me/'));

  Future<Map<String, dynamic>> exportMyData() =>
      _request('GET', 'auth/export/');

  Future<LocalAccount> updateProfile({
    required String name,
    required Map<String, dynamic> preferences,
  }) async => LocalAccount.fromJson(
    await _request(
      'PATCH',
      'auth/me/',
      body: {'name': name.trim(), 'preferences': preferences},
    ),
  );

  Future<void> changePassword({
    required String currentPassword,
    required String newPassword,
  }) async {
    await _request(
      'POST',
      'auth/change-password/',
      body: {'current_password': currentPassword, 'new_password': newPassword},
    );
  }

  Future<void> requestEmailVerification() async {
    await _request('POST', 'auth/email/verification/request/', body: {});
  }

  Future<LocalAccount> confirmEmailVerification(String code) async =>
      LocalAccount.fromJson(
        await _request(
          'POST',
          'auth/email/verification/confirm/',
          body: {'code': code},
        ),
      );

  Future<void> requestPasswordReset(String email) async {
    await _request(
      'POST',
      'auth/password/reset/request/',
      body: {'email': email.trim()},
      authenticated: false,
    );
  }

  Future<void> confirmPasswordReset({
    required String email,
    required String code,
    required String newPassword,
  }) async {
    await _request(
      'POST',
      'auth/password/reset/confirm/',
      body: {'email': email.trim(), 'code': code, 'new_password': newPassword},
      authenticated: false,
    );
  }

  Future<void> deleteAccount(String password) async {
    await _request('DELETE', 'auth/account/', body: {'password': password});
  }

  Future<Map<String, dynamic>> adminDashboard() =>
      _request('GET', 'admin/dashboard/');

  Future<Map<String, dynamic>> adminReport({
    required DateTime start,
    required DateTime end,
  }) {
    final query = Uri(
      queryParameters: {
        'start': _dateQueryValue(start),
        'end': _dateQueryValue(end),
      },
    ).query;
    return _request('GET', 'admin/reports/?$query');
  }

  String _dateQueryValue(DateTime value) =>
      '${value.year.toString().padLeft(4, '0')}-'
      '${value.month.toString().padLeft(2, '0')}-'
      '${value.day.toString().padLeft(2, '0')}';

  Future<List<Map<String, dynamic>>> articles() => _requestList('content/');

  Future<List<Map<String, dynamic>>> recommendations() =>
      _requestList('recommendations/');

  Future<List<Map<String, dynamic>>> announcements() =>
      _requestList('announcements/');

  Future<List<Map<String, dynamic>>> adminAuditEvents() =>
      _requestList('admin/audit/');

  Future<Map<String, dynamic>> saveAdminResource(
    String resource,
    Map<String, dynamic> values, {
    int? id,
  }) => _request(
    id == null ? 'POST' : 'PATCH',
    id == null ? '$resource/' : '$resource/$id/',
    body: values,
  );

  Future<void> deleteAdminResource(String resource, int id) async {
    await _request('DELETE', '$resource/$id/');
  }

  Future<List<LocalAccount>> adminUsers({String search = ''}) async {
    final query = search.trim().isEmpty
        ? ''
        : '?search=${Uri.encodeQueryComponent(search.trim())}';
    final rows = await _requestList('admin/users/$query');
    return rows.map(LocalAccount.fromJson).toList();
  }

  Future<LocalAccount> setAccountActive(
    LocalAccount account, {
    required bool active,
  }) async => LocalAccount.fromJson(
    await _request(
      'PATCH',
      'admin/users/${account.id}/',
      body: {'is_active': active},
    ),
  );

  Future<LocalAccount> createAdminUser({
    required String name,
    required String email,
    required String password,
  }) async => LocalAccount.fromJson(
    await _request(
      'POST',
      'admin/users/create/',
      body: {'name': name, 'email': email, 'password': password},
    ),
  );

  Future<List<Map<String, dynamic>>> categories() =>
      _requestList('categories/');

  Future<Map<String, dynamic>> createCategory(String name) =>
      _request('POST', 'categories/', body: {'name': name});

  Future<void> deleteCategory(int id) async {
    await _request('DELETE', 'categories/$id/');
  }

  Future<Map<String, dynamic>> updateCategory(int id, {required bool active}) =>
      _request('PATCH', 'categories/$id/', body: {'is_active': active});

  Future<List<Map<String, dynamic>>> foods({
    String search = '',
    int? categoryId,
    String? barcode,
  }) async {
    final parameters = <String, String>{};
    if (search.trim().isNotEmpty) parameters['search'] = search.trim();
    if (categoryId != null) parameters['category'] = '$categoryId';
    if (barcode != null && barcode.trim().isNotEmpty) {
      parameters['barcode'] = barcode.trim();
    }
    final suffix = parameters.isEmpty
        ? ''
        : '?${Uri(queryParameters: parameters).query}';
    return _requestList('foods/$suffix');
  }

  Future<Map<String, dynamic>> saveFood(Map<String, dynamic> food, {int? id}) =>
      _request(
        id == null ? 'POST' : 'PATCH',
        id == null ? 'foods/' : 'foods/$id/',
        body: food,
      );

  Future<void> deleteFood(int id) async {
    await _request('DELETE', 'foods/$id/');
  }

  Future<List<MealRecord>> meals() async =>
      (await _requestList('meals/')).map(MealRecord.fromJson).toList();

  Future<MealRecord> createMeal(MealRecord meal) async => MealRecord.fromJson(
    await _request('POST', 'meals/', body: _mealPayload(meal)),
  );

  Future<MealRecord> updateMeal(String id, MealRecord meal) async =>
      MealRecord.fromJson(
        await _request('PATCH', 'meals/$id/', body: _mealPayload(meal)),
      );

  Future<void> deleteMeal(MealRecord meal) async {
    await _request('DELETE', 'meals/${meal.id}/');
  }

  Map<String, dynamic> _mealPayload(MealRecord meal) => {
    if (meal.foodId != null) 'food': meal.foodId,
    if (meal.foodId != null) 'servings': meal.servings,
    'name': meal.name,
    'category': meal.category,
    'calories': meal.calories,
    'protein': meal.protein,
    'carbs': meal.carbs,
    'fat': meal.fat,
    'notes': meal.notes,
    'created_at': meal.createdAt.toUtc().toIso8601String(),
  };

  Future<Map<String, dynamic>> dailyWater(DateTime date) {
    final dateValue = _dateQueryValue(date);
    return _request('GET', 'water/daily/?date=$dateValue');
  }

  Future<int> todayWater() async {
    final result = await todayWaterDetails();
    return result['amount_ml'] as int? ?? 0;
  }

  Future<Map<String, dynamic>> todayWaterDetails() =>
      _request('GET', 'water/today/');

  Future<int> setTodayWater(int amountMl) async {
    final result = await _request(
      'PUT',
      'water/today/',
      body: {'amount_ml': amountMl},
    );
    return result['amount_ml'] as int;
  }

  Future<List<Map<String, dynamic>>> waterEntries() =>
      _requestList('water/entries/');

  Future<Map<String, dynamic>> createWaterEntry(
    int amountMl, {
    DateTime? recordedAt,
  }) => _request(
    'POST',
    'water/entries/',
    body: {
      'amount_ml': amountMl,
      if (recordedAt != null)
        'recorded_at': recordedAt.toUtc().toIso8601String(),
    },
  );

  Future<Map<String, dynamic>> updateWaterEntry(
    int id, {
    required int amountMl,
  }) => _request('PATCH', 'water/entries/$id/', body: {'amount_ml': amountMl});

  Future<void> deleteWaterEntry(int id) async {
    await _request('DELETE', 'water/entries/$id/');
  }

  Future<List<Map<String, dynamic>>> measurements() =>
      _requestList('measurements/');

  Future<Map<String, dynamic>> createMeasurement({
    required double weightKg,
    double? heightCm,
  }) => _request(
    'POST',
    'measurements/',
    body: {'weight_kg': weightKg, 'height_cm': ?heightCm},
  );

  Future<Map<String, dynamic>> updateMeasurement(
    int id, {
    required double weightKg,
    double? heightCm,
  }) => _request(
    'PATCH',
    'measurements/$id/',
    body: {'weight_kg': weightKg, 'height_cm': heightCm},
  );

  Future<void> deleteMeasurement(int id) async {
    await _request('DELETE', 'measurements/$id/');
  }

  Future<Map<String, dynamic>> _request(
    String method,
    String path, {
    Map<String, dynamic>? body,
    bool authenticated = true,
    bool retryUnauthorized = true,
  }) async {
    final uri = _requestUri(path);
    final headers = <String, String>{'Accept': 'application/json'};
    if (body != null) headers['Content-Type'] = 'application/json';
    if (authenticated && _accessToken != null) {
      headers['Authorization'] = 'Bearer $_accessToken';
    }
    late http.Response response;
    try {
      final request = http.Request(method, uri)
        ..headers.addAll(headers)
        ..body = body == null ? '' : jsonEncode(body);
      response = await _sendRequest(request).timeout(requestTimeout);
    } on http.ClientException catch (error) {
      throw ApiException('Cannot connect to NutriMate API: ${error.message}');
    } on TimeoutException {
      throw const ApiException('The API request timed out. Please try again.');
    } on FormatException {
      throw const ApiException('The API address is invalid.');
    }

    if (response.statusCode == 401 &&
        authenticated &&
        retryUnauthorized &&
        await _refreshAccessToken()) {
      return _request(
        method,
        path,
        body: body,
        authenticated: authenticated,
        retryUnauthorized: false,
      );
    }
    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw ApiException(
        _errorMessage(response),
        statusCode: response.statusCode,
      );
    }
    if (response.bodyBytes.isEmpty) return {};
    final decoded = _decodeResponse(response);
    if (decoded is Map<String, dynamic>) return decoded;
    throw const ApiException('The API returned an unexpected response.');
  }

  Future<List<Map<String, dynamic>>> _requestList(
    String path, {
    bool retryUnauthorized = true,
  }) async {
    final uri = _requestUri(path);
    final headers = <String, String>{'Accept': 'application/json'};
    if (_accessToken != null) {
      headers['Authorization'] = 'Bearer $_accessToken';
    }
    late http.Response response;
    try {
      response = await _client
          .get(uri, headers: headers)
          .timeout(requestTimeout);
    } on http.ClientException catch (error) {
      throw ApiException('Cannot connect to NutriMate API: ${error.message}');
    } on TimeoutException {
      throw const ApiException('The API request timed out. Please try again.');
    }
    if (response.statusCode == 401 &&
        retryUnauthorized &&
        await _refreshAccessToken()) {
      return _requestList(path, retryUnauthorized: false);
    }
    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw ApiException(
        _errorMessage(response),
        statusCode: response.statusCode,
      );
    }
    final decoded = _decodeResponse(response);
    if (decoded is! List<dynamic> ||
        decoded.any((item) => item is! Map<String, dynamic>)) {
      throw const ApiException('The API returned an unexpected list response.');
    }
    return decoded.cast<Map<String, dynamic>>();
  }

  Future<bool> _refreshAccessToken() async {
    final refreshToken = _refreshToken;
    if (refreshToken == null) return false;
    late Map<String, dynamic> response;
    try {
      response = await _request(
        'POST',
        'auth/token/refresh/',
        body: {'refresh': refreshToken},
        authenticated: false,
        retryUnauthorized: false,
      );
    } on ApiException catch (error) {
      if (error.statusCode == 401) {
        await logout();
        return false;
      }
      rethrow;
    }
    final access = response['access'] as String?;
    if (access == null) {
      await logout();
      return false;
    }
    _accessToken = access;
    await _secureStorage.write(key: _accessKey, value: access);
    final refresh = response['refresh'] as String?;
    if (refresh != null) {
      _refreshToken = refresh;
      await _secureStorage.write(key: _refreshKey, value: refresh);
    }
    return true;
  }

  Uri _requestUri(String path) {
    final baseUri = _parseUri(_baseUrl);
    if (kReleaseMode && baseUri.scheme != 'https') {
      throw const ApiException('HTTPS is required in release builds.');
    }
    return _parseUri('$_baseUrl$path');
  }

  Uri _parseUri(String value) {
    try {
      return Uri.parse(value);
    } on FormatException {
      throw const ApiException('The API address is invalid.');
    }
  }

  Object? _decodeResponse(http.Response response) {
    try {
      return jsonDecode(utf8.decode(response.bodyBytes));
    } on FormatException {
      throw const ApiException('The API returned an invalid JSON response.');
    }
  }

  Future<http.Response> _sendRequest(http.Request request) async =>
      http.Response.fromStream(await _client.send(request));

  String _errorMessage(http.Response response) {
    try {
      final decoded = _decodeResponse(response);
      if (decoded is Map<String, dynamic>) {
        final detail = decoded['detail'];
        if (detail is String) return detail;
        final messages = decoded.values
            .expand((value) => value is List ? value : [value])
            .whereType<String>()
            .toList();
        if (messages.isNotEmpty) return messages.join('\n');
      }
    } on ApiException {
      // Use the status-based message below for non-JSON error responses.
    }
    return 'The API request failed (${response.statusCode}).';
  }
}
