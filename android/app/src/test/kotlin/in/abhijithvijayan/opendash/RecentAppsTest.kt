package `in`.abhijithvijayan.opendash

import org.junit.Assert.assertEquals
import org.junit.Test

class RecentAppsTest {
    @Test fun `newest first, one entry per package`() = assertEquals(
        listOf("b" to 30L, "a" to 20L),
        RecentApps.fold(listOf("a" to 10L, "b" to 15L, "a" to 20L, "b" to 30L)),
    )
}
