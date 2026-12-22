package `in`.abhijithvijayan.opendash

import android.content.SharedPreferences

// A stored value of another type (a file written by hand as root, or by an
// older build under the same key) reads as the default instead of throwing.
internal fun SharedPreferences.safeString(key: String, def: String?): String? =
    try { getString(key, def) } catch (_: ClassCastException) { def }

internal fun SharedPreferences.safeInt(key: String, def: Int): Int =
    try { getInt(key, def) } catch (_: ClassCastException) { def }

internal fun SharedPreferences.safeLong(key: String, def: Long): Long =
    try { getLong(key, def) } catch (_: ClassCastException) { def }

internal fun SharedPreferences.safeBoolean(key: String, def: Boolean): Boolean =
    try { getBoolean(key, def) } catch (_: ClassCastException) { def }
