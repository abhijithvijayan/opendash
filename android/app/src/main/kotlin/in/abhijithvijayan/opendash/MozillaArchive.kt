package `in`.abhijithvijayan.opendash

/// Mozilla's own archive as an app's releases page
/// (`https://archive.mozilla.org/pub/<product>/releases/`): Firefox Focus
/// is published there and no longer on GitHub (2024). A plain directory
/// listing, one folder per version, and one APK per chip at a fixed path,
/// so a release is a version read from the listing and a file name built
/// from it. Which APK, and whether to offer it, stays the catalogue's and
/// Dart's, as for GitHub; the install is held to the signer as for any app.
object MozillaArchive {
    private val page = Regex("^https://archive\\.mozilla\\.org/pub/([a-z-]+)/releases/?$")

    /// The chips the archive builds Android APKs for.
    private val abis = listOf("arm64-v8a", "armeabi-v7a", "x86_64")

    fun product(url: String): String? = page.find(url)?.groupValues?.get(1)

    fun listingUrl(product: String) = "https://archive.mozilla.org/pub/$product/releases/"

    /// The release versions in a listing, newest first: numbers and dots
    /// only, so no beta (`162.0b3`) and no `latest`.
    fun versions(listing: String, product: String): List<String> =
        Regex("href=\"/pub/${Regex.escape(product)}/releases/([0-9]+(?:\\.[0-9]+)*)/\"")
            .findAll(listing)
            .map { it.groupValues[1] }
            .distinct()
            .sortedWith { a, b -> compare(b, a) }
            .toList()

    /// The APK of [version] whose name [wanted] (a regular expression)
    /// matches; with none given, the 64-bit ARM one.
    fun asset(product: String, version: String, wanted: String): String? {
        val names = abis.map { "$product-$version.multi.android-$it.apk" }
        return if (wanted.isEmpty()) names.first() else names.firstOrNull { Regex(wanted).matches(it) }
    }

    fun url(product: String, version: String, asset: String): String {
        val abi = asset.substringAfter(".multi.android-").removeSuffix(".apk")
        return "${listingUrl(product)}$version/android/$product-$version-android-$abi/$asset"
    }

    private fun compare(a: String, b: String): Int {
        val x = a.split('.').map { it.toInt() }
        val y = b.split('.').map { it.toInt() }
        for (i in 0 until maxOf(x.size, y.size)) {
            val c = (x.getOrElse(i) { 0 }).compareTo(y.getOrElse(i) { 0 })
            if (c != 0) return c
        }
        return 0
    }
}
