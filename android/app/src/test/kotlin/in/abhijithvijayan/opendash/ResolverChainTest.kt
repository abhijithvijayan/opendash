package `in`.abhijithvijayan.opendash

import java.net.InetAddress
import java.net.UnknownHostException
import okhttp3.Dns
import org.junit.Assert.assertEquals
import org.junit.Assert.fail
import org.junit.Test

class ResolverChainTest {
    private var clock = 0L
    private val asked = mutableListOf<String>()
    private val logs = mutableListOf<Map<String, Any?>>()
    private val a = listOf(InetAddress.getByName("20.207.73.85"))
    private val b = listOf(InetAddress.getByName("4.186.157.192"))

    private fun dns(name: String, answer: () -> List<InetAddress>, costMs: Long = 0) = name to object : Dns {
        override fun lookup(hostname: String): List<InetAddress> {
            asked += name
            clock += costMs
            return answer()
        }
    }

    private val down: () -> List<InetAddress> = { throw UnknownHostException("blocked") }

    private fun chain(vararg r: Pair<String, Dns>, system: Pair<String, Dns> = dns("network", down), budget: Long = 12_000, systemFirst: Boolean = false) =
        ResolverChain(r.toList(), system.second, systemFirst = { systemFirst }, now = { clock }, budgetMs = budget, log = { logs += it })

    @Test
    fun theFirstResolverThatAnswersIsUsedAndAskedFirstNextTime() {
        val c = chain(dns("cloudflare", down), dns("google", { a }), dns("quad9", { b }))
        assertEquals(a, c.lookup("api.github.com"))
        assertEquals(listOf("cloudflare", "google"), asked)
        assertEquals(listOf("cloudflare"), logs.single()["failed"])
        asked.clear()
        clock += ResolverChain.SKIP_FOR_MS + 1
        c.lookup("github.com")
        assertEquals("the one that answered goes first", listOf("google"), asked)
    }

    @Test
    fun aFailedResolverIsSkippedForAMinute() {
        var google = down
        val c = chain(dns("cloudflare", down), dns("google", { google() }), system = dns("network", { b }))
        assertEquals(b, c.lookup("x"))
        asked.clear()
        google = { a }
        assertEquals("both skipped: straight to the network", b, c.lookup("x"))
        assertEquals(listOf("network"), asked)
        clock += ResolverChain.SKIP_FOR_MS + 1
        asked.clear()
        assertEquals(a, c.lookup("x"))
    }

    @Test
    fun resolversShareABudgetThenTheNetworkIsAsked() {
        val c = chain(
            dns("cloudflare", down, costMs = 5_000), dns("google", down, costMs = 5_000),
            dns("quad9", down, costMs = 5_000), dns("adguard", { a }),
            system = dns("network", { b }), budget = 12_000,
        )
        assertEquals(b, c.lookup("x"))
        assertEquals(listOf("cloudflare", "google", "quad9", "network"), asked)
    }

    @Test
    fun whenEverythingFailsTheLastAddressesOfThisRunAreUsed() {
        var answer: () -> List<InetAddress> = { a }
        val c = chain(dns("cloudflare", { answer() }))
        c.lookup("api.github.com")
        answer = down
        clock += ResolverChain.SKIP_FOR_MS + 1
        assertEquals(a, c.lookup("api.github.com"))
        assertEquals("kept", logs.last()["via"])
        try {
            c.lookup("never.seen")
            fail()
        } catch (e: UnknownHostException) {
        }
    }

    @Test
    fun anEmptyAnswerCountsAsAFailure() {
        val c = chain(dns("cloudflare", { emptyList() }), dns("google", { a }))
        assertEquals(a, c.lookup("x"))
    }

    @Test
    fun onWifiTheNetworksDnsGoesFirstAndTheResolversAfterIt() {
        var network: () -> List<InetAddress> = { b }
        val c = chain(dns("cloudflare", { a }), system = dns("network", { network() }), systemFirst = true)
        assertEquals(b, c.lookup("x"))
        assertEquals(listOf("network"), asked)
        asked.clear()
        network = down
        assertEquals(a, c.lookup("x"))
        assertEquals("the network is not asked twice", listOf("network", "cloudflare"), asked)
    }
}
