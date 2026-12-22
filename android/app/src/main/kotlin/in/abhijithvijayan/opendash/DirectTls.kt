package `in`.abhijithvijayan.opendash

import android.os.SystemClock
import java.io.IOException
import java.io.InterruptedIOException
import java.net.InetAddress
import java.net.SocketException
import java.net.UnknownHostException
import java.util.concurrent.Callable
import java.util.concurrent.ConcurrentHashMap
import java.util.concurrent.ExecutionException
import java.util.concurrent.ExecutorCompletionService
import java.util.concurrent.Executors
import java.util.concurrent.TimeUnit
import javax.net.ssl.HostnameVerifier
import javax.net.ssl.SSLException
import okhttp3.Dns
import okhttp3.HttpUrl
import okhttp3.Interceptor
import okhttp3.OkHttpClient
import okhttp3.Protocol
import okhttp3.Request
import okhttp3.Response
import okhttp3.internal.tls.OkHostnameVerifier

/// GitHub without the name in the TLS hello. On the scooter's mobile data a
/// named HTTPS request connects and then stalls (github.com, google.com),
/// while HTTPS to 1.1.1.1 by address answers: the network drops handshakes by
/// their SNI. Connecting to the address itself sends no SNI, and GitHub's
/// servers then present a certificate that still covers the name, so it is
/// checked against the name as before. Only hosts known to do that are tried.
///
/// On mobile data ([directFirst]) such a host is asked this way first and by
/// name only if that fails. Elsewhere, after a stalled request to such a host,
/// the request is made again this way
/// (HTTP/1.1, so the Host header is what the server reads; redirects followed
/// here, each hop by address). A host that answered so is asked this way first
/// for [PREFER_FOR_MS].
///
/// Which address: every one of [sources] is asked at once (the network's DNS
/// and the resolvers over HTTPS), each address found is asked for nothing
/// (`HEAD /`, [probeMs]) and the first to answer is used, and kept for
/// [PREFER_FOR_MS]. On the scooter's mobile data (2026-12-07) the request by
/// address answered in 0.4 s with the address the network's DNS gave and
/// timed out, eight times, when it most likely had a resolver's; a network
/// whose DNS gives a wrong address is the opposite case. A source that has
/// not answered [graceMs] after the first is asked only if no address of the
/// others answers.
// TODO(mobile-data-github): proven from a home connection only (2026-12-07); the scooter's SIM is unproven.
class DirectTls(
    private val base: OkHttpClient,
    private val sources: List<Pair<String, (String) -> List<InetAddress>>>,
    private val directFirst: () -> Boolean = { false },
    private val now: () -> Long = { SystemClock.elapsedRealtime() },
    private val log: (Map<String, Any?>) -> Unit = { Analytics.log("net", "direct", it) },
    private val picked: (Map<String, Any?>) -> Unit = { Analytics.log("net", "direct_pick", it) },
    private val probeMs: Long = 4_000,
    private val graceMs: Long = 1_000,
) : Interceptor {
    private val preferUntil = ConcurrentHashMap<String, Long>()
    private val avoidUntil = ConcurrentHashMap<String, Long>()
    private val good = ConcurrentHashMap<String, Pair<InetAddress, Long>>()
    private val pool = Executors.newCachedThreadPool { Thread(it, "opendash-direct").apply { isDaemon = true } }

    /// One per name, and one [anySource]: a connection the probe opened is
    /// then the one the request goes out on.
    private val verifiers = ConcurrentHashMap<String, HostnameVerifier>()
    private val anySource = object : Dns {
        override fun lookup(hostname: String): List<InetAddress> {
            for ((_, resolve) in sources) {
                try {
                    return resolve(hostname).ifEmpty { null } ?: continue
                } catch (_: Exception) {
                }
            }
            throw UnknownHostException(hostname)
        }
    }

    override fun intercept(chain: Interceptor.Chain): Response {
        val request = chain.request()
        val host = request.url.host
        if (!request.url.isHttps || !eligible(host)) return chain.proceed(request)
        val connectMs = chain.connectTimeoutMillis().toLong()
        val readMs = chain.readTimeoutMillis().toLong()
        if ((directFirst() && (avoidUntil[host] ?: 0L) <= now()) || (preferUntil[host] ?: 0L) > now()) {
            val trace = Trace(now())
            try {
                return direct(request, connectMs, readMs, trace)
            } catch (e: IOException) {
                preferUntil.remove(host)
                avoidUntil[host] = now() + PREFER_FOR_MS
                log(mapOf("host" to host, "ok" to false, "first" to true, "error" to LogText.error(e, 80)) + trace.rows(now()))
            }
            return chain.proceed(request)
        }
        try {
            return chain.proceed(request)
        } catch (e: IOException) {
            if (!stalled(e)) throw e
            val trace = Trace(now())
            try {
                return direct(request, connectMs, readMs, trace).also {
                    preferUntil[host] = now() + PREFER_FOR_MS
                    log(mapOf("host" to host, "ok" to true, "status" to it.code, "after" to LogText.error(e, 80)) + trace.rows(now()))
                }
            } catch (d: IOException) {
                log(mapOf("host" to host, "ok" to false, "after" to LogText.error(e, 80), "error" to LogText.error(d, 80)) + trace.rows(now()))
                throw e
            }
        }
    }

    /// Where a request by address spent its time: a failure on the scooter's
    /// mobile data (2026-12-07) said "timeout" and not whether the lookup or
    /// the request itself ran out.
    private class Trace(val started: Long) {
        var lookupMs = 0L
        var probeMs = 0L
        var candidates = 0
        var stage = "lookup"
        fun rows(now: Long) = mapOf("took_ms" to now - started, "lookup_ms" to lookupMs, "probe_ms" to probeMs, "candidates" to candidates, "stage" to stage)
    }

    private fun direct(request: Request, connectMs: Long, readMs: Long, trace: Trace): Response {
        var url = request.url
        var current = request
        repeat(MAX_HOPS) {
            val response = if (eligible(url.host)) byAddress(current, url, connectMs, readMs, trace) else plain(current, url, connectMs, readMs)
            if (!response.isRedirect) return response
            val location = response.header("Location")
            response.close()
            url = location?.let { url.resolve(it) } ?: throw IOException("redirect without a location")
            if (!url.isHttps) throw IOException("redirect off https")
            current = current.newBuilder().get().removeHeader("Authorization").build()
        }
        throw IOException("too many redirects")
    }

    private fun byAddress(request: Request, url: HttpUrl, connectMs: Long, readMs: Long, trace: Trace): Response {
        val name = url.host
        good[name]?.takeIf { it.second > now() }?.let { (address, _) ->
            trace.stage = "https"
            try {
                return send(request, url, address, connectMs, readMs)
            } catch (e: IOException) {
                good.remove(name)
            }
        }
        val address = pick(name, url, trace)
        trace.stage = "https"
        return send(request, url, address, connectMs, readMs)
    }

    private fun send(request: Request, url: HttpUrl, address: InetAddress, connectMs: Long, readMs: Long): Response =
        clientFor(connectMs, readMs, url.host).build()
            .newCall(request.newBuilder().url(url.newBuilder().host(address.hostAddress!!).build()).header("Host", hostHeader(url)).build())
            .execute()

    /// An address of [name] that answers, from whichever source has one.
    private fun pick(name: String, url: HttpUrl, trace: Trace): InetAddress {
        val answers = ExecutorCompletionService<Pair<String, List<InetAddress>>>(pool)
        val asked = sources.map { (source, resolve) -> answers.submit(Callable { source to resolve(name) }) }
        val tried = HashSet<InetAddress>()
        var left = asked.size
        var failure: Throwable? = null
        try {
            while (left > 0) {
                trace.stage = "lookup"
                val started = now()
                val found = LinkedHashMap<InetAddress, String>()
                var graceEnds = 0L
                while (left > 0) {
                    val next = if (found.isEmpty()) {
                        answers.poll(SOURCES_WITHIN_MS, TimeUnit.MILLISECONDS)
                    } else {
                        answers.poll(maxOf(0L, graceEnds - System.nanoTime()), TimeUnit.NANOSECONDS)
                    } ?: break
                    left--
                    try {
                        val (source, addresses) = next.get()
                        for (a in addresses.sortedBy { if (it is java.net.Inet4Address) 0 else 1 }.take(2)) {
                            if (tried.add(a)) found[a] = source
                        }
                        if (found.isNotEmpty() && graceEnds == 0L) graceEnds = System.nanoTime() + TimeUnit.MILLISECONDS.toNanos(graceMs)
                    } catch (e: ExecutionException) {
                        failure = e.cause ?: e
                    }
                }
                trace.lookupMs += now() - started
                if (found.isEmpty()) break
                trace.stage = "probe"
                trace.candidates += found.size
                val probing = now()
                val answered = probe(url, found.keys)
                trace.probeMs += now() - probing
                if (answered != null) {
                    good[name] = answered to now() + PREFER_FOR_MS
                    picked(mapOf("host" to name, "source" to found[answered], "candidates" to trace.candidates, "lookup_ms" to trace.lookupMs, "probe_ms" to trace.probeMs))
                    return answered
                }
            }
        } finally {
            asked.forEach { it.cancel(true) }
        }
        throw IOException(if (tried.isEmpty()) "no address for $name" else "no address of $name answered", failure)
    }

    /// The first of [addresses] to answer `HEAD /` as [url]'s host, or null.
    private fun probe(url: HttpUrl, addresses: Collection<InetAddress>): InetAddress? {
        val client = clientFor(probeMs, probeMs, url.host).build()
        val calls = addresses.associateWith { a ->
            client.newCall(
                Request.Builder().url(url.newBuilder().host(a.hostAddress!!).encodedPath("/").query(null).build())
                    .head().header("Host", hostHeader(url)).build(),
            )
        }
        val race = ExecutorCompletionService<InetAddress>(pool)
        calls.forEach { (a, call) -> race.submit(Callable { call.execute().close(); a }) }
        var answered: InetAddress? = null
        try {
            repeat(calls.size) {
                try {
                    answered = race.take().get()
                    return answered
                } catch (_: ExecutionException) {
                }
            }
            return null
        } finally {
            calls.forEach { (a, call) -> if (a != answered) call.cancel() }
        }
    }

    private fun plain(request: Request, url: HttpUrl, connectMs: Long, readMs: Long): Response =
        clientFor(connectMs, readMs, null).build().newCall(request.newBuilder().url(url).removeHeader("Host").build()).execute()

    /// [name]: the host a certificate is checked against when the request
    /// goes to its address; null for a request by name.
    private fun clientFor(connectMs: Long, readMs: Long, name: String?): OkHttpClient.Builder = base.newBuilder()
        .apply { interceptors().removeAll { it is DirectTls } }
        .apply { if (name != null) hostnameVerifier(verifiers.getOrPut(name) { HostnameVerifier { _, session -> OkHostnameVerifier.verify(name, session) } }) }
        .dns(anySource)
        .followRedirects(false)
        .followSslRedirects(false)
        .protocols(listOf(Protocol.HTTP_1_1))
        .connectTimeout(connectMs, TimeUnit.MILLISECONDS)
        .readTimeout(readMs, TimeUnit.MILLISECONDS)

    companion object {
        const val PREFER_FOR_MS = 30 * 60_000L
        private const val MAX_HOPS = 5

        /// Each source has a limit of its own; this is for one that has none.
        private const val SOURCES_WITHIN_MS = 15_000L

        /// Hosts whose servers answer a hello without SNI with a certificate
        /// for the name (checked 2026-12-07: `*.github.com`, `github.com`,
        /// `*.githubusercontent.com`, `*.github.io`). Cloudflare's do not.
        private val SUFFIXES = listOf(".github.com", ".githubusercontent.com", ".github.io")

        fun eligible(host: String): Boolean = host == "github.com" || SUFFIXES.any { host.endsWith(it) }

        /// A handshake or read that never came back, not a refusal or a lookup failure.
        fun stalled(e: IOException): Boolean = e is InterruptedIOException || e is SSLException || e is SocketException

        private fun hostHeader(url: HttpUrl): String =
            if (url.port == HttpUrl.defaultPort(url.scheme)) url.host else "${url.host}:${url.port}"
    }
}
