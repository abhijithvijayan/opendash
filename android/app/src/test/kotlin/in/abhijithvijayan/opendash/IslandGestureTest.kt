package `in`.abhijithvijayan.opendash

import `in`.abhijithvijayan.opendash.island.IslandGesture
import `in`.abhijithvijayan.opendash.island.IslandGesture.Kind
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class IslandGestureTest {
    @Test fun `a vertical pull of 24 px down is a pull, not a tap`() =
        assertEquals(Kind.PULL_DOWN, IslandGesture.classify(0f, 24f, 24f, 120, pulls = true, moving = false))

    @Test fun `23 px is still a tap`() =
        assertEquals(Kind.TAP, IslandGesture.classify(0f, 23f, 23f, 120, pulls = true, moving = false))

    @Test fun `pull up 30 px`() =
        assertEquals(Kind.PULL_UP, IslandGesture.classify(2f, -30f, 30f, 200, pulls = true, moving = false))

    @Test fun `sideways travel is nothing`() =
        assertEquals(Kind.NONE, IslandGesture.classify(30f, 5f, 30f, 200, pulls = true, moving = false))

    @Test fun `no pulls while the model says moving, and the tap keeps its 36 px tolerance`() {
        assertEquals(Kind.TAP, IslandGesture.classify(0f, 30f, 30f, 120, pulls = false, moving = true))
        assertEquals(Kind.NONE, IslandGesture.classify(0f, 40f, 40f, 120, pulls = false, moving = true))
    }

    @Test fun `hold needs 500 ms inside the 12 px slop`() {
        assertTrue(IslandGesture.holdReached(12f, 500))
        assertFalse(IslandGesture.holdReached(12f, 499))
        assertFalse(IslandGesture.holdReached(13f, 600))
    }

    @Test fun `a model without pulls keeps the legacy drag at 25 px`() {
        assertTrue(IslandGesture.legacyDrag(25f))
        assertFalse(IslandGesture.legacyDrag(24f))
    }

    @Test fun `the stretch never reaches one step`() {
        assertEquals(0f, IslandGesture.stretch(0f, 148f), 0.001f)
        assertTrue(IslandGesture.stretch(1000f, 148f) < 148f)
        assertTrue(IslandGesture.stretch(-1000f, 148f) > -148f)
        assertTrue(IslandGesture.stretch(40f, 148f) in 0f..40f)
    }

    @Test fun `a pull down on the 12 px tab is a pull`() =
        assertEquals(Kind.PULL_DOWN, IslandGesture.classify(0f, 26f, 26f, 150, pulls = true, moving = false))

    @Test fun `a press on the island held past 300 ms is not a tap`() {
        assertTrue(IslandGesture.tapCounts("row", 300))
        assertFalse(IslandGesture.tapCounts("row", 301))
        assertFalse(IslandGesture.tapCounts("att", 450))
    }

    @Test fun `a button still takes a long press`() {
        assertTrue(IslandGesture.tapCounts("hazard", 900))
        assertTrue(IslandGesture.tapCounts("untuck", 900))
    }

    @Test fun `the hold fills over HOLD_MS and stops there`() {
        assertEquals(0f, IslandGesture.holdProgress(0), 0.001f)
        assertEquals(0.5f, IslandGesture.holdProgress(250), 0.001f)
        assertEquals(1f, IslandGesture.holdProgress(500), 0.001f)
        assertEquals(1f, IslandGesture.holdProgress(900), 0.001f)
        assertEquals(0f, IslandGesture.holdProgress(-5), 0.001f)
    }

    @Test fun `a held island grows about 5 percent, never past its window's margin`() {
        assertEquals(1f, IslandGesture.holdScale(0f, 220f, 12f), 0.0001f)
        assertEquals(1.05f, IslandGesture.holdScale(1f, 160f, 12f), 0.0001f)
        // 460 wide with a 12 px margin: 10 px a side at most.
        val s = IslandGesture.holdScale(1f, 460f, 12f)
        assertTrue((s - 1f) * 460f <= 20.001f)
        assertTrue(s > 1.04f)
    }

    @Test fun `the island itself, not its buttons, is what a hold on the move is told about`() {
        assertTrue(IslandGesture.onBody("row"))
        assertTrue(IslandGesture.onBody(null))
        assertFalse(IslandGesture.onBody("hazard"))
    }
}
