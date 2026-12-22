package `in`.abhijithvijayan.opendash

import org.junit.Assert.assertEquals
import org.junit.Test

class TechPackFileTest {
    @Test
    fun `the data copy wins, as stock reads it`() {
        val r = TechPackFile.read({ true }) { "{\"from\":\"$it\"}" }
        assertEquals("/data/ola/config/tech_pack_config.json", r["path"])
    }

    @Test
    fun `the vendor copy when there is no data copy`() {
        val r = TechPackFile.read({ it.startsWith("/vendor") }) { "{}" }
        assertEquals("/vendor/etc/config/tech_pack_config.json", r["path"])
        assertEquals("{}", r["text"])
    }

    @Test
    fun `a copy this app may not read is reported, not skipped for the other`() {
        val r = TechPackFile.read({ true }) { throw SecurityException("EACCES") }
        assertEquals(mapOf("path" to "/data/ola/config/tech_pack_config.json", "denied" to true), r)
    }

    @Test
    fun `neither copy`() {
        assertEquals(emptyMap<String, Any?>(), TechPackFile.read({ false }) { "" })
    }

    @Test
    fun `the scooter config, per generation, and nothing outside the known files`() {
        val gen3 = listOf("/data/vendor/ola/config/som_application_config.json", "/vendor/etc/ola/config/som_application_config.json")
        assertEquals(gen3[1], TechPackFile.read(gen3, { it.startsWith("/vendor") }) { "{}" }["path"])
        assertEquals(emptyMap<String, Any?>(), TechPackFile.read(listOf("/data/data/x/secret.json"), { true }) { "{}" })
    }
}
