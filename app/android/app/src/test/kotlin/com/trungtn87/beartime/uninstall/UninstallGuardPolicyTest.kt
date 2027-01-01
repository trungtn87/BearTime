package com.trungtn87.beartime.uninstall

import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class UninstallGuardPolicyTest {
    private val own = "com.trungtn87.beartime"
    private val adminScreen =
        "com.android.settings.applications.specialaccess.deviceadmin.DeviceAdminAdd"
    private val uninstaller = "com.android.packageinstaller.UninstallerActivity"
    private val protectedState = UninstallGuardPolicy.Snapshot(
        wanted = true,
        adminActive = true,
        pending = false,
        allowedUntilElapsedMs = 0L,
    )

    private fun gate(
        s: UninstallGuardPolicy.Snapshot,
        cls: String?,
        pkg: String? = "com.android.settings",
        now: Long = 500_000L,
    ) = UninstallGuardPolicy.shouldGate(s, pkg, cls, own, now)

    @Test
    fun gatesAdminScreenOnlyWhileProtected() {
        assertTrue(gate(protectedState, adminScreen))
        assertTrue(gate(protectedState, "com.android.settings.DeviceAdminAdd"))
        assertFalse(gate(protectedState, "com.android.settings.SubSettings"))
        assertFalse(gate(protectedState, null))
        // Quyền quản trị còn bật thì gỡ app khác vẫn bình thường.
        assertFalse(gate(protectedState, uninstaller, "com.google.android.packageinstaller"))
        assertFalse(gate(protectedState.copy(wanted = false, pending = true), adminScreen))
    }

    @Test
    fun gatesUninstallerWhenAdminWasRemovedWithoutPin() {
        val stripped = protectedState.copy(adminActive = false)
        assertTrue(gate(stripped, uninstaller, "com.google.android.packageinstaller"))
        // Phụ huynh bật lại quyền thì không bị chặn.
        assertFalse(gate(stripped, adminScreen))
    }

    @Test
    fun pendingRequestGatesAnyScreenExceptBearTimeItself() {
        val pending = protectedState.copy(pending = true)
        assertTrue(gate(pending, "com.vendor.Unknown", "com.vendor.settings"))
        assertFalse(gate(pending, "com.trungtn87.beartime.uninstall.UninstallGateActivity", own))
    }

    @Test
    fun correctPinAllowsTwoMinutesOnly() {
        val allowed = protectedState.copy(pending = true, allowedUntilElapsedMs = 620_000L)
        assertFalse(gate(allowed, adminScreen, now = 500_000L))
        assertFalse(gate(allowed, adminScreen, now = 619_999L))
        assertTrue(gate(allowed, adminScreen, now = 620_000L))
    }
}
