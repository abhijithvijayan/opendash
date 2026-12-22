package `in`.abhijithvijayan.opendash

import org.junit.Assert.assertEquals
import org.junit.Test
import java.io.IOException
import java.io.InterruptedIOException
import java.net.SocketTimeoutException
import java.net.UnknownHostException

class FetchFailureTest {
    @Test fun `GitHub's API at its hourly limit is rate_limited, 403 or 429`() {
        assertEquals("rate_limited", FetchFailure.reason(HttpStatusException(403, api = true, "api.github.com"), online = true))
        assertEquals("rate_limited", FetchFailure.reason(HttpStatusException(429, api = true, "codeberg.org"), online = true))
    }

    @Test fun `a 403 on the download itself is only its code`() {
        assertEquals("http_403", FetchFailure.reason(HttpStatusException(403, api = false, "objects.githubusercontent.com"), online = true))
    }

    @Test fun `a 404 or a release without an APK is not_found`() {
        assertEquals("not_found", FetchFailure.reason(HttpStatusException(404, api = false, "github.com"), online = true))
        assertEquals("not_found", FetchFailure.reason(NoDownloadException("no APK in release 1.0"), online = true))
    }

    @Test fun `any other answer carries its code, online or not`() {
        assertEquals("http_502", FetchFailure.reason(HttpStatusException(502, api = true, "api.github.com"), online = false))
    }

    @Test fun `a full disk is no_space`() {
        assertEquals("no_space", FetchFailure.reason(IOException("write failed: ENOSPC (No space left on device)"), online = true))
        assertEquals("no_space", FetchFailure.reason(RuntimeException(IOException("No space left on device")), online = true))
    }

    @Test fun `without a validated network it is offline, whatever broke`() {
        assertEquals("offline", FetchFailure.reason(UnknownHostException("api.github.com"), online = false))
        assertEquals("offline", FetchFailure.reason(SocketTimeoutException("timeout"), online = false))
    }

    @Test fun `a connect, read or call timeout is timeout`() {
        assertEquals("timeout", FetchFailure.reason(SocketTimeoutException("connect timed out"), online = true))
        assertEquals("timeout", FetchFailure.reason(InterruptedIOException("timeout"), online = true))
    }

    @Test fun `anything else is other`() {
        assertEquals("other", FetchFailure.reason(UnknownHostException("api.github.com"), online = true))
        assertEquals("other", FetchFailure.reason(IllegalStateException("not an APK"), online = true))
    }
}
