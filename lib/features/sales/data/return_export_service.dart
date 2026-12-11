import 'dart:io';
import 'dart:convert';
import 'dart:typed_data';
import 'package:file_picker/file_picker.dart';
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';
import 'offline_sales_queue.dart';
import 'sales_csv_export.dart';
import '../presentation/export_period_dialog.dart';

class ReturnExportService {
  static Future<List<int>> _createCsv(
    String ownerId,
    ExportPeriod period,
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
        .toList(growable: false);
    snapshot['presence'] = (snapshot['presence']! as List)
        .where((raw) {
          final record = raw as Map;
          final checkedInAt = record['checked_in_at'];
          return checkedInAt is String &&
              period.includes(DateTime.parse(checkedInAt));
        })
        .toList(growable: false);
    return utf8.encode(SalesCsvExport.encode(snapshot));
  }

  static String _fileName() =>
      'sales-presence-${DateTime.now().toUtc().millisecondsSinceEpoch}.csv';

  static Future<bool> download(String ownerId, ExportPeriod period) async {
    final bytes = await _createCsv(ownerId, period);
    return await FilePicker.saveFile(
          fileName: _fileName(),
          bytes: Uint8List.fromList(bytes),
          mimeType: 'text/csv',
        ) !=
        null;
  }

  static Future<void> share(String ownerId, ExportPeriod period) async {
    final bytes = await _createCsv(ownerId, period);
    final directory = await getTemporaryDirectory();
    final file = File('${directory.path}/${_fileName()}');
    await file.writeAsBytes(bytes, flush: true);
    await Share.shareXFiles([
      XFile(file.path, mimeType: 'text/csv'),
    ], text: 'Sales and manual presence records for administrator import.');
  }
}
