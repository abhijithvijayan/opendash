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

    /// A link that connects on mobile data and is gone again within this
    /// long carried nothing worth the name (seen on a scooter: up over TCP,
    /// lost 37 s later with no answer from the edge): it counts as held only
    /// once it has stayed up this long.
    const val HOLD_MS = 120_000L

    /// What is kept: the word, and a connection on mobile data still on
    /// trial with when it came up.
    data class Kept(val reach: String = "", val trial: String = "", val trialAt: Long = 0)

    /// [kept] after [event] at [now] (elapsed time). Pure, for the tests.
    fun step(kept: Kept, event: String, detail: String, mobileOnly: Boolean, now: Long): Kept {
        var k = settle(kept, now)
        val next = of(event, detail, mobileOnly)
        if (event == "down" && k.trial.isNotEmpty()) {
            // Lost while on trial: it did not hold, which on mobile data is a failure there.
            k = k.copy(reach = further(k.reach, MOBILE_FAILED), trial = "", trialAt = 0)
        }
        // The tunnel started again because the network under it changed
        // (the engine's "retry"): the trial ends with no verdict either way.
        if (event == "retry" && k.trial.isNotEmpty()) k = k.copy(trial = "", trialAt = 0)
        if (next == null) return k
        return if (rank(next) == 3) {
            if (rank(k.reach) == 3 || k.trial.isNotEmpty()) k else k.copy(trial = next, trialAt = now)
        } else {
            k.copy(reach = further(k.reach, next))
        }
    }

    /// A trial that has lasted [HOLD_MS] is kept.
    fun settle(kept: Kept, now: Long): Kept =
        if (kept.trial.isNotEmpty() && now - kept.trialAt >= HOLD_MS) Kept(further(kept.reach, kept.trial)) else kept

    private const val KEY_TRIAL = "trial"
    private const val KEY_TRIAL_AT = "trialAt"

    private fun load(context: Context): Kept {
        val p = context.getSharedPreferences(PREFS, Context.MODE_PRIVATE)
        val at = p.getLong(KEY_TRIAL_AT, 0)
        // Elapsed time starts over with a restart of the head unit: a trial
        // from before one is dropped, never kept on a clock that jumped back.
        val trial = if (at > android.os.SystemClock.elapsedRealtime()) "" else p.getString(KEY_TRIAL, "").orEmpty()
        return Kept(p.getString(KEY, "").orEmpty(), trial, if (trial.isEmpty()) 0 else at)
    }

    private fun save(context: Context, was: Kept, now: Kept) {
        if (now == was) return
        context.getSharedPreferences(PREFS, Context.MODE_PRIVATE).edit()
            .putString(KEY, now.reach).putString(KEY_TRIAL, now.trial).putLong(KEY_TRIAL_AT, now.trialAt).apply()
        if (now.reach != was.reach) Analytics.log("link", "reach", mapOf("reach" to now.reach))
    }

    fun note(context: Context, event: String, detail: String) {
        val was = load(context)
        save(context, was, step(was, event, detail, mobileOnly(context), android.os.SystemClock.elapsedRealtime()))
    }

    fun read(context: Context): String {
        val was = load(context)
        val now = settle(was, android.os.SystemClock.elapsedRealtime())
        save(context, was, now)
        return now.reach
    }

    /// A new week. [stillUp]: the link is carrying now, so the week starts
    /// from what it is on, not from nothing.
    fun clear(context: Context, stillUp: Boolean = false) {
        val prefs = context.getSharedPreferences(PREFS, Context.MODE_PRIVATE)
        prefs.edit().clear().apply()
        if (stillUp) prefs.edit().putString(KEY, if (mobileOnly(context)) "m-up" else WIFI).apply()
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
