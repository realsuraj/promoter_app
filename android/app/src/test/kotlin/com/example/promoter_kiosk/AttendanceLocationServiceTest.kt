package com.example.promoter_kiosk

import android.app.ActivityManager
import android.app.Notification
import android.app.NotificationManager
import android.content.Context
import android.database.sqlite.SQLiteDatabase
import android.location.Location
import android.location.LocationManager
import android.os.Looper
import android.os.SystemClock
import org.json.JSONObject
import org.junit.After
import org.junit.Assert.*
import org.junit.Before
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.Robolectric
import org.robolectric.RobolectricTestRunner
import org.robolectric.RuntimeEnvironment
import org.robolectric.Shadows.shadowOf
import org.robolectric.android.controller.ServiceController
import org.robolectric.annotation.Config
import org.robolectric.annotation.LooperMode
import java.time.Duration
import java.time.Instant

@RunWith(RobolectricTestRunner::class)
@Config(sdk = [28])
@LooperMode(LooperMode.Mode.PAUSED)
class AttendanceLocationServiceTest {
    private lateinit var controller: ServiceController<AttendanceLocationService>
    private lateinit var service: AttendanceLocationService
    private lateinit var db: SQLiteDatabase
    private lateinit var settings: JSONObject
    private val context get() = RuntimeEnvironment.getApplication()

    @Before fun setUp() {
        val file = context.getDatabasePath("attendance-test.db")
        file.parentFile!!.mkdirs()
        db = SQLiteDatabase.openOrCreateDatabase(file, null)
        db.execSQL("CREATE TABLE attendance_days (owner_id TEXT, id TEXT, promoter_id TEXT, work_date TEXT, location_id TEXT, location_name TEXT, timezone TEXT, shift_start TEXT, shift_end TEXT, target_minutes INTEGER, presence_interval_minutes INTEGER, PRIMARY KEY(owner_id,id))")
        db.execSQL("CREATE TABLE queued_location_events (event_id TEXT PRIMARY KEY, owner_id TEXT, event_json TEXT, captured_at TEXT, status TEXT, created_at TEXT, attendance_day_id TEXT, FOREIGN KEY(owner_id,attendance_day_id) REFERENCES attendance_days(owner_id,id))")
        db.execSQL("CREATE TABLE location_sequence (device_id TEXT PRIMARY KEY, last_sequence INTEGER)")
        val now = System.currentTimeMillis()
        settings = JSONObject().apply {
            put("databasePath", file.path)
            put("ownerId", "promoter")
            put("deviceId", "phone")
            put("accessId", "grant")
            put("presenceId", "punch-1")
            put("punchedAt", Instant.ofEpochMilli(now - 1000).toString())
            put("from", now - 1000)
            put("until", now + 8 * 60 * 60_000L)
            put("latitude", 19.076)
            put("longitude", 72.8777)
            put("radius", 100.0)
            put("locationId", "kiosk")
            put("attendanceDay", JSONObject().apply {
                put("id", "promoter/2026-12-13")
                put("promoter_id", "promoter")
                put("work_date", "2026-12-13")
                put("timezone", "Asia/Kolkata")
                put("shift_start", Instant.ofEpochMilli(now - 1000).toString())
                put("shift_end", Instant.ofEpochMilli(now + 8 * 60 * 60_000L).toString())
                put("target_minutes", 480)
            })
        }
        saveSession()
        val locations = context.getSystemService(Context.LOCATION_SERVICE) as LocationManager
        shadowOf(locations).setLocationEnabled(true)
        shadowOf(locations).setProviderEnabled(LocationManager.GPS_PROVIDER, true)
        createService()
    }

    private fun saveSession() = AttendanceServiceState(context).use { it.save(settings) }

    private fun createService() {
        controller = Robolectric.buildService(AttendanceLocationService::class.java).create()
        service = controller.get()
        service.onStartCommand(null, 0, 1)
        shadowOf(Looper.getMainLooper()).idle()
    }

