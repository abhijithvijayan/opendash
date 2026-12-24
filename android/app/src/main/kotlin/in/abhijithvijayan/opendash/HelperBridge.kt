package `in`.abhijithvijayan.opendash

import android.content.BroadcastReceiver
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.content.ServiceConnection
import android.app.PendingIntent
import android.content.pm.PackageInstaller
import android.content.pm.PackageManager
import android.graphics.Rect
import android.os.Build
import android.os.Bundle
import android.os.Handler
import android.os.IBinder
import android.os.Looper
import android.os.Message
import android.os.Messenger
import android.os.SystemClock
import `in`.abhijithvijayan.opendash.helper.HelperContract
import `in`.abhijithvijayan.opendash.island.IslandModel
import java.io.File

/// OpenDash's end of the link to OpenDash Helper (android/helper), the
/// separate app that keeps the way back on screen and offers recovery when
/// OpenDash is gone. OpenDash tells it what it knows (locked, moving, in
/// front, where the island is) and, from contract
/// [HelperContract.ISLAND_SINCE] on, hands it the island's model to draw;
/// the helper decides nothing from OpenDash's side and OpenDash decides
/// nothing from the helper's, except that the island drops its own way back
/// while the helper is connected (Dart). Taps on the island the helper
/// draws come back here and go to Dart as taps on OpenDash's own.
object HelperBridge {
    private val main = Handler(Looper.getMainLooper())
    private var app: Context? = null
    private var service: Messenger? = null
    private var bound = false

    var connected = false
        private set
    var version = 0
        private set
    var accessibilityOn = false
        private set

    private val dart = Bundle()
    private var islandRect: Rect? = null
    private var attention = false
    private var lastMoving = 0L
    private var lastSent: String? = null

    /// The helper can draw the island, and its service is on to do it.
    val drawsIsland: Boolean get() = service != null && connected && accessibilityOn && version >= HelperContract.ISLAND_SINCE

    /// The helper can press Android's Back for OpenDash ([HelperContract.MSG_BACK]).
    val canBack: Boolean get() = service != null && connected && accessibilityOn && version >= HelperContract.BACK_SINCE

    /// Asks the helper for Android's Back; false when it cannot. Its answer
    /// ([HelperContract.EV_BACK]) is logged as `helper.back`.
    fun back(): Boolean {
        if (!canBack) return false
        send(HelperContract.MSG_BACK, Bundle.EMPTY)
        return true
    }

    private val inbox = Messenger(Handler(Looper.getMainLooper()) { msg ->
        val d = msg.data
        when (msg.what) {
            HelperContract.MSG_WELCOME -> {
                val was = connected to accessibilityOn
                main.removeCallbacks(stalled)
                stalls = 0
                linkLogged = null
                connected = true
                version = d.getInt(HelperContract.K_VERSION)
                accessibilityOn = d.getBoolean(HelperContract.K_ACCESSIBILITY)
                if (was != (connected to accessibilityOn)) Analytics.log("helper", "link", mapOf("state" to "welcome", "version" to version, "a11y" to accessibilityOn))
                tell()
                DashIsland.helperChanged()
            }
            HelperContract.MSG_ISLAND_EVENT -> if (d.getString(HelperContract.K_EVENT) == HelperContract.EV_BACK) {
                Analytics.log("helper", "back", mapOf("pressed" to d.getBoolean(HelperContract.K_ON)))
            } else DashIsland.helperEvent(
                event = d.getString(HelperContract.K_EVENT),
                id = d.getString(HelperContract.K_ID),
                snap = d.getString(HelperContract.K_SNAP),
                seq = d.getInt(HelperContract.K_SEQ, -1),
                state = d.getString(HelperContract.K_STATE),
                on = d.getBoolean(HelperContract.K_ON),
                kind = d.getString(HelperContract.K_KIND),
                up = d.getLong(HelperContract.K_UP),
                choice = d.getString(HelperContract.K_CHOICE),
                pressMs = d.getLong(HelperContract.K_PRESS_MS, -1L),
                travel = d.getInt(HelperContract.K_TRAVEL, -1),
            )
            HelperContract.MSG_TAP -> {
                val id = d.getString(HelperContract.K_ID)
                Analytics.log("ui", "tap", mapOf("id" to "helper-$id"))
                // The row's Apps key (sent as "more", its id from when it read
                // More): Dart opens the Apps sheet. Not a "row" tap: over
                // Android's own screens that tap is the way back.
                if (id == "more" || id == "apps") DashIsland.helperTap(id)
                if (id == "dashboard") {
                    AppsOverlay.dashboardAsked()
                    DashIsland.helperDashboard()
                }
            }
            HelperContract.MSG_RECOVERY -> Analytics.log("helper", "recovery", mapOf(
                "cause" to d.getString(HelperContract.K_CAUSE),
                "shown_at" to d.getLong(HelperContract.K_SHOWN_AT),
                "choice" to d.getString(HelperContract.K_CHOICE),
            ))
        }
        true
    })

