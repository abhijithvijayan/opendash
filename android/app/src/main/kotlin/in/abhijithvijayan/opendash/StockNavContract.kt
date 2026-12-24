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
) {
    /// The interface the button callback implements, the service call that
    /// sets it, and its transaction codes by what was pressed.
    data class Buttons(val descriptor: String, val setCall: Int, val codes: Map<Int, String>)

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
            return StockNavContract(service, calls, destinations, themes, fragmentCallback, success, failure, buttons) to null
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

/// The three calls OpenDash makes, written as the stock dashboard's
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

    /// What a call on one of OpenDash's callbacks means: `exit` or `home`
    /// on the button callback, `success` or `failure` on the screen's.
    fun button(c: StockNavContract, code: Int): String? = c.buttons?.codes?.get(code)

    fun fragment(c: StockNavContract, code: Int): String? = when (code) {
        c.fragmentSuccess -> "success"
        c.fragmentFailure -> "failure"
        else -> null
    }
}
