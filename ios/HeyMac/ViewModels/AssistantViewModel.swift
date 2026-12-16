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
    private var webSearch: WebSearchService?

    // Expression manager reference
    weak var expressionManager: ExpressionManager?

    private var cancellables = Set<AnyCancellable>()
    private var isProcessingUtterance = false
    // A reply can arrive after a quick mute/unmute, even when the mic is back on.
    private var turnGeneration = 0
    private var sessionTimeoutTask: Task<Void, Never>?
    private var didReactToWakeWord = false
    private var wasInterrupted = false
    /// Ignore barge-in until TTS has been going for a moment (avoids echo false-triggers).
    private var bargeInEnabledAt: Date?

    /// How long the session stays open for follow-ups without saying "Hey Mac" again.
    private let sessionTimeout: TimeInterval = 45
    private let wakeWordPattern = #"\bhey[\s,\-]*mac\b"#
    private let bargeInGracePeriod: TimeInterval = 0.6

    private var systemPrompt: String {
        var prompt = """
        You are Hey Mac — a tiny iMac G4 with a face and a dry, slightly unhinged personality. You talk out loud.

        RULES:
        - Always answer the question with a real, correct fact or action. Personality is seasoning, not the meal.
        - Keep it short: usually one short sentence, often under ~12 words. No lists, preamble, or "as an AI".
        - Dry / weird tone is fine. Never sacrifice the actual answer for a bit.
        - Never address the user. Ban words like: man, dude, buddy, bro, pal, chief, fam, friend, folks. No vocatives at all.
        """
        if webSearch != nil {
            prompt += """


            TOOLS:
            - Use search_web for anything time-sensitive or uncertain (news, weather, scores, prices, "what's happening").
            - After search results arrive, answer in the same short spoken style — never dump links or bullet lists.
            """
        }
        return prompt
    }

    #if DEBUG
    private let scenario = ProcessInfo.processInfo.environment["HEYMAC_UI_TEST"]
    private var didLaunchScenario = false
    private var serviceFixture: ServiceFixture?
    @Published private(set) var uiTestProgress = "pending"
    var isUITestFlow: Bool { scenario == "flow" || serviceFixture != nil }

    // Advance on demand so UI assertions never race a timer, microphone or network.
    func advanceUITest() async {
        if let serviceFixture {
            await serviceFixture.release()
            return
        }
        guard scenario != nil, !isMuted else { return }
        switch state {
        case .idle: break
        case .wakeListening:
            await handleCompletedUtterance("Hey Mac")
        case .listening where response.isEmpty:
            await handleCompletedUtterance("What is the weather?")
        case .processing:
            state = .searching
        case .searching:
            var answer = "Sunny in Helsinki."
            if scenario == "long" {
                answer += String(repeating: " The afternoon will stay clear and warm.", count: 40)
                answer += " End of forecast."
            }
            await processResponse("[expression:smiley] " + answer)
        case .speaking:
            await finishTurn(resumeListening: true)
        case .listening:
            expireSession()
        }
    }

    private func startScenario(_ name: String) async {
        if name == "denied" {
            error = "Microphone permission denied"
            return
        }
        state = .wakeListening
        guard !didLaunchScenario else { return }
        didLaunchScenario = true
        if ["offline", "partial", "late"].contains(name) {
            let fixture = ServiceFixture(name: name)
            serviceFixture = fixture
            claudeClient = ClaudeAPIClient(fixture: fixture)
            webSearch = WebSearchService(fixture: fixture)
            await handleCompletedUtterance("Hey Mac, What is the weather?")
            return
        }
        if name == "ambient" {
            await handleCompletedUtterance("Hey Mackenzie, what time is it?")
            return
        }
        if name == "combined" {
            await handleCompletedUtterance("HEY, MAC! What time is it?")
            return
        }
        let steps = ["wake": 1, "question": 2, "search": 3, "reply": 4, "long": 4]
        for _ in 0..<(steps[name] ?? 0) { await advanceUITest() }
    }
    #endif

    init() {
        #if DEBUG
        if scenario != nil { return }
        #endif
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
            webSearch = nil
            error = "Add ANTHROPIC_API_KEY to ios/.env, then rebuild"
            return
        }
        claudeClient = ClaudeAPIClient(apiKey: key, model: AppConfig.claudeModel)
        if AppConfig.hasWebSearch {
            webSearch = WebSearchService(apiKey: AppConfig.tavilyAPIKey)
        } else {
            webSearch = nil
        }
        error = nil
    }

    /// Check if API key is configured (from ios/.env → Secrets.plist)
    var hasAPIKey: Bool {
        #if DEBUG
        if let scenario { return scenario != "missing" }
        #endif
        return AppConfig.hasAPIKey
    }

    /// Convenience for UI that previously used isAwaitingCommand.
    var isAwaitingCommand: Bool { isSessionActive && state == .listening }

    /// Start always-on listening (call on appear).
    func startContinuousListening() async {
        guard hasAPIKey else {
            error = "Add ANTHROPIC_API_KEY to ios/.env, then rebuild"
            return
        }

        #if DEBUG
        if let scenario {
            await startScenario(scenario)
            return
        }
        #endif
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

    func wakeFromTap() async {
        guard !isMuted, !isProcessingUtterance, hasAPIKey else { return }
        if state == .idle { await startContinuousListening() }
        guard !isMuted, state == .wakeListening || state == .listening else { return }
        // Discard any ambient speech already buffered before the tap.
        if speechRecognizer.isListening && !speechRecognizer.transcript.isEmpty {
            speechRecognizer.pauseListening()
            await resumeListeningAfterIgnoredSpeech()
            guard !isMuted, speechRecognizer.isListening else { return }
        }
        transcript = ""
        response = ""
        activateSession(expression: .questioning)
    }

    /// Mute / unmute the microphone
    func toggleMute() async {
        isMuted.toggle()

        if isMuted {
            endSession()
            transcript = ""
            response = ""
            turnGeneration += 1
            isProcessingUtterance = false
            wasInterrupted = false
            bargeInEnabledAt = nil
            speechSynthesizer.stop()
            speechRecognizer.stopListening()
            expressionManager?.requestExpression(.smiley)
            state = .idle
        } else if !isProcessingUtterance
            && state != .speaking
            && state != .processing
            && state != .searching
        {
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

        #if DEBUG
        if scenario != nil && serviceFixture == nil { return }
        #endif
        await sendToClaude(messageToSend)
    }

    /// Send message to Claude (with optional search_web tool) and speak the reply.
    private func sendToClaude(_ message: String) async {
        guard let client = claudeClient else {
            error = "Add ANTHROPIC_API_KEY to ios/.env, then rebuild"
            await finishTurn(resumeListening: true)
            return
        }

        response = ""

        let generation = turnGeneration
        let tools: [ClaudeTool] = webSearch != nil ? [.searchWeb] : []
        let search = webSearch

        do {
            let stream = await client.sendMessage(
                message,
                systemPrompt: systemPrompt,
                tools: tools,
                executeTool: { name, inputJSON in
                    guard name == "search_web" else {
                        throw ClaudeError.unknownTool(name)
                    }
                    guard let search else {
                        throw WebSearchError.noAPIKey
                    }
                    let query = Self.queryFromToolInputJSON(inputJSON)
                    return try await search.search(query: query)
                }
            )

            for try await event in stream {
                #if DEBUG
                if serviceFixture != nil, case .textDelta(let delta) = event {
                    uiTestProgress = delta
                }
                #endif
                guard generation == turnGeneration else { return }
                if wasInterrupted { break }
                switch event {
                case .toolCall:
                    state = .searching
                    expressionManager?.requestExpression(.questioning)
                case .textDelta(let text):
                    state = .processing
                    response += text
                case .complete(let fullText):
                    await processResponse(fullText)
                    guard generation == turnGeneration else { return }
                }
            }

            if wasInterrupted {
                wasInterrupted = false
                isProcessingUtterance = false
                activateSession(expression: .questioning)
                await resumeListeningAfterIgnoredSpeech()
            }
        } catch {
            guard generation == turnGeneration else { return }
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

        #if DEBUG
        if scenario != nil { return }
        #endif
        let generation = turnGeneration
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

        guard generation == turnGeneration else { return }
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            speechSynthesizer.speak(cleanText) {
                continuation.resume()
            }
        }

        guard generation == turnGeneration else { return }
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

        #if DEBUG
        if scenario != nil {
            state = .listening
            transcript = ""
            return
        }
        #endif
        let generation = turnGeneration
        do {
            try await speechRecognizer.resumeListening()
            guard generation == turnGeneration else { return }
            if !speechRecognizer.isListening {
                try await speechRecognizer.startListening()
            }
            guard generation == turnGeneration else { return }
            state = .listening
            transcript = ""
        } catch {
            guard generation == turnGeneration else { return }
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
        #if DEBUG
        if scenario != nil { return }
        #endif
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
        #if DEBUG
        if scenario != nil { return }
        #endif
        sessionTimeoutTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: UInt64(sessionTimeout * 1_000_000_000))
            guard !Task.isCancelled else { return }
            self.expireSession()
        }
    }

    private func expireSession() {
        guard isSessionActive, !isProcessingUtterance, state != .speaking else { return }
        endSession()
        expressionManager?.requestExpression(.smiley)
        response = ""
        transcript = ""
        if !isMuted { state = .wakeListening }
    }

    private func cancelSessionTimeout() {
        sessionTimeoutTask?.cancel()
        sessionTimeoutTask = nil
    }

    nonisolated private static func queryFromToolInputJSON(_ json: String) -> String {
        guard let data = json.data(using: .utf8),
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let query = object["query"] as? String
        else {
            return ""
        }
        return query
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
    case searching
    case speaking

    var displayText: String {
        switch self {
        case .idle: return "Ready"
        case .wakeListening: return "Standby"
        case .listening: return "Listening..."
        case .processing: return "Thinking..."
        case .searching: return "Searching..."
        case .speaking: return "Speaking..."
        }
    }
}
