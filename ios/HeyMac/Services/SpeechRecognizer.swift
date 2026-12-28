import Foundation
import Speech
import AVFoundation
import Combine

/// On-device speech recognition using Speech framework
@MainActor
class SpeechRecognizer: ObservableObject {
    @Published var transcript: String = ""
    @Published var isListening: Bool = false
    /// Set only when listening keeps failing. Cleared when it works again.
    @Published private(set) var error: String?

    /// Fired when an utterance is complete (final result or sentence end + silence).
    let utteranceCompleted = PassthroughSubject<String, Never>()

    private var audioEngine: AVAudioEngine?
    private var recognitionRequest: SFSpeechAudioBufferRecognitionRequest?
    private var recognitionTask: SFSpeechRecognitionTask?
    private let speechRecognizer = SFSpeechRecognizer(locale: Locale(identifier: "en-US"))

    private var silenceTask: Task<Void, Never>?
    private var lastTranscript: String = ""
    private var shouldKeepListening = false
    /// Paused for speech or an answer. Whoever paused it resumes it.
    private var isPaused = false
    private var retry = ListeningRetry()
    /// The app is off screen, where it must not listen.
    var isSuspended = false
    /// Called before each new start.
    var willStart: () -> Void = {}
    private var healthTask: Task<Void, Never>?
    private var restartTask: Task<Void, Never>?
    private var observers: [NSObjectProtocol] = []
    // A previous task can still deliver results after a new capture starts.
    private(set) var generation = 0

    /// How long transcript must stay unchanged before treating speech as finished.
    private let silenceTimeout: TimeInterval = 2.0

    init() {
        // The desk listens all day. Calls, Siri, new headphones and a restarted audio
        // system all end a session without a word.
        let center = NotificationCenter.default
        func watch(_ name: Notification.Name, _ act: @escaping @MainActor (SpeechRecognizer, Notification) -> Void) {
            observers.append(center.addObserver(forName: name, object: nil, queue: .main) { [weak self] note in
                MainActor.assumeIsolated { if let self { act(self, note) } }
            })
        }
        watch(AVAudioSession.interruptionNotification) { me, note in
            let began = note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt == AVAudioSession.InterruptionType.began.rawValue
            me.retry = ListeningRetry()
            guard began else { return me.recover() }
            me.tearDownRecognitionSession(resetAudioSession: false)
            // iOS doesn't always say when it is over.
            me.scheduleRestart(after: 20)
        }
        watch(AVAudioSession.mediaServicesWereResetNotification) { me, _ in me.retry = ListeningRetry(); me.recover() }
        watch(.AVAudioEngineConfigurationChange) { me, note in
            if let engine = note.object as? AVAudioEngine, engine === me.audioEngine { me.recover() }
        }
    }

    deinit { observers.forEach(NotificationCenter.default.removeObserver) }

    /// Start continuous listening (restarts after each utterance / timeout).
    func startListening() {
        shouldKeepListening = true
        isPaused = false
        retry = ListeningRetry()
        if error != nil { error = nil }
        attempt()
    }

    /// Starts over if it should be listening. Safe to call at any time.
    func recover() {
        guard shouldKeepListening, !isPaused else { return }
        tearDownRecognitionSession(resetAudioSession: false)
        scheduleRestart()
    }

    /// The app left the screen. iOS stops the microphone anyway.
    func suspend() {
        isSuspended = true
        restartTask?.cancel()
        tearDownRecognitionSession(resetAudioSession: true)
    }

    private func attempt() {
        restartTask?.cancel()
        guard !isSuspended else { return }
        willStart()
        do {
            try beginRecognitionSession()
            guard error != nil else { return }
            // Starting isn't hearing yet.
            let started = generation
            healthTask?.cancel()
            healthTask = Task { [weak self] in
                try? await Task.sleep(for: .seconds(3))
                guard !Task.isCancelled, let self, self.isListening, self.generation == started else { return }
                self.error = nil
            }
        } catch {
            retry.failed()
            if retry.isPersistent { self.error = "I can't hear right now. I'll keep trying." }
            scheduleRestart()
        }
    }

    /// Stop listening entirely
    func stopListening() {
        shouldKeepListening = false
        isPaused = false
        restartTask?.cancel()
        error = nil
        tearDownRecognitionSession(resetAudioSession: true)
    }

    /// Pause without tearing down the "should keep listening" intent (used while speaking).
    func pauseListening() {
        isPaused = true
        restartTask?.cancel()
        tearDownRecognitionSession(resetAudioSession: false)
    }

    /// Resume after a pause.
    func resumeListening() {
        isPaused = false
        shouldKeepListening = true
        guard !isListening else { return }
        attempt()
    }

    // MARK: - Private

