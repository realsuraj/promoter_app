import 'package:timezone/data/latest_all.dart' as data;
import 'package:timezone/timezone.dart' as tz;
import '../../sales/domain/promoter_models.dart';

class ShiftWindow {
  const ShiftWindow(this.start, this.end);
  final tz.TZDateTime start;
  final tz.TZDateTime end;
}

class ShiftSchedule {
  static bool _initialized = false;
  static DateTime inZone(DateTime instant, String timezone) =>
      tz.TZDateTime.from(instant, _zone(timezone));
  static tz.Location _zone(String name) {
    if (!_initialized) {
      data.initializeTimeZones();
      _initialized = true;
    }
    return tz.getLocation(name);
  }

  static ShiftWindow _window(PromoterProfile profile, tz.TZDateTime day) {
    final start = (profile.shiftStartsAt ?? '09:00').split(':');
    final end = (profile.shiftEndsAt ?? '17:00').split(':');
    final startMinutes = int.parse(start[0]) * 60 + int.parse(start[1]);
    final endMinutes = int.parse(end[0]) * 60 + int.parse(end[1]);
    return ShiftWindow(
      tz.TZDateTime(
        day.location,
        day.year,
        day.month,
        day.day,
        int.parse(start[0]),
        int.parse(start[1]),
      ),
      tz.TZDateTime(
        day.location,
        day.year,
        day.month,
        day.day + (endMinutes <= startMinutes ? 1 : 0),
        int.parse(end[0]),
        int.parse(end[1]),
      ),
    );
  }

  static ShiftWindow? current(PromoterProfile profile, DateTime instant) {
    final local = tz.TZDateTime.from(instant, _zone(profile.shiftTimezone));
    for (final offset in [0, -1]) {
      final day = tz.TZDateTime(
        local.location,
        local.year,
        local.month,
        local.day + offset,
      );
      final window = _window(profile, day);
      if (!instant.isBefore(window.start) && instant.isBefore(window.end))
        return window;
    }
    return null;
  }

  static ShiftWindow next(PromoterProfile profile, DateTime instant) {
    final active = current(profile, instant);
    if (active != null) return active;
    final local = tz.TZDateTime.from(instant, _zone(profile.shiftTimezone));
    final today = _window(profile, local);
    if (instant.isBefore(today.start)) return today;
    return _window(
      profile,
      tz.TZDateTime(local.location, local.year, local.month, local.day + 1),
    );
  }

  static ShiftWindow forWorkDate(PromoterProfile profile, DateTime instant) {
    final active = current(profile, instant);
    if (active != null) return active;
    return _window(
      profile,
      tz.TZDateTime.from(instant, _zone(profile.shiftTimezone)),
    );
  }

  static Duration regularTime({
    required DateTime punchedIn,
    required DateTime punchedOut,
    required DateTime shiftStart,
    required DateTime shiftEnd,
    required String timezone,
  }) {
    final zone = _zone(timezone);
    final start = tz.TZDateTime.from(shiftStart, zone);
    final end = tz.TZDateTime.from(shiftEnd, zone);
    final overnight = start.day != end.day;
    var regular = Duration.zero;
    for (var offset = 0; ; offset++) {
      final from = tz.TZDateTime(
        zone,
        start.year,
        start.month,
        start.day + offset,
        start.hour,
        start.minute,
      );
      if (!from.isBefore(punchedOut)) break;
      final to = tz.TZDateTime(
        zone,
        start.year,
        start.month,
        start.day + offset + (overnight ? 1 : 0),
        end.hour,
        end.minute,
      );
      final overlapStart = punchedIn.isAfter(from) ? punchedIn : from;
      final overlapEnd = punchedOut.isBefore(to) ? punchedOut : to;
      if (overlapEnd.isAfter(overlapStart))
        regular += overlapEnd.difference(overlapStart);
    }
    return regular;
  }
}
