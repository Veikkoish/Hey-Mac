import Foundation
import Combine
import CoreLocation
import SwiftUI
import UIKit

/// Main view model orchestrating speech recognition, Claude API, and TTS
@MainActor
class AssistantViewModel: ObservableObject {
    // State
    @Published var state: AssistantState = .idle
    @Published var transcript: String = ""
    @Published var response: String = ""
    @Published var error: String?
    /// Offered as a button beside a reply or an error.
    enum Action { case retry, setUpClaude, updateKey, addCredit, systemSettings, askMicrophone, pair, useArea }
    @Published private(set) var action: Action?
    enum Sheet { case settings, claude, pairing }
    /// The desk stops listening while one of these is open.
    @Published private(set) var sheet: Sheet?
    private var lastQuestion: (text: String, mode: AnswerMode)?
    @Published var isMuted: Bool = false
    /// True while the conversation session is open (after "Hey Mac" / follow-ups).
    @Published var isSessionActive: Bool = false

    @Published private(set) var showsCancellation = false
    private var lastTap: ContinuousClock.Instant?
    private var noticeTask: Task<Void, Never>?

    // Services
    let speechRecognizer = SpeechRecognizer()
    let speechSynthesizer: SpeechSynthesizer
    let settings: AppSettings
    let link: PeerLink
    private let abilities: Abilities
    private var conversation = Conversation()
    private let timers: NamedTimers
    private let alarms: Alarms
    @Published private(set) var alarmItems: [WakeAlarm] = []
    func deleteAlarm(_ alarm: WakeAlarm) { alarms.delete(alarm) }
    private var ringing: Task<Void, Never>?
    private var ringsUntil = Date.distantPast
    /// Stays on screen until the next conversation.
    private(set) var missedAlarm: String?
    @Published private(set) var countdowns: [String: Date] = [:]
    @Published private(set) var finished: [NamedTimers.Finished] = []
    private let chime = TimerChime()
    private var expiry: Task<Void, Never>?
    private var foreground = true

    private func watchTimers() {
        timers.changed = { [weak self] dates in self?.scheduleExpiry(dates) }
        alarms.changed = { [weak self] in if let self { self.alarmItems = self.alarms.items; self.scheduleExpiry(self.timers.deadlines) } }
        alarms.realign()
        alarmItems = alarms.items
        for name in [Notification.Name.NSSystemClockDidChange, .NSSystemTimeZoneDidChange] {
            NotificationCenter.default.publisher(for: name).receive(on: RunLoop.main).sink { [weak self] _ in self?.alarms.realign() }.store(in: &cancellables)
        }
        scheduleExpiry(timers.deadlines)
    }

    private func scheduleExpiry(_ dates: [String: Date]) {
        countdowns = dates
        expiry?.cancel()
        guard let next = (Array(dates.values) + [alarms.next].compactMap { $0 }).min() else { return }
        expiry = Task { [weak self] in
            // In steps, because someone may set the iPhone's clock.
            while !Task.isCancelled, next.timeIntervalSinceNow > 0 { try? await Task.sleep(for: .seconds(min(120, max(0.01, next.timeIntervalSinceNow)))) }
            guard !Task.isCancelled else { return }
            self?.checkTimers()
        }
    }

    func timerVisibility(_ visible: Bool) {
        foreground = visible
        if visible {
            alarms.realign()
            checkTimers()
            Task { await alarms.reschedule() }
            scheduleExpiry(timers.deadlines)
            if !finished.isEmpty { ring() }
        } else {
            chime.stop()
        }
    }

    private func checkTimers() {
        guard foreground else { return }
        let (ringing, missed) = alarms.collectDue()
        if let missed = missed.last { missedAlarm = "I wasn't open for your \(Abilities.clock(missed.next)) alarm."; error = missedAlarm }
        let due = timers.collectFinished() + ringing.map { NamedTimers.Finished(name: "It's \(Abilities.clock($0.next))", seconds: 0, date: $0.next, isAlarm: true) }
        guard !due.isEmpty else { return }
        finished.append(contentsOf: due)
        ringsUntil = Date().addingTimeInterval(20 * 60)
        #if DEBUG
        if Launch.has("impatient") { ringsUntil = Date().addingTimeInterval(6) }
        #endif
        // Hours-old timers from a closed app would only confuse the other phone.
        for timer in due where !timer.isAlarm && timer.date.timeIntervalSinceNow > -120 && link.isPaired {
            Task { await link.send(.item(DeskItem(kind: .timer, title: timer.name == "timer" ? "Timer finished" : "\(timer.name.capitalized) timer finished", text: "", links: [], date: timer.date))) }
        }
        cancelSessionTimeout()
        invalidateTurn()
        bargeInEnabledAt = nil
        speechSynthesizer.stop()
        isProcessingUtterance = false
        transcript = ""
        response = ""
        error = nil
        show(.smile)
        state = isMuted || sheet != nil ? .idle : .wakeListening
        if !isMuted && sheet == nil {
            Task { await resumeListeningAfterIgnoredSpeech() }
        }
        ring()
    }

    /// Keeps going if the microphone or a call cuts it off. Gives up after twenty minutes, in case nobody is home.
    private func ring() {
        ringing?.cancel()
        ringing = Task { [weak self] in
            while !Task.isCancelled, let self, self.foreground, !self.finished.isEmpty {
                guard self.ringsUntil > Date() else {
                    self.chime.stop()
                    // Or the desk would wait for “stop” all day, bright and deaf.
                    self.missedAlarm = "I rang for 20 minutes and then stopped."
                    self.finished = []
                    // Nobody is here to talk to. Without this the next voice in the room would count as an answer.
                    self.endSession()
                    self.error = self.missedAlarm
                    return
                }
                self.chime.start()
                try? await Task.sleep(for: .seconds(4))
            }
        }
    }

