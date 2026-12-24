package `in`.abhijithvijayan.opendash

import `in`.abhijithvijayan.opendash.island.IslandGesture
import `in`.abhijithvijayan.opendash.island.IslandGesture.Kind
import `in`.abhijithvijayan.opendash.island.IslandScale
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

    @Test fun `hold needs 500 ms inside a tap's reach`() {
        assertTrue(IslandGesture.holdReached(24f, 500))
        assertFalse(IslandGesture.holdReached(12f, 499))
        assertFalse(IslandGesture.holdReached(25f, 600))
        assertTrue(IslandGesture.holdReached(36f, 600, moving = true))
        assertFalse(IslandGesture.holdReached(37f, 600, moving = true))
    }

    @Test fun `the owner's held fingers that wandered 13 to 22 design px are holds (2026-12-24)`() {
        // Travel comes in design px (IslandScale): 1280 px wide at any dpi,
        // 0.12 mm each, so 236 dpi changes nothing.
        val scale = IslandScale.of(1280, 768)
        for ((travelPx, ms) in listOf(13f to 979L, 20f to 530L, 22f to 600L)) {
            assertTrue("$travelPx px, $ms ms", IslandGesture.holdReached(scale.design(travelPx), ms))
        }
        // The same press on the 800x480 panel travels fewer pixels for the same glass.
        assertTrue(IslandGesture.holdReached(IslandScale.of(800, 480).design(13.75f), 979))
    }

    @Test fun `hold reach is never less than a tap's`() {
        for (moving in listOf(false, true)) {
            val reach = IslandGesture.holdTravel(moving)
            assertEquals(Kind.TAP, IslandGesture.classify(0f, 0f, reach, 120, pulls = false, moving = moving))
            assertTrue(IslandGesture.holdReached(reach, IslandGesture.HOLD_MS, moving))
        }
    }

    @Test fun `a press past a tap's time on the island is never a tap`() {
        for (ms in listOf(301L, 530L, 979L, 5000L)) {
            assertFalse(IslandGesture.tapCounts("row", ms))
            assertFalse(IslandGesture.tapCounts("att", ms))
        }
    }

    @Test fun `a slow press with jitter is a tap kind, a fast long drag a pull`() {
        assertEquals(Kind.TAP, IslandGesture.classify(4f, 13f, 13f, 979, pulls = true, moving = false))
        assertEquals(Kind.TAP, IslandGesture.classify(-20f, 6f, 22f, 530, pulls = true, moving = false))
        assertEquals(Kind.PULL_DOWN, IslandGesture.classify(3f, 40f, 40f, 200, pulls = true, moving = false))
        assertEquals(Kind.NONE, IslandGesture.classify(40f, 3f, 40f, 200, pulls = true, moving = false))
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
