package `in`.abhijithvijayan.opendash.helper

import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test
import java.io.File

/// The helper's promises that live in its manifest.
class ManifestTest {
    private val manifest = File("src/main/AndroidManifest.xml").readText()
    private val app = File("../app/src/main/AndroidManifest.xml").readText()

    @Test
    fun noNetworkAndNoOverlayPermission() {
        assertFalse(manifest.contains("android.permission.INTERNET"))
        assertFalse(manifest.contains("SYSTEM_ALERT_WINDOW"))
    }

    @Test
    fun theLinkIsGuardedByASignaturePermissionBothAppsDeclare() {
        val declared = Regex("""<permission\s+android:name="${Regex.escape(HelperContract.PERMISSION)}"\s+android:protectionLevel="signature"""")
        assertTrue(declared.containsMatchIn(manifest))
        assertTrue(declared.containsMatchIn(app))
        assertTrue(Regex("""android:name="\.HelperLink"\s+android:exported="true"\s+android:permission="${Regex.escape(HelperContract.PERMISSION)}"""").containsMatchIn(manifest))
    }

    @Test
    fun theServiceReadsNoWindowContent() {
        assertTrue(File("src/main/res/xml/helper_service.xml").readText().contains("android:canRetrieveWindowContent=\"false\""))
    }

    /// A timeout keeps only the last window event within it: OpenDash's
    /// island window then hid the app it had just opened.
    @Test
    fun everyWindowEventArrives() {
        assertTrue(File("src/main/res/xml/helper_service.xml").readText().contains("android:notificationTimeout=\"0\""))
    }
}
