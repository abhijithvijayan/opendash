package `in`.abhijithvijayan.opendash.helper

/// What OpenDash and OpenDash Helper say to each other. Both modules compile
/// this one file (android/helper-contract), so a change to it changes both.
///
/// The link is a `Messenger` on the helper's [SERVICE], guarded by the
/// signature permission [PERMISSION]: only an app signed like the helper can
/// bind. OpenDash binds and sends [MSG_HELLO] with its own `Messenger` as
/// `replyTo`; the helper watches that binder die to know OpenDash is gone.
object HelperContract {
    /// Raised with every change to this file's meaning. Each side says its
    /// own (MSG_HELLO, MSG_WELCOME) and uses only what both know.
    const val VERSION = 6

    /// Version 3 understands the compact, controls and panel model states.
    /// Version 2 helpers shipped with different state names under the same
    /// version code. Let the dashboard draw its own island with those helpers.
    /// From this version on, the helper draws the island (MSG_ISLAND) and
    /// OpenDash's own island window stands aside while it does. With an
    /// older helper, or an older OpenDash, OpenDash draws its island itself
    /// and the helper only its row under it, as before.
    const val ISLAND_SINCE = 3

    /// Version 5 understands the `sheet` state (OpenDash's Apps sheet is up:
    /// no island, no row), reports pulls ([EV_PULL] with [K_KIND], [K_UP])
    /// and draws the guide (model key `guide`, answered with [EV_GUIDE] and
    /// [K_CHOICE]). An older helper is never sent any of them.
    const val SHEET_SINCE = 5

    /// Version 6 presses Android's Back when OpenDash asks ([MSG_BACK]): the
    /// Apps sheet's Back over an app, where OpenDash's own Back service is
    /// not on because the helper carries it. It answers with [EV_BACK].
    const val BACK_SINCE = 6

    const val OPENDASH = "in.abhijithvijayan.opendash"
    const val OPENDASH_ACTIVITY = "in.abhijithvijayan.opendash.MainActivity"
    const val HELPER = "in.abhijithvijayan.opendash.helper"
    const val SERVICE = "in.abhijithvijayan.opendash.helper.HelperLink"
    const val ACCESSIBILITY = "in.abhijithvijayan.opendash.helper/in.abhijithvijayan.opendash.helper.HelperService"
    const val PERMISSION = "in.abhijithvijayan.opendash.permission.HELPER"
    const val STOCK = "com.olaelectric.hmiclient"

    // OpenDash -> helper.
    const val MSG_HELLO = 1
    const val MSG_STATE = 2

    /// OpenDash is about to replace itself (its own updater): what follows is
    /// an update, not a crash. Data: [K_EXPECT_MS].
    const val MSG_UPDATING = 3

    /// Every [PING_MS] from OpenDash's main thread. A link that stays alive
    /// but silent ([HUNG_MS]) is a dashboard that hangs (a leak, a frozen
    /// main thread): the helper treats it as gone.
    const val MSG_PING = 4
    const val PING_MS = 5_000L
    const val HUNG_MS = 20_000L

    /// The same, from the companion app over adb, which stops OpenDash and
    /// installs the new one. Only the shell and the system can send it: the
    /// receiver needs INSTALL_PACKAGES, which no ordinary app can hold.
    ///   am broadcast -a in.abhijithvijayan.opendash.helper.UPDATING \
    ///     -n in.abhijithvijayan.opendash.helper/.UpdateReceiver \
    ///     --es phase start|done|failed [--el expect_ms 120000]
    const val ACTION_UPDATING = "in.abhijithvijayan.opendash.helper.UPDATING"
    const val K_PHASE = "phase"
    const val PHASE_START = "start"
    const val PHASE_DONE = "done"
    const val PHASE_FAILED = "failed"
    const val K_EXPECT_MS = "expect_ms"

    /// The island's model as Dart sent it ([K_MODEL], JSON; android/island
    /// IslandModel), with the snap point OpenDash keeps for its app and
    /// whether Dart has gone quiet. No [K_MODEL]: no island.
    const val MSG_ISLAND = 5

