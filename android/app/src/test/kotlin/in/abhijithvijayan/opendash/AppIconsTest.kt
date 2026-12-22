package `in`.abhijithvijayan.opendash

import org.junit.Assert.assertEquals
import org.junit.Test

class AppIconsTest {
    @Test fun `88 design px is 88 on the 1280 panel and 55 on the 800 panel`() {
        assertEquals(88, AppIcons.pixelsFor(88f, 1280))
        assertEquals(55, AppIcons.pixelsFor(88f, 800))
    }
}
