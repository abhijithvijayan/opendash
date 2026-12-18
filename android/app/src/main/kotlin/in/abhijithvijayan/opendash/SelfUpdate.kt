package `in`.abhijithvijayan.opendash

import `in`.abhijithvijayan.opendash.link.LinkContract
import android.app.PendingIntent
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.pm.PackageInstaller
import android.os.Build
import android.os.SystemClock
import okhttp3.Request
import org.json.JSONArray
import org.json.JSONObject
import `in`.abhijithvijayan.opendash.helper.HelperContract
import java.io.File
import java.security.MessageDigest
import java.util.zip.ZipFile

/// OpenDash updating itself from its GitHub releases: the question asked of
/// GitHub, the hand-over to Android's installer, and the record of an
/// update that has not yet been seen to start. What is offered, when, and
/// whether it may be installed is decided in Dart (`lib/state/ota_state.dart`).
///
/// Nothing here installs silently, uninstalls anything, or runs a shell
/// command: Android's own confirmation screen is the last word.
object SelfUpdate {
    const val RELEASE_FILE = "opendash-release.json"
    const val APK_FILE = "opendash-update.apk"

    /// A part's release file is a plain file name ending .json, and a part's
    /// id a short lowercase name: both go into a request or a file name.
    fun isReleaseFile(name: String): Boolean = Regex("^[a-z0-9][a-z0-9-]{0,39}\\.json$").matches(name)
    fun isPartId(id: String): Boolean = Regex("^[a-z][a-z0-9-]{1,23}$").matches(id)

    /// Where a part's download is kept.
    fun partFile(id: String) = "opendash-part-$id.apk"
    /// Dart picks the part for the rider (`riderNotes`); this only bounds the channel.
    private const val NOTES_CAP = 8000

    /// How many of the newest releases the beta channel looks at. GitHub
    /// lists them newest first, so a full release newer than every beta is
    /// among them.
    const val LIST_SIZE = 5

    const val GITHUB_API = "https://api.github.com"

    /// The one request that asks whether a newer release exists. Exactly
    /// these headers, and nothing about the rider or the scooter: no token,
    /// no query, no version (`SelfUpdateRequestTest`). `releases/latest` is
    /// the newest release that is neither a draft nor a pre-release.
    /// [base] is a GitHub-API-compatible source Dart picked (GitHub itself
    /// or the project's mirror); https only.
    fun latestRequest(repo: String, etag: String?, base: String = GITHUB_API): Request {
        val b = Request.Builder()
            .url("${https(base)}/repos/$repo/releases/latest")
            .header("User-Agent", "OpenDash")
            .header("Accept", "application/vnd.github+json")
        if (!etag.isNullOrEmpty()) b.header("If-None-Match", etag)
        return b.build()
    }

    /// The beta channel's request: the [LIST_SIZE] newest releases,
    /// pre-releases included. The same headers; the page size is the only
    /// query, the same for everyone.
    fun listRequest(repo: String, etag: String?, base: String = GITHUB_API): Request {
        val b = Request.Builder()
            .url("${https(base)}/repos/$repo/releases?per_page=$LIST_SIZE")
            .header("User-Agent", "OpenDash")
            .header("Accept", "application/vnd.github+json")
        if (!etag.isNullOrEmpty()) b.header("If-None-Match", etag)
        return b.build()
    }

    /// `{status}` always; for a 200 also `etag` and the release: `tag`,
    /// `prerelease`, `notes` (plain text, capped), `url`, `published`,
    /// `release` (the text of opendash-release.json), `apk_url`, `apk_size`.
    /// With [beta], `releases` instead: a list of those, drafts left out.
    /// Which one to offer is Dart's. A status of 0 is "no answer": no
    /// network, a timeout, anything thrown.
    private fun https(base: String): String {
        require(base.startsWith("https://")) { "not https" }
        return base.trimEnd('/')
    }

