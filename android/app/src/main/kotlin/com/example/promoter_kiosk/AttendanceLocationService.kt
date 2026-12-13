package com.example.promoter_kiosk

import android.Manifest
import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.ContentValues
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.content.pm.ServiceInfo
import android.database.sqlite.SQLiteDatabase
import android.location.Location
import android.location.LocationListener
import android.location.LocationManager
import android.os.Build
import android.os.Bundle
import android.os.Handler
import android.os.IBinder
import android.os.Looper
import android.os.PowerManager
import android.os.SystemClock
import android.util.Log
import androidx.core.app.NotificationCompat
import androidx.core.app.NotificationManagerCompat
import androidx.core.content.ContextCompat
import org.json.JSONObject
import java.time.Instant
import java.util.UUID
import java.util.concurrent.Executors
import java.util.concurrent.atomic.AtomicBoolean

/** Owns GPS and durable writes independently of the Flutter activity/engine. */
class AttendanceLocationService : Service(), LocationListener {
    companion object {
        private const val CHANNEL = "attendance_background_v2"
        private const val NOTIFICATION_ID = 15015
        private const val INTERVAL = 15 * 60 * 1000L
        private const val FIX_TIMEOUT = 60 * 1000L
        private const val PREFS = "attendance_tracking"

        fun start(context: Context, config: JSONObject) {
            require(config.getLong("until") > System.currentTimeMillis()) { "Shift has ended." }
            check(ContextCompat.checkSelfPermission(context, Manifest.permission.ACCESS_FINE_LOCATION) == PackageManager.PERMISSION_GRANTED) {
                "Allow precise location before punching in."
            }
            check(Build.VERSION.SDK_INT < 29 || ContextCompat.checkSelfPermission(context, Manifest.permission.ACCESS_BACKGROUND_LOCATION) == PackageManager.PERMISSION_GRANTED) {
                "Allow location all the time before punching in."
            }
            check(NotificationManagerCompat.from(context).areNotificationsEnabled()) {
                "Allow notifications to see background attendance tracking."
            }
            if (Build.VERSION.SDK_INT >= 26) {
                val channel = context.getSystemService(NotificationManager::class.java).getNotificationChannel(CHANNEL)
                check(channel == null || channel.importance != NotificationManager.IMPORTANCE_NONE) {
                    "Enable the Attendance tracking notification channel in app settings."
                }
            }
            context.getSharedPreferences(PREFS, MODE_PRIVATE).edit().putString("config", config.toString()).commit()
            try {
                ContextCompat.startForegroundService(context, Intent(context, AttendanceLocationService::class.java))
            } catch (error: Exception) {
                context.getSharedPreferences(PREFS, MODE_PRIVATE).edit().clear().commit()
                throw error
            }
        }

        fun stop(context: Context) {
            context.getSharedPreferences(PREFS, MODE_PRIVATE).edit().clear().commit()
            context.stopService(Intent(context, AttendanceLocationService::class.java))
        }
    }

    private val handler = Handler(Looper.getMainLooper())
    private lateinit var locations: LocationManager
    private var config: JSONObject? = null
    private var wakeLock: PowerManager.WakeLock? = null
    private var acquiring = false
    private var bestFix: Location? = null
    private var nextSampleElapsed = 0L
    private val uploadWorker = Executors.newSingleThreadExecutor()
    private val uploading = AtomicBoolean(false)
    @Volatile private var nextUploadElapsed = 0L
    private val tick = object : Runnable {
        override fun run() {
            val settings = config ?: return
            val now = System.currentTimeMillis()
            if (now >= settings.getLong("until")) {
                stop(this@AttendanceLocationService)
                return
            }
            if (now >= settings.getLong("from") && !acquiring && SystemClock.elapsedRealtime() >= nextSampleElapsed) {
                requestFix()
            }
            if (now >= settings.getLong("from")) uploadPending()
            handler.postDelayed(this, minOf(30_000L, settings.getLong("until") - now))
        }
    }
    private val fixTimeout = Runnable {
        val best = bestFix
        if (best != null) {
            persistFix(best)
        } else {
            finishFix()
            nextSampleElapsed = SystemClock.elapsedRealtime() + 60_000L
            showNotification("Location unavailable. Retrying; check GPS and location access.")
        }
    }

