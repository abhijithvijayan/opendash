package `in`.abhijithvijayan.opendash

import java.io.IOException
import java.net.InetAddress
import java.net.UnknownHostException
import java.net.Socket
import javax.net.ssl.ExtendedSSLSession
import javax.net.ssl.SNIHostName
import javax.net.ssl.SSLException
import javax.net.ssl.SSLSocket
import javax.net.ssl.SSLSocketFactory
import okhttp3.OkHttpClient
import okhttp3.Request
import okhttp3.mockwebserver.MockResponse
import okhttp3.mockwebserver.MockWebServer
import okhttp3.tls.HandshakeCertificates
import okhttp3.tls.HeldCertificate
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Assert.fail
import org.junit.Test

class DirectTlsTest {
    private val root = HeldCertificate.Builder().certificateAuthority(0).build()
    private val trust = HandshakeCertificates.Builder().addTrustedCertificate(root.certificate).build()

    /// Trusts the test root: what the direct path uses.
    private val trusting = OkHttpClient.Builder().sslSocketFactory(trust.sslSocketFactory(), trust.trustManager).build()

    private val logs = mutableListOf<Map<String, Any?>>()
    private var clock = 0L
    private val loopback = listOf(InetAddress.getByName("127.0.0.1"))
    private val servers = mutableListOf<MockWebServer>()

    @After
    fun stop() = servers.forEach { it.shutdown() }

    /// The server names each handshake asked for, as the server saw them.
    private val sni = java.util.Collections.synchronizedList(mutableListOf<List<String>>())

    private fun recording(f: SSLSocketFactory) = object : SSLSocketFactory() {
        override fun getDefaultCipherSuites(): Array<String> = f.defaultCipherSuites
        override fun getSupportedCipherSuites(): Array<String> = f.supportedCipherSuites
        private fun watch(s: Socket): Socket = s.also {
            (it as SSLSocket).addHandshakeCompletedListener { e ->
                sni += (e.session as ExtendedSSLSession).requestedServerNames.map { n -> (n as SNIHostName).asciiName }
            }
        }
        override fun createSocket(s: Socket, host: String?, port: Int, autoClose: Boolean) = watch(f.createSocket(s, host, port, autoClose))
        override fun createSocket(host: String, port: Int) = watch(f.createSocket(host, port))
        override fun createSocket(host: String, port: Int, local: InetAddress, localPort: Int) = watch(f.createSocket(host, port, local, localPort))
        override fun createSocket(host: InetAddress, port: Int) = watch(f.createSocket(host, port))
        override fun createSocket(host: InetAddress, port: Int, local: InetAddress, localPort: Int) = watch(f.createSocket(host, port, local, localPort))
    }

    private fun server(vararg names: String): MockWebServer {
        val cert = HeldCertificate.Builder().signedBy(root).apply { names.forEach { addSubjectAlternativeName(it) } }.build()
        val s = MockWebServer()
        s.useHttps(recording(HandshakeCertificates.Builder().heldCertificate(cert).build().sslSocketFactory()), false)
        // The probe (HEAD /) is answered apart from what a test queues.
        val queue = java.util.concurrent.LinkedBlockingQueue<MockResponse>()
        queues[s] = queue
        s.dispatcher = object : okhttp3.mockwebserver.Dispatcher() {
            override fun dispatch(request: okhttp3.mockwebserver.RecordedRequest) =
                if (request.method == "HEAD") MockResponse() else queue.poll() ?: MockResponse().setResponseCode(500)
        }
        s.start()
        servers += s
        return s
    }

    private val queues = HashMap<MockWebServer, java.util.concurrent.LinkedBlockingQueue<MockResponse>>()
    private fun answers(s: MockWebServer) = queues[s]!!

    /// The next request that was not a probe.
    private fun taken(s: MockWebServer): okhttp3.mockwebserver.RecordedRequest {
        while (true) s.takeRequest().let { if (it.method != "HEAD") return it }
    }

    private val dead = listOf(InetAddress.getByName("192.0.2.1"))
    private val picks = mutableListOf<Map<String, Any?>>()