    func answerTimer(repeatTimer: Bool) async {
        guard !finished.isEmpty else { return }
        let item = finished.removeFirst()
        transcript = ""
        if finished.isEmpty { chime.stop() }
        if item.isAlarm {
            if repeatTimer { await alarms.snooze() }
        } else if repeatTimer {
            let reply = await timers.apply(.start(item.name, item.seconds))
            if timers.deadlines[item.name] == nil {
                error = reply
            }
        }
        if finished.isEmpty {
            if isSessionActive && !isMuted {
                state = .listening
                scheduleSessionTimeout()
            }
        }
        // The next alarm may still be ringing, and “stop” should work for it too.
        if sheet == nil { await resumeListeningAfterIgnoredSpeech() }
    }

    private let phone: PhoneDelivery
    /// Rebuilt for each question, so a new key or withdrawn consent counts at once.
    private var brain: (any Brain)? {
        #if DEBUG
        if scenario != nil { return testBrain }
        #endif
        return try? settings.makeBrain()
    }

    @Published private(set) var expression = FaceExpression.smile
    private func show(_ face: FaceExpression) { if expression != face { expression = face } }

    private var cancellables = Set<AnyCancellable>()
    private var isProcessingUtterance = false
    // A reply can arrive after a quick mute/unmute, even when the mic is back on.
    private var turnGeneration = 0
    private var turn: BrainTurn?
    private var sessionTimeoutTask: Task<Void, Never>?
    private var didReactToWakeWord = false
    /// Ignore barge-in until TTS has been going for a moment (avoids echo false-triggers).
    private var bargeInEnabledAt: Date?

    /// How long the session stays open for follow-ups without saying "Hey Mac" again.
    private let sessionTimeout: TimeInterval = 45
    private let wakeWordPattern = #"\bhey[\s,\-]*mac\b"#
    private let bargeInGracePeriod: TimeInterval = 0.6

    #if DEBUG
    private let scenario = Launch.scenario
    /// Sentences to hear one by one, for tests on simulators without a microphone.
    private var script = (Launch.environment["HEYMAC_SAY"] ?? "").split(separator: "|").map(String.init)
    private let isScripted = Launch.environment["HEYMAC_SAY"] != nil
    private var testBrain: (any Brain)?
    private var didLaunchScenario = false
    private var serviceFixture: ServiceFixture?
    @Published private(set) var uiTestProgress = "pending"
    private let localFixtures = [
        "overlap": "Set a pasta timer for ten minutes",
        "alarm": "Set a tea timer for five seconds",
        "alarmVoice": "Set a tea timer for five seconds",
        "timerEcho": "Could you set me a ten-minute pasta timer?",
        "capabilities": "What are you able to do?",
        "mapCity": "Look up restaurants in Helsinki",
        "mapEmpty": "Look up restaurants in Helsinki",
        "mapFailure": "Look up restaurants in Helsinki",
        "mapNearby": "Find a hardware store near me"
    ]
    var isUITestFlow: Bool { isScripted || ["alarmVoice", "overlap", "mapNearby", "timerEcho", "flow", "local", "cloud", "voiceCancel", "mentionIdle"].contains(scenario ?? "")
        || serviceFixture != nil }

    // Advance on demand so UI assertions never race a timer, microphone or network.
    func advanceUITest() async {
        if isScripted {
            if !script.isEmpty { await handleCompletedUtterance(script.removeFirst()) }
            return
        }
        if scenario == "overlap" {
            await finishTurn(resumeListening: true)
            if uiTestProgress == "pending" {
                await handleCompletedUtterance("Start a tea timer for six minutes")
                uiTestProgress = "two"
            } else {
                expireSession()
            }
            return
        }
        if scenario == "alarmVoice" {
            await handleCompletedUtterance(uiTestProgress == "pending" ? "Repeat" : "Thanks")
            uiTestProgress = "repeated"
            return
        }
        if scenario == "timerEcho" {
            if uiTestProgress == "pending" {
                handlePartialTranscript("Pasta has ten minutes left")
                await handleCompletedUtterance("Pasta has ten minutes left")
                uiTestProgress = "echo"
            } else {
                await finishTurn(resumeListening: true)
                await handleCompletedUtterance("How long is left on pasta?")
            }
            return
        }
        if scenario == "mapNearby" {
            await finishTurn(resumeListening: true)
            await handleCompletedUtterance("Helsinki")
            return
        }
        if let serviceFixture {
            if scenario == "delivery", state == .speaking {
                await finishTurn(resumeListening: true)
                await handleCompletedUtterance(response.contains("on its way") ? "Send me that" : "Send me both")
                return
            }
            if ["products", "deeper", "assisted", "adviceError"].contains(scenario ?? ""), state == .speaking {
                await finishTurn(resumeListening: true)
                if response == "Beta lasts longer." {
                    expireSession()
                    await handleCompletedUtterance("Hey Mac, which one?")
                } else {
                    await handleCompletedUtterance("What about the second one?")
                }
                return
            }
            await serviceFixture.release()
            if scenario == "offline", !isMuted, state == .listening {
                await handleCompletedUtterance("Try again")
            }
            return
        }
        guard scenario != nil, !isMuted else { return }
        switch state {
        case .idle: break
        case .wakeListening:
            await handleCompletedUtterance("Hey Mac")
        case .listening where scenario == "voiceCancel":
            let phrase = Launch.environment["HEYMAC_TEST_COMMAND"] ?? "Hey Mac, GO back to idling!"
            await handleCompletedUtterance(phrase)
        case .listening where scenario == "mentionIdle":
            await handleCompletedUtterance("When will the engine go back to idle?")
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
            await processResponse(answer)
        case .speaking where scenario == "local" || scenario == "cloud":
            if uiTestProgress == "pending" {
                handlePartialTranscript("sunny in Helsinki")
                uiTestProgress = "echo"
            } else {
                handlePartialTranscript("What about tomorrow?")
                await handleCompletedUtterance("What about tomorrow?")
                uiTestProgress = "interrupt"
            }
        case .speaking:
            await finishTurn(resumeListening: true)
        case .listening:
            expireSession()
        }
    }

