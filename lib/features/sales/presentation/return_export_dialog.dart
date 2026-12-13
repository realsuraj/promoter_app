import 'package:flutter/material.dart';
import '../data/return_export_service.dart';
import 'export_period_dialog.dart';

enum _ExportDestination { share, download }

Future<void> showReturnExport(
  BuildContext context,
  Future<String?> owner,
  ExportDataType type,
) async {
  try {
    final ownerId = await owner;
    if (!context.mounted) return;
    if (ownerId == null) throw StateError('Sign in before exporting records.');
    final period =
        type == ExportDataType.all
            ? null
            : await showExportPeriodDialog(context, exportLabel: type.label);
    if (!context.mounted || (type != ExportDataType.all && period == null))
      return;
    final destination = await showDialog<_ExportDestination>(
      context: context,
      builder:
          (context) => SimpleDialog(
            title: Text(
              type == ExportDataType.all
                  ? 'Export all'
                  : 'Export ${type.label}',
            ),
            children: [
              if (type == ExportDataType.all)
                const Padding(
                  padding: EdgeInsets.fromLTRB(24, 0, 24, 8),
                  child: Text(
                    'All sales and presence records saved on this device, in one CSV.',
                  ),
                ),
              SimpleDialogOption(
                onPressed:
                    () => Navigator.pop(context, _ExportDestination.share),
                child: const ListTile(
                  leading: Icon(Icons.share_outlined),
                  title: Text('Share CSV'),
                ),
              ),
              SimpleDialogOption(
                onPressed:
                    () => Navigator.pop(context, _ExportDestination.download),
                child: const ListTile(
                  leading: Icon(Icons.download_outlined),
                  title: Text('Download CSV'),
                ),
              ),
            ],
          ),
    );
    if (destination == null || !context.mounted) return;
    if (destination == _ExportDestination.share) {
      final render = context.findRenderObject();
      final origin =
          render is RenderBox && render.hasSize && !render.size.isEmpty
              ? render.localToGlobal(Offset.zero) & render.size
              : null;
      await ReturnExportService.share(
        ownerId,
        period,
        type,
        shareOrigin: origin,
      );
    } else if (await ReturnExportService.download(ownerId, period, type) &&
        context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('CSV saved to the selected location.')),
      );
    }
  } catch (error) {
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'Could not export ${type.label}. ${error.toString().replaceFirst('Bad state: ', '')}',
          ),
        ),
      );
    }
  }
}
