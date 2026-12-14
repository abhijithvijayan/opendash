package `in`.abhijithvijayan.opendash

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.Service
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.net.ConnectivityManager
import android.net.LinkProperties
import android.net.NetworkCapabilities
import android.os.Build
import android.os.IBinder
import android.os.SystemClock
import android.util.Base64
import java.util.concurrent.Executors
import java.util.concurrent.TimeUnit

/// Incoming connections over mobile data blocked at the head unit (adb on
/// 5555 and `diagnostics_server` on 50005 among them), on by default and
/// changed only behind the passcode (Settings → Connectivity). The rules are
/// OpenDash's own chain and its jumps (`CellFirewallRules`), set through
/// `diagnostics_server`'s ExecuteADBCommand at boot, after an update and
/// every minute. Offered wherever that service runs commands, never by
/// model; one that answers UNIMPLEMENTED is remembered for this build of
/// the software (as Dart's `DiagnosticsAbsent`), and nothing is sent again.
///
/// The setting lives outside Flutter so a headless boot can restore it.
internal object CellFirewall {
    private const val PREFS = "opendash_cell_firewall"
    private fun prefs(context: Context) = context.createDeviceProtectedStorageContext()
        .getSharedPreferences(PREFS, Context.MODE_PRIVATE)

    fun enabled(context: Context) = !prefs(context).safeBoolean("off", false)

    /// UNIMPLEMENTED seen on this software build; an update tries again.
    fun absent(context: Context) = prefs(context).safeString("absent", null) == Build.FINGERPRINT

    fun markAbsent(context: Context) {
        prefs(context).edit().putString("absent", Build.FINGERPRINT).apply()
        set("unavailable", 0)
    }

    /// applying, applied, off, unavailable (the service runs no commands),
    /// unreachable (no service answered: tried again each minute), failed.
    @Volatile private var state = "applying"
    @Volatile private var interfaces = 0
    @Volatile private var checked = 0L
    /// A run asked for and not finished: off with none is simply off.
    @Volatile private var pending = false

    fun status(context: Context): Map<String, Any?> {
        val on = enabled(context)
        val s = when {
            absent(context) -> "unavailable"
            on && state == "off" -> "applying"
            !on && !pending && state == "applying" -> "off"
            !on && state == "applied" -> "applying"
            on && state == "applied" && SystemClock.elapsedRealtime() - checked > 150_000 -> "applying"
            else -> state
        }
        return mapOf("on" to on, "state" to s, "interfaces" to interfaces, "absent" to absent(context))
    }

    fun startIfEnabled(context: Context) {
        if (enabled(context) && !absent(context)) start(context)
    }

    fun setEnabled(context: Context, on: Boolean): Map<String, Any?> {
        // Saved first: a crash cannot bring back the old choice.
        check(prefs(context).edit().putBoolean("off", !on).commit()) { "Could not save setting" }
        state = "applying"
        if (!absent(context)) start(context)
        return status(context)
    }

    private fun start(context: Context) {
        pending = true
        try {
            context.startForegroundService(Intent(context, CellFirewallService::class.java))
        } catch (e: RuntimeException) {
            set("failed", interfaces)
            Analytics.log("cell_firewall", "failed", mapOf("why" to "start", "error" to e.javaClass.simpleName))
        }
    }

    /// The names Android gives its cellular networks now, with stacked
    /// (CLAT) links where Android lets an app see them.
    fun cellularInterfaces(context: Context): List<String> {
        val cm = context.getSystemService(ConnectivityManager::class.java) ?: return emptyList()
        val out = mutableListOf<String>()
        try {
            @Suppress("DEPRECATION")
            for (network in cm.allNetworks) {
                val caps = cm.getNetworkCapabilities(network) ?: continue
                if (!caps.hasTransport(NetworkCapabilities.TRANSPORT_CELLULAR)) continue
                if (caps.hasTransport(NetworkCapabilities.TRANSPORT_VPN) || caps.hasTransport(NetworkCapabilities.TRANSPORT_WIFI)) continue
                val link = cm.getLinkProperties(network) ?: continue
                link.interfaceName?.let(out::add)
                stacked(link).forEach(out::add)
            }
        } catch (_: RuntimeException) {
        }
        return out.distinct()
    }

