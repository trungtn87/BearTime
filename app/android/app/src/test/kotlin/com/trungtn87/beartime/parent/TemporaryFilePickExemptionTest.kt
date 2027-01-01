package com.trungtn87.beartime.parent

import java.io.File
import java.nio.file.Files
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class TemporaryFilePickExemptionTest {
    @Test
    fun exemptsPickerPackageOnlyWithinThreeMinuteElapsedWindow() {
        val exemption = TemporaryFilePickExemption()
        val t0 = 50_000L

        assertNull(exemption.activePackage(t0))
        assertFalse(exemption.isActive(t0))

        exemption.begin("com.android.documentsui", t0)
        assertEquals("com.android.documentsui", exemption.activePackage(t0 + 1_000L))
        assertTrue(exemption.isActive(t0 + 179_999L))
        assertEquals(1L, exemption.remainingMs(t0 + 179_999L))

        // Đúng 3 phút (180_000 ms) -> tự hết hạn.
        assertFalse(exemption.isActive(t0 + 180_000L))
        assertTrue(exemption.hasExpired(t0 + 180_000L))
        assertNull(exemption.activePackage(t0 + 180_000L))
    }

    @Test
    fun endReturnsWhetherExemptionHadAlreadyExpiredAndClearsState() {
        val exemption = TemporaryFilePickExemption()
        val t0 = 10_000L

        exemption.begin("com.google.android.documentsui", t0)
        assertFalse(exemption.end(t0 + 20_000L))
        assertNull(exemption.activePackage(t0 + 20_000L))

        exemption.begin("com.google.android.documentsui", t0 + 30_000L)
        assertTrue(exemption.end(t0 + 30_000L + 180_000L))
        assertNull(exemption.activePackage(t0 + 210_001L))
    }

    @Test
    fun ignoresAndroidResolverPlaceholder() {
        val exemption = TemporaryFilePickExemption()
        exemption.begin("android", 1_000L)
        assertNull(exemption.activePackage(1_500L))
        assertTrue(exemption.isActive(1_500L))
    }

    @Test
    fun cleansUpStalePickedZipFilesWithoutTouchingOtherCacheFiles() {
        val dir = Files.createTempDirectory("beartime_cache_test").toFile()
        try {
            val stale1 = File(dir, "beartime_pick_1001.zip").apply { writeText("old1") }
            val stale2 = File(dir, "beartime_pick_1002.zip").apply { writeText("old2") }
            val keep = File(dir, "beartime_pick_1003.zip").apply { writeText("current") }
            val unrelated = File(dir, "other_file.txt").apply { writeText("keep") }

            ParentMethodHandler.cleanupStalePickedZipFiles(dir, keepFileName = keep.name)

            assertFalse(stale1.exists())
            assertFalse(stale2.exists())
            assertTrue(keep.exists())
            assertTrue(unrelated.exists())
        } finally {
            dir.deleteRecursively()
        }
    }
}
