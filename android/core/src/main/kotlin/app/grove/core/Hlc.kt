package app.grove.core

/**
 * Hybrid logical clock. Values compare as text: 13-digit ms, "-", 4 hex counter, "-", 8 hex device id.
 */
class Hlc(private val device: String, last: String? = null, private val now: () -> Long = System::currentTimeMillis) {
    private var ms = 0L
    private var count = 0

    init {
        require(DEVICE.matches(device)) { "device id must be 8 hex digits" }
        if (last != null) observe(last)
    }

    @Synchronized
    fun next(): String {
        val t = now()
        if (t > ms) {
            ms = t
            count = 0
        } else {
            tick()
        }
        return format(ms, count, device)
    }

    /** Never fall behind a time seen from another device. */
    @Synchronized
    fun observe(t: String) {
        if (!isValid(t)) return
        val seenMs = t.substring(0, 13).toLong()
        val seenCount = t.substring(14, 18).toInt(16)
        if (seenMs > ms || (seenMs == ms && seenCount > count)) {
            ms = seenMs
            count = seenCount
        }
    }

    private fun tick() {
        if (count == 0xffff) {
            ms++
            count = 0
        } else {
            count++
        }
    }

    companion object {
        private val DEVICE = Regex("[0-9a-f]{8}")
        private val SHAPE = Regex("\\d{13}-[0-9a-f]{4}-[0-9a-f]{8}")

        fun isValid(t: String) = SHAPE.matches(t)
        fun millis(t: String): Long = t.substring(0, 13).toLong()
        fun format(ms: Long, count: Int, device: String): String =
            ms.toString().padStart(13, '0') + "-" + count.toString(16).padStart(4, '0') + "-" + device
    }
}
