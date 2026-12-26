import SwiftUI

/// Keep the same view identity so a quick reply can reverse a partial transition.
struct ExpressiveFace: View, Animatable {
    @ObservedObject var mouth: SpeechMouth
    var pose: FacePose
    var idleAmount: CGFloat
    var animatableData: AnimatablePair<FacePose, CGFloat> {
        get { AnimatablePair(pose, idleAmount) }
        set { (pose, idleAmount) = (newValue.first, newValue.second) }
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
        let still = reduceMotion || scenePhase != .active || idleAmount == 0
        // The artwork for the two faces it covers, so they look exactly as drawn.
        let asset = pose == .smile ? "SmileyFace" : pose == .questioning ? "QuestioningFace" : nil
        // Keep a single layer as the dialogue panel closes and idle motion resumes.
        TimelineView(IdleSchedule(start: start, paused: still)) { tick in
            let t = max(0, tick.date.timeIntervalSince(start))
            let idle = Double(idleAmount)
            Canvas { context, size in
                if still, let asset {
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
        if pose != .smile {
            drawExpression(in: &context, opening: opening)
        } else {
            var layer = context
            var mask = Path(CGRect(x: 0, y: 0, width: 600, height: 600))
            mask.addRect(CGRect(x: 120, y: 170, width: 360, height: 160))
            layer.clip(to: mask, style: FillStyle(eoFill: true))
            layer.draw(Image("SmileyFace"), in: CGRect(x: 0, y: 0, width: 600, height: 600))
        }

        let phase = t.truncatingRemainder(dividingBy: 19)
        let blink: Double = IdleSchedule.blinks.map { peak in
            max(0, 1 - abs(phase - peak) / (phase < peak ? 0.09 : 0.14))
        }.max() ?? 0

        func glance(_ start: Double, _ end: Double) -> Double {
            let progress = min(1, max(0, min(phase - start, end - phase) / 0.19))
            return idle * progress * progress * (3 - 2 * progress)
        }
        let right = glance(3.1, 4.7) + glance(13.9, 15.1)
        let up = glance(9.4, 10.6)
        // Both source images use the same eye centers throughout the transition.
        for (x, lid) in [(197.0, pose[.leftEye]), (395.0, pose[.rightEye])] {
            // Closing never makes an eye wider, wide eyes grow both ways.
            let wide = max(1, lid)
            let height = 132 * lid - max(0, 132 * lid - 14) * blink * idle
            var eye = Path(ellipseIn: CGRect(x: x - 53.5 * wide, y: 244 - height / 2,
                                             width: 107 * wide, height: height))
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

        func curve(_ first: FacePose.Part, width: CGFloat, spread: CGFloat = 0) {
            stroke(pose.point(first, 0), pose.point(first, 1), pose.point(first, 2), width: width, spread: spread)
        }
        if !mouthOnly {
            curve(.leftBrow, width: 21)
            curve(.rightBrow, width: 21)
        }
        curve(.mouth, width: 24, spread: 48 * opening)
    }
}

/// Where the brows, eyes and mouth are, in the artwork's 600-point square.
/// Poses blend into each other from wherever the face is.
struct FacePose: VectorArithmetic {
    enum Part: Int { case leftBrow = 0, rightBrow = 6, mouth = 12, leftEye = 18, rightEye = 19 }
    private var values: [Double]

    private init(_ values: [Double]) { self.values = values }
    subscript(_ part: Part) -> Double { values[part.rawValue] }
    /// A curve is a start, a control and an end point.
    func point(_ part: Part, _ index: Int) -> CGPoint { CGPoint(x: values[part.rawValue + 2 * index], y: values[part.rawValue + 2 * index + 1]) }

    static let smile = FacePose([103, 160, 173, 97, 243, 125, 357, 125, 427, 97, 497, 160, 98, 366, 349, 567, 502, 359, 1, 1])
    static let questioning = FacePose([103, 121, 173, 76, 243, 97, 357, 153, 427, 188, 497, 181, 125, 377, 300, 398, 475, 377, 1, 1])
    /// Your turn. Wide eyes, brows up, a small mouth.
    static let listening = FacePose([108, 122, 173, 58, 238, 92, 354, 92, 419, 58, 484, 122, 205, 396, 300, 466, 395, 396, 1.12, 1.12])
    /// It didn't work. Not a tragedy.
    static let sorry = FacePose([106, 158, 168, 118, 240, 88, 352, 88, 424, 118, 486, 158, 165, 408, 300, 384, 435, 408, 0.94, 0.94])
    static let wink = FacePose([103, 160, 173, 97, 243, 125, 357, 142, 427, 122, 497, 168, 98, 366, 349, 567, 502, 359, 1, 0.12])

    func blended(with other: FacePose, _ amount: Double) -> FacePose { var mix = other - self; mix.scale(by: amount); return self + mix }

    static let zero = FacePose(Array(repeating: 0, count: 20))
    static func + (a: FacePose, b: FacePose) -> FacePose { FacePose(zip(a.values, b.values).map(+)) }
    static func - (a: FacePose, b: FacePose) -> FacePose { FacePose(zip(a.values, b.values).map(-)) }
    mutating func scale(by amount: Double) { values = values.map { $0 * amount } }
    var magnitudeSquared: Double { values.reduce(0) { $0 + $1 * $1 } }
}

enum FaceExpression {
    case smile, questioning, listening, sorry, wink

    var pose: FacePose {
        switch self {
        case .smile: .smile
        case .questioning: .questioning
        case .listening: .listening
        case .sorry: .sorry
        case .wink: .wink
        }
    }
}

/// The face rests on a desk all day. Slow drifting needs few frames, a blink needs more.
nonisolated struct IdleSchedule: TimelineSchedule {
    static let blinks = [2.8, 8.1, 8.43, 12.6, 17.4]
    /// When the gaze moves away or back.
    private static let glances = [3.1, 4.7, 9.4, 10.6, 13.9, 15.1]
    let start: Date
    let paused: Bool

    static func interval(_ time: Double) -> Double {
        let phase = time.truncatingRemainder(dividingBy: 19)
        return (blinks + glances).contains { abs(phase - $0) < 0.3 } ? 1.0 / 30 : 1.0 / 12
    }

    func entries(from date: Date, mode: TimelineScheduleMode) -> AnyIterator<Date> {
        var next: Date? = date
        return AnyIterator {
            guard let now = next else { return nil }
            next = paused ? nil : now.addingTimeInterval(Self.interval(max(0, now.timeIntervalSince(start))))
            return now
        }
    }
}
