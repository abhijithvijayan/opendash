package `in`.abhijithvijayan.opendash

import java.io.IOException
import java.io.InterruptedIOException

/// An answer other than the one wanted. [api] is a question to a releases
/// API (GitHub's or Codeberg's), not the download itself: only there is a
/// 403 the hourly limit.
class HttpStatusException(val code: Int, val api: Boolean, host: String) : IOException("$host HTTP $code")

/// The project has no release, or no APK, to download.
class NoDownloadException(message: String) : IOException(message)

/// Why a release lookup or an app download failed, as one word Dart turns
/// into the rider's text (`downloadFailureText`). [online] is whether
/// Android had a validated network when it failed.
object FetchFailure {
    fun reason(e: Throwable, online: Boolean): String {
        val chain = generateSequence(e) { it.cause }.take(8).toList()
        chain.firstNotNullOfOrNull { it as? HttpStatusException }?.let { http ->
            return when {
                http.api && (http.code == 403 || http.code == 429) -> "rate_limited"
                http.code == 404 -> "not_found"
                else -> "http_${http.code}"
            }
        }
        if (chain.any { it is NoDownloadException }) return "not_found"
        if (chain.any { it.message.orEmpty().let { m -> "ENOSPC" in m || "No space left" in m } }) return "no_space"
        if (!online) return "offline"
        // OkHttp's call timeout is a bare InterruptedIOException; a connect
        // or read timeout is its SocketTimeoutException subclass.
        if (chain.any { it is InterruptedIOException }) return "timeout"
        return "other"
    }
}
