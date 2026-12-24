package `in`.abhijithvijayan.opendash

import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class DisplayCutTest {
    private val off = mapOf<String, Any?>("BOOL_HEAD_UNIT_POWER_FLAG" to false)

    @Test
    fun theFlagTurningFalseCutsTheDisplay() {
        assertTrue(displayCut(true, off))
    }

    @Test
    fun aFirstFalseCutsTheDisplay() {
        assertTrue(displayCut(null, off))
    }

    @Test
    fun aRepeatedFalseIsNotANewCut() {
        assertFalse(displayCut(false, off))
    }

    @Test
    fun batchesWithoutTheFlagOrWithTrueCutNothing() {
        assertFalse(displayCut(true, mapOf("INT_VEHICLE_RANGE" to 80)))
        assertFalse(displayCut(false, mapOf("BOOL_HEAD_UNIT_POWER_FLAG" to true)))
    }
}
