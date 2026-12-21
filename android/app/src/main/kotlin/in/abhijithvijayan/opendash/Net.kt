package `in`.abhijithvijayan.opendash

import android.content.Context
import android.net.ConnectivityManager
import android.net.LinkProperties
import android.net.Network
import android.net.NetworkCapabilities
import android.net.NetworkRequest
import android.os.Handler
import android.os.Looper
import android.os.SystemClock
import java.net.InetAddress
import java.net.UnknownHostException
import java.util.concurrent.Executors
import java.util.concurrent.TimeUnit
import javax.net.SocketFactory
import okhttp3.Dns
import okhttp3.HttpUrl.Companion.toHttpUrl
import okhttp3.OkHttpClient
import okhttp3.dnsoverhttps.DnsOverHttps

/// How OpenDash reaches GitHub, and what it knows of the networks it is on.
///
/// Every request OpenDash makes goes through [quick] or [download]. On a
/// scooter away from Wi-Fi, the mobile network's own DNS could not resolve
/// api.github.com and took 40 s to say so, so names are asked of resolvers
/// of the network's DNS first and then of resolvers over HTTPS, several
/// operators at their own addresses (`ResolverChain`). This is for OpenDash
/// alone: the rest of the head unit resolves names as before.
///
/// TODO(private-dns): move the whole head unit to Cloudflare with Android's
/// Private DNS setting (`settings put global private_dns_mode hostname`,
/// `private_dns_specifier one.one.one.one`), as a switch in Settings →
/// Developer with an off position that puts back what was there. Not yet:
/// in that mode Android does not fall back, so on a network that blocks
/// port 853, or whose own DNS cannot resolve the specifier, every app on
/// the head unit (Ola's services included) loses name resolution. Wait for
/// a `net.check` taken on mobile data with `cloudflare.dot: true`.
// TODO(mobile-data-github): on mobile data GitHub resolves and connects but HTTPS never answers, while HTTPS
// to 1.1.1.1 by address does: the handshake is dropped by its SNI. DirectTls retries GitHub without it.
object Net {
    /// 1.1.1.1 and its alternates, IPv4 then IPv6, as listed at
    /// https://one.one.one.one/dns/.
    val CLOUDFLARE_DNS = listOf("1.1.1.1", "1.0.0.1", "2606:4700:4700::1111", "2606:4700:4700::1001")
    private const val RESOLVER_WITHIN_MS = 3_000L
    private const val SYSTEM_DNS_WITHIN_MS = 6_000L

    private val lookups = Executors.newCachedThreadPool { Thread(it, "opendash-dns").apply { isDaemon = true } }
    /// HTTP/1.1 only: on the scooter's mobile data every HTTP/1.1 request the
    /// connection check made answered (GitHub at its address, the mirror,
    /// 1.1.1.1), while OkHttp's default HTTP/2 requests to the same hosts
    /// (resolvers over HTTPS, the mirror's release list) timed out
    /// (2026-12-07). Every client below is built from this one.
    private val base = OkHttpClient.Builder().protocols(listOf(okhttp3.Protocol.HTTP_1_1)).build()

    /// Cloudflare's resolver over HTTPS; [sockets] ties it to one network,
    /// for the connection check.
    fun cloudflare(sockets: SocketFactory? = null): DnsOverHttps {
        val client = base.newBuilder().connectTimeout(5, TimeUnit.SECONDS).readTimeout(5, TimeUnit.SECONDS)
        if (sockets != null) client.socketFactory(sockets)
        return DnsOverHttps.Builder()
            .client(client.build())
            .url("https://cloudflare-dns.com/dns-query".toHttpUrl())
            .bootstrapDnsHosts(CLOUDFLARE_DNS.map { InetAddress.getByName(it) })
            .build()
    }

    /// A lookup with a limit of its own: the network's resolver has none.
    private fun within(ms: Long, lookup: () -> List<InetAddress>): List<InetAddress> {
        val asked = lookups.submit(lookup)
        try {
            return asked.get(ms, TimeUnit.MILLISECONDS)
        } catch (e: Exception) {
            asked.cancel(true)
            throw (e.cause as? Exception) ?: e
        }
    }

    /// Resolvers over HTTPS asked at their own addresses (no name in the
    /// question for a network to filter on), one operator after another;
    /// each answered with a certificate for its address (checked 2026-12-07).
    /// IPv6 last: not every network has it.
    val RESOLVERS = listOf(
        "cloudflare" to "1.1.1.1",
        "google" to "8.8.8.8",
        "quad9" to "9.9.9.9",
        "adguard" to "94.140.14.14",
        "opendns" to "208.67.222.222",
        "cloudflare6" to "[2606:4700:4700::1111]",
        "google6" to "[2001:4860:4860::8888]",
    )

