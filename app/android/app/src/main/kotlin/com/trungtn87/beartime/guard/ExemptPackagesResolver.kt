package com.trungtn87.beartime.guard

import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.os.Build
import android.os.SystemClock
import android.provider.Settings
import android.telecom.TelecomManager

/**
 * Truy vấn động danh sách ứng dụng miễn trừ từ hệ thống Android (không ghi cứng launcher hay
 * ứng dụng gọi điện).
 */
class ExemptPackagesResolver(private val context: Context) {
    private var cachedPackages: Set<String>? = null
    private var lastRefreshElapsedMs: Long = 0L

    @Synchronized
    fun getExemptPackages(forceRefresh: Boolean = false): Set<String> {
        val now = SystemClock.elapsedRealtime()
        val current = cachedPackages
        if (!forceRefresh && current != null && now - lastRefreshElapsedMs < CACHE_TTL_MS) {
            return current
        }

        val resolved = resolveFromSystem()
        cachedPackages = resolved
        lastRefreshElapsedMs = now
        return resolved
    }

    private fun resolveFromSystem(): Set<String> {
        val pm = context.packageManager

        val launchers = linkedSetOf<String>()
        val homeIntent = Intent(Intent.ACTION_MAIN).addCategory(Intent.CATEGORY_HOME)
        resolveActivityPackage(pm, homeIntent)?.let(launchers::add)
        queryActivityPackages(pm, homeIntent).forEach(launchers::add)

        val dialers = linkedSetOf<String>()
        val telecom = context.getSystemService(Context.TELECOM_SERVICE) as? TelecomManager
        telecom?.defaultDialerPackage?.let(dialers::add)
        telecom?.systemDialerPackage?.let(dialers::add)
        resolveActivityPackage(pm, Intent(Intent.ACTION_DIAL))?.let(dialers::add)
        queryActivityPackages(pm, Intent(Intent.ACTION_DIAL)).forEach(dialers::add)
        queryActivityPackages(pm, Intent(Intent.ACTION_CALL_EMERGENCY)).forEach(dialers::add)
        queryServicePackages(pm, Intent("android.telecom.InCallService")).forEach(dialers::add)

        val settings = linkedSetOf<String>()
        resolveActivityPackage(pm, Intent(Settings.ACTION_SETTINGS))?.let(settings::add)

        val permissionControllers = linkedSetOf<String>()
        try {
            pm.permissionControllerPackageName
                .takeIf { it.isNotBlank() }
                ?.let(permissionControllers::add)
        } catch (_: RuntimeException) {
            // Giữ fallback chuẩn trong ExemptPackagesPolicy.
        }

        val installedFamilyLink = ExemptPackagesPolicy.FAMILY_LINK_PACKAGES
            .filter { isPackageInstalled(pm, it) }
            .toSet()

        return ExemptPackagesPolicy.buildExemptPackages(
            ownPackage = context.packageName,
            launcherPackages = launchers,
            dialerAndCallPackages = dialers,
            settingsPackages = settings,
            permissionControllerPackages = permissionControllers,
            installedFamilyLinkPackages = installedFamilyLink,
        )
    }

    private fun resolveActivityPackage(pm: PackageManager, intent: Intent): String? {
        return try {
            val info = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                pm.resolveActivity(
                    intent,
                    PackageManager.ResolveInfoFlags.of(PackageManager.MATCH_DEFAULT_ONLY.toLong()),
                )
            } else {
                @Suppress("DEPRECATION")
                pm.resolveActivity(intent, PackageManager.MATCH_DEFAULT_ONLY)
            }
            info?.activityInfo?.packageName
        } catch (_: RuntimeException) {
            null
        }
    }

    private fun queryActivityPackages(pm: PackageManager, intent: Intent): List<String> {
        return try {
            val infos = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                pm.queryIntentActivities(
                    intent,
                    PackageManager.ResolveInfoFlags.of(PackageManager.MATCH_DEFAULT_ONLY.toLong()),
                )
            } else {
                @Suppress("DEPRECATION")
                pm.queryIntentActivities(intent, PackageManager.MATCH_DEFAULT_ONLY)
            }
            infos.mapNotNull { it.activityInfo?.packageName }
        } catch (_: RuntimeException) {
            emptyList()
        }
    }

    private fun queryServicePackages(pm: PackageManager, intent: Intent): List<String> {
        return try {
            val infos = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                pm.queryIntentServices(intent, PackageManager.ResolveInfoFlags.of(0L))
            } else {
                @Suppress("DEPRECATION")
                pm.queryIntentServices(intent, 0)
            }
            infos.mapNotNull { it.serviceInfo?.packageName }
        } catch (_: RuntimeException) {
            emptyList()
        }
    }

    private fun isPackageInstalled(pm: PackageManager, packageName: String): Boolean {
        return try {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                pm.getPackageInfo(packageName, PackageManager.PackageInfoFlags.of(0L))
            } else {
                @Suppress("DEPRECATION")
                pm.getPackageInfo(packageName, 0)
            }
            true
        } catch (_: PackageManager.NameNotFoundException) {
            false
        } catch (_: RuntimeException) {
            false
        }
    }

    companion object {
        private const val CACHE_TTL_MS = 60_000L
    }
}
