package com.example.promoter_kiosk

import android.database.sqlite.SQLiteDatabase
import com.sun.net.httpserver.HttpServer
import org.json.JSONObject
import org.junit.*
import org.junit.Assert.*
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.RuntimeEnvironment
import org.robolectric.annotation.Config
import java.net.InetSocketAddress

@RunWith(RobolectricTestRunner::class)
@Config(sdk=[28])
class AttendanceUploaderTest {
    private lateinit var db: SQLiteDatabase
    private lateinit var server: HttpServer
    private lateinit var settings: JSONObject
    private var status = 200
    private var response = """[{"eventId":"event","status":"WITHIN_GEOFENCE"}]"""
    private var authorization: String? = null
    private var payload: String? = null

    @Before fun setup() {
        val file=RuntimeEnvironment.getApplication().getDatabasePath("upload-test.db")
        file.parentFile!!.mkdirs()
        db=SQLiteDatabase.openOrCreateDatabase(file,null)
        db.execSQL("CREATE TABLE queued_location_events(event_id TEXT PRIMARY KEY,owner_id TEXT,event_json TEXT,captured_at TEXT,status TEXT,server_status TEXT,last_error TEXT)")
        db.execSQL("INSERT INTO queued_location_events VALUES('event','owner','{\"eventId\":\"event\"}','2026-12-11T09:00:00Z','PENDING',NULL,NULL)")
        server=HttpServer.create(InetSocketAddress("127.0.0.1",0),0)
        server.createContext("/api/v1/promoter/location-events/batch") { exchange ->
            authorization=exchange.requestHeaders.getFirst("Authorization")
            payload=exchange.requestBody.bufferedReader().readText()
            val bytes=response.toByteArray()
            exchange.sendResponseHeaders(status,bytes.size.toLong())
            exchange.responseBody.use { it.write(bytes) }
        }
        server.start()
        settings=JSONObject().put("databasePath",file.path).put("ownerId","owner")
            .put("uploadToken","location-only-fixture").put("uploadUrl","http://127.0.0.1:"+server.address.port+"/api/v1/promoter/location-events/batch")
    }
    @After fun teardown() {
        server.stop(0);db.close();RuntimeEnvironment.getApplication().deleteDatabase("upload-test.db")
    }
    private fun state()=db.rawQuery("SELECT status FROM queued_location_events WHERE event_id='event'",null).use {it.moveToFirst();it.getString(0)}
    @Test fun acknowledgesSavedSamplesAfterSuccessfulUpload() {
        AttendanceUploader().upload(settings)
        assertEquals("Bearer location-only-fixture",authorization)
        assertEquals("event",JSONObject(payload!!).getJSONArray("events").getJSONObject(0).getString("eventId"))
        assertEquals("SYNCED",state())
    }
    @Test fun failedUploadRetainsPendingSampleForRetry() {
        status=503
        assertThrows(IllegalStateException::class.java) {AttendanceUploader().upload(settings)}
        assertEquals("PENDING",state())
        status=200
        AttendanceUploader().upload(settings)
        assertEquals("SYNCED",state())
    }
    @Test fun unknownAcknowledgementsDoNotClearQueuedSamples() {
        response="""[{"eventId":"another-owner","status":"WITHIN_GEOFENCE"}]"""
        AttendanceUploader().upload(settings)
        assertEquals("PENDING",state())
    }
    @Test fun rejectedOrDuplicateSequenceDoesNotClearQueue() {
        for (ack in listOf("DUPLICATE_SEQUENCE","REJECTED","")) {
            response="""[{"eventId":"event","status":"$ack"}]"""
            AttendanceUploader().upload(settings)
            assertEquals("PENDING",state())
        }
    }
    @Test fun offlineConfigurationDoesNotSendRequests() {
        settings.put("uploadToken","")
        AttendanceUploader().upload(settings)
        assertNull(authorization)
        assertEquals("PENDING",state())
    }
}
