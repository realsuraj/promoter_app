# Promoter Kiosk Flutter App

## Install or update on Android

The `dev` branch is for testing. It defaults to the local API and installs on Android as **Promoter UDI Dev**, separately from the release app. GitHub release checks are off by default in dev builds. The release instructions below apply to `main`. Production APKs use `https://backenduidadmin.udiservice.com/api/v1`.

Download [Promoter-Presence.apk](https://github.com/realsuraj/promoter_app/releases/latest/download/Promoter-Presence.apk) and open it on your Android device. If prompted, allow installation from the browser or file manager that opened the APK. Existing users can install the GitHub APK over the copy distributed from this workstation and keep their app data.

The app checks GitHub on startup and when returning to the foreground, at most once every 30 minutes per session. A newer build opens an **App update required** dialog. You can also open **Profile → Settings → Check for updates**. Starting with 0.1.4, tap **Download update** to fetch only a patch for your installed GitHub APK. The app verifies the installed APK and the patch, then rebuilds and verifies the signed update on your device. Builds without a matching patch offer **Download full APK** as a separate choice.

If Android asks you to allow installation from Promoter UDI, grant it and return to the app to continue. Android's installer opens directly. If you close it, tap **Install update** to reuse the verified APK. After confirming the installation, tap **Open**. The app starts on the installed version, shows an update confirmation, and checks GitHub again.

### Publish an Android update

Increase the build number and set the user-facing version in `pubspec.yaml`. Push the committed changes to `main`, then run the following command on the Windows signing workstation with Flutter, Android Build-Tools, and an authenticated GitHub CLI.

```powershell
.\scripts\publish-android-release.ps1 -Notes 'Describe the changes in this release.'
```

The script verifies the APK certificate and version, then compares it with the signed APKs from earlier GitHub Releases. It uploads a patch for each earlier build when the patch is smaller and reconstructs the new signed APK byte for byte. It also publishes `Promoter-Presence.apk` for first installs and manual recovery. Keep the signing key private and backed up. Future APKs must use the same signing identity for existing installations to accept the update.

## Connect to the Java backend

Start the API using the [shared local setup](https://github.com/realsuraj/promoter_backend/blob/dev/LOCAL-DEVELOPMENT.md). Dev builds use `http://127.0.0.1:8080/api/v1` when `API_BASE_URL` is omitted. The ADB reverse tunnel connects this address on Android to the local Java backend.

```sh
flutter build apk --debug
```

For a connected Android phone or emulator, run `adb reverse tcp:8080 tcp:8080`, then `flutter run`. Repeat the reverse command after reconnecting the device. If the local API port differs, forward that port and pass the matching `--dart-define=API_BASE_URL=http://127.0.0.1:<port>/api/v1`. Sign in with an account from the test database.

The app uses the Java service for authentication, products, sales, profiles, and attendance. For accounts signed in online, it uses saved data during an outage and retries eligible sales and attendance when the connection returns. Sales created from an administrator's access-file catalog keep their CSV import workflow.

## Offline Access with an admin file

The existing employee ID/password login stays available. For file-based login, choose **Offline Access**, select the administrator's candidate `.csv`, and enter its password. The file supplies the candidate profile and assigned products; no name, location, or test account is entered manually. Files use AES-256-GCM with a PBKDF2-SHA256 password key. Incorrect passwords or modified files leave local data unchanged.

Only administrators create products. Mobile Products is read-only. Importing an updated file preserves pending sales and accounts for their reserved stock. New files issued after the admin imports sales acknowledge those sales, preventing duplicate local stock deductions.

After the promoter taps **Punch in** during an assigned shift, **Profile & Presence** starts GPS sampling every 15 minutes. Precise background location and an administrator-configured kiosk coordinate/geofence are required. Samples stay on the device while offline and are exported for administrator review; samples imported without an administrator-issued access file are stored as unverified. **Export sales & presence** creates one CSV containing sales, manual presence, and GPS sample rows. Products, profiles, passwords, and credentials are not exported. Give this CSV to the administrator to import under Sales or Promoter Presence.

Flutter bindings initialize before SQLite opens. The database stays open across navigation and sign-out; only application disposal closes it. Version 10 preserves existing records and adds access-file linkage, manual presence, and durable GPS sample storage. Earlier testing sessions must sign in again with an administrator CSV. Restart the app after updating; do not clear app data.

# promoter_app

## Punch photos and issue reports

Use the updated mobile app with backend migration V40. Older builds cannot submit new punch photos without a punch ID and GPS evidence. Existing photos remain linked to the original punch.

- For online accounts, punching in opens the camera from **Attendance photos**. Take store or kiosk photos and use **Add another photo** for each extra image. **Add store photos to attendance** sits below the punch controls and is available during the active punch. Attendance starts independently so camera or network failure cannot cancel a recorded punch.
- Each image has its own upload ID, capture time, coordinates, GPS time and accuracy. The server requires a GPS fix less than five minutes old and within 90 seconds of the photo. If an upload fails, retry on the same screen. Unsent images are held in memory and must be retaken after leaving the screen or expiry.
- On Home, **Report an issue** requires a camera photo and description. In the operations workspace, open **Promoter Issues**, view the photo, contact the promoter using the registered number or email, and enter a resolution. The app records the resolving account and time. Contact is manual.
- Photo uploads and issue reports require an online account and connection. File-based offline accounts continue to export attendance by CSV.

### Device acceptance check

With a test promoter and a one-minute sampling interval, punch in, take two photos, and check that Promoter Presence shows both against one punch. Lock the phone, disconnect for several intervals, reconnect and confirm the original sample times and IDs reach the server once. Check that punch-out stops capture. Submit a test issue, confirm the manager can view and resolve it, and check the Resolved list after refreshing.

## Android background attendance

Android attendance uses a native location foreground service, independent of the Flutter screen. Punch in starts an ongoing **App is running in background** notification. The service requests a fresh fix immediately during the assigned shift, then at 15-minute boundaries of the assigned shift. Missed intervals are never filled with invented fixes. GPS/network acquisition retries after a timeout; stale fixes are ignored. Each sample is committed directly to the existing SQLite `queued_location_events` table, including `presenceStatus` (`IN` or `OUT` based on the kiosk radius), distance, accuracy, device sequence, and access-file linkage. IN/OUT is a local distance calculation; administrator verification still considers GPS accuracy and mock-location flags.

Precise **Allow all the time** location and notifications must be enabled. Minimize the app or swipe it out of recents and collection continues. Punch out, sign out, or shift end stops the service and removes its notification. A system service restart reloads the bounded shift configuration and last saved sample, preserving the interval. Android Force stop, the system's Stop action, a reboot, or some manufacturer battery restrictions can stop tracking; open the app again to resume a still-active punch-in. Fresh fixes depend on GPS availability, so the actual saved times can be later than the 15-minute target. The foreground wake lock is released at shift end or when tracking stops.

The phone records GPS at the interval assigned by the administrator. Saved records are viewed in Promoter Presence. The mobile app can still export presence CSV files with `presence_status` and `distance_meters` for offline transfer.

Regression checks: `flutter test test/offline_storage_test.dart test/access_file_test.dart test/promoter_models_test.dart`; Android service tests: `cd android` then `./gradlew :app:testDebugUnitTest`.

## Attendance updates

Shift calculations use the assigned IANA time zone, including overnight shifts and daylight saving changes. Online Android sessions receive a scoped credential for location upload only. The native foreground service uploads saved fixes independently of the Flutter screen and retries pending records while the punch is active, including after each fresh fix. Only acknowledged events are marked synced. Ordinary login and refresh credentials are not copied into the native service configuration.

Offline access-file sessions save fixes locally and require administrator CSV import. Live admin updates require online sign-in, a reachable API, configured kiosk coordinates, location consent, precise background permission and notifications. Force-stop and manufacturer battery restrictions can interrupt collection, and missing intervals remain visible.

Attendance checks passed with `flutter test test/attendance_permission_test.dart test/shift_schedule_test.dart test/promoter_models_test.dart test/offline_storage_test.dart` and Android service/uploader tests. The broader pre-existing layout and access-file tests still contain outdated branding and fixture assumptions.

Mobile database version 13 links saved GPS fixes and punches to attendance days. Presence CSV exports group linked evidence under its assigned work date and include raw fixes for administrator verification. Existing offline records remain available across upgrades.
