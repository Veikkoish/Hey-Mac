import Foundation
import AVFoundation
import Combine

/// Text-to-speech: OpenAI gpt-4o-mini-tts when keyed, else best local AVSpeech voice.
@MainActor
class SpeechSynthesizer: NSObject, ObservableObject {
    @Published var isSpeaking: Bool = false
    /// Human-readable voice in use, e.g. "OpenAI coral" or "Samantha · en-US · default".
    @Published private(set) var voiceDescription: String = "system default"
    /// Last cloud-TTS failure (shown in UI); cleared on the next successful cloud speak.
    @Published private(set) var lastError: String?

    /// True when an OpenAI key is present (cloud path attempted).
    var usesCloudTTS: Bool { !openAIKey.isEmpty }

    private let synthesizer = AVSpeechSynthesizer()
    private let preferredLocalVoice: AVSpeechSynthesisVoice?
    private let openAIKey: String
    private let localVoiceDescription: String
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

    override init() {
        openAIKey = AppConfig.openAIAPIKey
        preferredLocalVoice = Self.bestAvailableEnglishVoice()
        if let voice = preferredLocalVoice {
            localVoiceDescription = "\(voice.name) · \(voice.language) · \(Self.qualityLabel(voice.quality))"
        } else {
            localVoiceDescription = "system default"
        }
        super.init()
        synthesizer.delegate = self

        if !openAIKey.isEmpty {
            voiceDescription = "OpenAI \(Self.openAIVoice) · \(Self.openAIModel)"
        } else {
            voiceDescription = localVoiceDescription
        }
        NSLog("[TTS] Using %@", voiceDescription)
    }

    /// Speak the given text. Calls onComplete when playback finishes or is stopped.
    func speak(_ text: String, onComplete: (() -> Void)? = nil) {
        stopPlaybackOnly()
        self.onComplete = onComplete
        speakGeneration += 1
        let generation = speakGeneration

        configureAudioSession()

        if !openAIKey.isEmpty {
            isSpeaking = true
            speakTask = Task { [weak self] in
                await self?.speakWithOpenAI(text, generation: generation)
            }
        } else {
            speakLocally(text)
        }
    }

    /// Stop speaking and cancel any in-flight OpenAI request.
    func stop() {
        speakTask?.cancel()
        speakTask = nil
        stopPlaybackOnly()
        synthesizer.stopSpeaking(at: .immediate)
        finishSpeaking(completed: false)
    }

    // MARK: - OpenAI

    private func speakWithOpenAI(_ text: String, generation: Int) async {
        do {
            let data = try await fetchOpenAISpeech(text: text)
            guard !Task.isCancelled, generation == speakGeneration else { return }

            let player = try AVAudioPlayer(data: data)
            player.delegate = self
            player.volume = 1.0
            player.prepareToPlay()
            audioPlayer = player

            guard player.play() else {
                throw TTSError.playbackFailed
            }
            lastError = nil
            voiceDescription = "OpenAI \(Self.openAIVoice) · \(Self.openAIModel)"
        } catch is CancellationError {
            return
        } catch {
            let message = error.localizedDescription
            NSLog("[TTS] OpenAI failed (%@); falling back to local", message)
            guard !Task.isCancelled, generation == speakGeneration else { return }
            lastError = message
            voiceDescription = "Local fallback · \(localVoiceDescription)"
            speakLocally(text)
        }
    }

    private func fetchOpenAISpeech(text: String) async throws -> Data {
        var request = URLRequest(url: URL(string: "https://api.openai.com/v1/audio/speech")!)
        request.httpMethod = "POST"
        request.timeoutInterval = 30
        request.setValue("Bearer \(openAIKey)", forHTTPHeaderField: "Authorization")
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
            let message = String(data: data, encoding: .utf8) ?? ""
            if let friendly = Self.friendlyOpenAIError(from: message) {
                throw TTSError.httpError(http.statusCode, friendly)
            }
            throw TTSError.httpError(http.statusCode, message)
        }
        return data
    }

    private static func friendlyOpenAIError(from body: String) -> String? {
        guard
            let data = body.data(using: .utf8),
            let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
            let error = json["error"] as? [String: Any]
        else {
            return nil
        }
        let code = error["code"] as? String
        let message = error["message"] as? String
        if code == "insufficient_quota" {
            return "OpenAI quota exceeded — add billing at platform.openai.com"
        }
        return message
    }

    // MARK: - Local AVSpeech

    private func speakLocally(_ text: String) {
        let utterance = AVSpeechUtterance(string: text)
        utterance.voice = preferredLocalVoice ?? AVSpeechSynthesisVoice(language: "en-US")
        utterance.rate = AVSpeechUtteranceDefaultSpeechRate * 0.92
        utterance.pitchMultiplier = 1.0
        utterance.volume = 1.0

        isSpeaking = true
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

    private func finishSpeaking(completed: Bool) {
        guard isSpeaking || onComplete != nil else { return }
        isSpeaking = false
        let callback = onComplete
        onComplete = nil
        if completed {
            callback?()
        } else {
            // Barge-in / stop: still resume the awaiter so the turn can unwind.
            callback?()
        }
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
    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        Task { @MainActor in
            finishSpeaking(completed: true)
        }
    }

    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didCancel utterance: AVSpeechUtterance) {
        Task { @MainActor in
            // stop() already calls finishSpeaking; avoid double-complete if still set.
            if onComplete != nil || isSpeaking {
                finishSpeaking(completed: false)
            }
        }
    }
}

extension SpeechSynthesizer: AVAudioPlayerDelegate {
    nonisolated func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
        Task { @MainActor in
            finishSpeaking(completed: true)
        }
    }
}

private enum TTSError: LocalizedError {
    case invalidResponse
    case httpError(Int, String)
    case playbackFailed

    var errorDescription: String? {
        switch self {
        case .invalidResponse:
            return "Invalid TTS response"
        case .httpError(let code, let body):
            return "TTS HTTP \(code): \(body.prefix(200))"
        case .playbackFailed:
            return "Could not start audio playback"
        }
    }
}
