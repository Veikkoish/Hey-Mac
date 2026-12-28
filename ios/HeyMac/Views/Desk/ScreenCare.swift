import Combine
import SwiftUI

/// A white face on the same spot all day wears an OLED screen, and a bright one keeps
/// people awake. At rest the face wanders a little, and at night the screen goes dim.
@MainActor
final class ScreenCare: ObservableObject {
    @Published private(set) var drift = CGSize.zero
    @Published private(set) var isDim = false
    /// The phone is hot, which a closed shell makes likelier. At rest the face holds still and the screen goes darker.
    @Published private(set) var isHot = false
    private var isLowered = false
    private var clock: Task<Void, Never>?
    /// Kept on disk, or a crash at night would leave the screen dark for good.
    private var brightness: Double? {
        get { UserDefaults.standard.object(forKey: "brightnessBeforeNight") as? Double }
        set { UserDefaults.standard.set(newValue, forKey: "brightnessBeforeNight") }
    }
    private static let night = 0.12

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
        let hot = [.serious, .critical].contains(ProcessInfo.processInfo.thermalState)
        if hot != isHot { isHot = hot }
        let dark = resting && visible && isNight, dim = resting && visible && (isNight || hot)
        if dark != isDim { isDim = dark }
        let screen = UIApplication.shared.connectedScenes.compactMap { ($0 as? UIWindowScene)?.screen }.first
        if dim, !isLowered, let screen {
            // After a restart in the night the one on disk is the real one.
            if screen.brightness > Self.night {
                brightness = brightness ?? screen.brightness
                screen.brightness = Self.night
            }
            isLowered = true
        } else if !dim, let before = brightness {
            brightness = nil
            // Someone may have moved the slider meanwhile. That choice stays.
            if let screen, abs(screen.brightness - Self.night) < 0.05 { screen.brightness = before }
        }
        if !dim { isLowered = false }
    }

    /// A few points at a time, never far enough to touch the printed frame.
    private func wander() { drift = CGSize(width: .random(in: -7...7), height: .random(in: -4...4)) }
}
