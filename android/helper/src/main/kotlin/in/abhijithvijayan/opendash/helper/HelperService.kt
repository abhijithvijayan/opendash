package `in`.abhijithvijayan.opendash.helper

import android.accessibilityservice.AccessibilityService
import android.annotation.SuppressLint
import android.animation.ValueAnimator
import android.app.KeyguardManager
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.content.pm.ActivityInfo
import android.content.pm.ApplicationInfo
import android.content.pm.PackageManager
import android.content.res.Configuration
import android.graphics.Color
import android.graphics.PixelFormat
import android.graphics.Point
import android.os.SystemClock
import android.view.Gravity
import android.view.MotionEvent
import android.view.View
import android.view.ViewGroup
import android.view.WindowManager
import android.view.accessibility.AccessibilityEvent
import android.view.animation.DecelerateInterpolator
import android.view.inputmethod.InputMethodManager
import android.widget.FrameLayout
import android.widget.LinearLayout
import `in`.abhijithvijayan.opendash.helper.Rules.Body
import `in`.abhijithvijayan.opendash.helper.Rules.Button
import `in`.abhijithvijayan.opendash.helper.Rules.Cause
import `in`.abhijithvijayan.opendash.helper.Rules.Shown
import `in`.abhijithvijayan.opendash.island.IslandHost
import `in`.abhijithvijayan.opendash.island.IslandScale
import `in`.abhijithvijayan.opendash.island.IslandTab
import `in`.abhijithvijayan.opendash.island.IslandWindow

/// The helper's eyes and hands. It sees which app is in front (never what
/// is in it), draws the object at the top centre as accessibility windows
/// (which Android does not hide over its own settings pages and dialogs, as
/// it does OpenDash's), keeps the screen landscape, and presses Back and
/// Home. What it shows is [Rules]'s; this class only applies it.
///
/// With an OpenDash that hands it the island (contract ISLAND_SINCE), the
/// object is the island (android/island's [IslandWindow], the same code
/// OpenDash draws it with) and the row hung under it, in one window. What
/// the island shows is Dart's model; a tap on it goes back to OpenDash as
/// an id, and a drop as a snap point. It sends no vehicle command.
class HelperService : AccessibilityService() {
    private companion object {
        /// An app in front that Android has not named yet.
        const val UNKNOWN = "?"
    }

    private lateinit var wm: WindowManager
    private val main get() = Hub.main

    private var front: String? = null
    /// When Android last named a new app in front, and when OpenDash last
    /// started saying its own screen is (elapsed realtime).
    private var frontAt = 0L
    private var ownFrontAt = 0L
    private var lastOwnFront = false
    private var linkedSinceBoot = false
    private var lastTouch = SystemClock.elapsedRealtime()
    private var cardClosed = false
    private var installed = true
    private var forceStopped = false
    private var home = true

    private var lock: View? = null
    private var lockAt = 0L
    /// The one window on screen (row, tab or card), what it shows, and where.
    private class Win(val view: View, val params: WindowManager.LayoutParams, val content: Any)
    private var win: Win? = null
    private var ignored: Set<String> = emptySet()

    /// The island OpenDash handed over, with the row under it.
    private var island: IslandWindow? = null
    private var islandModel: Map<String, Any?>? = null
    private var islandRow: Any? = null

    /// OpenDash has been told the island's window is up ([HelperContract.EV_HOSTED]).
    private var hosted = false

    private val tick = object : Runnable {
        override fun run() {
            update()
            main.postDelayed(this, 1000)
        }
    }

    /// Any updater (the companion, OpenDash's own, `adb install -r`)
    /// replaces OpenDash's package: removed with EXTRA_REPLACING, then added.
    private val packages = object : BroadcastReceiver() {
        override fun onReceive(context: Context, intent: Intent) {
            if (intent.data?.schemeSpecificPart == HelperContract.OPENDASH) {
                val replacing = intent.getBooleanExtra(Intent.EXTRA_REPLACING, false)
                when (intent.action) {
                    Intent.ACTION_PACKAGE_REMOVED -> if (replacing && Updates.state() == Rules.Update.NONE) Updates.start()
                    Intent.ACTION_PACKAGE_ADDED -> if (!Hub.linked) Updates.installed()
                }
            }
            update()
        }
    }

