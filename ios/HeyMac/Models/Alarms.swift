import Foundation

/// “Wake me at seven.” Once, or on certain days.
nonisolated struct WakeAlarm: Codable, Identifiable, Equatable, Sendable {
    var id = UUID()
    let hour: Int
    let minute: Int
    /// Calendar weekdays, 1 is Sunday. Empty rings once.
    let days: Set<Int>
    var next: Date
    /// Day and time on the clock, for one that rings once. “In an hour” has none, it keeps its moment.
    var wall: DateComponents?

    static func next(_ hour: Int, _ minute: Int, _ days: Set<Int>, after now: Date, _ calendar: Calendar = .current) -> Date? {
        let wanted = days.isEmpty ? [nil] : days.map(Optional.some)
        return wanted.compactMap { calendar.nextDate(after: now, matching: DateComponents(hour: hour, minute: minute, weekday: $0), matchingPolicy: .nextTime) }.min()
    }

    var spokenDays: String {
        switch days {
        case []: return ""
        case Set(1...7): return "every day"
        case Set(2...6): return "on weekdays"
        case [1, 7]: return "on weekends"
        default:
            let names = Calendar(identifier: .gregorian).weekdaySymbolsInEnglish
            return "every " + days.sorted { ($0 + 5) % 7 < ($1 + 5) % 7 }.map { names[$0 - 1] }.formatted(.list(type: .and).locale(Locale(identifier: "en_US")))
        }
    }
}

nonisolated enum AlarmCommand: Equatable {
    /// `days` is empty for an alarm that rings once, at `date`.
    case set(hour: Int, minute: Int, days: Set<Int>, date: Date), list, cancel(hour: Int?, minute: Int?, all: Bool, exact: Bool = false), help

    init?(_ text: String, now: Date = Date(), calendar: Calendar = .current) {
        let words = text.lowercased().replacingOccurrences(of: "’", with: "'").trimmingCharacters(in: .punctuationCharacters.union(.whitespacesAndNewlines))
            .replacingOccurrences(of: "^(?:(?:please|can you|could you|would you) )+| please$", with: "", options: .regularExpression)
        func match(_ pattern: String, _ source: String? = nil) -> [String]? {
            let source = source ?? words
            guard let regex = try? NSRegularExpression(pattern: "^(?:" + pattern + ")$"),
                  let m = regex.firstMatch(in: source, range: NSRange(source.startIndex..., in: source)) else { return nil }
            return (1..<m.numberOfRanges).map { Range(m.range(at: $0), in: source).map { String(source[$0]) } ?? "" }
        }
        if match("(?:list|show|what are|read)(?: me)? (?:my |the |all )*alarms|(?:what|which) alarms (?:do i have|are set)|(?:when|what time) is my (?:next )?alarm|do i have (?:an|any) alarms?(?: set)?|(?:my )?alarms") != nil {
            self = .list
        } else if let p = match("(?:cancel|delete|remove|turn off|clear) (?:my |the |all |of )*(.*?) ?(alarms?)(?: (?:for|at) (.+))?") {
            let spoken = [p[0], p[2]].first { !$0.isEmpty } ?? ""
            if spoken.isEmpty { self = .cancel(hour: nil, minute: nil, all: p[1] == "alarms"); return }
            guard let time = Self.time("at " + spoken, now, calendar) else { return nil }
            self = .cancel(hour: time.hour, minute: time.minute, all: false, exact: time.isClear)
        } else if let p = match("(?:wake me(?: up)?|(?:set|make|create)(?: me)? (?:an? |the |my |another )?(?:(.+?) )?alarm(?: clock)?|alarm)(?: (.+))?") {
            var said = [p[0], p[1]].filter { !$0.isEmpty }.joined(separator: " ")
            if ["morning", "afternoon", "evening", "night"].contains(p[0]) { said = p[1] + (p[0] == "night" ? " at night" : " in the " + p[0]) }
            guard !said.isEmpty else { self = .help; return }
            // Anything else about alarms is a question for a brain.
            // “A work alarm for seven” is still about seven.
            let isLabel = p[0].range(of: "\\d|afternoon|evening|night|day|week|month|every|\\bother|next|except|tomorrow|\\b[ap]\\.?m\\b", options: .regularExpression) == nil && !p[1].isEmpty
            guard var time = Self.time(said, now, calendar) ?? (isLabel ? Self.time(p[1], now, calendar) : nil) else { return nil }
            if !time.days.isEmpty { time.date = WakeAlarm.next(time.hour, time.minute, time.days, after: now, calendar) ?? time.date }
            self = .set(hour: time.hour, minute: time.minute, days: time.days, date: time.date)
        } else { return nil }
    }

    private static func time(_ raw: String, _ now: Date, _ calendar: Calendar) -> (hour: Int, minute: Int, days: Set<Int>, date: Date, isClear: Bool)? {
        var rest = " " + raw + " "
        let days = SpokenDays.take(from: &rest), day = SpokenDays.names.joined(separator: "|")
        rest = rest.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: "^for (?=.+ (?:min|minute|hour)s?$)", with: "in ", options: .regularExpression)
            .replacingOccurrences(of: "^(?:for|to) (?!noon)", with: "at ", options: .regularExpression)
            .replacingOccurrences(of: " for (?=\\d|half|quarter|one|two|three|four|five|six|seven|eight|nine|ten|eleven|twelve|noon)", with: " at ", options: .regularExpression)
            .replacingOccurrences(of: "\\bat (?=today|tomorrow|tonight|\(day))", with: "", options: .regularExpression)
        if rest.range(of: "^(?:\\d|half|quarter|one|two|three|four|five|six|seven|eight|nine|ten|eleven|twelve|noon|midnight)", options: .regularExpression) != nil { rest = "at " + rest }
        // “Tomorrow seven thirty”
        rest = rest.replacingOccurrences(of: "^(today|tomorrow|tonight) (?=\\d)", with: "$1 at ", options: .regularExpression)
        let relative = rest.hasPrefix("in ") && !rest.hasPrefix("in the ")
        guard relative || rest.range(of: "\\b(?:at|by|noon|midnight)\\b|\\d", options: .regularExpression) != nil, !(relative && !days.isEmpty) else { return nil }
        // “630”
        rest = rest.replacingOccurrences(of: "\\b(at|by) (\\d{1,2})([0-5]\\d)\\b(?![:.])", with: "$1 $2:$3", options: .regularExpression)
        // On certain days only the time matters, not whether today's has passed.
        let from = days.isEmpty ? now : calendar.date(bySettingHour: 6, minute: 59, second: 0, of: now) ?? now
        func read(_ text: String) -> Date? {
            guard let (left, when) = SpokenTime.split("alarm " + text, now: from, calendar: calendar), left == "alarm" else { return nil }
            return when
        }
        // Alarms are for mornings: a bare “seven” is seven in the morning, and “twelve” isn't.
        let isClear = relative || rest.range(of: "\\b[ap]\\.?m\\b|morning|afternoon|evening|night|noon|\\b(?:at|by) (?:0\\d|1[2-9]|2[0-3]|twelve)\\b(?! (?:past|to)\\b)|past (?:12|twelve)\\b|to (?:1|one)\\b", options: .regularExpression) != nil
        var date: Date?
        // Said after midnight, tomorrow morning is the one that comes next.
        let isLate = calendar.component(.hour, from: now) < 4
        let today = rest.replacingOccurrences(of: "tomorrow morning", with: "today in the morning").replacingOccurrences(of: "tomorrow", with: "today")
        if !isClear {
            date = read((isLate ? today : rest) + " in the morning")
        } else if isLate, today != rest, rest.range(of: "\\ba\\.?m\\b|morning", options: .regularExpression) != nil { date = read(today) }
        guard let date = date ?? read(rest) else { return nil }
        let hour = calendar.component(.hour, from: date)
        // Half past midnight on Friday night is on Saturday.
        let isNextDay = hour < 5 && raw.range(of: "\\bnight\\b", options: .regularExpression) != nil
        return (hour, calendar.component(.minute, from: date), isNextDay ? Set(days.map { $0 % 7 + 1 }) : days, date, isClear)
    }
}

