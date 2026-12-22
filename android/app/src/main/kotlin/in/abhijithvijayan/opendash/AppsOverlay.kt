package `in`.abhijithvijayan.opendash

import android.annotation.SuppressLint
import android.app.ActivityManager
import android.content.Context
import android.graphics.PixelFormat
import android.os.SystemClock
import android.provider.Settings
import android.view.Gravity
import android.view.View
import android.view.WindowManager
import android.view.inputmethod.InputMethodManager
import android.widget.FrameLayout
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.android.FlutterView
import io.flutter.embedding.android.TransparencyMode
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.embedding.engine.FlutterEngineCache
import io.flutter.embedding.engine.renderer.FlutterUiDisplayListener
import io.flutter.plugin.common.MethodChannel

/// Lends the dashboard's one engine to a full-screen app-overlay window, so
/// the Apps sheet is drawn over another app without bringing MainActivity
/// forward (which would pause that app: Android Auto, CarPlay, Maps). Every
/// rule about when it opens or closes is Dart's (`lib/state/apps_sheet_state.dart`);
/// this refuses only what cannot work, and closes by itself only when
/// Android takes the window or the dashboard away.
///
/// The engine's lifetime is unchanged (spec §8.2): it is cached only while
/// MainActivity lives, and the sheet closes when it goes.
object AppsOverlay {
    const val ENGINE_ID = "opendash_main"
    private const val CHANNEL = "in.abhijithvijayan.opendash.apps"

    /// A window Android hides at once (a system page that hides app
    /// overlays) never becomes visible: closed after this long.
    private const val VISIBLE_WITHIN_MS = 500L

    private var channel: MethodChannel? = null
    private var activity: java.lang.ref.WeakReference<MainActivity>? = null
    private var window: Holder? = null
    private val params = WindowManager.LayoutParams(
        WindowManager.LayoutParams.MATCH_PARENT,
        WindowManager.LayoutParams.MATCH_PARENT,
        WindowManager.LayoutParams.TYPE_APPLICATION_OVERLAY,
        WindowManager.LayoutParams.FLAG_NOT_FOCUSABLE or
            WindowManager.LayoutParams.FLAG_LAYOUT_IN_SCREEN or
            WindowManager.LayoutParams.FLAG_HARDWARE_ACCELERATED,
        PixelFormat.TRANSLUCENT,
    ).apply {
        gravity = Gravity.TOP or Gravity.START
        title = "OpenDash apps"
        // The system's short fade, so closing does not cut away at once;
        // the sheet's own entrance is drawn by Flutter.
        windowAnimations = android.R.style.Animation_Toast
    }
    private var wantsKeys = false
    private var openedAt = 0L
    private var dashboardAskedAt = 0L

    /// The dashboard coming forward this soon after the rider asked for it
    /// (the helper's Dashboard, the island's) is that, not a page under the
    /// sheet going away: Dart is told `dashboard`, and opens no sheet there.
    private const val ASKED_WITHIN_MS = 3_000L

    /// The rider asked for the dashboard: what brings it forward next is that.
    fun dashboardAsked() {
        dashboardAskedAt = SystemClock.uptimeMillis()
    }
    private var releasedAt = 0L

    val isOpen get() = window != null

    /// The FlutterView's window: it says when Android stops showing it.
    @SuppressLint("ViewConstructor")
    private class Holder(context: Context, val view: FlutterView) : FrameLayout(context) {
        init {
            addView(view, LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.MATCH_PARENT))
        }

        /// Flutter asks for the keyboard as the field takes focus, before
        /// Android has made this window focusable and focused: asked then,
        /// the keyboard is refused. Asked again once input has started on
        /// the window.
        override fun onWindowFocusChanged(hasWindowFocus: Boolean) {
            super.onWindowFocusChanged(hasWindowFocus)
            if (!hasWindowFocus || !wantsKeys || window !== this) return
            view.requestFocus()
            // After this message: Android starts input on the focused view
            // only once every view has heard of the focus.
            post {
                if (wantsKeys && window === this) context.getSystemService(InputMethodManager::class.java)?.showSoftInput(view, 0)
            }
        }

