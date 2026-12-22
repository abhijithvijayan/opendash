package `in`.abhijithvijayan.opendash

import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.content.ServiceConnection
import android.os.Bundle
import android.os.Handler
import android.os.IBinder
import android.os.Looper
import android.os.Message
import android.os.Messenger
import android.os.RemoteException
import `in`.abhijithvijayan.opendash.link.LinkContract

/// OpenDash's end of the link to the separate OpenDash Link engine app
/// (package [LinkContract.ENGINE]), which owns the VpnService and the tunnel.
///
/// Dart decides everything about *when* the link runs
/// (`lib/state/link_state.dart`) and reaches here through the platform channel
/// (`linkStart` / `linkStop` in [PlatformPlugin]). This bridge only relays that
/// to the engine over a signature-guarded [Messenger], and relays the engine's
/// lifecycle state back to the analytics log. It holds no policy: with no
/// engine installed, a start simply does nothing and is logged.
object LinkEngineBridge {
    private val main = Handler(Looper.getMainLooper())
    private var app: Context? = null
    private var service: Messenger? = null
    private var bound = false

    /// The last thing Dart asked for, replayed once the engine connects.
    private var wantConfig: String? = null
    private var wantUp = false

    /// The engine's last reported state, for the log and Diagnostics.
    var state: String = LinkContract.STATE_OFF
        private set(value) {
            if (value != field) stateAt = android.os.SystemClock.elapsedRealtime()
            field = value
        }
    private var stateAt = android.os.SystemClock.elapsedRealtime()

    /// The engine's last "up" or "down" and what it said with it: why the
    /// link is where it is, for the rider's status line.
    private var lastEvent = ""
    private var lastDetail = ""

    /// What Settings and Diagnostics show of the link: its state, how long
    /// it has held, and the engine's last word. Nothing is asked of the
    /// engine for it.
    fun status(): Map<String, Any?> = mapOf(
        "state" to state,
        "for_ms" to android.os.SystemClock.elapsedRealtime() - stateAt,
        "event" to lastEvent,
        "detail" to lastDetail,
        "consent" to consent,
        "bound" to (service != null),
    )

    /// Whether the engine holds Android's VPN consent, as it last said; null
    /// until it has said (not bound yet, or an engine older than contract 2).
    var consent: Boolean? = null
        private set

    /// A consent dialog was asked for before the engine was connected.
    private var wantConsent = false

    private val inbox = Messenger(Handler(Looper.getMainLooper()) { msg ->
        when (msg.what) {
            LinkContract.MSG_WELCOME -> {
                if (msg.data.containsKey(LinkContract.K_CONSENT)) consent = msg.data.getBoolean(LinkContract.K_CONSENT)
                Analytics.log(
                    "link",
                    "engine",
                    mapOf(
                        "event" to "welcome",
                        "version" to msg.data.getInt(LinkContract.K_VERSION),
                        "build" to msg.data.getInt(LinkContract.K_ENGINE, 0),
                        "consent" to consent,
                    ),
                )
                flush()
            }
            LinkContract.MSG_STATUS -> {
                val next = msg.data.getString(LinkContract.K_STATE) ?: LinkContract.STATE_OFF
                val had = consent
                if (msg.data.containsKey(LinkContract.K_CONSENT)) consent = msg.data.getBoolean(LinkContract.K_CONSENT)
                // The engine restates its state often; only a change is news.
                if (next != state || had != consent) {
                    Analytics.log("link", "engine", mapOf("event" to "status", "state" to next, "consent" to consent))
                }
                state = next
            }
            // What the engine did, in its own words: it keeps no log of its
            // own. Never a key, a token or the scooter's tunnel address
            // (LinkContract.MSG_EVENT); the logger caps the text.
            LinkContract.MSG_EVENT -> {
                val event = msg.data.getString(LinkContract.K_EVENT).orEmpty()
                if (event == "up" || event == "down") {
                    lastEvent = event
                    lastDetail = msg.data.getString(LinkContract.K_DETAIL).orEmpty()
                }
                app?.let {
                    LinkReach.note(it, msg.data.getString(LinkContract.K_EVENT).orEmpty(), msg.data.getString(LinkContract.K_DETAIL).orEmpty())
                }
                Analytics.log(
                    "link",
                    "engine",
                    mapOf(
                        "event" to (msg.data.getString(LinkContract.K_EVENT) ?: "?"),
                        "detail" to msg.data.getString(LinkContract.K_DETAIL).orEmpty(),
                    ),
                )
            }
        }
        true
    })