    /// From the main thread, so a dashboard whose main thread hangs (a leak,
    /// a freeze) falls silent and the helper offers the way out.
    private val ping = object : Runnable {
        override fun run() {
            if (service == null) return
            send(HelperContract.MSG_PING, Bundle.EMPTY)
            main.postDelayed(this, HelperContract.PING_MS)
        }
    }

    private val connection = object : ServiceConnection {
        override fun onServiceConnected(name: ComponentName?, binder: IBinder?) {
            binder ?: return
            val m = Messenger(binder)
            service = m
            lastIsland = null
            hello()
            main.removeCallbacks(ping)
            main.postDelayed(ping, HelperContract.PING_MS)
        }

        override fun onServiceDisconnected(name: ComponentName?) {
            service = null
            connected = false
            Analytics.log("helper", "link", mapOf("state" to "lost"))
            tell()
            DashIsland.helperChanged()
        }

        override fun onBindingDied(name: ComponentName?) {
            unbind()
            main.postDelayed({ bind() }, 1000)
        }

        override fun onNullBinding(name: ComponentName?) = unbind()
    }

    /// A helper installed, updated or removed while OpenDash runs.
    private val packages = object : BroadcastReceiver() {
        override fun onReceive(context: Context, intent: Intent) {
            if (intent.data?.schemeSpecificPart != HelperContract.HELPER) return
            unbind()
            bind()
            tell()
        }
    }

    fun attach(context: Context) {
        toldDart = false // The new Flutter engine needs its own initial status.
        if (app != null) return
        app = context.applicationContext
        context.applicationContext.registerReceiver(packages, IntentFilter().apply {
            addAction(Intent.ACTION_PACKAGE_ADDED)
            addAction(Intent.ACTION_PACKAGE_REPLACED)
            addAction(Intent.ACTION_PACKAGE_REMOVED)
            addDataScheme("package")
        })
        bind()
    }

    /// Called when OpenDash comes to the front, to pick up a helper that
    /// was not there before, and one Android switched on or off meanwhile
    /// (the rider on Android's own page). A link asked for that never came
    /// is asked for again.
    fun ensure() {
        if (!bound) {
            bind()
        } else if (!connected && SystemClock.elapsedRealtime() - boundAt >= LINK_WAIT_MS) {
            unbind()
            bind()
        }
        tell()
    }

    /// The link asked for and not answered: on a Gen 3 after a memory
    /// crash it never came, for six hours, and nothing said so; OpenDash
    /// only asked again when it thought it was not already asking
    /// (2026-12-14). Asked again after [LINK_WAIT_MS], then less often.
    private var boundAt = 0L
    private var stalls = 0
    private const val LINK_WAIT_MS = 5_000L
    private const val LINK_WAIT_MAX_MS = 120_000L
    private val stalled = Runnable {
        if (!connected) {
            stalls++
            linkLog(if (bound) "stalled" else "bind_failed")
            unbind()
            bind()
            // Android may have the helper running again by now (it restarts
            // a killed accessibility service by itself): Dart hears it.
            tell()
        }
    }

    /// The last link state logged: a retry that fails the same way again is
    /// not a new line.
    private var linkLogged: String? = null

    private fun linkLog(state: String) {
        val running = running(app)
        if (linkLogged == "$state $running") return
        linkLogged = "$state $running"
        Analytics.log("helper", "link", mapOf("state" to state, "attempt" to stalls, "running" to running))
    }

    /// Android itself lists the helper's accessibility service as running:
    /// what Android's own page shows, whatever the link says.
    fun running(context: Context?): Boolean = try {
        val am = context?.getSystemService(android.view.accessibility.AccessibilityManager::class.java)
        am?.getEnabledAccessibilityServiceList(android.accessibilityservice.AccessibilityServiceInfo.FEEDBACK_ALL_MASK)
            ?.any { it.resolveInfo?.serviceInfo?.packageName == HelperContract.HELPER } == true
    } catch (_: RuntimeException) {
        false
    }

