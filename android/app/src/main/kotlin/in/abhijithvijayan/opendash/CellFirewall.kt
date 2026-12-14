package `in`.abhijithvijayan.opendash

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.Service
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.os.Build
import android.os.IBinder
import android.os.SystemClock
import android.util.Base64
import java.util.concurrent.Executors
import java.util.concurrent.TimeUnit

/** Preference lives outside Flutter so a headless boot can restore protection. */
internal object CellFirewall {
    private const val PREFS = "opendash_cell_firewall"
    private fun prefs(context: Context) = context.createDeviceProtectedStorageContext()
        .getSharedPreferences(PREFS, Context.MODE_PRIVATE)

    fun supported() = Build.VERSION.SDK_INT == 29 && Build.MODEL == "msm8953 for arm64"
    fun enabled(context: Context) = prefs(context).safeBoolean("enabled", false)

    @Volatile private var active = false
    @Volatile private var checked = 0L
    @Volatile private var error: String? = null

    fun status(context: Context): Map<String, Any?> = mapOf(
        "supported" to supported(), "enabled" to enabled(context),
        "active" to (enabled(context) && active && SystemClock.elapsedRealtime() - checked < 150_000),
        "error" to error,
    )

    fun startIfEnabled(context: Context) {
        if (supported() && enabled(context)) start(context)
    }

    fun setEnabled(context: Context, on: Boolean): Map<String, Any?> {
        check(supported()) { "This scooter profile has not been checked" }
        // Save the desired state first. A crash cannot resurrect an old enable.
        check(prefs(context).edit().putBoolean("enabled", on).commit()) { "Could not save setting" }
        active = false
        error = null
        start(context)
        return status(context)
    }

    private fun start(context: Context) {
        try {
            context.startForegroundService(Intent(context, CellFirewallService::class.java))
        } catch (e: RuntimeException) {
            failed("Could not start protection")
        }
    }

    fun applied(on: Boolean) {
        active = on
        checked = SystemClock.elapsedRealtime()
        error = null
    }

    fun failed(message: String) {
        active = false
        error = message
    }
}

/** Independent of HOME selection and the Dart engine; never opens a screen. */
class CellFirewallReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        if (intent.action in setOf(Intent.ACTION_LOCKED_BOOT_COMPLETED, Intent.ACTION_BOOT_COMPLETED,
                Intent.ACTION_MY_PACKAGE_REPLACED)) CellFirewall.startIfEnabled(context)
    }
}

/** No wake lock or exact alarm: suspended scooters stay asleep. */
class CellFirewallService : Service() {
    private val worker = Executors.newSingleThreadScheduledExecutor()
    private var tickerStarted = false
    @Volatile private var lastStart = 0

    override fun onCreate() {
        super.onCreate()
        val manager = getSystemService(NotificationManager::class.java)
        manager.createNotificationChannel(NotificationChannel("cell_firewall", "eSIM protection", NotificationManager.IMPORTANCE_LOW))
        startForeground(4107, notification("Checking incoming connections"))
    }

    private fun notification(text: String) = Notification.Builder(this, "cell_firewall")
        .setSmallIcon(android.R.drawable.ic_lock_lock)
        .setContentTitle("OpenDash eSIM protection")
        .setContentText(text)
        .setOngoing(true)
        .build()

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        lastStart = startId
        worker.execute { reconcile(startId) }
        if (!tickerStarted) {
            tickerStarted = true
            worker.scheduleWithFixedDelay({ reconcile(lastStart) }, 60, 60, TimeUnit.SECONDS)
        }
        return START_STICKY
    }

    private fun reconcile(startId: Int) {
        if (!CellFirewall.supported()) { stopSelf(startId); return }
        val on = CellFirewall.enabled(this)
        try {
            val encoded = Base64.encodeToString(CellFirewallRules.script(on).toByteArray(Charsets.UTF_8), Base64.NO_WRAP)
            // The vendor splits arguments on whitespace, without shell quoting.
            // This is one fixed shell argument; only our own script is encoded.
            val output = CellFirewallRpc.execute("sh -c echo\${IFS}$encoded|base64\${IFS}-d|sh")
            val marker = if (on) "OD_CELL_PROTECTED" else "OD_CELL_DISABLED"
            check(output.lineSequence().any { it.trim() == marker }) { "Firewall rules could not be applied" }
            CellFirewall.applied(on)
            if (on != CellFirewall.enabled(this)) {
                worker.execute { reconcile(lastStart) }
                return
            }
            getSystemService(NotificationManager::class.java).notify(4107,
                notification(if (on) "Incoming cellular connections blocked" else "Protection disabled"))
            if (!on) { stopForeground(true); stopSelf(startId) }
        } catch (e: Exception) {
            CellFirewall.failed("Could not verify firewall rules; retrying")
            getSystemService(NotificationManager::class.java).notify(4107, notification("Protection unverified · retrying"))
        }
    }

    override fun onDestroy() {
        worker.shutdownNow()
        super.onDestroy()
    }

    override fun onBind(intent: Intent?): IBinder? = null
}
