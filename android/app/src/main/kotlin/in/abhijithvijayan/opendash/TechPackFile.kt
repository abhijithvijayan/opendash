package `in`.abhijithvijayan.opendash

import java.io.File

/// `tech_pack_config.json` as every stock dashboard finds it
/// (`TechPackConfigManager.readTechPackData`): the data copy when it
/// exists, else the vendor one. Only read; the OTA app writes it.
object TechPackFile {
    val PATHS = listOf("/data/ola/config/tech_pack_config.json", "/vendor/etc/config/tech_pack_config.json")
    private const val MAX_BYTES = 256 * 1024

    /// Where each stock dashboard finds `som_application_config.json`
    /// (`COTAConfigurationManager.readSOMConfig`): Gen 1 and 2 in
    /// /data/ola and /vendor/etc, 7.1.30 under an `ola` folder.
    val SOM_APPLICATION = listOf(
        "/data/ola/config/som_application_config.json",
        "/vendor/etc/config/som_application_config.json",
        "/data/vendor/ola/config/som_application_config.json",
        "/vendor/etc/ola/config/som_application_config.json",
    )

    /// Only these files are ever read through here.
    private val ALLOWED = (PATHS + SOM_APPLICATION).toSet()

    /// `{path, text}`, `{path, denied: true}` when it exists and this app
    /// may not read it, or `{}` when neither exists.
    fun read(exists: (String) -> Boolean, text: (String) -> String): Map<String, Any?> = read(PATHS, exists, text)

    /// The same over [paths], first found wins; a path outside the known
    /// stock config files is never looked at.
    fun read(paths: List<String>, exists: (String) -> Boolean, text: (String) -> String): Map<String, Any?> {
        val path = paths.filter { it in ALLOWED }.firstOrNull(exists) ?: return emptyMap()
        return try {
            mapOf("path" to path, "text" to text(path))
        } catch (_: Exception) {
            mapOf("path" to path, "denied" to true)
        }
    }

    fun readDevice(paths: List<String> = PATHS): Map<String, Any?> = read(paths, { File(it).exists() }) { path ->
        val f = File(path)
        require(f.length() <= MAX_BYTES) { "too large" }
        f.readText()
    }
}
