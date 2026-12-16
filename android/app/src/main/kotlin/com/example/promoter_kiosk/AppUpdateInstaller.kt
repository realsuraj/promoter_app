package com.example.promoter_kiosk

import android.app.Activity
import android.content.Context
import android.content.Intent
import android.content.pm.PackageInfo
import android.net.Uri
import android.os.Build
import android.provider.Settings
import androidx.core.content.FileProvider
import androidx.core.content.pm.PackageInfoCompat
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel
import java.io.File

class AppUpdateFileProvider : FileProvider()

internal class AppUpdateInstaller(private val activity: Activity) {
    private val packages = activity.packageManager
    private val packageName = activity.packageName

    fun register(messenger: BinaryMessenger) {
        MethodChannel(messenger, "promoter_kiosk/app_updates").setMethodCallHandler { call, result ->
            try {
                when (call.method) {
                    "installedVersion" -> {
                        val info = installedPackage()
                        result.success(mapOf(
                            "version" to info.versionName,
                            "build" to PackageInfoCompat.getLongVersionCode(info).toString()
                        ))
                    }
                    "installedApkPath" -> result.success(activity.applicationInfo.sourceDir)
                    "takeInstalledUpdate" -> result.success(takeInstalledUpdate())
                    "prepareInstall" -> result.success(prepareInstall())
                    "canInstall" -> result.success(canInstall())
                    "install" -> {
                        install((call.arguments as Number).toLong())
                        result.success(null)
                    }
                    else -> result.notImplemented()
                }
            } catch (error: Exception) {
                result.error("APP_UPDATE", error.message, null)
            }
        }
    }

    @Suppress("DEPRECATION")
    private fun installedPackage(): PackageInfo = packages.getPackageInfo(packageName, 0)

    private fun installedBuild(): Long = PackageInfoCompat.getLongVersionCode(installedPackage())

    private fun takeInstalledUpdate(): String? {
        val installed = installedPackage()
        val build = PackageInfoCompat.getLongVersionCode(installed)
        val preferences = activity.getSharedPreferences("app_updates", Context.MODE_PRIVATE)
        val previous = preferences.getLong("lastLaunchBuild", 0)
        if (previous == build) return null
        preferences.edit().putLong("lastLaunchBuild", build).apply()
        return installed.versionName?.takeIf {
            if (previous == 0L) installed.lastUpdateTime > installed.firstInstallTime else build > previous
        }
    }

    private fun canInstall(): Boolean =
        Build.VERSION.SDK_INT < Build.VERSION_CODES.O || packages.canRequestPackageInstalls()

    private fun prepareInstall(): Boolean {
        if (canInstall()) return true
        activity.startActivity(
            Intent(Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES, Uri.fromParts("package", packageName, null))
        )
        return false
    }

    @Suppress("DEPRECATION")
    private fun install(expectedBuild: Long) {
        check(canInstall()) { "App installation permission is required" }
        val apk = File(activity.cacheDir, "updates/Promoter-Presence.apk")
        val archive = packages.getPackageArchiveInfo(apk.absolutePath, 0)
        require(archive != null && archive.packageName == packageName &&
            PackageInfoCompat.getLongVersionCode(archive) == expectedBuild &&
            expectedBuild > installedBuild()) { "APK package or version does not match the update" }

        // Android's package installer verifies the signing identity against the installed app.
        val uri = FileProvider.getUriForFile(activity, "$packageName.app_updates", apk)
        activity.startActivity(
            Intent(Intent.ACTION_INSTALL_PACKAGE)
                .setDataAndType(uri, "application/vnd.android.package-archive")
                .addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
        )
    }
}