    private fun bind() {
        val context = app ?: return
        if (bound) return
        if (installedVersion(context) < 0) return
        bound = try {
            context.bindService(Intent().setClassName(HelperContract.HELPER, HelperContract.SERVICE), connection, Context.BIND_AUTO_CREATE)
        } catch (e: SecurityException) {
            // Signed with another key: not ours to talk to.
            Analytics.log("helper", "link", mapOf("state" to "refused"))
            false
        }
        if (bound) boundAt = SystemClock.elapsedRealtime() else linkLog("bind_failed")
        // Asked again if it does not come, refused or not answered alike.
        main.removeCallbacks(stalled)
        main.postDelayed(stalled, minOf(LINK_WAIT_MS shl minOf(stalls, 5), LINK_WAIT_MAX_MS))
        if (!bound) {
            try {
                context.unbindService(connection)
            } catch (_: Exception) {
            }
        }
    }

    private fun unbind() {
        val context = app ?: return
        if (bound) {
            try {
                context.unbindService(connection)
            } catch (_: Exception) {
            }
        }
        bound = false
        service = null
        if (connected) {
            connected = false
            tell()
        }
        DashIsland.helperChanged()
    }

    fun installedVersion(context: Context): Long = try {
        context.packageManager.getPackageInfo(HelperContract.HELPER, 0).longVersionCode
    } catch (_: PackageManager.NameNotFoundException) {
        -1
    }

    /// The helper this build carries (android/app/build.gradle.kts copies
    /// it in), or null in a build without one. A copy for one use: the
    /// caller deletes it.
    private fun bundled(context: Context, name: String): File? {
        val file = File(context.cacheDir, "helper/$name")
        return try {
            file.parentFile?.mkdirs()
            context.assets.open(BUNDLED).use { input -> file.outputStream().use { input.copyTo(it) } }
            file
        } catch (_: Exception) {
            null
        }
    }

    private var bundledCode: Long? = null

    fun bundledVersion(context: Context): Long = bundledCode ?: run {
        val file = bundled(context, "version.apk")
        val code = file?.let { context.packageManager.getPackageArchiveInfo(it.path, 0)?.longVersionCode } ?: -1L
        file?.delete()
        bundledCode = code
        code
    }

    /// A helper session handed to Android and not yet answered: its
    /// confirmation once Android sends it, and the call waiting on it, if
    /// one still does.
    private class Pending(val id: Int, val committedAt: Long) {
        var confirm: Intent? = null
        var shownAt = 0L
        var done: ((String) -> Unit)? = null
        var askedAt = 0L
    }

    private var pending: Pending? = null
    private var front = false
    private var frontAt = 0L

    /// OpenDash's own screen came to the front (resumed) or left it.
    fun front(on: Boolean) {
        front = on
        if (on) frontAt = SystemClock.elapsedRealtime()
        // Paused is never the top resumed activity, whatever came before.
        if (!on) top = false
        sendState()
    }

    private var top = false

    /// Android made OpenDash's activity the top resumed one, or took that
    /// away. The helper hears it as Android's word ([HelperContract.K_OWN_TOP]):
    /// Android does not always name the activity to it when the dashboard
    /// comes back from behind an app.
    fun top(on: Boolean) {
        top = on
        if (on) frontAt = SystemClock.elapsedRealtime()
        sendState()
    }

