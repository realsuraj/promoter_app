import 'dart:io';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/intl.dart';
import 'package:promoter_kiosk/core/network/api_client.dart';
import 'package:promoter_kiosk/core/security/token_store.dart';
import 'package:promoter_kiosk/features/trackers/tracker_screen.dart';
import 'package:promoter_kiosk/features/trackers/india_locations.dart';

class _Tokens extends TokenStore {
  _Tokens(this.currentRole) : super(const FlutterSecureStorage());
  final String currentRole;

  @override
  Future<String> role() async => currentRole;
}

class _Api extends ApiClient {
  _Api(super.tokens);

  @override
  Future<Map<String, dynamic>> tracker(String tracker, int year) async {
    final travel = tracker == 'travel';
    final today = DateFormat('yyyy-MM-dd').format(DateTime.now());
    return {
      'people': [
        {'id': 'asm-1', 'name': 'Test ASM'},
      ],
      'masters': {
        'brands': ['Loacker'],
        'stores': [
          {'name': 'Central Store', 'city': 'Mumbai'},
        ],
      },
      'rows': [
        {
          'serial': 1,
          'revision': 1,
          'asmId': 'asm-1',
          'asmName': 'Test ASM',
          'city': 'Mumbai',
          'start': today,
          'end': today,
          'status': 'Planned',
          if (travel) 'purpose': 'Retail visit',
          if (!travel) ...{
            'brand': 'Loacker',
            'store': 'Central Store',
            'displayType': 'Gondola',
            'hasPhoto': false,
          },
        },
      ],
    };
  }
}

Future<void> _open(WidgetTester tester, String role) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = const Size(360, 780);
  addTearDown(tester.view.resetDevicePixelRatio);
  addTearDown(tester.view.resetPhysicalSize);
  final tokens = _Tokens(role);
  await tester.pumpWidget(
    MultiRepositoryProvider(
      providers: [
        RepositoryProvider<TokenStore>.value(value: tokens),
        RepositoryProvider<ApiClient>.value(value: _Api(tokens)),
      ],
      child: MaterialApp(
        theme: ThemeData(fontFamily: 'Roboto'),
        home: const TrackerScreen(),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() async {
    final configFile = File('.dart_tool/package_config.json').absolute;
    final config =
        jsonDecode(await configFile.readAsString()) as Map<String, dynamic>;
    final flutter = (config['packages'] as List)
        .cast<Map<String, dynamic>>()
        .firstWhere((package) => package['name'] == 'flutter');
    final root = configFile.uri
        .resolve('${flutter['rootUri']}/')
        .resolve('../../bin/cache/artifacts/material_fonts/');
    final loader = FontLoader('Roboto');
    for (final weight in ['regular', 'medium', 'bold']) {
      loader.addFont(
        File.fromUri(
          root.resolve('roboto-$weight.ttf'),
        ).readAsBytes().then(ByteData.sublistView),
      );
    }
    await loader.load();
  });
  testWidgets(
    'ASM sees a phone-friendly travel agenda and can switch to visibility',
    (tester) async {
      await _open(tester, 'ASM');
      expect(find.text('Travel Plan'), findsOneWidget);
      expect(find.text('Mumbai'), findsOneWidget);
      expect(find.text('Plan a Trip'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.tap(find.byTooltip('Next month'));
      await tester.pumpAndSettle();
      expect(find.text('No trips found'), findsOneWidget);
      await tester.tap(find.byTooltip('Previous month'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Visibility'));
      await tester.pumpAndSettle();
      expect(find.text('Store Visibility'), findsOneWidget);
      expect(find.text('Central Store'), findsOneWidget);
      expect(find.text('Add Visibility'), findsOneWidget);
      await tester.enterText(find.byType(TextField), 'Missing city');
      await tester.pumpAndSettle();
      expect(find.text('No store visibility found'), findsOneWidget);
      expect(find.text('Central Store'), findsNothing);
      await tester.tap(find.byTooltip('Clear search'));
      await tester.pumpAndSettle();
      expect(find.text('Central Store'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('store manager sees assigned display agenda and editor', (
    tester,
  ) async {
    await _open(tester, 'BRAND_MANAGER');
    expect(find.text('Brand Manager'), findsOneWidget);
    expect(find.text('Central Store'), findsOneWidget);
    expect(find.text('Test ASM'), findsOneWidget);
    expect(find.text('Travel'), findsNothing);
    expect(tester.takeException(), isNull);
    await tester.runAsync(() async {
      final states = await IndiaLocations.states();
      expect(states.any((state) => state['name'] == 'Maharashtra'), isTrue);
      expect(await IndiaLocations.cities('MH'), contains('Mumbai'));
    });
    await tester.tap(find.text('Add Visibility'));
    await tester.pumpAndSettle();
    expect(find.text('Display details'), findsOneWidget);
    expect(find.text('Save display'), findsOneWidget);
    expect(find.text('Outlet name'), findsOneWidget);
    expect(find.text('State / UT'), findsOneWidget);
    expect(find.text('City'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
