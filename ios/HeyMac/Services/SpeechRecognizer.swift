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

    private var silenceTask: Task<Void, Never>?
    private var lastTranscript: String = ""
    private var shouldKeepListening = false
    // A previous task can still deliver results after a new capture starts.
    private(set) var generation = 0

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
    func startListening() throws {
        shouldKeepListening = true
        try beginRecognitionSession()
    }

    /// Stop listening entirely
    func stopListening() {
        shouldKeepListening = false
        tearDownRecognitionSession(resetAudioSession: true)
    }

    /// Pause without tearing down the "should keep listening" intent (used while speaking).
    func pauseListening() {
        tearDownRecognitionSession(resetAudioSession: false)
    }

    /// Resume after pause, if continuous mode is still desired.
    func resumeListening() throws {
        guard shouldKeepListening, !isListening else { return }
        try beginRecognitionSession()
    }

    // MARK: - Private

    private func beginRecognitionSession() throws {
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

        let capture = generation

        recognitionTask = speechRecognizer.recognitionTask(with: recognitionRequest) { [weak self] result, error in
            Task { @MainActor in
                guard let self = self, self.generation == capture else { return }

                if let result = result {
                    let text = result.bestTranscription.formattedString
                    self.transcript = text
                    self.handleTranscriptUpdate(text, isFinal: result.isFinal)
                }

                // Even a no-speech error ends the current recognition task.
                if self.generation == capture, error != nil || result?.isFinal == true {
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
        tearDownRecognitionSession(resetAudioSession: false)
        utteranceCompleted.send(trimmed)
    }

    private func scheduleRestart() {
        guard shouldKeepListening else { return }
        tearDownRecognitionSession(resetAudioSession: false)

        let restart = generation
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(1))
            guard self.shouldKeepListening, self.generation == restart else { return }
            do {
                try self.beginRecognitionSession()
            } catch {
                self.error = error.localizedDescription
                self.isListening = false
            }
        }
    }

    private func tearDownRecognitionSession(resetAudioSession: Bool) {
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
