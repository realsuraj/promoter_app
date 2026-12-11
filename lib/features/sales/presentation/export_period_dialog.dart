import 'package:flutter/material.dart';

class ExportPeriod {
  const ExportPeriod.days({required this.from, required this.to})
    : byDay = true,
      fromMinute = 0,
      toMinute = 1439;

  const ExportPeriod.times({required this.fromMinute, required this.toMinute})
    : byDay = false,
      from = null,
      to = null;

  final bool byDay;
  final DateTime? from;
  final DateTime? to;
  final int fromMinute;
  final int toMinute;

  bool includes(DateTime value) {
    final local = value.toLocal();
    if (byDay) {
      final day = DateTime(local.year, local.month, local.day);
      final first = DateTime(from!.year, from!.month, from!.day);
      final last = DateTime(to!.year, to!.month, to!.day);
      return !day.isBefore(first) && !day.isAfter(last);
    }
    final minute = local.hour * 60 + local.minute;
    return fromMinute <= toMinute
        ? minute >= fromMinute && minute <= toMinute
        : minute >= fromMinute || minute <= toMinute;
  }
}

Future<ExportPeriod?> showExportPeriodDialog(BuildContext context) =>
    showDialog<ExportPeriod>(
      context: context,
      builder: (context) => const _ExportPeriodDialog(),
    );

class _ExportPeriodDialog extends StatefulWidget {
  const _ExportPeriodDialog();

  @override
  State<_ExportPeriodDialog> createState() => _ExportPeriodDialogState();
}

class _ExportPeriodDialogState extends State<_ExportPeriodDialog> {
  bool _byDay = true;
  DateTime _from = DateTime.now();
  DateTime _to = DateTime.now();
  TimeOfDay _fromTime = const TimeOfDay(hour: 0, minute: 0);
  TimeOfDay _toTime = const TimeOfDay(hour: 23, minute: 59);
  String? _error;

  Future<void> _pickDate(bool from) async {
    final current = from ? _from : _to;
    final selected = await showDatePicker(
      context: context,
      initialDate: current,
      firstDate: DateTime(2000),
      lastDate: DateTime(2100),
    );
    if (selected == null || !mounted) return;
    setState(() {
      if (from) {
        _from = selected;
      } else {
        _to = selected;
      }
      _error = null;
    });
  }

  Future<void> _pickTime(bool from) async {
    final selected = await showTimePicker(
      context: context,
      initialTime: from ? _fromTime : _toTime,
    );
    if (selected == null || !mounted) return;
    setState(() {
      if (from) {
        _fromTime = selected;
      } else {
        _toTime = selected;
      }
    });
  }

  String _dateLabel(DateTime value) =>
      '${value.day.toString().padLeft(2, '0')}/${value.month.toString().padLeft(2, '0')}/${value.year}';

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('Choose export period'),
    content: Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        RadioListTile<bool>(
          contentPadding: EdgeInsets.zero,
          value: true,
          groupValue: _byDay,
          title: const Text('Day to day'),
          subtitle: const Text('Choose a start and end date.'),
          onChanged: (value) => setState(() => _byDay = value!),
        ),
        RadioListTile<bool>(
          contentPadding: EdgeInsets.zero,
          value: false,
          groupValue: _byDay,
          title: const Text('Time to time'),
          subtitle: const Text('Apply a time of day across all dates.'),
          onChanged: (value) => setState(() => _byDay = value!),
        ),
        const SizedBox(height: 8),
        Row(
          children: [
            Expanded(
              child: OutlinedButton.icon(
                onPressed: () => _byDay ? _pickDate(true) : _pickTime(true),
                icon: Icon(_byDay ? Icons.calendar_today : Icons.schedule),
                label: Text(
                  _byDay ? _dateLabel(_from) : _fromTime.format(context),
                ),
              ),
            ),
            const Padding(
              padding: EdgeInsets.symmetric(horizontal: 8),
              child: Text('to'),
            ),
            Expanded(
              child: OutlinedButton.icon(
                onPressed: () => _byDay ? _pickDate(false) : _pickTime(false),
                icon: Icon(_byDay ? Icons.calendar_today : Icons.schedule),
                label: Text(_byDay ? _dateLabel(_to) : _toTime.format(context)),
              ),
            ),
          ],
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
          if (_byDay && _from.isAfter(_to)) {
            setState(
              () => _error = 'The end date must be on or after the start date.',
            );
            return;
          }
          Navigator.pop(
            context,
            _byDay
                ? ExportPeriod.days(from: _from, to: _to)
                : ExportPeriod.times(
                  fromMinute: _fromTime.hour * 60 + _fromTime.minute,
                  toMinute: _toTime.hour * 60 + _toTime.minute,
                ),
          );
        },
        child: const Text('Export'),
      ),
    ],
  );
}
