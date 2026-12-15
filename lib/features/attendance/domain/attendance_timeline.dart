typedef AttendanceInterval =
    ({
      DateTime from,
      DateTime to,
      String status,
      int creditedMinutes,
      List<AttendanceFix> fixes,
    });

typedef AttendanceFix =
    ({
      String id,
      DateTime capturedAt,
      Map<String, Object?> event,
      String? serverStatus,
    });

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

  List<AttendanceInterval> intervals(
    List<AttendanceFix> fixes,
    DateTime now, {
    double? radius,
  }) {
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
    for (final index in bySlot.keys.toList()..sort()) {
      final from = start.add(step * index);
      final to = _earlier(from.add(step), end);
      final samples = bySlot[index]!..sort(_compareFixes);
      final status = _slotStatus(samples.last, radius);
      rows.add((
        from: from,
        to: to,
        status: status,
        creditedMinutes:
            status == 'WITHIN_GEOFENCE' ? to.difference(from).inMinutes : 0,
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
      final status = _slotStatus(latest, radius);
      var credit = 0;
      if (status == 'WITHIN_GEOFENCE') {
        var first = samples.length - 1;
        while (first > 0 &&
            _slotStatus(samples[first - 1], radius) == 'WITHIN_GEOFENCE') {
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
        status: status,
        creditedMinutes: credit,
        fixes: samples,
      ));
    }
    return rows;
  }

  String _slotStatus(AttendanceFix fix, double? radius) =>
      fix.event['locationId'] != null && fix.event['locationId'] != locationId
          ? 'LOCATION_ASSIGNMENT_CHANGED'
          : fixStatus(fix, radius: radius);

  static int _compareFixes(AttendanceFix a, AttendanceFix b) {
    final time = a.capturedAt.compareTo(b.capturedAt);
    return time == 0 ? a.id.compareTo(b.id) : time;
  }

  static String fixStatus(AttendanceFix fix, {double? radius}) {
    if (fix.event['mockLocation'] == true) return 'MOCK_LOCATION';
    if (fix.event['targetLocation'] is Map &&
        (fix.serverStatus == null ||
            fix.serverStatus == 'LOCATION_UNCONFIGURED')) {
      return 'DEVICE_KIOSK_REPORTED';
    }
    final status = fix.serverStatus;
    if (status == 'IMPORTED_UNVERIFIED') return 'WITHIN_GEOFENCE';
    if (status == 'LOW_ACCURACY' || status == 'OUTSIDE_SHIFT') {
      final distance = fix.event['distanceMeters'];
      if (distance is num && radius != null) {
        return distance <= radius ? 'WITHIN_GEOFENCE' : 'OUTSIDE_GEOFENCE';
      }
    } else if (status != null) {
      return status;
    }
    return switch (fix.event['presenceStatus']) {
      'IN' => 'WITHIN_GEOFENCE',
      'OUT' => 'OUTSIDE_GEOFENCE',
      _ => status == null ? 'LOCATION_UNCONFIGURED' : 'GPS_RECORDED',
    };
  }

  String dailyStatus(
    int recorded,
    bool hasFixes,
    bool hasPunches,
    DateTime now,
  ) {
    if (target > 0 && recorded >= target) return 'FULL_DAY';
    if (target > 0 && recorded * 2 >= target) return 'HALF_DAY';
    if (recorded > 0) return 'PARTIAL';
    if (hasPunches) return 'PUNCH_RECORDED';
    if (hasFixes) return 'GPS_RECORDED';
    return now.isBefore(end) ? 'NOT_STARTED' : 'NO_RECORDED_PRESENCE';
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
    'PUNCH_RECORDED' || 'REPORTED_UNVERIFIED' => 'Punch recorded',
    'GPS_RECORDED' || 'UNVERIFIED' || 'LOW_ACCURACY' => 'GPS recorded',
    'NOT_STARTED' => 'Not started',
    'NO_RECORDED_PRESENCE' || 'NO_VERIFIED_PRESENCE' => 'No recorded presence',
    'WITHIN_GEOFENCE' => 'Present at kiosk',
    'OUTSIDE_GEOFENCE' => 'Outside kiosk',
    'MOCK_LOCATION' => 'Mock location',
    'LOCATION_UNCONFIGURED' => 'Kiosk coordinates missing',
    'OUTSIDE_SHIFT' => 'Outside shift',
    'IMPORTED_UNVERIFIED' => 'Present at kiosk',
    'DEVICE_KIOSK_REPORTED' => 'Kiosk coordinates reported',
    'LOCATION_ASSIGNMENT_CHANGED' => 'Kiosk assignment changed',
    _ => status.replaceAll('_', ' '),
  };
}