    /// [certSha256]: the source is pinned to that certificate
    /// ([PinnedSource.client]), for its question and its release file alike.
    ///
    /// `trace` says how far the question itself got ([FetchTrace]), for the log.
    ///
    /// [releaseFile]: the asset that describes the release. OpenDash Link's
    /// releases are read the same way, by their own file ([isReleaseFile]).
    fun check(
        repo: String,
        etag: String?,
        beta: Boolean = false,
        base: String = GITHUB_API,
        certSha256: String? = null,
        releaseFile: String = RELEASE_FILE,
    ): Map<String, Any?> {
        val trace = FetchTrace()
        return try {
            val request = if (beta) listRequest(repo, etag, base) else latestRequest(repo, etag, base)
            val client = if (certSha256.isNullOrEmpty()) Net.quick else PinnedSource.client(Net.quick, certSha256)
            trace.on(client).newCall(request).execute().use { response ->
                if (response.code != 200) return@use mapOf<String, Any?>("status" to response.code, "trace" to trace.facts())
                val body = trace.text(response)
                val facts = trace.facts()
                if (beta) {
                    val list = JSONArray(body)
                    val releases = (0 until list.length())
                        .map { list.getJSONObject(it) }
                        .filter { !it.optBoolean("draft") }
                        .map { describe(it, client, releaseFile) }
                    mapOf<String, Any?>("status" to 200, "etag" to response.header("ETag"), "releases" to releases, "trace" to facts)
                } else {
                    mapOf<String, Any?>("status" to 200, "etag" to response.header("ETag"), "trace" to facts) + describe(JSONObject(body), client, releaseFile)
                }
            }
        } catch (e: Exception) {
            mapOf<String, Any?>("status" to 0, "error" to e.javaClass.simpleName, "trace" to trace.facts())
        }
    }

    private fun describe(release: JSONObject, client: okhttp3.OkHttpClient, releaseFile: String): Map<String, Any?> {
        val assets = release.optJSONArray("assets")
        val byName = HashMap<String, JSONObject>()
        if (assets != null) for (i in 0 until assets.length()) assets.getJSONObject(i).let { byName[it.optString("name")] = it }
        val facts = byName[releaseFile]?.optString("browser_download_url").orEmpty()
        val text = if (facts.isEmpty()) null else fetchText(facts, client)
        val apkName = try {
            JSONObject(text ?: "{}").optString("apk")
        } catch (_: Exception) {
            ""
        }
        val apk = byName[apkName]
        return mapOf(
            "tag" to release.optString("tag_name"),
            "prerelease" to release.optBoolean("prerelease"),
            "notes" to release.optString("body").take(NOTES_CAP),
            "url" to release.optString("html_url"),
            "published" to release.optString("published_at"),
            "release" to text,
            // It has the file and it could not be read (a timeout on the
            // scooter's network): Dart must not take the list for the whole
            // truth. Seen 2026-12-01: beta.2 offered while beta.3 was out.
            "release_failed" to (facts.isNotEmpty() && text == null),
            "apk_url" to apk?.optString("browser_download_url"),
            "apk_size" to apk?.optLong("size"),
        )
    }

    private fun fetchText(url: String, client: okhttp3.OkHttpClient): String? =
        client.newCall(Request.Builder().url(url).header("User-Agent", "OpenDash").build()).execute().use { r ->
            if (r.code == 200) r.body!!.string().take(4096) else null
        }

    fun sha256(file: File): String {
        val digest = MessageDigest.getInstance("SHA-256")
        file.inputStream().use { input ->
            val buffer = ByteArray(1 shl 16)
            while (true) {
                val n = input.read(buffer)
                if (n < 0) break
                digest.update(buffer, 0, n)
            }
        }
        return digest.digest().joinToString("") { "%02x".format(it) }
    }

