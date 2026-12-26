package `in`.abhijithvijayan.opendash.hsss

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertThrows
import org.junit.Assert.assertTrue
import org.junit.Test

class StockCallsTest {
    private val builtin = HsssCalls.resolve(null)

    /// HSSS as read, with [changes] laid over the built-in tables: a null
    /// number takes the name out.
    private fun read(table: String, vararg changes: Pair<String, Int?>): StockCalls {
        val tables = HsssCalls.BUILTIN.toMutableMap()
        val names = tables.getValue(table).toMutableMap()
        for ((name, number) in changes) if (number == null) names.remove(name) else names[name] = number
        tables[table] = names
        return HsssCalls.resolve(tables)
    }

    @Test
    fun `the built-in HSSS numbers are the ones OpenDash has always sent`() {
        assertEquals(StockCalls.BUILTIN, builtin.source)
        assertEquals(6, builtin.need(HsssCalls.SYSTEM, HsssCalls.GET_BLUETOOTH_SETTINGS))
        assertEquals(0x2, builtin.need(HsssCalls.BLUETOOTH, HsssCalls.SET_BT_INFO_MANAGER))
        assertEquals(0x4, builtin.need(HsssCalls.BLUETOOTH, HsssCalls.REGISTER_RECEIVERS))
        assertEquals(0x2c, builtin.need(HsssCalls.BLUETOOTH, HsssCalls.SUBSCRIBE_CALL_STATUS))
        val data = mapOf(
            "enableBT" to 0x8, "isBtEnabled" to 0xa, "pairingAction" to 0xb, "forgetDevice" to 0x15,
            "disconnectBTProfile" to 0x13, "disconnectDevice" to 0x16, "connectDevice" to 0x17, "callAction" to 0x18, "registerAllBtProfiles" to 0x19,
            "setScanMode" to 0x1c, "setAllBtProfilesPriority" to 0x1f, "getBondedDevices" to 0x25, "isBTProfileNull" to 0x33,
            "getConnectionState" to 0x35, "getScanMode" to 0x37, "enablePhoneCalls" to 0x38,
            "setAudioRouteAllowed" to 0x2d, "connectAudio" to 0x2e, "disconnectAudio" to 0x2f, "getAudioState" to 0x30,
            "syncPhonebookAgain" to 0x3a, "setDiscoverableName" to 0x2a,
        )
        assertEquals(data.keys, HsssCalls.ALLOWED)
        assertEquals(data, HsssCalls.ALLOWED.associateWith { HsssCalls.dataCall(builtin, it) })
        assertEquals(mapOf(1 to "dismiss", 2 to "fail", 3 to "pin", 4 to "popup"), HsssCalls.pairingEvents(builtin))
        assertEquals(1, builtin.code(HsssCalls.CALL, HsssCalls.ON_CALL_STATE_CHANGED))
        assertEquals(2, builtin.code(HsssCalls.CALL, HsssCalls.ON_CALL_AUTO_REJECTED))
        assertEquals(HsssCalls.INTERFACES.toSet(), HsssCalls.BUILTIN.keys)
    }

    @Test
    fun `the built-in HPMS numbers are the ones OpenDash has always sent`() {
        val hpms = HpmsCalls.resolve(null)
        assertEquals(8 to 38, HpmsCalls.updateInt(hpms, "INT_SYNC_CONTACTS"))
        assertEquals(8 to 39, HpmsCalls.updateInt(hpms, "INT_SYNC_CONTACTS_PERMISSION"))
    }

    @Test
    fun `the custom ride mode's switches are written only with numbers read from the scooter`() {
        for (cmd in listOf("INT_CUSTOM_RIDE_MODE", "INT_DEFAULT_RIDE_MODE")) {
            assertThrows(cmd, NoSuchMethodException::class.java) { HpmsCalls.updateInt(HpmsCalls.resolve(null), cmd) }
        }
        val read = HpmsCalls.resolve(
            mapOf(
                HpmsCalls.SERVICE to mapOf("updateInt" to 8),
                HpmsCalls.CMD to mapOf("INT_CUSTOM_RIDE_MODE" to 64, "INT_DEFAULT_RIDE_MODE" to 65),
            ),
        )
        assertEquals(8 to 64, HpmsCalls.updateInt(read, "INT_CUSTOM_RIDE_MODE"))
        assertEquals(8 to 65, HpmsCalls.updateInt(read, "INT_DEFAULT_RIDE_MODE"))
        assertThrows(IllegalArgumentException::class.java) { HpmsCalls.updateInt(read, "INT_CUSTOM_RIDE_SPEED") }
    }

