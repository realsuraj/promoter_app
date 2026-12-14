import 'package:dio/dio.dart';
import '../../../../core/network/api_client.dart';
import '../../../../core/security/token_store.dart';
import '../../../attendance/data/attendance_tracking_service.dart';
import '../offline_access_service.dart';
import '../../domain/repositories/auth_repository.dart';

class AuthRepositoryImpl implements AuthRepository {
  AuthRepositoryImpl({
    required this.api,
    required this.tokens,
    required this.offlineAccess,
    required this.attendance,
  });
  final ApiClient api;
  final TokenStore tokens;
  final OfflineAccessService offlineAccess;
  final AttendanceTrackingService attendance;

  bool _requiresPasswordChange = false;
  @override
  bool get requiresPasswordChange => _requiresPasswordChange;

  @override
  Future<bool> restoreSession() async {
    if (await tokens.isOfflineSession()) {
      final ownerId = await tokens.userId();
      final accessId = await tokens.importedAccessId();
      if (ownerId != null &&
          accessId != null &&
          await offlineAccess.hasAccess(ownerId, accessId))
        return true;
      await tokens.clear();
      return false;
    }
    final access = await tokens.accessToken();
    final expires = await tokens.accessExpiresAt();
    if (access != null &&
        access.isNotEmpty &&
        await tokens.isBackendDisabled()) {
      _requiresPasswordChange = await tokens.passwordChangeRequired();
      return true;
    }
    if (access != null && access.isNotEmpty && expires != null) {
      final expiry = DateTime.tryParse(expires)?.toUtc();
      if (expiry != null &&
          expiry.isAfter(
            DateTime.now().toUtc().add(const Duration(seconds: 20)),
          )) {
        _requiresPasswordChange = await tokens.passwordChangeRequired();
        return true;
      }
    }
    final refresh = await tokens.refreshToken();
    if (refresh == null || refresh.isEmpty) return false;
    try {
      final next = await api.refresh(refresh);
      await tokens.save(
        access: next.accessToken,
        refresh: next.refreshToken,
        expiresAt: next.accessExpiresAt,
      );
      _requiresPasswordChange = await tokens.passwordChangeRequired();
      return true;
    } catch (error) {
      if (error is DioException && error.response?.statusCode == 401)
        await tokens.clear();
      final status = error is DioException ? error.response?.statusCode : null;
      if (access != null &&
          access.isNotEmpty &&
          (status == null || status >= 500)) {
        _requiresPasswordChange = await tokens.passwordChangeRequired();
        return true;
      }
      return false;
    }
  }

  @override
  Future<void> signInWithAccessFile(List<int> bytes, String password) async {
    final package = await offlineAccess.importFile(bytes, password);
    final profile = package['profile'] as Map;
    await tokens.clear();
    await tokens.beginOfflineSession(
      userId: profile['id'] as String,
      displayName: profile['fullName'] as String,
      locationId: profile['locationId'] as String,
      locationName: profile['locationName'] as String,
      accessId: package['accessId'] as String,
    );
    _requiresPasswordChange = false;
  }

  @override
  Future<void> signIn(String login, String password) async {
    final next = await api.login(login, password);
    await tokens.save(
      access: next.accessToken,
      refresh: next.refreshToken,
      expiresAt: next.accessExpiresAt,
    );
    await tokens.setBackendDisabled(false);
    await tokens.setLastLoginName(login);
    _requiresPasswordChange = await tokens.passwordChangeRequired();
    if (!_requiresPasswordChange) await _cacheOnlineProfile();
  }

  Future<void> _cacheOnlineProfile() async {
    try {
      final ownerId = await tokens.userId();
      if (ownerId != null) await offlineAccess.cacheOnlineProfile(api, ownerId);
    } catch (_) {}
  }

  @override
  Future<void> changePassword(
    String currentPassword,
    String newPassword,
  ) async {
    if (await tokens.isOfflineSession())
      throw StateError('Ask your administrator for a new file password.');
    final next = await api.changePassword(
      currentPassword: currentPassword,
      newPassword: newPassword,
    );
    await tokens.save(
      access: next.accessToken,
      refresh: next.refreshToken,
      expiresAt: next.accessExpiresAt,
    );
    _requiresPasswordChange = false;
    await _cacheOnlineProfile();
  }

  @override
  Future<void> signOut() async {
    await attendance.punchOut();
    final refresh = await tokens.refreshToken();
    if (!await tokens.isOfflineSession() && refresh != null) {
      try {
        await api.logout(refresh);
      } catch (_) {}
    }
    await tokens.clear();
    _requiresPasswordChange = false;
  }
}
