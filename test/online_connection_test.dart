import 'dart:convert';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:promoter_kiosk/core/network/api_client.dart';
import 'package:promoter_kiosk/core/security/token_store.dart';
import 'package:promoter_kiosk/features/attendance/data/attendance_tracking_service.dart';
import 'package:promoter_kiosk/features/authentication/data/offline_access_service.dart';
import 'package:promoter_kiosk/features/authentication/data/repositories/auth_repository_impl.dart';
import 'package:promoter_kiosk/features/sales/data/offline_sales_queue.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  sqfliteFfiInit();
  databaseFactory = databaseFactoryFfi;

  test('online sign-in resets offline mode and uses the API', () async {
    FlutterSecureStorage.setMockInitialValues({
      'profile_backend_disabled': 'true',
    });
    final tokens = TokenStore(const FlutterSecureStorage());
    addTearDown(tokens.dispose);
    expect(await tokens.isBackendDisabled(), isFalse);
    await tokens.setBackendDisabled(true);

    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    final requests = <String>[];
    final payloads = <Object?>[];
    final headers = <String?>[];
    server.listen((request) async {
      requests.add(request.uri.path);
      headers.add(request.headers.value(HttpHeaders.authorizationHeader));
      final body = await utf8.decoder.bind(request).join();
      if (body.isNotEmpty) payloads.add(jsonDecode(body));
      final response = request.response;
      response.headers.contentType = ContentType.json;
      response.write(
        request.uri.path.endsWith('/login')
            ? jsonEncode({
              'accessToken': 'test-access',
              'refreshToken': 'test-refresh',
              'accessExpiresAt': '2099-01-01T00:00:00Z',
            })
            : '[]',
      );
      await response.close();
    });

    final api = ApiClient(
      tokens,
      baseUrl: 'http://127.0.0.1:${server.port}/api/v1',
    );
    final queue = OfflineSalesQueue.open(databaseFile: inMemoryDatabasePath);
    addTearDown(() async => (await queue).close());
    final auth = AuthRepositoryImpl(
      api: api,
      tokens: tokens,
      offlineAccess: OfflineAccessService(queue: queue),
      attendance: AttendanceTrackingService(
        api: api,
        tokens: tokens,
        queue: queue,
      ),
    );

    await expectLater(
      api.getProducts(),
      throwsA(
        isA<DioException>().having(
          (error) => error.type,
          'type',
          DioExceptionType.cancel,
        ),
      ),
    );
    await auth.signIn('employee', 'account-password');
    expect(await tokens.isBackendDisabled(), isFalse);
    expect(await api.getProducts(), isEmpty);
    expect(requests, ['/api/v1/auth/login', '/api/v1/products']);
    expect(payloads.single, {
      'login': 'employee',
      'password': 'account-password',
    });
    expect(headers.last, 'Bearer test-access');
    expect(
      api.locationUploadUrl,
      'http://127.0.0.1:${server.port}/api/v1/promoter/location-events/batch',
    );
  });
}
