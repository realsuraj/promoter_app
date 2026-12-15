# Promoter Kiosk Flutter App

## Connect to the Java backend

Online sign-in is the default. Start the service in `../java-backend`. IDE launches and the workspace's `Promoter-Presence.apk` use the Java server's local network address, `http://192.168.1.144:8080/api/v1`, when `API_BASE_URL` is omitted.

```sh
flutter build apk --debug
```

If the server address changes, pass its reachable API URL with `--dart-define=API_BASE_URL=...`. For an Android Studio emulator using the host alias, pass `--dart-define=API_BASE_URL=http://10.0.2.2:8080/api/v1`. For devices outside the local network, use the deployed Java service's HTTPS URL. Sign in with the employee ID and account password issued by the administrator.

The app uses the Java service for authentication, products, sales, profiles, and attendance. For accounts signed in online, it uses saved data during an outage and retries eligible sales and attendance when the connection returns. Sales created from an administrator's access-file catalog keep their CSV import workflow.

## Offline Access with an admin file

The existing employee ID/password login stays available. For file-based login, choose **Offline Access**, select the administrator's candidate `.csv`, and enter its password. The file supplies the candidate profile and assigned products; no name, location, or test account is entered manually. Files use AES-256-GCM with a PBKDF2-SHA256 password key. Incorrect passwords or modified files leave local data unchanged.

Only administrators create products. Mobile Products is read-only. Importing an updated file preserves pending sales and accounts for their reserved stock. New files issued after the admin imports sales acknowledge those sales, preventing duplicate local stock deductions.

After the promoter taps **Punch in** during an assigned shift, **Profile & Presence** starts GPS sampling every 15 minutes. Precise background location and an administrator-configured kiosk coordinate/geofence are required. Samples stay on the device while offline and are exported for administrator review; samples imported without an administrator-issued access file are stored as unverified. **Export sales & presence** creates one CSV containing sales, manual presence, and GPS sample rows. Products, profiles, passwords, and credentials are not exported. Give this CSV to the administrator to import under Sales or Promoter Presence.

Flutter bindings initialize before SQLite opens. The database stays open across navigation and sign-out; only application disposal closes it. Version 10 preserves existing records and adds access-file linkage, manual presence, and durable GPS sample storage. Earlier testing sessions must sign in again with an administrator CSV. Restart the app after updating; do not clear app data.

# promoter_app

## Android background attendance

Android attendance uses a native location foreground service, independent of the Flutter screen. Punch in starts an ongoing **App is running in background** notification. The service requests a fresh fix immediately during the assigned shift, then at 15-minute boundaries of the assigned shift. Missed intervals are never filled with invented fixes. GPS/network acquisition retries after a timeout; stale fixes are ignored. Each sample is committed directly to the existing SQLite `queued_location_events` table, including `presenceStatus` (`IN` or `OUT` based on the kiosk radius), distance, accuracy, device sequence, and access-file linkage. IN/OUT is a local distance calculation; administrator verification still considers GPS accuracy and mock-location flags.

Precise **Allow all the time** location and notifications must be enabled. Minimize the app or swipe it out of recents and collection continues. Punch out, sign out, or shift end stops the service and removes its notification. A system service restart reloads the bounded shift configuration and last saved sample, preserving the interval. Android Force stop, the system's Stop action, a reboot, or some manufacturer battery restrictions can stop tracking; open the app again to resume a still-active punch-in. Fresh fixes depend on GPS availability, so the actual saved times can be later than the 15-minute target. The foreground wake lock is released at shift end or when tracking stops.

The phone records GPS at the interval assigned by the administrator. Saved records are viewed in Promoter Presence. The mobile app can still export presence CSV files with `presence_status` and `distance_meters` for offline transfer.

Regression checks: `flutter test test/offline_storage_test.dart test/access_file_test.dart test/promoter_models_test.dart`; Android service tests: `cd android` then `./gradlew :app:testDebugUnitTest`.

## Attendance updates

Shift calculations use the assigned IANA time zone, including overnight shifts and daylight saving changes. Online Android sessions receive a scoped credential for location upload only. The native foreground service uploads saved fixes independently of the Flutter screen and retries pending records every minute while the shift is active. Only acknowledged events are marked synced. Ordinary login and refresh credentials are not copied into the native service configuration.

Offline access-file sessions save fixes locally and require administrator CSV import. Live admin updates require online sign-in, a reachable API, configured kiosk coordinates, location consent, precise background permission and notifications. Force-stop and manufacturer battery restrictions can interrupt collection, and missing intervals remain visible.

Attendance checks passed with `flutter test test/attendance_permission_test.dart test/shift_schedule_test.dart test/promoter_models_test.dart test/offline_storage_test.dart` and Android service/uploader tests. The broader pre-existing layout and access-file tests still contain outdated branding and fixture assumptions.

Mobile database version 13 links saved GPS fixes and punches to attendance days. Presence CSV exports group linked evidence under its assigned work date and include raw fixes for administrator verification. Existing offline records remain available across upgrades.
