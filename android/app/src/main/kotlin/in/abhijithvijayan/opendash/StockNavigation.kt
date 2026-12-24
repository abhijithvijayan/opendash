package `in`.abhijithvijayan.opendash

import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.content.ServiceConnection
import android.content.pm.PackageManager
import android.os.Binder
import android.os.Handler
import android.os.IBinder
import android.os.Looper
import android.os.Parcel
import android.util.Log
import `in`.abhijithvijayan.opendash.hhmis.StockLoad
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel
import java.util.concurrent.Executors

/// The scooter's own navigation app, opened as the stock dashboard opens
/// it: its exported `NavigationService` bound (only that bind makes the
/// app fetch its maps token; launched from its icon alone its search
/// hangs), then a screen asked for over the service. Found by iLagTooMuch
/// (github.com/iLagTooMuch/ola-s1-evnavwrapper); written here from the
/// stock dashboard's interface, read by name from the installed dashboard
/// ([StockNavContract]).
///
/// A relay: Dart says when to probe, bind, theme, open and unbind
/// (`lib/state/stock_navigation.dart`); what the app's buttons and the
/// binding do comes back as `event` with no decision taken here.
object StockNavigation {
    const val NAV_PACKAGE = "com.olaelectric.olaevnavigation"
    private const val NAV_SERVICE = "com.olaelectric.navigation.service.NavigationService"
    private const val NAV_ACTION = "com.olaelectric.NavigationService"
    private const val STOCK_DASHBOARD = "com.olaelectric.hmiclient"
    private const val CHANNEL = "in.abhijithvijayan.opendash.stock_navigation"
    private const val TAG = "StockNavigation"

    private val main by lazy { Handler(Looper.getMainLooper()) }
    private val worker by lazy { Executors.newSingleThreadExecutor() }

    private var context: Context? = null
    private var channel: MethodChannel? = null

    /// Read once per install of the stock dashboard ([contractKey]).
    @Volatile private var contract: StockNavContract? = null
    @Volatile private var contractWhy: String? = null
    @Volatile private var contractKey: String? = null

    @Volatile private var remote: IBinder? = null
    private var connection: ServiceConnection? = null
    private var pendingBind: MethodChannel.Result? = null
    private var pendingOpen: MethodChannel.Result? = null
    private var buttons: Callback? = null

    fun attach(context: Context, messenger: BinaryMessenger) {
        this.context = context.applicationContext
        channel = MethodChannel(messenger, CHANNEL).also {
            it.setMethodCallHandler { call, result ->
                when (call.method) {
                    "probe" -> probe(result)
                    "bind" -> bind(result)
                    "setTheme" -> setTheme(call.arguments as Boolean, result)
                    "open" -> open(call.arguments as String, result)
                    "unbind" -> {
                        unbind()
                        result.success(null)
                    }
                    else -> result.notImplemented()
                }
            }
        }
    }

    fun detach() {
        unbind()
        channel?.setMethodCallHandler(null)
        channel = null
    }

    // --- Probe ------------------------------------------------------------------

    private fun probe(result: MethodChannel.Result) {
        val ctx = context ?: return result.success(mapOf("installed" to false, "ok" to false, "why" to "no_context"))
        worker.execute {
            val pm = ctx.packageManager
            val label = try {
                pm.getApplicationLabel(pm.getApplicationInfo(NAV_PACKAGE, 0)).toString()
            } catch (_: PackageManager.NameNotFoundException) {
                null
            } catch (_: Exception) {
                ""
            }
            val out = if (label == null) {
                mapOf("installed" to false, "ok" to false, "why" to "not_installed")
            } else {
                val c = contractFor(ctx)
                mapOf(
                    "installed" to true,
                    "label" to label,
                    "package" to NAV_PACKAGE,
                    "launchable" to (pm.getLaunchIntentForPackage(NAV_PACKAGE) != null),
                    "ok" to (c != null),
                    "why" to contractWhy,
                    "screens" to (c?.destinations?.keys?.toList() ?: emptyList<String>()),
                    "buttons" to (c?.buttons?.codes?.values?.toList() ?: emptyList<String>()),
                )
            }
            main.post { result.success(out) }
        }
    }

