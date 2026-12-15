import Foundation
import AVFoundation

/// Speaks speed-camera alerts in Mandarin (zh-TW): once when a camera first appears, and once more
/// if the car is over its limit. Off unless the user turns it on. Music is lowered while speaking,
/// and plays through the car if the phone is connected to the car's Bluetooth audio.
@MainActor
final class CameraVoice: NSObject, AVSpeechSynthesizerDelegate {
    var enabled = false {
        didSet { if !enabled { stop() } }
    }

    private let synthesizer = AVSpeechSynthesizer()
    private var announced: Int?
    private var warned: Int?

    override init() {
        super.init()
        synthesizer.delegate = self
    }

    /// Call with every alert update (nil when no camera is ahead).
    func update(alert: CameraAlert?, speed: Double?) {
        guard let alert else {
            announced = nil
            warned = nil
            return
        }
        guard enabled else { return }
        if announced != alert.index {
            announced = alert.index
            warned = nil
            say(alert.spokenText)
        }
        if warned != alert.index, alert.isOverLimit(speed: speed) {
            warned = alert.index
            say(CameraAlert.overLimitText)
        }
    }

    func preview() {
        say("前方約 500 公尺，測速照相，速限 70")
    }

    func stop() {
        synthesizer.stopSpeaking(at: .immediate)
        deactivate()
    }

    private func say(_ text: String) {
        let session = AVAudioSession.sharedInstance()
        // Plays even with the ring/silent switch on: the user turned voice alerts on for driving.
        try? session.setCategory(.playback, mode: .voicePrompt,
                                 options: [.duckOthers, .interruptSpokenAudioAndMixWithOthers])
        try? session.setActive(true)
        let utterance = AVSpeechUtterance(string: text)
        utterance.voice = AVSpeechSynthesisVoice(language: "zh-TW")
        synthesizer.speak(utterance)
    }

    private func deactivate() {
        guard !synthesizer.isSpeaking else { return }
        // Let music come back to full volume.
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }

    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        Task { @MainActor in self.deactivate() }
    }

    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didCancel utterance: AVSpeechUtterance) {
        Task { @MainActor in self.deactivate() }
    }
}
