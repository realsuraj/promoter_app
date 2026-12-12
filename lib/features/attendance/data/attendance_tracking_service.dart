import 'dart:async';
import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:geolocator/geolocator.dart';
import 'package:uuid/uuid.dart';

import '../../../core/network/api_client.dart';
import '../../../core/security/token_store.dart';
import '../../sales/data/offline_sales_queue.dart';
import '../../sales/domain/promoter_models.dart';

class AttendanceTrackingService {
  AttendanceTrackingService({
    required ApiClient api,
    required TokenStore tokens,
    required Future<OfflineSalesQueue> queue,
  }) : _api = api,
       _tokens = tokens,
       _queue = queue;

  final ApiClient _api;
  final TokenStore _tokens;
  final Future<OfflineSalesQueue> _queue;
  Timer? _authorizationTimer;
  StreamSubscription<Position>? _positionSubscription;
  bool _checkingAuthorization = false;
  bool _recordingPosition = false;
  Stopwatch? _authorizationAge;
  Duration _authorizationLifetime = Duration.zero;
  PromoterProfile? _trackingProfile;
  String? _nativeConfiguration;
  int _generation = 0;
  static const _android = MethodChannel('promoter_kiosk/attendance');
  static const _sampleInterval = Duration(minutes: 15);
  bool get _cachedAuthorizationValid =>
      _authorizationAge != null &&
      _authorizationAge!.elapsed < _authorizationLifetime;

  Future<void> resumeIfPunchedIn() async {
    _nativeConfiguration = null;
    final offlineMode =
        await _tokens.isOfflineSession() || await _tokens.isBackendDisabled();
    final ownerId = await _tokens.userId();
    if (!offlineMode && ownerId != null) {
      try {
        await _syncPending(ownerId);
      } on DioException {
        // Keep queued samples for the next online opportunity.
      }
    }
    final punchedAt = await _tokens.punchedInAt();
    final shiftEnd = await _tokens.punchedInShiftEnd();
    final now = DateTime.now().toUtc();
    if (punchedAt != null &&
        shiftEnd != null &&
        punchedAt.isBefore(now) &&
        now.isBefore(shiftEnd)) {
      await start();
    }
  }

  Future<void> start() async {
    if (_authorizationTimer != null) {
      await _refreshAuthorization();
      return;
    }
    _authorizationTimer = Timer.periodic(
      const Duration(seconds: 30),
      (_) => unawaited(
        _refreshAuthorization().catchError((Object error) {
          debugPrint('Attendance authorization refresh failed: $error');
        }),
      ),
    );
    await _refreshAuthorization();
  }

