package `in`.abhijithvijayan.opendash

import android.content.Context
import android.net.ConnectivityManager
import android.net.NetworkCapabilities
import java.io.InputStream
import java.net.HttpURLConnection
import java.net.SocketTimeoutException
import java.net.URL
import java.net.UnknownHostException
import javax.net.ssl.SSLException

/// How much of a download gets through on the scooter's own mobile data
/// before it stalls: asked of OpenDash's own update sources and nowhere else
/// (GitHub, the mirror, the signed list's page), for the first part of a file
/// each. On some SIMs a connection opens and a small answer arrives while
/// anything larger starves; the update check only ever says "timed out". This
/// says where: at the name, the connection, the handshake, the answer, or
/// after so many bytes.
///
/// Dart decides when (`lib/state/flow_probe.dart`: parked, on mobile data
/// alone, at most once a day). What it logs is counts and times, by the
/// source's short name: never an address, and nothing of the scooter's.
object FlowProbe {
    const val CONNECT_MS = 10_000
    const val STALL_MS = 12_000
    const val TOTAL_MS = 40_000L

    /// Mobile data and no Wi-Fi, and no VPN up (the link routes these very
    /// sources into its tunnel: with it up this would measure the tunnel).
    fun mobileAlone(context: Context): Boolean = try {
        val cm = context.getSystemService(ConnectivityManager::class.java)
        val caps = cm?.allNetworks.orEmpty().mapNotNull { cm?.getNetworkCapabilities(it) }
        caps.none { it.hasTransport(NetworkCapabilities.TRANSPORT_WIFI) || it.hasTransport(NetworkCapabilities.TRANSPORT_VPN) } &&
            caps.any { it.hasTransport(NetworkCapabilities.TRANSPORT_CELLULAR) }
    } catch (_: Exception) {
        false
    }

    /// One download of at most [cap] bytes from [url], as what happened.
    /// [open] is the connection to use (the tests give their own).
    fun measure(
        name: String,
        url: String,
        cap: Int,
        now: () -> Long = { android.os.SystemClock.elapsedRealtime() },
        open: (String) -> HttpURLConnection = { URL(it).openConnection() as HttpURLConnection },
    ): Map<String, Any?> {
        val start = now()
        var status = 0
        var bytes = 0
        var firstMs: Long? = null
        var lastMs: Long? = null
        var headersMs: Long? = null
        var end: String
        var conn: HttpURLConnection? = null
        try {
            conn = open(url).apply {
                connectTimeout = CONNECT_MS
                readTimeout = STALL_MS
                instanceFollowRedirects = true
                setRequestProperty("User-Agent", "OpenDash")
                setRequestProperty("Range", "bytes=0-${cap - 1}")
                setRequestProperty("Accept-Encoding", "identity")
            }
            status = conn.responseCode
            headersMs = now() - start
            if (status !in 200..299) {
                end = "http"
            } else {
                val input: InputStream = conn.inputStream
                val buf = ByteArray(8192)
                end = "eof"
                while (true) {
                    if (bytes >= cap) {
                        end = "cap"
                        break
                    }
                    if (now() - start > TOTAL_MS) {
                        end = "slow"
                        break
                    }
                    val n = input.read(buf, 0, minOf(buf.size, cap - bytes))
                    if (n < 0) break
                    if (n > 0) {
                        bytes += n
                        lastMs = now() - start
                        if (firstMs == null) firstMs = lastMs
                    }
                }
            }
        } catch (e: Exception) {
            end = stage(e, headersMs != null)
        } finally {
            runCatching { conn?.disconnect() }
        }
        return mapOf(
            "src" to name,
            "end" to end,
            "status" to status,
            "bytes" to bytes,
            "ms" to (now() - start),
            "headers_ms" to headersMs,
            "first_ms" to firstMs,
            "last_ms" to lastMs,
        )
    }

    /// Where it stopped, in one word. Never the exception's text: that names hosts.
    fun stage(e: Exception, answered: Boolean): String = when {
        e is UnknownHostException -> "dns"
        e is SocketTimeoutException -> if (answered) "stall" else "timeout"
        e is SSLException -> if (answered) "reset" else "tls"
        e is java.net.ConnectException -> "connect"
        answered -> "reset"
        else -> "error"
    }

    /// A small answer, whole: the body of a GET when it is 200 and no more
    /// than [cap] bytes, else null. For the mirror's few-byte "newest release"
    /// (`lib/state/update_hint.dart`): on a scooter's mobile data the first
    /// part of an answer arrives and the rest does not, so only an answer
    /// this small gets through at all.
    fun small(
        url: String,
        cap: Int,
        open: (String) -> HttpURLConnection = { URL(it).openConnection() as HttpURLConnection },
    ): String? {
        var conn: HttpURLConnection? = null
        return try {
            conn = open(url).apply {
                connectTimeout = 8_000
                readTimeout = 8_000
                instanceFollowRedirects = false
                setRequestProperty("User-Agent", "OpenDash")
                setRequestProperty("Accept-Encoding", "identity")
            }
            if (conn.responseCode != 200) return null
            val out = java.io.ByteArrayOutputStream()
            val buf = ByteArray(1024)
            val input = conn.inputStream
            while (true) {
                val n = input.read(buf)
                if (n < 0) break
                out.write(buf, 0, n)
                if (out.size() > cap) return null
            }
            out.toString("UTF-8")
        } catch (_: Exception) {
            null
        } finally {
            runCatching { conn?.disconnect() }
        }
    }

    /// Every source in turn; logged one line each. Null when the scooter is
    /// not on mobile data alone, which is the only case worth measuring.
    fun run(context: Context, targets: List<Pair<String, String>>, cap: Int): List<Map<String, Any?>>? {
        if (!mobileAlone(context)) return null
        val out = ArrayList<Map<String, Any?>>()
        for ((name, url) in targets) {
            // Wi-Fi joined, or the link came up, while this ran: the rest would measure something else.
            if (!mobileAlone(context)) break
            val r = measure(name, url, cap)
            Analytics.log("net", "flow", r)
            out.add(r)
        }
        return out
    }
}
