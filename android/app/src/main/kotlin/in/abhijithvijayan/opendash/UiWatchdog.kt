package `in`.abhijithvijayan.opendash

import android.content.Context
import android.os.Handler
import android.os.Looper
import android.os.SystemClock

/// Whether the Dart UI still answers. Dart calls [alive] every second with
/// the theme on screen (`uiAlive`); silent for [HANG_MS] while OpenDash is in
/// front, the dashboard is frozen. Times are `elapsedRealtime` milliseconds.
class UiWatch(private val store: Store) {
    interface Store {
        fun save(theme: String)
        fun clear()
    }

    companion object {
        const val HANG_MS = 5_000L
    }

    private var lastAlive = 0L
    private var answered = false
    private var theme = ""
    private var hungSince = 0L
    private var inFront = false

    /// The length of the hang this answer ends, if one was noted.
    fun alive(now: Long, theme: String): Long? {
        lastAlive = now
        answered = true
        this.theme = theme
        if (hungSince == 0L) return null
        val ms = now - hungSince + HANG_MS
        hungSince = 0L
        store.clear()
        return ms
    }

    fun resume(now: Long) {
        inFront = true
        lastAlive = now
    }

    fun pause() {
        inFront = false
    }

    /// True once, when a hang begins: it is saved for the next start to read.
    fun tick(now: Long): Boolean {
        if (!inFront || !answered || hungSince != 0L || now - lastAlive < HANG_MS) return false
        hungSince = now
        store.save(theme)
        return true
    }
}

/// [UiWatch] on the main thread, its record kept outside Flutter's
/// preferences: a process that dies frozen leaves it for the next start
/// (`uiHangTake`), which counts it against the theme that was on screen.
/// Nothing is killed or restarted from here: on this scooter a restart can
/// cost a long reconnect to HHMIS (`MainActivity.retire`), which mid-ride
/// is no better than a frozen frame.
object UiWatchdog {
    private const val PREFS = "opendash_ui_watchdog"
    private const val TICK_MS = 1_000L
    private val main = Handler(Looper.getMainLooper())
    private var watch: UiWatch? = null
    private var context: Context? = null

    private val tick = object : Runnable {
        override fun run() {
            val w = watch ?: return
            if (w.tick(SystemClock.elapsedRealtime())) Analytics.log("app", "ui_hang", mapOf("after_ms" to UiWatch.HANG_MS))
            main.postDelayed(this, TICK_MS)
        }
    }

    private fun watchFor(context: Context): UiWatch {
        this.context = context.applicationContext
        return watch ?: UiWatch(object : UiWatch.Store {
            override fun save(theme: String) {
                prefs()?.edit()?.putString("theme", theme)?.putLong("at", System.currentTimeMillis())?.commit()
            }

            override fun clear() {
                prefs()?.edit()?.clear()?.commit()
            }
        }).also { watch = it }
    }

    private fun prefs() = context?.getSharedPreferences(PREFS, Context.MODE_PRIVATE)

    fun resumed(context: Context) {
        watchFor(context).resume(SystemClock.elapsedRealtime())
        main.removeCallbacks(tick)
        main.postDelayed(tick, TICK_MS)
    }

    fun paused() {
        watch?.pause()
        main.removeCallbacks(tick)
    }

    fun alive(context: Context, theme: String) {
        val ms = watchFor(context).alive(SystemClock.elapsedRealtime(), theme) ?: return
        Analytics.log("app", "ui_hang_end", mapOf("ms" to ms, "theme" to theme))
    }

    /// The theme on screen when the last process froze and did not come
    /// back, once; null when none did.
    fun take(context: Context): String? {
        val p = context.getSharedPreferences(PREFS, Context.MODE_PRIVATE)
        val theme = p.safeString("theme", null)
        if (theme != null) p.edit().clear().commit()
        return theme
    }
}