    private func startScenario(_ name: String) async {
        if name == "denied" {
            error = "I can't hear you. Microphone access is off."
            action = .systemSettings
            return
        }
        state = .wakeListening
        guard !didLaunchScenario else { return }
        didLaunchScenario = true
        if let command = localFixtures[name] {
            await handleCompletedUtterance("Hey Mac, " + command)
            return
        }
        if ["stage", "offline", "partial", "late", "empty", "places", "products", "badPage", "delivery", "deeper", "assisted", "adviceError"].contains(name) {
            let fixture = ServiceFixture(name: name)
            serviceFixture = fixture
            testBrain = ClaudeBrain(client: ClaudeAPIClient(fixture: fixture), search: WebSearchService(fixture: fixture))
            if name == "places" {
                await handleCompletedUtterance("Hey Mac, find hardware in Helsinki and send me directions")
                return
            }
            let question = ["products", "badPage", "delivery", "deeper", "assisted", "adviceError"].contains(name) ? "Compare keyboards" : "What is the weather?"
            let prefix = name == "deeper" ? "Think harder, " : (["assisted", "adviceError"].contains(name) ? "Consult an advisor, " : "")
            await handleCompletedUtterance("Hey Mac, " + prefix + question + (name == "delivery" ? " and send me both" : ""))
            return
        }
        if name == "timers" || name == "missing" {
            await handleCompletedUtterance(name == "timers" ? "Hey Mac, set a pasta timer for nine minutes" : "Hey Mac, tell me a joke")
            return
        }
        if name == "meter" || name == "fallback" {
            for _ in 0..<4 { await advanceUITest() }
            speechSynthesizer.speak("Sunny in Helsinki. The afternoon will stay clear and warm.")
            return
        }
        if name == "ambient" {
            handlePartialTranscript("Hey Mac")
            await handleCompletedUtterance("Hey Mackenzie, what time is it?")
            return
        }
        if name == "combined" {
            await handleCompletedUtterance("Private conversation. HEY, MAC! What time is it?")
            return
        }
        let steps = ["voiceCancel": 1, "mentionIdle": 1, "wake": 1, "question": 2, "search": 3, "reply": 4, "long": 4, "local": 4, "cloud": 4]
        for _ in 0..<(steps[name] ?? 0) { await advanceUITest() }
    }
    #endif

    init(settings: AppSettings, link: PeerLink, abilities: Abilities) {
        self.abilities = abilities
        self.settings = settings
        self.link = link
        speechSynthesizer = SpeechSynthesizer(settings: settings)
        #if DEBUG
        if let scenario = Launch.scenario {
            phone = PhoneDelivery(senders: [MockPhone()])
            alarms = Alarms(defaults: nil, alerts: SilentAlarmAlerts())
            timers = NamedTimers(defaults: nil, alerts: SilentTimerAlerts(allowed: scenario != "timers"))
            watchTimers()
            return
        }
        phone = PhoneDelivery(senders: [PairedPhone(link: link), PushoverPhone()])
        #else
        phone = PhoneDelivery(senders: [PairedPhone(link: link)])
        #endif
        timers = NamedTimers(defaults: settings.defaults, alerts: TimerNotifications())
        #if DEBUG
        alarms = Alarms(defaults: settings.defaults, alerts: Launch.has("brain") ? SilentAlarmAlerts() : AlarmNotifications())
        #else
        alarms = Alarms(defaults: settings.defaults, alerts: AlarmNotifications())
        #endif
        watchTimers()
        setupBindings()
        abilities.timers = { [weak self] in
            guard let next = self?.countdowns.min(by: { $0.value < $1.value }) else { return nil }
            let minutes = max(1, Int((next.value.timeIntervalSinceNow / 60).rounded()))
            return "\(next.key == "timer" ? "Your timer" : next.key.capitalized) has \(minutes) \(minutes == 1 ? "minute" : "minutes") left."
        }
        abilities.shortcutFailed = { [weak self] in Task { @MainActor in
            // Listening starts again on the way back and clears older messages.
            try? await Task.sleep(for: .seconds(1))
            guard let self, !self.isProcessingUtterance, !self.isShutDown else { return }
            self.error = "That shortcut didn't run. Check its name in Shortcuts."
        } }
        speechRecognizer.willStart = { [weak self] in
            // A “Hey Mac” cut off by a call leaves no wide eyes behind.
            guard let self, !self.isSessionActive, !self.isProcessingUtterance, self.expression == .listening else { return }
            self.didReactToWakeWord = false
            self.show(.smile)
        }
    }

    private var hearingTrouble: String?

    /// Back from another app, a call or a locked screen.
    func visibility(_ phase: ScenePhase) {
        // A system alert or Control Center on top must not silence an alarm.
        timerVisibility(phase != .background)
        if phase == .active { speechRecognizer.isSuspended = false }
        guard !isMuted, sheet == nil, !isShutDown else { return }
        #if DEBUG
        if scenario != nil || isScripted { return }
        #endif
        switch phase {
        case .background: speechRecognizer.suspend()
        case .active where MicrophoneAccess.current == .granted:
            // Access may have been turned on in Settings meanwhile.
            if action == .systemSettings || action == .askMicrophone { error = nil; action = nil }
            if speechRecognizer.isListening || isProcessingUtterance { break }
            Task { await startContinuousListening() }
        default: break
        }
    }