    /// Press Android's Back for the app in front (contract [BACK_SINCE]).
    const val MSG_BACK = 6

    // Helper -> OpenDash.
    const val MSG_WELCOME = 101
    const val MSG_TAP = 102
    const val MSG_RECOVERY = 103

    /// What happened on the island the helper draws ([K_EVENT]): what
    /// OpenDash's own island window reports to Dart, unchanged in meaning.
    const val MSG_ISLAND_EVENT = 104
    const val EV_TAP = "tap" // K_ID: the island's hit id ("row", "trunk", "att", ...)
    const val EV_CARRIED = "carried" // K_ON: picked up or landed
    const val EV_TOUCH = "touch"
    const val EV_OUTSIDE = "outside"
    const val EV_SNAP = "snap" // K_APP, K_SNAP
    const val EV_DRAWN = "drawn" // K_SEQ, K_STATE: the first frame of that model
    const val EV_HOSTED = "hosted" // K_ON: the helper's island window is up (or gone)
    const val EV_PULL = "pull" // K_KIND: pull_down, pull_up or hold; K_UP: uptime of the release
    const val EV_GUIDE = "guide" // K_CHOICE: next or skip
    const val EV_BACK = "back" // K_ON: Android took the Back ([MSG_BACK])

    // MSG_HELLO, MSG_WELCOME
    const val K_VERSION = "version"
    const val K_ACCESSIBILITY = "a11y"

    // MSG_STATE: Dart's part.
    const val K_LOCKED = "locked"
    const val K_MOVING = "moving"
    const val K_OWN_FRONT = "own_front"
    const val K_PROJECTION = "projection"
    const val K_STOCK_CHOSEN = "stock_chosen"
    const val K_LIGHT = "light"
    const val K_BONE = "bone"
    const val K_ASH = "ash"

    // MSG_STATE: the island window's part, from OpenDash's Kotlin.
    const val K_ISLAND = "island"
    const val K_ATTENTION = "attention"

    /// The rider is carrying the island, or it is gliding to its snap point:
    /// the row steps aside until it has landed.
    const val K_ISLAND_MOVING = "island_moving"
    const val K_ISLAND_X = "island_x"
    const val K_ISLAND_Y = "island_y"
    const val K_ISLAND_W = "island_w"
    const val K_ISLAND_H = "island_h"
    const val K_LAST_MOVING = "last_moving"

    /// OpenDash has an island model up for the app in front, drawn by
    /// either side, a ghost included (whose window places nothing, so
    /// [K_ISLAND] is false). Absent from an older OpenDash: read as false.
    const val K_ISLAND_UP = "island_up"

    /// OpenDash's activity is the top resumed activity
    /// (`onTopResumedActivityChanged`): Android's word on what is in front,
    /// which it does not always give the helper as a window event (back to
    /// a dashboard that was only stopped). Absent from an older OpenDash:
    /// read as false.
    const val K_OWN_TOP = "own_top"

    /// When OpenDash's activity last resumed or became the top resumed one,
    /// in `SystemClock.elapsedRealtime()` (the same clock in both
    /// processes). Absent from an older OpenDash: read as 0.
    const val K_OWN_FRONT_AT = "own_front_at"

    // MSG_TAP
    const val K_ID = "id"

    // MSG_ISLAND, MSG_ISLAND_EVENT
    const val K_MODEL = "model"
    const val K_EVENT = "event"
    const val K_SNAP = "snap"
    const val K_APP = "app"
    const val K_SEQ = "seq"
    const val K_STATE = "state"
    const val K_ON = "on"
    const val K_STALE = "stale"
    const val K_KIND = "kind"
    const val K_UP = "up"

    // With EV_PULL hold_short: how long the press was (ms) and how far it
    // moved (design px), for the log. A helper from before leaves them out.
    const val K_PRESS_MS = "press_ms"
    const val K_TRAVEL = "travel"

    // MSG_RECOVERY
    const val K_CAUSE = "cause"
    const val K_SHOWN_AT = "shown_at"
    const val K_CHOICE = "choice"
}