        override fun onWindowVisibilityChanged(visibility: Int) {
            super.onWindowVisibilityChanged(visibility)
            if (visibility != View.VISIBLE && isAttachedToWindow && window === this) post { close("hidden") }
        }
    }

    fun attach(activity: MainActivity, engine: FlutterEngine) {
        this.activity = java.lang.ref.WeakReference(activity)
        FlutterEngineCache.getInstance().put(ENGINE_ID, engine)
        channel = MethodChannel(engine.dartExecutor.binaryMessenger, CHANNEL).also {
            it.setMethodCallHandler { call, result ->
                when (call.method) {
                    // true, or why it did not open.
                    "open" -> result.success(open() ?: true)
                    "close" -> result.success(close("dart"))
                    "focusable" -> {
                        focusable(call.arguments == true)
                        result.success(null)
                    }
                    else -> result.notImplemented()
                }
            }
        }
    }

    fun detach(activity: MainActivity, engine: FlutterEngine) {
        if (this.activity?.get() !== activity) return
        close("activity_gone")
        channel?.setMethodCallHandler(null)
        channel = null
        if (FlutterEngineCache.getInstance().get(ENGINE_ID) === engine) FlutterEngineCache.getInstance().remove(ENGINE_ID)
    }

    private fun tell(surface: String, reason: String) {
        try {
            channel?.invokeMethod("surface", mapOf("surface" to surface, "reason" to reason))
        } catch (_: Exception) {
        }
    }

    /// Null when the window is up; else why not.
    fun open(): String? {
        val started = SystemClock.uptimeMillis()
        val host = activity?.get()
        val engine = FlutterEngineCache.getInstance().get(ENGINE_ID)
        // Covered, not stopped: onStop comes seconds after another app is up.
        val refused = when {
            window != null -> "open"
            host == null || host.isFinishing || host.isDestroyed -> "no_activity"
            !host.covered && !host.stopped -> "activity_visible"
            engine == null -> "no_engine"
            !Settings.canDrawOverlays(host) -> "no_overlay_permission"
            // Android's installer or permission page in OpenDash's own task
            // hides app overlays, and the way to the dash from there
            // (CLEAR_TOP) would end it unanswered (audit 2026-12-12 I7).
            ownPageOnTop(host) -> "own_page"
            else -> null
        }
        if (refused != null) {
            Analytics.log("apps", "sheet_refused", mapOf("why" to refused))
            return refused
        }
        val context = host!!.applicationContext
        val wm = context.getSystemService(WindowManager::class.java)
        val view = FlutterView(context, TransparencyMode.transparent)
        val holder = Holder(context, view)
        // The pull or tap that asked for it, when one did just now.
        val release = DashIsland.lastReleaseUptime
        releasedAt = if (release > 0 && started - release in 0..1000) release else 0L
        view.addOnFirstFrameRenderedListener(object : FlutterUiDisplayListener {
            override fun onFlutterUiDisplayed() {
                if (window !== holder) return
                try {
                    channel?.invokeMethod("shown", null)
                } catch (_: Exception) {
                }
                if (openedAt == 0L) return
                val now = SystemClock.uptimeMillis()
                val ms = now - openedAt
                openedAt = 0L
                Analytics.log("apps", "sheet_open", buildMap {
                    put("ms", ms)
                    put("surface", "overlay")
                    if (releasedAt > 0) put("release_ms", now - releasedAt)
                })
            }

            override fun onFlutterUiNoLongerDisplayed() {}
        })
        params.flags = params.flags or WindowManager.LayoutParams.FLAG_NOT_FOCUSABLE
        wantsKeys = false
        dashboardAskedAt = 0L
        openedAt = started
        window = holder
        // Dart first: the engine draws a fresh frame once the new surface
        // exists, and by then the root should already be the sheet.
        tell("overlay", "open")
        engine!!.lifecycleChannel.appIsResumed()
        host.findViewById<FlutterView>(FlutterActivity.FLUTTER_VIEW_ID)?.detachFromFlutterEngine()
        view.attachToFlutterEngine(engine)
        try {
            wm.addView(holder, params)
        } catch (e: Exception) {
            Analytics.log("apps", "sheet_refused", mapOf("why" to "add_failed"))
            close("add_failed")
            return "add_failed"
        }
        holder.postDelayed({ if (window === holder && holder.windowVisibility != View.VISIBLE) close("hidden") }, VISIBLE_WITHIN_MS)
        return null
    }

    /// Another app's page (the installer's confirmation, a permission
    /// dialog) above the dashboard in OpenDash's own task, and in front.
    private fun ownPageOnTop(host: MainActivity): Boolean = try {
        val top = host.getSystemService(ActivityManager::class.java).appTasks.firstNotNullOfOrNull {
            val info = it.taskInfo
            @Suppress("DEPRECATION")
            val id = if (android.os.Build.VERSION.SDK_INT >= 29) info.taskId else info.id
            info.topActivity?.takeIf { id == host.taskId }
        }
        top != null && top.className != MainActivity::class.java.name &&
            ownPageInFront(top.packageName, frontPackage(host))
    } catch (_: Exception) {
        false
    }

    /// The last package Android brought forward in the past ten minutes;
    /// null without usage access.
    private fun frontPackage(context: Context): String? {
        val ops = context.getSystemService(android.app.AppOpsManager::class.java)
        @Suppress("DEPRECATION")
        val mode = ops.checkOpNoThrow(android.app.AppOpsManager.OPSTR_GET_USAGE_STATS, android.os.Process.myUid(), context.packageName)
        if (mode != android.app.AppOpsManager.MODE_ALLOWED) return null
        val usage = context.getSystemService(android.app.usage.UsageStatsManager::class.java) ?: return null
        val now = System.currentTimeMillis()
        val events = usage.queryEvents(now - 600_000, now)
        val event = android.app.usage.UsageEvents.Event()
        var front: String? = null
        while (events.hasNextEvent()) {
            events.getNextEvent(event)
            @Suppress("DEPRECATION")
            if (event.eventType == android.app.usage.UsageEvents.Event.MOVE_TO_FOREGROUND) front = event.packageName
        }
        return front
    }

    /// Key input (the search field's keyboard) only while Dart says the
    /// field has focus: otherwise the app underneath keeps it.
    fun focusable(on: Boolean) {
        wantsKeys = on
        val holder = window ?: return
        val flag = WindowManager.LayoutParams.FLAG_NOT_FOCUSABLE
        val next = if (on) params.flags and flag.inv() else params.flags or flag
        if (next == params.flags) return
        params.flags = next
        try {
            holder.context.getSystemService(WindowManager::class.java).updateViewLayout(holder, params)
        } catch (_: Exception) {
        }
    }

    /// The engine goes back to the activity's view before the window goes,
    /// and the window is removed, never kept hidden.
    fun close(cause: String): Boolean {
        val holder = window ?: return false
        window = null
        val asked = dashboardAskedAt > 0 && SystemClock.uptimeMillis() - dashboardAskedAt < ASKED_WITHIN_MS
        val why = if (asked && cause.startsWith("activity_") && cause != "activity_gone" && cause != "activity_destroy") "dashboard" else cause
        if (asked) dashboardAskedAt = 0L
        val shownMs = if (openedAt == 0L) null else SystemClock.uptimeMillis() - openedAt
        openedAt = 0L
        val host = activity?.get()
        val engine = FlutterEngineCache.getInstance().get(ENGINE_ID)
        tell("dash", why)
        holder.view.detachFromFlutterEngine()
        try {
            holder.context.getSystemService(WindowManager::class.java).removeViewImmediate(holder)
        } catch (_: Exception) {
        }
        if (engine != null && host != null && !host.isDestroyed) {
            host.findViewById<FlutterView>(FlutterActivity.FLUTTER_VIEW_ID)?.attachToFlutterEngine(engine)
            // The engine was resumed for the sheet: a dashboard already in
            // front hears a pause and a resume, or Flutter, which only
            // reports changes, would never tell Dart its own screen is back.
            engine.lifecycleChannel.appIsPaused()
            if (!host.stopped && !host.covered) engine.lifecycleChannel.appIsResumed()
        }
        Analytics.log("apps", "overlay_close", buildMap {
            put("why", why)
            if (shownMs != null) put("before_first_frame_ms", shownMs)
        })
        return true
    }
}

/// The page on top of OpenDash's task is the one in front unless Android's
/// usage log says another package came forward since: an app opened from
/// App info leaves that page under it, in our task, and the sheet over that
/// app was refused (emulator, 2026-12-13).
internal fun ownPageInFront(topPackage: String, front: String?): Boolean =
    front.isNullOrEmpty() || front == topPackage
