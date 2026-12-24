package `in`.abhijithvijayan.opendash

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.Service
import android.content.Context
import android.content.Intent
import android.graphics.Rect
import android.graphics.Typeface
import android.os.Handler
import android.os.IBinder
import android.os.Looper
import android.os.SystemClock
import android.provider.Settings
import android.view.WindowManager
import `in`.abhijithvijayan.opendash.helper.HelperContract
import `in`.abhijithvijayan.opendash.island.IslandHost
import `in`.abhijithvijayan.opendash.island.IslandModel
import `in`.abhijithvijayan.opendash.island.IslandWindow
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel

internal fun shouldHideIslandOnResume(model: Map<String, Any?>?): Boolean = model?.get("over_self") != true

internal fun helperIslandModel(
    model: Map<String, Any?>?,
    inFront: Boolean,
    drawsIsland: Boolean,
    snap: String,
    stale: Boolean,
): Map<String, Any?>? {
    if (model == null || model["over_self"] == true || inFront || !drawsIsland) return null
    return model + mapOf(HelperContract.K_SNAP to snap, HelperContract.K_STALE to stale)
}

/// The dash island: a glass capsule over an app opened from Apps, showing
/// what Dart tells it to (`lib/state/dash_island.dart`). Every rule about
/// what may be shown or done is Dart's; this draws the model, reports taps
/// and reports what it actually showed. The window and its look are
/// android/island's [IslandWindow], which OpenDash Helper draws too.
///
/// With the helper linked (contract [HelperContract.ISLAND_SINCE] or later)
/// and its service on, the model goes to the helper as well, which draws
/// the island with its row as one accessibility window that Android never
/// hides. Once the helper says its window is up, this one stands aside
/// ([IslandWindow.elsewhere]): it keeps its place, draws nothing, and still
/// hears touches on the app for [BackgroundTouch]. It draws again the moment
/// the helper's goes.
///
/// Two things it decides alone, because they must hold when Dart cannot be
/// asked: it goes away when the display supply is cut ([hide] from
/// [VehicleChannel]), and it stops showing numbers when Dart stops talking.
///
/// Main thread only. [IslandWindow] draws in design pixels scaled to the
/// panel (1280x768 or 800x480); nothing here is in dp.
object DashIsland {
    private const val CHANNEL = "in.abhijithvijayan.opendash.island"
    private const val PREFS = "dash_island"
    private const val STALE_MS = 3_000L
    private const val GONE_MS = 10_000L
    private const val PERF_MS = 60_000L

    private val main = Handler(Looper.getMainLooper())
    private var channel: MethodChannel? = null
    private var app: Context? = null
    private var view: IslandWindow? = null
    private var lastHeard = 0L
    private var shownAt = 0L
    private var stale = false

    /// Dart has gone quiet: nothing it said last is acted on.
    val isStale: Boolean get() = stale
    private var models = 0

    /// The last model Dart sent for over another app; null while none is up.
    private var model: Map<String, Any?>? = null

    /// OpenDash Helper's island window is up: this one stands aside.
    private var helperHosts = false

    /// OpenDash's own activity is resumed. A model sent just before Dart
    /// heard about the resume must not put the window back (seen on a scooter:
    /// three islands of 11-27 ms over the dashboard).
    private var inFront = true
    private var faces: List<Typeface>? = null

    private val watch = object : Runnable {
        override fun run() {
            val v = view ?: return
            main.postDelayed(this, 1000)
            val silent = SystemClock.uptimeMillis() - lastHeard
            if (silent > GONE_MS) {
                hide("dart_silent")
            } else if (silent > STALE_MS && !stale) {
                stale = true
                v.stale = true
                toHelper()
                Analytics.log("island", "stale", mapOf("on" to true, "silent_ms" to silent))
                send("stale", mapOf("on" to true))
            }
        }
    }

    private val perf = object : Runnable {
        override fun run() {
            val v = view ?: return
            main.postDelayed(this, PERF_MS)
            Analytics.log("island", "perf", mapOf("draws" to v.draws, "max_draw_ms" to v.maxDrawNanos / 1_000_000.0, "models" to models, "helper" to helperHosts))
            v.draws = 0
            v.maxDrawNanos = 0
            models = 0
        }
    }

