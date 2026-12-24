package `in`.abhijithvijayan.opendash

import android.app.Notification
import android.content.Context
import android.graphics.Bitmap
import android.graphics.Canvas
import android.graphics.drawable.BitmapDrawable
import android.graphics.drawable.Drawable
import android.os.Handler
import android.os.Looper
import android.service.notification.StatusBarNotification
import android.view.View
import android.view.ViewGroup
import android.widget.FrameLayout
import android.widget.ImageView
import android.widget.TextView
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel
import java.io.ByteArrayOutputStream

/// Turn-by-turn notifications of navigation apps on the head unit (Google
/// Maps, Waze, Organic Maps…), relayed to Dart (`nav_notifications.dart`)
/// as they are. Which notifications count is Dart's: it hands over the
/// packages and categories to watch (`watch`); every reading of the text
/// is Dart's. Nothing of a notification's text is logged here.
///
/// Seen through [ProjectionMediaListener], the notification access the
/// rider already grants for music.
object NavNotifications {
    private const val CHANNEL = "in.abhijithvijayan.opendash.nav_notifications"
    private const val ICON_MAX = 96

    private val main = Handler(Looper.getMainLooper())
    private var channel: MethodChannel? = null
    private var context: Context? = null

    @Volatile private var filter = NavFilter(emptySet(), emptySet())

    /// Views of a custom notification layout whose picture is the turn
    /// arrow, by their resource name (Dart's list).
    @Volatile private var imageViews: Set<String> = emptySet()
    @Volatile var listener: ProjectionMediaListener? = null

    /// The arrow last sent for each notification key: an unchanged one is
    /// sent as `iconKept` only.
    private val iconSent = HashMap<String, Int>()

    fun attach(context: Context, messenger: BinaryMessenger) {
        this.context = context.applicationContext
        channel = MethodChannel(messenger, CHANNEL).also {
            it.setMethodCallHandler { call, result ->
                when (call.method) {
                    "watch" -> {
                        val args = call.arguments as? Map<*, *> ?: emptyMap<Any, Any>()
                        filter = NavFilter(
                            (args["packages"] as? List<*>)?.filterIsInstance<String>()?.toSet() ?: emptySet(),
                            (args["categories"] as? List<*>)?.filterIsInstance<String>()?.toSet() ?: emptySet(),
                        )
                        imageViews = (args["imageViews"] as? List<*>)?.filterIsInstance<String>()?.toSet() ?: emptySet()
                        if (args["fresh"] == true) iconSent.clear()
                        result.success(active())
                    }
                    else -> result.notImplemented()
                }
            }
        }
    }

    fun detach() {
        channel?.setMethodCallHandler(null)
        channel = null
    }

    /// What is posted now and watched, with [connected] false when Android
    /// has not handed the listener over (no access).
    private fun active(): Map<String, Any?> {
        val l = listener ?: return mapOf("connected" to false, "posts" to emptyList<Any>())
        val posts = try {
            l.activeNotifications.orEmpty().mapNotNull { payload(it) }
        } catch (_: Exception) {
            emptyList()
        }
        return mapOf("connected" to true, "posts" to posts)
    }

    fun connected(l: ProjectionMediaListener) {
        listener = l
        send("connected", emptyMap())
    }

    fun disconnected(l: ProjectionMediaListener) {
        if (listener === l) listener = null
        iconSent.clear()
        send("disconnected", emptyMap())
    }

    fun posted(sbn: StatusBarNotification) {
        val p = payload(sbn) ?: return
        send("posted", p)
    }

    fun removed(sbn: StatusBarNotification) {
        if (!filter.watches(sbn.packageName, sbn.notification?.category)) return
        iconSent.remove(sbn.key)
        send("removed", mapOf("package" to sbn.packageName, "key" to sbn.key))
    }

    private fun payload(sbn: StatusBarNotification): Map<String, Any?>? {
        val n = sbn.notification ?: return null
        if (!filter.watches(sbn.packageName, n.category)) return null
        val e = n.extras
        val texts = mapOf(
            "title" to e?.getCharSequence(Notification.EXTRA_TITLE),
            "text" to e?.getCharSequence(Notification.EXTRA_TEXT),
            "subText" to e?.getCharSequence(Notification.EXTRA_SUB_TEXT),
            "bigText" to e?.getCharSequence(Notification.EXTRA_BIG_TEXT),
            "infoText" to e?.getCharSequence(Notification.EXTRA_INFO_TEXT),
        )
        // Some apps (Ola Maps: the Mapbox SDK's notification) put the turn
        // only in a custom layout, with no title or text: its views are read
        // by their resource names.
        val custom = if (texts.values.all { it.isNullOrBlank() }) customViews(n) else null
        val icon = try {
            (largeIcon(n) ?: custom?.image)?.let(::iconPng)
        } catch (_: Exception) {
            null
        }
        val hash = icon?.bytes?.contentHashCode()
        val kept = hash != null && iconSent[sbn.key] == hash
        if (hash == null) iconSent.remove(sbn.key) else iconSent[sbn.key] = hash
        return navPayload(
            pkg = sbn.packageName,
            key = sbn.key,
            category = n.category,
            ongoing = (n.flags and Notification.FLAG_ONGOING_EVENT) != 0,
            postedAt = sbn.postTime,
            when_ = n.`when`,
            texts = texts,
            icon = if (kept) null else icon?.bytes,
            iconKept = kept,
            iconMono = icon?.mono,
            views = custom?.texts.orEmpty(),
        )
    }