    override fun onServiceConnected() {
        // As helper_service.xml says, and also here: after an update Android
        // keeps the old file's 100 ms until the service is turned on again
        // (api29_test, 2026-12-07).
        serviceInfo = serviceInfo?.apply { notificationTimeout = 0 }
        wm = getSystemService(WINDOW_SERVICE) as WindowManager
        Recovery.init(this)
        ignored = buildSet {
            add("com.android.systemui")
            add(HelperContract.HELPER)
            // The keyboard is a window of its own, not the app in front.
            (getSystemService(INPUT_METHOD_SERVICE) as InputMethodManager).inputMethodList.forEach { add(it.packageName) }
        }
        registerReceiver(packages, IntentFilter().apply {
            addAction(Intent.ACTION_PACKAGE_ADDED)
            addAction(Intent.ACTION_PACKAGE_REMOVED)
            addAction(Intent.ACTION_PACKAGE_CHANGED)
            addDataScheme("package")
        })
        Hub.onChange = { update() }
        Hub.onBack = { performGlobalAction(GLOBAL_ACTION_BACK) }
        Hub.accessibilityOn = true
        main.post(tick)
    }

    override fun onUnbind(intent: Intent?): Boolean {
        stop()
        return super.onUnbind(intent)
    }

    override fun onDestroy() {
        stop()
        super.onDestroy()
    }

    private fun stop() {
        main.removeCallbacks(tick)
        Hub.onChange = null
        Hub.onBack = null
        Hub.accessibilityOn = false
        try {
            unregisterReceiver(packages)
        } catch (_: Exception) {
        }
        clear()
        setLock(false)
    }

    override fun onAccessibilityEvent(e: AccessibilityEvent?) {
        e ?: return
        when (e.eventType) {
            AccessibilityEvent.TYPE_WINDOW_STATE_CHANGED -> {
                val pkg = e.packageName?.toString() ?: return
                // "android" is the system's own dialogs ("keeps stopping"):
                // the app under them is still the one in front.
                if (pkg in ignored || pkg == "android") return
                if (!Rules.cameToFront(pkg, e.className?.toString())) return
                if (pkg != front) {
                    front = pkg
                    lastTouch = SystemClock.elapsedRealtime()
                    frontAt = lastTouch
                }
                update()
            }
        }
    }

    override fun onInterrupt() {}

    override fun onConfigurationChanged(newConfig: Configuration) {
        super.onConfigurationChanged(newConfig)
        // Sizes follow the display; draw it afresh.
        fadeOut(win)
        win = null
        island?.remove()
        island = null
        update()
    }

    /// `currentWindowMetrics` is Android 11; Gen 1 is Android 10.
    @Suppress("DEPRECATION")
    private fun screenSize(): Pair<Int, Int> {
        val p = Point()
        wm.defaultDisplay.getRealSize(p)
        return p.x to p.y
    }

    private fun portrait() = resources.configuration.orientation == Configuration.ORIENTATION_PORTRAIT

    private var knowsHelper = true

    private fun refreshPackages() {
        val info = try {
            packageManager.getPackageInfo(HelperContract.OPENDASH, PackageManager.GET_PERMISSIONS)
        } catch (_: PackageManager.NameNotFoundException) {
            null
        }
        installed = info != null
        forceStopped = ((info?.applicationInfo?.flags ?: 0) and ApplicationInfo.FLAG_STOPPED) != 0
        knowsHelper = info == null || info.requestedPermissions?.contains(HelperContract.PERMISSION) == true
        val homeIntent = Intent(Intent.ACTION_MAIN).addCategory(Intent.CATEGORY_HOME)
        home = packageManager.resolveActivity(homeIntent, PackageManager.MATCH_DEFAULT_ONLY)?.activityInfo?.packageName == HelperContract.OPENDASH
    }

    /// Since when OpenDash has said its activity is not on top (elapsed
    /// realtime), 0 while it is or has not said.
    private var notTopSince = 0L

