import AVFoundation
import WebRTC
import os

private let log = Logger(subsystem: "works.rainn.tilecam", category: "AudioDevice")

/// A custom RTCAudioDevice that only handles playout (speaker output).
/// Recording methods are all no-ops, so the microphone is never activated.
///
/// There is a single, process-global instance of this device (owned by
/// `WebRTCFactory`). All inbound audio tracks are mixed by WebRTC into the one
/// `getPlayoutData` pull, so the single `AVAudioEngine` here drives every
/// stream's audio simultaneously.
///
/// iOS stops the underlying engine on interruptions / backgrounding / media
/// reset. Without recovery the engine stays dead while `_isPlaying` lies that
/// it's running, so WebRTC never rebuilds playout and only a full app kill
/// recovers audio. The observers below rebuild and restart the engine on those
/// events. All engine state is mutated on `engineQueue` to stay consistent.
///
/// Notifications alone are not enough: iOS often sends an interruption's
/// "began" without its "ended" (Siri, an alarm, a call, another app's sound),
/// and an engine start can fail while the session is busy. WebRTC only asks for
/// playout again when a new stream is added, so on a screen left open on its
/// cameras the sound stayed off for good. While playout is wanted, a health
/// check every few seconds rebuilds an engine that is stopped or not pulling.
final class PlaybackOnlyAudioDevice: NSObject, RTCAudioDevice {
    private var audioDelegate: RTCAudioDeviceDelegate?
    private var audioEngine: AVAudioEngine?
    private var sourceNode: AVAudioSourceNode?

    private var _isInitialized = false
    private var _isPlayoutInitialized = false
    /// Backed by a dedicated lock (NOT `engineQueue`) so WebRTC can read
    /// `isPlaying` while setting up a peer connection without ever blocking on a
    /// stalled engine rebuild. A dead/rebuilding audio engine must never be able
    /// to wedge video negotiation — that coupling is what left the first camera
    /// stuck "connecting" forever after a sleep until the app was killed.
    private let _playingLock = OSAllocatedUnfairLock(initialState: false)
    private var _isPlaying: Bool {
        get { _playingLock.withLock { $0 } }
        set { _playingLock.withLock { $0 = newValue } }
    }

    /// Serializes all engine build/teardown so observer callbacks and the
    /// RTCAudioDevice lifecycle calls don't race.
    private let engineQueue = DispatchQueue(label: "works.rainn.tilecam.audiodevice")

    /// Measures what WebRTC hands the speaker, so the log shows whether sound
    /// is really playing (CI's tile audio check reads it).
    private let meter = PlayoutMeter()
    /// Health check + meter log, on `engineQueue` (see `startHealthCheckLocked`).
    private var healthTimer: DispatchSourceTimer?
    private var healthTicks = 0
    private var lastCallbackCount = 0
    /// Consecutive failed rebuilds, to slow retries while the session is busy.
    private var failedRebuilds = 0
    /// True between WebRTC's startPlayout and stopPlayout (or a suspend): the
    /// speaker should be live, so the health check keeps the engine running.
    private var wantsPlayout = false
    private var interruptedAt: Date?
    /// 16-bit samples from WebRTC, converted to float for the engine. Written
    /// only on the render thread.
    private let scratch = PlayoutScratch(capacity: 4096)

    private let sampleRate: Double = 48000
    private let channels: Int = 1
    private let ioDuration: TimeInterval = 0.02

    override init() {
        super.init()
        registerObservers()
    }

    deinit {
        NotificationCenter.default.removeObserver(self)
    }

    // MARK: - Input properties (no-op, no mic)
    var deviceInputSampleRate: Double { sampleRate }
    var inputIOBufferDuration: TimeInterval { ioDuration }
    var inputNumberOfChannels: Int { 0 }
    var inputLatency: TimeInterval { 0 }

    // MARK: - Output properties
    var deviceOutputSampleRate: Double { sampleRate }
    var outputIOBufferDuration: TimeInterval { ioDuration }
    var outputNumberOfChannels: Int { channels }
    var outputLatency: TimeInterval { 0 }

    var isInitialized: Bool { _isInitialized }
    var isPlayoutInitialized: Bool { _isPlayoutInitialized }
    // Read straight from the dedicated playing lock — never touches engineQueue,
    // so a mid-rebuild or wedged engine can't block WebRTC's peer-connection
    // setup here. `_isPlaying` is written false before teardown and true only
    // after a successful start, so WebRTC never sees a stale `true`.
    var isPlaying: Bool { _isPlaying }
    var isRecordingInitialized: Bool { true }
    var isRecording: Bool { false }

