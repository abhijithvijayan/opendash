package `in`.abhijithvijayan.opendash

import android.content.Context
import java.io.File

/// The folder the companion phone app shares with OpenDash, in OpenDash's own
/// external files dir (an adb shell can write there): OpenDash's answer to
/// "may the phone send updates by itself", and the update the phone sent.
/// Only files move here; whether to offer, and every check, is Dart's
/// (`lib/state/ota_state.dart`).
object CompanionInbox {
    private const val RELEASE = "opendash-release.json"
    private const val MAX_RELEASE_BYTES = 64 * 1024
    private const val MAX_THEME_BYTES = 1024
    private const val MAX_NOTICES_BYTES = 16 * 1024

    /// The link config carries the split tunnel's routes (`params.allowedIps`):
    /// a few dozen to a couple of hundred address ranges, so more than the
    /// small hand-offs.
    private const val MAX_LINK_BYTES = 16 * 1024

    /// The inbox is writable from any adb shell: an APK it names is copied
    /// only when it is no larger than any OpenDash release could be, and
    /// leaves room on the data partition for everything else.
    private const val MAX_APK_BYTES = 200L * 1024 * 1024
    private const val KEEP_FREE_BYTES = 64L * 1024 * 1024

    @Volatile private var toldTooLarge = false

    internal fun fits(size: Long, free: Long): Boolean = size in 1..MAX_APK_BYTES && free - size >= KEEP_FREE_BYTES

    private fun root(context: Context): File? = context.getExternalFilesDir(null)?.let { File(it, "companion") }

    fun publish(context: Context, json: String): Boolean = try {
        val dir = root(context) ?: throw IllegalStateException("no external files dir")
        dir.mkdirs()
        val tmp = File(dir, "accepts.json.tmp")
        tmp.writeText(json)
        tmp.renameTo(File(dir, "accepts.json"))
    } catch (_: Exception) {
        false
    }

    private fun incoming(context: Context): File? = root(context)?.let { File(it, "incoming") }

    private fun usagePendingFile(context: Context): File? = root(context)?.let { File(it, "usage-pending.json") }

    fun usagePending(context: Context): String? = try {
        usagePendingFile(context)?.takeIf { it.isFile && it.length() <= MAX_RELEASE_BYTES }?.readText()
    } catch (_: Exception) {
        null
    }

    fun usagePendingClear(context: Context): Boolean = try {
        usagePendingFile(context)?.let { !it.exists() || it.delete() } ?: false
    } catch (_: Exception) {
        false
    }

    private fun themePendingFile(context: Context): File? = root(context)?.let { File(it, "theme-pending.json") }

    /// The theme the rider picked in the companion app; read once, then cleared.
    fun themePending(context: Context): String? = try {
        themePendingFile(context)?.takeIf { it.isFile && it.length() <= MAX_THEME_BYTES }?.readText()
    } catch (_: Exception) {
        null
    }

    fun themePendingClear(context: Context): Boolean = try {
        themePendingFile(context)?.let { !it.exists() || it.delete() } ?: false
    } catch (_: Exception) {
        false
    }

    private fun channelPendingFile(context: Context): File? = root(context)?.let { File(it, "channel-pending.json") }

    /// The update channel the rider picked in the companion app; read once, then cleared.
    fun channelPending(context: Context): String? = try {
        channelPendingFile(context)?.takeIf { it.isFile && it.length() <= MAX_THEME_BYTES }?.readText()
    } catch (_: Exception) {
        null
    }

    fun channelPendingClear(context: Context): Boolean = try {
        channelPendingFile(context)?.let { !it.exists() || it.delete() } ?: false
    } catch (_: Exception) {
        false
    }

    private fun termsPendingFile(context: Context): File? = root(context)?.let { File(it, "terms-pending.json") }

    /// The terms the rider accepted in the companion app; read once, then cleared.
    fun termsPending(context: Context): String? = try {
        termsPendingFile(context)?.takeIf { it.isFile && it.length() <= MAX_THEME_BYTES }?.readText()
    } catch (_: Exception) {
        null
    }