    private fun fix(latitude: Double = 19.076, accuracy: Float = 5f, stale: Boolean = false) =
        Location(LocationManager.GPS_PROVIDER).apply {
            this.latitude = latitude
            longitude = 72.8777
            this.accuracy = accuracy
            time = System.currentTimeMillis()
            elapsedRealtimeNanos = SystemClock.elapsedRealtimeNanos() - if (stale) 180_000_000_000L else 0
        }

    private fun events(): List<JSONObject> = db.rawQuery("SELECT event_json FROM queued_location_events ORDER BY captured_at", null).use {
        buildList { while (it.moveToNext()) add(JSONObject(it.getString(0))) }
    }

    @After fun tearDown() {
        controller.destroy()
        db.close()
        context.deleteDatabase("attendance-test.db")
    }

    @Test fun savesInAndOutEveryFifteenMinutesWithoutFlutter() {
        service.onLocationChanged(fix())
        assertEquals("IN", events().single().getString("presenceStatus"))
        service.onLocationChanged(fix(20.0))
        assertEquals(1, events().size)
        shadowOf(Looper.getMainLooper()).idleFor(Duration.ofMinutes(14))
        service.onLocationChanged(fix(20.0))
        assertEquals(1, events().size)
        shadowOf(Looper.getMainLooper()).idleFor(Duration.ofMinutes(1))
        service.onLocationChanged(fix(20.0))
        val saved = events()
        assertEquals(2, saved.size)
        assertEquals("OUT", saved.last().getString("presenceStatus"))
        assertEquals(2, saved.last().getInt("sequence"))
        assertEquals("grant", saved.last().getString("accessId"))
        assertTrue(saved.last().getDouble("distanceMeters") > 100)
        val notification = shadowOf(context.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager).getNotification(15015)
        assertTrue(notification.flags and Notification.FLAG_ONGOING_EVENT != 0)
        assertTrue(notification.extras.getCharSequence(Notification.EXTRA_TEXT).toString().contains("OUT"))
    }

    @Test fun restartPreservesCadenceAndSequence() {
        service.onLocationChanged(fix())
        controller.destroy()
        createService()
        service.onLocationChanged(fix())
        assertEquals(1, events().size)
        shadowOf(Looper.getMainLooper()).idleFor(Duration.ofMinutes(15))
        service.onLocationChanged(fix())
        assertEquals(2, events().size)
        assertEquals(2, events().last().getInt("sequence"))
    }

    @Test fun savesOvertimeOnThePunchedWorkDate() {
        val previousShift = settings.getJSONObject("attendanceDay")
        previousShift.put("shift_start", Instant.now().minus(Duration.ofHours(10)).toString())
        previousShift.put("shift_end", Instant.now().minus(Duration.ofHours(2)).toString())
        saveSession()
        service.onStartCommand(null, 0, 2)
        shadowOf(Looper.getMainLooper()).idle()
        service.onLocationChanged(fix())
        val event = events().single()
        assertEquals(previousShift.getString("id"), event.getString("attendanceDayId"))
        assertEquals(settings.getString("punchedAt"), event.getString("punchedAt"))
        assertTrue(Instant.parse(event.getString("capturedAt")).isAfter(Instant.parse(previousShift.getString("shift_end"))))
    }

    @Test fun oneMinuteCadenceWritesLinkedFixesWithRegisteredKioskCoordinates() {
        settings.put("presenceIntervalMinutes", 1)
        saveSession()
        service.onStartCommand(null, 0, 2)
        shadowOf(Looper.getMainLooper()).idle()
        service.onLocationChanged(fix())
        assertEquals("promoter/2026-12-13", events().single().getString("attendanceDayId"))
        assertEquals("IN", events().single().getString("presenceStatus"))
        controller.destroy()
        createService()
        shadowOf(Looper.getMainLooper()).idleFor(Duration.ofSeconds(30))
        service.onLocationChanged(fix())
        assertEquals(1, events().size)
        shadowOf(Looper.getMainLooper()).idleFor(Duration.ofSeconds(30))
        service.onLocationChanged(fix())
        assertEquals(2, events().size)
        assertEquals(2, events().last().getInt("sequence"))
    }

