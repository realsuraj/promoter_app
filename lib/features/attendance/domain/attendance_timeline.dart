typedef AttendanceInterval =
    ({
      DateTime from,
      DateTime to,
      String status,
      int creditedMinutes,
      int unverifiedMinutes,
      List<AttendanceFix> fixes,
    });

typedef AttendanceFix =
    ({
      String id,
      DateTime capturedAt,
      Map<String, Object?> event,
      String? serverStatus,
    });

enum _OvertimeCredit { none, verified, unverified }

class AttendanceTimeline {
  AttendanceTimeline(Map<String, Object?> day)
    : id = day['id']! as String,
      date = day['work_date']! as String,
      locationId = day['location_id'] as String?,
      locationName = day['location_name'] as String?,
      timezone = day['timezone']! as String,
      start = DateTime.parse(day['shift_start']! as String).toUtc(),
      end = DateTime.parse(day['shift_end']! as String).toUtc(),
      target = day['target_minutes']! as int,
      minutes = day['presence_interval_minutes'] as int? ?? 15;

  final String id, date, timezone;
  final String? locationId, locationName;
  final DateTime start, end;
  final int target, minutes;

  int? slotIndex(DateTime at) =>
      at.isBefore(start) || !at.isBefore(end)
          ? null
          : at.difference(start).inMinutes ~/ minutes;

  static Map? matchingDeviceTarget(
    Object? raw,
    Object? location,
    DateTime? time,
  ) {
    if (raw is! Map ||
        location == null ||
        raw['locationId'] != location ||
        time == null) {
      return null;
    }
    final registered = DateTime.tryParse(
      raw['capturedAtUtc']?.toString() ?? '',
    );
    return registered != null && !registered.isAfter(time) ? raw : null;
  }

  List<AttendanceInterval> intervals(List<AttendanceFix> fixes, DateTime now) {
    final bySlot = <int, List<AttendanceFix>>{};
    for (final fix in fixes) {
      final index = slotIndex(fix.capturedAt);
      if (index != null &&
          !fix.capturedAt.isAfter(now) &&
          fix.serverStatus != 'DUPLICATE_SEQUENCE') {
        bySlot.putIfAbsent(index, () => []).add(fix);
      }
    }
    final step = Duration(minutes: minutes);
    final rows = <AttendanceInterval>[];
    for (var from = start; from.isBefore(end); from = from.add(step)) {
      final to = _earlier(from.add(step), end);
      final samples = bySlot[rows.length] ?? <AttendanceFix>[];
      samples.sort(_compareFixes);
      final status =
          samples.isEmpty
              ? now.isBefore(from)
                  ? 'PENDING'
                  : now.isBefore(to)
                  ? 'AWAITING_SAMPLE'
                  : 'MISSING'
              : fixStatus(samples.last);
      rows.add((
        from: from,
        to: to,
        status: status,
        creditedMinutes:
            status == 'WITHIN_GEOFENCE'
                ? _earlier(now, to).difference(from).inMinutes
                : 0,
        unverifiedMinutes: 0,
        fixes: samples,
      ));
    }
    return rows;
  }

  List<AttendanceInterval> overtimeIntervals(
    List<AttendanceFix> fixes,
    List<Map<String, Object?>> punches,
    DateTime now, {
    required double radius,
  }) {
    final step = Duration(minutes: minutes);
    final bySlot = <DateTime, List<AttendanceFix>>{};
    for (final fix in fixes) {
      final at = fix.capturedAt;
      if (slotIndex(at) != null ||
          at.isAfter(now) ||
          fix.serverStatus == 'DUPLICATE_SEQUENCE') {
        continue;
      }
      final anchor = at.isBefore(start) ? start : end;
      final offset = at.difference(anchor).inMicroseconds;
      final size = step.inMicroseconds;
      final index =
          offset >= 0 ? offset ~/ size : -((-offset + size - 1) ~/ size);
      final from = anchor.add(step * index);
      bySlot.putIfAbsent(from, () => []).add(fix);
    }
    final punchRanges = [
      for (final punch in punches)
        (
          DateTime.parse(punch['checked_in_at']! as String),
          DateTime.tryParse(punch['checked_out_at']?.toString() ?? ''),
        ),
    ];
    final rows = <AttendanceInterval>[];
    for (final from in bySlot.keys.toList()..sort()) {
      final to = from.add(step);
      final samples = bySlot[from]!..sort(_compareFixes);
      final latest = samples.last;
      final type = _overtimeCredit(latest, radius);
      var credit = 0;
      if (type != _OvertimeCredit.none) {
        var first = samples.length - 1;
        while (first > 0 &&
            _overtimeCredit(samples[first - 1], radius) == type) {
          first--;
        }
        final firstFix = samples[first].capturedAt;
        final creditEnd = _earlier(now, to);
        if (punchRanges.isEmpty) {
          credit = creditEnd.difference(firstFix).inMinutes;
        }
        for (final (checkedIn, checkedOut) in punchRanges) {
          final limit = checkedIn.add(const Duration(hours: 24));
          final out = _earlier(checkedOut ?? limit, limit);
          if (latest.capturedAt.isBefore(checkedIn) ||
              !latest.capturedAt.isBefore(out)) {
            continue;
          }
          final overlapStart =
              firstFix.isBefore(checkedIn) ? checkedIn : firstFix;
          final elapsed =
              _earlier(creditEnd, out).difference(overlapStart).inMinutes;
          if (elapsed > credit) credit = elapsed;
        }
      }
      rows.add((
        from: from,
        to: to,
        status: fixStatus(latest),
        creditedMinutes: type == _OvertimeCredit.verified ? credit : 0,
        unverifiedMinutes: type == _OvertimeCredit.unverified ? credit : 0,
        fixes: samples,
      ));
    }
    return rows;
  }

