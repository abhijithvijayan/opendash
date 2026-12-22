package `in`.abhijithvijayan.opendash.helper

import android.animation.ValueAnimator
import android.annotation.SuppressLint
import android.content.Context
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.Paint
import android.graphics.Path
import android.graphics.RectF
import android.graphics.Typeface
import android.graphics.drawable.GradientDrawable
import android.graphics.drawable.InsetDrawable
import android.util.TypedValue
import android.view.Gravity
import android.view.View
import android.view.animation.LinearInterpolator
import android.widget.LinearLayout
import android.widget.TextView

/// OpenDash's look for the helper's windows. Sizes are design pixels on the
/// 1280x768 canvas OpenDash draws on, times [f]; both panels are 7 inch 5:3,
/// so a design pixel is the same 0.12 mm everywhere (CLAUDE.md).
class Look(private val context: Context, val f: Float, state: android.os.Bundle) {
    val light = state.getBoolean(HelperContract.K_LIGHT, false)
    val bone = state.getInt(HelperContract.K_BONE, Color.rgb(232, 234, 240))
    val ash = state.getInt(HelperContract.K_ASH, Color.rgb(154, 160, 170))

    /// The island's glass and the colour drawn on it.
    val glass = if (light) Color.argb(245, 246, 247, 249) else Color.argb(245, 14, 17, 22)
    val ink = if (light) Color.rgb(11, 13, 17) else bone
    val hair = if (light) Color.argb(40, 0, 0, 0) else Color.argb(26, 255, 255, 255)
    val band = if (light) Color.argb(12, 0, 0, 0) else Color.argb(72, 0, 0, 0)

    /// The main button: the island's bone (or ink on a light island).
    val primaryFill = if (light) Color.rgb(11, 13, 17) else bone
    val primaryInk = if (light) Color.WHITE else Color.rgb(11, 13, 17)
    val secondaryFill = if (light) Color.argb(14, 0, 0, 0) else Color.argb(23, 232, 234, 240)

    fun px(design: Float): Int = (design * f).toInt()
    fun pxf(design: Float): Float = design * f

    fun face(settings: String): Typeface = faces.getOrPut(settings) {
        try {
            Typeface.Builder(context.assets, "Archivo-Variable.ttf").setFontVariationSettings(settings).build()
        } catch (_: Exception) {
            Typeface.DEFAULT_BOLD
        }
    }

    fun text(size: Float, color: Int, weight: Int = 600, width: Int = 100): TextView = TextView(context).apply {
        setTextSize(TypedValue.COMPLEX_UNIT_PX, pxf(size))
        setTextColor(color)
        typeface = face("'wdth' $width, 'wght' $weight")
        includeFontPadding = false
        gravity = Gravity.CENTER_VERTICAL
    }

    fun rounded(color: Int, radius: Float, stroke: Int = 0): GradientDrawable = GradientDrawable().apply {
        setColor(color)
        cornerRadius = pxf(radius)
        if (stroke != 0) setStroke(maxOf(1, px(1f)), stroke)
    }

    /// A labelled button: drawn [drawn] tall, touched over [touch] (the
    /// difference is transparent inset above and below).
    fun button(label: String, glyph: Glyph.Kind?, primary: Boolean, drawn: Float, touch: Float, textSize: Float, pad: Float = 18f, onTap: () -> Unit): LinearLayout {
        val fg = if (primary) primaryInk else ink
        return LinearLayout(context).apply {
            orientation = LinearLayout.HORIZONTAL
            gravity = Gravity.CENTER
            val inset = px((touch - drawn) / 2)
            background = InsetDrawable(rounded(if (primary) primaryFill else secondaryFill, 22f, if (primary) 0 else hair), 0, inset, 0, inset)
            minimumHeight = px(touch)
            setPadding(px(pad), 0, px(pad), 0)
            if (glyph != null) addView(Glyph(context, glyph, fg), LinearLayout.LayoutParams(px(26f * textSize / 22f), px(22f * textSize / 22f)).apply { marginEnd = px(if (pad < 18f) 8f else 10f) })
            addView(text(textSize, fg, weight = if (primary) 650 else 550).apply {
                text = label
                maxLines = 1
                ellipsize = android.text.TextUtils.TruncateAt.END
            })
            contentDescription = label
            isClickable = true
            setOnClickListener { onTap() }
        }
    }