    // MARK: - Lifecycle

    func initialize(with delegate: RTCAudioDeviceDelegate) -> Bool {
        log.info("initialize")
        audioDelegate = delegate
        _isInitialized = true
        return true
    }

    func terminateDevice() -> Bool {
        _ = stopPlayout()
        audioDelegate = nil
        _isInitialized = false
        return true
    }

    // MARK: - Playout

    func initializePlayout() -> Bool {
        log.info("initializePlayout")
        // Best effort: a session that can't be set up right now (another app's
        // audio, a call) must not refuse playout, or WebRTC gives up on it until
        // the next camera connects. The health check activates it later.
        configureSession()
        _isPlayoutInitialized = true
        return true
    }

    func startPlayout() -> Bool {
        let ok = engineQueue.sync { () -> Bool in
            wantsPlayout = true
            failedRebuilds = 0
            let ok = buildAndStartEngineLocked()
            startHealthCheckLocked()
            return ok
        }
        log.info("startPlayout (engine running: \(ok))")
        // Accept playout even if the engine could not start yet: WebRTC then
        // marks playout on, and the health check brings the engine up. Refusing
        // here left WebRTC's playout off, so a later engine produced silence.
        return true
    }

    func stopPlayout() -> Bool {
        log.info("stopPlayout")
        engineQueue.sync {
            wantsPlayout = false
            stopHealthCheckLocked()
            stopEngineLocked()
        }
        return true
    }

    /// Public hook to recover playout after returning to the foreground, where
    /// no AVAudioSession/engine notification may have fired. Idempotent.
    func resumePlayoutIfNeeded() {
        restartIfNeeded(fromForeground: true)
    }

    /// Stop the engine AND deactivate the shared audio session so iOS can
    /// release the background-audio assertion when the app suspends. Mirrors
    /// `resumePlayoutIfNeeded()` for the suspend direction. Idempotent.
    func suspendPlayout() {
        engineQueue.sync {
            wantsPlayout = false
            stopHealthCheckLocked()
            stopEngineLocked()
            #if os(iOS)
            do {
                try AVAudioSession.sharedInstance().setActive(
                    false, options: .notifyOthersOnDeactivation
                )
            } catch {
                log.error("session deactivate failed: \(error.localizedDescription, privacy: .public)")
            }
            #endif
        }
    }

    // MARK: - Recording (all no-ops)

    func initializeRecording() -> Bool { true }
    func startRecording() -> Bool { true }
    func stopRecording() -> Bool { true }

    // MARK: - Engine management (all callers hold engineQueue)

    /// Builds (or rebuilds) the engine and starts playout. Idempotent: if the
    /// engine is already running, this is a no-op that keeps `_isPlaying` true.
    @discardableResult
    private func buildAndStartEngineLocked() -> Bool {
        guard let delegate = audioDelegate else {
            log.error("buildAndStartEngine: no audio delegate")
            return false
        }

        // Don't double-start a healthy engine.
        if let engine = audioEngine, engine.isRunning {
            _isPlaying = true
            return true
        }

        // Tear down any stale (stopped) engine before rebuilding.
        stopEngineLocked()

        let engine = AVAudioEngine()

        // The engine gets the standard format (32-bit float, mono). WebRTC
        // writes 16-bit samples into `scratch`, converted here, so playout
        // doesn't depend on the source node converting a 16-bit format itself.
        let format = AVAudioFormat(standardFormatWithSampleRate: sampleRate, channels: AVAudioChannelCount(channels))!

        let getPlayoutData = delegate.getPlayoutData
        let meter = self.meter
        let scratch = self.scratch
        let srcNode = AVAudioSourceNode(format: format) { (_, timestamp, frameCountVal, audioBufferList) -> OSStatus in
            let out = UnsafeMutableAudioBufferListPointer(audioBufferList)
            guard let first = out.first, let dst = first.mData?.assumingMemoryBound(to: Float.self) else {
                return noErr
            }
            var status: OSStatus = noErr
            var done = 0
            let total = Int(frameCountVal)
            var peak: Int16 = 0
            while done < total {
                let n = min(total - done, scratch.capacity)
                var list = AudioBufferList(
                    mNumberBuffers: 1,
                    mBuffers: AudioBuffer(
                        mNumberChannels: 1,
                        mDataByteSize: UInt32(n * MemoryLayout<Int16>.size),
                        mData: UnsafeMutableRawPointer(scratch.samples)
                    )
                )
                var flags = AudioUnitRenderActionFlags()
                status = getPlayoutData(&flags, timestamp, 0, UInt32(n), &list)
                for i in 0..<n {
                    let v = scratch.samples[i]
                    dst[done + i] = Float(v) / 32768
                    let a = v == .min ? Int16.max : abs(v)
                    if a > peak { peak = a }
                }
                done += n
            }
            // Any further channel the engine asked for gets the same sound.
            for extra in out.dropFirst() {
                if let d = extra.mData { memcpy(d, dst, min(Int(extra.mDataByteSize), total * MemoryLayout<Float>.size)) }
            }
            meter.record(peak: peak)
            return status
        }

        engine.attach(srcNode)
        engine.connect(srcNode, to: engine.mainMixerNode, format: format)

        do {
            try engine.start()
        } catch {
            log.error("engine start failed: \(error.localizedDescription, privacy: .public)")
            // Leave flags honest: engine is not running.
            self.audioEngine = nil
            self.sourceNode = nil
            _isPlaying = false
            return false
        }

        self.audioEngine = engine
        self.sourceNode = srcNode
        // Gate the flag on the actual engine state, never blindly true.
        _isPlaying = engine.isRunning
        log.info("playout engine started (running=\(engine.isRunning))")
        return _isPlaying
    }

