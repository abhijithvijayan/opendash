package `in`.abhijithvijayan.opendash.projection

/// What OpenDash and its projection apps (OpenDash Auto, the Android Auto
/// receiver, and OpenDash Play, the CarPlay receiver) say to each other.
/// OpenDash compiles this file from `android/projection-contract`, each
/// projection app from its own copy: a change lands in all three.
///
/// The link is a `Messenger` on OpenDash's [SERVICE], guarded by the
/// signature permission [PERMISSION]: only an app signed with OpenDash's key
/// can bind. A projection app binds while it runs, session or not (it has to
/// hear of [K_LOCKED] with no session), sends
/// [MSG_HELLO] with its own `Messenger` as `replyTo` and [K_APP], and gets
/// [MSG_WELCOME] then a [MSG_VEHICLE] snapshot whenever one changes.
///
/// OpenDash decides everything that is sent (`lib/state/projection_link.dart`):
/// the projection apps hold no vehicle rule of their own, read nothing from
/// the scooter themselves, and send no vehicle command. What they send back
/// is what the phone shows ([MSG_SESSION], [MSG_NAV]), which OpenDash may draw
/// on the dashboard.
///
/// Every value is optional: a key that is absent means "not known", never 0.
object ProjectionContract {
    /// Raised with every change to this file's meaning. Each side says its own
    /// ([K_VERSION]) and uses only what both know.
    const val VERSION = 4

    const val OPENDASH = "in.abhijithvijayan.opendash"
    const val SERVICE = "in.abhijithvijayan.opendash.ProjectionLinkService"

    /// Signature-level: granted only to an app signed with OpenDash's key.
    const val PERMISSION = "in.abhijithvijayan.opendash.permission.PROJECTION"

    /// Values of [K_APP].
    const val APP_ANDROID_AUTO = "android_auto"
    const val APP_CARPLAY = "carplay"

    /// A page of OpenDash's, asked for at a rider's tap: an ordered broadcast
    /// to [PAGE_RECEIVER] with [K_PAGE] and [K_APP], needing no link. Result
    /// code [PAGE_ANSWERED] with one of the `PAGE_` answers as its data; any
    /// other code is an OpenDash too old to know it, or one not running: open
    /// Android's own page then.
    const val ACTION_OPEN_PAGE = "in.abhijithvijayan.opendash.OPEN_PAGE"
    const val PAGE_RECEIVER = "in.abhijithvijayan.opendash.PageRequestReceiver"
    const val K_PAGE = "page"
    const val PAGE_BLUETOOTH = "bluetooth"
    const val PAGE_ANSWERED = 1

    /// OpenDash is coming to the front on that page. Keep the phone's way in
    /// up meanwhile: once a phone is paired OpenDash brings the app back.
    const val PAGE_OPENED = "opened"

    /// Not now, and Android's page is not the way round it: say to unlock the
    /// scooter, or to stop.
    const val PAGE_LOCKED = "locked"
    const val PAGE_MOVING = "moving"

    /// OpenDash cannot manage Bluetooth on this scooter: Android's page.
    const val PAGE_UNAVAILABLE = "unavailable"

    /// The phone is connected for calls but never opened Android Auto: a phone
    /// looks for it when Bluetooth connects, not while it stays connected. An
    /// ordered broadcast to [PAGE_RECEIVER] with [K_APP]: OpenDash drops the
    /// one connected phone and connects it again. Keep the phone's way in up,
    /// and do not dial the phone, for some [RECONNECT_QUIET_MS]. No phone is
    /// named: with none or more than one connected the answer is
    /// [PAGE_UNAVAILABLE]. Result code [PAGE_ANSWERED] with
    /// [RECONNECT_STARTED], [RECONNECT_BUSY], [PAGE_LOCKED], [PAGE_MOVING] or
    /// [PAGE_UNAVAILABLE] as its data; any other code is an OpenDash too old to
    /// know it (before [VERSION] 3), or one not running.
    const val ACTION_RECONNECT_PHONE = "in.abhijithvijayan.opendash.RECONNECT_PHONE"
    const val RECONNECT_STARTED = "started"

    /// A call, a pairing or another reconnect is under way.
    const val RECONNECT_BUSY = "busy"

    /// OpenDash's part (up to about 30 s) and the time a phone takes to come in.
    const val RECONNECT_QUIET_MS = 60_000L

    // Projection app -> OpenDash.

    /// First message after binding: [K_VERSION], [K_APP], [K_BUILD] (versionCode).
    const val MSG_HELLO = 1

    /// The phone session: [K_SESSION] is one of [SESSION_IDLE],
    /// [SESSION_CONNECTING], [SESSION_PROJECTING]. Sent on every change, with
    /// [K_SOUND_ON_PHONE] where the app has such a setting.
    const val MSG_SESSION = 2

    /// Turn-by-turn from the phone, sent on every change while guidance runs:
    /// [K_NAV_MANEUVER] (one of the `MANEUVER_` names), [K_NAV_INSTRUCTION]
    /// (the phone's text for it, may be absent), [K_NAV_TURN_DISTANCE_M],
    /// [K_NAV_ROAD] (the road to turn into), [K_NAV_REMAINING_M],
    /// [K_NAV_REMAINING_S], [K_NAV_ETA_EPOCH_S].
    const val MSG_NAV = 3

