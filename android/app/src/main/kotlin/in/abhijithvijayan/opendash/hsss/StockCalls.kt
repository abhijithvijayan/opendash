package `in`.abhijithvijayan.opendash.hsss

/// The numbers behind the stock names OpenDash uses on one service: per
/// table (an AIDL interface, or an enum), each name's transaction code or
/// ordinal. Dart sends names; a number is looked up here, in the table of
/// the service installed on this scooter when that could be read
/// ([source] `read`), else in the built-in one (`builtin`).
///
/// A name the table does not have has no number: nothing is guessed from
/// the built-in table once the service itself has been read.
class StockCalls(val source: String, private val tables: Map<String, Map<String, Int>>) {
    companion object {
        const val READ = "read"
        const val BUILTIN = "builtin"

        fun of(builtin: Map<String, Map<String, Int>>, read: Map<String, Map<String, Int>>?) =
            if (read == null) StockCalls(BUILTIN, builtin) else StockCalls(READ, read)
    }

    fun code(table: String, name: String): Int? = tables[table]?.get(name)

    fun need(table: String, name: String): Int =
        code(table, name) ?: throw NoSuchMethodException("$table.$name is not in this scooter's service")

    /// Every name of [builtin] whose number here is another one, or which
    /// is not here at all (`read` null): what goes to the log on each bind.
    fun differences(builtin: Map<String, Map<String, Int>>): List<Map<String, Any?>> =
        builtin.flatMap { (table, names) ->
            names.filter { (name, number) -> code(table, name) != number }
                .map { (name, number) -> mapOf("name" to "$table.$name", "builtin" to number, "read" to code(table, name)) }
        }
}

/// HSSS (`com.olaelectric.connectivityservice`): the four interfaces
/// `SystemSettingsClient` speaks, by stock method name.
object HsssCalls {
    const val PACKAGE = "com.olaelectric.connectivityservice"
    const val CLASSES = "com.olaelectric.systemsettings"
    const val SYSTEM = "ISystemSettings"
    const val BLUETOOTH = "IBluetoothSettings"
    const val PAIRING = "IPairingStatusUpdate"
    const val CALL = "ICallState"
    val INTERFACES = listOf(SYSTEM, BLUETOOTH, PAIRING, CALL)

    const val GET_BLUETOOTH_SETTINGS = "getBluetoothSettings"
    const val SET_BT_INFO_MANAGER = "setBTInfoManager"
    const val REGISTER_RECEIVERS = "registerReceivers"
    const val SUBSCRIBE_CALL_STATUS = "subscribeCallStatusCallback"
    const val ON_CALL_STATE_CHANGED = "onCallStateChanged"
    const val ON_CALL_AUTO_REJECTED = "onCallAutoRejected"

    /// The data calls `hsss_bluetooth.dart` builds (a test compares the two
    /// lists). Not here, and so never sent whatever the service's table
    /// says: `unregisterReceivers` and `unregisterAllBtProfiles`, which
    /// silence HSSS for every client, and `pairingPopUp`, which always
    /// throws.
    val ALLOWED = setOf(
        "enableBT", "isBtEnabled", "pairingAction", "forgetDevice", "disconnectDevice", "disconnectBTProfile", "connectDevice", "callAction",
        "registerAllBtProfiles", "setScanMode", "setAllBtProfilesPriority", "getBondedDevices", "isBTProfileNull",
        "getConnectionState", "getScanMode", "enablePhoneCalls",
        "setAudioRouteAllowed", "connectAudio", "disconnectAudio", "getAudioState", "syncPhonebookAgain",
        "setDiscoverableName",
    )

    /// `IPairingStatusUpdate` methods as the events Dart hears.
    val PAIRING_EVENTS = mapOf(
        "disablePairingPopUp" to "dismiss",
        "showPairFailPopUp" to "fail",
        "updateBTPairingPin" to "pin",
        "enablePairingPopUp" to "popup",
    )

