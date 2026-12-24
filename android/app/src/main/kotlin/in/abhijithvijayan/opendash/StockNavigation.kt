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
/// (`lib/state/stock_navigation.dart`); what the app's buttons, its route
/// and the binding do comes back as `event` with no decision taken here.
///
/// The app keeps every callback it is handed for as long as its service
/// lives, and hands each new one the last press it saw (each callback is
/// a new subscription to a conflated broadcast channel, in the app's
/// 4.2.73 and, by its shape, 7.1.17): handed a new callback
/// at every bind, it called Exit at once and then every old one at each
/// press (owner's log, 2026-12-24). So OpenDash has one callback of each
/// kind for as long as it runs, and hands the buttons and progress ones
/// over only to a service it has not handed them to ([registeredOn]); the
/// state one goes at every bind, for the state the app answers it with.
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

    /// OpenDash's callbacks for [Callbacks.contract], made once.
    private var callbacks: Callbacks? = null

    /// The service the callbacks were last handed to. Kept after an unbind
    /// so the same service, bound again, is recognised (Android hands back
    /// the same proxy while one is held) and not given them twice.
    @Volatile private var registeredOn: IBinder? = null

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
                    "watches" to listOfNotNull(c?.state?.let { "state" }, c?.progress?.let { "progress" }),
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
            "state" to (c?.state != null),
            "progress" to (c?.progress != null),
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
            stateCb = callback("INavigationStateCallback"),
            states = numbered("NavigationState"),
            progressCb = callback("IProgressChangeCallback"),
        )
    }

    // --- Binding ----------------------------------------------------------------

    private fun bind(result: MethodChannel.Result) {
        val ctx = context ?: return result.success(NOT_BOUND)
        val c = contract ?: return result.success(NOT_BOUND)
        if (remote != null) return result.success(mapOf("ok" to true, "fresh" to false))
        if (connection != null) {
            pendingBind?.success(NOT_BOUND)
            pendingBind = result
            return
        }
        val conn = object : ServiceConnection {
            override fun onServiceConnected(name: ComponentName, service: IBinder) {
                remote = service
                val waiting = pendingBind
                pendingBind = null
                worker.execute {
                    val cbs = callbacksFor(c)
                    val fresh = !(service === registeredOn && service.isBinderAlive)
                    var refused = false
                    fun watch(w: StockNavContract.Watch?, cb: Callback?) {
                        if (w == null || cb == null) return
                        try {
                            call(w.call) { out -> NavCalls.watch(c, cb, out) }
                        } catch (e: Exception) {
                            Log.w(TAG, "watch: $e")
                        }
                    }
                    if (fresh) {
                        cbs.buttons?.let { cb ->
                            try {
                                call(c.buttons!!.setCall) { w -> NavCalls.buttons(c, cb, w) }
                            } catch (e: Exception) {
                                Log.w(TAG, "button callback: $e")
                                refused = true
                            }
                        }
                        watch(c.progress, cbs.progress)
                        if (!refused) registeredOn = service
                    }
                    // Handed over at every bind: the app answers a new one with
                    // the route's state at once, and Dart decides by it (a
                    // route started while unbound is never replaced). A state
                    // heard twice is the same state.
                    watch(c.state, cbs.state)
                    main.post {
                        waiting?.success(mapOf("ok" to true, "fresh" to fresh))
                        if (refused) event("buttons_refused")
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
            return result.success(NOT_BOUND)
        }
        connection = conn
        pendingBind = result
    }

    private fun gone(why: String) {
        val wasConnected = remote != null || pendingBind != null
        pendingBind?.success(NOT_BOUND)
        pendingBind = null
        unbind()
        if (wasConnected) event(why)
    }

    private fun unbind() {
        pendingOpen?.success(false)
        pendingOpen = null
        pendingBind?.success(NOT_BOUND)
        pendingBind = null
        remote = null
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
        val answer = Callback(c.fragmentCallback) { code, _ ->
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

    private fun event(what: String, extra: Map<String, Any?> = emptyMap()) {
        try {
            channel?.invokeMethod("event", extra + ("what" to what))
        } catch (_: Exception) {
        }
    }

    private val NOT_BOUND = mapOf("ok" to false, "fresh" to false)

    private class Callbacks(val contract: StockNavContract, val buttons: Callback?, val state: Callback?, val progress: Callback?)

    /// One callback of each kind per contract read, for as long as OpenDash
    /// runs. What they hear goes to Dart as it came: a button's name, the
    /// state's name, the progress strings (never logged here).
    private fun callbacksFor(c: StockNavContract): Callbacks {
        callbacks?.takeIf { it.contract === c }?.let { return it }
        registeredOn = null
        val buttons = c.buttons?.let { b ->
            Callback(b.descriptor) { code, _ ->
                NavCalls.button(c, code)?.let { what -> main.post { event(what) } }
            }
        }
        val state = c.state?.let { w ->
            Callback(w.descriptor) { code, data ->
                if (w.codes[code] == "state") {
                    val name = NavCalls.state(c, reader(data)) ?: "unknown"
                    main.post { event("state", mapOf("state" to name)) }
                }
            }
        }
        val progress = c.progress?.let { w ->
            Callback(w.descriptor) { code, data ->
                when (w.codes[code]) {
                    "progress" -> {
                        val p = NavCalls.progress(reader(data)) ?: emptyMap()
                        main.post { event("progress", p) }
                    }
                    "arrival" -> main.post { event("arrival") }
                    // Its message is not read: it could name a place.
                    "progress_error" -> main.post { event("progress_error") }
                }
            }
        }
        return Callbacks(c, buttons, state, progress).also { callbacks = it }
    }

    private fun reader(p: Parcel) = object : NavReader {
        override fun int() = p.readInt()
        override fun string(): String? = p.readString()
    }

    /// One of OpenDash's callbacks, answering the interface it stands for.
    /// A call it has no meaning for (Choose contact, Stop sharing) is
    /// answered and dropped.
    private class Callback(private val descriptor: String, private val on: (Int, Parcel) -> Unit) : Binder() {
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
            try {
                on(code, data)
            } catch (e: Exception) {
                Log.w(TAG, "callback: ${e.javaClass.simpleName}")
            }
            reply?.writeNoException()
            return true
        }
    }
}
