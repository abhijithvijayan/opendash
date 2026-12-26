package `in`.abhijithvijayan.opendash

import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.os.Handler
import android.os.Looper
import `in`.abhijithvijayan.opendash.projection.ProjectionContract
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel

/// What the companion phone app asks OpenDash over adb, at the moment of a
/// tap: `am broadcast` to [CompanionQueryReceiver], answered in the
/// broadcast's result. Nothing is written to storage, so asking costs the
/// head unit's eMMC nothing.
///
/// Dart answers (`lib/state/companion_query.dart`). No Dart engine, or no
/// answer within [ANSWER_MS] (a frozen dashboard), is no answer: the
/// companion then can't check and asks the rider instead.
///
/// Main thread only.
object CompanionQuery {
    const val ACTION_RESTART_CHECK = "in.abhijithvijayan.opendash.RESTART_CHECK"

    /// A send to the inbox has finished: look now, not at the next 30 s look.
    const val ACTION_LOOK_INBOX = "in.abhijithvijayan.opendash.LOOK_INBOX"

    /// The phone is about to stop OpenDash and install over it.
    const val ACTION_UPDATING = "in.abhijithvijayan.opendash.UPDATING"

    /// On the start intent: which inbox files the phone writes just after
    /// this start (`terms,channel,theme`), so Dart waits for them.
    const val EXTRA_HANDOFF = "opendash.handoff"
    private const val CHANNEL = "in.abhijithvijayan.opendash.companion_query"
    private const val ANSWER_MS = 2500L
    private val main = Handler(Looper.getMainLooper())
    private var channel: MethodChannel? = null
    private var messenger: BinaryMessenger? = null

    fun attach(messenger: BinaryMessenger) {
        this.messenger = messenger
        channel = MethodChannel(messenger, CHANNEL)
    }

    /// Only the engine that attached: a retired second dashboard going away
    /// must not cut off the live one.
    fun detach(messenger: BinaryMessenger) {
        if (this.messenger !== messenger) return
        this.messenger = null
        channel = null
    }

    private var handoff: String? = null

    /// The start intent's [EXTRA_HANDOFF], kept for Dart to take once. Taken
    /// off the intent so a recreated activity does not wait again.
    fun handoffFrom(intent: Intent?) {
        if (intent == null) return
        val files = intent.getStringExtra(EXTRA_HANDOFF) ?: return
        intent.removeExtra(EXTRA_HANDOFF)
        handoff = files.take(64)
        try {
            channel?.invokeMethod("handoff", null)
        } catch (_: Exception) {
        }
    }

    fun takeHandoff(): String? = handoff.also { handoff = null }

    fun ask(method: String, argument: String? = null, done: (String?) -> Unit) {
        val ch = channel ?: return done(null)
        var answered = false
        val finish = { answer: String? ->
            if (!answered) {
                answered = true
                done(answer)
            }
        }
        main.postDelayed({ finish(null) }, ANSWER_MS)
        try {
            ch.invokeMethod(method, argument, object : MethodChannel.Result {
                override fun success(result: Any?) = finish(result as? String)
                override fun error(code: String, message: String?, details: Any?) = finish(null)
                override fun notImplemented() = finish(null)
            })
        } catch (_: Exception) {
            finish(null)
        }
    }
}

/// Exported, but only to senders holding DUMP (the manifest), which the adb
/// shell has and ordinary apps don't. Result code 1 with the answer as data;
/// anything else (0, no data) means OpenDash could not say.
class CompanionQueryReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        val method = when (intent.action) {
            CompanionQuery.ACTION_RESTART_CHECK -> "restartCheck"
            CompanionQuery.ACTION_LOOK_INBOX -> "lookInbox"
            CompanionQuery.ACTION_UPDATING -> "updating"
            else -> return
        }
        if (!isOrderedBroadcast) return
        val pending = goAsync()
        CompanionQuery.ask(method) { answer ->
            if (answer != null) pending.setResult(1, answer, null)
            pending.finish()
        }
    }
}

/// OpenAuto or OpenPlay asks for a page of OpenDash's
/// ([ProjectionContract.ACTION_OPEN_PAGE]), or for its phone to be connected
/// again ([ProjectionContract.ACTION_RECONNECT_PHONE]); only an app signed
/// with OpenDash's key can (the manifest). Answered as [CompanionQueryReceiver]
/// is: no answer, and the app opens Android's own page.
class PageRequestReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        if (!isOrderedBroadcast) return
        val method = when (intent.action) {
            ProjectionContract.ACTION_OPEN_PAGE ->
                if (intent.getStringExtra(ProjectionContract.K_PAGE) == ProjectionContract.PAGE_BLUETOOTH) "bluetoothPage" else return
            ProjectionContract.ACTION_RECONNECT_PHONE -> "reconnectPhone"
            else -> return
        }
        val pkg = when (intent.getStringExtra(ProjectionContract.K_APP)) {
            ProjectionContract.APP_ANDROID_AUTO -> "in.abhijithvijayan.opendash.auto"
            ProjectionContract.APP_CARPLAY -> "in.abhijithvijayan.opendash.play"
            else -> return
        }
        val pending = goAsync()
        CompanionQuery.ask(method, pkg) { answer ->
            if (answer != null) pending.setResult(ProjectionContract.PAGE_ANSWERED, answer, null)
            pending.finish()
        }
    }
}
