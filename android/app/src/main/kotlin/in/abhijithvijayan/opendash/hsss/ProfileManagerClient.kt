package `in`.abhijithvijayan.opendash.hsss

import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.content.ServiceConnection
import android.os.Binder
import android.os.Handler
import android.os.IBinder
import android.os.Looper
import android.os.Parcel
import `in`.abhijithvijayan.opendash.Analytics

/// HPMS (`com.olaelectric.profilemanagerservice`), `IProfileManagerService`.
///
/// `updateInt`, for the profile values behind indicator auto-off, "phone
/// calls on the dashboard" and the custom ride mode's switches, each named by its
/// `ProfileManagerCmd` constant. Stock HHMIC writes them the same way
/// (`TelephonyInfoManager.setPhoneCallAllowed` /
/// `setPhoneCallConsentAccepted`); HHMIS has no ClientCmd for them and only
/// replays them at unlock (`INT_PERSISTED_SYNC_CONTACT` / `_CONSENT`).
///
/// The hypercharger pair the stock dashboard calls at every boost or hyper
/// charger session: `getHyperChargePaymentStatus` (HPMS asks Ola, answers
/// later on an `IGenericNetworkCallResponse`) and
/// `sendHyperChargerDueStatus`, which HPMS hands to the vehicle parser as
/// CAN 0x439.
///
/// Transaction codes and ordinals are those of the HPMS installed on this
/// scooter, read before each call ([StockCallsReader]), or
/// [HpmsCalls.BUILTIN] when that cannot be read; `bt.stock_calls` says
/// which. The service is exported with no permission and checks no caller.
/// Bound for the one call and released, so HPMS sees a client only while
/// it is being asked something.
class ProfileManagerClient(private val context: Context) {
    companion object {
        val COMPONENT = ComponentName(HpmsCalls.PACKAGE, "${HpmsCalls.PACKAGE}.services.ProfileManagerService")
        private const val DESCRIPTOR = "com.olaelectric.pmservice.IProfileManagerService"
        private const val RESPONSE_DESCRIPTOR = "com.olaelectric.pmservice.IGenericNetworkCallResponse"
        private const val CALLBACKS_DESCRIPTOR = "com.olaelectric.pmservice.IProfileManagerCallbacks"
        private const val TIMEOUT_MS = 5000L

        /// HPMS answers the payment question after a call to Ola's servers.
        private const val PAYMENT_TIMEOUT_MS = 30_000L

        /// How long the two SOS sends wait for HPMS's own answer.
        private const val SOS_ANSWER_MS = 30_000L
    }

    private val main = Handler(Looper.getMainLooper())

    /// Main thread. [done] gets null on success, else what went wrong.
    fun updateInt(cmd: String, value: Int, done: (String?) -> Unit) {
        if (cmd !in HpmsCalls.ALLOWED || value !in 0..1) {
            done("not allowed")
            return
        }
        call(TIMEOUT_MS, done) { service, finish ->
            val calls = calls()
            val (code, ordinal) = HpmsCalls.updateInt(calls, cmd)
            transact(service, code) {
                writeInt(1)
                writeInt(ordinal)
                writeInt(value)
            }
            finish(null)
        }
    }

    /// Main thread: the custom mode's name ([HpmsCalls.updateString] says
    /// which value and what form). [done] gets null on success.
    fun updateString(cmd: String, value: String, done: (String?) -> Unit) {
        call(TIMEOUT_MS, done) { service, finish ->
            val (code, ordinal) = HpmsCalls.updateString(calls(), cmd, value)
            transact(service, code) {
                writeInt(1)
                writeInt(ordinal)
                writeString(value)
            }
            finish(null)
        }
    }

    /// Main thread. [status] is one of [HpmsCalls.DUE_STATUSES].
    fun sendDueStatus(status: Int, done: (String?) -> Unit) {
        if (status !in HpmsCalls.DUE_STATUSES) {
            done("not allowed")
            return
        }
        call(TIMEOUT_MS, done) { service, finish ->
            transact(service, HpmsCalls.dueStatus(calls(), status)) { writeInt(status) }
            finish(null)
        }
    }

    /// Main thread: stock `sendHCSocLimitTrigger`, the charge limit [soc]
    /// reached, as `sendClientAlertToCCM(HYPER_CHARGING_ALERT, soc)`.
    fun sendLimitAlert(soc: Int, done: (String?) -> Unit) {
        call(TIMEOUT_MS, done) { service, finish ->
            val (code, ordinal) = HpmsCalls.limitAlert(calls())
            transact(service, code) {
                writeInt(1)
                writeInt(ordinal)
                writeInt(soc)
            }
            finish(null)
        }
    }

