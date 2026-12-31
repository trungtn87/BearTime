package com.trungtn87.beartime.guard

import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class ExemptPackagesPolicyTest {
    @Test
    fun exemptSetContainsOnlyDefaultLauncherDefaultAndSystemDialerAndSystemPackages() {
        val exempt = ExemptPackagesPolicy.buildExemptPackages(
            ownPackage = "com.trungtn87.beartime",
            defaultLauncherPackage = "com.vendor.launcher",
            defaultDialerPackage = "com.vendor.dialer",
            systemDialerPackage = "com.vendor.systemdialer",
            settingsPackage = "com.android.settings",
            installedFamilyLinkPackages = setOf("com.google.android.apps.kidsmanagement.child"),
        )

        assertTrue(ExemptPackagesPolicy.isExempt("com.trungtn87.beartime", exempt))
        assertTrue(ExemptPackagesPolicy.isExempt("com.vendor.launcher", exempt))
        assertTrue(ExemptPackagesPolicy.isExempt("com.vendor.dialer", exempt))
        assertTrue(ExemptPackagesPolicy.isExempt("com.vendor.systemdialer", exempt))
        assertTrue(ExemptPackagesPolicy.isExempt("com.android.server.telecom", exempt))
        assertTrue(ExemptPackagesPolicy.isExempt("com.android.phone", exempt))
        assertTrue(ExemptPackagesPolicy.isExempt("com.android.incallui", exempt))
        assertTrue(ExemptPackagesPolicy.isExempt("com.android.settings", exempt))
        assertTrue(ExemptPackagesPolicy.isExempt("com.android.systemui", exempt))
        assertTrue(ExemptPackagesPolicy.isExempt("com.google.android.permissioncontroller", exempt))
        assertTrue(
            ExemptPackagesPolicy.isExempt("com.google.android.apps.kidsmanagement.child", exempt),
        )

        assertFalse(ExemptPackagesPolicy.isExempt("android", exempt))
        assertFalse(ExemptPackagesPolicy.isExempt("com.thirdparty.launcher", exempt))
        assertFalse(ExemptPackagesPolicy.isExempt("com.thirdparty.voip", exempt))
        assertFalse(ExemptPackagesPolicy.isExempt("com.google.android.apps.kidsmanagement", exempt))
        assertFalse(ExemptPackagesPolicy.isExempt("com.google.android.youtube", exempt))
        assertFalse(ExemptPackagesPolicy.isExempt("com.roblox.client", exempt))
    }

    @Test
    fun ignoresAndroidResolverPlaceholderWhenResolvingDefaultLauncher() {
        val exempt = ExemptPackagesPolicy.buildExemptPackages(
            ownPackage = "com.trungtn87.beartime",
            defaultLauncherPackage = "android",
            defaultDialerPackage = null,
            systemDialerPackage = null,
            settingsPackage = null,
            installedFamilyLinkPackages = emptySet(),
        )

        assertFalse(ExemptPackagesPolicy.isExempt("android", exempt))
        assertTrue(ExemptPackagesPolicy.isExempt("com.trungtn87.beartime", exempt))
        assertTrue(ExemptPackagesPolicy.isExempt("com.android.settings", exempt))
    }

    @Test
    fun detectsFamilyLinkLockScreenPackagesAndSupervisionActivities() {
        assertTrue(
            ExemptPackagesPolicy.isFamilyLinkLockScreen(
                "com.google.android.apps.kidsmanagement",
                null,
            ),
        )
        assertTrue(
            ExemptPackagesPolicy.isFamilyLinkLockScreen(
                "com.google.android.apps.kidsmanagement.child",
                "com.google.android.apps.kidsmanagement.child.LockActivity",
            ),
        )
        assertTrue(
            ExemptPackagesPolicy.isFamilyLinkLockScreen(
                "com.google.android.gms",
                "com.google.android.gms.kids.LockScreenActivity",
            ),
        )
        assertFalse(
            ExemptPackagesPolicy.isFamilyLinkLockScreen(
                "com.google.android.gms",
                "com.google.android.gms.auth.AccountPickerActivity",
            ),
        )
        assertFalse(
            ExemptPackagesPolicy.isFamilyLinkLockScreen(
                "com.google.android.youtube",
                "com.google.android.youtube.HomeActivity",
            ),
        )
    }
}
