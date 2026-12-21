import 'package:flutter_test/flutter_test.dart';
import 'package:promoter_kiosk/features/attendance/domain/kiosk_presence_time.dart';

void main() {
  final punch = DateTime.utc(2026, 12, 21, 8);
  DateTime at(int minutes) => punch.add(Duration(minutes: minutes));
  KioskPresenceSample sample(int minutes, KioskPresence presence) =>
      KioskPresenceSample(at(minutes), const Duration(minutes: 5), presence);

  test('switches timers at GPS fixes and leaves gaps uncounted', () {
    final fixes = [
      sample(0, KioskPresence.inside),
      sample(3, KioskPresence.outside),
      sample(6, KioskPresence.outside),
      sample(14, KioskPresence.inside),
    ];

    final stale = KioskPresenceTime.at(fixes, now: at(13), punchEnd: at(20));
    expect(stale.inside.inMinutes, 3);
    expect(stale.outside.inMinutes, 8);
    expect(stale.current, KioskPresence.unknown);

    final returned = KioskPresenceTime.at(fixes, now: at(15), punchEnd: at(20));
    expect(returned.inside.inMinutes, 4);
    expect(returned.outside.inMinutes, 8);
    expect(returned.current, KioskPresence.inside);
  });

  test('pauses on an unusable fix and caps time at punch end', () {
    final fixes = [
      sample(0, KioskPresence.inside),
      sample(2, KioskPresence.unknown),
      sample(3, KioskPresence.outside),
      sample(5, KioskPresence.inside),
    ];
    final paused = KioskPresenceTime.at(fixes, now: at(2), punchEnd: at(4));
    expect(paused.inside.inMinutes, 2);
    expect(paused.current, KioskPresence.unknown);
    final ended = KioskPresenceTime.at(fixes, now: at(6), punchEnd: at(4));
    expect(ended.inside.inMinutes, 2);
    expect(ended.outside.inMinutes, 1);
    expect(ended.current, KioskPresence.unknown);
  });

  test('scopes fixes to the punch and prefers processed geofence status', () {
    final event = {
      'presenceId': 'current',
      'punchedAt': punch.toIso8601String(),
      'capturedAt': at(1).toIso8601String(),
      'presenceStatus': 'IN',
      'accuracyMeters': 5,
      'attendanceDay': {'presence_interval_minutes': 1},
    };
    KioskPresenceSample? read(Map<String, Object?> event, [String? status]) =>
        KioskPresenceSample.forPunch(
          event,
          status,
          presenceId: 'current',
          punchedAt: punch,
        );

    expect(read(event)?.presence, KioskPresence.inside);
    expect(read(event)?.interval, const Duration(minutes: 1));
    expect(read(event, 'OUTSIDE_GEOFENCE')?.presence, KioskPresence.outside);
    expect(
      read(event, 'LOCATION_ASSIGNMENT_CHANGED')?.presence,
      KioskPresence.unknown,
    );
    expect(
      read({...event, 'mockLocation': true})?.presence,
      KioskPresence.unknown,
    );
    expect(read({...event, 'presenceId': 'previous'}), isNull);
    expect(
      read({...event, 'presenceId': null})?.presence,
      KioskPresence.inside,
    );
    expect(
      read({
        ...event,
        'presenceId': null,
        'punchedAt': at(-1).toIso8601String(),
      }),
      isNull,
    );
  });
}
