package `in`.abhijithvijayan.opendash

/// The numbering of the scooter's navigation app's service, as the stock
/// dashboard installed on this scooter calls it: read by name from the
/// stock dashboard's own `com.olaelectric.navigationservice` classes
/// (`StockNavigation.read`), never carried here. [destinations] and
/// [themes] are each list's names with the number the stock class writes
/// for it; [calls] the service's transaction codes by method name.
///
/// The button callback differs by software: 5.x and 7.x have
/// `BtnCallbacks` (Exit and Home) set by `setBtnCallBack`, 4.6.14 has
/// `ExitBtnCallback` (one button) set by `setExitBtnCallBack`. Whichever
/// the installed dashboard has is what [buttons] holds; neither leaves
/// the screens working with no way back reported.
data class StockNavContract(
    val service: String,
    val calls: Map<String, Int>,
    val destinations: Map<String, Int>,
    val themes: Map<String, Int>,
    val fragmentCallback: String,
    val fragmentSuccess: Int,
    val fragmentFailure: Int,
    val buttons: Buttons?,
    val state: Watch? = null,
    val stateNames: Map<Int, String> = emptyMap(),
    val progress: Watch? = null,
) {
    /// The interface the button callback implements, the service call that
    /// sets it, and its transaction codes by what was pressed.
    data class Buttons(val descriptor: String, val setCall: Int, val codes: Map<Int, String>)

    /// A service call that hands the app a callback it calls while a route
    /// runs: the route's state (`getNavigationStateUpdate`,
    /// `INavigationStateCallback`) or its progress (`getRouteDetails`,
    /// `IProgressChangeCallback`). [codes] are the callback's transaction
    /// codes by what they mean. Either may be absent; the screens work
    /// without them.
    data class Watch(val call: Int, val descriptor: String, val codes: Map<Int, String>)

    val setDestination: Int get() = calls.getValue("setDestinationFragment")
    val setTheme: Int get() = calls.getValue("setTheme")

    companion object {
        const val PREFIX = "com.olaelectric.navigationservice"

        /// Builds the contract from what was read off the classes; null with
        /// the reason when a part the screens need is missing.
        fun from(
            service: String,
            calls: Map<String, Int>,
            destinations: Map<String, Int>,
            themes: Map<String, Int>,
            fragmentCallback: String,
            fragmentCodes: Map<String, Int>,
            btn: Pair<String, Map<String, Int>>?,
            exitBtn: Pair<String, Map<String, Int>>?,
            stateCb: Pair<String, Map<String, Int>>? = null,
            states: Map<String, Int> = emptyMap(),
            progressCb: Pair<String, Map<String, Int>>? = null,
        ): Pair<StockNavContract?, String?> {
            if ("setDestinationFragment" !in calls) return null to "no_set_destination"
            if ("setTheme" !in calls) return null to "no_set_theme"
            if (destinations.isEmpty()) return null to "no_destinations"
            if ("LIGHT" !in themes || "DARK" !in themes) return null to "no_themes"
            val success = fragmentCodes["onSucess"] ?: return null to "no_fragment_callback"
            val failure = fragmentCodes["onFailure"] ?: return null to "no_fragment_callback"
            val buttons = when {
                btn != null && "setBtnCallBack" in calls -> {
                    val codes = HashMap<Int, String>()
                    btn.second["onExitBtnClicked"]?.let { codes[it] = "exit" }
                    btn.second["onHomeBtnClicked"]?.let { codes[it] = "home" }
                    if (codes.isEmpty()) null else Buttons(btn.first, calls.getValue("setBtnCallBack"), codes)
                }
                exitBtn != null && "setExitBtnCallBack" in calls ->
                    exitBtn.second["onBtnClicked"]?.let { Buttons(exitBtn.first, calls.getValue("setExitBtnCallBack"), mapOf(it to "exit")) }
                else -> null
            }
            val state = stateCb?.let { (descriptor, codes) ->
                val call = calls["getNavigationStateUpdate"]
                val changed = codes["onNavigationStateChanged"]
                if (call == null || changed == null || states.isEmpty()) null else Watch(call, descriptor, mapOf(changed to "state"))
            }
            val progress = progressCb?.let { (descriptor, codes) ->
                val call = calls["getRouteDetails"] ?: return@let null
                val named = HashMap<Int, String>()
                codes["onProgressChanged"]?.let { named[it] = "progress" }
                codes["onArrival"]?.let { named[it] = "arrival" }
                codes["onError"]?.let { named[it] = "progress_error" }
                if ("progress" !in named.values) null else Watch(call, descriptor, named)
            }
            return StockNavContract(
                service, calls, destinations, themes, fragmentCallback, success, failure, buttons,
                state = state,
                stateNames = if (state == null) emptyMap() else states.entries.associate { (k, v) -> v to k },
                progress = progress,
            ) to null
        }
    }
}

/// What a service call is written with, in order, so the layout is checked
/// on the JVM (`StockNavContractTest`).
interface NavWriter {
    fun token(descriptor: String)
    fun int(value: Int)
    fun binder(value: Any?)
}

/// What a callback from the app is read with, in order, past its interface
/// token (`NavCallsTest` checks the layouts on the JVM).
interface NavReader {
    fun int(): Int
    fun string(): String?
}

/// The calls OpenDash makes, written as the stock dashboard's
/// `INavigationService$Stub$Proxy` writes them: a parcelable enum is a
/// present flag (1) then its number, a callback a strong binder.
object NavCalls {
    fun buttons(c: StockNavContract, callback: Any, w: NavWriter) {
        w.token(c.service)
        w.binder(callback)
    }

    fun theme(c: StockNavContract, dark: Boolean, w: NavWriter) {
        w.token(c.service)
        w.int(1)
        w.int(c.themes.getValue(if (dark) "DARK" else "LIGHT"))
    }

    /// False when this software has no screen of that name.
    fun destination(c: StockNavContract, name: String, callback: Any, w: NavWriter): Boolean {
        val number = c.destinations[name] ?: return false
        w.token(c.service)
        w.int(1)
        w.int(number)
        w.binder(callback)
        return true
    }

    /// A callback handed to the app on [call]: the service's token, then the
    /// callback as a strong binder (`getNavigationStateUpdate`,
    /// `getRouteDetails`).
    fun watch(c: StockNavContract, callback: Any, w: NavWriter) {
        w.token(c.service)
        w.binder(callback)
    }

    /// `onNavigationStateChanged`: a present flag, then the state's number,
    /// named as the installed dashboard's `NavigationState` names it. Null
    /// when absent or a number this software has no name for.
    fun state(c: StockNavContract, r: NavReader): String? {
        if (r.int() == 0) return null
        return c.stateNames[r.int()]
    }

    /// The order `RouteProgressData` writes its strings in (its
    /// `writeToParcel`, the same on 4.6.14 and 5.0.2).
    val progressFields = listOf("distance", "icon", "instruction", "time", "total")

    /// `onProgressChanged`: a present flag, then [progressFields] in order;
    /// null when absent.
    fun progress(r: NavReader): Map<String, String?>? {
        if (r.int() == 0) return null
        return progressFields.associateWith { r.string() }
    }

    /// What a call on one of OpenDash's callbacks means: `exit` or `home`
    /// on the button callback, `success` or `failure` on the screen's.
    fun button(c: StockNavContract, code: Int): String? = c.buttons?.codes?.get(code)

    fun fragment(c: StockNavContract, code: Int): String? = when (code) {
        c.fragmentSuccess -> "success"
        c.fragmentFailure -> "failure"
        else -> null
    }
}
