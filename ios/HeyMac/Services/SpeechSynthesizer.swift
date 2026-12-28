import Foundation
import AVFoundation
import Combine

/// Only the face subscribes to playback updates.
@MainActor
final class SpeechMouth: ObservableObject {
    @Published private(set) var opening: CGFloat = 0
    private var motion: Task<Void, Never>?

    func reset() {
        motion?.cancel()
        motion = nil
        if opening != 0 { opening = 0 }
    }

    func follow(_ player: AVAudioPlayer) {
        reset()
        motion = Task { [weak self, weak player] in
            while !Task.isCancelled, let self, let player {
                player.updateMeters()
                let power = CGFloat(player.averagePower(forChannel: 0))
                let target = player.isPlaying ? min(1, max(0, (power + 44) / 32)) : 0
                let next = opening + (target - opening) * (target > opening ? 0.65 : 0.42)
                let value = next < 0.025 ? 0 : next
                if opening != value { opening = value }
                try? await Task.sleep(for: .milliseconds(33))
            }
        }
    }

    func word(length: Int) {
        motion?.cancel()
        // Word boundaries give an onset, but no duration. Decay even before a long pause.
        let frames = min(10, 4 + length)
        let peak = min(0.9, 0.38 + CGFloat(length) * 0.08)
        motion = Task { [weak self] in
            for frame in 1...frames {
                guard !Task.isCancelled, let self else { return }
                let target = frame <= 2 ? peak : peak * CGFloat(frames - frame) / CGFloat(frames - 2)
                opening = frame == 1 ? (opening + target) / 2 : target
                try? await Task.sleep(for: .milliseconds(33))
            }
        }
    }
}

/// Text-to-speech: OpenAI gpt-4o-mini-tts when keyed, else best local AVSpeech voice.
@MainActor
class SpeechSynthesizer: NSObject, ObservableObject {
    let mouth = SpeechMouth()
    @Published var isSpeaking: Bool = false
    /// Human-readable voice in use, e.g. "OpenAI coral" or "Samantha · en-US · default".
    @Published private(set) var voiceDescription: String = "system default"
    /// Last cloud-TTS failure (shown in UI); cleared on the next successful cloud speak.
    @Published private(set) var lastError: String?

    /// True when an OpenAI key is present (cloud path attempted).
    var usesCloudTTS: Bool { settings.services.contains(.openai) }

    private var synthesizer = AVSpeechSynthesizer()
    private var watchdog: Task<Void, Never>?
    private let settings: AppSettings
    private let bestVoice: AVSpeechSynthesisVoice?
    private var preferredLocalVoice: AVSpeechSynthesisVoice? {
        settings.localVoice.flatMap(AVSpeechSynthesisVoice.init(identifier:)) ?? bestVoice
    }
    private var localVoiceDescription: String {
        preferredLocalVoice.map { "\($0.name) · \($0.language) · \(Self.qualityLabel($0.quality))" } ?? "system default"
    }
    private var activeUtterance: AVSpeechUtterance?
    private var audioPlayer: AVAudioPlayer?
    private var speakTask: Task<Void, Never>?
    private var onComplete: (() -> Void)?
    private var speakGeneration = 0

    private static let openAIModel = "gpt-4o-mini-tts"
    private static let openAIVoice = "fable"
    private static let openAIInstructions = """
    Speak like a friendly, chill desk assistant living inside a miniature iMac G4. \
    Warm, clear, conversational. Natural pacing — not rushed, not theatrical. \
    Keep energy light and approachable.
    """

    init(settings: AppSettings) {
        self.settings = settings
        bestVoice = Self.bestAvailableEnglishVoice()
        super.init()
        synthesizer.delegate = self
        NotificationCenter.default.addObserver(self, selector: #selector(interrupted),
                                               name: AVAudioSession.interruptionNotification, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(audioReset),
                                               name: AVAudioSession.mediaServicesWereResetNotification, object: nil)

        if usesCloudTTS {
            voiceDescription = "OpenAI \(Self.openAIVoice) · \(Self.openAIModel)"
        } else {
            voiceDescription = localVoiceDescription
        }
        NSLog("[TTS] Using %@", voiceDescription)
    }

