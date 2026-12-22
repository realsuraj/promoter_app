import 'dart:async';
import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:geolocator/geolocator.dart';
import 'package:uuid/uuid.dart';

import '../../../core/network/api_client.dart';
import '../domain/local_attendance_day.dart';
import '../../../core/security/token_store.dart';
import '../../sales/data/offline_sales_queue.dart';
import '../../sales/domain/promoter_models.dart';

class MissingKioskCoordinates implements Exception {
  const MissingKioskCoordinates(this.profile);
  final PromoterProfile profile;
}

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
  bool _syncingSavedPunchTimes = false;
  bool _syncingPunches = false;
  String? _punchSyncRequestedFor;
  Stopwatch? _authorizationAge;
  Duration _authorizationLifetime = Duration.zero;
  PromoterProfile? _trackingProfile;
  String? _nativeConfiguration;
  String? _uploadToken;
  int _generation = 0;
  static const _android = MethodChannel('promoter_kiosk/attendance');
  int _sampleIntervalMinutes = 15;
  Future<void>? _resetSync;

  Future<void> reconcileAttendanceResets() async {
    if (_resetSync != null) return _resetSync!;
    final pending = _reconcileAttendanceResets();
    _resetSync = pending;
    try {
      await pending;
    } finally {
      _resetSync = null;
    }
  }

  Future<void> _reconcileAttendanceResets() async {
    final ownerId = await _tokens.userId();
    if (ownerId == null || await _tokens.isOfflineSession()) return;
    final Map<String, DateTime> resets;
    try {
      resets = await _api.getAttendanceResets();
    } on DioException catch (error) {
      final status = error.response?.statusCode;
      if (status == null || status == 404 || status >= 500) return;
      rethrow;
    }
    if (resets.isEmpty || await _tokens.userId() != ownerId) return;
    final removed = await (await _queue).applyAttendanceResets(ownerId, resets);
    final active = await _tokens.punchedPresenceId();
    if (active != null &&
        removed.contains(active) &&
        await _tokens.userId() == ownerId) {
      try {
        await stop();
      } finally {
        if (await _tokens.punchedPresenceId() == active &&
            await _tokens.userId() == ownerId) {
          await _tokens.clearPunchIn();
        }
      }
    }
  }

  static Future<String?> accessIssue() async {
    final permission = await Geolocator.checkPermission();
    if (permission == LocationPermission.whileInUse) {
      return 'BACKGROUND_PERMISSION_REQUIRED';
    }
    if (permission != LocationPermission.always) return 'PERMISSION_REQUIRED';
    if (!await Geolocator.isLocationServiceEnabled()) return 'GPS_DISABLED';
    if (await Geolocator.getLocationAccuracy() !=
        LocationAccuracyStatus.precise) {
      return 'PRECISE_REQUIRED';
    }
    return null;
  }

  Future<String?> checkAndReportAccess() async {
    final issue = await accessIssue();
    if (issue != null) unawaited(_reportStatus(issue));
    return issue;
  }

  static Future<String?> androidTrackingStatus() async {
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) return null;
    try {
      return await _android.invokeMethod<String>('status');
    } on MissingPluginException {
      return null;
    }
  }

  static Future<bool> isBackgroundRestricted() async {
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) return false;
    try {
      return await _android.invokeMethod<bool>('isBackgroundRestricted') ??
          false;
    } on MissingPluginException {
      return false;
    }
  }

  bool get _cachedAuthorizationValid =>
      _authorizationAge != null &&
      _authorizationAge!.elapsed < _authorizationLifetime;

  Future<void> retryPendingUploads() async {
    final offlineMode = await _tokens.isOfflineSession();
    final ownerId = await _tokens.userId();
    if (!offlineMode && ownerId != null) {
      await reconcileAttendanceResets();
      unawaited(_syncPunches(ownerId));
      try {
        await _syncPending(ownerId);
      } on DioException {
        // Keep queued samples for the next online opportunity.
      }
      unawaited(_syncSavedPunchTimes(ownerId));
    }
  }

  Future<void> _syncPunches(String ownerId) async {
    if (_syncingPunches) {
      _punchSyncRequestedFor = ownerId;
      return;
    }
    _syncingPunches = true;
    try {
      final queue = await _queue;
      var cursor = 0;
      while (await _tokens.userId() == ownerId &&
          !await _tokens.isOfflineSession()) {
        final page = await queue.pendingPunches(ownerId, cursor);
        if (page.isEmpty) return;
        final payload = [
          for (final punch in page)
            {
              'presenceId': punch['presence_id'],
              'locationId': punch['location_id'],
              'accessId': punch['access_id'],
              'checkedInAt': punch['checked_in_at'],
              'checkedOutAt': punch['checked_out_at'],
            },
        ];
        final saved = (await _api.syncPunches(payload)).toSet();
        await queue.markPunchesSynced(ownerId, {
          for (final punch in payload)
            if (saved.contains(punch['presenceId']))
              punch['presenceId']! as String: punch['checkedOutAt'] as String?,
        });
        cursor = page.last['local_row_id']! as int;
      }
    } catch (error) {
      debugPrint('Saved punches could not sync: ${error.runtimeType}');
    } finally {
      _syncingPunches = false;
      final nextOwner = _punchSyncRequestedFor;
      _punchSyncRequestedFor = null;
      if (nextOwner != null) unawaited(_syncPunches(nextOwner));
    }
  }

  Future<void> _syncSavedPunchTimes(String ownerId) async {
    if (_syncingSavedPunchTimes) return;
    _syncingSavedPunchTimes = true;
    const checkpoint = 'saved_punch_times_sync_v1';
    try {
      final queue = await _queue;
      final saved = await queue.readSnapshot(ownerId, checkpoint);
      if (saved == true) return;
      var cursor = saved is int ? saved : 0;
      while (await _tokens.userId() == ownerId &&
          !await _tokens.isOfflineSession()) {
        final page = await queue.syncedLocationPage(ownerId, cursor);
        if (page.isEmpty) {
          await queue.saveSnapshot(ownerId, checkpoint, true);
          return;
        }
        final payload = <Map<String, Object?>>[
          for (final row in page)
            if (row.fix.event['punchedAt'] is String &&
                row.fix.event['deviceId'] is String &&
                row.fix.event['sequence'] is int)
              {
                'eventId': row.fix.eventId,
                'deviceId': row.fix.event['deviceId'],
                'sequence': row.fix.event['sequence'],
                'punchedAt': row.fix.event['punchedAt'],
              },
        ];
        if (payload.isNotEmpty) await _api.syncLocationPunchTimes(payload);
        cursor = page.last.rowId;
        await queue.saveSnapshot(ownerId, checkpoint, cursor);
      }
    } catch (error) {
      // Retry from the last acknowledged page on the next online opportunity.
      debugPrint(
        'Saved attendance punch times could not sync: ${error.runtimeType}',
      );
    } finally {
      _syncingSavedPunchTimes = false;
    }
  }

  Future<void> resumeIfPunchedIn() async {
    _nativeConfiguration = null;
    await reconcileAttendanceResets();
    unawaited(retryPendingUploads().catchError((Object _) {}));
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

  Future<void> start() => _start();

  Future<void> _start({
    ({String ownerId, PromoterProfile assigned})? punch,
  }) async {
    if (_authorizationTimer != null) {
      await _refreshAuthorization(punch: punch);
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
    await _refreshAuthorization(punch: punch);
  }

  Future<({String ownerId, PromoterProfile assigned})> _assignment() async {
    final offlineMode = await _tokens.isOfflineSession();
    final ownerId = await _tokens.userId();
    if (ownerId == null) throw StateError('Sign in before punching in.');
    if (!offlineMode) {
      try {
        return (ownerId: ownerId, assigned: await _api.getPromoterProfile());
      } on DioException catch (error) {
        final status = error.response?.statusCode;
        if (status != null && status < 500) rethrow;
        final cached = await (await _queue).localProfile(ownerId);
        if (cached == null) rethrow;
        return (ownerId: ownerId, assigned: PromoterProfile.fromJson(cached));
      }
    }
    final cached = await (await _queue).localProfile(ownerId);
    if (cached == null) {
      throw StateError('No local promoter profile is available.');
    }
    return (ownerId: ownerId, assigned: PromoterProfile.fromJson(cached));
  }

  Future<({String ownerId, PromoterProfile assigned})>
  checkPunchInKiosk() async {
    final assignment = await _assignment();
    _requireKiosk(assignment.assigned);
    return assignment;
  }

  void _requireKiosk(PromoterProfile profile) {
    if (!profile.hasLocationAndShift) {
      throw StateError('Ask your administrator to assign a kiosk and shift.');
    }
    if (!profile.hasGeofence) {
      throw MissingKioskCoordinates(profile);
    }
  }

  Future<void> submitKioskCoordinates(
    PromoterProfile requested,
    Position position,
  ) async {
    if (await _tokens.isOfflineSession()) {
      throw StateError(
        'Sign in online to send kiosk coordinates for approval.',
      );
    }
    if (await _tokens.userId() == null || !requested.hasLocationAndShift) {
      throw StateError(
        'Refresh your assigned kiosk and try sending coordinates again.',
      );
    }
    if (!PromoterProfile.validCoordinates(
          position.latitude,
          position.longitude,
        ) ||
        position.isMocked ||
        !position.accuracy.isFinite ||
        position.accuracy <= 0 ||
        position.accuracy > 10000 ||
        position.accuracy > 100 ||
        DateTime.now().difference(position.timestamp).abs() >
            const Duration(minutes: 2)) {
      throw StateError(
        'Get a fresh, accurate GPS fix while standing at the kiosk.',
      );
    }
    await _api.requestKioskCoordinates(
      promoterId: requested.id,
      locationId: requested.locationId!,
      latitude: position.latitude,
      longitude: position.longitude,
      accuracyMeters: position.accuracy,
      capturedAt: position.timestamp,
      mockLocation: position.isMocked,
    );
  }

  Future<void> punchIn({Future<bool> Function()? requestAccess}) async {
    var assignment = await checkPunchInKiosk();
    final profileAge = Stopwatch()..start();
    if (requestAccess != null && !await requestAccess()) return;
    if (await _tokens.userId() != assignment.ownerId) {
      throw StateError('Sign in again before punching in.');
    }
    // Permission dialogs can keep the app away for an entire refresh interval.
    if (profileAge.elapsed >= const Duration(seconds: 30)) {
      assignment = await checkPunchInKiosk();
      profileAge.reset();
    }
    final (:ownerId, :assigned) = assignment;
    final queue = await _queue;
    final now = DateTime.now().toUtc();
    final day = LocalAttendanceDay.fromProfile(assigned, now);
    await queue.saveProfile(ownerId, assigned.toJson());
    await reconcileAttendanceResets();
    await queue.requireUnusedPunchDay(ownerId, day['id']! as String);
    if (!await _tokens.isOfflineSession()) {
      try {
        final today = await _api.getAttendanceToday();
        if (today.workDate == day['work_date'] &&
            today.firstPunchInAt != null) {
          throw StateError('You already punched in for this work date.');
        }
      } on DioException catch (error) {
        final status = error.response?.statusCode;
        if (status != null && status < 500) rethrow;
        // The device can still check its saved punches while disconnected.
      }
    }
    if (!await _tokens.locationConsentGiven()) {
      throw StateError('Enable location access before punching in.');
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

    final previous = await queue.openPresenceId(ownerId);
    final previousEnd = await _tokens.punchedInShiftEnd();
    if (previous != null && previousEnd != null && now.isBefore(previousEnd)) {
      throw StateError('Punch out of your current shift first.');
    }

    final Position position;
    try {
      position = await Geolocator.getCurrentPosition(
        locationSettings: const LocationSettings(
          accuracy: LocationAccuracy.high,
          timeLimit: Duration(seconds: 30),
        ),
      );
    } on TimeoutException {
      throw StateError(
        'GPS could not get a location. Move to an open area and retry.',
      );
    }
    final capturedAt = position.timestamp.toUtc();
    final age = DateTime.now().toUtc().difference(capturedAt);
    if (!PromoterProfile.validCoordinates(
          position.latitude,
          position.longitude,
        ) ||
        !position.accuracy.isFinite ||
        position.accuracy <= 0 ||
        age.isNegative ||
        age > const Duration(seconds: 30)) {
      throw StateError(
        'GPS did not return a fresh location. Try punching in again.',
      );
    }
    if (await _tokens.userId() != ownerId) {
      throw StateError('Sign in again before punching in.');
    }
    final punchedAt = DateTime.fromMillisecondsSinceEpoch(
      capturedAt.millisecondsSinceEpoch,
      isUtc: true,
    );
    if (previous != null) {
      await queue.checkOut(
        ownerId,
        previous,
        at:
            previousEnd != null && previousEnd.isBefore(punchedAt)
                ? previousEnd
                : punchedAt,
      );
    }
    final presenceId = const Uuid().v4();
    final event = await _locationEvent(
      queue,
      assigned,
      position,
      punchedAt,
      presenceId,
    );
    await queue.checkIn(
      ownerId,
      presenceId,
      at: punchedAt,
      locationEvent: event,
    );
    await _tokens.savePunchIn(
      punchedAt,
      punchedAt.add(const Duration(hours: 24)),
      presenceId: presenceId,
    );
    // Keep the scoped credential from the punch check if connectivity drops
    // between the first fix and the profile refresh.
    _uploadToken = assigned.locationUploadToken;
    await _start(
      punch:
          profileAge.elapsed < const Duration(seconds: 30) ? assignment : null,
    );
  }

  Future<void> punchOut() async {
    final checkedOutAt = DateTime.now().toUtc();
    final ownerId = await _tokens.userId();
    final presenceId = await _tokens.punchedPresenceId();
    if (ownerId != null && presenceId != null) {
      final queue = await _queue;
      if (await queue.openPresenceId(ownerId) == presenceId) {
        await queue.checkOut(ownerId, presenceId, at: checkedOutAt);
      }
      unawaited(_syncPunches(ownerId));
    }
    try {
      await stop();
    } finally {
      await _tokens.clearPunchIn();
    }
  }

  Future<void> stop({bool stopNative = true}) async {
    _generation++;
    _authorizationTimer?.cancel();
    _authorizationTimer = null;
    _authorizationAge = null;
    _uploadToken = null;
    await _stopPositionStream(stopNative: stopNative);
  }

  Future<void> _refreshAuthorization({
    ({String ownerId, PromoterProfile assigned})? punch,
  }) async {
    if (_checkingAuthorization || _authorizationTimer == null) return;
    _checkingAuthorization = true;
    final generation = _generation;
    try {
      final offlineMode = await _tokens.isOfflineSession();
      final ownerId = await _tokens.userId();
      if (ownerId == null || !await _tokens.locationConsentGiven()) {
        await _stopPositionStream();
        return;
      }
      final now = DateTime.now();
      late final PromoterProfile assigned;
      if (offlineMode) {
        final cached = await (await _queue).localProfile(ownerId);
        if (cached == null) {
          _authorizationAge = null;
          await _stopPositionStream();
          return;
        }
        assigned = PromoterProfile.fromJson(cached);
      } else {
        final reuse = punch != null && punch.ownerId == ownerId;
        if (!reuse) await reconcileAttendanceResets();
        if (_authorizationTimer == null || generation != _generation) return;
        unawaited(_syncPunches(ownerId));
        // Network backlogs must not block the start of sampling.
        unawaited(_syncPending(ownerId).catchError((Object _) {}));
        if (reuse) {
          assigned = punch.assigned;
        } else {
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
          assigned = fetched;
          if (fetched.locationUploadToken != null)
            _uploadToken = fetched.locationUploadToken;
        }
      }
      final profile = assigned;
      if (!profile.hasLocationAndShift || !profile.hasGeofence) {
        _authorizationAge = null;
        await _stopPositionStream();
        return;
      }
      final punchedShiftEnd = await _tokens.punchedInShiftEnd();
      final punchedAt = await _tokens.punchedInAt();
      if (punchedShiftEnd == null ||
          punchedAt == null ||
          !await _tokens.isPunchedInFor(punchedShiftEnd)) {
        _authorizationAge = null;
        await _stopPositionStream();
        return;
      }
      final until = punchedShiftEnd;
      final lifetime = until.difference(now);
      if (lifetime <= Duration.zero) {
        _authorizationAge = null;
        await _stopPositionStream();
        return;
      }
      _authorizationAge = Stopwatch()..start();
      _authorizationLifetime = lifetime;
      _trackingProfile = profile;
      _sampleIntervalMinutes = profile.presenceIntervalMinutes;
      final issue = await accessIssue();
      if (issue != null &&
          !(issue == 'GPS_DISABLED' &&
              defaultTargetPlatform == TargetPlatform.android)) {
        await _stopPositionStream();
        if (!offlineMode) unawaited(_reportStatus(issue));
        return;
      }
      if (_authorizationTimer == null || generation != _generation) return;
      if (defaultTargetPlatform == TargetPlatform.android) {
        final configuration = <String, Object?>{
          'ownerId': ownerId,
          'attendanceDay': LocalAttendanceDay.fromProfile(profile, punchedAt),
          'databasePath': (await _queue).databasePath,
          'deviceId': await _tokens.locationDeviceId(),
          'accessId': await _tokens.importedAccessId(),
          'presenceId': await _tokens.punchedPresenceId(),
          'punchedAt': punchedAt.toIso8601String(),
          'from': punchedAt.millisecondsSinceEpoch,
          'until': until.millisecondsSinceEpoch,
          'latitude': profile.latitude,
          'longitude': profile.longitude,
          'radius': profile.geofenceRadiusMeters,
          'presenceIntervalMinutes': _sampleIntervalMinutes,
          'locationId': profile.locationId,
          'uploadUrl': offlineMode ? '' : _api.locationUploadUrl,
          'uploadToken': offlineMode ? '' : (_uploadToken ?? ''),
        };
        if (_authorizationTimer == null || generation != _generation) return;
        final encoded = jsonEncode(configuration);
        final stopped =
            encoded == _nativeConfiguration &&
            await androidTrackingStatus() == 'STOPPED';
        if (_authorizationTimer == null || generation != _generation) return;
        if (encoded != _nativeConfiguration || stopped) {
          await _android.invokeMethod<void>('start', configuration);
          _nativeConfiguration = encoded;
        }
        if (!offlineMode) {
          if (issue != null) {
            unawaited(_reportStatus(issue));
          } else if (await isBackgroundRestricted()) {
            unawaited(_reportStatus('BACKGROUND_RESTRICTED'));
          } else if (stopped) {
            unawaited(_reportStatus('SERVICE_STOPPED'));
          }
        }
        return;
      }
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
    } on PlatformException catch (error) {
      await _stopPositionStream();
      unawaited(
        _reportStatus(
          error.message?.toLowerCase().contains('notification') == true
              ? 'NOTIFICATIONS_DISABLED'
              : 'SERVICE_START_FAILED',
        ),
      );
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
      final profile = _trackingProfile;
      if (profile == null) return;
      final punchedAt = await _tokens.punchedInAt();
      if (punchedAt == null || capturedAt.isBefore(punchedAt)) return;
      final lastCapturedAt = await (await _queue).latestLocationEventTime(
        ownerId,
      );
      if (lastCapturedAt != null && !lastCapturedAt.isBefore(punchedAt)) {
        final interval = _sampleIntervalMinutes;
        final lastSlot =
            lastCapturedAt.difference(punchedAt).inMinutes ~/ interval;
        final currentSlot =
            capturedAt.difference(punchedAt).inMinutes ~/ interval;
        if (currentSlot <= lastSlot) return;
      }
      if (capturedAt.isAfter(
            DateTime.now().toUtc().add(const Duration(minutes: 5)),
          ) ||
          DateTime.now().toUtc().difference(capturedAt) >
              const Duration(minutes: 10)) {
        return;
      }
      final queue = await _queue;
      final event = await _locationEvent(
        queue,
        profile,
        position,
        punchedAt,
        await _tokens.punchedPresenceId(),
      );
      await queue.enqueueLocationEvent(ownerId: ownerId, event: event);
      final offlineMode = await _tokens.isOfflineSession();
      if (!offlineMode) await _syncPending(ownerId);
    } on DioException {
      // Location evidence already saved locally is retried on the next stream update.
    } catch (_) {
      if (!await _tokens.isOfflineSession()) {
        await _reportStatus('LOCATION_UNAVAILABLE');
      }
    } finally {
      _recordingPosition = false;
    }
  }

  Future<Map<String, Object?>> _locationEvent(
    OfflineSalesQueue queue,
    PromoterProfile profile,
    Position position,
    DateTime punchedAt,
    String? presenceId,
  ) async {
    final deviceId = await _tokens.locationDeviceId();
    final distance =
        profile.hasGeofence
            ? Geolocator.distanceBetween(
              position.latitude,
              position.longitude,
              profile.latitude!,
              profile.longitude!,
            )
            : null;
    return {
      'attendanceDay': LocalAttendanceDay.fromProfile(profile, punchedAt),
      'eventId': const Uuid().v4(),
      'latitude': position.latitude,
      'longitude': position.longitude,
      'accuracyMeters': position.accuracy,
      'capturedAt': position.timestamp.toUtc().toIso8601String(),
      'punchedAt': punchedAt.toIso8601String(),
      'source': 'FUSED',
      'mockLocation': position.isMocked,
      'deviceId': deviceId,
      'sequence': await queue.nextLocationSequence(deviceId),
      'accessId': await _tokens.importedAccessId(),
      'presenceId': presenceId,
      'presenceStatus':
          distance == null
              ? 'UNKNOWN'
              : distance <= profile.geofenceRadiusMeters
              ? 'IN'
              : 'OUT',
      'distanceMeters': distance,
      'locationId': profile.locationId,
    };
  }

  final _sending = <String>{};
  final _checkedOwners = <String>{};
  Future<void> _syncPending(String ownerId) async {
    if (!_sending.add(ownerId)) return;
    try {
      if (!_checkedOwners.contains(ownerId)) {
        await (await _queue).recoverUnconfirmedLocations(ownerId);
        _checkedOwners.add(ownerId);
      }
      for (var page = 0; page < 10; page++) {
        if (await _tokens.userId() != ownerId || !await _sendBatch(ownerId))
          break;
      }
    } finally {
      _sending.remove(ownerId);
    }
  }

  Future<bool> _sendBatch(String ownerId) async {
    final queue = await _queue;
    final pending = await queue.pendingLocationEvents(ownerId);
    if (pending.isEmpty) return false;
    final batch = pending.take(100).toList(growable: false);
    try {
      final results = await _api.uploadLocationEvents(
        batch.map((item) => item.event).toList(growable: false),
      );
      final byId = {for (final row in batch) row.eventId: row};
      final statuses = <String, String>{};
      final deleted = <String>{};
      const saved = {
        'MOCK_LOCATION',
        'LOCATION_ASSIGNMENT_CHANGED',
        'LOCATION_UNCONFIGURED',
        'DEVICE_KIOSK_REPORTED',
        'OUTSIDE_GEOFENCE',
        'WITHIN_GEOFENCE',
      };
      for (final item in results) {
        final id = item['eventId'];
        final status = item['status'];
        if (id is! String || !byId.containsKey(id)) continue;
        if (status == 'ATTENDANCE_DELETED') {
          deleted.add(id);
        } else if (status is String && saved.contains(status)) {
          statuses[id] = status;
        } else if (item['error'] == 'DUPLICATE_SEQUENCE' ||
            status == 'DUPLICATE_SEQUENCE') {
          await queue.retryLocationSequence(ownerId, byId[id]!);
        }
      }
      if (statuses.isNotEmpty) {
        await queue.markLocationEventsProcessed(statuses);
      }
      if (deleted.isNotEmpty)
        await queue.discardDeletedLocationEvents(ownerId, deleted);
      final missing =
          byId.keys
              .where((id) => !statuses.containsKey(id) && !deleted.contains(id))
              .toList();
      if (missing.isNotEmpty)
        await queue.recordLocationSyncFailure(
          missing,
          'GPS sample not acknowledged.',
        );
      return batch.length == 100 && (statuses.isNotEmpty || deleted.isNotEmpty);
    } on DioException catch (error) {
      await queue.recordLocationSyncFailure(
        batch.map((item) => item.eventId).toList(),
        error.message ?? 'Location evidence could not be synchronized.',
      );
      rethrow;
    }
  }

  Future<void> _stopPositionStream({bool stopNative = true}) async {
    final subscription = _positionSubscription;
    _positionSubscription = null;
    await subscription?.cancel();
    if (stopNative && defaultTargetPlatform == TargetPlatform.android) {
      await _android.invokeMethod<void>('stop');
      _nativeConfiguration = null;
    }
  }

  Future<void> _reportStatus(String status) async {
    try {
      final id = await _tokens.punchedPresenceId();
      if (id == null || await _tokens.isOfflineSession()) return;
      await _api.reportLocationStatus(status, id);
    } catch (_) {}
  }
}
