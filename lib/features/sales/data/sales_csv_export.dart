import 'dart:convert';

import '../../../core/utils/csv_codec.dart';
import '../../attendance/domain/attendance_timeline.dart';

class SalesCsvExport {
  static const columns = <String>[
    'record_type',
    'owner_id',
    'access_id',
    'sale_id',
    'server_transaction_id',
    'created_at_utc',
    'status',
    'items_json',
    'presence_id',
    'presence_json',
    'event_id',
    'captured_at_utc',
    'latitude',
    'longitude',
    'accuracy_meters',
    'source',
    'mock_location',
    'device_id',
    'sequence_number',
    'presence_status',
    'distance_meters',
    'attendance_day_id',
    'location_id',
    'work_date',
    'timezone',
    'shift_start_utc',
    'shift_end_utc',
    'target_minutes',
    'interval_minutes',
    'interval_start_utc',
    'interval_end_utc',
    'credited_minutes',
    'verified_minutes',
  ];

  static String encode(Map<String, Object?> snapshot) {
    final ownerId = snapshot['ownerId']! as String;
    final targetLocation = snapshot['targetLocation'];
    final rows = <List<Object?>>[columns];
    final attendanceRows = <String, List<List<Object?>>>{};
    final punches = <String, List<Map<String, Object?>>>{};
    final fixes = <String, List<AttendanceFix>>{};
    final timelines = {
      for (final raw in snapshot['attendanceDays'] as List? ?? [])
        (raw as Map)['id']: AttendanceTimeline(Map<String, Object?>.from(raw)),
    };
    final now =
        DateTime.tryParse(snapshot['exportedAtUtc']?.toString() ?? '') ??
        DateTime.now();
    final legacyRows = <List<Object?>>[];
    void addAttendance(String type, Map<String, Object?> values) {
      final id = values['attendance_day_id'];
      final row = _record(type, values);
      if (id is String && id.startsWith('$ownerId/')) {
        attendanceRows.putIfAbsent(id, () => []).add(row);
      } else {
        values.remove('attendance_day_id');
        legacyRows.add(_record(type, values));
      }
    }

    for (final raw in snapshot['sales']! as List) {
      final sale = raw as Map;
      final accessId = sale['accessId'];
      if ((accessId is! String || accessId.isEmpty) &&
          (sale['status'] != 'SYNCED' || sale['serverTransactionId'] == null)) {
        throw StateError(
          'A pending sale is not linked to an administrator access file.',
        );
      }
      rows.add(
        _record('sales', {
          'owner_id': ownerId,
          'access_id': accessId,
          'sale_id': sale['saleId'],
          'server_transaction_id': sale['serverTransactionId'],
          'created_at_utc': sale['createdAtUtc'],
          'status': sale['status'],
          'items_json': jsonEncode(sale['items']),
        }),
      );
    }
    for (final raw in snapshot['presence']! as List) {
      final record = raw as Map;
      if (record['attendance_day_id'] case final String id) {
        punches
            .putIfAbsent(id, () => [])
            .add(Map<String, Object?>.from(record));
      }
      addAttendance('presence', {
        'owner_id': ownerId,
        'access_id': record['access_id'],
        'presence_id': record['presence_id'],
        'attendance_day_id': record['attendance_day_id'],
        'presence_json': jsonEncode({
          'locationId': record['location_id'],
          'locationName': record['location_name'],
          'checkedInAtUtc': record['checked_in_at'],
          'checkedOutAtUtc': record['checked_out_at'],
        }),
      });
    }
    for (final raw in snapshot['locationEvents']! as List) {
      final record = raw as Map;
      final event = record['event'] as Map;
      final dayId = record['attendanceDayId'];
      final timeline = timelines[dayId];
      final capturedAt = DateTime.tryParse(
        event['capturedAt']?.toString() ?? '',
      );
      final target =
          AttendanceTimeline.matchingDeviceTarget(
            event['targetLocation'],
            event['locationId'],
            capturedAt,
          ) ??
          AttendanceTimeline.matchingDeviceTarget(
            targetLocation,
            event['locationId'],
            capturedAt,
          );
      DateTime? intervalStart;
      DateTime? intervalEnd;
      if (dayId is String && capturedAt != null) {
        fixes.putIfAbsent(dayId, () => []).add((
          id: event['eventId']! as String,
          capturedAt: capturedAt,
          event: {
            ...Map<String, Object?>.from(event),
            'targetLocation': target,
          },
          serverStatus: record['serverStatus'] as String?,
        ));
        final index = timeline?.slotIndex(capturedAt);
        if (timeline != null && index != null) {
          intervalStart = timeline.start.add(
            Duration(minutes: index * timeline.minutes),
          );
          intervalEnd = intervalStart.add(Duration(minutes: timeline.minutes));
          if (intervalEnd.isAfter(timeline.end)) intervalEnd = timeline.end;
        }
      }
      addAttendance('location_event', {
        'owner_id': ownerId,
        'access_id': event['accessId'],
        'event_id': event['eventId'],
        'attendance_day_id': record['attendanceDayId'],
        'interval_start_utc': intervalStart?.toIso8601String(),
        'interval_end_utc': intervalEnd?.toIso8601String(),
        'location_id': event['locationId'],
        if (target != null || event['punchedAt'] != null)
          'presence_json': jsonEncode({
            if (target != null) 'targetLocation': target,
            if (event['punchedAt'] != null) 'punchedAt': event['punchedAt'],
          }),
        'captured_at_utc': event['capturedAt'],
        'latitude': event['latitude'],
        'longitude': event['longitude'],
        'accuracy_meters': event['accuracyMeters'],
        'source': event['source'],
        'mock_location': event['mockLocation'],
        'device_id': event['deviceId'],
        'sequence_number': event['sequence'],
        'presence_status': event['presenceStatus'],
        'distance_meters': event['distanceMeters'],
      });
    }
    for (final id in attendanceRows.keys.toList()..sort()) {
      final timeline = timelines[id];
      final samples = fixes[id] ?? [];
      final intervals =
          timeline?.intervals(samples, now) ?? <AttendanceInterval>[];
      final verified = intervals.fold(
        0,
        (sum, slot) => sum + slot.creditedMinutes,
      );
      rows.add(
        _record('attendance_day', {
          'owner_id': ownerId,
          'attendance_day_id': id,
          'work_date': id.substring(ownerId.length + 1),
          if (timeline != null) ...{
            'location_id': timeline.locationId,
            'timezone': timeline.timezone,
            'shift_start_utc': timeline.start.toIso8601String(),
            'shift_end_utc': timeline.end.toIso8601String(),
            'target_minutes': timeline.target,
            'interval_minutes': timeline.minutes,
            'verified_minutes': verified,
            'presence_status': timeline.dailyStatus(
              verified,
              samples.isNotEmpty,
              timeline.reportedMinutes(punches[id] ?? [], now),
              now,
            ),
          },
        }),
      );
      for (final slot in intervals) {
        rows.add(
          _record('interval', {
            'owner_id': ownerId,
            'attendance_day_id': id,
            'interval_start_utc': slot.from.toIso8601String(),
            'interval_end_utc': slot.to.toIso8601String(),
            'presence_status': slot.status,
            'credited_minutes': slot.creditedMinutes,
          }),
        );
      }
      rows.addAll(attendanceRows[id]!);
    }
    rows.addAll(legacyRows);
    return '${CsvCodec.encode(rows)}\r\n';
  }

  static List<Object?> _record(String type, Map<String, Object?> values) =>
      columns
          .map((column) => column == 'record_type' ? type : values[column])
          .toList();
}