    private func setupBindings() {
        speechRecognizer.$transcript
            .sink { [weak self] text in
                guard let self else { return }
                self.handlePartialTranscript(text)
                self.updateDisplayedTranscript(text)
            }
            .store(in: &cancellables)

        speechRecognizer.utteranceCompleted
            .sink { [weak self] utterance in
                guard let self else { return }
                let capture = self.speechRecognizer.generation
                Task { @MainActor in
                    guard capture == self.speechRecognizer.generation else { return }
                    await self.handleCompletedUtterance(utterance)
                }
            }
            .store(in: &cancellables)

        speechRecognizer.$error
            .removeDuplicates()
            .sink { [weak self] message in
                guard let self, !self.isMuted else { return }
                guard let message else {
                    // It hears again.
                    if let trouble = self.hearingTrouble, self.error == trouble {
                        self.error = nil
                        if self.state == .idle, self.sheet == nil { self.state = .wakeListening }
                    }
                    self.hearingTrouble = nil
                    return
                }
                self.hearingTrouble = message
                self.error = message
                if !self.isProcessingUtterance {
                    self.endSession()
                    self.show(.smile)
                    self.state = .idle
                }
            }
            .store(in: &cancellables)
    }

    /// What the assistant is busy with, in words.
    var activity: String? {
        guard error == nil, approval == nil, finished.isEmpty else { return nil }
        switch state {
        case .listening: return isSessionActive ? "Listening…" : nil
        case .processing: return response.isEmpty ? "Thinking…" : nil
        case .searching: return "Searching…"
        default: return nil
        }
    }

    var isAwaitingCommand: Bool { isSessionActive && state == .listening }

    /// Start always-on listening (call on appear).
    func startContinuousListening() async {
        #if DEBUG
        if let scenario {
            await startScenario(scenario)
            return
        }
        #endif
        guard !isShutDown, sheet == nil else { return }
        #if DEBUG
        if isScripted { state = .wakeListening; return }
        #endif
        let generation = turnGeneration
        // Setup explained both prompts. Someone who skipped it there gets asked by a tap on the face.
        let access = MicrophoneAccess.current
        guard generation == turnGeneration, !speechRecognizer.isListening, !isProcessingUtterance else { return }
        guard access == .granted else {
            state = .idle
            error = switch access {
            case .unasked: "I can't hear you yet. iOS will ask for the microphone and speech recognition."
            case .noSpeech: "I can't understand you. Speech recognition is off."
            default: "I can't hear you. Microphone access is off."
            }
            action = access == .unasked ? .askMicrophone : .systemSettings
            return
        }

        guard !isMuted else {
            state = .idle
            return
        }

        state = isSessionActive ? .listening : .wakeListening
        error = missedAlarm
        speechRecognizer.startListening()
    }

    func handleTap(onFace: Bool) async {
        guard finished.isEmpty, !isMuted, !isProcessingUtterance, sheet == nil else { return }
        guard onFace || isAwaitingCommand else { return }
        let now = ContinuousClock.now
        if let lastTap, now - lastTap < .milliseconds(300) { return }
        lastTap = now
        if isAwaitingCommand {
            await cancelListening()
            return
        }
        if state == .idle { await startContinuousListening() }
        guard !isMuted, state == .wakeListening || state == .listening else { return }
        // Discard any ambient speech already buffered before the tap.
        #if DEBUG
        let liveCapture = scenario == nil && !isScripted
        #else
        let liveCapture = true
        #endif
        if liveCapture && (!speechRecognizer.isListening || !speechRecognizer.transcript.isEmpty) {
            speechRecognizer.pauseListening()
            await resumeListeningAfterIgnoredSpeech()
            guard !isMuted, speechRecognizer.isListening else { return }
        }
        transcript = ""
        response = ""
        activateSession()
    }

    // MARK: - Settings and buttons

    func open(_ sheet: Sheet) {
        invalidateTurn()
        endSession()
        dismissCancellation()
        speechSynthesizer.stop()
        speechRecognizer.stopListening()
        bargeInEnabledAt = nil
        isProcessingUtterance = false
        transcript = ""
        response = ""
        error = nil
        action = nil
        state = .idle
        show(.smile)
        self.sheet = sheet
    }

    func closeSheet() async {
        guard sheet != nil else { return }
        sheet = nil
        if !isMuted { await startContinuousListening() }
    }

    func perform(_ action: Action) async {
        switch action {
        case .retry: await retry()
        case .setUpClaude, .updateKey: open(.claude)
        case .pair: open(.pairing)
        case .askMicrophone:
            _ = await MicrophoneAccess.ask()
            error = nil
            self.action = nil
            await startContinuousListening()
        case .useArea: await handleCompletedUtterance("Use my area")
        case .addCredit, .systemSettings: break // The view opens these outside the app.
        }
    }

    func cancelTimer(_ name: String) async { _ = await timers.apply(.cancel(name)) }

    /// Leaves nothing running when the desk view goes away.
    func shutDown() {
        invalidateTurn()
        endSession()
        expiry?.cancel()
        noticeTask?.cancel()
        ringing?.cancel()
        chime.stop()
        speechSynthesizer.stop()
        speechRecognizer.stopListening()
        state = .idle
        isShutDown = true
    }
    private var isShutDown = false

    /// Mute / unmute the microphone
    func toggleMute() async {
        isMuted.toggle()

        if isMuted {
            dismissCancellation()
            endSession()
            transcript = ""
            response = ""
            invalidateTurn()
            error = nil
            isProcessingUtterance = false
            bargeInEnabledAt = nil
            speechSynthesizer.stop()
            speechRecognizer.stopListening()
            show(.smile)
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
            // “Stop” over “Running lights” means don't.
            if DeskCommand.isNo(stripWakeWord(from: trimmed).1) { abilities.pending = nil }
            interruptSpeaking()
            return
        }

        guard !isProcessingUtterance else { return }
        // Partial hypotheses can change from “Hey Mac” to “Hey Mackenzie”.
        // Only a completed wake phrase may authorize sending a question.
        guard !isSessionActive else { return }
        let wake = containsWakeWord(trimmed)
        if wake != didReactToWakeWord {
            didReactToWakeWord = wake
            show(wake ? .listening : .smile)
        }
    }

