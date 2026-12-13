import 'dart:io';
import 'dart:convert';
import 'dart:typed_data';
import 'dart:ui' show Rect;
import 'package:file_picker/file_picker.dart';
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';
import 'offline_sales_queue.dart';
import 'sales_csv_export.dart';
import '../presentation/export_period_dialog.dart';

enum ExportDataType {
  sales('sales'),
  presence('presence'),
  all('sales and presence');

  const ExportDataType(this.label);
  final String label;
}

class ReturnExportService {
  static Future<List<int>> _createCsv(
    String ownerId,
    ExportPeriod? period,
    ExportDataType type,
  ) async {
    final snapshot = await (await OfflineSalesQueue.open()).exportSnapshot(
      ownerId,
    );
    return utf8.encode(buildCsv(snapshot, period, type));
  }

  static String buildCsv(
    Map<String, Object?> snapshot,
    ExportPeriod? period,
    ExportDataType type,
  ) {
    final data = Map<String, Object?>.of(snapshot);
    bool inPeriod(Object? raw) {
      if (period == null) return true;
      final time = DateTime.tryParse(raw?.toString() ?? '');
      return time != null && period.includes(time);
    }

    data['sales'] = (snapshot['sales']! as List)
        .where((raw) {
          final sale = raw as Map;
          return type != ExportDataType.presence &&
              inPeriod(sale['createdAtUtc']);
        })
        .toList(growable: false);
    final punches = (snapshot['presence']! as List).cast<Map>();
    final fixes = (snapshot['locationEvents']! as List).cast<Map>();
    final workDays = {
      for (final punch in punches)
        if (inPeriod(punch['checked_in_at']) ||
            inPeriod(punch['checked_out_at']))
          if (punch['attendance_day_id'] case final String id) id,
      for (final fix in fixes)
        if (inPeriod(fix['capturedAt']))
          if (fix['attendanceDayId'] case final String id) id,
    };
    data['presence'] =
        type != ExportDataType.sales
            ? punches
                .where(
                  (punch) =>
                      workDays.contains(punch['attendance_day_id']) ||
                      inPeriod(punch['checked_in_at']) ||
                      inPeriod(punch['checked_out_at']),
                )
                .toList()
            : [];
    data['locationEvents'] =
        type != ExportDataType.sales
            ? fixes
                .where(
                  (fix) =>
                      workDays.contains(fix['attendanceDayId']) ||
                      inPeriod(fix['capturedAt']),
                )
                .toList()
            : [];
    if (type != ExportDataType.sales) {
      final savedSnapshots = snapshot['snapshots'] as List? ?? [];
      for (final raw in savedSnapshots) {
        final saved = raw as Map;
        if (saved['key'] == 'target_location') {
          data['targetLocation'] = saved['value'];
          break;
        }
      }
    }
    return SalesCsvExport.encode(data);
  }

  static String _fileName(ExportDataType type) =>
      '${type == ExportDataType.all ? 'sales-and-presence' : type.name}-${DateTime.now().toUtc().millisecondsSinceEpoch}.csv';

  static Future<bool> download(
    String ownerId,
    ExportPeriod? period,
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
    ExportPeriod? period,
    ExportDataType type, {
    Rect? shareOrigin,
  }) async {
    final bytes = await _createCsv(ownerId, period, type);
    final directory = await getTemporaryDirectory();
    final file = File('${directory.path}/${_fileName(type)}');
    await file.writeAsBytes(bytes, flush: true);
    await SharePlus.instance.share(
      ShareParams(
        files: [XFile(file.path, mimeType: 'text/csv')],
        text: '${type.label} records for administrator import.',
        sharePositionOrigin: shareOrigin,
      ),
    );
  }
}