    @Test
    fun `the tech-pack list goes only with numbers read from the scooter, cut at a name it does not know`() {
        val list = listOf("DIY_MODE" to false, "MOODS" to true, "NOT_A_FEATURE" to false, "CALLING" to true)
        assertThrows(NoSuchMethodException::class.java) { HpmsCalls.techPackFeatures(HpmsCalls.resolve(null), list) }
        val read = HpmsCalls.resolve(
            mapOf(
                HpmsCalls.SERVICE to mapOf("sendTechPackFeatures" to 56),
                HpmsCalls.TECH_PACK_FEATURES to mapOf("DIY_MODE" to 21, "MOODS" to 53, "CALLING" to 34),
            ),
        )
        assertEquals(56 to listOf("DIY_MODE" to false, "MOODS" to true), HpmsCalls.techPackFeatures(read, list))
    }

    @Test
    fun `the fence pushes are subscribed to only with numbers read from the scooter`() {
        assertThrows(NoSuchMethodException::class.java) { HpmsCalls.fenceSubscription(HpmsCalls.resolve(null)) }
        val read = HpmsCalls.resolve(
            mapOf(
                HpmsCalls.SERVICE to mapOf("subscribeProfileMangerCallbacks" to 12),
                HpmsCalls.CALLBACKS to mapOf("sendGeoFenceData" to 10, "sendTimeFenceData" to 11),
            ),
        )
        assertEquals(Triple(12, 11, 10), HpmsCalls.fenceSubscription(read))
    }

    private class Fake(vararg values: Any?) : HpmsCalls.Fields {
        private val queue = ArrayDeque(values.toList())
        override fun int() = queue.removeFirst() as Int
        override fun string() = queue.removeFirst() as String?
        override fun double() = queue.removeFirst() as Double
    }

    @Test
    fun `a pushed fence says only whether it is on, and an empty one leaves the last standing`() {
        assertEquals(true, HpmsCalls.timeFenceOn(true, Fake("06:00:00", "20:00:00", "1,2,3", 1)))
        assertEquals(false, HpmsCalls.timeFenceOn(true, Fake("06:00:00", "20:00:00", "1,2,3", 0)))
        assertEquals(null, HpmsCalls.timeFenceOn(true, Fake("", "20:00:00", "1,2,3", 1)))
        assertEquals(null, HpmsCalls.timeFenceOn(false, Fake()))
        assertEquals(true, HpmsCalls.geoFenceOn(true, Fake(12.9, 77.6, 500, 1)))
        assertEquals(null, HpmsCalls.geoFenceOn(true, Fake(0.0, 77.6, 500, 1)))
        assertEquals(false, HpmsCalls.geoFenceOn(true, Fake(12.9, 77.6, 500, 0)))
    }

    @Test
    fun `the custom mode's name goes only with numbers read from the scooter, and only a name stock would take`() {
        assertThrows(NoSuchMethodException::class.java) { HpmsCalls.updateString(HpmsCalls.resolve(null), "STR_CUSTOM_RIDE_MODE_NAME", "TOUR") }
        val read = HpmsCalls.resolve(
            mapOf(
                HpmsCalls.SERVICE to mapOf("updateInt" to 8, "updateString" to 9),
                HpmsCalls.CMD to mapOf("STR_CUSTOM_RIDE_MODE_NAME" to 70, "STR_PROFILE_PASSCODE" to 4),
            ),
        )
        assertEquals(9 to 70, HpmsCalls.updateString(read, "STR_CUSTOM_RIDE_MODE_NAME", "MY MODE"))
        assertThrows(IllegalArgumentException::class.java) { HpmsCalls.updateString(read, "STR_PROFILE_PASSCODE", "1234") }
        for (bad in listOf("", "TOOLONGNAME", "tour", "A-B", "1234")) {
            assertThrows(bad, IllegalArgumentException::class.java) { HpmsCalls.updateString(read, "STR_CUSTOM_RIDE_MODE_NAME", bad) }
        }
    }

