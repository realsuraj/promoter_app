// ignore_for_file: deprecated_member_use

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:geolocator/geolocator.dart';
import 'package:promoter_kiosk/core/security/token_store.dart';
import 'package:promoter_kiosk/features/attendance/presentation/kiosk_coordinates_dialog.dart';
import 'package:promoter_kiosk/features/attendance/presentation/location_setup_screen.dart';
import 'package:promoter_kiosk/features/sales/domain/promoter_models.dart';

class _Tokens extends TokenStore {
  _Tokens() : super(const FlutterSecureStorage());
  bool consent = false;

  @override
  Future<bool> locationConsentGiven() async => consent;

  @override
  Future<void> setLocationConsentGiven() async => consent = true;
}

class _Location extends GeolocatorPlatform {
  bool enabled = true;
  LocationPermission permission = LocationPermission.denied;
  LocationPermission requestedPermission = LocationPermission.always;
  LocationAccuracyStatus accuracy = LocationAccuracyStatus.precise;
  int requests = 0;
  int appSettingsOpened = 0;
  int locationSettingsOpened = 0;

  @override
  Future<bool> isLocationServiceEnabled() async => enabled;

  @override
  Future<LocationPermission> checkPermission() async => permission;

  @override
  Future<LocationPermission> requestPermission() async {
    requests++;
    return permission = requestedPermission;
  }

  @override
  Future<LocationAccuracyStatus> getLocationAccuracy() async => accuracy;

  @override
  Future<bool> openAppSettings() async {
    appSettingsOpened++;
    return true;
  }

  @override
  Future<bool> openLocationSettings() async {
    locationSettingsOpened++;
    return true;
  }
}

