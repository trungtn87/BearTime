package com.trungtn87.beartime.guard

import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.os.Build
import android.os.SystemClock
import android.provider.Settings
import android.telecom.TelecomManager

/**
 * Truy vấn động danh sách ứng dụng miễn trừ từ hệ thống Android bằng các API công khai:
 * chỉ lấy launcher mặc định, ứng dụng gọi điện mặc định, ứng dụng gọi điện hệ thống,
 * ứng dụng Cài đặt mặc định và các gói Family Link đang cài trên máy.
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

        val homeIntent = Intent(Intent.ACTION_MAIN).addCategory(Intent.CATEGORY_HOME)
        val defaultLauncher = resolveActivityPackage(pm, homeIntent)

        val telecom = context.getSystemService(Context.TELECOM_SERVICE) as? TelecomManager
        val defaultDialer = telecom?.defaultDialerPackage
            ?: resolveActivityPackage(pm, Intent(Intent.ACTION_DIAL))
        val systemDialer = telecom?.systemDialerPackage

        val settingsPackage = resolveActivityPackage(pm, Intent(Settings.ACTION_SETTINGS))

        val installedFamilyLink = ExemptPackagesPolicy.FAMILY_LINK_PACKAGES
            .filter { isPackageInstalled(pm, it) }
            .toSet()

        return ExemptPackagesPolicy.buildExemptPackages(
            ownPackage = context.packageName,
            defaultLauncherPackage = defaultLauncher,
            defaultDialerPackage = defaultDialer,
            systemDialerPackage = systemDialer,
            settingsPackage = settingsPackage,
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
