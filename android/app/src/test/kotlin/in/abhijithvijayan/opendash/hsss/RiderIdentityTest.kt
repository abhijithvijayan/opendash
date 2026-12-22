package `in`.abhijithvijayan.opendash.hsss

import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class RiderIdentityTest {
    /// `UserProfileData` as HPMS 4.6.13, 5.0.0 and 7.1.9 all write it up to
    /// `profileType`: 7 strings, 25 ints, 8 strings, 7 ints.
    private fun profile(utm: String?, uda: String?, type: String?, name: String? = "name"): HpmsCalls.Fields {
        val values = mutableListOf<Any?>(utm, uda, name, null, null, null, null)
        repeat(25) { values.add(it) }
        repeat(8) { values.add("widget") }
        repeat(7) { values.add(0) }
        values.add(type)
        values.add(7)
        val it = values.iterator()
        return object : HpmsCalls.Fields {
            override fun string() = it.next() as String?
            override fun int() = it.next() as Int
        }
    }

    @Test
    fun `the rider is known by a digest of HPMS's current-user id, and the profile type is read where it is`() {
        val r = HpmsCalls.riderOf(1, profile("utm-1", "uda-1", "SECONDARY"))!!
        assertEquals(HpmsCalls.riderKey("uda-1"), r.key)
        assertEquals("SECONDARY", r.type)
        assertTrue(r.key!!.matches(Regex("[0-9a-f]{16}")))
    }

    @Test
    fun `the id itself never comes out, and two riders never share a key`() {
        val a = HpmsCalls.riderKey("uda-1")
        assertNotEquals(a, HpmsCalls.riderKey("uda-2"))
        assertEquals(a, HpmsCalls.riderKey("uda-1"))
        assertTrue(!a.contains("uda"))
    }

    @Test
    fun `a blank current-user id falls back to the other one, and neither gives no key`() {
        assertEquals(HpmsCalls.riderKey("utm-1"), HpmsCalls.riderOf(1, profile("utm-1", "", "OWNER"))!!.key)
        assertNull(HpmsCalls.riderOf(1, profile(null, null, "OWNER"))!!.key)
    }

    @Test
    fun `no profile, and a type that is not one, read as nothing`() {
        assertNull(HpmsCalls.riderOf(0, profile("a", "b", "OWNER")))
        assertNull(HpmsCalls.riderOf(1, profile("a", "b", "owner\u0000junk"))!!.type)
        assertEquals("OWNER", HpmsCalls.riderOf(1, profile("a", "b", "OWNER"))!!.type)
    }

    @Test
    fun `indicator auto-off is saved to the profile as the stock dashboard does, by its 4_6 number or the scooter's`() {
        assertEquals(8 to 16, HpmsCalls.updateInt(HpmsCalls.resolve(null), "INT_AUTO_INDICATOR"))
        val read = HpmsCalls.resolve(mapOf(HpmsCalls.SERVICE to mapOf("updateInt" to 8), HpmsCalls.CMD to mapOf("INT_AUTO_INDICATOR" to 16)))
        assertEquals(8 to 16, HpmsCalls.updateInt(read, "INT_AUTO_INDICATOR"))
    }

    @Test
    fun `the rider's name comes as HPMS holds it, trimmed and cut to 24 characters`() {
        assertEquals("Ravi Kumar", HpmsCalls.riderOf(1, profile("a", "b", "SECONDARY", "  Ravi Kumar "))!!.name)
        assertEquals("A".repeat(24), HpmsCalls.riderOf(1, profile("a", "b", "SECONDARY", "A".repeat(40)))!!.name)
        assertEquals("\uD83D\uDE00".repeat(24), HpmsCalls.riderOf(1, profile("a", "b", "SECONDARY", "\uD83D\uDE00".repeat(30)))!!.name)
        assertEquals("AB", HpmsCalls.riderOf(1, profile("a", "b", "SECONDARY", "A\u0000B"))!!.name)
        assertNull(HpmsCalls.riderOf(1, profile("a", "b", "SECONDARY", "   "))!!.name)
        assertNull(HpmsCalls.riderOf(1, profile("a", "b", "SECONDARY", null))!!.name)
    }
}
