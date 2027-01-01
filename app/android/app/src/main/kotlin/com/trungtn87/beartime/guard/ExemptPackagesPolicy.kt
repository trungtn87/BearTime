package com.trungtn87.beartime.guard

/**
 * Quy tắc miễn trừ (không trừ giờ, không khóa).
 *
 * Chỉ miễn trừ launcher mặc định, ứng dụng gọi điện mặc định, ứng dụng gọi điện hệ thống,
 * các gói telecom/Cài đặt/SystemUI/trình cấp quyền hệ thống và Family Link nếu có trên máy.
 * Mọi ứng dụng khác đều bị tính giờ.
 */
object ExemptPackagesPolicy {
    val FAMILY_LINK_PACKAGES: Set<String> = setOf(
        "com.google.android.apps.kidsmanagement",
        "com.google.android.apps.kidsmanagement.child",
    )

    const val SYSTEM_SETTINGS_FALLBACK = "com.android.settings"
    const val SYSTEM_UI_PACKAGE = "com.android.systemui"
    const val GMS_PACKAGE = "com.google.android.gms"

    val SYSTEM_TELECOM_PACKAGES: Set<String> = setOf(
        "com.android.server.telecom",
        "com.android.phone",
        "com.android.incallui",
    )

    val PERMISSION_CONTROLLER_PACKAGES: Set<String> = setOf(
        "com.android.permissioncontroller",
        "com.google.android.permissioncontroller",
        "com.android.packageinstaller",
        "com.google.android.packageinstaller",
    )

    private val GMS_SUPERVISION_CLASS_MARKERS = listOf(
        ".kids.",
        "supervision",
        "familylink",
        "lockscreen",
        "downtime",
        "bedtime",
        "timelimit",
    )

    fun buildExemptPackages(
        ownPackage: String,
        defaultLauncherPackage: String?,
        defaultDialerPackage: String?,
        systemDialerPackage: String?,
        settingsPackage: String?,
        installedFamilyLinkPackages: Set<String>,
    ): Set<String> {
        val result = linkedSetOf<String>()
        fun addFiltered(pkg: String?) {
            if (!pkg.isNullOrBlank() && pkg != "android") {
                result.add(pkg)
            }
        }

        addFiltered(ownPackage)
        addFiltered(defaultLauncherPackage)
        addFiltered(defaultDialerPackage)
        addFiltered(systemDialerPackage)
        SYSTEM_TELECOM_PACKAGES.forEach(::addFiltered)
        addFiltered(settingsPackage)
        addFiltered(SYSTEM_SETTINGS_FALLBACK)
        addFiltered(SYSTEM_UI_PACKAGE)
        PERMISSION_CONTROLLER_PACKAGES.forEach(::addFiltered)
        installedFamilyLinkPackages
            .filter { it in FAMILY_LINK_PACKAGES }
            .forEach(::addFiltered)

        return result
    }

    fun isExempt(packageName: String?, exemptPackages: Set<String>): Boolean {
        if (packageName.isNullOrBlank()) return false
        return packageName in exemptPackages
    }

    /**
     * Nhận diện màn hình khóa của Google Family Link (kể cả khi chạy qua thành phần giám sát
     * bên trong Google Play Services) để không trừ phút và không đè overlay lên trên.
     */
    fun isFamilyLinkLockScreen(packageName: String?, className: String?): Boolean {
        if (packageName.isNullOrBlank()) return false
        if (packageName in FAMILY_LINK_PACKAGES) return true
        if (packageName == GMS_PACKAGE && !className.isNullOrBlank()) {
            val lower = className.lowercase()
            return GMS_SUPERVISION_CLASS_MARKERS.any { lower.contains(it) }
        }
        return false
    }
}
