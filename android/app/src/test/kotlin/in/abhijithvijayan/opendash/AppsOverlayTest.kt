package `in`.abhijithvijayan.opendash

import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class AppsOverlayTest {
    @Test fun `our page is in front when the usage log says so or says nothing`() {
        assertTrue(ownPageInFront("com.android.settings", "com.android.settings"))
        assertTrue(ownPageInFront("com.android.packageinstaller", null))
        assertTrue(ownPageInFront("com.android.packageinstaller", ""))
    }

    @Test fun `an app opened from App info is in front of the page left in our task`() =
        assertFalse(ownPageInFront("com.android.settings", "in.abhijithvijayan.opendash.companion"))
}
