import 'package:dio/dio.dart';

import '../security/token_store.dart';
import '../../features/authentication/domain/auth_tokens.dart';
import '../../features/sales/domain/models.dart';
import '../../features/sales/domain/promoter_models.dart';

class ApiClient {
  ApiClient(this._tokens)
    : _dio = Dio(
        BaseOptions(
          baseUrl: const String.fromEnvironment(
            'API_BASE_URL',
            defaultValue: 'http://10.0.2.2:8080/api/v1',
          ),
          connectTimeout: const Duration(seconds: 12),
          receiveTimeout: const Duration(seconds: 20),
          headers: const {'Accept': 'application/json'},
        ),
      ),
      _publicDio = Dio(
        BaseOptions(
          baseUrl: const String.fromEnvironment(
            'API_BASE_URL',
            defaultValue: 'http://10.0.2.2:8080/api/v1',
          ),
          connectTimeout: const Duration(seconds: 12),
          receiveTimeout: const Duration(seconds: 20),
          headers: const {
            'Accept': 'application/json',
            'Content-Type': 'application/json',
          },
        ),
      ) {
    final backendGuard = InterceptorsWrapper(
      onRequest: (options, handler) async {
        if (await _tokens.isBackendDisabled()) {
          handler.reject(
            DioException(
              requestOptions: options,
              type: DioExceptionType.cancel,
              message: 'Backend access is disabled for this application.',
            ),
          );
          return;
        }
        final token = await _tokens.accessToken();
        if (token != null && token.isNotEmpty)
          options.headers['Authorization'] = 'Bearer $token';
        handler.next(options);
      },
      onError: (error, handler) async {
        if (error.response?.statusCode != 401 ||
            error.requestOptions.extra['retried'] == true) {
          handler.next(error);
          return;
        }
        try {
          final next = await _refreshOnce();
          final request = error.requestOptions;
          request.extra['retried'] = true;
          request.headers['Authorization'] = 'Bearer ${next.accessToken}';
          handler.resolve(await _dio.fetch<dynamic>(request));
        } catch (refreshError) {
          if (refreshError is DioException &&
              refreshError.response?.statusCode == 401) {
            await _tokens.clear();
          }
          handler.next(error);
        }
      },
    );
    _dio.interceptors.add(backendGuard);
    // Auth and other public endpoints must respect the same application-wide switch.
    _publicDio.interceptors.add(
      InterceptorsWrapper(
        onRequest: (options, handler) async {
          if (await _tokens.isBackendDisabled()) {
            handler.reject(
              DioException(
                requestOptions: options,
                type: DioExceptionType.cancel,
                message: 'Backend access is disabled for this application.',
              ),
            );
            return;
          }
          handler.next(options);
        },
      ),
    );
  }

  final TokenStore _tokens;
  final Dio _dio;
  final Dio _publicDio;
  Future<AuthTokens>? _refreshing;

  Future<AuthTokens> login(String login, String password) async {
    final response = await _publicDio.post<Map<String, dynamic>>(
      '/auth/login',
      data: {'login': login, 'password': password},
    );
    return AuthTokens.fromJson(response.data!);
  }

  Future<AuthTokens> refresh(String token) async {
    final response = await _publicDio.post<Map<String, dynamic>>(
      '/auth/refresh',
      data: {'refreshToken': token},
    );
    return AuthTokens.fromJson(response.data!);
  }

  Future<AuthTokens> _refreshOnce() {
    if (_refreshing != null) return _refreshing!;
    final future = () async {
      final current = await _tokens.refreshToken();
      if (current == null || current.isEmpty)
        throw StateError('No refresh token is available');
      final next = await refresh(current);
      await _tokens.save(
        access: next.accessToken,
        refresh: next.refreshToken,
        expiresAt: next.accessExpiresAt,
      );
      return next;
    }();
    _refreshing = future;
    return future.whenComplete(() {
      _refreshing = null;
    });
  }

  Future<void> logout(String refreshToken) async {
    await _publicDio.post<void>(
      '/auth/logout',
      data: {'refreshToken': refreshToken},
    );
  }

  Future<AuthTokens> changePassword({
    required String currentPassword,
    required String newPassword,
  }) async {
    final response = await _dio.post<Map<String, dynamic>>(
      '/auth/change-password',
      data: {'currentPassword': currentPassword, 'newPassword': newPassword},
    );
    return AuthTokens.fromJson(response.data!);
  }

  Future<SalesSummary> getSummary() async {
    final response = await _dio.get<Map<String, dynamic>>(
      '/promoter/dashboard',
    );
    return SalesSummary.fromJson(response.data!);
  }

  Future<List<Product>> getProducts() async {
    final response = await _dio.get<List<dynamic>>('/products');
    return response.data!
        .map((item) => Product.fromJson(item as Map<String, dynamic>))
        .toList();
  }

  String get locationUploadUrl {
    final url = _dio.options.baseUrl;
    return (url.endsWith('/') ? url.substring(0, url.length - 1) : url) +
        '/promoter/location-events/batch';
  }

  Future<PromoterProfile> getPromoterProfile() async {
    final response = await _dio.get<Map<String, dynamic>>('/promoter/profile');
    return PromoterProfile.fromJson(response.data!);
  }

  Future<AttendanceSnapshot> getAttendanceToday() async {
    final response = await _dio.get<Map<String, dynamic>>(
      '/promoter/attendance/today',
    );
    return AttendanceSnapshot.fromJson(response.data!);
  }

  Future<List<AttendanceHistoryDay>> getAttendanceHistory() async {
    final response = await _dio.get<List<dynamic>>(
      '/promoter/attendance/history',
    );
    return response.data!
        .map(
          (item) => AttendanceHistoryDay.fromJson(item as Map<String, dynamic>),
        )
        .toList(growable: false);
  }

  Future<List<PromoterTarget>> getTargets() async {
    final response = await _dio.get<List<dynamic>>('/promoter/targets');
    return response.data!
        .map((item) => PromoterTarget.fromJson(item as Map<String, dynamic>))
        .toList(growable: false);
  }

  Future<List<SaleHistory>> getSalesHistory() async {
    final response = await _dio.get<List<dynamic>>('/promoter/sales');
    return response.data!
        .map((item) => SaleHistory.fromJson(item as Map<String, dynamic>))
        .toList(growable: false);
  }

  Future<List<Map<String, dynamic>>> uploadLocationEvents(
    List<Map<String, Object?>> events,
  ) async {
    final response = await _dio.post<List<dynamic>>(
      '/promoter/location-events/batch',
      data: {'events': events},
    );
    return response.data!
        .map((item) => Map<String, dynamic>.from(item as Map))
        .toList(growable: false);
  }

  Future<void> reportLocationStatus(String status) async {
    await _dio.post<void>(
      '/promoter/location-status',
      data: {'status': status},
    );
  }

  Future<void> recordSale({
    required String productId,
    required int quantity,
    required String idempotencyKey,
  }) async {
    await recordSaleItems(
      items: [
        {'productId': productId, 'quantity': quantity},
      ],
      idempotencyKey: idempotencyKey,
    );
  }

  Future<String> recordSaleItems({
    required List<Map<String, Object>> items,
    required String idempotencyKey,
  }) async {
    final response = await _dio.post<Map<String, dynamic>>(
      '/sales',
      data: {'items': items},
      options: Options(headers: {'Idempotency-Key': idempotencyKey}),
    );
    return response.data!['transactionId'] as String;
  }
}
