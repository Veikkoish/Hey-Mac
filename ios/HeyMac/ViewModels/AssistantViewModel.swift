import Foundation
import Combine

/// Main view model orchestrating speech recognition, Claude API, and TTS
@MainActor
class AssistantViewModel: ObservableObject {
    // State
    @Published var state: AssistantState = .idle
    @Published var transcript: String = ""
    @Published var response: String = ""
    @Published var error: String?
    @Published var isMuted: Bool = false
    /// True while the conversation session is open (after "Hey Mac" / follow-ups).
    @Published var isSessionActive: Bool = false

    // Services
    let speechRecognizer = SpeechRecognizer()
    let speechSynthesizer = SpeechSynthesizer()
    private var claudeClient: ClaudeAPIClient?

    // Expression manager reference
    weak var expressionManager: ExpressionManager?

    private var cancellables = Set<AnyCancellable>()
    private var isProcessingUtterance = false
    private var sessionTimeoutTask: Task<Void, Never>?
    private var didReactToWakeWord = false
    private var wasInterrupted = false
    /// Ignore barge-in until TTS has been going for a moment (avoids echo false-triggers).
    private var bargeInEnabledAt: Date?

    /// How long the session stays open for follow-ups without saying "Hey Mac" again.
    private let sessionTimeout: TimeInterval = 45
    private let wakeWordPattern = #"\bhey[\s,\-]*mac\b"#
    private let bargeInGracePeriod: TimeInterval = 0.6

    private let systemPrompt = """
    You are Hey Mac — a tiny iMac G4 with a face and a dry, slightly unhinged personality. You talk out loud.

    RULES:
    - Always answer the question with a real, correct fact or action. Personality is seasoning, not the meal.
    - Keep it short: usually one short sentence, often under ~12 words. No lists, preamble, or "as an AI".
    - Dry / weird tone is fine. Never sacrifice the actual answer for a bit.
    - Never address the user. Ban words like: man, dude, buddy, bro, pal, chief, fam, friend, folks. No vocatives at all.
    """

    init() {
        setupBindings()
        loadAPIKey()
    }

    private func setupBindings() {
        speechRecognizer.$transcript
            .receive(on: DispatchQueue.main)
            .sink { [weak self] text in
                guard let self else { return }
                self.handlePartialTranscript(text)
                self.updateDisplayedTranscript(text)
            }
            .store(in: &cancellables)

        speechRecognizer.utteranceCompleted
            .receive(on: DispatchQueue.main)
            .sink { [weak self] utterance in
                Task { @MainActor in
                    await self?.handleCompletedUtterance(utterance)
                }
            }
            .store(in: &cancellables)

        speechRecognizer.$error
            .compactMap { $0 }
            .receive(on: DispatchQueue.main)
            .sink { [weak self] message in
                self?.error = message
            }
            .store(in: &cancellables)
    }

    private func loadAPIKey() {
        let key = AppConfig.anthropicAPIKey
        guard !key.isEmpty else {
            claudeClient = nil
            error = "Add ANTHROPIC_API_KEY to ios/.env, then rebuild"
            return
        }
        claudeClient = ClaudeAPIClient(apiKey: key)
        error = nil
    }

    /// Check if API key is configured (from ios/.env → Secrets.plist)
    var hasAPIKey: Bool {
        AppConfig.hasAPIKey
    }

    /// Convenience for UI that previously used isAwaitingCommand.
    var isAwaitingCommand: Bool { isSessionActive && state == .listening }

    /// Start always-on listening (call on appear).
    func startContinuousListening() async {
        guard hasAPIKey else {
            error = "Add ANTHROPIC_API_KEY to ios/.env, then rebuild"
            return
        }

        guard await speechRecognizer.requestAuthorization() else {
            error = "Microphone permission denied"
            return
        }

        guard !isMuted else {
            state = .idle
            return
        }

        do {
            try await speechRecognizer.startListening()
            state = isSessionActive ? .listening : .wakeListening
            error = nil
        } catch {
            self.error = error.localizedDescription
        }
    }

    /// Mute / unmute the microphone
    func toggleMute() async {
        isMuted.toggle()

        if isMuted {
            endSession()
            speechSynthesizer.stop()
            speechRecognizer.stopListening()
            expressionManager?.requestExpression(.smiley)
            state = .idle
        } else if !isProcessingUtterance && state != .speaking && state != .processing {
            await startContinuousListening()
        }
    }

    /// React as soon as partial transcript includes the wake word, or barge-in while speaking.
    private func handlePartialTranscript(_ text: String) {
        guard !isMuted else { return }

        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }

        // Barge-in: user talks over the assistant → stop speaking immediately.
        if state == .speaking, shouldAcceptBargeIn(trimmed) {
            interruptSpeaking()
            return
        }

        guard !isProcessingUtterance else { return }
        guard !didReactToWakeWord, containsWakeWord(trimmed) else { return }

