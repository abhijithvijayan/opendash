package `in`.abhijithvijayan.opendash.hhmis

import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class HhmisCallbackTest {
    @Test
    fun profileDetailParcelsAreNeverReadForTheLog() {
        assertFalse(HhmisCallback.logsPayload(4))
        assertFalse(HhmisCallback.logsPayload(5))
    }

    @Test
    fun aCodeWithNoKnownLayoutIsStillSampled() {
        assertTrue(HhmisCallback.logsPayload(7))
        assertTrue(HhmisCallback.logsPayload(21))
    }
}
