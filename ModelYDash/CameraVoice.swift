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

    /// km/h above the camera's limit before the over-limit line is spoken.
    var tolerance = CameraAlert.defaultTolerance
    /// Custom over-limit line (empty: the default "已超速，請減速").
    var overLimitTemplate = ""

    private let synthesizer = AVSpeechSynthesizer()
    private var announced: Int?
    private var warned: Int?
    /// Utterances queued and not yet finished. `isSpeaking` can still read true inside the
    /// did-finish callback, which used to leave music lowered; count instead.
    private var pending = 0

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
        if warned != alert.index, alert.isOverLimit(speed: speed, tolerance: tolerance) {
            warned = alert.index
            say(alert.overLimitText(template: overLimitTemplate, speed: speed))
        }
    }

    func preview() {
        say("前方約 500 公尺，測速照相，速限 70")
    }

    /// Speaks the over-limit line as if driving 82 km/h past a 70 km/h camera.
    func previewOverLimit() {
        let sample = CameraAlert(
            index: -2,
            camera: SpeedCamera(lat: 0, lon: 0, limit: 70, kind: .speed, headings: [], highway: false,
                                suspect: false, coarse: false, address: ""),
            distance: 200)
        say(sample.overLimitText(template: overLimitTemplate, speed: 82))
    }

    func stop() {
        synthesizer.stopSpeaking(at: .immediate)
        pending = 0
        deactivate()
    }

    private func say(_ text: String) {
        let session = AVAudioSession.sharedInstance()
        // Plays even with the ring/silent switch on: the user turned voice alerts on for driving.
        try? session.setCategory(.playback, mode: .voicePrompt,
                                 options: [.duckOthers, .interruptSpokenAudioAndMixWithOthers])
        try? session.setActive(true)
        let utterance = AVSpeechUtterance(string: text)
        utterance.voice = Self.bestVoice
        if #available(iOS 17.0, *) {
            // Use the voice, rate and pitch chosen in Settings › Accessibility › Spoken Content,
            // so alerts sound the same as the preview there.
            utterance.prefersAssistiveTechnologySettings = true
        }
        pending += 1
        synthesizer.speak(utterance)
    }

    /// Best Mandarin (Taiwan) voice installed on the phone: premium, then enhanced, then the default.
    /// Better voices are free downloads in iOS Settings › Accessibility › Spoken Content › Voices.
    static var bestVoice: AVSpeechSynthesisVoice? {
        AVSpeechSynthesisVoice.speechVoices()
            .filter { $0.language == "zh-TW" }
            .max { $0.quality.rawValue < $1.quality.rawValue }
            ?? AVSpeechSynthesisVoice(language: "zh-TW")
    }

    static var voiceDescription: String {
        guard let voice = bestVoice else { return "這支手機沒有中文（台灣）語音。" }
        let quality: String
        switch voice.quality.rawValue {
        case 3: quality = "高品質"
        case 2: quality = "增強"
        default: quality = "標準"
        }
        var text: String
        if #available(iOS 17.0, *) {
            text = "使用 iPhone 設定 › 輔助使用 › 閱讀與朗讀（舊版 iOS 稱「朗讀內容」）裡的中文（台灣）聲音、語速與音調（iOS 內建、離線合成）。未設定時用：\(voice.name)（\(quality)）。"
        } else {
            text = "目前語音：\(voice.name)（\(quality)），iOS 內建、離線合成。"
        }
        if voice.quality.rawValue < 2 {
            text += "可到 iPhone 設定 › 輔助使用 › 閱讀與朗讀（舊版稱「朗讀內容」）› 聲音 › 中文（台灣）免費下載增強版，聽起來更自然。"
        }
        return text
    }

    private func finished() {
        pending = max(0, pending - 1)
        guard pending == 0 else { return }
        // Give the synthesizer a moment to release the audio route, then restore music volume.
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 300_000_000)
            if pending == 0 { deactivate() }
        }
    }

    private func deactivate() {
        // Let music come back to full volume. Retry once: deactivating can fail while audio is
        // still being released.
        let session = AVAudioSession.sharedInstance()
        if (try? session.setActive(false, options: .notifyOthersOnDeactivation)) == nil {
            Task { @MainActor in
                try? await Task.sleep(nanoseconds: 500_000_000)
                if pending == 0 { try? session.setActive(false, options: .notifyOthersOnDeactivation) }
            }
        }
    }

    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        Task { @MainActor in self.finished() }
    }

    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didCancel utterance: AVSpeechUtterance) {
        Task { @MainActor in self.finished() }
    }
}
