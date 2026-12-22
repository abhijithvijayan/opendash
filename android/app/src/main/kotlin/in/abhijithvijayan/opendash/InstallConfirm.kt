package `in`.abhijithvijayan.opendash

import android.content.Context
import android.content.Intent
import android.content.pm.PackageInstaller

/// Android's install confirmation, opened over OpenDash. From the live
/// dashboard it goes into OpenDash's own task, above it. In a task of its
/// own (FLAG_ACTIVITY_NEW_TASK) it was lost on the scooter (2026-12-05): a
/// second touch on OpenDash, 50 ms after the first, put OpenDash's task in
/// front of the new one, and the confirmation stayed hidden behind a HOME
/// app that fills the screen. A new task is the fallback only when there is
/// no live dashboard to open it from.
object InstallConfirm {
    /// "task" or "new_task": where it was opened.
    fun open(context: Context, confirm: Intent): String {
        val intent = Intent(confirm)
        val activity = MainActivity.live()
        if (activity != null) {
            intent.flags = intent.flags and Intent.FLAG_ACTIVITY_NEW_TASK.inv()
            activity.startActivity(intent)
            return "task"
        }
        context.applicationContext.startActivity(intent.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
        return "new_task"
    }
}

/// What OpenDash does with the helper install it handed to Android. No
/// Android in here, so it is tested on the JVM (`HelperInstallFlowTest`).
object HelperInstallFlow {
    /// Committed this long ago and Android has sent no confirmation to show:
    /// the session is taken as lost and a fresh one is committed.
    const val CONFIRM_WAIT_MS = 15_000L

    /// OpenDash's screen in front this long, after the confirmation was
    /// opened, with no answer: it was closed (a touch outside it) or is
    /// hidden, and the call waiting on it ends as [WAITING] ([FAILED] when
    /// Android never sent one). Long enough for a helper install the rider
    /// did confirm to answer first.
    const val SETTLE_MS = 15_000L

    /// The longest a call waits for Android's answer, whatever is in front.
    const val TIMEOUT_MS = 5 * 60_000L

    // What Dart hears (`HelperInstall` in lib/services/platform_service.dart).
    const val INSTALLED = "installed"
    const val CANCELLED = "cancelled"
    const val REFUSED = "refused"
    const val WAITING = "waiting"
    const val FAILED = "failed"

    enum class Request {
        /// Nothing handed over still stands: a new session.
        FRESH,

        /// Its confirmation is known: opened again, the same session.
        REOPEN,

        /// Just committed, its confirmation not here yet: wait with it.
        JOIN,

        /// Committed long ago with no confirmation: abandoned, a new one.
        RESTART,
    }

    /// A new request to install, against the session handed over before:
    /// never a silent no while that session stands.
    fun request(pending: Boolean, sessionAlive: Boolean, hasConfirm: Boolean, sinceCommitMs: Long): Request = when {
        !pending || !sessionAlive -> Request.FRESH
        hasConfirm -> Request.REOPEN
        sinceCommitMs < CONFIRM_WAIT_MS -> Request.JOIN
        else -> Request.RESTART
    }

    /// The call waiting on the install ends now. [frontForMs] is how long
    /// OpenDash's screen has been in front since the confirmation was last
    /// opened, or since the request when none was (-1: not in front).
    fun settle(waiting: Boolean, frontForMs: Long, waitedMs: Long): Boolean =
        waiting && (waitedMs >= TIMEOUT_MS || frontForMs >= SETTLE_MS)

    /// The installer's final status, for Dart.
    fun result(status: Int): String = when (status) {
        PackageInstaller.STATUS_SUCCESS -> INSTALLED
        PackageInstaller.STATUS_FAILURE_ABORTED -> CANCELLED
        else -> REFUSED
    }
}
