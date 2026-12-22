package `in`.abhijithvijayan.opendash

import android.app.AlarmManager
import android.app.PendingIntent
import android.content.Context
import android.content.Intent
import android.os.Handler
import android.os.Looper
import android.os.Process
import android.os.SystemClock
import android.provider.Settings

/// Ends OpenDash's process so it starts again with fresh memory. When and
/// whether is decided in Dart (`lib/state/memory_guard.dart`); this only
/// does it. A process that ends itself is not a crash, so Android keeps
/// OpenDash as the home app and starts it again as the activity in front
/// dies; the alarm asks for the same in case it does not. What the
/// process held, and when each recent restart was, is kept for the next
/// start ([take]): Dart decides from it whether this is a loop.
object MemoryRestart {
    private const val PREFS = "opendash_memory_restart"

    private const val KEEP = 10

    fun restart(context: Context, rssMb: Int) {
        val app = context.applicationContext
        val prefs = app.getSharedPreferences(PREFS, Context.MODE_PRIVATE)
        // Time since boot, not the wall clock: the head unit's clock is the
        // firmware build date until the network sets it, and a reboot ends
        // any loop anyway. Each entry carries the boot it was in, as time
        // since boot alone cannot tell this boot's from an earlier one's.
        val boot = bootCount(app)
        val history = (history(prefs, boot) + SystemClock.elapsedRealtime()).takeLast(KEEP)
        prefs.edit()
            .putInt("rss_mb", rssMb)
            .putString("history", history.joinToString(",") { "$boot:$it" })
            .commit()
        try {
            val intent = Intent(app, MainActivity::class.java).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
            val pending = PendingIntent.getActivity(app, 7, intent, PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE)
            val alarms = app.getSystemService(Context.ALARM_SERVICE) as AlarmManager
            alarms.setExact(AlarmManager.ELAPSED_REALTIME, SystemClock.elapsedRealtime() + 2_000, pending)
        } catch (_: RuntimeException) {
        }
        Analytics.log("app", "memory_restart_now", mapOf("rss_mb" to rssMb))
        Handler(Looper.getMainLooper()).postDelayed({ Process.killProcess(Process.myPid()) }, 500)
    }

    private fun history(prefs: android.content.SharedPreferences, boot: Int): List<Long> =
        thisBoot(prefs.safeString("history", "").orEmpty(), boot, SystemClock.elapsedRealtime())

    private fun bootCount(context: Context): Int =
        try {
            Settings.Global.getInt(context.contentResolver, Settings.Global.BOOT_COUNT, -1)
        } catch (_: RuntimeException) {
            -1
        }

    /// The times since boot of the restarts in [stored] that happened in
    /// [boot]; an entry from another boot, or one without its boot (written
    /// before boots were kept), is dropped.
    internal fun thisBoot(stored: String, boot: Int, now: Long): List<Long> =
        stored.split(",").mapNotNull { entry ->
            val parts = entry.split(":")
            if (parts.size != 2 || parts[0].toIntOrNull() != boot) return@mapNotNull null
            parts[1].toLongOrNull()?.takeIf { it <= now }
        }

    /// The memory the last process had when it restarted itself (once;
    /// null when it did not), with how long ago, in seconds, each kept
    /// restart was. The history stays for the next restart.
    fun take(context: Context): Map<String, Any>? {
        val p = context.getSharedPreferences(PREFS, Context.MODE_PRIVATE)
        if (!p.contains("rss_mb")) return null
        val mb = p.safeInt("rss_mb", 0)
        val now = SystemClock.elapsedRealtime()
        val ago = history(p, bootCount(context)).map { ((now - it) / 1000).toInt() }
        p.edit().remove("rss_mb").commit()
        return mapOf("rss_mb" to mb, "ago_s" to ago)
    }
}
