package works.rainn.tilecam.ui

import androidx.compose.animation.AnimatedVisibility
import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.animation.fadeIn
import androidx.compose.animation.fadeOut
import androidx.compose.animation.slideInVertically
import androidx.compose.animation.slideOutVertically
import androidx.compose.foundation.Image
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.gestures.detectTapGestures
import androidx.compose.foundation.interaction.MutableInteractionSource
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ExperimentalLayoutApi
import androidx.compose.foundation.layout.FlowRow
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.WindowInsets
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.imePadding
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.safeDrawing
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.statusBarsPadding
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.layout.windowInsetsPadding
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.KeyboardActions
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.VolumeOff
import androidx.compose.material.icons.automirrored.filled.VolumeUp
import androidx.compose.material.icons.filled.CheckCircle
import androidx.compose.material.icons.filled.Dns
import androidx.compose.material.icons.filled.Error
import androidx.compose.material.icons.filled.Link
import androidx.compose.material.icons.filled.Refresh
import androidx.compose.material.icons.filled.Settings
import androidx.compose.material.icons.filled.TouchApp
import androidx.compose.material.icons.filled.VideocamOff
import androidx.compose.material.icons.filled.WifiOff
import androidx.compose.material3.Button
import androidx.compose.material3.ButtonDefaults
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.ExperimentalMaterial3ExpressiveApi
import androidx.compose.material3.FilledTonalButton
import androidx.compose.material3.Icon
import androidx.compose.material3.LoadingIndicator
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.ModalBottomSheet
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.material3.rememberModalBottomSheetState
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.hapticfeedback.HapticFeedbackType
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.platform.LocalHapticFeedback
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.input.ImeAction
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import dev.chrisbanes.haze.hazeSource
import dev.chrisbanes.haze.rememberHazeState
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import works.rainn.tilecam.AppViewModel
import works.rainn.tilecam.R
import works.rainn.tilecam.data.Go2RtcService
import works.rainn.tilecam.data.displayName
import works.rainn.tilecam.data.isUsableServerUrl
import works.rainn.tilecam.data.normalizeServerUrl
import works.rainn.tilecam.data.tileLayout

private enum class Sheet { None, Settings, Server }

