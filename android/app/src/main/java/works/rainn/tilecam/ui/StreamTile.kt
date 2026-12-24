package works.rainn.tilecam.ui

import androidx.compose.animation.AnimatedVisibility
import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.animation.core.tween
import androidx.compose.animation.fadeIn
import androidx.compose.animation.fadeOut
import androidx.compose.animation.scaleIn
import androidx.compose.animation.scaleOut
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.gestures.awaitEachGesture
import androidx.compose.foundation.gestures.awaitFirstDown
import androidx.compose.foundation.gestures.calculateCentroid
import androidx.compose.foundation.gestures.calculatePan
import androidx.compose.foundation.gestures.calculateZoom
import androidx.compose.foundation.gestures.detectTapGestures
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.VolumeOff
import androidx.compose.material.icons.filled.Close
import androidx.compose.material.icons.filled.Refresh
import androidx.compose.material.icons.filled.RestartAlt
import androidx.compose.material.icons.filled.SignalWifiConnectedNoInternet4
import androidx.compose.material.icons.filled.WarningAmber
import androidx.compose.material.icons.filled.WifiOff
import androidx.compose.material3.ExperimentalMaterial3ExpressiveApi
import androidx.compose.material3.Icon
import androidx.compose.material3.LoadingIndicator
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableFloatStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberUpdatedState
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clipToBounds
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.TransformOrigin
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.hapticfeedback.HapticFeedbackType
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.input.pointer.positionChanged
import androidx.compose.ui.layout.layout
import androidx.compose.ui.layout.onSizeChanged
import androidx.compose.ui.unit.Constraints
import androidx.compose.ui.platform.LocalHapticFeedback
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.compose.ui.viewinterop.AndroidView
import dev.chrisbanes.haze.hazeSource
import dev.chrisbanes.haze.rememberHazeState
import kotlinx.coroutines.delay
import org.webrtc.PeerConnection.IceConnectionState
import works.rainn.tilecam.data.Settings
import works.rainn.tilecam.data.StreamViewState
import works.rainn.tilecam.data.ViewTransform
import works.rainn.tilecam.data.coverSize
import works.rainn.tilecam.data.displayName
import works.rainn.tilecam.rtc.VideoTextureView
import works.rainn.tilecam.rtc.WebRtcClient
import java.util.Locale

/**
 * One camera: live video with pinch-zoom and pan (remembered per camera), double tap to
 * zoom, long press to mute, and the same status states as the Apple tile.
 */
