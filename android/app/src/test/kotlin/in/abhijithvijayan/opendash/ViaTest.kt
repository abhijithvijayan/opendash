package `in`.abhijithvijayan.opendash

import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test

class ViaTest {
    @Test
    fun noBaseIsTheProjectsOwnHost() {
        assertNull(Via.of(null, null))
        assertNull(Via.of("", null))
    }

    @Test
    fun onlyHttps() {
        assertNull(Via.of("http://mirror.example/gh", null))
        assertNull(Via.of("https://", null))
    }

    @Test
    fun trailingSlashGoesAndOnlyAWholePinIsKept() {
        assertEquals(Via("https://m.example/gh", null), Via.of("https://m.example/gh/", null))
        val pin = "AB".repeat(32)
        assertEquals(Via("https://203.0.113.5/gh", pin.lowercase()), Via.of("https://203.0.113.5/gh", pin))
        assertNull(Via.of("https://203.0.113.5/gh", "abc")!!.cert)
    }
}
