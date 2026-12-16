package `in`.abhijithvijayan.opendash

import java.net.InetSocketAddress
import java.net.Proxy
import okhttp3.Call
import okhttp3.Connection
import okhttp3.EventListener
import okhttp3.Handshake
import okhttp3.OkHttpClient
import okhttp3.Response
import okio.Buffer

/// How far one update source got on this network, for the log: on the
/// scooter's mobile data a source fails without saying whether nothing
/// connected, TLS stalled, or the answer was cut off part way (2026-12-16).
/// Never an address or a name.
class FetchTrace : EventListener() {
    private val started = System.nanoTime()

    /// The last thing that happened: `start`, `lookup`, `connect`, `tls`,
    /// `sent` (the request is out), `headers`, `body`, `done`.
    @Volatile var stage = "start"
        private set

    /// Read of the answer's body so far, whole or not.
    @Volatile var bytes = 0L
        private set

    override fun dnsStart(call: Call, domainName: String) { stage = "lookup" }
    override fun connectStart(call: Call, inetSocketAddress: InetSocketAddress, proxy: Proxy) { stage = "connect" }
    override fun secureConnectStart(call: Call) { stage = "tls" }
    override fun secureConnectEnd(call: Call, handshake: Handshake?) { stage = "sent" }
    override fun connectionAcquired(call: Call, connection: Connection) { stage = "sent" }
    override fun responseHeadersEnd(call: Call, response: Response) { stage = "headers" }

    fun on(client: OkHttpClient): OkHttpClient = client.newBuilder().eventListener(this).build()

    /// The body as text, counted as it comes.
    fun text(response: Response): String {
        val source = response.body!!.source()
        val into = Buffer()
        stage = "body"
        while (true) {
            val n = source.read(into, 8192)
            if (n < 0) break
            bytes += n
        }
        stage = "done"
        return into.readUtf8()
    }

    fun facts(): Map<String, Any?> = mapOf("stage" to stage, "bytes" to bytes, "took_ms" to (System.nanoTime() - started) / 1_000_000)
}
