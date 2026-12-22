package `in`.abhijithvijayan.opendash.hhmis

import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test

class AccessRevokeTest {
    @Test
    fun `the profile service's time fence ending revokes, a changed or deleted one restores`() {
        assertEquals(true, HhmisService.accessRevoke("com.olaelectric.profilemanagerservice.USER_TIMER_UP"))
        assertEquals(false, HhmisService.accessRevoke("com.olaelectric.profilemanagerservice.USER_TIMER_UPDATE"))
        assertEquals(false, HhmisService.accessRevoke("com.olaelectric.profilemanagerservice.USER_TIMER_DELETE"))
        assertNull(HhmisService.accessRevoke("com.olaelectric.profilemanagerservice.USER_UNLOCK"))
        assertNull(HhmisService.accessRevoke(null))
    }
}