    private val host = object : IslandHost {
        override fun snapFor(model: Map<String, Any?>) = snapOf(model["app"])

        override fun touched() {
            BackgroundTouch.noteTouch()
            send("touch", emptyMap())
        }

        override fun outside() {
            BackgroundTouch.noteTouch()
            send("outside", emptyMap())
        }

        override fun tap(id: String) = tapped(id)

        override fun snapped(model: Map<String, Any?>, snap: String) = saveSnap(snap)

        override fun carried(on: Boolean) {
            HelperBridge.islandMoving(on)
            send("carried", mapOf("on" to on))
        }

        override fun drawn(seq: Int, state: Any?, ghost: Boolean) {
            if (!ghost) send("shown", mapOf("seq" to seq, "state" to state))
        }

        override fun placed(rect: Rect?, holding: Boolean) = HelperBridge.island(rect, holding)

        override fun gesture(kind: String, upUptimeMs: Long, pressMs: Long, travel: Int) = gestured(kind, upUptimeMs, pressMs, travel)

        /// Android hid the window (its installer, the "Default home app"
        /// page). With the helper drawing the island, nothing was lost.
        override fun lost() {
            if (view == null || helperHosts) return
            Analytics.log("island", "hide", mapOf("reason" to "system"))
            send("hidden", mapOf("reason" to "system"))
        }
    }

    /// When the last pull was let go (SystemClock.uptimeMillis), from this
    /// window or the helper's: what an Apps sheet opened by it is timed from.
    @Volatile var lastReleaseUptime = 0L

    fun gestured(kind: String, upUptimeMs: Long, pressMs: Long = -1L, travel: Int = -1) {
        lastReleaseUptime = upUptimeMs
        // Which edge the island keeps to: a pull up is the pull away from a
        // tab tucked to the bottom. Dart decides what that does.
        val snap = view?.snap ?: snapOf(model?.get("app"))
        val args = mutableMapOf<String, Any?>("kind" to kind, "up" to upUptimeMs, "edge" to edgeOf(snap))
        if (pressMs >= 0) args["ms"] = pressMs
        if (travel >= 0) args["travel"] = travel
        send("gesture", args)
    }

    private fun edgeOf(snap: String) = if (snap.startsWith("b")) "bottom" else "top"

    /// The edge last told to Dart, which words its pulls and guide by it.
    private var toldEdge: String? = null

    private fun tellEdge(snap: String) {
        val edge = edgeOf(snap)
        if (edge == toldEdge) return
        toldEdge = edge
        send("edge", mapOf("edge" to edge))
    }

    fun attach(context: Context, messenger: BinaryMessenger) {
        app = context.applicationContext
        toldEdge = null
        prefs()?.safeString("snap", null)?.let(HelperBridge::anchor)
        main.post { faces(context.applicationContext) }
        // An engine that is being replaced no longer speaks for the island.
        channel?.setMethodCallHandler(null)
        channel = MethodChannel(messenger, CHANNEL).also {
            it.setMethodCallHandler { call, result ->
                when (call.method) {
                    "set" -> @Suppress("UNCHECKED_CAST") set(IslandModel.onUptime(call.arguments as Map<String, Any?>, SystemClock.uptimeMillis()))
                    "hide" -> hide(call.argument<String>("reason") ?: "dart")
                    "ping" -> heard()
                    "helper_state" -> @Suppress("UNCHECKED_CAST") HelperBridge.dart(call.arguments as Map<String, Any?>)
                }
                result.success(null)
            }
        }
    }

    /// OpenDash stopped, or started again, being the top resumed activity.
    /// Whether that means an app it opened is in front is Dart's to say
    /// (`DashIsland._applyCover`); a model Dart sends for it is drawn at
    /// once, not dropped for arriving before onPause.
    fun covered(on: Boolean) {
        if (on) inFront = false
        send("covered", mapOf("on" to on))
    }

    fun foreground(resumed: Boolean) {
        inFront = resumed
        // Do not wait for Dart's next model update to remove the Helper
        // overlay. On Back, the activity can resume while Helper still owns
        // its old window; that window can flash over the dashboard during
        // the lifecycle handoff.
        toHelper()
        if (resumed && shouldHideIslandOnResume(model)) hide("foreground")
    }

    /// Loading the variable font took most of the 650 ms the first island
    /// needed on the scooter; later ones took 100 ms.
    private fun faces(context: Context): List<Typeface> = faces ?: IslandWindow.FACES.map {
        try {
            Typeface.Builder(context.assets, "flutter_assets/assets/fonts/Archivo-Variable.ttf").setFontVariationSettings(it).build()
        } catch (_: Exception) {
            Typeface.DEFAULT_BOLD
        }
    }.also { faces = it }

    fun detach() {
        hide("engine_gone")
        channel?.setMethodCallHandler(null)
        channel = null
    }

