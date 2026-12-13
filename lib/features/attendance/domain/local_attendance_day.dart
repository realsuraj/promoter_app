import '../../sales/domain/promoter_models.dart';
import 'shift_schedule.dart';

class LocalAttendanceDay {
  static Map<String, Object?> fromProfile(
    PromoterProfile profile,
    DateTime at,
  ) {
    final window = ShiftSchedule.forWorkDate(profile, at);
    final start = window.start;
    final date =
        '${start.year.toString().padLeft(4, '0')}-${start.month.toString().padLeft(2, '0')}-${start.day.toString().padLeft(2, '0')}';
    return {
      'id': '${profile.id}/$date',
      'promoter_id': profile.id,
      'work_date': date,
      'location_id': profile.locationId,
      'location_name': profile.locationName,
      'timezone': profile.shiftTimezone,
      'shift_start': window.start.toUtc().toIso8601String(),
      'shift_end': window.end.toUtc().toIso8601String(),
      'target_minutes': profile.expectedMinutes ?? 480,
      'presence_interval_minutes': profile.presenceIntervalMinutes,
    };
  }
}