/// Rings even if the app was closed, as far as iOS lets a notification do that.
protocol AlarmAlerts {
    func set(_ alarm: WakeAlarm) async -> Bool
    func remove(_ alarm: WakeAlarm)
}

/// The alarms of this desk.
@MainActor
final class Alarms {
    private let key = "alarms.v1"
    private let defaults: UserDefaults?
    private let alerts: any AlarmAlerts
    private(set) var items: [WakeAlarm] { didSet { save(); changed?() } }
    var changed: (() -> Void)?

    init(defaults: UserDefaults?, alerts: any AlarmAlerts) {
        self.defaults = defaults
        self.alerts = alerts
        items = defaults?.data(forKey: key).flatMap { try? JSONDecoder().decode([WakeAlarm].self, from: $0) } ?? []
    }

    var next: Date? { items.map(\.next).min() }

    private func save() { defaults?.set(try? JSONEncoder().encode(items), forKey: key) }

    func clear() {
        items.forEach(alerts.remove)
        items = []
        defaults?.removeObject(forKey: key)
        defaults?.removeObject(forKey: "explainedAlarms")
    }

    /// Alarms that are due. `missed` ones are too old to ring now.
    func collectDue(now: Date = Date()) -> (due: [WakeAlarm], missed: [WakeAlarm]) {
        let past = items.filter { $0.next <= now }
        guard !past.isEmpty else { return ([], []) }
        items = items.compactMap { alarm in
            guard alarm.next <= now else { return alarm }
            guard !alarm.days.isEmpty, let next = WakeAlarm.next(alarm.hour, alarm.minute, alarm.days, after: now) else { return nil }
            var alarm = alarm
            alarm.next = next
            return alarm
        }
        return (past.filter { now.timeIntervalSince($0.next) < 1800 }, past.filter { now.timeIntervalSince($0.next) >= 1800 })
    }

