import Foundation
import Speech
import AVFoundation
import Combine

/// On-device speech recognition using Speech framework
@MainActor
class SpeechRecognizer: ObservableObject {
    @Published var transcript: String = ""
    @Published var isListening: Bool = false
    @Published var error: String?

    /// Fired when an utterance is complete (final result or sentence end + silence).
    let utteranceCompleted = PassthroughSubject<String, Never>()

    private var audioEngine: AVAudioEngine?
    private var recognitionRequest: SFSpeechAudioBufferRecognitionRequest?
    private var recognitionTask: SFSpeechRecognitionTask?
    private let speechRecognizer = SFSpeechRecognizer(locale: Locale(identifier: "en-US"))

    private var silenceTimer: Timer?
    private var lastTranscript: String = ""
    private var isRestarting = false
    private var shouldKeepListening = false
    /// Set while tearing down so cancel/error callbacks don't auto-restart.
    private var ignoreRecognitionCallbacks = false

    /// How long transcript must stay unchanged before treating speech as finished.
    private let silenceTimeout: TimeInterval = 2.0

    /// Request authorization for speech recognition
    func requestAuthorization() async -> Bool {
        await withCheckedContinuation { continuation in
            SFSpeechRecognizer.requestAuthorization { status in
                continuation.resume(returning: status == .authorized)
            }
        }
    }

    /// Start continuous listening (restarts after each utterance / timeout).
    func startListening() async throws {
        shouldKeepListening = true
        try await beginRecognitionSession()
    }

    /// Stop listening entirely
    func stopListening() {
        shouldKeepListening = false
        isRestarting = false
        silenceTimer?.invalidate()
        silenceTimer = nil
        tearDownRecognitionSession(resetAudioSession: true)
        isListening = false
    }

    /// Pause without tearing down the "should keep listening" intent (used while speaking).
    func pauseListening() {
        silenceTimer?.invalidate()
        silenceTimer = nil
        tearDownRecognitionSession(resetAudioSession: false)
        isListening = false
    }

    /// Resume after pause, if continuous mode is still desired.
    func resumeListening() async throws {
        guard shouldKeepListening, !isListening else { return }
        try await beginRecognitionSession()
    }

    // MARK: - Private

    private func beginRecognitionSession() async throws {
        guard let speechRecognizer = speechRecognizer, speechRecognizer.isAvailable else {
            error = "Speech recognizer not available"
            throw SpeechError.notAvailable
        }

        tearDownRecognitionSession(resetAudioSession: false)
        transcript = ""
        lastTranscript = ""
        error = nil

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

        ignoreRecognitionCallbacks = false

        recognitionTask = speechRecognizer.recognitionTask(with: recognitionRequest) { [weak self] result, error in
            Task { @MainActor in
                guard let self = self, !self.ignoreRecognitionCallbacks else { return }

                if let result = result {
                    let text = result.bestTranscription.formattedString
                    self.transcript = text
                    self.handleTranscriptUpdate(text, isFinal: result.isFinal)
                }

                if let error = error {
                    // Cancellation / no-speech are expected when we pause or restart.
                    let nsError = error as NSError
                    if nsError.domain == "kAFAssistantErrorDomain" && (nsError.code == 216 || nsError.code == 1110) {
                        return
                    }
                    if self.shouldKeepListening && self.isListening && !self.isRestarting {
                        self.scheduleRestart()
                    } else if !self.shouldKeepListening {
                        self.error = error.localizedDescription
                    }
                }
            }
        }

        let inputNode = audioEngine.inputNode
        let recordingFormat = inputNode.outputFormat(forBus: 0)

        inputNode.installTap(onBus: 0, bufferSize: 1024, format: recordingFormat) { [weak self] buffer, _ in
            self?.recognitionRequest?.append(buffer)
        }

        audioEngine.prepare()
        try audioEngine.start()

        isListening = true
    }

    private func handleTranscriptUpdate(_ text: String, isFinal: Bool) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }

        if isFinal {
            finalizeUtterance(trimmed)
            return
        }

        // Reset silence timer whenever the transcript changes.
        if trimmed != lastTranscript {
            lastTranscript = trimmed
            silenceTimer?.invalidate()
            silenceTimer = Timer.scheduledTimer(withTimeInterval: silenceTimeout, repeats: false) { [weak self] _ in
                Task { @MainActor in
                    guard let self = self else { return }
                    let current = self.transcript.trimmingCharacters(in: .whitespacesAndNewlines)
                    guard !current.isEmpty else { return }
                    // Prefer clear sentence endings; also accept a stable pause with enough content.
                    // Short wake phrases like "Hey Mac" should finalize after silence too.
                    if self.endsWithSentencePunctuation(current)
                        || current.split(separator: " ").count >= 2 {
                        self.finalizeUtterance(current)
                    }
                }
            }
        }

        // Immediate finalize on clear end punctuation once we have a pause-sized chunk.
        if endsWithSentencePunctuation(trimmed), trimmed.split(separator: " ").count >= 2 {
            silenceTimer?.invalidate()
            silenceTimer = Timer.scheduledTimer(withTimeInterval: 0.8, repeats: false) { [weak self] _ in
                Task { @MainActor in
                    guard let self = self else { return }
                    let current = self.transcript.trimmingCharacters(in: .whitespacesAndNewlines)
                    if self.endsWithSentencePunctuation(current) {
                        self.finalizeUtterance(current)
                    }
                }
            }
        }
    }

    private func endsWithSentencePunctuation(_ text: String) -> Bool {
        guard let last = text.last else { return false }
        return ".?!".contains(last)
    }

    private func finalizeUtterance(_ text: String) {
        silenceTimer?.invalidate()
        silenceTimer = nil

        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }

        utteranceCompleted.send(trimmed)
        transcript = ""
        lastTranscript = ""

        // Stop this recognition session; the view model pauses for API/TTS
        // and resumes listening when ready for the next sentence.
        tearDownRecognitionSession(resetAudioSession: false)
        isListening = false
    }

    private func scheduleRestart() {
        guard shouldKeepListening, !isRestarting else { return }
        isRestarting = true
        tearDownRecognitionSession(resetAudioSession: false)

        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 150_000_000)
            self.isRestarting = false
            guard self.shouldKeepListening else { return }
            do {
                try await self.beginRecognitionSession()
            } catch {
                self.error = error.localizedDescription
                self.isListening = false
            }
        }
    }

    private func tearDownRecognitionSession(resetAudioSession: Bool) {
        ignoreRecognitionCallbacks = true
        silenceTimer?.invalidate()
        silenceTimer = nil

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
            try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .default)
            try? AVAudioSession.sharedInstance().setActive(true)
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
