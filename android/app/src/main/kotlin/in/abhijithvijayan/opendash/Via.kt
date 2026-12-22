package `in`.abhijithvijayan.opendash

/// A mirror that speaks GitHub's API (`…/gh`), which Dart names when GitHub
/// refused a catalogue app's release list: its [base], and the [cert] its
/// host is pinned to when it is a bare-IP source. Which mirror, and when, is
/// Dart's to say; Kotlin only asks it.
data class Via(val base: String, val cert: String?) {
    companion object {
        fun of(base: String?, cert: String?): Via? {
            val b = base?.trimEnd('/')?.takeIf { it.startsWith("https://") && it.length > "https://".length } ?: return null
            return Via(b, cert?.lowercase()?.takeIf { Regex("^[0-9a-f]{64}$").matches(it) })
        }
    }
}