@Composable
fun TileCamScreen(vm: AppViewModel, inPictureInPicture: Boolean, onBackgroundAudioChanged: (Boolean) -> Unit) {
    val settings = vm.settings
    if (settings.serverUrl.isEmpty()) {
        Box(Modifier.fillMaxSize().background(Color.Black).imePadding(), contentAlignment = Alignment.Center) {
            SetupPanel(initialUrl = "", onConnect = vm::connectServer)
        }
        return
    }

    var showUI by remember { mutableStateOf(true) }
    var sheet by remember { mutableStateOf(Sheet.None) }
    var touch by remember { mutableIntStateOf(0) } // bumps keep the controls up
    val haptics = LocalHapticFeedback.current
    val videoHaze = rememberHazeState()

    fun toggleUI() {
        showUI = !showUI
        touch++
    }

    // Like the Apple app: controls hide after 4 s, unless nothing is selected or a sheet is open.
    LaunchedEffect(showUI, touch, sheet, settings.selectedStreams.isEmpty()) {
        if (showUI && sheet == Sheet.None && settings.selectedStreams.isNotEmpty()) {
            delay(4000)
            showUI = false
        }
    }
    LaunchedEffect(settings.isGlobalAudioEnabled, settings.mutedStreams) { vm.syncAudio() }

    Box(
        Modifier
            .fillMaxSize()
            .background(Color.Black)
            .pointerInput(Unit) { detectTapGestures(onTap = { toggleUI() }) },
    ) {
        CompositionLocalVideoHaze(videoHaze) {
            TileGrid(
                vm = vm,
                showUI = showUI && !inPictureInPicture,
                onToggleUI = ::toggleUI,
                modifier = Modifier.fillMaxSize().hazeSource(videoHaze),
            )

            // Night dimming: over the video, under the controls, lets taps through.
            val dim by animateFloatAsState(if (settings.videoDimmingEnabled) settings.videoDimmingAmount else 0f, label = "dim")
            if (dim > 0f) Box(Modifier.fillMaxSize().background(Color.Black.copy(alpha = dim)))

            AnimatedVisibility(
                visible = showUI && !inPictureInPicture,
                enter = fadeIn(),
                exit = fadeOut(),
                modifier = Modifier.align(Alignment.TopEnd),
            ) {
                Row(
                    Modifier.statusBarsPadding().padding(horizontal = 16.dp, vertical = 8.dp),
                    horizontalArrangement = Arrangement.spacedBy(10.dp),
                ) {
                    GlassIconButton(
                        if (settings.isGlobalAudioEnabled) Icons.AutoMirrored.Filled.VolumeUp else Icons.AutoMirrored.Filled.VolumeOff,
                        if (settings.isGlobalAudioEnabled) "Audio on" else "Audio muted",
                        onClick = {
                            settings.isGlobalAudioEnabled = !settings.isGlobalAudioEnabled
                            haptics.performHapticFeedback(HapticFeedbackType.ContextClick)
                            touch++
                        },
                    )
                    GlassIconButton(Icons.Filled.Settings, "Settings", onClick = { sheet = Sheet.Settings })
                    GlassIconButton(Icons.Filled.Dns, "Server settings", onClick = { sheet = Sheet.Server })
                }
            }

            AnimatedVisibility(
                visible = showUI && !inPictureInPicture && vm.availableStreams.isNotEmpty(),
                enter = fadeIn() + slideInVertically { it / 2 },
                exit = fadeOut() + slideOutVertically { it / 2 },
                modifier = Modifier.align(Alignment.BottomCenter),
            ) {
                StreamPicker(
                    streams = vm.availableStreams,
                    selected = settings.selectedStreams,
                    onToggle = {
                        vm.toggleSelected(it)
                        haptics.performHapticFeedback(HapticFeedbackType.ContextClick)
                        touch++
                    },
                )
            }
        }
    }

    when (sheet) {
        Sheet.Settings -> SettingsSheet(settings, onBackgroundAudioChanged, onDismiss = { sheet = Sheet.None; touch++ })
        Sheet.Server -> ServerSheet(
            currentUrl = settings.serverUrl,
            onConnect = { vm.connectServer(it); sheet = Sheet.None },
            onDismiss = { sheet = Sheet.None; touch++ },
        )
        Sheet.None -> Unit
    }
}

@Composable
private fun CompositionLocalVideoHaze(state: dev.chrisbanes.haze.HazeState, content: @Composable () -> Unit) {
    androidx.compose.runtime.CompositionLocalProvider(LocalVideoHaze provides state, content = content)
}