  Future<void> punchIn() async {
    final offlineMode =
        await _tokens.isOfflineSession() || await _tokens.isBackendDisabled();
    final ownerId = await _tokens.userId();
    if (ownerId == null) throw StateError('Sign in before punching in.');
    if (!await _tokens.locationConsentGiven()) {
      throw StateError('Enable location access before punching in.');
    }

    late final PromoterProfile profile;
    late final DateTime? shiftEnd;
    final now = DateTime.now();
    if (offlineMode) {
      final cached = await (await _queue).localProfile(ownerId);
      if (cached == null)
        throw StateError('No local promoter profile is available.');
      profile = await _withLocalTargetLocation(
        ownerId,
        PromoterProfile.fromJson(cached),
      );
      shiftEnd = _nextShiftEnd(profile, now);
    } else {
      profile = await _withLocalTargetLocation(
        ownerId,
        await _api.getPromoterProfile(),
      );
      // Punching in records the actual arrival time at any hour. The assigned
      // shift still controls when GPS evidence is authorized below.
      shiftEnd = _nextShiftEnd(profile, now);
    }
    if (!profile.hasLocationAndShift) {
      throw StateError('Ask your administrator to assign a kiosk and shift.');
    }
    if (!profile.hasGeofence) {
      throw StateError(
        'Set the kiosk coordinates from the Sales screen before punching in.',
      );
    }
    if (shiftEnd == null) {
      throw StateError('Could not determine your next shift end.');
    }
    if (!await Geolocator.isLocationServiceEnabled()) {
      throw StateError('Turn on GPS before punching in.');
    }
    if (await Geolocator.checkPermission() != LocationPermission.always ||
        await Geolocator.getLocationAccuracy() !=
            LocationAccuracyStatus.precise) {
      throw StateError('Allow precise background location before punching in.');
    }
    if (defaultTargetPlatform == TargetPlatform.android) {
      final allowed = await const MethodChannel(
        'promoter_kiosk/notifications',
      ).invokeMethod<bool>('requestAttendanceNotificationPermission');
      if (allowed != true) {
        throw StateError(
          'Allow notifications for background attendance tracking.',
        );
      }
    }

    final punchedAt = DateTime.now().toUtc();
    final queue = await _queue;
    var presenceId = await queue.openPresenceId(ownerId);
    if (presenceId == null) {
      final newPresenceId = const Uuid().v4();
      try {
        await queue.checkIn(ownerId, newPresenceId);
        presenceId = newPresenceId;
      } catch (_) {
        // Punching in still works if this account has no import grant yet.
      }
    }
    await _tokens.savePunchIn(punchedAt, shiftEnd, presenceId: presenceId);
    try {
      await start();
    } catch (_) {
      await punchOut();
      rethrow;
    }
    // Android collects and commits fixes in its own foreground service.
    if (defaultTargetPlatform == TargetPlatform.android) return;
    try {
      final position = await Geolocator.getCurrentPosition(
        locationSettings: _locationSettings(),
      );
      await _recordPosition(position);
    } catch (_) {
      // The active location stream will save the first available fix.
    }
  }

  Future<void> punchOut() async {
    try {
      await stop();
      final ownerId = await _tokens.userId();
      final presenceId = await _tokens.punchedPresenceId();
      if (ownerId != null && presenceId != null) {
        try {
          await (await _queue).checkOut(ownerId, presenceId);
        } catch (_) {
          // The local presence may already have been closed on this device.
        }
      }
    } finally {
      await _tokens.clearPunchIn();
    }
  }

  Future<void> stop() async {
    _generation++;
    _authorizationTimer?.cancel();
    _authorizationTimer = null;
    _authorizationAge = null;
    await _stopPositionStream();
  }

