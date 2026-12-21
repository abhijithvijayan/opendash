package `in`.abhijithvijayan.opendash

/// Which package Android's usage log last brought to the front, kept
/// between reads: only the events since the last read are asked for.
///
/// Nothing reads while OpenDash itself is in front, so the last value is
/// from the app the rider left, and OpenDash's own return is older than
/// the window by the next read. Kept, it was read as "in front" for as
/// long as a newly opened app took to start: on 2026-12-21 Maps, NewPipe,
/// a music app and Android's installer were each taken for the browser
/// the rider had closed minutes before, and would have been returned from
/// on setting off. So a value is forgotten when the window could not
/// reach back to the last read, and when OpenDash opens an app itself.
object FrontApp {
    const val WINDOW_MS = 60_000L

    var front = ""
        private set
    private var readUntil = 0L

    /// Where the next read starts, and whether that is later than the last
    /// read ended (a long gap, or a clock the network has since set).
    @Synchronized fun from(now: Long): Pair<Long, Boolean> =
        if (readUntil in (now - WINDOW_MS)..now) readUntil to false else (now - WINDOW_MS) to true

    /// [resumed]: the packages brought to the front in the window, oldest
    /// first. Returns whether the answer changed.
    @Synchronized fun take(now: Long, gap: Boolean, resumed: List<String>): Boolean {
        val was = front
        front = resumed.lastOrNull() ?: if (gap) "" else front
        readUntil = now
        return front != was
    }

    /// OpenDash started an app: what was in front before says nothing
    /// about what is now.
    @Synchronized fun opened(now: Long) {
        front = ""
        readUntil = now
    }

    fun resetForTest() {
        front = ""
        readUntil = 0L
    }
}
