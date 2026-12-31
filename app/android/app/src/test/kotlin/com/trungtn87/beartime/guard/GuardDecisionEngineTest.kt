package com.trungtn87.beartime.guard

import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class GuardDecisionEngineTest {
    private val exempt = ExemptPackagesPolicy.buildExemptPackages(
        ownPackage = "com.trungtn87.beartime",
        launcherPackages = setOf("com.vendor.launcher"),
        dialerAndCallPackages = setOf("com.vendor.dialer"),
        settingsPackages = setOf("com.android.settings"),
        permissionControllerPackages = setOf("com.google.android.permissioncontroller"),
        installedFamilyLinkPackages = setOf("com.google.android.apps.kidsmanagement.child"),
    )

    private fun state(remaining: Int, forceLocked: Boolean = false) = GuardState(
        remainingSeconds = remaining,
        earnedTodaySeconds = 300,
        usedTodaySeconds = 0,
        isForceLocked = forceLocked,
        lastResetDate = "2026-12-31",
    )

    @Test
    fun deductsOnNonExemptAppWhenScreenOnUnlockedAndHasMinutes() {
        val decision = GuardDecisionEngine.evaluate(
            state = state(remaining = 120),
            env = TickEnvironment(
                screenOn = true,
                keyguardLocked = false,
                inPhoneCall = false,
                foregroundPackage = "com.google.android.youtube",
                foregroundClassName = "WatchActivity",
                exemptPackages = exempt,
            ),
        )

        assertTrue(decision.shouldDeduct)
        assertFalse(decision.shouldShowOverlay)
    }

    @Test
    fun locksNonExemptAppWhenWalletZeroOrForceLocked() {
        val env = TickEnvironment(
            screenOn = true,
            keyguardLocked = false,
            inPhoneCall = false,
            foregroundPackage = "com.roblox.client",
            foregroundClassName = null,
            exemptPackages = exempt,
        )

        val emptyWallet = GuardDecisionEngine.evaluate(state(remaining = 0), env)
        assertFalse(emptyWallet.shouldDeduct)
        assertTrue(emptyWallet.shouldShowOverlay)

        val forceLocked = GuardDecisionEngine.evaluate(
            state(remaining = 600, forceLocked = true),
            env,
        )
        assertFalse(forceLocked.shouldDeduct)
        assertTrue(forceLocked.shouldShowOverlay)
    }

    @Test
    fun neverDeductsOrOverlaysDuringScreenOffKeyguardPhoneCallOrFamilyLinkLock() {
        val empty = state(remaining = 0, forceLocked = true)
        val positive = state(remaining = 120)

        val screenOff = TickEnvironment(
            screenOn = false,
            keyguardLocked = false,
            inPhoneCall = false,
            foregroundPackage = "com.google.android.youtube",
            foregroundClassName = null,
            exemptPackages = exempt,
        )
        assertFalse(GuardDecisionEngine.evaluate(positive, screenOff).shouldDeduct)
        assertFalse(GuardDecisionEngine.evaluate(empty, screenOff).shouldShowOverlay)

        val keyguard = screenOff.copy(screenOn = true, keyguardLocked = true)
        assertFalse(GuardDecisionEngine.evaluate(positive, keyguard).shouldDeduct)
        assertFalse(GuardDecisionEngine.evaluate(empty, keyguard).shouldShowOverlay)

        val inCall = screenOff.copy(screenOn = true, inPhoneCall = true)
        assertFalse(GuardDecisionEngine.evaluate(positive, inCall).shouldDeduct)
        assertFalse(GuardDecisionEngine.evaluate(empty, inCall).shouldShowOverlay)

        val familyLinkLock = TickEnvironment(
            screenOn = true,
            keyguardLocked = false,
            inPhoneCall = false,
            foregroundPackage = "com.google.android.gms",
            foregroundClassName = "com.google.android.gms.kids.LockScreenActivity",
            exemptPackages = exempt,
        )
        assertFalse(GuardDecisionEngine.evaluate(positive, familyLinkLock).shouldDeduct)
        assertFalse(GuardDecisionEngine.evaluate(empty, familyLinkLock).shouldShowOverlay)
    }

    @Test
    fun exemptAppsNeverDeductOrLock() {
        val empty = state(remaining = 0, forceLocked = true)
        val positive = state(remaining = 120)

        for (pkg in listOf(
            "com.trungtn87.beartime",
            "com.vendor.launcher",
            "com.vendor.dialer",
            "com.android.settings",
            "com.android.systemui",
        )) {
            val env = TickEnvironment(
                screenOn = true,
                keyguardLocked = false,
                inPhoneCall = false,
                foregroundPackage = pkg,
                foregroundClassName = null,
                exemptPackages = exempt,
            )
            assertFalse(GuardDecisionEngine.evaluate(positive, env).shouldDeduct)
            assertFalse(GuardDecisionEngine.evaluate(empty, env).shouldShowOverlay)
        }
    }
}
