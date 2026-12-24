package `in`.abhijithvijayan.opendash.island

import kotlin.math.abs
import kotlin.math.sign

/// What a finger did on the island or its tab, in design pixels. Only what
/// it was: Dart (`lib/state/dash_island.dart`) decides what it does, and
/// whether pulls count at all (the model's `pulls`).
object IslandGesture {
    const val PULL = 24f
    const val SLOP = 12f
    const val HOLD_MS = 500L
    const val PULL_DOWN = "pull_down"
    const val PULL_UP = "pull_up"
    const val HOLD = "hold"

    /// A hold that came while the model says moving: no drag, and what the
    /// rider is told is Dart's.
    const val HELD_MOVING = "held_moving"

    /// A press on the island itself, held past [TAP_MAX_MS], let go before
    /// [HOLD_MS]: neither a tap nor a drag.
    const val HOLD_SHORT = "hold_short"

    /// Longer than this, a press on the island itself is not a tap: on the
    /// scooter, presses meant to pick it up opened and closed the panel
    /// 15 times in 25 s (2026-12-06).
    const val TAP_MAX_MS = 300L

    /// What the island's own row and alert answer to: a tap on them opens
    /// or closes the panel. Its buttons still take a long press (gloves).
    private val BODY = setOf("row", "att")

    enum class Kind { NONE, TAP, PULL_DOWN, PULL_UP, HOLD }

    /// [dx], [dy]: from down to up; [maxTravel]: the furthest the finger got
    /// from where it came down, on either axis.
    fun classify(dx: Float, dy: Float, maxTravel: Float, elapsedMs: Long, pulls: Boolean, moving: Boolean): Kind {
        if (pulls && abs(dy) >= PULL && abs(dy) > abs(dx)) return if (dy > 0) Kind.PULL_DOWN else Kind.PULL_UP
        // On the move the hand shakes, so a little more is a tap.
        val tapTravel = holdTravel(moving)
        if (maxTravel <= tapTravel && (!pulls || abs(dy) < PULL)) return Kind.TAP
        return Kind.NONE
    }

    /// How far a held finger may wander and still be a hold: as far as a
    /// tap may. A design pixel is 0.12 mm on both panels, so [SLOP] alone
    /// was 1.4 mm, and the owner's holds of 530 and 979 ms on the scooter
    /// wandered 13 to 22 (2026-12-24) and were refused.
    fun holdTravel(moving: Boolean): Float = (if (moving) 3 else 2) * SLOP

    fun holdReached(maxTravel: Float, elapsedMs: Long, moving: Boolean = false): Boolean =
        maxTravel <= holdTravel(moving) && elapsedMs >= HOLD_MS

    /// Whether a tap on hit [id] after a press of [elapsedMs] counts.
    fun tapCounts(id: String, elapsedMs: Long): Boolean = elapsedMs <= TAP_MAX_MS || id !in BODY

    /// A press that came down on the island itself, or on the open panel
    /// between its buttons ([id] null), rather than on a button.
    fun onBody(id: String?): Boolean = id == null || id in BODY

    /// How far round the island the hold's outline has filled, 0 to 1.
    fun holdProgress(elapsedMs: Long): Float = (elapsedMs.toFloat() / HOLD_MS).coerceIn(0f, 1f)

    /// How much a held island grows at [progress]: about 5 %, never more
    /// than the window's [margin] on either side of an island [width] wide.
    fun holdScale(progress: Float, width: Float, margin: Float): Float {
        if (width <= 0f) return 1f
        val most = minOf(0.05f, 2f * (margin - 2f) / width).coerceAtLeast(0f)
        return 1f + most * progress.coerceIn(0f, 1f)
    }

    /// A model from an OpenDash that knows no pulls: any travel past two
    /// slops picks the island up, as before.
    fun legacyDrag(maxTravel: Float): Boolean = maxTravel > 2 * SLOP

    /// How far the drawn island follows a finger [dy] away: all of it at
    /// first, less the further it goes, never a whole [step].
    fun stretch(dy: Float, step: Float): Float {
        if (step <= 0f || dy == 0f) return 0f
        return sign(dy) * step * (1f - 1f / (1f + abs(dy) / step))
    }
}
