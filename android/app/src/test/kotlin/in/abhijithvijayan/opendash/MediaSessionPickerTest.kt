package `in`.abhijithvijayan.opendash

import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test

class MediaSessionPickerTest {
    private val ownPackage = "in.abhijithvijayan.opendash"
    private val bluetoothPackage = "com.android.bluetooth"

    @Test fun `a playing app on the scooter wins over paused projection and Bluetooth sessions`() {
        val sessions = listOf(
            MediaSessionCandidate("com.android.bluetooth", playing = false, hasMetadata = true),
            MediaSessionCandidate("com.andrerinas.headunitrevived", playing = false, hasMetadata = true),
            MediaSessionCandidate("com.meld.app", playing = true, hasMetadata = true),
        )

        assertEquals(2, pickMediaSessionIndex(sessions, ownPackage, bluetoothPackage))
    }

    @Test fun `OpenDash and Bluetooth sessions are excluded from local app selection`() {
        val sessions = listOf(
            MediaSessionCandidate(ownPackage, playing = true, hasMetadata = true),
            MediaSessionCandidate(bluetoothPackage, playing = true, hasMetadata = true),
        )

        assertNull(pickMediaSessionIndex(sessions, ownPackage, bluetoothPackage))
    }

    @Test fun `a paused app session with metadata remains available when nothing is playing`() {
        val sessions = listOf(
            MediaSessionCandidate("com.example.idle", playing = false, hasMetadata = false),
            MediaSessionCandidate("com.meld.app", playing = false, hasMetadata = true),
        )

        assertEquals(1, pickMediaSessionIndex(sessions, ownPackage, bluetoothPackage))
    }
}