    /// The clock or the time zone changed. Seven stays seven.
    func realign(now: Date = Date(), calendar: Calendar = .current) {
        for index in items.indices {
            var alarm = items[index]
            let moved = calendar.component(.hour, from: alarm.next) != alarm.hour || calendar.component(.minute, from: alarm.next) != alarm.minute
            if let wall = alarm.wall { alarm.next = calendar.date(from: wall) ?? alarm.next }
            else if !alarm.days.isEmpty, alarm.next > now || moved { alarm.next = WakeAlarm.next(alarm.hour, alarm.minute, alarm.days, after: now, calendar) ?? alarm.next }
            if alarm != items[index] { items[index] = alarm }
        }
    }

    /// Notifications may have been turned on since. The same ones replace each other.
    func reschedule(now: Date = Date()) async {
        for alarm in items where alarm.next > now {
            _ = await alerts.set(alarm)
            if !items.contains(where: { $0.id == alarm.id }) { alerts.remove(alarm) }
        }
    }

    /// Takes one change back. Alarms it didn't touch stay as they are, even if they rang meanwhile.
    func undo(added: [WakeAlarm], removed: [WakeAlarm], now: Date = Date()) async {
        let gone = items.filter { alarm in added.contains { $0.id == alarm.id } }
        gone.forEach(alerts.remove)
        items.removeAll { alarm in gone.contains { $0.id == alarm.id } }
        for var alarm in removed where !items.contains(where: { $0.id == alarm.id }) {
            if alarm.next <= now {
                guard !alarm.days.isEmpty, let next = WakeAlarm.next(alarm.hour, alarm.minute, alarm.days, after: now) else { continue }
                alarm.next = next
            }
            items.append(alarm)
            _ = await alerts.set(alarm)
        }
    }

    func delete(_ alarm: WakeAlarm) {
        alerts.remove(alarm)
        items.removeAll { $0.id == alarm.id }
    }

    func snooze(now: Date = Date()) async {
        let date = now.addingTimeInterval(9 * 60), calendar = Calendar.current
        let alarm = WakeAlarm(hour: calendar.component(.hour, from: date), minute: calendar.component(.minute, from: date), days: [], next: date)
        items.append(alarm)
        _ = await alerts.set(alarm)
    }

    func apply(_ command: AlarmCommand, now: Date = Date()) async -> String {
        switch command {
        case .help: return "What time? Try “wake me at seven.”"
        case .list:
            guard !items.isEmpty else { return "No alarms set." }
            let said = items.sorted { $0.next < $1.next }.prefix(4).map { Self.describe($0, now) }
            return (items.count == 1 ? "One alarm: " : "\(items.count) alarms: ") + said.formatted(.list(type: .and).locale(Locale(identifier: "en_US"))) + "."
        case .cancel(let hour, let minute, let all, let isExact):
            guard !items.isEmpty else { return "No alarms set." }
            // “My seven alarm” could be 7 or 19, and “seven” also finds 7:30 if it's the only one.
            let same = hour.map { hour in items.filter { isExact ? $0.hour == hour : $0.hour % 12 == hour % 12 } } ?? items
            let exact = same.filter { minute == nil || $0.minute == minute }
            let found = exact.isEmpty ? same : exact
            guard !found.isEmpty else { return "No alarm at that time." }
            guard all || found.count == 1 else {
                return "Which one: \(found.prefix(4).map { Abilities.clock($0.next) }.formatted(.list(type: .or).locale(Locale(identifier: "en_US"))))?"
            }
            found.forEach(alerts.remove)
            items.removeAll { alarm in found.contains { $0.id == alarm.id } }
            return found.count == 1 ? "Canceled the alarm \(Self.describe(found[0], now))." : "Canceled all \(found.count) alarms."
        case .set(let hour, let minute, let days, let date):
            guard items.count < 20 else { return "That's twenty alarms already. Cancel one first." }
            if let same = items.first(where: { $0.hour == hour && $0.minute == minute && $0.days == days && $0.next == date }) { return "You already have an alarm \(Self.describe(same, now))." }
            var alarm = WakeAlarm(hour: hour, minute: minute, days: days, next: date)
            if days.isEmpty, date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 60) == 0 {
                alarm.wall = Calendar.current.dateComponents([.year, .month, .day, .hour, .minute], from: date)
            }
            items.append(alarm)
            let hasBackup = await alerts.set(alarm)
            var reply = "Alarm set \(Self.describe(alarm, now))."
            if !hasBackup { reply += " It rings only while I'm open. Notifications are off." }
            else if defaults?.bool(forKey: "explainedAlarms") == false {
                defaults?.set(true, forKey: "explainedAlarms")
                reply += " Keep me open and plugged in. If I'm closed you only get a notification, and that may not wake you."
            }
            return reply
        }
    }

    private static func describe(_ alarm: WakeAlarm, _ now: Date) -> String {
        alarm.days.isEmpty ? Abilities.moment(alarm.next, now: now) : "\(alarm.spokenDays) at \(Abilities.clock(alarm.next))"
    }
}

nonisolated private extension Calendar {
    var weekdaySymbolsInEnglish: [String] { ["Sunday", "Monday", "Tuesday", "Wednesday", "Thursday", "Friday", "Saturday"] }
}
