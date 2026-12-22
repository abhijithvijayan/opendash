package `in`.abhijithvijayan.opendash.helper

import android.os.Bundle
import android.os.Handler
import android.os.IBinder
import android.os.Looper
import android.os.Message
import android.os.Messenger
import android.os.SystemClock
import `in`.abhijithvijayan.opendash.island.IslandModel

/// What the helper knows of OpenDash, shared by the link (HelperLink) and
/// the accessibility service that draws (HelperService). Main thread only.
object Hub {
    val main = Handler(Looper.getMainLooper())

    /// OpenDash's own messenger, while its binder lives.
    private var opendash: Messenger? = null
    private var deathWatch: IBinder.DeathRecipient? = null

    val linked: Boolean get() = opendash != null

    /// When OpenDash went away; at start, when the helper started, so a
    /// helper that comes up before OpenDash waits the same grace.
    var goneAt: Long = SystemClock.elapsedRealtime()
        private set

    /// The last state OpenDash sent. Kept when it goes, for its colours and
    /// for how long ago the scooter was moving.
    var state: Bundle = Bundle()
        private set

    /// The island OpenDash hands over to draw (contract ISLAND_SINCE), as
    /// Dart built it; null when there is none, and always once OpenDash is
    /// gone: a dead dashboard's island would show numbers nobody updates.
    var island: Map<String, Any?>? = null
        private set

    var accessibilityOn = false
        set(value) {
            field = value
            welcome()
        }

    /// HelperService redraws when anything here changes.
    var onChange: (() -> Unit)? = null

    /// HelperService presses Android's Back; null while it is off.
    var onBack: (() -> Boolean)? = null

    /// OpenDash asked for Android's Back ([HelperContract.MSG_BACK]): pressed
    /// if the service is on, and OpenDash hears whether it was.
    fun back() {
        val done = onBack?.invoke() ?: false
        islandEvent(HelperContract.EV_BACK) { putBoolean(HelperContract.K_ON, done) }
    }

    fun hello(replyTo: Messenger) {
        unlink()
        island = null
        opendash = replyTo
        val watch = IBinder.DeathRecipient { main.post { gone(replyTo) } }
        try {
            replyTo.binder.linkToDeath(watch, 0)
            deathWatch = watch
        } catch (_: Exception) {
            opendash = null
            return
        }
        welcome()
        Recovery.over()
        Updates.over()
        Recovery.pending()?.let { send(HelperContract.MSG_RECOVERY, it) }
        onChange?.invoke()
    }

    fun island(json: String?) {
        island = json?.let {
            try {
                IslandModel.decode(it)
            } catch (_: Exception) {
                null
            }
        }
        onChange?.invoke()
    }

    fun state(next: Bundle) {
        state = next
        onChange?.invoke()
    }

    /// OpenDash unbound or died.
    fun gone(which: Messenger? = null) {
        if (which != null && which != opendash) return
        if (opendash == null) return
        unlink()
        island = null
        goneAt = SystemClock.elapsedRealtime()
        onChange?.invoke()
    }

    /// When OpenDash last said anything (MSG_PING at least every few
    /// seconds while its main thread runs).
    var lastHeard: Long = SystemClock.elapsedRealtime()
        private set

    fun heard() {
        val now = SystemClock.elapsedRealtime()
        // Hung, or quiet long enough for its island to be drawn stale.
        val wasQuiet = now - lastHeard > Rules.ISLAND_STALE_MS
        lastHeard = now
        if (wasQuiet) onChange?.invoke()
    }

    /// Linked, but silent too long: it hangs.
    fun hung(now: Long = SystemClock.elapsedRealtime()) = linked && now - lastHeard > HelperContract.HUNG_MS

    /// An installed update that never came up: from now on it counts as a
    /// dashboard that stopped, as if it had just gone.
    fun restartGrace(at: Long) {
        goneAt = at
    }

    private fun unlink() {
        val m = opendash ?: return
        deathWatch?.let {
            try {
                m.binder.unlinkToDeath(it, 0)
            } catch (_: Exception) {
            }
        }
        deathWatch = null
        opendash = null
    }

    private fun welcome() = send(HelperContract.MSG_WELCOME, Bundle().apply {
        putInt(HelperContract.K_VERSION, HelperContract.VERSION)
        putBoolean(HelperContract.K_ACCESSIBILITY, accessibilityOn)
    })

    fun tap(id: String) = send(HelperContract.MSG_TAP, Bundle().apply { putString(HelperContract.K_ID, id) })

    /// Something happened on the island the helper draws ([HelperContract.MSG_ISLAND_EVENT]).
    fun islandEvent(event: String, fill: Bundle.() -> Unit = {}) = send(HelperContract.MSG_ISLAND_EVENT, Bundle().apply {
        putString(HelperContract.K_EVENT, event)
        fill()
    })

    /// Oneway; a dead OpenDash is noticed by the death watch, not here.
    fun send(what: Int, data: Bundle): Boolean {
        val m = opendash ?: return false
        return try {
            m.send(Message.obtain(null, what).apply { this.data = data })
            true
        } catch (_: Exception) {
            false
        }
    }
}