    private fun inputs(): Rules.Inputs {
        val now = SystemClock.elapsedRealtime()
        val s = Hub.state
        // A dashboard that hangs keeps its link but stops talking: gone, from
        // the moment it fell silent past the limit.
        val hung = Hub.hung(now)
        val linked = Hub.linked && !hung
        if (linked) linkedSinceBoot = true
        val goneMs = if (hung) now - Hub.lastHeard - HelperContract.HUNG_MS else now - Hub.goneAt
        if (linked) cardClosed = false else refreshPackages()
        Recovery.check(linked)
        val moving = s.getBoolean(HelperContract.K_MOVING, false)
        val lastMoving = s.getLong(HelperContract.K_LAST_MOVING, 0L)
        val model = if (linked) Hub.island else null
        val sheet = model?.get("state") == "sheet"
        // Android names the app in front only when it changes, and the helper
        // reads no window content, so after a (re)start it may not know. What
        // Android said wins: it is said at once, and OpenDash's word lags at
        // the very moments it matters (2026-12-01: a second dashboard came
        // to the front while the first still said "covered", and the row sat
        // on the dashboard). OpenDash's word fills in only where Android has
        // said nothing yet.
        val said = linked && s.containsKey(HelperContract.K_OWN_FRONT)
        val ownFront = s.getBoolean(HelperContract.K_OWN_FRONT, false)
        if (ownFront && !lastOwnFront) ownFrontAt = now
        lastOwnFront = ownFront
        val top = openDashTop()
        val saysTop = linked && s.containsKey(HelperContract.K_OWN_TOP)
        if (!saysTop || top) notTopSince = 0L else if (notTopSince == 0L) notTopSince = now
        // OpenDash's own stamp of when its screen came forward: unlike the
        // moment the helper saw "in front" begin, it moves on every return,
        // including one where "in front" never went false.
        val ownSince = maxOf(ownFrontAt, if (linked) s.getLong(HelperContract.K_OWN_FRONT_AT, 0L) else 0L)
        val known = when {
            front != null -> front
            said && (ownFront || top) -> HelperContract.OPENDASH
            else -> UNKNOWN
        }
        return Rules.Inputs(
            front = known,
            keyguard = (getSystemService(KEYGUARD_SERVICE) as KeyguardManager).isKeyguardLocked,
            idleMs = now - lastTouch,
            portrait = portrait(),
            lockSettled = lock != null && now - lockAt > 1000,
            linked = linked,
            goneMs = goneMs,
            installed = installed,
            forceStopped = forceStopped,
            home = home,
            failedOpens = Recovery.failedOpens,
            cardClosed = cardClosed,
            update = Updates.state(now),
            openDashKnowsHelper = knowsHelper,
            locked = s.getBoolean(HelperContract.K_LOCKED, false),
            moving = moving,
            ownFront = ownFront,
            // Android named another app after OpenDash last said it was in
            // front: how long ago. 0 while OpenDash's word is the newer one.
            otherFrontMs = Rules.otherFrontMs(now, frontAt, ownSince),
            openDashTop = top,
            notTopMs = if (notTopSince == 0L) 0L else now - notTopSince,
            linkedSinceBoot = linkedSinceBoot,
            sinceBootMs = now,
            islandShowing = s.getBoolean(HelperContract.K_ISLAND, false),
            attention = if (model != null) IslandWindow.holding(model) else s.getBoolean(HelperContract.K_ATTENTION, false),
            islandMoving = s.getBoolean(HelperContract.K_ISLAND_MOVING, false),
            sinceMovingMs = if (moving) 0 else if (lastMoving == 0L) Long.MAX_VALUE else now - lastMoving,
            projection = s.getStringArray(HelperContract.K_PROJECTION)?.toSet() ?: emptySet(),
            stockChosen = s.getBoolean(HelperContract.K_STOCK_CHOSEN, false),
            islandModel = model != null,
            islandGhost = model?.get("ghost") == true,
            islandManagesTuck = model?.get("autoTuck") == true,
            islandTucked = model?.get("tucked") == true,
            islandTucking = model?.get("tucking") == true,
            islandUp = model != null || s.getBoolean(HelperContract.K_ISLAND_UP, false),
            islandOffersDashboard = model?.get("wayBack") == true || (model?.get("apps") as? List<*>).orEmpty().any { (it as? Map<*, *>)?.get("id") == "dashboard" },
            silentMs = now - Hub.lastHeard,
            islandSheet = sheet,
            guide = model?.get("guide") != null,
        )
    }

    /// OpenDash says Android has its activity on top; only from a live,
    /// talking OpenDash, whose word it is.
    private fun openDashTop() = Hub.linked && !Hub.hung() && Hub.state.getBoolean(HelperContract.K_OWN_TOP, false)

    private fun update() {
        if (!::wm.isInitialized) return
        when (Updates.step(Hub.linked)) {
            // Installed and nobody has started it: once, unless the rider went
            // to the stock dashboard meanwhile.
            Updates.Step.LAUNCH -> if (front != HelperContract.STOCK) launchDashboard()
            Updates.Step.GIVE_UP -> Hub.restartGrace(SystemClock.elapsedRealtime() - Rules.RESTART_GRACE_MS)
            Updates.Step.NONE -> {}
        }
        val out = Rules.decide(inputs())
        setLock(out.landscapeLock)
        val shown = out.shown
        when (shown) {
            is Shown.Card -> Recovery.shown(shown.cause)
            is Shown.Row -> shown.cause?.let { Recovery.shown(it) }
            else -> {}
        }
        show(shown)
    }