    /// Main thread. [done] gets HPMS's answer (`always_allow`,
    /// `true2_showFTUX`, `offline_false`, ...), or null and what went wrong.
    fun paymentStatus(done: (String?, String?) -> Unit) {
        var answer: String? = null
        call(PAYMENT_TIMEOUT_MS, { error -> done(if (error == null) answer else null, error) }) { service, finish ->
            val calls = calls()
            val (success, failure) = HpmsCalls.responseCodes(calls)
            val response = object : Binder() {
                init {
                    attachInterface(null, RESPONSE_DESCRIPTOR)
                }

                override fun onTransact(code: Int, data: Parcel, reply: Parcel?, flags: Int): Boolean {
                    if (code != success && code != failure) return super.onTransact(code, data, reply, flags)
                    data.enforceInterface(RESPONSE_DESCRIPTOR)
                    val text = data.readString()
                    reply?.writeNoException()
                    // The failure text is HPMS's own message: never logged.
                    if (code == success) answer = text
                    finish(if (code == success) null else "failure")
                    return true
                }
            }
            transact(service, HpmsCalls.paymentStatus(calls)) { writeStrongBinder(response) }
        }
    }

    /// Main thread. The unlocking rider's profile type (stock compares it
    /// with "OWNER" at every unlock, `ProfileManagerServiceSingle.
    /// onScooterUnlocked`), from `getProfileData`. Only that one string
    /// leaves this class; nothing else of the profile is read on.
    fun profileType(done: (String?, String?) -> Unit) =
        rider { rider, error -> done(rider?.type, error) }

    /// Main thread. The rider HPMS has unlocked, as [HpmsCalls.Rider]: a
    /// digest of their id, their profile type and name, for OpenDash's
    /// settings per rider and the greeting. The id itself never leaves
    /// [HpmsCalls.riderOf].
    fun rider(done: (HpmsCalls.Rider?, String?) -> Unit) {
        var rider: HpmsCalls.Rider? = null
        call(TIMEOUT_MS, { error -> done(if (error == null) rider else null, error) }) { service, finish ->
            val code = calls().need(HpmsCalls.SERVICE, HpmsCalls.GET_PROFILE_DATA)
            val data = Parcel.obtain()
            val reply = Parcel.obtain()
            try {
                data.writeInterfaceToken(DESCRIPTOR)
                service.transact(code, data, reply, 0)
                reply.readException()
                rider = HpmsCalls.riderOf(reply.readInt(), HpmsCalls.Parcelled(reply))
            } finally {
                reply.recycle()
                data.recycle()
            }
            finish(null)
        }
    }

    /// One of [HpmsCalls.SOS], main thread. [done] gets the answer and null,
    /// or null and what went wrong: the setting for [HpmsCalls.GET_SOS_SETTING];
    /// for the two sends, HPMS's own answer (true for onSuccess, false for
    /// onFailure), or null when it gave none within [SOS_ANSWER_MS]. What
    /// HPMS says alongside (contacts, a location) is never read.
    fun sos(method: String, notify: Boolean, done: (Any?, String?) -> Unit) {
        if (method !in HpmsCalls.SOS) {
            done(null, "not allowed")
            return
        }
        var answered = false
        val token = Any()
        fun answer(value: Boolean?) {
            if (answered) return
            answered = true
            main.removeCallbacksAndMessages(token)
            done(value, null)
        }
        var setting: Any? = null
        call(TIMEOUT_MS, { error ->
            when {
                error != null -> done(null, error)
                method == HpmsCalls.GET_SOS_SETTING -> done(setting, null)
                else -> main.postAtTime({ answer(null) }, token, android.os.SystemClock.uptimeMillis() + SOS_ANSWER_MS)
            }
        }) { service, finish ->
            setting = sosCall(service, method, notify) { ok -> main.post { answer(ok) } }
            finish(null)
        }
    }

