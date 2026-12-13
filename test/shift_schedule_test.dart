import 'package:flutter_test/flutter_test.dart';
import 'package:promoter_kiosk/features/attendance/domain/shift_schedule.dart';
import 'package:promoter_kiosk/features/sales/domain/promoter_models.dart';

PromoterProfile profile({
  String start = '09:00',
  String end = '17:00',
  String zone = 'Asia/Kolkata',
}) => PromoterProfile.fromJson({
  'id': 'p',
  'locationId': 'kiosk',
  'shiftId': 'day',
  'shiftStartsAt': start,
  'shiftEndsAt': end,
  'shiftTimezone': zone,
});

void main() {
  test(
    'assigned timezone controls the shift independently of phone timezone',
    () {
      final p = profile();
      final window =
          ShiftSchedule.current(p, DateTime.parse('2026-12-11T04:00:00Z'))!;
      expect(window.start.toUtc(), DateTime.parse('2026-12-11T03:30:00Z'));
      expect(window.end.toUtc(), DateTime.parse('2026-12-11T11:30:00Z'));
      expect(
        ShiftSchedule.current(p, DateTime.parse('2026-12-11T11:30:00Z')),
        isNull,
      );
    },
  );
  test('overnight shift stays on its starting work date', () {
    final p = profile(start: '22:00', end: '06:00');
    final window =
        ShiftSchedule.current(p, DateTime.parse('2026-12-12T00:00:00Z'))!;
    expect(window.start.day, 11);
    expect(window.end.day, 12);
    expect(window.start.toUtc(), DateTime.parse('2026-12-11T16:30:00Z'));
  });
  test(
    'next shift and historical current work date are different after shift end',
    () {
      final p = profile();
      final now = DateTime.parse('2026-12-11T12:00:00Z');
      expect(ShiftSchedule.next(p, now).start.day, 12);
      expect(ShiftSchedule.forWorkDate(p, now).start.day, 11);
    },
  );
  test('daylight saving transitions use calendar boundaries', () {
    final p = profile(start: '00:00', end: '08:00', zone: 'America/New_York');
    final window =
        ShiftSchedule.current(p, DateTime.parse('2026-11-01T06:30:00Z'))!;
    expect(window.end.difference(window.start).inHours, 9);
  });
}