    private class Custom(val texts: Map<String, String>, val image: Drawable?)

    @Suppress("DEPRECATION")
    private fun customViews(n: Notification): Custom? {
        val ctx = context ?: return null
        val rv = n.bigContentView ?: n.contentView ?: return null
        return try {
            val root = rv.apply(ctx, FrameLayout(ctx))
            val texts = LinkedHashMap<String, String>()
            var image: Drawable? = null
            fun walk(v: View) {
                val name = if (v.id != View.NO_ID) {
                    try {
                        v.resources.getResourceEntryName(v.id)
                    } catch (_: Exception) {
                        null
                    }
                } else {
                    null
                }
                if (name != null && v.visibility == View.VISIBLE) {
                    if (v is TextView) {
                        val t = v.text?.toString()?.trim()
                        if (!t.isNullOrEmpty()) texts[name] = t
                    } else if (v is ImageView && image == null && name in imageViews) {
                        image = v.drawable
                    }
                }
                if (v is ViewGroup) for (i in 0 until v.childCount) walk(v.getChildAt(i))
            }
            walk(root)
            Custom(texts, image)
        } catch (_: Exception) {
            null
        }
    }

    @Suppress("DEPRECATION")
    private fun largeIcon(n: Notification): Drawable? {
        val ctx = context ?: return null
        return n.getLargeIcon()?.loadDrawable(ctx)
            ?: (n.extras?.get(Notification.EXTRA_LARGE_ICON) as? Bitmap)?.let { BitmapDrawable(ctx.resources, it) }
    }

    private class Arrow(val bytes: ByteArray, val mono: Boolean)

    /// The turn arrow as a PNG no larger than [ICON_MAX].
    private fun iconPng(drawable: Drawable): Arrow {
        val w = drawable.intrinsicWidth.takeIf { it > 0 } ?: ICON_MAX
        val h = drawable.intrinsicHeight.takeIf { it > 0 } ?: ICON_MAX
        val scale = minOf(1f, ICON_MAX.toFloat() / maxOf(w, h))
        val bw = maxOf(1, (w * scale).toInt())
        val bh = maxOf(1, (h * scale).toInt())
        val bitmap = Bitmap.createBitmap(bw, bh, Bitmap.Config.ARGB_8888)
        drawable.setBounds(0, 0, bw, bh)
        drawable.draw(Canvas(bitmap))
        val pixels = IntArray(bw * bh)
        bitmap.getPixels(pixels, 0, bw, 0, 0, bw, bh)
        val mono = isMonochrome(pixels)
        val out = ByteArrayOutputStream()
        bitmap.compress(Bitmap.CompressFormat.PNG, 100, out)
        bitmap.recycle()
        return Arrow(out.toByteArray(), mono)
    }

    private fun send(what: String, data: Map<String, Any?>) {
        main.post {
            try {
                channel?.invokeMethod(what, data)
            } catch (_: Exception) {
            }
        }
    }
}

/// The packages and categories Dart asked for.
data class NavFilter(val packages: Set<String>, val categories: Set<String>) {
    fun watches(pkg: String?, category: String?): Boolean =
        (pkg != null && pkg in packages) || (category != null && category in categories)
}

/// One notification as Dart reads it: only the fields that are there.
fun navPayload(
    pkg: String,
    key: String,
    category: String?,
    ongoing: Boolean,
    postedAt: Long,
    when_: Long,
    texts: Map<String, CharSequence?>,
    icon: ByteArray?,
    iconKept: Boolean,
    iconMono: Boolean?,
    views: Map<String, String> = emptyMap(),
): Map<String, Any?> {
    val m = HashMap<String, Any?>()
    m["package"] = pkg
    m["key"] = key
    m["category"] = category
    m["ongoing"] = ongoing
    m["postedAt"] = postedAt
    m["when"] = when_
    for ((k, v) in texts) {
        val s = v?.toString()?.trim()
        if (!s.isNullOrEmpty()) m[k] = s
    }
    if (icon != null) m["icon"] = icon
    if (iconKept) m["iconKept"] = true
    if (iconMono != null) m["iconMono"] = iconMono
    if (views.isNotEmpty()) m["views"] = views
    return m
}

/// A drawn shape in one colour on a transparent ground (an arrow Dart may
/// tint): at least a tenth of it clear, and every visible pixel near the
/// colour of the first (edges are soft by their alpha, not their colour).
/// A white arrow on a green disc is two colours, and is not.
fun isMonochrome(argb: IntArray): Boolean {
    if (argb.isEmpty()) return false
    var clear = 0
    var first = -1
    for (p in argb) {
        if ((p ushr 24) < 32) {
            clear++
            continue
        }
        val rgb = p and 0xFFFFFF
        if (first == -1) {
            first = rgb
        } else if (!near(first, rgb)) {
            return false
        }
    }
    return first != -1 && clear * 10 >= argb.size
}

private fun near(a: Int, b: Int): Boolean =
    Math.abs(((a shr 16) and 0xFF) - ((b shr 16) and 0xFF)) < 48 &&
        Math.abs(((a shr 8) and 0xFF) - ((b shr 8) and 0xFF)) < 48 &&
        Math.abs((a and 0xFF) - (b and 0xFF)) < 48