    /// Hands [apk] to Android's package installer as an update of this app,
    /// and, when Dart says so ([withHelper]) and the APK carries a newer
    /// helper, stages both packages in one multi-package session. Android
    /// then shows its own confirmation; nothing is installed until the rider
    /// confirms there.
    /// The record of the pending update is written first: the process does
    /// not survive a successful install to write it afterwards.
    ///
    /// [parts]: newer parts of OpenDash (OpenDash Link), each downloaded and
    /// checked by Dart (`lib/state/part_update.dart`), by package, to go in
    /// the same confirmation. Like the helper they ride along only on Android
    /// 11+, never cost the rider the OpenDash update, and are offered by
    /// themselves afterwards when they could not.
    fun install(context: Context, apk: File, toBuild: Long, withHelper: Boolean = false, parts: List<Pair<String, File>> = emptyList()): String? = try {
        UpdateRecord.pending(context, from = UpdateRecord.installedBuild(context), to = toBuild)
        // The helper tells the rider the dashboard is updating while it is
        // gone, not that it stopped (confirmation, install and restart).
        HelperBridge.updating(expectMs = 3 * 60_000L)
        val installer = context.packageManager.packageInstaller
        // Android 10's PackageInstaller session implementation on the
        // supported API 29 image drops the child links at commit. Keep its
        // established app update path; the restarted app then offers the
        // helper through the normal, explicit install flow.
        val pairs = Build.VERSION.SDK_INT >= Build.VERSION_CODES.R
        val helper = if (withHelper && pairs) newerBundledHelper(context, apk) else null
        val withParts = if (pairs) parts.filter { (pkg, file) -> PartInstall.isPart(context, pkg) && file.isFile } else emptyList()
        if (helper == null && withParts.isEmpty()) installOne(installer, context, apk)
        else try {
            installTogether(installer, context, apk, helper, withParts)
        } catch (e: Exception) {
            // The helper must never cost the rider the OpenDash update.
            Analytics.log("selfupdate", "multi_package_failed", mapOf("error" to e.javaClass.simpleName))
            installOne(installer, context, apk)
        } finally {
            helper?.delete()
        }
        null
    } catch (e: Exception) {
        UpdateRecord.result(context, PackageInstaller.STATUS_FAILURE, e.javaClass.simpleName)
        HelperBridge.updateOver("failed")
        e.javaClass.simpleName
    }

    /// The helper APK travels as an asset inside the OpenDash APK. Stage it
    /// only when the downloaded build carries a newer helper than the one
    /// already installed; a missing or malformed asset leaves the normal app
    /// update path available, and OpenDash can offer the helper afterwards.
    private fun newerBundledHelper(context: Context, update: File): File? = try {
        ZipFile(update).use { zip ->
            val entry = zip.getEntry("assets/helper/helper.apk") ?: return null
            val dir = File(context.cacheDir, "update-helper").apply { mkdirs() }
            val helper = File(dir, "helper-${update.length()}.apk")
            zip.getInputStream(entry).use { input -> helper.outputStream().use { output -> input.copyTo(output) } }
            val info = context.packageManager.getPackageArchiveInfo(helper.path, 0)
            val installed = HelperBridge.installedVersion(context)
            if (installed < 0 || info?.packageName != HelperContract.HELPER || info.longVersionCode <= installed) {
                helper.delete()
                null
            } else helper
        }
    } catch (_: Exception) {
        null
    }

    internal fun installOne(installer: PackageInstaller, context: Context, apk: File) {
        val params = PackageInstaller.SessionParams(PackageInstaller.SessionParams.MODE_FULL_INSTALL)
        params.setAppPackageName(context.packageName)
        val id = installer.createSession(params)
        installer.openSession(id).use { session ->
            write(session, "opendash", apk)
            session.commit(resultSender(context, id).intentSender)
        }
    }

