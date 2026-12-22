package `in`.abhijithvijayan.opendash.island

/// The closed island's row, left to right: arrow, mode bar, speed, unit or
/// mode word, divider, battery, then the boot button and the right arrow.
/// The gaps are the ones [IslandWindow] draws with; the widths are measured
/// with its paints, so this stays free of Android for the JVM tests.
object IslandRow {
    /// The island's width before it sized to its content, and its least.
    const val MIN = 460f
    const val BOOT = 68f
    const val TELL_TALE = 40f

    /// From the island's left edge to where the speed is drawn.
    const val LEAD = 79f

    /// From the end of what is drawn to the island's right edge: the right
    /// arrow's room.
    const val TRAIL = 62f

    /// How wide the closed row must be so the boot button stays clear of
    /// the battery figure. [speed] is the speed as drawn, [speedRoom] the
    /// room kept for it (two digits, so the island does not change size
    /// between 9 and 10 km/h); [socNumber] and [percent] are 0 with no
    /// battery figure. [lamps] is how many of the high beam and open boot
    /// tell-tales are lit, [TELL_TALE] each.
    /// The open panel's widest (design px), as IslandWindow's W_EXPANDED.
    const val PANEL_MAX = 680f

    /// The open panel's way-out row across [inner]: Dashboard at 1.3
    /// shares, Back and the recent apps at one, and All apps at the width
    /// its word and glyph need ([allApps], 0 when it is not there), up to
    /// half the row; the rest share what is left. A recent app's name may
    /// be cut, the way to every app may not. Returns the share and All
    /// apps' width.
    fun navKeys(inner: Float, gap: Float, count: Int, dashboard: Boolean, allApps: Float): Pair<Float, Float> {
        val weights = count + if (dashboard) 0.3f else 0f
        val room = inner - gap * (count - 1)
        val even = room / weights
        if (allApps <= 0f || weights <= 1f) return even to (if (allApps > 0f) even else 0f)
        val all = allApps.coerceAtLeast(even).coerceAtMost(inner / 2)
        return (room - all) / (weights - 1) to all
    }

    fun width(speed: Float, speedRoom: Float, label: Float, socNumber: Float, percent: Float, trunk: Boolean, lamps: Int = 0): Float {
        var x = LEAD + maxOf(speed, speedRoom) + 7f + label + 16f + 17f
        if (socNumber > 0f) x += 43f + socNumber + 3f + percent + 14f
        if (trunk) x += BOOT
        x += lamps * TELL_TALE
        return maxOf(MIN, x + TRAIL).let { Math.ceil(it.toDouble()).toFloat() }
    }
}
