package `in`.abhijithvijayan.opendash

import android.content.ComponentName
import android.content.Context
import android.content.Intent

/// Pauses Open Headunit's configured wireless mode while the scooter is
/// locked. Its exported automation receiver is available in Open Headunit
/// 3.4.0 and later; unsupported or older installs are left alone.
object HeadunitWireless {
    private const val PACKAGE = "com.andrerinas.headunitrevived"
    private const val RECEIVER = "com.andrerinas.openheadunit.automation.AutomationReceiver"
    private const val PREFIX = "com.andrerinas.openheadunit."

    fun setAllowed(context: Context, allowed: Boolean): Boolean = try {
        context.packageManager.getPackageInfo(PACKAGE, 0)
        if (allowed) {
            send(context, "${PREFIX}ACTION_START_WIRELESS")
        } else {
            send(context, "${PREFIX}ACTION_DISCONNECT")
            send(context, "${PREFIX}ACTION_STOP_WIRELESS")
        }
        true
    } catch (_: Exception) {
        false
    }

    private fun send(context: Context, action: String) {
        context.sendBroadcast(
            Intent(action).setComponent(ComponentName(PACKAGE, RECEIVER)),
        )
    }
}
