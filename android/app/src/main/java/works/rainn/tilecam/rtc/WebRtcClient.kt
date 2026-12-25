package works.rainn.tilecam.rtc

import android.util.Log
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableFloatStateOf
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.delay
import kotlinx.coroutines.isActive
import kotlinx.coroutines.launch
import kotlinx.coroutines.suspendCancellableCoroutine
import org.webrtc.AudioTrack
import org.webrtc.DataChannel
import org.webrtc.IceCandidate
import org.webrtc.MediaConstraints
import org.webrtc.MediaStream
import org.webrtc.MediaStreamTrack
import org.webrtc.PeerConnection
import org.webrtc.RTCStatsReport
import org.webrtc.RtpReceiver
import org.webrtc.RtpTransceiver
import org.webrtc.SdpObserver
import org.webrtc.SessionDescription
import org.webrtc.VideoTrack
import works.rainn.tilecam.data.Go2RtcService
import works.rainn.tilecam.data.backoffSeconds
import java.io.IOException
import kotlin.coroutines.resume
import kotlin.coroutines.resumeWithException

/**
 * One WebRTC connection to one go2rtc stream: a port of the Apple app's WebRTCClient.
 *
 * Receive only. The offer goes to go2rtc in one HTTP round trip (no trickle ICE); go2rtc
 * answers with its own candidates. Retries with backoff, shows "camera unreachable" after
 * three failures in a row while it keeps retrying, and restarts a connection that says
 * "connected" but never delivers a video frame.
 *
 * All state lives on the main thread; WebRTC callbacks hop there first, and callbacks from
 * a connection that has since been replaced are dropped.
 */
