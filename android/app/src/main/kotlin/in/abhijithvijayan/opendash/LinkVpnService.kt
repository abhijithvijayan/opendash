package `in`.abhijithvijayan.opendash

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.content.Intent
import android.net.VpnService
import android.os.Build
import android.os.ParcelFileDescriptor

/// Android host for OpenDash's over-the-air update link.
///
/// ⚠️ SEAM — NOT A WORKING TUNNEL. This owns the Android side: the foreground
/// notification, the TUN interface, and the [LinkController] lifecycle. It
/// delegates the actual moving of packets to a [LinkTransport].
///
/// The real MASQUE/WARP transport (a QUIC HTTP/3 CONNECT-UDP client to
/// Cloudflare WARP) is deliberately NOT implemented here — [transport] below is
/// a no-op stub. As written this brings up a TUN and moves nothing. Dropping a
/// real [LinkTransport] in, and verifying it on a device against real WARP
/// endpoints, is the remaining work.
///
/// Also still to wire (so this is inert until then): manifest registration with
/// BIND_VPN_SERVICE, the rider-consent flow (VpnService.prepare, from an
/// Activity), and a platform channel so Dart's link-offer consumer can
/// start/stop it. None of that is done — this file is the shape, not the wiring.
class LinkVpnService : VpnService() {

    companion object {
        const val ACTION_START = "in.abhijithvijayan.opendash.link.START"
        const val ACTION_STOP = "in.abhijithvijayan.opendash.link.STOP"
        const val EXTRA_ENDPOINTS = "endpoints"
        const val EXTRA_ROTATION = "rotation"
        private const val CHANNEL_ID = "opendash-link"
        private const val NOTE_ID = 42
    }

    private var tun: ParcelFileDescriptor? = null
    private var controller: LinkController? = null

    // TODO: replace with the real MASQUE/WARP transport. No-op until then.
    private val transport: LinkTransport = object : LinkTransport {
        override fun start(config: LinkConfig) { /* real engine goes here */ }
        override fun stop() { /* real engine goes here */ }
    }

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        return when (intent?.action) {
            ACTION_STOP -> {
                bringDown()
                stopSelf()
                START_NOT_STICKY
            }
            else -> {
                bringUp(intent)
                START_STICKY
            }
        }
    }

    private fun bringUp(intent: Intent?) {
        val endpoints = intent?.getStringArrayExtra(EXTRA_ENDPOINTS)?.toList() ?: emptyList()
        val rotation = intent?.getStringExtra(EXTRA_ROTATION) ?: ""
        val config = LinkConfig(rotationId = rotation, endpoints = endpoints)
        if (!config.usable) {
            bringDown()
            stopSelf()
            return
        }

        startForeground(NOTE_ID, notification())

        // Split tunnel: the real transport adds the addresses/routes it
        // negotiates so only update traffic goes through the link.
        tun = Builder()
            .setSession("OpenDash updates")
            .setMtu(1280)
            .establish()

        controller = LinkController(transport, now = { System.currentTimeMillis() }).also {
            it.enable(config)
        }
    }

    private fun bringDown() {
        controller?.disable()
        controller = null
        try {
            tun?.close()
        } catch (_: Exception) {
        }
        tun = null
        stopForeground(STOP_FOREGROUND_REMOVE)
    }

    override fun onDestroy() {
        bringDown()
        super.onDestroy()
    }

    private fun notification(): Notification {
        val nm = getSystemService(NotificationManager::class.java)
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            nm.createNotificationChannel(
                NotificationChannel(CHANNEL_ID, "OpenDash updates", NotificationManager.IMPORTANCE_LOW),
            )
        }
        return Notification.Builder(this, CHANNEL_ID)
            .setContentTitle("OpenDash is keeping itself up to date")
            .setSmallIcon(android.R.drawable.stat_sys_download)
            .setOngoing(true)
            .build()
    }
}
