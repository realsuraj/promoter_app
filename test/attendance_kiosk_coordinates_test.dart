import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:geolocator/geolocator.dart';
import 'package:promoter_kiosk/core/network/api_client.dart';
import 'package:promoter_kiosk/core/security/token_store.dart';
import 'package:promoter_kiosk/features/attendance/data/attendance_tracking_service.dart';
import 'package:promoter_kiosk/features/attendance/domain/local_attendance_day.dart';
import 'package:promoter_kiosk/features/sales/data/offline_sales_queue.dart';
import 'package:promoter_kiosk/features/sales/domain/promoter_models.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

class _Tokens extends TokenStore {
  _Tokens() : super(const FlutterSecureStorage());

  bool offline = true;
  bool consent = false;

  @override
  Future<bool> isOfflineSession() async => offline;
  @override
  Future<String?> userId() async => offline ? 'promoter' : 'online-account';
  @override
  Future<String?> importedAccessId() async => 'grant';
  @override
  Future<bool> locationConsentGiven() async => consent;
}

class _Location extends GeolocatorPlatform {
  Position? fix;
  int requests = 0;

  @override
  Future<bool> isLocationServiceEnabled() async => true;

  @override
  Future<LocationPermission> checkPermission() async =>
      LocationPermission.always;

  @override
  Future<LocationAccuracyStatus> getLocationAccuracy() async =>
      LocationAccuracyStatus.precise;

  @override
  Future<Position> getCurrentPosition({
    LocationSettings? locationSettings,
  }) async {
    requests++;
    return fix!;
  }
}

class _Api extends ApiClient {
  _Api(TokenStore tokens) : super(tokens);

  List<Map<String, dynamic>> replies = [];
  @override
  Future<List<Map<String, dynamic>>> uploadLocationEvents(
    List<Map<String, Object?>> events,
  ) async => replies;

  late PromoterProfile profile;
  late AttendanceSnapshot attendanceToday;
  String? requestedLocation;
  String? requestedPromoter;

  int profileRequests = 0;
  @override
  Future<PromoterProfile> getPromoterProfile() async {
    profileRequests++;
    return profile;
  }

  @override
  Future<AttendanceSnapshot> getAttendanceToday() async => attendanceToday;

  @override
  Future<Map<String, DateTime>> getAttendanceResets() async => {};

  @override
  Future<void> requestKioskCoordinates({
    required String promoterId,
    required String locationId,
    required double latitude,
    required double longitude,
    required double accuracyMeters,
    required DateTime capturedAt,
    required bool mockLocation,
  }) async {
    requestedLocation = locationId;
    requestedPromoter = promoterId;
  }
}

