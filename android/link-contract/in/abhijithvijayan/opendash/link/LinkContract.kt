package `in`.abhijithvijayan.opendash.link

/// What OpenDash and the separate OpenDash Link engine app say to each other.
/// Both apps compile this one file (OpenDash from `android/link-contract`, the
/// engine from its own copy), so a change to it must land in both.
///
/// The link is a `Messenger` on the engine's [SERVICE], guarded by the
/// signature permission [PERMISSION]: only an app signed like OpenDash can
/// bind, and OpenDash binds only an engine signed like itself. OpenDash sends
/// [MSG_HELLO] with its own `Messenger` as `replyTo`, then [MSG_START] (with
/// the config JSON under [K_CONFIG]) or [MSG_STOP]; the engine reports its
/// lifecycle state back with [MSG_STATUS].
///
/// OpenDash owns every rule about *when* the link runs (`lib/state/link_state.dart`
/// and `LinkEngineBridge`). The engine owns only how packets move, and holds
/// no policy of its own: it does nothing until OpenDash says start, and a
/// config with no endpoints is the kill switch.
///
/// GPL NOTE: this constants file is trivial and safe to share across the
/// GPL/closed boundary. The pure `LinkController` state machine that ships
/// beside it in `android/link-contract` is OpenDash code under the GPL; the
/// engine app compiling it is the owner's licensing call to make, not an
/// assumption baked in here.
object LinkContract {
    /// Raised with every change to this file's meaning. Each side says its own
    /// ([K_VERSION]) and uses only what both know.
    /// 2: [MSG_CONSENT], [MSG_EVENT], [K_CONSENT], [K_ENGINE], [K_DETAIL].
    const val VERSION = 2

    const val OPENDASH = "in.abhijithvijayan.opendash"

    /// The engine app. A separate, honestly-named, user-visible app: it carries
    /// a VpnService, so Android shows its own ongoing notification and its VPN
    /// key, and it appears in the app list like any other app.
    const val ENGINE = "in.abhijithvijayan.opendash.link"
    const val SERVICE = "in.abhijithvijayan.opendash.link.LinkEngineService"

    /// Signature-level: granted only to an app signed with OpenDash's key.
    const val PERMISSION = "in.abhijithvijayan.opendash.permission.LINK"

    // OpenDash -> engine.
    const val MSG_HELLO = 1

    /// Bring the link up with the config under [K_CONFIG] (the `config` shape of
    /// `link-pending.json`: rotationId, endpoints, params). Repeated with the
    /// same config is a no-op on the engine side.
    const val MSG_START = 2

    /// Take the link down and stay down.
    const val MSG_STOP = 3

    /// Since 2. Raise Android's VPN consent if the rider has not given it yet
    /// (the engine shows the system dialog; nothing else can). The answer
    /// comes back as a [MSG_STATUS] carrying [K_CONSENT].
    const val MSG_CONSENT = 4

    // engine -> OpenDash.

    /// The engine's contract [K_VERSION]; since 2 also its own build
    /// ([K_ENGINE], its versionCode) and whether it holds VPN consent
    /// ([K_CONSENT]).
    const val MSG_WELCOME = 101

    /// The engine's lifecycle state under [K_STATE], one of [STATE_OFF],
    /// [STATE_CONNECTING], [STATE_UP], [STATE_BACKOFF]. Informational only:
    /// OpenDash logs it and may show it in Diagnostics; it changes no rule.
    /// Since 2 it also carries [K_CONSENT].
    const val MSG_STATUS = 102

    /// Since 2. Something worth a line in OpenDash's log happened in the
    /// engine: [K_EVENT] is one of the `EVENT_` names, [K_DETAIL] a short
    /// human-readable reason. The engine keeps no log file of its own, so this
    /// is the record of what it did. Informational only, like [MSG_STATUS];
    /// never carries a key, a token or the device's tunnel address.
    const val MSG_EVENT = 103

    const val K_VERSION = "version"
    const val K_CONFIG = "config"
    const val K_STATE = "state"
    const val K_CONSENT = "consent"
    const val K_ENGINE = "engine"
    const val K_EVENT = "event"
    const val K_DETAIL = "detail"

    /// A start was asked without VPN consent; the consent dialog was raised.
    const val EVENT_CONSENT_NEEDED = "consent_needed"

    /// Since 2. The rider gave VPN consent; the start that waited is carried out.
    const val EVENT_CONSENT_GIVEN = "consent_given"

    /// The config could not be read, or was the kill switch (no endpoints).
    const val EVENT_CONFIG_REJECTED = "config_rejected"

    /// Where the WARP identity for this start came from: detail is `handoff`,
    /// `cache`, or `register` / `enrol` when the engine had to ask Cloudflare.
    const val EVENT_IDENTITY = "identity"

    /// Registration or MASQUE key enrolment with Cloudflare failed.
    const val EVENT_REGISTER_FAILED = "register_failed"

    /// The tunnel is carrying traffic.
    const val EVENT_UP = "up"

    /// The tunnel failed or dropped; detail says why. A backed-off retry follows.
    const val EVENT_DOWN = "down"

    const val STATE_OFF = "off"
    const val STATE_CONNECTING = "connecting"
    const val STATE_UP = "up"
    const val STATE_BACKOFF = "backoff"
}