    /// Guidance stopped on the phone (arrived, cancelled, session gone).
    const val MSG_NAV_END = 4

    /// One line for OpenDash's log: [K_EVENT] is a short name, [K_DETAIL] a
    /// short reason. Never a phone name, an address, a road or a place.
    const val MSG_EVENT = 5

    // OpenDash -> projection app.

    /// OpenDash's [K_VERSION].
    const val MSG_WELCOME = 101

    /// The vehicle as OpenDash wants the phone to see it. Every key optional:
    /// [K_BATTERY_PCT], [K_RANGE_KM], [K_LOW_BATTERY], [K_CAPACITY_WH],
    /// [K_WH_PER_KM], [K_CHARGING], [K_SPEED_KMH], [K_RIDING], [K_GEAR],
    /// [K_NIGHT], [K_LOCKED], [K_PHONE_HELD], [K_MAKE], [K_MODEL], [K_YEAR].
    const val MSG_VEHICLE = 102

    const val K_VERSION = "version"
    const val K_APP = "app"
    const val K_BUILD = "build"
    const val K_SESSION = "session"
    /// Boolean: the rider keeps this session's music on the phone. A phone
    /// connected to the scooter for music would play it there all the same, so
    /// OpenDash takes that link down while the session projects, calls left
    /// alone, and puts it back after. Absent: false.
    const val K_SOUND_ON_PHONE = "sound_on_phone"
    const val K_EVENT = "event"
    const val K_DETAIL = "detail"

    /// Int 0-100.
    const val K_BATTERY_PCT = "battery_pct"
    /// Double, km the rider can still ride (True Range when learned).
    const val K_RANGE_KM = "range_km"
    /// Boolean, OpenDash's own low-battery state.
    const val K_LOW_BATTERY = "low_battery"
    /// Int, usable pack energy in Wh as learned from the scooter. Absent until known.
    const val K_CAPACITY_WH = "capacity_wh"
    /// Double, recent consumption in Wh/km. Absent until known.
    const val K_WH_PER_KM = "wh_per_km"
    /// Boolean.
    const val K_CHARGING = "charging"
    /// Double, km/h.
    const val K_SPEED_KMH = "speed_kmh"
    /// Boolean: OpenDash's riding lockout holds. The phone restricts what the
    /// rider can do while this is true.
    const val K_RIDING = "riding"
    /// String, one of the `GEAR_` names.
    const val K_GEAR = "gear"
    /// Boolean: the dashboard is in its dark style.
    const val K_NIGHT = "night"
    /// Boolean: the scooter is locked, and has been for some seconds. End a
    /// running session, so calls and guidance are the phone's again, and start
    /// none until this is false: no wake, no dialling, a phone that comes by
    /// itself is turned away. Once false, a phone whose session the lock ended
    /// is brought back without coming to the front; one the rider had
    /// disconnected is not. Absent: not known, change nothing for it.
    const val K_LOCKED = "locked"
    /// Boolean: OpenDash keeps the phone off the scooter's Bluetooth now, from
    /// the moment the scooter locks ([K_LOCKED] waits some seconds). Dial no
    /// phone over Bluetooth while it is true, or the call brings back the phone
    /// OpenDash has just let go. It ends nothing: a running session is
    /// [K_LOCKED]'s. Absent: false (before [VERSION] 4).
    const val K_PHONE_HELD = "phone_held"
    /// Strings for the phone's vehicle list.
    const val K_MAKE = "make"
    const val K_MODEL = "model"
    const val K_YEAR = "year"

    const val K_NAV_MANEUVER = "nav_maneuver"
    const val K_NAV_INSTRUCTION = "nav_instruction"
    /// Int, metres.
    const val K_NAV_TURN_DISTANCE_M = "nav_turn_distance_m"
    const val K_NAV_ROAD = "nav_road"
    /// Int, metres.
    const val K_NAV_REMAINING_M = "nav_remaining_m"
    /// Int, seconds.
    const val K_NAV_REMAINING_S = "nav_remaining_s"
    /// Long, Unix seconds.
    const val K_NAV_ETA_EPOCH_S = "nav_eta_epoch_s"

    const val SESSION_IDLE = "idle"
    const val SESSION_CONNECTING = "connecting"
    const val SESSION_PROJECTING = "projecting"

    const val GEAR_PARK = "park"
    const val GEAR_DRIVE = "drive"
    const val GEAR_REVERSE = "reverse"

    const val MANEUVER_STRAIGHT = "straight"
    const val MANEUVER_LEFT = "left"
    const val MANEUVER_RIGHT = "right"
    const val MANEUVER_SLIGHT_LEFT = "slight_left"
    const val MANEUVER_SLIGHT_RIGHT = "slight_right"
    const val MANEUVER_SHARP_LEFT = "sharp_left"
    const val MANEUVER_SHARP_RIGHT = "sharp_right"
    const val MANEUVER_U_TURN = "u_turn"
    const val MANEUVER_ROUNDABOUT = "roundabout"
    const val MANEUVER_MERGE = "merge"
    const val MANEUVER_FORK_LEFT = "fork_left"
    const val MANEUVER_FORK_RIGHT = "fork_right"
    const val MANEUVER_ARRIVE = "arrive"
    const val MANEUVER_DEPART = "depart"
    const val MANEUVER_UNKNOWN = "unknown"
}