    /// One of [RESOLVERS] over HTTPS; [sockets] ties it to one network, for
    /// the connection check.
    fun resolverAt(address: String, sockets: SocketFactory? = null): DnsOverHttps {
        val client = base.newBuilder().connectTimeout(3, TimeUnit.SECONDS).readTimeout(3, TimeUnit.SECONDS)
        if (sockets != null) client.socketFactory(sockets)
        return DnsOverHttps.Builder().client(client.build()).url("https://$address/dns-query".toHttpUrl()).build()
    }

    /// A client for asking a host at an address of [name] with no SNI
    /// (`DirectTls`): HTTP/1.1 so the Host header is what the server reads,
    /// the certificate checked against [name]. [sockets] ties it to one network.
    fun byAddressClient(name: String, sockets: SocketFactory? = null): OkHttpClient {
        val client = base.newBuilder()
            .protocols(listOf(okhttp3.Protocol.HTTP_1_1))
            .followRedirects(false)
            .connectTimeout(8, TimeUnit.SECONDS).readTimeout(8, TimeUnit.SECONDS)
            .hostnameVerifier { _, session -> okhttp3.internal.tls.OkHostnameVerifier.verify(name, session) }
        if (sockets != null) client.socketFactory(sockets)
        return client.build()
    }

    private fun overHttps(address: String): Dns {
        val doh = resolverAt(address)
        return object : Dns {
            override fun lookup(hostname: String) = within(RESOLVER_WITHIN_MS) { doh.lookup(hostname) }
        }
    }

    private val resolvers by lazy { RESOLVERS.map { (name, address) -> name to overHttps(address) } }
    private val networkDns = object : Dns {
        override fun lookup(hostname: String) = within(SYSTEM_DNS_WITHIN_MS) { Dns.SYSTEM.lookup(hostname) }
    }

    private val dns: Dns by lazy {
        ResolverChain(
            resolvers,
            networkDns,
            // The network's DNS first everywhere: on mobile data it answered
            // in 84 ms with an address GitHub answered at, while resolvers
            // over HTTPS took 4 to 5 s each to time out (2026-12-07).
            systemFirst = { true },
            budgetMs = 6_000,
        )
    }

    /// A GitHub request that stalls is made again without SNI (`DirectTls`).
    /// Its addresses come from the network's DNS and from the resolvers over
    /// HTTPS, asked together: whichever gives an address that answers.
    private val direct by lazy {
        val overHttpsOnly = ResolverChain(resolvers, null, budgetMs = 6_000)
        DirectTls(base, listOf("network" to { networkDns.lookup(it) }, "doh" to { overHttpsOnly.lookup(it) }), directFirst = { onMobile })
    }

    /// The default network is mobile data ([watch] keeps it): the network
    /// there drops HTTPS by name, so GitHub goes by address first.
    @Volatile var onMobile = false
        private set

    /// For the small questions asked of GitHub's API: they answer in well
    /// under a second or not at all, and the rider is looking at a spinner.
    val quick: OkHttpClient by lazy {
        base.newBuilder().dns(dns).addInterceptor(direct)
            .connectTimeout(8, TimeUnit.SECONDS).readTimeout(12, TimeUnit.SECONDS).build()
    }

    /// For a download: the read timeout is per read, so only a stalled
    /// transfer runs into it.
    val download: OkHttpClient by lazy {
        base.newBuilder().dns(dns).addInterceptor(direct)
            .connectTimeout(30, TimeUnit.SECONDS).readTimeout(60, TimeUnit.SECONDS).build()
    }

    /// What is known of one network without asking anything of it. The head
    /// unit's own address is left out.
    fun facts(cm: ConnectivityManager, network: Network): Map<String, Any?>? {
        val caps = cm.getNetworkCapabilities(network) ?: return null
        val link: LinkProperties? = cm.getLinkProperties(network)
        return mapOf(
            "transport" to when {
                // A VPN also carries the transport of the network under it:
                // asked first, or the update link reads as a second
                // "mobile" or "wifi" (the owner's log, 2026-12-21).
                caps.hasTransport(NetworkCapabilities.TRANSPORT_VPN) -> "vpn"
                caps.hasTransport(NetworkCapabilities.TRANSPORT_WIFI) -> "wifi"
                caps.hasTransport(NetworkCapabilities.TRANSPORT_CELLULAR) -> "mobile"
                else -> "other"
            },
            "default" to (network == cm.activeNetwork),
            "internet" to caps.hasCapability(NetworkCapabilities.NET_CAPABILITY_INTERNET),
            "validated" to caps.hasCapability(NetworkCapabilities.NET_CAPABILITY_VALIDATED),
            "dns" to link?.dnsServers.orEmpty().mapNotNull { it.hostAddress },
            "private_dns" to (link?.privateDnsServerName ?: if (link?.isPrivateDnsActive == true) "auto" else "off"),
            // Which address families the link has (not the addresses), and
            // its packet size limit: an IPv6-only mobile link reaches IPv4
            // hosts through a translator, where large packets can be lost.
            "ipv4" to link?.linkAddresses.orEmpty().any { it.address is java.net.Inet4Address },
            "ipv6" to link?.linkAddresses.orEmpty().any { it.address is java.net.Inet6Address && !it.address.isLinkLocalAddress },
            "mtu" to (link?.mtu ?: 0),
            "interface" to link?.interfaceName,
        )
    }

