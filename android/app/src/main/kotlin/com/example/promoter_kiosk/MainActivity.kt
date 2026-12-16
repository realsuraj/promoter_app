package com.example.promoter_kiosk

import android.Manifest
import android.content.Intent
import android.content.pm.PackageManager
import android.os.Build
import android.provider.Settings
import androidx.activity.result.contract.ActivityResultContracts
import androidx.core.content.ContextCompat
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.embedding.android.FlutterFragmentActivity
import io.flutter.plugin.common.MethodChannel
import org.json.JSONObject

class MainActivity : FlutterFragmentActivity() {
    private var notificationPermissionResult: MethodChannel.Result? = null

    private val notificationPermissionLauncher =
        registerForActivityResult(ActivityResultContracts.RequestPermission()) { granted ->
            notificationPermissionResult?.success(granted)
            notificationPermissionResult = null
            if (
                !granted &&
                !shouldShowRequestPermissionRationale(Manifest.permission.POST_NOTIFICATIONS)
            ) {
                startActivity(
                    Intent(Settings.ACTION_APP_NOTIFICATION_SETTINGS).putExtra(
                        Settings.EXTRA_APP_PACKAGE,
                        packageName
                    )
                )
            }
        }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        AppUpdateInstaller(this).register(flutterEngine.dartExecutor.binaryMessenger)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "promoter_kiosk/attendance")
            .setMethodCallHandler { call, result ->
                try {
                    when (call.method) {
                        "start" -> {
                            AttendanceLocationService.start(this, JSONObject(call.arguments as Map<*, *>))
                            result.success(null)
                        }
                        "stop" -> {
                            AttendanceLocationService.stop(this)
                            result.success(null)
                        }
                        "status" -> result.success(AttendanceLocationService.status(this))
                        "isBackgroundRestricted" -> result.success(AttendanceLocationService.isBackgroundRestricted(this))
                        else -> result.notImplemented()
                    }
                } catch (error: Exception) {
                    result.error("ATTENDANCE_SERVICE", error.message, null)
                }
            }
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "promoter_kiosk/notifications")
            .setMethodCallHandler { call, result ->
                if (call.method != "requestAttendanceNotificationPermission") {
                    result.notImplemented()
                } else if (
                    Build.VERSION.SDK_INT < Build.VERSION_CODES.TIRAMISU ||
                    ContextCompat.checkSelfPermission(
                        this,
                        Manifest.permission.POST_NOTIFICATIONS
                    ) == PackageManager.PERMISSION_GRANTED
                ) {
                    result.success(true)
                } else if (notificationPermissionResult != null) {
                    result.error("REQUEST_IN_PROGRESS", "Notification permission request is already open.", null)
                } else {
                    notificationPermissionResult = result
                    notificationPermissionLauncher.launch(Manifest.permission.POST_NOTIFICATIONS)
                }
            }
    }
}
