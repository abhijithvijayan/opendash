package `in`.abhijithvijayan.opendash

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Test

class FrontAppTest {
    @Before fun reset() = FrontApp.resetForTest()

    private fun read(now: Long, vararg resumed: String): String {
        val (_, gap) = FrontApp.from(now)
        FrontApp.take(now, gap, resumed.toList())
        return FrontApp.front
    }

    @Test fun `reads a second apart keep the last app brought forward`() {
        assertEquals("browser", read(100_000, "browser"))
        assertEquals("browser", read(101_000))
        assertEquals("maps", read(102_000, "maps"))
    }

    @Test fun `the next read starts where the last ended`() {
        read(100_000, "browser")
        assertEquals(100_000L to false, FrontApp.from(101_000))
    }

    // The owner's scooter, 2026-12-21: the browser was left at 21:47, a
    // music app opened at 22:05 and was taken for the browser.
    @Test fun `after a gap longer than the window the old answer is forgotten`() {
        read(100_000, "browser")
        val later = 100_000 + 18 * 60_000L
        assertEquals((later - FrontApp.WINDOW_MS) to true, FrontApp.from(later))
        assertEquals("", read(later))
        assertEquals("music", read(later + 1_000, "music"))
    }

    @Test fun `a clock set back or forward is a gap too`() {
        read(100_000, "browser")
        assertTrue(FrontApp.from(50_000).second)
        assertEquals("", read(50_000))
    }

    @Test fun `an app OpenDash opens over another is not read as the one under it`() {
        read(100_000, "browser")
        FrontApp.opened(100_500)
        assertEquals(100_500L to false, FrontApp.from(100_900))
        assertEquals("", read(101_000))
        assertEquals("maps", read(102_000, "maps"))
    }

    @Test fun `take says whether the answer changed`() {
        assertTrue(FrontApp.take(100_000, false, listOf("a")))
        assertFalse(FrontApp.take(101_000, false, emptyList()))
        assertFalse(FrontApp.take(102_000, false, listOf("a")))
        assertTrue(FrontApp.take(103_000, false, listOf("b")))
    }
}
