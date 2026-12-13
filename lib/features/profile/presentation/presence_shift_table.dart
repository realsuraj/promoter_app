import 'package:flutter/material.dart';
import 'package:geolocator/geolocator.dart';
import 'package:intl/intl.dart';

import '../../attendance/domain/attendance_timeline.dart';
import '../../attendance/domain/shift_schedule.dart';
import '../../sales/data/offline_sales_queue.dart';

class PresenceShiftTable extends StatelessWidget {
  const PresenceShiftTable({
    super.key,
    required this.days,
    required this.punches,
    required this.samples,
    this.deviceTarget,
    this.radius = 10,
    required this.now,
    required this.activePunchId,
    required this.punchExpiry,
  });

  final List<Map<String, Object?>> days;
  final List<Map<String, Object?>> punches;
  final List<QueuedLocationEvent> samples;
  final Map? deviceTarget;
  final double radius;
  final DateTime now;
  final String? activePunchId;
  final DateTime? punchExpiry;

  @override
  Widget build(BuildContext context) {
    final shifts = <String, _ShiftRows>{};
    for (final day in days) {
      shifts[day['id']! as String] = _ShiftRows(
        day['work_date']! as String,
        day,
      );
    }
    for (final punch in punches) {
      final date = (punch['checked_in_at']! as String).substring(0, 10);
      final key = punch['attendance_day_id'] as String? ?? date;
      shifts.putIfAbsent(key, () => _ShiftRows(date)).punches.add(punch);
    }
    for (final sample in samples) {
      final date = (sample.event['capturedAt'] as String?)?.split('T').first;
      if (date == null || DateTime.tryParse(date) == null) continue;
      final link = sample.event['attendanceDayId'] as String? ?? date;
      shifts.putIfAbsent(link, () => _ShiftRows(date)).samples.add(sample);
    }
    final ordered =
        shifts.values
            .where(
              (shift) => shift.punches.isNotEmpty || shift.samples.isNotEmpty,
            )
            .toList()
          ..sort((a, b) => b.date.compareTo(a.date));
    if (ordered.isEmpty)
      return const Text('Punch in to start your first presence record.');
    return Column(
      children: [
        for (final shift in ordered)
          _ShiftTile(
            key: ValueKey(shift.day?['id'] ?? shift.date),
            shift: shift,
            deviceTarget: deviceTarget,
            radius: radius,
            now: now,
            activePunchId: activePunchId,
            punchExpiry: punchExpiry,
          ),
      ],
    );
  }
}

class _ShiftRows {
  _ShiftRows(this.date, [this.day]);
  final String date;
  final Map<String, Object?>? day;
  final punches = <Map<String, Object?>>[];
  final samples = <QueuedLocationEvent>[];
}

class _ShiftTile extends StatefulWidget {
  const _ShiftTile({
    super.key,
    required this.shift,
    this.deviceTarget,
    required this.radius,
    required this.now,
    required this.activePunchId,
    required this.punchExpiry,
  });

  final _ShiftRows shift;
  final Map? deviceTarget;
  final double radius;
  final DateTime now;
  final String? activePunchId;
  final DateTime? punchExpiry;

  @override
  State<_ShiftTile> createState() => _ShiftTileState();
}

class _ShiftTileState extends State<_ShiftTile> {
  int _limit = 30;

  String _time(DateTime value) => DateFormat('HH:mm').format(
    ShiftSchedule.inZone(
      value,
      widget.shift.day?['timezone'] as String? ?? 'Asia/Kolkata',
    ),
  );

  String _duration(Duration value) =>
      '${value.inHours}h ${value.inMinutes.remainder(60)}m';

  String _meters(Object? value) =>
      value is num ? '${value.toStringAsFixed(1)} m' : '—';

  String _coordinates(AttendanceFix? fix) {
    final lat = fix?.event['latitude'];
    final lon = fix?.event['longitude'];
    return lat is num && lon is num
        ? '${lat.toStringAsFixed(6)}, ${lon.toStringAsFixed(6)}'
        : '—';
  }

  String _evidenceLabel(AttendanceFix fix) {
    final source = fix.event['source'] ?? 'GPS';
    final sequence = fix.event['sequence'];
    return sequence == null ? '$source' : '$source · #$sequence';
  }