    /// Answers with what Android's installer said (`HelperInstallFlow`):
    /// installed, cancelled or refused; "waiting" when the confirmation was
    /// left without an answer (a later answer still reaches Dart, as the
    /// helper's status); "failed" when nothing could be handed over. A
    /// request while a session stands brings its confirmation back.
    // TODO(helper-install): opening the confirmation in OpenDash's task, bringing it back and the "waiting" answer
    // are not yet seen on a scooter. After a flash, look for helper.install {state: confirm_shown, in: task}, and for
    // reopened / waiting / restarted after the rider leaves Android's screen without answering. A cancelled update of
    // OpenDash should log helper.update_over {reason: cancelled}, and the helper then show no "update didn't finish".
    fun installBundled(context: Context, done: (String) -> Unit) {
        val installer = context.packageManager.packageInstaller
        val now = SystemClock.elapsedRealtime()
        val p = pending
        val alive = p != null && installer.getSessionInfo(p.id) != null
        when (HelperInstallFlow.request(p != null, alive, p?.confirm != null, now - (p?.committedAt ?: now))) {
            HelperInstallFlow.Request.REOPEN -> {
                p!!
                answer(p, HelperInstallFlow.WAITING)
                wait(p, done)
                try {
                    val opened = InstallConfirm.open(context, p.confirm!!)
                    p.shownAt = SystemClock.elapsedRealtime()
                    Analytics.log("helper", "install", mapOf("state" to "reopened", "in" to opened))
                    return
                } catch (e: Exception) {
                    Analytics.log("helper", "install", mapOf("state" to "reopen_failed", "error" to e.javaClass.simpleName))
                    p.done = null
                    pending = null
                    runCatching { installer.abandonSession(p.id) }
                }
            }
            HelperInstallFlow.Request.JOIN -> {
                p!!
                answer(p, HelperInstallFlow.WAITING)
                wait(p, done)
                Analytics.log("helper", "install", mapOf("state" to "joined"))
                return
            }
            HelperInstallFlow.Request.RESTART -> {
                p!!
                Analytics.log("helper", "install", mapOf("state" to "restarted", "reason" to "no_confirm"))
                pending = null
                answer(p, HelperInstallFlow.WAITING)
                runCatching { installer.abandonSession(p.id) }
            }
            HelperInstallFlow.Request.FRESH -> if (p != null) {
                // Its session ended without an answer reaching this process.
                Analytics.log("helper", "install", mapOf("state" to "lost"))
                pending = null
                answer(p, HelperInstallFlow.FAILED)
            }
        }
        val file = bundled(context, "helper.apk")
        if (file == null) {
            Analytics.log("helper", "install", mapOf("state" to "failed", "error" to "no_bundled"))
            return done(HelperInstallFlow.FAILED)
        }
        var sessionId: Int? = null
        try {
            val params = PackageInstaller.SessionParams(PackageInstaller.SessionParams.MODE_FULL_INSTALL)
            params.setAppPackageName(HelperContract.HELPER)
            val id = installer.createSession(params)
            sessionId = id
            installer.openSession(id).use { session ->
                file.inputStream().use { input ->
                    session.openWrite("helper", 0, file.length()).use { out ->
                        input.copyTo(out)
                        session.fsync(out)
                    }
                }
                val flags = PendingIntent.FLAG_UPDATE_CURRENT or (if (Build.VERSION.SDK_INT >= 31) PendingIntent.FLAG_MUTABLE else 0)
                val appContext = context.applicationContext
                val result = PendingIntent.getBroadcast(appContext, id, Intent(appContext, HelperInstallReceiver::class.java), flags)
                val next = Pending(id, SystemClock.elapsedRealtime())
                pending = next
                wait(next, done)
                session.commit(result.intentSender)
            }
            Analytics.log("helper", "install", mapOf("state" to "handed", "to" to bundledVersion(context), "from" to installedVersion(context)))
        } catch (e: Exception) {
            val p2 = pending
            pending = null
            sessionId?.let { runCatching { installer.abandonSession(it) } }
            Analytics.log("helper", "install", mapOf("state" to "failed", "error" to e.javaClass.simpleName))
            if (p2 != null && p2.id == sessionId) answer(p2, HelperInstallFlow.FAILED) else done(HelperInstallFlow.FAILED)
        } finally {
            // The session holds its own copy once written.
            file.delete()
        }
    }

    private fun wait(p: Pending, done: (String) -> Unit) {
        p.done = done
        p.askedAt = SystemClock.elapsedRealtime()
        main.removeCallbacks(settle)
        main.postDelayed(settle, 1000)
    }

    private fun answer(p: Pending, result: String) {
        val d = p.done ?: return
        p.done = null
        main.post { d(result) }
    }

    /// Once a second while a call waits: ends it once OpenDash is back in
    /// front without an answer, or after the longest wait. "waiting" when
    /// the confirmation was opened; "failed" when Android never sent one
    /// (the next request then commits a fresh session).
    private val settle = object : Runnable {
        override fun run() {
            val p = pending ?: return
            if (p.done == null) return
            val now = SystemClock.elapsedRealtime()
            val shown = p.shownAt > 0
            val frontFor = if (front) now - maxOf(frontAt, if (shown) p.shownAt else p.askedAt) else -1
            if (HelperInstallFlow.settle(waiting = true, frontForMs = frontFor, waitedMs = now - p.askedAt)) {
                Analytics.log("helper", "install", mapOf("state" to if (shown) "waiting" else "no_confirm", "front" to front, "shown" to shown))
                answer(p, if (shown) HelperInstallFlow.WAITING else HelperInstallFlow.FAILED)
                return
            }
            main.postDelayed(this, 1000)
        }
    }