@OptIn(ExperimentalMaterial3ExpressiveApi::class)
@Composable
fun StreamTile(
    name: String,
    client: WebRtcClient,
    settings: Settings,
    showUI: Boolean,
    onToggleUI: () -> Unit,
    modifier: Modifier = Modifier,
) {
    val haptics = LocalHapticFeedback.current
    var transform by remember(name) { mutableStateOf(ViewTransform()) }
    var tileWidth by remember { mutableFloatStateOf(0f) }
    var tileHeight by remember { mutableFloatStateOf(0f) }
    var videoAspect by remember { mutableFloatStateOf(0f) }
    var recoveryFlash by remember { mutableStateOf(false) }
    var wasDisconnected by remember { mutableStateOf(false) }
    val tileHaze = rememberHazeState()

    val audible = settings.isStreamAudible(name)
    LaunchedEffect(client) { client.connect() }
    LaunchedEffect(audible, client.hasAudio) { client.isAudioEnabled = audible }

    // A green flash when a dropped camera comes back.
    val state = client.connectionState
    LaunchedEffect(state) {
        if (state == IceConnectionState.FAILED || state == IceConnectionState.DISCONNECTED) {
            wasDisconnected = true
        } else if ((state == IceConnectionState.CONNECTED || state == IceConnectionState.COMPLETED) && wasDisconnected) {
            wasDisconnected = false
            recoveryFlash = true
            delay(800)
            recoveryFlash = false
        }
    }

    fun persist(t: ViewTransform) {
        if (tileWidth > 0 && tileHeight > 0) settings.saveViewState(name, StreamViewState.of(t, tileWidth, tileHeight))
    }

    // The saved view is in fractions of the tile: apply it once the size is known, and again
    // whenever the tile changes size (rotation, Picture in Picture), then keep it on screen.
    LaunchedEffect(tileWidth, tileHeight) {
        if (tileWidth > 0 && tileHeight > 0) {
            transform = settings.loadViewState(name).toTransform(tileWidth, tileHeight).limited(tileWidth, tileHeight)
        }
    }

    val currentToggle by rememberUpdatedState(onToggleUI)
    val flashAlpha by animateFloatAsState(if (recoveryFlash) 0.5f else 0f, tween(600), label = "flash")

    Box(
        modifier
            .clipToBounds()
            .background(Color.Black)
            .onSizeChanged { tileWidth = it.width.toFloat(); tileHeight = it.height.toFloat() }
            .pointerInput(name) {
                detectTapGestures(
                    onTap = { currentToggle() },
                    onDoubleTap = { p ->
                        val next = transform.doubleTapped(p.x, p.y).limited(tileWidth, tileHeight)
                        transform = next
                        persist(next)
                        haptics.performHapticFeedback(HapticFeedbackType.ContextClick)
                    },
                    onLongPress = {
                        settings.toggleMute(name)
                        haptics.performHapticFeedback(HapticFeedbackType.LongPress)
                    },
                )
            }
            .pointerInput(name) {
                // Pinch to zoom, drag to pan; settle on screen when the fingers lift.
                awaitEachGesture {
                    awaitFirstDown(requireUnconsumed = false)
                    var moved = false
                    do {
                        val event = awaitPointerEvent()
                        val zoom = event.calculateZoom()
                        val pan = event.calculatePan()
                        val pointers = event.changes.count { it.pressed }
                        val zooming = pointers >= 2 && zoom != 1f
                        val panning = transform.scale > 1.01f && pan != androidx.compose.ui.geometry.Offset.Zero
                        if (zooming || panning || moved) {
                            if (zooming || panning) {
                                val c = event.calculateCentroid()
                                transform = transform.zoomAndPan(zoom, c.x, c.y, pan.x, pan.y)
                                moved = true
                            }
                            event.changes.forEach { if (it.positionChanged()) it.consume() }
                        }
                    } while (event.changes.any { it.pressed })
                    if (moved && tileWidth > 0) {
                        val settled = transform.limited(tileWidth, tileHeight)
                        transform = settled
                        persist(settled)
                    }
                }
            },
    ) {
        // The video, zoomed and panned. Also the source the tile's glass blurs.
        Box(
            Modifier
                .fillMaxSize()
                .hazeSource(tileHaze)
                .graphicsLayer {
                    transformOrigin = TransformOrigin(0f, 0f)
                    scaleX = transform.scale
                    scaleY = transform.scale
                    translationX = transform.tx
                    translationY = transform.ty
                },
            contentAlignment = Alignment.Center,
        ) {
            // Crop to fill: no black bars. Pinch to zoom starts from this framing.
            val videoModifier = Modifier.fillToCrop(videoAspect)
            AndroidView(
                factory = { ctx ->
                    VideoTextureView(ctx).also { v ->
                        v.onFirstFrame = { client.markVideoReady() }
                        v.onVideoSize = { w, h -> if (h > 0) videoAspect = w.toFloat() / h }
                        client.attach(v)
                    }
                },
                onRelease = { v ->
                    client.detach(v)
                    v.release()
                },
                modifier = videoModifier.testTag(if (client.videoReady) "tile-$name-playing" else "tile-$name-video"),
            )
        }

        StatusOverlay(name, client)

        // Recovery flash border.
        Box(Modifier.fillMaxSize().border(1.5.dp, TileColors.live.copy(alpha = flashAlpha), RoundedCornerShape(4.dp)))

        AudioIndicator(client, audible, Modifier.align(Alignment.TopStart).padding(10.dp))

        AnimatedVisibility(
            visible = showUI,
            enter = fadeIn(),
            exit = fadeOut(),
            modifier = Modifier.align(Alignment.BottomStart),
        ) {
            BottomBar(
                name = name,
                client = client,
                transform = transform,
                tileHaze = tileHaze,
                onRecenter = {
                    transform = ViewTransform()
                    persist(transform)
                    haptics.performHapticFeedback(HapticFeedbackType.ContextClick)
                },
            )
        }
    }
}