void main() {
  final binding = TestWidgetsFlutterBinding.ensureInitialized();
  sqfliteFfiInit();
  databaseFactory = databaseFactoryFfi;
  late OfflineSalesQueue queue;
  late AttendanceTrackingService service;
  late _Tokens tokens;
  late _Api api;
  final profile = <String, dynamic>{
    'id': 'promoter',
    'locationId': 'site',
    'locationName': 'Assigned kiosk',
    'shiftId': 'assigned',
  };

  Position fix({bool mocked = false, DateTime? timestamp}) => Position(
    longitude: 72.8,
    latitude: 19.1,
    timestamp: timestamp ?? DateTime.now(),
    accuracy: 8,
    altitude: 0,
    altitudeAccuracy: 0,
    heading: 0,
    headingAccuracy: 0,
    speed: 0,
    speedAccuracy: 0,
    isMocked: mocked,
  );

  setUp(() async {
    FlutterSecureStorage.setMockInitialValues({});
    queue = await OfflineSalesQueue.open(databaseFile: inMemoryDatabasePath);
    await queue.saveProfile('promoter', profile);
    tokens = _Tokens();
    api = _Api(tokens)..profile = PromoterProfile.fromJson(profile);
    service = AttendanceTrackingService(
      api: api,
      tokens: tokens,
      queue: Future.value(queue),
    );
  });

  tearDown(() => queue.close());

  test('cancelling location access leaves attendance unchanged', () async {
    tokens.offline = false;
    api.profile = PromoterProfile.fromJson({
      ...profile,
      'latitude': 19.1,
      'longitude': 72.8,
    });
    await service.punchIn(requestAccess: () async => false);
    expect(api.profileRequests, 1);
    expect(await queue.presence('online-account'), isEmpty);
  });

  test(
    'only acknowledged GPS events leave the queue and sequence conflicts can retry',
    () async {
      tokens.offline = false;
      const owner = 'online-account';
      await queue.saveSnapshot(owner, 'saved_punch_times_sync_v1', true);
      for (final id in ['one', 'two', 'three']) {
        await queue.enqueueLocationEvent(
          ownerId: owner,
          event: {
            'eventId': id,
            'deviceId': 'phone',
            'sequence': await queue.nextLocationSequence('phone'),
            'capturedAt': DateTime.now().toUtc().toIso8601String(),
          },
        );
      }
      await queue.markLocationEventsProcessed({'two': 'DUPLICATE_SEQUENCE'});
      api.replies = [
        {'eventId': 'one', 'status': 'WITHIN_GEOFENCE'},
        {'eventId': 'two', 'error': 'DUPLICATE_SEQUENCE'},
        {'eventId': 'three', 'status': 'REJECTED'},
      ];
      await service.retryPendingUploads();
      final pending = await queue.pendingLocationEvents(owner);
      expect(pending.map((e) => e.eventId), unorderedEquals(['two', 'three']));
      expect(
        pending.firstWhere((e) => e.eventId == 'two').event['sequence'],
        4,
      );
      api.replies = [
        {'eventId': 'two', 'status': 'OUTSIDE_GEOFENCE'},
      ];
      await service.retryPendingUploads();
      expect(
        (await queue.pendingLocationEvents(owner)).single.eventId,
        'three',
      );
    },
  );

  test(
    'online punch-in checks for a punch already synced from another device',
    () async {
      tokens.offline = false;
      api.profile = PromoterProfile.fromJson({
        ...profile,
        'latitude': 19.1,
        'longitude': 72.8,
      });
      final now = DateTime.now().toUtc();
      api.attendanceToday = AttendanceSnapshot.fromJson({
        'date': LocalAttendanceDay.fromProfile(api.profile, now)['work_date'],
        'firstPunchInAt': now.toIso8601String(),
      });

      await expectLater(
        service.punchIn(requestAccess: () async => true),
        throwsA(
          isA<StateError>().having(
            (error) => error.message,
            'message',
            'You already punched in for this work date.',
          ),
        ),
      );
      expect(api.profileRequests, 1);
      expect(await queue.presence('online-account'), isEmpty);
    },
  );

  test(
    'Android saves the first GPS fix with the only punch for the work date',
    () async {
      const attendance = MethodChannel('promoter_kiosk/attendance');
      const notifications = MethodChannel('promoter_kiosk/notifications');
      final previousLocation = GeolocatorPlatform.instance;
      final location = _Location();
      GeolocatorPlatform.instance = location;
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      binding.defaultBinaryMessenger.setMockMethodCallHandler(
        attendance,
        (_) async => null,
      );
      binding.defaultBinaryMessenger.setMockMethodCallHandler(
        notifications,
        (_) async => true,
      );
      addTearDown(() async {
        await service.stop();
        binding.defaultBinaryMessenger.setMockMethodCallHandler(
          attendance,
          null,
        );
        binding.defaultBinaryMessenger.setMockMethodCallHandler(
          notifications,
          null,
        );
        debugDefaultTargetPlatformOverride = null;
        GeolocatorPlatform.instance = previousLocation;
      });
      tokens.consent = true;
      await queue.saveProfile('promoter', {
        ...profile,
        'latitude': 19.1,
        'longitude': 72.8,
      });

      // A bad GPS reading leaves the user free to retry.
      location.fix = fix(
        timestamp: DateTime.now().subtract(const Duration(minutes: 1)),
      );
      await expectLater(service.punchIn(), throwsStateError);
      expect(await queue.presence('promoter'), isEmpty);
      expect(await queue.pendingLocationEvents('promoter'), isEmpty);

      location.fix = fix();
      await service.punchIn();
      final punch = (await queue.presence('promoter')).single;
      final event =
          (await queue.pendingLocationEvents('promoter')).single.event;
      expect(event, containsPair('presenceId', punch['presence_id']));
      expect(event, containsPair('punchedAt', punch['checked_in_at']));
      expect(event, containsPair('latitude', 19.1));
      expect(event, containsPair('longitude', 72.8));
      expect(event, containsPair('accuracyMeters', 8));
      expect(event, containsPair('presenceStatus', 'IN'));
      expect(event, containsPair('locationId', 'site'));
      expect(event['deviceId'], isNotEmpty);
      expect(event['sequence'], 1);

      await service.punchOut();
      await expectLater(service.punchIn(), throwsStateError);
      expect(location.requests, 2);
      expect(
        (await queue.presence('promoter')).single['checked_out_at'],
        isNotNull,
      );
    },
  );

  test(
    'missing, incomplete, or legacy device coordinates block punch creation',
    () async {
      await expectLater(
        service.punchIn(),
        throwsA(isA<MissingKioskCoordinates>()),
      );
      await queue.saveProfile('promoter', {...profile, 'latitude': 19.1});
      await expectLater(
        service.checkPunchInKiosk(),
        throwsA(isA<MissingKioskCoordinates>()),
      );
      await queue.saveSnapshot('promoter', 'target_location', {
        'locationId': 'site',
        'latitude': 19.1,
        'longitude': 72.8,
      });
      await expectLater(
        service.punchIn(),
        throwsA(isA<MissingKioskCoordinates>()),
      );
      expect(await queue.presence('promoter'), isEmpty);
    },
  );

  test(
    'sending a valid request does not enable punching in before approval',
    () async {
      final assigned = PromoterProfile.fromJson(profile);
      tokens.offline = false;
      await expectLater(
        service.submitKioskCoordinates(assigned, fix(mocked: true)),
        throwsStateError,
      );
      expect(api.requestedLocation, isNull);
      await service.submitKioskCoordinates(assigned, fix());
      expect(api.requestedLocation, 'site');
      expect(api.requestedPromoter, 'promoter');
      api.profile = PromoterProfile.fromJson({
        ...profile,
        'coordinateRequestStatus': 'PENDING',
      });
      await expectLater(
        service.checkPunchInKiosk(),
        throwsA(isA<MissingKioskCoordinates>()),
      );
      expect((await queue.localProfile('promoter'))?['latitude'], isNull);
      expect(await queue.readSnapshot('promoter', 'target_location'), isNull);
      expect(await queue.presence('promoter'), isEmpty);
      api.profile = PromoterProfile.fromJson({
        ...profile,
        'coordinateRequestStatus': 'APPROVED',
        'latitude': 19.1,
        'longitude': 72.8,
      });
      await service.checkPunchInKiosk();
    },
  );

  test(
    'offline sessions can use cached approved coordinates and cannot send requests',
    () async {
      final previouslyAssigned = PromoterProfile.fromJson(profile);
      await queue.saveProfile('promoter', {
        ...profile,
        'latitude': 19.2,
        'longitude': 72.9,
      });
      await service.checkPunchInKiosk();
      await expectLater(
        service.submitKioskCoordinates(previouslyAssigned, fix()),
        throwsStateError,
      );
      expect(await queue.readSnapshot('promoter', 'target_location'), isNull);
      expect(api.requestedLocation, isNull);
    },
  );
}