    /// Android 11+ commits both child packages with one system confirmation.
    /// [helper] and [parts] ride along with [app]; at least one of them is there.
    private fun installTogether(installer: PackageInstaller, context: Context, app: File, helper: File?, parts: List<Pair<String, File>>) {
        val parentParams = PackageInstaller.SessionParams(PackageInstaller.SessionParams.MODE_FULL_INSTALL).apply {
            setMultiPackage()
        }
        val parent = installer.createSession(parentParams)
        var appSession = -1
        var helperSession = -1
        val partSessions = ArrayList<Int>()
        var committed = false
        try {
            installer.openSession(parent).use { session ->
                val appParams = PackageInstaller.SessionParams(PackageInstaller.SessionParams.MODE_FULL_INSTALL).apply {
                    setAppPackageName(context.packageName)
                }
                appSession = installer.createSession(appParams)
                session.addChildSessionId(appSession)

                if (helper != null) {
                    val helperParams = PackageInstaller.SessionParams(PackageInstaller.SessionParams.MODE_FULL_INSTALL).apply {
                        setAppPackageName(HelperContract.HELPER)
                    }
                    helperSession = installer.createSession(helperParams)
                    session.addChildSessionId(helperSession)
                }
                for ((pkg, _) in parts) {
                    val partParams = PackageInstaller.SessionParams(PackageInstaller.SessionParams.MODE_FULL_INSTALL).apply {
                        setAppPackageName(pkg)
                    }
                    val id = installer.createSession(partParams)
                    partSessions.add(id)
                    session.addChildSessionId(id)
                }

                installer.openSession(appSession).use { write(it, "opendash", app) }
                if (helper != null) installer.openSession(helperSession).use { write(it, "helper", helper) }
                parts.forEachIndexed { i, (_, file) -> installer.openSession(partSessions[i]).use { write(it, "part", file) } }
                session.commit(resultSender(context, parent, retryAlone = app).intentSender)
            }
            committed = true
            Analytics.log(
                "selfupdate",
                "multi_package",
                mapOf(
                    "helper_version" to helper?.let { context.packageManager.getPackageArchiveInfo(it.path, 0)?.longVersionCode },
                    "parts" to parts.size,
                ),
            )
        } finally {
            if (!committed) {
                runCatching { installer.abandonSession(parent) }
                if (appSession >= 0) runCatching { installer.abandonSession(appSession) }
                if (helperSession >= 0) runCatching { installer.abandonSession(helperSession) }
                for (id in partSessions) runCatching { installer.abandonSession(id) }
            }
        }
    }

    private fun write(session: PackageInstaller.Session, name: String, apk: File) {
        apk.inputStream().use { input ->
            session.openWrite(name, 0, apk.length()).use { output ->
                input.copyTo(output)
                session.fsync(output)
            }
        }
    }

    /// [retryAlone]: the app APK of a multi-package session, put alone in a
    /// session of its own if the pair fails (`InstallResultReceiver`).
    private fun resultSender(context: Context, id: Int, retryAlone: File? = null): PendingIntent {
        val flags = PendingIntent.FLAG_UPDATE_CURRENT or (if (Build.VERSION.SDK_INT >= 31) PendingIntent.FLAG_MUTABLE else 0)
        val intent = Intent(context, InstallResultReceiver::class.java)
        if (retryAlone != null) intent.putExtra(EXTRA_RETRY_ALONE, retryAlone.path)
        return PendingIntent.getBroadcast(context, id, intent, flags)
    }

    const val EXTRA_RETRY_ALONE = "retry_alone"
}

/// What Android's installer says about the session `SelfUpdate.install`
/// committed. "Pending user action" is the normal first answer: it carries
/// the confirmation screen, which is opened. Any other answer that reaches
/// a live process is a failure or a cancel, kept for Dart to read.
class InstallResultReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        val status = intent.getIntExtra(PackageInstaller.EXTRA_STATUS, PackageInstaller.STATUS_FAILURE)
        if (status == PackageInstaller.STATUS_PENDING_USER_ACTION) {
            @Suppress("DEPRECATION")
            val confirm = intent.getParcelableExtra<Intent>(Intent.EXTRA_INTENT)
            try {
                val opened = InstallConfirm.open(context, confirm!!)
                Analytics.log("selfupdate", "confirm_shown", mapOf("in" to opened))
            } catch (e: Exception) {
                UpdateRecord.result(context, PackageInstaller.STATUS_FAILURE, "confirm: ${e.javaClass.simpleName}")
                HelperBridge.updateOver("confirm_failed")
            }
            return
        }
        // The pair failed (a helper Android would not take, say) and the
        // rider did not cancel: OpenDash goes again alone, with its own
        // confirmation; the helper is offered once the new build runs.
        val alone = intent.getStringExtra(SelfUpdate.EXTRA_RETRY_ALONE)?.let(::File)
        if (alone != null && alone.exists() && status != PackageInstaller.STATUS_SUCCESS && status != PackageInstaller.STATUS_FAILURE_ABORTED) {
            Analytics.log("selfupdate", "multi_package_failed", mapOf("status" to status))
            val pending = goAsync()
            Thread {
                try {
                    SelfUpdate.installOne(context.packageManager.packageInstaller, context, alone)
                } catch (e: Exception) {
                    UpdateRecord.result(context, PackageInstaller.STATUS_FAILURE, e.javaClass.simpleName)
                    HelperBridge.updateOver("refused")
                } finally {
                    pending.finish()
                }
            }.start()
            return
        }
        UpdateRecord.result(context, status, intent.getStringExtra(PackageInstaller.EXTRA_STATUS_MESSAGE).orEmpty())
        // A success is not heard here: the install ends this process.
        if (status != PackageInstaller.STATUS_SUCCESS) HelperBridge.updateOver(if (status == PackageInstaller.STATUS_FAILURE_ABORTED) "cancelled" else "refused")
    }
}