    @Test
    fun `the Emergency SOS calls go only with numbers read from the scooter, and nothing else goes that way`() {
        for (method in HpmsCalls.SOS) {
            assertThrows(method, NoSuchMethodException::class.java) { HpmsCalls.sos(HpmsCalls.resolve(null), method) }
        }
        val read = HpmsCalls.resolve(
            mapOf(
                HpmsCalls.SERVICE to mapOf("updateInt" to 8, "getEmergencySOSSetting" to 51, "sendSOSToContacts" to 52, "sendMarkAsSafeToContacts" to 53, "sendLivelocationToContacts" to 54),
                HpmsCalls.CMD to mapOf("INT_SYNC_CONTACTS" to 38),
            ),
        )
        assertEquals(51, HpmsCalls.sos(read, HpmsCalls.GET_SOS_SETTING))
        assertEquals(52, HpmsCalls.sos(read, HpmsCalls.SEND_SOS))
        assertEquals(53, HpmsCalls.sos(read, HpmsCalls.SEND_SAFE))
        assertThrows(IllegalArgumentException::class.java) { HpmsCalls.sos(read, "sendLivelocationToContacts") }
        assertThrows(IllegalArgumentException::class.java) { HpmsCalls.sos(read, "updateInt") }
    }

    @Test
    fun `the fence calls go only with numbers read from the scooter, and only the two fence alerts`() {
        assertThrows(NoSuchMethodException::class.java) { HpmsCalls.fence(HpmsCalls.resolve(null), HpmsCalls.INSIDE_TIME_FENCE, null) }
        val read = HpmsCalls.resolve(
            mapOf(
                HpmsCalls.SERVICE to mapOf("isInsideTimeFence" to 26, "isInsideGeoFence" to 27, "sendClientAlertToCCM" to 29),
                HpmsCalls.ALERT to mapOf("TIME_FENCE_ALERT" to 0, "GEO_FENCE_ALERT" to 1, "GET_HELP_ACCIDENT_ALERT" to 4),
            ),
        )
        assertEquals(26 to null, HpmsCalls.fence(read, HpmsCalls.INSIDE_TIME_FENCE, null))
        assertEquals(29 to 1, HpmsCalls.fence(read, HpmsCalls.SEND_ALERT, "GEO_FENCE_ALERT"))
        assertThrows(IllegalArgumentException::class.java) { HpmsCalls.fence(read, HpmsCalls.SEND_ALERT, "GET_HELP_ACCIDENT_ALERT") }
        assertThrows(IllegalArgumentException::class.java) { HpmsCalls.fence(read, "restartScooter", null) }
    }

    @Test
    fun `a service read with the built-in numbers reports no difference`() {
        val same = HsssCalls.resolve(HsssCalls.BUILTIN)
        assertEquals(StockCalls.READ, same.source)
        assertTrue(same.differences(HsssCalls.BUILTIN).isEmpty())
        assertTrue(builtin.differences(HsssCalls.BUILTIN).isEmpty())
    }

    @Test
    fun `a number read from the service wins, and the difference is reported`() {
        val moved = read(HsssCalls.BLUETOOTH, "disconnectDevice" to 0x40, "extraCallOpenDashNeverMakes" to 0x16)
        assertEquals(0x40, HsssCalls.dataCall(moved, "disconnectDevice"))
        assertEquals(0x17, HsssCalls.dataCall(moved, "connectDevice"))
        assertEquals(
            listOf(mapOf("name" to "IBluetoothSettings.disconnectDevice", "builtin" to 0x16, "read" to 0x40)),
            moved.differences(HsssCalls.BUILTIN),
        )
    }

    @Test
    fun `a moved callback is heard at its new number only`() {
        val moved = read(HsssCalls.PAIRING, "updateBTPairingPin" to 5, "showPairFailPopUp" to null)
        assertEquals(mapOf(1 to "dismiss", 5 to "pin", 4 to "popup"), HsssCalls.pairingEvents(moved))
        assertEquals(
            setOf("IPairingStatusUpdate.updateBTPairingPin", "IPairingStatusUpdate.showPairFailPopUp"),
            moved.differences(HsssCalls.BUILTIN).map { it["name"] }.toSet(),
        )
    }

