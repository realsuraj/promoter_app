import 'dart:convert';

import '../../../core/utils/csv_codec.dart';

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
  ];

  static String encode(Map<String, Object?> snapshot) {
    final ownerId = snapshot['ownerId']! as String;
    final targetLocation = snapshot['targetLocation'];
    final rows = <List<Object?>>[columns];
    final attendanceRows = <String, List<List<Object?>>>{};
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
          if (targetLocation is Map) 'targetLocation': targetLocation,
        }),
      });
    }
    for (final raw in snapshot['locationEvents']! as List) {
      final record = raw as Map;
      final event = record['event'] as Map;
      addAttendance('location_event', {
        'owner_id': ownerId,
        'access_id': event['accessId'],
        'event_id': event['eventId'],
        'attendance_day_id': record['attendanceDayId'],
        'location_id': event['locationId'],
        if (targetLocation is Map)
          'presence_json': jsonEncode({'targetLocation': targetLocation}),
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
      rows.add(
        _record('attendance_day', {
          'owner_id': ownerId,
          'attendance_day_id': id,
          'work_date': id.substring(ownerId.length + 1),
        }),
      );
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
