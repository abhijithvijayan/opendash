package `in`.abhijithvijayan.opendash.helper

/// Everything the helper decides, from what it knows, with no Android in it
/// so every case is a JVM test (RulesTest). The spec is
/// research/superpowers/specs/2026-12-01-nav-helper-design.md §3.
object Rules {
    /// OpenDash went away this long ago and the rider still sees
    /// "Restarting the dashboard…": it often comes back by itself.
    const val RESTART_GRACE_MS = 10_000L

    /// A ride this recent keeps the recovery small: the rider may be
    /// navigating, and a full screen would hide the map.
    const val RECENT_RIDE_MS = 60_000L

    /// An app in full screen, untouched this long, gets the object tucked.
    const val TUCK_AFTER_MS = 5_000L

    /// How long OpenDash's "my screen is in front" outweighs another app
    /// Android has named since, or Android's own word to OpenDash that its
    /// activity is not on top ([Inputs.notTopMs]).
    const val OWN_FRONT_TRUST_MS = 3_000L

    /// After the head unit starts, how long a helper that has not seen
    /// OpenDash link yet stays quiet.
    const val BOOT_GRACE_MS = 90_000L

    /// This many failed opens put the stock dashboard first.
    const val FAILED_OPENS = 3

    /// OpenDash pings every [HelperContract.PING_MS]; this much silence and
    /// the island it handed over shows no numbers ("OpenDash not
    /// responding"), as OpenDash's own does when Dart goes quiet. Gone or
    /// hung, there is no island at all.
    const val ISLAND_STALE_MS = HelperContract.PING_MS + 2_500L

    enum class Cause { STOPPED, NOT_HOME, NOT_INSTALLED, UPDATING, UPDATE_FAILED }

    enum class Button { DASHBOARD, BACK, APPS, ROTATE, OPEN_DASHBOARD, STOCK_DASHBOARD }

    /// What [Button.APPS] sends OpenDash: its id from when it read More, so
    /// an OpenDash from before Apps still hears it.
    const val APPS_TAP = "more"

    enum class Body { NONE, RESTARTING, STOPPED, UPDATING }

    /// An update of OpenDash, announced by the companion or OpenDash itself:
    /// OpenDash going away then is expected, not a crash.
    enum class Update { NONE, RUNNING, FAILED }