  Future<void> _refreshAuthorization() async {
    if (_checkingAuthorization || _authorizationTimer == null) return;
    _checkingAuthorization = true;
    final generation = _generation;
    try {
      final offlineMode =
          await _tokens.isOfflineSession() || await _tokens.isBackendDisabled();
      final ownerId = await _tokens.userId();
      if (ownerId == null || !await _tokens.locationConsentGiven()) {
        await _stopPositionStream();
        return;
      }
      final now = DateTime.now();
      late final PromoterProfile profile;
      late final DateTime? authorizedUntil;
      if (offlineMode) {
        final cached = await (await _queue).localProfile(ownerId);
        if (cached == null) {
          _authorizationAge = null;
          await _stopPositionStream();
          return;
        }
        profile = await _withLocalTargetLocation(
          ownerId,
          PromoterProfile.fromJson(cached),
        );
        // An anytime punch-in creates presence, but must not expand the
        // scheduled window for GPS collection while offline.
        authorizedUntil =
            _localShiftEnd(profile, now) ?? _nextShiftEnd(profile, now);
      } else {
        try {
          await _syncPending(ownerId);
        } on DioException {
          // Retry the durable queue on the next authorization refresh.
        }
        // The server schedule is the source of truth for online tracking.
        PromoterProfile fetched;
        try {
          fetched = await _api.getPromoterProfile();
          await (await _queue).saveProfile(ownerId, fetched.toJson());
        } on DioException catch (error) {
          final status = error.response?.statusCode;
          if (status != null && status < 500) rethrow;
          final cached = await (await _queue).localProfile(ownerId);
          if (cached == null) rethrow;
          fetched = PromoterProfile.fromJson(cached);
        }
        profile = await _withLocalTargetLocation(ownerId, fetched);
        authorizedUntil =
            profile.trackingAuthorized
                ? profile.trackingAuthorizedUntil?.toLocal()
                : _localShiftEnd(profile, now) ?? _nextShiftEnd(profile, now);
      }
      if (!profile.hasLocationAndShift ||
          !profile.hasGeofence ||
          authorizedUntil == null) {
        _authorizationAge = null;
        await _stopPositionStream();
        return;
      }
      final punchedShiftEnd = await _tokens.punchedInShiftEnd();
      if (punchedShiftEnd == null ||
          !await _tokens.isPunchedInFor(punchedShiftEnd)) {
        _authorizationAge = null;
        await _stopPositionStream();
        return;
      }
      final localEnd =
          _localShiftEnd(profile, now) ?? _nextShiftEnd(profile, now)!;
      final until = [
        authorizedUntil,
        punchedShiftEnd,
        localEnd,
      ].reduce((a, b) => a.isBefore(b) ? a : b);
      final lifetime = until.difference(now);
      if (lifetime <= Duration.zero) {
        _authorizationAge = null;
        await _stopPositionStream();
        return;
      }
      _authorizationAge = Stopwatch()..start();
      _authorizationLifetime = lifetime;
      _trackingProfile = profile;
      if (defaultTargetPlatform != TargetPlatform.android &&
          !await Geolocator.isLocationServiceEnabled()) {
        await _stopPositionStream();
        if (!offlineMode) await _reportStatus('GPS_DISABLED');
        return;
      }
      if (await Geolocator.checkPermission() != LocationPermission.always) {
        await _stopPositionStream();
        if (!offlineMode) await _reportStatus('PERMISSION_REQUIRED');
        return;
      }
      if (await Geolocator.getLocationAccuracy() !=
          LocationAccuracyStatus.precise) {
        await _stopPositionStream();
        if (!offlineMode) await _reportStatus('PERMISSION_REQUIRED');
        return;
      }
      if (_authorizationTimer == null || generation != _generation) return;
      if (defaultTargetPlatform == TargetPlatform.android) {
        final configuration = <String, Object?>{
          'ownerId': ownerId,
          'databasePath': (await _queue).databasePath,
          'deviceId': await _tokens.locationDeviceId(),
          'accessId': await _tokens.importedAccessId(),
          'presenceId': await _tokens.punchedPresenceId(),
          'punchedAt': (await _tokens.punchedInAt())!.toIso8601String(),
          'from': _shiftStart(profile, localEnd).millisecondsSinceEpoch,
          'until': until.millisecondsSinceEpoch,
          'latitude': profile.latitude,
          'longitude': profile.longitude,
          'radius': profile.geofenceRadiusMeters,
          'locationId': profile.locationId,
        };
        if (_authorizationTimer == null || generation != _generation) return;
        final encoded = jsonEncode(configuration);
        if (encoded != _nativeConfiguration) {
          await _android.invokeMethod<void>('start', configuration);
          _nativeConfiguration = encoded;
        }
        return;
      }
      if (now.isBefore(_shiftStart(profile, localEnd))) return;
      if (_positionSubscription != null) return;
      _positionSubscription = Geolocator.getPositionStream(
        locationSettings: _locationSettings(),
      ).listen(
        (position) => unawaited(_recordPosition(position)),
        onError: (Object _) {
          _positionSubscription = null;
          if (!offlineMode) unawaited(_reportStatus('LOCATION_UNAVAILABLE'));
        },
      );
    } on DioException {
      if (!_cachedAuthorizationValid) {
        await _stopPositionStream();
        rethrow;
      }
    } on PlatformException {
      await _stopPositionStream();
      rethrow;
    } catch (_) {
      await _stopPositionStream();
      await _reportStatus('LOCATION_UNAVAILABLE');
      rethrow;
    } finally {
      _checkingAuthorization = false;
    }
  }