    private fun direct(vararg sources: Pair<String, (String) -> List<InetAddress>>, first: Boolean = false) =
        DirectTls(trusting, sources.toList(), directFirst = { first }, now = { clock }, log = { logs += it }, picked = { picks += it }, probeMs = 300, graceMs = 100)

    private fun through(d: DirectTls) = OkHttpClient.Builder().dns(object : okhttp3.Dns { override fun lookup(hostname: String) = loopback }).addInterceptor(d).build()

    /// The normal path does not trust the test root, so its handshake fails
    /// as the scooter's stalls: an SSLException, which counts as stalled.
    private fun client(resolve: (String) -> List<InetAddress> = { loopback }): OkHttpClient {
        val direct = direct("test" to resolve)
        return OkHttpClient.Builder().dns(object : okhttp3.Dns { override fun lookup(hostname: String) = resolve(hostname) }).addInterceptor(direct).build()
    }

    private fun get(c: OkHttpClient, url: String) = c.newCall(Request.Builder().url(url).build()).execute()

    @Test
    fun aStalledGithubRequestIsMadeAgainByAddressWithTheNameOnlyInTheHostHeader() {
        val s = server("api.github.com")
        answers(s).add(MockResponse().setBody("{\"tag_name\":\"v0.6.0\"}"))
        val c = client()
        get(c, "https://api.github.com:${s.port}/repos/x/y/releases/latest").use {
            assertEquals(200, it.code)
            assertEquals("{\"tag_name\":\"v0.6.0\"}", it.body!!.string())
        }
        val r = taken(s)
        assertEquals("api.github.com:${s.port}", r.getHeader("Host"))
        assertEquals("/repos/x/y/releases/latest", r.path)
        assertTrue("no SNI was sent", sni.isNotEmpty() && sni.all { it.isEmpty() })
        assertEquals(true, logs.single()["ok"])
    }

    @Test
    fun aHostThatAnsweredSoIsAskedThatWayFirstForHalfAnHour() {
        val s = server("api.github.com")
        repeat(3) { answers(s).add(MockResponse().setBody("ok")) }
        val c = client()
        val url = "https://api.github.com:${s.port}/a"
        get(c, url).close()
        assertEquals(1, logs.size)
        get(c, url).close()
        assertEquals("asked directly first: nothing failed, nothing logged", 1, logs.size)
        clock += DirectTls.PREFER_FOR_MS + 1
        get(c, url).close()
        assertEquals("after half an hour the normal path is tried again first", 2, logs.size)
    }

    @Test
    fun aCertificateForAnotherNameIsRefusedAndTheFirstErrorStands() {
        val s = server("evil.example")
        answers(s).add(MockResponse().setBody("x"))
        try {
            get(client(), "https://api.github.com:${s.port}/a").close()
            fail("an impostor's certificate was accepted")
        } catch (e: SSLException) {
        }
        assertEquals(false, logs.single()["ok"])
    }

    @Test
    fun redirectsAreFollowedHereEachHopByAddress() {
        val s = server("github.com", "release-assets.githubusercontent.com")
        answers(s).add(MockResponse().setResponseCode(302).setHeader("Location", "https://release-assets.githubusercontent.com:${s.port}/file?t=1"))
        answers(s).add(MockResponse().setBody("APK"))
        get(client(), "https://github.com:${s.port}/o/r/releases/download/v1/a.apk").use {
            assertEquals("APK", it.body!!.string())
        }
        assertEquals("github.com:${s.port}", taken(s).getHeader("Host"))
        val hop = taken(s)
        assertEquals("release-assets.githubusercontent.com:${s.port}", hop.getHeader("Host"))
        assertEquals("/file?t=1", hop.path)
    }

    @Test
    fun otherHostsAndOtherFailuresAreLeftAlone() {
        val s = server("example.com")
        try {
            get(client(), "https://example.com:${s.port}/").close()
            fail()
        } catch (e: SSLException) {
        }
        try {
            get(client { throw UnknownHostException(it) }, "https://api.github.com/").close()
            fail()
        } catch (e: UnknownHostException) {
        }
        assertTrue(logs.isEmpty())
        assertEquals(0, s.requestCount)
    }

