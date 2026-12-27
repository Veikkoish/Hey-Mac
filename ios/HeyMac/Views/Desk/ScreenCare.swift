import Combine
import SwiftUI

/// A white face on the same spot all day wears an OLED screen, and a bright one keeps
/// people awake. At rest the face wanders a little, and at night the screen goes dim.
@MainActor
final class ScreenCare: ObservableObject {
    @Published private(set) var drift = CGSize.zero
    @Published private(set) var isDim = false
    private var clock: Task<Void, Never>?
    private var brightness: CGFloat?
    private static let night: CGFloat = 0.12

    /// Call whenever something that matters changes. Checks the time by itself once a minute.
    func update(resting: Bool, visible: Bool, hours: NightHours?) {
        clock?.cancel()
        check(resting, visible, hours)
        guard resting, visible else { return }
        clock = Task { [weak self] in
            var minute = 0
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(60))
                guard !Task.isCancelled, let self else { return }
                minute += 1
                check(resting, visible, hours)
                if minute % 3 == 0 { wander() }
            }
        }
    }

    private func check(_ resting: Bool, _ visible: Bool, _ hours: NightHours?) {
        var isNight = hours?.contains(Date()) == true
        #if DEBUG
        if Launch.has("night") { isNight = true }
        #endif
        let dim = resting && visible && isNight
        if dim != isDim { isDim = dim }
        let screen = UIApplication.shared.connectedScenes.compactMap { ($0 as? UIWindowScene)?.screen }.first
        if dim, brightness == nil, let screen, screen.brightness > Self.night {
            brightness = screen.brightness
            screen.brightness = Self.night
        } else if !dim, let before = brightness {
            brightness = nil
            // Someone may have moved the slider meanwhile. That choice stays.
            if let screen, abs(screen.brightness - Self.night) < 0.05 { screen.brightness = before }
        }
    }

    /// A few points at a time, never far enough to touch the printed frame.
    private func wander() { drift = CGSize(width: .random(in: -7...7), height: .random(in: -4...4)) }
}