    private func stopEngineLocked() {
        audioEngine?.stop()
        if let node = sourceNode {
            audioEngine?.detach(node)
        }
        audioEngine = nil
        sourceNode = nil
        _isPlaying = false
    }

    /// Rebuild + restart the engine after an interruption / reset, if we're
    /// supposed to be playing. Re-activates the session first. Notifications
    /// only restart wanted playout; the foreground always rebuilds, since
    /// streams are about to reconnect.
    private func restartIfNeeded(fromForeground: Bool = false) {
        engineQueue.async { [weak self] in
            guard let self else { return }
            guard self._isPlayoutInitialized else { return }
            guard fromForeground || self.wantsPlayout else { return }
            #if os(iOS)
            do {
                try AVAudioSession.sharedInstance().setActive(true)
            } catch {
                log.error("session reactivate failed: \(error.localizedDescription, privacy: .public)")
            }
            #endif
            // Recovery must NOT trust engine.isRunning. When iOS tears the audio
            // unit down while we're suspended it often delivers no interruption/
            // reset notification, and AVAudioEngine can then keep reporting
            // isRunning == true while producing nothing — a zombie that only an
            // app kill cleared. Force a clean teardown + fresh rebuild so playout
            // is genuinely live again (buildAndStart rebuilds once audioEngine is
            // nil'd by stopEngineLocked).
            self.stopEngineLocked()
            self.buildAndStartEngineLocked()
            self.wantsPlayout = true
            self.startHealthCheckLocked()
        }
    }

    private func configureSession() {
        #if os(iOS)
        let session = AVAudioSession.sharedInstance()
        do {
            try session.setCategory(.playback, options: [.mixWithOthers])
            try? session.setPreferredSampleRate(sampleRate)
            try? session.setPreferredIOBufferDuration(ioDuration)
            try session.setActive(true)
        } catch {
            log.error("session config failed: \(error.localizedDescription, privacy: .public)")
        }
        #endif
    }

    /// Every 2.5 s while playout is wanted: if the engine is missing, stopped,
    /// or has stopped pulling sound, set the session up again and rebuild it.
    /// Every 5 s it also logs the playout meter.
    private func startHealthCheckLocked() {
        guard healthTimer == nil else { return }
        lastCallbackCount = meter.callbackCount
        let timer = DispatchSource.makeTimerSource(queue: engineQueue)
        timer.schedule(deadline: .now() + 2.5, repeating: 2.5)
        timer.setEventHandler { [weak self] in self?.healthTickLocked() }
        timer.resume()
        healthTimer = timer
    }

    private func stopHealthCheckLocked() {
        healthTimer?.cancel()
        healthTimer = nil
    }

