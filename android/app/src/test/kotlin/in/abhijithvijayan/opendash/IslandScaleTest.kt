package `in`.abhijithvijayan.opendash

import `in`.abhijithvijayan.opendash.island.IslandRow
import `in`.abhijithvijayan.opendash.island.IslandScale
import `in`.abhijithvijayan.opendash.island.IslandTab
import `in`.abhijithvijayan.opendash.island.IslandWindow
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test

/// Both panels are 7 inch 5:3, so the island must cover the same share of
/// either: a design pixel is 0.12 mm on each.
class IslandScaleTest {
    private val gen1 = IslandScale.of(1280, 768)
    private val small = IslandScale.of(800, 480)

    @Test
    fun `the factor is the long side over 1280`() {
        assertEquals(1f, gen1.f)
        assertEquals(0.625f, small.f)
        assertEquals(0.625f, IslandScale.of(480, 800).f)
    }

    @Test
    fun `Gen 1 is drawn exactly as before`() {
        for (d in listOf(4f, 12f, 72f, 460.7f, 680f, 292f)) assertEquals(d.toInt(), gen1.px(d))
        // The open panel and the resting island, window and all.
        assertEquals(704 to 316, gen1.window(IslandWindow.W_EXPANDED, IslandWindow.ROW + IslandWindow.H_EXPANDED, 0, 0, IslandWindow.M, IslandWindow.GAP))
        assertEquals(484 to 96, gen1.window(IslandRow.MIN, IslandWindow.ROW, 0, 0, IslandWindow.M, IslandWindow.GAP))
        assertEquals(484 to 96 + 4 + 64, gen1.window(IslandRow.MIN, IslandWindow.ROW, 460, 64, IslandWindow.M, IslandWindow.GAP))
    }

    @Test
    fun `an 800x480 panel gets the same share of its screen`() {
        val (w, h) = small.window(IslandWindow.W_EXPANDED, IslandWindow.ROW + IslandWindow.H_EXPANDED, 0, 0, IslandWindow.M, IslandWindow.GAP)
        assertEquals(440, w)
        assertEquals(197, h)
        assertEquals(704f / 1280f, w / 800f, 0.002f)
        assertEquals(316f / 768f, h / 480f, 0.003f)
        assertEquals(31, small.px(50f))
        assertEquals(12.5f, small.pxf(20f))
    }

    @Test
    fun `a row hung under the island is never clipped by rounding`() {
        // The helper's row, measured in the panel's pixels at 0.625.
        val rowW = small.px(IslandRow.MIN) + 1
        val rowH = 41
        val (w, h) = small.window(IslandRow.MIN, IslandWindow.ROW, rowW, rowH, IslandWindow.M, IslandWindow.GAP)
        assertTrue(w >= rowW + 2 * small.px(IslandWindow.M))
        assertTrue(h >= small.px(IslandWindow.ROW + IslandWindow.GAP) + rowH + 2 * small.px(IslandWindow.M))
    }

    @Test
    fun `the tucked tab's band is touched over DashTouch primary`() {
        assertTrue(IslandTab.BAND_DEPTH >= 88)
        assertTrue(IslandTab.BAND_WIDTH >= IslandScale.TOUCH_MIN)
        assertTrue(IslandTab.BAND_WIDTH >= IslandTab.WIDTH)
        // The same 10.5 mm on the small panel.
        assertEquals(88 * 0.625f, small.pxf(IslandTab.BAND_DEPTH.toFloat()))
        // The tucked window is the band, as IslandWindow sizes it.
        val tuckedW = IslandTab.BAND_WIDTH - 2 * IslandWindow.M
        val tuckedH = IslandTab.BAND_DEPTH - 2 * IslandWindow.M
        assertEquals(168 to 88, gen1.window(tuckedW, tuckedH, 0, 0, IslandWindow.M, IslandWindow.GAP))
        assertEquals(105 to 55, small.window(tuckedW, tuckedH, 0, 0, IslandWindow.M, IslandWindow.GAP))
    }
}