/// Android has replaced this package with a newer one of ours. As the HOME
/// app OpenDash is started again by Android itself (seen on a scooter); this
/// covers a scooter where it is not.
class PackageReplacedReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        if (intent.action != Intent.ACTION_MY_PACKAGE_REPLACED) return
        try {
            context.startActivity(Intent(context, MainActivity::class.java).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
        } catch (_: RuntimeException) {
        }
    }
}

/// An update handed to the installer and not yet seen to run: which build
/// it was to be, how many times that build has started without reaching a
/// stable dashboard, and the installer's last answer. Kept outside Flutter's
/// preferences so it can be read before the Flutter engine exists: a build
/// whose Dart side never comes up is exactly what it is for.
object UpdateRecord {
    private const val PREFS = "opendash_update"
    const val MAX_STARTS = 3
    private var counted = false

    private fun prefs(context: Context) = context.getSharedPreferences(PREFS, Context.MODE_PRIVATE)

    fun installedBuild(context: Context): Long = try {
        val info = context.packageManager.getPackageInfo(context.packageName, 0)
        @Suppress("DEPRECATION")
        if (Build.VERSION.SDK_INT >= 28) info.longVersionCode else info.versionCode.toLong()
    } catch (_: Exception) {
        0
    }

    fun pending(context: Context, from: Long, to: Long) {
        prefs(context).edit()
            .putLong("from", from).putLong("to", to).putLong("at", SystemClock.elapsedRealtime())
            .putInt("starts", 0).remove("status").remove("message")
            .commit()
    }

    fun result(context: Context, status: Int, message: String) {
        prefs(context).edit().putInt("status", status).putString("message", message.take(200)).commit()
        Analytics.log("selfupdate", "installer_answer", mapOf("status" to status))
    }

    /// Called once per process, before the Flutter engine is created. Counts
    /// a start of the build an update was to install; returns that count (0
    /// when no update is pending, or another build is the one running).
    fun noteStart(context: Context): Int {
        val p = prefs(context)
        val to = p.safeLong("to", 0)
        if (to == 0L || installedBuild(context) != to) return 0
        if (counted) return p.safeInt("starts", 0)
        counted = true
        val starts = p.safeInt("starts", 0) + 1
        p.edit().putInt("starts", starts).commit()
        return starts
    }

    /// More starts than [MAX_STARTS] with none of them reaching a stable
    /// dashboard: the stock dashboard is opened so the rider is not left
    /// with a build that does not start and no laptop.
    fun fallbackNote(context: Context, starts: Int) {
        val p = prefs(context)
        val log = p.safeString("fallback_log", "").orEmpty()
        p.edit().putString("fallback_log", (log + "\n" + System.currentTimeMillis() + " " + starts).takeLast(400)).commit()
    }

    fun read(context: Context): Map<String, Any?> {
        val p = prefs(context)
        return mapOf(
            "from" to p.safeLong("from", 0),
            "to" to p.safeLong("to", 0),
            "starts" to p.safeInt("starts", 0),
            "installed" to installedBuild(context),
            "status" to (if (p.contains("status")) p.safeInt("status", 0) else null),
            "message" to p.safeString("message", null),
            "fallback_log" to p.safeString("fallback_log", null),
        )
    }

    /// The update is settled (the new build ran, or the install failed and
    /// the rider has been told): nothing is pending.
    fun clear(context: Context) {
        prefs(context).edit().clear().commit()
    }

    /// The installer's answer has been read; the pending update stays.
    fun clearResult(context: Context) {
        prefs(context).edit().remove("status").remove("message").commit()
    }
}
