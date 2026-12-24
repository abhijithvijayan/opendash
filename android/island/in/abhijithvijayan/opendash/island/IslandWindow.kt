package `in`.abhijithvijayan.opendash.island

import android.animation.Animator
import android.animation.AnimatorListenerAdapter
import android.animation.ValueAnimator
import android.annotation.SuppressLint
import android.content.Context
import android.graphics.Bitmap
import android.graphics.BitmapShader
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.LinearGradient
import android.graphics.Paint
import android.graphics.Path
import android.graphics.PathMeasure
import android.graphics.PixelFormat
import android.graphics.Point
import android.graphics.Rect
import android.graphics.RectF
import android.graphics.Shader
import android.graphics.Typeface
import android.os.SystemClock
import android.text.TextPaint
import android.text.TextUtils
import android.view.Gravity
import android.view.HapticFeedbackConstants
import android.view.MotionEvent
import android.view.View
import android.view.WindowManager
import android.view.animation.AccelerateInterpolator
import android.view.animation.DecelerateInterpolator
import android.view.animation.LinearInterpolator
import android.widget.FrameLayout
import java.util.Random
import kotlin.math.abs
import kotlin.math.max

/// What the island's window tells whoever put it up: OpenDash
/// (`DashIsland.kt`, an app overlay) or OpenDash Helper (`HelperService.kt`,
/// an accessibility overlay that Android never hides). Neither decides
/// anything here: what is drawn is Dart's model, and every tap goes back as
/// an id.
interface IslandHost {
    /// Where the island goes for this model ("tc", "bl", ...).
    fun snapFor(model: Map<String, Any?>): String

    /// A finger came down on the object (not yet a tap: a drag, say).
    fun touched()

    /// A finger came down on the app under it.
    fun outside()
    fun tap(id: String)

    /// The rider dropped the object at a new snap point.
    fun snapped(model: Map<String, Any?>, snap: String)

    /// Picked up (true), or landed (false).
    fun carried(on: Boolean)

    /// The first frame of model [seq] is on screen. [ghost]: it drew no
    /// island (only the row under it, or nothing).
    fun drawn(seq: Int, state: Any?, ghost: Boolean)

    /// Where the island will be once any animation ends (null when it draws
    /// none), and whether an alert or the open panel holds it.
    fun placed(rect: Rect?, holding: Boolean)

    /// Android stopped showing the window.
    fun lost()

    /// A pull ([IslandGesture.PULL_DOWN], [IslandGesture.PULL_UP]) was
    /// released, or a hold picked the island up ([IslandGesture.HOLD]), at
    /// [upUptimeMs] (SystemClock.uptimeMillis). Only for a model that
    /// carries `pulls`; what it does is Dart's. [pressMs] and [travel]
    /// (design pixels) come with [IslandGesture.HOLD_SHORT], for the log:
    /// whether a hold that did not take was let go early or moved.
    fun gesture(kind: String, upUptimeMs: Long, pressMs: Long = -1L, travel: Int = -1)
}

