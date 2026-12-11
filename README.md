# Promoter Kiosk Flutter App

## Connect to the Java backend

Start the service in `../java-backend`, then launch the app. Android emulator builds use `http://10.0.2.2:8080/api/v1` by default. For a physical device, pass your development computer's LAN address:

```sh
flutter run --dart-define=API_BASE_URL=http://192.168.1.10:8080/api/v1
```

Seeded promoter accounts are `EMP001` / `demo1234` and `EMP002` / `demo1234`. The admin account `admin` / `demo1234` is used by the React console.

The app uses the Java service for authentication, products, sales, dashboard totals, profile, attendance, and target data. Sales and 15-minute GPS samples are saved in the local queue while offline and can be exported for administrator import.

## Offline Access with an admin file

The existing employee ID/password login stays available. For file-based login, choose **Offline Access**, select the administrator's `.kiosk` candidate file, and enter its password. The file supplies the candidate profile and assigned products; no name, location, or test account is entered manually. Files use AES-256-GCM with a PBKDF2-SHA256 password key. Incorrect passwords or modified files leave local data unchanged.

Only administrators create products. Mobile Products is read-only. Importing an updated file preserves pending sales and accounts for their reserved stock. New files issued after the admin imports sales acknowledge those sales, preventing duplicate local stock deductions.

After the promoter taps **Punch in** during an assigned shift, **Profile & Presence** starts GPS sampling every 15 minutes. Precise background location and an administrator-configured kiosk coordinate/geofence are required. Samples stay on the device while offline and are exported for administrator review; samples imported without an administrator-issued access file are stored as unverified. **Export sales & presence** creates a ZIP containing only `sales.sql` and `presence.sql` (the latter includes GPS sample rows). Products, profiles, passwords, and credentials are not exported. Give this ZIP to the administrator to import under Sales or Promoter Presence.

Flutter bindings initialize before SQLite opens. The database stays open across navigation and sign-out; only application disposal closes it. Version 10 preserves existing records and adds access-file linkage, manual presence, and durable GPS sample storage. Earlier testing sessions must sign in again with an admin file. Restart the app after updating; do not clear app data.

# promoter_app
