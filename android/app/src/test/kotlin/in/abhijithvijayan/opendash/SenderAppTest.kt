package `in`.abhijithvijayan.opendash

import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test

class SenderAppTest {
    private val auto = Any()
    private val play = Any()
    private val linked = mapOf<String, Any?>("android_auto" to auto, "carplay" to play)

    @Test
    fun aNamedMessageIsThatApps() {
        assertEquals("carplay", senderApp("carplay", auto, linked))
    }

    @Test
    fun anUnnamedMessageIsTheAppWithTheSameReplyChannel() {
        assertEquals("android_auto", senderApp(null, auto, linked))
        assertEquals("carplay", senderApp(null, play, linked))
    }

    @Test
    fun anUnnamedMessageFromAStrangerIsNobodys() {
        assertNull(senderApp(null, Any(), linked))
        assertNull(senderApp(null, null, linked))
    }
}