  LocationSettings _locationSettings() {
    if (defaultTargetPlatform == TargetPlatform.android) {
      return AndroidSettings(
        accuracy: LocationAccuracy.high,
        intervalDuration: _sampleInterval,
        distanceFilter: 0,
        foregroundNotificationConfig: const ForegroundNotificationConfig(
          notificationTitle: 'Attendance tracking is active',
          notificationText:
              'This device is running attendance tracking for your shift.',
          notificationChannelName: 'Attendance tracking',
          setOngoing: true,
          enableWakeLock: true,
        ),
      );
    }
    if (defaultTargetPlatform == TargetPlatform.iOS) {
      return AppleSettings(
        accuracy: LocationAccuracy.best,
        activityType: ActivityType.other,
        distanceFilter: 0,
        pauseLocationUpdatesAutomatically: false,
        allowBackgroundLocationUpdates: true,
        showBackgroundLocationIndicator: true,
      );
    }
    return const LocationSettings(
      accuracy: LocationAccuracy.high,
      distanceFilter: 0,
    );
  }

  Future<PromoterProfile> _withLocalTargetLocation(
    String ownerId,
    PromoterProfile profile,
  ) async {
    if (profile.hasGeofence) return profile;
    final target = await (await _queue).readSnapshot(
      ownerId,
      'target_location',
    );
    if (target is! Map || target['locationId'] != profile.locationId) {
      return profile;
    }
    final latitude = (target['latitude'] as num?)?.toDouble();
    final longitude = (target['longitude'] as num?)?.toDouble();
    if (latitude == null || longitude == null) return profile;
    return PromoterProfile.fromJson({
      ...profile.toJson(),
      'latitude': latitude,
      'longitude': longitude,
      'geofenceRadiusMeters':
          (target['allowedDistanceMeters'] as num?)?.toDouble() ??
          profile.geofenceRadiusMeters,
    });
  }

  Future<void> _recordPosition(Position position) async {
    if (_recordingPosition || _authorizationTimer == null) return;
    _recordingPosition = true;
    try {
      final ownerId = await _tokens.userId();
      if (ownerId == null) return;
      if (!_cachedAuthorizationValid) {
        await _stopPositionStream();
        return;
      }
      final capturedAt = position.timestamp.toUtc();
      final lastCapturedAt = await (await _queue).latestLocationEventTime(
        ownerId,
      );
      if (lastCapturedAt != null &&
          capturedAt.difference(lastCapturedAt) < _sampleInterval) {
        return;
      }
      if (capturedAt.isAfter(
            DateTime.now().toUtc().add(const Duration(minutes: 5)),
          ) ||
          DateTime.now().toUtc().difference(capturedAt) >
              const Duration(minutes: 10)) {
        return;
      }
      final deviceId = await _tokens.locationDeviceId();
      final queue = await _queue;
      final profile = _trackingProfile;
      if (profile == null || !profile.hasGeofence) return;
      final distance = Geolocator.distanceBetween(
        position.latitude,
        position.longitude,
        profile.latitude!,
        profile.longitude!,
      );
      final sequence = await queue.nextLocationSequence(deviceId);
      final event = <String, Object?>{
        'eventId': const Uuid().v4(),
        'latitude': position.latitude,
        'longitude': position.longitude,
        'accuracyMeters': position.accuracy,
        'capturedAt': capturedAt.toIso8601String(),
        'source': 'FUSED',
        'mockLocation': position.isMocked,
        'deviceId': deviceId,
        'sequence': sequence,
        'accessId': await _tokens.importedAccessId(),
        'presenceId': await _tokens.punchedPresenceId(),
        'presenceStatus':
            distance <= profile.geofenceRadiusMeters ? 'IN' : 'OUT',
        'distanceMeters': distance,
        'locationId': profile.locationId,
      };
      await queue.enqueueLocationEvent(ownerId: ownerId, event: event);
      final offlineMode =
          await _tokens.isOfflineSession() || await _tokens.isBackendDisabled();
      if (!offlineMode) await _syncPending(ownerId);
    } on DioException {
      // Location evidence already saved locally is retried on the next stream update.
    } catch (_) {
      if (!await _tokens.isOfflineSession() &&
          !await _tokens.isBackendDisabled()) {
        await _reportStatus('LOCATION_UNAVAILABLE');
      }
    } finally {
      _recordingPosition = false;
    }
  }