    /// The numbers in HSSS 4.6.x, which the 5.0.2 dashboard's copy of the
    /// interfaces also has.
    val BUILTIN = mapOf(
        SYSTEM to mapOf(GET_BLUETOOTH_SETTINGS to 6),
        BLUETOOTH to mapOf(
            SET_BT_INFO_MANAGER to 0x2,
            REGISTER_RECEIVERS to 0x4,
            SUBSCRIBE_CALL_STATUS to 0x2c,
            "enableBT" to 0x8,
            "isBtEnabled" to 0xa,
            "pairingAction" to 0xb,
            "forgetDevice" to 0x15,
            "disconnectBTProfile" to 0x13,
            "disconnectDevice" to 0x16,
            "connectDevice" to 0x17,
            "callAction" to 0x18,
            "registerAllBtProfiles" to 0x19,
            "setScanMode" to 0x1c,
            "setAllBtProfilesPriority" to 0x1f,
            "getBondedDevices" to 0x25,
            "isBTProfileNull" to 0x33,
            "getConnectionState" to 0x35,
            "getScanMode" to 0x37,
            "enablePhoneCalls" to 0x38,
            "setAudioRouteAllowed" to 0x2d,
            "connectAudio" to 0x2e,
            "disconnectAudio" to 0x2f,
            "getAudioState" to 0x30,
            "syncPhonebookAgain" to 0x3a,
            "setDiscoverableName" to 0x2a,
        ),
        PAIRING to mapOf("disablePairingPopUp" to 1, "showPairFailPopUp" to 2, "updateBTPairingPin" to 3, "enablePairingPopUp" to 4),
        CALL to mapOf(ON_CALL_STATE_CHANGED to 1, ON_CALL_AUTO_REJECTED to 2),
    )

    fun resolve(read: Map<String, Map<String, Int>>?) = StockCalls.of(BUILTIN, read)

    /// The code of a data call Dart asked for by name. Throws for a name
    /// outside [ALLOWED], and for one this scooter's service does not have.
    fun dataCall(calls: StockCalls, method: String): Int {
        require(method in ALLOWED) { "$method is not allowed" }
        return calls.need(BLUETOOTH, method)
    }

    /// The pairing callback's transaction codes on this service, each with
    /// its event.
    fun pairingEvents(calls: StockCalls): Map<Int, String> =
        PAIRING_EVENTS.mapNotNull { (method, event) -> calls.code(PAIRING, method)?.let { it to event } }.toMap()
}

/// HPMS (`com.olaelectric.profilemanagerservice`): `updateInt` and the
/// profile values OpenDash writes, by `ProfileManagerCmd` name: indicator
/// auto-off, which the stock dashboard saves itself on the vehicle
/// service's answer (`SettingsInfoManager.onVehicleFeatureToggleUpdate`
/// case 10; the service does not save it), the two
/// behind "calls on the dashboard", and the custom ride mode's two
/// switches (MoveOS 5), which the stock dashboard keeps there and the
/// vehicle service replays from at every unlock
/// (`ProfileManagerServiceSingle.setPersistedCustomRideToggle` /
/// `setPersistedDefaultRideToggle`).
object HpmsCalls {
    const val PACKAGE = "com.olaelectric.profilemanagerservice"
    const val CLASSES = "com.olaelectric.pmservice"
    const val SERVICE = "IProfileManagerService"
    const val CMD = "ProfileManagerCmd"
    const val UPDATE_INT = "updateInt"
    const val UPDATE_STRING = "updateString"

    /// The one text value OpenDash writes: the custom mode's name, as the
    /// stock dashboard leaves it (capitals, 1-8 characters, a letter in it;
    /// OpenDash's keys give letters, digits and spaces). MoveOS 5 only, so
    /// it goes only with numbers read from the scooter.
    const val CUSTOM_RIDE_NAME = "STR_CUSTOM_RIDE_MODE_NAME"
    private val CUSTOM_RIDE_NAME_FORM = Regex("^(?=.*[A-Z])[A-Z0-9 ]{1,8}$")
    const val RESPONSE = "IGenericNetworkCallResponse"
    const val PAYMENT_STATUS = "getHyperChargePaymentStatus"
    const val DUE_STATUS = "sendHyperChargerDueStatus"