    private fun heard() {
        lastHeard = SystemClock.uptimeMillis()
        if (stale) {
            stale = false
            view?.stale = false
            toHelper()
            Analytics.log("island", "stale", mapOf("on" to false))
            send("stale", mapOf("on" to false))
        }
    }

    private fun prefs() = app?.getSharedPreferences(PREFS, Context.MODE_PRIVATE)

    private fun snapOf(app: Any?): String {
        val prefs = prefs() ?: return "tc"
        prefs.safeString("snap", null)?.let { return it }
        // Older builds saved one anchor per app and did not record drag times.
        // Preserve the Diagnostics choice first, then the current app's.
        val saved = prefs.safeString("snap_diagnostics-ride", null)
            ?: prefs.safeString("snap_$app", null)
            ?: prefs.all.toSortedMap().entries.firstOrNull { it.key.startsWith("snap_") }?.value as? String
            ?: "tc"
        prefs.edit().putString("snap", saved).apply()
        return saved
    }

    private fun saveSnap(snap: String) {
        prefs()?.edit()?.putString("snap", snap)?.apply()
        HelperBridge.anchor(snap)
        tellEdge(snap)
        Analytics.log("island", "drag", mapOf("snap" to snap, "helper" to helperHosts))
    }

    private fun set(next: Map<String, Any?>) {
        val context = app ?: return
        heard()
        models++
        tellEdge(view?.snap ?: snapOf(next["app"]))
        // Dart's word that the rider is still there (dash_island.dart,
        // `_present`); never while the dashboard itself is in front.
        BackgroundTouch.awake = !inFront && next["awake"] == true
        // Normally the island only shows over another app; `over_self` lets it
        // draw over OpenDash's own screen too (the Diagnostics tab, which
        // covers the dial while riding). TYPE_APPLICATION_OVERLAY
        // floats above our activity, so the same view renders on top.
        if (inFront && next["over_self"] != true) return
        HelperBridge.anchor(snapOf(next["app"]))
        model = next
        if (next["over_self"] == true) hosted(false)
        toHelper()
        val existing = view
        if (existing != null) {
            existing.show(next)
            return
        }
        if (!Settings.canDrawOverlays(context)) {
            Analytics.log("island", "hide", mapOf("reason" to "no_permission"))
            send("hidden", mapOf("reason" to "no_permission"))
            return
        }
        val wm = context.getSystemService(Context.WINDOW_SERVICE) as WindowManager
        val v = IslandWindow(context, wm, WindowManager.LayoutParams.TYPE_APPLICATION_OVERLAY, faces(context), host)
        v.elsewhere = helperHosts
        try {
            v.addTo(next)
        } catch (e: Exception) {
            Analytics.log("island", "hide", mapOf("reason" to "add_failed", "error" to e.toString()))
            send("hidden", mapOf("reason" to "add_failed"))
            return
        }
        view = v
        shownAt = SystemClock.uptimeMillis()
        BackgroundTouch.start(context)
        IslandService.start(context)
        main.postDelayed(watch, 1000)
        main.postDelayed(perf, PERF_MS)
        Analytics.log("island", "show", mapOf("app" to next["app"], "snap" to v.snap, "helper" to helperHosts))
    }

    fun hide(reason: String) {
        model = null
        // The helper's island goes with this one; until it says another is
        // up, a new one here draws itself.
        toHelper()
        helperHosts = false
        val v = view ?: return
        val context = app ?: return
        view = null
        stale = false
        main.removeCallbacks(watch)
        main.removeCallbacks(perf)
        BackgroundTouch.stop()
        IslandService.stop(context)
        v.remove()
        Analytics.log("island", "hide", mapOf("reason" to reason, "shown_ms" to SystemClock.uptimeMillis() - shownAt))
        send("hidden", mapOf("reason" to reason))
    }

    /// What the helper is to draw: the model, where its app's island was
    /// left, and whether Dart has gone quiet. Nothing while OpenDash is in
    /// front (the helper never draws over it), or for a helper too old to
    /// draw islands.
    private fun toHelper() {
        val m = model
        val helperModel = helperIslandModel(
            m,
            inFront,
            HelperBridge.drawsIsland,
            m?.let { snapOf(it["app"]) } ?: "tc",
            stale,
        )
        HelperBridge.islandModel(helperModel)
        HelperBridge.islandUp(m != null && m["over_self"] != true && !inFront)
    }

