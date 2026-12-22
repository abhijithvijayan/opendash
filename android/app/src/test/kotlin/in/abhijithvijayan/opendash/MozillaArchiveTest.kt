package `in`.abhijithvijayan.opendash

import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test

class MozillaArchiveTest {
    private val listing = """
        <tr><td>Dir</td><td><a href="/pub/focus/">..</a></td></tr>
        <tr><td>Dir</td><td><a href="/pub/focus/releases/117.0.1/">117.0.1/</a></td></tr>
        <tr><td>Dir</td><td><a href="/pub/focus/releases/162.0/">162.0/</a></td></tr>
        <tr><td>Dir</td><td><a href="/pub/focus/releases/162.0b3/">162.0b3/</a></td></tr>
        <tr><td>Dir</td><td><a href="/pub/focus/releases/161.0.1/">161.0.1/</a></td></tr>
        <tr><td>Dir</td><td><a href="/pub/focus/releases/99.0/">99.0/</a></td></tr>
        <tr><td>Dir</td><td><a href="/pub/fenix/releases/170.0/">170.0/</a></td></tr>
        <tr><td>Dir</td><td><a href="/pub/focus/releases/latest/">latest/</a></td></tr>
    """

    @Test fun `only the archive's releases page is one`() {
        assertEquals("focus", MozillaArchive.product("https://archive.mozilla.org/pub/focus/releases/"))
        assertEquals("focus", MozillaArchive.product("https://archive.mozilla.org/pub/focus/releases"))
        assertNull(MozillaArchive.product("https://archive.mozilla.org/pub/focus/candidates/"))
        assertNull(MozillaArchive.product("http://archive.mozilla.org/pub/focus/releases/"))
        assertNull(MozillaArchive.product("https://github.com/a/b/releases"))
    }

    @Test fun `release versions, newest first by number, betas and other products left out`() {
        assertEquals(listOf("162.0", "161.0.1", "117.0.1", "99.0"), MozillaArchive.versions(listing, "focus"))
    }

    @Test fun `the APK for a version is the one the catalogue's pattern names, at the archive's own path`() {
        val name = MozillaArchive.asset("focus", "162.0", "focus-.*\\.multi\\.android-arm64-v8a\\.apk")
        assertEquals("focus-162.0.multi.android-arm64-v8a.apk", name)
        assertEquals(
            "https://archive.mozilla.org/pub/focus/releases/162.0/android/focus-162.0-android-arm64-v8a/focus-162.0.multi.android-arm64-v8a.apk",
            MozillaArchive.url("focus", "162.0", name!!),
        )
        assertEquals("focus-162.0.multi.android-armeabi-v7a.apk", MozillaArchive.asset("focus", "162.0", "focus-.*\\.multi\\.android-armeabi-v7a\\.apk"))
        assertNull(MozillaArchive.asset("focus", "162.0", "brave\\.apk"))
    }
}
