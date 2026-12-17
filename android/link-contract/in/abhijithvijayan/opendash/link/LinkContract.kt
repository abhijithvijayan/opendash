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
    const val VERSION = 1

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

    // engine -> OpenDash.
    const val MSG_WELCOME = 101

    /// The engine's lifecycle state under [K_STATE], one of [STATE_OFF],
    /// [STATE_CONNECTING], [STATE_UP], [STATE_BACKOFF]. Informational only:
    /// OpenDash logs it and may show it in Diagnostics; it changes no rule.
    const val MSG_STATUS = 102

    const val K_VERSION = "version"
    const val K_CONFIG = "config"
    const val K_STATE = "state"

    const val STATE_OFF = "off"
    const val STATE_CONNECTING = "connecting"
    const val STATE_UP = "up"
    const val STATE_BACKOFF = "backoff"
}
