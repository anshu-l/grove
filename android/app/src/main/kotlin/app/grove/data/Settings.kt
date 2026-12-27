package app.grove.data

import android.content.Context
import app.grove.core.Quiet
import java.time.LocalTime
import java.util.UUID
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.update

enum class Appearance { System, Light, Dark }

/** What the recogniser should expect. [tags] in order of preference; empty means the phone's language. */
enum class VoiceLanguage(val label: String, val tags: List<String>) {
    Phone("Phone language", emptyList()),
    English("English", listOf("en-IN")),
    Hindi("Hindi", listOf("hi-IN")),
    Mixed("Hindi and English", listOf("hi-IN", "en-IN")),
}

/** The simple timer behind Start. It counts down when [targetMin] is known, else up. */
data class Timer(val taskId: String, val beforeMs: Long, val runningSince: Long?, val targetMin: Int?) {
    fun elapsedMs(now: Long) = beforeMs + (runningSince?.let { (now - it).coerceAtLeast(0) } ?: 0)
    fun endsAt(): Long? = if (runningSince == null || targetMin == null) null else runningSince - beforeMs + targetMin * 60_000L
    fun paused(now: Long) = copy(beforeMs = elapsedMs(now), runningSince = null)
    fun resumed(now: Long) = if (runningSince != null) this else copy(runningSince = now)
}

data class Prefs(
    val welcomed: Boolean = false,
    val appearance: Appearance = Appearance.System,
    /** Minutes before the start or deadline that a new timed task reminds; null for none. */
    val reminder: Int? = 10,
    val quietOn: Boolean = false,
    val quietFrom: LocalTime = LocalTime.of(22, 0),
    val quietTo: LocalTime = LocalTime.of(7, 0),
    val voice: VoiceLanguage = VoiceLanguage.Phone,
    /** The person agreed that audio may go to the phone's online speech service. */
    val voiceOnline: Boolean = false,
    val widgetSolid: Boolean = false,
    val timer: Timer? = null,
    /** Asked once for notifications; after that it is a matter for Settings. */
    val askedNotices: Boolean = false,
    /** Alerts up to this moment have been handled. */
    val alertedUpTo: Long = 0,
    /** Alerts of the last minutes that have been shown, so that none sounds twice. */
    val announced: Set<String> = emptySet(),
    /** The task file was damaged and set aside; shown until acknowledged. */
    val damaged: Boolean = false,
    /** Words typed for a new task but not added yet. */
    val typed: String = "",
    /** A service keeps the call to the Mac open, so changes made there show at once. */
    val instant: Boolean = true,
    val lastSync: Long = 0,
    /** The last time everything was compared, not only news. */
    val lastFull: Long = 0,
    /** Where the Mac answered last, "192.168.1.20:47800". */
    val macAddress: String? = null,
    /** Minutes the Mac's clock is ahead, when that is worth a word. */
    val clockOff: Int = 0,
) {
    val quiet: Quiet? get() = if (quietOn) Quiet(quietFrom, quietTo) else null
}

class Settings(ctx: Context) {
    private val store = ctx.getSharedPreferences("settings", Context.MODE_PRIVATE)
    private val flow = MutableStateFlow(read())
    val prefs: StateFlow<Prefs> = flow
    val now: Prefs get() = flow.value

    /** Goes with our own requests to listen, so that no other app or link can switch the microphone on. */
    val speakKey: String = store.getString("speakKey", null)
        ?: UUID.randomUUID().toString().also { store.edit().putString("speakKey", it).apply() }

    fun update(change: (Prefs) -> Prefs) {
        flow.update(change)
        write(flow.value)
    }

    private fun read(): Prefs {
        val d = Prefs()
        fun time(name: String, default: LocalTime) = LocalTime.ofSecondOfDay(store.getInt(name, default.toSecondOfDay()).toLong())
        val timer = store.getString("timerTask", null)?.let {
            Timer(it, store.getLong("timerBefore", 0), store.getLong("timerSince", 0).takeIf { t -> t > 0 },
                store.getInt("timerTarget", 0).takeIf { t -> t > 0 })
        }
        return Prefs(
            welcomed = store.getBoolean("welcomed", d.welcomed),
            appearance = Appearance.entries.getOrElse(store.getInt("appearance", 0)) { d.appearance },
            reminder = store.getInt("reminder", 10).takeIf { it >= 0 },
            quietOn = store.getBoolean("quietOn", d.quietOn),
            quietFrom = time("quietFrom", d.quietFrom),
            quietTo = time("quietTo", d.quietTo),
            voice = VoiceLanguage.entries.getOrElse(store.getInt("voice", 0)) { d.voice },
            voiceOnline = store.getBoolean("voiceOnline", d.voiceOnline),
            widgetSolid = store.getBoolean("widgetSolid", d.widgetSolid),
            timer = timer,
            askedNotices = store.getBoolean("askedNotices", false),
            alertedUpTo = store.getLong("alertedUpTo", 0),
            announced = store.getStringSet("announced", null)?.toSet().orEmpty(),
            damaged = store.getBoolean("damaged", false),
            typed = store.getString("typed", null).orEmpty(),
            lastSync = store.getLong("lastSync", 0),
            lastFull = store.getLong("lastFull", 0),
            macAddress = store.getString("macAddress", null),
            clockOff = store.getInt("clockOff", 0),
            instant = store.getBoolean("instant", d.instant),
        )
    }

    private fun write(p: Prefs) = store.edit().apply {
        putBoolean("welcomed", p.welcomed)
        putInt("appearance", p.appearance.ordinal)
        putInt("reminder", p.reminder ?: -1)
        putBoolean("quietOn", p.quietOn)
        putInt("quietFrom", p.quietFrom.toSecondOfDay())
        putInt("quietTo", p.quietTo.toSecondOfDay())
        putInt("voice", p.voice.ordinal)
        putBoolean("voiceOnline", p.voiceOnline)
        putBoolean("widgetSolid", p.widgetSolid)
        putBoolean("askedNotices", p.askedNotices)
        putString("timerTask", p.timer?.taskId)
        putLong("timerBefore", p.timer?.beforeMs ?: 0)
        putLong("timerSince", p.timer?.runningSince ?: 0)
        putInt("timerTarget", p.timer?.targetMin ?: 0)
        putLong("alertedUpTo", p.alertedUpTo)
        putStringSet("announced", p.announced)
        putBoolean("damaged", p.damaged)
        putString("typed", p.typed)
        putLong("lastSync", p.lastSync)
        putLong("lastFull", p.lastFull)
        putString("macAddress", p.macAddress)
        putInt("clockOff", p.clockOff)
        putBoolean("instant", p.instant)
    }.apply()
}
