package `in`.abhijithvijayan.opendash

import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.graphics.Bitmap
import android.graphics.Canvas
import android.os.Handler
import android.os.Looper
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel
import java.util.concurrent.Executors
import kotlin.math.roundToInt

/// App icons for the Apps sheet, drawn at the size they are shown on this
/// panel, one at a time on one thread of their own: never on the main
/// thread, never a thread per icon. Dart keeps them in memory only
/// (`lib/services/app_icon_cache.dart`).
object AppIcons {
    private const val CHANNEL = "in.abhijithvijayan.opendash.packages"
    private val worker by lazy { Executors.newSingleThreadExecutor() }
    private val main by lazy { Handler(Looper.getMainLooper()) }

    fun pixelsFor(designPx: Float, panelWidthPx: Int): Int = (designPx * panelWidthPx / 1280f).roundToInt()

    fun load(context: Context, pkg: String, px: Int, done: (ByteArray?) -> Unit) {
        worker.execute {
            val png = try {
                val drawable = context.packageManager.getApplicationIcon(pkg)
                val size = px.coerceIn(16, 512)
                val bitmap = Bitmap.createBitmap(size, size, Bitmap.Config.ARGB_8888)
                drawable.setBounds(0, 0, size, size)
                drawable.draw(Canvas(bitmap))
                java.io.ByteArrayOutputStream().use { out ->
                    bitmap.compress(Bitmap.CompressFormat.PNG, 100, out)
                    bitmap.recycle()
                    out.toByteArray()
                }
            } catch (_: Exception) {
                null
            }
            main.post { done(png) }
        }
    }

    /// Tells Dart an app came, changed or went, for as long as this engine
    /// lives: its icon is loaded again or dropped.
    fun watch(context: Context, messenger: BinaryMessenger): BroadcastReceiver {
        val channel = MethodChannel(messenger, CHANNEL)
        val receiver = object : BroadcastReceiver() {
            override fun onReceive(c: Context, intent: Intent) {
                val pkg = intent.data?.schemeSpecificPart ?: return
                val replacing = intent.getBooleanExtra(Intent.EXTRA_REPLACING, false)
                val action = when (intent.action) {
                    Intent.ACTION_PACKAGE_REPLACED -> "replaced"
                    // A replace also sends REMOVED and ADDED around REPLACED.
                    Intent.ACTION_PACKAGE_ADDED -> if (replacing) return else "added"
                    Intent.ACTION_PACKAGE_REMOVED -> if (replacing) return else "removed"
                    else -> return
                }
                try {
                    channel.invokeMethod("packageChanged", mapOf("package" to pkg, "action" to action))
                } catch (_: Exception) {
                }
            }
        }
        val filter = IntentFilter().apply {
            addAction(Intent.ACTION_PACKAGE_ADDED)
            addAction(Intent.ACTION_PACKAGE_REPLACED)
            addAction(Intent.ACTION_PACKAGE_REMOVED)
            addDataScheme("package")
        }
        context.applicationContext.registerReceiver(receiver, filter)
        return receiver
    }

    fun unwatch(context: Context, receiver: BroadcastReceiver?) {
        if (receiver == null) return
        try {
            context.applicationContext.unregisterReceiver(receiver)
        } catch (_: Exception) {
        }
    }
}
