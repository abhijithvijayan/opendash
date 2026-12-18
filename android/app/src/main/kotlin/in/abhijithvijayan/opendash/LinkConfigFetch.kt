package `in`.abhijithvijayan.opendash

import okhttp3.MediaType.Companion.toMediaType
import okhttp3.Request
import okhttp3.RequestBody.Companion.toRequestBody

/// Asks the link's control plane for the over-the-air update link's config:
/// one signed POST, its answer handed back to Dart as it came. Dart builds and
/// signs the request and judges the answer (`lib/state/link_state.dart`); this
/// only carries it, like every other request OpenDash makes.
object LinkConfigFetch {
    private val json = "application/json".toMediaType()

    /// The config is a rotation id, two endpoints and the tunnel's routes: a
    /// few kilobytes. Anything bigger is not it.
    private const val MAX_BYTES = 16 * 1024

    /// `status` is the HTTP status, or 0 for no answer; `body` on a 200 only.
    fun post(url: String, body: String): Map<String, Any?> = try {
        val request = Request.Builder()
            .url(url)
            .header("User-Agent", "OpenDash")
            .post(body.toRequestBody(json))
            .build()
        Net.quick.newCall(request).execute().use { r ->
            val text = if (r.code == 200) r.body?.source()?.let { s ->
                s.request(MAX_BYTES.toLong() + 1)
                if (s.buffer.size > MAX_BYTES) null else s.buffer.readUtf8()
            } else null
            mapOf("status" to r.code, "body" to text)
        }
    } catch (e: Exception) {
        mapOf("status" to 0, "error" to e.javaClass.simpleName)
    }
}