@OptIn(ExperimentalMaterial3ExpressiveApi::class)
@Composable
private fun TileGrid(vm: AppViewModel, showUI: Boolean, onToggleUI: () -> Unit, modifier: Modifier) {
    val settings = vm.settings
    val streams = settings.selectedStreams
    val service = vm.service
    if (streams.isEmpty() || service == null) {
        Column(modifier, horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.Center) {
            when {
                !vm.isConnected -> {
                    Icon(Icons.Filled.WifiOff, null, tint = TileColors.error.copy(alpha = 0.6f), modifier = Modifier.size(36.dp))
                    Spacer(Modifier.height(12.dp))
                    Text("Cannot reach server", color = Color.White.copy(alpha = 0.5f), fontWeight = FontWeight.Medium)
                    Text(settings.serverUrl, color = Color.White.copy(alpha = 0.3f), fontSize = 12.sp)
                    Spacer(Modifier.height(12.dp))
                    FilledTonalButton(onClick = { vm.refreshStreams() }, shapes = ButtonDefaults.shapes()) {
                        Icon(Icons.Filled.Refresh, null, Modifier.size(18.dp))
                        Spacer(Modifier.size(6.dp))
                        Text("Retry")
                    }
                }
                vm.availableStreams.isEmpty() -> {
                    Icon(Icons.Filled.VideocamOff, null, tint = Color.White.copy(alpha = 0.25f), modifier = Modifier.size(36.dp))
                    Spacer(Modifier.height(12.dp))
                    Text("No streams available", color = Color.White.copy(alpha = 0.4f))
                }
                else -> {
                    Icon(Icons.Filled.TouchApp, null, tint = Color.White.copy(alpha = 0.25f), modifier = Modifier.size(36.dp))
                    Spacer(Modifier.height(12.dp))
                    Text("Select a stream below", color = Color.White.copy(alpha = 0.4f))
                }
            }
        }
        return
    }

    BoxWithConstraints(modifier.padding(2.dp)) {
        val layout = tileLayout(streams.size, maxWidth > maxHeight)
        Column(Modifier.fillMaxSize(), verticalArrangement = Arrangement.spacedBy(2.dp)) {
            for (row in streams.chunked(layout.columns)) {
                Row(Modifier.fillMaxWidth().weight(1f), horizontalArrangement = Arrangement.spacedBy(2.dp)) {
                    for (name in row) {
                        androidx.compose.runtime.key(name) {
                            val client = remember(name, service) { vm.client(name) }
                            StreamTile(
                                name = name,
                                client = client,
                                settings = settings,
                                showUI = showUI,
                                onToggleUI = onToggleUI,
                                modifier = Modifier.weight(1f).fillMaxSize().clip(RoundedCornerShape(4.dp)),
                            )
                        }
                    }
                    // Keep the last row's tiles the same width as the others.
                    repeat(layout.columns - row.size) { Spacer(Modifier.weight(1f)) }
                }
            }
        }
    }
}

/** The camera names at the bottom, on glass: tap to add or remove a tile. */
@OptIn(ExperimentalLayoutApi::class)
@Composable
private fun StreamPicker(streams: List<String>, selected: List<String>, onToggle: (String) -> Unit) {
    GlassBox(
        RoundedCornerShape(24.dp),
        Modifier
            .navigationBarsPadding()
            .padding(horizontal = 16.dp, vertical = 8.dp)
            .widthIn(max = 520.dp),
    ) {
        FlowRow(
            Modifier.padding(12.dp),
            horizontalArrangement = Arrangement.spacedBy(8.dp, Alignment.CenterHorizontally),
            verticalArrangement = Arrangement.spacedBy(8.dp),
        ) {
            for (name in streams) {
                val on = name in selected
                Row(
                    Modifier
                        .heightIn(min = 44.dp)
                        .clip(RoundedCornerShape(14.dp))
                        .background(Color.White.copy(alpha = if (on) 0.18f else 0.06f))
                        .clickable { onToggle(name) }
                        .padding(horizontal = 14.dp, vertical = 8.dp)
                        .semantics { contentDescription = displayName(name) + if (on) ", selected" else "" },
                    verticalAlignment = Alignment.CenterVertically,
                ) {
                    Box(Modifier.size(7.dp).background(if (on) TileColors.live else Color.White.copy(alpha = 0.35f), CircleShape))
                    Spacer(Modifier.size(7.dp))
                    Text(
                        displayName(name),
                        color = Color.White.copy(alpha = if (on) 1f else 0.65f),
                        fontSize = 13.sp,
                        fontWeight = if (on) FontWeight.SemiBold else FontWeight.Normal,
                    )
                }
            }
        }
    }
}

