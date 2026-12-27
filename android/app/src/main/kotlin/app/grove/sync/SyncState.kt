package app.grove.sync

/** What the person may rely on. It only claims to be up to date after the Mac has answered. */
sealed interface SyncState {
    data object NotPaired : SyncState
    data object NotAllowed : SyncState
    data object Looking : SyncState
    data object Working : SyncState
    data class UpToDate(val live: Boolean) : SyncState
    data class Away(val waiting: Int) : SyncState
    data class NotFound(val mac: String, val waiting: Int) : SyncState
    data class Refused(val mac: String) : SyncState
}

private fun waitingText(n: Int) = if (n == 1) "1 change waiting" else "$n changes waiting"

/** One line for More and Settings. [ago] is "2 min ago", or null when it never synced. */
fun SyncState.line(ago: String?): String = when (this) {
    SyncState.NotPaired -> "Only on this phone"
    SyncState.NotAllowed -> "Needs permission"
    SyncState.Looking -> "Looking for your Mac"
    SyncState.Working -> "Syncing"
    is SyncState.UpToDate -> if (live || ago == null) "Up to date" else "Up to date, $ago"
    is SyncState.Away -> if (waiting > 0) waitingText(waiting) else ago?.let { "Last synced $it" } ?: "Not synced yet"
    is SyncState.NotFound -> if (waiting > 0) waitingText(waiting) else "Mac not found"
    is SyncState.Refused -> "Pair again"
}

/** What to do about it; null when there is nothing to do. */
fun SyncState.help(): String? = when (this) {
    SyncState.NotPaired, SyncState.Looking, SyncState.Working, is SyncState.UpToDate -> null
    SyncState.NotAllowed -> "Android needs your permission before Grove can reach your Mac over Wi-Fi."
    is SyncState.Away -> if (waiting == 1) "It will sync when this phone and your Mac are on the same Wi-Fi."
    else "Everything syncs by itself when this phone and your Mac are on the same Wi-Fi."
    is SyncState.NotFound -> "$mac did not answer on this Wi-Fi. It may be asleep, or on another network. Some college, " +
        "office and cafe networks block devices from seeing each other; a phone hotspot works there."
    is SyncState.Refused -> "$mac no longer knows this phone. Pair again with a new code; your tasks stay here."
}

/** "just now", "2 min ago", "3 h ago", "4 days ago" */
fun agoText(ms: Long): String = when (val min = ms / 60_000) {
    in Long.MIN_VALUE..0 -> "just now"
    in 1..59 -> "$min min ago"
    in 60..1439 -> "${min / 60} h ago"
    in 1440..2879 -> "1 day ago"
    else -> "${min / 1440} days ago"
}
