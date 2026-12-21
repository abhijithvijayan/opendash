package `in`.abhijithvijayan.opendash

/// Lifecycle of OpenDash's over-the-air update link, as a pure state machine:
/// no Android, no sockets, no knowledge of how packets move. It decides *when*
/// to (re)connect and when to back off; a [LinkTransport] does the moving.
///
/// Fail-safe by design: it runs only while the rider asked the link on, it
/// backs off exponentially on repeated drops instead of hammering, and it never
/// knows or cares what the transport is — so the real MASQUE/WARP engine can be
/// dropped in behind [LinkTransport] without touching this.
///
/// NOTE: this is the lifecycle seam only. The transport that actually tunnels
/// (QUIC/HTTP-3 CONNECT-UDP to Cloudflare WARP) is NOT implemented here; see
/// [LinkTransport] and LinkVpnService.

/// Config the control plane handed over (mirrors the companion's handoff).
data class LinkConfig(
    val rotationId: String,
    val endpoints: List<String>,
    val params: Map<String, Any?> = emptyMap(),
) {
    /// No endpoints is the kill switch: nothing to connect to.
    val usable: Boolean get() = endpoints.isNotEmpty()
}

/// The seam a real transport implements. [start] must not block; the transport
/// reports back through [LinkController.onUp] / [LinkController.onDown].
interface LinkTransport {
    fun start(config: LinkConfig)
    fun stop()
}

enum class LinkState { Off, Connecting, Up, Backoff }

class LinkController(
    private val transport: LinkTransport,
    private val baseBackoffMs: Long = 30_000L,
    private val maxBackoffMs: Long = 30L * 60_000L,
    private val quickRetryMs: Long = 3_000L,
    private val heldMs: Long = 60_000L,
    private val now: () -> Long,
) {
    var state: LinkState = LinkState.Off
        private set

    private var failures = 0
    private var backoffUntil = 0L
    private var upSince = 0L
    private var config: LinkConfig? = null
    private var wanted = false

    /// Asked on with [config] (rider toggle on + a usable config in hand, and
    /// the normal Wi-Fi/LAN path not available — the caller decides that).
    fun enable(config: LinkConfig) {
        if (!config.usable) {
            disable()
            return
        }
        this.config = config
        wanted = true
        maybeConnect()
    }

    /// Asked off: the toggle, the kill switch, or the normal path came back.
    fun disable() {
        wanted = false
        config = null
        if (state != LinkState.Off) transport.stop()
        state = LinkState.Off
        failures = 0
        backoffUntil = 0L
    }

    /// The transport is carrying traffic.
    fun onUp() {
        if (!wanted) return
        upSince = now()
        state = LinkState.Up
    }

    /// The transport dropped (error or clean close): schedule a retry. A link
    /// that had held for [heldMs] is tried again after [quickRetryMs], once: a
    /// stall on a network that is still there should cost seconds (a scooter
    /// on mobile data waited 34 s, then met a Wi-Fi not yet ready). Anything
    /// else backs off, and coming up alone does not start the waits over: a
    /// link that comes up and drops at once would otherwise raise the VPN
    /// every half minute for good.
    fun onDown() {
        if (!wanted) {
            state = LinkState.Off
            return
        }
        val held = state == LinkState.Up && now() - upSince >= heldMs
        failures = if (held) 0 else failures + 1
        backoffUntil = now() + if (held) quickRetryMs else backoffMs(failures)
        state = LinkState.Backoff
    }

    /// How long until [tick] will try again; 0 outside a backoff.
    fun retryInMs(): Long =
        if (state == LinkState.Backoff) (backoffUntil - now()).coerceAtLeast(0L) else 0L

    /// Call periodically (a timer): retries once the backoff window has passed.
    fun tick() {
        if (wanted && state == LinkState.Backoff && now() >= backoffUntil) maybeConnect()
    }

    /// Exponential backoff from [baseBackoffMs], capped at [maxBackoffMs].
    fun backoffMs(f: Int): Long {
        if (f <= 0) return 0L
        val shift = if (f - 1 > 20) 20 else f - 1
        val ms = baseBackoffMs shl shift
        return if (ms >= maxBackoffMs) maxBackoffMs else ms
    }

    private fun maybeConnect() {
        val c = config ?: return
        if (!wanted) return
        if (state == LinkState.Up || state == LinkState.Connecting) return
        state = LinkState.Connecting
        transport.start(c)
    }
}