@OptIn(ExperimentalMaterial3ExpressiveApi::class)
@Composable
private fun StatusOverlay(name: String, client: WebRtcClient) {
    Box(Modifier.fillMaxSize(), contentAlignment = Alignment.Center) {
        when {
            client.isUnreachable && !client.videoReady -> Column(
                Modifier.fillMaxSize().clickable { client.reconnect() }.testTag("tile-$name-unreachable"),
                horizontalAlignment = Alignment.CenterHorizontally,
                verticalArrangement = Arrangement.Center,
            ) {
                Icon(Icons.Filled.SignalWifiConnectedNoInternet4, null, tint = TileColors.warning.copy(alpha = 0.75f))
                Spacer(Modifier.size(6.dp))
                Text("Camera unreachable", color = TileColors.warning.copy(alpha = 0.75f), fontSize = 12.sp, fontWeight = FontWeight.Medium)
                Text(displayName(name), color = Color.White.copy(alpha = 0.4f), fontSize = 11.sp)
            }
            client.connectionState == IceConnectionState.FAILED -> Column(horizontalAlignment = Alignment.CenterHorizontally) {
                Icon(Icons.Filled.WarningAmber, null, tint = TileColors.error.copy(alpha = 0.85f))
                if (!client.isRetrying) {
                    Spacer(Modifier.size(8.dp))
                    GlassIconButton(Icons.Filled.Refresh, "Retry connection", onClick = { client.reconnect() }, state = null)
                }
            }
            client.connectionState == IceConnectionState.DISCONNECTED ->
                StatusLabel(Icons.Filled.WifiOff, "Disconnected", TileColors.warning)
            client.connectionState == IceConnectionState.CLOSED ->
                StatusLabel(Icons.Filled.Close, "Stream ended", Color.White.copy(alpha = 0.5f))
            !client.videoReady -> LoadingIndicator(
                Modifier.size(40.dp).testTag("tile-$name-connecting"),
                color = Color.White.copy(alpha = 0.7f),
            )
        }
    }
}

@Composable
private fun StatusLabel(icon: androidx.compose.ui.graphics.vector.ImageVector, label: String, color: Color) {
    Column(horizontalAlignment = Alignment.CenterHorizontally) {
        Icon(icon, null, tint = color.copy(alpha = 0.8f))
        Spacer(Modifier.size(6.dp))
        Text(label, color = color.copy(alpha = 0.7f), fontSize = 12.sp, fontWeight = FontWeight.Medium)
    }
}

@Composable
private fun AudioIndicator(client: WebRtcClient, audible: Boolean, modifier: Modifier) {
    when {
        client.hasAudio -> AudioLevelBars(client.audioLevel, muted = !audible, modifier = modifier)
        client.audioUnavailable -> Icon(
            Icons.AutoMirrored.Filled.VolumeOff,
            contentDescription = "Audio unavailable",
            tint = TileColors.warning.copy(alpha = 0.6f),
            modifier = modifier.size(14.dp),
        )
    }
}