class WebRtcClient(
    private val service: Go2RtcService,
    val streamName: String,
    private val scope: CoroutineScope,
) {
    var connectionState by mutableStateOf(PeerConnection.IceConnectionState.NEW)
        private set
    var videoTrack by mutableStateOf<VideoTrack?>(null)
        private set
    var hasAudio by mutableStateOf(false)
        private set
    /** True once a decoded frame has actually been drawn: the real "video is live" signal. */
    var videoReady by mutableStateOf(false)
        private set
    /** The answer carried no usable audio. */
    var audioUnavailable by mutableStateOf(false)
        private set
    var audioLevel by mutableFloatStateOf(0f)
        private set
    var isRetrying by mutableStateOf(false)
        private set
    var retryCount by mutableIntStateOf(0)
        private set
    /** Three connection failures in a row: shown as "Camera unreachable", retries go on. */
    var isUnreachable by mutableStateOf(false)
        private set
    var error by mutableStateOf<String?>(null)
        private set

    var isAudioEnabled: Boolean = true
        set(value) {
            field = value
            runCatching { audioTrack?.setEnabled(value) }
        }

    private var peerConnection: PeerConnection? = null
    private var audioTrack: AudioTrack? = null
    /** Bumped for every new peer connection; callbacks from older ones are ignored. */
    private var generation = 0
    private var consecutiveFailures = 0
    private var videoExpected = false
    private var isManuallyDisconnected = false
    private var active = false

    private var connectJob: Job? = null
    private var retryJob: Job? = null
    private var watchdogJob: Job? = null
    private var audioLevelJob: Job? = null
    private var graceJob: Job? = null

    private val sinks = mutableSetOf<VideoTextureView>()

    /** Start (or keep) the connection. A second call while active does nothing. */
    fun connect() {
        if (active) return
        Log.i(TAG, "[$streamName] connect")
        active = true
        isManuallyDisconnected = false
        retryJob?.cancel()
        retryCount = 0
        consecutiveFailures = 0
        isRetrying = false
        isUnreachable = false
        error = null
        startAttempt()
    }

    /** Force a fresh attempt (the tile's retry button). */
    fun reconnect() {
        disconnect()
        connect()
    }

    fun disconnect() {
        isManuallyDisconnected = true
        active = false
        retryJob?.cancel()
        connectJob?.cancel()
        isRetrying = false
        retryCount = 0
        tearDown()
        connectionState = PeerConnection.IceConnectionState.CLOSED
    }

    /** The video view registers here; the client moves it between tracks on reconnects. */
    fun attach(view: VideoTextureView) {
        if (sinks.add(view)) videoTrack?.let { view.resetFirstFrame(); it.addSink(view) }
    }

    fun detach(view: VideoTextureView) {
        if (sinks.remove(view)) videoTrack?.removeSink(view)
    }

    /** Called by the video view once a real frame has been drawn. */
    fun markVideoReady() {
        if (videoReady) return
        Log.i(TAG, "[$streamName] first video frame")
        videoReady = true
        watchdogJob?.cancel()
        watchdogJob = null
    }

    private fun startAttempt() {
        connectJob?.cancel()
        connectJob = scope.launch { attemptConnection() }
    }

    private suspend fun attemptConnection() {
        Log.i(TAG, "[$streamName] attempt (retry #$retryCount)")
        tearDown()
        connectionState = PeerConnection.IceConnectionState.NEW
        val gen = ++generation

        val config = PeerConnection.RTCConfiguration(
            listOf(PeerConnection.IceServer.builder("stun:stun.l.google.com:19302").createIceServer())
        ).apply {
            sdpSemantics = PeerConnection.SdpSemantics.UNIFIED_PLAN
            continualGatheringPolicy = PeerConnection.ContinualGatheringPolicy.GATHER_CONTINUALLY
        }
        val pc = WebRtcEngine.factory.createPeerConnection(config, Observer(gen))
        if (pc == null) {
            error = "Failed to create peer connection"
            scheduleRetry()
            return
        }
        peerConnection = pc
        val recvOnly = RtpTransceiver.RtpTransceiverInit(RtpTransceiver.RtpTransceiverDirection.RECV_ONLY)
        pc.addTransceiver(MediaStreamTrack.MediaType.MEDIA_TYPE_VIDEO, recvOnly)
        pc.addTransceiver(MediaStreamTrack.MediaType.MEDIA_TYPE_AUDIO, recvOnly)

        try {
            val offer = pc.awaitOffer(MediaConstraints())
            pc.awaitSetLocal(offer)
            val answer = service.negotiateWebRtc(streamName, offer.description)
            if (gen != generation) return
            pc.awaitSetRemote(SessionDescription(SessionDescription.Type.ANSWER, answer))
            if (gen != generation) return

            // Fast path: tracks are often wired by now. The observer's onTrack is the
            // canonical point; both go through the idempotent assign functions.
            // Read the transceivers once: every getTransceivers() call disposes the Java
            // objects (and their tracks) that the previous call returned.
            val transceivers = pc.transceivers
            for (t in transceivers) {
                when (val track = t.receiver.track()) {
                    is VideoTrack -> assignVideo(track)
                    is AudioTrack -> assignAudio(track)
                }
            }
            audioUnavailable = audioTrack == null && !expects(transceivers, MediaStreamTrack.MediaType.MEDIA_TYPE_AUDIO)
            videoExpected = expects(transceivers, MediaStreamTrack.MediaType.MEDIA_TYPE_VIDEO)
            retryCount = 0
            error = null
            if (videoExpected) startFrameWatchdog()
        } catch (e: CancellationException) {
            throw e
        } catch (e: Exception) {
            if (gen != generation) return
            Log.w(TAG, "[$streamName] connection failed: $e")
            error = e.message ?: "Connection failed"
            scheduleRetry()
        }
    }

    private fun expects(transceivers: List<RtpTransceiver>, type: MediaStreamTrack.MediaType): Boolean =
        transceivers.any { t ->
            t.mediaType == type && t.currentDirection.let {
                it == RtpTransceiver.RtpTransceiverDirection.RECV_ONLY ||
                    it == RtpTransceiver.RtpTransceiverDirection.SEND_RECV
            }
        }

    private fun assignVideo(track: VideoTrack) {
        if (videoTrack === track || videoTrack?.id() == track.id()) return
        Log.i(TAG, "[$streamName] video track")
        videoTrack?.let { old -> sinks.forEach { old.removeSink(it) } }
        track.setEnabled(true)
        videoTrack = track
        sinks.forEach { it.resetFirstFrame(); track.addSink(it) }
    }

    private fun assignAudio(track: AudioTrack) {
        if (audioTrack === track || audioTrack?.id() == track.id()) return
        Log.i(TAG, "[$streamName] audio track, enabled=$isAudioEnabled")
        track.setEnabled(isAudioEnabled)
        audioTrack = track
        hasAudio = true
        audioUnavailable = false
        if (audioLevelJob == null) startAudioLevelPolling()
    }

    /** No decoded frame within 10 s of negotiating video: check the stats, then retry. */
    private fun startFrameWatchdog() {
        watchdogJob?.cancel()
        watchdogJob = scope.launch {
            delay(FIRST_FRAME_TIMEOUT_MS)
            if (videoReady || !videoExpected) return@launch
            if (isDecodingVideo()) {
                markVideoReady()
                return@launch
            }
            Log.w(TAG, "[$streamName] no video frame after ${FIRST_FRAME_TIMEOUT_MS / 1000}s, retrying")
            error = error ?: "No video received"
            scheduleRetry()
        }
    }

    private suspend fun isDecodingVideo(): Boolean {
        val report = peerConnection?.awaitStats() ?: return false
        return report.statsMap.values.any { s ->
            s.type == "inbound-rtp" && s.members["kind"] == "video" &&
                ((s.members["framesDecoded"] as? Number)?.toLong() ?: 0L) > 0L
        }
    }

    private fun startAudioLevelPolling() {
        audioLevelJob?.cancel()
        audioLevelJob = scope.launch {
            var tick = 0
            while (isActive) {
                delay(200)
                val report = peerConnection?.awaitStats() ?: continue
                var level = 0.0
                var audioIn: org.webrtc.RTCStats? = null
                for (s in report.statsMap.values) {
                    if (s.type == "inbound-rtp" && s.members["kind"] == "audio") {
                        audioIn = s
                        level = maxOf(level, (s.members["audioLevel"] as? Number)?.toDouble() ?: 0.0)
                    }
                }
                audioLevel = level.toFloat()
                // Every 5 s, log what this tile's sound is doing (CI's audio check reads it).
                if (++tick % 25 == 0) logAudioStats(audioIn, report)
            }
        }
    }

    /** One line per tile: codec, packets in, samples played out, level, and whether it is unmuted. */
    private fun logAudioStats(stats: org.webrtc.RTCStats?, report: RTCStatsReport) {
        if (stats == null) {
            Log.i(TAG, "[$streamName] Audio stats: no inbound audio")
            return
        }
        val m = stats.members
        val codec = (m["codecId"] as? String)?.let { report.statsMap[it]?.members?.get("mimeType") as? String } ?: "?"
        val enabled = runCatching { audioTrack?.enabled() }.getOrNull() ?: false
        Log.i(
            TAG,
            "[$streamName] Audio stats: codec=$codec packets=${m["packetsReceived"]} " +
                "samples=${m["totalSamplesReceived"]} concealed=${m["concealedSamples"]} " +
                "level=${m["audioLevel"] ?: 0} enabled=$enabled",
        )
    }

    private fun tearDown() {
        audioLevelJob?.cancel(); audioLevelJob = null
        watchdogJob?.cancel(); watchdogJob = null
        graceJob?.cancel(); graceJob = null
        generation++
        // Take the views off the track before the connection (and its tracks) is disposed.
        videoTrack?.let { old -> sinks.forEach { old.removeSink(it) } }
        videoTrack = null
        audioTrack = null
        hasAudio = false
        peerConnection?.dispose()
        peerConnection = null
        videoReady = false
        audioUnavailable = false
        videoExpected = false
        audioLevel = 0f
    }

    private fun scheduleRetry() {
        if (isManuallyDisconnected) return
        consecutiveFailures++
        if (consecutiveFailures >= UNREACHABLE_THRESHOLD && !isUnreachable) {
            Log.w(TAG, "[$streamName] $consecutiveFailures failures in a row: unreachable")
            isUnreachable = true
        }
        if (retryCount >= MAX_RETRIES) {
            error = "Connection failed after $MAX_RETRIES attempts"
            isRetrying = false
            active = false // let the retry button start fresh
            return
        }
        retryCount++
        isRetrying = true
        val delayMs = (backoffSeconds(retryCount) * 1000).toLong()
        retryJob?.cancel()
        retryJob = scope.launch {
            delay(delayMs)
            attemptConnection()
        }
    }

    private fun onIceState(state: PeerConnection.IceConnectionState) {
        connectionState = state
        when (state) {
            PeerConnection.IceConnectionState.CONNECTED, PeerConnection.IceConnectionState.COMPLETED -> {
                isRetrying = false
                retryCount = 0
                consecutiveFailures = 0
                isUnreachable = false
                error = null
                if (videoExpected && !videoReady && watchdogJob == null) startFrameWatchdog()
            }
            PeerConnection.IceConnectionState.FAILED -> {
                error = error ?: "ICE connection failed"
                if (!isManuallyDisconnected) scheduleRetry()
            }
            PeerConnection.IceConnectionState.DISCONNECTED -> {
                graceJob?.cancel()
                graceJob = scope.launch {
                    delay(3000)
                    if (connectionState == PeerConnection.IceConnectionState.DISCONNECTED && !isManuallyDisconnected) {
                        error = error ?: "Connection lost"
                        scheduleRetry()
                    }
                }
            }
            else -> Unit
        }
    }

    /** WebRTC calls this on its own thread; everything is passed to the main thread. */
    private inner class Observer(private val gen: Int) : PeerConnection.Observer {
        private fun onMain(block: () -> Unit) {
            scope.launch(Dispatchers.Main) { if (gen == generation) block() }
        }

        override fun onIceConnectionChange(state: PeerConnection.IceConnectionState) {
            Log.i(TAG, "[$streamName] ICE $state")
            onMain { onIceState(state) }
        }

        override fun onTrack(transceiver: RtpTransceiver) {
            val track = transceiver.receiver.track()
            onMain {
                when (track) {
                    is VideoTrack -> assignVideo(track)
                    is AudioTrack -> assignAudio(track)
                }
            }
        }

        override fun onAddTrack(receiver: RtpReceiver, streams: Array<out MediaStream>) {
            val track = receiver.track()
            onMain {
                when (track) {
                    is VideoTrack -> assignVideo(track)
                    is AudioTrack -> assignAudio(track)
                }
            }
        }

        override fun onSignalingChange(state: PeerConnection.SignalingState) {}
        override fun onIceConnectionReceivingChange(receiving: Boolean) {}
        override fun onIceGatheringChange(state: PeerConnection.IceGatheringState) {}
        override fun onIceCandidate(candidate: IceCandidate) {}
        override fun onIceCandidatesRemoved(candidates: Array<out IceCandidate>) {}
        override fun onAddStream(stream: MediaStream) {}
        override fun onRemoveStream(stream: MediaStream) {}
        override fun onDataChannel(channel: DataChannel) {}
        override fun onRenegotiationNeeded() {}
    }

    companion object {
        private const val TAG = "WebRTC"
        private const val MAX_RETRIES = 20
        private const val UNREACHABLE_THRESHOLD = 3
        private const val FIRST_FRAME_TIMEOUT_MS = 10_000L
    }
}

