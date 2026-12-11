import 'dart:io';
import 'dart:convert';
import 'dart:typed_data';
import 'package:file_picker/file_picker.dart';
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';
import 'offline_sales_queue.dart';
import 'sales_csv_export.dart';
import '../presentation/export_period_dialog.dart';

enum ExportDataType { sales, presence }

class ReturnExportService {
  static Future<List<int>> _createCsv(
    String ownerId,
    ExportPeriod period,
    ExportDataType type,
  ) async {
    final snapshot = await (await OfflineSalesQueue.open()).exportSnapshot(
      ownerId,
    );
    snapshot['sales'] = (snapshot['sales']! as List)
        .where((raw) {
          final sale = raw as Map;
          final createdAt = sale['createdAtUtc'];
          return createdAt is String &&
              period.includes(DateTime.parse(createdAt));
        })
        .where((_) => type == ExportDataType.sales)
        .toList(growable: false);
    snapshot['presence'] = (snapshot['presence']! as List)
        .where((raw) {
          final record = raw as Map;
          final checkedInAt = record['checked_in_at'];
          return checkedInAt is String &&
              period.includes(DateTime.parse(checkedInAt));
        })
        .where((_) => type == ExportDataType.presence)
        .toList(growable: false);
    snapshot['locationEvents'] = (snapshot['locationEvents']! as List)
        .where((raw) {
          final record = raw as Map;
          final event = record['event'] as Map;
          final capturedAt = event['capturedAt'];
          return type == ExportDataType.presence &&
              capturedAt is String &&
              period.includes(DateTime.parse(capturedAt));
        })
        .toList(growable: false);
    if (type == ExportDataType.presence) {
      final savedSnapshots = snapshot['snapshots']! as List;
      for (final raw in savedSnapshots) {
        final saved = raw as Map;
        if (saved['key'] == 'target_location') {
          snapshot['targetLocation'] = saved['value'];
          break;
        }
      }
    }
    return utf8.encode(SalesCsvExport.encode(snapshot));
  }

  static String _fileName(ExportDataType type) =>
      '${type.name}-${DateTime.now().toUtc().millisecondsSinceEpoch}.csv';

  static Future<bool> download(
    String ownerId,
    ExportPeriod period,
    ExportDataType type,
  ) async {
    final bytes = await _createCsv(ownerId, period, type);
    return await FilePicker.saveFile(
          fileName: _fileName(type),
          bytes: Uint8List.fromList(bytes),
          mimeType: 'text/csv',
        ) !=
        null;
  }

  static Future<void> share(
    String ownerId,
    ExportPeriod period,
    ExportDataType type,
  ) async {
    final bytes = await _createCsv(ownerId, period, type);
    final directory = await getTemporaryDirectory();
    final file = File('${directory.path}/${_fileName(type)}');
    await file.writeAsBytes(bytes, flush: true);
    await Share.shareXFiles([
      XFile(file.path, mimeType: 'text/csv'),
    ], text: '${type.name} records for administrator import.');
  }
}
