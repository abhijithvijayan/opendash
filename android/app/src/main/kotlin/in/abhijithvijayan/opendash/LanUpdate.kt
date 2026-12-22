package `in`.abhijithvijayan.opendash

import android.content.Context
import android.net.nsd.NsdManager
import android.net.nsd.NsdServiceInfo
import android.net.wifi.WifiManager
import android.os.Build
import java.io.File
import java.io.InputStream
import java.net.Inet6Address
import java.net.InetAddress
import java.net.InetSocketAddress
import java.net.Socket
import java.util.concurrent.ConcurrentHashMap

/// A phone running OpenDash Companion offering an update on the local
/// network (`_opendash-update._tcp`): the scooter pulls, it opens no port
/// and announces nothing. Kotlin only browses while Dart asks, reports what
/// each phone's TXT record says, and fetches the two files when Dart says
/// so. Whether to browse, which offer to take and whether the file may be
/// installed are Dart's (`OtaNotifier._lanFollow`, `lanFetchHeld`), and the
/// file goes through the same checks as one the phone left in the inbox.
///
/// The host is handed to Dart and back, and never logged.
// TODO(self-update): never run end to end on the scooter.
object LanUpdate {
    const val TYPE = "_opendash-update._tcp."
    private const val RELEASE_CAP = 4096
    private const val CONNECT_MS = 5_000
    private const val READ_MS = 20_000

    private var nsd: NsdManager? = null
    private var discovery: NsdManager.DiscoveryListener? = null
    private var multicast: WifiManager.MulticastLock? = null
    private val offers = ConcurrentHashMap<String, Map<String, Any?>>()

    /// Before Android 14 one resolve at a time: the rest wait their turn.
    private val waiting = ArrayDeque<NsdServiceInfo>()
    private var resolving = false

    @Synchronized
    fun browse(context: Context, on: Boolean) {
        if (on == (discovery != null)) return
        val app = context.applicationContext
        if (!on) {
            try {
                nsd?.stopServiceDiscovery(discovery)
            } catch (_: Exception) {
            }
            discovery = null
            offers.clear()
            waiting.clear()
            multicast?.let { if (it.isHeld) it.release() }
            multicast = null
            return
        }
        val manager = app.getSystemService(Context.NSD_SERVICE) as? NsdManager ?: return
        nsd = manager
        // Some Wi-Fi chips drop multicast while nobody holds this, and mDNS
        // answers are multicast. Held only while browsing.
        multicast = try {
            (app.getSystemService(Context.WIFI_SERVICE) as? WifiManager)
                ?.createMulticastLock("opendash-lan-update")?.apply { setReferenceCounted(false); acquire() }
        } catch (_: Exception) {
            null
        }
        val listener = object : NsdManager.DiscoveryListener {
            override fun onDiscoveryStarted(serviceType: String) {}
            override fun onDiscoveryStopped(serviceType: String) {}
            override fun onStartDiscoveryFailed(serviceType: String, errorCode: Int) {
                Analytics.log("selfupdate", "lan_browse_failed", mapOf("error" to errorCode))
                synchronized(this@LanUpdate) { if (discovery === this) discovery = null }
            }
            override fun onStopDiscoveryFailed(serviceType: String, errorCode: Int) {}
            override fun onServiceFound(info: NsdServiceInfo) = resolve(info)
            override fun onServiceLost(info: NsdServiceInfo) {
                offers.remove(info.serviceName)
            }
        }
        discovery = listener
        try {
            manager.discoverServices(TYPE, NsdManager.PROTOCOL_DNS_SD, listener)
        } catch (e: Exception) {
            discovery = null
            Analytics.log("selfupdate", "lan_browse_failed", mapOf("error" to e.javaClass.simpleName))
        }
    }

    @Synchronized
    private fun resolve(info: NsdServiceInfo) {
        if (discovery == null) return
        if (resolving) {
            waiting.addLast(info)
            return
        }
        resolving = true
        val manager = nsd ?: return
        try {
            @Suppress("DEPRECATION")
            manager.resolveService(info, object : NsdManager.ResolveListener {
                override fun onResolveFailed(info: NsdServiceInfo, errorCode: Int) = next()
                override fun onServiceResolved(info: NsdServiceInfo) {
                    describe(info)?.let { offers[info.serviceName] = it }
                    next()
                }
            })
        } catch (_: Exception) {
            next()
        }
    }

    @Synchronized
    private fun next() {
        resolving = false
        waiting.removeFirstOrNull()?.let(::resolve)
    }

    private fun describe(info: NsdServiceInfo): Map<String, Any?>? {
        @Suppress("DEPRECATION")
        val host = (if (Build.VERSION.SDK_INT >= 34) info.hostAddresses.firstOrNull() else info.host) ?: return null
        if (!onLan(host)) return null
        fun txt(key: String) = info.attributes[key]?.let { String(it, Charsets.UTF_8) }
        return mapOf(
            "host" to host.hostAddress,
            "port" to info.port,
            "v" to txt("v")?.toIntOrNull(),
            "build" to txt("build")?.toLongOrNull(),
            "sha" to txt("sha"),
            "size" to txt("size")?.toLongOrNull(),
        )
    }