    private fun stacked(link: LinkProperties): List<String> = try {
        @Suppress("UNCHECKED_CAST")
        (LinkProperties::class.java.getMethod("getStackedLinks").invoke(link) as? List<LinkProperties>)
            ?.mapNotNull { it.interfaceName } ?: emptyList()
    } catch (_: Throwable) {
        emptyList()
    }

    /// The state after a run; logged only when it changes, never an address.
    fun set(next: String, count: Int) {
        val changed = next != state || count != interfaces
        pending = false
        state = next
        interfaces = count
        if (next == "applied") checked = SystemClock.elapsedRealtime()
        if (changed) {
            val evt = when (next) {
                "applied" -> "applied"
                "off" -> "removed"
                "unavailable" -> "unavailable"
                "unreachable" -> "unreachable"
                else -> "failed"
            }
            Analytics.log("cell_firewall", evt, mapOf("interfaces" to count))
        }
    }

    fun current() = state
}

/// Independent of HOME selection and the Dart engine; never opens a screen.
class CellFirewallReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        if (intent.action in setOf(Intent.ACTION_LOCKED_BOOT_COMPLETED, Intent.ACTION_BOOT_COMPLETED,
                Intent.ACTION_MY_PACKAGE_REPLACED)) CellFirewall.startIfEnabled(context)
    }
}

/// No wake lock or exact alarm: suspended scooters stay asleep.
class CellFirewallService : Service() {
    private val worker = Executors.newSingleThreadScheduledExecutor()
    private var tickerStarted = false
    @Volatile private var lastStart = 0

    override fun onCreate() {
        super.onCreate()
        val manager = getSystemService(NotificationManager::class.java)
        manager.createNotificationChannel(NotificationChannel("cell_firewall", "Mobile data protection", NotificationManager.IMPORTANCE_LOW))
        startForeground(4107, notification("Checking incoming connections"))
    }

    private fun notification(text: String) = Notification.Builder(this, "cell_firewall")
        .setSmallIcon(android.R.drawable.ic_lock_lock)
        .setContentTitle("OpenDash mobile data protection")
        .setContentText(text)
        .setOngoing(true)
        .build()

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        lastStart = startId
        worker.execute { reconcile() }
        if (!tickerStarted) {
            tickerStarted = true
            worker.scheduleWithFixedDelay({ reconcile() }, 60, 60, TimeUnit.SECONDS)
        }
        return START_STICKY
    }

    private fun notify(text: String) =
        getSystemService(NotificationManager::class.java).notify(4107, notification(text))

    private fun reconcile() {
        if (CellFirewall.absent(this)) {
            CellFirewall.set("unavailable", 0)
            stop()
            return
        }
        val on = CellFirewall.enabled(this)
        val devices = CellFirewallRules.devices(CellFirewall.cellularInterfaces(this))
        val count = devices[0].size + devices[1].size
        try {
            val encoded = Base64.encodeToString(CellFirewallRules.script(on, devices).toByteArray(Charsets.UTF_8), Base64.NO_WRAP)
            // The vendor splits arguments on whitespace, without shell quoting.
            // This is one fixed shell argument; only our own script is encoded.
            val output = CellFirewallRpc.execute("sh -c echo\${IFS}$encoded|base64\${IFS}-d|sh")
            val marker = if (on) "OD_CELL_PROTECTED" else "OD_CELL_DISABLED"
            check(output.lineSequence().any { it.trim() == marker }) { "Firewall rules could not be applied" }
            if (on != CellFirewall.enabled(this)) {
                worker.execute { reconcile() }
                return
            }
            CellFirewall.set(if (on) "applied" else "off", if (on) count else 0)
            if (on) notify("Incoming connections over mobile data blocked") else stop()
        } catch (e: CellFirewallRpc.Absent) {
            CellFirewall.markAbsent(this)
            stop()
        } catch (e: java.io.IOException) {
            // No diagnostics service to reach (yet, at boot): tried again in a minute.
            CellFirewall.set("unreachable", count)
            notify("Not applied · trying again")
        } catch (e: Exception) {
            CellFirewall.set("failed", count)
            notify("Not applied · trying again")
        }
    }

    /// A switch back on before this is caught by the check of the setting
    /// just before; one that lands in between is applied at the next start.
    private fun stop() {
        stopForeground(STOP_FOREGROUND_REMOVE)
        stopSelf(lastStart)
    }

    override fun onDestroy() {
        worker.shutdownNow()
        super.onDestroy()
    }

    override fun onBind(intent: Intent?): IBinder? = null
}
