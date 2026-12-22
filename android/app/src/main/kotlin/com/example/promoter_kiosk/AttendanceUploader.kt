package com.example.promoter_kiosk

import android.content.ContentValues
import android.database.sqlite.SQLiteDatabase
import org.json.JSONArray
import org.json.JSONObject
import java.net.HttpURLConnection
import java.net.URI

/** Uploads already saved fixes with a shift-limited, location-only credential. */
internal class AttendanceUploader {
    fun reportIssue(settings: JSONObject, status: String) {
        val token = settings.optString("uploadToken")
        val address = settings.optString("uploadUrl")
        if (token.isBlank() || address.isBlank() || settings.isNull("presenceId")) return
        val uri = URI(address)
        require(uri.scheme in listOf("http", "https") && uri.host != null &&
            uri.userInfo == null && uri.path.endsWith("/promoter/location-events/batch"))
        val connection = uri.resolve("../location-status").toURL().openConnection() as HttpURLConnection
        try {
            connection.requestMethod = "POST"
            connection.connectTimeout = 4000
            connection.readTimeout = 4000
            connection.instanceFollowRedirects = false
            connection.setRequestProperty("Authorization", "Bearer $token")
            connection.setRequestProperty("Content-Type", "application/json")
            connection.doOutput = true
            val body = JSONObject().put("presenceId", settings.getString("presenceId")).put("status", status)
            connection.outputStream.use { it.write(body.toString().toByteArray(Charsets.UTF_8)) }
            check(connection.responseCode == 200)
        } finally { connection.disconnect() }
    }

    fun upload(settings: JSONObject): Int {
        val token = settings.optString("uploadToken")
        val address = settings.optString("uploadUrl")
        if (token.isBlank() || address.isBlank()) return 0
        val uri = URI(address)
        require(uri.scheme in listOf("http", "https") && uri.host != null &&
            uri.userInfo == null && uri.path.endsWith("/promoter/location-events/batch"))
        val owner = settings.getString("ownerId")
        val events = JSONArray()
        val ids = mutableSetOf<String>()
        SQLiteDatabase.openDatabase(settings.getString("databasePath"), null, SQLiteDatabase.OPEN_READONLY).use { db ->
            db.rawQuery(
                "SELECT event_id,event_json FROM queued_location_events WHERE owner_id=? AND status='PENDING' ORDER BY last_error IS NOT NULL, captured_at LIMIT 100",
                arrayOf(owner)
            ).use { rows ->
                while (rows.moveToNext()) {
                    ids.add(rows.getString(0))
                    events.put(JSONObject(rows.getString(1)))
                }
            }
        }
        if (ids.isEmpty()) return 0
        val connection = uri.toURL().openConnection() as HttpURLConnection
        val response = try {
            connection.requestMethod = "POST"
            connection.connectTimeout = 8000
            connection.readTimeout = 8000
            connection.instanceFollowRedirects = false
            connection.setRequestProperty("Authorization", "Bearer $token")
            connection.setRequestProperty("Content-Type", "application/json")
            connection.setRequestProperty("Accept", "application/json")
            connection.doOutput = true
            connection.outputStream.use { it.write(JSONObject().put("events", events).toString().toByteArray(Charsets.UTF_8)) }
            check(connection.responseCode == 200) { "Location upload was not accepted." }
            connection.inputStream.bufferedReader().use { JSONArray(it.readText()) }
        } finally { connection.disconnect() }
        SQLiteDatabase.openDatabase(settings.getString("databasePath"), null, SQLiteDatabase.OPEN_READWRITE).use { db ->
            db.rawQuery("PRAGMA busy_timeout=5000", null).use { it.moveToFirst() }
            db.beginTransaction()
            try {
                for (index in 0 until response.length()) {
                    val ack = response.getJSONObject(index)
                    val id = ack.optString("eventId")
                    val status = ack.optString("status")
                    if (id !in ids) continue
                    if (status == "ATTENDANCE_DELETED") {
                        db.delete("queued_location_events", "event_id=? AND owner_id=?", arrayOf(id, owner))
                        continue
                    }
                    if (status !in savedStatuses) {
                        db.update("queued_location_events", ContentValues().apply {
                            put("last_error", "GPS sample not acknowledged")
                        }, "event_id=? AND owner_id=? AND status='PENDING'", arrayOf(id, owner))
                        continue
                    }
                    db.update("queued_location_events", ContentValues().apply {
                        put("status", "SYNCED")
                        put("server_status", status)
                        putNull("last_error")
                    }, "event_id=? AND owner_id=? AND status='PENDING'", arrayOf(id, owner))
                }
                db.setTransactionSuccessful()
            } finally { db.endTransaction() }
        }
        return ids.size
    }

    companion object {
        private val savedStatuses = setOf("MOCK_LOCATION", "LOCATION_ASSIGNMENT_CHANGED",
            "LOCATION_UNCONFIGURED", "DEVICE_KIOSK_REPORTED", "OUTSIDE_GEOFENCE", "WITHIN_GEOFENCE")
    }
}
