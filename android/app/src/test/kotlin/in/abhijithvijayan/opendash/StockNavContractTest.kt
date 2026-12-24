package `in`.abhijithvijayan.opendash

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

/// Fed what the stock dashboards' `com.olaelectric.navigationservice`
/// classes hold (5.0.2 and 7.1.30 with `BtnCallbacks`, 4.6.14 with
/// `ExitBtnCallback` and no free ride), the contract and the calls must
/// come out as their `INavigationService$Stub$Proxy` writes them. The
/// numbers here are test inputs standing for the classes; the app reads
/// them from the scooter.
class StockNavContractTest {
    private val service = "com.olaelectric.navigationservice.INavigationService"
    private val fragmentCb = "com.olaelectric.navigationservice.ISetFragmentCallback"
    private val btnCb = "com.olaelectric.navigationservice.BtnCallbacks"
    private val exitCb = "com.olaelectric.navigationservice.ExitBtnCallback"

    private val five = listOf("SEARCH", "RECENTS", "SAVED", "RECEIVED", "GEOFENCE", "HYPERCHARGER", "FREE_ROAM", "TPMS")
        .withIndex().associate { it.value to it.index }
    private val themes = mapOf("LIGHT" to 0, "DARK" to 1)
    private val fragmentCodes = mapOf("onSucess" to 1, "onFailure" to 2)

    private fun contract5() = StockNavContract.from(
        service = service,
        calls = mapOf("setDestinationFragment" to 3, "setTheme" to 9, "setBtnCallBack" to 14, "getRouteDetails" to 21),
        destinations = five,
        themes = themes,
        fragmentCallback = fragmentCb,
        fragmentCodes = fragmentCodes,
        btn = btnCb to mapOf("onExitBtnClicked" to 1, "onChooseContactBtnClicked" to 2, "onStopSharingBtnClikced" to 3, "onHomeBtnClicked" to 4),
        exitBtn = null,
    ).first!!

    private class Recorder : NavWriter {
        val out = mutableListOf<Any?>()
        override fun token(descriptor: String) {
            out += "token:$descriptor"
        }
        override fun int(value: Int) {
            out += value
        }
        override fun binder(value: Any?) {
            out += "binder:$value"
        }
    }

    @Test
    fun `screen is a present flag, its number, then the callback`() {
        val c = contract5()
        val w = Recorder()
        assertTrue(NavCalls.destination(c, "FREE_ROAM", "cb", w))
        assertEquals(listOf("token:$service", 1, 6, "binder:cb"), w.out)
        assertEquals(3, c.setDestination)
    }

    @Test
    fun `a screen this software lacks writes nothing`() {
        val w = Recorder()
        assertFalse(NavCalls.destination(contract5(), "NOWHERE", "cb", w))
        assertTrue(w.out.isEmpty())
    }

    @Test
    fun `theme is a present flag then light or dark`() {
        val c = contract5()
        val dark = Recorder().also { NavCalls.theme(c, true, it) }
        val light = Recorder().also { NavCalls.theme(c, false, it) }
        assertEquals(listOf("token:$service", 1, 1), dark.out)
        assertEquals(listOf("token:$service", 1, 0), light.out)
        assertEquals(9, c.setTheme)
    }

    @Test
    fun `buttons are a strong binder on the button call`() {
        val c = contract5()
        val w = Recorder().also { NavCalls.buttons(c, "btn", it) }
        assertEquals(listOf("token:$service", "binder:btn"), w.out)
        assertEquals(14, c.buttons!!.setCall)
        assertEquals(btnCb, c.buttons!!.descriptor)
    }

    @Test
    fun `button codes decode to exit and home, the rest to nothing`() {
        val c = contract5()
        assertEquals("exit", NavCalls.button(c, 1))
        assertEquals("home", NavCalls.button(c, 4))
        assertNull(NavCalls.button(c, 2))
        assertNull(NavCalls.button(c, 3))
        assertEquals("success", NavCalls.fragment(c, 1))
        assertEquals("failure", NavCalls.fragment(c, 2))
        assertNull(NavCalls.fragment(c, 3))
    }

    @Test
    fun `4_6_14 has the one exit button and no free ride`() {
        val four = listOf("SEARCH", "RECENTS", "SAVED", "RECEIVED", "GEOFENCE", "HYPERCHARGER").withIndex().associate { it.value to it.index }
        val c = StockNavContract.from(
            service = service,
            calls = mapOf("setDestinationFragment" to 3, "setTheme" to 9, "setExitBtnCallBack" to 14),
            destinations = four,
            themes = themes,
            fragmentCallback = fragmentCb,
            fragmentCodes = fragmentCodes,
            btn = null,
            exitBtn = exitCb to mapOf("onBtnClicked" to 1),
        ).first!!
        assertEquals(exitCb, c.buttons!!.descriptor)
        assertEquals(mapOf(1 to "exit"), c.buttons!!.codes)
        assertFalse(NavCalls.destination(c, "FREE_ROAM", "cb", Recorder()))
    }

