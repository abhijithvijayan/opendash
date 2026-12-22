package `in`.abhijithvijayan.opendash

import android.app.PendingIntent
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.pm.PackageInstaller
import android.os.Build
import android.os.Handler
import android.os.Looper
import java.io.File

/// Installs or updates one of OpenDash's parts (apps of their own that are
/// part of OpenDash, such as OpenDash Link, the engine of the over-the-air
/// update link) from an APK Dart downloaded and checked: one PackageInstaller
/// session for the part's package, and Android's own confirmation screen.
/// Like every install OpenDash starts: nothing silent, no shell command,
/// nothing installed until the rider confirms.
///
/// Dart owns when and which (`lib/state/part_update.dart`); this only hands
/// the file over and says how it ended: `installed`, `cancelled` (the rider
/// said no on Android's screen), `failed`, or `waiting` when Android never
/// answered. Only a package under OpenDash's own is taken ([isPart]).
object PartInstall {
    private const val ANSWER_WITHIN_MS = 5 * 60_000L
    private val main = Handler(Looper.getMainLooper())

    // Main thread only.
    private var pending: ((String) -> Unit)? = null
    private var session = -1
    private val giveUp = Runnable { finish(session, "waiting") }

    /// A part's package is under OpenDash's own (`<OpenDash's>.link`): the
    /// only kind this will read the version of or open a session for.
    fun isPart(context: Context, pkg: String): Boolean =
        pkg.startsWith(context.packageName + ".") && Regex("^[a-z][a-z0-9_]*(\\.[a-z][a-z0-9_]*)+$").matches(pkg)

    /// Whether [pkg] is installed and signed like OpenDash: a part that is.
    fun signedLikeUs(context: Context, pkg: String): Boolean = try {
        val pm = context.packageManager
        pm.getPackageInfo(pkg, 0)
        pm.checkSignatures(context.packageName, pkg) == android.content.pm.PackageManager.SIGNATURE_MATCH
    } catch (_: Exception) {
        false
    }

    /// The part's build, or -1 when it is not installed (or is not signed
    /// like OpenDash: such an app is not the part).
    fun installedVersion(context: Context, pkg: String): Long =
        if (!isPart(context, pkg) || !signedLikeUs(context, pkg)) -1
        else try {
            @Suppress("DEPRECATION")
            val info = context.packageManager.getPackageInfo(pkg, 0)
            if (Build.VERSION.SDK_INT >= 28) info.longVersionCode else info.versionCode.toLong()
        } catch (_: Exception) {
            -1
        }

    /// The installed part's version as its own build names it ("0.1.8",
    /// "0.1.8+full"), or "" when it is not there or not ours.
    fun installedName(context: Context, pkg: String): String =
        if (!isPart(context, pkg) || !signedLikeUs(context, pkg)) ""
        else try {
            context.packageManager.getPackageInfo(pkg, 0).versionName.orEmpty()
        } catch (_: Exception) {
            ""
        }

    /// Main thread. [done] is called once, on the main thread.
    fun install(context: Context, apk: File, pkg: String, done: (String) -> Unit) {
        if (!isPart(context, pkg)) {
            done("failed")
            return
        }
        if (pending != null) {
            done("busy")
            return
        }
        pending = done
        Thread {
            val id = try {
                val installer = context.packageManager.packageInstaller
                val params = PackageInstaller.SessionParams(PackageInstaller.SessionParams.MODE_FULL_INSTALL)
                params.setAppPackageName(pkg)
                val id = installer.createSession(params)
                installer.openSession(id).use { s ->
                    apk.inputStream().use { input ->
                        s.openWrite("part", 0, apk.length()).use { output ->
                            input.copyTo(output)
                            s.fsync(output)
                        }
                    }
                    s.commit(sender(context, id).intentSender)
                }
                Analytics.log("link", "install", mapOf("state" to "handed"))
                id
            } catch (e: Exception) {
                Analytics.log("link", "install", mapOf("state" to "failed", "error" to e.javaClass.simpleName))
                -1
            }
            main.post {
                if (id < 0) {
                    finish(session, "failed")
                } else {
                    session = id
                    main.postDelayed(giveUp, ANSWER_WITHIN_MS)
                }
            }
        }.start()
    }

    private fun sender(context: Context, id: Int): PendingIntent {
        val flags = PendingIntent.FLAG_UPDATE_CURRENT or (if (Build.VERSION.SDK_INT >= 31) PendingIntent.FLAG_MUTABLE else 0)
        return PendingIntent.getBroadcast(context, id, Intent(context, PartInstallReceiver::class.java), flags)
    }

    /// Main thread. An answer for a session that is not the one waited on (an
    /// old one, after a timeout) is logged by the receiver and dropped here.
    internal fun finish(id: Int, result: String) {
        if (id != session && session >= 0) return
        main.removeCallbacks(giveUp)
        val done = pending ?: return
        pending = null
        session = -1
        done(result)
    }
}

/// What Android's installer says about the session [PartInstall] committed:
/// first "pending user action" with the confirmation screen, which is opened,
/// then how it ended.
class PartInstallReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        val id = intent.getIntExtra(PackageInstaller.EXTRA_SESSION_ID, -1)
        val status = intent.getIntExtra(PackageInstaller.EXTRA_STATUS, PackageInstaller.STATUS_FAILURE)
        if (status == PackageInstaller.STATUS_PENDING_USER_ACTION) {
            @Suppress("DEPRECATION")
            val confirm = intent.getParcelableExtra<Intent>(Intent.EXTRA_INTENT)
            try {
                val opened = InstallConfirm.open(context, confirm!!)
                Analytics.log("link", "install", mapOf("state" to "confirm_shown", "in" to opened))
            } catch (e: Exception) {
                Analytics.log("link", "install", mapOf("state" to "no_confirm", "error" to e.javaClass.simpleName))
                PartInstall.finish(id, "failed")
            }
            return
        }
        val result = when (status) {
            PackageInstaller.STATUS_SUCCESS -> "installed"
            PackageInstaller.STATUS_FAILURE_ABORTED -> "cancelled"
            else -> "failed"
        }
        // Android's own words for a failure (a signature that does not match,
        // no space): no rider data in them.
        Analytics.log(
            "link",
            "install",
            mapOf("state" to result, "status" to status, "message" to intent.getStringExtra(PackageInstaller.EXTRA_STATUS_MESSAGE).orEmpty().take(120)),
        )
        PartInstall.finish(id, result)
    }
}