    /// Speak the given text. Calls onComplete when playback finishes or is stopped.
    func speak(_ text: String, local: Bool = false, timer: Bool = false, onComplete: (() -> Void)? = nil) {
        let text = Weather.Report.aloud(text)
        stop()
        self.onComplete = onComplete
        speakGeneration += 1
        let generation = speakGeneration

        lastError = nil
        configureAudioSession()

        // Whoever waits for the end must not wait forever.
        watchdog = Task { [weak self] in
            try? await Task.sleep(for: .seconds(45 + text.count / 6))
            guard !Task.isCancelled, let self, self.speakGeneration == generation, self.isSpeaking else { return }
            self.stop()
        }

        if !local && (usesCloudTTS || playbackFixture != nil) {
            isSpeaking = true
            speakTask = Task { [weak self] in
                await self?.speakWithOpenAI(text, generation: generation, timer: timer)
            }
        } else {
            speakLocally(text, volume: timer ? 1 : volume)
        }
    }

    /// iOS restarted its audio system. The old voice is dead and won't report back.
    @objc private nonisolated func audioReset() {
        Task { @MainActor in
            speakGeneration += 1
            synthesizer.delegate = nil
            synthesizer = AVSpeechSynthesizer()
            synthesizer.delegate = self
            stop()
        }
    }

    @objc private nonisolated func interrupted(_ notification: Notification) {
        guard let type = notification.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt,
              type == AVAudioSession.InterruptionType.began.rawValue else { return }
        Task { @MainActor in
            if isSpeaking { stop() }
        }
    }

    /// Stop speaking and cancel any in-flight OpenAI request.
    func stop() {
        speakTask?.cancel()
        speakTask = nil
        stopPlaybackOnly()
        synthesizer.stopSpeaking(at: .immediate)
        finishSpeaking()
    }

    // MARK: - OpenAI

    private func speakWithOpenAI(_ text: String, generation: Int, timer: Bool) async {
        do {
            let data = try await fetchOpenAISpeech(text: text)
            guard !Task.isCancelled, generation == speakGeneration else { return }

            let player = try AVAudioPlayer(data: data)
            player.delegate = self
            player.volume = timer ? 1 : volume
            player.isMeteringEnabled = true
            player.prepareToPlay()
            audioPlayer = player

            guard player.play() else {
                throw TTSError.playbackFailed
            }
            mouth.follow(player)
            lastError = nil
            voiceDescription = "OpenAI \(Self.openAIVoice) · \(Self.openAIModel)"
        } catch {
            let message = error.localizedDescription
            guard !Task.isCancelled, generation == speakGeneration else { return }
            stopPlaybackOnly()
            let offline = (error as? URLError).map {
                [.notConnectedToInternet, .networkConnectionLost, .dataNotAllowed].contains($0.code)
            } ?? false
            if timer && !offline {
                lastError = "Voice unavailable. Check the timer on screen."
                finishSpeaking()
                return
            }
            lastError = offline ? nil : message
            voiceDescription = "Local fallback · \(localVoiceDescription)"
            speakLocally(text, volume: timer ? 1 : volume)
        }
    }

    private var playbackFixture: String? {
        #if DEBUG
        let mode = ProcessInfo.processInfo.environment["HEYMAC_UI_TEST"]
        if mode == "meter" || mode == "fallback" { return mode }
        #endif
        return nil
    }

    private func fetchOpenAISpeech(text: String) async throws -> Data {
        #if DEBUG
        if let fixture = playbackFixture {
            try await Task.sleep(for: .seconds(2))
            guard fixture == "meter" else { throw TTSError.playbackFailed }
            // Mono PCM at 8 kHz, alternating one second of tone and silence.
            var wave = Data(base64Encoded: "UklGRiR3AQBXQVZFZm10IBAAAAABAAEAQB8AAIA+AAACABAAZGF0YQB3AQA=")!
            for sample in 0..<48000 {
                var value = Int16(sample % 16000 < 8000 ? 4000 * sin(Double(sample) * 0.25) : 0)
                withUnsafeBytes(of: &value) { wave.append(contentsOf: $0) }
            }
            return wave
        }
        #endif
        var request = URLRequest(url: URL(string: "https://api.openai.com/v1/audio/speech")!)
        request.httpMethod = "POST"
        request.timeoutInterval = 30
        request.setValue("Bearer \(settings.key(.openai))", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")

        let body: [String: Any] = [
            "model": Self.openAIModel,
            "voice": Self.openAIVoice,
            "input": text,
            "instructions": Self.openAIInstructions,
            "response_format": "mp3"
        ]
        request.httpBody = try JSONSerialization.data(withJSONObject: body)

        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw TTSError.invalidResponse
        }
        guard http.statusCode == 200 else {
            throw TTSError.httpError(http.statusCode)
        }
        return data
    }

    // MARK: - Local AVSpeech

    /// Softer at night. Alarms and timers never are.
    private var volume: Float { settings.nightHours?.contains(Date()) == true ? 0.45 : 1 }