    @Test fun runningServiceReloadsCadenceWithoutAFlutterStartCommand() {
        service.onLocationChanged(fix())
        assertEquals(1, events().size)
        settings.put("presenceIntervalMinutes", 1)
        saveSession()

        val mainLooper = shadowOf(Looper.getMainLooper())
        mainLooper.idleFor(Duration.ofSeconds(30))
        assertEquals("WAITING_FOR_SAMPLE", AttendanceServiceState(context).use { it.status() })
        mainLooper.idleFor(Duration.ofMinutes(1))
        assertEquals("ACQUIRING", AttendanceServiceState(context).use { it.status() })
        service.onLocationChanged(fix())

        assertEquals(2, events().size)
        assertEquals("SAVED", AttendanceServiceState(context).use { it.status() })
    }

    @Test fun lateFixesStayAlignedToShiftBoundaries() {
        val boundary = AttendanceLocationService::class.java.getDeclaredMethod(
            "nextBoundary", JSONObject::class.java, Long::class.javaPrimitiveType
        ).apply { isAccessible = true }
        val start = settings.getLong("from")
        assertEquals(start + 15 * 60_000L, boundary.invoke(service, settings, start + 30_000L))
        assertEquals(start + 30 * 60_000L, boundary.invoke(service, settings, start + 15 * 60_000L + 5000L))
    }

    @Test fun ignoresStaleFixAndRetriesWhenGpsReturns() {
        service.onLocationChanged(fix(stale = true))
        assertTrue(events().isEmpty())
        shadowOf(Looper.getMainLooper()).idleFor(Duration.ofMinutes(2))
        service.onLocationChanged(fix())
        assertEquals(1, events().size)
    }

    @Test fun waitsForPreciseFixBeforeUsingCoarseNetworkLocation() {
        service.onLocationChanged(fix(20.0, accuracy = 500f))
        assertTrue(events().isEmpty())
        service.onLocationChanged(fix())
        assertEquals("IN", events().single().getString("presenceStatus"))
    }

    @Test fun refusesRestartAfterShiftEndAndRejectsFurtherFixes() {
        settings.put("until", System.currentTimeMillis() - 1)
        saveSession()
        assertEquals(android.app.Service.START_NOT_STICKY, service.onStartCommand(null, 0, 2))
        // Robolectric stopService records the request; Android invokes onDestroy.
        controller.destroy()
        service.onLocationChanged(fix())
        assertTrue(events().isEmpty())
        assertNull(AttendanceServiceState(context).use { it.configuration() })
    }

    @Test fun punchOutCancelsNotificationAndFurtherSamples() {
        service.onLocationChanged(fix())
        AttendanceLocationService.stop(context)
        controller.destroy()
        shadowOf(Looper.getMainLooper()).idleFor(Duration.ofMinutes(16))
        service.onLocationChanged(fix(20.0))
        assertEquals(1, events().size)
        assertNull(AttendanceServiceState(context).use { it.configuration() })
        assertNull(shadowOf(context.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager).getNotification(15015))
    }

    @Test fun taskRemovalKeepsAttendanceNotificationDuringActivePunch() {
        service.onLocationChanged(fix())
        val notifications = context.getSystemService(NotificationManager::class.java)
        val previous = shadowOf(notifications).getNotification(15015)

        service.onTaskRemoved(null)

        val notification = shadowOf(notifications).getNotification(15015)
        assertTrue(notification.flags and Notification.FLAG_ONGOING_EVENT != 0)
        assertEquals(previous.extras.getCharSequence(Notification.EXTRA_TEXT),
            notification.extras.getCharSequence(Notification.EXTRA_TEXT))
        shadowOf(Looper.getMainLooper()).idleFor(Duration.ofMinutes(15))
        service.onLocationChanged(fix())
        assertEquals(2, events().size)
    }

    @Test fun taskRemovalRespectsAndroidBackgroundRestrictions() {
        shadowOf(context.getSystemService(ActivityManager::class.java)).setBackgroundRestricted(true)
        assertTrue(AttendanceLocationService.isBackgroundRestricted(context))
        val notifications = context.getSystemService(NotificationManager::class.java)
        notifications.cancel(15015)

        service.onTaskRemoved(null)

        assertNull(shadowOf(notifications).getNotification(15015))
    }
}
