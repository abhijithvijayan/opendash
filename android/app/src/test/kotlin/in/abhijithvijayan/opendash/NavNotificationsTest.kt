package `in`.abhijithvijayan.opendash

import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class NavNotificationsTest {
    private val filter = NavFilter(setOf("com.google.android.apps.maps", "com.olaelectric.olaevnavigation"), setOf("navigation"))

    @Test fun `watched packages and the navigation category are relayed, nothing else`() {
        assertTrue(filter.watches("com.google.android.apps.maps", null))
        assertTrue(filter.watches("com.olaelectric.olaevnavigation", "service"))
        assertTrue(filter.watches("com.example.nav", "navigation"))
        assertFalse(filter.watches("com.whatsapp", "msg"))
        assertFalse(filter.watches(null, null))
        assertFalse(NavFilter(emptySet(), emptySet()).watches("com.google.android.apps.maps", "navigation"))
    }

    @Test fun `only the fields that are there, trimmed, with the icon facts`() {
        val icon = byteArrayOf(1, 2, 3)
        val m = navPayload(
            pkg = "com.google.android.apps.maps",
            key = "0|maps|1",
            category = "navigation",
            ongoing = true,
            postedAt = 10L,
            when_ = 9L,
            texts = mapOf("title" to " 300 m ", "text" to "Turn left", "subText" to "", "bigText" to null),
            icon = icon,
            iconKept = false,
            iconMono = true,
        )
        assertEquals("com.google.android.apps.maps", m["package"])
        assertEquals("0|maps|1", m["key"])
        assertEquals("navigation", m["category"])
        assertEquals(true, m["ongoing"])
        assertEquals("300 m", m["title"])
        assertEquals("Turn left", m["text"])
        assertFalse(m.containsKey("subText"))
        assertFalse(m.containsKey("bigText"))
        assertArrayEquals(icon, m["icon"] as ByteArray)
        assertNull(m["iconKept"])
        assertEquals(true, m["iconMono"])
        assertFalse(m.containsKey("views"))
    }

    @Test fun `an unchanged arrow is sent as kept, a custom layout's texts by view name`() {
        val m = navPayload(
            pkg = "com.olaelectric.olaevnavigation",
            key = "k",
            category = "service",
            ongoing = true,
            postedAt = 0L,
            when_ = 0L,
            texts = emptyMap(),
            icon = null,
            iconKept = true,
            iconMono = true,
            views = mapOf("notificationInstructionText" to "Turn left", "notificationDistanceText" to "200 m"),
        )
        assertFalse(m.containsKey("icon"))
        assertEquals(true, m["iconKept"])
        assertEquals(mapOf("notificationInstructionText" to "Turn left", "notificationDistanceText" to "200 m"), m["views"])
    }

    @Test fun `one colour on a clear ground is monochrome, a white arrow on a green disc is not`() {
        val clear = 0x00000000
        val white = 0xFFFFFFFF.toInt()
        val softWhite = 0x80FAFAFA.toInt()
        val green = 0xFF1E8E3E.toInt()
        assertTrue(isMonochrome(intArrayOf(clear, clear, white, softWhite, white, clear)))
        assertFalse(isMonochrome(intArrayOf(clear, green, white, green, green, clear)))
        assertFalse(isMonochrome(IntArray(20) { white }))
        assertFalse(isMonochrome(intArrayOf(clear, clear)))
        assertFalse(isMonochrome(IntArray(0)))
    }
}