  _OvertimeCredit _overtimeCredit(AttendanceFix fix, double radius) {
    if (fix.event['locationId'] != locationId ||
        fix.event['mockLocation'] == true) {
      return _OvertimeCredit.none;
    }
    final status = fixStatus(fix);
    if (status == 'WITHIN_GEOFENCE') return _OvertimeCredit.verified;
    if (status == 'IMPORTED_UNVERIFIED') return _OvertimeCredit.unverified;
    final distance = fix.event['distanceMeters'];
    final accuracy = fix.event['accuracyMeters'];
    if ((status == 'DEVICE_KIOSK_REPORTED' ||
            status == 'OUTSIDE_SHIFT' ||
            status == 'AWAITING_VERIFICATION') &&
        distance is num &&
        distance <= radius &&
        accuracy is num &&
        accuracy <= radius) {
      return _OvertimeCredit.unverified;
    }
    return _OvertimeCredit.none;
  }

  static int _compareFixes(AttendanceFix a, AttendanceFix b) {
    final time = a.capturedAt.compareTo(b.capturedAt);
    return time == 0 ? a.id.compareTo(b.id) : time;
  }

  static String fixStatus(AttendanceFix fix) {
    if (fix.event['mockLocation'] == true) return 'MOCK_LOCATION';
    if (fix.event['targetLocation'] is Map &&
        (fix.serverStatus == null ||
            fix.serverStatus == 'LOCATION_UNCONFIGURED')) {
      return 'DEVICE_KIOSK_REPORTED';
    }
    if (fix.serverStatus case final status?) return status;
    return switch (fix.event['presenceStatus']) {
      'IN' => 'AWAITING_VERIFICATION',
      'OUT' => 'OUTSIDE_GEOFENCE',
      _ => 'LOCATION_UNCONFIGURED',
    };
  }

  String dailyStatus(
    int verified,
    bool hasFixes,
    int reportedMinutes,
    DateTime now,
  ) {
    if (verified >= target) return 'FULL_DAY';
    if (verified * 2 >= target) return 'HALF_DAY';
    if (verified > 0) return 'PARTIAL';
    if (reportedMinutes > 0) return 'REPORTED_UNVERIFIED';
    if (hasFixes) return 'UNVERIFIED';
    return now.isBefore(end) ? 'NOT_STARTED' : 'NO_VERIFIED_PRESENCE';
  }

  int reportedMinutes(List<Map<String, Object?>> punches, DateTime now) {
    final ranges = <(DateTime, DateTime)>[];
    for (final punch in punches) {
      final checkedIn = DateTime.parse(punch['checked_in_at']! as String);
      final checkedOut =
          DateTime.tryParse(punch['checked_out_at']?.toString() ?? '') ?? now;
      final from = checkedIn.isAfter(start) ? checkedIn : start;
      final to = _earlier(_earlier(checkedOut, now), end);
      if (from.isBefore(to)) ranges.add((from, to));
    }
    ranges.sort((a, b) => a.$1.compareTo(b.$1));
    var total = Duration.zero;
    var coveredUntil = start;
    for (final (from, to) in ranges) {
      if (!to.isAfter(coveredUntil)) continue;
      total += to.difference(from.isAfter(coveredUntil) ? from : coveredUntil);
      coveredUntil = to;
    }
    return total.inMinutes;
  }

  static DateTime _earlier(DateTime a, DateTime b) => a.isBefore(b) ? a : b;

  static String label(String status) => switch (status) {
    'FULL_DAY' => 'Full day',
    'HALF_DAY' => 'Half day',
    'PARTIAL' => 'Partial',
    'REPORTED_UNVERIFIED' => 'Reported, awaiting GPS',
    'UNVERIFIED' => 'Unverified',
    'NOT_STARTED' => 'Not started',
    'NO_VERIFIED_PRESENCE' => 'No verified presence',
    'WITHIN_GEOFENCE' => 'Present at kiosk',
    'OUTSIDE_GEOFENCE' => 'Outside kiosk',
    'LOW_ACCURACY' => 'Low GPS accuracy',
    'MOCK_LOCATION' => 'Mock location',
    'LOCATION_UNCONFIGURED' => 'Kiosk coordinates missing',
    'OUTSIDE_SHIFT' => 'Outside shift',
    'IMPORTED_UNVERIFIED' => 'Unverified import',
    'DEVICE_KIOSK_REPORTED' => 'Device kiosk coordinates · unverified',
    'MISSING' => 'No sample received',
    'PENDING' => 'Upcoming',
    'AWAITING_SAMPLE' => 'Awaiting sample',
    'AWAITING_VERIFICATION' => 'Awaiting verification',
    _ => status.replaceAll('_', ' '),
  };
}
