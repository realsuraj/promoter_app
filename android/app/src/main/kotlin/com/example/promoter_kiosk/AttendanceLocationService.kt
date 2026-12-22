package com.example.promoter_kiosk

import android.Manifest
import android.app.ActivityManager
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
        private const val FIX_TIMEOUT = 60 * 1000L
        private fun hasKioskCoordinates(config: JSONObject): Boolean =
            config.optDouble("latitude") in -90.0..90.0 &&
                config.optDouble("longitude") in -180.0..180.0 &&
                config.optDouble("radius") in 1.0..10_000.0

        private fun samePunch(current: JSONObject?, next: JSONObject): Boolean =
            current?.optString("ownerId") == next.getString("ownerId") &&
                current.optString("punchedAt") == next.getString("punchedAt")

        @Suppress("DEPRECATION") // Android still returns this app's own services.
        private fun isForeground(context: Context): Boolean =
            context.getSystemService(ActivityManager::class.java).getRunningServices(Int.MAX_VALUE).any {
                it.service.className == AttendanceLocationService::class.java.name && it.foreground && it.pid != 0
            }

        fun start(context: Context, config: JSONObject) {
            require(config.getLong("until") > System.currentTimeMillis()) { "Punch-in session has ended." }
            require(hasKioskCoordinates(config)) { "Register kiosk coordinates before punching in." }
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
            AttendanceServiceState(context).use { state ->
                val refresh = samePunch(state.configuration(), config) && isForeground(context)
                state.save(config)
                if (refresh) return // The running service reloads the updated schedule and credential.
                try {
                    ContextCompat.startForegroundService(context, Intent(context, AttendanceLocationService::class.java))
                } catch (error: Exception) {
                    state.clear(config)
                    throw error
                }
            }
        }

        fun stop(context: Context) {
            AttendanceServiceState(context).use { it.clear() }
            context.stopService(Intent(context, AttendanceLocationService::class.java))
        }

        fun status(context: Context): String = if (!isForeground(context)) "STOPPED"
            else AttendanceServiceState(context).use { it.status() }

        fun isBackgroundRestricted(context: Context): Boolean = Build.VERSION.SDK_INT >= 28 &&
            context.getSystemService(ActivityManager::class.java).isBackgroundRestricted
    }

    private val handler = Handler(Looper.getMainLooper())
    private lateinit var locations: LocationManager
    private lateinit var state: AttendanceServiceState
    private var config: JSONObject? = null
    private var trackingStatus = "STOPPED"
    private var notificationText = ""
    private var lastStartId = 0
    private var wakeLock: PowerManager.WakeLock? = null
    private var acquiring = false
    private var requestStartedNanos = 0L
    private var bestFix: Location? = null
    private var nextSampleElapsed = 0L
    private val uploadWorker = Executors.newSingleThreadExecutor()
    private var lastProblem = ""
    private var retryReportAt = 0L

    // Flutter can be suspended while the foreground service is collecting fixes.
    private fun reportProblem(settings: JSONObject, reason: String) {
        if (uploadWorker.isShutdown || settings.optString("uploadToken").isBlank()) return
        val key = settings.optString("presenceId") + ":" + reason
        val now = SystemClock.elapsedRealtime()
        if (key == lastProblem && now < retryReportAt) return
        lastProblem = key
        retryReportAt = now + 120_000L
        uploadWorker.execute {
            try { AttendanceUploader().reportIssue(settings, reason) }
            catch (_: Exception) { Log.w("AttendanceTracking", "Tracking issue report unavailable") }
        }
    }

    private fun accessProblem(): String? = when {
        ContextCompat.checkSelfPermission(this, Manifest.permission.ACCESS_FINE_LOCATION) != PackageManager.PERMISSION_GRANTED ->
            if (ContextCompat.checkSelfPermission(this, Manifest.permission.ACCESS_COARSE_LOCATION) == PackageManager.PERMISSION_GRANTED)
                "PRECISE_REQUIRED" else "PERMISSION_REQUIRED"
        Build.VERSION.SDK_INT >= 29 && ContextCompat.checkSelfPermission(this, Manifest.permission.ACCESS_BACKGROUND_LOCATION) != PackageManager.PERMISSION_GRANTED ->
            "BACKGROUND_PERMISSION_REQUIRED"
        Build.VERSION.SDK_INT >= 28 && !locations.isLocationEnabled -> "GPS_DISABLED"
        else -> null
    }
    private val uploading = AtomicBoolean(false)
    @Volatile private var nextUploadElapsed = 0L
    private val tick = object : Runnable {
        override fun run() {
            val settings = state.configuration()
            val now = System.currentTimeMillis()
            if (settings == null || now >= settings.getLong("until")) {
                stopSession(settings)
                return
            }
            if (settings.toString() != config?.toString()) {
                applyConfiguration(settings)
                showNotification(samplingMessage(settings))
            }
            val from = settings.getLong("from")
            if (now >= from && !acquiring && SystemClock.elapsedRealtime() >= nextSampleElapsed) {
                requestFix()
            }
            if (now >= from) uploadPending()
            val untilNextWork = when {
                now < from -> from - now
                acquiring -> 30_000L
                else -> (nextSampleElapsed - SystemClock.elapsedRealtime()).coerceAtLeast(1L)
            }
            handler.postDelayed(this, minOf(30_000L, settings.getLong("until") - now, untilNextWork))
        }
    }
    private val fixTimeout = Runnable {
        val best = bestFix
        if (best != null) {
            persistFix(best)
        } else {
            finishFix()
            nextSampleElapsed = SystemClock.elapsedRealtime() + 60_000L
            val problem = accessProblem() ?: "LOCATION_UNAVAILABLE"
            updateStatus(problem)
            config?.let { reportProblem(it, problem) }
            showNotification(when (problem) {
                "GPS_DISABLED" -> "Turn on phone location to resume attendance."
                "LOCATION_UNAVAILABLE" -> "Location unavailable. Retrying GPS."
                else -> "Open the app and allow precise location all the time."
            })
        }
    }

    override fun onCreate() {
        super.onCreate()
        locations = getSystemService(LOCATION_SERVICE) as LocationManager
        state = AttendanceServiceState(this)
        if (Build.VERSION.SDK_INT >= 26) {
            getSystemService(NotificationManager::class.java).createNotificationChannel(
                NotificationChannel(CHANNEL, "Attendance tracking", NotificationManager.IMPORTANCE_LOW)
            )
        }
    }

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        lastStartId = startId
        val next = state.configuration()
        if (next == null || !hasKioskCoordinates(next) || System.currentTimeMillis() >= next.getLong("until")) {
            stopSession(next)
            return START_NOT_STICKY
        }
        val problem = accessProblem()
        if (problem != null && problem != "GPS_DISABLED") {
            reportProblem(next, problem)
            stopSession(next)
            return START_NOT_STICKY
        }
        notificationText = samplingMessage(next)
        val notification = notification(notificationText)
        try {
            if (Build.VERSION.SDK_INT >= 29) {
                startForeground(NOTIFICATION_ID, notification, ServiceInfo.FOREGROUND_SERVICE_TYPE_LOCATION)
            } else {
                startForeground(NOTIFICATION_ID, notification)
            }
        } catch (error: SecurityException) {
            reportProblem(next, accessProblem() ?: "SERVICE_START_FAILED")
            stopSession(next)
            return START_NOT_STICKY
        }
        applyConfiguration(next)
        handler.removeCallbacks(tick)
        handler.post(tick)
        return START_STICKY
    }

    override fun onTaskRemoved(rootIntent: Intent?) {
        super.onTaskRemoved(rootIntent)
        val active = config ?: return
        if (System.currentTimeMillis() < active.getLong("until") &&
            samePunch(state.configuration(), active) && !isBackgroundRestricted(this)) {
            showNotification(notificationText)
        }
    }

    private fun applyConfiguration(next: JSONObject) {
        val previous = config
        val sameSession = samePunch(previous, next)
        val scheduleChanged = previous == null || previous.getLong("from") != next.getLong("from") ||
            intervalMillis(previous) != intervalMillis(next)
        config = next
        if (!sameSession || previous?.getLong("until") != next.getLong("until")) {
            wakeLock?.let { if (it.isHeld) it.release() }
            wakeLock = (getSystemService(POWER_SERVICE) as PowerManager)
                .newWakeLock(PowerManager.PARTIAL_WAKE_LOCK, "$packageName:attendance").apply {
                    acquire((next.getLong("until") - System.currentTimeMillis()).coerceAtLeast(1))
                }
        }
        if (!sameSession || scheduleChanged) {
            finishFix()
            nextSampleElapsed = SystemClock.elapsedRealtime() + remainingInterval(next)
            trackingStatus = if (System.currentTimeMillis() < next.getLong("from")) "WAITING_FOR_SHIFT" else "WAITING_FOR_SAMPLE"
        }
        state.setStatus(next, trackingStatus)
    }

    private fun samplingMessage(settings: JSONObject): String =
        if (System.currentTimeMillis() < settings.getLong("from")) "Waiting for the punch-in session to start."
        else "GPS recording every ${intervalMillis(settings) / 60_000L} min while punched in."

    private fun updateStatus(status: String) {
        trackingStatus = status
        config?.let { state.setStatus(it, status) }
    }

    private fun stopSession(settings: JSONObject?) {
        settings?.let { state.clear(it) }
        config = null
        finishFix()
        stopSelf(lastStartId)
    }

    private fun remainingInterval(settings: JSONObject): Long = try {
        SQLiteDatabase.openDatabase(settings.getString("databasePath"), null, SQLiteDatabase.OPEN_READONLY).use { db ->
            db.rawQuery(
                "SELECT captured_at FROM queued_location_events WHERE owner_id = ? AND julianday(captured_at) >= julianday(?) ORDER BY julianday(captured_at) DESC LIMIT 1",
                arrayOf(settings.getString("ownerId"), Instant.ofEpochMilli(settings.getLong("from")).toString())
            ).use { cursor ->
                if (cursor.moveToFirst()) {
                    (nextBoundary(settings, Instant.parse(cursor.getString(0)).toEpochMilli()) - System.currentTimeMillis())
                        .coerceIn(0, intervalMillis(settings))
                } else 0L
            }
        }
    } catch (error: Exception) {
        Log.e("AttendanceTracking", "Could not read last sample", error)
        0L
    }

    @Suppress("MissingPermission")
    private fun requestFix() {
        if (accessProblem() != null) {
            bestFix = null
            fixTimeout.run()
            return
        }
        acquiring = true
        requestStartedNanos = SystemClock.elapsedRealtimeNanos()
        updateStatus("ACQUIRING")
        bestFix = null
        handler.postDelayed(fixTimeout, FIX_TIMEOUT)
        var requested = false
        for (provider in listOf(LocationManager.GPS_PROVIDER, LocationManager.FUSED_PROVIDER, LocationManager.NETWORK_PROVIDER)) {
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
        val capturedElapsed = location.elapsedRealtimeNanos
        if (capturedElapsed < requestStartedNanos || capturedElapsed > SystemClock.elapsedRealtimeNanos() ||
            !location.hasAccuracy() ||
            location.accuracy <= 0 || location.accuracy > 10000 ||
            location.time < settings.getLong("from") || location.time >= settings.getLong("until") ||
            location.time > now + 5 * 60_000L) return
        if (bestFix == null || location.accuracy < bestFix!!.accuracy) bestFix = Location(location)
        // Give GPS a chance to replace a coarse network fix before saving it.
        if (settings.isNull("latitude") || settings.isNull("longitude") ||
            location.accuracy <= settings.getDouble("radius")) persistFix(location)
    }

    private fun persistFix(location: Location) {
        val settings = config ?: return
        val current = state.configuration()
        if (current == null || !samePunch(settings, current) || System.currentTimeMillis() >= settings.getLong("until")) {
            finishFix()
            return
        }
        try {
            saveLocation(settings, location)
            nextSampleElapsed = SystemClock.elapsedRealtime() +
                (nextBoundary(settings, location.time) - System.currentTimeMillis()).coerceAtLeast(0)
            finishFix()
            updateStatus("SAVED")
            uploadPending(freshFix = true)
        } catch (error: Exception) {
            finishFix()
            nextSampleElapsed = SystemClock.elapsedRealtime() + 60_000L
            updateStatus("SAVE_FAILED")
            reportProblem(settings, "SAVE_FAILED")
            Log.e("AttendanceTracking", "Could not save GPS sample to SQLite", error)
            showNotification("App is running in background. Could not save location; retrying.")
        }
    }

    private fun nextBoundary(settings: JSONObject, capturedAt: Long): Long {
        val start = settings.getLong("from")
        val interval = intervalMillis(settings)
        return start + ((capturedAt - start).coerceAtLeast(0) / interval + 1) * interval
    }

    private fun intervalMillis(settings: JSONObject): Long =
        when (val minutes = settings.optInt("presenceIntervalMinutes", 15)) {
            1, 5, 10, 15, 30 -> minutes * 60_000L
            else -> 15 * 60_000L
        }

    private fun uploadPending(freshFix: Boolean = false) {
        val settings = config ?: return
        if (settings.optString("uploadToken").isBlank() || settings.optString("uploadUrl").isBlank() ||
            (!freshFix && SystemClock.elapsedRealtime() < nextUploadElapsed) || !uploading.compareAndSet(false, true)) return
        val snapshot = JSONObject(settings.toString())
        uploadWorker.execute {
            var delay = 15_000L
            try {
                val count = AttendanceUploader().upload(snapshot)
                // A fix acquired during an empty check must not wait a full minute.
                if (count in 1..99) delay = 30_000L
            } catch (error: Exception) {
                // Acknowledged rows alone are marked synced. Offline fixes stay queued.
                Log.w("AttendanceTracking", "Location upload deferred; saved samples will retry.")
                handler.post {
                    if (samePunch(config, snapshot)) reportProblem(snapshot, "UPLOAD_FAILED")
                }
            } finally {
                nextUploadElapsed = SystemClock.elapsedRealtime() + delay
                uploading.set(false)
            }
        }
    }

    private fun saveLocation(settings: JSONObject, location: Location) {
        val distance = if (settings.isNull("latitude") || settings.isNull("longitude")) null else {
            val distances = FloatArray(1)
            Location.distanceBetween(location.latitude, location.longitude, settings.getDouble("latitude"), settings.getDouble("longitude"), distances)
            distances[0].toDouble()
        }
        val presence = when {
            distance == null -> "UNKNOWN"
            distance <= settings.getDouble("radius") -> "IN"
            else -> "OUT"
        }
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
                        put("presence_interval_minutes", attendanceDay.optInt("presence_interval_minutes", 15))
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
                    put("punchedAt", settings.getString("punchedAt"))
                    put("source", when (location.provider) {
                        LocationManager.GPS_PROVIDER -> "GPS"
                        LocationManager.FUSED_PROVIDER -> "FUSED"
                        else -> "NETWORK"
                    })
                    put("mockLocation", if (Build.VERSION.SDK_INT >= 31) location.isMock else location.isFromMockProvider)
                    put("deviceId", deviceId)
                    put("sequence", sequence)
                    put("accessId", settings.opt("accessId") ?: JSONObject.NULL)
                    put("presenceId", settings.opt("presenceId") ?: JSONObject.NULL)
                    put("presenceStatus", presence)
                    put("distanceMeters", distance ?: JSONObject.NULL)
                    put("locationId", settings.getString("locationId"))
                    settings.optJSONObject("targetLocation")?.let { put("targetLocation", it) }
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
        showNotification(if (distance == null) "GPS sample saved locally. Kiosk coordinates are missing."
            else "GPS sample saved locally · $presence · ${distance.toInt()} m from kiosk.")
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
            .setContentTitle("UDI Emp · Attendance tracking")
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
        notificationText = text
        getSystemService(NotificationManager::class.java).notify(NOTIFICATION_ID, notification(text))
    }

    override fun onDestroy() {
        handler.removeCallbacksAndMessages(null)
        finishFix()
        uploadWorker.shutdown()
        state.close()
        wakeLock?.let { if (it.isHeld) it.release() }
        stopForeground(STOP_FOREGROUND_REMOVE)
        trackingStatus = "STOPPED"
        super.onDestroy()
    }

    override fun onBind(intent: Intent?): IBinder? = null
    override fun onProviderEnabled(provider: String) {}
    override fun onProviderDisabled(provider: String) {}
    @Deprecated("Required on older Android versions")
    override fun onStatusChanged(provider: String?, status: Int, extras: Bundle?) {}
}
