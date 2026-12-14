package `in`.abhijithvijayan.opendash

import android.app.ActivityManager
import android.app.AppOpsManager
import android.app.usage.UsageEvents
import android.app.usage.UsageStatsManager
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.os.Process
import android.os.SystemClock
import android.provider.Settings

/// The Apps sheet's Recent row and its Close. What may be closed is Dart's
/// (`lib/state/recent_apps.dart`, its never-close list); this reads and runs.
object RecentApps {
    /// Each package's newest time, newest first.
    fun fold(events: List<Pair<String, Long>>): List<Pair<String, Long>> {
        val newest = HashMap<String, Long>()
        for ((pkg, at) in events) if (at >= (newest[pkg] ?: Long.MIN_VALUE)) newest[pkg] = at
        return newest.entries.sortedByDescending { it.value }.map { it.key to it.value }
    }

    /// Off the main thread: a day of usage events is a few thousand.
    fun read(context: Context): Map<String, Any?>? = try {
        val ops = context.getSystemService(AppOpsManager::class.java)
        @Suppress("DEPRECATION")
        val mode = ops.checkOpNoThrow(AppOpsManager.OPSTR_GET_USAGE_STATS, Process.myUid(), context.packageName)
        if (mode != AppOpsManager.MODE_ALLOWED) {
            null
        } else {
            val usage = context.getSystemService(UsageStatsManager::class.java)
            val now = System.currentTimeMillis()
            val boot = now - SystemClock.elapsedRealtime()
            val events = usage.queryEvents(boot, now)
            val event = UsageEvents.Event()
            val seen = ArrayList<Pair<String, Long>>()
            while (events.hasNextEvent()) {
                events.getNextEvent(event)
                @Suppress("DEPRECATION")
                if (event.eventType == UsageEvents.Event.MOVE_TO_FOREGROUND) seen.add(event.packageName to event.timeStamp)
            }
            val ime = Settings.Secure.getString(context.contentResolver, Settings.Secure.DEFAULT_INPUT_METHOD)?.substringBefore('/')
            val pm = context.packageManager
            val homeIntent = Intent(Intent.ACTION_MAIN).addCategory(Intent.CATEGORY_HOME)
            val home = pm.resolveActivity(homeIntent, PackageManager.MATCH_DEFAULT_ONLY)?.activityInfo?.packageName
            // Every home screen, not only the default (Quickstep beside OpenDash).
            val homes = pm.queryIntentActivities(homeIntent, 0).mapNotNull { it.activityInfo?.packageName }.distinct()
            mapOf(
                "apps" to fold(seen).map {
                    mapOf("package" to it.first, "at" to it.second, "launchable" to (pm.getLaunchIntentForPackage(it.first) != null))
                },
                "ime" to ime,
                "launcher" to home,
                "homes" to homes,
                "boot" to Settings.Global.getInt(context.contentResolver, Settings.Global.BOOT_COUNT, -1),
            )
        }
    } catch (_: Exception) {
        null
    }

    /// Android's polite close: a background app's processes go, as they
    /// would under memory pressure. Dart force-stops through the
    /// diagnostics service first; this is for a service without a shell.
    fun close(context: Context, pkg: String): Boolean = try {
        context.getSystemService(ActivityManager::class.java).killBackgroundProcesses(pkg)
        true
    } catch (_: Exception) {
        false
    }
}