    fun termsPendingClear(context: Context): Boolean = try {
        termsPendingFile(context)?.let { !it.exists() || it.delete() } ?: false
    } catch (_: Exception) {
        false
    }

    private fun linkPendingFile(context: Context): File? = root(context)?.let { File(it, "link-pending.json") }

    /// The over-the-air update-link config the companion left; read once, then
    /// cleared. A rotation id, a ttl, a short endpoint list and params (the
    /// routes are the bulk of it).
    fun linkPending(context: Context): String? = try {
        linkPendingFile(context)?.takeIf { it.isFile && it.length() <= MAX_LINK_BYTES }?.readText()
    } catch (_: Exception) {
        null
    }

    fun linkPendingClear(context: Context): Boolean = try {
        linkPendingFile(context)?.let { !it.exists() || it.delete() } ?: false
    } catch (_: Exception) {
        false
    }

    private fun noticesPendingFile(context: Context): File? = root(context)?.let { File(it, "notices-pending.json") }

    /// The notice ids the rider handled in the companion app; read once, then cleared.
    fun noticesPending(context: Context): String? = try {
        noticesPendingFile(context)?.takeIf { it.isFile && it.length() <= MAX_NOTICES_BYTES }?.readText()
    } catch (_: Exception) {
        null
    }

    fun noticesPendingClear(context: Context): Boolean = try {
        noticesPendingFile(context)?.let { !it.exists() || it.delete() } ?: false
    } catch (_: Exception) {
        false
    }

    /// The notice ids handled on the dashboard, for the companion to read.
    /// Written only when they differ from the file: never on every start.
    fun publishNoticesHandled(context: Context, json: String): Boolean = try {
        val dir = root(context) ?: throw IllegalStateException("no external files dir")
        val file = File(dir, "notices-handled.json")
        if (file.isFile && file.readText() == json) {
            true
        } else {
            dir.mkdirs()
            val tmp = File(dir, "notices-handled.json.tmp")
            tmp.writeText(json)
            tmp.renameTo(file)
        }
    } catch (_: Exception) {
        false
    }

    private fun apkNamed(json: String): String? = Regex("\"apk\"\\s*:\\s*\"([^\"/]+)\"").find(json)?.groupValues?.get(1)

    /// The release file the companion left, or null while there is none or
    /// the APK it names isn't there yet (a send writes the release file
    /// last). Cheap: read on every look.
    fun release(context: Context): String? = try {
        val release = incoming(context)?.let { File(it, RELEASE) }
        if (release == null || !release.isFile || release.length() > MAX_RELEASE_BYTES) {
            null
        } else {
            val json = release.readText()
            val apk = apkNamed(json)?.let { File(incoming(context), it) }
            if (apk != null && apk.isFile) json else null
        }
    } catch (_: Exception) {
        null
    }

    /// A private copy of the APK the release file names, which is what gets
    /// checked and installed, so the shared file can't be swapped in between.
    /// One file per build: a newer send never overwrites the one already
    /// offered.
    fun copy(context: Context, build: Int): String? = try {
        val json = release(context)
        val apk = json?.let { apkNamed(it) }?.let { File(incoming(context), it) }
        val dir = File(context.cacheDir, "apks")
        dir.mkdirs()
        if (apk == null || !apk.isFile) {
            null
        } else if (!fits(apk.length(), dir.usableSpace)) {
            if (!toldTooLarge) {
                toldTooLarge = true
                Analytics.log("selfupdate", "incoming", mapOf("result" to "too_large", "mb" to apk.length() / (1024 * 1024), "build" to build))
            }
            null
        } else {
            val out = File(dir, "opendash-incoming-$build.apk")
            apk.copyTo(out, overwrite = true)
            out.path
        }
    } catch (_: Exception) {
        null
    }

    fun clear(context: Context): Boolean = root(context)?.let { File(it, "incoming").deleteRecursively() } ?: false

    /// A send cut off before its move (`*.part`), a day old: the companion
    /// empties the folder at its next send, which may never come.
    fun stale(context: Context): List<File> {
        val old = System.currentTimeMillis() - 24 * 60 * 60_000L
        return incoming(context)?.listFiles().orEmpty().filter { it.name.endsWith(".part") && it.lastModified() < old }
    }
}
