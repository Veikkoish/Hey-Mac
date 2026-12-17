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

/// Keep the same view identity so a quick reply can reverse a partial transition.
struct ExpressiveFace: View, Animatable {
    @ObservedObject var mouth: SpeechMouth
    var progress: CGFloat
    var idleAmount: CGFloat
    var animatableData: AnimatablePair<CGFloat, CGFloat> {
        get { AnimatablePair(progress, idleAmount) }
        set { (progress, idleAmount) = (newValue.first, newValue.second) }
    }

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
        let opening = reduceMotion || scenePhase != .active ? 0 : mouth.opening
        let still = reduceMotion || scenePhase != .active || progress == 1 || (idleAmount == 0 && progress == 0)
        // Keep a single layer as the dialogue panel closes and idle motion resumes.
        TimelineView(.animation(minimumInterval: 1.0 / 30, paused: still)) { tick in
            let t = max(0, tick.date.timeIntervalSince(start))
            let idle = Double(idleAmount)
            Canvas { context, size in
                if still {
                    let asset = progress >= 0.5 ? "QuestioningFace" : "SmileyFace"
                    context.draw(Image(asset), in: CGRect(origin: .zero, size: size))
                    if opening > 0 {
                        let scale = min(size.width, size.height) / 600
                        context.scaleBy(x: scale, y: scale)
                        drawExpression(in: &context, opening: opening, mouthOnly: true)
                    }
                } else {
                    draw(in: &context, size: size, time: t, idle: idle, opening: opening)
                }
            }
        }
        .onChange(of: idleAmount > 0) { _, isResting in
            if isResting { start = Date() }
        }
    }

    private func draw(in context: inout GraphicsContext, size: CGSize, time t: Double, idle: Double, opening: CGFloat) {
        // Match the source artwork's 600-point coordinate system.
        let scale = min(size.width, size.height) / 600
        context.scaleBy(x: scale, y: scale)
        context.translateBy(x: 0, y: idle * (7 * sin(t * 1.36) + 2 * sin(t * 2.1)))

        // Keep the original brows and smile. Draw the eye rings
        // and highlights independently so the gaze can change.
        if progress > 0 {
            drawExpression(in: &context, opening: opening)
        } else {
            var layer = context
            var mask = Path(CGRect(x: 0, y: 0, width: 600, height: 600))
            mask.addRect(CGRect(x: 120, y: 170, width: 360, height: 160))
            layer.clip(to: mask, style: FillStyle(eoFill: true))
            layer.draw(Image("SmileyFace"), in: CGRect(x: 0, y: 0, width: 600, height: 600))
        }

        let phase = t.truncatingRemainder(dividingBy: 19)
        let blink: Double = [2.8, 8.1, 8.43, 12.6, 17.4].map { peak in
            max(0, 1 - abs(phase - peak) / (phase < peak ? 0.09 : 0.14))
        }.max() ?? 0

        func glance(_ start: Double, _ end: Double) -> Double {
            let progress = min(1, max(0, min(phase - start, end - phase) / 0.19))
            return idle * progress * progress * (3 - 2 * progress)
        }
        let right = glance(3.1, 4.7) + glance(13.9, 15.1)
        let up = glance(9.4, 10.6)
        // Both source images use the same eye centers throughout the transition.
        for x in [197.0, 395.0] {
            let height = 132 - 118 * blink * idle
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

    // Match the generator's tapered quadratic curves with fixed eye spacing.
    private func drawExpression(in context: inout GraphicsContext, opening: CGFloat, mouthOnly: Bool = false) {
        func mix(_ a: CGFloat, _ b: CGFloat) -> CGFloat { a + (b - a) * progress }
        func stroke(_ start: CGPoint, _ control: CGPoint, _ end: CGPoint, width: CGFloat, spread: CGFloat = 0) {
            var outline = Path()
            // Trace one edge of the curve, then the opposite edge in reverse.
            let segments = 40
            let last = 2 * segments + 1
            for step in 0...last {
                let t = CGFloat(min(step, last - step)) / CGFloat(segments)
                let u = 1 - t
                let dx = u * (control.x - start.x) + t * (end.x - control.x)
                let dy = u * (control.y - start.y) + t * (end.y - control.y)
                let radius = width * (0.3 + 2.8 * t * u) / 2
                let offset = (step <= segments ? radius : -radius) / hypot(dx, dy)
                let x = u * u * start.x + 2 * t * u * control.x + t * t * end.x
                // Spread the two edges most at the center, leaving both corners fixed.
                let y = (step <= segments ? -0.4 : 0.6) * spread * 16 * t * t * u * u
                    + u * u * start.y + 2 * t * u * control.y + t * t * end.y
                let point = CGPoint(x: x + dy * offset, y: y - dx * offset)
                if step == 0 { outline.move(to: point) } else { outline.addLine(to: point) }
            }
            outline.closeSubpath()
            context.fill(outline, with: .color(.white))
        }

        if !mouthOnly {
            let left: CGFloat = 173
            let right: CGFloat = 427
            stroke(CGPoint(x: left - 70, y: mix(160, 121)),
                   CGPoint(x: left, y: mix(97, 76)),
                   CGPoint(x: left + 70, y: mix(125, 97)), width: 21)
            stroke(CGPoint(x: right - 70, y: mix(125, 153)),
                   CGPoint(x: right, y: mix(97, 188)),
                   CGPoint(x: right + 70, y: mix(160, 181)), width: 21)
        }
        stroke(CGPoint(x: mix(98, 125), y: mix(366, 377)),
               CGPoint(x: mix(349, 300), y: mix(567, 398)),
               CGPoint(x: mix(502, 475), y: mix(359, 377)), width: 24, spread: 48 * opening)
    }
}