  AttendanceFix _savedFix(QueuedLocationEvent sample, DateTime at) {
    final event = {...sample.event};
    final target =
        AttendanceTimeline.matchingDeviceTarget(
          event['targetLocation'],
          event['locationId'],
          at,
        ) ??
        AttendanceTimeline.matchingDeviceTarget(
          widget.deviceTarget,
          event['locationId'],
          at,
        );
    event['targetLocation'] = target;
    final latitude = target?['latitude'];
    if (event['distanceMeters'] == null && latitude is num) {
      final longitude = target?['longitude'];
      final fixLatitude = event['latitude'];
      final fixLongitude = event['longitude'];
      if (longitude is num && fixLatitude is num && fixLongitude is num) {
        event['distanceMeters'] = Geolocator.distanceBetween(
          fixLatitude.toDouble(),
          fixLongitude.toDouble(),
          latitude.toDouble(),
          longitude.toDouble(),
        );
      }
    }
    return (
      id: sample.eventId,
      capturedAt: at,
      event: event,
      serverStatus: sample.serverStatus,
    );
  }

  void _showFixes(BuildContext context, List<AttendanceFix> fixes) {
    showDialog<void>(
      context: context,
      builder:
          (context) => AlertDialog(
            title: const Text('GPS evidence'),
            content: SizedBox(
              width: 350,
              child: ListView.builder(
                shrinkWrap: true,
                itemCount: fixes.length,
                itemBuilder: (context, index) {
                  final fix = fixes[index];
                  return ListTile(
                    title: Text(
                      '${_time(fix.capturedAt)} · ${AttendanceTimeline.label(AttendanceTimeline.fixStatus(fix))}',
                    ),
                    subtitle: Text(
                      '${_coordinates(fix)}\nAccuracy ${_meters(fix.event['accuracyMeters'])} · Distance ${_meters(fix.event['distanceMeters'])}\n'
                      '${_evidenceLabel(fix)}${fix.event['deviceId'] == null ? '' : ' · Device ${fix.event['deviceId']}'}',
                    ),
                  );
                },
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(context),
                child: const Text('Close'),
              ),
            ],
          ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final shift = widget.shift;
    final start = DateTime.tryParse('${shift.day?['shift_start']}');
    final end = DateTime.tryParse('${shift.day?['shift_end']}');
    var total = Duration.zero;
    var regular = Duration.zero;
    for (final punch in shift.punches) {
      final inAt = DateTime.parse(punch['checked_in_at']! as String);
      var outAt = DateTime.tryParse('${punch['checked_out_at']}');
      final expiry = widget.punchExpiry;
      if (outAt == null &&
          expiry != null &&
          punch['presence_id'] == widget.activePunchId) {
        outAt = widget.now.isBefore(expiry) ? widget.now : expiry;
      }
      if (outAt == null || !outAt.isAfter(inAt)) continue;
      total += outAt.difference(inAt);
      if (start != null && end != null) {
        regular += ShiftSchedule.regularTime(
          punchedIn: inAt,
          punchedOut: outAt,
          shiftStart: start,
          shiftEnd: end,
          timezone: shift.day?['timezone'] as String? ?? 'Asia/Kolkata',
        );
      }
    }
    final timeline = shift.day == null ? null : AttendanceTimeline(shift.day!);
    final samples = <AttendanceFix>[
      for (final sample in shift.samples)
        if (DateTime.tryParse(sample.event['capturedAt']?.toString() ?? '')
            case final at?)
          _savedFix(sample, at),
    ];
    final intervals =
        timeline?.intervals(samples, widget.now) ?? <AttendanceInterval>[];
    final verified = intervals.fold(
      0,
      (total, slot) => total + slot.creditedMinutes,
    );
    final overtime =
        timeline?.overtimeIntervals(
          samples,
          shift.punches,
          widget.now,
          radius: widget.radius,
        ) ??
        <AttendanceInterval>[];
    final overtimeMinutes = overtime.fold(
      0,
      (total, slot) => total + slot.creditedMinutes + slot.unverifiedMinutes,
    );
    final unverifiedOvertime = overtime.fold(
      0,
      (total, slot) => total + slot.unverifiedMinutes,
    );
    final displayed =
        [
          for (final slot in overtime) (slot: slot, overtime: true),
          for (final slot in intervals) (slot: slot, overtime: false),
        ].expand((row) {
          final fixes = row.slot.fixes;
          if (fixes.isEmpty) {
            return [
              (
                slot: row.slot,
                overtime: row.overtime,
                fix: null,
                showsCount: true,
              ),
            ];
          }
          return fixes.map(
            (fix) => (
              slot: row.slot,
              overtime: row.overtime,
              fix: fix,
              showsCount: fix.id == fixes.last.id,
            ),
          );
        }).toList();
    final reported = timeline?.reportedMinutes(shift.punches, widget.now) ?? 0;
    final summary =
        timeline == null
            ? ''
            : AttendanceTimeline.label(
                  timeline.dailyStatus(
                    verified,
                    samples.isNotEmpty,
                    reported,
                    widget.now,
                  ),
                ) +
                ' · ' +
                _duration(Duration(minutes: verified)) +
                ' / ' +
                _duration(Duration(minutes: timeline.target)) +
                ' verified\n';
    final date = DateFormat('dd MMM yyyy').format(DateTime.parse(shift.date));

    return Card(
      child: ExpansionTile(
        title: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(child: Text(date)),
            if (timeline != null)
              Column(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  Text(
                    'OT hours',
                    style: Theme.of(context).textTheme.labelSmall,
                  ),
                  Text(_duration(Duration(minutes: overtimeMinutes))),
                  if (unverifiedOvertime > 0)
                    Text(
                      '${_duration(Duration(minutes: unverifiedOvertime))} unverified',
                      style: Theme.of(context).textTheme.labelSmall,
                    ),
                ],
              ),
          ],
        ),
        subtitle: Text(
          '$summary'
          '${shift.punches.isEmpty ? '' : 'Punched ${_duration(total)} · '}${shift.samples.length} GPS entries'
          '${shift.punches.isNotEmpty && start != null && end != null ? '\nReported regular time ${_duration(regular)}' : ''}',
        ),
        children: [
          if (start != null && end != null)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: Text(
                'Scheduled ${_time(start)} – ${_time(end)} · ${_duration(end.difference(start))}',
              ),
            ),

          if (timeline != null) ...[
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 8),
              child: Text(
                'GPS every ${timeline.minutes} min · ${timeline.timezone}',
              ),
            ),
            SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: DataTable(
                columnSpacing: 12,
                horizontalMargin: 12,
                columns: const [
                  DataColumn(label: Text('Interval')),
                  DataColumn(label: Text('GPS time')),
                  DataColumn(label: Text('Presence')),
                  DataColumn(label: Text('Coordinates')),
                  DataColumn(label: Text('Accuracy')),
                  DataColumn(label: Text('Distance')),
                  DataColumn(label: Text('Counted')),
                  DataColumn(label: Text('Evidence')),
                ],
                rows:
                    displayed.take(_limit).map((row) {
                      final slot = row.slot;
                      final fix = row.fix;
                      final counted =
                          !row.showsCount
                              ? '—'
                              : slot.unverifiedMinutes > 0
                              ? '${slot.unverifiedMinutes} min (unverified)'
                              : '${slot.creditedMinutes} min';
                      return DataRow(
                        cells: [
                          DataCell(
                            Text(
                              '${row.overtime ? 'OT ' : ''}${_time(slot.from)}–${_time(slot.to)}',
                            ),
                          ),
                          DataCell(
                            Text(fix == null ? '—' : _time(fix.capturedAt)),
                          ),
                          DataCell(
                            Text(
                              AttendanceTimeline.label(
                                fix == null
                                    ? slot.status
                                    : AttendanceTimeline.fixStatus(fix),
                              ),
                            ),
                          ),
                          DataCell(Text(_coordinates(fix))),
                          DataCell(Text(_meters(fix?.event['accuracyMeters']))),
                          DataCell(Text(_meters(fix?.event['distanceMeters']))),
                          DataCell(Text(counted)),
                          DataCell(
                            fix == null
                                ? const Text('—')
                                : TextButton(
                                  onPressed: () => _showFixes(context, [fix]),
                                  child: Text(_evidenceLabel(fix)),
                                ),
                          ),
                        ],
                      );
                    }).toList(),
              ),
            ),
            if (_limit < displayed.length)
              TextButton(
                onPressed: () => setState(() => _limit += 30),
                child: const Text('Show more rows'),
              ),
          ],
          if (timeline == null && samples.isNotEmpty)
            TextButton(
              onPressed: () => _showFixes(context, samples),
              child: const Text('View saved GPS fixes'),
            ),
          if (shift.punches.isNotEmpty)
            ExpansionTile(
              title: const Text('Reported punch times'),
              children: [
                for (final punch in shift.punches)
                  ListTile(
                    title: Text(
                      _time(DateTime.parse(punch['checked_in_at']! as String)),
                    ),
                    trailing: Text(
                      punch['checked_out_at'] == null
                          ? 'Not checked out'
                          : _time(
                            DateTime.parse(punch['checked_out_at']! as String),
                          ),
                    ),
                  ),
              ],
            ),
        ],
      ),
    );
  }
}
