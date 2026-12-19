package `in`.abhijithvijayan.opendash

import android.content.Context
import android.net.ConnectivityManager
import android.net.NetworkCapabilities

/// How far over-the-air updates have got since Dart last cleared it (once a
/// week, with the anonymous count: `lib/state/usage_ping.dart`): one short
/// word, the furthest of
///
///   wifi     the link connected, only ever with Wi-Fi there;
///   m-fail   it tried on the scooter's own mobile data and no edge answered;
///   m-udp    it connected on mobile data, on the usual port;
///   m-port   ... on another port;
///   m-tcp    ... over TCP;
///   m-up     ... by an engine too old to say how.
///
/// It only moves forward, so a week's count is corrected a few times at most,
/// and it holds nothing of the scooter's: no address, no network name.
object LinkReach {
    const val WIFI = "wifi"
    const val MOBILE_FAILED = "m-fail"
    private const val PREFS = "link_reach"
    private const val KEY = "reach"

    private fun rank(v: String): Int = when {
        v == WIFI -> 1
        v == MOBILE_FAILED -> 2
        v.startsWith("m-") -> 3
        else -> 0
    }

    /// What an engine event says of how far the link got, or null when it
    /// says nothing of it. [detail] is the engine's own (0.1.3 on: "udp
    /// 162.159.198.1:443 on mobile", "mobile: no edge reachable (...)");
    /// [mobileOnly] is what this app sees, for an engine that does not say.
    fun of(event: String, detail: String, mobileOnly: Boolean): String? = when (event) {
        "up" -> {
            val on = detail.substringAfterLast(" on ", "")
            val via = detail.substringBefore(" on ")
            val mobile = if (on.isEmpty()) mobileOnly else on == "mobile"
            when {
                !mobile -> WIFI
                on.isEmpty() -> "m-up"
                via.startsWith("tcp ") -> "m-tcp"
                via.startsWith("udp ") -> if (via.endsWith(":443")) "m-udp" else "m-port"
                else -> "m-up"
            }
        }
        "down" -> {
            val said = detail.substringBefore(": ", "")
            val mobile = if (said == "mobile" || said == "wifi" || said == "other") said == "mobile" else mobileOnly
            if (mobile && detail.contains("no edge reachable")) MOBILE_FAILED else null
        }
        else -> null
    }

    /// The further of what is kept and [next].
    fun further(kept: String, next: String): String = if (rank(next) > rank(kept)) next else kept

    fun note(context: Context, event: String, detail: String) {
        val next = of(event, detail, mobileOnly(context)) ?: return
        val prefs = context.getSharedPreferences(PREFS, Context.MODE_PRIVATE)
        val kept = prefs.getString(KEY, "").orEmpty()
        val now = further(kept, next)
        if (now != kept) {
            prefs.edit().putString(KEY, now).apply()
            Analytics.log("link", "reach", mapOf("reach" to now))
        }
    }

    fun read(context: Context): String =
        context.getSharedPreferences(PREFS, Context.MODE_PRIVATE).getString(KEY, "").orEmpty()

    /// A new week. [stillUp]: the link is carrying now, so the week starts
    /// from what it is on, not from nothing.
    fun clear(context: Context, stillUp: Boolean = false) {
        val prefs = context.getSharedPreferences(PREFS, Context.MODE_PRIVATE)
        if (stillUp) prefs.edit().putString(KEY, if (mobileOnly(context)) "m-up" else WIFI).apply()
        else prefs.edit().remove(KEY).apply()
    }

    /// Mobile data and no Wi-Fi under the VPN, as far as this app can tell.
    private fun mobileOnly(context: Context): Boolean = try {
        val cm = context.getSystemService(ConnectivityManager::class.java)
        val caps = cm?.allNetworks.orEmpty().mapNotNull { cm?.getNetworkCapabilities(it) }
            .filter { !it.hasTransport(NetworkCapabilities.TRANSPORT_VPN) }
        caps.none { it.hasTransport(NetworkCapabilities.TRANSPORT_WIFI) } &&
            caps.any { it.hasTransport(NetworkCapabilities.TRANSPORT_CELLULAR) }
    } catch (_: Exception) {
        false
    }
}
