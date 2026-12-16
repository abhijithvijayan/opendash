package `in`.abhijithvijayan.opendash

import java.util.concurrent.TimeUnit
import okhttp3.OkHttpClient
import okhttp3.Request
import okhttp3.mockwebserver.MockResponse
import okhttp3.mockwebserver.MockWebServer
import okhttp3.mockwebserver.SocketPolicy
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test

class FetchTraceTest {
    private fun ask(answer: MockResponse): FetchTrace {
        val trace = FetchTrace()
        MockWebServer().use { server ->
            server.enqueue(answer)
            server.start()
            val client = trace.on(OkHttpClient.Builder().readTimeout(400, TimeUnit.MILLISECONDS).build())
            try {
                client.newCall(Request.Builder().url(server.url("/")).build()).execute().use { trace.text(it) }
            } catch (_: java.io.IOException) {
            }
        }
        return trace
    }

    @Test fun aWholeAnswer() {
        val t = ask(MockResponse().setBody("x".repeat(40_000)))
        assertEquals("done", t.stage)
        assertEquals(40_000L, t.bytes)
    }

    @Test fun nothingComesBack() {
        val t = ask(MockResponse().setSocketPolicy(SocketPolicy.NO_RESPONSE))
        assertEquals("sent", t.stage)
        assertEquals(0L, t.bytes)
        assertTrue((t.facts()["took_ms"] as Long) >= 300)
    }

    /// What the scooter's mobile data is thought to do to a large answer.
    @Test fun cutOffPartWay() {
        val t = ask(MockResponse().setBody("x".repeat(40_000)).throttleBody(8_192, 2, TimeUnit.SECONDS))
        assertEquals("body", t.stage)
        assertTrue("${t.bytes}", t.bytes in 1 until 40_000)
    }
}