    private val connection = object : ServiceConnection {
        override fun onServiceConnected(name: ComponentName, binder: IBinder) {
            service = Messenger(binder)
            send(LinkContract.MSG_HELLO, Bundle().apply { putInt(LinkContract.K_VERSION, LinkContract.VERSION) })
            // What Dart asked for goes once the engine has answered (its
            // WELCOME): sent here as well, every start reached it twice.
        }

        override fun onServiceDisconnected(name: ComponentName) {
            service = null
            state = LinkContract.STATE_OFF
            consent = null
            // Android rebinds a still-wanted service whose process died;
            // one whose app was replaced comes as onBindingDied instead.
            Analytics.log("link", "engine", mapOf("event" to "disconnected"))
        }

        // The engine app was updated or reinstalled: this binding is gone
        // for good and Android does not make another. Until 2026-12-21 the
        // bridge still counted itself bound, so every later start went
        // nowhere until OpenDash restarted (the owner's log: twice in one
        // evening, after an update from the card and after a hand install).
        override fun onBindingDied(name: ComponentName) {
            unbind()
            Analytics.log("link", "engine", mapOf("event" to "binding_died"))
            rebind(0)
        }

        override fun onNullBinding(name: ComponentName) = unbind()
    }

    /// While the installer is still putting the new engine in place a bind
    /// is refused: asked again, further apart each time, while still wanted.
    private val rebindAfterMs = longArrayOf(1_000, 3_000, 10_000, 30_000, 60_000)

    private fun rebind(attempt: Int) {
        main.postDelayed({
            if (!wantUp || bound) return@postDelayed
            if (ensureBound()) {
                Analytics.log("link", "engine", mapOf("event" to "rebound", "attempt" to attempt))
            } else if (attempt + 1 < rebindAfterMs.size) {
                rebind(attempt + 1)
            } else {
                Analytics.log("link", "start", mapOf("bound" to false, "after" to "binding_died"))
            }
        }, rebindAfterMs[attempt])
    }

    /// Whether the engine app is on this scooter and signed like OpenDash: the
    /// only engine the signature permission lets OpenDash bind. An app that
    /// merely carries the engine's package name does not count.
    fun installed(context: Context): Boolean = try {
        val pm = context.packageManager
        pm.getPackageInfo(LinkContract.ENGINE, 0)
        pm.checkSignatures(context.packageName, LinkContract.ENGINE) == android.content.pm.PackageManager.SIGNATURE_MATCH
    } catch (_: Exception) {
        false
    }

    /// Bring the link up with [configJson] (the `config` shape of
    /// `link-pending.json`). Idempotent: a repeated identical config is relayed
    /// again only because the engine treats it as a no-op.
    fun start(context: Context, configJson: String) {
        app = context.applicationContext
        wantConfig = configJson
        wantUp = true
        if (!ensureBound()) {
            Analytics.log("link", "start", mapOf("bound" to false))
            return
        }
        flush()
    }

    /// Take the link down and let go of the engine.
    fun stop(context: Context) {
        app = context.applicationContext
        wantUp = false
        wantConfig = null
        if (service != null) send(LinkContract.MSG_STOP, Bundle.EMPTY)
        unbind()
        state = LinkContract.STATE_OFF
        consent = null
        wantConsent = false
        Analytics.log("link", "stop", emptyMap())
    }

    /// Asks the engine to raise Android's VPN consent dialog, for a rider whose
    /// consent could not be switched on any other way. Only while the link is
    /// wanted: it is the engine's dialog, and a stopped engine is let go of.
    fun askConsent(context: Context): Boolean {
        app = context.applicationContext
        if (!wantUp || !ensureBound()) return false
        wantConsent = true
        flush()
        return true
    }

    private fun ensureBound(): Boolean {
        if (bound) return true
        val ctx = app ?: return false
        return try {
            val intent = Intent().apply {
                component = ComponentName(LinkContract.ENGINE, LinkContract.SERVICE)
            }
            bound = ctx.bindService(intent, connection, Context.BIND_AUTO_CREATE)
            if (!bound) ctx.unbindService(connection)
            bound
        } catch (_: Exception) {
            bound = false
            false
        }
    }

    private fun unbind() {
        if (!bound) return
        try {
            app?.unbindService(connection)
        } catch (_: Exception) {
        }
        bound = false
        service = null
    }

    /// Send what Dart last asked for, now that the engine is connected.
    private fun flush() {
        if (service == null) return
        if (wantConsent) {
            wantConsent = false
            send(LinkContract.MSG_CONSENT, Bundle.EMPTY)
            Analytics.log("link", "consent_asked", emptyMap())
        }
        if (wantUp) {
            val cfg = wantConfig ?: return
            send(LinkContract.MSG_START, Bundle().apply { putString(LinkContract.K_CONFIG, cfg) })
            Analytics.log("link", "start", mapOf("bound" to true))
        } else {
            send(LinkContract.MSG_STOP, Bundle.EMPTY)
        }
    }

    private fun send(what: Int, data: Bundle) {
        val svc = service ?: return
        val msg = Message.obtain(null, what).apply {
            this.data = data
            replyTo = inbox
        }
        try {
            svc.send(msg)
        } catch (_: RemoteException) {
            service = null
        }
    }
}