private suspend fun PeerConnection.awaitOffer(constraints: MediaConstraints): SessionDescription =
    suspendCancellableCoroutine { cont ->
        createOffer(object : SdpObserver {
            override fun onCreateSuccess(sdp: SessionDescription) = cont.resume(sdp)
            override fun onCreateFailure(e: String?) = cont.resumeWithException(IOException("createOffer: $e"))
            override fun onSetSuccess() {}
            override fun onSetFailure(e: String?) {}
        }, constraints)
    }

private suspend fun PeerConnection.awaitSetLocal(sdp: SessionDescription): Unit =
    suspendCancellableCoroutine { cont ->
        setLocalDescription(object : SdpObserver {
            override fun onCreateSuccess(s: SessionDescription?) {}
            override fun onCreateFailure(e: String?) {}
            override fun onSetSuccess() = cont.resume(Unit)
            override fun onSetFailure(e: String?) = cont.resumeWithException(IOException("setLocal: $e"))
        }, sdp)
    }

private suspend fun PeerConnection.awaitSetRemote(sdp: SessionDescription): Unit =
    suspendCancellableCoroutine { cont ->
        setRemoteDescription(object : SdpObserver {
            override fun onCreateSuccess(s: SessionDescription?) {}
            override fun onCreateFailure(e: String?) {}
            override fun onSetSuccess() = cont.resume(Unit)
            override fun onSetFailure(e: String?) = cont.resumeWithException(IOException("setRemote: $e"))
        }, sdp)
    }

private suspend fun PeerConnection.awaitStats(): RTCStatsReport =
    suspendCancellableCoroutine { cont -> getStats { report -> if (cont.isActive) cont.resume(report) } }
