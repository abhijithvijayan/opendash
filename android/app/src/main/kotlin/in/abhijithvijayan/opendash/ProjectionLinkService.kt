package `in`.abhijithvijayan.opendash

import android.app.Service
import android.content.Intent
import android.os.Bundle
import android.os.Handler
import android.os.IBinder
import android.os.Looper
import android.os.Message
import android.os.Messenger
import android.os.RemoteException
import `in`.abhijithvijayan.opendash.projection.ProjectionContract
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel

/// OpenDash's end of the link to its projection apps, OpenDash Auto and
/// OpenDash Play ([ProjectionContract]). A relay only: what is sent to the
/// phone and what is done with what the phone sends is Dart's
/// (`lib/state/projection_link.dart`). Main thread only.
object ProjectionLink {
    private const val CHANNEL = "in.abhijithvijayan.opendash.projection"
    private const val MAX_TEXT = 160

    private var channel: MethodChannel? = null
    private var messenger: BinaryMessenger? = null

    private class Client(val replyTo: Messenger, val version: Int, val build: Int, var session: String?, var soundOnPhone: Boolean)

    /// By [ProjectionContract.K_APP]: one link per projection app.
    private val clients = LinkedHashMap<String, Client>()

    /// The last snapshot Dart gave, sent to each app as it says hello.
    private var vehicle: Bundle? = null

    fun attach(messenger: BinaryMessenger) {
        this.messenger = messenger
        channel = MethodChannel(messenger, CHANNEL).also {
            it.setMethodCallHandler { call, result ->
                when (call.method) {
                    "vehicle" -> {
                        val bundle = bundleOf(call.arguments as? Map<*, *> ?: emptyMap<String, Any?>())
                        vehicle = bundle
                        broadcast(bundle)
                        result.success(clients.size)
                    }
                    // A Dart that started after the apps bound (a recreated
                    // activity) learns who is here and in what state.
                    "clients" -> result.success(
                        clients.map { (app, c) ->
                            mapOf("app" to app, "version" to c.version, "build" to c.build, "session" to c.session, "soundOnPhone" to c.soundOnPhone)
                        },
                    )
                    else -> result.notImplemented()
                }
            }
        }
    }

    /// Only the engine that attached: a retired second dashboard going away
    /// must not cut off the live one.
    fun detach(messenger: BinaryMessenger) {
        if (this.messenger !== messenger) return
        this.messenger = null
        channel?.setMethodCallHandler(null)
        channel = null
    }

    fun handle(msg: Message) {
        val data = msg.data ?: Bundle.EMPTY
        val app = senderApp(data.getString(ProjectionContract.K_APP), msg.replyTo?.binder, clients.mapValues { it.value.replyTo.binder })
            ?: return
        when (msg.what) {
            ProjectionContract.MSG_HELLO -> {
                val reply = msg.replyTo ?: return
                val client = Client(
                    reply,
                    data.getInt(ProjectionContract.K_VERSION, 0),
                    data.getInt(ProjectionContract.K_BUILD, 0),
                    clients[app]?.session,
                    clients[app]?.soundOnPhone ?: false,
                )
                clients[app] = client
                try {
                    reply.binder.linkToDeath({ Handler(Looper.getMainLooper()).post { drop(app, reply, "died") } }, 0)
                } catch (_: RemoteException) {
                    drop(app, reply, "died")
                    return
                }
                send(app, client, ProjectionContract.MSG_WELCOME, Bundle().apply { putInt(ProjectionContract.K_VERSION, ProjectionContract.VERSION) })
                vehicle?.let { send(app, client, ProjectionContract.MSG_VEHICLE, it) }
                toDart("hello", mapOf("app" to app, "version" to client.version, "build" to client.build))
            }
            ProjectionContract.MSG_SESSION -> {
                val session = data.getString(ProjectionContract.K_SESSION)?.take(32) ?: return
                val soundOnPhone = data.getBoolean(ProjectionContract.K_SOUND_ON_PHONE, false)
                clients[app]?.let {
                    it.session = session
                    it.soundOnPhone = soundOnPhone
                }
                toDart("session", mapOf("app" to app, "session" to session, "soundOnPhone" to soundOnPhone))
            }
            ProjectionContract.MSG_NAV -> toDart(
                "nav",
                mapOf(
                    "app" to app,
                    "maneuver" to data.getString(ProjectionContract.K_NAV_MANEUVER)?.take(32),
                    "instruction" to data.getString(ProjectionContract.K_NAV_INSTRUCTION)?.take(MAX_TEXT),
                    "road" to data.getString(ProjectionContract.K_NAV_ROAD)?.take(MAX_TEXT),
                    "turn_m" to intOrNull(data, ProjectionContract.K_NAV_TURN_DISTANCE_M),
                    "remaining_m" to intOrNull(data, ProjectionContract.K_NAV_REMAINING_M),
                    "remaining_s" to intOrNull(data, ProjectionContract.K_NAV_REMAINING_S),
                ),
            )
            ProjectionContract.MSG_NAV_END -> toDart("navEnd", mapOf("app" to app))
            ProjectionContract.MSG_EVENT -> toDart(
                "event",
                mapOf(
                    "app" to app,
                    "event" to data.getString(ProjectionContract.K_EVENT)?.take(48),
                    "detail" to data.getString(ProjectionContract.K_DETAIL)?.take(MAX_TEXT),
                ),
            )
        }
    }

