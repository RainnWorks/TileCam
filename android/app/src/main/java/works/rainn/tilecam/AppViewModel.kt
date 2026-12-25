package works.rainn.tilecam

import android.app.Application
import android.util.Log
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import androidx.lifecycle.AndroidViewModel
import androidx.lifecycle.viewModelScope
import kotlinx.coroutines.Job
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import org.webrtc.PeerConnection
import works.rainn.tilecam.data.Go2RtcService
import works.rainn.tilecam.data.Settings
import works.rainn.tilecam.data.backoffSeconds
import works.rainn.tilecam.data.isUsableServerUrl
import works.rainn.tilecam.rtc.WebRtcClient

/**
 * The app's state, the Android counterpart of the Apple AppState. It owns one WebRTC
 * client per selected camera, so a rotation or a trip to Picture in Picture keeps them.
 */
class AppViewModel(app: Application) : AndroidViewModel(app) {
    val settings = Settings(app)

    var availableStreams by mutableStateOf<List<String>>(emptyList())
        private set
    var isConnected by mutableStateOf(false)
        private set
    var service by mutableStateOf<Go2RtcService?>(null)
        private set

    private val clients = mutableMapOf<String, WebRtcClient>()
    private var refreshJob: Job? = null
    private var lastResume = 0L

    init {
        updateService()
    }

    val isStreaming: Boolean
        get() = settings.serverUrl.isNotEmpty() && settings.selectedStreams.isNotEmpty()

    fun client(name: String): WebRtcClient {
        val svc = service ?: error("no server")
        return clients.getOrPut(name) {
            WebRtcClient(svc, name, viewModelScope).also {
                it.isAudioEnabled = settings.isStreamAudible(name)
            }
        }
    }

    fun connectServer(url: String) {
        val changed = url != settings.serverUrl
        if (changed) {
            closeAll()
            settings.setSelected(emptyList())
            availableStreams = emptyList()
            isConnected = false
        }
        settings.serverUrl = url
        updateService()
        refreshStreams()
    }

    fun toggleSelected(name: String) {
        val now = settings.selectedStreams
        if (name in now) {
            settings.setSelected(now - name)
            clients.remove(name)?.disconnect()
        } else {
            settings.setSelected(now + name)
        }
    }

    /** GET the camera list, retrying a few times so a slow start heals itself. */
    fun refreshStreams() {
        refreshJob?.cancel()
        val svc = service ?: return
        refreshJob = viewModelScope.launch {
            for (attempt in 1..MAX_REFRESH_ATTEMPTS) {
                try {
                    val streams = svc.fetchStreams()
                    availableStreams = streams
                    isConnected = true
                    // An empty list from a booting go2rtc must not wipe the saved selection.
                    if (streams.isNotEmpty()) {
                        val pruned = settings.selectedStreams.filter { it in streams }
                        if (pruned.size != settings.selectedStreams.size) {
                            (settings.selectedStreams - pruned.toSet()).forEach { clients.remove(it)?.disconnect() }
                            settings.setSelected(pruned)
                        }
                    }
                    return@launch
                } catch (e: Exception) {
                    Log.w(TAG, "refreshStreams attempt $attempt: $e")
                    isConnected = false
                    availableStreams = emptyList()
                    if (attempt == MAX_REFRESH_ATTEMPTS) break
                    delay((backoffSeconds(attempt, cap = 8.0) * 1000).toLong())
                }
            }
        }
    }

    /** Leaving the app with no Picture in Picture and no background audio: close everything. */
    fun suspendAll() {
        clients.values.forEach { it.disconnect() }
    }

    /** Back in the app: reconnect anything that isn't healthy, and fetch the list if needed. */
    fun resume() {
        val now = System.currentTimeMillis()
        if (now - lastResume < 2000) return
        lastResume = now
        for (c in clients.values) {
            when (c.connectionState) {
                PeerConnection.IceConnectionState.CONNECTED, PeerConnection.IceConnectionState.COMPLETED -> Unit
                else -> c.connect() // no-op while an attempt is already running
            }
        }
        if (!isConnected || (availableStreams.isEmpty() && settings.serverUrl.isNotEmpty())) refreshStreams()
    }

    fun syncAudio() {
        for ((name, c) in clients) c.isAudioEnabled = settings.isStreamAudible(name)
    }

    private fun closeAll() {
        clients.values.forEach { it.disconnect() }
        clients.clear()
    }

    private fun updateService() {
        val url = settings.serverUrl
        service = if (isUsableServerUrl(url)) Go2RtcService(url) else null
    }

    override fun onCleared() {
        closeAll()
    }

    companion object {
        private const val TAG = "AppState"
        private const val MAX_REFRESH_ATTEMPTS = 5
    }
}