    private func shouldAcceptBargeIn(_ text: String) -> Bool {
        guard let enabledAt = bargeInEnabledAt, Date() >= enabledAt else { return false }
        let words = text.lowercased().split { !$0.isLetter && !$0.isNumber }
        let spoken = Weather.Report.aloud(response).lowercased().split { !$0.isLetter && !$0.isNumber }
        guard !words.isEmpty, !spoken.contains(words) else { return false }
        return words.count >= 2 || text.count >= 6 || words == ["stop"]
    }

    private func interruptSpeaking() {
        openPending()
        // Invalidate the suspended playback continuation before accepting a new turn.
        invalidateTurn()
        bargeInEnabledAt = nil
        speechSynthesizer.stop()
        isProcessingUtterance = false
        state = .listening
        response = ""
        activateSession()
    }

    /// Handle a finished spoken sentence
    private func handleCompletedUtterance(_ utterance: String) async {
        guard !isMuted else { return }

        if !finished.isEmpty {
            let (_, phrase) = stripWakeWord(from: utterance)
            if let action = AlarmAction(phrase) {
                await answerTimer(repeatTimer: action == .restart)
            } else {
                await resumeListeningAfterIgnoredSpeech()
            }
            return
        }

        if approval != nil {
            let (_, phrase) = stripWakeWord(from: utterance)
            if DeskCommand.isNo(phrase) { decide(false) } else { await resumeListeningAfterIgnoredSpeech() }
            return
        }

        // A finalized echo closes the recognizer. Keep local interruption available.
        if state == .speaking, bargeInEnabledAt != nil {
            await resumeListeningAfterIgnoredSpeech()
            return
        }

        guard !isProcessingUtterance else { return }

        let userMessage = utterance.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !userMessage.isEmpty else { return }

        let (hasWake, command) = stripWakeWord(from: userMessage)

        if hasWake {
            activateSession()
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
        } else if isSessionActive {
            messageToSend = userMessage
        } else {
            didReactToWakeWord = false
            show(.smile)
            await resumeListeningAfterIgnoredSpeech()
            return
        }

        guard !messageToSend.isEmpty else { return }
        abilities.pending = nil

        if Self.isCancelCommand(messageToSend) {
            await cancelListening()
            return
        }

        // A thank you ends the conversation. No reply needed, a wink will do.
        if Persona.isFarewell(messageToSend) {
            let generation = turnGeneration
            speechRecognizer.pauseListening()
            expireSession()
            show(.wink)
            AccessibilityNotification.Announcement("Chat ended").post()
            await resumeListeningAfterIgnoredSpeech()
            try? await Task.sleep(for: .seconds(1))
            if generation == turnGeneration, expression == .wink { show(.smile) }
            return
        }

        switch DeskCommand(messageToSend) {
        case .mute: await toggleMute(); return
        case .settings: open(.settings); return
        case .pair: open(.pairing); return
        case nil: break
        }

        cancelSessionTimeout()
        isProcessingUtterance = true
        speechRecognizer.pauseListening()

        error = nil
        action = nil
        state = .processing
        transcript = messageToSend
        response = ""
        show(.questioning)

        #if DEBUG
        if scenario != nil && serviceFixture == nil && scenario != "timers" && scenario != "missing" && localFixtures[scenario ?? ""] == nil { return }
        #endif
        var request = AnswerMode.parse(messageToSend)
        // Only the latest change can be taken back, so anything else said meanwhile ends that.
        let last = takeLastChange()
        if let correction = Correction(messageToSend) {
            switch correction {
            case .undo, .wrong:
                // Without a change to take back it is about the answer, and that is for the brain.
                if last == nil, correction == .wrong { break }
                let generation = turnGeneration
                if let last { await last.undo() }
                abilities.keepsakes.edit = nil
                if generation == turnGeneration { await processResponse(last == nil ? "Nothing I can undo." : "Okay, undone.", timer: true) }
                return
            case .replace(let words, let isExplicit):
                if let last, let right = last.corrected(words, isExplicit: isExplicit) {
                    let generation = turnGeneration
                    await last.undo()
                    abilities.keepsakes.edit = nil
                    guard generation == turnGeneration else { return }
                    request = AnswerMode.parse(right)
                }
            }
        }
        if let command = AlarmCommand(request.question) {
            let generation = turnGeneration
            let before = alarms.items
            let reply = await alarms.apply(command)
            let after = alarms.items
            let added = after.filter { alarm in !before.contains { $0.id == alarm.id } }, removed = before.filter { alarm in !after.contains { $0.id == alarm.id } }
            if !added.isEmpty || !removed.isEmpty {
                lastChange = LastChange(kind: added.first.map { .alarm($0) } ?? .other) { [weak self] in await self?.alarms.undo(added: added, removed: removed) }
            }
            if generation == turnGeneration { await processResponse(reply, timer: true) }
            return
        }
        if let command = TimerCommand(request.question), !command.isStray(request.question, timers.deadlines) {
            let generation = turnGeneration
            checkTimers()
            guard generation == turnGeneration else { return }
            let before = timers.deadlines
            let reply = await timers.apply(command)
            noteTimer(command, before)
            if generation == turnGeneration { await processResponse(reply, timer: true) }
            return
        }
        #if DEBUG
        let isPlain = scenario == nil
        #else
        let isPlain = true
        #endif
        if isPlain, request.mode == .standard, pendingPlace == nil, let command = AbilityCommand(request.question) {
            await use(command, messageToSend)
            return
        }
        await route(request.question, mode: request.mode)
    }

    private var lastChange: LastChange?

    private func takeLastChange() -> LastChange? {
        defer { lastChange = nil; abilities.keepsakes.edit = nil }
        if let edit = abilities.keepsakes.edit, edit.date.timeIntervalSinceNow > -90 {
            return LastChange(kind: edit.off.isEmpty ? edit.list.map { .list($0) } ?? .other : .other) { [abilities] in abilities.keepsakes.undo(edit) }
        }
        return lastChange?.isFresh == true ? lastChange : nil
    }

