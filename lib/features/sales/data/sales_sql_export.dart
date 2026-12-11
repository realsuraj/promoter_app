import 'dart:convert';
import 'package:archive/archive.dart';

class SalesSqlExport {
  static List<int> zip(Map<String, Object?> snapshot) {
    final archive = Archive();
    for (final entry in sqlFiles(snapshot).entries) {
      final bytes = utf8.encode(entry.value);
      archive.addFile(ArchiveFile(entry.key, bytes.length, bytes));
    }
    return ZipEncoder().encode(archive)!;
  }

  static Map<String, String> sqlFiles(Map<String, Object?> snapshot) {
    final ownerId = snapshot['ownerId']! as String;
    final sales = <Map<String, Object?>>[];
    for (final raw in snapshot['sales']! as List) {
      final sale = raw as Map;
      final accessId = sale['accessId'];
      if ((accessId is! String || accessId.isEmpty) &&
          (sale['status'] != 'SYNCED' || sale['serverTransactionId'] == null)) {
        throw StateError(
          'A pending sale is not linked to an administrator access file.',
        );
      }
      sales.add({
        'owner_id': ownerId,
        'access_id': accessId,
        'sale_id': sale['saleId'],
        'server_transaction_id': sale['serverTransactionId'],
        'created_at_utc': sale['createdAtUtc'],
        'status': sale['status'],
        'items_json': jsonEncode(sale['items']),
      });
    }
    final presence = (snapshot['presence']! as List).map((raw) {
      final record = raw as Map;
      return <String, Object?>{
        'owner_id': ownerId,
        'access_id': record['access_id'],
        'presence_id': record['presence_id'],
        'presence_json': jsonEncode({
          'locationId': record['location_id'],
          'locationName': record['location_name'],
          'checkedInAtUtc': record['checked_in_at'],
          'checkedOutAtUtc': record['checked_out_at'],
        }),
      };
    });
    final locationEvents = (snapshot['locationEvents']! as List)
        .map((raw) {
          final record = raw as Map;
          final event = record['event'] as Map;
          return <String, Object?>{
            'owner_id': ownerId,
            'access_id': event['accessId'],
            'event_id': event['eventId'],
            'captured_at_utc': event['capturedAt'],
            'latitude': event['latitude'],
            'longitude': event['longitude'],
            'accuracy_meters': event['accuracyMeters'],
            'source': event['source'],
            'mock_location': event['mockLocation'],
            'device_id': event['deviceId'],
            'sequence_number': event['sequence'],
          };
        });
    return {
      'sales.sql': _table('kiosk_export_sales', {
        'owner_id': 'TEXT',
        'access_id': 'TEXT',
        'sale_id': 'TEXT',
        'server_transaction_id': 'TEXT',
        'created_at_utc': 'TEXT',
        'status': 'TEXT',
        'items_json': 'TEXT',
      }, sales),
      'presence.sql': '${_table('kiosk_export_presence', {
        'owner_id': 'TEXT',
        'access_id': 'TEXT',
        'presence_id': 'TEXT',
        'presence_json': 'TEXT',
      }, presence)}${_table('kiosk_export_location_events', {
        'owner_id': 'TEXT',
        'access_id': 'TEXT',
        'event_id': 'TEXT',
        'captured_at_utc': 'TEXT',
        'latitude': 'TEXT',
        'longitude': 'TEXT',
        'accuracy_meters': 'TEXT',
        'source': 'TEXT',
        'mock_location': 'TEXT',
        'device_id': 'TEXT',
        'sequence_number': 'TEXT',
      }, locationEvents)}',
    };
  }

  static String _table(
    String name,
    Map<String, String> columns,
    Iterable<Map<String, Object?>> rows,
  ) {
    final output = StringBuffer('CREATE TABLE $name (');
    output.writeln(
      '${columns.entries.map((entry) => '${entry.key} ${entry.value}').join(', ')});',
    );
    for (final row in rows) {
      output.writeln(
        'INSERT INTO $name (${columns.keys.join(', ')}) VALUES (${columns.keys.map((key) => _value(row[key])).join(', ')});',
      );
    }
    return output.toString();
  }

  static String _value(Object? value) =>
      value == null ? 'NULL' : "'${value.toString().replaceAll("'", "''")}'";
}
