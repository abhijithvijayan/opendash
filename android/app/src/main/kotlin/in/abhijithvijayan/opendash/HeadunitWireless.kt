package `in`.abhijithvijayan.opendash

import android.content.BroadcastReceiver
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.os.Handler
import android.os.Looper
import org.json.JSONObject

/// Pauses Open Headunit's Headunit Server Auto mode while the scooter is
/// locked. Its exported automation receiver is available in Open Headunit
/// 3.4.0 and later; unsupported or older installs are left alone.
object HeadunitWireless {
    private const val PACKAGE = "com.andrerinas.headunitrevived"
    private const val RECEIVER = "com.andrerinas.openheadunit.automation.AutomationReceiver"
    private const val PREFIX = "com.andrerinas.openheadunit."
    private const val PREFS = "headunit_wireless"
    private const val PAUSED_AUTO = "paused_auto"
    private const val AUTO_MODE = "AUTO"

    @Volatile
    private var request = 0

    fun setAllowed(context: Context, allowed: Boolean): Boolean {
        return try {
            context.packageManager.getPackageInfo(PACKAGE, 0)
            val thisRequest = ++request
            val prefs = context.getSharedPreferences(PREFS, Context.MODE_PRIVATE)
            if (allowed && !prefs.getBoolean(PAUSED_AUTO, false)) return true

            // The query is read-only and does not require Open Headunit's optional
            // external-configuration setting. Native, Helper and Manual modes are
            // deliberately left alone.
            context.sendOrderedBroadcast(
                intent("${PREFIX}ACTION_QUERY_STATE"),
                null,
                object : BroadcastReceiver() {
                    override fun onReceive(context: Context, intent: Intent?) {
                        if (request != thisRequest) return
                        val mode = runCatching {
                            JSONObject(resultData ?: return).optString("wifiMode")
                        }.getOrNull()
                        if (mode != AUTO_MODE) {
                            if (allowed) prefs.edit().remove(PAUSED_AUTO).apply()
                            return
                        }
                        if (allowed) {
                            if (prefs.getBoolean(PAUSED_AUTO, false)) {
                                send(context, "${PREFIX}ACTION_START_WIRELESS")
                                prefs.edit().remove(PAUSED_AUTO).apply()
                            }
                        } else {
                            send(context, "${PREFIX}ACTION_DISCONNECT")
                            send(context, "${PREFIX}ACTION_STOP_WIRELESS")
                            prefs.edit().putBoolean(PAUSED_AUTO, true).apply()
                        }
                    }
                },
                Handler(Looper.getMainLooper()),
                0,
                null,
                null,
            )
            true
        } catch (_: Exception) {
            false
        }
    }

    private fun intent(action: String) =
        Intent(action).setComponent(ComponentName(PACKAGE, RECEIVER))

    private fun send(context: Context, action: String) {
        context.sendBroadcast(intent(action))
    }
}