    /// The helper came, went, or turned its service on or off.
    fun helperChanged() = main.post {
        if (!HelperBridge.drawsIsland) hosted(false)
        toHelper()
    }

    /// The helper's island window came up (it drew its first frame), or went.
    private fun hosted(on: Boolean) {
        if (on == helperHosts) return
        helperHosts = on
        view?.elsewhere = on
        Analytics.log("island", "helper", mapOf("hosts" to on))
    }

    /// What happened on the island the helper draws: the same as on this
    /// window's own.
    fun helperEvent(
        event: String?,
        id: String?,
        snap: String?,
        seq: Int,
        state: Any?,
        on: Boolean,
        kind: String? = null,
        up: Long = 0L,
        choice: String? = null,
        pressMs: Long = -1L,
        travel: Int = -1,
    ) = main.post {
        when (event) {
            HelperContract.EV_HOSTED -> hosted(on && !inFront && model != null && model?.get("over_self") != true)
            HelperContract.EV_DRAWN -> if (model != null) send("shown", mapOf("seq" to seq, "state" to state))
            HelperContract.EV_CARRIED -> send("carried", mapOf("on" to on))
            HelperContract.EV_TOUCH -> host.touched()
            HelperContract.EV_OUTSIDE -> host.outside()
            HelperContract.EV_TAP -> if (model != null && id != null) tapped(id)
            HelperContract.EV_PULL -> if (model != null && kind != null) gestured(kind, up, pressMs, travel)
            HelperContract.EV_GUIDE -> if (model != null && choice != null) send("guide", mapOf("choice" to choice))
            HelperContract.EV_SNAP -> if (snap != null) {
                saveSnap(snap)
                view?.snapTo(snap)
                // A window the helper puts up again finds it there too.
                toHelper()
            }
        }
    }

    /// [BackgroundTouch] told the vehicle the rider is there.
    fun present() = send("present", emptyMap())

    /// The island's Back service came or went. Android connects it seconds
    /// after OpenDash starts, after Dart has first looked (seen on the
    /// emulator: +6.7 s), so Dart is told and looks again.
    fun backService(connected: Boolean) = main.post { send("back_service", mapOf("connected" to connected)) }

    /// A button on the helper's row that stands for a tap on the island.
    fun helperTap(id: String) = main.post { if (model != null) tapped(id) }

    fun helperDashboard() = main.post { send("dashboard", emptyMap()) }

    /// OpenDash Helper came, went or answered (HelperBridge).
    fun helper(state: Map<String, Any?>) = main.post { send("helper", state) }

    private fun send(method: String, args: Map<String, Any?>) {
        try {
            channel?.invokeMethod(method, args)
        } catch (_: Exception) {
        }
    }

    private fun tapped(id: String) {
        val context = app ?: return
        if (stale) {
            // Dart is not answering: the only thing a tap can safely do.
            try {
                ReturnOverlay.bringToFront(context)
            } catch (_: Exception) {
            }
            return
        }
        send("tap", mapOf("id" to id))
    }
}

/// Keeps the process out of the low-memory killer's reach while another
/// app is in front: a visible overlay does that by itself, but Android
/// hides overlays over its installer and permission screens, and the
/// island hides itself too. Does no work.
class IslandService : Service() {
    companion object {
        private const val CHANNEL_ID = "island"
        private const val STOP = "stop"

        fun start(context: Context) {
            try {
                context.startForegroundService(Intent(context, IslandService::class.java))
            } catch (e: Exception) {
                Analytics.log("island", "service_error", mapOf("error" to e.toString()))
            }
        }

        /// Through the service itself, not `stopService`: stopping one that
        /// was asked to start but has not yet called `startForeground`
        /// crashes the process on Android 8 to 11.
        fun stop(context: Context) {
            try {
                context.startForegroundService(Intent(context, IslandService::class.java).setAction(STOP))
            } catch (e: Exception) {
                Analytics.log("island", "service_error", mapOf("error" to e.toString()))
            }
        }
    }

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        val manager = getSystemService(NotificationManager::class.java)
        manager.createNotificationChannel(NotificationChannel(CHANNEL_ID, "Over other apps", NotificationManager.IMPORTANCE_MIN))
        startForeground(
            1,
            Notification.Builder(this, CHANNEL_ID)
                .setSmallIcon(R.mipmap.ic_launcher)
                .setContentTitle("OpenDash is running over another app")
                .build(),
        )
        if (intent?.action == STOP) {
            @Suppress("DEPRECATION") stopForeground(true)
            stopSelf()
        }
        return START_NOT_STICKY
    }
}