    /// Android sent the session's confirmation: kept, so a later request can
    /// bring it back, and opened over OpenDash.
    fun confirm(context: Context, id: Int, confirm: Intent?) {
        val p = pending?.takeIf { it.id == id }
        try {
            confirm!!
            p?.confirm = Intent(confirm)
            val opened = InstallConfirm.open(context, confirm)
            p?.shownAt = SystemClock.elapsedRealtime()
            Analytics.log("helper", "install", mapOf("state" to "confirm_shown", "in" to opened))
        } catch (e: Exception) {
            Analytics.log("helper", "install", mapOf("state" to "confirm_failed", "error" to e.javaClass.simpleName))
            runCatching { context.packageManager.packageInstaller.abandonSession(id) }
            installFinished(id, HelperInstallFlow.FAILED)
        }
    }

    fun installFinished(id: Int, result: String) {
        val p = pending
        // Its call may have ended as "waiting": the status still changes.
        tell()
        if (p == null || p.id != id) return
        pending = null
        // Deliver the updated helper status to Dart before resolving the
        // method call, so callers reading helperStatusProvider see it at once.
        answer(p, result)
    }

    /// OpenDash's own updater is about to replace OpenDash: what follows is an
    /// update, not a crash, and the helper says so. Announced before
    /// Android's confirmation, as nothing runs here once the install starts.
    fun updating(expectMs: Long) {
        send(HelperContract.MSG_UPDATING, Bundle().apply { putLong(HelperContract.K_EXPECT_MS, expectMs) })
        main.removeCallbacks(updateCheck)
        main.postDelayed(updateCheck, expectMs + UPDATE_SLACK_MS)
    }

    /// The update announced did not happen (cancelled, refused, or OpenDash
    /// still runs long after it): the helper hears OpenDash link again,
    /// which ends its update mode (`Updates.over` in the helper's `Hub.hello`).
    /// Otherwise it would take OpenDash's next stop for an update that
    /// did not finish (audit 2026-12-05 C1).
    fun updateOver(reason: String) {
        main.post {
            main.removeCallbacks(updateCheck)
            Analytics.log("helper", "update_over", mapOf("reason" to reason))
            hello()
        }
    }

    private val updateCheck = Runnable { updateOver("still_running") }

    /// The helper's own "the update did not finish" comes a minute after
    /// what was expected (`Updates.SLACK_MS`); a little before it, OpenDash
    /// is still here and says so.
    private const val UPDATE_SLACK_MS = 45_000L

    private const val BUNDLED = "helper/helper.apk"
    private var toldDart = false

    /// What Dart knows: locked, moving, in front, the theme's colours, the
    /// projection apps' packages.
    fun dart(state: Map<String, Any?>) {
        // Dart's first word: it is listening now, so it hears where the
        // helper stands even if nothing changes.
        if (!toldDart) {
            toldDart = true
            tell()
        }
        // Dart asks for a fresh reading (after switching the helper on).
        (state["ask"] as? Number)?.toInt()?.let { n ->
            if (n != lastAsk) {
                lastAsk = n
                if (n > 0) main.post { ensure() }
            }
        }
        val moving = state[HelperContract.K_MOVING] == true
        if (moving || dart.getBoolean(HelperContract.K_MOVING, false)) lastMoving = SystemClock.elapsedRealtime()
        for ((k, v) in state) {
            when (v) {
                is Boolean -> dart.putBoolean(k, v)
                is Int -> dart.putInt(k, v)
                is Long -> dart.putInt(k, v.toInt())
                is List<*> -> dart.putStringArray(k, v.filterIsInstance<String>().toTypedArray())
            }
        }
        sendState()
    }

    private var lastAsk = 0
    private var islandMoving = false

    /// The rider picked the island up (true) or it has landed (false).
    fun islandMoving(on: Boolean) {
        if (on == islandMoving) return
        islandMoving = on
        sendState()
    }

    /// Where the island is (null when it is not up), and whether an alert
    /// or the open panel holds it.
    fun island(rect: Rect?, holding: Boolean) {
        if (rect == islandRect && holding == attention) return
        islandRect = rect?.let { Rect(it) }
        attention = holding
        sendState()
    }

