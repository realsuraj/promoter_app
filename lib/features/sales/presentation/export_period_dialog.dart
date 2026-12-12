import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

class ExportPeriod {
  const ExportPeriod({required this.from, required this.to});

  final DateTime from;
  final DateTime to;

  bool includes(DateTime value) {
    final local = value.toLocal();
    return !local.isBefore(from) && !local.isAfter(to);
  }
}

Future<ExportPeriod?> showExportPeriodDialog(
  BuildContext context, {
  required String exportLabel,
}) => showDialog<ExportPeriod>(
  context: context,
  builder: (context) => _ExportPeriodDialog(exportLabel: exportLabel),
);

class _ExportPeriodDialog extends StatefulWidget {
  const _ExportPeriodDialog({required this.exportLabel});

  final String exportLabel;

  @override
  State<_ExportPeriodDialog> createState() => _ExportPeriodDialogState();
}

class _ExportPeriodDialogState extends State<_ExportPeriodDialog> {
  static const _minimumPeriod = Duration(hours: 2);
  late DateTime _from;
  late DateTime _to;
  String? _error;

  @override
  void initState() {
    super.initState();
    _to = DateTime.now();
    _from = _to.subtract(const Duration(hours: 24));
  }

  Future<void> _pickDateTime(bool isStart) async {
    final current = isStart ? _from : _to;
    final date = await showDatePicker(
      context: context,
      initialDate: current,
      firstDate: DateTime(2000),
      lastDate: DateTime(2100),
    );
    if (date == null || !mounted) return;
    final time = await showTimePicker(
      context: context,
      initialTime: TimeOfDay.fromDateTime(current),
    );
    if (time == null || !mounted) return;
    final selected = DateTime(
      date.year,
      date.month,
      date.day,
      time.hour,
      time.minute,
    );
    setState(() {
      if (isStart) {
        if (_to.difference(selected) < _minimumPeriod) {
          _error = 'The period must be at least 2 hours.';
          return;
        }
        _from = selected;
      } else {
        if (selected.difference(_from) < _minimumPeriod) {
          _error = 'The period must be at least 2 hours.';
          return;
        }
        _to = selected;
      }
      _error = null;
    });
  }

  String _label(DateTime value) =>
      DateFormat('dd MMM yyyy, hh:mm a').format(value);

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text('Export ${widget.exportLabel.toLowerCase()}'),
    content: Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const Text('Select the start and end date and time.'),
        const SizedBox(height: 16),
        OutlinedButton.icon(
          onPressed: () => _pickDateTime(true),
          icon: const Icon(Icons.calendar_today_outlined),
          label: Text('From  ${_label(_from)}'),
        ),
        const SizedBox(height: 8),
        OutlinedButton.icon(
          onPressed: () => _pickDateTime(false),
          icon: const Icon(Icons.event_outlined),
          label: Text('To      ${_label(_to)}'),
        ),
        if (_error != null) ...[
          const SizedBox(height: 8),
          Text(
            _error!,
            style: TextStyle(color: Theme.of(context).colorScheme.error),
          ),
        ],
      ],
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Cancel'),
      ),
      FilledButton(
        onPressed: () {
          if (_to.difference(_from) < _minimumPeriod) {
            setState(() => _error = 'The period must be at least 2 hours.');
            return;
          }
          Navigator.pop(context, ExportPeriod(from: _from, to: _to));
        },
        child: const Text('Export'),
      ),
    ],
  );
}