    /// `ChargingDueStatus` (SNA 0, DUES_PENDING 1, DUES_PAID 2,
    /// CONNECTION_FAILED 3): HPMS passes it to the vehicle as CAN 0x439.
    /// OpenDash sends the three the stock dashboard sends; DUES_PENDING
    /// also stops the charge.
    const val DUES_SNA = 0
    const val DUES_PENDING = 1
    const val DUES_PAID = 2
    val DUE_STATUSES = setOf(DUES_SNA, DUES_PENDING, DUES_PAID)

    /// `sendHCSocLimitTrigger` on the stock dashboard: the charge limit was
    /// reached, told to Ola as this alert with the limit.
    const val LIMIT_ALERT = "HYPER_CHARGING_ALERT"

    const val GET_PROFILE_DATA = "getProfileData"

    /// One field after another, as HPMS writes them: a `getProfileData`
    /// reply, or a pushed `TimeFenceData` / `GeoFenceData` (the only users of
    /// [double]).
    interface Fields {
        fun string(): String?
        fun int(): Int
        fun double(): Double = throw UnsupportedOperationException("no doubles here")
    }

    class Parcelled(private val p: android.os.Parcel) : Fields {
        override fun string(): String? = p.readString()
        override fun int(): Int = p.readInt()
        override fun double(): Double = p.readDouble()
    }

    /// The rider who unlocked: [key] a digest of HPMS's id for them, never
    /// the id; [type] their profile type (`OWNER`, `SECONDARY`); [name]
    /// their profile name, for the greeting only (never logged or stored).
    data class Rider(val key: String?, val type: String?, val name: String? = null)

    const val NAME_MAX = 24

    private fun nameOf(raw: String?): String? {
        val clean = raw?.filterNot { it.isISOControl() }?.trim() ?: return null
        if (clean.isEmpty()) return null
        val cps = clean.codePointCount(0, clean.length)
        return if (cps <= NAME_MAX) clean else clean.substring(0, clean.offsetByCodePoints(0, NAME_MAX)).trimEnd()
    }

    private val TYPE = Regex("[A-Z_]{1,24}")

    /// The rider from a `getProfileData` reply past its exception header,
    /// whose first int [present] is 0 for no profile. `UserProfileData`
    /// starts the same in HPMS 4.6.13, 5.0.0 and 7.1.9: `utmUuid`,
    /// `udaUuid` (`GetCurrentUserUseCase.getCurrentUserUuid`), `name`, 4
    /// more strings, 25 ints, 8 strings, 7 ints, then `profileType`. Nothing
    /// else is kept.
    fun riderOf(present: Int, fields: Fields): Rider? {
        if (present == 0) return null
        val utm = fields.string()
        val uda = fields.string()
        val name = fields.string()
        repeat(4) { fields.string() }
        repeat(25) { fields.int() }
        repeat(8) { fields.string() }
        repeat(7) { fields.int() }
        val type = fields.string()?.takeIf { TYPE.matches(it) }
        val id = uda?.takeIf { it.isNotBlank() } ?: utm?.takeIf { it.isNotBlank() }
        return Rider(id?.let(::riderKey), type, nameOf(name))
    }

    fun riderKey(id: String): String =
        java.security.MessageDigest.getInstance("SHA-256").digest("opendash.rider:$id".toByteArray())
            .take(8).joinToString("") { "%02x".format(it) }

    /// The profile type from a `getProfileData` reply past its exception
    /// header; null for no profile.
    fun profileTypeOf(reply: android.os.Parcel): String? = riderOf(reply.readInt(), Parcelled(reply))?.type

    /// The only profile values OpenDash writes.
    val ALLOWED = setOf(
        "INT_AUTO_INDICATOR",
        "INT_SYNC_CONTACTS",
        "INT_SYNC_CONTACTS_PERMISSION",
        "INT_CUSTOM_RIDE_MODE",
        "INT_DEFAULT_RIDE_MODE",
    )

