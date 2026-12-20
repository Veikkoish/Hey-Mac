import UserNotifications

final class TimerNotifications: NSObject, TimerAlerts, UNUserNotificationCenterDelegate {
    private let center = UNUserNotificationCenter.current()

    override init() {
        super.init()
        center.delegate = self
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter,
        willPresent notification: UNNotification) async -> UNNotificationPresentationOptions {
        // The foreground countdown owns the chime and controls.
        notification.request.identifier.hasPrefix("timer.") ? [] : [.banner, .sound]
    }

    func replace(name: String, deadline: Date) async -> Bool {
        do {
            let settings = await center.notificationSettings()
            if settings.authorizationStatus == .notDetermined {
                _ = try await center.requestAuthorization(options: [.alert, .sound])
            }
            let current = await center.notificationSettings()
            guard current.authorizationStatus == .authorized,
                  current.alertSetting == .enabled || current.soundSetting == .enabled,
                  deadline > Date() else {
                remove(name: name)
                return false
            }
            let content = UNMutableNotificationContent()
            content.title = "Timer finished"
            content.body = name.capitalized
            content.sound = .default
            let trigger = UNTimeIntervalNotificationTrigger(timeInterval: max(1, deadline.timeIntervalSinceNow), repeats: false)
            // Reusing the identifier replaces the previous pending alert on extension.
            try await center.add(UNNotificationRequest(identifier: "timer." + name, content: content, trigger: trigger))
            return true
        } catch {
            remove(name: name)
            return false
        }
    }

    func remove(name: String) {
        center.removePendingNotificationRequests(withIdentifiers: ["timer." + name])
    }
}

#if DEBUG
struct SilentTimerAlerts: TimerAlerts {
    let allowed: Bool
    func replace(name: String, deadline: Date) async -> Bool { allowed }
    func remove(name: String) {}
}
#endif