    private func healthTickLocked() {
        healthTicks += 1
        let callbacks = meter.callbackCount
        let pulled = callbacks - lastCallbackCount
        lastCallbackCount = callbacks
        let running = audioEngine?.isRunning ?? false

        if healthTicks % 2 == 0 {
            let peak = meter.takePeak()
            #if os(iOS)
            let session = AVAudioSession.sharedInstance()
            let route = session.currentRoute.outputs.map(\.portType.rawValue).joined(separator: ",")
            log.info("Playout meter: callbacks=\(pulled * 2) peak=\(peak) running=\(running) category=\(session.category.rawValue, privacy: .public) volume=\(session.outputVolume) route=\(route, privacy: .public)")
            #else
            log.info("Playout meter: callbacks=\(pulled * 2) peak=\(peak) running=\(running)")
            #endif
        }

        guard wantsPlayout, !(running && pulled > 0) else {
            failedRebuilds = 0
            return
        }
        // Give a fresh interruption a moment; its "ended" may still come.
        if let at = interruptedAt, Date().timeIntervalSince(at) < 5 { return }
        // While the session stays busy (a call), retry every 10 s, not 2.5 s.
        if failedRebuilds >= 3, healthTicks % 4 != 0 { return }
        log.warning("Playout stalled (engine running=\(running), callbacks=\(pulled)): rebuilding")
        configureSession()
        stopEngineLocked()
        if buildAndStartEngineLocked() {
            failedRebuilds = 0
            interruptedAt = nil
            lastCallbackCount = meter.callbackCount
        } else {
            failedRebuilds += 1
        }
    }

    // MARK: - Observers

    private func registerObservers() {
        let center = NotificationCenter.default
        #if os(iOS)
        center.addObserver(
            self, selector: #selector(handleInterruption(_:)),
            name: AVAudioSession.interruptionNotification, object: nil
        )
        center.addObserver(
            self, selector: #selector(handleMediaServicesReset(_:)),
            name: AVAudioSession.mediaServicesWereResetNotification, object: nil
        )
        #endif
        center.addObserver(
            self, selector: #selector(handleConfigurationChange(_:)),
            name: .AVAudioEngineConfigurationChange, object: nil
        )
    }

    #if os(iOS)
    @objc private func handleInterruption(_ note: Notification) {
        guard let info = note.userInfo,
              let raw = info[AVAudioSessionInterruptionTypeKey] as? UInt,
              let type = AVAudioSession.InterruptionType(rawValue: raw) else { return }

        switch type {
        case .began:
            log.info("interruption began — stopping engine")
            engineQueue.async { [weak self] in
                self?.audioEngine?.stop()
                // Honest flags: the engine is no longer running.
                self?._isPlaying = false
                // Playout is still wanted: if no "ended" comes, the health
                // check restarts the engine.
                self?.interruptedAt = Date()
            }
        case .ended:
            log.info("interruption ended — restarting engine")
            restartIfNeeded()
        @unknown default:
            break
        }
    }

    @objc private func handleMediaServicesReset(_ note: Notification) {
        log.warning("media services reset — rebuilding engine")
        // The whole audio stack is gone; force a full rebuild.
        engineQueue.async { [weak self] in
            self?.stopEngineLocked()
        }
        restartIfNeeded()
    }
    #endif

    @objc private func handleConfigurationChange(_ note: Notification) {
        // engine.connect(...)/engine.start() themselves post this notification,
        // so only rebuild when we have an engine that has actually stopped.
        // Otherwise this is a no-op (avoids a redundant rebuild on every normal
        // build and an audio-dropping stop/rebuild on route changes while live).
        engineQueue.async { [weak self] in
            guard let self else { return }
            guard let engine = self.audioEngine, !engine.isRunning else { return }
            log.info("engine configuration change — engine stopped, restarting")
            self.restartIfNeeded()
        }
    }
}

/// Counts playout callbacks and keeps the loudest 16-bit sample WebRTC wrote,
/// so the log (and the health check) can tell real sound from silence or a
/// stalled engine. Written on the audio render thread.
final class PlayoutMeter: @unchecked Sendable {
    private let lock = OSAllocatedUnfairLock(initialState: (callbacks: 0, peak: Int16(0)))

    func record(peak: Int16) {
        lock.withLock { state in
            state.callbacks &+= 1
            if peak > state.peak { state.peak = peak }
        }
    }

    /// Render callbacks since launch.
    var callbackCount: Int { lock.withLock { $0.callbacks } }

    /// The loudest sample since the last call, then resets it.
    func takePeak() -> Int16 {
        lock.withLock { state in
            let peak = state.peak
            state.peak = 0
            return peak
        }
    }
}

/// A fixed buffer WebRTC writes 16-bit playout samples into.
final class PlayoutScratch: @unchecked Sendable {
    let capacity: Int
    let samples: UnsafeMutablePointer<Int16>

    init(capacity: Int) {
        self.capacity = capacity
        samples = .allocate(capacity: capacity)
        samples.initialize(repeating: 0, count: capacity)
    }

    deinit { samples.deallocate() }
}
