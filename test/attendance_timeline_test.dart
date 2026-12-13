import 'package:flutter_test/flutter_test.dart';
import 'package:promoter_kiosk/features/attendance/domain/attendance_timeline.dart';

AttendanceFix _fix(String time, String status, {double distance = 2}) => (
  id: time,
  capturedAt: DateTime.parse('2026-12-11T${time}Z'),
  event: {
    'locationId': 'kiosk',
    'distanceMeters': distance,
    'accuracyMeters': 5,
  },
  serverStatus: status,
);

void main() {
  final timeline = AttendanceTimeline({
    'id': 'promoter/2026-12-11',
    'work_date': '2026-12-11',
    'location_id': 'kiosk',
    'timezone': 'UTC',
    'shift_start': '2026-12-11T09:00:00Z',
    'shift_end': '2026-12-11T17:00:00Z',
    'target_minutes': 480,
    'presence_interval_minutes': 15,
  });

  test(
    'overtime groups GPS samples and respects unverified evidence and checkout',
    () {
      final now = DateTime.utc(2026, 12, 11, 19);
      final fixes = [
        _fix('08:50:00', 'WITHIN_GEOFENCE'),
        _fix('16:55:00', 'WITHIN_GEOFENCE'),
        _fix('17:04:00', 'WITHIN_GEOFENCE'),
        _fix('17:10:00', 'WITHIN_GEOFENCE'),
        _fix('17:32:00', 'DEVICE_KIOSK_REPORTED', distance: 120),
        _fix('18:07:00', 'DEVICE_KIOSK_REPORTED'),
        _fix('18:21:00', 'WITHIN_GEOFENCE'),
      ];
      final punches = [
        {
          'checked_in_at': '2026-12-11T08:45:00Z',
          'checked_out_at': '2026-12-11T18:11:00Z',
        },
      ];
      final overtime = timeline.overtimeIntervals(
        fixes,
        punches,
        now,
        radius: 100,
      );
      expect(overtime.map((slot) => slot.creditedMinutes), [10, 11, 0, 0, 0]);
      expect(overtime.map((slot) => slot.unverifiedMinutes), [0, 0, 0, 4, 0]);
      expect(overtime[1].fixes, hasLength(2));
      expect(overtime[3].to, DateTime.utc(2026, 12, 11, 18, 15));
      expect(
        timeline
            .intervals(fixes, now)
            .fold(0, (sum, slot) => sum + slot.creditedMinutes),
        15,
      );
    },
  );
}