    /// A private, link-local or unique-local address: a phone on this
    /// network or on the scooter's hotspot, never the internet.
    internal fun onLan(a: InetAddress): Boolean =
        a.isSiteLocalAddress || a.isLinkLocalAddress ||
            (a is Inet6Address && (a.address[0].toInt() and 0xfe) == 0xfc)

    fun offers(): List<Map<String, Any?>> = offers.values.toList()

    /// `opendash-release.json` (at most 4 KB), then the APK (at most
    /// [maxBytes]) from [host]:[port] into OpenDash's cache, where builds
    /// from the phone are copied: `{path, release}`, or null with nothing
    /// left behind.
    ///
    /// Plain HTTP over a socket of its own, not OkHttp: Android forbids
    /// cleartext to every host or names hosts one by one, and a phone's
    /// address on a LAN cannot be named ahead. This way nothing else in
    /// OpenDash may use cleartext, and this only to a LAN address.
    fun fetch(context: Context, host: String, port: Int, build: Long, maxBytes: Long): Map<String, Any?>? {
        val out = File(File(context.cacheDir, "apks").apply { mkdirs() }, "opendash-incoming-$build.apk")
        return try {
            val address = InetAddress.getByName(host)
            if (!onLan(address) || port !in 1..65535) return null
            val release = get(address, port, "/v1/opendash-release.json", RELEASE_CAP.toLong()) { input, _ ->
                String(input.readBytes(RELEASE_CAP + 1), Charsets.UTF_8).takeIf { it.length <= RELEASE_CAP }
            } ?: return null
            out.delete()
            val ok = get(address, port, "/v1/opendash.apk", maxBytes) { input, _ ->
                var written = 0L
                out.outputStream().use { file ->
                    val buffer = ByteArray(1 shl 16)
                    while (true) {
                        val n = input.read(buffer)
                        if (n < 0) break
                        written += n
                        if (written > maxBytes) return@get false
                        file.write(buffer, 0, n)
                    }
                }
                written > 0
            } == true
            if (!ok || !looksLikeApk(out)) {
                out.delete()
                null
            } else {
                mapOf("path" to out.path, "release" to release)
            }
        } catch (e: Exception) {
            out.delete()
            Analytics.log("selfupdate", "lan_fetch_error", mapOf("error" to e.javaClass.simpleName))
            null
        }
    }

    private fun InputStream.readBytes(cap: Int): ByteArray {
        val bytes = java.io.ByteArrayOutputStream()
        val buffer = ByteArray(1024)
        while (bytes.size() < cap) {
            val n = read(buffer, 0, minOf(buffer.size, cap - bytes.size()))
            if (n < 0) break
            bytes.write(buffer, 0, n)
        }
        return bytes.toByteArray()
    }

    /// One GET over HTTP/1.0 (no chunks, the body ends with the
    /// connection); [read] gets the body only after a 200 whose length, if
    /// given, is at most [cap].
    private fun <T> get(address: InetAddress, port: Int, path: String, cap: Long, read: (InputStream, Long?) -> T): T? =
        Socket().use { socket ->
            socket.connect(InetSocketAddress(address, port), CONNECT_MS)
            socket.soTimeout = READ_MS
            val authority = if (address is Inet6Address) "[${address.hostAddress?.substringBefore('%')}]" else address.hostAddress
            socket.getOutputStream().apply {
                write("GET $path HTTP/1.0\r\nHost: $authority:$port\r\nUser-Agent: OpenDash\r\nConnection: close\r\n\r\n".toByteArray(Charsets.US_ASCII))
                flush()
            }
            val input = socket.getInputStream().buffered()
            val status = line(input) ?: return@use null
            if (status.split(' ').getOrNull(1) != "200") return@use null
            var length: Long? = null
            while (true) {
                val header = line(input) ?: return@use null
                if (header.isEmpty()) break
                val (name, value) = header.split(':', limit = 2).let { it[0].trim() to it.getOrElse(1) { "" }.trim() }
                if (name.equals("Content-Length", ignoreCase = true)) length = value.toLongOrNull()
                if (name.equals("Transfer-Encoding", ignoreCase = true)) return@use null
            }
            if (length != null && length > cap) return@use null
            read(input, length)
        }

    /// One header line, at most 8 KB, without its line end.
    private fun line(input: InputStream): String? {
        val bytes = java.io.ByteArrayOutputStream()
        while (bytes.size() < 8192) {
            val c = input.read()
            if (c < 0) return null
            if (c == '\n'.code) return bytes.toString("US-ASCII").trimEnd('\r')
            bytes.write(c)
        }
        return null
    }

    private fun looksLikeApk(file: File): Boolean = try {
        file.inputStream().use { val head = ByteArray(4); it.read(head) == 4 && head[0] == 'P'.code.toByte() && head[1] == 'K'.code.toByte() }
    } catch (_: Exception) {
        false
    }
}
