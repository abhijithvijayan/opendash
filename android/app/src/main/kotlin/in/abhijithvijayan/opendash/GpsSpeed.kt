package `in`.abhijithvijayan.opendash

import android.annotation.SuppressLint
import android.content.Context
import android.location.Location
import android.location.LocationListener
import android.location.LocationManager
import android.os.Build
import android.os.Bundle
import android.os.Looper

/// The head unit's own GPS speed, for Dart to learn how far the
/// speedometer reads over true speed (`lib/models/speed_over_read.dart`).
/// Only the speed and how good the fix is go out (`_gpsSpeed`): never a
/// position. `_gpsSource` says whether there is anything to listen to
/// (`listening`, `permission`, `off`, `no_provider`). Nothing is logged here.
internal class GpsSpeed(private val context: Context, private val onChange: (String, Any?) -> Unit) {
    private val manager = context.getSystemService(Context.LOCATION_SERVICE) as? LocationManager
    private var listening = false
    private var source: String? = null

    private val listener = object : LocationListener {
        override fun onLocationChanged(location: Location) {
            if (!location.hasSpeed()) return
            @Suppress("DEPRECATION")
            if (location.isFromMockProvider) return
            onChange(
                "_gpsSpeed",
                mapOf(
                    "kmh" to location.speed * 3.6,
                    "acc" to if (location.hasAccuracy()) location.accuracy.toDouble() else -1.0,
                    "sacc" to if (Build.VERSION.SDK_INT >= 26 && location.hasSpeedAccuracy()) {
                        location.speedAccuracyMetersPerSecond * 3.6
                    } else {
                        -1.0
                    },
                    "brg" to if (location.hasBearing()) location.bearing.toDouble() else -1.0,
                    "ms" to location.elapsedRealtimeNanos / 1_000_000,
                ),
            )
        }

        @Deprecated("Deprecated in Java")
        override fun onStatusChanged(provider: String?, status: Int, extras: Bundle?) {}
        override fun onProviderEnabled(provider: String) = refresh()
        override fun onProviderDisabled(provider: String) = refresh()
    }

    /// Main thread. Starts or stops listening as the permission, the
    /// location switch and the provider allow. The permission is checked
    /// in the `when` (`WifiName.granted`), which lint cannot follow.
    @SuppressLint("MissingPermission")
    fun refresh() {
        val state = when {
            manager == null || !hasProvider() -> "no_provider"
            !WifiName.granted(context) -> "permission"
            !WifiName.locationOn(context) -> "off"
            else -> "listening"
        }
        if (state == "listening" && !listening) {
            listening = try {
                manager!!.requestLocationUpdates(LocationManager.GPS_PROVIDER, 1000L, 0f, listener, Looper.getMainLooper())
                true
            } catch (_: RuntimeException) {
                false
            }
        } else if (state != "listening" && listening) {
            stop()
        }
        val now = if (state == "listening" && !listening) "error" else state
        if (now != source) {
            source = now
            onChange("_gpsSource", now)
        }
    }

    private fun hasProvider() = try {
        manager?.allProviders?.contains(LocationManager.GPS_PROVIDER) == true
    } catch (_: RuntimeException) {
        false
    }

    fun stop() {
        if (!listening) return
        listening = false
        try {
            manager?.removeUpdates(listener)
        } catch (_: RuntimeException) {
        }
    }
}
