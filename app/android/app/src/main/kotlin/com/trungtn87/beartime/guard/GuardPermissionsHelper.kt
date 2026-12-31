package com.trungtn87.beartime.guard

import android.Manifest
import android.app.Activity
import android.app.AppOpsManager
import android.app.NotificationManager
import android.content.ActivityNotFoundException
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.net.Uri
import android.os.Build
import android.os.PowerManager
import android.os.Process
import android.provider.Settings

/** Kiểm tra và mở trang cài đặt cho 4 quyền hệ thống của BearTime. */
object GuardPermissionsHelper {
    const val REQUEST_CODE_POST_NOTIFICATIONS = 2001

    private const val PREFS_PERMISSIONS = "guard_permissions_meta"
    private const val KEY_ASKED_NOTIFICATIONS = "asked_notifications"

    fun hasUsageStatsPermission(context: Context): Boolean {
        val appOps = context.getSystemService(Context.APP_OPS_SERVICE) as? AppOpsManager
            ?: return false
        val mode = appOps.unsafeCheckOpNoThrow(
            AppOpsManager.OPSTR_GET_USAGE_STATS,
            Process.myUid(),
            context.packageName,
        )
        return mode == AppOpsManager.MODE_ALLOWED
    }

    fun hasOverlayPermission(context: Context): Boolean = Settings.canDrawOverlays(context)

    fun hasNotificationPermission(context: Context): Boolean {
        val nm = context.getSystemService(Context.NOTIFICATION_SERVICE) as? NotificationManager
        val notificationsEnabled = nm?.areNotificationsEnabled() ?: true
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            val granted = context.checkSelfPermission(Manifest.permission.POST_NOTIFICATIONS) ==
                PackageManager.PERMISSION_GRANTED
            return granted && notificationsEnabled
        }
        return notificationsEnabled
    }

    fun hasBatteryOptimizationExemption(context: Context): Boolean {
        val pm = context.getSystemService(Context.POWER_SERVICE) as? PowerManager
            ?: return false
        return pm.isIgnoringBatteryOptimizations(context.packageName)
    }

    fun getPermissionsStatusMap(context: Context): Map<String, Boolean> = mapOf(
        "usageStats" to hasUsageStatsPermission(context),
        "overlay" to hasOverlayPermission(context),
        "notifications" to hasNotificationPermission(context),
        "batteryOptimization" to hasBatteryOptimizationExemption(context),
    )

    fun hasAllPermissions(context: Context): Boolean =
        hasUsageStatsPermission(context) &&
            hasOverlayPermission(context) &&
            hasNotificationPermission(context) &&
            hasBatteryOptimizationExemption(context)

    fun openPermissionSettings(
        context: Context,
        activity: Activity?,
        permission: String,
    ): Boolean {
        val pkg = context.packageName
        val pkgUri = Uri.parse("package:$pkg")

        if (permission == "notifications" &&
            Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU &&
            activity != null &&
            context.checkSelfPermission(Manifest.permission.POST_NOTIFICATIONS) !=
            PackageManager.PERMISSION_GRANTED
        ) {
            val prefs = context.getSharedPreferences(PREFS_PERMISSIONS, Context.MODE_PRIVATE)
            val askedBefore = prefs.getBoolean(KEY_ASKED_NOTIFICATIONS, false)
            val shouldShowRationale = activity.shouldShowRequestPermissionRationale(
                Manifest.permission.POST_NOTIFICATIONS,
            )
            if (!askedBefore || shouldShowRationale) {
                prefs.edit().putBoolean(KEY_ASKED_NOTIFICATIONS, true).apply()
                activity.requestPermissions(
                    arrayOf(Manifest.permission.POST_NOTIFICATIONS),
                    REQUEST_CODE_POST_NOTIFICATIONS,
                )
                return true
            }
        }

        val intents: List<Intent> = when (permission) {
            "usageStats" -> listOf(
                Intent(Settings.ACTION_USAGE_ACCESS_SETTINGS).setData(pkgUri),
                Intent(Settings.ACTION_USAGE_ACCESS_SETTINGS),
            )
            "overlay" -> listOf(
                Intent(Settings.ACTION_MANAGE_OVERLAY_PERMISSION, pkgUri),
                Intent(Settings.ACTION_MANAGE_OVERLAY_PERMISSION),
            )
            "notifications" -> listOf(
                Intent(Settings.ACTION_APP_NOTIFICATION_SETTINGS)
                    .putExtra(Settings.EXTRA_APP_PACKAGE, pkg),
                Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS, pkgUri),
            )
            "batteryOptimization" -> listOf(
                Intent(Settings.ACTION_REQUEST_IGNORE_BATTERY_OPTIMIZATIONS, pkgUri),
                Intent(Settings.ACTION_IGNORE_BATTERY_OPTIMIZATION_SETTINGS),
            )
            "appDetails" -> listOf(
                Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS, pkgUri),
            )
            else -> emptyList()
        }

        for (intent in intents) {
            if (tryStartActivity(context, activity, intent)) {
                return true
            }
        }
        return false
    }

    private fun tryStartActivity(
        context: Context,
        activity: Activity?,
        intent: Intent,
    ): Boolean {
        return try {
            if (activity != null) {
                activity.startActivity(intent)
            } else {
                intent.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                context.startActivity(intent)
            }
            true
        } catch (_: ActivityNotFoundException) {
            false
        } catch (_: SecurityException) {
            false
        }
    }
}