    data class Inputs(
        /// The package Android says is in front; null until it has said.
        val front: String?,
        val keyguard: Boolean,
        /// Since the rider last touched the object, or the front app changed.
        val idleMs: Long,
        val portrait: Boolean,
        /// The landscape lock window is up and has had a second to work.
        val lockSettled: Boolean,
        /// OpenDash is bound and its binder alive.
        val linked: Boolean,
        /// Since OpenDash went away (or since the helper started without it).
        val goneMs: Long,
        val installed: Boolean,
        /// Android holds OpenDash force-stopped (ApplicationInfo.FLAG_STOPPED):
        /// someone stopped it on purpose and nothing will bring it back by
        /// itself, so "Restarting…" would be untrue.
        val forceStopped: Boolean = false,
        val home: Boolean,
        val failedOpens: Int,
        val cardClosed: Boolean,
        val update: Update = Update.NONE,
        /// The installed OpenDash asks for the helper's permission: it is a
        /// build that links. An older one never will, and the helper stays
        /// out of its way entirely (a rollback, say). True when OpenDash is
        /// not installed at all: then there is no dashboard to be in the way of.
        val openDashKnowsHelper: Boolean = true,
        // From OpenDash; their last values when it is gone.
        val locked: Boolean = false,
        val moving: Boolean = false,
        val ownFront: Boolean = false,
        /// How long ago Android named another app in front, after OpenDash
        /// last said its own screen was; 0 when OpenDash's word is newer
        /// ([otherFrontMs]).
        val otherFrontMs: Long = 0L,
        /// OpenDash's activity is the top resumed one, as Android told it
        /// (`onTopResumedActivityChanged`, [HelperContract.K_OWN_TOP]):
        /// Android's word, passed on. It stands even where Android named
        /// no window for it: coming back to the dashboard with the row's
        /// Back or Dashboard, the last app named stayed "in front" and the
        /// row sat over the dashboard (api33 and api29, 2026-12-07).
        val openDashTop: Boolean = false,
        /// How long OpenDash has passed on Android's word that its activity
        /// is not the top resumed one; 0 while it is, and from an OpenDash
        /// that does not say ([HelperContract.K_OWN_TOP] absent). An "in
        /// front" that Android contradicts this long is stale: the Apps
        /// sheet's lent engine once said it and the helper drew nothing,
        /// whatever came after (audit 2026-12-12 I5).
        val notTopMs: Long = 0L,
        /// OpenDash has linked at least once since the head unit started.
        val linkedSinceBoot: Boolean = true,
        /// Since the head unit started (elapsed realtime).
        val sinceBootMs: Long = Long.MAX_VALUE,
        val islandShowing: Boolean = false,
        val attention: Boolean = false,
        /// The rider is carrying the island, or it is gliding to its snap.
        val islandMoving: Boolean = false,
        val sinceMovingMs: Long = Long.MAX_VALUE,
        val projection: Set<String> = emptySet(),
        val stockChosen: Boolean = false,
        /// OpenDash (contract ISLAND_SINCE or later) handed the island over:
        /// the helper draws it, with its row, as one object. Then
        /// [islandShowing] and [islandMoving] (OpenDash's own window) do not
        /// apply, and [attention] is read from this model.
        val islandModel: Boolean = false,
        /// That model draws no island (Dart's `ghost`: Android's own screens,
        /// where the row is the way back): the row alone is the object.
        val islandGhost: Boolean = false,
        // Modern OpenDash manages idle time, including for navigation-only models.
        val islandManagesTuck: Boolean = false,
        val islandTucked: Boolean = false,
        /// The island is saying "Tucking away" before it tucks: it carries
        /// the way back for that moment, and the row steps aside.
        val islandTucking: Boolean = false,
        /// A finger has touched OpenDash's Apps sheet since it opened (`sheet_seen`).
        val islandSheetSeen: Boolean = false,
        /// OpenDash has an island model up for the app in front
        /// ([HelperContract.K_ISLAND_UP]), whoever draws it, ghost or not.
        /// An OpenDash from before the key never says so; there
        /// [islandShowing] stands for it.
        val islandUp: Boolean = false,
        /// The model's panel lists Dashboard (OpenDash does on the move).
        val islandOffersDashboard: Boolean = false,
        /// Since OpenDash last said anything.
        val silentMs: Long = 0,
        /// OpenDash's Apps sheet is up over the app (model state `sheet`,
        /// contract SHEET_SINCE): it draws its own way back.
        val islandSheet: Boolean = false,
        /// The model carries a step of the island guide.
        val guide: Boolean = false,
    )

    sealed class Shown {
        object Nothing : Shown()

        data class Row(
            val body: Body,
            val buttons: List<Button>,
            val underIsland: Boolean,
            val tucked: Boolean,
            val cause: Cause? = null,
            /// Drawn in the island's window, under the island the helper
            /// draws (or alone where the model draws none): one object that
            /// drags and snaps as the island does.
            val island: Boolean = false,
            /// That island shows no numbers: OpenDash has gone quiet.
            val islandStale: Boolean = false,
            /// Coach marks for the model's guide step go round it.
            val guide: Boolean = false,
        ) : Shown()

        data class Card(val cause: Cause, val stockFirst: Boolean) : Shown()
    }

    data class Out(val shown: Shown, val landscapeLock: Boolean)

    private fun ours(p: String) = p == HelperContract.OPENDASH || p == HelperContract.HELPER