    private func noteTimer(_ command: TimerCommand, _ before: [String: Date]) {
        switch command {
        case .start(let name, _) where before[name] == nil && timers.deadlines[name] != nil:
            lastChange = LastChange(kind: .timer(name)) { [weak self] in _ = await self?.timers.apply(.cancel(name)) }
        case .cancel(let name), .extend(let name, _):
            guard let old = before[name], timers.deadlines[name] != old else { return }
            lastChange = LastChange(kind: .other) { [weak self] in
                guard let self else { return }
                if timers.deadlines[name] != nil { _ = await timers.apply(.cancel(name)) }
                let left = Int(old.timeIntervalSinceNow.rounded())
                if left > 0 { _ = await timers.apply(.start(name, left)) }
            }
        default: break
        }
    }

    /// Answers from this iPhone, without a brain.
    private func use(_ command: AbilityCommand, _ question: String) async {
        let generation = turnGeneration
        let gate = Gate()
        turn = BrainTurn(events: AsyncThrowingStream { $0.finish() }, cancel: { Task { await gate.close() } },
                         decide: { id, allow in Task { await gate.open(id, allow) } })
        let reply = await abilities.perform(command) { [weak self] request in
            guard let self, generation == self.turnGeneration else { return false }
            await self.askApproval(request, generation: generation)
            return await gate.wait(request.id)
        }
        guard generation == turnGeneration else { return }
        turn = nil
        clearApproval()
        // Follow-ups may need to know what was asked. What was read here stays here.
        conversation.record(question, reply: "(Answered on this iPhone.)", result: nil)
        // Calendar and reminders aren't sent to a cloud voice either.
        await processResponse(reply, local: command.readsAgenda)
    }

    private var areaLookup: AreaLookup?
    private var pendingPlace: String?
    /// The user tapped the button that explains the location prompt.
    private var approvedArea = false
    private var lastPlace: String?
    private var capabilities: AssistantCapabilities {
        let brain = brain
        return AssistantCapabilities(webSearch: brain?.canSearch == true, delivery: phone.isReady, reasoning: brain != nil)
    }

