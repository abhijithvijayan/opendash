package `in`.abhijithvijayan.opendash.island

import android.graphics.Color
import android.graphics.drawable.GradientDrawable

/// Same handle over Diagnostics, external apps and Helper's standalone
/// navigation. Design pixels. As on a phone, the pill sits a little in from
/// the edge it is tucked to, and the whole band from that edge to past the
/// pill takes the finger: a finger aimed at a thin pill lands beside it.
object IslandTab {
    const val WIDTH = 120
    const val HEIGHT = 8

    /// From the band's outer edge to the pill.
    const val INSET = 10

    /// The pill and 24 either side.
    const val BAND_WIDTH = 168

    /// `DashTouch.primary`: the only way back after 5 s idle.
    const val BAND_DEPTH = 88

    data class Box(val left: Float, val top: Float, val right: Float, val bottom: Float)

    private fun bottom(snap: String) = snap.getOrNull(0) == 'b'

    /// From a side edge to the island beside it.
    const val EDGE = 16

    /// The left of an island [islandW] wide on a [screenW] wide area for
    /// [snap]: against the side it is snapped to, else centred.
    fun islandLeft(screenW: Float, snap: String, islandW: Float): Float = when (snap.getOrNull(1)) {
        'l' -> EDGE.toFloat()
        'r' -> screenW - EDGE - islandW
        else -> (screenW - islandW) / 2f
    }

    /// The band on a [screenW] x [screenH] area for [snap], under the
    /// middle of the closed island [islandW] wide that it stands for.
    /// [statusTop]: how far down the area the status bar reaches where it
    /// shows over the app (0 where it is hidden), so the band never takes
    /// Android's own pull for the notification shade.
    fun band(screenW: Float, screenH: Float, snap: String, statusTop: Float, islandW: Float = IslandRow.MIN): Box {
        // In the corner it stood for an island beside it, which then grew
        // sideways out of it: "the bar moving from left or right" (owner,
        // 2026-12-06). Under its middle, the island grows out of it in place.
        val middle = islandLeft(screenW, snap, islandW) + islandW / 2f
        val left = (middle - BAND_WIDTH / 2f).coerceIn(0f, maxOf(0f, screenW - BAND_WIDTH))
        val top = if (bottom(snap)) screenH - BAND_DEPTH else statusTop
        return Box(left, top, left + BAND_WIDTH, top + BAND_DEPTH)
    }

    /// The pill in [band], [INSET] from its outer edge, moved [pull] down
    /// (negative: up) by a finger pulling it.
    fun pill(band: Box, snap: String, pull: Float = 0f): Box {
        val left = band.left + (BAND_WIDTH - WIDTH) / 2f
        val top = (if (bottom(snap)) band.bottom - INSET - HEIGHT else band.top + INSET) + pull
        return Box(left, top, left + WIDTH, top + HEIGHT)
    }

    /// Where an island [w] wide is drawn in a window [windowW] wide (design
    /// pixels, [margin] round it) for [snap], on its way to [destW]. It
    /// keeps the edge it is snapped to as it changes size, except out of the
    /// tab ([fromTab]), where it grows from the middle the tab was under.
    fun drawnLeft(windowW: Float, snap: String, w: Float, destW: Float, margin: Float, fromTab: Boolean): Float {
        val middle = if (fromTab) (destW - w) / 2f else 0f
        return when (snap.getOrNull(1)) {
            'l' -> margin + middle
            'r' -> windowW - margin - w - middle
            else -> (windowW - w) / 2f
        }
    }

    /// The left of a window [windowW] wide (the panel's pixels) for [snap],
    /// [inset] from the side it is snapped to.
    fun windowLeft(screenW: Int, snap: String, windowW: Int, inset: Int): Int = when (snap.getOrNull(1)) {
        'l' -> inset
        'r' -> screenW - windowW - inset
        else -> (screenW - windowW) / 2
    }

    fun hit(band: Box, x: Float, y: Float): Boolean = x >= band.left && x < band.right && y >= band.top && y < band.bottom

    /// [f]: drawn into a view in the panel's pixels; 1 under a canvas
    /// already scaled to design pixels. The island's inks, with a hairline
    /// of the other so the pill holds over an app of its own colour.
    fun drawable(light: Boolean, f: Float = 1f) = GradientDrawable().apply {
        cornerRadius = HEIGHT * f / 2f
        setColor(if (light) Color.rgb(20, 22, 26) else Color.rgb(232, 234, 240))
        setStroke(maxOf(1, (1.5f * f).toInt()), if (light) Color.argb(200, 255, 255, 255) else Color.argb(200, 0, 0, 0))
    }
}
