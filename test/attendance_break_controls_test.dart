// ignore_for_file: deprecated_member_use

import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:promoter_kiosk/core/network/api_client.dart';
import 'package:promoter_kiosk/core/security/token_store.dart';
import 'package:promoter_kiosk/features/attendance/presentation/attendance_break_controls.dart';

class _BreakApi extends ApiClient {
  _BreakApi() : super(TokenStore(const FlutterSecureStorage()));

  bool punchSynced = false;
  Map<String, dynamic>? active;

  @override
  Future<Map<String, dynamic>> breakStatus(String presenceId) async {
    expect(presenceId, 'current-punch');
    return {
      'punchSynced': punchSynced,
      'types': [
        if (punchSynced)
          {'id': 'tea', 'label': 'Tea break', 'durationMinutes': 65},
      ],
      'activeBreak': active,
    };
  }

  @override
  Future<Map<String, dynamic>> startBreak(
    String presenceId,
    String typeId,
    String requestId,
  ) async {
    expect(typeId, 'tea');
    expect(requestId, isNotEmpty);
    active = {
      'id': 'recorded-break',
      'label': 'Tea break',
      'plannedMinutes': 65,
      'durationSeconds': 0,
    };
    return breakStatus(presenceId);
  }

  @override
  Future<Map<String, dynamic>> endBreak(String id) async {
    expect(id, 'recorded-break');
    active = null;
    return breakStatus('current-punch');
  }
}

void main() {
  testWidgets('starts and ends only the configured break after punch sync', (
    tester,
  ) async {
    final api = _BreakApi();
    Widget app(bool online) => MaterialApp(
      home: Scaffold(
        body: AttendanceBreakControls(
          api: api,
          presenceId: 'current-punch',
          online: online,
          punchBusy: false,
        ),
      ),
    );
    await tester.pumpWidget(app(true));
    await tester.pumpAndSettle();
    expect(find.text('Take Break'), findsNothing);
    expect(find.textContaining('after your punch-in syncs'), findsOneWidget);

    api.punchSynced = true;
    await tester.tap(find.text('Refresh breaks'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Take Break'));
    await tester.pumpAndSettle();
    expect(find.text('Washroom break'), findsNothing);
    expect(find.text('1h 5m'), findsOneWidget);
    await tester.tap(find.text('Tea break'));
    await tester.pumpAndSettle();
    expect(find.text('Tea break in progress'), findsOneWidget);
    expect(find.text('01:05:00'), findsOneWidget);
    await tester.pump(const Duration(seconds: 2));
    expect(find.text('01:04:58'), findsOneWidget);

    await tester.pumpWidget(app(false));
    expect(
      tester
          .widget<OutlinedButton>(
            find.widgetWithText(OutlinedButton, 'End Break'),
          )
          .onPressed,
      isNull,
    );
    await tester.pump(const Duration(seconds: 2));
    expect(find.text('01:04:56'), findsOneWidget);
    await tester.pumpWidget(app(true));
    await tester.pumpAndSettle();
    await tester.tap(find.text('End Break'));
    await tester.pumpAndSettle();
    expect(find.text('Break ended.'), findsOneWidget);
    expect(find.text('Take Break'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('restores an in-progress break and stops counting at zero', (
    tester,
  ) async {
    final api =
        _BreakApi()
          ..punchSynced = true
          ..active = {
            'id': 'recorded-break',
            'label': 'Tea break',
            'plannedMinutes': 65,
            'durationSeconds': 3898,
          };
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: AttendanceBreakControls(
            api: api,
            presenceId: 'current-punch',
            online: true,
            punchBusy: false,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('00:00:02'), findsOneWidget);
    await tester.pump(const Duration(seconds: 3));
    expect(find.text('00:00:00'), findsOneWidget);
    expect(find.textContaining('Time’s up'), findsOneWidget);
    expect(find.text('End Break'), findsOneWidget);
    expect(api.active, isNotNull);
    await tester.pumpWidget(const SizedBox());
  });
}