    /// A window state change from [pkg] says that app came to the front.
    /// From OpenDash only its activity does: its Flutter view announces
    /// route changes the same way even while covered (api29_test: half a
    /// second after an app opened from Apps, and the island went), and its
    /// island window is no app.
    fun cameToFront(pkg: String, className: String?) = pkg != HelperContract.OPENDASH || className == HelperContract.OPENDASH_ACTIVITY

    /// How long ago Android named another app in front ([frontAt]), if it
    /// did so after OpenDash's screen last came forward ([ownSince]: the
    /// newer of OpenDash's own stamp, [HelperContract.K_OWN_FRONT_AT], and
    /// when the helper saw it start saying so); 0 when OpenDash's word is
    /// the newer one. All elapsed realtime, one clock in both processes.
    fun otherFrontMs(now: Long, frontAt: Long, ownSince: Long) = if (frontAt > ownSince) now - frontAt else 0L

    fun decide(i: Inputs): Out {
        val front = i.front
        if (i.keyguard || front == null) return Out(Shown.Nothing, false)
        // Never over OpenDash while Android says it is in front, linked or
        // not: an OpenDash that cannot link (an older build) is still the
        // dashboard, and Android restarts a home app that died in front.
        if (ours(front) || !i.openDashKnowsHelper) return Out(Shown.Nothing, false)
        // Starting up, OpenDash has not linked yet and Android's boot screen
        // (FallbackHome) is in front: nothing has gone wrong. The helper drew
        // its row over the boot on a Gen 1 (2026-12-07).
        if (!i.linked && !i.linkedSinceBoot && i.sinceBootMs < BOOT_GRACE_MS) return Out(Shown.Nothing, false)
        val lock = true
        val stock = front == HelperContract.STOCK
        return Out(if (i.linked) alive(i, stock) else gone(i, stock), lock && !stock)
    }

    private fun alive(i: Inputs, stock: Boolean): Shown {
        // OpenDash saying its own screen is in front stands for a moment over
        // what Android named (a window passing over it), then Android's word
        // wins: a stale "in front" would leave the rider nothing to tap over
        // another app, as a hidden Apps sheet did on a Gen 3 (2026-12-07).
        if (i.locked || i.openDashTop || (i.ownFront && i.otherFrontMs < OWN_FRONT_TRUST_MS && i.notTopMs < OWN_FRONT_TRUST_MS)) return Shown.Nothing
        // The sheet covers the app and carries its own way out, so nothing is
        // drawn over it once a finger has proved it is on screen. Until then
        // the row stays: Android hides app overlays over some of its pages
        // without a word, and riders were left with nothing to tap for up to
        // 18 s (a Gen 3, 2026-12-07; the owner, 2026-12-12).
        if (i.islandSheet && i.islandSheetSeen) return Shown.Nothing
        // The island the helper draws: OpenDash handed it over.
        val draws = i.islandModel
        val body = draws && !i.islandGhost
        val stale = draws && i.silentMs > ISLAND_STALE_MS
        val showing = if (draws) body else i.islandShowing
        if (stock && i.stockChosen) return Shown.Nothing
        // The compact island saying "Tucking away" already offers the way
        // back; a row under it repeated Dashboard at another width (a Gen 3
        // rider's recording, 2026-12-07).
        if (draws && (i.islandTucked || (body && i.islandTucking))) {
            return Shown.Row(Body.NONE, emptyList(), underIsland = true, tucked = false, island = true, islandStale = stale)
        }
        if (stock) {
            return row(i, Body.NONE, listOf(Button.DASHBOARD), under = body, island = draws, stale = stale)
        }
        // A critical alert holds the island; the row adds nothing to it.
        if (i.attention) {
            return if (body) Shown.Row(Body.NONE, emptyList(), underIsland = true, tucked = false, island = true, islandStale = stale)
            else Shown.Nothing
        }
        // Carried: the row steps aside and comes back once OpenDash's island
        // lands, so nothing trails it and nothing sits where it is dropped.
        // The helper's own island carries the row with it.
        if (!draws && i.islandShowing && i.islandMoving) return Shown.Nothing
        val buttons = buildList {
            // On the move a live island whose panel offers Dashboard is the
            // way back, and a row under it only takes projection space. Any
            // other island (stale, OpenDash's own, an older OpenDash's) keeps it.
            if (!i.moving || !(body && !stale && i.islandOffersDashboard)) add(Button.DASHBOARD)
            if (!i.moving) add(Button.BACK)
            // Apps opens OpenDash's Apps sheet, the same key over every app
            // at a stop, ride apps included: over CarPlay the owner looked for
            // it and it was only inside the island's panel (2026-12-06).
            // Whoever draws the island: a ghost one OpenDash draws itself
            // (its window places nothing) has a model up all the same.
            // Not over the sheet itself: it is already up.
            if (!i.moving && !i.islandSheet && (draws || i.islandUp || i.islandShowing)) add(Button.APPS)
            if (i.portrait && i.lockSettled) add(Button.ROTATE)
        }
        return row(i, Body.NONE, buttons, under = showing, island = draws, stale = stale)
    }

