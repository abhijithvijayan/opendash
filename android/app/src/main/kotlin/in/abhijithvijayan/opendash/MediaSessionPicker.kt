package `in`.abhijithvijayan.opendash

/** The small part of a media session used to choose the scooter's local player. */
internal data class MediaSessionCandidate(
    val packageName: String,
    val playing: Boolean,
    val hasMetadata: Boolean,
)

/**
 * Pick a third-party app session, preferring one that is playing. Android's
 * Bluetooth AVRCP session is handled separately by MediaBrowser, and OpenDash
 * must not treat its own notification-listener session as a player.
 */
internal fun pickMediaSessionIndex(
    candidates: List<MediaSessionCandidate>,
    ownPackage: String,
    bluetoothPackage: String,
): Int? {
    fun eligible(index: Int): Boolean {
        val candidate = candidates[index]
        return candidate.packageName != ownPackage && candidate.packageName != bluetoothPackage &&
            (candidate.playing || candidate.hasMetadata)
    }

    return candidates.indices.firstOrNull { eligible(it) && candidates[it].playing }
        ?: candidates.indices.firstOrNull { eligible(it) }
}
