package `in`.abhijithvijayan.opendash.hhmis

import android.content.Context
import android.content.pm.ApplicationInfo
import android.content.pm.PackageManager
import android.os.Build
import dalvik.system.PathClassLoader
import `in`.abhijithvijayan.opendash.Analytics
import java.io.File
import java.security.MessageDigest
import java.util.concurrent.Callable
import java.util.concurrent.ExecutionException
import java.util.concurrent.FutureTask
import java.util.concurrent.TimeUnit
import java.util.concurrent.TimeoutException

/// Loading a stock service's classes runs their static initialisers in this
/// process. Ola updates those services as `/data/app` APKs over the system
/// copies and signs them with the platform key, which on every recorded
/// build is AOSP's public test key; so the load is not gated, only bounded:
/// an initialiser that blocks gives up the read, never the bind.
object StockLoad {
    const val DEADLINE_MS = 2000L

    class Timeout : Exception("stock read past ${DEADLINE_MS} ms")

    /// [block] on a thread of its own; [Timeout] when it has not returned
    /// within [ms], and its own exception when it threw. A thread left
    /// stuck is a daemon and is never waited for again.
    fun <T> within(ms: Long = DEADLINE_MS, name: String, block: () -> T): T {
        val task = FutureTask(Callable { block() })
        Thread(task, "stock-read-$name").apply { isDaemon = true }.start()
        return try {
            task.get(ms, TimeUnit.MILLISECONDS)
        } catch (_: TimeoutException) {
            task.cancel(true)
            throw Timeout()
        } catch (e: ExecutionException) {
            throw e.cause ?: e
        }
    }

    /// A class loader over another package's APK that does not tie this
    /// process to that package. `createPackageContext` with the include-code flag
    /// makes Android record the package as one this process depends on, and a
    /// force-stop or an update of that package then kills this process too:
    /// OpenDash's own `am force-stop` of the stock dashboard killed OpenDash
    /// every ~21 s after Apps had read the stock contract (0.6.4, 2026-12-24).
    /// The parent is the framework's loader: what the readers load (AIDL
    /// stubs, enums) needs nothing else, and no recorded stock build declares
    /// a `uses-library`.
    fun classLoader(context: Context, pkg: String): ClassLoader {
        val app = context.packageManager.getApplicationInfo(pkg, 0)
        return PathClassLoader(
            dexPath(app.sourceDir, app.splitSourceDirs),
            app.nativeLibraryDir,
            Context::class.java.classLoader,
        )
    }

    fun dexPath(sourceDir: String?, splits: Array<String>?): String =
        (listOfNotNull(sourceDir) + splits.orEmpty()).filter { it.isNotEmpty() }
            .ifEmpty { throw IllegalStateException("no APK path") }
            .joinToString(File.pathSeparator)

    /// Where an installed package came from, for the log: whether it is
    /// the system image's own or an update over it, the top folder of its
    /// APK and the SHA-256 of its signing certificate.
    fun origin(context: Context, pkg: String): Map<String, Any?> = try {
        @Suppress("DEPRECATION")
        val info = context.packageManager.getPackageInfo(pkg, PackageManager.GET_SIGNING_CERTIFICATES or PackageManager.GET_SIGNATURES)
        val app = info.applicationInfo
        @Suppress("DEPRECATION")
        val cert = (if (Build.VERSION.SDK_INT >= 28) info.signingInfo?.apkContentsSigners?.firstOrNull() else null)
            ?: info.signatures?.firstOrNull()
        originFacts(
            pkg,
            installed = true,
            flags = app?.flags ?: 0,
            sourceDir = app?.sourceDir,
            cert = cert?.toByteArray(),
        )
    } catch (_: PackageManager.NameNotFoundException) {
        originFacts(pkg, installed = false, flags = 0, sourceDir = null, cert = null)
    } catch (e: Exception) {
        mapOf("pkg" to pkg, "error" to e.javaClass.simpleName)
    }

    fun originFacts(pkg: String, installed: Boolean, flags: Int, sourceDir: String?, cert: ByteArray?): Map<String, Any?> = mapOf(
        "pkg" to pkg,
        "installed" to installed,
        "system" to (flags and ApplicationInfo.FLAG_SYSTEM != 0),
        "updated" to (flags and ApplicationInfo.FLAG_UPDATED_SYSTEM_APP != 0),
        "dir_root" to sourceDir?.split('/')?.firstOrNull { it.isNotEmpty() },
        "signer_sha256" to cert?.let { sha256(it) },
        "aosp_test_key" to (cert?.let { sha256(it) == AOSP_TEST_PLATFORM } ?: false),
    )

    /// AOSP's public platform test key: anyone can sign with it.
    const val AOSP_TEST_PLATFORM = "c8a2e9bccf597c2fb6dc66bee293fc13f2fc47ec77bc6b2b0d52c11f51192ab8"

    private fun sha256(bytes: ByteArray) = MessageDigest.getInstance("SHA-256").digest(bytes).joinToString("") { "%02x".format(it) }

    /// One `stock_package.origin` event per package, once per start.
    private val logged = mutableSetOf<String>()

    fun logOrigin(context: Context, pkg: String) {
        synchronized(logged) { if (!logged.add(pkg)) return }
        Analytics.log("stock_package", "origin", origin(context, pkg))
    }
}
