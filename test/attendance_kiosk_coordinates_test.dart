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

  @override
  Future<bool> isOfflineSession() async => true;
  @override
  Future<String?> userId() async => 'promoter';
  @override
  Future<String?> importedAccessId() async => 'grant';
  @override
  Future<bool> locationConsentGiven() async => false;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  sqfliteFfiInit();
  databaseFactory = databaseFactoryFfi;
  late OfflineSalesQueue queue;
  late AttendanceTrackingService service;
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
    final tokens = _Tokens();
    service = AttendanceTrackingService(
      api: ApiClient(tokens),
      tokens: tokens,
      queue: Future.value(queue),
    );
  });

  tearDown(() => queue.close());

  test(
    'missing, incomplete, or other kiosk coordinates block punch creation',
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
        'locationId': 'other',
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
    'device registration permits the same kiosk without creating a punch',
    () async {
      final assigned = PromoterProfile.fromJson(profile);
      await expectLater(
        service.registerKioskCoordinates(assigned, fix(mocked: true)),
        throwsStateError,
      );
      await service.registerKioskCoordinates(assigned, fix());
      await service.checkPunchInKiosk();
      expect((await queue.localProfile('promoter'))?['latitude'], isNull);
      expect(await queue.presence('promoter'), isEmpty);
      await expectLater(service.punchIn(), throwsA(isA<StateError>()));
    },
  );

  test(
    'admin coordinates bypass registration and cannot be overwritten by it',
    () async {
      final previouslyAssigned = PromoterProfile.fromJson(profile);
      await queue.saveProfile('promoter', {
        ...profile,
        'latitude': 19.2,
        'longitude': 72.9,
      });
      await service.checkPunchInKiosk();
      await expectLater(
        service.registerKioskCoordinates(previouslyAssigned, fix()),
        throwsStateError,
      );
      expect(await queue.readSnapshot('promoter', 'target_location'), isNull);
    },
  );
}