/// The dash island: a glass capsule over another app, drawn from the model
/// Dart sends (`lib/state/dash_island.dart`). One implementation of its look
/// for both apps that draw it (android/island is compiled into each).
///
/// The host may hang a view under it ([attachment]: the helper's Dashboard /
/// Back row). The two are one object in one window: it drags and snaps as
/// one, and the row sits over the island instead when it snaps to the
/// bottom.
///
/// Main thread only. Everything here is in design pixels on the 1280x768
/// canvas, drawn through a canvas scaled by [IslandScale] and turned into
/// the panel's pixels only where Android is told a size or a place (the
/// window, the row hung under it, touches, [IslandHost.placed]): never dp.
@SuppressLint("ViewConstructor")
class IslandWindow(
    context: Context,
    private val wm: WindowManager,
    type: Int,
    faces: List<Typeface>,
    private val host: IslandHost,
) : FrameLayout(context) {
    companion object {
        /// Numeral, label and caption: Archivo's settings, in this order.
        val FACES = listOf("'wdth' 125, 'wght' 600", "'wdth' 100, 'wght' 600", "'wdth' 100, 'wght' 400")

        const val M = 12f
        const val EDGE = IslandTab.EDGE
        const val ROW = 72f
        // At least 460, wider only as its content needs ([IslandRow]):
        // at 460 the boot button sat on "100%" when stopped in a mode.
        // A fixed 508 changed size at every stop and start, and 550
        // (room for messages in the row) was too wide.
        // Messages go on a line of their own, [SUB] high.
        const val W_COLLAPSED = IslandRow.MIN
        const val SUB = 44f
        const val W_PILL = 220f
        const val BOOT = IslandRow.BOOT
        const val W_ATTENTION = 560f
        const val W_ACTION = 600f
        const val W_EXPANDED = IslandRow.PANEL_MAX
        const val H_ATTENTION = 96f
        const val H_ACTION = 120f
        const val H_EXPANDED = 220f

        /// Between the island and a row hung under it.
        const val GAP = 4f

        /// A critical alert, one that waits for an answer, or the open panel
        /// holds the island: nothing else goes beside it.
        fun holding(model: Map<String, Any?>): Boolean {
            val a = model["att"] as? Map<*, *>
            return a?.get("priority") == "critical" || a?.get("action") != null || model["state"] == "panel"
        }
    }

    /// The host has no fresh word from Dart: no numbers are shown.
    var stale = false
        set(value) {
            if (field == value) return
            field = value
            invalidate()
        }
    var draws = 0
    var maxDrawNanos = 0L
    // The tab and the full island share the saved anchor for this app.
    var snap = "tc"
        private set

    /// Another window draws this island (OpenDash, while the helper does):
    /// this one keeps its place on screen and draws nothing, takes no touch,
    /// and still hears touches on the app (ACTION_OUTSIDE).
    var elsewhere = false
        set(value) {
            if (field == value) return
            field = value
            refit()
        }

    /// A view hung under the island (over it when snapped to the bottom),
    /// [attachmentMin] wide at least and as wide as the island otherwise.
    var attachment: View? = null
        set(value) {
            if (field === value) return
            field?.let { removeView(it) }
            field = value
            if (value != null) addView(value, LayoutParams(attachmentWidth(), LayoutParams.WRAP_CONTENT, Gravity.TOP or Gravity.START))
            refit()
        }
    var attachmentMin = IslandRow.MIN

    var model: Map<String, Any?> = emptyMap()
        private set
    private var seq = -1
    private var reportedSeq = -1
    private val screen = Point()
    private var scale = readScreen()
    private val params = WindowManager.LayoutParams(
        0, 0,
        type,
        // WATCH_OUTSIDE_TOUCH: touches on the app underneath still go to
        // it; we only learn that one happened.
        WindowManager.LayoutParams.FLAG_NOT_FOCUSABLE or WindowManager.LayoutParams.FLAG_WATCH_OUTSIDE_TOUCH or
            WindowManager.LayoutParams.FLAG_HARDWARE_ACCELERATED,
        PixelFormat.TRANSLUCENT,
    ).apply { gravity = Gravity.TOP or Gravity.START }

    // The island's own size, animated; the window is only ever resized
    // at the two ends of an animation.
    private var w = W_COLLAPSED
    private var h = ROW
    private var targetW = W_COLLAPSED
    private var targetH = ROW
    private var grow = 1f
    private var destW = W_COLLAPSED
    private var destH = ROW
    // The last frame drew the tab; the island now growing came out of it.
    private var tabDrawn = false
    private var fromTab = false
    // A move and a resize wait for one empty frame ([relayout]).
    private var blank = false
    private var blankPosted = false
    private var blink: ValueAnimator? = null
    private var blinkOn = true
    private var animator: ValueAnimator? = null
    private var pulse: ValueAnimator? = null
    private var pulseAlpha = 1f

    private val lightTab = IslandTab.drawable(true)
    private val darkTab = IslandTab.drawable(false)
    private val rect = RectF()
    private val tmp = RectF()
    private val icon = RectF()
    private val path = Path()
    private val hits = ArrayList<Pair<RectF, String>>()
    private val fill = Paint(Paint.ANTI_ALIAS_FLAG)
    private val stroke = Paint(Paint.ANTI_ALIAS_FLAG).apply { style = Paint.Style.STROKE }
    private val grain = Paint().apply { shader = BitmapShader(noise(), Shader.TileMode.REPEAT, Shader.TileMode.REPEAT) }
    private val numeral = faces[0]
    private val label = faces[1]
    private val caption = faces[2]
    private val text = TextPaint(Paint.ANTI_ALIAS_FLAG).apply { fontFeatureSettings = "tnum" }
    private var gradientFor = -1f
    private var glass: Shader? = null
    private var edge: Shader? = null
    private var glassLight = false

    private var downX = 0f
    private var downY = 0f
    private var startX = 0
    private var startY = 0
    private var dragging = false
    private var travelled = 0f
    private var settle: ValueAnimator? = null
    private var downAt = 0L
    private var holdCheck: Runnable? = null
    // The drawn island follows a pull ([IslandGesture.stretch]) in place,
    // without asking Dart; it springs back on release.
    private var stretching = false
    private var stretchBase = 0f
    private var tabPull = 0f
    private var spring: ValueAnimator? = null
    // Android's 8 dp at Gen 1's own density (236), in design pixels like
    // the rest of the island: scaledTouchSlop follows whatever density
    // the scooter or another app set (one boot came up at 480).
    private val slop = 12f

    // The hold made visible: from touch-down an outline fills round the
    // island as it grows a little; at [IslandGesture.HOLD_MS] it lifts and
    // follows the finger. A press that showed nothing became a tap.
    private var holdP = 0f
    private var holdFrom = 0f
    private var lifted = false
    // The press came down on the island itself, not on one of its buttons.
    private var downOnBody = false
    private var holdTold = false
    private val ring = Path()
    private val ringPart = Path()
    private val ringMeasure = PathMeasure()
    private val arc = RectF()
    private val ringFor = RectF()
    private var ringRadius = -1f
    private val holdIn = ValueAnimator.ofFloat(0f, 1f).apply {
        duration = IslandGesture.HOLD_MS
        interpolator = LinearInterpolator()
        addUpdateListener {
            holdP = IslandGesture.holdProgress(SystemClock.uptimeMillis() - downAt)
            invalidate()
        }
    }
    private val holdOut = ValueAnimator.ofFloat(1f, 0f).apply {
        duration = 160
        interpolator = DecelerateInterpolator(1.5f)
        addUpdateListener {
            holdP = holdFrom * (it.animatedValue as Float)
            invalidate()
        }
    }

    init {
        setWillNotDraw(false)
        clipChildren = false
    }

    /// `currentWindowMetrics` is Android 11; Gen 1 is Android 10.
    private fun readScreen(): IslandScale {
        @Suppress("DEPRECATION") wm.defaultDisplay.getRealSize(screen)
        return IslandScale.of(screen.x, screen.y)
    }

    override fun onConfigurationChanged(newConfig: android.content.res.Configuration?) {
        super.onConfigurationChanged(newConfig)
        scale = readScreen()
        if (isAttachedToWindow && !dragging) relayout(max(w, destW), max(h, destH))
        invalidate()
    }

    private fun noise(): Bitmap {
        val size = 64
        val random = Random(7)
        val pixels = IntArray(size * size) { Color.argb(random.nextInt(18), 255 * random.nextInt(2), 255 * random.nextInt(2), 255 * random.nextInt(2)) }
        return Bitmap.createBitmap(pixels, size, size, Bitmap.Config.ARGB_8888)
    }

    fun addTo(first: Map<String, Any?>) {
        model = first
        seq = int("seq")
        snap = host.snapFor(first)
        measureTarget()
        w = targetW
        h = targetH
        destW = w
        destH = h
        place(w, h)
        wm.addView(this, params)
    }

    fun remove() {
        settle?.cancel()
        holdIn.cancel()
        holdOut.cancel()
        spring?.cancel()
        holdCheck?.let { removeCallbacks(it) }
        if (dragging) host.carried(false)
        host.placed(null, false)
        animator?.cancel()
        pulse?.cancel()
        blink?.cancel()
        try {
            wm.removeView(this)
        } catch (_: Exception) {
        }
    }

    /// The rider dropped the island elsewhere in the other window that
    /// draws it: this one follows, so a hand-over back finds it there.
    fun snapTo(next: String) {
        if (next == snap || dragging) return
        snap = next
        relayout(max(w, destW), max(h, destH))
        invalidate()
    }

    fun show(next: Map<String, Any?>) {
        val app = model["app"]
        model = next
        seq = int("seq")
        if (next["app"] != app) snap = host.snapFor(next)
        measureTarget()
        // Against where the animation is going, not where it is: a speed
        // update mid-grow restarted it every time, and two
        // critical alerts were not up within their second.
        if (targetW != destW || targetH != destH) resize() else if (next["app"] != app) relayout(w, h)
        val blinking = (bool("left") || bool("right")) && !stale
        if (blinking && blink == null) {
            blink = ValueAnimator.ofInt(0, 1).apply {
                duration = 700
                repeatCount = ValueAnimator.INFINITE
                addUpdateListener {
                    val on = it.animatedFraction < 0.5f
                    if (on != blinkOn) {
                        blinkOn = on
                        invalidate()
                    }
                }
                start()
            }
        } else if (!blinking) {
            blink?.cancel()
            blink = null
            blinkOn = true
        }
        val critical = (att()?.get("priority") == "critical")
        if (critical && pulse == null) {
            pulse = ValueAnimator.ofFloat(1f, 0.55f).apply {
                duration = 600
                repeatMode = ValueAnimator.REVERSE
                repeatCount = ValueAnimator.INFINITE
                addUpdateListener {
                    pulseAlpha = it.animatedValue as Float
                    invalidate()
                }
                start()
            }
        } else if (!critical) {
            pulse?.cancel()
            pulse = null
            pulseAlpha = 1f
        }
        report()
        invalidate()
    }

    /// The island draws nothing: over Android's own screens with the
    /// helper's row as the way back (Dart's `ghost`), drawn elsewhere, or
    /// under OpenDash's Apps sheet (state `sheet`), where the window stays
    /// only to hear touches for the scooter's idle lock.
    private fun ghost() = bool("ghost") || elsewhere || model["state"] == "sheet"

    private fun rowShown() = !elsewhere && attachment?.let { it.visibility == VISIBLE } == true

    private fun attachmentWidth() = scale.px(max(if (ghost()) 0f else destW, attachmentMin))

    /// Sizes and place again after something other than the model changed.
    private fun refit() {
        measureTarget()
        if (!isAttachedToWindow) return
        if (targetW != destW || targetH != destH) resize() else relayout(max(w, destW), max(h, destH))
        report()
        invalidate()
    }

    private fun att(): Map<*, *>? = model["att"] as? Map<*, *>

    private fun navCount(): Int {
        val apps = (model["apps"] as? List<*>)?.size ?: 0
        return apps + (if (bool("navBack")) 1 else 0) + (if (model["wayBack"] != false) 1 else 0) + (if (bool("allApps")) 1 else 0)
    }

    private fun measureTarget() {
        val a = att()
        when {
            bool("tucked") -> {
                targetW = IslandTab.BAND_WIDTH - 2 * M
                targetH = IslandTab.BAND_DEPTH - 2 * M
            }
            // The window stays (OpenDash's is what tells the scooter the
            // rider is there, BackgroundTouch), draws no island and, with
            // nothing hung under it, takes no touch.
            ghost() -> {
                targetW = 0f
                targetH = 0f
            }
            a != null -> {
                val action = a["action"] != null
                targetW = if (action) W_ACTION else W_ATTENTION
                targetH = ROW + if (action) H_ACTION else H_ATTENTION
            }
            model["state"] == "panel" -> {
                val count = navCount()
                // Allow 144 px per destination plus the gaps and side insets.
                targetW = maxOf(rowWidth(), (36f + 144f * count + 12f * (count - 1)).coerceAtMost(W_EXPANDED))
                targetH = ROW + if (count == 0) 132f else H_EXPANDED
            }
            else -> {
                targetW = if (bool("pill")) max(W_PILL, subWidth()) else rowWidth()
                targetH = ROW + if (model["sub"] != null) SUB else 0f
            }
        }
    }

    /// Room for a line of words under the narrow pill ("Move it when
    /// stopped"); a line with a bar fits as it is.
    private fun subWidth(): Float {
        val sub = model["sub"] as? Map<*, *> ?: return 0f
        if (sub["bar"] != null) return 0f
        text.typeface = label
        text.textSize = 20f
        return text.measureText(sub["text"] as? String ?: "") + 52f
    }

    /// What [drawRow] will draw, measured with its paints.
    private fun rowWidth(compact: Boolean = model["state"] == "compact"): Float {
        fun measure(s: String, face: Typeface, size: Float): Float {
            if (s.isEmpty()) return 0f
            text.typeface = face
            text.textSize = size
            return text.measureText(s)
        }
        val speed = str("speed")
        val soc = model["soc"] as? Number
        return IslandRow.width(
            speed = measure(speed, numeral, 50f),
            speedRoom = if (speed.all { it.isDigit() }) measure("88", numeral, 50f) else 0f,
            label = maxOf(measure(str("unit"), caption, 20f), measure(str("mode"), label, 20f)),
            socNumber = if (soc == null) 0f else measure(model["socText"] as? String ?: soc.toInt().toString(), numeral, 30f),
            percent = if (soc == null) 0f else measure("%", caption, 20f),
            trunk = bool("trunk") && compact,
            lamps = listOf("highBeam", "trunkOpen").count { bool(it) },
        )
    }

    /// The closed island this model stands for, tucked or not: where the
    /// tab goes.
    private fun closedWidth(): Float = if (bool("pill")) max(W_PILL, subWidth()) else rowWidth(compact = true)

    /// One resize to the larger of the two sizes, the animation inside
    /// it, then one more to the final size: a resize per frame is a
    /// relayout and a new buffer each time.
    private fun resize() {
        animator?.cancel()
        spring?.cancel()
        stretching = false
        val fromW = w
        val fromH = h
        val toW = targetW
        val toH = targetH
        destW = toW
        destH = toH
        val growing = toW * toH >= fromW * fromH
        fromTab = tabDrawn && !bool("tucked")
        relayout(max(fromW, toW), max(fromH, toH))
        animator = ValueAnimator.ofFloat(0f, 1f).apply {
            duration = if (growing) 250 else 200
            interpolator = if (growing) DecelerateInterpolator(1.5f) else AccelerateInterpolator(1.5f)
            addUpdateListener {
                val t = it.animatedValue as Float
                w = fromW + (toW - fromW) * t
                h = fromH + (toH - fromH) * t
                grow = if (growing) t else 1f - t
                placeAttachment()
                invalidate()
                if (it.animatedFraction >= 1f) {
                    grow = 1f
                    relayout(toW, toH)
                }
            }
            // The frame that reports what was drawn must come after the
            // animation has ended.
            addListener(object : AnimatorListenerAdapter() {
                override fun onAnimationEnd(animation: Animator) = invalidate()
            })
            start()
        }
    }

    /// The attachment's size, measured at the width it will be given.
    private fun attachmentSize(): Pair<Int, Int> {
        val a = attachment ?: return 0 to 0
        if (!rowShown()) return 0 to 0
        val aw = attachmentWidth()
        val lp = a.layoutParams
        if (lp != null && lp.width != aw) {
            lp.width = aw
            a.layoutParams = lp
        }
        a.measure(MeasureSpec.makeMeasureSpec(aw, MeasureSpec.EXACTLY), MeasureSpec.makeMeasureSpec(screen.y, MeasureSpec.AT_MOST))
        return aw to a.measuredHeight
    }

    /// The window around an island [width] x [height] and anything under it.
    private fun place(width: Float, height: Float) {
        val (aw, ah) = attachmentSize()
        val (ww, wh) = scale.window(width, height, aw, ah, M, GAP)
        params.width = ww
        params.height = wh
        // The tab's band reaches the edge: Android keeps the window under
        // the status bar while that shows over the app.
        val tucked = bool("tucked")
        val inset = if (tucked) 0 else scale.px(EDGE - M)
        params.x = if (tucked) {
            val b = band()
            (scale.px((b.left + b.right) / 2f) - ww / 2).coerceIn(0, max(0, screen.x - ww))
        } else {
            IslandTab.windowLeft(screen.x, snap, ww, inset)
        }
        params.y = if (snap[0] == 'b') screen.y - wh - inset else inset
        report()
    }

    /// Where the island will be once any animation ends, for a row drawn by
    /// another window to sit against; and whether it is held.
    fun report() {
        val touchable = !ghost() || rowShown()
        val flag = WindowManager.LayoutParams.FLAG_NOT_TOUCHABLE
        if (touchable == (params.flags and flag != 0)) {
            params.flags = if (touchable) params.flags and flag.inv() else params.flags or flag
            if (isAttachedToWindow) {
                try {
                    wm.updateViewLayout(this, params)
                } catch (_: Exception) {
                }
            }
        }
        if (ghost()) {
            host.placed(null, false)
            return
        }
        val vw = scale.px(destW)
        val vh = scale.px(destH)
        val edge = scale.px(EDGE.toFloat())
        val x = when (snap[1]) {
            'l' -> edge
            'r' -> screen.x - edge - vw
            else -> (screen.x - vw) / 2
        }
        // The window is laid out below the status bar, not from the top
        // of the screen: where it really landed, once it has.
        val shift = if (isAttachedToWindow && isLaidOut) {
            val at = IntArray(2)
            getLocationOnScreen(at)
            at[1] - params.y
        } else {
            0
        }
        if (bool("tucked")) {
            val b = band()
            val top = scale.px(b.top) + shift
            host.placed(Rect(scale.px(b.left), top, scale.px(b.right), top + scale.px(IslandTab.BAND_DEPTH.toFloat())), holding(model))
            return
        }
        val y = (if (snap[0] == 'b') screen.y - edge - vh else edge) + shift
        host.placed(Rect(x, y, x + vw, y + vh), holding(model))
    }

    private fun band() = IslandTab.band(scale.design(screen.x.toFloat()), scale.design(screen.y.toFloat()), snap, 0f, closedWidth())

    // isLaidOut turns true only after onLayout returns.
    override fun onLayout(changed: Boolean, left: Int, top: Int, right: Int, bottom: Int) {
        super.onLayout(changed, left, top, right, bottom)
        placeAttachment()
        post { if (isAttachedToWindow) report() }
    }

    /// The attachment follows the island's edge as it grows, by translation:
    /// no layout per frame.
    private fun placeAttachment() {
        val a = attachment ?: return
        val aw = a.measuredWidth.toFloat()
        val ah = a.measuredHeight.toFloat()
        val m = scale.pxf(M)
        a.translationX = when (snap[1]) {
            'l' -> m
            'r' -> width - m - aw
            else -> (width - aw) / 2f
        }
        val above = scale.pxf(h + if (h > 0f) GAP else 0f)
        a.translationY = if (snap[0] == 'b') height - m - above - ah else m + above
    }

    private fun relayout(width: Float, height: Float) {
        val x = params.x
        val y = params.y
        val pw = params.width
        val ph = params.height
        place(width, height)
        val moved = params.x != x || params.y != y
        val sized = params.width != pw || params.height != ph
        // Android moves a window at once but shows its last frame, drawn
        // for the old size, at the new place until the next one: the tab
        // flicked sideways by half the island's width as it grew into it,
        // and back as it tucked (2026-12-06). Into or out of the tab, one
        // empty frame goes first; the tab is too small to be missed for it.
        if (blank || (moved && sized && (tabDrawn || bool("tucked")) && isAttachedToWindow && isLaidOut && windowVisibility == VISIBLE)) {
            blank = true
            invalidate()
            return
        }
        applyLayout()
    }

    private fun applyLayout() {
        try {
            wm.updateViewLayout(this, params)
        } catch (_: Exception) {
        }
        placeAttachment()
    }

    override fun draw(canvas: Canvas) {
        if (!blank) {
            super.draw(canvas)
            return
        }
        if (blankPosted) return
        blankPosted = true
        // The next frame, once this empty one is on screen.
        postOnAnimation {
            blank = false
            blankPosted = false
            if (isAttachedToWindow) applyLayout()
            invalidate()
        }
    }

    override fun onWindowVisibilityChanged(visibility: Int) {
        super.onWindowVisibilityChanged(visibility)
        if (visibility != VISIBLE && isAttachedToWindow) host.lost()
    }

    private fun int(key: String): Int = (model[key] as? Number)?.toInt() ?: 0
    private fun bool(key: String): Boolean = model[key] == true
    private fun str(key: String): String = model[key] as? String ?: ""
    private fun alpha(color: Int, a: Float): Int = Color.argb((Color.alpha(color) * a).toInt(), Color.red(color), Color.green(color), Color.blue(color))

    override fun onDraw(canvas: Canvas) {
        tabDrawn = false
        if (!ghost() && h > 0f) {
            canvas.save()
            canvas.scale(scale.f, scale.f)
            drawIsland(canvas, scale.design(width.toFloat()), scale.design(height.toFloat()))
            canvas.restore()
        }
        if (seq != reportedSeq) {
            reportedSeq = seq
            val drawn = seq
            val ghost = ghost()
            post { if (isAttachedToWindow && windowVisibility == VISIBLE) host.drawn(drawn, model["state"], ghost) }
        }
    }

    /// [width] x [height]: the window, in design pixels.
    private fun drawIsland(canvas: Canvas, width: Float, height: Float) {
        val started = System.nanoTime()
        val light = bool("light")
        val bone = int("bone")
        val ash = int("ash")
        val hair = alpha(bone, 0.12f)

        if (bool("tucked")) {
            // The window is laid out under the status bar when that shows,
            // so the band's top in it is its own top.
            // The window is placed round the band ([place]).
            val band = IslandTab.band(width, height, "${snap[0]}c", 0f)
            val pill = IslandTab.pill(band, snap, tabPull)
            tabDrawn = true
            val tab = if (light) lightTab else darkTab
            tab.setBounds(pill.left.toInt(), pill.top.toInt(), pill.right.toInt(), pill.bottom.toInt())
            tab.draw(canvas)
            hits.clear()
            hits.add(RectF(band.left, band.top, band.right, band.bottom) to "untuck")
            draws++
            maxDrawNanos = max(maxDrawNanos, System.nanoTime() - started)
            return
        }

        val left = IslandTab.drawnLeft(width, snap, w, destW, M, fromTab)
        val top = if (snap[0] == 'b') height - M - h else M
        rect.set(left, top, left + w, top + h)
        val radius = if (model["state"] == "panel") 32f else 36f
        hits.clear()
        val lift = canvas.save()
        if (holdP > 0f) {
            val s = IslandGesture.holdScale(holdP, w, M)
            canvas.scale(s, s, rect.centerX(), rect.centerY())
        }

        if (glass == null || gradientFor != h || glassLight != light) {
            gradientFor = h
            glassLight = light
            glass = if (light) {
                LinearGradient(0f, 0f, 0f, h, Color.argb(250, 255, 255, 255), Color.argb(246, 238, 241, 245), Shader.TileMode.CLAMP)
            } else {
                LinearGradient(0f, 0f, 0f, h, Color.argb(246, 30, 35, 44), Color.argb(250, 12, 15, 20), Shader.TileMode.CLAMP)
            }
            val (a0, a1, a2, a3) = if (light) listOf(255, 128, 51, 178) else listOf(87, 20, 8, 31)
            edge = LinearGradient(
                0f, 0f, 0f, h,
                intArrayOf(Color.argb(a0, 255, 255, 255), Color.argb(a1, 255, 255, 255), Color.argb(a2, 255, 255, 255), Color.argb(a3, 255, 255, 255)),
                floatArrayOf(0f, 0.4f, 0.72f, 1f), Shader.TileMode.CLAMP,
            )
        }

        canvas.save()
        canvas.translate(0f, rect.top)
        tmp.set(rect.left, 0f, rect.right, h)
        // A paint's own alpha scales its shader: left at the last chip's
        // 9 % it drew the open panel almost clear over the app behind.
        fill.color = Color.BLACK
        fill.shader = glass
        if (lifted) {
            fill.setShadowLayer(12f, 0f, 5f, if (light) Color.argb(150, 10, 15, 25) else Color.argb(200, 0, 0, 0))
        } else {
            fill.setShadowLayer(10f, 0f, 3f, if (light) Color.argb(110, 10, 15, 25) else Color.argb(150, 0, 0, 0))
        }
        canvas.drawRoundRect(tmp, radius, radius, fill)
        fill.clearShadowLayer()
        fill.shader = null
        path.rewind()
        path.addRoundRect(tmp, radius, radius, Path.Direction.CW)
        canvas.save()
        canvas.clipPath(path)
        canvas.drawRect(tmp, grain)
        canvas.restore()
        stroke.shader = null
        stroke.strokeWidth = 1f
        // Dark glass gets a light outline: a black one vanished over a
        // black app.
        stroke.color = if (light) Color.argb(80, 26, 29, 35) else Color.argb(56, 255, 255, 255)
        canvas.drawRoundRect(tmp, radius, radius, stroke)
        tmp.inset(1.25f, 1.25f)
        stroke.shader = edge
        stroke.strokeWidth = 1.5f
        canvas.drawRoundRect(tmp, radius - 1.25f, radius - 1.25f, stroke)
        stroke.shader = null
        canvas.restore()
        if (holdP > 0f && !lifted) holdRing(canvas, radius, if (model["accent"] is Number) int("accent") else bone)

        val a = att()
        if (a != null) {
            val critical = a["priority"] == "critical"
            stroke.strokeWidth = 2f
            stroke.color = alpha(if (critical) int("critical") else if (a["priority"] == "warning") int("warning") else hair, if (critical) pulseAlpha else 1f)
            canvas.drawRoundRect(rect, radius, radius, stroke)
        }

        // With the bottom edge snapped the status row stays nearest the
        // edge and the island grows upward.
        val rowTop = if (snap[0] == 'b') rect.bottom - ROW else rect.top
        val extraTop = if (snap[0] == 'b') rect.top else rect.top + ROW
        drawRow(canvas, rect.left, rowTop, bone, ash, hair)
        if (h > ROW + 1f) {
            fill.color = hair
            val y = if (snap[0] == 'b') rowTop else extraTop
            canvas.drawRect(rect.left + 1, y, rect.right - 1, y + 1, fill)
            canvas.save()
            canvas.clipRect(rect.left, extraTop, rect.right, extraTop + h - ROW)
            val fade = ((grow - 0.5f) * 2f).coerceIn(0f, 1f)
            canvas.saveLayerAlpha(rect.left, extraTop, rect.right, extraTop + h - ROW, (fade * 255).toInt())
            if (a != null) drawAttention(canvas, a, rect.left, extraTop, bone, ash, hair)
            else if (model["state"] == "panel") drawPanel(canvas, rect.left, extraTop, bone, ash, hair)
            else (model["sub"] as? Map<*, *>)?.let { drawSub(canvas, it, rect.left, extraTop, bone, hair) }
            canvas.restore()
            canvas.restore()
        }
        countdown(canvas, radius, bone)
        canvas.restoreToCount(lift)

        draws++
        maxDrawNanos = max(maxDrawNanos, System.nanoTime() - started)
    }

    /// The outline of a hold under way, from the top centre round,
    /// [holdP] of the way.
    private fun holdRing(canvas: Canvas, radius: Float, color: Int) {
        val r = minOf(radius, rect.height() / 2f, rect.width() / 2f)
        if (ringFor != rect || ringRadius != r) {
            ringFor.set(rect)
            ringRadius = r
            val b = rect
            ring.rewind()
            ring.moveTo(b.centerX(), b.top)
            ring.lineTo(b.right - r, b.top)
            arc.set(b.right - 2 * r, b.top, b.right, b.top + 2 * r)
            ring.arcTo(arc, -90f, 90f)
            ring.lineTo(b.right, b.bottom - r)
            arc.set(b.right - 2 * r, b.bottom - 2 * r, b.right, b.bottom)
            ring.arcTo(arc, 0f, 90f)
            ring.lineTo(b.left + r, b.bottom)
            arc.set(b.left, b.bottom - 2 * r, b.left + 2 * r, b.bottom)
            ring.arcTo(arc, 90f, 90f)
            ring.lineTo(b.left, b.top + r)
            arc.set(b.left, b.top, b.left + 2 * r, b.top + 2 * r)
            ring.arcTo(arc, 180f, 90f)
            ring.close()
            ringMeasure.setPath(ring, true)
        }
        ringPart.rewind()
        ringMeasure.getSegment(0f, ringMeasure.length * holdP, ringPart, true)
        stroke.strokeWidth = 3f
        stroke.color = color
        stroke.strokeCap = Paint.Cap.ROUND
        canvas.drawPath(ringPart, stroke)
        stroke.strokeCap = Paint.Cap.BUTT
    }

    /// Dart's deadline for what the island shows now (`ends_at`, over
    /// `ends_ms`: the open panel closing, the island tucking away): a thin
    /// bar on its far edge drains to it. Without the keys (an older
    /// OpenDash), none.
    private fun countdown(canvas: Canvas, radius: Float, bone: Int) {
        if (stale) return
        val at = (model["ends_at"] as? Number)?.toLong() ?: return
        val span = (model["ends_ms"] as? Number)?.toFloat() ?: return
        val left = at - SystemClock.uptimeMillis()
        if (span <= 0f || left <= 0L) return
        val f = (left / span).coerceIn(0f, 1f)
        val inset = radius * 0.75f
        val y = if (snap[0] == 'b') rect.top + 3f else rect.bottom - 6f
        fill.color = alpha(bone, 0.12f)
        tmp.set(rect.left + inset, y, rect.right - inset, y + 3f)
        canvas.drawRoundRect(tmp, 1.5f, 1.5f, fill)
        fill.color = if (model["accent"] is Number) int("accent") else bone
        tmp.right = tmp.left + (tmp.width()) * f
        canvas.drawRoundRect(tmp, 1.5f, 1.5f, fill)
        // A slow bar: 30 redraws a second are plenty.
        postInvalidateDelayed(32)
    }

    private fun drawRow(canvas: Canvas, x0: Float, y0: Float, bone: Int, ash: Int, hair: Int) {
        val mid = y0 + ROW / 2
        hits.add(RectF(x0, y0, x0 + w, y0 + ROW) to "row")
        if (bool("pill")) {
            // Nothing to show over the stock dashboard or one of
            // Android's own screens: only the way back.
            text.typeface = label
            text.textSize = 24f
            text.color = if (stale) ash else bone
            backLabel(canvas, x0 + w / 2, mid, 24f, text.color)
            return
        }
        val warning = int("warning")
        // Green, as on the dashboard (SignalColors in Dart).
        val turn = int("turn")
        arrow(canvas, x0 + 34f, mid, true, if (bool("left") && !stale && blinkOn) turn else alpha(bone, 0.16f))
        arrow(canvas, x0 + w - 34f, mid, false, if (bool("right") && !stale && blinkOn) turn else alpha(bone, 0.16f))

        var x = x0 + 62f
        fill.color = if (stale) ash else int("accent")
        tmp.set(x, mid - 20, x + 5, mid + 20)
        canvas.drawRoundRect(tmp, 2.5f, 2.5f, fill)
        x += 17f

        text.typeface = numeral
        text.textSize = 50f
        text.color = if (stale) ash else bone
        val speed = if (stale) "––" else str("speed")
        canvas.drawText(speed, x, mid + 18f, text)
        x += text.measureText(speed) + 7f
        val unit = if (stale) "" else str("unit")
        var unitWidth = 0f
        if (unit.isNotEmpty()) {
            text.typeface = caption
            text.textSize = 20f
            text.color = ash
            canvas.drawText(unit, x, mid + 20f, text)
            unitWidth = text.measureText(unit)
        }
        // The drive mode in words, above the unit, in the mode's colour.
        val mode = if (stale) "" else str("mode")
        if (mode.isNotEmpty()) {
            text.typeface = label
            text.textSize = 20f
            text.color = int("accent")
            canvas.drawText(mode, x, mid - 4f, text)
            unitWidth = maxOf(unitWidth, text.measureText(mode))
        }
        x += unitWidth
        x += 16f
        fill.color = hair
        canvas.drawRect(x, mid - 17, x + 1, mid + 17, fill)
        x += 17f

        val soc = model["soc"] as? Number
        if (soc != null && !stale) {
            stroke.strokeWidth = 2f
            stroke.color = ash
            tmp.set(x, mid - 8, x + 30, mid + 8)
            canvas.drawRoundRect(tmp, 4f, 4f, stroke)
            fill.color = ash
            canvas.drawRect(x + 31, mid - 3, x + 34, mid + 3, fill)
            fill.color = int("socColor")
            tmp.set(x + 3, mid - 5, x + 3 + 24 * (soc.toInt().coerceIn(0, 100) / 100f), mid + 5)
            canvas.drawRoundRect(tmp, 1.5f, 1.5f, fill)
            x += 43f
            text.typeface = numeral
            text.textSize = 30f
            text.color = bone
            val value = model["socText"] as? String ?: soc.toInt().toString()
            canvas.drawText(value, x, mid + 11f, text)
            x += text.measureText(value) + 3f
            text.typeface = caption
            text.textSize = 20f
            text.color = ash
            canvas.drawText("%", x, mid + 11f, text)
            x += text.measureText("%") + 14f
        }
        var right = x0 + w - IslandRow.TRAIL
        if (!stale) {
            if (bool("trunk") && model["state"] == "compact") {
                right -= BOOT
                tmp.set(right + 6f, mid - 28f, right + 62f, mid + 28f)
                fill.color = alpha(bone, 0.09f)
                canvas.drawRoundRect(tmp, 28f, 28f, fill)
                stroke.strokeWidth = 1f
                stroke.color = hair
                canvas.drawRoundRect(tmp, 28f, 28f, stroke)
                boot(canvas, tmp.centerX(), mid, bone)
                hits.add(RectF(right, y0, right + BOOT, y0 + ROW) to "trunk")
            }
            // Whatever does not fit after the battery is left out: the
            // alert dot first, since it is the one that asks for a look.
            if (bool("dot") && right - 24f >= x) {
                right -= 24f
                fill.color = warning
                canvas.drawCircle(right + 12f, mid, 6f, fill)
            }
            if (bool("highBeam") && right - 40f >= x) {
                right -= 40f
                beam(canvas, right + 20f, mid, int("beam"))
            }
            if (bool("trunkOpen") && right - 40f >= x) {
                right -= 40f
                boot(canvas, right + 20f, mid, warning)
            }
        }
        // A handle on the edge the panel opens from: the closed island
        // gave no sign that a tap opens it.
        if (bool("opens") && !stale && model["state"] == "compact") {
            fill.color = alpha(bone, 0.28f)
            val hy = if (snap[0] == 'b') y0 + 5f else y0 + ROW - 9f
            tmp.set(x0 + w / 2 - 18f, hy, x0 + w / 2 + 18f, hy + 4f)
            canvas.drawRoundRect(tmp, 2f, 2f, fill)
        }
        val note = if (stale) "OpenDash not responding" else str("note")
        if (note.isNotEmpty()) {
            val strong = stale || bool("noteStrong")
            text.typeface = if (strong) label else caption
            text.textSize = 20f
            text.color = if (stale) warning else int("noteColor")
            // All of it or none: "115 km" cut to "11…" says the wrong
            // thing (seen in the Chrome preview). The open
            // panel has the room.
            if (text.measureText(note) <= right - x - 6f) canvas.drawText(note, x, mid + 7f, text)
        }
    }

    private fun drawSub(canvas: Canvas, sub: Map<*, *>, x0: Float, y0: Float, bone: Int, hair: Int) {
        val mid = y0 + SUB / 2
        val from = x0 + 26f
        val end = x0 + w - 26f
        val message = sub["text"] as? String ?: ""
        val bar = (sub["bar"] as? Number)?.toFloat()
        text.typeface = label
        text.textSize = 20f
        text.color = bone
        if (bar == null) {
            canvas.drawText(TextUtils.ellipsize(message, text, end - from, TextUtils.TruncateAt.END).toString(), from, mid + 6.5f, text)
            return
        }
        canvas.drawText(message, from, mid + 6.5f, text)
        // A countdown is not a share of anything: no "0%" beside "Locking".
        val percent = if (sub["percent"] == false) "" else "${(bar * 100).toInt()}%"
        val left = from + text.measureText(message) + 18f
        text.typeface = numeral
        val right = if (percent.isEmpty()) end else end - text.measureText(percent) - 14f
        fill.color = hair
        tmp.set(left, mid - 3, right, mid + 3)
        canvas.drawRoundRect(tmp, 3f, 3f, fill)
        fill.color = bone
        tmp.set(left, mid - 3, left + (right - left) * bar.coerceIn(0f, 1f), mid + 3)
        canvas.drawRoundRect(tmp, 3f, 3f, fill)
        if (percent.isNotEmpty()) canvas.drawText(percent, end - text.measureText(percent), mid + 6.5f, text)
    }

    private fun drawAttention(canvas: Canvas, a: Map<*, *>, x0: Float, y0: Float, bone: Int, ash: Int, hair: Int) {
        val rowH = h - ROW
        val mid = y0 + (if (a["action"] != null) H_ACTION else H_ATTENTION) / 2
        hits.add(RectF(x0, y0, x0 + w, y0 + rowH) to "att")
        var right = x0 + w - 12f
        for (key in listOf("action", "action2")) {
            val caption = a[key] as? String ?: continue
            text.typeface = label
            text.textSize = 24f
            val bw = text.measureText(caption) + 60f
            tmp.set(right - bw, mid - 48, right, mid + 48)
            val primary = key == "action"
            fill.color = if (primary) bone else alpha(bone, 0.09f)
            canvas.drawRoundRect(tmp, 28f, 28f, fill)
            if (!primary) {
                stroke.strokeWidth = 1f
                stroke.color = hair
                canvas.drawRoundRect(tmp, 28f, 28f, stroke)
            }
            text.color = if (primary) (if (bool("light")) Color.WHITE else Color.rgb(11, 13, 17)) else bone
            canvas.drawText(caption, tmp.centerX() - text.measureText(caption) / 2, mid + 8f, text)
            hits.add(RectF(tmp) to key)
            right -= bw + 12f
        }

        val priority = a["priority"]
        val disc = if (priority == "critical") int("critical") else if (priority == "warning") int("warning") else ash
        fill.color = disc
        canvas.drawCircle(x0 + 52f, mid, 26f, fill)
        val badge = a["badge"] as? String ?: ""
        if (badge.isNotEmpty()) {
            text.typeface = numeral
            text.textSize = 30f
            // The light island's warning amber is dark: black on it did not read.
            text.color = if (Color.luminance(disc) < 0.3f) Color.WHITE else Color.rgb(20, 22, 26)
            canvas.drawText(badge, x0 + 52f - text.measureText(badge) / 2, mid + 11f, text)
        }

        val textLeft = x0 + 96f
        val room = right - textLeft - 8f
        val body = a["body"] as? String ?: ""
        text.typeface = label
        text.textSize = 28f
        text.color = bone
        val title = TextUtils.ellipsize(a["title"] as? String ?: "", text, room, TextUtils.TruncateAt.END).toString()
        canvas.drawText(title, textLeft, if (body.isEmpty()) mid + 10f else mid - 2f, text)
        if (body.isNotEmpty()) {
            text.typeface = caption
            text.textSize = 20f
            text.color = ash
            canvas.drawText(TextUtils.ellipsize(body, text, room, TextUtils.TruncateAt.END).toString(), textLeft, mid + 24f, text)
        }
    }

    private fun drawPanel(canvas: Canvas, x0: Float, y0: Float, bone: Int, ash: Int, hair: Int) {
        val controls = (model["controls"] as? List<*>).orEmpty().filterIsInstance<Map<*, *>>()
        val gap = 12f
        val inner = w - 36f
        if (controls.isNotEmpty()) {
            val cw = (inner - gap * (controls.size - 1)) / controls.size
            controls.forEachIndexed { i, c ->
                val id = c["id"] as? String ?: return@forEachIndexed
                val on = c["on"] == true
                val enabled = c["enabled"] != false
                val a = if (enabled) 1f else 0.38f
                tmp.set(x0 + 18f + i * (cw + gap), y0 + 14f, x0 + 18f + i * (cw + gap) + cw, y0 + 118f)
                val active = if (id == "hazard") int("warning") else int("beam")
                fill.color = if (on) active else alpha(bone, 0.09f * a)
                canvas.drawRoundRect(tmp, 20f, 20f, fill)
                if (!on) {
                    stroke.strokeWidth = 1f
                    stroke.color = hair
                    canvas.drawRoundRect(tmp, 20f, 20f, stroke)
                }
                val ink = if (on) Color.rgb(11, 13, 17) else alpha(bone, a)
                when (id) {
                    "hazard" -> hazard(canvas, tmp.centerX(), tmp.top + 38f, ink)
                    "highBeam" -> beam(canvas, tmp.centerX(), tmp.top + 38f, ink)
                    else -> boot(canvas, tmp.centerX(), tmp.top + 38f, ink)
                }
                val caption = c["label"] as? String ?: ""
                text.typeface = label
                text.textSize = 20f
                text.color = ink
                canvas.drawText(caption, tmp.centerX() - text.measureText(caption) / 2, tmp.top + 84f, text)
                if (enabled) hits.add(RectF(tmp) to id)
            }
        }

        val apps = (model["apps"] as? List<*>).orEmpty().filterIsInstance<Map<*, *>>()
        val navBack = bool("navBack")
        val count = navCount()
        if (count == 0) return
        val dashboard = model["wayBack"] != false
        text.typeface = label
        text.textSize = 22f
        val allAppsGlyph = 18f
        val allAppsNeed = if (bool("allApps")) text.measureText("Apps") + allAppsGlyph + 8f + 24f else 0f
        val (unit, allAppsW) = IslandRow.navKeys(inner, gap, count, dashboard, allAppsNeed)
        var x = x0 + 18f
        val top = y0 + 130f
        if (dashboard) {
            tmp.set(x, top, x + unit * 1.3f, top + 72f)
            fill.color = bone
            canvas.drawRoundRect(tmp, 20f, 20f, fill)
            text.typeface = label
            text.textSize = 22f
            text.color = if (bool("light")) Color.WHITE else Color.rgb(11, 13, 17)
            backLabel(canvas, tmp.centerX(), tmp.centerY(), 22f, text.color)
            hits.add(RectF(tmp) to "back")
            x += unit * 1.3f + gap
        }
        // Android's Back, for the page in the app: a curved arrow, so it
        // does not read as the way back to OpenDash beside it.
        if (navBack) {
            tmp.set(x, top, x + unit, top + 72f)
            fill.color = alpha(bone, 0.09f)
            canvas.drawRoundRect(tmp, 20f, 20f, fill)
            stroke.strokeWidth = 1f
            stroke.color = hair
            canvas.drawRoundRect(tmp, 20f, 20f, stroke)
            text.typeface = label
            text.textSize = 22f
            text.color = bone
            val word = "Back"
            val glyph = 22f
            val left = tmp.centerX() - (glyph + 8f + text.measureText(word)) / 2
            undo(canvas, left + glyph / 2, tmp.centerY(), glyph, bone)
            canvas.drawText(word, left + glyph + 8f, tmp.centerY() + 8f, text)
            hits.add(RectF(tmp) to "navBack")
            x += unit + gap
        }
        text.typeface = label
        text.textSize = 22f
        for (app in apps) {
            tmp.set(x, top, x + unit, top + 72f)
            fill.color = alpha(bone, 0.09f)
            canvas.drawRoundRect(tmp, 20f, 20f, fill)
            stroke.strokeWidth = 1f
            stroke.color = hair
            canvas.drawRoundRect(tmp, 20f, 20f, stroke)
            text.color = bone
            val name = TextUtils.ellipsize(app["label"] as? String ?: "", text, unit - 16f, TextUtils.TruncateAt.END).toString()
            canvas.drawText(name, tmp.centerX() - text.measureText(name) / 2, tmp.centerY() + 8f, text)
            hits.add(RectF(tmp) to "app:${app["id"]}")
            x += unit + gap
        }
        // Every app: Dart opens the Apps sheet.
        if (bool("allApps")) {
            tmp.set(x, top, x + allAppsW, top + 72f)
            fill.color = alpha(bone, 0.09f)
            canvas.drawRoundRect(tmp, 20f, 20f, fill)
            stroke.strokeWidth = 1f
            stroke.color = hair
            canvas.drawRoundRect(tmp, 20f, 20f, stroke)
            text.color = bone
            val glyph = allAppsGlyph
            val word = TextUtils.ellipsize("Apps", text, allAppsW - glyph - 24f, TextUtils.TruncateAt.END).toString()
            val left = tmp.centerX() - (glyph + 8f + text.measureText(word)) / 2
            grid(canvas, left, tmp.centerY() - glyph / 2, glyph, bone)
            canvas.drawText(word, left + glyph + 8f, tmp.centerY() + 8f, text)
            hits.add(RectF(tmp) to "allApps")
        }
    }

    /// Four squares: every app.
    private fun grid(canvas: Canvas, x: Float, y: Float, size: Float, color: Int) {
        fill.color = color
        val cell = size * 0.42f
        for (i in 0..1) for (j in 0..1) {
            icon.set(x + i * (size - cell), y + j * (size - cell), x + i * (size - cell) + cell, y + j * (size - cell) + cell)
            canvas.drawRoundRect(icon, 2f, 2f, fill)
        }
    }

    /// A back arrow that turns over: Back inside the app.
    private fun undo(canvas: Canvas, cx: Float, cy: Float, size: Float, color: Int) {
        val r = size * 0.36f
        stroke.color = color
        stroke.strokeWidth = size * 0.11f
        stroke.strokeCap = Paint.Cap.ROUND
        stroke.strokeJoin = Paint.Join.ROUND
        path.rewind()
        path.moveTo(cx - r, cy - r * 0.6f)
        path.lineTo(cx + r * 0.2f, cy - r * 0.6f)
        path.arcTo(RectF(cx - r * 0.4f, cy - r * 0.6f, cx + r * 1.2f, cy + r), -90f, 180f)
        path.lineTo(cx - r * 0.6f, cy + r)
        path.moveTo(cx - r * 0.35f, cy - r * 1.05f)
        path.lineTo(cx - r, cy - r * 0.6f)
        path.lineTo(cx - r * 0.35f, cy - r * 0.15f)
        canvas.drawPath(path, stroke)
        stroke.strokeCap = Paint.Cap.BUTT
    }

    private fun arrow(canvas: Canvas, cx: Float, cy: Float, left: Boolean, color: Int) {
        val d = if (left) -1f else 1f
        path.rewind()
        path.moveTo(cx + 13f * d, cy)
        path.lineTo(cx + 1f * d, cy - 11f)
        path.lineTo(cx + 1f * d, cy - 4f)
        path.lineTo(cx - 13f * d, cy - 4f)
        path.lineTo(cx - 13f * d, cy + 4f)
        path.lineTo(cx + 1f * d, cy + 4f)
        path.lineTo(cx + 1f * d, cy + 11f)
        path.close()
        fill.color = color
        canvas.drawPath(path, fill)
    }

    private fun beam(canvas: Canvas, cx: Float, cy: Float, color: Int) {
        stroke.color = color
        stroke.strokeWidth = 2.5f
        stroke.strokeCap = Paint.Cap.ROUND
        path.rewind()
        path.moveTo(cx + 1f, cy - 10f)
        path.cubicTo(cx + 14f, cy - 10f, cx + 14f, cy + 10f, cx + 1f, cy + 10f)
        path.close()
        canvas.drawPath(path, stroke)
        for (dy in listOf(-7f, 0f, 7f)) canvas.drawLine(cx - 13f, cy + dy, cx - 5f, cy + dy, stroke)
        stroke.strokeCap = Paint.Cap.BUTT
    }

    private fun hazard(canvas: Canvas, cx: Float, cy: Float, color: Int) {
        stroke.color = color
        stroke.strokeWidth = 2.5f
        stroke.strokeJoin = Paint.Join.ROUND
        path.rewind()
        path.moveTo(cx, cy - 13f)
        path.lineTo(cx + 15f, cy + 12f)
        path.lineTo(cx - 15f, cy + 12f)
        path.close()
        path.moveTo(cx, cy - 3f)
        path.lineTo(cx + 6.5f, cy + 7.5f)
        path.lineTo(cx - 6.5f, cy + 7.5f)
        path.close()
        canvas.drawPath(path, stroke)
    }

    /// "← OpenDash", centred on [cx]: the toolbar's back arrow (a shaft
    /// and a head, round ends) with the name beside it, so leaving
    /// another app looks like going back does inside OpenDash.
    private fun backLabel(canvas: Canvas, cx: Float, cy: Float, size: Float, color: Int) {
        val name = "Dashboard"
        text.typeface = label
        text.textSize = size
        text.color = color
        val arrow = size * 0.8f
        val gap = size * 0.45f
        val left = cx - (arrow + gap + text.measureText(name)) / 2
        stroke.color = color
        stroke.strokeWidth = size * 0.11f
        stroke.strokeCap = Paint.Cap.ROUND
        stroke.strokeJoin = Paint.Join.ROUND
        path.rewind()
        path.moveTo(left + arrow, cy)
        path.lineTo(left, cy)
        path.moveTo(left + arrow * 0.45f, cy - arrow * 0.45f)
        path.lineTo(left, cy)
        path.lineTo(left + arrow * 0.45f, cy + arrow * 0.45f)
        canvas.drawPath(path, stroke)
        stroke.strokeCap = Paint.Cap.BUTT
        canvas.drawText(name, left + arrow + gap, cy + size * 0.35f, text)
    }

    /// The dashboard's trunk icon (`_TrunkPainter` in status_icons.dart):
    /// a box with its lid lifted.
    private fun boot(canvas: Canvas, cx: Float, cy: Float, color: Int) {
        stroke.color = color
        stroke.strokeWidth = 2.4f
        stroke.strokeJoin = Paint.Join.ROUND
        stroke.strokeCap = Paint.Cap.ROUND
        val k = 1.1f
        // Not [tmp]: the caller is still using it for the button.
        icon.set(cx - 14f * k, cy, cx + 14f * k, cy + 9.9f * k)
        canvas.drawRoundRect(icon, 3f, 3f, stroke)
        canvas.drawLine(cx - 11.4f * k, cy, cx + 6.6f * k, cy - 10f * k, stroke)
        stroke.strokeCap = Paint.Cap.BUTT
    }

    // --- Touch --------------------------------------------------------------
    // Every event passes here first: the island's own touches and those on
    // the row hung under it are one object's, for the drag as for Dart's
    // idle-lock clock.

    override fun dispatchTouchEvent(e: MotionEvent): Boolean {
        when (e.actionMasked) {
            MotionEvent.ACTION_OUTSIDE -> {
                host.outside()
                return true
            }
            MotionEvent.ACTION_DOWN -> {
                // Dart counts down to the vehicle's idle lock from the
                // last touch it knows of; a drag is one too.
                host.touched()
                downX = e.rawX
                downY = e.rawY
                downAt = e.eventTime
                startX = params.x
                startY = params.y
                dragging = false
                travelled = 0f
                holdTold = false
                downOnBody = !ghost() && IslandGesture.onBody(hitAt(e))
                if (pullsModel()) {
                    armHold()
                    if (movable() && downOnBody) showHold()
                }
            }
            MotionEvent.ACTION_MOVE -> {
                travelled = max(travelled, max(abs(e.rawX - downX), abs(e.rawY - downY)))
                if (travelled > scale.pxf(IslandGesture.holdTravel(bool("moving")))) cancelHold()
            }
            MotionEvent.ACTION_UP, MotionEvent.ACTION_CANCEL -> cancelHold()
        }
        return super.dispatchTouchEvent(e)
    }

    /// The model comes from an OpenDash that decides pulls: a drag starts
    /// only on a hold. Without the key (an older OpenDash beside this
    /// helper) any travel picks the island up, as before.
    private fun pullsModel() = model["pulls"] is Boolean

    private fun movable() = !bool("moving") && !bool("tucked") && !stale

    private fun armHold() {
        cancelHold()
        val check = Runnable {
            holdCheck = null
            // A pull that has begun to stretch the island but is still
            // inside the hold's reach at [IslandGesture.HOLD_MS] was a held
            // finger's jitter: the hold wins, the stretch springs back.
            val held = IslandGesture.holdReached(scale.design(travelled), SystemClock.uptimeMillis() - downAt, bool("moving")) && !dragging
            if (held && movable()) {
                springBack()
                holdIn.cancel()
                holdOut.cancel()
                holdP = 1f
                lifted = true
                performHapticFeedback(HapticFeedbackConstants.LONG_PRESS)
                startDrag()
                invalidate()
                host.gesture(IslandGesture.HOLD, SystemClock.uptimeMillis())
            } else {
                settleHold()
                if (held && bool("moving") && !bool("tucked") && !stale && downOnBody) {
                    holdTold = true
                    host.gesture(IslandGesture.HELD_MOVING, SystemClock.uptimeMillis())
                }
            }
        }
        holdCheck = check
        postDelayed(check, IslandGesture.HOLD_MS)
    }

    private fun cancelHold() {
        holdCheck?.let { removeCallbacks(it) }
        holdCheck = null
        if (!lifted) settleHold()
    }

    private fun showHold() {
        holdOut.cancel()
        lifted = false
        holdIn.start()
    }

    /// The outline drops back and the island to its size, smoothly.
    private fun settleHold() {
        holdIn.cancel()
        lifted = false
        if (holdP <= 0f || holdOut.isRunning) return
        holdFrom = holdP
        holdOut.start()
    }

    /// The id of what the finger came down on, or null between buttons.
    private fun hitAt(e: MotionEvent): String? {
        val x = scale.design(e.x)
        val y = scale.design(e.y)
        return hits.lastOrNull { it.first.contains(x, y) }?.second
    }

    private fun startDrag() {
        dragging = true
        settle?.cancel()
        host.carried(true)
    }

    /// A finger that sets off from the row's buttons carries the object too.
    override fun onInterceptTouchEvent(e: MotionEvent): Boolean =
        e.actionMasked == MotionEvent.ACTION_MOVE && (pickUp() || follow(e))

    private fun pickUp(): Boolean {
        if (pullsModel()) return dragging
        if (!dragging && movable() && IslandGesture.legacyDrag(scale.design(travelled))) startDrag()
        return dragging
    }

    /// Draws the island stretched toward the finger while a pull is on;
    /// true once one is.
    private fun follow(e: MotionEvent): Boolean {
        // Over Android's own screens the row alone is the object: it takes
        // the pull, with no island to stretch.
        val drawn = !ghost()
        if (model["pulls"] != true || dragging || (!drawn && !rowShown())) return false
        val dx = scale.design(e.rawX - downX)
        val dy = scale.design(e.rawY - downY)
        val tucked = bool("tucked")
        if (!stretching) {
            if (abs(dy) <= IslandGesture.SLOP || abs(dy) <= abs(dx)) return false
            spring?.cancel()
            stretching = true
            stretchBase = destH
            // One resize at the start, to the most it can stretch to: a
            // resize per frame is a relayout and a new buffer each time.
            if (drawn && !tucked) relayout(max(w, destW), destH + downStep())
        }
        if (!drawn) return true
        if (tucked) {
            // The pill follows a pull away from its edge, inside the band.
            val room = (IslandTab.BAND_DEPTH - 2 * IslandTab.INSET - IslandTab.HEIGHT).toFloat()
            tabPull = if (snap[0] == 'b') -IslandGesture.stretch(max(0f, -dy), room) else IslandGesture.stretch(max(0f, dy), room)
        } else {
            h = stretchBase + IslandGesture.stretch(dy, if (dy > 0) downStep() else stretchBase - IslandTab.HEIGHT)
            placeAttachment()
        }
        invalidate()
        return true
    }

    private fun downStep() = H_EXPANDED - ROW

    private fun springBack() {
        if (!stretching) return
        stretching = false
        val fromH = h
        val fromTab = tabPull
        val toH = destH
        spring?.cancel()
        spring = ValueAnimator.ofFloat(0f, 1f).apply {
            duration = 180
            interpolator = DecelerateInterpolator(1.8f)
            addUpdateListener {
                val t = it.animatedValue as Float
                h = fromH + (toH - fromH) * t
                tabPull = fromTab * (1f - t)
                placeAttachment()
                invalidate()
            }
            addListener(object : AnimatorListenerAdapter() {
                override fun onAnimationEnd(animation: Animator) {
                    if (spring !== animation) return
                    spring = null
                    tabPull = 0f
                    if (animator?.isRunning != true) {
                        h = destH
                        relayout(max(w, destW), max(h, destH))
                    }
                    invalidate()
                }
            })
            start()
        }
    }

    @SuppressLint("ClickableViewAccessibility")
    override fun onTouchEvent(e: MotionEvent): Boolean {
        when (e.actionMasked) {
            MotionEvent.ACTION_MOVE -> if (pickUp()) {
                params.x = startX + (e.rawX - downX).toInt()
                params.y = startY + (e.rawY - downY).toInt()
                try {
                    wm.updateViewLayout(this, params)
                } catch (_: Exception) {
                }
            } else {
                follow(e)
            }
            MotionEvent.ACTION_UP -> if (dragging) {
                val cx = params.x + params.width / 2
                val cy = params.y + params.height / 2
                snap = (if (cy > screen.y / 2) "b" else "t") + (if (cx < screen.x / 3) "l" else if (cx > screen.x * 2 / 3) "r" else "c")
                host.snapped(model, snap)
                glideToSnap()
            } else if (pullsModel()) {
                released(e)
            } else if (travelled <= scale.pxf((if (bool("moving")) 3 else 2) * slop)) {
                tapAt(e)
            }
            MotionEvent.ACTION_CANCEL -> if (dragging) glideToSnap() else springBack()
        }
        return true
    }

    private fun released(e: MotionEvent) {
        val kind = IslandGesture.classify(
            scale.design(e.rawX - downX),
            scale.design(e.rawY - downY),
            scale.design(travelled),
            e.eventTime - downAt,
            pulls = model["pulls"] == true,
            moving = bool("moving"),
        )
        springBack()
        when (kind) {
            IslandGesture.Kind.PULL_DOWN -> host.gesture(IslandGesture.PULL_DOWN, e.eventTime)
            IslandGesture.Kind.PULL_UP -> host.gesture(IslandGesture.PULL_UP, e.eventTime)
            IslandGesture.Kind.TAP -> tapAt(e)
            else -> {}
        }
    }

    /// A finger that travelled is never a tap: on the scooter, drags that
    /// did not start opened the panel and the boot. On the move the hand
    /// shakes, so a little more is a tap.
    private fun tapAt(e: MotionEvent) {
        if (ghost()) return
        // Buttons are added after the row they sit in.
        val id = hitAt(e) ?: return
        if (IslandGesture.tapCounts(id, e.eventTime - downAt)) {
            host.tap(id)
        } else if (pullsModel() && !holdTold) {
            host.gesture(IslandGesture.HOLD_SHORT, e.eventTime, e.eventTime - downAt, scale.design(travelled).toInt())
        }
    }

    /// From where the finger left it to its snap point, decelerating, in
    /// one window move per frame. It used to jump.
    private fun glideToSnap() {
        dragging = false
        settleHold()
        val fromX = params.x
        val fromY = params.y
        val width = max(w, destW)
        val height = max(h, destH)
        place(width, height)
        val toX = params.x
        val toY = params.y
        params.x = fromX
        params.y = fromY
        settle?.cancel()
        settle = ValueAnimator.ofFloat(0f, 1f).apply {
            duration = 180
            interpolator = DecelerateInterpolator(1.8f)
            addUpdateListener {
                val t = it.animatedValue as Float
                params.x = fromX + ((toX - fromX) * t).toInt()
                params.y = fromY + ((toY - fromY) * t).toInt()
                try {
                    wm.updateViewLayout(this@IslandWindow, params)
                } catch (_: Exception) {
                }
            }
            addListener(object : AnimatorListenerAdapter() {
                override fun onAnimationEnd(animation: Animator) {
                    relayout(width, height)
                    invalidate()
                    post {
                        report()
                        host.carried(false)
                    }
                }
            })
            start()
        }
    }
}
