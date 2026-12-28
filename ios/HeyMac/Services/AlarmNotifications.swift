import UserNotifications

struct AlarmNotifications: AlarmAlerts {
    private var center: UNUserNotificationCenter { .current() }
    private func ids(_ alarm: WakeAlarm) -> [String] { ([0] + alarm.days.sorted()).map { "alarm.\(alarm.id.uuidString).\($0)" } }

    func set(_ alarm: WakeAlarm) async -> Bool {
        if await center.notificationSettings().authorizationStatus == .notDetermined { _ = try? await center.requestAuthorization(options: [.alert, .sound]) }
        let settings = await center.notificationSettings()
        guard settings.authorizationStatus == .authorized, settings.soundSetting == .enabled else { return false }
        let content = UNMutableNotificationContent()
        content.title = "Alarm"
        content.body = Abilities.clock(alarm.next)
        content.sound = .default
        do {
            if alarm.days.isEmpty {
                let trigger: UNNotificationTrigger = alarm.wall.map { UNCalendarNotificationTrigger(dateMatching: $0, repeats: false) }
                    ?? UNTimeIntervalNotificationTrigger(timeInterval: max(1, alarm.next.timeIntervalSinceNow), repeats: false)
                try await center.add(UNNotificationRequest(identifier: ids(alarm)[0], content: content, trigger: trigger))
            } else {
                for day in alarm.days {
                    let trigger = UNCalendarNotificationTrigger(dateMatching: DateComponents(hour: alarm.hour, minute: alarm.minute, weekday: day), repeats: true)
                    try await center.add(UNNotificationRequest(identifier: "alarm.\(alarm.id.uuidString).\(day)", content: content, trigger: trigger))
                }
            }
            return true
        } catch {
            remove(alarm)
            return false
        }
    }

    func remove(_ alarm: WakeAlarm) { center.removePendingNotificationRequests(withIdentifiers: ids(alarm)) }
}

#if DEBUG
struct SilentAlarmAlerts: AlarmAlerts {
    func set(_ alarm: WakeAlarm) async -> Bool { !Launch.has("denied") }
    func remove(_ alarm: WakeAlarm) {}
}
#endif
