package `in`.abhijithvijayan.opendash

import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertThrows
import org.junit.Test

/// The request that asks GitHub for the newest release carries nothing
/// about the rider or the scooter: three headers at most, no token, no
/// query, no version.
class SelfUpdateRequestTest {
    @Test
    fun exactlyTheThreeHeaders() {
        val r = SelfUpdate.latestRequest("owner/repo", "W/\"abc\"")
        assertEquals("GET", r.method)
        assertEquals("https://api.github.com/repos/owner/repo/releases/latest", r.url.toString())
        assertNull(r.url.query)
        assertEquals(setOf("User-Agent", "Accept", "If-None-Match"), r.headers.names())
        assertEquals("OpenDash", r.header("User-Agent"))
        assertEquals("application/vnd.github+json", r.header("Accept"))
        assertEquals("W/\"abc\"", r.header("If-None-Match"))
        assertNull(r.header("Authorization"))
        assertNull(r.body)
    }

    @Test
    fun withoutAnEtagOnlyTwo() {
        for (etag in listOf(null, "")) {
            val r = SelfUpdate.latestRequest("owner/repo", etag)
            assertEquals(setOf("User-Agent", "Accept"), r.headers.names())
        }
    }

    /// The beta channel's request lists the newest releases: the same
    /// headers, and a fixed page size as the only query.
    @Test
    fun theListHasOnlyAFixedPageSize() {
        val r = SelfUpdate.listRequest("owner/repo", "W/\"abc\"")
        assertEquals("GET", r.method)
        assertEquals("https://api.github.com/repos/owner/repo/releases?per_page=${SelfUpdate.LIST_SIZE}", r.url.toString())
        assertEquals(setOf("per_page"), r.url.queryParameterNames)
        assertEquals(setOf("User-Agent", "Accept", "If-None-Match"), r.headers.names())
        assertEquals("OpenDash", r.header("User-Agent"))
        assertNull(r.header("Authorization"))
        assertNull(r.body)
        assertEquals(setOf("User-Agent", "Accept"), SelfUpdate.listRequest("owner/repo", null).headers.names())
    }

    /// The project's mirror answers the same questions: the same request,
    /// only the base differs, and still nothing about the rider or the scooter.
    @Test
    fun theMirrorGetsTheSameRequest() {
        val mirror = "https://opendash-releases.abhijithvijayan.workers.dev/gh"
        val latest = SelfUpdate.latestRequest("owner/repo", "W/\"abc\"", mirror)
        assertEquals("$mirror/repos/owner/repo/releases/latest", latest.url.toString())
        assertNull(latest.url.query)
        assertEquals(setOf("User-Agent", "Accept", "If-None-Match"), latest.headers.names())
        assertEquals("OpenDash", latest.header("User-Agent"))
        assertNull(latest.header("Authorization"))
        assertNull(latest.body)
        val list = SelfUpdate.listRequest("owner/repo", null, "$mirror/")
        assertEquals("$mirror/repos/owner/repo/releases?per_page=${SelfUpdate.LIST_SIZE}", list.url.toString())
        assertEquals(setOf("per_page"), list.url.queryParameterNames)
        assertEquals(setOf("User-Agent", "Accept"), list.headers.names())
    }

    @Test
    fun onlyHttpsSources() {
        assertThrows(IllegalArgumentException::class.java) { SelfUpdate.latestRequest("owner/repo", null, "http://example.org") }
        assertEquals(0, SelfUpdate.check("owner/repo", null, base = "http://example.org")["status"])
    }
}