    @Test
    fun eligibleHostsAreGithubsOwn() {
        for (h in listOf("github.com", "api.github.com", "release-assets.githubusercontent.com", "abhijithvijayan.github.io")) assertTrue(h, DirectTls.eligible(h))
        for (h in listOf("opendash-releases.abhijithvijayan.workers.dev", "notgithub.com", "github.com.evil.example", "example.com")) assertFalse(h, DirectTls.eligible(h))
        assertTrue(DirectTls.stalled(java.net.SocketTimeoutException()))
        assertFalse(DirectTls.stalled(IOException("canceled")))
    }

    @Test
    fun onMobileDataGithubGoesByAddressFirstAndByNameIfThatFails() {
        val s = server("api.github.com")
        repeat(3) { answers(s).add(MockResponse().setBody("ok")) }
        val url = "https://api.github.com:${s.port}/a"
        // Asked by address first: nothing failed, nothing logged, and no SNI.
        val c = through(direct("test" to { loopback }, first = true))
        get(c, url).use { assertEquals("ok", it.body!!.string()) }
        assertTrue(logs.isEmpty())
        assertTrue(sni.isNotEmpty() && sni.all { it.isEmpty() })

        // By address fails (nothing answers there): by name, and by address
        // is not tried first again for half an hour.
        val nowhere = listOf(InetAddress.getByName("127.0.0.1"))
        var directAddress = listOf(InetAddress.getByName("192.0.2.1"))
        val failing = direct("test" to { directAddress }, first = true)
        val c2 = trusting.newBuilder().dns(object : okhttp3.Dns { override fun lookup(hostname: String) = nowhere })
            .connectTimeout(300, java.util.concurrent.TimeUnit.MILLISECONDS).addInterceptor(failing).build()
        get(c2, url).use { assertEquals("ok", it.body!!.string()) }
        assertEquals(true, logs.single()["first"])
        assertEquals("the address was found and did not answer", "probe", logs.single()["stage"])
        assertTrue(logs.single().containsKey("took_ms") && logs.single().containsKey("lookup_ms"))
        get(c2, url).close()
        assertEquals("not tried by address again", 1, logs.size)
    }

    @Test
    fun ofTwoSourcesTheOneWhoseAddressAnswersIsUsed() {
        // The scooter's mobile data, 2026-12-07: by address worked with one
        // source's address and timed out with the other's.
        val s = server("api.github.com")
        answers(s).add(MockResponse().setBody("ok"))
        val c = through(direct("network" to { dead }, "doh" to { loopback }, first = true))
        get(c, "https://api.github.com:${s.port}/a").use { assertEquals("ok", it.body!!.string()) }
        assertTrue(logs.isEmpty())
        assertEquals("doh", picks.single()["source"])
        assertEquals(2, picks.single()["candidates"])
    }

    @Test
    fun aSourceThatAnswersLateIsStillAskedWhenTheFirstOnesAddressIsDead() {
        val s = server("api.github.com")
        answers(s).add(MockResponse().setBody("ok"))
        val late: (String) -> List<InetAddress> = { Thread.sleep(600); loopback }
        val c = through(direct("network" to { dead }, "doh" to late, first = true))
        get(c, "https://api.github.com:${s.port}/a").use { assertEquals("ok", it.body!!.string()) }
        assertEquals("doh", picks.single()["source"])
    }

    @Test
    fun oneSourceFailingLeavesTheOther() {
        val s = server("api.github.com")
        answers(s).add(MockResponse().setBody("ok"))
        val c = through(direct("network" to { throw UnknownHostException(it) }, "doh" to { loopback }, first = true))
        get(c, "https://api.github.com:${s.port}/a").use { assertEquals("ok", it.body!!.string()) }
        assertEquals("doh", picks.single()["source"])
    }

    @Test
    fun anAddressThatAnsweredIsUsedAgainWithoutAskingForHalfAnHour() {
        val s = server("api.github.com")
        repeat(3) { answers(s).add(MockResponse().setBody("ok")) }
        var asked = 0
        val c = through(direct("test" to { asked++; loopback }, first = true))
        val url = "https://api.github.com:${s.port}/a"
        get(c, url).close()
        get(c, url).close()
        assertEquals(1, asked)
        assertEquals(1, picks.size)
        clock += DirectTls.PREFER_FOR_MS + 1
        get(c, url).close()
        assertEquals(2, asked)
    }
}
