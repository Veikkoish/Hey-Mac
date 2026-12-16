import SwiftUI
import AVFoundation

/// Video player view for displaying facial animations
struct AnimationPlayer: View {
    let videoURL: URL?
    let looping: Bool
    
    init(videoURL: URL?, looping: Bool = true) {
        self.videoURL = videoURL
        self.looping = looping
    }
    
    var body: some View {
        PlayerContainer(videoURL: videoURL, looping: looping)
    }
}

private struct PlayerContainer: UIViewRepresentable {
    let videoURL: URL?
    let looping: Bool
    
    func makeUIView(context: Context) -> PlayerContainerView {
        PlayerContainerView()
    }
    
    func updateUIView(_ uiView: PlayerContainerView, context: Context) {
        uiView.configure(url: videoURL, looping: looping)
    }
    
    static func dismantleUIView(_ uiView: PlayerContainerView, coordinator: ()) {
        uiView.tearDown()
    }
}

final class PlayerContainerView: UIView {
    private var player: AVPlayer?
    private var playerLayer: AVPlayerLayer?
    private var endObserver: NSObjectProtocol?
    private var currentURL: URL?
    private var looping = true
    
    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear
        isUserInteractionEnabled = false
    }
    
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }
    
    override func layoutSubviews() {
        super.layoutSubviews()
        playerLayer?.frame = bounds
    }
    
    func configure(url: URL?, looping: Bool) {
        self.looping = looping
        guard currentURL != url else { return }
        currentURL = url
        tearDown(keepURL: true)
        
        guard let url else { return }
        
        let item = AVPlayerItem(url: url)
        let player = AVPlayer(playerItem: item)
        player.isMuted = true
        
        let layer = AVPlayerLayer(player: player)
        layer.videoGravity = .resizeAspectFill
        layer.frame = bounds
        self.layer.addSublayer(layer)
        
        self.player = player
        self.playerLayer = layer
        
        endObserver = NotificationCenter.default.addObserver(
            forName: .AVPlayerItemDidPlayToEndTime,
            object: item,
            queue: .main
        ) { [weak self] _ in
            guard let self else { return }
            if self.looping {
                self.player?.seek(to: .zero)
                self.player?.play()
            }
        }
        
        player.play()
    }
    
    func tearDown(keepURL: Bool = false) {
        if let endObserver {
            NotificationCenter.default.removeObserver(endObserver)
            self.endObserver = nil
        }
        player?.pause()
        playerLayer?.removeFromSuperlayer()
        player = nil
        playerLayer = nil
        if !keepURL {
            currentURL = nil
        }
    }
    
    deinit {
        tearDown()
    }
}

#Preview {
    AnimationPlayer(videoURL: nil)
        .frame(width: 400, height: 300)
}

/// Only the resting smile moves. The caller swaps in the normal expression
/// renderer as soon as the assistant reacts to a wake word.
struct IdleSmileyFace: View {
    @Environment(\.accessibilityReduceMotion) private var systemReduceMotion
    private var reduceMotion: Bool {
        #if DEBUG
        if let mode = ProcessInfo.processInfo.environment["HEYMAC_UI_TEST"] { return mode == "still" }
        #endif
        return systemReduceMotion
    }
    @Environment(\.scenePhase) private var scenePhase
    @State private var start = Date()

    var body: some View {
        if reduceMotion || scenePhase != .active {
            Image("SmileyFace").resizable().scaledToFit()
        } else {
            TimelineView(.animation(minimumInterval: 1.0 / 30)) { tick in
                let t = max(0, tick.date.timeIntervalSince(start))
                Canvas { context, size in
                    // Match the source artwork's 600-point coordinate system.
                    let scale = min(size.width, size.height) / 600
                    context.scaleBy(x: scale, y: scale)
                    context.translateBy(x: 0, y: 7 * sin(t * 1.36) + 2 * sin(t * 2.1))

                    // Keep the original brows and smile. Draw the eye rings
                    // and highlights independently so the gaze can change.
                    context.drawLayer { layer in
                        var mask = Path(CGRect(x: 0, y: 0, width: 600, height: 600))
                        mask.addRect(CGRect(x: 120, y: 170, width: 360, height: 160))
                        layer.clip(to: mask, style: FillStyle(eoFill: true))
                        layer.draw(Image("SmileyFace"), in: CGRect(x: 0, y: 0, width: 600, height: 600))
                    }

                    let phase = t.truncatingRemainder(dividingBy: 19)
                    let blink = [2.8, 8.1, 8.43, 12.6, 17.4].map { peak in
                        max(0, 1 - abs(phase - peak) / (phase < peak ? 0.09 : 0.14))
                    }.max() ?? 0

                    func glance(_ start: Double, _ end: Double) -> Double {
                        let progress = min(1, max(0, min(phase - start, end - phase) / 0.19))
                        return progress * progress * (3 - 2 * progress)
                    }
                    let right = glance(3.1, 4.7) + glance(13.9, 15.1)
                    let up = glance(9.4, 10.6)
                    for x in [197.0, 395.0] {
                        let height = 132 - 118 * blink
                        var eye = Path(ellipseIn: CGRect(x: x - 53.5, y: 244 - height / 2,
                                                         width: 107, height: height))
                        let opening = max(0, height - 41)
                        if opening > 0 {
                            let center = x + 7 + 7 * right - 12 * up
                            eye.addEllipse(in: CGRect(x: center - 36, y: 244 - opening / 2,
                                                      width: 72, height: opening))
                            let highlight = CGRect(x: center - 36 + 45 * right,
                                                      y: 244 + (9 - 32 * up) * opening / 91,
                                                      width: 24, height: 24 * opening / 91)
                            context.fill(Path(ellipseIn: highlight), with: .color(.white))
                        }
                        context.fill(eye, with: .color(.white), style: FillStyle(eoFill: true))
                    }
                }
            }
            .onAppear { start = Date() }
        }
    }
}
