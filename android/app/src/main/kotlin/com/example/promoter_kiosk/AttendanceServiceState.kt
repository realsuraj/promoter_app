package com.example.promoter_kiosk

import android.content.ContentValues
import android.content.Context
import android.database.sqlite.SQLiteDatabase
import android.database.sqlite.SQLiteOpenHelper
import org.json.JSONObject
import java.io.File

/** Shares the active punch-in between the Flutter and GPS processes. */
internal class AttendanceServiceState(context: Context) : SQLiteOpenHelper(
    context, File(context.noBackupFilesDir, "attendance-service.db").path, null, 1
), AutoCloseable {
    override fun onCreate(db: SQLiteDatabase) {
        db.execSQL("CREATE TABLE session (id INTEGER PRIMARY KEY, configuration TEXT NOT NULL, status TEXT NOT NULL)")
    }

    override fun onUpgrade(db: SQLiteDatabase, oldVersion: Int, newVersion: Int) = Unit

    fun configuration(): JSONObject? = read("configuration")?.let(::JSONObject)

    fun status(): String = read("status") ?: "STOPPED"

    private fun read(column: String): String? =
        readableDatabase.query("session", arrayOf(column), "id=1", null, null, null, null).use {
            if (it.moveToFirst()) it.getString(0) else null
        }

    fun save(configuration: JSONObject) {
        writableDatabase.insertWithOnConflict("session", null, ContentValues().apply {
            put("id", 1)
            put("configuration", configuration.toString())
            put("status", "STARTING")
        }, SQLiteDatabase.CONFLICT_REPLACE)
    }

    fun setStatus(configuration: JSONObject, status: String) {
        writableDatabase.update("session", ContentValues().apply { put("status", status) },
            "id=1 AND configuration=?", arrayOf(configuration.toString()))
    }

    fun clear(configuration: JSONObject? = null) {
        if (configuration == null) writableDatabase.delete("session", "id=1", null)
        else writableDatabase.delete("session", "id=1 AND configuration=?", arrayOf(configuration.toString()))
    }
}
