import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:promoter_kiosk/features/profile/presentation/presence_shift_table.dart';
import 'package:promoter_kiosk/features/sales/data/offline_sales_queue.dart';

void main() {
  testWidgets(
    'shows both fixes in their own overtime rows and counts time once',
    (tester) async {
      const dayId = 'promoter/2026-12-11';
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(
              child: PresenceShiftTable(
                days: const [
                  {
                    'id': dayId,
                    'work_date': '2026-12-11',
                    'location_id': 'kiosk',
                    'timezone': 'UTC',
                    'shift_start': '2026-12-11T09:00:00Z',
                    'shift_end': '2026-12-11T17:00:00Z',
                    'target_minutes': 480,
                  },
                ],
                punches: const [],
                samples: const [
                  QueuedLocationEvent(
                    eventId: 'first',
                    event: {
                      'attendanceDayId': dayId,
                      'capturedAt': '2026-12-11T17:01:00Z',
                      'locationId': 'kiosk',
                      'accuracyMeters': 100,
                      'source': 'NETWORK',
                      'sequence': 1,
                    },
                    status: 'SYNCED',
                    serverStatus: 'LOCATION_UNCONFIGURED',
                  ),
                  QueuedLocationEvent(
                    eventId: 'second',
                    event: {
                      'attendanceDayId': dayId,
                      'capturedAt': '2026-12-11T17:04:00Z',
                      'locationId': 'kiosk',
                      'accuracyMeters': 5,
                      'source': 'GPS',
                      'sequence': 2,
                    },
                    status: 'SYNCED',
                    serverStatus: 'WITHIN_GEOFENCE',
                  ),
                ],
                now: DateTime.utc(2026, 12, 11, 18),
                activePunchId: null,
                punchExpiry: null,
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('11 Dec 2026'));
      await tester.pumpAndSettle();

      final table = tester.widget<DataTable>(find.byType(DataTable));
      String cell(int row, int column) =>
          (table.rows[row].cells[column].child as Text).data!;
      expect(table.columns, hasLength(8));
      expect(cell(0, 0), 'OT 17:00–17:15');
      expect(cell(0, 1), '17:01');
      expect(cell(0, 2), 'Kiosk coordinates missing');
      expect(cell(0, 6), '—');
      expect(cell(1, 0), 'OT 17:00–17:15');
      expect(cell(1, 1), '17:04');
      expect(cell(1, 2), 'Present at kiosk');
      expect(cell(1, 6), '11 min');
      expect(find.text('NETWORK · #1'), findsOneWidget);
      expect(find.text('GPS · #2'), findsOneWidget);
    },
  );
}
