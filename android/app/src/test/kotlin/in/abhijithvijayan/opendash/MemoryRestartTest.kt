package `in`.abhijithvijayan.opendash

import org.junit.Assert.assertEquals
import org.junit.Test

class MemoryRestartTest {
    @Test
    fun keepsOnlyThisBootsRestarts() {
        assertEquals(listOf(60_000L, 90_000L), MemoryRestart.thisBoot("11:500000,12:60000,12:90000", 12, 100_000))
    }

    @Test
    fun anEarlierBootsRestartIsDroppedThoughItsTimeIsEarlier() {
        assertEquals(emptyList<Long>(), MemoryRestart.thisBoot("11:40000,11:50000,11:60000", 12, 100_000))
    }

    @Test
    fun entriesWithoutABootAreDropped() {
        assertEquals(emptyList<Long>(), MemoryRestart.thisBoot("40000,50000", 12, 100_000))
        assertEquals(emptyList<Long>(), MemoryRestart.thisBoot("", 12, 100_000))
    }

    @Test
    fun aTimeAheadOfNowIsDropped() {
        assertEquals(listOf(10_000L), MemoryRestart.thisBoot("12:10000,12:200000", 12, 100_000))
    }
}