    private companion object {
        val faces = HashMap<String, Typeface>()
    }
}

/// The small drawings: the dashboard's dial, Android's Back (the curved
/// arrow the island uses for it, so it never reads as "the way back to
/// OpenDash"), rotate, and the restart spinner.
@SuppressLint("ViewConstructor")
class Glyph(context: Context, private val kind: Kind, tint: Int) : View(context) {
    enum class Kind { DIAL, BACK, APPS, ROTATE, SPINNER, CLOSE }

    private val paint = Paint(Paint.ANTI_ALIAS_FLAG).also {
        it.style = Paint.Style.STROKE
        it.strokeCap = Paint.Cap.ROUND
        it.strokeJoin = Paint.Join.ROUND
        it.color = tint
    }
    private val path = Path()
    private val oval = RectF()
    private var spin = 0f
    private var animator: ValueAnimator? = null

    override fun onAttachedToWindow() {
        super.onAttachedToWindow()
        if (kind == Kind.SPINNER) {
            animator = ValueAnimator.ofFloat(0f, 360f).apply {
                duration = 1000
                repeatCount = ValueAnimator.INFINITE
                interpolator = LinearInterpolator()
                addUpdateListener {
                    spin = it.animatedValue as Float
                    invalidate()
                }
                start()
            }
        }
    }

    override fun onDetachedFromWindow() {
        animator?.cancel()
        animator = null
        super.onDetachedFromWindow()
    }

    override fun onDraw(canvas: Canvas) {
        // Drawn in a 26x20 box, scaled to the view.
        val s = minOf(width / 26f, height / 20f)
        canvas.save()
        canvas.translate((width - 26 * s) / 2, (height - 20 * s) / 2)
        canvas.scale(s, s)
        paint.strokeWidth = 2.6f
        path.reset()
        when (kind) {
            Kind.DIAL -> {
                oval.set(2.5f, 2.5f, 23.5f, 23.5f)
                path.arcTo(oval, 160f, 220f)
                canvas.drawPath(path, paint)
                canvas.drawLine(13f, 13f, 18f, 6f, paint)
                paint.style = Paint.Style.FILL
                canvas.drawCircle(13f, 13.5f, 2f, paint)
                paint.style = Paint.Style.STROKE
            }
            Kind.BACK -> {
                path.moveTo(8f, 4f)
                path.lineTo(3f, 9f)
                path.lineTo(8f, 14f)
                path.moveTo(3f, 9f)
                path.lineTo(15f, 9f)
                oval.set(10f, 9f, 20f, 19f)
                path.arcTo(oval, -90f, 180f)
                path.lineTo(10f, 19f)
                canvas.drawPath(path, paint)
            }
            Kind.APPS -> {
                // A 3x3 grid of dots, a little wider than the stroke so it
                // weighs the same as the other glyphs.
                paint.style = Paint.Style.FILL
                for (x in floatArrayOf(7f, 13f, 19f)) for (y in floatArrayOf(4f, 10f, 16f)) canvas.drawCircle(x, y, 2f, paint)
                paint.style = Paint.Style.STROKE
            }
            Kind.ROTATE -> {
                oval.set(5f, 2f, 21f, 18f)
                path.arcTo(oval, -60f, 300f)
                canvas.drawPath(path, paint)
                path.reset()
                path.moveTo(20f, 1f)
                path.lineTo(20f, 6f)
                path.lineTo(15f, 6f)
                canvas.drawPath(path, paint)
            }
            Kind.SPINNER -> {
                val full = paint.alpha
                paint.alpha = full / 4
                canvas.drawCircle(13f, 10f, 8f, paint)
                paint.alpha = full
                oval.set(5f, 2f, 21f, 18f)
                canvas.drawArc(oval, spin, 90f, false, paint)
            }
            Kind.CLOSE -> {
                canvas.drawLine(7f, 4f, 19f, 16f, paint)
                canvas.drawLine(19f, 4f, 7f, 16f, paint)
            }
        }
        canvas.restore()
    }
}
