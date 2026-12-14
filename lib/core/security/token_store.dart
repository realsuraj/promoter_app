import 'dart:async';
import 'dart:convert';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:uuid/uuid.dart';

class TokenStore {
  TokenStore(this._storage);
  final FlutterSecureStorage _storage;
  final _backendModeChanges = StreamController<bool>.broadcast();

  static const _accessKey = 'access_token';
  static const _refreshKey = 'refresh_token';
  static const _expiresKey = 'access_expires_at';
  static const _passwordChangeKey = 'password_change_required';
  static const _deviceIdKey = 'location_device_id';
  static const _locationConsentKey = 'location_collection_consent';
  static const _punchedInAtKey = 'presence_punched_in_at';
  static const _punchedInShiftEndKey = 'presence_punched_in_shift_end';
  static const _punchedPresenceIdKey = 'presence_punched_in_id';
  static const _offlineSessionKey = 'offline_session';
  static const _importedAccessIdKey = 'imported_access_id';
  static const _offlineUserIdKey = 'offline_user_id';
  static const _offlineDisplayNameKey = 'offline_display_name';
  static const _offlineLocationIdKey = 'offline_location_id';
  static const _offlineLocationNameKey = 'offline_location_name';
  static const _lastLoginNameKey = 'last_login_name';
  // The previous key was also set by access-file login and could block the
  // next user from signing in. Only an explicit choice in this session counts.
  static const _backendDisabledKey = 'session_backend_disabled';

  Future<String?> accessToken() => _storage.read(key: _accessKey);
  Future<String?> refreshToken() => _storage.read(key: _refreshKey);
  Future<String?> accessExpiresAt() => _storage.read(key: _expiresKey);
  Future<bool> passwordChangeRequired() async =>
      await _storage.read(key: _passwordChangeKey) == 'true';
  Future<bool> locationConsentGiven() async =>
      await _storage.read(key: _locationConsentKey) == 'true';
  Future<bool> isOfflineSession() async =>
      await _storage.read(key: _offlineSessionKey) == 'true';
  Future<String?> importedAccessId() =>
      _storage.read(key: _importedAccessIdKey);
  Future<bool> isBackendDisabled() async =>
      await _storage.read(key: _backendDisabledKey) == 'true';
  Stream<bool> get backendModeChanges => _backendModeChanges.stream;
  Future<void> setBackendDisabled(bool disabled) async {
    if (disabled) {
      await _storage.write(key: _backendDisabledKey, value: 'true');
    } else {
      await _storage.delete(key: _backendDisabledKey);
    }
    if (!_backendModeChanges.isClosed) _backendModeChanges.add(disabled);
  }

  Future<void> dispose() => _backendModeChanges.close();
  Future<void> setLocationConsentGiven() =>
      _storage.write(key: _locationConsentKey, value: 'true');
  Future<DateTime?> punchedInAt() async =>
      DateTime.tryParse(
        await _storage.read(key: _punchedInAtKey) ?? '',
      )?.toUtc();
  Future<DateTime?> punchedInShiftEnd() async =>
      DateTime.tryParse(
        await _storage.read(key: _punchedInShiftEndKey) ?? '',
      )?.toUtc();
  Future<String?> punchedPresenceId() =>
      _storage.read(key: _punchedPresenceIdKey);
  Future<bool> isPunchedInFor(DateTime shiftEnd) async {
    final punchedAt = await punchedInAt();
    final savedShiftEnd = await punchedInShiftEnd();
    return punchedAt != null &&
        savedShiftEnd != null &&
        punchedAt.isBefore(DateTime.now().toUtc()) &&
        DateTime.now().toUtc().isBefore(savedShiftEnd) &&
        savedShiftEnd.isAtSameMomentAs(shiftEnd.toUtc());
  }

  Future<void> savePunchIn(
    DateTime punchedAt,
    DateTime shiftEnd, {
    String? presenceId,
  }) async {
    await _storage.write(
      key: _punchedInAtKey,
      value: punchedAt.toUtc().toIso8601String(),
    );
    await _storage.write(
      key: _punchedInShiftEndKey,
      value: shiftEnd.toUtc().toIso8601String(),
    );
    if (presenceId != null) {
      await _storage.write(key: _punchedPresenceIdKey, value: presenceId);
    }
  }

