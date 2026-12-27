package app.grove.voice

import android.content.Context
import android.content.Intent
import android.os.Build
import android.os.Bundle
import android.speech.RecognitionListener
import android.speech.RecognizerIntent
import android.speech.SpeechRecognizer
import androidx.compose.runtime.Stable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableFloatStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import app.grove.data.VoiceLanguage

enum class Speech { OnDevice, Online, None }

/** What this phone can do. On-device needs Android 12 and a language that is installed. */
fun Context.speech(): Speech = when {
    Build.VERSION.SDK_INT >= 31 && SpeechRecognizer.isOnDeviceRecognitionAvailable(this) -> Speech.OnDevice
    SpeechRecognizer.isRecognitionAvailable(this) -> Speech.Online
    else -> Speech.None
}

enum class Trouble(val text: String) {
    Network("There is no connection to the speech service. You can type instead."),
    Permission("Grove may not use the microphone. Allow it in Android settings, or type instead."),
    Busy("Another app is using the microphone or the speech service. Try again in a moment."),
    Language("This phone cannot recognise the chosen language. Pick another in Settings, or type instead."),
}

/**
 * Listens until [finish], across pauses: the system ends a session at each longer silence, so a new one
 * starts while the person is still thinking. Main thread only. Sound is never stored.
 */
@Stable
class Listener(private val ctx: Context, private val language: VoiceLanguage) : RecognitionListener {
    /** Finished parts and the words still being recognised. */
    var text by mutableStateOf("")
        private set
    var listening by mutableStateOf(false)
        private set

    /** 0 to 1. */
    var level by mutableFloatStateOf(0f)
        private set
    var trouble by mutableStateOf<Trouble?>(null)
        private set

    /** The phone's own recogniser lacks this language; the online one may be tried after asking. */
    var needsOnline by mutableStateOf(false)
        private set

    private var recognizer: SpeechRecognizer? = null
    private var onDevice = false
    private var done = ""
    private var finishing: ((String) -> Unit)? = null

    fun start(online: Boolean) {
        close()
        trouble = null
        needsOnline = false
        onDevice = !online && Build.VERSION.SDK_INT >= 31
        recognizer = if (onDevice && Build.VERSION.SDK_INT >= 31) SpeechRecognizer.createOnDeviceSpeechRecognizer(ctx)
        else SpeechRecognizer.createSpeechRecognizer(ctx)
        recognizer!!.setRecognitionListener(this)
        listening = true
        listen()
    }

    /** Calls [then] with everything said, as soon as the last words are in. */
    fun finish(then: (String) -> Unit) {
        if (!listening) return then(text)
        finishing = then
        recognizer?.stopListening()
    }

    /** Some recognisers never answer [finish]. What was understood so far is then what counts. */
    fun stopWaiting() {
        if (finishing != null) end()
    }

    /** Forgets what was said, for another round. */
    fun reset() {
        close()
        done = ""
        text = ""
        trouble = null
    }

    /** Turns the microphone off. What was heard stays, and a new start goes on behind it. */
    fun close() {
        done = text
        recognizer?.destroy()
        recognizer = null
        listening = false
        finishing = null
        level = 0f
    }

    private fun listen() {
        val intent = Intent(RecognizerIntent.ACTION_RECOGNIZE_SPEECH)
            .putExtra(RecognizerIntent.EXTRA_LANGUAGE_MODEL, RecognizerIntent.LANGUAGE_MODEL_FREE_FORM)
            .putExtra(RecognizerIntent.EXTRA_PARTIAL_RESULTS, true)
            .putExtra(RecognizerIntent.EXTRA_CALLING_PACKAGE, ctx.packageName)
            // Hints only, and not every recogniser takes them.
            .putExtra(RecognizerIntent.EXTRA_SPEECH_INPUT_COMPLETE_SILENCE_LENGTH_MILLIS, 4_000L)
            .putExtra(RecognizerIntent.EXTRA_SPEECH_INPUT_POSSIBLY_COMPLETE_SILENCE_LENGTH_MILLIS, 4_000L)
        language.tags.firstOrNull()?.let { intent.putExtra(RecognizerIntent.EXTRA_LANGUAGE, it) }
        if (Build.VERSION.SDK_INT >= 33) intent.putExtra(RecognizerIntent.EXTRA_ENABLE_FORMATTING, RecognizerIntent.FORMATTING_OPTIMIZE_LATENCY)
        if (Build.VERSION.SDK_INT >= 34 && language.tags.size > 1) intent
            .putExtra(RecognizerIntent.EXTRA_ENABLE_LANGUAGE_SWITCH, RecognizerIntent.LANGUAGE_SWITCH_BALANCED)
            .putStringArrayListExtra(RecognizerIntent.EXTRA_LANGUAGE_SWITCH_ALLOWED_LANGUAGES, ArrayList(language.tags))
        recognizer?.startListening(intent)
    }

    private fun best(results: Bundle?) = results?.getStringArrayList(SpeechRecognizer.RESULTS_RECOGNITION)?.firstOrNull().orEmpty().trim()

    // A pause between two tasks is a line break, which is where the text is split later.
    private fun join(more: String) = listOf(done, more).filter { it.isNotEmpty() }.joinToString("\n")

    private fun end() {
        val then = finishing
        val all = text
        close()
        then?.invoke(all)
    }

    private fun segmentOver() {
        done = text
        if (finishing != null) end() else listen()
    }

    override fun onPartialResults(partial: Bundle?) {
        best(partial).takeIf { it.isNotEmpty() }?.let { text = join(it) }
    }

    override fun onResults(results: Bundle?) {
        best(results).takeIf { it.isNotEmpty() }?.let { text = join(it) }
        segmentOver()
    }

    override fun onError(error: Int) {
        when (error) {
            // Silence is not a fault.
            SpeechRecognizer.ERROR_NO_MATCH, SpeechRecognizer.ERROR_SPEECH_TIMEOUT -> segmentOver()
            SpeechRecognizer.ERROR_LANGUAGE_NOT_SUPPORTED, SpeechRecognizer.ERROR_LANGUAGE_UNAVAILABLE ->
                if (onDevice && SpeechRecognizer.isRecognitionAvailable(ctx)) {
                    close()
                    needsOnline = true
                } else stop(Trouble.Language)
            SpeechRecognizer.ERROR_INSUFFICIENT_PERMISSIONS -> stop(Trouble.Permission)
            SpeechRecognizer.ERROR_NETWORK, SpeechRecognizer.ERROR_NETWORK_TIMEOUT, SpeechRecognizer.ERROR_SERVER,
            SpeechRecognizer.ERROR_SERVER_DISCONNECTED -> stop(Trouble.Network)
            else -> stop(Trouble.Busy)
        }
    }

    /** What was understood so far is kept. */
    private fun stop(why: Trouble) {
        if (finishing != null) return end()
        close()
        trouble = why
    }

    override fun onRmsChanged(rms: Float) {
        level = ((rms + 2f) / 12f).coerceIn(0f, 1f)
    }

    override fun onReadyForSpeech(params: Bundle?) = Unit
    override fun onBeginningOfSpeech() = Unit
    override fun onBufferReceived(buffer: ByteArray?) = Unit
    override fun onEndOfSpeech() = Unit
    override fun onEvent(type: Int, params: Bundle?) = Unit
}
