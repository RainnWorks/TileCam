import Foundation
import os

#if canImport(AVFAudio)
import AVFAudio
#endif

private let log = Logger(subsystem: "works.rainn.tilecam", category: "AudioSession")

enum AudioSessionManager {
    static func configure() {
        #if os(iOS)
        let session = AVAudioSession.sharedInstance()
        do {
            try session.setCategory(.playback, options: [.mixWithOthers])
            try session.setActive(true)
        } catch {
            log.error("session configuration failed: \(error.localizedDescription, privacy: .public)")
        }
        #endif
        // macOS: no AVAudioSession needed — audio plays through default output
    }

    #if DEBUG && os(iOS)
    /// Test-only: the Darwin notification `works.rainn.tilecam.debug.interrupt`
    /// (`xcrun simctl spawn <device> notifyutil -p ...`) posts an audio
    /// interruption that begins and never ends, as iOS does after Siri, an alarm
    /// or another app's sound. CI's tile audio check uses it to prove the sound
    /// comes back on its own.
    static func installTestHooks() {
        CFNotificationCenterAddObserver(
            CFNotificationCenterGetDarwinNotifyCenter(), nil,
            { _, _, _, _, _ in
                DispatchQueue.main.async {
                    log.info("test hook: audio interruption began (no end)")
                    NotificationCenter.default.post(
                        name: AVAudioSession.interruptionNotification,
                        object: AVAudioSession.sharedInstance(),
                        userInfo: [AVAudioSessionInterruptionTypeKey: AVAudioSession.InterruptionType.began.rawValue]
                    )
                }
            },
            "works.rainn.tilecam.debug.interrupt" as CFString, nil, .deliverImmediately
        )
    }
    #endif

    /// Re-activate the shared audio session. iOS deactivates the session when
    /// the app is backgrounded; call this on foreground so playout can resume.
    static func activate() {
        #if os(iOS)
        let session = AVAudioSession.sharedInstance()
        do {
            try session.setActive(true)
        } catch {
            log.error("session activation failed: \(error.localizedDescription, privacy: .public)")
        }
        #endif
    }
}
