import Foundation

enum AlarmAction {
    case dismiss, restart

    init?(_ phrase: String) {
        let words = phrase.lowercased().replacingOccurrences(of: "’", with: "'").trimmingCharacters(in: .punctuationCharacters.union(.whitespacesAndNewlines))
        if words.range(of: "^(?:(?:please|okay|ok|hey|yes|alright)[, ]+)*(?:(?:stop|turn off|shut off|cancel|dismiss|silence)(?:[, ]+stop)*(?: (?:it|that|ringing|beeping|(?:(?:the|my) )?(?:alarm|timer|noise)))?|turn (?:it|that|(?:the|my) (?:alarm|timer|noise)) off|(?:alarm|timer) off|that's enough|make it stop|i'm (?:up|awake))(?: now)?(?: please)?$", options: .regularExpression) != nil { self = .dismiss; return }
        if words.range(of: "^(?:(?:please|okay|ok|hey)[, ]+)*snooze(?: it| the alarm)?(?: now)?(?: please)?$", options: .regularExpression) != nil { self = .restart; return }
        switch words {
        case "okay", "ok", "thanks", "thank you", "shut up", "enough", "be quiet", "quiet": self = .dismiss
        case "good morning": self = .dismiss
        case "five more minutes", "ten more minutes", "later": self = .restart
        case "repeat", "repeat timer": self = .restart
        default: return nil
        }
    }
}

enum TimerCommand: Equatable {
    case start(String, Int), extend(String, Int), remaining(String), cancel(String), list, help

