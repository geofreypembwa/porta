package com.brisk.porta

import android.app.Activity
import android.content.ActivityNotFoundException
import android.content.Intent
import android.net.ConnectivityManager
import android.net.Uri
import android.os.Build
import android.provider.Settings
import androidx.core.content.FileProvider
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel
import java.io.File

/// Installing a downloaded update. PORTA only hands the file to Android's own
/// installer: Android refuses it unless it is signed with the same key as the
/// installed app, asks the person, and keeps the app's data.
class UpdateSupport(private val activity: Activity, messenger: BinaryMessenger) {
    private val channel = MethodChannel(messenger, "porta/updater")

    init {
        channel.setMethodCallHandler { call, result ->
            try {
                when (call.method) {
                    "installedApk" -> result.success(activity.applicationInfo.sourceDir)
                    "canInstall" -> result.success(
                        Build.VERSION.SDK_INT < 26 || activity.packageManager.canRequestPackageInstalls(),
                    )
                    "metered" -> result.success(
                        activity.getSystemService(ConnectivityManager::class.java)
                            ?.isActiveNetworkMetered ?: true,
                    )
                    "openInstallSettings" -> {
                        openInstallSettings()
                        result.success(null)
                    }
                    "install" -> {
                        install(requireNotNull(call.argument<String>("path")))
                        result.success(null)
                    }
                    else -> result.notImplemented()
                }
            } catch (error: ActivityNotFoundException) {
                result.error("unavailable", "Android could not open that screen.", null)
            } catch (error: IllegalArgumentException) {
                result.error("refused", "That file is not a downloaded update.", null)
            }
        }
    }

    fun dispose() = channel.setMethodCallHandler(null)

    private fun openInstallSettings() {
        val intent = if (Build.VERSION.SDK_INT >= 26) {
            Intent(Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES, Uri.parse("package:${activity.packageName}"))
        } else {
            Intent(Settings.ACTION_SECURITY_SETTINGS)
        }
        activity.startActivity(intent)
    }

    private fun install(path: String) {
        val file = File(path).canonicalFile
        val updates = File(activity.cacheDir, "updates").canonicalFile
        require(file.parentFile == updates && file.name.endsWith(".apk") && file.isFile)
        val uri = FileProvider.getUriForFile(activity, "${activity.packageName}.shares", file)
        activity.startActivity(
            Intent(Intent.ACTION_VIEW)
                .setDataAndType(uri, "application/vnd.android.package-archive")
                .addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION),
        )
    }
}