    /// One of [HpmsCalls.FENCE], main thread: the answer of an
    /// `isInside*` (true when HPMS has no such fence on), null for an
    /// alert; or what went wrong. [state] is the vehicle state the alert
    /// carries, as stock sends it.
    fun fence(method: String, alert: String?, state: Int, done: (Any?, String?) -> Unit) {
        if (method !in HpmsCalls.FENCE) {
            done(null, "not allowed")
            return
        }
        var value: Any? = null
        call(TIMEOUT_MS, { error -> done(if (error == null) value else null, error) }) { service, finish ->
            val (code, ordinal) = HpmsCalls.fence(calls(), method, alert)
            val data = Parcel.obtain()
            val reply = Parcel.obtain()
            try {
                data.writeInterfaceToken(DESCRIPTOR)
                if (ordinal != null) {
                    data.writeInt(1)
                    data.writeInt(ordinal)
                    data.writeInt(state)
                }
                service.transact(code, data, reply, 0)
                reply.readException()
                value = if (ordinal == null) reply.readInt() != 0 else null
            } finally {
                reply.recycle()
                data.recycle()
            }
            finish(null)
        }
    }

    /// Main thread: [HpmsCalls.SEND_TECH_PACK], as `writeTypedList` of
    /// `TechPackFeatureStatus` (name, enabled byte). [done] gets how many
    /// went, or null and what went wrong.
    fun sendTechPack(features: List<Pair<String, Boolean>>, done: (Int?, String?) -> Unit) {
        var sent: Int? = null
        call(TIMEOUT_MS, { error -> done(if (error == null) sent else null, error) }) { service, finish ->
            val (code, list) = HpmsCalls.techPackFeatures(calls(), features)
            transact(service, code) {
                writeInt(list.size)
                for ((name, on) in list) {
                    writeInt(1)
                    writeString(name)
                    writeByte(if (on) 1 else 0)
                }
            }
            sent = list.size
            finish(null)
        }
    }

    private var fenceConnection: ServiceConnection? = null

    /// Main thread. Subscribes to HPMS's fence pushes, as the stock
    /// dashboard does, and stays bound so a restarted HPMS is subscribed
    /// again. [onFence] gets the fence ("time" / "geo"), whether it is on,
    /// and HPMS's own "fresh" flag, on the main thread. Once per process.
    fun subscribeFences(onFence: (String, Boolean, Boolean) -> Unit) {
        if (fenceConnection != null) return
        val pushes = FencePushes(onFence)
        val connection = object : ServiceConnection {
            override fun onServiceConnected(name: ComponentName, service: IBinder) {
                Thread {
                    val result = try {
                        val (subscribe, time, geo) = HpmsCalls.fenceSubscription(calls())
                        pushes.codes = time to geo
                        transact(service, subscribe) {
                            writeString(context.packageName)
                            writeStrongBinder(pushes)
                        }
                        null
                    } catch (e: Exception) {
                        e.javaClass.simpleName
                    }
                    Analytics.log("safety", "fence_subscribe", mapOf("ok" to (result == null), "error" to result))
                }.start()
            }

            override fun onServiceDisconnected(name: ComponentName) {
                Analytics.log("safety", "fence_subscribe", mapOf("ok" to false, "error" to "disconnected"))
            }
        }
        fenceConnection = connection
        val ok = try {
            context.bindService(Intent().setComponent(COMPONENT), connection, Context.BIND_AUTO_CREATE)
        } catch (e: SecurityException) {
            false
        }
        if (!ok) {
            fenceConnection = null
            Analytics.log("safety", "fence_subscribe", mapOf("ok" to false, "error" to "bind refused"))
        }
    }

    /// The bridge is going: drop the held binding. HPMS keeps the last
    /// subscription under this package until a new one replaces it, or
    /// drops it once this process is gone.
    fun dispose() {
        val c = fenceConnection ?: return
        fenceConnection = null
        try {
            context.unbindService(c)
        } catch (_: IllegalArgumentException) {
        }
    }

    /// `IProfileManagerCallbacks`. HPMS calls every subscriber in turn and
    /// skips only a dead one, so this never throws back and always answers;
    /// every push but the two fence ones is answered unread (they carry
    /// contacts, places and passcode events).
    private inner class FencePushes(private val onFence: (String, Boolean, Boolean) -> Unit) : Binder() {
        @Volatile
        var codes: Pair<Int, Int>? = null

        init {
            attachInterface(null, CALLBACKS_DESCRIPTOR)
        }

        override fun onTransact(code: Int, data: Parcel, reply: Parcel?, flags: Int): Boolean {
            if (code == INTERFACE_TRANSACTION) return super.onTransact(code, data, reply, flags)
            try {
                val (time, geo) = codes ?: (-1 to -1)
                if (code == time || code == geo) {
                    data.enforceInterface(CALLBACKS_DESCRIPTOR)
                    val fields = HpmsCalls.Parcelled(data)
                    val present = data.readInt() != 0
                    val on = if (code == time) HpmsCalls.timeFenceOn(present, fields) else HpmsCalls.geoFenceOn(present, fields)
                    val fresh = data.readInt() != 0
                    if (on != null) main.post { onFence(if (code == time) "time" else "geo", on, fresh) }
                }
            } catch (_: Throwable) {
            }
            reply?.writeNoException()
            return true
        }
    }