    /// The numbers in HPMS 4.6.x; 5.0.0 and 7.1.9 have the same. The custom ride mode's two are not here on purpose: 4.6.x has
    /// no such values, so they are written only with numbers read from the
    /// service installed on the scooter.
    val BUILTIN = mapOf(
        SERVICE to mapOf(UPDATE_INT to 8, PAYMENT_STATUS to 39, DUE_STATUS to 42),
        CMD to mapOf("INT_AUTO_INDICATOR" to 16, "INT_SYNC_CONTACTS" to 38, "INT_SYNC_CONTACTS_PERMISSION" to 39),
        RESPONSE to mapOf("onSuccess" to 1, "onFailure" to 2),
    )

    /// The MoveOS 5 Emergency SOS calls the stock dashboard makes after an
    /// accident (`VehicleInfoManager.handleAccidentScreen`, `onSOSTimerFinised`,
    /// ACTION_IMSAFE_CONFIRMED / ACTION_SAFE_CLICKED). Not in [BUILTIN]:
    /// 4.6.x has none, so they go only with numbers read from the scooter.
    const val GET_SOS_SETTING = "getEmergencySOSSetting"
    const val SEND_SOS = "sendSOSToContacts"
    const val SEND_SAFE = "sendMarkAsSafeToContacts"
    val SOS = setOf(GET_SOS_SETTING, SEND_SOS, SEND_SAFE)

    /// HPMS's answer to [SEND_SOS] and [SEND_SAFE]; read when the class is
    /// there, never needed to send.
    const val CALLBACK = "ILocationApiCallback"
    const val ON_SUCCESS = "onSuccess"
    const val ON_FAILURE = "onFailure"

    /// The parental fence calls stock `ParentalControlInfoManager` makes:
    /// HPMS decides inside or outside, and tells the owner's app. Like the
    /// SOS calls, they go only with numbers read from the scooter.
    const val INSIDE_TIME_FENCE = "isInsideTimeFence"
    const val INSIDE_GEO_FENCE = "isInsideGeoFence"
    const val SEND_ALERT = "sendClientAlertToCCM"
    val FENCE = setOf(INSIDE_TIME_FENCE, INSIDE_GEO_FENCE, SEND_ALERT)

    /// `ClientAlertType`, of which only the two fence alerts are sent.
    const val ALERT = "ClientAlertType"
    val ALERTS = setOf("TIME_FENCE_ALERT", "GEO_FENCE_ALERT")

    /// The pushes stock `ProfileManagerServiceSingle` subscribes to
    /// (`subscribeProfileMangerCallbacks`, keyed by package, so the stock
    /// dashboard's own subscription stays). Only the two fence pushes are
    /// read, and of them only whether a fence is on; every other push is
    /// answered unread. Numbers only from the service on the scooter.
    const val SUBSCRIBE = "subscribeProfileMangerCallbacks"
    const val CALLBACKS = "IProfileManagerCallbacks"
    const val TIME_FENCE_DATA = "sendTimeFenceData"
    const val GEO_FENCE_DATA = "sendGeoFenceData"

    /// 5.0.x's dashboard hands HPMS every feature it read from
    /// `tech_pack_config.json` with whether it is on
    /// (`ProfileManagerServiceSingle.sendTechPackDetails`), and HPMS resets
    /// the stored settings of the ones that are off. Names go as
    /// `TechPackFeatures` names; only with numbers read from the scooter.
    const val SEND_TECH_PACK = "sendTechPackFeatures"
    const val TECH_PACK_FEATURES = "TechPackFeatures"

    /// [SEND_TECH_PACK]'s code and the list as it may go: cut at the first
    /// name this HPMS does not know, as 5.0.x stops reading the file there
    /// (an unknown name would throw inside HPMS).
    fun techPackFeatures(calls: StockCalls, features: List<Pair<String, Boolean>>): Pair<Int, List<Pair<String, Boolean>>> {
        val code = calls.need(SERVICE, SEND_TECH_PACK)
        val known = features.takeWhile { calls.code(TECH_PACK_FEATURES, it.first) != null }
        return code to known
    }