    private func speakLocally(_ text: String, volume: Float) {
        let utterance = AVSpeechUtterance(string: text)
        utterance.voice = preferredLocalVoice ?? AVSpeechSynthesisVoice(language: "en-US")
        utterance.rate = AVSpeechUtteranceDefaultSpeechRate * 0.92
        utterance.pitchMultiplier = 1.0
        utterance.volume = volume
        #if DEBUG
        if Launch.has("quiet") { utterance.volume = 0 }
        #endif

        isSpeaking = true
        activeUtterance = utterance
        synthesizer.speak(utterance)
    }

    // MARK: - Shared

    private func configureAudioSession() {
        try? AVAudioSession.sharedInstance().setCategory(
            .playAndRecord,
            mode: .default,
            options: [.duckOthers, .defaultToSpeaker]
        )
        try? AVAudioSession.sharedInstance().setActive(true)
    }

    private func stopPlaybackOnly() {
        audioPlayer?.stop()
        audioPlayer = nil
    }

    private func finishSpeaking() {
        watchdog?.cancel()
        mouth.reset()
        activeUtterance = nil
        audioPlayer = nil
        isSpeaking = false
        let callback = onComplete
        onComplete = nil
        callback?()
    }

    /// Prefer Premium > Enhanced > Default among English voices (skip novelty/personal).
    private static func bestAvailableEnglishVoice() -> AVSpeechSynthesisVoice? {
        let english = AVSpeechSynthesisVoice.speechVoices().filter { voice in
            guard voice.language.hasPrefix("en") else { return false }
            if voice.voiceTraits.contains(.isNoveltyVoice) { return false }
            if voice.voiceTraits.contains(.isPersonalVoice) { return false }
            return true
        }

        return english.max { lhs, rhs in
            let lq = qualityRank(lhs.quality)
            let rq = qualityRank(rhs.quality)
            if lq != rq { return lq < rq }

            let lus = lhs.language.hasPrefix("en-US")
            let rus = rhs.language.hasPrefix("en-US")
            if lus != rus { return !lus }

            return assistantPreference(lhs.name) < assistantPreference(rhs.name)
        }
    }

    private static func qualityRank(_ quality: AVSpeechSynthesisVoiceQuality) -> Int {
        switch quality {
        case .premium: return 3
        case .enhanced: return 2
        case .default: return 1
        @unknown default: return 0
        }
    }

    private static func assistantPreference(_ name: String) -> Int {
        let n = name.lowercased()
        if n.hasPrefix("zoe") { return 5 }
        if n.hasPrefix("ava") { return 4 }
        if n.hasPrefix("samantha") { return 3 }
        if n.hasPrefix("nicky") { return 2 }
        if n.hasPrefix("aaron") { return 1 }
        return 0
    }

    private static func qualityLabel(_ quality: AVSpeechSynthesisVoiceQuality) -> String {
        switch quality {
        case .premium: return "premium"
        case .enhanced: return "enhanced"
        case .default: return "default"
        @unknown default: return "unknown"
        }
    }
}

extension SpeechSynthesizer: AVSpeechSynthesizerDelegate {
    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer,
                                       willSpeakRangeOfSpeechString range: NSRange,
                                       utterance: AVSpeechUtterance) {
        let id = ObjectIdentifier(utterance)
        Task { @MainActor in
            guard activeUtterance.map(ObjectIdentifier.init) == id else { return }
            mouth.word(length: range.length)
        }
    }

    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        let id = ObjectIdentifier(utterance)
        Task { @MainActor in
            guard activeUtterance.map(ObjectIdentifier.init) == id else { return }
            finishSpeaking()
        }
    }

    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didCancel utterance: AVSpeechUtterance) {
        speechSynthesizer(synthesizer, didFinish: utterance)
    }
}

extension SpeechSynthesizer: AVAudioPlayerDelegate {
    nonisolated func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
        Task { @MainActor in
            guard audioPlayer === player else { return }
            if !flag { lastError = TTSError.playbackFailed.localizedDescription }
            finishSpeaking()
        }
    }

    nonisolated func audioPlayerDecodeErrorDidOccur(_ player: AVAudioPlayer, error: Error?) {
        audioPlayerDidFinishPlaying(player, successfully: false)
    }
}

private enum TTSError: LocalizedError {
    case invalidResponse
    case httpError(Int)
    case playbackFailed

    var errorDescription: String? {
        switch self {
        case .invalidResponse:
            return "Invalid TTS response"
        case .httpError(let code):
            return "TTS HTTP \(code)"
        case .playbackFailed:
            return "Could not start audio playback"
        }
    }
}
