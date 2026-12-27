package app.grove.ui

import android.Manifest
import android.content.ClipboardManager
import android.content.Context
import android.os.Build
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.camera.core.CameraSelector
import androidx.camera.core.ImageProxy
import androidx.camera.view.CameraController
import androidx.camera.view.LifecycleCameraController
import androidx.camera.view.PreviewView
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.aspectRatio
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.widthIn
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberUpdatedState
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.unit.dp
import androidx.compose.ui.viewinterop.AndroidView
import androidx.lifecycle.compose.LocalLifecycleOwner
import app.grove.core.PairLink
import app.grove.sync.NEARBY
import app.grove.sync.SyncState
import app.grove.sync.agoText
import app.grove.sync.help
import app.grove.sync.line
import app.grove.sync.mayUseLan
import com.google.zxing.BinaryBitmap
import com.google.zxing.PlanarYUVLuminanceSource
import com.google.zxing.ReaderException
import com.google.zxing.common.HybridBinarizer
import com.google.zxing.qrcode.QRCodeReader
import java.util.concurrent.Executors
import kotlinx.coroutines.launch

/** Scan or paste a code, confirm, then watch the first exchange. [link] may come from another app. */
@Composable
fun PairScreen(link: String) {
    val ui = ui
    val ctx = LocalContext.current
    var found by remember { mutableStateOf(PairLink.parse(link)) }
    var wrong by rememberSaveable { mutableStateOf(link.isNotEmpty() && found == null) }
    var paired by rememberSaveable { mutableStateOf(false) }
    val read = { text: String ->
        val p = PairLink.parse(text)
        if (p != null) found = p
        wrong = p == null
    }
    val notify = rememberLauncherForActivityResult(ActivityResultContracts.RequestPermission()) {}
    val near = rememberLauncherForActivityResult(ActivityResultContracts.RequestPermission()) {
        ui.app.sync.retry()
        ui.app.sync.keepScheduled()
    }
    if (paired) return PairedPage()

    Page("Pair with a Mac", ui::back) {
        Text("On your Mac, open Grove's settings and choose Pair a phone.", color = tokens.ink, style = Type.body)
        if (found == null) Scanner(read)
        if (wrong) Text("That is not a Grove pairing code. Show a new one on your Mac and try again.", Modifier.padding(top = 8.dp), tokens.attention, style = Type.body)
        QuietButton("Paste a code instead", {
            val clip = ctx.getSystemService(ClipboardManager::class.java).primaryClip
            read(clip?.takeIf { it.itemCount > 0 }?.getItemAt(0)?.coerceToText(ctx)?.toString().orEmpty())
        }, Modifier.outdent())
    }
    // A link can come from anywhere, so the person sees whose Mac it is and decides.
    found?.let { p ->
        Sheet("Combine the tasks on this phone with ${p.name}?", { found = null }) {
            Text("Both devices will show the same tasks. Only do this with your own Mac.", color = tokens.muted, style = Type.body)
            Row(Modifier.fillMaxWidth().padding(top = 16.dp), Arrangement.SpaceBetween) {
                QuietButton("Cancel", { found = null }, Modifier.outdent(), tokens.muted)
                MainButton("Combine", {
                    found = null
                    paired = true
                    ui.app.scope.launch { ui.app.sync.pair(p) }
                    if (!ctx.mayUseLan()) near.launch(NEARBY)
                    else if (Build.VERSION.SDK_INT >= 33 && !ui.app.alerts.canNotify) notify.launch(Manifest.permission.POST_NOTIFICATIONS)
                })
            }
        }
    }
}

@Composable
private fun PairedPage() {
    val ui = ui
    val pair by ui.app.repo.pair.collectAsState()
    val prefs by ui.app.settings.prefs.collectAsState()
    val state by ui.app.sync.state.collectAsState(SyncState.Looking)
    val permit = rememberLauncherForActivityResult(ActivityResultContracts.RequestPermission()) { ui.app.sync.retry(); ui.app.sync.keepScheduled() }
    rememberNow().value
    Page("Paired with ${pair?.name.orEmpty()}", ui::back, bottom = {}) {
        Text(state.line(prefs.lastSync.takeIf { it > 0 }?.let { agoText(System.currentTimeMillis() - it) }), color = tokens.ink, style = Type.lead)
        Text(state.help() ?: "From now on this happens by itself whenever both are on the same Wi-Fi.", Modifier.padding(top = 6.dp, bottom = 12.dp), tokens.muted, style = Type.body)
        if (state == SyncState.NotAllowed) QuietButton("Allow", { permit.launch(NEARBY) }, Modifier.outdent())
        Line()
        InstantSwitch()
        MainButton("Done", { ui.nav.popBackStack(Routes.TODAY, inclusive = false) }, Modifier.padding(top = 16.dp))
    }
}

@Composable
private fun Scanner(onCode: (String) -> Unit) {
    val ctx = LocalContext.current
    val owner = LocalLifecycleOwner.current
    var allowed by remember { mutableStateOf(ctx.has(Manifest.permission.CAMERA)) }
    var refused by remember { mutableStateOf(false) }
    val ask = rememberLauncherForActivityResult(ActivityResultContracts.RequestPermission()) { allowed = it; refused = !it }
    if (!allowed) {
        Text(
            if (refused) "Without the camera, copy the code's link on your Mac, send it to this phone and paste it here." else "Then scan the code it shows. The camera is used for nothing else.",
            Modifier.padding(vertical = 12.dp), tokens.muted, style = Type.body,
        )
        if (refused) QuietButton("Allow the camera in settings", { ctx.openAppSettings() }, Modifier.outdent()) else MainButton("Scan code", { ask.launch(Manifest.permission.CAMERA) })
        return
    }
    val seen by rememberUpdatedState(onCode)
    val controller = remember {
        val worker = Executors.newSingleThreadExecutor()
        val reader = QRCodeReader()
        LifecycleCameraController(ctx).apply {
            cameraSelector = CameraSelector.DEFAULT_BACK_CAMERA
            setEnabledUseCases(CameraController.IMAGE_ANALYSIS)
            setImageAnalysisAnalyzer(worker) { image ->
                image.use { reader.read(it) }?.let { text -> androidx.core.content.ContextCompat.getMainExecutor(ctx).execute { seen(text) } }
            }
        }
    }
    LaunchedEffect(owner) { controller.bindToLifecycle(owner) }
    androidx.compose.runtime.DisposableEffect(Unit) {
        onDispose {
            controller.clearImageAnalysisAnalyzer()
            controller.unbind()
        }
    }
    AndroidView(
        { c: Context -> PreviewView(c).apply { this.controller = controller; implementationMode = PreviewView.ImplementationMode.COMPATIBLE } },
        Modifier.padding(vertical = 12.dp).widthIn(max = 360.dp).fillMaxWidth().aspectRatio(1f).clip(CardShape).semantics { contentDescription = "Camera, point it at the code" },
    )
}

/** Only brightness matters, and that is the first plane of a camera image. */
private fun QRCodeReader.read(image: ImageProxy): String? {
    val plane = image.planes[0]
    val bytes = ByteArray(plane.buffer.remaining()).also(plane.buffer::get)
    val width = plane.rowStride
    if (bytes.size < width * (image.height - 1) + image.width) return null
    val full = if (bytes.size >= width * image.height) bytes else bytes.copyOf(width * image.height)
    val source = PlanarYUVLuminanceSource(full, width, image.height, 0, 0, image.width, image.height, false)
    return try {
        decode(BinaryBitmap(HybridBinarizer(source))).text
    } catch (_: ReaderException) {
        null
    } finally {
        reset()
    }
}
