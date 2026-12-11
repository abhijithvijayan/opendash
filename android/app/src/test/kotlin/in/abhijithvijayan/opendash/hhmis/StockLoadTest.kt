package `in`.abhijithvijayan.opendash.hhmis

import android.content.pm.ApplicationInfo
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class StockLoadTest {
    @Test
    fun aReadThatReturnsGivesItsValue() {
        assertEquals(42, StockLoad.within(name = "t") { 42 })
    }

    @Test
    fun aReadThatThrowsGivesItsOwnException() {
        try {
            StockLoad.within(name = "t") { throw ClassNotFoundException("x") }
            throw AssertionError("no exception")
        } catch (e: ClassNotFoundException) {
            assertEquals("x", e.message)
        }
    }

    @Test
    fun aReadThatBlocksIsGivenUpAtTheDeadline() {
        val started = System.currentTimeMillis()
        try {
            StockLoad.within(ms = 100, name = "t") { Thread.sleep(10_000) }
            throw AssertionError("no timeout")
        } catch (_: StockLoad.Timeout) {
        }
        assertTrue(System.currentTimeMillis() - started < 2000)
    }

    @Test
    fun anOlaUpdateOverTheSystemCopyIsToldApart() {
        val f = StockLoad.originFacts(
            "com.android.hmiserverapp",
            installed = true,
            flags = ApplicationInfo.FLAG_SYSTEM or ApplicationInfo.FLAG_UPDATED_SYSTEM_APP,
            sourceDir = "/data/app/com.android.hmiserverapp-abc==/base.apk",
            cert = null,
        )
        assertEquals(true, f["system"])
        assertEquals(true, f["updated"])
        assertEquals("data", f["dir_root"])
        assertNull(f["signer_sha256"])
        assertEquals(false, f["aosp_test_key"])
    }

    @Test
    fun theSystemImageCopy() {
        val f = StockLoad.originFacts("p", installed = true, flags = ApplicationInfo.FLAG_SYSTEM, sourceDir = "/system/priv-app/HHMIS/HHMIS.apk", cert = byteArrayOf(1, 2))
        assertEquals("system", f["dir_root"])
        assertFalse(f["updated"] as Boolean)
        assertEquals(64, (f["signer_sha256"] as String).length)
    }
}
