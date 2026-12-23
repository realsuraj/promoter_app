import 'dart:typed_data';
import 'dart:convert';

import 'package:dio/dio.dart';

import '../security/token_store.dart';
import '../../features/authentication/domain/auth_tokens.dart';
import '../../features/inventory/domain/inventory.dart';
import '../../features/sales/domain/models.dart';
import '../../features/sales/domain/promoter_models.dart';

class ApiClient {
  static const _defaultBaseUrl = String.fromEnvironment(
    'API_BASE_URL',
    defaultValue: 'https://backenduidadmin.udiservice.com/api/v1',
  );

  ApiClient(this._tokens, {String baseUrl = _defaultBaseUrl})
    : _dio = Dio(
        BaseOptions(
          baseUrl: baseUrl,
          connectTimeout: const Duration(seconds: 12),
          receiveTimeout: const Duration(seconds: 20),
          headers: const {'Accept': 'application/json'},
        ),
      ),
      _publicDio = Dio(
        BaseOptions(
          baseUrl: baseUrl,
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
        if (await _tokens.isOfflineSession()) {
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
        final expectedOwner = options.extra['inventoryOwner'];
        if (expectedOwner != null &&
            TokenStore.userIdFromAccessToken(token) != expectedOwner) {
          handler.reject(
            DioException(
              requestOptions: options,
              type: DioExceptionType.cancel,
              message: 'The inventory account changed.',
            ),
          );
          return;
        }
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
        final request = error.requestOptions;
        try {
          final access = await _tokens.accessToken();
          // Another request may already have rotated this session's tokens.
          final refreshed =
              access != null &&
                      request.headers['Authorization'] != 'Bearer $access'
                  ? access
                  : (await _refreshOnce()).accessToken;
          request.headers['Authorization'] = 'Bearer $refreshed';
        } catch (refreshError) {
          if (refreshError is DioException &&
              refreshError.response?.statusCode == 401) {
            await _tokens.clear();
          }
          handler.next(error);
          return;
        }
        request.extra['retried'] = true;
        if (request.data is FormData) {
          request.data = (request.data as FormData).clone();
          request.headers.remove(Headers.contentLengthHeader);
        }
        try {
          handler.resolve(await _dio.fetch<dynamic>(request));
        } on DioException catch (retryError) {
          handler.reject(retryError);
        }
      },
    );
    _dio.interceptors.add(backendGuard);
  }

  final TokenStore _tokens;
  final Dio _dio;
  final Dio _publicDio;
  Future<AuthTokens>? _refreshing;

  Future<AuthTokens> login(
    String login,
    String password, {
    String? role,
  }) async {
    final response = await _publicDio.post<Map<String, dynamic>>(
      '/auth/login',
      data: {
        'login': login,
        'password': password,
        if (role != null) 'role': role,
      },
    );
    return AuthTokens.fromJson(response.data!);
  }

  Future<Map<String, dynamic>> tracker(String tracker, int year) async {
    final response = await _dio.get<Map<String, dynamic>>(
      '/admin/trackers/$tracker',
      queryParameters: {'year': year},
    );
    return response.data!;
  }

  Future<Map<String, dynamic>> addTrackerBrand(String name) async {
    final response = await _dio.post<Map<String, dynamic>>(
      '/admin/trackers/visibility/masters',
      data: {'type': 'brand', 'name': name},
    );
    return response.data!;
  }

  Future<void> saveTracker(
    String tracker,
    Map<String, dynamic> activity,
    Uint8List? photo,
  ) async {
    await _dio.post(
      '/admin/trackers/$tracker',
      data: FormData.fromMap({
        'activity': MultipartFile.fromString(
          jsonEncode(activity),
          contentType: DioMediaType('application', 'json'),
        ),
        if (photo != null)
          'photo': MultipartFile.fromBytes(photo, filename: 'display.jpg'),
      }),
    );
  }