void main() {
  final binding = TestWidgetsFlutterBinding.ensureInitialized();
  late _Tokens tokens;
  late _Location location;
  late GeolocatorPlatform previousLocation;
  bool? allowed;
  bool notificationsAllowed = true;

  setUp(() {
    tokens = _Tokens();
    location = _Location();
    previousLocation = GeolocatorPlatform.instance;
    GeolocatorPlatform.instance = location;
    allowed = null;
    notificationsAllowed = true;
    binding.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel('promoter_kiosk/notifications'),
      (_) async => notificationsAllowed,
    );
  });

  tearDown(() {
    GeolocatorPlatform.instance = previousLocation;
    binding.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel('promoter_kiosk/notifications'),
      null,
    );
  });

  Future<void> punchIn(WidgetTester tester, {String? issue}) async {
    await tester.pumpWidget(
      RepositoryProvider<TokenStore>.value(
        value: tokens,
        child: MaterialApp(
          home: Builder(
            builder:
                (context) => Scaffold(
                  body: FilledButton(
                    onPressed: () async {
                      allowed =
                          issue == null
                              ? await ensureAttendanceLocationAccess(context)
                              : await showLocationConsentPrompt(
                                context,
                                issue: issue,
                              );
                    },
                    child: const Text('Punch In'),
                  ),
                ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Punch In'));
    await tester.pumpAndSettle();
  }

  Future<void> allowLocation(WidgetTester tester) async {
    await tester.tap(find.text('Allow location'));
    await tester.pumpAndSettle();
  }

  Future<void> returnFromSettings(WidgetTester tester) async {
    binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pumpAndSettle();
  }

  testWidgets(
    'missing coordinates offers registration and can be cancelled before requesting GPS',
    (tester) async {
      final profile = PromoterProfile.fromJson({
        'id': 'promoter',
        'locationId': 'site',
        'locationName': 'Test kiosk',
        'shiftId': 'assigned',
      });
      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder:
                (context) => Scaffold(
                  body: FilledButton(
                    onPressed:
                        () => promptForKioskCoordinates(context, profile),
                    child: const Text('Punch In'),
                  ),
                ),
          ),
        ),
      );
      await tester.tap(find.text('Punch In'));
      await tester.pumpAndSettle();
      expect(find.text('Request kiosk coordinate approval'), findsOneWidget);
      expect(find.textContaining('Test kiosk'), findsOneWidget);
      expect(location.requests, 0);
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect(find.byType(AlertDialog), findsNothing);
      expect(location.requests, 0);
    },
  );

  testWidgets('first punch requests access and continues after grant', (
    tester,
  ) async {
    await punchIn(tester);
    expect(find.text('Enable location for attendance?'), findsOneWidget);
    expect(location.requests, 0);
    await allowLocation(tester);
    expect(location.requests, 1);
    expect(tokens.consent, isTrue);
    expect(allowed, isTrue);
    expect(find.byType(AlertDialog), findsNothing);
  });

  testWidgets('saved consent with current access continues without a prompt', (
    tester,
  ) async {
    tokens.consent = true;
    location.permission = LocationPermission.always;
    await punchIn(tester);
    expect(allowed, isTrue);
    expect(location.requests, 0);
    expect(find.byType(AlertDialog), findsNothing);
  });

  testWidgets('revoked access is requested even with saved consent', (
    tester,
  ) async {
    tokens.consent = true;
    await punchIn(tester);
    expect(allowed, isNull);
    await allowLocation(tester);
    expect(location.requests, 1);
    expect(allowed, isTrue);
  });

  testWidgets('declining permission does not open settings or punch in', (
    tester,
  ) async {
    location.requestedPermission = LocationPermission.denied;
    await punchIn(tester);
    await allowLocation(tester);
    expect(tokens.consent, isFalse);
    expect(allowed, isNull);
    expect(location.appSettingsOpened, 0);
    expect(
      find.textContaining('Location permission is required'),
      findsOneWidget,
    );
    await tester.tap(find.text('Not now'));
    await tester.pumpAndSettle();
    expect(allowed, isFalse);
  });

  testWidgets('permanent denial opens settings and resumes after grant', (
    tester,
  ) async {
    location.requestedPermission = LocationPermission.deniedForever;
    await punchIn(tester);
    await allowLocation(tester);
    expect(location.appSettingsOpened, 1);
    expect(allowed, isNull);
    location.permission = LocationPermission.always;
    await returnFromSettings(tester);
    expect(allowed, isTrue);
    expect(tokens.consent, isTrue);
  });

  testWidgets('returning without a grant does not reopen settings', (
    tester,
  ) async {
    location.permission = LocationPermission.deniedForever;
    await punchIn(tester);
    await allowLocation(tester);
    await returnFromSettings(tester);
    expect(location.appSettingsOpened, 1);
    expect(location.requests, 0);
    expect(allowed, isNull);
    expect(tokens.consent, isFalse);
  });

  testWidgets('GPS settings are rechecked before continuing', (tester) async {
    location.enabled = false;
    location.permission = LocationPermission.always;
    await punchIn(tester);
    await allowLocation(tester);
    expect(location.locationSettingsOpened, 1);
    expect(allowed, isNull);
    location.enabled = true;
    await returnFromSettings(tester);
    expect(allowed, isTrue);
  });

  testWidgets('active punch opens settings and rechecks always access', (
    tester,
  ) async {
    tokens.consent = true;
    location.permission = LocationPermission.whileInUse;
    await punchIn(tester, issue: 'BACKGROUND_PERMISSION_REQUIRED');
    expect(find.text('Attendance GPS paused'), findsOneWidget);
    expect(find.textContaining('Permissions → Location'), findsOneWidget);
    await tester.tap(find.text('Open settings'));
    await tester.pumpAndSettle();
    expect(location.appSettingsOpened, 1);
    location.permission = LocationPermission.always;
    await returnFromSettings(tester);
    expect(allowed, isTrue);
    expect(location.appSettingsOpened, 1);
  });

  testWidgets('foreground access alone requires background permission', (
    tester,
  ) async {
    location.permission = LocationPermission.whileInUse;
    location.requestedPermission = LocationPermission.whileInUse;
    await punchIn(tester);
    await allowLocation(tester);
    expect(location.appSettingsOpened, 1);
    expect(
      find.text('Choose "Allow all the time" in app location settings.'),
      findsOneWidget,
    );
    expect(allowed, isNull);
    location.permission = LocationPermission.always;
    await returnFromSettings(tester);
    expect(allowed, isTrue);
  });

  testWidgets('approximate location requires precise access', (tester) async {
    location.permission = LocationPermission.always;
    location.accuracy = LocationAccuracyStatus.reduced;
    await punchIn(tester);
    await allowLocation(tester);
    expect(location.appSettingsOpened, 1);
    expect(allowed, isNull);
    location.accuracy = LocationAccuracyStatus.precise;
    await returnFromSettings(tester);
    expect(allowed, isTrue);
  });

  testWidgets('notification denial keeps punch in pending', (tester) async {
    notificationsAllowed = false;
    location.permission = LocationPermission.always;
    await punchIn(tester);
    await allowLocation(tester);
    expect(allowed, isNull);
    expect(tokens.consent, isFalse);
    expect(find.textContaining('Allow notifications'), findsOneWidget);
    notificationsAllowed = true;
    await allowLocation(tester);
    expect(allowed, isTrue);
  });
}