    /// What is drawn changes by a cross-fade; where it is, by moving the
    /// same window. Nothing is torn down and built again for a move, so the
    /// row never blinks when the island lands somewhere else.
    private fun show(shown: Shown) {
        val s = Hub.state
        val tabGravity = if (shown is Shown.Row && shown.tucked) tabGravity() else null
        val content = listOf(shown, s.getBoolean(HelperContract.K_LIGHT), s.getInt(HelperContract.K_BONE), tabGravity, Hub.island?.get("guide"))
        if (shown is Shown.Row && shown.island && showIsland(shown, content)) return
        // OpenDash's Apps sheet is coming up under this window (an
        // accessibility overlay, always above it): the open panel stayed
        // over the sheet while it faded (2026-12-06). Gone at once.
        val sheet = Hub.island?.get("state") == "sheet"
        dropIsland(now = sheet)
        val current = win
        if (shown is Shown.Nothing) {
            if (sheet && current != null) remove(current) else fadeOut(current)
            win = null
            return
        }
        if (current != null && current.content == content) {
            val next = placement(shown, current.view)
            if (next.x != current.params.x || next.y != current.params.y || next.width != current.params.width) glide(current, next)
            return
        }
        gliding?.cancel()
        fadeOut(current)
        win = null
        val view = when (shown) {
            is Shown.Card -> cardView(shown)
            is Shown.Row -> if (tabGravity != null) tabView(tabGravity) else rowView(shown)
            else -> return
        }
        val params = placement(shown, view)
        view.alpha = 0f
        view.translationY = if (shown is Shown.Row && !shown.tucked) look().pxf(-6f) else 0f
        try {
            wm.addView(view, params)
        } catch (_: Exception) {
            return
        }
        view.animate().alpha(1f).translationY(0f).setDuration(160).setInterpolator(DecelerateInterpolator()).start()
        win = Win(view, params, content)
    }

    // --- The island --------------------------------------------------------

    private val islandHost = object : IslandHost {
        override fun snapFor(model: Map<String, Any?>) = model[HelperContract.K_SNAP] as? String ?: "tc"

        override fun touched() {
            this@HelperService.touched()
            Hub.islandEvent(HelperContract.EV_TOUCH)
        }

        override fun outside() {
            Hub.islandEvent(HelperContract.EV_OUTSIDE)
        }

        override fun tap(id: String) {
            // OpenDash has gone quiet: it cannot answer a tap, and the one
            // thing it would do then is come to the front.
            if (SystemClock.elapsedRealtime() - Hub.lastHeard > Rules.ISLAND_STALE_MS) {
                openDashboard("island")
                return
            }
            if (id == "navBack") {
                val model = Hub.island
                if (model?.get("state") == "panel" && model["navBack"] == true &&
                    !Hub.state.getBoolean(HelperContract.K_MOVING) && !Hub.state.getBoolean(HelperContract.K_OWN_FRONT)) {
                    androidBack()
                }
                return
            }
            Hub.islandEvent(HelperContract.EV_TAP) { putString(HelperContract.K_ID, id) }
        }

        override fun snapped(model: Map<String, Any?>, snap: String) {
            Hub.islandEvent(HelperContract.EV_SNAP) {
                putString(HelperContract.K_APP, model["app"] as? String)
                putString(HelperContract.K_SNAP, snap)
            }
        }

        override fun carried(on: Boolean) {
            Hub.islandEvent(HelperContract.EV_CARRIED) { putBoolean(HelperContract.K_ON, on) }
        }

        override fun drawn(seq: Int, state: Any?, ghost: Boolean) {
            // Only now, with its first frame on screen, does OpenDash's own
            // window stand aside: never a frame with no island.
            if (!hosted) {
                hosted = true
                Hub.islandEvent(HelperContract.EV_HOSTED) { putBoolean(HelperContract.K_ON, true) }
            }
            if (!ghost) {
                Hub.islandEvent(HelperContract.EV_DRAWN) {
                    putInt(HelperContract.K_SEQ, seq)
                    putString(HelperContract.K_STATE, state as? String)
                }
            }
        }

        override fun placed(rect: android.graphics.Rect?, holding: Boolean) {}

        override fun gesture(kind: String, upUptimeMs: Long, pressMs: Long, travel: Int) {
            Hub.islandEvent(HelperContract.EV_PULL) {
                putString(HelperContract.K_KIND, kind)
                putLong(HelperContract.K_UP, upUptimeMs)
                if (pressMs >= 0) putLong(HelperContract.K_PRESS_MS, pressMs)
                if (travel >= 0) putInt(HelperContract.K_TRAVEL, travel)
            }
        }

        override fun lost() = unhost()
    }

    /// The island and its row as one window. False when there is no model
    /// to draw (the plain row is drawn instead).
    private fun showIsland(shown: Shown.Row, content: Any): Boolean {
        val model = Hub.island ?: return false
        gliding?.cancel()
        fadeOut(win)
        win = null
        val stale = shown.islandStale || model[HelperContract.K_STALE] == true
        val existing = island
        if (existing != null) {
            if (content != islandRow) {
                islandRow = content
                existing.attachment = attachment(shown)
            }
            existing.stale = stale
            if (model !== islandModel) {
                islandModel = model
                existing.show(model)
            }
            return true
        }
        val l = look()
        val w = IslandWindow(this, wm, WindowManager.LayoutParams.TYPE_ACCESSIBILITY_OVERLAY, IslandWindow.FACES.map { l.face(it) }, islandHost)
        w.stale = stale
        w.attachment = attachment(shown)
        try {
            w.addTo(model)
        } catch (_: Exception) {
            // OpenDash draws its own again.
            unhost()
            return false
        }
        island = w
        islandModel = model
        islandRow = content
        return true
    }