    @Test
    fun `a missing part says which`() {
        fun why(calls: Map<String, Int>, dest: Map<String, Int> = five, th: Map<String, Int> = themes, frag: Map<String, Int> = fragmentCodes) =
            StockNavContract.from(service, calls, dest, th, fragmentCb, frag, null, null)
        assertEquals("no_set_destination", why(mapOf("setTheme" to 9)).second)
        assertEquals("no_set_theme", why(mapOf("setDestinationFragment" to 3)).second)
        val both = mapOf("setDestinationFragment" to 3, "setTheme" to 9)
        assertEquals("no_destinations", why(both, dest = emptyMap()).second)
        assertEquals("no_themes", why(both, th = mapOf("LIGHT" to 0)).second)
        assertEquals("no_fragment_callback", why(both, frag = mapOf("onSucess" to 1)).second)
        val ok = why(both)
        assertNull(ok.second)
        assertNull("no button callback: screens still open", ok.first!!.buttons)
    }

    private val stateCb = "com.olaelectric.navigationservice.INavigationStateCallback"
    private val progressCb = "com.olaelectric.navigationservice.IProgressChangeCallback"
    private val states = listOf("TBT_STARTED", "TBT_ENDED", "FEED_BACK_DIALOG_LAUNCH", "FEED_BACK_DIALOG_EXIT")
        .withIndex().associate { it.value to it.index }

    private fun watched() = StockNavContract.from(
        service = service,
        calls = mapOf("setDestinationFragment" to 3, "setTheme" to 9, "setExitBtnCallBack" to 14, "getRouteDetails" to 21, "getNavigationStateUpdate" to 22),
        destinations = five,
        themes = themes,
        fragmentCallback = fragmentCb,
        fragmentCodes = fragmentCodes,
        btn = null,
        exitBtn = exitCb to mapOf("onBtnClicked" to 1),
        stateCb = stateCb to mapOf("onNavigationStateChanged" to 1),
        states = states,
        progressCb = progressCb to mapOf("onProgressChanged" to 1, "onError" to 2, "onArrival" to 3),
    ).first!!

    /// A parcel's values in order, as the app's proxy writes them.
    private class Feed(vararg values: Any?) : NavReader {
        private val q = ArrayDeque(values.toList())
        override fun int() = q.removeFirst() as Int
        override fun string() = q.removeFirst() as String?
        val left get() = q.size
    }

    @Test
    fun `state and progress are watched where the software has them`() {
        val c = watched()
        assertEquals(StockNavContract.Watch(22, stateCb, mapOf(1 to "state")), c.state)
        assertEquals(StockNavContract.Watch(21, progressCb, mapOf(1 to "progress", 2 to "progress_error", 3 to "arrival")), c.progress)
        val w = Recorder().also { NavCalls.watch(c, "cb", it) }
        assertEquals(listOf("token:$service", "binder:cb"), w.out)
    }

    @Test
    fun `the state is a present flag then its number, named by the software`() {
        val c = watched()
        assertEquals("TBT_STARTED", NavCalls.state(c, Feed(1, 0)))
        assertEquals("TBT_ENDED", NavCalls.state(c, Feed(1, 1)))
        assertEquals("FEED_BACK_DIALOG_EXIT", NavCalls.state(c, Feed(1, 3)))
        assertNull("a number it has no name for", NavCalls.state(c, Feed(1, 9)))
        assertNull("absent", NavCalls.state(c, Feed(0)))
    }

    @Test
    fun `progress is a present flag then RouteProgressData's five strings in its order`() {
        val f = Feed(1, "400 m", "turn-right", "Turn right", "23 min", "7.6 km", "extra")
        assertEquals(
            mapOf("distance" to "400 m", "icon" to "turn-right", "instruction" to "Turn right", "time" to "23 min", "total" to "7.6 km"),
            NavCalls.progress(f),
        )
        assertEquals("a newer software's extra field is left unread", 1, f.left)
        assertEquals(mapOf("distance" to null, "icon" to "", "instruction" to null, "time" to null, "total" to null),
            NavCalls.progress(Feed(1, null, "", null, null, null)))
        assertNull(NavCalls.progress(Feed(0)))
    }

    @Test
    fun `no watch where a part is missing, and the screens still open`() {
        val c = StockNavContract.from(
            service = service,
            calls = mapOf("setDestinationFragment" to 3, "setTheme" to 9),
            destinations = five,
            themes = themes,
            fragmentCallback = fragmentCb,
            fragmentCodes = fragmentCodes,
            btn = null,
            exitBtn = null,
            stateCb = stateCb to mapOf("onNavigationStateChanged" to 1),
            states = states,
            progressCb = progressCb to mapOf("onProgressChanged" to 1),
        ).first!!
        assertNull("no getNavigationStateUpdate", c.state)
        assertNull("no getRouteDetails", c.progress)
        assertTrue(c.stateNames.isEmpty())
    }
}