    @Test
    fun `a name the service does not have is refused, not guessed`() {
        val without = read(HsssCalls.BLUETOOTH, "setAllBtProfilesPriority" to null, HsssCalls.REGISTER_RECEIVERS to null)
        assertThrows(NoSuchMethodException::class.java) { HsssCalls.dataCall(without, "setAllBtProfilesPriority") }
        assertThrows(NoSuchMethodException::class.java) { without.need(HsssCalls.BLUETOOTH, HsssCalls.REGISTER_RECEIVERS) }
        assertNull(without.code(HsssCalls.BLUETOOTH, "setAllBtProfilesPriority"))
        assertEquals(
            listOf(null, null),
            without.differences(HsssCalls.BUILTIN).map { it["read"] },
        )
        assertEquals(0x8, HsssCalls.dataCall(without, "enableBT"))

        val profile = HpmsCalls.resolve(mapOf(HpmsCalls.SERVICE to mapOf("updateInt" to 8), HpmsCalls.CMD to mapOf("INT_SYNC_CONTACTS" to 41)))
        assertEquals(8 to 41, HpmsCalls.updateInt(profile, "INT_SYNC_CONTACTS"))
        assertThrows(NoSuchMethodException::class.java) { HpmsCalls.updateInt(profile, "INT_SYNC_CONTACTS_PERMISSION") }
    }

    @Test
    fun `a name outside the allow-list is refused whatever the table says`() {
        val everything = read(
            HsssCalls.BLUETOOTH,
            "unregisterReceivers" to 0x3, "pairingPopUp" to 0xc, "unregisterAllBtProfiles" to 0x14, "disableBT" to 0x9,
        )
        for (name in listOf("unregisterReceivers", "pairingPopUp", "unregisterAllBtProfiles", "disableBT")) {
            assertFalse(name, name in HsssCalls.ALLOWED)
            assertTrue(name, everything.code(HsssCalls.BLUETOOTH, name) != null)
            assertThrows(name, IllegalArgumentException::class.java) { HsssCalls.dataCall(everything, name) }
            assertThrows(name, IllegalArgumentException::class.java) { HsssCalls.dataCall(builtin, name) }
        }
        // The calls Kotlin makes itself are not Dart's to make.
        for (name in listOf(HsssCalls.SET_BT_INFO_MANAGER, HsssCalls.REGISTER_RECEIVERS, HsssCalls.SUBSCRIBE_CALL_STATUS, "", "8")) {
            assertThrows(name, IllegalArgumentException::class.java) { HsssCalls.dataCall(builtin, name) }
        }

        val profile = HpmsCalls.resolve(mapOf(HpmsCalls.SERVICE to mapOf("updateInt" to 8), HpmsCalls.CMD to mapOf("INT_PASSCODE" to 3)))
        assertThrows(IllegalArgumentException::class.java) { HpmsCalls.updateInt(profile, "INT_PASSCODE") }
    }

    @Test
    fun `the hypercharger calls are the stock ones, and only the due statuses stock sends`() {
        val hpms = HpmsCalls.resolve(null)
        assertEquals(39, HpmsCalls.paymentStatus(hpms))
        assertEquals(1 to 2, HpmsCalls.responseCodes(hpms))
        assertEquals(42, HpmsCalls.dueStatus(hpms, HpmsCalls.DUES_PAID))
        assertEquals(42, HpmsCalls.dueStatus(hpms, HpmsCalls.DUES_SNA))
        assertEquals(42, HpmsCalls.dueStatus(hpms, HpmsCalls.DUES_PENDING))
        // CONNECTION_FAILED: no stock dashboard sends it.
        assertThrows(IllegalArgumentException::class.java) { HpmsCalls.dueStatus(hpms, 3) }
    }

    @Test
    fun `the charge limit alert goes only with numbers read from the scooter`() {
        assertThrows(NoSuchMethodException::class.java) { HpmsCalls.limitAlert(HpmsCalls.resolve(null)) }
        val read = HpmsCalls.resolve(
            mapOf(
                HpmsCalls.SERVICE to mapOf("sendClientAlertToCCM" to 30),
                HpmsCalls.ALERT to mapOf("TIME_FENCE_ALERT" to 8, "HYPER_CHARGING_ALERT" to 9),
            ),
        )
        assertEquals(30 to 9, HpmsCalls.limitAlert(read))
    }
}