/** Three small bars that follow the camera's audio level; grey when muted. */
@Composable
fun AudioLevelBars(level: Float, muted: Boolean, modifier: Modifier = Modifier) {
    val l = level.coerceIn(0f, 1f)
    val color = when {
        muted -> Color.White.copy(alpha = 0.25f)
        l > 0.5f -> TileColors.warning.copy(alpha = 0.7f)
        else -> Color.White.copy(alpha = 0.55f)
    }
    Row(modifier.size(width = 14.dp, height = 12.dp), horizontalArrangement = Arrangement.spacedBy(2.dp), verticalAlignment = Alignment.Bottom) {
        for (m in listOf(0.7f, 1f, 0.5f)) {
            val h by animateFloatAsState(maxOf(0.15f, l * m), tween(150), label = "bar")
            Box(
                Modifier
                    .width(3.dp)
                    .fillMaxSize()
                    .graphicsLayer {
                        transformOrigin = TransformOrigin(0.5f, 1f)
                        scaleY = h
                    }
                    .background(color, RoundedCornerShape(1.dp))
            )
        }
    }
}

@OptIn(ExperimentalMaterial3ExpressiveApi::class)
@Composable
private fun BottomBar(
    name: String,
    client: WebRtcClient,
    transform: ViewTransform,
    tileHaze: dev.chrisbanes.haze.HazeState,
    onRecenter: () -> Unit,
) {
    Row(
        Modifier.padding(6.dp),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(6.dp),
    ) {
        Pill { Text(displayName(name), color = Color.White, fontSize = 11.sp, fontWeight = FontWeight.Medium) }
        StateDot(client.connectionState)
        if (client.isRetrying) {
            Pill {
                LoadingIndicator(Modifier.size(14.dp), color = Color.White)
                Spacer(Modifier.width(3.dp))
                Text("${client.retryCount}", color = Color.White.copy(alpha = 0.7f), fontSize = 9.sp, fontFamily = FontFamily.Monospace)
            }
        }
        if (transform.scale > 1.01f) {
            Pill {
                Text(
                    String.format(Locale.US, "%.1fx", transform.scale),
                    color = Color.White.copy(alpha = 0.6f), fontSize = 9.sp, fontFamily = FontFamily.Monospace,
                )
            }
        }
        AnimatedVisibility(!transform.isIdentity, enter = scaleIn() + fadeIn(), exit = scaleOut() + fadeOut()) {
            GlassIconButton(
                Icons.Filled.RestartAlt, "Recenter camera", onRecenter,
                tint = Color.White.copy(alpha = 0.8f), state = tileHaze,
            )
        }
    }
}

@Composable
private fun Pill(content: @Composable () -> Unit) {
    Row(
        Modifier
            .background(Color.Black.copy(alpha = 0.45f), CircleShape)
            .padding(horizontal = 8.dp, vertical = 4.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) { content() }
}

@Composable
private fun StateDot(state: IceConnectionState) {
    val color = when (state) {
        IceConnectionState.CONNECTED, IceConnectionState.COMPLETED -> TileColors.live
        IceConnectionState.NEW, IceConnectionState.CHECKING -> TileColors.connecting
        IceConnectionState.FAILED -> TileColors.error
        IceConnectionState.DISCONNECTED -> TileColors.warning
        else -> Color.White.copy(alpha = 0.4f)
    }
    Box(Modifier.size(7.dp).background(color, CircleShape))
}

/** Lays the video out larger than the tile, centred, so it covers the tile; the tile clips the rest. */
private fun Modifier.fillToCrop(aspect: Float): Modifier = layout { measurable, constraints ->
    if (!constraints.hasBoundedWidth || !constraints.hasBoundedHeight) {
        val p = measurable.measure(constraints)
        return@layout layout(p.width, p.height) { p.place(0, 0) }
    }
    val w = constraints.maxWidth
    val h = constraints.maxHeight
    val (cw, ch) = coverSize(w, h, aspect)
    val p = measurable.measure(Constraints.fixed(cw, ch))
    layout(w, h) { p.place((w - cw) / 2, (h - ch) / 2) }
}