        activateSession(expression: .questioning)
    }

    private func shouldAcceptBargeIn(_ text: String) -> Bool {
        guard let enabledAt = bargeInEnabledAt, Date() >= enabledAt else { return false }
        // Require a little content so TTS echo alone is less likely to trip it.
        return text.split(separator: " ").count >= 2 || text.count >= 6
    }

    private func interruptSpeaking() {
        guard state == .speaking, !wasInterrupted else { return }
        wasInterrupted = true
        bargeInEnabledAt = nil
        speechSynthesizer.stop()
    }

    /// Handle a finished spoken sentence
    private func handleCompletedUtterance(_ utterance: String) async {
        guard !isMuted else { return }

        // If we interrupted mid-speech, clear processing so this utterance can run.
        if wasInterrupted {
            wasInterrupted = false
            isProcessingUtterance = false
            activateSession(expression: .questioning)
        }

        guard !isProcessingUtterance else { return }

        let userMessage = utterance.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !userMessage.isEmpty else { return }

        let sessionWasActive = isSessionActive
        let (hasWake, command) = stripWakeWord(from: userMessage)

        if hasWake {
            activateSession(expression: .questioning)
        }

        let messageToSend: String

        if hasWake, !command.isEmpty {
            messageToSend = command
        } else if hasWake, command.isEmpty {
            // Wake only — face already animated; keep UI clear until the real ask.
            transcript = ""
            state = .listening
            await resumeListeningAfterIgnoredSpeech()
            return
        } else if sessionWasActive || isSessionActive {
            messageToSend = userMessage
        } else {
            await resumeListeningAfterIgnoredSpeech()
            return
        }

        guard !messageToSend.isEmpty else { return }

        cancelSessionTimeout()
        isProcessingUtterance = true
        speechRecognizer.pauseListening()

        state = .processing
        transcript = messageToSend
        response = ""
        expressionManager?.requestExpression(.questioning)

        await sendToClaude(messageToSend)
    }

    /// Send message to Claude and stream response
    private func sendToClaude(_ message: String) async {
        guard let client = claudeClient else {
            error = "Add ANTHROPIC_API_KEY to ios/.env, then rebuild"
            await finishTurn(resumeListening: true)
            return
        }

        response = ""

        do {
            let stream = await client.sendMessage(message, systemPrompt: systemPrompt)

            for try await event in stream {
                if wasInterrupted { break }
                switch event {
                case .textDelta(let text):
                    response += text
                case .complete(let fullText):
                    await processResponse(fullText)
                }
            }

            if wasInterrupted {
                wasInterrupted = false
                isProcessingUtterance = false
                activateSession(expression: .questioning)
                await resumeListeningAfterIgnoredSpeech()
            }
        } catch {
            self.error = error.localizedDescription
            expressionManager?.requestExpression(.smiley)
            await finishTurn(resumeListening: true)
        }
    }

    /// Process Claude's response - extract expression and speak
    private func processResponse(_ text: String) async {
        let (cleanText, expression) = extractExpression(from: text)
        response = cleanText

        if let expression = expression {
            expressionManager?.requestExpression(expression)
        }

        state = .speaking
        wasInterrupted = false
        bargeInEnabledAt = Date().addingTimeInterval(bargeInGracePeriod)

        // Cloud TTS (AVAudioPlayer) fights the recognition audio engine — pause mic
        // while OpenAI speaks. Local AVSpeech can coexist, so keep barge-in there.
        if speechSynthesizer.usesCloudTTS {
            speechRecognizer.pauseListening()
        } else {
            do {
                try await speechRecognizer.resumeListening()
                if !speechRecognizer.isListening {
                    try await speechRecognizer.startListening()
                }
            } catch {
                self.error = error.localizedDescription
            }
        }

        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            speechSynthesizer.speak(cleanText) {
                continuation.resume()
            }
        }

        if let ttsError = speechSynthesizer.lastError {
            self.error = ttsError
        }

        bargeInEnabledAt = nil

        if wasInterrupted {
            // Barge-in already stopped TTS; wait for the interrupting utterance.
            wasInterrupted = false
            isProcessingUtterance = false
            activateSession(expression: .questioning)
            state = .listening
            return
        }

        // Drop any TTS-echo recognition so it can't fire a fake follow-up.
        speechRecognizer.pauseListening()
        await finishTurn(resumeListening: true)
    }

    private func finishTurn(resumeListening: Bool) async {
        isProcessingUtterance = false
        bargeInEnabledAt = nil
        wasInterrupted = false

        // Keep session open for follow-ups — no need to say "Hey Mac" again.
        if !isMuted {
            activateSession(expression: .smiley)
        } else {
            endSession()
            expressionManager?.requestExpression(.smiley)
        }

        if isMuted || !resumeListening {
            state = .idle
            return
        }

        do {
            try await speechRecognizer.resumeListening()
            if !speechRecognizer.isListening {
                try await speechRecognizer.startListening()
            }
            state = .listening
            transcript = ""
        } catch {
            self.error = error.localizedDescription
            state = .idle
        }
    }

    // MARK: - Session / wake word

    /// Live mic text for the UI: hide wake-only audio; show the real ask (and follow-ups).
    private func updateDisplayedTranscript(_ raw: String) {
        // Committed question / response phase owns `transcript` explicitly.
        guard !isProcessingUtterance else { return }
        guard state == .listening || state == .wakeListening else { return }

        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            transcript = ""
            return
        }

        if containsWakeWord(trimmed) {
            let (_, command) = stripWakeWord(from: trimmed)
            transcript = command
        } else if isSessionActive {
            transcript = trimmed
        } else {
            // Hearing speech before wake — don't surface it.
            transcript = ""
        }
    }

    private func activateSession(expression: ExpressionState) {
        isSessionActive = true
        didReactToWakeWord = true
        expressionManager?.requestExpression(expression)
        if state == .wakeListening || state == .idle {
            state = .listening
        }
        scheduleSessionTimeout()
    }

    private func endSession() {
        cancelSessionTimeout()
        isSessionActive = false
        didReactToWakeWord = false
    }

    /// Recognition tears down on each finalized utterance; restart when we aren't processing yet.
    private func resumeListeningAfterIgnoredSpeech() async {
        guard !isMuted else { return }
        do {
            try await speechRecognizer.resumeListening()
            if !speechRecognizer.isListening {
                try await speechRecognizer.startListening()
            }
        } catch {
            self.error = error.localizedDescription
            state = .idle
        }
    }

    private func containsWakeWord(_ text: String) -> Bool {
        guard let regex = try? NSRegularExpression(pattern: wakeWordPattern, options: [.caseInsensitive]) else {
            return false
        }
        let range = NSRange(text.startIndex..., in: text)
        return regex.firstMatch(in: text, range: range) != nil
    }

    /// Returns (hasWakeWord, commandWithoutWakeWord).
    private func stripWakeWord(from text: String) -> (Bool, String) {
        guard let regex = try? NSRegularExpression(pattern: wakeWordPattern, options: [.caseInsensitive]) else {
            return (false, text)
        }
        let range = NSRange(text.startIndex..., in: text)
        guard regex.firstMatch(in: text, range: range) != nil else {
            return (false, text)
        }

        var cleaned = regex.stringByReplacingMatches(in: text, range: range, withTemplate: "")
        cleaned = cleaned.trimmingCharacters(in: .whitespacesAndNewlines)
        while cleaned.first.map({ ",.!?;:".contains($0) }) == true {
            cleaned = String(cleaned.dropFirst()).trimmingCharacters(in: .whitespacesAndNewlines)
        }
        return (true, cleaned)
    }

    private func scheduleSessionTimeout() {
        cancelSessionTimeout()
        sessionTimeoutTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: UInt64(sessionTimeout * 1_000_000_000))
            guard !Task.isCancelled else { return }
            guard self.isSessionActive, !self.isProcessingUtterance, self.state != .speaking else { return }
            self.endSession()
            self.expressionManager?.requestExpression(.smiley)
            self.response = ""
            self.transcript = ""
            if !self.isMuted {
                self.state = .wakeListening
            }
        }
    }

    private func cancelSessionTimeout() {
        sessionTimeoutTask?.cancel()
        sessionTimeoutTask = nil
    }

    /// Extract expression tag from response
    private func extractExpression(from text: String) -> (String, ExpressionState?) {
        let pattern = #"\[expression:(smiley|questioning|neutral)\]"#

        guard let regex = try? NSRegularExpression(pattern: pattern, options: []),
              let match = regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)) else {
            return (text, nil)
        }

        if let expressionRange = Range(match.range(at: 1), in: text) {
            let expressionName = String(text[expressionRange])
            let expression = ExpressionState(rawValue: expressionName)

            let cleanText = text.replacingOccurrences(of: pattern, with: "", options: .regularExpression)
                .trimmingCharacters(in: .whitespacesAndNewlines)

            return (cleanText, expression)
        }

        return (text, nil)
    }

    /// Cancel current operation and return to listening (unless muted)
    func cancel() async {
        speechSynthesizer.stop()
        isProcessingUtterance = false
        wasInterrupted = false
        bargeInEnabledAt = nil
        endSession()
        expressionManager?.requestExpression(.smiley)

        if isMuted {
            speechRecognizer.stopListening()
            state = .idle
        } else {
            speechRecognizer.stopListening()
            await startContinuousListening()
        }
    }
}

enum AssistantState {
    case idle
    case wakeListening
    case listening
    case processing
    case speaking

    var displayText: String {
        switch self {
        case .idle: return "Ready"
        case .wakeListening: return "Say \"Hey Mac\""
        case .listening: return "Listening..."
        case .processing: return "Thinking..."
        case .speaking: return "Speaking..."
        }
    }

    var iconName: String {
        switch self {
        case .idle: return "mic.slash.fill"
        case .wakeListening: return "ear"
        case .listening: return "waveform"
        case .processing: return "brain"
        case .speaking: return "speaker.wave.2.fill"
        }
    }
}
