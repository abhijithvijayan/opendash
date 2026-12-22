package `in`.abhijithvijayan.opendash.island

/// Design pixels on the 1280x768 canvas OpenDash draws on, to the panel's
/// own. Both panels are 7 inch 5:3 (1280x768 and 800x480), so a design pixel
/// is the same 0.12 mm on each (CLAUDE.md); the helper's `Look` uses the
/// same factor, so its row and the island line up.
class IslandScale(val f: Float) {
    fun px(design: Float): Int = (design * f).toInt()
    fun pxf(design: Float): Float = design * f
    fun design(px: Float): Float = px / f

    /// The window around an island [w] x [h] (design pixels) with a row
    /// [rowW] x [rowH] (the panel's) hung [gap] under it, [margin] all
    /// round. Never smaller than the row in the panel's own pixels:
    /// rounding the design size down would clip it.
    fun window(w: Float, h: Float, rowW: Int, rowH: Int, margin: Float, gap: Float): Pair<Int, Int> {
        val island = if (rowH == 0) h else h + (if (h > 0f) gap else 0f)
        val ww = maxOf(1, px(maxOf(w, design(rowW.toFloat())) + 2 * margin), rowW + 2 * px(margin))
        val wh = maxOf(1, px(island + design(rowH.toFloat()) + 2 * margin), px(island) + rowH + 2 * px(margin))
        return ww to wh
    }

    companion object {
        const val DESIGN_WIDTH = 1280f

        /// `DashTouch.min` (lib/theme/tokens.dart): anything tapped.
        const val TOUCH_MIN = 80

        /// The long side, so a portrait moment before the landscape lock
        /// settles does not shrink everything.
        fun of(width: Int, height: Int) = IslandScale(maxOf(width, height, 1) / DESIGN_WIDTH)
    }
}
