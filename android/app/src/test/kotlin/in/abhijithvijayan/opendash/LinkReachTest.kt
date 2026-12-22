package `in`.abhijithvijayan.opendash

import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test

class LinkReachTest {
    @Test
    fun anEngineThatSaysHowAndWhereIsTakenAtItsWord() {
        assertEquals("wifi", LinkReach.of("up", "udp 162.159.198.1:443 on wifi", mobileOnly = true))
        assertEquals("m-udp", LinkReach.of("up", "udp 162.159.198.1:443 on mobile", mobileOnly = false))
        assertEquals("m-port", LinkReach.of("up", "udp 162.159.198.1:4443 on mobile", mobileOnly = false))
        assertEquals("m-udp", LinkReach.of("up", "udp [2606:4700:103::2]:443 on mobile", mobileOnly = false))
        assertEquals("m-tcp", LinkReach.of("up", "tcp 162.159.198.2:443 on mobile", mobileOnly = false))
        assertEquals("wifi", LinkReach.of("up", "tcp 162.159.198.2:443 on other", mobileOnly = true))
    }

    @Test
    fun anOlderEngineSaysNothingSoWhatThisAppSeesDecides() {
        assertEquals("wifi", LinkReach.of("up", "", mobileOnly = false))
        assertEquals("m-up", LinkReach.of("up", "", mobileOnly = true))
        assertEquals("m-fail", LinkReach.of("down", "no edge reachable (162.159.198.1:443: quic: timeout)", mobileOnly = true))
        assertNull(LinkReach.of("down", "no edge reachable (162.159.198.1:443: quic: timeout)", mobileOnly = false))
    }

    @Test
    fun onlyNoEdgeOnMobileDataIsAFailureThere() {
        assertEquals("m-fail", LinkReach.of("down", "mobile: no edge reachable (udp: quic timeout x3; tcp: tcp timeout x1)", mobileOnly = false))
        assertNull(LinkReach.of("down", "wifi: no edge reachable (udp: quic timeout x3)", mobileOnly = true))
        // A link that was up and dropped is not "could not connect".
        assertNull(LinkReach.of("down", "mobile: connection lost: timeout", mobileOnly = true))
        assertNull(LinkReach.of("identity", "cache", mobileOnly = true))
        assertNull(LinkReach.of("retry", "network changed: mobile", mobileOnly = true))
    }

    @Test
    fun itOnlyMovesForward() {
        assertEquals("wifi", LinkReach.further("", "wifi"))
        assertEquals("m-fail", LinkReach.further("wifi", "m-fail"))
        assertEquals("m-tcp", LinkReach.further("m-fail", "m-tcp"))
        assertEquals("m-tcp", LinkReach.further("m-tcp", "m-fail"))
        assertEquals("m-tcp", LinkReach.further("m-tcp", "wifi"))
        // The first way it connected on mobile data stands for the week.
        assertEquals("m-tcp", LinkReach.further("m-tcp", "m-udp"))
        assertEquals("m-fail", LinkReach.further("m-fail", "wifi"))
    }

    private fun run(vararg events: Triple<Long, String, String>, readAt: Long? = null): String {
        var k = LinkReach.Kept()
        for ((at, event, detail) in events) k = LinkReach.step(k, event, detail, mobileOnly = false, now = at)
        return (if (readAt != null) LinkReach.settle(k, readAt) else k).reach
    }

    @Test
    fun aConnectionOnMobileDataCountsOnlyOnceItHasHeld() {
        val up = Triple(0L, "up", "tcp 162.159.198.2:443 on mobile")
        // Just up: not yet.
        assertEquals("", run(up, readAt = 30_000))
        // Still up two minutes on: it held.
        assertEquals("m-tcp", run(up, readAt = LinkReach.HOLD_MS))
        // Lost 37 s later, as on the scooter: it never held, a failure on mobile data.
        assertEquals("m-fail", run(up, Triple(37_000L, "down", "mobile: edge read: http2: client connection lost"), readAt = 600_000))
        // Lost after it had held: it stands.
        assertEquals("m-tcp", run(up, Triple(300_000L, "down", "mobile: connection lost: timeout")))
    }

    @Test
    fun wifiThenAFailedTrialThenOneThatHolds() {
        assertEquals(
            "m-udp",
            run(
                Triple(0L, "up", "udp 162.159.198.1:443 on wifi"),
                Triple(10_000L, "down", "mobile: connection lost: timeout"),
                Triple(60_000L, "up", "tcp 162.159.198.2:443 on mobile"),
                Triple(90_000L, "down", "mobile: edge read: http2: client connection lost"),
                Triple(200_000L, "up", "udp 162.159.198.1:443 on mobile"),
                readAt = 400_000,
            ),
        )
        // A link that was only ever on Wi-Fi and dropped when it went is not a failure on mobile data.
        assertEquals("wifi", run(Triple(0L, "up", "udp 162.159.198.1:443 on wifi"), Triple(10_000L, "down", "mobile: connection lost: timeout")))
    }

    @Test
    fun aTunnelStartedAgainForANewNetworkEndsTheTrialWithNoVerdict() {
        // Up on mobile data for 20 s, then Wi-Fi came back: neither held nor failed.
        assertEquals(
            "wifi",
            run(
                Triple(0L, "up", "udp 162.159.198.1:443 on wifi"),
                Triple(60_000L, "up", "tcp 162.159.198.2:443 on mobile"),
                Triple(80_000L, "retry", "network changed: wifi"),
                Triple(82_000L, "up", "udp 162.159.198.1:443 on wifi"),
                readAt = 900_000,
            ),
        )
    }
}

