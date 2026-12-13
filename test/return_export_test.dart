// ignore_for_file: deprecated_member_use

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:promoter_kiosk/core/utils/csv_codec.dart';
import 'package:promoter_kiosk/features/sales/data/return_export_service.dart';
import 'package:promoter_kiosk/features/sales/presentation/return_export_dialog.dart';

void main() {
  test(
    'Export all writes sales, intervals, punches and GPS with their device kiosk',
    () {
      const id = 'promoter/2026-12-11';
      final csv = ReturnExportService.buildCsv(
        {
          'ownerId': 'promoter',
          'exportedAtUtc': '2026-12-13T08:00:00Z',
          'sales': [
            {
              'saleId': 'sale',
              'accessId': 'grant',
              'createdAtUtc': '2026-12-10T09:00:00Z',
              'status': 'PENDING',
              'items': [],
            },
          ],
          'attendanceDays': [
            {
              'id': id,
              'work_date': '2026-12-11',
              'timezone': 'UTC',
              'location_id': 'kiosk',
              'shift_start': '2026-12-11T09:00:00Z',
              'shift_end': '2026-12-11T17:00:00Z',
              'target_minutes': 480,
            },
          ],
          'presence': [
            {
              'attendance_day_id': id,
              'location_id': 'kiosk',
              'presence_id': 'punch',
              'checked_in_at': '2026-12-11T09:00:00Z',
            },
          ],
          'locationEvents': [
            {
              'attendanceDayId': id,
              'capturedAt': '2026-12-11T09:05:00Z',
              'event': {
                'eventId': 'gps',
                'capturedAt': '2026-12-11T09:05:00Z',
                'locationId': 'kiosk',
              },
            },
          ],
          'snapshots': [
            {
              'key': 'target_location',
              'value': {
                'locationId': 'kiosk',
                'latitude': 19.1,
                'longitude': 72.8,
                'capturedAtUtc': '2026-12-11T08:55:00Z',
              },
            },
          ],
        },
        null,
        ExportDataType.all,
      );
      final values = CsvCodec.decode(csv);
      final rows =
          values
              .skip(1)
              .map((row) => Map.fromIterables(values.first, row))
              .toList();
      expect(rows.first['record_type'], 'sales');
      expect(rows.where((r) => r['record_type'] == 'interval'), hasLength(32));
      expect(rows.where((r) => r['record_type'] == 'presence'), hasLength(1));
      final fix = rows.singleWhere((r) => r['record_type'] == 'location_event');
      expect(fix['attendance_day_id'], id);
      expect(fix['presence_json'], contains('targetLocation'));
    },
  );

  testWidgets('Export all immediately offers Share and Download', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder:
              (context) => Scaffold(
                body: FilledButton(
                  onPressed:
                      () => showReturnExport(
                        context,
                        Future.value('promoter'),
                        ExportDataType.all,
                      ),
                  child: const Text('Start export'),
                ),
              ),
        ),
      ),
    );
    await tester.tap(find.text('Start export'));
    await tester.pumpAndSettle();
    expect(find.text('Share CSV'), findsOneWidget);
    expect(find.text('Download CSV'), findsOneWidget);
  });
}