  Future<Uint8List> trackerPhoto(String tracker, int serial) async {
    final response = await _dio.get<List<int>>(
      '/admin/trackers/$tracker/$serial/photo',
      options: Options(responseType: ResponseType.bytes),
    );
    return Uint8List.fromList(response.data!);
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

  Future<double> getCurrentIncentive() async {
    final response = await _dio.get<List<dynamic>>('/promoter/incentives');
    return (response.data ?? []).fold<double>(
      0,
      (total, item) =>
          total + ((item['earned_amount'] as num?)?.toDouble() ?? 0),
    );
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

  Future<InventorySnapshot> getInventory({String? ownerId}) async {
    final response = await _dio.get<Map<String, dynamic>>(
      '/promoter/inventory',
      options: Options(extra: {'inventoryOwner': ownerId}),
    );
    return InventorySnapshot.fromJson(response.data!);
  }

  Future<void> saveInventoryCount({
    String? ownerId,
    required String submissionId,
    required String locationId,
    required InventoryProduct product,
    required InventoryBalance balance,
    required int count,
  }) async {
    await _dio.put<Map<String, dynamic>>(
      '/promoter/inventory/products/${Uri.encodeComponent(product.id)}',
      options: Options(extra: {'inventoryOwner': ownerId}),
      data: {
        'submissionId': submissionId,
        'locationId': locationId,
        'balance': balance.apiValue,
        'quantity': count,
        'expectedQuantity': product.count(balance),
        if (balance == InventoryBalance.boxes)
          'expectedUnitsPerBox': product.unitsPerBox,
      },
    );
  }

  Future<PromoterProfile> getPromoterProfile() async {
    final response = await _dio.get<Map<String, dynamic>>('/promoter/profile');
    return PromoterProfile.fromJson(response.data!);
  }

  Future<String> uploadPromoterPhoto(
    Uint8List jpeg,
    Map<String, Object?> metadata,
  ) async {
    final response = await _dio.post<Map<String, dynamic>>(
      '/promoter/photos',
      data: FormData.fromMap({
        ...metadata,
        'file': MultipartFile.fromBytes(jpeg, filename: 'photo.jpg'),
      }),
    );
    return response.data!['imageUrl'] as String;
  }

  Future<({List<PromoterPhoto> items, String? nextBefore})> getMyPhotos({
    String? before,
  }) async {
    final response = await _dio.get<Map<String, dynamic>>(
      '/promoter/photos',
      queryParameters: {if (before != null) 'before': before},
    );
    final page = response.data!;
    return (
      items:
          (page['items'] as List)
              .map((row) => PromoterPhoto.fromJson(row as Map<String, dynamic>))
              .toList(),
      nextBefore: page['nextBefore'] as String?,
    );
  }

  Future<Uint8List> promoterPhoto(String url, {bool thumbnail = false}) async {
    const prefix = '/api/v1';
    if (!RegExp(r'^/api/v1/photos/[a-f0-9-]{36}$').hasMatch(url)) {
      throw const FormatException('Invalid photo URL.');
    }
    final response = await _dio.get<List<int>>(
      url.substring(prefix.length),
      queryParameters: {if (thumbnail) 'thumbnail': true},
      options: Options(responseType: ResponseType.bytes),
    );
    return Uint8List.fromList(response.data!);
  }

  Future<PromoterProfile> updatePromoterProfile({
    required String fullName,
    required String mobile,
    required String email,
  }) async {
    final response = await _dio.patch<Map<String, dynamic>>(
      '/promoter/profile',
      data: {'fullName': fullName, 'mobile': mobile, 'email': email},
    );
    return PromoterProfile.fromJson(response.data!);
  }

  Future<void> requestKioskCoordinates({
    required String promoterId,
    required String locationId,
    required double latitude,
    required double longitude,
    required double accuracyMeters,
    required DateTime capturedAt,
    required bool mockLocation,
  }) async {
    await _dio.post<void>(
      '/promoter/kiosk-coordinate-requests',
      data: {
        'promoterId': promoterId,
        'locationId': locationId,
        'latitude': latitude,
        'longitude': longitude,
        'accuracyMeters': accuracyMeters,
        'capturedAt': capturedAt.toUtc().toIso8601String(),
        'mockLocation': mockLocation,
      },
    );
  }

  Future<AttendanceSnapshot> getAttendanceToday() async {
    final response = await _dio.get<Map<String, dynamic>>(
      '/promoter/attendance/today',
    );
    return AttendanceSnapshot.fromJson(response.data!);
  }

  Future<Map<String, DateTime>> getAttendanceResets() async {
    final response = await _dio.get<Map<String, dynamic>>(
      '/promoter/attendance/resets',
    );
    return response.data!.map(
      (day, time) => MapEntry(day, DateTime.parse(time as String).toUtc()),
    );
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

  Future<void> reportLocationStatus(String status, String presenceId) async {
    await _dio.post<void>(
      '/promoter/location-status',
      data: {'status': status, 'presenceId': presenceId},
    );
  }

  Future<void> syncLocationPunchTimes(List<Map<String, Object?>> events) async {
    await _dio.post<void>(
      '/promoter/location-events/punch-times',
      data: {'events': events},
    );
  }

  Future<List<String>> syncPunches(List<Map<String, Object?>> punches) async {
    final response = await _dio.post<List<dynamic>>(
      '/promoter/punches',
      data: {'punches': punches},
    );
    return response.data?.whereType<String>().toList() ?? const [];
  }

  Future<Map<String, dynamic>> breakStatus(String presenceId) async {
    final response = await _dio.get<Map<String, dynamic>>(
      '/promoter/breaks',
      queryParameters: {'presenceId': presenceId},
    );
    return response.data!;
  }

  Future<Map<String, dynamic>> startBreak(
    String presenceId,
    String typeId,
    String requestId,
  ) async {
    final response = await _dio.post<Map<String, dynamic>>(
      '/promoter/breaks',
      data: {
        'presenceId': presenceId,
        'typeId': typeId,
        'requestId': requestId,
      },
    );
    return response.data!;
  }

  Future<Map<String, dynamic>> endBreak(String id) async {
    final response = await _dio.post<Map<String, dynamic>>(
      '/promoter/breaks/$id/end',
    );
    return response.data!;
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
    DateTime? createdAt,
  }) async {
    final response = await _dio.post<Map<String, dynamic>>(
      '/sales',
      data: {
        'items': items,
        if (createdAt != null) 'createdAt': createdAt.toUtc().toIso8601String(),
      },
      options: Options(headers: {'Idempotency-Key': idempotencyKey}),
    );
    return response.data!['transactionId'] as String;
  }
}