    private func beginRecognitionSession() throws {
        guard let speechRecognizer = speechRecognizer, speechRecognizer.isAvailable else {
            throw SpeechError.notAvailable
        }

        tearDownRecognitionSession(resetAudioSession: false)
        transcript = ""
        lastTranscript = ""
        isPaused = false

        let audioSession = AVAudioSession.sharedInstance()
        try audioSession.setCategory(.playAndRecord, mode: .measurement, options: [.duckOthers, .defaultToSpeaker])
        try audioSession.setActive(true, options: .notifyOthersOnDeactivation)

        audioEngine = AVAudioEngine()
        guard let audioEngine = audioEngine else {
            throw SpeechError.audioEngineError
        }

        recognitionRequest = SFSpeechAudioBufferRecognitionRequest()
        guard let recognitionRequest = recognitionRequest else {
            throw SpeechError.requestError
        }

        recognitionRequest.shouldReportPartialResults = true
        #if targetEnvironment(simulator)
        recognitionRequest.requiresOnDeviceRecognition = false
        #else
        recognitionRequest.requiresOnDeviceRecognition = speechRecognizer.supportsOnDeviceRecognition
        #endif

        let capture = generation
        let began = Date()

        recognitionTask = speechRecognizer.recognitionTask(with: recognitionRequest) { [weak self] result, error in
            Task { @MainActor in
                guard let self = self, self.generation == capture else { return }

                if let result = result {
                    let text = result.bestTranscription.formattedString
                    self.transcript = text
                    self.retry = ListeningRetry()
                    if self.error != nil { self.error = nil }
                    self.handleTranscriptUpdate(text, isFinal: result.isFinal)
                }

                // Even a no-speech error ends the current recognition task.
                if self.generation == capture, error != nil || result?.isFinal == true {
                    // Silence ends a session after a while. Ending at once means something is wrong.
                    if result == nil, Date().timeIntervalSince(began) < 2 { self.retry.failed() } else { self.retry = ListeningRetry() }
                    if self.retry.isPersistent { self.error = "I can't hear right now. I'll keep trying." }
                    self.scheduleRestart()
                }
            }
        }

        let inputNode = audioEngine.inputNode
        let recordingFormat = inputNode.outputFormat(forBus: 0)

        guard recordingFormat.sampleRate > 0, recordingFormat.channelCount > 0 else {
            tearDownRecognitionSession(resetAudioSession: true)
            throw SpeechError.audioEngineError
        }
        inputNode.installTap(onBus: 0, bufferSize: 1024, format: recordingFormat) { buffer, _ in
            recognitionRequest.append(buffer)
        }

        audioEngine.prepare()
        do {
            try audioEngine.start()
        } catch {
            tearDownRecognitionSession(resetAudioSession: true)
            throw error
        }

        isListening = true
    }

    private func handleTranscriptUpdate(_ text: String, isFinal: Bool) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }

        if isFinal {
            finalizeUtterance(trimmed)
            return
        }

        guard trimmed != lastTranscript else { return }
        lastTranscript = trimmed
        silenceTask?.cancel()
        // A television never pauses. Don't wait for it all evening.
        // Someone who says the name gets the full time from there.
        let isCalled = trimmed.range(of: #"(?i)\bhey,? mac\b"#, options: .regularExpression) != nil
        if began == nil || (isCalled && !wasCalled) { began = Date() }
        wasCalled = isCalled
        if let began, began.timeIntervalSinceNow < -30 { finalizeUtterance(trimmed); return }
        let delay = endsWithSentencePunctuation(trimmed) ? 0.8 : silenceTimeout
        silenceTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(delay))
            guard !Task.isCancelled else { return }
            self?.finalizeUtterance(trimmed)
        }
    }

    private func endsWithSentencePunctuation(_ text: String) -> Bool {
        guard let last = text.last else { return false }
        return ".?!".contains(last)
    }

    private func finalizeUtterance(_ text: String) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }

        transcript = ""
        lastTranscript = ""

        // Stop this recognition session; the view model pauses for API/TTS
        // and resumes listening when ready for the next sentence.
        isPaused = true
        tearDownRecognitionSession(resetAudioSession: false)
        utteranceCompleted.send(trimmed)
    }

    private func scheduleRestart(after seconds: TimeInterval? = nil) {
        guard shouldKeepListening, !isPaused else { return }
        tearDownRecognitionSession(resetAudioSession: false)
        restartTask?.cancel()
        restartTask = Task { [weak self, delay = seconds ?? retry.delay] in
            try? await Task.sleep(for: .seconds(delay))
            guard !Task.isCancelled, let self, self.shouldKeepListening, !self.isPaused, !self.isListening else { return }
            self.attempt()
        }
    }

    private var began: Date?
    private var wasCalled = false

    private func tearDownRecognitionSession(resetAudioSession: Bool) {
        began = nil
        wasCalled = false
        silenceTask?.cancel()
        silenceTask = nil
        generation += 1
        isListening = false

        if audioEngine?.isRunning == true {
            audioEngine?.stop()
        }
        audioEngine?.inputNode.removeTap(onBus: 0)
        recognitionRequest?.endAudio()
        recognitionTask?.cancel()

        audioEngine = nil
        recognitionRequest = nil
        recognitionTask = nil

        if resetAudioSession {
            try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        }
    }
}

enum SpeechError: Error, LocalizedError {
    case notAvailable
    case audioEngineError
    case requestError

    var errorDescription: String? {
        switch self {
        case .notAvailable: return "Speech recognition not available"
        case .audioEngineError: return "Audio engine error"
        case .requestError: return "Recognition request error"
        }
    }
}