    private fun sosCall(service: IBinder, method: String, notify: Boolean, onAnswer: (Boolean) -> Unit): Any? {
        val calls = calls()
        val code = HpmsCalls.sos(calls, method)
        val data = Parcel.obtain()
        val reply = Parcel.obtain()
        try {
            data.writeInterfaceToken(DESCRIPTOR)
            if (method == HpmsCalls.SEND_SAFE) data.writeInt(if (notify) 1 else 0)
            if (method != HpmsCalls.GET_SOS_SETTING) data.writeStrongBinder(Answer(calls, onAnswer))
            service.transact(code, data, reply, 0)
            reply.readException()
            return if (method == HpmsCalls.GET_SOS_SETTING) reply.readInt() != 0 else null
        } finally {
            reply.recycle()
            data.recycle()
        }
    }

    /// `ILocationApiCallback`: only which of its two methods HPMS called.
    private class Answer(private val calls: StockCalls, private val onAnswer: (Boolean) -> Unit) : Binder() {
        override fun onTransact(code: Int, data: Parcel, reply: Parcel?, flags: Int): Boolean {
            val ok = when (code) {
                calls.code(HpmsCalls.CALLBACK, HpmsCalls.ON_SUCCESS) -> true
                calls.code(HpmsCalls.CALLBACK, HpmsCalls.ON_FAILURE) -> false
                else -> return super.onTransact(code, data, reply, flags)
            }
            onAnswer(ok)
            reply?.writeNoException()
            return true
        }
    }

    private var readCalls: StockCalls? = null

    /// Read from the installed HPMS once per process (the fence check runs
    /// at every stop); a failed read falls back to the built-in numbers and
    /// is tried again next time.
    private fun calls(): StockCalls = readCalls ?: HpmsCalls.resolve(StockCallsReader.hpms(context)).also {
        Analytics.log(
            "bt", "stock_calls",
            mapOf("service" to "hpms", "source" to it.source, "differs" to it.differences(HpmsCalls.BUILTIN)),
        )
        if (it.source == StockCalls.READ) readCalls = it
    }

    /// Binds HPMS, runs [work] on a thread of its own (the calls block, and
    /// reading the service's classes is disk work), and releases it once
    /// [work] calls its `finish`, from any thread, or after [timeoutMs].
    private fun call(
        timeoutMs: Long,
        done: (String?) -> Unit,
        work: (IBinder, finish: (String?) -> Unit) -> Unit,
    ) {
        var finished = false
        lateinit var connection: ServiceConnection
        fun finish(error: String?) {
            if (finished) return
            finished = true
            main.removeCallbacksAndMessages(connection)
            try {
                context.unbindService(connection)
            } catch (_: IllegalArgumentException) {
            }
            done(error)
        }
        val finishAnyThread: (String?) -> Unit = { error -> main.post { finish(error) } }
        connection = object : ServiceConnection {
            override fun onServiceConnected(name: ComponentName, service: IBinder) {
                Thread {
                    try {
                        work(service, finishAnyThread)
                    } catch (e: Exception) {
                        finishAnyThread(e.toString())
                    }
                }.start()
            }

            override fun onServiceDisconnected(name: ComponentName) = finish("disconnected")

            override fun onNullBinding(name: ComponentName) = finish("null binding")
        }
        val ok = try {
            context.bindService(Intent().setComponent(COMPONENT), connection, Context.BIND_AUTO_CREATE)
        } catch (e: SecurityException) {
            false
        }
        if (!ok) {
            finish("bind refused")
            return
        }
        main.postAtTime({ finish("timeout") }, connection, android.os.SystemClock.uptimeMillis() + timeoutMs)
    }

    private inline fun transact(service: IBinder, code: Int, write: Parcel.() -> Unit) {
        val data = Parcel.obtain()
        val reply = Parcel.obtain()
        try {
            data.writeInterfaceToken(DESCRIPTOR)
            data.write()
            service.transact(code, data, reply, 0)
            reply.readException()
        } finally {
            reply.recycle()
            data.recycle()
        }
    }
}