    /// [SUBSCRIBE]'s code and the two push codes (time, geo).
    fun fenceSubscription(calls: StockCalls): Triple<Int, Int, Int> = Triple(
        calls.need(SERVICE, SUBSCRIBE),
        calls.need(CALLBACKS, TIME_FENCE_DATA),
        calls.need(CALLBACKS, GEO_FENCE_DATA),
    )

    fun resolve(read: Map<String, Map<String, Int>>?) = StockCalls.of(BUILTIN, read)

    /// The transaction code of a fence call and, for an alert, the ordinal
    /// of [alert]. Throws for anything else, and for a name this scooter's
    /// service does not have.
    fun fence(calls: StockCalls, method: String, alert: String?): Pair<Int, Int?> {
        require(method in FENCE) { "$method is not allowed" }
        if (method != SEND_ALERT) return calls.need(SERVICE, method) to null
        require(alert in ALERTS) { "$alert is not allowed" }
        return calls.need(SERVICE, method) to calls.need(ALERT, alert!!)
    }

    /// The transaction code of an Emergency SOS call. Throws for any other
    /// name, and for one this scooter's service does not have.
    fun sos(calls: StockCalls, method: String): Int {
        require(method in SOS) { "$method is not allowed" }
        return calls.need(SERVICE, method)
    }

    /// `updateInt`'s transaction code and the ordinal of [cmd]. Throws for
    /// a value outside [ALLOWED], and for a name this scooter's service
    /// does not have.
    fun updateInt(calls: StockCalls, cmd: String): Pair<Int, Int> {
        require(cmd in ALLOWED) { "$cmd is not allowed" }
        return calls.need(SERVICE, UPDATE_INT) to calls.need(CMD, cmd)
    }

    /// `updateString`'s transaction code and the ordinal of [cmd]. Throws for
    /// anything but [CUSTOM_RIDE_NAME] with a name in stock's form, and for
    /// a name this scooter's service does not have.
    fun updateString(calls: StockCalls, cmd: String, value: String): Pair<Int, Int> {
        require(cmd == CUSTOM_RIDE_NAME) { "$cmd is not allowed" }
        require(CUSTOM_RIDE_NAME_FORM.matches(value)) { "not a name stock would take" }
        return calls.need(SERVICE, UPDATE_STRING) to calls.need(CMD, cmd)
    }

    fun paymentStatus(calls: StockCalls): Int = calls.need(SERVICE, PAYMENT_STATUS)

    /// The answer's codes: onSuccess, onFailure.
    fun responseCodes(calls: StockCalls): Pair<Int, Int> = calls.need(RESPONSE, "onSuccess") to calls.need(RESPONSE, "onFailure")

    fun dueStatus(calls: StockCalls, status: Int): Int {
        require(status in DUE_STATUSES) { "due status $status is not allowed" }
        return calls.need(SERVICE, DUE_STATUS)
    }

    /// Whether a pushed time fence is on: null for a push stock ignores
    /// (no data, or an empty window), so the last one stands. The window
    /// itself is read past, never kept.
    fun timeFenceOn(present: Boolean, f: Fields): Boolean? {
        if (!present) return null
        val start = f.string()
        val end = f.string()
        val days = f.string()
        val on = f.int() != 0
        return if (start.isNullOrEmpty() || end.isNullOrEmpty() || days.isNullOrEmpty()) null else on
    }

    /// The same for a geo fence: a zero position or radius is ignored.
    fun geoFenceOn(present: Boolean, f: Fields): Boolean? {
        if (!present) return null
        val lat = f.double()
        val lng = f.double()
        val radius = f.int()
        val on = f.int() != 0
        return if (lat == 0.0 || lng == 0.0 || radius == 0) null else on
    }

    /// [SEND_ALERT]'s transaction code and the ordinal of [LIMIT_ALERT];
    /// only from the service installed on the scooter.
    fun limitAlert(calls: StockCalls): Pair<Int, Int> = calls.need(SERVICE, SEND_ALERT) to calls.need(ALERT, LIMIT_ALERT)
}