    private var islandUp = false

    /// An island model is up for the app in front, whoever draws it.
    fun islandUp(on: Boolean) {
        if (on == islandUp) return
        islandUp = on
        sendState()
    }

    private var lastIsland: String? = null

    /// The island for the helper to draw, or null for none. Sent only when
    /// it changes: Dart sends a model only when what is drawn changes.
    fun islandModel(model: Map<String, Any?>?) {
        if (service == null || version < HelperContract.ISLAND_SINCE) return
        val json = model?.let { IslandModel.encode(it) } ?: ""
        if (json == lastIsland) return
        lastIsland = json
        send(HelperContract.MSG_ISLAND, Bundle().apply { if (model != null) putString(HelperContract.K_MODEL, json) })
    }

    fun anchor(snap: String) {
        if (dart.getString(HelperContract.K_SNAP) == snap) return
        dart.putString(HelperContract.K_SNAP, snap)
        sendState()
    }

    /// The helper takes every hello as a new link and forgets the island
    /// it drew; it keeps the last state.
    private fun hello() {
        if (service == null) return
        lastSent = null
        send(HelperContract.MSG_HELLO, Bundle().apply { putInt(HelperContract.K_VERSION, HelperContract.VERSION) }, replyTo = true)
        sendState()
        val island = lastIsland
        if (island != null && version >= HelperContract.ISLAND_SINCE) {
            send(HelperContract.MSG_ISLAND, Bundle().apply { if (island.isNotEmpty()) putString(HelperContract.K_MODEL, island) })
        }
    }

    private fun sendState() {
        if (service == null) return
        val b = Bundle(dart)
        val r = islandRect
        b.putBoolean(HelperContract.K_ISLAND, r != null)
        b.putBoolean(HelperContract.K_ATTENTION, r != null && attention)
        b.putBoolean(HelperContract.K_ISLAND_MOVING, r != null && islandMoving)
        if (r != null) {
            b.putInt(HelperContract.K_ISLAND_X, r.left)
            b.putInt(HelperContract.K_ISLAND_Y, r.top)
            b.putInt(HelperContract.K_ISLAND_W, r.width())
            b.putInt(HelperContract.K_ISLAND_H, r.height())
        }
        b.putLong(HelperContract.K_LAST_MOVING, lastMoving)
        b.putBoolean(HelperContract.K_ISLAND_UP, islandUp)
        b.putBoolean(HelperContract.K_OWN_TOP, top)
        b.putLong(HelperContract.K_OWN_FRONT_AT, frontAt)
        val key = b.keySet().sorted().joinToString { k ->
            @Suppress("DEPRECATION")
            val v = b.get(k)
            "$k=${if (v is Array<*>) v.joinToString("|") else v}"
        }
        if (key == lastSent) return
        lastSent = key
        send(HelperContract.MSG_STATE, b)
    }

    private fun send(what: Int, data: Bundle, replyTo: Boolean = false) {
        val m = service ?: return
        try {
            m.send(Message.obtain(null, what).apply {
                this.data = data
                if (replyTo) this.replyTo = inbox
            })
        } catch (_: Exception) {
        }
    }

    /// Dart hears whether the helper is there (`DashIsland`, "helper").
    private fun tell() {
        val context = app ?: return
        DashIsland.helper(mapOf(
            "connected" to connected,
            "version" to version,
            "a11y" to accessibilityOn,
            "running" to running(context),
            "drawsIsland" to drawsIsland,
            "installed" to installedVersion(context),
            "bundled" to bundledVersion(context),
        ))
    }
}

/// What Android's installer says about the bundled helper's session:
/// "pending user action" carries the confirmation screen, which is kept and
/// opened; anything else is the end, logged.
class HelperInstallReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        val id = intent.getIntExtra(PackageInstaller.EXTRA_SESSION_ID, -1)
        val status = intent.getIntExtra(PackageInstaller.EXTRA_STATUS, PackageInstaller.STATUS_FAILURE)
        if (status == PackageInstaller.STATUS_PENDING_USER_ACTION) {
            @Suppress("DEPRECATION")
            HelperBridge.confirm(context, id, intent.getParcelableExtra(Intent.EXTRA_INTENT))
            return
        }
        val result = HelperInstallFlow.result(status)
        HelperBridge.installFinished(id, result)
        Analytics.log("helper", "install", mapOf("state" to if (result == HelperInstallFlow.INSTALLED) "installed" else "refused", "status" to status))
    }
}