    /// Every app let go of the service: none is linked any more.
    fun unboundAll() {
        for ((app, c) in clients.entries.toList()) drop(app, c.replyTo, "unbound")
    }

    private fun drop(app: String, replyTo: Messenger, why: String) {
        val c = clients[app] ?: return
        if (c.replyTo != replyTo) return
        clients.remove(app)
        // Dart stops sending with nobody linked: what is kept would be old by
        // the next hello, and an old "locked" would end that session.
        if (clients.isEmpty()) vehicle = null
        toDart("gone", mapOf("app" to app, "why" to why))
    }

    private fun broadcast(bundle: Bundle) {
        for ((app, c) in clients.entries.toList()) send(app, c, ProjectionContract.MSG_VEHICLE, bundle)
    }

    private fun send(app: String, c: Client, what: Int, data: Bundle) {
        try {
            c.replyTo.send(Message.obtain(null, what).apply { this.data = Bundle(data) })
        } catch (_: RemoteException) {
            drop(app, c.replyTo, "dead")
        }
    }

    private fun toDart(method: String, args: Map<String, Any?>) {
        try {
            channel?.invokeMethod(method, args)
        } catch (_: Exception) {
        }
    }

    private fun intOrNull(data: Bundle, key: String): Int? =
        when (val v = data.get(key)) {
            is Int -> v
            is Long -> v.coerceIn(Int.MIN_VALUE.toLong(), Int.MAX_VALUE.toLong()).toInt()
            is Double -> v.toInt()
            else -> null
        }

    private val intKeys = setOf(ProjectionContract.K_BATTERY_PCT, ProjectionContract.K_CAPACITY_WH)
    private val doubleKeys = setOf(ProjectionContract.K_RANGE_KM, ProjectionContract.K_WH_PER_KM, ProjectionContract.K_SPEED_KMH)

    /// Each key with the type the contract gives it: Dart's numbers come as
    /// Int, Long or Double by their value, not by what the phone expects.
    private fun bundleOf(map: Map<*, *>): Bundle = Bundle().apply {
        for ((k, v) in map) {
            val key = k as? String ?: continue
            when {
                v is Number && key in intKeys -> putInt(key, v.toInt())
                v is Number && key in doubleKeys -> putDouble(key, v.toDouble())
                v is Boolean -> putBoolean(key, v)
                v is String -> putString(key, v)
            }
        }
    }
}

/// Bound by OpenDash Auto and OpenDash Play while they run; guarded by [ProjectionContract.PERMISSION] (signature) in the
/// manifest, so only an app signed with OpenDash's key gets here.
class ProjectionLinkService : Service() {
    private val inbox = Messenger(Handler(Looper.getMainLooper()) { msg ->
        ProjectionLink.handle(msg)
        true
    })

    override fun onBind(intent: Intent?): IBinder = inbox.binder

    override fun onUnbind(intent: Intent?): Boolean {
        ProjectionLink.unboundAll()
        return false
    }
}

/// Which app sent a message: the name it gives ([ProjectionContract.K_APP],
/// required on hello), or else the app whose hello came with the same reply
/// channel. OpenAuto and OpenPlay name themselves on hello only, so every
/// later session and turn was dropped until this (emulator run 2026-12-24).
internal fun senderApp(named: String?, replyTo: Any?, linked: Map<String, Any?>): String? {
    named?.take(32)?.let { return it }
    if (replyTo == null) return null
    return linked.entries.firstOrNull { it.value == replyTo }?.key
}