  DateTime? _localShiftEnd(PromoterProfile profile, DateTime now) {
    if (!profile.hasLocationAndShift) return null;
    final startParts = (profile.shiftStartsAt ?? '09:00').split(':');
    final endParts = (profile.shiftEndsAt ?? '17:00').split(':');
    final start = Duration(
      hours: int.tryParse(startParts.first) ?? 9,
      minutes: startParts.length > 1 ? int.tryParse(startParts[1]) ?? 0 : 0,
    );
    final end = Duration(
      hours: int.tryParse(endParts.first) ?? 17,
      minutes: endParts.length > 1 ? int.tryParse(endParts[1]) ?? 0 : 0,
    );
    final nowOfDay = Duration(hours: now.hour, minutes: now.minute);
    final crossesMidnight = end.compareTo(start) <= 0;
    final active =
        crossesMidnight
            ? nowOfDay.compareTo(start) >= 0 || nowOfDay.compareTo(end) < 0
            : nowOfDay.compareTo(start) >= 0 && nowOfDay.compareTo(end) < 0;
    if (!active) return null;
    final shiftEndDay =
        crossesMidnight && nowOfDay.compareTo(start) >= 0
            ? now.add(const Duration(days: 1))
            : now;
    return DateTime(
      shiftEndDay.year,
      shiftEndDay.month,
      shiftEndDay.day,
      end.inHours,
      end.inMinutes % 60,
    );
  }

  DateTime? _nextShiftEnd(PromoterProfile profile, DateTime now) {
    if (!profile.hasLocationAndShift) return null;
    final endParts = (profile.shiftEndsAt ?? '17:00').split(':');
    final endHour = int.tryParse(endParts.first) ?? 17;
    final endMinute = endParts.length > 1 ? int.tryParse(endParts[1]) ?? 0 : 0;
    final endToday = DateTime(now.year, now.month, now.day, endHour, endMinute);
    return now.isBefore(endToday)
        ? endToday
        : endToday.add(const Duration(days: 1));
  }

  DateTime _shiftStart(PromoterProfile profile, DateTime end) {
    final parts = (profile.shiftStartsAt ?? '09:00').split(':');
    final start = DateTime(
      end.year,
      end.month,
      end.day,
      int.parse(parts[0]),
      int.parse(parts[1]),
    );
    return start.isBefore(end)
        ? start
        : DateTime(end.year, end.month, end.day - 1, start.hour, start.minute);
  }

  Future<void> _syncPending(String ownerId) async {
    final queue = await _queue;
    final pending = await queue.pendingLocationEvents(ownerId);
    if (pending.isEmpty) return;
    final batch = pending.take(100).toList(growable: false);
    try {
      final results = await _api.uploadLocationEvents(
        batch.map((item) => item.event).toList(growable: false),
      );
      final statuses = <String, String>{};
      for (final item in results) {
        final id = item['eventId'];
        final status = item['status'];
        if (id is String && status is String) statuses[id] = status;
      }
      if (statuses.isNotEmpty) {
        await queue.markLocationEventsProcessed(statuses);
      }
    } on DioException catch (error) {
      await queue.recordLocationSyncFailure(
        batch.map((item) => item.eventId).toList(),
        error.message ?? 'Location evidence could not be synchronized.',
      );
      rethrow;
    }
  }

  Future<void> _stopPositionStream() async {
    final subscription = _positionSubscription;
    _positionSubscription = null;
    await subscription?.cancel();
    if (defaultTargetPlatform == TargetPlatform.android) {
      await _android.invokeMethod<void>('stop');
      _nativeConfiguration = null;
    }
  }

  Future<void> _reportStatus(String status) async {
    try {
      await _api.reportLocationStatus(status);
    } catch (_) {}
  }
}
