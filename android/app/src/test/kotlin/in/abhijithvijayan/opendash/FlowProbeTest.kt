package `in`.abhijithvijayan.opendash

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Test
import java.io.ByteArrayInputStream
import java.io.InputStream
import java.net.HttpURLConnection
import java.net.SocketTimeoutException
import java.net.URL
import java.net.UnknownHostException
import javax.net.ssl.SSLHandshakeException

class FlowProbeTest {
    /// A connection that answers [code] and then gives [body], or throws.
    private class Fake(
        private val code: Int = 206,
        private val body: () -> InputStream = { ByteArrayInputStream(ByteArray(0)) },
        private val onConnect: (() -> Unit)? = null,
    ) : HttpURLConnection(URL("https://example.invalid/x")) {
        val sent = HashMap<String, String>()
        override fun setRequestProperty(key: String, value: String) { sent[key] = value }
        override fun getResponseCode(): Int { onConnect?.invoke(); return code }
        override fun getInputStream(): InputStream = body()
        override fun connect() {}
        override fun disconnect() {}
        override fun usingProxy() = false
    }

    private fun clock(): () -> Long { var t = 0L; return { t += 10; t } }

    @Test
    fun aDownloadThatFillsItsShareIsStoppedThere() {
        val fake = Fake(body = { ByteArrayInputStream(ByteArray(100_000)) })
        val r = FlowProbe.measure("gh", "https://example.invalid/x", cap = 65_536, now = clock(), open = { fake })
        assertEquals("cap", r["end"])
        assertEquals(65_536, r["bytes"])
        assertEquals(206, r["status"])
        assertEquals("bytes=0-65535", fake.sent["Range"])
        assertEquals("OpenDash", fake.sent["User-Agent"])
    }

    @Test
    fun aDownloadThatStarvesSaysAfterHowManyBytes() {
        // 6000 bytes, and then nothing: what a SIM did to every larger answer.
        val starving = object : InputStream() {
            var left = 6000
            override fun read(): Int = throw UnsupportedOperationException()
            override fun read(b: ByteArray, off: Int, len: Int): Int {
                if (left <= 0) throw SocketTimeoutException("Read timed out")
                val n = minOf(len, left, 1500); left -= n; return n
            }
        }
        val r = FlowProbe.measure("mirror", "https://example.invalid/x", cap = 262_144, now = clock(), open = { Fake(body = { starving }) })
        assertEquals("stall", r["end"])
        assertEquals(6000, r["bytes"])
    }

    @Test
    fun whereItStoppedIsOneWordAndNeverTheErrorsText() {
        fun end(e: Exception) = FlowProbe.measure("gh", "https://secret.example/x", 1024, clock()) { Fake(onConnect = { throw e }) }
        assertEquals("dns", end(UnknownHostException("secret.example"))["end"])
        assertEquals("timeout", end(SocketTimeoutException("connect timed out"))["end"])
        assertEquals("tls", end(SSLHandshakeException("handshake with secret.example"))["end"])
        assertEquals("connect", end(java.net.ConnectException("refused 10.1.2.3"))["end"])
        val r = end(SSLHandshakeException("handshake with secret.example at 10.1.2.3"))
        assertFalse(r.values.joinToString(" ").contains("secret"))
        assertFalse(r.values.joinToString(" ").contains("10.1.2.3"))
        assertEquals("http", FlowProbe.measure("gh", "https://example.invalid/x", 1024, clock()) { Fake(code = 404) }["end"])
        assertEquals("eof", FlowProbe.measure("pages", "https://example.invalid/x", 4096, clock()) { Fake(code = 200, body = { ByteArrayInputStream(ByteArray(900)) }) }["end"])
    }

    @Test
    fun aSmallAnswerIsTakenWholeOrNotAtAll() {
        val body = """{"version":"0.6.0-beta.36","build":59986}"""
        assertEquals(body, FlowProbe.small("https://example.invalid/x", 512) { Fake(code = 200, body = { ByteArrayInputStream(body.toByteArray()) }) })
        // Too long, not found, or cut off on the way: nothing.
        assertEquals(null, FlowProbe.small("https://example.invalid/x", 16) { Fake(code = 200, body = { ByteArrayInputStream(body.toByteArray()) }) })
        assertEquals(null, FlowProbe.small("https://example.invalid/x", 512) { Fake(code = 404, body = { ByteArrayInputStream(body.toByteArray()) }) })
        assertEquals(null, FlowProbe.small("https://example.invalid/x", 512) { Fake(onConnect = { throw SocketTimeoutException("x") }) })
    }
}

