import 'package:flutter_test/flutter_test.dart';
import 'package:promoter_kiosk/features/sales/domain/promoter_models.dart';

void main() {
  group('PromoterProfile', () {
    test('preserves the saved profile photo URL when caching a profile', () {
      const url = '/api/v1/photos/d260b942-b823-4b0d-ae99-481240daa25a';
      final profile = PromoterProfile.fromJson({
        'id': 'promoter-1',
        'profilePhotoUrl': url,
      });
      expect(PromoterProfile.fromJson(profile.toJson()).profilePhotoUrl, url);
      expect(
        PromoterProfile.fromJson({'id': 'older-record'}).profilePhotoUrl,
        isNull,
      );
    });

    test('parses assignments and server-controlled tracking authorization', () {
      final profile = PromoterProfile.fromJson({
        'id': 'promoter-1',
        'employeeCode': 'EMP-01',
        'fullName': 'Asha Rao',
        'locationId': 'location-1',
        'locationName': 'Central kiosk',
        'shiftId': 'shift-1',
        'shiftName': 'Morning',
        'shiftStartsAt': '09:00:00',
        'shiftEndsAt': '17:00:00',
        'expectedMinutes': 450,
        'graceMinutes': 10,
        'trackingAuthorized': true,
        'serverTime': '2026-12-10T09:05:00Z',
        'trackingAuthorizedUntil': '2026-12-10T11:30:00Z',
      });

      expect(profile.hasLocationAndShift, isTrue);
      expect(profile.trackingAuthorized, isTrue);
      expect(profile.expectedMinutes, 450);
      expect(profile.serverTime.isUtc, isTrue);
      expect(
        profile.trackingAuthorizedUntil,
        DateTime.utc(2026, 12, 10, 11, 30),
      );
    });
  });

  test('parses attendance duration and daily presence separately', () {
    final attendance = AttendanceSnapshot.fromJson({
      'dailyStatus': 'PARTIAL_ATTENDANCE',
      'presenceStatus': 'LOCATION_UNAVAILABLE',
      'verifiedSeconds': 5400,
      'achievementPercent': 20,
      'expectedMinutes': 450,
      'locationId': 'location-1',
    });

    expect(attendance.dailyStatus, 'PARTIAL_ATTENDANCE');
    expect(attendance.presenceStatus, 'LOCATION_UNAVAILABLE');
    expect(attendance.verifiedSeconds, 5400);
    expect(attendance.achievementPercent, 20);
  });
}