    private func route(_ question: String, mode: AnswerMode) async {
        let generation = turnGeneration
        if let answer = capabilities.answer(question) {
            await processResponse(answer)
            return
        }
        if let prefix = question.range(of: #"(?i)^set (?:my |the )?desk (?:location|area) to "#, options: .regularExpression) {
            let area = question[prefix.upperBound...].trimmingCharacters(in: .punctuationCharacters.union(.whitespaces))
            guard !area.isEmpty, area.count <= 80 else {
                await processResponse("Please give a town or neighborhood.")
                return
            }
            settings.deskArea = area
            await processResponse("Desk area saved.")
            return
        }
        if question.lowercased().hasPrefix("forget my desk location") {
            settings.deskArea = nil
            await processResponse("Desk area cleared.")
            return
        }
        if question == "Use my area", let base = pendingPlace {
            approvedArea = true
            pendingPlace = nil
            await route(base + " near me", mode: mode)
            return
        }
        var query = question
        let follow = question.replacingOccurrences(of: #"(?i)^(actually,? )?(in |near )?"#, with: "", options: .regularExpression)
        if let pendingPlace, PlaceQuery(question) == nil, PhoneRequest(question) == nil {
            query = pendingPlace + " in " + follow
        } else if let lastPlace, question.range(of: #"(?i)^(actually,? )?(in|near) "#, options: .regularExpression) != nil {
            query = lastPlace + " in " + follow
        }
        pendingPlace = nil
        let delivery = PhoneRequest(query)
        let wanted = delivery?.question ?? query
        guard let place = PlaceQuery(wanted), delivery == nil || delivery?.question != nil else {
            await ask(query, mode: mode)
            return
        }
        conversation.invalidateSelection()
        lastPlace = place.base
        var desk = settings.deskArea
        var current: String?
        #if DEBUG
        if scenario != nil { desk = nil }
        #endif
        #if DEBUG
        let canLocate = scenario == nil
        #else
        let canLocate = true
        #endif
        if place.wantsNearby && desk == nil && canLocate {
            if CLLocationManager().authorizationStatus == .notDetermined && !approvedArea {
                pendingPlace = place.base
                action = .useArea
                await processResponse("Name a town, or tap Use my area. iOS asks first, and only the neighborhood name is used.")
                return
            }
            approvedArea = false
            let lookup = AreaLookup()
            areaLookup = lookup
            current = await lookup.area()
            guard generation == turnGeneration else { return }
            areaLookup = nil
        }
        guard let resolved = place.resolved(desk: desk, current: current) else {
            pendingPlace = place.base
            await processResponse("Which town or neighborhood should I search?")
            return
        }
        if brain?.canSearch == true {
            await ask(resolved, mode: mode, placeRequest: true, upfront: delivery)
            return
        }
        state = .searching
        do {
            let result: Places?
            #if DEBUG
            if let scenario {
                if scenario == "mapFailure" { throw URLError(.notConnectedToInternet) }
                let expected = scenario == "mapNearby" ? "Find a hardware store in Helsinki" : "Look up restaurants in Helsinki"
                guard resolved == expected else { throw URLError(.badURL) }
                let name = scenario == "mapNearby" ? "Tool House" : "Bistro"
                let address = "Testikatu 2, Helsinki"
                let page = SearchPage(["url": "https://maps.apple.com/?q=test", "title": name, "content": address])!
                result = scenario == "mapEmpty" ? nil : Places(branches: [
                    .init(name: name, address: address, hours: nil, distance: nil, source: page, directions: page.url)
                ])
            } else {
                result = try await PlaceLookup.search(resolved)
            }
            #else
            result = try await PlaceLookup.search(resolved)
            #endif
            guard generation == turnGeneration else { return }
            guard let result else {
                await processResponse("Apple Maps found no matching addresses. Try a different area.")
                return
            }
            var answer = "Apple Maps found " + result.branches.map { $0.name + ", " + $0.address }.joined(separator: ". ") + ". Opening hours unverified."
            if let delivery {
                if let note = PhoneNote(research: .places(result), selection: delivery.selection) {
                    answer += " " + (await phone.send(note))
                } else { answer += " Which branch should I send?" }
            }
            guard generation == turnGeneration else { return }
            await processResponse(answer, question: question, result: .places(result))
        } catch {
            if generation == turnGeneration { await processResponse("I couldn't reach Apple Maps. Please try again later.") }
        }
    }

    /// Ask the brain and speak the reply.
    private func ask(_ utterance: String, mode: AnswerMode, placeRequest: Bool = false, upfront: PhoneRequest? = nil) async {
        let delivery = upfront ?? PhoneRequest(utterance)
        let generation = turnGeneration
        if delivery != nil && !phone.isReady { action = .pair }
        if let delivery, delivery.question == nil {
            guard let comparison = conversation.phoneResult else {
                await processResponse("I need a result with a verified link first.")
                return
            }
            guard let note = PhoneNote(research: comparison, selection: delivery.selection) else {
                if case .places = comparison {
                    await processResponse("I can't verify distance. Which branch should I send by name or number?")
                } else {
                    await processResponse("Which option should I send?")
                }
                return
            }
            let status = await phone.send(note)
            if generation == turnGeneration { await processResponse(status) }
            return
        }
        let message = placeRequest ? utterance : (delivery?.question ?? utterance)
        if mode != .standard && message == AnswerMode.followUp && conversation.messages.isEmpty {
            await processResponse("What question should I reconsider?", local: true)
            return
        }
        lastQuestion = (utterance, mode)
        guard let brain else {
            await fail(.notSetUp)
            return
        }

        response = ""

        if delivery != nil || message.range(of: #"(?i)^(?:please )?(?:compare|find|research|look up|search)\b"#, options: .regularExpression) != nil {
            conversation.invalidateSelection()
        }
        #if DEBUG
        let usable = scenario == nil ? abilities : nil
        #else
        let usable: Abilities? = abilities
        #endif
        let turn = brain.respond(to: BrainRequest(text: message, history: conversation, mode: mode,
                                                  placeRequest: placeRequest, canDeliver: phone.isReady, abilities: usable))
        self.turn = turn
        defer { if generation == turnGeneration { self.turn = nil; clearApproval() } }

        do {
            var received = ""
            for try await event in turn.events {
                #if DEBUG
                if serviceFixture != nil, case .text(let delta) = event { uiTestProgress = delta }
                #endif
                guard generation == turnGeneration else { return }
                switch event {
                case .status(let status):
                    received = ""
                    response = ""
                    if status == .searching { conversation.invalidateSelection() }
                    state = status == .thinking ? .processing : .searching
                    show(.questioning)
                case .text(let text):
                    state = .processing
                    received += text
                    response = ReplyText.clean(received, partial: true)
                case .link: break // Spoken answers carry links in their result.
                case .approval(let request): await askApproval(request, generation: generation)
                case .done(let reply):
                    var answer = reply.text
                    if let delivery {
                        if let result = reply.result, let note = PhoneNote(research: result, selection: delivery.selection) {
                            answer += " " + (await phone.send(note))
                        } else if reply.result != nil {
                            answer += " Which one should I send?"
                        } else { answer += " I couldn't verify the requested links, so I didn't send anything." }
                    }
                    guard generation == turnGeneration else { return }
                    await processResponse(answer, question: message, result: reply.result)
                    return
                }
            }
            // The stream only ends without an answer when the turn was canceled.
            throw CancellationError()
        } catch {
            #if DEBUG
            if scenario == "late", error is CancellationError { uiTestProgress = "cancelled" }
            #endif
            guard generation == turnGeneration else { return }
            conversation.invalidateSelection()
            await fail(error as? BrainError ?? .unverified)
        }
    }

    /// Waiting for a yes or no. Only a touch can allow, a voice in the room can decline.
    @Published private(set) var approval: BrainApproval?

    @Published private(set) var approvalDeadline = Date()
    private var approvalTimeout: Task<Void, Never>?

    func decide(_ allow: Bool) {
        guard let request = approval else { return }
        clearApproval()
        speechSynthesizer.stop()
        speechRecognizer.pauseListening()
        turn?.decide(request.id, allow)
    }

    private func clearApproval() {
        approvalTimeout?.cancel()
        approval = nil
    }

    /// Reads the request aloud, then listens for a “no”.
    private func askApproval(_ request: BrainApproval, generation: Int) async {
        approval = request
        response = ""
        approvalDeadline = Date().addingTimeInterval(60)
        approvalTimeout = Task { [weak self] in
            try? await Task.sleep(for: .seconds(60))
            guard !Task.isCancelled else { return }
            self?.decide(false)
        }
        #if DEBUG
        if scenario != nil { return }
        #endif
        speechRecognizer.pauseListening()
        speechSynthesizer.speak(request.title + " Tap to allow, or say no.") { [weak self] in
            Task { @MainActor in
                guard let self, self.approval == request, generation == self.turnGeneration else { return }
                await self.resumeListeningAfterIgnoredSpeech()
            }
        }
    }

    private func fail(_ problem: BrainError) async {
        response = ""
        error = problem.message
        action = switch problem.fix {
        case .retry: .retry
        case .setUp: .setUpClaude
        case .updateKey: .updateKey
        case .addCredit: .addCredit
        }
        await finishTurn(resumeListening: true)
        // Stays until the next question or the end of the conversation.
        if !isMuted, error != nil { show(.sorry) }
        openPending()
    }

    func retry() async {
        guard let question = lastQuestion, !isProcessingUtterance, !isMuted else { return }
        speechRecognizer.pauseListening()
        activateSession()
        await handleCompletedUtterance((question.mode == .standard ? "" : question.mode == .deeper ? "Think harder, " : "Consult an advisor, ") + question.text)
    }

    /// The conversation state controls the face, even for replies with legacy tags.
    private func processResponse(_ text: String, question: String? = nil, result: Research? = nil, local: Bool = false, timer: Bool = false) async {
        let cleanText = ReplyText.clean(text)
        response = cleanText

        guard !cleanText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            await fail(.unverified)
            return
        }

        show(Persona.isRegret(cleanText) ? .sorry : .smile)
        #if DEBUG
        if case .products(let result) = result, scenario != "delivery" { uiTestProgress = result.phoneSummary }
        #endif
        if let question { conversation.record(question, reply: cleanText, result: result) }
        state = .speaking
        let cloud: Bool
        #if DEBUG
        cloud = scenario.map { $0 == "cloud" } ?? (!local && speechSynthesizer.usesCloudTTS)
        if scenario != nil {
            bargeInEnabledAt = (cloud || timer) ? nil : .distantPast
            return
        }
        #else
        cloud = !local && speechSynthesizer.usesCloudTTS
        #endif
        let generation = turnGeneration
        // Cloud TTS (AVAudioPlayer) fights the recognition audio engine — pause mic
        // while OpenAI speaks. Local AVSpeech can coexist, so keep barge-in there.
        if cloud || timer {
            bargeInEnabledAt = nil
            speechRecognizer.pauseListening()
        } else {
            bargeInEnabledAt = Date().addingTimeInterval(bargeInGracePeriod)
            await resumeListeningAfterIgnoredSpeech()
        }

        guard generation == turnGeneration else { return }
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            speechSynthesizer.speak(cleanText, local: local, timer: timer) {
                continuation.resume()
            }
        }

