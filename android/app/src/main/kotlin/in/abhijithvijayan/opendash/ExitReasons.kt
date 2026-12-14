package `in`.abhijithvijayan.opendash

import android.app.ActivityManager
import android.app.ApplicationExitInfo
import android.content.Context
import android.os.Build

/// Why OpenDash's last processes ended, as Android recorded it (Android 11
/// and later; Android 10 keeps no such record, and Dart reads the memory
/// killer's lines from the system log instead, `exit_seen.dart`). Each is
/// logged once: the newest time seen is kept. Numbers and Android's reason
/// only, never its description.
object ExitReasons {
    private const val PREFS = "opendash_exit_reasons"

    fun logNew(context: Context) {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.R) return
        try {
            val am = context.getSystemService(ActivityManager::class.java)
            val prefs = context.getSharedPreferences(PREFS, Context.MODE_PRIVATE)
            val seen = prefs.safeLong("seen", 0)
            val now = System.currentTimeMillis()
            val fresh = am.getHistoricalProcessExitReasons(context.packageName, 0, 5)
                .filter { it.timestamp > seen }
                .sortedBy { it.timestamp }
            if (fresh.isEmpty()) return
            for (e in fresh) {
                Analytics.log("app", "exit_reason", mapOf(
                    "reason" to name(e.reason),
                    "status" to e.status,
                    "importance" to e.importance,
                    "pss_mb" to (e.pss / 1024).toInt(),
                    "rss_mb" to (e.rss / 1024).toInt(),
                    "process" to e.processName.substringAfter(context.packageName).ifEmpty { "main" },
                    "ago_s" to ((now - e.timestamp) / 1000).coerceAtLeast(0),
                ))
            }
            prefs.edit().putLong("seen", fresh.last().timestamp).apply()
        } catch (_: RuntimeException) {
        }
    }

    internal fun name(reason: Int): String = when (reason) {
        ApplicationExitInfo.REASON_LOW_MEMORY -> "low_memory"
        ApplicationExitInfo.REASON_CRASH -> "crash"
        ApplicationExitInfo.REASON_CRASH_NATIVE -> "crash_native"
        ApplicationExitInfo.REASON_ANR -> "anr"
        ApplicationExitInfo.REASON_EXIT_SELF -> "exit_self"
        ApplicationExitInfo.REASON_SIGNALED -> "signaled"
        ApplicationExitInfo.REASON_USER_REQUESTED -> "user_requested"
        ApplicationExitInfo.REASON_USER_STOPPED -> "user_stopped"
        ApplicationExitInfo.REASON_DEPENDENCY_DIED -> "dependency_died"
        ApplicationExitInfo.REASON_EXCESSIVE_RESOURCE_USAGE -> "excessive_resource_usage"
        ApplicationExitInfo.REASON_PERMISSION_CHANGE -> "permission_change"
        ApplicationExitInfo.REASON_INITIALIZATION_FAILURE -> "initialization_failure"
        ApplicationExitInfo.REASON_OTHER -> "other"
        else -> "unknown_$reason"
    }
}
