package `in`.abhijithvijayan.opendash

import `in`.abhijithvijayan.opendash.island.IslandModel
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertSame
import org.junit.Test

class IslandModelTest {
    @Test fun `Dart's deadline is moved onto uptime and its clock reading dropped`() {
        val m = IslandModel.onUptime(mapOf("state" to "panel", "ends_at" to 12_000, "ends_ms" to 8000, "now" to 10_000), 500_000L)
        assertEquals(502_000L, m["ends_at"])
        assertEquals(8000, m["ends_ms"])
        assertFalse(m.containsKey("now"))
    }

    @Test fun `a model without a countdown is left as it is`() {
        val m = mapOf<String, Any?>("state" to "compact")
        assertSame(m, IslandModel.onUptime(m, 1L))
    }

    @Test fun `a deadline without Dart's clock is no countdown`() {
        assertFalse(IslandModel.onUptime(mapOf("ends_at" to 5), 1L).containsKey("ends_at"))
    }
}
