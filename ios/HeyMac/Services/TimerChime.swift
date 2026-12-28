import AVFoundation

/// Two soft notes, followed by space for a spoken dismissal.
final class TimerChime {
    private var player: AVAudioPlayer?

    func start() {
        guard player?.isPlaying != true else { return }
        #if os(iOS)
        // Without listening, the session would still obey the silent switch.
        let session = AVAudioSession.sharedInstance()
        if session.category != .playAndRecord { try? session.setCategory(.playback) }
        #endif
        let wav = Self.wave
        player = try? AVAudioPlayer(data: wav)
        #if DEBUG
        if ProcessInfo.processInfo.environment["HEYMAC_UI_TEST"] != nil { player?.volume = 0 }
        #endif
        player?.numberOfLoops = -1
        player?.play()
    }

    static let wave: Data = {
        let rate = 22050
        let count = rate * 3
        var wav = Data()
        func append<T: FixedWidthInteger>(_ number: T) {
            var value = number.littleEndian
            withUnsafeBytes(of: &value) { wav.append(contentsOf: $0) }
        }
        wav.append(contentsOf: "RIFF".utf8)
        append(UInt32(36 + count * 2))
        wav.append(contentsOf: "WAVEfmt ".utf8)
        append(UInt32(16))
        append(UInt16(1))
        append(UInt16(1))
        append(UInt32(rate))
        append(UInt32(rate * 2))
        append(UInt16(2))
        append(UInt16(16))
        wav.append(contentsOf: "data".utf8)
        append(UInt32(count * 2))
        for frame in 0..<count {
            let time = Double(frame) / Double(rate)
            var sample = 0.0
            for (offset, frequency) in [(0.0, 659.25), (0.32, 880.0)] where time >= offset {
                let t = time - offset
                sample += min(1, t * 80) * exp(-4 * t) * sin(2 * .pi * frequency * t)
            }
            append(Int16(16000 * sample))
        }
        return wav
    }()

    func stop() {
        player?.stop()
        player = nil
    }
}
