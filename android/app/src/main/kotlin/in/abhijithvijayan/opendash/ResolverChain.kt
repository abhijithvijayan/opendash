package `in`.abhijithvijayan.opendash

import android.os.SystemClock
import java.net.InetAddress
import java.net.UnknownHostException
import java.util.concurrent.ConcurrentHashMap
import okhttp3.Dns

/// How OpenDash turns a name into addresses. On mobile data, in this order
/// (on Wi-Fi, [systemFirst], the network's DNS is asked first and the rest
/// follow in the same order):
///
/// 1. resolvers over HTTPS, each asked at its own address (so the question
///    itself carries no name a network could filter on), several operators so
///    one being blocked is not the end: the one that answered last goes first,
///    one that failed is skipped for [SKIP_FOR_MS], and together they get
///    [budgetMs] before
/// 2. the network's own DNS, and when that fails too
/// 3. the addresses this name last resolved to during this run.
///
/// Without [system] it is the resolvers alone (`DirectTls` asks the network's
/// DNS beside them).
class ResolverChain(
    private val resolvers: List<Pair<String, Dns>>,
    private val system: Dns?,
    private val systemFirst: () -> Boolean = { false },
    private val now: () -> Long = { SystemClock.elapsedRealtime() },
    private val budgetMs: Long = 12_000,
    private val log: (Map<String, Any?>) -> Unit = { Analytics.log("net", "dns", it) },
) : Dns {
    private val failedAt = ConcurrentHashMap<String, Long>()
    private val lastGood = ConcurrentHashMap<String, List<InetAddress>>()
    @Volatile private var first = 0

    override fun lookup(hostname: String): List<InetAddress> {
        val tried = mutableListOf<String>()
        if (system != null && systemFirst()) {
            try {
                return system.lookup(hostname).also { lastGood[hostname] = it }
            } catch (e: Exception) {
                tried += "network"
            }
        }
        val started = now()
        val start = first
        for (i in resolvers.indices) {
            val index = (start + i) % resolvers.size
            val (name, dns) = resolvers[index]
            val failed = failedAt[name]
            if (failed != null && now() - failed < SKIP_FOR_MS) continue
            if (now() - started >= budgetMs) break
            try {
                val found = dns.lookup(hostname)
                if (found.isEmpty()) throw UnknownHostException(hostname)
                failedAt.remove(name)
                first = index
                lastGood[hostname] = found
                if (tried.isNotEmpty()) log(mapOf("via" to name, "ok" to true, "host" to hostname, "failed" to tried))
                return found
            } catch (e: Exception) {
                failedAt[name] = now()
                tried += name
            }
        }
        val systemStarted = now()
        try {
            if (system == null || tried.firstOrNull() == "network") throw UnknownHostException(hostname)
            return system.lookup(hostname).also {
                lastGood[hostname] = it
                log(mapOf("via" to "network", "ok" to true, "host" to hostname, "failed" to tried, "addresses" to it.size, "took_ms" to now() - systemStarted))
            }
        } catch (e: Exception) {
            val kept = lastGood[hostname]
            log(mapOf("via" to if (kept != null) "kept" else if (system == null) "resolvers" else "network", "ok" to (kept != null), "host" to hostname, "failed" to tried, "error" to LogText.error(e)))
            if (kept != null) return kept
            throw UnknownHostException(hostname).apply { initCause(e) }
        }
    }

    companion object {
        const val SKIP_FOR_MS = 60_000L
    }
}