    override fun onCreate() {
        super.onCreate()
        locations = getSystemService(LOCATION_SERVICE) as LocationManager
        if (Build.VERSION.SDK_INT >= 26) {
            getSystemService(NotificationManager::class.java).createNotificationChannel(
                NotificationChannel(CHANNEL, "Attendance tracking", NotificationManager.IMPORTANCE_LOW)
            )
        }
    }

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        val saved = getSharedPreferences(PREFS, MODE_PRIVATE).getString("config", null)
        val next = saved?.let { JSONObject(it) }
        if (next == null || System.currentTimeMillis() >= next.getLong("until")) {
            stop(this)
            return START_NOT_STICKY
        }
        val previous = config
        val sameSession = previous?.optString("ownerId") == next.getString("ownerId") &&
            previous.optString("punchedAt") == next.getString("punchedAt")
        config = next
        val notification = notification("App is running in background. Location is saved every 15 minutes.")
        if (Build.VERSION.SDK_INT >= 29) {
            startForeground(NOTIFICATION_ID, notification, ServiceInfo.FOREGROUND_SERVICE_TYPE_LOCATION)
        } else {
            startForeground(NOTIFICATION_ID, notification)
        }
        wakeLock?.let { if (it.isHeld) it.release() }
        wakeLock = (getSystemService(POWER_SERVICE) as PowerManager)
            .newWakeLock(PowerManager.PARTIAL_WAKE_LOCK, "$packageName:attendance").apply {
                acquire((next.getLong("until") - System.currentTimeMillis()).coerceAtLeast(1))
            }
        if (!sameSession) {
            finishFix()
            nextSampleElapsed = SystemClock.elapsedRealtime() + remainingInterval(next)
        }
        handler.removeCallbacks(tick)
        handler.post(tick)
        return START_STICKY
    }

    private fun remainingInterval(settings: JSONObject): Long = try {
        SQLiteDatabase.openDatabase(settings.getString("databasePath"), null, SQLiteDatabase.OPEN_READONLY).use { db ->
            db.rawQuery(
                "SELECT captured_at FROM queued_location_events WHERE owner_id = ? AND captured_at >= ? ORDER BY captured_at DESC LIMIT 1",
                arrayOf(settings.getString("ownerId"), settings.getString("punchedAt"))
            ).use { cursor ->
                if (cursor.moveToFirst()) {
                    (nextBoundary(settings, Instant.parse(cursor.getString(0)).toEpochMilli()) - System.currentTimeMillis()).coerceIn(0, INTERVAL)
                } else 0L
            }
        }
    } catch (error: Exception) {
        Log.e("AttendanceTracking", "Could not read last sample", error)
        0L
    }

    @Suppress("MissingPermission")
    private fun requestFix() {
        acquiring = true
        bestFix = null
        handler.postDelayed(fixTimeout, FIX_TIMEOUT)
        var requested = false
        for (provider in listOf(LocationManager.GPS_PROVIDER, LocationManager.NETWORK_PROVIDER)) {
            try {
                if (locations.isProviderEnabled(provider)) {
                    locations.requestLocationUpdates(provider, 1000L, 0f, this, Looper.getMainLooper())
                    requested = true
                }
            } catch (error: Exception) {
                Log.w("AttendanceTracking", "Cannot request $provider location", error)
            }
        }
        if (!requested) {
            handler.removeCallbacks(fixTimeout)
            fixTimeout.run()
        }
    }

    override fun onLocationChanged(location: Location) {
        val settings = config ?: return
        if (!acquiring) return
        val now = System.currentTimeMillis()
        if (now >= settings.getLong("until") || now < settings.getLong("from")) {
            finishFix()
            return
        }
        // Never create a new row from a stale cached fix or invent missed samples.
        val age = SystemClock.elapsedRealtimeNanos() - location.elapsedRealtimeNanos
        if (age < 0 || age > 2 * 60 * 1_000_000_000L || !location.hasAccuracy() ||
            location.accuracy <= 0 || location.accuracy > 10000 ||
            location.time < settings.getLong("from") || location.time >= settings.getLong("until") ||
            location.time > now + 5 * 60_000L) return
        if (bestFix == null || location.accuracy < bestFix!!.accuracy) bestFix = Location(location)
        // Give GPS a chance to replace a coarse network fix before saving it.
        if (location.accuracy <= settings.getDouble("radius")) persistFix(location)
    }

    private fun persistFix(location: Location) {
        val settings = config ?: return
        if (System.currentTimeMillis() >= settings.getLong("until")) {
            finishFix()
            return
        }
        try {
            saveLocation(settings, location)
            nextSampleElapsed = SystemClock.elapsedRealtime() +
                (nextBoundary(settings, location.time) - System.currentTimeMillis()).coerceAtLeast(0)
            finishFix()
            uploadPending()
        } catch (error: Exception) {
            finishFix()
            nextSampleElapsed = SystemClock.elapsedRealtime() + 60_000L
            Log.e("AttendanceTracking", "Could not save GPS sample to SQLite", error)
            showNotification("App is running in background. Could not save location; retrying.")
        }
    }

    private fun nextBoundary(settings: JSONObject, capturedAt: Long): Long {
        val start = settings.getLong("from")
        return start + ((capturedAt - start).coerceAtLeast(0) / INTERVAL + 1) * INTERVAL
    }

    private fun uploadPending() {
        val settings = config ?: return
        if (settings.optString("uploadToken").isBlank() || settings.optString("uploadUrl").isBlank() ||
            SystemClock.elapsedRealtime() < nextUploadElapsed || !uploading.compareAndSet(false, true)) return
        val snapshot = JSONObject(settings.toString())
        uploadWorker.execute {
            try {
                AttendanceUploader().upload(snapshot)
            } catch (error: Exception) {
                // Acknowledged rows alone are marked synced. Offline fixes stay queued.
                Log.w("AttendanceTracking", "Location upload deferred; saved samples will retry.")
            } finally {
                nextUploadElapsed = SystemClock.elapsedRealtime() + 60_000L
                uploading.set(false)
            }
        }
    }

    private fun saveLocation(settings: JSONObject, location: Location) {
        val distances = FloatArray(1)
        Location.distanceBetween(location.latitude, location.longitude, settings.getDouble("latitude"), settings.getDouble("longitude"), distances)
        val presence = if (distances[0] <= settings.getDouble("radius")) "IN" else "OUT"
        val capturedAt = Instant.ofEpochMilli(location.time).toString()
        val deviceId = settings.getString("deviceId")
        SQLiteDatabase.openDatabase(settings.getString("databasePath"), null, SQLiteDatabase.OPEN_READWRITE).use { db ->
            db.setForeignKeyConstraintsEnabled(true)
            db.rawQuery("PRAGMA busy_timeout = 5000", null).use { it.moveToFirst() }
            db.beginTransaction()
            try {
                val attendanceDay = settings.optJSONObject("attendanceDay")
                if (attendanceDay != null) {
                    db.insertWithOnConflict("attendance_days", null, ContentValues().apply {
                        put("owner_id", settings.getString("ownerId"))
                        for (name in listOf("id","promoter_id","work_date","location_id","location_name","timezone","shift_start","shift_end"))
                            if (!attendanceDay.isNull(name)) put(name, attendanceDay.getString(name))
                        put("target_minutes", attendanceDay.getInt("target_minutes"))
                    }, SQLiteDatabase.CONFLICT_IGNORE)
                }
                val sequence = db.rawQuery("SELECT last_sequence FROM location_sequence WHERE device_id = ?", arrayOf(deviceId)).use {
                    if (it.moveToFirst()) it.getLong(0) + 1 else 1L
                }
                db.insertWithOnConflict("location_sequence", null, ContentValues().apply {
                    put("device_id", deviceId)
                    put("last_sequence", sequence)
                }, SQLiteDatabase.CONFLICT_REPLACE)
                val id = UUID.randomUUID().toString()
                val event = JSONObject().apply {
                    put("eventId", id)
                    if (attendanceDay != null) {
                        put("attendanceDayId", attendanceDay.getString("id"))
                        put("attendanceDay", attendanceDay)
                    }
                    put("latitude", location.latitude)
                    put("longitude", location.longitude)
                    put("accuracyMeters", location.accuracy.toDouble())
                    put("capturedAt", capturedAt)
                    put("source", if (location.provider == LocationManager.GPS_PROVIDER) "GPS" else "NETWORK")
                    put("mockLocation", if (Build.VERSION.SDK_INT >= 31) location.isMock else location.isFromMockProvider)
                    put("deviceId", deviceId)
                    put("sequence", sequence)
                    put("accessId", settings.opt("accessId") ?: JSONObject.NULL)
                    put("presenceId", settings.opt("presenceId") ?: JSONObject.NULL)
                    put("presenceStatus", presence)
                    put("distanceMeters", distances[0].toDouble())
                    put("locationId", settings.getString("locationId"))
                }
                db.insertOrThrow("queued_location_events", null, ContentValues().apply {
                    put("event_id", id)
                    put("owner_id", settings.getString("ownerId"))
                    if (attendanceDay != null) put("attendance_day_id", attendanceDay.getString("id"))
                    put("event_json", event.toString())
                    put("captured_at", capturedAt)
                    put("status", "PENDING")
                    put("created_at", Instant.now().toString())
                })
                db.setTransactionSuccessful()
            } finally {
                db.endTransaction()
            }
        }
        showNotification("App is running in background · $presence · ${distances[0].toInt()} m from kiosk. Saved locally.")
    }

    private fun finishFix() {
        handler.removeCallbacks(fixTimeout)
        locations.removeUpdates(this)
        acquiring = false
        bestFix = null
    }

    private fun notification(text: String): Notification {
        val open = PendingIntent.getActivity(this, 0, Intent(this, MainActivity::class.java), PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE)
        return NotificationCompat.Builder(this, CHANNEL)
            .setSmallIcon(R.drawable.ic_attendance_location)
            .setContentTitle("Promoter UDI · Attendance tracking")
            .setContentText(text)
            .setStyle(NotificationCompat.BigTextStyle().bigText(text))
            .setContentIntent(open)
            .setOngoing(true)
            .setOnlyAlertOnce(true)
            .setCategory(NotificationCompat.CATEGORY_SERVICE)
            .setForegroundServiceBehavior(NotificationCompat.FOREGROUND_SERVICE_IMMEDIATE)
            .build()
    }

    private fun showNotification(text: String) {
        getSystemService(NotificationManager::class.java).notify(NOTIFICATION_ID, notification(text))
    }

    override fun onDestroy() {
        handler.removeCallbacksAndMessages(null)
        finishFix()
        uploadWorker.shutdownNow()
        wakeLock?.let { if (it.isHeld) it.release() }
        stopForeground(STOP_FOREGROUND_REMOVE)
        super.onDestroy()
    }

    override fun onBind(intent: Intent?): IBinder? = null
    override fun onProviderEnabled(provider: String) {}
    override fun onProviderDisabled(provider: String) {}
    @Deprecated("Required on older Android versions")
    override fun onStatusChanged(provider: String?, status: Int, extras: Bundle?) {}
}