    /// The row under the island, or nothing while the island is held (an
    /// alert, the open panel): the row adds nothing then.
    private fun attachment(shown: Shown.Row): View? {
        val row = if (shown.buttons.isEmpty()) null else rowView(shown)
        val guide = Hub.island?.get("guide") as? Map<*, *>
        if (!shown.guide || guide == null) return row
        val l = look()
        return LinearLayout(this).apply {
            orientation = LinearLayout.VERTICAL
            if (row != null) addView(row)
            addView(
                GuideMarks.view(context, l, guide) { choice ->
                    touched()
                    Hub.islandEvent(HelperContract.EV_GUIDE) { putString(HelperContract.K_CHOICE, choice) }
                },
                LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT).apply {
                    if (row != null) topMargin = l.px(IslandWindow.GAP)
                },
            )
        }
    }

    private fun dropIsland(now: Boolean = false) {
        val w = island ?: return
        island = null
        islandModel = null
        islandRow = null
        w.animate().cancel()
        if (now) {
            w.visibility = View.INVISIBLE
            w.remove()
        } else {
            w.animate().alpha(0f).setDuration(120).withEndAction { w.remove() }.start()
        }
        unhost()
    }

    private fun remove(old: Win) {
        old.view.animate().cancel()
        try {
            wm.removeViewImmediate(old.view)
        } catch (_: Exception) {
        }
    }

    private fun unhost() {
        if (!hosted) return
        hosted = false
        Hub.islandEvent(HelperContract.EV_HOSTED) { putBoolean(HelperContract.K_ON, false) }
    }

    private var gliding: ValueAnimator? = null

    /// The same window to its new place in 180 ms, as the island grows or
    /// shrinks beside it.
    private fun glide(w: Win, to: WindowManager.LayoutParams) {
        gliding?.cancel()
        val fromX = w.params.x
        val fromY = w.params.y
        w.params.width = to.width
        gliding = ValueAnimator.ofFloat(0f, 1f).apply {
            duration = 180
            interpolator = DecelerateInterpolator(1.5f)
            addUpdateListener {
                val t = it.animatedValue as Float
                w.params.x = fromX + ((to.x - fromX) * t).toInt()
                w.params.y = fromY + ((to.y - fromY) * t).toInt()
                try {
                    wm.updateViewLayout(w.view, w.params)
                } catch (_: Exception) {
                }
            }
            start()
        }
    }

    private fun fadeOut(old: Win?) {
        old ?: return
        old.view.animate().cancel()
        old.view.animate().alpha(0f).setDuration(120).withEndAction {
            try {
                wm.removeView(old.view)
            } catch (_: Exception) {
            }
        }.start()
    }

    private fun look(): Look {
        val (w, h) = screenSize()
        return Look(this, IslandScale.of(w, h).f, Hub.state)
    }

    // --- Windows -----------------------------------------------------------

    private fun params(w: Int, h: Int, touchable: Boolean = true) = WindowManager.LayoutParams(
        w, h,
        WindowManager.LayoutParams.TYPE_ACCESSIBILITY_OVERLAY,
        WindowManager.LayoutParams.FLAG_NOT_FOCUSABLE or WindowManager.LayoutParams.FLAG_NOT_TOUCH_MODAL or
            WindowManager.LayoutParams.FLAG_LAYOUT_IN_SCREEN or (if (touchable) 0 else WindowManager.LayoutParams.FLAG_NOT_TOUCHABLE),
        PixelFormat.TRANSLUCENT,
    )

    /// Where [shown] goes. A row with the island sits against it: under it,
    /// or above it when the island is in the lower half, never on it (the
    /// island must stay where a finger can pick it up), and as wide as the
    /// island or the row's own width, kept on the screen.
    private fun placement(shown: Shown, view: View): WindowManager.LayoutParams {
        val l = look()
        val (sw, sh) = screenSize()
        if (shown is Shown.Card) {
            return params(WindowManager.LayoutParams.MATCH_PARENT, WindowManager.LayoutParams.MATCH_PARENT).apply {
                flags = flags and WindowManager.LayoutParams.FLAG_NOT_TOUCH_MODAL.inv()
            }
        }
        val row = shown as Shown.Row
        if (row.tucked) {
            // The band reaches the edge. Laid out under the status bar while
            // that shows, as the island's window is, so Android's pull for
            // the notification shade stays Android's.
            return params(l.px(IslandTab.BAND_WIDTH.toFloat()), l.px(IslandTab.BAND_DEPTH.toFloat())).apply {
                gravity = tabGravity()
                flags = flags and WindowManager.LayoutParams.FLAG_LAYOUT_IN_SCREEN.inv()
                x = 0
                y = 0
            }
        }
        val s = Hub.state
        val iw = s.getInt(HelperContract.K_ISLAND_W)
        val edge = l.px(12f)
        if (!row.underIsland || iw <= 0) {
            return params(l.px(460f), WindowManager.LayoutParams.WRAP_CONTENT).apply {
                gravity = tabGravity()
                x = if (gravity and Gravity.HORIZONTAL_GRAVITY_MASK == Gravity.CENTER_HORIZONTAL) 0 else edge
                y = edge
            }
        }
        val ix = s.getInt(HelperContract.K_ISLAND_X)
        val iy = s.getInt(HelperContract.K_ISLAND_Y)
        val ih = s.getInt(HelperContract.K_ISLAND_H)
        val w = maxOf(iw, l.px(460f))
        view.measure(View.MeasureSpec.makeMeasureSpec(w, View.MeasureSpec.EXACTLY), View.MeasureSpec.makeMeasureSpec(sh, View.MeasureSpec.AT_MOST))
        val rh = view.measuredHeight
        val gap = l.px(4f)
        val above = iy + ih / 2 > sh / 2
        return params(w, WindowManager.LayoutParams.WRAP_CONTENT).apply {
            gravity = Gravity.TOP or Gravity.START
            x = (ix + iw / 2 - w / 2).coerceIn(0, maxOf(0, sw - w))
            y = if (above) iy - gap - rh else iy + ih + gap
        }
    }

    private fun clear() {
        win?.let {
            try {
                wm.removeView(it.view)
            } catch (_: Exception) {
            }
        }
        win = null
        island?.remove()
        island = null
        islandModel = null
        unhost()
    }

    /// A 1x1 window that asks for landscape: the window manager takes the
    /// orientation of windows above the apps first, so an app that asks for
    /// portrait (NewPipe leaving full screen) stays landscape.
    private fun setLock(on: Boolean, again: Boolean = false) {
        if (!on || again) {
            lock?.let {
                try {
                    wm.removeView(it)
                } catch (_: Exception) {
                }
            }
            lock = null
            if (!on) return
        }
        if (lock != null) return
        val v = View(this)
        val p = params(1, 1, touchable = false).apply {
            screenOrientation = ActivityInfo.SCREEN_ORIENTATION_LANDSCAPE
            gravity = Gravity.TOP or Gravity.START
        }
        try {
            wm.addView(v, p)
            lock = v
            lockAt = SystemClock.elapsedRealtime()
        } catch (_: Exception) {
        }
    }

    // --- Views -------------------------------------------------------------

    private fun touched() {
        lastTouch = SystemClock.elapsedRealtime()
    }

    private fun rowView(shown: Shown.Row): View {
        val l = look()
        val box = LinearLayout(this).apply {
            orientation = LinearLayout.VERTICAL
            background = l.rounded(l.glass, 36f, l.hair)
            clipToOutline = true
            elevation = l.pxf(12f)
        }
        when (shown.body) {
            Body.NONE -> {}
            Body.RESTARTING -> box.addView(bodyLine(l, Glyph.Kind.SPINNER, "Restarting the dashboard…"))
            Body.UPDATING -> box.addView(bodyLine(l, Glyph.Kind.SPINNER, "Updating the dashboard…"))
            Body.STOPPED -> box.addView(bodyLine(l, null, title(shown.cause ?: Cause.STOPPED)))
        }
        val buttons = LinearLayout(this).apply {
            orientation = LinearLayout.HORIZONTAL
            setPadding(l.px(10f), l.px(0f), l.px(10f), l.px(0f))
            if (shown.body != Body.NONE) background = l.rounded(l.band, 0f)
        }
        shown.buttons.forEachIndexed { i, b ->
            val primary = i == 0
            val v = buttonFor(l, b, primary, shown.buttons.size)
            buttons.addView(v, LinearLayout.LayoutParams(0, ViewGroup.LayoutParams.WRAP_CONTENT, if (primary && shown.body == Body.NONE) 1.35f else 1f).apply {
                if (i > 0) marginStart = l.px(8f)
            })
        }
        box.addView(buttons)
        return box
    }

    private fun bodyLine(l: Look, glyph: Glyph.Kind?, words: String): View = LinearLayout(this).apply {
        orientation = LinearLayout.HORIZONTAL
        gravity = Gravity.CENTER_VERTICAL
        minimumHeight = l.px(72f)
        setPadding(l.px(24f), 0, l.px(24f), 0)
        if (glyph != null) addView(Glyph(context, glyph, l.ink), LinearLayout.LayoutParams(l.px(30f), l.px(26f)).apply { marginEnd = l.px(14f) })
        addView(l.text(22f, l.ink).apply { text = words })
    }

    /// Three buttons share the island's width: a size down and tighter
    /// padding, so every word stays whole ("Dashb…" was seen).
    private fun buttonFor(l: Look, b: Button, primary: Boolean, count: Int = 2): View {
        val size = if (count >= 3) 20f else 22f
        val pad = if (count >= 3) 12f else 18f
        return buttonOf(l, b, primary, size, pad)
    }

    private fun buttonOf(l: Look, b: Button, primary: Boolean, size: Float, pad: Float): View = when (b) {
        Button.DASHBOARD -> l.button("Dashboard", Glyph.Kind.DIAL, primary, 64f, 88f, size, pad) { openDashboard("dashboard") }
        Button.OPEN_DASHBOARD -> l.button("Open dashboard", Glyph.Kind.DIAL, primary, 64f, 88f, size, pad) { openDashboard("open") }
        Button.BACK -> l.button("Back", Glyph.Kind.BACK, primary, 64f, 88f, size, pad) {
            androidBack()
        }
        Button.APPS -> l.button("Apps", Glyph.Kind.APPS, primary, 64f, 88f, size, pad) {
            touched()
            // OpenDash decides: its Apps sheet over the app.
            Hub.tap(Rules.APPS_TAP)
        }
        Button.ROTATE -> l.button("Rotate", Glyph.Kind.ROTATE, primary, 64f, 88f, size, pad) {
            touched()
            Hub.tap("rotate")
            setLock(true, again = true)
            update()
        }
        Button.STOCK_DASHBOARD -> l.button("Stock dashboard", null, primary, 64f, 88f, size, pad) { openStock() }
    }

    private fun androidBack() {
        touched()
        Hub.tap("back")
        performGlobalAction(GLOBAL_ACTION_BACK)
    }

    private fun tabGravity(): Int {
        val snap = Hub.state.getString(HelperContract.K_SNAP) ?: Hub.island?.get(HelperContract.K_SNAP) as? String
        val vertical = if (snap?.getOrNull(0) == 'b') Gravity.BOTTOM else Gravity.TOP
        val horizontal = when (snap?.getOrNull(1)) {
            'l' -> Gravity.LEFT
            'r' -> Gravity.RIGHT
            else -> Gravity.CENTER_HORIZONTAL
        }
        return vertical or horizontal
    }

    /// The whole band takes the finger: any touch on it, a tap or a pull,
    /// brings the row back (untouched for a while is what tucked it).
    @SuppressLint("ClickableViewAccessibility")
    private fun tabView(gravity: Int): View {
        val l = look()
        val tab = IslandTab.drawable(l.light, l.f)
        val vertical = gravity and Gravity.VERTICAL_GRAVITY_MASK
        return FrameLayout(this).apply {
            addView(View(context).apply { background = tab },
                FrameLayout.LayoutParams(l.px(IslandTab.WIDTH.toFloat()), l.px(IslandTab.HEIGHT.toFloat()),
                    vertical or Gravity.CENTER_HORIZONTAL).apply {
                    if (vertical == Gravity.BOTTOM) bottomMargin = l.px(IslandTab.INSET.toFloat()) else topMargin = l.px(IslandTab.INSET.toFloat())
                })
            contentDescription = "Show the dashboard controls"
            isClickable = true
            setOnClickListener {
                touched()
                update()
            }
            setOnTouchListener { v, e ->
                when (e.actionMasked) {
                    MotionEvent.ACTION_DOWN -> touched()
                    MotionEvent.ACTION_UP -> {
                        v.performClick()
                        return@setOnTouchListener true
                    }
                }
                false
            }
        }
    }

    private fun cardView(shown: Shown.Card): View {
        val l = look()
        val ground = if (l.light) Color.rgb(244, 245, 247) else Color.rgb(7, 9, 12)
        val muted = if (l.light) Color.rgb(74, 80, 90) else Color.rgb(180, 185, 194)
        val root = FrameLayout(this).apply { setBackgroundColor(ground) }
        val col = LinearLayout(this).apply {
            orientation = LinearLayout.VERTICAL
            gravity = Gravity.CENTER_HORIZONTAL
        }
        val updating = shown.cause == Cause.UPDATING
        col.addView(Glyph(this, if (updating) Glyph.Kind.SPINNER else Glyph.Kind.DIAL, l.ink), LinearLayout.LayoutParams(l.px(96f), l.px(72f)).apply { bottomMargin = l.px(28f) })
        col.addView(l.text(48f, l.ink, weight = 700, width = 112).apply {
            text = title(shown.cause)
            gravity = Gravity.CENTER
        }, LinearLayout.LayoutParams(l.px(720f), ViewGroup.LayoutParams.WRAP_CONTENT))
        col.addView(l.text(24f, muted, weight = 400).apply {
            text = when (shown.cause) {
                Cause.UPDATING -> "Keep the scooter switched on. The dashboard opens by itself when it's done."
                Cause.UPDATE_FAILED -> "Open the dashboard you had, or use the stock dashboard to unlock and ride."
                Cause.NOT_INSTALLED -> "Use the stock dashboard to unlock and ride."
                else -> "Open it again, or use the stock dashboard to unlock and ride."
            }
            gravity = Gravity.CENTER
        }, LinearLayout.LayoutParams(l.px(720f), ViewGroup.LayoutParams.WRAP_CONTENT).apply { topMargin = l.px(20f) })
        val buttons = LinearLayout(this).apply { orientation = LinearLayout.HORIZONTAL }
        val list = buildList {
            if (shown.cause != Cause.NOT_INSTALLED && !updating) add(Button.OPEN_DASHBOARD)
            add(Button.STOCK_DASHBOARD)
            if (shown.stockFirst) reverse()
        }
        list.forEachIndexed { i, b ->
            val label = if (b == Button.OPEN_DASHBOARD) "Open dashboard" else "Stock dashboard"
            // While updating, the stock dashboard is an escape, not the answer.
            val v = l.button(label, if (b == Button.OPEN_DASHBOARD) Glyph.Kind.DIAL else null, i == 0 && !updating, 112f, 112f, 28f) {
                if (b == Button.OPEN_DASHBOARD) openDashboard("open") else openStock()
            }
            buttons.addView(v, LinearLayout.LayoutParams(0, l.px(112f), 1f).apply { if (i > 0) marginStart = l.px(16f) })
        }
        col.addView(buttons, LinearLayout.LayoutParams(l.px(720f), ViewGroup.LayoutParams.WRAP_CONTENT).apply { topMargin = l.px(40f) })
        root.addView(col, FrameLayout.LayoutParams(ViewGroup.LayoutParams.WRAP_CONTENT, ViewGroup.LayoutParams.WRAP_CONTENT, Gravity.CENTER))
        val close = FrameLayout(this).apply {
            background = l.rounded(if (l.light) Color.argb(14, 0, 0, 0) else Color.argb(20, 232, 234, 240), 44f)
            addView(Glyph(context, Glyph.Kind.CLOSE, muted), FrameLayout.LayoutParams(l.px(26f), l.px(20f), Gravity.CENTER))
            contentDescription = "Close"
            isClickable = true
            setOnClickListener {
                Recovery.chose("close")
                cardClosed = true
                update()
            }
        }
        root.addView(close, FrameLayout.LayoutParams(l.px(88f), l.px(88f), Gravity.TOP or Gravity.END).apply {
            topMargin = l.px(20f)
            rightMargin = l.px(24f)
        })
        return root
    }

    private fun title(cause: Cause) = when (cause) {
        Cause.UPDATING -> "Updating the dashboard"
        Cause.UPDATE_FAILED -> "The update didn't finish"
        Cause.NOT_INSTALLED -> "The dashboard isn't installed"
        Cause.NOT_HOME -> "The dashboard isn't the home screen"
        Cause.STOPPED -> if (Recovery.failedOpens >= Rules.FAILED_OPENS) "The dashboard keeps stopping" else "The dashboard stopped"
    }

    // --- Actions -----------------------------------------------------------

    /// After an update: open the new OpenDash once, without counting it as a
    /// rider's try.
    private fun launchDashboard() {
        try {
            startActivity(Intent().setClassName(HelperContract.OPENDASH, HelperContract.OPENDASH_ACTIVITY).addFlags(
                Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_CLEAR_TOP or Intent.FLAG_ACTIVITY_SINGLE_TOP,
            ))
        } catch (_: Exception) {
        }
    }

    /// Straight to OpenDash's activity: Home alone would only bring its task
    /// forward, with an installer or settings page it opened still on top.
    /// Home follows if that did not put OpenDash in front.
    private fun openDashboard(from: String) {
        touched()
        Hub.tap(from)
        if (!Hub.linked || Hub.hung()) {
            Recovery.chose(from)
            Recovery.opened()
        }
        try {
            startActivity(Intent().setClassName(HelperContract.OPENDASH, HelperContract.OPENDASH_ACTIVITY).addFlags(
                Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_CLEAR_TOP or Intent.FLAG_ACTIVITY_SINGLE_TOP,
            ))
        } catch (_: Exception) {
        }
        main.postDelayed({ if (front != HelperContract.OPENDASH && !openDashTop()) performGlobalAction(GLOBAL_ACTION_HOME) }, 2000)
    }

    private fun openStock() {
        touched()
        Hub.tap("stock")
        Recovery.chose("stock")
        val intent = packageManager.getLaunchIntentForPackage(HelperContract.STOCK)
            ?: Intent(Intent.ACTION_MAIN).addCategory(Intent.CATEGORY_HOME).setPackage(HelperContract.STOCK)
        try {
            startActivity(intent.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
        } catch (_: Exception) {
        }
    }
}