  Future<void> clearPunchIn() async {
    await _storage.delete(key: _punchedInAtKey);
    await _storage.delete(key: _punchedInShiftEndKey);
    await _storage.delete(key: _punchedPresenceIdKey);
  }

  Future<String> locationDeviceId() async {
    final existing = await _storage.read(key: _deviceIdKey);
    if (existing != null && existing.isNotEmpty) return existing;
    final created = const Uuid().v4();
    await _storage.write(key: _deviceIdKey, value: created);
    return created;
  }

  Future<void> setPasswordChangeRequired(bool required) =>
      _storage.write(key: _passwordChangeKey, value: required.toString());

  Future<void> setLastLoginName(String loginName) =>
      _storage.write(key: _lastLoginNameKey, value: loginName);
  Future<String?> lastLoginName() => _storage.read(key: _lastLoginNameKey);

  Future<String?> userId() async {
    if (await isOfflineSession()) return _storage.read(key: _offlineUserIdKey);
    return authenticatedUserId();
  }

  Future<String?> authenticatedUserId() async {
    final token = await accessToken();
    if (token == null) return null;
    final parts = token.split('.');
    if (parts.length != 3) return null;
    try {
      final payload = jsonDecode(
        utf8.decode(base64Url.decode(base64Url.normalize(parts[1]))),
      );
      return (payload as Map<String, dynamic>)['sub'] as String?;
    } catch (_) {
      return null;
    }
  }

  Future<void> save({
    required String access,
    required String refresh,
    required String expiresAt,
  }) async {
    await clearOfflineSession();
    await _storage.write(key: _accessKey, value: access);
    await _storage.write(key: _refreshKey, value: refresh);
    await _storage.write(key: _expiresKey, value: expiresAt);
    final required = _passwordChangeClaim(access);
    if (required != null) await setPasswordChangeRequired(required);
  }

  Future<void> clear() async {
    await _storage.delete(key: _backendDisabledKey);
    await _storage.delete(key: _accessKey);
    await _storage.delete(key: _refreshKey);
    await _storage.delete(key: _expiresKey);
    await _storage.delete(key: _passwordChangeKey);
    await _storage.delete(key: _locationConsentKey);
    await _storage.delete(key: _punchedInAtKey);
    await _storage.delete(key: _punchedInShiftEndKey);
    await _storage.delete(key: _punchedPresenceIdKey);
    await _storage.delete(key: _lastLoginNameKey);
    await clearOfflineSession();
  }

  Future<void> beginOfflineSession({
    required String userId,
    required String displayName,
    required String locationId,
    required String locationName,
    required String accessId,
  }) async {
    await _storage.write(key: _offlineUserIdKey, value: userId);
    await _storage.write(key: _offlineDisplayNameKey, value: displayName);
    await _storage.write(key: _offlineLocationIdKey, value: locationId);
    await _storage.write(key: _offlineLocationNameKey, value: locationName);
    await _storage.write(key: _offlineSessionKey, value: 'true');
    await _storage.write(key: _importedAccessIdKey, value: accessId);
  }

  Future<String?> offlineDisplayName() =>
      _storage.read(key: _offlineDisplayNameKey);
  Future<String?> offlineLocationId() =>
      _storage.read(key: _offlineLocationIdKey);
  Future<String?> offlineLocationName() =>
      _storage.read(key: _offlineLocationNameKey);

  Future<void> clearOfflineSession() async {
    await _storage.delete(key: _importedAccessIdKey);
    await _storage.delete(key: _offlineSessionKey);
    await _storage.delete(key: _offlineUserIdKey);
    await _storage.delete(key: _offlineDisplayNameKey);
    await _storage.delete(key: _offlineLocationIdKey);
    await _storage.delete(key: _offlineLocationNameKey);
  }

  bool? _passwordChangeClaim(String token) {
    final parts = token.split('.');
    if (parts.length != 3) return null;
    try {
      final payload = jsonDecode(
        utf8.decode(base64Url.decode(base64Url.normalize(parts[1]))),
      );
      return (payload as Map<String, dynamic>)['password_change_required']
          as bool?;
    } catch (_) {
      return null;
    }
  }
}
