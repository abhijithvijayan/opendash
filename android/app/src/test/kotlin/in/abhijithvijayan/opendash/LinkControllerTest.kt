package `in`.abhijithvijayan.opendash

import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test

private class FakeTransport : LinkTransport {
    val log = mutableListOf<String>()
    override fun start(config: LinkConfig) { log.add("start:${config.rotationId}") }
    override fun stop() { log.add("stop") }
}

private fun cfg(endpoints: List<String> = listOf("a.example")) =
    LinkConfig(rotationId = "cfg-7", endpoints = endpoints)

class LinkControllerTest {
    @Test fun `enable starts the transport and goes connecting`() {
        val t = FakeTransport()
        val c = LinkController(t, now = { 0 })
        c.enable(cfg())
        assertEquals(LinkState.Connecting, c.state)
        assertEquals(listOf("start:cfg-7"), t.log)
    }

    @Test fun `onUp marks the link up`() {
        val t = FakeTransport()
        val c = LinkController(t, now = { 0 })
        c.enable(cfg())
        c.onUp()
        assertEquals(LinkState.Up, c.state)
    }

    @Test fun `a usable config already up is not started again`() {
        val t = FakeTransport()
        val c = LinkController(t, now = { 0 })
        c.enable(cfg()); c.onUp()
        c.enable(cfg()) // still wanted, already up
        assertEquals(1, t.log.count { it.startsWith("start") })
    }

    @Test fun `a drop backs off, then tick retries only after the window`() {
        var t = 1000L
        val tr = FakeTransport()
        val c = LinkController(tr, baseBackoffMs = 30_000L, now = { t })
        c.enable(cfg()); c.onUp()
        c.onDown()
        assertEquals(LinkState.Backoff, c.state)
        t = 1000L + 29_000L
        c.tick()
        assertEquals("no retry before the window", LinkState.Backoff, c.state)
        t = 1000L + 30_000L
        c.tick()
        assertEquals(LinkState.Connecting, c.state)
        assertEquals(2, tr.log.count { it.startsWith("start") })
    }

    @Test fun `backoff grows exponentially and caps`() {
        val c = LinkController(FakeTransport(), baseBackoffMs = 30_000L, maxBackoffMs = 30L * 60_000L, now = { 0 })
        assertEquals(0L, c.backoffMs(0))
        assertEquals(30_000L, c.backoffMs(1))
        assertEquals(60_000L, c.backoffMs(2))
        assertEquals(120_000L, c.backoffMs(3))
        assertEquals(30L * 60_000L, c.backoffMs(20))
        assertEquals(30L * 60_000L, c.backoffMs(1000))
    }

    @Test fun `disable stops the transport and goes off`() {
        val t = FakeTransport()
        val c = LinkController(t, now = { 0 })
        c.enable(cfg()); c.onUp()
        c.disable()
        assertEquals(LinkState.Off, c.state)
        assertTrue(t.log.contains("stop"))
    }

    @Test fun `an empty-endpoints config is the kill switch`() {
        val t = FakeTransport()
        val c = LinkController(t, now = { 0 })
        c.enable(cfg()); c.onUp()
        c.enable(cfg(endpoints = emptyList())) // kill switch
        assertEquals(LinkState.Off, c.state)
        assertTrue(t.log.contains("stop"))
    }

    @Test fun `a drop after disable does not reconnect`() {
        val t = FakeTransport()
        val c = LinkController(t, now = { 0 })
        c.enable(cfg())
        c.disable()
        c.onDown()
        assertEquals(LinkState.Off, c.state)
    }
}