    private fun gone(i: Inputs, stock: Boolean): Shown {
        // The rider is on the stock dashboard: it unlocks and rides by itself.
        if (stock) return Shown.Nothing
        val small = i.front in i.projection || i.sinceMovingMs < RECENT_RIDE_MS || i.cardClosed
        // An update in progress: OpenDash may be missing or not home for a
        // while, and that is not something to alarm the rider with.
        if (i.update == Update.RUNNING) {
            return if (small) row(i, Body.UPDATING, listOf(Button.STOCK_DASHBOARD), under = false, cause = Cause.UPDATING)
            else Shown.Card(Cause.UPDATING, stockFirst = false)
        }
        val cause = when {
            !i.installed -> Cause.NOT_INSTALLED
            i.update == Update.FAILED -> Cause.UPDATE_FAILED
            !i.home && !i.stockChosen -> Cause.NOT_HOME
            else -> Cause.STOPPED
        }
        if (cause == Cause.STOPPED && i.goneMs < RESTART_GRACE_MS && !i.forceStopped) return row(i, Body.RESTARTING, listOf(Button.DASHBOARD), under = false)
        // Opening OpenDash is what fixes "not the home screen" (its own
        // prompt), so only a missing app or one that keeps failing puts the stock
        // dashboard first.
        val stockFirst = cause == Cause.NOT_INSTALLED || i.failedOpens >= FAILED_OPENS
        // A missing OpenDash (an install cancelled at Android's prompt) is
        // not fixed from a card: the row says so and offers the stock
        // dashboard without standing over the app in front.
        if (!small && cause != Cause.NOT_INSTALLED) return Shown.Card(cause, stockFirst)
        val buttons = buildList {
            if (cause != Cause.NOT_INSTALLED) add(Button.OPEN_DASHBOARD)
            add(Button.STOCK_DASHBOARD)
            if (stockFirst) reverse()
        }
        return row(i, Body.STOPPED, buttons, under = false, cause = cause)
    }

    private fun row(i: Inputs, body: Body, buttons: List<Button>, under: Boolean, cause: Cause? = null, island: Boolean = false, stale: Boolean = false): Shown.Row {
        // Only a quiet row on its own tucks away, and never on the move. Under
        // the island it stays: the island stays over a video too, and half an
        // object tucked would read as broken.
        val tucked = body == Body.NONE && !under && !i.islandManagesTuck && !i.moving && i.idleMs >= TUCK_AFTER_MS
        return Shown.Row(
            body, buttons, under, tucked, cause,
            island = island && !tucked,
            islandStale = island && !tucked && stale,
            guide = i.guide && island && !tucked && !stale && !i.moving,
        )
    }
}
