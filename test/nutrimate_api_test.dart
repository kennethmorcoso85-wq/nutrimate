import 'dart:convert';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:nutrimate/models/meal_record.dart';
import 'package:nutrimate/services/nutrimate_api.dart';

http.Response _jsonResponse(int statusCode, Object body) => http.Response(
  jsonEncode(body),
  statusCode,
  headers: {'content-type': 'application/json'},
);

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    FlutterSecureStorage.setMockInitialValues({});
  });

  test(
    'list requests retry once when refreshed access is still rejected',
    () async {
      var listRequests = 0;
      var refreshRequests = 0;
      final api = NutriMateApi(
        baseUrl: 'http://test/api/v1/',
        client: MockClient((request) async {
          if (request.url.path.endsWith('/auth/token/')) {
            return _jsonResponse(200, {
              'access': 'access-token',
              'refresh': 'refresh-token',
            });
          }
          if (request.url.path.endsWith('/auth/token/refresh/')) {
            refreshRequests++;
            return _jsonResponse(200, {
              'access': 'refreshed-token',
              'refresh': 'rotated-refresh-token',
            });
          }
          if (request.url.path.endsWith('/auth/me/')) {
            return _jsonResponse(200, {
              'id': 1,
              'name': 'Test User',
              'email': 'user@example.com',
            });
          }
          if (request.url.path.endsWith('/content/')) {
            listRequests++;
            return _jsonResponse(401, {'detail': 'Invalid token.'});
          }
          return _jsonResponse(404, {'detail': 'Not found.'});
        }),
      );

      await api.initialize();
      await api.login('user@example.com', 'password');

      await expectLater(
        api.articles(),
        throwsA(
          isA<ApiException>().having(
            (error) => error.statusCode,
            'statusCode',
            401,
          ),
        ),
      );
      expect(listRequests, 2);
      expect(refreshRequests, 1);
      expect(
        await const FlutterSecureStorage().read(key: 'nutrimate.api.refresh'),
        'rotated-refresh-token',
      );
    },
  );

  test('legacy preference tokens are migrated into secure storage', () async {
    SharedPreferences.setMockInitialValues({
      'nutrimate.api.access': 'legacy-access',
      'nutrimate.api.refresh': 'legacy-refresh',
    });
    final api = NutriMateApi(baseUrl: 'http://test/api/v1/');

    await api.initialize();

    final preferences = await SharedPreferences.getInstance();
    const secureStorage = FlutterSecureStorage();
    expect(
      await secureStorage.read(key: 'nutrimate.api.access'),
      'legacy-access',
    );
    expect(
      await secureStorage.read(key: 'nutrimate.api.refresh'),
      'legacy-refresh',
    );
    expect(preferences.getString('nutrimate.api.access'), isNull);
    expect(preferences.getString('nutrimate.api.refresh'), isNull);
  });

  test('requests surface timeout and malformed success responses as API errors', () async {
    final slowApi = NutriMateApi(
      baseUrl: 'http://test/api/v1/',
      requestTimeout: const Duration(milliseconds: 1),
      client: MockClient((_) async {
        await Future<void>.delayed(const Duration(milliseconds: 20));
        return _jsonResponse(200, <String, dynamic>{});
      }),
    );
    await slowApi.initialize();
    await expectLater(
      slowApi.adminDashboard(),
      throwsA(
        isA<ApiException>().having(
          (error) => error.message,
          'message',
          contains('timed out'),
        ),
      ),
    );

    final malformedApi = NutriMateApi(
      baseUrl: 'http://test/api/v1/',
      client: MockClient((_) async => http.Response('not json', 200)),
    );
    await malformedApi.initialize();
    await expectLater(
      malformedApi.adminDashboard(),
      throwsA(isA<ApiException>().having(
        (error) => error.message,
        'message',
        contains('invalid JSON'),
      )),
    );
  });

  test('meal and water timestamps are sent as explicit UTC instants', () async {
    final recordedAt = DateTime(2026, 12, 12, 18, 30);
    final received = <Map<String, dynamic>>[];
    final api = NutriMateApi(
      baseUrl: 'http://test/api/v1/',
      client: MockClient((request) async {
        received.add(jsonDecode(request.body) as Map<String, dynamic>);
        if (request.url.path.endsWith('/meals/')) {
          return _jsonResponse(201, {
            'id': 1,
            'name': 'Soup',
            'category': 'Dinner',
            'calories': 100,
            'protein': 5,
            'carbs': 10,
            'fat': 2,
            'created_at': recordedAt.toUtc().toIso8601String(),
          });
        }
        return _jsonResponse(201, {
          'id': 2,
          'amount_ml': 250,
          'recorded_at': recordedAt.toUtc().toIso8601String(),
        });
      }),
    );
    await api.initialize();
    await api.createMeal(
      MealRecord(
        name: 'Soup',
        category: 'Dinner',
        calories: 100,
        protein: 5,
        carbs: 10,
        fat: 2,
        createdAt: recordedAt,
      ),
    );
    await api.createWaterEntry(250, recordedAt: recordedAt);

    for (final body in received) {
      final timestamp =
          body['created_at'] as String? ?? body['recorded_at'] as String;
      expect(
        DateTime.parse(timestamp).toUtc(),
        recordedAt.toUtc(),
      );
    }
  });
}