    private fun contractFor(ctx: Context): StockNavContract? {
        val key = try {
            val info = ctx.packageManager.getPackageInfo(STOCK_DASHBOARD, 0)
            "${info.versionName}/${info.lastUpdateTime}"
        } catch (_: Exception) {
            contract = null
            contractWhy = "no_stock_dashboard"
            contractKey = null
            return null
        }
        if (key == contractKey) return contract
        val started = System.currentTimeMillis()
        StockLoad.logOrigin(ctx, STOCK_DASHBOARD)
        val (c, why) = try {
            StockLoad.within(name = "navigation") { read(ctx) }
        } catch (e: Throwable) {
            Log.w(TAG, "could not read the stock dashboard: $e")
            null to (if (e is StockLoad.Timeout) "timeout" else e.javaClass.simpleName)
        }
        contract = c
        contractWhy = why
        contractKey = key
        Analytics.log("navigation", "contract_read", mapOf(
            "ok" to (c != null),
            "why" to why,
            "screens" to (c?.destinations?.size ?: 0),
            "buttons" to (c?.buttons?.codes?.size ?: 0),
            "took_ms" to System.currentTimeMillis() - started,
        ))
        return c
    }

    private fun read(ctx: Context): Pair<StockNavContract?, String?> {
        val loader = ctx
            .createPackageContext(STOCK_DASHBOARD, Context.CONTEXT_INCLUDE_CODE or Context.CONTEXT_IGNORE_SECURITY)
            .classLoader
        val p = StockNavContract.PREFIX
        fun cls(name: String): Class<*>? = try {
            loader.loadClass("$p.$name")
        } catch (_: ClassNotFoundException) {
            null
        }
        fun codes(c: Class<*>): Map<String, Int> = c.declaredFields
            .filter { it.name.startsWith("TRANSACTION_") }
            .associate { f ->
                f.isAccessible = true
                f.name.removePrefix("TRANSACTION_") to f.getInt(null)
            }
        // AIDL's descriptor is the interface's own name; the stub's constant
        // is read where it is kept.
        fun descriptor(iface: String): String = cls("$iface\$Stub")?.declaredFields
            ?.firstOrNull { it.name == "DESCRIPTOR" }
            ?.let {
                it.isAccessible = true
                it.get(null) as? String
            } ?: "$p.$iface"
        fun numbered(name: String): Map<String, Int> {
            val c = cls(name) ?: return emptyMap()
            val toInteger = try {
                c.getMethod("toInteger")
            } catch (_: NoSuchMethodException) {
                null
            }
            return c.enumConstants?.associate { e ->
                (e as Enum<*>).name to ((toInteger?.invoke(e) as? Int) ?: e.ordinal)
            } ?: emptyMap()
        }
        fun callback(iface: String): Pair<String, Map<String, Int>>? =
            cls("$iface\$Stub")?.let { descriptor(iface) to codes(it) }

        val stub = cls("INavigationService\$Stub") ?: return null to "no_service_interface"
        val fragment = cls("ISetFragmentCallback\$Stub") ?: return null to "no_fragment_callback"
        return StockNavContract.from(
            service = descriptor("INavigationService"),
            calls = codes(stub),
            destinations = numbered("DestinationFragment"),
            themes = numbered("Theme"),
            fragmentCallback = descriptor("ISetFragmentCallback"),
            fragmentCodes = codes(fragment),
            btn = callback("BtnCallbacks"),
            exitBtn = callback("ExitBtnCallback"),
        )
    }

    // --- Binding ----------------------------------------------------------------

    private fun bind(result: MethodChannel.Result) {
        val ctx = context ?: return result.success(false)
        val c = contract ?: return result.success(false)
        if (remote != null) return result.success(true)
        if (connection != null) {
            pendingBind?.success(false)
            pendingBind = result
            return
        }
        val conn = object : ServiceConnection {
            override fun onServiceConnected(name: ComponentName, service: IBinder) {
                remote = service
                val waiting = pendingBind
                pendingBind = null
                worker.execute {
                    val cb = c.buttons?.let { b ->
                        Callback(b.descriptor) { code ->
                            NavCalls.button(c, code)?.let { what -> main.post { event(what) } }
                        }
                    }
                    val registered = cb == null || try {
                        call(c.buttons!!.setCall) { w -> NavCalls.buttons(c, cb, w) }
                        true
                    } catch (e: Exception) {
                        Log.w(TAG, "button callback: $e")
                        false
                    }
                    main.post {
                        buttons = cb
                        waiting?.success(true)
                        if (!registered) event("buttons_refused")
                    }
                }
            }

            override fun onServiceDisconnected(name: ComponentName) = gone("disconnected")

            override fun onBindingDied(name: ComponentName) = gone("died")

            override fun onNullBinding(name: ComponentName) = gone("null_binding")
        }
        val intent = Intent(NAV_ACTION).setComponent(ComponentName(NAV_PACKAGE, NAV_SERVICE))
        val bound = try {
            ctx.bindService(intent, conn, Context.BIND_AUTO_CREATE)
        } catch (e: Exception) {
            Log.w(TAG, "bind: $e")
            false
        }
        if (!bound) {
            try {
                ctx.unbindService(conn)
            } catch (_: Exception) {
            }
            return result.success(false)
        }
        connection = conn
        pendingBind = result
    }

