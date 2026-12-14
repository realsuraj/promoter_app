import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:geolocator/geolocator.dart';
import 'package:promoter_kiosk/core/network/api_client.dart';
import 'package:promoter_kiosk/core/security/token_store.dart';
import 'package:promoter_kiosk/features/attendance/data/attendance_tracking_service.dart';
import 'package:promoter_kiosk/features/sales/data/offline_sales_queue.dart';
import 'package:promoter_kiosk/features/sales/domain/promoter_models.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

class _Tokens extends TokenStore {
  _Tokens() : super(const FlutterSecureStorage());

  bool offline = true;

  @override
  Future<bool> isOfflineSession() async => offline;
  @override
  Future<bool> isBackendDisabled() async => false;
  @override
  Future<String?> userId() async => offline ? 'promoter' : 'online-account';
  @override
  Future<String?> importedAccessId() async => 'grant';
  @override
  Future<bool> locationConsentGiven() async => false;
}

class _Api extends ApiClient {
  _Api(TokenStore tokens) : super(tokens);

  late PromoterProfile profile;
  String? requestedLocation;
  String? requestedPromoter;

  @override
  Future<PromoterProfile> getPromoterProfile() async => profile;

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
  TestWidgetsFlutterBinding.ensureInitialized();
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

  Position fix({bool mocked = false}) => Position(
    longitude: 72.8,
    latitude: 19.1,
    timestamp: DateTime.now(),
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