        guard generation == turnGeneration else { return }
        if timer {
            try? await Task.sleep(for: .milliseconds(260))
            guard generation == turnGeneration else { return }
        }
        if let ttsError = speechSynthesizer.lastError {
            self.error = ttsError
        }

        bargeInEnabledAt = nil

        // Drop any TTS-echo recognition so it can't fire a fake follow-up.
        speechRecognizer.pauseListening()
        await finishTurn(resumeListening: true)
        openPending()
    }

    /// The user already said yes, so it runs even if the answer around it failed or was talked over.
    private func openPending() {
        guard let url = abilities.takePending() else { return }
        #if DEBUG
        if Launch.has("brain") { return }
        #endif
        Task { if await !UIApplication.shared.open(url) { error = "I couldn't open Shortcuts on this iPhone." } }
    }

    private func finishTurn(resumeListening: Bool) async {
        isProcessingUtterance = false
        bargeInEnabledAt = nil

        // Keep session open for follow-ups — no need to say "Hey Mac" again.
        if !isMuted {
            activateSession()
        } else {
            endSession()
            show(.smile)
        }

        if isMuted || !resumeListening {
            state = .idle
            return
        }

        state = .listening
        transcript = ""
        await resumeListeningAfterIgnoredSpeech()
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

        if !isSessionActive {
            transcript = ""
        } else if containsWakeWord(trimmed) {
            let (_, command) = stripWakeWord(from: trimmed)
            transcript = command
        } else {
            transcript = trimmed
        }
    }

    private func activateSession() {
        missedAlarm = nil
        dismissCancellation()
        isSessionActive = true
        didReactToWakeWord = true
        show(.listening)
        if state == .wakeListening || state == .idle {
            state = .listening
        }
        scheduleSessionTimeout()
    }

    private func endSession() {
        cancelSessionTimeout()
        pendingPlace = nil
        lastPlace = nil
        conversation = Conversation()
        isSessionActive = false
        didReactToWakeWord = false
    }

    /// Recognition tears down on each finalized utterance; restart when we aren't processing yet.
    private func resumeListeningAfterIgnoredSpeech() async {
        #if DEBUG
        if scenario != nil || isScripted { return }
        #endif
        guard !isMuted, !isShutDown, sheet == nil else { return }
        speechRecognizer.resumeListening()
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
        guard let match = regex.firstMatch(in: text, range: range),
              let wake = Range(match.range, in: text) else {
            return (false, text)
        }

        // Recognition may have buffered room conversation before the wake phrase.
        var cleaned = String(text[wake.upperBound...])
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
        show(.smile)
        response = ""
        transcript = ""
        error = nil
        action = nil
        if !isMuted { state = .wakeListening }
    }

    private func cancelSessionTimeout() {
        sessionTimeoutTask?.cancel()
        sessionTimeoutTask = nil
    }

    private func invalidateTurn() {
        areaLookup?.finish(nil)
        areaLookup = nil
        turnGeneration += 1
        turn?.cancel()
        turn = nil
        abilities.pending = nil
        clearApproval()
    }

    // Match whole utterances locally so ordinary questions still reach the assistant.
    nonisolated static func isCancelCommand(_ text: String) -> Bool {
        let words = text.lowercased().split { !$0.isLetter && !$0.isNumber }
        switch words.joined(separator: " ") {
        case "idle", "back to idle", "go rest", "go back to idle", "go back to idling",
             "return to idle", "return to standby", "go back to standby",
             "cancel chat", "cancel the chat", "end this chat":
            return true
        default:
            return false
        }
    }

    private func dismissCancellation() {
        noticeTask?.cancel()
        noticeTask = nil
        if showsCancellation { showsCancellation = false }
    }

    private func cancelListening() async {
        guard isAwaitingCommand, !isMuted else { return }
        // Invalidate queued final results and discard audio recorded before the tap.
        speechRecognizer.pauseListening()
        expireSession()
        error = nil
        showsCancellation = true
        noticeTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(2))
            guard !Task.isCancelled else { return }
            self?.showsCancellation = false
        }
        await resumeListeningAfterIgnoredSpeech()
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