    private var stillNone = Runnable {}

    /// What the modem and Android's mobile-data switches say, with nothing
    /// that names the SIM, the operator or the place: the data session
    /// (0 none, 1 connecting, 2 up, 3 suspended), the SIM (5 ready), the
    /// rider's mobile-data switch and flight mode.
    fun cell(context: Context): Map<String, Any?> {
        val tm = context.applicationContext.getSystemService(android.telephony.TelephonyManager::class.java)
        fun <T> read(f: () -> T): T? = try {
            f()
        } catch (_: Exception) {
            null
        }
        val resolver = context.applicationContext.contentResolver
        return mapOf(
            "data" to read { tm?.dataState },
            "sim" to read { tm?.simState },
            "data_on" to read { tm?.isDataEnabled },
            "flight" to read { android.provider.Settings.Global.getInt(resolver, android.provider.Settings.Global.AIRPLANE_MODE_ON, 0) == 1 },
        )
    }

    private var watching = false
    private var lastState: List<Map<String, Any?>>? = null

    /// Logs `net.state` at start and whenever a network comes, goes or is
    /// given different DNS servers, so the log says what the head unit was
    /// on at any moment and not only when something failed.
    fun watch(context: Context) {
        if (watching) return
        val cm = context.applicationContext.getSystemService(ConnectivityManager::class.java) ?: return
        watching = true
        val main = Handler(Looper.getMainLooper())
        val report = Runnable {
            onMobile = try {
                cm.getNetworkCapabilities(cm.activeNetwork)?.let {
                    it.hasTransport(NetworkCapabilities.TRANSPORT_CELLULAR) && !it.hasTransport(NetworkCapabilities.TRANSPORT_WIFI)
                } ?: false
            } catch (_: RuntimeException) {
                false
            }
            val state = try {
                cm.allNetworks.mapNotNull { facts(cm, it) }
            } catch (_: RuntimeException) {
                return@Runnable
            }
            if (state != lastState) {
                lastState = state
                Analytics.log("net", "state", mapOf("networks" to state.map(::forLog), "cell" to cell(context)))
                // With no network at all nothing more arrives here: what
                // the modem says two minutes on is what tells "no coverage"
                // from "signal, and no data session" (the owner's scooter,
                // 2026-12-21 and before: up to 34 minutes at 3-4 bars).
                main.removeCallbacks(stillNone)
                if (state.isEmpty()) main.postDelayed(stillNone, 120_000)
            }
        }
        stillNone = Runnable {
            val none = try {
                cm.allNetworks.isEmpty()
            } catch (_: RuntimeException) {
                false
            }
            if (none) Analytics.log("net", "still_none", mapOf("after_s" to 120, "cell" to cell(context)))
        }
        // Changes arrive in bursts (capabilities, then link properties).
        fun changed() {
            main.removeCallbacks(report)
            main.postDelayed(report, 500)
        }
        try {
            cm.registerNetworkCallback(NetworkRequest.Builder().build(), object : ConnectivityManager.NetworkCallback() {
                override fun onCapabilitiesChanged(network: Network, caps: NetworkCapabilities) = changed()
                override fun onLinkPropertiesChanged(network: Network, link: LinkProperties) = changed()
                override fun onLost(network: Network) = changed()
            })
        } catch (_: RuntimeException) {
        }
        changed()
    }

    /// The log's copy of one network (as `LogPrivacy.networks` in Dart,
    /// which `test/log_privacy_test.dart` holds this to): an IPv6 DNS
    /// server keeps its first two groups, and a private DNS host name loses
    /// a first label that can be an account's own. The screen keeps both.
    fun forLog(network: Map<String, Any?>): Map<String, Any?> = network.mapValues { (key, value) ->
        when (key) {
            "dns" -> (value as? List<*>).orEmpty().map { a ->
                val s = a as? String ?: return@map a
                if (!s.contains(':')) s else s.split(':').filter { it.isNotEmpty() }.take(2).joinToString(":") + "::"
            }
            "private_dns" -> (value as? String)?.let { name ->
                val labels = name.split('.')
                if (name == "off" || name == "auto" || labels.size < 3) name else "*." + labels.drop(1).joinToString(".")
            }
            else -> value
        }
    }
}
