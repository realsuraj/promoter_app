# Promoter Kiosk Flutter App

## Connect to the Java backend

Start the service in `../java-backend`, then launch the app. Android emulator builds use `http://10.0.2.2:8080/api/v1` by default. For a physical device, pass your development computer's LAN address:

```sh
flutter run --dart-define=API_BASE_URL=http://192.168.1.10:8080/api/v1
```

Use an administrator-created promoter account or an administrator-issued offline access file. The backend does not seed sample accounts.

The app uses the Java service for authentication, products, sales, dashboard totals, profile, attendance, and target data. Sales and 15-minute GPS samples are saved in the local queue while offline and can be exported for administrator import.

## Offline Access with an admin file

The existing employee ID/password login stays available. For file-based login, choose **Offline Access**, select the administrator's candidate `.csv`, and enter its password. The file supplies the candidate profile and assigned products; no name, location, or test account is entered manually. Files use AES-256-GCM with a PBKDF2-SHA256 password key. Incorrect passwords or modified files leave local data unchanged.

Only administrators create products. Mobile Products is read-only. Importing an updated file preserves pending sales and accounts for their reserved stock. New files issued after the admin imports sales acknowledge those sales, preventing duplicate local stock deductions.

After the promoter taps **Punch in** during an assigned shift, **Profile & Presence** starts GPS sampling every 15 minutes. Precise background location and an administrator-configured kiosk coordinate/geofence are required. Samples stay on the device while offline and are exported for administrator review; samples imported without an administrator-issued access file are stored as unverified. **Export sales & presence** creates one CSV containing sales, manual presence, and GPS sample rows. Products, profiles, passwords, and credentials are not exported. Give this CSV to the administrator to import under Sales or Promoter Presence.

Flutter bindings initialize before SQLite opens. The database stays open across navigation and sign-out; only application disposal closes it. Version 10 preserves existing records and adds access-file linkage, manual presence, and durable GPS sample storage. Earlier testing sessions must sign in again with an administrator CSV. Restart the app after updating; do not clear app data.

# promoter_app

## Android background attendance

Android attendance uses a native location foreground service, independent of the Flutter screen. Punch in starts an ongoing **App is running in background** notification. The service requests a fresh fix immediately during the assigned shift, then at 15-minute boundaries of the assigned shift. Missed intervals are never filled with invented fixes. GPS/network acquisition retries after a timeout; stale fixes are ignored. Each sample is committed directly to the existing SQLite `queued_location_events` table, including `presenceStatus` (`IN` or `OUT` based on the kiosk radius), distance, accuracy, device sequence, and access-file linkage. IN/OUT is a local distance calculation; administrator verification still considers GPS accuracy and mock-location flags.

Precise **Allow all the time** location and notifications must be enabled. Minimize the app or swipe it out of recents and collection continues. Punch out, sign out, or shift end stops the service and removes its notification. A system service restart reloads the bounded shift configuration and last saved sample, preserving the interval. Android Force stop, the system's Stop action, a reboot, or some manufacturer battery restrictions can stop tracking; open the app again to resume a still-active punch-in. Fresh fixes depend on GPS availability, so the actual saved times can be later than the 15-minute target. The foreground wake lock is released at shift end or when tracking stops.

Profile refreshes saved samples on resume and while visible. Presence CSV exports include `presence_status` and `distance_meters`; pending samples use the existing online sync/export path.

Regression checks: `flutter test test/offline_storage_test.dart test/access_file_test.dart test/promoter_models_test.dart`; Android service tests: `cd android` then `./gradlew :app:testDebugUnitTest`.

## Attendance updates

Shift calculations use the assigned IANA time zone, including overnight shifts and daylight saving changes. Online Android sessions receive a scoped credential for location upload only. The native foreground service uploads saved fixes independently of the Flutter screen and retries pending records every minute while the shift is active. Only acknowledged events are marked synced. Ordinary login and refresh credentials are not copied into the native service configuration.

Offline access-file sessions save fixes locally and require administrator CSV import. Live admin updates require online sign-in, a reachable API, configured kiosk coordinates, location consent, precise background permission and notifications. Force-stop and manufacturer battery restrictions can interrupt collection, and missing intervals remain visible.

The debug APK uses the emulator API address `http://10.0.2.2:8080/api/v1`. Physical devices need a reachable API_BASE_URL at build time.

Attendance checks passed with `flutter test test/attendance_permission_test.dart test/shift_schedule_test.dart test/promoter_models_test.dart test/offline_storage_test.dart` and Android service/uploader tests. The broader pre-existing layout and access-file tests still contain outdated branding and fixture assumptions.

Mobile database version 13 links saved GPS fixes and punches to attendance days. Presence CSV exports group linked evidence under its assigned work date and include raw fixes for administrator verification. Existing offline records remain available across upgrades.
