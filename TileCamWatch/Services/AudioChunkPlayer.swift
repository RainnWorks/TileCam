import AVFoundation
import os

private let log = Logger(subsystem: "works.rainn.tilecam.watch", category: "Audio")

/// Max number of buffers queued on AVAudioPlayerNode before we start dropping.
/// ~20 chunks at ~4KB ≈ 2-3 seconds of audio. Beyond this we assume drift.
private let maxQueuedBuffers = 20

/// Plays AAC (ADTS) audio chunks received from the iPhone via WatchConnectivity.
/// One decoder lives for the whole stream, so no audio is lost between chunks.
@MainActor
final class AudioChunkPlayer: ObservableObject {
    @Published var isPlaying = false

    private var engine: AVAudioEngine?
    private var playerNode: AVAudioPlayerNode?
    private var decoder = AACStreamDecoder()

    /// Fix #5: Track queued buffer count for drift detection.
    private var queuedBufferCount = 0

    func start() {
        guard engine == nil else { return }

        configureAudioSession()

        let engine = AVAudioEngine()
        let player = AVAudioPlayerNode()
        engine.attach(player)

        // Connect at the output format; decoded AAC is converted to this
        let outputFormat = engine.outputNode.outputFormat(forBus: 0)
        engine.connect(player, to: engine.mainMixerNode, format: outputFormat)

        do {
            try engine.start()
            player.play()
            self.engine = engine
            self.playerNode = player
            self.queuedBufferCount = 0
            isPlaying = true
            log.info("Audio engine started")
        } catch {
            log.error("Failed to start audio engine: \(error)")
        }
    }

    func stop() {
        playerNode?.stop()
        engine?.stop()
        engine = nil
        playerNode = nil
        queuedBufferCount = 0
        isPlaying = false
        decoder = AACStreamDecoder()
        log.info("Audio engine stopped")
    }

    func enqueue(aacData: Data) {
        guard let playerNode, let engine, engine.isRunning else { return }

        // Fix #5: Drop incoming audio if too far behind (drift protection)
        if queuedBufferCount >= maxQueuedBuffers {
            log.warning("Audio queue saturated (\(self.queuedBufferCount) buffers), dropping to reduce drift")
            // Flush all queued audio and restart from this point
            playerNode.stop()
            playerNode.play()
            queuedBufferCount = 0
        }

        let outputFormat = engine.outputNode.outputFormat(forBus: 0)
        for buffer in decoder.decode(aacData, to: outputFormat) {
            scheduleWithTracking(buffer, on: playerNode)
        }
    }

    /// Schedules a buffer and tracks queue depth for drift detection.
    private func scheduleWithTracking(_ buffer: AVAudioPCMBuffer, on player: AVAudioPlayerNode) {
        queuedBufferCount += 1
        player.scheduleBuffer(buffer) { [weak self] in
            Task { @MainActor in
                self?.queuedBufferCount -= 1
            }
        }
    }

    // MARK: - Audio Session

    private func configureAudioSession() {
        #if os(watchOS)
        let session = AVAudioSession.sharedInstance()
        do {
            try session.setCategory(.playback, mode: .default, policy: .longFormAudio)
            try session.setActive(true)
        } catch {
            log.error("Audio session config failed: \(error)")
        }
        #endif
    }
}