/** First run and the server sheet: the go2rtc address, Test and Connect. */
@OptIn(ExperimentalMaterial3ExpressiveApi::class)
@Composable
fun SetupPanel(initialUrl: String, onConnect: (String) -> Unit, modifier: Modifier = Modifier) {
    var input by remember { mutableStateOf(initialUrl) }
    var testing by remember { mutableStateOf(false) }
    var status by remember { mutableStateOf<Pair<Boolean, String>?>(null) }
    val scope = rememberCoroutineScope()

    fun connect() {
        val url = normalizeServerUrl(input)
        if (!isUsableServerUrl(url)) {
            status = false to "Invalid URL"
            return
        }
        onConnect(url)
    }

    Surface(
        modifier.widthIn(max = 420.dp).padding(24.dp),
        shape = RoundedCornerShape(32.dp),
        color = MaterialTheme.colorScheme.surfaceContainer,
    ) {
        Column(Modifier.padding(28.dp), horizontalAlignment = Alignment.CenterHorizontally) {
            Image(painterResource(R.drawable.tilecam_logo), null, Modifier.size(56.dp))
            Spacer(Modifier.height(14.dp))
            Text("TileCam", style = MaterialTheme.typography.headlineMedium, fontWeight = FontWeight.Bold)
            Text("Multi-camera streaming", style = MaterialTheme.typography.bodyMedium, color = MaterialTheme.colorScheme.onSurfaceVariant)
            Spacer(Modifier.height(24.dp))
            OutlinedTextField(
                value = input,
                onValueChange = { input = it; status = null },
                modifier = Modifier.fillMaxWidth().testTag("server-url"),
                singleLine = true,
                label = { Text("go2rtc server") },
                placeholder = { Text("http://192.168.1.100:1984") },
                leadingIcon = { Icon(Icons.Filled.Link, null) },
                keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.Uri, imeAction = ImeAction.Go, autoCorrectEnabled = false),
                keyboardActions = KeyboardActions(onGo = { connect() }),
                shape = RoundedCornerShape(16.dp),
            )
            status?.let { (ok, msg) ->
                Spacer(Modifier.height(10.dp))
                Row(verticalAlignment = Alignment.CenterVertically) {
                    Icon(if (ok) Icons.Filled.CheckCircle else Icons.Filled.Error, null, Modifier.size(16.dp), tint = if (ok) TileColors.live else TileColors.error)
                    Spacer(Modifier.size(6.dp))
                    Text(msg, color = if (ok) TileColors.live else TileColors.error, style = MaterialTheme.typography.bodySmall)
                }
            }
            Spacer(Modifier.height(20.dp))
            Row(horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                OutlinedButton(
                    onClick = {
                        val url = normalizeServerUrl(input)
                        if (!isUsableServerUrl(url)) {
                            status = false to "Invalid URL"
                            return@OutlinedButton
                        }
                        testing = true
                        status = null
                        scope.launch {
                            status = try {
                                val n = Go2RtcService(url).fetchStreams().size
                                true to "$n streams found"
                            } catch (e: Exception) {
                                false to (e.message ?: "Could not reach go2rtc server")
                            }
                            testing = false
                        }
                    },
                    enabled = input.isNotBlank() && !testing,
                    shapes = ButtonDefaults.shapes(),
                ) {
                    if (testing) {
                        LoadingIndicator(Modifier.size(18.dp))
                        Spacer(Modifier.size(6.dp))
                    }
                    Text("Test")
                }
                Button(onClick = ::connect, enabled = input.isNotBlank(), shapes = ButtonDefaults.shapes()) {
                    Text("Connect")
                }
            }
        }
    }
}

@OptIn(ExperimentalMaterial3Api::class)
@Composable
private fun ServerSheet(currentUrl: String, onConnect: (String) -> Unit, onDismiss: () -> Unit) {
    ModalBottomSheet(onDismissRequest = onDismiss, sheetState = rememberModalBottomSheetState(skipPartiallyExpanded = true)) {
        Box(Modifier.fillMaxWidth().imePadding(), contentAlignment = Alignment.Center) {
            SetupPanel(initialUrl = currentUrl, onConnect = onConnect)
        }
    }
}