    private fun gone(why: String) {
        val wasConnected = remote != null || pendingBind != null
        pendingBind?.success(false)
        pendingBind = null
        unbind()
        if (wasConnected) event(why)
    }

    private fun unbind() {
        pendingOpen?.success(false)
        pendingOpen = null
        pendingBind?.success(false)
        pendingBind = null
        remote = null
        buttons = null
        val conn = connection ?: return
        connection = null
        try {
            context?.unbindService(conn)
        } catch (_: Exception) {
        }
    }

    // --- Calls ------------------------------------------------------------------

    private fun setTheme(dark: Boolean, result: MethodChannel.Result) {
        val c = contract ?: return result.success(false)
        worker.execute {
            val ok = try {
                call(c.setTheme) { w -> NavCalls.theme(c, dark, w) }
                true
            } catch (e: Exception) {
                Log.w(TAG, "theme: $e")
                false
            }
            main.post { result.success(ok) }
        }
    }

    /// Answers once the app says the screen opened or did not; Dart gives up
    /// waiting on its own clock.
    private fun open(name: String, result: MethodChannel.Result) {
        val c = contract ?: return result.success(false)
        if (remote == null || name !in c.destinations) return result.success(false)
        pendingOpen?.success(false)
        pendingOpen = result
        val answer = Callback(c.fragmentCallback) { code ->
            NavCalls.fragment(c, code)?.let { what -> main.post { finishOpen(result, what == "success") } }
        }
        worker.execute {
            val sent = try {
                call(c.setDestination) { w -> NavCalls.destination(c, name, answer, w) }
                true
            } catch (e: Exception) {
                Log.w(TAG, "open: $e")
                false
            }
            if (!sent) main.post { finishOpen(result, false) }
        }
    }

    private fun finishOpen(result: MethodChannel.Result, ok: Boolean) {
        if (pendingOpen !== result) return
        pendingOpen = null
        result.success(ok)
    }

    private fun call(code: Int, write: (NavWriter) -> Unit) {
        val target = remote ?: throw IllegalStateException("not bound")
        val data = Parcel.obtain()
        val reply = Parcel.obtain()
        try {
            write(object : NavWriter {
                override fun token(descriptor: String) = data.writeInterfaceToken(descriptor)
                override fun int(value: Int) = data.writeInt(value)
                override fun binder(value: Any?) = data.writeStrongBinder(value as IBinder?)
            })
            target.transact(code, data, reply, 0)
            reply.readException()
        } finally {
            reply.recycle()
            data.recycle()
        }
    }

    private fun event(what: String) {
        try {
            channel?.invokeMethod("event", mapOf("what" to what))
        } catch (_: Exception) {
        }
    }

    /// One of OpenDash's callbacks, answering the interface it stands for.
    /// A call it has no meaning for (Choose contact, Stop sharing) is
    /// answered and dropped.
    private class Callback(private val descriptor: String, private val on: (Int) -> Unit) : Binder() {
        init {
            attachInterface(null, descriptor)
        }

        override fun onTransact(code: Int, data: Parcel, reply: Parcel?, flags: Int): Boolean {
            if (code == INTERFACE_TRANSACTION) {
                reply?.writeString(descriptor)
                return true
            }
            if (code < FIRST_CALL_TRANSACTION || code > LAST_CALL_TRANSACTION) return super.onTransact(code, data, reply, flags)
            data.enforceInterface(descriptor)
            on(code)
            reply?.writeNoException()
            return true
        }
    }
}