    init?(_ text: String) {
        let words = text.lowercased().trimmingCharacters(in: .punctuationCharacters.union(.whitespacesAndNewlines))
            .replacingOccurrences(of: #"^(?:(?:please|can you|could you|would you) )+"#, with: "", options: .regularExpression)
            .replacingOccurrences(of: #"^(set|start) me "#, with: "$1 ", options: .regularExpression)
            .replacingOccurrences(of: #"\b(?:an|one|1) hour and a half\b"#, with: "90 minutes", options: .regularExpression)
            .replacingOccurrences(of: #"\b(?:half an hour|(?:a )?half hour)\b"#, with: "30 minutes", options: .regularExpression)
            .replacingOccurrences(of: #" (?:please|for me)$"#, with: "", options: .regularExpression)
            .replacingOccurrences(of: #"^(set|start|make) (?:another|a new) "#, with: "$1 a ", options: .regularExpression)
            .replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
        func match(_ pattern: String) -> [String]? {
            guard let regex = try? NSRegularExpression(pattern: "^(?:" + pattern + ")$"),
                  let m = regex.firstMatch(in: words, range: NSRange(words.startIndex..., in: words)) else { return nil }
            return (1..<m.numberOfRanges).map { i in
                Range(m.range(at: i), in: words).map { String(words[$0]) } ?? ""
            }
        }
        func name(_ raw: String) -> String {
            raw.replacingOccurrences(of: #"^(an? |the |my )| timer$"#, with: "", options: .regularExpression)
        }
        guard words.range(of: #"^(?:set|start|make|stop|cancel|delete|list|read|are there|what|show|how|check|add|extend|timers?)\b"#, options: .regularExpression) != nil else { return nil }
        if match(#"(?:list|show(?: me)?|check|read(?: me)?|what are|how long is left on) (?:my |the |all |active )*timers|what timers (?:do i have|are (?:running|active|set|on))|are there any timers(?: running| set| on)?"#) != nil || words == "timers" {
            self = .list
        } else if let parts = match(#"(?:start|set|make) (?:a |the |my )?timer for (.+)"#),
                  let seconds = Self.duration(parts[0]) {
            self = .start("timer", seconds)
        } else if let parts = match(#"(?:start|set|make) (?:a |the |my )?(.+) timer for (.+)"#),
                  let seconds = Self.duration(parts[1]) {
            self = .start(name(parts[0]), seconds)
        } else if let parts = match(#"(?:start|set|make) (?:a |the |my )?timer (?:for )?(.+?) (?:named|called|for) (.+)"#) {
            if let seconds = Self.duration(parts[0]) {
                self = .start(name(parts[1]), seconds)
            } else if let seconds = Self.duration(parts[1]) {
                self = .start(parts[0], seconds)
            } else { self = .help }
        } else if let parts = match(#"(?:start|set|make) (?:a |the |my )?(.+?[- ](?:hours?|minutes?|seconds?))(?: (.+?))? timer(?: (?:called|named|for) (.+))?"#),
                  !parts[0].hasPrefix("-"), let seconds = Self.duration(parts[0].replacingOccurrences(of: "-", with: " ")) {
            let target = parts[1].isEmpty ? parts[2] : parts[1]
            self = .start(target.isEmpty ? "timer" : name(target), seconds)
        } else if let parts = match(#"add (.+) to (.+)"#), let seconds = Self.duration(parts[0]) {
            self = .extend(name(parts[1]), seconds)
        } else if let parts = match(#"extend (.+) by (.+)"#), let seconds = Self.duration(parts[1]) {
            self = .extend(name(parts[0]), seconds)
        } else if let parts = match(#"(?:how (?:long|much time) (?:is )?(?:left|remaining) (?:on|for)|check) (.+)"#),
                  !words.hasPrefix("check if "), words.contains("timer") || !words.hasPrefix("check ") {
            self = .remaining(name(parts[0]))
        } else if match(#"(?:cancel|stop|delete) (?:the |my )?timer"#) != nil {
            self = .cancel("timer")
        } else if let parts = match(#"(?:cancel|stop|delete) (.+) timer"#) {
            self = .cancel(name(parts[0]))
        } else if words.range(of: #"^(?:start|set|make|stop|cancel|delete|list|check|add|extend|timers?)\b.*\btimers?\b"#, options: .regularExpression) != nil {
            self = .help
        } else { return nil }
    }

    /// “How long is left on my visa” names no timer: that is for a brain.
    func isStray(_ text: String, _ running: [String: Date]) -> Bool {
        switch self {
        case .remaining(let name), .extend(let name, _): running[name] == nil && !text.lowercased().contains("timer")
        default: false
        }
    }

    private static func duration(_ phrase: String) -> Int? {
        let numbers = "zero one two three four five six seven eight nine ten eleven twelve thirteen fourteen fifteen sixteen seventeen eighteen nineteen".split(separator: " ")
        let tens = "twenty thirty forty fifty sixty seventy eighty ninety".split(separator: " ")
        var spoken = phrase
        for (from, to) in [(#",(?!\d)"#, ""), (#"\b(?:more|another) "#, ""), (#"\bmins?\b"#, "minutes"), (#"\bsecs?\b"#, "seconds"), (#"\bhrs?\b"#, "hours"),
                           (#"\ba couple of\b"#, "two"), (#"\bhalf an hour\b"#, "30 minutes"), (#"\b(?:an|one) hour and a half\b"#, "1 hour 30 minutes"),
                           (#"\b(?:a|one) minute and a half\b"#, "1 minute 30 seconds"), (#"(\S+) and a half minutes\b"#, "$1 minutes 30 seconds"),
                           (#"(\S+) hours and a half\b"#, "$1 hours 30 minutes"), (#"(\S+) and a half hours\b"#, "$1 hours 30 minutes")] {
            spoken = spoken.replacingOccurrences(of: from, with: to, options: .regularExpression)
        }
        var words = spoken.replacingOccurrences(of: #"(?<=\p{L})-(?=\p{L})"#, with: " ", options: .regularExpression)
            .split(separator: " ")[...]
        var total = 0
        while let number = words.popFirst() {
            var value: Int
            if let n = Int(number) { value = n }
            else if number == "a" || number == "an" { value = 1 }
            else if let n = numbers.firstIndex(of: number) { value = n }
            else if let n = tens.firstIndex(of: number) {
                value = (n + 2) * 10
                if let next = words.first, let extra = numbers.firstIndex(of: next), extra < 10 {
                    value += extra
                    words.removeFirst()
                }
            } else { return nil }
            guard (1...604800).contains(value), let unit = words.popFirst() else { return nil }
            switch unit {
            case "hour", "hours": total += value * 3600
            case "minute", "minutes": total += value * 60
            case "second", "seconds": total += value
            default: return nil
            }
            guard total <= 604800 else { return nil }
            if words.first == "and" {
                words.removeFirst()
                guard !words.isEmpty else { return nil }
            }
        }
        return total > 0 ? total : nil
    }
}

protocol TimerAlerts {
    func replace(name: String, deadline: Date) async -> Bool
    func remove(name: String)
}

final class NamedTimers {
    private let key = "localTimers.v1"
    private let defaults: UserDefaults?
    private let alerts: any TimerAlerts
    private(set) var deadlines: [String: Date] {
        didSet { changed?(deadlines) }
    }
    var changed: (([String: Date]) -> Void)?
    private var durations: [String: Int]
    private let durationKey = "localTimerDurations.v1"

    struct Finished: Identifiable {
        let id = UUID()
        let name: String
        let seconds: Int
        var date = Date()
        var isAlarm = false
        var title: String { isAlarm ? name : "\(name.capitalized) finished" }
    }

    func collectFinished(now: Date = Date()) -> [Finished] {
        let expired = deadlines.filter { $0.value <= now }.sorted { $0.value < $1.value }
        guard !expired.isEmpty else { return [] }
        let items = expired.compactMap { name, date -> Finished? in
            guard let seconds = durations[name], now.timeIntervalSince(date) < 3600 else { return nil }
            return Finished(name: name, seconds: seconds, date: date)
        }
        deadlines = deadlines.filter { $0.value > now }
        durations = durations.filter { deadlines[$0.key] != nil }
        save()
        return items
    }

    /// Removes every timer and its pending alert.
    func clear() {
        for name in deadlines.keys { alerts.remove(name: name) }
        durations = [:]
        deadlines = [:]
        defaults?.removeObject(forKey: key)
        defaults?.removeObject(forKey: durationKey)
    }

    private func save() {
        defaults?.set(deadlines, forKey: key)
        defaults?.set(durations, forKey: durationKey)
    }
    private var updating = false

    init(defaults: UserDefaults?, alerts: any TimerAlerts) {
        self.defaults = defaults
        self.alerts = alerts
        durations = defaults?.dictionary(forKey: durationKey) as? [String: Int] ?? [:]
        deadlines = defaults?.dictionary(forKey: key) as? [String: Date] ?? [:]
    }

    func apply(_ command: TimerCommand, now fixedTime: Date? = nil) async -> String {
        var now = fixedTime ?? Date()
        guard !updating else { return "Please wait for the previous timer change." }
        updating = true
        defer { updating = false }
        let active = deadlines.filter { $0.value > now }
        if active.count != deadlines.count {
            deadlines = active
            durations = durations.filter { active[$0.key] != nil }
            save()
        }
        func remaining(_ name: String) -> String {
            guard let end = deadlines[name] else { return "No timer named \(name)." }
            return "\(name.capitalized) has \(Self.format(Int(ceil(end.timeIntervalSince(now))))) left."
        }

        let name: String
        let end: Date
        switch command {
        case .list:
            return active.isEmpty ? "No active timers." : active.keys.sorted().map(remaining).joined(separator: " ")
        case .remaining(let target): return remaining(target)
        case .cancel(let target):
            guard deadlines.removeValue(forKey: target) != nil else { return "No timer named \(target)." }
            alerts.remove(name: target)
            durations[target] = nil
            save()
            return "\(target.capitalized) timer canceled."
        case .help: return "Try saying, set a pasta timer for nine minutes."
        case .start(let target, let seconds):
            guard target.count <= 40 else { return "Choose a shorter timer name." }
            guard active[target] == nil else { return "A \(target) timer is running. Choose another name or add time." }
            guard active.count < 20 else { return "There are already twenty timers running." }
            name = target
            durations[name] = seconds
            end = now.addingTimeInterval(Double(seconds))
        case .extend(let target, let seconds):
            guard let previous = active[target] else { return "No timer named \(target)." }
            name = target
            durations[name] = (durations[name] ?? Int(ceil(previous.timeIntervalSince(now)))) + seconds
            end = previous.addingTimeInterval(Double(seconds))
        }
        deadlines[name] = end
        save()
        let scheduled = await alerts.replace(name: name, deadline: end)
        now = fixedTime ?? Date()
        guard end > now else {
            return "\(name.capitalized) timer finished."
        }
        // Say the time that was asked for, not what is left a moment later.
        var left = remaining(name)
        if case .start(_, let seconds) = command, end.timeIntervalSince(now) > Double(seconds) - 5 { left = "\(name.capitalized) has \(Self.format(seconds)) left." }
        return left + (scheduled ? "" : " No background alert. Check notification settings.")
    }

    private static func format(_ seconds: Int) -> String {
        [(seconds / 3600, "hour"), (seconds / 60 % 60, "minute"), (seconds % 60, "second")]
            .filter { $0.0 > 0 }
            .map { "\($0.0) \($0.1)" + ($0.0 == 1 ? "" : "s") }
            .joined(separator: " ")
    }
}
